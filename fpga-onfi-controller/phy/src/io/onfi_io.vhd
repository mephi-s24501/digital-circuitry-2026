library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Физический слой PHY: NAND-пины, BIDIR для DQ/DQS, tri-state и MUX async/sync.
-- Вся логика работает от clk_logic_i (100 МГц). В sync (ONFI Sync Mode 5)
-- DQ выдаётся через ALTDDIO на 100 МГц DDR, а DQS — на 100 МГц +90°,
-- чтобы фронты DQS попадали в середину окон DQ.
-- NAND CLK в sync — инвертированный clk_logic_i: выходы DQ/CLE/ALE меняются
-- на rising clk_logic, а NAND защёлкивает команду/адрес на rising NAND CLK
-- через полпериода после смены.
entity OnfiIo is
  port (
    -- Клоки и разрешение NAND CLK.
    clk_logic_i    : in  std_logic;
    clk_logic_90_i : in  std_logic;
    rst_ni         : in  std_logic;
    clk_en_i       : in  std_logic;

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

    -- Входные данные DQ с DDR-входов.
    dq_in_h_o     : out byte_t;
    dq_in_l_o     : out byte_t
  );
end entity;

architecture rtl of OnfiIo is

  -- Выходные DQ: async — SDR, sync — DDR/пара байт за такт 100 МГц.
  signal dq_datain_h_s  : byte_t;
  signal dq_datain_l_s  : byte_t;
  signal dq_oe_s        : std_logic;
  signal async_oe_r     : std_logic;
  signal dq_oe_sync_r   : std_logic;
  signal dq_dataout_h_s : byte_t;
  signal dq_dataout_l_s : byte_t;

  -- Выходной DQS: паттерн регистрируется вместе с DQ, затем выдаётся
  -- через ALTDDIO на clk_logic_90 (+90° к DQ).
  signal dqs_sync_h_r    : std_logic;
  signal dqs_sync_l_r    : std_logic;
  signal dqs_datain_h_s  : std_logic;
  signal dqs_datain_l_s  : std_logic;
  signal dqs_oe_s        : std_logic;

  -- Sync CLE/ALE/W/R#: регистрируются на rising clk_logic вместе с DQ.
  signal cle_sync_r : std_logic;
  signal ale_sync_r : std_logic;
  signal wr_sync_r  : std_logic;

  -- NAND CLK в sync (инвертированный clk_logic с паркингом в '1').
  signal nand_clk_sync_s : std_logic;

begin

  -- CE#/WP# и R/B# не обрабатываются логикой циклов.
  ce_n_o <= ce_n_i;
  wp_n_o <= wp_n_i;
  rb_n_o <= rb_n_i;

  -- Async: прямые сигналы циклов; sync: зарегистрированные CLE/ALE/W/R#.
  cle_o <= bus_async_i.cle when mode_ss_i = '0' else cle_sync_r;
  ale_o <= bus_async_i.ale when mode_ss_i = '0' else ale_sync_r;
  re_n_o <= bus_async_i.re_n when mode_ss_i = '0' else wr_sync_r;

  -- В sync NAND CLK паркуется в '1', когда clk_en_i = '0'.
  nand_clk_sync_s <= (not clk_logic_i) or (not clk_en_i);
  we_n_o <= bus_async_i.we_n when mode_ss_i = '0' else nand_clk_sync_s;

  -- Процесс 1. Регистрация sync-управления на rising clk_logic.
  sync_ctrl_clock : process (clk_logic_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      cle_sync_r   <= '0';
      ale_sync_r   <= '0';
      wr_sync_r    <= '1';
      dq_oe_sync_r <= '0';
      dqs_sync_h_r <= '1';
      dqs_sync_l_r <= '1';
    elsif rising_edge(clk_logic_i) then
      cle_sync_r   <= bus_sync_i.cle;
      ale_sync_r   <= bus_sync_i.ale;
      wr_sync_r    <= bus_sync_i.wr;
      dq_oe_sync_r <= bus_sync_i.dq_oe;

      if (mode_ss_i = '0') then
        dqs_sync_h_r <= '1';
        dqs_sync_l_r <= '1';
      else
        dqs_sync_h_r <= bus_sync_i.dqs_out_h;
        dqs_sync_l_r <= bus_sync_i.dqs_out_l;
      end if;
    end if;
  end process sync_ctrl_clock;

  -- Процесс 2. Async OE задерживается на такт вместе с выходом ALTDDIO,
  -- чтобы OE не открывался раньше нового байта.
  async_oe_clock : process (clk_logic_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      async_oe_r <= '0';
    elsif rising_edge(clk_logic_i) then
      async_oe_r <= bus_async_i.dq_oe;
    end if;
  end process async_oe_clock;

  -- DQ: async — один байт на оба фронта; sync — h/l пара за такт 100 МГц.
  dq_datain_h_s <= bus_async_i.dq_out when mode_ss_i = '0' else bus_sync_i.dq_out_h;
  dq_datain_l_s <= bus_async_i.dq_out when mode_ss_i = '0' else bus_sync_i.dq_out_l;
  dq_oe_s       <= async_oe_r         when mode_ss_i = '0' else dq_oe_sync_r;

  dq_bidir_inst : entity work.ALTDDIO_BIDIR_IP_8
    port map (
      aclr       => not rst_ni,
      datain_h   => dq_datain_h_s,
      datain_l   => dq_datain_l_s,
      inclock    => clk_logic_90_i,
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

  -- DQS: async удерживается в '1'; sync — DDR-паттерн на clk_logic_90.
  dqs_datain_h_s <= dqs_sync_h_r;
  dqs_datain_l_s <= dqs_sync_l_r;
  dqs_oe_s       <= '1' when mode_ss_i = '0' else bus_sync_i.dqs_oe;

  dqs_bidir_inst : entity work.ALTDDIO_BIDIR_IP_1
    port map (
      aclr         => not rst_ni,
      datain_h(0)  => dqs_datain_h_s,
      datain_l(0)  => dqs_datain_l_s,
      inclock      => clk_logic_90_i,
      oe           => dqs_oe_s,
      outclock     => clk_logic_90_i,
      dataout_h    => open,
      dataout_l    => open,
      padio        => dqs_io
    );

end architecture;
