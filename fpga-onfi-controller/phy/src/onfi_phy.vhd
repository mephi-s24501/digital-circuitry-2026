library ieee;
use ieee.std_logic_1164.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- Clock and FIFO-side ports connect to the top-level integration/build flow.
-- PLL/clock generation and the four FIFO IPs are instantiated outside PHY;
-- this module contains neither PLL nor FIFO IP.
entity OnfiPhy is
  generic (
    -- Переопределяется только в тестах, чтобы сократить ожидание таймаута
    -- R/B#; в интеграции используется RB_TIMEOUT_CYCLES_C.
    RB_TIMEOUT_CYCLES_G : positive := RB_TIMEOUT_CYCLES_C;
    -- Предел длины чтения задаётся интеграцией по ёмкости RDATA.
    MAX_READ_BYTES_G    : positive := 4096
  );
  port (
    clk_logic_i    : in  std_logic;
    clk_logic_90_i : in  std_logic;
    rst_ni         : in  std_logic;

    -- PHY-side of the external FIFOs (FIFOs are instantiated at top level).
    hdr_in_rd_data_i     : in  std_logic_vector(127 downto 0);
    hdr_in_rd_en_o       : out std_logic;
    hdr_in_empty_i       : in  std_logic;
    payload_in_rd_data_i : in  std_logic_vector(63 downto 0);
    payload_in_rd_en_o   : out std_logic;
    payload_in_empty_i   : in  std_logic;
    hdr_out_wr_data_o    : out std_logic_vector(63 downto 0);
    hdr_out_wr_en_o      : out std_logic;
    hdr_out_full_i       : in  std_logic;
    rdata_wr_data_o      : out std_logic_vector(63 downto 0);
    rdata_wr_en_o        : out std_logic;
    rdata_full_i         : in  std_logic;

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

architecture rtl of OnfiPhy is

  signal reset_sync_sr_r   : std_logic_vector(1 downto 0) := (others => '0');
  signal core_reset_n_s : std_logic;

  signal clk_en_s        : std_logic;

  signal hdr_out_wr_data_s : std_logic_vector(63 downto 0) := (others => '0');
  signal hdr_out_wr_en_s   : std_logic;
  signal rdata_wr_data_s   : std_logic_vector(63 downto 0) := (others => '0');
  signal rdata_wr_en_s     : std_logic;

  signal payload_start_s : std_logic;
  signal payload_count_s : std_logic_vector(16 downto 0) := (others => '0');
  signal reader_data0_s         : byte_t;
  signal reader_data1_s         : byte_t;
  signal reader_byte_valid_s    : std_logic;
  signal reader_pair_valid_s    : std_logic;
  signal reader_byte_ready_s    : std_logic;
  signal reader_byte_ready_mux_s : std_logic;
  signal reader_pair_ready_mux_s : std_logic;
  signal din_byte_ready_s       : std_logic;
  signal din_pair_ready_s       : std_logic;
  signal sync_din_active_s      : std_logic;

  signal wr_data0_s       : byte_t;
  signal wr_data1_s       : byte_t;
  signal wr_byte_valid_s  : std_logic;
  signal wr_pair_valid_s  : std_logic;
  signal wr_byte_ready_s  : std_logic;
  signal wr_pair_ready_s  : std_logic;
  signal wr_flush_s      : std_logic;
  signal wr_flush_ack_s  : std_logic;
  signal wr_clear_s      : std_logic;
  signal wr_bytes_written_s : std_logic_vector(15 downto 0) := (others => '0');

  signal cycle_req_s       : onfi_cycle_req_t;
  signal cycle_req_async_s : onfi_cycle_req_t;
  signal cycle_req_sync_s  : onfi_cycle_req_t;
  signal cycle_rsp_s       : onfi_cycle_rsp_t;
  signal cycle_rsp_async_s : onfi_cycle_rsp_t;
  signal cycle_rsp_sync_s  : onfi_cycle_rsp_t;

  signal cycle_wr_data_s        : byte_t;
  signal cycle_wr_valid_s       : std_logic;
  signal cycle_wr_ready_s       : std_logic;
  signal cycle_wr_ready_async_s : std_logic;
  signal cycle_wr_ready_sync_s  : std_logic;
  signal cycle_rd_data_async_s       : byte_t;
  signal cycle_rd_valid_async_s      : std_logic;
  signal cycle_rd_ready_async_s      : std_logic;
  signal cycle_rd_data0_sync_s       : byte_t;
  signal cycle_rd_data1_sync_s       : byte_t;
  signal cycle_rd_byte_valid_sync_s  : std_logic;
  signal cycle_rd_pair_valid_sync_s  : std_logic;
  signal cycle_rd_byte_ready_sync_s  : std_logic;
  signal cycle_rd_pair_ready_sync_s  : std_logic;

  signal cmd_data_s : byte_t;
  signal cmd_data_valid_s : std_logic;

  signal bus_async_s : onfi_bus_async_t;
  signal bus_sync_s  : onfi_bus_sync_t;

  signal mode_ss_s        : std_logic;
  signal mode_ready_s     : std_logic;
  signal mode_done_s      : std_logic;
  signal mode_req_s       : onfi_mode_t;
  signal mode_req_valid_s : std_logic;
  signal ce_n_s           : std_logic;
  signal hdr_in_empty_s   : std_logic;

  signal rb_arm_s     : std_logic;
  signal rb_start_s   : std_logic;
  signal rb_ready_s   : std_logic;
  signal rb_timeout_s : std_logic;
  signal rb_n_buf_s   : std_logic;

  signal dq_in_h_s  : byte_t;
  signal dq_in_l_s  : byte_t;

begin

  -- Ширина слов внешних FIFO фиксирована (64 бита).

  -- Reset release synchronized to clk_logic.
  reset_sync : process (clk_logic_i, rst_ni)
  begin
    if rst_ni = '0' then
      reset_sync_sr_r <= (others => '0');
    elsif rising_edge(clk_logic_i) then
      reset_sync_sr_r <= reset_sync_sr_r(0) & '1';
    end if;
  end process reset_sync;
  core_reset_n_s <= reset_sync_sr_r(1);

  hdr_out_wr_data_o <= hdr_out_wr_data_s;
  hdr_out_wr_en_o   <= hdr_out_wr_en_s;
  rdata_wr_data_o   <= rdata_wr_data_s;
  rdata_wr_en_o     <= rdata_wr_en_s;

  -- Первое слово остаётся в FIFO до выдержки CE# после общего сброса.
  hdr_in_empty_s <= hdr_in_empty_i or not mode_ready_s;

  -- Active cycle engine request / response mux.
  cycle_req_async_s.kind     <= cycle_req_s.kind;
  cycle_req_async_s.start    <= cycle_req_s.start and not mode_ss_s;
  cycle_req_async_s.len      <= cycle_req_s.len;
  cycle_req_async_s.delay_ns <= cycle_req_s.delay_ns;
  cycle_req_async_s.repeat   <= cycle_req_s.repeat;

  cycle_req_sync_s.kind     <= cycle_req_s.kind;
  cycle_req_sync_s.start    <= cycle_req_s.start and mode_ss_s;
  cycle_req_sync_s.len      <= cycle_req_s.len;
  cycle_req_sync_s.delay_ns <= cycle_req_s.delay_ns;
  cycle_req_sync_s.repeat   <= cycle_req_s.repeat;

  cycle_rsp_s <= cycle_rsp_async_s when mode_ss_s = '0' else cycle_rsp_sync_s;

  -- TX stream: CMD/ADDR идут из хедера через PhyFsm, async DIN — из
  -- PayloadReader побайтно, sync DIN — парой байт за такт.
  cycle_wr_ready_s <= cycle_wr_ready_async_s when mode_ss_s = '0'
    else cycle_wr_ready_sync_s;
  cycle_wr_data_s <= cmd_data_s when cmd_data_valid_s = '1'
    else reader_data0_s;
  cycle_wr_valid_s <= '1' when cmd_data_valid_s = '1'
    else reader_byte_valid_s when cmd_data_valid_s = '0' and
      mode_ss_s = '0' and cycle_req_s.kind = CYCLE_DIN
    else '0';
  reader_byte_ready_s <= cycle_wr_ready_s when cmd_data_valid_s = '0' and
    mode_ss_s = '0' and cycle_req_s.kind = CYCLE_DIN else '0';

  sync_din_active_s <= '1' when (mode_ss_s = '1' and
                                 cycle_req_s.kind = CYCLE_DIN) else '0';
  reader_byte_ready_mux_s <= din_byte_ready_s when sync_din_active_s = '1'
    else reader_byte_ready_s;
  reader_pair_ready_mux_s <= din_pair_ready_s when sync_din_active_s = '1'
    else '0';

  -- RX stream: async идёт одним байтом, sync DOUT — парой/байтом.
  wr_data0_s <= cycle_rd_data_async_s when mode_ss_s = '0'
    else cycle_rd_data0_sync_s;
  wr_data1_s <= cycle_rd_data_async_s when mode_ss_s = '0'
    else cycle_rd_data1_sync_s;
  wr_byte_valid_s <= cycle_rd_valid_async_s when mode_ss_s = '0'
    else cycle_rd_byte_valid_sync_s;
  wr_pair_valid_s <= '0' when mode_ss_s = '0'
    else cycle_rd_pair_valid_sync_s;
  cycle_rd_ready_async_s     <= wr_byte_ready_s when mode_ss_s = '0' else '0';
  cycle_rd_byte_ready_sync_s <= wr_byte_ready_s when mode_ss_s = '1' else '0';
  cycle_rd_pair_ready_sync_s <= wr_pair_ready_s when mode_ss_s = '1' else '0';

  reader_inst : entity work.PayloadReader
    generic map (WIDTH_G => 64)
    port map (
      clk_i        => clk_logic_i,
      rst_ni       => core_reset_n_s,
      start_i      => payload_start_s,
      byte_count_i => payload_count_s,
      fifo_data_i  => payload_in_rd_data_i,
      fifo_empty_i => payload_in_empty_i,
      fifo_rd_en_o => payload_in_rd_en_o,
      data0_o       => reader_data0_s,
      data1_o       => reader_data1_s,
      byte_valid_o  => reader_byte_valid_s,
      pair_valid_o  => reader_pair_valid_s,
      byte_ready_i  => reader_byte_ready_mux_s,
      pair_ready_i  => reader_pair_ready_mux_s
    );

  writer_inst : entity work.PayloadWriter
    generic map (WIDTH_G => 64)
    port map (
      clk_i           => clk_logic_i,
      rst_ni          => core_reset_n_s,
      data0_i         => wr_data0_s,
      data1_i         => wr_data1_s,
      byte_valid_i    => wr_byte_valid_s,
      pair_valid_i    => wr_pair_valid_s,
      byte_ready_o    => wr_byte_ready_s,
      pair_ready_o    => wr_pair_ready_s,
      flush_i         => wr_flush_s,
      flush_ack_o     => wr_flush_ack_s,
      clear_i         => wr_clear_s,
      fifo_data_o     => rdata_wr_data_s,
      fifo_wr_en_o    => rdata_wr_en_s,
      fifo_full_i     => rdata_full_i,
      bytes_written_o => wr_bytes_written_s
    );

  cycle_async_inst : entity work.CycleAsync
    port map (
      clk_i      => clk_logic_i,
      rst_ni     => core_reset_n_s,
      req_i      => cycle_req_async_s,
      rsp_o      => cycle_rsp_async_s,
      bus_o      => bus_async_s,
      wr_byte_data_i  => cycle_wr_data_s,
      wr_byte_valid_i => cycle_wr_valid_s,
      wr_byte_ready_o => cycle_wr_ready_async_s,
      rd_byte_data_o  => cycle_rd_data_async_s,
      rd_byte_valid_o => cycle_rd_valid_async_s,
      rd_byte_ready_i => cycle_rd_ready_async_s,
      dq_in_i    => dq_in_h_s
    );

  cycle_sync_inst : entity work.CycleSync
    port map (
      clk_i      => clk_logic_i,
      rst_ni     => core_reset_n_s,
      req_i      => cycle_req_sync_s,
      rsp_o      => cycle_rsp_sync_s,
      bus_o      => bus_sync_s,
      wr_byte_data_i  => cycle_wr_data_s,
      wr_byte_valid_i => cycle_wr_valid_s,
      wr_byte_ready_o => cycle_wr_ready_sync_s,
      din_data0_i      => reader_data0_s,
      din_data1_i      => reader_data1_s,
      din_byte_valid_i => reader_byte_valid_s,
      din_pair_valid_i => reader_pair_valid_s,
      din_byte_ready_o => din_byte_ready_s,
      din_pair_ready_o => din_pair_ready_s,
      dout_data0_o      => cycle_rd_data0_sync_s,
      dout_data1_o      => cycle_rd_data1_sync_s,
      dout_byte_valid_o => cycle_rd_byte_valid_sync_s,
      dout_pair_valid_o => cycle_rd_pair_valid_sync_s,
      dout_byte_ready_i => cycle_rd_byte_ready_sync_s,
      dout_pair_ready_i => cycle_rd_pair_ready_sync_s,
      dq_in_h_i  => dq_in_h_s,
      dq_in_l_i  => dq_in_l_s
    );

  mode_ctrl_inst : entity work.ModeCtrl
    port map (
      clk_i            => clk_logic_i,
      rst_ni           => core_reset_n_s,
      mode_req_i       => mode_req_s,
      mode_req_valid_i => mode_req_valid_s,
      mode_ss_o        => mode_ss_s,
      mode_done_o      => mode_done_s,
      mode_ready_o     => mode_ready_s,
      ce_n_o           => ce_n_s,
      clk_en_o         => clk_en_s
    );

  rb_wait_inst : entity work.RbWait
    generic map (
      TIMEOUT_CYCLES_G => RB_TIMEOUT_CYCLES_G
    )
    port map (
      clk_i     => clk_logic_i,
      rst_ni    => core_reset_n_s,
      arm_i     => rb_arm_s,
      start_i   => rb_start_s,
      rb_n_i    => rb_n_buf_s,
      busy_o    => open,
      ready_o   => rb_ready_s,
      timeout_o => rb_timeout_s
    );

  fsm_inst : entity work.PhyFsm
    generic map (
      MAX_READ_BYTES_G => MAX_READ_BYTES_G
    )
    port map (
      clk_i  => clk_logic_i,
      rst_ni => core_reset_n_s,

      hdr_in_data_i  => hdr_in_rd_data_i,
      hdr_in_empty_i => hdr_in_empty_s,
      hdr_in_rd_en_o => hdr_in_rd_en_o,

      payload_start_o => payload_start_s,
      payload_count_o => payload_count_s,
      cmd_data_o       => cmd_data_s,
      cmd_data_valid_o => cmd_data_valid_s,
      cmd_data_ready_i => cycle_wr_ready_s,

      cycle_req_o => cycle_req_s,
      cycle_rsp_i => cycle_rsp_s,

      wr_flush_o         => wr_flush_s,
      wr_flush_ack_i     => wr_flush_ack_s,
      wr_clear_o         => wr_clear_s,
      wr_bytes_written_i => wr_bytes_written_s,

      mode_ss_i        => mode_ss_s,
      mode_req_o       => mode_req_s,
      mode_req_valid_o => mode_req_valid_s,
      mode_done_i      => mode_done_s,

      rb_arm_o     => rb_arm_s,
      rb_start_o   => rb_start_s,
      rb_ready_i   => rb_ready_s,
      rb_timeout_i => rb_timeout_s,

      hdr_out_data_o  => hdr_out_wr_data_s,
      hdr_out_wr_en_o => hdr_out_wr_en_s,
      hdr_out_full_i  => hdr_out_full_i
    );

  onfi_io_inst : entity work.OnfiIo
    port map (
      clk_logic_i    => clk_logic_i,
      clk_logic_90_i => clk_logic_90_i,
      rst_ni         => core_reset_n_s,
      clk_en_i       => clk_en_s,
      mode_ss_i      => mode_ss_s,
      ce_n_i        => ce_n_s,
      wp_n_i        => '1',
      bus_async_i   => bus_async_s,
      bus_sync_i    => bus_sync_s,
      ce_n_o        => ce_n_o,
      wp_n_o        => wp_n_o,
      cle_o         => cle_o,
      ale_o         => ale_o,
      we_n_o        => we_n_o,
      re_n_o        => re_n_o,
      dq_io         => dq_io,
      dqs_io        => dqs_io,
      rb_n_i        => rb_n_i,
      rb_n_o        => rb_n_buf_s,
      dq_in_h_o     => dq_in_h_s,
      dq_in_l_o     => dq_in_l_s
    );

end architecture;
