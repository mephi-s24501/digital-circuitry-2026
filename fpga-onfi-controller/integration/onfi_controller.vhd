library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;

entity onfi_controller is
  generic (
    ENABLE_READ_PARAM_PAGE_G  : boolean := true;
    PAGE_DATA_BYTES_G         : positive := 16384;
    PAGES_PER_BLOCK_G         : positive := 512;
    BLOCKS_PER_LUN_G          : positive := 2192;
    COL_CYCLES_G              : positive range 1 to 4 := 2;
    ROW_CYCLES_G              : positive range 1 to 4 := 3
  );
  port (
    -- Clocks and reset.
    clk_avalon_i    : in std_logic; -- 50 MHz
    clk_fsm_i       : in std_logic; -- 125 MHz
    clk_phy_i       : in std_logic; -- 100 MHz
    clk_phy_phase_i : in std_logic; -- 100 MHz, +90° phase
    rst_ni          : in std_logic;

    -- Avalon Stream Slave.
    avlsts_sop_i   : in  std_logic;
    avlsts_eop_i   : in  std_logic;
    avlsts_valid_i : in  std_logic;
    avlsts_din_i   : in  avlst_word_t;
    avlsts_ready_o : out std_logic;

    -- Avalon Stream Master.
    avlstm_ready_i : in  std_logic;
    avlstm_sop_o   : out std_logic;
    avlstm_eop_o   : out std_logic;
    avlstm_valid_o : out std_logic;
    avlstm_dout_o  : out avlst_word_t;

    -- ONFI NAND.
    nand_rb_ni  : in    std_logic;
    nand_ale_o  : out   std_logic;
    nand_ce_no  : out   std_logic;
    nand_cle_o  : out   std_logic;
    nand_re_no  : out   std_logic; -- RE# / W/R#
    nand_we_no  : out   std_logic; -- WE# / CLK
    nand_wp_no  : out   std_logic;
    nand_dqs_io : inout std_logic;
    nand_dq_io  : inout std_logic_vector(7 downto 0);

    -- Command Display.
    ctrl_draw_ni   : in    std_logic;
    ctrl_pgdown_ni : in    std_logic;
    ctrl_pgup_ni   : in    std_logic;
    display_scl_io : inout std_logic;
    display_sda_io : inout std_logic
  );
end entity onfi_controller;

