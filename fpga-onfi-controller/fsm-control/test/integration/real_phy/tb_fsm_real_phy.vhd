library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.header_in_vector_t;

-- Стенд выводит пины PHY для подачи и проверки тестовых сигналов.
entity tb_fsm_real_phy is
  port (
    nand_ce_n_o : out std_logic;
    nand_cle_o : out std_logic;
    nand_ale_o : out std_logic;
    nand_we_n_o : out std_logic;
    nand_re_n_o : out std_logic;
    nand_wp_n_o : out std_logic;
    nand_rb_n_i : in std_logic;
    nand_dq_io : inout std_logic_vector(7 downto 0);
    nand_dqs_io : inout std_logic_vector(0 downto 0)
  );
end entity tb_fsm_real_phy;

architecture sim of tb_fsm_real_phy is
  subtype word_t is std_logic_vector(63 downto 0);
  subtype id_t is std_logic_vector(15 downto 0);
  subtype byte_t is std_logic_vector(7 downto 0);
  type words_t is array (natural range <>) of word_t;
  type counts_t is array (natural range <>) of std_logic_vector(10 downto 0);
  constant REQUEST_HEADER_C : natural := 0;
  constant REQUEST_DATA_FIFO_C   : natural := 1;
  constant SLAVE_ERROR_C    : natural := 2;
  constant RESPONSE_HDR_C   : natural := 3;
  constant RESPONSE_DATA_C  : natural := 4;
  constant FSM_ERROR_C      : natural := 5;
  constant CLOCK_PERIOD_C   : time := 10 ns;
  constant OK_WORD_1_C      : word_t := x"00000000FFFF0000";
  constant ERR_WORD_1_C     : word_t := x"00000000FFFF0003";

  function fifo_address_bits(queue_index : natural) return positive is
  begin
    if queue_index = REQUEST_DATA_FIFO_C or queue_index = RESPONSE_DATA_C then
      return 7;
    end if;
    return 2;
  end function fifo_address_bits;

  signal slave_clk_s : std_logic := '0';
  signal fsm_clk_s : std_logic := '0';
  signal master_clk_s : std_logic := '0';
  signal rst_n_s : std_logic := '0';
  signal input_s : word_t := (others => '0');
  signal in_valid_s : std_logic := '0';
  signal in_sop_s : std_logic := '0';
  signal in_eop_s : std_logic := '0';
  signal in_ready_s : std_logic;
  signal output_s : word_t;
  signal out_valid_s : std_logic;
  signal out_ready_s : std_logic := '0';
  signal out_sop_s : std_logic;
  signal out_eop_s : std_logic;
  signal fifo_in_s : words_t(0 to 5);
  signal fifo_out_s : words_t(0 to 5);
  signal fifo_write_s : std_logic_vector(0 to 5);
  signal fifo_read_s : std_logic_vector(0 to 5);
  signal fifo_full_s : std_logic_vector(0 to 5);
  signal fifo_empty_s : std_logic_vector(0 to 5);
  signal fifo_counts_s : counts_t(0 to 5);
  signal fifo_write_counts_s : counts_t(0 to 5);

  signal hdr_in_s : header_in_vector_t;
  signal hdr_in_wr_s : std_logic;
  signal payload_s : word_t;
  signal payload_wr_s : std_logic;
  signal hdr_out_q_s : word_t := (others => '0');
  signal hdr_out_empty_s : std_logic := '1';
  signal hdr_out_rd_s : std_logic;
  signal phy_data_q_s : word_t := (others => '0');
  signal phy_header_s : header_in_vector_t;
  signal phy_clk_90_s : std_logic := '0';
  signal phy_fifo_in_s : words_t(1 to 3);
  signal phy_fifo_out_s : words_t(1 to 3);
  signal phy_fifo_write_s : std_logic_vector(0 to 3);
  signal phy_fifo_read_s : std_logic_vector(0 to 3);
  signal phy_fifo_full_s : std_logic_vector(0 to 3);
  signal phy_fifo_empty_s : std_logic_vector(0 to 3);
  signal phy_data_empty_s : std_logic;
  signal phy_data_rd_s : std_logic;
