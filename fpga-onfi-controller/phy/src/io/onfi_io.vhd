library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Физический слой PHY: NAND-пины, BIDIR для DQ/DQS, tri-state,
-- MUX async/sync и захват входных DQ/DQS.
-- Вся логика работает от clk_logic_i (100 МГц); фаза NAND CLK (10 МГц)
-- задаётся счётчиком phase_i, а ALTDDIO всегда тактируются clk_logic_i.
entity OnfiIo is
  port (
    -- Клок и фаза NAND-такта.
    clk_logic_i   : in  std_logic;
    rst_ni        : in  std_logic;
    phase_i       : in  std_logic_vector(3 downto 0);
    nand_clk_i    : in  std_logic;

    -- Текущий режим и управление NAND.
    -- mode_ss_i: 0 = async, 1 = source synchronous (только выбор MUX).
    mode_ss_i     : in  std_logic;
    ce_n_i        : in  std_logic;
    wp_n_i        : in  std_logic;

    -- Абстрактные сигналы циклов от CycleAsync/CycleSync.
    bus_async_i   : in  onfi_bus_async_t;
    bus_sync_i    : in  onfi_bus_sync_t;

    -- NAND-пины.
    ce_n_o        : out std_logic;
    wp_n_o        : out std_logic;
    cle_o         : out std_logic;
    ale_o         : out std_logic;
    we_n_o        : out std_logic;
    re_n_o        : out std_logic;
    dq_io         : inout std_logic_vector(7 downto 0);
    dqs_io        : inout std_logic_vector(0 downto 0);
    rb_n_i        : in  std_logic;
    rb_n_o        : out std_logic;

    -- Входные данные, защёлкнутые на clk_logic (oversampling).
    dq_in_h_o     : out byte_t;
    dq_in_l_o     : out byte_t;
    dqs_in_o      : out std_logic
  );
end entity;

architecture rtl of OnfiIo is

  -- MUX async/sync для DQ.
  signal dq_datain_h_s  : byte_t;
  signal dq_datain_l_s  : byte_t;
  signal dq_oe_s        : std_logic;
  signal async_oe_s     : std_logic;
  signal dq_dataout_h_s : byte_t;
  signal dq_dataout_l_s : byte_t;

  -- DQS: отдельный BIDIR шириной 1.
  signal dqs_oe_s        : std_logic;
  signal dqs_dataout_h_s : std_logic;

  -- Sync CLE/ALE/W/R# и OE для SDR регистрируются на границе phase 4 -> 5
  -- (эквивалент falling edge NAND CLK), чтобы быть стабильными к rising.
  signal cle_sync_s : std_logic;
  signal ale_sync_s : std_logic;
  signal wr_sync_s  : std_logic;
  signal sdr_oe_s   : std_logic;

  -- Защёлки для преобразования 10 МГц DDR/SDR-потока в форму,
  -- которую выдаёт ALTDDIO с outclock = clk_logic_i.
  signal dq_h_latched_s  : byte_t;
  signal dq_l_latched_s  : byte_t;
  signal sdr_byte_s      : byte_t;
  signal dqs_h_latched_s : std_logic;
  signal dqs_l_latched_s : std_logic;

  signal sync_sdr_s    : std_logic;
  signal dq_serial_s   : byte_t;
  signal dqs_serial_s  : std_logic;

