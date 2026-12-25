library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.header_in_vector_t;

-- Стенд: подключите модель NAND к этим выводам во внешней обёртке.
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
  type words_t is array (natural range <>) of word_t;

  constant CLOCK_PERIOD_C : time := 10 ns;
  constant REQ_HDR_ADDR_WIDTH_C  : positive := 3;
  constant REQ_DATA_ADDR_WIDTH_C : positive := 10;
  constant RESP_HDR_ADDR_WIDTH_C : positive := 3;
  constant RESP_DATA_ADDR_WIDTH_C : positive := 10;
  constant RESP_ERR_ADDR_WIDTH_C : positive := 3;

  signal fsm_clk_s : std_logic := '0';
  signal phy_clk_90_s : std_logic := '0';
  signal rst_n_s : std_logic := '0';

  -- FIFO между тестером и FSM.
  signal req_hdr_wr_data_s   : word_t := (others => '0');
  signal req_hdr_wr_en_s     : std_logic := '0';
  signal req_hdr_full_s      : std_logic;
  signal req_hdr_rd_data_s   : word_t;
  signal req_hdr_rd_en_s     : std_logic;
  signal req_hdr_empty_s     : std_logic;
  signal req_wdata_wr_data_s : word_t := (others => '0');
  signal req_wdata_wr_en_s   : std_logic := '0';
  signal req_wdata_full_s    : std_logic;
  signal req_wdata_rd_data_s : word_t;
  signal req_wdata_rd_en_s   : std_logic;
  signal req_wdata_empty_s   : std_logic;
  signal resp_hdr_wr_data_s  : word_t;
  signal resp_hdr_wr_en_s    : std_logic;
  signal resp_hdr_full_s     : std_logic;
  signal resp_hdr_rd_data_s  : word_t;
  signal resp_hdr_rd_en_s    : std_logic := '0';
  signal resp_hdr_empty_s    : std_logic;
  signal resp_rdata_wr_data_s : word_t;
  signal resp_rdata_wr_en_s   : std_logic;
  signal resp_rdata_full_s    : std_logic;
  signal resp_rdata_rd_data_s : word_t;
  signal resp_rdata_rd_en_s   : std_logic := '0';
  signal resp_rdata_empty_s   : std_logic;
  signal resp_err_wr_data_s   : word_t;
  signal resp_err_wr_en_s     : std_logic;
  signal resp_err_full_s      : std_logic;
  signal resp_err_empty_s     : std_logic;

  -- FIFO между FSM и PHY.
  signal hdr_in_s : header_in_vector_t;
  signal hdr_in_wr_s : std_logic;
  signal payload_s : word_t;
  signal payload_wr_s : std_logic;
  signal hdr_out_q_s : word_t := (others => '0');
  signal hdr_out_empty_s : std_logic := '1';
  signal hdr_out_rd_s : std_logic;
  signal phy_data_q_s : word_t := (others => '0');
  signal phy_header_s : header_in_vector_t;
  signal phy_fifo_in_s : words_t(1 to 3);
  signal phy_fifo_out_s : words_t(1 to 3);
  signal phy_fifo_write_s : std_logic_vector(0 to 3);
  signal phy_fifo_read_s : std_logic_vector(0 to 3);
  signal phy_fifo_full_s : std_logic_vector(0 to 3);
  signal phy_fifo_empty_s : std_logic_vector(0 to 3);
  signal phy_data_empty_s : std_logic;
  signal phy_data_rd_s : std_logic;
