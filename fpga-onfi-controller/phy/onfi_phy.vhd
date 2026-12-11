library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity onfi_phy is
  generic (
    G_FIFO_HDR_WIDTH   : positive := 64;
    G_FIFO_HDR_DEPTH   : positive := 64;
    G_FIFO_DATA_WIDTH  : positive := 64;
    G_FIFO_DATA_DEPTH  : positive := 1024;
    G_RB_TIMEOUT_CYCLES : positive := 625000
  );
  port (
    clk_50m_i : in  std_logic;
    clk_fsm_i : in  std_logic;
    rst_ni    : in  std_logic;
    pll_locked_o : out std_logic;

    hdr_in_wr_data_i     : in  std_logic_vector(63 downto 0);
    hdr_in_wr_en_i       : in  std_logic;
    hdr_in_full_o        : out std_logic;
    payload_in_wr_data_i : in  std_logic_vector(63 downto 0);
    payload_in_wr_en_i   : in  std_logic;
    payload_in_full_o    : out std_logic;
    hdr_out_rd_data_o    : out std_logic_vector(63 downto 0);
    hdr_out_rd_en_i      : in  std_logic;
    hdr_out_empty_o      : out std_logic;
    rdata_rd_data_o      : out std_logic_vector(63 downto 0);
    rdata_rd_en_i        : in  std_logic;
    rdata_empty_o        : out std_logic;

    ce_n_o : out std_logic;
    cle_o  : out std_logic;
    ale_o  : out std_logic;
    we_n_o : out std_logic;
    re_n_o : out std_logic;
    dq_io  : inout std_logic_vector(7 downto 0);
    dqs_io : inout std_logic_vector(0 downto 0);
    rb_n_i : in  std_logic;
    wp_n_o : out std_logic
  );
end entity;

architecture rtl of onfi_phy is

  signal pll_areset_s   : std_logic;
  signal clk_logic_s    : std_logic;
  signal clk_onfi_s     : std_logic;
  signal clk_onfi_90_s  : std_logic;
  signal pll_locked_s   : std_logic;

  signal hdr_in_rd_data_s   : std_logic_vector(63 downto 0);
  signal hdr_in_rd_en_s     : std_logic;
  signal hdr_in_empty_s     : std_logic;
  signal payload_in_rd_data_s : std_logic_vector(63 downto 0);
  signal payload_in_rd_en_s : std_logic;
  signal payload_in_empty_s : std_logic;
  signal hdr_out_wr_data_s  : std_logic_vector(63 downto 0);
  signal hdr_out_wr_en_s    : std_logic;
  signal hdr_out_full_s     : std_logic;
  signal rdata_wr_data_s    : std_logic_vector(63 downto 0);
  signal rdata_wr_en_s      : std_logic;
  signal rdata_full_s       : std_logic;

  signal byte_data_s      : byte_t;
  signal byte_valid_s     : std_logic;
  signal byte_ready_s     : std_logic;
  signal wr_byte_data_s   : byte_t;
  signal wr_byte_valid_s  : std_logic;
  signal wr_byte_ready_s  : std_logic;
  signal wr_flush_s       : std_logic;
  signal wr_flush_ack_s   : std_logic;
  signal wr_clear_s       : std_logic;
  signal wr_bytes_written_s : std_logic_vector(15 downto 0);

  signal cycle_req_s       : onfi_cycle_req_t;
  signal cycle_req_async_s : onfi_cycle_req_t;
  signal cycle_req_sync_s  : onfi_cycle_req_t;
  signal cycle_rsp_s       : onfi_cycle_rsp_t;
  signal cycle_rsp_async_s : onfi_cycle_rsp_t;
  signal cycle_rsp_sync_s  : onfi_cycle_rsp_t;

  signal bus_async_s : onfi_bus_async_t;
  signal bus_sync_s  : onfi_bus_sync_t;

  signal mode_ss_s      : std_logic;
  signal mode_busy_s    : std_logic;
  signal mode_done_s    : std_logic;
  signal mode_req_s     : onfi_mode_t;
  signal mode_req_valid_s : std_logic;
  signal ce_n_s         : std_logic;
  signal clk_en_s       : std_logic;
  signal dqs_high_s     : std_logic;

  signal rb_start_s    : std_logic;
  signal rb_ready_s    : std_logic;
  signal rb_timeout_s  : std_logic;
  signal rb_n_buf_s    : std_logic;

  signal dq_in_h_s  : byte_t;
  signal dq_in_l_s  : byte_t;
  signal dqs_in_s   : std_logic;