architecture rtl of onfi_controller is
  -- Internal FIFO control interface.
  type fifo_ctrl_t is record
    wr_req   : std_logic;
    wr_full  : std_logic;
    rd_req   : std_logic;
    rd_empty : std_logic;
  end record fifo_ctrl_t;

  -- PHY payload types.
  -- maybe move it into the Onfi_Pkg
  constant PHY_PAYLOAD_BYTES_PER_WORD_C : positive := 8;
  subtype phy_payload_word_t is std_logic_vector(
    PHY_PAYLOAD_BYTES_PER_WORD_C * byte_t'length - 1 downto 0
  );

  -- Maximum transaction data length.
  constant MAX_TRANSACTION_DATA_BYTES_C : positive := 2 ** AVLST_LENGTH_WIDTH_C - 1;

  -- FSM timeouts.
  constant PHY_HEADER_OUT_TIMEOUT_MS_C  : positive := 60; -- Must exceed maximum PHY completion latency.
  constant PHY_PAYLOAD_OUT_TIMEOUT_MS_C : positive := 10;

  -- FIFO address widths. FIFO depth in words = 2 ** address width.
  constant AVLST_HEADER_ADDR_WIDTH_C : positive := 4; -- 16 words
  constant AVLST_DATA_ADDR_WIDTH_C   : positive := 9; -- 512 words

  constant PHY_HEADER_ADDR_WIDTH_C      : positive := 3; -- 8 words
  constant PHY_PAYLOAD_IN_ADDR_WIDTH_C  : positive := 8; -- 256 words
  constant PHY_PAYLOAD_OUT_ADDR_WIDTH_C : positive := 8; -- 256 words

  -- Clock frequencies.
  constant CLK_FSM_HZ_C : positive := 125_000_000;
  constant CLK_PHY_HZ_C : positive := 100_000_000;

  -- FSM timeouts in clock cycles.
  constant PHY_HEADER_OUT_WAIT_CYCLES_C  : positive := (CLK_FSM_HZ_C / 1000) * PHY_HEADER_OUT_TIMEOUT_MS_C;
  constant PHY_PAYLOAD_OUT_WAIT_CYCLES_C : positive := (CLK_FSM_HZ_C / 1000) * PHY_PAYLOAD_OUT_TIMEOUT_MS_C;

  -- FIFO capacities.
  constant AVLST_DATA_BYTES_PER_WORD_C : positive :=
    avlst_word_t'length / byte_t'length;

  constant AVLST_DATA_CAPACITY_BYTES_C : positive :=
    2 ** AVLST_DATA_ADDR_WIDTH_C * AVLST_DATA_BYTES_PER_WORD_C;

  constant PHY_PAYLOAD_IN_CAPACITY_BYTES_C : positive :=
    2 ** PHY_PAYLOAD_IN_ADDR_WIDTH_C * PHY_PAYLOAD_BYTES_PER_WORD_C;

  constant PHY_PAYLOAD_OUT_CAPACITY_BYTES_C : positive :=
    2 ** PHY_PAYLOAD_OUT_ADDR_WIDTH_C * PHY_PAYLOAD_BYTES_PER_WORD_C;

  -- PHY -> Command Display read notifications.
  signal display_header_req_s  : std_logic;

  -- Avalon-ST Slave FIFO occupancy counters.
  signal req_header_wr_usedw_s  : std_logic_vector(AVLST_HEADER_ADDR_WIDTH_C downto 0);
  signal slave_error_wr_usedw_s : std_logic_vector(AVLST_HEADER_ADDR_WIDTH_C downto 0);

  -- Avalon-ST Master FIFO occupancy counters.
  signal resp_header_rd_usedw_s : std_logic_vector(AVLST_HEADER_ADDR_WIDTH_C downto 0);
  signal resp_data_rd_usedw_s   : std_logic_vector(AVLST_DATA_ADDR_WIDTH_C downto 0);
  signal slave_error_rd_usedw_s : std_logic_vector(AVLST_HEADER_ADDR_WIDTH_C downto 0);
  signal fsm_error_rd_usedw_s   : std_logic_vector(AVLST_HEADER_ADDR_WIDTH_C downto 0);

  -- FIFO signals.
  signal req_header_ctrl_s  : fifo_ctrl_t; -- Slave -> FSM
  signal req_header_wr_s    : avlst_word_t;
  signal req_header_rd_s    : avlst_word_t;

  signal req_data_ctrl_s    : fifo_ctrl_t; -- Slave -> FSM
  signal req_data_wr_s      : avlst_word_t;
  signal req_data_rd_s      : avlst_word_t;

  signal slave_error_ctrl_s : fifo_ctrl_t; -- Slave -> Master
  signal slave_error_wr_s   : avlst_word_t;
  signal slave_error_rd_s   : avlst_word_t;

  signal resp_header_ctrl_s : fifo_ctrl_t; -- FSM -> Master
  signal resp_header_wr_s   : avlst_word_t;
  signal resp_header_rd_s   : avlst_word_t;

  signal resp_data_ctrl_s   : fifo_ctrl_t; -- FSM -> Master
  signal resp_data_wr_s     : avlst_word_t;
  signal resp_data_rd_s     : avlst_word_t;

  signal fsm_error_ctrl_s   : fifo_ctrl_t; -- FSM -> Master
  signal fsm_error_wr_s     : avlst_word_t;
  signal fsm_error_rd_s     : avlst_word_t;

  signal header_in_ctrl_s   : fifo_ctrl_t; -- FSM -> PHY
  signal header_in_wr_s     : header_in_vector_t;
  signal header_in_rd_s     : header_in_vector_t;

  signal payload_in_ctrl_s  : fifo_ctrl_t; -- FSM -> PHY
  signal payload_in_wr_s    : phy_payload_word_t;
  signal payload_in_rd_s    : phy_payload_word_t;

  signal header_out_ctrl_s  : fifo_ctrl_t; -- PHY -> FSM
  signal header_out_wr_s    : header_out_vector_t;
  signal header_out_rd_s    : header_out_vector_t;

  signal payload_out_ctrl_s : fifo_ctrl_t; -- PHY -> FSM
  signal payload_out_wr_s   : phy_payload_word_t;
  signal payload_out_rd_s   : phy_payload_word_t;

