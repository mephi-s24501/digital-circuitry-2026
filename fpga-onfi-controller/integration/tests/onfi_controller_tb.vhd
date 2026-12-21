library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
library nand_sim;

entity onfi_controller_tb is
end entity onfi_controller_tb;

architecture behavioral of onfi_controller_tb is
  constant CLK_REF_HZ_C     : positive := 50_000_000;
  constant CLK_REF_PERIOD_C : time     := 1 sec / CLK_REF_HZ_C; -- 20 ns

  -- Clocks and reset.
  signal clk_ref_s     : std_logic := '0';
  signal rst_ext_ns    : std_logic := '0';
  signal clk_avalon_s  : std_logic;
  signal clk_logic_s   : std_logic;
  signal clk_onfi_s    : std_logic;
  signal clk_onfi_90_s : std_logic;
  signal rst_core_ns   : std_logic;

  -- Avalon-ST: Requests.
  signal req_data_s  : avlst_word_t;
  signal req_valid_s : std_logic;
  signal req_ready_s : std_logic;
  signal req_sop_s   : std_logic;
  signal req_eop_s   : std_logic;

  -- Avalon-ST: Responses.
  signal rsp_data_s  : avlst_word_t;
  signal rsp_valid_s : std_logic;
  signal rsp_ready_s : std_logic;
  signal rsp_sop_s   : std_logic;
  signal rsp_eop_s   : std_logic;

  -- ONFI NAND.
  signal nand_ce_n_s : std_logic;
  signal nand_cle_s  : std_logic;
  signal nand_ale_s  : std_logic;
  signal nand_we_n_s : std_logic;
  signal nand_re_n_s : std_logic;
  signal nand_wp_n_s : std_logic;
  signal nand_rb_n_s : std_logic;
  signal nand_dqs_s  : std_logic;
  signal nand_dq_s   : std_logic_vector(7 downto 0);

begin
  -- Reference clock generation.
  clk_ref_s <= not clk_ref_s after CLK_REF_PERIOD_C / 2;

  -- Release external reset after 1 us.
  rst_ext_ns  <= '0', '1' after 1 us;

  u_clock_manager : entity work.clock_manager
    port map (
      clk_ref_i     => clk_ref_s,
      rst_ext_ni    => rst_ext_ns,
      clk_avalon_o  => clk_avalon_s,
      clk_logic_o   => clk_logic_s,
      clk_onfi_o    => clk_onfi_s,
      clk_onfi_90_o => clk_onfi_90_s,
      rst_core_no   => rst_core_ns
    );

  u_onfi_controller : entity work.onfi_controller
    port map (
      -- Clocks and reset.
      rst_ni        => rst_core_ns,
      clk_avalon_i  => clk_avalon_s,
      clk_logic_i   => clk_logic_s,
      clk_onfi_i    => clk_onfi_s,
      clk_onfi_90_i => clk_onfi_90_s,

      -- Avalon-ST Slave: Requests.
      avlsts_din_i   => req_data_s,
      avlsts_valid_i => req_valid_s,
      avlsts_ready_o => req_ready_s,
      avlsts_sop_i   => req_sop_s,
      avlsts_eop_i   => req_eop_s,

      -- Avalon-ST Master: Responses.
      avlstm_dout_o  => rsp_data_s,
      avlstm_valid_o => rsp_valid_s,
      avlstm_ready_i => rsp_ready_s,
      avlstm_sop_o   => rsp_sop_s,
      avlstm_eop_o   => rsp_eop_s,

      -- ONFI NAND.
      nand_ce_no  => nand_ce_n_s,
      nand_cle_o  => nand_cle_s,
      nand_ale_o  => nand_ale_s,
      nand_we_no  => nand_we_n_s,
      nand_re_no  => nand_re_n_s,
      nand_wp_no  => nand_wp_n_s,
      nand_rb_ni  => nand_rb_n_s,
      nand_dq_io  => nand_dq_s,
      nand_dqs_io => nand_dqs_s,

      -- Command Display.
      ctrl_draw_ni   => '1',
      ctrl_pgdown_ni => '1',
      ctrl_pgup_ni   => '1',
      display_scl_io => open,
      display_sda_io => open
    );

  u_tester : entity work.onfi_controller_tester
    port map (
      -- Clock and reset.
      clk_i  => clk_avalon_s,
      rst_ni => rst_core_ns,

      -- Avalon-ST Slave: Requests.
      avlsts_dout_o  => req_data_s,
      avlsts_valid_o => req_valid_s,
      avlsts_ready_i => req_ready_s,
      avlsts_sop_o   => req_sop_s,
      avlsts_eop_o   => req_eop_s,

      -- Avalon-ST Master: Responses.
      avlstm_din_i   => rsp_data_s,
      avlstm_valid_i => rsp_valid_s,
      avlstm_ready_o => rsp_ready_s,
      avlstm_sop_i   => rsp_sop_s,
      avlstm_eop_i   => rsp_eop_s
    );

  u_nand_model : entity nand_sim.nand_model
    port map (
      -- ONFI NAND.
      Ce_n     => nand_ce_n_s,
      Cle      => nand_cle_s,
      Ale      => nand_ale_s,
      Clk_We_n => nand_we_n_s,
      Wr_Re_n  => nand_re_n_s,
      Wp_n     => nand_wp_n_s,
      Rb_n     => nand_rb_n_s,
      Dqs      => nand_dqs_s,
      Dq_Io    => nand_dq_s,

      -- Unused ONFI extensions.
      ENi   => '1',
      ENo   => open,
      Dqs_c => open,
      Re_c  => '1'
    );

end architecture behavioral;
