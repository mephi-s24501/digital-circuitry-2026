library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;

-- Board demonstration without external NAND.
entity board_top is
  generic (
    ENABLE_DISPLAY_G : boolean := false
  );
  port (
    clk_ref_i  : in std_logic; -- 50 MHz
    rst_ext_ni : in std_logic;

    -- NAND (PHY) outputs
    nand_ce_no  : out   std_logic;
    nand_cle_o  : out   std_logic;
    nand_ale_o  : out   std_logic;
    nand_we_no  : out   std_logic; -- WE# / CLK
    nand_re_no  : out   std_logic; -- RE# / W/R#
    nand_wp_no  : out   std_logic;
    nand_rb_no  : out   std_logic;
    nand_dq_io  : inout byte_t;
    nand_dqs_io : inout std_logic;

    -- Optional Command Display outputs
    ctrl_draw_ni   : in    std_logic;
    ctrl_pgdown_ni : in    std_logic;
    ctrl_pgup_ni   : in    std_logic;
    display_scl_io : inout std_logic;
    display_sda_io : inout std_logic
  );
end entity board_top;

architecture rtl of board_top is
  signal clk_avalon_s  : std_logic;
  signal clk_logic_s   : std_logic;
  signal clk_onfi_s    : std_logic;
  signal clk_onfi_90_s : std_logic;
  signal rst_core_ns   : std_logic;

  signal req_data_s  : avlst_word_t;
  signal req_valid_s : std_logic;
  signal req_ready_s : std_logic;
  signal req_sop_s   : std_logic;
  signal req_eop_s   : std_logic;

  signal rsp_data_s  : avlst_word_t;
  signal rsp_valid_s : std_logic;
  signal rsp_ready_s : std_logic;
  signal rsp_sop_s   : std_logic;
  signal rsp_eop_s   : std_logic;

  signal nand_ce_ns : std_logic;
  signal nand_cle_s : std_logic;
  signal nand_we_ns : std_logic;
  signal nand_rb_ns : std_logic;
begin
  u_clock_manager : entity work.clock_manager
    port map (
      clk_ref_i     => clk_ref_i,
      rst_ext_ni    => rst_ext_ni,
      clk_avalon_o  => clk_avalon_s,
      clk_logic_o   => clk_logic_s,
      clk_onfi_o    => clk_onfi_s,
      clk_onfi_90_o => clk_onfi_90_s,
      rst_core_no   => rst_core_ns
    );

  u_host_stub : entity work.host_stub
    port map (
      clk_i          => clk_avalon_s,
      rst_ni         => rst_core_ns,

      avlsts_dout_o  => req_data_s,
      avlsts_valid_o => req_valid_s,
      avlsts_ready_i => req_ready_s,
      avlsts_sop_o   => req_sop_s,
      avlsts_eop_o   => req_eop_s,

      avlstm_din_i   => rsp_data_s,
      avlstm_valid_i => rsp_valid_s,
      avlstm_ready_o => rsp_ready_s,
      avlstm_sop_i   => rsp_sop_s,
      avlstm_eop_i   => rsp_eop_s
    );

  nand_ce_no <= nand_ce_ns;
  nand_cle_o <= nand_cle_s;
  nand_we_no <= nand_we_ns;
  nand_rb_no <= nand_rb_ns;

  u_nand_rb_stub : entity work.nand_rb_stub
    port map (
      clk_i  => clk_logic_s,
      rst_ni => rst_core_ns,
      ce_ni  => nand_ce_ns,
      cle_i  => nand_cle_s,
      we_ni  => nand_we_ns,
      dq_i   => nand_dq_io,
      rb_no  => nand_rb_ns
    );

  g_without_display : if not ENABLE_DISPLAY_G generate
    display_scl_io <= 'Z';
    display_sda_io <= 'Z';

    u_onfi_controller : entity work.onfi_controller
      port map (
        clk_avalon_i  => clk_avalon_s,
        clk_logic_i   => clk_logic_s,
        clk_onfi_i    => clk_onfi_s,
        clk_onfi_90_i => clk_onfi_90_s,
        rst_ni        => rst_core_ns,

        avlsts_din_i   => req_data_s,
        avlsts_valid_i => req_valid_s,
        avlsts_ready_o => req_ready_s,
        avlsts_sop_i   => req_sop_s,
        avlsts_eop_i   => req_eop_s,

        avlstm_dout_o  => rsp_data_s,
        avlstm_valid_o => rsp_valid_s,
        avlstm_ready_i => rsp_ready_s,
        avlstm_sop_o   => rsp_sop_s,
        avlstm_eop_o   => rsp_eop_s,

        nand_ce_no  => nand_ce_ns,
        nand_cle_o  => nand_cle_s,
        nand_ale_o  => nand_ale_o,
        nand_we_no  => nand_we_ns,
        nand_re_no  => nand_re_no,
        nand_wp_no  => nand_wp_no,
        nand_rb_ni  => nand_rb_ns,
        nand_dq_io  => nand_dq_io,
        nand_dqs_io => nand_dqs_io,

        ctrl_draw_ni   => '1',
        ctrl_pgdown_ni => '1',
        ctrl_pgup_ni   => '1',
        display_scl_io => open,
        display_sda_io => open
      );
  end generate g_without_display;

  g_with_display : if ENABLE_DISPLAY_G generate
    u_onfi_controller : entity work.onfi_controller
      port map (
        clk_avalon_i  => clk_avalon_s,
        clk_logic_i   => clk_logic_s,
        clk_onfi_i    => clk_onfi_s,
        clk_onfi_90_i => clk_onfi_90_s,
        rst_ni        => rst_core_ns,

        avlsts_din_i   => req_data_s,
        avlsts_valid_i => req_valid_s,
        avlsts_ready_o => req_ready_s,
        avlsts_sop_i   => req_sop_s,
        avlsts_eop_i   => req_eop_s,

        avlstm_dout_o  => rsp_data_s,
        avlstm_valid_o => rsp_valid_s,
        avlstm_ready_i => rsp_ready_s,
        avlstm_sop_o   => rsp_sop_s,
        avlstm_eop_o   => rsp_eop_s,

        nand_ce_no  => nand_ce_ns,
        nand_cle_o  => nand_cle_s,
        nand_ale_o  => nand_ale_o,
        nand_we_no  => nand_we_ns,
        nand_re_no  => nand_re_no,
        nand_wp_no  => nand_wp_no,
        nand_rb_ni  => nand_rb_ns,
        nand_dq_io  => nand_dq_io,
        nand_dqs_io => nand_dqs_io,

        ctrl_draw_ni   => ctrl_draw_ni,
        ctrl_pgdown_ni => ctrl_pgdown_ni,
        ctrl_pgup_ni   => ctrl_pgup_ni,
        display_scl_io => display_scl_io,
        display_sda_io => display_sda_io
      );
  end generate g_with_display;
end architecture rtl;