begin
  -- FIFO capacity checks.

  assert AVLST_DATA_CAPACITY_BYTES_C >= MAX_TRANSACTION_DATA_BYTES_C
    report "Avalon-ST data FIFO cannot hold a maximum-size transaction"
    severity failure;

  assert PHY_PAYLOAD_IN_CAPACITY_BYTES_C >= MAX_TRANSACTION_DATA_BYTES_C
    report "PHY payload input FIFO cannot hold a maximum-size transaction"
    severity failure;

  assert PHY_PAYLOAD_OUT_CAPACITY_BYTES_C >= MAX_TRANSACTION_DATA_BYTES_C
    report "PHY payload output FIFO cannot hold a maximum-size transaction"
    severity failure;

  -- Avalon Stream Slave.

  u_slave : entity work.avalon_stream_input(rtl)
    generic map (
      HDR_FIFO_ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C,
      ERR_FIFO_ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C
    )
    port map (
      sys_clock_i              => clk_avalon_i,
      sys_reset_ni             => rst_ni,
      avl_st_data_i            => avlsts_din_i,
      avl_st_valid_i           => avlsts_valid_i,
      avl_st_start_of_packet_i => avlsts_sop_i,
      avl_st_end_of_packet_i   => avlsts_eop_i,
      avl_st_ready_o           => avlsts_ready_o,
      data_fifo_full_i         => req_data_ctrl_s.wr_full,
      data_fifo_write_data_o   => req_data_wr_s,
      data_fifo_write_en_o     => req_data_ctrl_s.wr_req,
      hdr_fifo_wr_usedw_i      => req_header_wr_usedw_s,
      hdr_fifo_write_data_o    => req_header_wr_s,
      hdr_fifo_write_en_o      => req_header_ctrl_s.wr_req,
      err_fifo_wr_usedw_i      => slave_error_wr_usedw_s,
      err_fifo_write_data_o    => slave_error_wr_s,
      err_fifo_write_en_o      => slave_error_ctrl_s.wr_req
    );

  -- Avalon Stream Master.

  u_master : entity work.avalon_stream_master(rtl)
    generic map (
      HEADER_FIFO_ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C,
      DATA_FIFO_ADDRESS_WIDTH_G   => AVLST_DATA_ADDR_WIDTH_C
    )
    port map (
      clk_i                => clk_avalon_i,
      rst_ni               => rst_ni,
      hdr_fifo_data_i      => resp_header_rd_s,
      hdr_fifo_empty_i     => resp_header_ctrl_s.rd_empty,
      hdr_fifo_count_i     => resp_header_rd_usedw_s,
      hdr_fifo_rd_en_o     => resp_header_ctrl_s.rd_req,
      err_fifo_data_i      => slave_error_rd_s,
      err_fifo_empty_i     => slave_error_ctrl_s.rd_empty,
      err_fifo_count_i     => slave_error_rd_usedw_s,
      err_fifo_rd_en_o     => slave_error_ctrl_s.rd_req,
      fsm_err_fifo_data_i  => fsm_error_rd_s,
      fsm_err_fifo_empty_i => fsm_error_ctrl_s.rd_empty,
      fsm_err_fifo_count_i => fsm_error_rd_usedw_s,
      fsm_err_fifo_rd_en_o => fsm_error_ctrl_s.rd_req,
      data_fifo_data_i     => resp_data_rd_s,
      data_fifo_empty_i    => resp_data_ctrl_s.rd_empty,
      data_fifo_count_i    => resp_data_rd_usedw_s,
      data_fifo_rd_en_o    => resp_data_ctrl_s.rd_req,
      avlstm_dout_o        => avlstm_dout_o,
      avlstm_valid_o       => avlstm_valid_o,
      avlstm_ready_i       => avlstm_ready_i,
      avlstm_sop_o         => avlstm_sop_o,
      avlstm_eop_o         => avlstm_eop_o
    );

  -- FSM-control.

  u_fsm : entity work.onfi_fsm_control(rtl)
    generic map (
      ENABLE_READ_PARAM_PAGE_G  => ENABLE_READ_PARAM_PAGE_G,
      PAGE_DATA_BYTES_G         => PAGE_DATA_BYTES_G,
      PAGES_PER_BLOCK_G         => PAGES_PER_BLOCK_G,
      BLOCKS_PER_LUN_G          => BLOCKS_PER_LUN_G,
      COL_CYCLES_G              => COL_CYCLES_G,
      ROW_CYCLES_G              => ROW_CYCLES_G,
      MAX_DATA_BYTES_G          => MAX_TRANSACTION_DATA_BYTES_C,
      HDR_OUT_WAIT_CYCLES_G     => PHY_HEADER_OUT_WAIT_CYCLES_C,
      RDATA_WAIT_CYCLES_G       => PHY_PAYLOAD_OUT_WAIT_CYCLES_C
    )
    port map (
      clk_i              => clk_fsm_i,
      rst_ni             => rst_ni,

      req_hdr_data_i     => req_header_rd_s,
      req_hdr_empty_i    => req_header_ctrl_s.rd_empty,
      req_hdr_rd_en_o    => req_header_ctrl_s.rd_req,
      req_wdata_data_i   => req_data_rd_s,
      req_wdata_empty_i  => req_data_ctrl_s.rd_empty,
      req_wdata_rd_en_o  => req_data_ctrl_s.rd_req,

      hdr_out_data_i     => header_out_rd_s,
      hdr_out_empty_i    => header_out_ctrl_s.rd_empty,
      hdr_out_rd_en_o    => header_out_ctrl_s.rd_req,
      rdata_data_i       => payload_out_rd_s,
      rdata_empty_i      => payload_out_ctrl_s.rd_empty,
      rdata_rd_en_o      => payload_out_ctrl_s.rd_req,

      hdr_in_data_o      => header_in_wr_s,
      hdr_in_full_i      => header_in_ctrl_s.wr_full,
      hdr_in_wr_en_o     => header_in_ctrl_s.wr_req,
      payload_in_data_o  => payload_in_wr_s,
      payload_in_full_i  => payload_in_ctrl_s.wr_full,
      payload_in_wr_en_o => payload_in_ctrl_s.wr_req,

      resp_hdr_data_o    => resp_header_wr_s,
      resp_hdr_full_i    => resp_header_ctrl_s.wr_full,
      resp_hdr_wr_en_o   => resp_header_ctrl_s.wr_req,
      resp_rdata_data_o  => resp_data_wr_s,
      resp_rdata_full_i  => resp_data_ctrl_s.wr_full,
      resp_rdata_wr_en_o => resp_data_ctrl_s.wr_req,
      resp_err_data_o    => fsm_error_wr_s,
      resp_err_full_i    => fsm_error_ctrl_s.wr_full,
      resp_err_wr_en_o   => fsm_error_ctrl_s.wr_req
    );

  -- ONFI PHY.

  u_phy : entity work.OnfiPhy(rtl)
    generic map (
      MAX_READ_BYTES_G => PHY_PAYLOAD_OUT_CAPACITY_BYTES_C
    )
    port map (
      clk_logic_i          => clk_phy_i,
      clk_logic_90_i       => clk_phy_phase_i,
      rst_ni               => rst_ni,

      hdr_in_rd_data_i     => header_in_rd_s,
      hdr_in_rd_en_o       => header_in_ctrl_s.rd_req,
      hdr_in_empty_i       => header_in_ctrl_s.rd_empty,
      payload_in_rd_data_i => payload_in_rd_s,
      payload_in_rd_en_o   => payload_in_ctrl_s.rd_req,
      payload_in_empty_i   => payload_in_ctrl_s.rd_empty,

      hdr_out_wr_data_o    => header_out_wr_s,
      hdr_out_wr_en_o      => header_out_ctrl_s.wr_req,
      hdr_out_full_i       => header_out_ctrl_s.wr_full,
      rdata_wr_data_o      => payload_out_wr_s,
      rdata_wr_en_o        => payload_out_ctrl_s.wr_req,
      rdata_full_i         => payload_out_ctrl_s.wr_full,

      ce_n_o               => nand_ce_no,
      cle_o                => nand_cle_o,
      ale_o                => nand_ale_o,
      we_n_o               => nand_we_no,
      re_n_o               => nand_re_no,
      dq_io                => nand_dq_io,
      dqs_io(0)            => nand_dqs_io,
      rb_n_i               => nand_rb_ni,
      wp_n_o               => nand_wp_no
    );

  -- Command Display.

  display_header_req_s  <= header_in_ctrl_s.rd_req and not header_in_ctrl_s.rd_empty;

  u_display : entity work.Command_Display(behavioral)
    generic map (
      INPUT_CLOCK_HZ_G => CLK_PHY_HZ_C
    )
    port map (
      ctrl_pgup_ni   => ctrl_pgup_ni,
      ctrl_pgdown_ni => ctrl_pgdown_ni,
      ctrl_draw_ni   => ctrl_draw_ni,
      header_i       => header_in_rd_s,
      header_req_i   => display_header_req_s,
      display_sda_io => display_sda_io,
      display_scl_io => display_scl_io,
      clk_i          => clk_phy_i,
      rst_ni         => rst_ni
    );

  -- FIFO: Slave -> Master (errors).

  u_slave_error_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_avalon_i,
      rd_clk_i     => clk_avalon_i,
      wr_req_i     => slave_error_ctrl_s.wr_req,
      rd_req_i     => slave_error_ctrl_s.rd_req,
      write_data_i => slave_error_wr_s,
      read_data_o  => slave_error_rd_s,
      wr_full_o    => slave_error_ctrl_s.wr_full,
      rd_empty_o   => slave_error_ctrl_s.rd_empty,
      wr_usedw_o   => slave_error_wr_usedw_s,
      rd_usedw_o   => slave_error_rd_usedw_s
    );

  -- FIFO: Slave -> FSM.

  u_req_header_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_avalon_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => req_header_ctrl_s.wr_req,
      rd_req_i     => req_header_ctrl_s.rd_req,
      write_data_i => req_header_wr_s,
      read_data_o  => req_header_rd_s,
      wr_full_o    => req_header_ctrl_s.wr_full,
      rd_empty_o   => req_header_ctrl_s.rd_empty,
      wr_usedw_o   => req_header_wr_usedw_s,
      rd_usedw_o   => open
    );

  u_req_data_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_avalon_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => req_data_ctrl_s.wr_req,
      rd_req_i     => req_data_ctrl_s.rd_req,
      write_data_i => req_data_wr_s,
      read_data_o  => req_data_rd_s,
      wr_full_o    => req_data_ctrl_s.wr_full,
      rd_empty_o   => req_data_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  -- FIFO: FSM -> Master.

  u_resp_header_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_avalon_i,
      wr_req_i     => resp_header_ctrl_s.wr_req,
      rd_req_i     => resp_header_ctrl_s.rd_req,
      write_data_i => resp_header_wr_s,
      read_data_o  => resp_header_rd_s,
      wr_full_o    => resp_header_ctrl_s.wr_full,
      rd_empty_o   => resp_header_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => resp_header_rd_usedw_s
    );

  u_resp_data_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_avalon_i,
      wr_req_i     => resp_data_ctrl_s.wr_req,
      rd_req_i     => resp_data_ctrl_s.rd_req,
      write_data_i => resp_data_wr_s,
      read_data_o  => resp_data_rd_s,
      wr_full_o    => resp_data_ctrl_s.wr_full,
      rd_empty_o   => resp_data_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => resp_data_rd_usedw_s
    );

  u_fsm_error_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => AVLST_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_avalon_i,
      wr_req_i     => fsm_error_ctrl_s.wr_req,
      rd_req_i     => fsm_error_ctrl_s.rd_req,
      write_data_i => fsm_error_wr_s,
      read_data_o  => fsm_error_rd_s,
      wr_full_o    => fsm_error_ctrl_s.wr_full,
      rd_empty_o   => fsm_error_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => fsm_error_rd_usedw_s
    );

  -- FIFO: FSM -> PHY.

  u_header_in_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => header_in_vector_t'length,
      ADDRESS_WIDTH_G => PHY_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_phy_i,
      wr_req_i     => header_in_ctrl_s.wr_req,
      rd_req_i     => header_in_ctrl_s.rd_req,
      write_data_i => header_in_wr_s,
      read_data_o  => header_in_rd_s,
      wr_full_o    => header_in_ctrl_s.wr_full,
      rd_empty_o   => header_in_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  u_payload_in_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => phy_payload_word_t'length,
      ADDRESS_WIDTH_G => PHY_PAYLOAD_IN_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_phy_i,
      wr_req_i     => payload_in_ctrl_s.wr_req,
      rd_req_i     => payload_in_ctrl_s.rd_req,
      write_data_i => payload_in_wr_s,
      read_data_o  => payload_in_rd_s,
      wr_full_o    => payload_in_ctrl_s.wr_full,
      rd_empty_o   => payload_in_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  -- FIFO: PHY -> FSM.

  u_header_out_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => header_out_vector_t'length,
      ADDRESS_WIDTH_G => PHY_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_phy_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => header_out_ctrl_s.wr_req,
      rd_req_i     => header_out_ctrl_s.rd_req,
      write_data_i => header_out_wr_s,
      read_data_o  => header_out_rd_s,
      wr_full_o    => header_out_ctrl_s.wr_full,
      rd_empty_o   => header_out_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  u_payload_out_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => phy_payload_word_t'length,
      ADDRESS_WIDTH_G => PHY_PAYLOAD_OUT_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_ni,
      wr_clk_i     => clk_phy_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => payload_out_ctrl_s.wr_req,
      rd_req_i     => payload_out_ctrl_s.rd_req,
      write_data_i => payload_out_wr_s,
      read_data_o  => payload_out_rd_s,
      wr_full_o    => payload_out_ctrl_s.wr_full,
      rd_empty_o   => payload_out_ctrl_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );
end architecture rtl;
