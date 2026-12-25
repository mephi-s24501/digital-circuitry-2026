library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use ieee.std_logic_textio.all;
  use std.textio.all;
  use work.Onfi_Pkg.all;
  use work.onfi_test_pkg.all;
  use work.onfi_fsm_pkg.SUCCESS_C;
  use work.onfi_fsm_pkg.REQUEST_DDR_C;

entity onfi_controller_tester is
  generic (
    DATA_DIR_G    : string := "data";
    TIMEOUT_G     : time := 200 ms;
    PAGE_BYTES_G  : positive := 16_384;
    EXPECTED_ID_G : std_logic_vector(15 downto 0) := x"A42C"
  );
  port (
    clk_i        : in    std_logic;
    rst_ni       : in    std_logic;
    avlst_req_io : inout avlst_bus_t;
    avlst_rsp_io : inout avlst_bus_t
  );
end entity onfi_controller_tester;

architecture behavioral of onfi_controller_tester is
  constant LANES_C     : positive := AVLST_SYMBOLS_PER_BEAT_C;
  constant MAX_BYTES_C : positive := 2 ** AVLST_LENGTH_WIDTH_C - 1;

  subtype payload_t is byte_array_t(0 to MAX_BYTES_C - 1);
  subtype page_t is natural range 0 to 7;

  type transaction_t is record
    cmd   : onfi_command_t;
    page  : page_t;
    bytes : natural range 0 to MAX_BYTES_C;
    first_mask : byte_t;
    last_mask  : byte_t;
    expected_error : byte_t;
  end record transaction_t;

  type scenario_t is array (positive range <>) of transaction_t;

  constant TESTS_C : scenario_t := (
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_BLOCK_ERASE, 0, 0, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_SET_FEATURES, 0, 4, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_GET_FEATURES, 0, 4, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 7, 8, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 7, 8, x"FF", x"FF", FSM_RESULT_SUCCESS_C),

    (ONFI_READ, 7, 7, x"FF", x"FF", FSM_ERR_REQUEST_DDR_C),
    (ONFI_RESET, 0, 0, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 7, 7, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", FSM_RESULT_SUCCESS_C),

    (ONFI_BLOCK_ERASE, 0, 0, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 0, 1, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 0, 1, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 1, 8, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 1, 8, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 2, 99, x"0F", x"F0", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 2, 99, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 3, 128, x"7F", x"FC", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 3, 128, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 4, 1016, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 4, 1016, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 5, 1023, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 5, 1023, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 6, 1, x"3F", x"F8", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 6, 1, x"FF", x"FF", FSM_RESULT_SUCCESS_C),

    (ONFI_READ, 1, 8, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 3, 128, x"FF", x"FF", FSM_RESULT_SUCCESS_C),
    (ONFI_READ, 5, 1023, x"FF", x"FF", FSM_RESULT_SUCCESS_C)
    -- 29шт.
  );

  -- Send last requests without waiting responses.
  constant FIRST_QUEUED_ID_C : positive := TESTS_C'high - 2;

  impure function load_hex(n : positive) return payload_t is
    constant PATH_C : string := DATA_DIR_G & "/data_" & integer'image(n) & "B.hex";
    file src        : text;
    variable row_v  : line;
    variable good_v : boolean;
    variable data_v : payload_t := (others => x"00");
  begin
    file_open(src, PATH_C, read_mode);

    for i in 0 to n - 1 loop
      assert not endfile(src)
        report "Short file: " & PATH_C
        severity failure;

      readline(src, row_v);
      hread(row_v, data_v(i), good_v);

      assert good_v
        report "Invalid HEX: " & PATH_C
        severity failure;

      deallocate(row_v);
    end loop;

    file_close(src);
    return data_v;
  end function load_hex;

  type input_data_t is array (page_t) of payload_t;

  constant INPUT_C : input_data_t := (
    0 => load_hex(1),
    1 => load_hex(8),
    2 => load_hex(99),
    3 => load_hex(128),
    4 => load_hex(1016),
    5 => load_hex(1023),
    6 => (others => x"FF"),
    7 => load_hex(8)
  );

  subtype feature_data_t is byte_array_t(0 to 3);

  constant TIMING_MODE_ADDRESS_C : std_logic_vector(47 downto 0) := x"000000000001";

  constant SYNC_TIMING_MODE_C : feature_data_t := (x"10", x"00", x"00", x"00");

  signal checked_s : std_logic_vector(clog2(TESTS_C'high + 1) - 1 downto 0);

begin
  stimulus : process
    variable item_v     : transaction_t;
    variable header_v   : avlst_request_header_t;
    variable words_v    : avlst_header_words_t;
    variable payload_v  : payload_t;
    variable tx_bytes_v : natural;
    variable beat_v     : avlst_word_t;
    variable lane_v     : natural;

    procedure send_word(
      signal avlst  : inout avlst_bus_t;
      constant data : avlst_word_t;
      constant sop  : boolean := false;
      constant eop  : boolean := false
    ) is
      constant DEADLINE_C : time := now + TIMEOUT_G;
    begin
      avlst.data  <= data;
      avlst.valid <= '1';
      avlst.sop   <= '1' when sop else '0';
      avlst.eop   <= '1' when eop else '0';

      loop
        wait until rising_edge(clk_i) or rst_ni /= '1' for DEADLINE_C - now;

        assert rising_edge(clk_i) and rst_ni = '1'
          report "Request timeout or reset"
          severity failure;

        exit when avlst.ready = '1';
      end loop;
    end procedure send_word;

  begin
    avlst_req_io <= (
      data   => (others => '0'),
      ready  => 'Z',
      others => '0'
    );

    wait until rising_edge(clk_i) and rst_ni = '1' for TIMEOUT_G;

    assert rising_edge(clk_i) and rst_ni = '1'
      report "Startup timeout"
      severity failure;

    for id in TESTS_C'range loop
      item_v := TESTS_C(id);
      header_v := (
        opcode     => command_to_internal_id(item_v.cmd),
        request_id => conv_std_logic_vector(id, header_v.request_id'length),
        length     => conv_std_logic_vector(item_v.bytes, AVLST_LENGTH_WIDTH_C),
        address    => conv_std_logic_vector(item_v.page * PAGE_BYTES_G, header_v.address'length),
        first_mask => item_v.first_mask,
        last_mask  => item_v.last_mask
      );

      if item_v.cmd = ONFI_SET_FEATURES or item_v.cmd = ONFI_GET_FEATURES then
        header_v.address := TIMING_MODE_ADDRESS_C;
      end if;

      words_v := avlst_encode_request_header(header_v);
      tx_bytes_v := 0;

      if item_v.cmd = ONFI_PAGE_PROGRAM then
        payload_v  := INPUT_C(item_v.page);
        tx_bytes_v := item_v.bytes;
      elsif item_v.cmd = ONFI_SET_FEATURES then
        payload_v(SYNC_TIMING_MODE_C'range) := SYNC_TIMING_MODE_C;
        tx_bytes_v := item_v.bytes;
      end if;

      send_word(avlst_req_io, words_v(0), sop => true);
      send_word(avlst_req_io, words_v(1), eop => tx_bytes_v = 0);

      -- Pack bytes into 64-bit words.
      if tx_bytes_v > 0 then
        for i in 0 to tx_bytes_v - 1 loop
          lane_v := i mod LANES_C;

          if lane_v = 0 then
            beat_v := (others => '0');
          end if;

          beat_v(8 * lane_v + 7 downto 8 * lane_v) := payload_v(i);

          if lane_v = LANES_C - 1 or i = tx_bytes_v - 1 then
            send_word(avlst_req_io, beat_v, eop => i = tx_bytes_v - 1);
          end if;
        end loop;
      end if;

      avlst_req_io.valid <= '0';
      avlst_req_io.sop   <= '0';
      avlst_req_io.eop   <= '0';

      if id < FIRST_QUEUED_ID_C then
        wait until checked_s = conv_std_logic_vector(id, checked_s'length);
      end if;
    end loop;
    wait;
  end process stimulus;

  monitor : process
    variable item_v     : transaction_t;
    variable rx_bytes_v : natural;
    variable words_v    : avlst_header_words_t;
    variable header_v   : avlst_response_header_t;
    variable flash_v    : input_data_t := (others => (others => x"FF"));
    variable expected_v : payload_t;
    variable beat_v     : avlst_word_t;
    variable lane_v     : natural;

    procedure receive_word(
      signal avlst  : inout avlst_bus_t;
      constant id   : positive;
      variable data : out avlst_word_t;
      constant sop  : boolean := false;
      constant eop  : boolean := false
    ) is
      constant DEADLINE_C : time := now + TIMEOUT_G;
    begin
      loop
        wait until rising_edge(clk_i) or rst_ni /= '1' for DEADLINE_C - now;

        assert rising_edge(clk_i) and rst_ni = '1'
          report "Response timeout or reset, ID " & integer'image(id)
          severity failure;

        exit when avlst.valid = '1' and avlst.ready = '1';
      end loop;

      assert (avlst.sop = '1') = sop and (avlst.eop = '1') = eop
        report "Response SOP/EOP mismatch, ID " & integer'image(id)
        severity failure;

      data := avlst.data;
    end procedure receive_word;

  begin
    avlst_rsp_io <= (
      data   => (others => 'Z'),
      ready  => '0',
      others => 'Z'
    );

    wait until rising_edge(clk_i) and rst_ni = '1' for TIMEOUT_G;

    assert rising_edge(clk_i) and rst_ni = '1'
      report "Startup timeout"
      severity failure;

    avlst_rsp_io.ready <= '1';

    for id in TESTS_C'range loop
      item_v := TESTS_C(id);
      rx_bytes_v := 0;

      if is_read_command(item_v.cmd) and item_v.expected_error = FSM_RESULT_SUCCESS_C then
        rx_bytes_v := item_v.bytes;
      end if;

      receive_word(avlst_rsp_io, id, words_v(0), sop => true);
      receive_word(avlst_rsp_io, id, words_v(1), eop => rx_bytes_v = 0);

      header_v := avlst_decode_response_header(words_v);

      assert header_v.request_id = conv_std_logic_vector(id, header_v.request_id'length)
        report "Response ID mismatch, ID " & integer'image(id)
        severity failure;

      assert header_v.opcode = command_to_internal_id(item_v.cmd)
        report "Response opcode mismatch, ID " & integer'image(id)
        severity failure;

      assert header_v.error_code = item_v.expected_error
        report "Response error code mismatch, ID " & integer'image(id)
        severity failure;

      assert header_v.length = conv_std_logic_vector(rx_bytes_v, header_v.length'length)
        report "Response length mismatch, ID " & integer'image(id)
        severity failure;

      if item_v.expected_error = FSM_RESULT_SUCCESS_C then
        if item_v.cmd = ONFI_BLOCK_ERASE then
          flash_v := (others => (others => x"FF"));

        elsif item_v.cmd = ONFI_PAGE_PROGRAM then
          for i in 0 to item_v.bytes - 1 loop
            flash_v(item_v.page)(i) := flash_v(item_v.page)(i) and INPUT_C(item_v.page)(i);
          end loop;

          flash_v(item_v.page)(0) := flash_v(item_v.page)(0) and item_v.first_mask;
          flash_v(item_v.page)(item_v.bytes - 1) := flash_v(item_v.page)(item_v.bytes - 1) and item_v.last_mask;
        end if;
      end if;

      if item_v.cmd = ONFI_READ then
        expected_v := flash_v(item_v.page);

      elsif item_v.cmd = ONFI_READ_ID then
        expected_v(0 to 1) := (
          EXPECTED_ID_G(7 downto 0),
          EXPECTED_ID_G(15 downto 8)
        );

      elsif item_v.cmd = ONFI_GET_FEATURES then
        expected_v(SYNC_TIMING_MODE_C'range) := SYNC_TIMING_MODE_C;
      end if;

      -- Unpack 64-bit words to bytes and check with expected_v.
      if rx_bytes_v > 0 then
        for i in 0 to rx_bytes_v - 1 loop
          lane_v := i mod LANES_C;

          if lane_v = 0 then
            receive_word(avlst_rsp_io, id, beat_v, eop => i + LANES_C >= rx_bytes_v);
          end if;

          assert beat_v(8 * lane_v + 7 downto 8 * lane_v) = expected_v(i)
            report "Read data mismatch, ID " & integer'image(id) & ", byte " & integer'image(i)
            severity failure;
        end loop;
      end if;

      checked_s <= conv_std_logic_vector(id, checked_s'length);
      report "PASS ID " & integer'image(id);
    end loop;

    report "PASS: all " & integer'image(TESTS_C'length) & " requests";
    std.env.stop;
    wait;
  end process monitor;
end architecture behavioral;