begin
  fsm_clk_s <= not fsm_clk_s after CLOCK_PERIOD_C / 2;
  phy_clk_90_s <= transport fsm_clk_s after CLOCK_PERIOD_C / 4;
  phy_data_empty_s <= phy_fifo_empty_s(3);
  hdr_out_empty_s <= phy_fifo_empty_s(2);
  hdr_out_q_s <= phy_fifo_out_s(2);
  phy_data_q_s <= phy_fifo_out_s(3);
  phy_fifo_in_s(1) <= payload_s;
  phy_fifo_write_s(0) <= hdr_in_wr_s;
  phy_fifo_write_s(1) <= payload_wr_s;
  phy_fifo_read_s(2) <= hdr_out_rd_s;
  phy_fifo_read_s(3) <= phy_data_rd_s;

  -- Очереди запросов тестер -> FSM.
  req_hdr_queue : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => REQ_HDR_ADDR_WIDTH_C
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => req_hdr_wr_en_s,
      rd_req_i => req_hdr_rd_en_s,
      write_data_i => req_hdr_wr_data_s,
      read_data_o => req_hdr_rd_data_s,
      wr_full_o => req_hdr_full_s,
      rd_empty_o => req_hdr_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  req_wdata_queue : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => REQ_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => req_wdata_wr_en_s,
      rd_req_i => req_wdata_rd_en_s,
      write_data_i => req_wdata_wr_data_s,
      read_data_o => req_wdata_rd_data_s,
      wr_full_o => req_wdata_full_s,
      rd_empty_o => req_wdata_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  -- Очереди ответов FSM -> тестер.
  resp_hdr_queue : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => RESP_HDR_ADDR_WIDTH_C
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => resp_hdr_wr_en_s,
      rd_req_i => resp_hdr_rd_en_s,
      write_data_i => resp_hdr_wr_data_s,
      read_data_o => resp_hdr_rd_data_s,
      wr_full_o => resp_hdr_full_s,
      rd_empty_o => resp_hdr_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  resp_rdata_queue : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => RESP_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => resp_rdata_wr_en_s,
      rd_req_i => resp_rdata_rd_en_s,
      write_data_i => resp_rdata_wr_data_s,
      read_data_o => resp_rdata_rd_data_s,
      wr_full_o => resp_rdata_full_s,
      rd_empty_o => resp_rdata_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  resp_err_queue : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => RESP_ERR_ADDR_WIDTH_C
    )
    port map (
      nrst_i => rst_n_s,
      wr_clk_i => fsm_clk_s,
      rd_clk_i => fsm_clk_s,
      wr_req_i => resp_err_wr_en_s,
      rd_req_i => '0',
      write_data_i => resp_err_wr_data_s,
      read_data_o => open,
      wr_full_o => resp_err_full_s,
      rd_empty_o => resp_err_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  dut : entity work.onfi_fsm_control
    generic map (
      ENABLE_READ_PARAM_PAGE_G => false,
      PAGE_DATA_BYTES_G => 16384,
      PAGES_PER_BLOCK_G => 512,
      BLOCKS_PER_LUN_G => 2192,
      COL_CYCLES_G => 2,
      ROW_CYCLES_G => 3,
      MAX_DATA_BYTES_G => 1023,
      HDR_OUT_WAIT_CYCLES_G => 6000000,
      RDATA_WAIT_CYCLES_G => 1000000
    )
    port map (
      clk_i => fsm_clk_s,
      rst_ni => rst_n_s,
      req_hdr_data_i => req_hdr_rd_data_s,
      req_hdr_empty_i => req_hdr_empty_s,
      req_hdr_rd_en_o => req_hdr_rd_en_s,
      req_wdata_data_i => req_wdata_rd_data_s,
      req_wdata_empty_i => req_wdata_empty_s,
      req_wdata_rd_en_o => req_wdata_rd_en_s,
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
      resp_hdr_data_o => resp_hdr_wr_data_s,
      resp_hdr_full_i => resp_hdr_full_s,
      resp_hdr_wr_en_o => resp_hdr_wr_en_s,
      resp_rdata_data_o => resp_rdata_wr_data_s,
      resp_rdata_full_i => resp_rdata_full_s,
      resp_rdata_wr_en_o => resp_rdata_wr_en_s,
      resp_err_data_o => resp_err_wr_data_s,
      resp_err_full_i => resp_err_full_s,
      resp_err_wr_en_o => resp_err_wr_en_s
    );

  -- Очередь 128-битных дескрипторов FSM -> PHY.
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
      clk_i => fsm_clk_s,
      rst_no => rst_n_s,
      req_hdr_wr_data_o => req_hdr_wr_data_s,
      req_hdr_wr_en_o => req_hdr_wr_en_s,
      req_hdr_full_i => req_hdr_full_s,
      req_wdata_wr_data_o => req_wdata_wr_data_s,
      req_wdata_wr_en_o => req_wdata_wr_en_s,
      req_wdata_full_i => req_wdata_full_s,
      resp_hdr_rd_data_i => resp_hdr_rd_data_s,
      resp_hdr_rd_en_o => resp_hdr_rd_en_s,
      resp_hdr_empty_i => resp_hdr_empty_s,
      resp_rdata_rd_data_i => resp_rdata_rd_data_s,
      resp_rdata_rd_en_o => resp_rdata_rd_en_s,
      resp_rdata_empty_i => resp_rdata_empty_s,
      resp_err_empty_i => resp_err_empty_s
    );
end architecture sim;
