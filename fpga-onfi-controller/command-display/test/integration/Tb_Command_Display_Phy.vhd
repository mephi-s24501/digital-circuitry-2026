library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;
  use work.Tb_Utils_Pkg.all;

library nand_sim;

-- End-to-end test of the ONFI PHY -> Command_Display link.
--
-- The PHY side of the HDR_IN/PAYLOAD_IN queues is connected to both onfi_phy
-- and Command_Display, as it will be in the controller top.  The command
-- sequence is set by phy_tester, which also checks that the PHY works correctly.
--
-- Verifies that Command_Display parses every command read by the PHY in exactly
-- the same way as the HDR_IN/PAYLOAD_IN read stream, and that the PHY honors
-- the Command_Receiver contract: it does not read a header during payload and
-- leaves at least one cycle between the last payload_req and the next header_req.
entity Tb_Command_Display_Phy is
end entity Tb_Command_Display_Phy;

architecture sim of Tb_Command_Display_Phy is

  constant INPUT_CLOCK_HZ_C : positive := 50_000_000;
  constant I2C_CLOCK_HZ_C   : positive := 5_000_000;

  signal clk_50m_s     : std_logic := '0';
  signal clk_logic_s   : std_logic;
  signal pll_locked_s  : std_logic;
  signal rst_n_s       : std_logic := '0';

  signal fs_hdr_in_wr_data_s     : std_logic_vector(63 downto 0);
  signal fs_hdr_in_wr_en_s       : std_logic;
  signal fs_hdr_in_full_s        : std_logic;
  signal fs_payload_in_wr_data_s : std_logic_vector(63 downto 0);
  signal fs_payload_in_wr_en_s   : std_logic;
  signal fs_payload_in_full_s    : std_logic;
  signal fs_hdr_out_rd_data_s    : std_logic_vector(63 downto 0);
  signal fs_hdr_out_rd_en_s      : std_logic;
  signal fs_hdr_out_empty_s      : std_logic;
  signal fs_rdata_rd_data_s      : std_logic_vector(63 downto 0);
  signal fs_rdata_rd_en_s        : std_logic;
  signal fs_rdata_empty_s        : std_logic;

  signal ph_hdr_in_rd_data_s     : std_logic_vector(63 downto 0);
  signal ph_hdr_in_rd_en_s       : std_logic;
  signal ph_hdr_in_empty_s       : std_logic;
  signal ph_payload_in_rd_data_s : std_logic_vector(63 downto 0);
  signal ph_payload_in_rd_en_s   : std_logic;
  signal ph_payload_in_empty_s   : std_logic;
  signal ph_hdr_out_wr_data_s    : std_logic_vector(63 downto 0);
  signal ph_hdr_out_wr_en_s      : std_logic;
  signal ph_hdr_out_full_s       : std_logic;
  signal ph_rdata_wr_data_s      : std_logic_vector(63 downto 0);
  signal ph_rdata_wr_en_s        : std_logic;
  signal ph_rdata_full_s         : std_logic;

  signal nand_dq_s       : std_logic_vector(7 downto 0);
  signal nand_dqs_s      : std_logic_vector(0 downto 0);
  signal nand_ce_n_s     : std_logic;
  signal nand_wp_n_s     : std_logic;
  signal nand_cle_s      : std_logic;
  signal nand_ale_s      : std_logic;
  signal nand_clk_we_n_s : std_logic;
  signal nand_wr_re_n_s  : std_logic;
  signal nand_rb_n_s     : std_logic;

  signal scl_s      : std_logic;
  signal sda_s      : std_logic;
  signal sda_ack_s  : std_logic := 'Z';
  signal pgup_n_s   : std_logic := '1';
  signal pgdown_n_s : std_logic := '1';
  signal draw_n_s   : std_logic := '1';

  alias display_load_s : std_logic is
    << signal .Tb_Command_Display_Phy.u_display.load_s : std_logic >>;
  alias display_cmd_s  : onfi_command_t is
    << signal .Tb_Command_Display_Phy.u_display.cmd_s : onfi_command_t >>;
  alias display_row_s  : std_logic_vector(15 downto 0) is
    << signal .Tb_Command_Display_Phy.u_display.row_s : std_logic_vector(15 downto 0) >>;
  alias display_col_s  : std_logic_vector(15 downto 0) is
    << signal .Tb_Command_Display_Phy.u_display.col_s : std_logic_vector(15 downto 0) >>;

