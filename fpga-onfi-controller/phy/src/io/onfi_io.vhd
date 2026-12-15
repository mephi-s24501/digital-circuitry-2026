library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Физический слой PHY: NAND-пины, BIDIR для DQ/DQS, tri-state,
-- MUX async/sync и захват входных DQ/DQS.
entity onfi_io is
  port (
    -- Клоки и ресет.
    clk_logic_i   : in  std_logic;
    clk_onfi_i    : in  std_logic;
    clk_onfi_90_i : in  std_logic;
    clk_en_i      : in  std_logic;
    rst_ni        : in  std_logic;

    -- Текущий режим и управление NAND.
    -- mode_ss_i: 0 = async, 1 = source synchronous (только выбор MUX).
    mode_ss_i     : in  std_logic;
    ce_n_i        : in  std_logic;
    wp_n_i        : in  std_logic;

    -- Абстрактные сигналы циклов от cycle_async/cycle_sync.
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

architecture rtl of onfi_io is

  -- MUX async/sync для DQ.
  signal dq_datain_h_s  : byte_t;
  signal dq_datain_l_s  : byte_t;
  signal dq_oe_s        : std_logic;
  signal dq_outclock_s  : std_logic;
  signal dq_dataout_h_s : byte_t;
  signal dq_dataout_l_s : byte_t;

  -- DQS: отдельный BIDIR шириной 1.
  signal dqs_datain_h_s  : std_logic_vector(0 downto 0);
  signal dqs_datain_l_s  : std_logic_vector(0 downto 0);
  signal dqs_oe_s        : std_logic;
  signal dqs_outclock_s  : std_logic;
  signal dqs_dataout_h_s : std_logic_vector(0 downto 0);
  signal dqs_dataout_l_s : std_logic_vector(0 downto 0);

  -- Sync CLE/ALE/W/R# are registered on the same clock edge as the SDR data
  -- launch so that they change synchronously to clk_onfi and satisfy tCALS
  -- before the rising edge on which NAND samples command/address.
  signal cle_sync_r : std_logic;
  signal ale_sync_r : std_logic;
  signal wr_sync_r  : std_logic;

begin

  -- CE#/WP# и R/B# не обрабатываются логикой циклов.
  ce_n_o <= ce_n_i;
  wp_n_o <= wp_n_i;
  rb_n_o <= rb_n_i;

  -- Управляющие сигналы NAND:
  -- async — WE#/RE# и CLE/ALE из bus_async;
  -- sync  — CLK/W/R# и CLE/ALE из bus_sync.
  -- В sync CLE/ALE/W/R# регистрируются на падающем фронте clk_onfi, чтобы
  -- меняться одновременно и быть стабильными до rising-фронта выборки NAND.
  cle_o  <= bus_async_i.cle  when mode_ss_i = '0' else cle_sync_r;
  ale_o  <= bus_async_i.ale  when mode_ss_i = '0' else ale_sync_r;

  sync_ctrl_process : process (clk_onfi_i, rst_ni)
  begin
    if rst_ni = '0' then
      cle_sync_r <= '0';
      ale_sync_r <= '0';
      wr_sync_r  <= '1';
    elsif falling_edge(clk_onfi_i) then
      cle_sync_r <= bus_sync_i.cle;
      ale_sync_r <= bus_sync_i.ale;
      wr_sync_r  <= bus_sync_i.wr;
    end if;
  end process;

  -- clk_en_i parks CLK high while CE# is high (ONFI 2.0, 2.6.1).
  we_n_o <= bus_async_i.we_n when mode_ss_i = '0' else (clk_onfi_i or not clk_en_i);
  re_n_o <= bus_async_i.re_n when mode_ss_i = '0' else wr_sync_r;

  -- DQ:
  -- async — SDR, один и тот же байт на оба фронта clk_logic;
  -- sync  — DDR, два разных байта на фронтах clk_onfi.
  -- Вход всегда защёлкивается на clk_logic, чтобы работать oversampling.
  -- CMD/ADDR в sync идут по падающему фронту clk_onfi (NAND сэмплирует
  -- на следующем rising). DIN — DDR, поэтому там нужен обычный clk_onfi.
  dq_datain_h_s <= bus_sync_i.dq_out_h when mode_ss_i = '1' else bus_async_i.dq_out;
  dq_datain_l_s <= bus_sync_i.dq_out_l when mode_ss_i = '1' else bus_async_i.dq_out;
  dq_oe_s       <= bus_sync_i.dq_oe   when mode_ss_i = '1' else bus_async_i.dq_oe;
  dq_outclock_s <= not clk_onfi_i when mode_ss_i = '1' and
                                      (bus_sync_i.cle xor bus_sync_i.ale) = '1' else
                   clk_onfi_i     when mode_ss_i = '1' else
                   clk_logic_i;

  dq_bidir_inst : entity work.ALTDDIO_BIDIR_IP_8
    port map (
      aclr       => not rst_ni,
      datain_h   => dq_datain_h_s,
      datain_l   => dq_datain_l_s,
      inclock    => clk_logic_i,
      inclocken  => '1',
      oe         => dq_oe_s,
      outclock   => dq_outclock_s,
      outclocken => '1',
      dataout_h  => dq_dataout_h_s,
      dataout_l  => dq_dataout_l_s,
      padio      => dq_io
    );

  dq_in_h_o <= dq_dataout_h_s;
  dq_in_l_o <= dq_dataout_l_s;

  -- DQS:
  -- async — держим в 1 (ONFI §4.1.1);
  -- sync  — dqs_out_h/l задаёт паттерн, dqs_oe разрешает выход.
  -- outclock = clk_onfi_90 даёт сдвиг фронтов DQS относительно DQ.
  dqs_datain_h_s(0) <= '1'                 when mode_ss_i = '0' else bus_sync_i.dqs_out_h;
  dqs_datain_l_s(0) <= '1'                 when mode_ss_i = '0' else bus_sync_i.dqs_out_l;
  dqs_oe_s          <= '1'                 when mode_ss_i = '0' else bus_sync_i.dqs_oe;
  dqs_outclock_s    <= clk_logic_i         when mode_ss_i = '0' else clk_onfi_90_i;

  dqs_bidir_inst : entity work.ALTDDIO_BIDIR_IP_1
    port map (
      aclr      => not rst_ni,
      datain_h  => dqs_datain_h_s,
      datain_l  => dqs_datain_l_s,
      inclock   => clk_logic_i,
      oe        => dqs_oe_s,
      outclock  => dqs_outclock_s,
      dataout_h => dqs_dataout_h_s,
      dataout_l => dqs_dataout_l_s,
      padio     => dqs_io
    );

  dqs_in_o <= dqs_dataout_h_s(0);

end architecture;