begin

  pll_locked_o <= pll_locked_s;
  pll_areset_s <= not rst_ni;

  clkgen_inst : entity work.onfi_clkgen
    port map (
      clk_50m_i     => clk_50m_i,
      areset_i      => pll_areset_s,
      clk_logic_o   => clk_logic_s,
      clk_onfi_o    => clk_onfi_s,
      clk_onfi_90_o => clk_onfi_90_s,
      locked_o      => pll_locked_s
    );

  fifo_if_inst : entity work.onfi_fifo_if
    generic map (
      G_HDR_WIDTH  => G_FIFO_HDR_WIDTH,
      G_HDR_DEPTH  => G_FIFO_HDR_DEPTH,
      G_DATA_WIDTH => G_FIFO_DATA_WIDTH,
      G_DATA_DEPTH => G_FIFO_DATA_DEPTH
    )
    port map (
      nRst_i      => rst_ni,
      clk_fsm_i   => clk_fsm_i,
      clk_logic_i => clk_logic_s,

      hdr_in_wr_data_i     => hdr_in_wr_data_i,
      hdr_in_wr_en_i       => hdr_in_wr_en_i,
      hdr_in_full_o        => hdr_in_full_o,
      payload_in_wr_data_i => payload_in_wr_data_i,
      payload_in_wr_en_i   => payload_in_wr_en_i,
      payload_in_full_o    => payload_in_full_o,
      hdr_out_rd_data_o    => hdr_out_rd_data_o,
      hdr_out_rd_en_i      => hdr_out_rd_en_i,
      hdr_out_empty_o      => hdr_out_empty_o,
      rdata_rd_data_o      => rdata_rd_data_o,
      rdata_rd_en_i        => rdata_rd_en_i,
      rdata_empty_o        => rdata_empty_o,

      hdr_in_rd_data_o     => hdr_in_rd_data_s,
      hdr_in_rd_en_i       => hdr_in_rd_en_s,
      hdr_in_empty_o       => hdr_in_empty_s,
      payload_in_rd_data_o => payload_in_rd_data_s,
      payload_in_rd_en_i   => payload_in_rd_en_s,
      payload_in_empty_o   => payload_in_empty_s,
      hdr_out_wr_data_i    => hdr_out_wr_data_s,
      hdr_out_wr_en_i      => hdr_out_wr_en_s,
      hdr_out_full_o       => hdr_out_full_s,
      rdata_wr_data_i      => rdata_wr_data_s,
      rdata_wr_en_i        => rdata_wr_en_s,
      rdata_full_o         => rdata_full_s
    );

  reader_inst : entity work.payload_reader
    generic map (
      G_WIDTH => G_FIFO_DATA_WIDTH
    )
    port map (
      clk_i        => clk_logic_s,
      rst_ni       => rst_ni,
      fifo_data_i  => payload_in_rd_data_s,
      fifo_empty_i => payload_in_empty_s,
      fifo_rd_en_o => payload_in_rd_en_s,
      byte_data_o  => byte_data_s,
      byte_valid_o => byte_valid_s,
      byte_ready_i => byte_ready_s
    );

  writer_inst : entity work.payload_writer
    generic map (
      G_WIDTH => G_FIFO_DATA_WIDTH
    )
    port map (
      clk_i           => clk_logic_s,
      rst_ni          => rst_ni,
      byte_data_i     => wr_byte_data_s,
      byte_valid_i    => wr_byte_valid_s,
      byte_ready_o    => wr_byte_ready_s,
      flush_i         => wr_flush_s,
      flush_ack_o     => wr_flush_ack_s,
      clear_i         => wr_clear_s,
      fifo_data_o     => rdata_wr_data_s,
      fifo_wr_en_o    => rdata_wr_en_s,
      fifo_full_i     => rdata_full_s,
      bytes_written_o => wr_bytes_written_s
    );

  cycle_async_inst : entity work.cycle_async
    port map (
      clk_i   => clk_logic_s,
      rst_ni  => rst_ni,
      req_i   => cycle_req_async_s,
      rsp_o   => cycle_rsp_async_s,
      bus_o   => bus_async_s,
      dq_in_i => dq_in_h_s
    );

  cycle_sync_inst : entity work.cycle_sync
    port map (
      clk_i   => clk_logic_s,
      rst_ni  => rst_ni,
      req_i   => cycle_req_sync_s,
      rsp_o   => cycle_rsp_sync_s,
      bus_o   => bus_sync_s,
      dq_in_i => dq_in_h_s,
      dqs_in_i => dqs_in_s
    );

  mode_ctrl_inst : entity work.mode_ctrl
    port map (
      clk_i            => clk_logic_s,
      rst_ni           => rst_ni,
      mode_req_i       => mode_req_s,
      mode_req_valid_i => mode_req_valid_s,
      mode_ss_o        => mode_ss_s,
      mode_busy_o      => mode_busy_s,
      mode_done_o      => mode_done_s,
      ce_n_o           => ce_n_s,
      clk_en_o         => clk_en_s,
      dqs_high_o       => dqs_high_s
    );

  rb_wait_inst : entity work.rb_wait
    generic map (
      G_TIMEOUT_CYCLES => G_RB_TIMEOUT_CYCLES
    )
    port map (
      clk_i     => clk_logic_s,
      rst_ni    => rst_ni,
      start_i   => rb_start_s,
      rb_n_i    => rb_n_buf_s,
      busy_o    => open,
      ready_o   => rb_ready_s,
      timeout_o => rb_timeout_s
    );

  fsm_inst : entity work.phy_fsm
    port map (
      clk_i  => clk_logic_s,
      rst_ni => rst_ni,

      hdr_in_data_i  => hdr_in_rd_data_s,
      hdr_in_empty_i => hdr_in_empty_s,
      hdr_in_rd_en_o => hdr_in_rd_en_s,

      byte_data_i  => byte_data_s,
      byte_valid_i => byte_valid_s,
      byte_ready_o => byte_ready_s,

      wr_byte_data_o  => wr_byte_data_s,
      wr_byte_valid_o => wr_byte_valid_s,
      wr_byte_ready_i => wr_byte_ready_s,
      wr_flush_o      => wr_flush_s,
      wr_flush_ack_i  => wr_flush_ack_s,
      wr_clear_o      => wr_clear_s,
      wr_bytes_written_i => wr_bytes_written_s,

      cycle_req_o => cycle_req_s,
      cycle_rsp_i => cycle_rsp_s,

      mode_ss_i        => mode_ss_s,
      mode_req_o       => mode_req_s,
      mode_req_valid_o => mode_req_valid_s,
      mode_busy_i      => mode_busy_s,
      mode_done_i      => mode_done_s,

      rb_start_o   => rb_start_s,
      rb_ready_i   => rb_ready_s,
      rb_timeout_i => rb_timeout_s,

      hdr_out_data_o  => hdr_out_wr_data_s,
      hdr_out_wr_en_o => hdr_out_wr_en_s,
      hdr_out_full_i  => hdr_out_full_s
    );

  onfi_io_inst : entity work.onfi_io
    port map (
      clk_logic_i   => clk_logic_s,
      clk_onfi_i    => clk_onfi_s,
      clk_onfi_90_i => clk_onfi_90_s,
      rst_ni        => rst_ni,
      mode_ss_i     => mode_ss_s,
      ce_n_i        => ce_n_s,
      wp_n_i        => '1',
      dqs_high_i    => dqs_high_s,
      bus_async_i   => bus_async_s,
      bus_sync_i    => bus_sync_s,
      ce_n_o        => ce_n_o,
      wp_n_o        => wp_n_o,
      cle_o         => cle_o,
      ale_o         => ale_o,
      we_n_o        => we_n_o,
      re_n_o        => re_n_o,
      dq_pad        => dq_io,
      dqs_pad       => dqs_io,
      rb_n_i        => rb_n_i,
      rb_n_o        => rb_n_buf_s,
      dq_in_h_o     => dq_in_h_s,
      dq_in_l_o     => dq_in_l_s,
      dqs_in_o      => dqs_in_s
    );

  -- Route the cycle request to the active engine.
  cycle_req_async_s.kind   <= cycle_req_s.kind;
  cycle_req_async_s.data   <= cycle_req_s.data;
  cycle_req_async_s.repeat <= cycle_req_s.repeat;
  cycle_req_async_s.start  <= cycle_req_s.start and not mode_ss_s;

  cycle_req_sync_s.kind   <= cycle_req_s.kind;
  cycle_req_sync_s.data   <= cycle_req_s.data;
  cycle_req_sync_s.repeat <= cycle_req_s.repeat;
  cycle_req_sync_s.start  <= cycle_req_s.start and mode_ss_s;

  cycle_rsp_s <= cycle_rsp_async_s when mode_ss_s = '0' else cycle_rsp_sync_s;

end architecture;