begin

  clk_50m_s <= not clk_50m_s after 10 ns;

  scl_s <= 'H';
  sda_s <= 'H';
  sda_s <= sda_ack_s;

  clkgen_inst : entity work.OnfiClkgen
    port map (
      clk_50m_i   => clk_50m_s,
      areset_i    => not rst_n_s,
      clk_logic_o => clk_logic_s,
      locked_o    => pll_locked_s
    );

  reset_process : process is
  begin
    rst_n_s <= '0';
    wait for 1 us;
    rst_n_s <= '1';
    wait;
  end process reset_process;

  fifos_inst : entity work.OnfiFifoIf
    generic map (
      HDR_WIDTH_G  => 64,
      HDR_DEPTH_G  => 64,
      DATA_WIDTH_G => 64,
      DATA_DEPTH_G => 1024
    )
    port map (
      nrst_i      => rst_n_s,
      clk_fsm_i   => clk_logic_s,
      clk_logic_i => clk_logic_s,

      hdr_in_wr_data_i     => fs_hdr_in_wr_data_s,
      hdr_in_wr_en_i       => fs_hdr_in_wr_en_s,
      hdr_in_full_o        => fs_hdr_in_full_s,
      payload_in_wr_data_i => fs_payload_in_wr_data_s,
      payload_in_wr_en_i   => fs_payload_in_wr_en_s,
      payload_in_full_o    => fs_payload_in_full_s,
      hdr_out_rd_data_o    => fs_hdr_out_rd_data_s,
      hdr_out_rd_en_i      => fs_hdr_out_rd_en_s,
      hdr_out_empty_o      => fs_hdr_out_empty_s,
      rdata_rd_data_o      => fs_rdata_rd_data_s,
      rdata_rd_en_i        => fs_rdata_rd_en_s,
      rdata_empty_o        => fs_rdata_empty_s,

      hdr_in_rd_data_o     => ph_hdr_in_rd_data_s,
      hdr_in_rd_en_i       => ph_hdr_in_rd_en_s,
      hdr_in_empty_o       => ph_hdr_in_empty_s,
      payload_in_rd_data_o => ph_payload_in_rd_data_s,
      payload_in_rd_en_i   => ph_payload_in_rd_en_s,
      payload_in_empty_o   => ph_payload_in_empty_s,
      hdr_out_wr_data_i    => ph_hdr_out_wr_data_s,
      hdr_out_wr_en_i      => ph_hdr_out_wr_en_s,
      hdr_out_full_o       => ph_hdr_out_full_s,
      rdata_wr_data_i      => ph_rdata_wr_data_s,
      rdata_wr_en_i        => ph_rdata_wr_en_s,
      rdata_full_o         => ph_rdata_full_s
    );

  u_phy : entity work.OnfiPhy
    generic map (
      RB_TIMEOUT_CYCLES_G => 400000
    )
    port map (
      clk_logic_i => clk_logic_s,
      rst_ni      => rst_n_s,

      hdr_in_rd_data_i     => ph_hdr_in_rd_data_s,
      hdr_in_rd_en_o       => ph_hdr_in_rd_en_s,
      hdr_in_empty_i       => ph_hdr_in_empty_s,
      payload_in_rd_data_i => ph_payload_in_rd_data_s,
      payload_in_rd_en_o   => ph_payload_in_rd_en_s,
      payload_in_empty_i   => ph_payload_in_empty_s,
      hdr_out_wr_data_o    => ph_hdr_out_wr_data_s,
      hdr_out_wr_en_o      => ph_hdr_out_wr_en_s,
      hdr_out_full_i       => ph_hdr_out_full_s,
      rdata_wr_data_o      => ph_rdata_wr_data_s,
      rdata_wr_en_o        => ph_rdata_wr_en_s,
      rdata_full_i         => ph_rdata_full_s,

      ce_n_o => nand_ce_n_s,
      cle_o  => nand_cle_s,
      ale_o  => nand_ale_s,
      we_n_o => nand_clk_we_n_s,
      re_n_o => nand_wr_re_n_s,
      dq_io  => nand_dq_s,
      dqs_io => nand_dqs_s,
      rb_n_i => nand_rb_n_s,
      wp_n_o => nand_wp_n_s
    );

  nand_rb_n_s <= 'H';

  u_nand_model : entity nand_sim.nand_model
    port map (
      Dq_Io    => nand_dq_s,
      Cle      => nand_cle_s,
      Ale      => nand_ale_s,
      Clk_We_n => nand_clk_we_n_s,
      Wr_Re_n  => nand_wr_re_n_s,
      Dqs      => nand_dqs_s(0),
      Ce_n     => nand_ce_n_s,
      Wp_n     => nand_wp_n_s,
      Rb_n     => nand_rb_n_s,

      -- ONFI extensions not used by the controller.
      ENi   => '1',
      ENo   => open,
      Dqs_c => open,
      Re_c  => '1'
    );

  u_display : entity work.Command_Display
    generic map (
      INPUT_CLOCK_HZ_G       => INPUT_CLOCK_HZ_C,
      I2C_CLOCK_HZ_G         => I2C_CLOCK_HZ_C,
      DEBOUNCE_WAIT_CYCLES_G => 1
    )
    port map (
      ctrl_pgup_ni   => pgup_n_s,
      ctrl_pgdown_ni => pgdown_n_s,
      ctrl_draw_ni   => draw_n_s,

      header_i      => ph_hdr_in_rd_data_s,
      header_req_i  => ph_hdr_in_rd_en_s,
      payload_i     => ph_payload_in_rd_data_s,
      payload_req_i => ph_payload_in_rd_en_s,

      display_sda_io => sda_s,
      display_scl_io => scl_s,

      clk_i  => clk_logic_s,
      rst_ni => rst_n_s
    );

  u_ack_model : entity work.SSD1306_Model
    port map (
      sda_i => sda_s,
      scl_i => scl_s,
      ack_o => sda_ack_s
    );

  tester : entity work.Command_Display_Phy_Tester
    port map (
      clk_i  => clk_logic_s,
      rst_ni => rst_n_s,

      hdr_in_wr_data_o     => fs_hdr_in_wr_data_s,
      hdr_in_wr_en_o       => fs_hdr_in_wr_en_s,
      hdr_in_full_i        => fs_hdr_in_full_s,
      payload_in_wr_data_o => fs_payload_in_wr_data_s,
      payload_in_wr_en_o   => fs_payload_in_wr_en_s,
      payload_in_full_i    => fs_payload_in_full_s,
      hdr_out_rd_data_i    => fs_hdr_out_rd_data_s,
      hdr_out_rd_en_o      => fs_hdr_out_rd_en_s,
      hdr_out_empty_i      => fs_hdr_out_empty_s,
      rdata_rd_data_i      => fs_rdata_rd_data_s,
      rdata_rd_en_o        => fs_rdata_rd_en_s,
      rdata_empty_i        => fs_rdata_empty_s,

      ph_hdr_in_rd_data_i     => ph_hdr_in_rd_data_s,
      ph_hdr_in_rd_en_i       => ph_hdr_in_rd_en_s,
      ph_payload_in_rd_data_i => ph_payload_in_rd_data_s,
      ph_payload_in_rd_en_i   => ph_payload_in_rd_en_s,

      display_load_i => display_load_s,
      display_cmd_i  => display_cmd_s,
      display_row_i  => display_row_s,
      display_col_i  => display_col_s,

      sda_i => sda_s,
      scl_i => scl_s
    );

end architecture sim;
