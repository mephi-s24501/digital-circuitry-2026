library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity onfi_io is
  port (
    clk_logic_i   : in  std_logic;
    clk_onfi_i    : in  std_logic;
    clk_onfi_90_i : in  std_logic;
    areset_i      : in  std_logic;

    mode_ss_i     : in  std_logic;
    dqs_high_i    : in  std_logic;
    bus_async_i   : in  onfi_bus_async_t;
    bus_sync_i    : in  onfi_bus_sync_t;

    ce_n_i        : in  std_logic;
    wp_n_i        : in  std_logic;
    ce_n_o        : out std_logic;
    wp_n_o        : out std_logic;

    dq_pad        : inout std_logic_vector(7 downto 0);
    dqs_pad       : inout std_logic_vector(0 downto 0);

    dq_in_h_o     : out byte_t;
    dq_in_l_o     : out byte_t;
    dqs_in_o      : out std_logic
  );
end entity;

architecture rtl of onfi_io is

  signal dq_datain_h_s  : byte_t;
  signal dq_datain_l_s  : byte_t;
  signal dq_oe_s        : std_logic;
  signal dq_outclock_s  : std_logic;
  signal dq_dataout_h_s : byte_t;
  signal dq_dataout_l_s : byte_t;

  signal dqs_datain_h_s : std_logic;
  signal dqs_datain_l_s : std_logic;
  signal dqs_oe_s       : std_logic;
  signal dqs_outclock_s : std_logic;
  signal dqs_dataout_h_s : std_logic;
  signal dqs_dataout_l_s : std_logic;

begin

  ce_n_o <= ce_n_i;
  wp_n_o <= wp_n_i;

  -- DQ: DDR output in sync mode, SDR output in async mode.
  -- Input path is always clocked by clk_logic for oversampling.
  dq_datain_h_s <= bus_sync_i.dq_out_h when mode_ss_i = '1' else bus_async_i.dq_out;
  dq_datain_l_s <= bus_sync_i.dq_out_l when mode_ss_i = '1' else bus_async_i.dq_out;
  dq_oe_s       <= bus_sync_i.dq_oe   when mode_ss_i = '1' else bus_async_i.dq_oe;
  dq_outclock_s <= not clk_onfi_90_i  when mode_ss_i = '1' else clk_logic_i;

  dq_bidir_inst : entity work.ALTDDIO_BIDIR_IP_8
    port map (
      aclr       => areset_i,
      datain_h   => dq_datain_h_s,
      datain_l   => dq_datain_l_s,
      inclock    => clk_logic_i,
      inclocken  => '1',
      oe         => dq_oe_s,
      outclock   => dq_outclock_s,
      outclocken => '1',
      dataout_h  => dq_dataout_h_s,
      dataout_l  => dq_dataout_l_s,
      padio      => dq_pad
    );

  dq_in_h_o <= dq_dataout_h_s;
  dq_in_l_o <= dq_dataout_l_s;

  -- CLK launches DQS. Its edges are centered in the DQ bit windows.
  dqs_datain_h_s <= '1' when dqs_high_i = '1' else bus_sync_i.dqs_out_h;
  dqs_datain_l_s <= '1' when dqs_high_i = '1' else bus_sync_i.dqs_out_l;
  dqs_oe_s       <= dqs_high_i or bus_sync_i.dqs_oe;
  dqs_outclock_s <= clk_onfi_i;

  dqs_bidir_inst : entity work.dqs_ddio_bidir
    port map (
      aclr       => areset_i,
      datain_h   => dqs_datain_h_s,
      datain_l   => dqs_datain_l_s,
      inclock    => clk_logic_i,
      inclocken  => '1',
      oe         => dqs_oe_s,
      outclock   => dqs_outclock_s,
      outclocken => '1',
      dataout_h  => dqs_dataout_h_s,
      dataout_l  => dqs_dataout_l_s,
      padio      => dqs_pad
    );

  dqs_in_o <= dqs_dataout_h_s;

end architecture;