begin

  -- CE#/WP# и R/B# не обрабатываются логикой циклов.
  ce_n_o <= ce_n_i;
  wp_n_o <= wp_n_i;
  rb_n_o <= rb_n_i;

  -- Управляющие сигналы NAND:
  -- async — WE#/RE# и CLE/ALE из bus_async;
  -- sync  — CLK/W/R# и CLE/ALE из bus_sync.
  cle_o  <= bus_async_i.cle  when mode_ss_i = '0' else cle_sync_s;
  ale_o  <= bus_async_i.ale  when mode_ss_i = '0' else ale_sync_s;

  sync_ctrl_process : process (clk_logic_i, rst_ni)
  begin
    if rst_ni = '0' then
      cle_sync_s <= '0';
      ale_sync_s <= '0';
      wr_sync_s  <= '1';
      sdr_oe_s   <= '0';
    elsif rising_edge(clk_logic_i) then
      if phase_i = "0100" then
        cle_sync_s <= bus_sync_i.cle;
        ale_sync_s <= bus_sync_i.ale;
        wr_sync_s  <= bus_sync_i.wr;
        sdr_oe_s   <= bus_sync_i.dq_oe and (bus_sync_i.cle xor bus_sync_i.ale);
      end if;
    end if;
  end process sync_ctrl_process;

  -- Async OE задерживается на такт, как и выход DQ в ALTDDIO, чтобы OE
  -- не открывался раньше нового байта.
  async_oe_clock : process (clk_logic_i, rst_ni)
  begin
    if rst_ni = '0' then
      async_oe_s <= '0';
    elsif rising_edge(clk_logic_i) then
      async_oe_s <= bus_async_i.dq_oe;
    end if;
  end process async_oe_clock;

  we_n_o <= bus_async_i.we_n when mode_ss_i = '0' else nand_clk_i;
  re_n_o <= bus_async_i.re_n when mode_ss_i = '0' else wr_sync_s;

  -- Захват sync-байт в моменты, эквивалентные фронтам старого outclock:
  -- phase 9 -> 0 — rising NAND CLK (DQ h/l);
  -- phase 4 -> 5 — falling NAND CLK (SDR-байт);
  -- phase 2 -> 3 — опорный DQS со сдвигом 30 нс.
  sync_output_latch_clock : process (clk_logic_i, rst_ni)
  begin
    if rst_ni = '0' then
      dq_h_latched_s  <= x"FF";
      dq_l_latched_s  <= x"FF";
      sdr_byte_s      <= x"FF";
      dqs_h_latched_s <= '0';
      dqs_l_latched_s <= '0';
    elsif rising_edge(clk_logic_i) then
      if mode_ss_i = '1' then
        if phase_i = "1001" then
          dq_h_latched_s <= bus_sync_i.dq_out_h;
          dq_l_latched_s <= bus_sync_i.dq_out_l;
        end if;
        if phase_i = "0100" then
          sdr_byte_s <= bus_sync_i.dq_out_h;
        end if;
        if phase_i = "0010" then
          dqs_h_latched_s <= bus_sync_i.dqs_out_h;
          dqs_l_latched_s <= bus_sync_i.dqs_out_l;
        end if;
      end if;
    end if;
  end process sync_output_latch_clock;

  -- SDR CMD/ADDR: байт меняется на фазе 5 (падение NAND CLK)
  -- и удерживается до следующего падения.
  sync_sdr_s <= '1' when mode_ss_i = '1' and
                         (bus_sync_i.cle xor bus_sync_i.ale) = '1'
                else '0';

  sync_dq_comb : process (mode_ss_i, phase_i, sync_sdr_s, bus_sync_i,
                          dq_h_latched_s, dq_l_latched_s, sdr_byte_s)
  begin
    if mode_ss_i = '0' then
      dq_serial_s <= (others => '0');
    elsif sync_sdr_s = '1' then
      if phase_i = "0100" then
        dq_serial_s <= bus_sync_i.dq_out_h;
      else
        dq_serial_s <= sdr_byte_s;
      end if;
    else
      -- DDR: h — первая половина периода NAND CLK (phase 0..4),
      -- l — вторая (phase 5..9).
      if phase_i = "1001" then
        dq_serial_s <= bus_sync_i.dq_out_h;
      elsif phase_i = "0000" or phase_i = "0001" or phase_i = "0010" or phase_i = "0011" then
        dq_serial_s <= dq_h_latched_s;
      else
        dq_serial_s <= dq_l_latched_s;
      end if;
    end if;
  end process sync_dq_comb;

  -- DQS: опорный фронт сдвинут на 30 нс (phase 3), high-полупериод
  -- phase 3..7, low — phase 8..2. В async DQS удерживается в '1'.
  sync_dqs_comb : process (mode_ss_i, phase_i, bus_sync_i,
                           dqs_h_latched_s, dqs_l_latched_s)
  begin
    if mode_ss_i = '0' then
      dqs_serial_s <= '1';
    elsif phase_i = "0010" then
      dqs_serial_s <= bus_sync_i.dqs_out_h;
    elsif phase_i = "0011" or phase_i = "0100" or phase_i = "0101" or phase_i = "0110" then
      dqs_serial_s <= dqs_h_latched_s;
    else
      dqs_serial_s <= dqs_l_latched_s;
    end if;
  end process sync_dqs_comb;

  -- DQ: async — SDR, один и тот же байт на оба фронта clk_logic;
  -- sync  — сериализованный поток (SDR CMD/ADDR или DDR DIN).
  dq_datain_h_s <= bus_async_i.dq_out when mode_ss_i = '0' else dq_serial_s;
  dq_datain_l_s <= bus_async_i.dq_out when mode_ss_i = '0' else dq_serial_s;
  -- В sync SDR OE включается вместе с байтом/CLE/ALE на phase 4 -> 5,
  -- чтобы до нового байта на DQ не попадал старый sdr_byte_s.
  dq_oe_s       <= sdr_oe_s         when sync_sdr_s = '1'  else
                   bus_sync_i.dq_oe when mode_ss_i = '1'   else
                   async_oe_s;

  dq_bidir_inst : entity work.ALTDDIO_BIDIR_IP_8
    port map (
      aclr       => not rst_ni,
      datain_h   => dq_datain_h_s,
      datain_l   => dq_datain_l_s,
      inclock    => clk_logic_i,
      inclocken  => '1',
      oe         => dq_oe_s,
      outclock   => clk_logic_i,
      outclocken => '1',
      dataout_h  => dq_dataout_h_s,
      dataout_l  => dq_dataout_l_s,
      padio      => dq_io
    );

  dq_in_h_o <= dq_dataout_h_s;
  dq_in_l_o <= dq_dataout_l_s;

  -- DQS: в sync уровень задаётся сериализатором, в async — '1'.
  dqs_oe_s <= '1' when mode_ss_i = '0' else bus_sync_i.dqs_oe;

  dqs_bidir_inst : entity work.ALTDDIO_BIDIR_IP_1
    port map (
      aclr      => not rst_ni,
      datain_h(0) => dqs_serial_s,
      datain_l(0) => dqs_serial_s,
      inclock   => clk_logic_i,
      oe        => dqs_oe_s,
      outclock  => clk_logic_i,
      dataout_h(0) => dqs_dataout_h_s,
      dataout_l => open,
      padio     => dqs_io
    );

  dqs_in_o <= dqs_dataout_h_s;

end architecture;
