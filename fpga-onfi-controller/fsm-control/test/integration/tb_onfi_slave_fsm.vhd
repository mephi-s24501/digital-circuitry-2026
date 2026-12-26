library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.header_in_vector_t;
use work.onfi_test_pages.all;

entity tb_onfi_slave_fsm is
  generic (
    SCENARIO_G : string := "common";
    MAX_DATA_BYTES_G : positive := 1024
  );
end entity tb_onfi_slave_fsm;

architecture sim of tb_onfi_slave_fsm is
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
  signal hdr_out_s : word_t := (others => '0');
  signal hdr_out_q_s : word_t := (others => '0');
  signal hdr_out_empty_s : std_logic := '1';
  signal hdr_out_rd_s : std_logic;
  signal phy_data_s : word_t := (others => '0');
  signal phy_data_q_s : word_t := (others => '0');
  signal phy_data_count_s : natural range 0 to 96 := 0;
  signal phy_data_empty_s : std_logic;
  signal phy_data_rd_s : std_logic;
begin
  slave_clk_s <= not slave_clk_s after 7 ns;
  fsm_clk_s <= not fsm_clk_s after CLOCK_PERIOD_C / 2;
  master_clk_s <= not master_clk_s after 9 ns;
  phy_data_empty_s <= '1' when phy_data_count_s = 0 else '0';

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
    fifo_counts_s(i) <= conv_std_logic_vector(unsigned(read_count_s), fifo_counts_s(i)'length);
    fifo_write_counts_s(i) <= conv_std_logic_vector(unsigned(write_count_s), fifo_write_counts_s(i)'length);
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
      ENABLE_READ_PARAM_PAGE_G => true,
      PAGE_DATA_BYTES_G => 16384,
      PAGES_PER_BLOCK_G => 512,
      BLOCKS_PER_LUN_G => 2192,
      COL_CYCLES_G => 2,
      ROW_CYCLES_G => 3,
      MAX_DATA_BYTES_G => MAX_DATA_BYTES_G,
      HDR_OUT_WAIT_CYCLES_G => 10000,
      RDATA_WAIT_CYCLES_G => 8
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
      hdr_in_full_i => '0',
      hdr_in_wr_en_o => hdr_in_wr_s,
      payload_in_data_o => payload_s,
      payload_in_full_i => '0',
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

  phy : process (fsm_clk_s) is
    variable payload_v : words_t(0 to 127);
    variable payload_count_v : natural := 0;
    variable response_bytes_v : natural;
    variable expected_header_v : word_t;
    variable expected_address_v : word_t;
    variable expected_payload_v : words_t(0 to 127);
    variable expected_words_v : natural;
    variable parameter_mode_v : boolean := false;
    variable parameter_index_v : natural range 0 to 31 := 0;
  begin
    if rising_edge(fsm_clk_s) then
      if hdr_out_rd_s = '1' then
        hdr_out_q_s <= hdr_out_s;
        hdr_out_empty_s <= '1';
      end if;
      if phy_data_rd_s = '1' then
        if parameter_mode_v then
          phy_data_q_s <= PAGE_0_C(parameter_index_v);
          if parameter_index_v = 31 then
            parameter_index_v := 0;
          else
            parameter_index_v := parameter_index_v + 1;
          end if;
        else
          phy_data_q_s <= phy_data_s;
        end if;
        phy_data_count_s <= phy_data_count_s - 1;
      end if;
      if payload_wr_s = '1' then
        assert payload_count_v < payload_v'length report "Unexpected PHY payload word" severity failure;
        payload_v(payload_count_v) := payload_s;
        payload_count_v := payload_count_v + 1;
      end if;
      if hdr_in_wr_s = '1' then
        assert hdr_out_empty_s = '1' and phy_data_count_s = 0 severity failure;
        expected_words_v := 0;
        expected_address_v := (others => '0');
        response_bytes_v := 0;
        parameter_mode_v := false;
        phy_data_s <= x"0807060504030201";
        case hdr_in_s(15 downto 0) is
          when x"0001" | x"0014" =>
            expected_header_v := x"000008653000" & hdr_in_s(15 downto 0);
            expected_address_v := x"0000000000000012";
            response_bytes_v := 4;
          when x"0000" | x"0002" =>
            if hdr_in_s(23 downto 16) = x"EC" then
              expected_header_v := x"0006000000EC0000";
              response_bytes_v := 768;
              parameter_mode_v := true;
              parameter_index_v := 0;
            else
              expected_header_v := x"0000000000FF" & hdr_in_s(15 downto 0);
            end if;
          when x"0010" | x"0020" | x"0041" | x"0050" =>
            if hdr_in_s(23 downto 16) = x"70" then
              expected_header_v := x"000002000070" & hdr_in_s(15 downto 0);
              phy_data_s <= x"0000000000000040";
              response_bytes_v := 1;
            elsif hdr_in_s(15 downto 0) = x"0010" then
              expected_header_v := x"00000061D0600010";
              expected_address_v := x"0000000000000040";
            elsif hdr_in_s(15 downto 0) = x"0050" then
              expected_header_v := x"0008006510800050";
              expected_address_v := x"0000000000000400";
              expected_words_v := 128;
              for i in expected_payload_v'range loop
                expected_payload_v(i) := x"FF112233445566" & conv_std_logic_vector(i, 8);
              end loop;
            elsif hdr_in_s(15 downto 0) = x"0020" then
              expected_header_v := x"00000A6510800020";
              expected_address_v := x"0000000000000012";
              expected_payload_v(0) := x"0000000004030201";
              expected_words_v := 1;
            else
              expected_header_v := x"0000026510800041";
              expected_address_v := x"0000000000000000";
              expected_payload_v(0) := x"000000000000005A";
              expected_words_v := 1;
            end if;
          when x"0011" =>
            expected_header_v := x"0002000000EC0011";
            response_bytes_v := 256;
          when x"0012" =>
            expected_header_v := x"0000080200EF0012";
            expected_address_v := x"0000000000000001";
            expected_payload_v(0) := x"0000000000000015";
            expected_words_v := 1;
          when x"0013" =>
            expected_header_v := x"0000080200EE0013";
            expected_address_v := x"0000000000000001";
            phy_data_s <= x"0000000000000015";
            response_bytes_v := 4;
          when x"0015" =>
            expected_header_v := x"00000805E0050015";
            expected_address_v := x"0000000000000020";
            response_bytes_v := 4;
          when x"0016" =>
            expected_header_v := x"0000080200900016";
            expected_address_v := x"0000000000000020";
            phy_data_s <= x"0000000049464E4F";
            response_bytes_v := 4;
          when x"0018" =>
            expected_header_v := x"0000020000700018";
            phy_data_s <= x"0000000000000041";
            response_bytes_v := 1;
          when x"0021" | x"0022" =>
            if hdr_in_s(23 downto 16) = x"70" then
              expected_header_v := x"000002000070" & hdr_in_s(15 downto 0);
              phy_data_s <= x"0000000000000040";
              response_bytes_v := 1;
            elsif hdr_in_s(15 downto 0) = x"0021" then
              expected_header_v := x"0000026510800021";
              expected_address_v := x"0000000000000000";
              expected_payload_v(0) := x"0000000000000030";
              expected_words_v := 1;
            else
              expected_header_v := x"0000126510800022";
              expected_address_v := x"0000000000000000";
              expected_payload_v(0) := x"080706050403027F";
              expected_payload_v(1) := x"0000000000000000";
              expected_words_v := 2;
            end if;
          when others =>
            assert false report "Rejected packet reached PHY: " & to_hstring(hdr_in_s) severity failure;
        end case;

        assert hdr_in_s = ("0000000" & expected_address_v & expected_header_v(56 downto 0))
          report "PHY header mismatch: " & to_hstring(hdr_in_s) severity failure;
        assert payload_count_v = expected_words_v report "PHY payload length mismatch" severity failure;
        for i in 1 to expected_words_v loop
          assert payload_v(i - 1) = expected_payload_v(i - 1)
            report "PHY payload mismatch: " & to_hstring(payload_v(i - 1)) severity failure;
        end loop;

        payload_count_v := 0;
        hdr_out_s <= (63 downto 33 => '0') & conv_std_logic_vector(response_bytes_v, 16) &
                     '0' & hdr_in_s(15 downto 0);
        hdr_out_empty_s <= '0';
        phy_data_count_s <= (response_bytes_v + 7) / 8;
      end if;
    end if;
  end process phy;

  watchdog : process is
  begin
    wait for 40 us;
    assert false report "No complete Avalon-ST response in scenario " & SCENARIO_G severity failure;
  end process watchdog;

  stimulus : process is
    function word_0(opcode : byte_t; id : id_t; length : natural; code : natural := 0) return word_t is
    begin
      return (63 downto 42 => '0') & conv_std_logic_vector(code, 8) &
             conv_std_logic_vector(length, 10) & id & opcode;
    end function word_0;

    procedure send(data : word_t; sop : std_logic; eop : std_logic) is
    begin
      input_s <= data;
      in_sop_s <= sop;
      in_eop_s <= eop;
      in_valid_s <= '1';
      wait until rising_edge(slave_clk_s) and in_ready_s = '1';
      in_valid_s <= '0';
    end procedure send;

    procedure request(
      opcode : byte_t;
      id : id_t;
      length : natural;
      address : std_logic_vector(31 downto 0);
      data : words_t
    ) is
    begin
      send(word_0(opcode, id, length), '1', '0');
      if data'length = 0 then
        send(x"FFFF0000" & address, '0', '1');
      else
        send(x"FFFF0000" & address, '0', '0');
        for i in data'range loop
          if i = data'right then
            send(data(i), '0', '1');
          else
            send(data(i), '0', '0');
          end if;
        end loop;
      end if;
    end procedure request;

    procedure receive(data : word_t; sop : std_logic; eop : std_logic) is
    begin
      out_ready_s <= '1';
      wait until rising_edge(master_clk_s) and out_valid_s = '1';
      assert output_s = data and out_sop_s = sop and out_eop_s = eop
        report "Avalon-ST response mismatch: got " & to_hstring(output_s) & " expected " & to_hstring(data)
        severity failure;
      out_ready_s <= '0';
    end procedure receive;

    procedure response(opcode : byte_t; id : id_t; length : natural := 0; head_1 : word_t := OK_WORD_1_C) is
    begin
      receive(word_0(opcode, id, length), '1', '0');
      if length = 0 then
        receive(head_1, '0', '1');
      else
        receive(head_1, '0', '0');
      end if;
    end procedure response;

    procedure reject_response(opcode : byte_t; id : id_t; code : natural) is
    begin
      receive(word_0(opcode, id, 0, code), '1', '0');
      receive(ERR_WORD_1_C, '0', '1');
    end procedure reject_response;

    constant NO_PAYLOAD_C : words_t(1 to 0) := (others => (others => '0'));
  begin
    wait for 100 ns;
    rst_n_s <= '1';
    if SCENARIO_G = "common" then
      request(x"00", x"0001", 4, x"00000012", NO_PAYLOAD_C);
      wait for 500 ns; -- Master приостанавливает приём, пока поступает полный ответ.
      response(x"00", x"0001", 4);
      receive(x"0000000004030201", '0', '1');
      request(x"FF", x"0002", 0, x"00000000", NO_PAYLOAD_C);
      response(x"FF", x"0002");
    elsif SCENARIO_G = "opcodes" then
      -- Неизвестный код отклоняет Slave. Любой дескриптор с этим ID на PHY вызовет отказ стенда.
      request(x"0C", x"0019", 4, x"00000000", NO_PAYLOAD_C);
      receive(word_0(x"0C", x"0019", 4, 16#02#), '1', '0');
      receive(x"FFFF000000000000", '0', '1');
      request(x"60", x"0010", 0, x"00020000", NO_PAYLOAD_C);
      response(x"60", x"0010", 0, x"00000000FFFF4000");
      request(x"EC", x"0011", 256, x"00000000", NO_PAYLOAD_C);
      response(x"EC", x"0011", 256);
      for i in 1 to 31 loop
        receive(x"0807060504030201", '0', '0');
      end loop;
      receive(x"0807060504030201", '0', '1');
      request(x"EF", x"0012", 4, x"00000001", (0 => x"0000000000000015"));
      response(x"EF", x"0012");
      request(x"EE", x"0013", 4, x"00000001", NO_PAYLOAD_C);
      response(x"EE", x"0013", 4);
      receive(x"0000000000000015", '0', '1');
      request(x"00", x"0014", 4, x"00000012", NO_PAYLOAD_C);
      response(x"00", x"0014", 4);
      receive(x"0000000004030201", '0', '1');
      request(x"05", x"0015", 4, x"00000020", NO_PAYLOAD_C);
      response(x"05", x"0015", 4);
      receive(x"0000000004030201", '0', '1');
      request(x"05", x"0017", 1, x"00000020", NO_PAYLOAD_C);
      reject_response(x"05", x"0017", 16#8D#);
      request(x"90", x"0016", 4, x"00000020", NO_PAYLOAD_C);
      response(x"90", x"0016", 4);
      receive(x"0000000049464E4F", '0', '1');
      request(x"70", x"0018", 1, x"00000000", NO_PAYLOAD_C);
      response(x"70", x"0018", 1, x"00000000FFFF4100");
      receive(x"0000000000000041", '0', '1');
    elsif SCENARIO_G = "masks" then
      send(word_0(x"80", x"0020", 5), '1', '0');
      send(x"F00F000000000012", '0', '0');
      send(x"BBBBBB0504030201", '0', '1');
      response(x"80", x"0020", 0, x"00000000FFFF4000");
      -- Обе маски действуют на единственный байт: FF AND 3F AND F0 = 30.
      send(word_0(x"80", x"0021", 1), '1', '0');
      send(x"F03F000000000000", '0', '0');
      send(x"BBBBBBBBBBBBBBFF", '0', '1');
      response(x"80", x"0021", 0, x"00000000FFFF4000");
      -- Девять байтов переходят границу входного и PHY-слова.
      send(word_0(x"80", x"0022", 9), '1', '0');
      send(x"C07F000000000000", '0', '0');
      send(x"08070605040302FF", '0', '0');
      send(x"BBBBBBBBBBBBBB09", '0', '1');
      response(x"80", x"0022", 0, x"00000000FFFF4000");
      -- Slave отклоняет недопустимые маски и вычитывает нагрузку пакета.
      send(word_0(x"80", x"0023", 1), '1', '0');
      send(x"A53C000000000000", '0', '0');
      send(x"BBBBBBBBBBBBBBFF", '0', '1');
      receive(word_0(x"80", x"0023", 1, 5), '1', '0');
      receive(x"A53C000000000000", '0', '1');
      request(x"FF", x"0002", 0, x"00000000", NO_PAYLOAD_C);
      response(x"FF", x"0002");
    elsif SCENARIO_G = "max-length" then
      send(word_0(x"80", x"0050", 0), '1', '0');
      send(x"FFFF000000000400", '0', '0');
      for i in 0 to 126 loop
        send(x"FF112233445566" & conv_std_logic_vector(i, 8), '0', '0');
      end loop;
      send(x"FF1122334455667F", '0', '1');
      response(x"80", x"0050", 0, x"00000000FFFF4000");
      request(x"85", x"0051", 0, x"00000000", (0 to 127 => x"AAAAAAAAAAAAAAAA"));
      reject_response(x"85", x"0051", 16#90#);
      request(x"EF", x"0052", 0, x"00000001", (0 to 127 => x"BBBBBBBBBBBBBBBB"));
      request(x"80", x"0041", 1, x"00000000", (0 => x"BBBBBBBBBBBBBB5A"));
      reject_response(x"EF", x"0052", 16#8B#);
      response(x"80", x"0041", 0, x"00000000FFFF4000");
    elsif SCENARIO_G = "fsm-drain" then
      -- Недопустимый адрес записи: отбросить два слова перед следующим запросом.
      send(word_0(x"80", x"0043", 9), '1', '0');
      send(x"FFFF0000000007FF", '0', '0');
      send(x"0807060504030201", '0', '0');
      send(x"10100F0E0D0C0B09", '0', '1');
      reject_response(x"80", x"0043", 16#8B#);
      request(x"85", x"0042", 9, x"00000000", (x"CCCCCCCCCCCCCCCC", x"CCCCCCCCCCCCCCCC"));
      reject_response(x"85", x"0042", 16#90#);
      request(x"80", x"0040", 1023, x"000000FF", (0 to 127 => x"AAAAAAAAAAAAAAAA"));
      request(x"80", x"0041", 1, x"00000000", (0 => x"BBBBBBBBBBBBBB5A"));
      reject_response(x"80", x"0040", 16#8B#);
      response(x"80", x"0041", 0, x"00000000FFFF4000");
    else
      assert false report "Unknown scenario " & SCENARIO_G severity failure;
    end if;

    out_ready_s <= '1';
    for i in 1 to 30 loop
      wait until rising_edge(master_clk_s);
      assert out_valid_s = '0' report "Unexpected extra Avalon-ST response" severity failure;
    end loop;
    assert fifo_empty_s = "111111" report "Words left in the inter-module FIFOs" severity failure;
    report "PASS: " & SCENARIO_G severity note;
    std.env.finish;
  end process stimulus;
end architecture sim;