begin
  slave_clk_s <= not slave_clk_s after 7 ns;
  fsm_clk_s <= not fsm_clk_s after CLOCK_PERIOD_C / 2;
  phy_clk_90_s <= transport fsm_clk_s after CLOCK_PERIOD_C / 4;
  master_clk_s <= not master_clk_s after 9 ns;
  phy_data_empty_s <= phy_fifo_empty_s(3);
  hdr_out_empty_s <= phy_fifo_empty_s(2);
  hdr_out_q_s <= phy_fifo_out_s(2);
  phy_data_q_s <= phy_fifo_out_s(3);
  phy_fifo_in_s(1) <= payload_s;
  phy_fifo_write_s(0) <= hdr_in_wr_s;
  phy_fifo_write_s(1) <= payload_wr_s;
  phy_fifo_read_s(2) <= hdr_out_rd_s;
  phy_fifo_read_s(3) <= phy_data_rd_s;

  slave : entity work.avalon_stream_input
    generic map (
      DATA_FIFO_ADDRESS_WIDTH_G => fifo_address_bits(REQUEST_DATA_FIFO_C),
      HDR_FIFO_ADDRESS_WIDTH_G => fifo_address_bits(REQUEST_HEADER_C),
      ERR_FIFO_ADDRESS_WIDTH_G => fifo_address_bits(SLAVE_ERROR_C)
    )
    port map (
      sys_clock_i => slave_clk_s,
      sys_reset_ni => rst_n_s,
      avl_st_data_i => input_s,
      avl_st_valid_i => in_valid_s,
      avl_st_start_of_packet_i => in_sop_s,
      avl_st_end_of_packet_i => in_eop_s,
      avl_st_ready_o => in_ready_s,
      data_fifo_full_i => fifo_full_s(REQUEST_DATA_FIFO_C),
      data_fifo_wr_usedw_i => fifo_write_counts_s(REQUEST_DATA_FIFO_C)(fifo_address_bits(REQUEST_DATA_FIFO_C) downto 0),
      data_fifo_write_data_o => fifo_in_s(REQUEST_DATA_FIFO_C),
      data_fifo_write_en_o => fifo_write_s(REQUEST_DATA_FIFO_C),
      hdr_fifo_wr_usedw_i => fifo_write_counts_s(REQUEST_HEADER_C)(fifo_address_bits(REQUEST_HEADER_C) downto 0),
      hdr_fifo_write_data_o => fifo_in_s(REQUEST_HEADER_C),
      hdr_fifo_write_en_o => fifo_write_s(REQUEST_HEADER_C),
      err_fifo_wr_usedw_i => fifo_write_counts_s(SLAVE_ERROR_C)(fifo_address_bits(SLAVE_ERROR_C) downto 0),
      err_fifo_write_data_o => fifo_in_s(SLAVE_ERROR_C),
      err_fifo_write_en_o => fifo_write_s(SLAVE_ERROR_C)
    );

  queues : for i in fifo_in_s'range generate
    -- Только очереди данных должны вмещать запрос максимальной длины целиком.
    constant ADDR_WIDTH_C : positive := fifo_address_bits(i);
    signal write_clk_s : std_logic;
    signal read_clk_s : std_logic;
    signal read_count_s : std_logic_vector(ADDR_WIDTH_C downto 0);
    signal write_count_s : std_logic_vector(ADDR_WIDTH_C downto 0);
  begin
    write_clk_s <= slave_clk_s when i <= SLAVE_ERROR_C else fsm_clk_s;
    read_clk_s <= fsm_clk_s when i <= REQUEST_DATA_FIFO_C else master_clk_s;
    fifo_counts_s(i) <= (10 downto ADDR_WIDTH_C + 1 => '0') & read_count_s;
    fifo_write_counts_s(i) <= (10 downto ADDR_WIDTH_C + 1 => '0') & write_count_s;
    queue : entity work.async_fifo
      generic map (
        DATA_WIDTH_G => 64,
        ADDRESS_WIDTH_G => ADDR_WIDTH_C
      )
      port map (
        nrst_i => rst_n_s,
        wr_clk_i => write_clk_s,
        rd_clk_i => read_clk_s,
        wr_req_i => fifo_write_s(i),
        rd_req_i => fifo_read_s(i),
        write_data_i => fifo_in_s(i),
        read_data_o => fifo_out_s(i),
        wr_full_o => fifo_full_s(i),
        rd_empty_o => fifo_empty_s(i),
        wr_usedw_o => write_count_s,
        rd_usedw_o => read_count_s
      );
  end generate queues;

  dut : entity work.onfi_fsm_control
    generic map (
      ENABLE_READ_PARAM_PAGE_G => false,
      PAGE_DATA_BYTES_G => 2048,
      PAGES_PER_BLOCK_G => 64,
      BLOCKS_PER_LUN_G => 1024,
      COL_CYCLES_G => 2,
      ROW_CYCLES_G => 3,
      MAX_DATA_BYTES_G => 1024,
      HDR_OUT_WAIT_CYCLES_G => 6000000,
      RDATA_WAIT_CYCLES_G => 1000000
    )
    port map (
      clk_i => fsm_clk_s,
      rst_ni => rst_n_s,
      req_hdr_data_i => fifo_out_s(REQUEST_HEADER_C),
      req_hdr_empty_i => fifo_empty_s(REQUEST_HEADER_C),
      req_hdr_rd_en_o => fifo_read_s(REQUEST_HEADER_C),
      req_wdata_data_i => fifo_out_s(REQUEST_DATA_FIFO_C),
      req_wdata_empty_i => fifo_empty_s(REQUEST_DATA_FIFO_C),
      req_wdata_rd_en_o => fifo_read_s(REQUEST_DATA_FIFO_C),
      hdr_in_data_o => hdr_in_s,
      hdr_in_full_i => phy_fifo_full_s(0),
      hdr_in_wr_en_o => hdr_in_wr_s,
      payload_in_data_o => payload_s,
      payload_in_full_i => phy_fifo_full_s(1),
      payload_in_wr_en_o => payload_wr_s,
      hdr_out_data_i => hdr_out_q_s,
      hdr_out_empty_i => hdr_out_empty_s,
      hdr_out_rd_en_o => hdr_out_rd_s,
      rdata_data_i => phy_data_q_s,
      rdata_empty_i => phy_data_empty_s,
      rdata_rd_en_o => phy_data_rd_s,
      resp_hdr_data_o => fifo_in_s(RESPONSE_HDR_C),
      resp_hdr_full_i => fifo_full_s(RESPONSE_HDR_C),
      resp_hdr_wr_en_o => fifo_write_s(RESPONSE_HDR_C),
      resp_rdata_data_o => fifo_in_s(RESPONSE_DATA_C),
      resp_rdata_full_i => fifo_full_s(RESPONSE_DATA_C),
      resp_rdata_wr_en_o => fifo_write_s(RESPONSE_DATA_C),
      resp_err_data_o => fifo_in_s(FSM_ERROR_C),
      resp_err_full_i => fifo_full_s(FSM_ERROR_C),
      resp_err_wr_en_o => fifo_write_s(FSM_ERROR_C)
    );

  master : entity work.avalon_stream_master
    generic map (
      HEADER_FIFO_ADDRESS_WIDTH_G => 10,
      DATA_FIFO_ADDRESS_WIDTH_G => 10
    )
    port map (
      clk_i => master_clk_s,
      rst_ni => rst_n_s,
      hdr_fifo_data_i => fifo_out_s(RESPONSE_HDR_C),
      hdr_fifo_empty_i => fifo_empty_s(RESPONSE_HDR_C),
      hdr_fifo_count_i => fifo_counts_s(RESPONSE_HDR_C),
      hdr_fifo_rd_en_o => fifo_read_s(RESPONSE_HDR_C),
      err_fifo_data_i => fifo_out_s(SLAVE_ERROR_C),
      err_fifo_empty_i => fifo_empty_s(SLAVE_ERROR_C),
      err_fifo_count_i => fifo_counts_s(SLAVE_ERROR_C),
      err_fifo_rd_en_o => fifo_read_s(SLAVE_ERROR_C),
      fsm_err_fifo_data_i => fifo_out_s(FSM_ERROR_C),
      fsm_err_fifo_empty_i => fifo_empty_s(FSM_ERROR_C),
      fsm_err_fifo_count_i => fifo_counts_s(FSM_ERROR_C),
      fsm_err_fifo_rd_en_o => fifo_read_s(FSM_ERROR_C),
      data_fifo_data_i => fifo_out_s(RESPONSE_DATA_C),
      data_fifo_empty_i => fifo_empty_s(RESPONSE_DATA_C),
      data_fifo_count_i => fifo_counts_s(RESPONSE_DATA_C),
      data_fifo_rd_en_o => fifo_read_s(RESPONSE_DATA_C),
      avlstm_dout_o => output_s,
      avlstm_valid_o => out_valid_s,
      avlstm_ready_i => out_ready_s,
      avlstm_sop_o => out_sop_s,
      avlstm_eop_o => out_eop_s
    );

  -- Очередь 128-битных дескрипторов FSM.
  phy_headers : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => header_in_vector_t'length,
      ADDRESS_WIDTH_G => 3
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => phy_fifo_write_s(0),
      rd_req_i => phy_fifo_read_s(0),
      write_data_i => hdr_in_s,
      read_data_o => phy_header_s,
      wr_full_o => phy_fifo_full_s(0),
      rd_empty_o => phy_fifo_empty_s(0),
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  phy_queues : for i in 1 to 3 generate
    function address_width(index_v : natural) return positive is
    begin
      if index_v = 2 then
        return 3;
      end if;
      return 10; -- Очередь PHY RDATA поддерживает до 8192 байтов.
    end function;
  begin
    q : entity work.async_fifo
      generic map (DATA_WIDTH_G => 64, ADDRESS_WIDTH_G => address_width(i))
      port map (
        nrst_i => rst_n_s,
        wr_clk_i => fsm_clk_s,
        rd_clk_i => fsm_clk_s,
        wr_req_i => phy_fifo_write_s(i),
        rd_req_i => phy_fifo_read_s(i),
        write_data_i => phy_fifo_in_s(i),
        read_data_o => phy_fifo_out_s(i),
        wr_full_o => phy_fifo_full_s(i),
        rd_empty_o => phy_fifo_empty_s(i),
        wr_usedw_o => open,
        rd_usedw_o => open
      );
  end generate;

  phy : entity work.OnfiPhy
    port map (
      clk_logic_i => fsm_clk_s,
      clk_logic_90_i => phy_clk_90_s,
      rst_ni => rst_n_s,
      hdr_in_rd_data_i => phy_header_s,
      hdr_in_rd_en_o => phy_fifo_read_s(0),
      hdr_in_empty_i => phy_fifo_empty_s(0),
      payload_in_rd_data_i => phy_fifo_out_s(1),
      payload_in_rd_en_o => phy_fifo_read_s(1),
      payload_in_empty_i => phy_fifo_empty_s(1),
      hdr_out_wr_data_o => phy_fifo_in_s(2),
      hdr_out_wr_en_o => phy_fifo_write_s(2),
      hdr_out_full_i => phy_fifo_full_s(2),
      rdata_wr_data_o => phy_fifo_in_s(3),
      rdata_wr_en_o => phy_fifo_write_s(3),
      rdata_full_i => phy_fifo_full_s(3),
      ce_n_o => nand_ce_n_o,
      cle_o => nand_cle_o,
      ale_o => nand_ale_o,
      we_n_o => nand_we_n_o,
      re_n_o => nand_re_n_o,
      wp_n_o => nand_wp_n_o,
      dq_io => nand_dq_io,
      dqs_io => nand_dqs_io,
      rb_n_i => nand_rb_n_i
    );

  tester : entity work.fsm_phy_tester
    port map (
      slave_clk_i => slave_clk_s,
      master_clk_i => master_clk_s,
      rst_no => rst_n_s,
      input_o => input_s,
      valid_o => in_valid_s,
      sop_o => in_sop_s,
      eop_o => in_eop_s,
      ready_i => in_ready_s,
      output_i => output_s,
      out_valid_i => out_valid_s,
      out_ready_o => out_ready_s,
      out_sop_i => out_sop_s,
      out_eop_i => out_eop_s
    );
end architecture sim;
