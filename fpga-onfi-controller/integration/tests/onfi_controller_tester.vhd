library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use ieee.std_logic_textio.all;
  use std.textio.all;
  use work.Onfi_Pkg.all;

entity onfi_controller_tester is
  generic (
    DATA_DIR_G    : string := "data";
    TIMEOUT_G     : time := 200 ms;
    EXPECTED_ID_G : std_logic_vector(15 downto 0) := x"A42C"
  );
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;

    avlsts_dout_o  : out avlst_word_t;
    avlsts_valid_o : out std_logic;
    avlsts_ready_i : in  std_logic;
    avlsts_sop_o   : out std_logic;
    avlsts_eop_o   : out std_logic;

    avlstm_din_i   : in  avlst_word_t;
    avlstm_valid_i : in  std_logic;
    avlstm_ready_o : out std_logic;
    avlstm_sop_i   : in  std_logic;
    avlstm_eop_i   : in  std_logic
  );
end entity onfi_controller_tester;

architecture behavioral of onfi_controller_tester is
  constant PAGE_BYTES_C : positive := 16_384;
  constant MAX_BYTES_C  : positive := 2 ** AVLST_LENGTH_WIDTH_C - 1;

  -- Request and response lengths are measured in bytes.

  subtype payload_t is byte_array_t(0 to MAX_BYTES_C - 1);

  constant EMPTY_PAYLOAD_C     : byte_array_t(1 to 0) := (others => x"00");
  constant SET_FEATURES_DATA_C : byte_array_t(0 to 3) := (x"10", x"00", x"00", x"00");

  procedure load_hex(
    constant length : in positive;
    variable bytes : out payload_t
  ) is
    constant PATH_C : string :=
      DATA_DIR_G & "/data_" & integer'image(length) & "B.hex";
    file src          : text;
    variable status_v : file_open_status;
    variable row_v    : line;
    variable good_v   : boolean;
  begin
    assert length <= MAX_BYTES_C
      severity failure;

    bytes := (others => x"00");
    file_open(status_v, src, PATH_C, read_mode);

    assert status_v = open_ok
      report "Cannot open " & PATH_C
      severity failure;

    for i in 0 to length - 1 loop
      assert not endfile(src)
        report "Short HEX file: " & PATH_C
        severity failure;

      readline(src, row_v);
      hread(row_v, bytes(i), good_v);

      assert good_v and not is_x(bytes(i))
        report "Invalid HEX byte at line " & integer'image(i + 1) &
               " in " & PATH_C
        severity failure;

      deallocate(row_v);
    end loop;

    assert endfile(src)
      report "Extra lines in " & PATH_C
      severity failure;

    file_close(src);
  end procedure load_hex;

begin
  run_tests : process
    variable next_id_v   : std_logic_vector(15 downto 0) := (others => '0');
    variable active_id_v : std_logic_vector(15 downto 0) := (others => '0');
    variable deadline_v  : time := TIMEOUT_G;

    procedure wait_for_clock(constant startup : boolean := false) is
    begin
      if startup then
        wait until rising_edge(clk_i) and rst_ni = '1' for TIMEOUT_G;
      else
        assert now < deadline_v
          report "Tester timeout, request ID " & to_hstring(active_id_v)
          severity failure;

        wait until rising_edge(clk_i) or rst_ni /= '1' for deadline_v - now;
        assert rst_ni = '1'
          report "Unexpected controller reset during tests"
          severity failure;
      end if;

      assert rising_edge(clk_i) and rst_ni = '1'
        report "Tester timeout, request ID " & to_hstring(active_id_v)
        severity failure;
    end procedure wait_for_clock;

    -- Keep VALID, data and packet markers stable until READY accepts the word.
    procedure send_word(
      constant data : in avlst_word_t;
      constant sop  : in std_logic;
      constant eop  : in std_logic
    ) is
    begin
      avlsts_dout_o  <= data;
      avlsts_valid_o <= '1';
      avlsts_sop_o   <= sop;
      avlsts_eop_o   <= eop;

      loop
        wait_for_clock;
        exit when avlsts_ready_i = '1';
      end loop;

      deadline_v := now + TIMEOUT_G;
    end procedure send_word;

    -- READY stays high only while receive_response consumes a packet.
    procedure receive_word(
      variable data : out avlst_word_t;
      constant sop  : in std_logic;
      constant eop  : in std_logic
    ) is
    begin
      avlstm_ready_o <= '1';

      loop
        wait_for_clock;
        exit when avlstm_valid_i = '1';
      end loop;

      assert avlstm_sop_i = sop and avlstm_eop_i = eop
        report "Incorrect response SOP/EOP"
        severity failure;

      data := avlstm_din_i;
      deadline_v := now + TIMEOUT_G;
    end procedure receive_word;

    procedure prepare_request(
      constant cmd        : in onfi_command_t;
      constant address    : in natural;
      constant length     : in natural;
      variable header     : out avlst_request_header_t;
      constant first_mask : in byte_t := x"FF";
      constant last_mask  : in byte_t := x"FF"
    ) is
    begin
      assert length <= MAX_BYTES_C
        report "Request length exceeds Avalon-ST field"
        severity failure;

      next_id_v := next_id_v + 1;
      header := (
        opcode     => command_to_internal_id(cmd),
        request_id => next_id_v,
        length     => conv_std_logic_vector(length, AVLST_LENGTH_WIDTH_C),
        address    => conv_std_logic_vector(address, 48),
        first_mask => first_mask,
        last_mask  => last_mask
      );
    end procedure prepare_request;

    procedure send_request(
      constant header  : in avlst_request_header_t;
      constant payload : in byte_array_t := EMPTY_PAYLOAD_C
    ) is
      constant WORDS_C : avlst_header_words_t := avlst_encode_request_header(header);
      constant BEATS_C : natural :=
        (payload'length + AVLST_SYMBOLS_PER_BEAT_C - 1) / AVLST_SYMBOLS_PER_BEAT_C;
      variable beat_v       : avlst_word_t;
      variable byte_index_v : natural;
    begin
      active_id_v := header.request_id;
      -- Read requests have nonzero LENGTH but no input payload.
      if payload'length > 0 then
        assert conv_integer(unsigned(header.length)) = payload'length
          report "Request payload length mismatch"
          severity failure;
      end if;

      send_word(WORDS_C(0), '1', '0');
      if BEATS_C = 0 then
        send_word(WORDS_C(1), '0', '1');
      else
        send_word(WORDS_C(1), '0', '0');
      end if;

      for wi in 0 to BEATS_C - 1 loop
        beat_v := (others => '0');

        for lane in 0 to AVLST_SYMBOLS_PER_BEAT_C - 1 loop
          byte_index_v := wi * AVLST_SYMBOLS_PER_BEAT_C + lane;

          if byte_index_v < payload'length then
            beat_v((lane + 1) * byte_t'length - 1 downto lane * byte_t'length) :=
              payload(payload'low + byte_index_v);
          end if;
        end loop;

        if wi = BEATS_C - 1 then
          send_word(beat_v, '0', '1');
        else
          send_word(beat_v, '0', '0');
        end if;
      end loop;

      avlsts_valid_o <= '0';
      avlsts_sop_o   <= '0';
      avlsts_eop_o   <= '0';
    end procedure send_request;

    procedure receive_response(
      constant request         : in avlst_request_header_t;
      constant expected_length : in natural;
      variable payload         : out payload_t
    ) is
      constant BEATS_C : natural :=
        (expected_length + AVLST_SYMBOLS_PER_BEAT_C - 1) / AVLST_SYMBOLS_PER_BEAT_C;
      variable words_v      : avlst_header_words_t;
      variable header_v     : avlst_response_header_t;
      variable beat_v       : avlst_word_t;
      variable byte_index_v : natural;
    begin
      active_id_v := request.request_id;
      assert expected_length <= MAX_BYTES_C
        severity failure;

      payload := (others => x"00");
      receive_word(words_v(0), '1', '0');

      if BEATS_C = 0 then
        receive_word(words_v(1), '0', '1');
      else
        receive_word(words_v(1), '0', '0');
      end if;

      header_v := avlst_decode_response_header(words_v);

      assert header_v.opcode = request.opcode and
             header_v.request_id = request.request_id
        report "Response opcode/ID mismatch for " & to_hstring(request.request_id)
        severity failure;
      assert header_v.error_code = x"00"
        report "Controller error " & to_hstring(header_v.error_code) &
               " for ID " & to_hstring(request.request_id)
        severity failure;
      assert conv_integer(unsigned(header_v.length)) = expected_length
        report "Response length mismatch for " & to_hstring(request.request_id)
        severity failure;
      assert words_v(0)(63 downto 42) = (63 downto 42 => '0')
        report "Response WORD0 reserved bits are not zero"
        severity failure;
      assert words_v(1)(63 downto 32) = x"00000000" and
             header_v.result = x"00" and
             header_v.first_mask = x"FF" and
             header_v.last_mask = x"FF"
        report "Unexpected response WORD1 for " & to_hstring(request.request_id)
        severity failure;

      if request.opcode = command_to_internal_id(ONFI_PAGE_PROGRAM) or
         request.opcode = command_to_internal_id(ONFI_BLOCK_ERASE) then
        assert not is_x(header_v.nand_sr) and
               header_v.nand_sr(6) = '1' and
               header_v.nand_sr(0) = '0'
          report "NAND program/erase status indicates failure"
          severity failure;
      else
        assert header_v.nand_sr = x"00"
          report "Unexpected NAND status in response"
          severity failure;
      end if;

      for wi in 0 to BEATS_C - 1 loop
        if wi = BEATS_C - 1 then
          receive_word(beat_v, '0', '1');
        else
          receive_word(beat_v, '0', '0');
        end if;

        for lane in 0 to AVLST_SYMBOLS_PER_BEAT_C - 1 loop
          byte_index_v := wi * AVLST_SYMBOLS_PER_BEAT_C + lane;

          if byte_index_v < expected_length then
            payload(byte_index_v) :=
              beat_v((lane + 1) * byte_t'length - 1 downto lane * byte_t'length);
          end if;
        end loop;
      end loop;
      avlstm_ready_o <= '0';
    end procedure receive_response;

    procedure check_payload(
      constant actual   : in payload_t;
      constant expected : in byte_array_t
    ) is
    begin
      for i in 0 to expected'length - 1 loop
        assert actual(i) = expected(expected'low + i)
          report "Readback mismatch at byte " & integer'image(i) &
                 ": expected " & to_hstring(expected(expected'low + i)) &
                 ", received " & to_hstring(actual(i))
          severity failure;
      end loop;
    end procedure check_payload;

    procedure check_read_data(
      constant request : in avlst_request_header_t
    ) is
      constant LENGTH_C   : positive := conv_integer(unsigned(request.length));
      variable actual_v   : payload_t;
      variable expected_v : payload_t;
    begin
      receive_response(request, LENGTH_C, actual_v);
      load_hex(LENGTH_C, expected_v);
      check_payload(actual_v, expected_v(0 to LENGTH_C - 1));
    end procedure check_read_data;

    procedure check_id is
      variable request_v : avlst_request_header_t;
      variable actual_v  : payload_t;
    begin
      prepare_request(ONFI_READ_ID, 0, 2, request_v);
      send_request(request_v);
      receive_response(request_v, 2, actual_v);

      assert actual_v(0) = EXPECTED_ID_G(7 downto 0) and
             actual_v(1) = EXPECTED_ID_G(15 downto 8)
        report "Unexpected NAND Read ID"
        severity failure;
    end procedure check_id;

    procedure erase_block_and_check(constant address : in natural) is
      variable request_v : avlst_request_header_t;
      variable actual_v  : payload_t;
    begin
      prepare_request(ONFI_BLOCK_ERASE, address, 0, request_v);
      send_request(request_v);
      receive_response(request_v, 0, actual_v);
    end procedure erase_block_and_check;

    -- The caller must use erased page.
    procedure round_trip(
      constant page       : in natural;
      constant length     : in positive;
      constant first_mask : in byte_t := x"FF";
      constant last_mask  : in byte_t := x"FF"
    ) is
      constant ADDRESS_C : natural := page * PAGE_BYTES_C;
      variable source_v   : payload_t;
      variable expected_v : payload_t;
      variable actual_v   : payload_t;
      variable request_v  : avlst_request_header_t;
    begin
      load_hex(length, source_v);
      expected_v := source_v;
      expected_v(0) := expected_v(0) and first_mask;
      expected_v(length - 1) := expected_v(length - 1) and last_mask;

      prepare_request(
        ONFI_PAGE_PROGRAM, ADDRESS_C, length, request_v, first_mask, last_mask
      );
      send_request(request_v, source_v(0 to length - 1));
      receive_response(request_v, 0, actual_v);

      prepare_request(ONFI_READ, ADDRESS_C, length, request_v);
      send_request(request_v);
      receive_response(request_v, length, actual_v);
      check_payload(actual_v, expected_v(0 to length - 1));

      report "PASS: round trip " & integer'image(length) &
             " bytes on page " & integer'image(page) severity note;
    end procedure round_trip;

    procedure test_initialization is
    begin
      report "TEST: reset / initialization / Read ID"
      severity note;

      check_id;
    end procedure test_initialization;

    procedure test_mode_switching is
      constant SYNC_PAGE_C : natural := 7;
      variable request_v : avlst_request_header_t;
      variable actual_v  : payload_t;
    begin
      report "TEST: Async -> Sync -> Reset -> Async"
      severity note;

      -- Erase the block before programming in Sync mode.
      erase_block_and_check(0);

      prepare_request(ONFI_SET_FEATURES, 1, 4, request_v);
      send_request(request_v, SET_FEATURES_DATA_C);
      receive_response(request_v, 0, actual_v);

      prepare_request(ONFI_GET_FEATURES, 1, 4, request_v);
      send_request(request_v);
      receive_response(request_v, 4, actual_v);
      check_payload(actual_v, SET_FEATURES_DATA_C);
      check_id;  -- Source-synchronous Read ID.

      round_trip(SYNC_PAGE_C, 8);

      prepare_request(ONFI_RESET, 0, 0, request_v);
      send_request(request_v);
      receive_response(request_v, 0, actual_v);
      check_id;  -- async Read ID after reset

      -- The data programmed in Sync must still be readable in Async.
      prepare_request(ONFI_READ, SYNC_PAGE_C * PAGE_BYTES_C, 8, request_v);
      send_request(request_v);
      check_read_data(request_v);
    end procedure test_mode_switching;

    procedure test_data_transfer is
      variable request_v : avlst_request_header_t;
      variable actual_v  : payload_t;
      variable single_v  : payload_t;
    begin
      report "TEST: all HEX sizes / first and last masks"
      severity note;

      erase_block_and_check(0);

      round_trip(0, 1);
      round_trip(1, 8);
      round_trip(2, 99, x"F0", x"0F");
      round_trip(3, 128);
      round_trip(4, 1016);
      round_trip(5, 1023);

      -- One byte with both FIRST_MASK and LAST_MASK applied.
      single_v := (others => x"00");
      single_v(0) := x"FF";
      prepare_request(
        ONFI_PAGE_PROGRAM, 6 * PAGE_BYTES_C, 1, request_v, x"F0", x"0F"
      );
      send_request(request_v, single_v(0 to 0));
      receive_response(request_v, 0, actual_v);

      prepare_request(ONFI_READ, 6 * PAGE_BYTES_C, 1, request_v);
      send_request(request_v);
      receive_response(request_v, 1, actual_v);

      assert actual_v(0) = x"00"
        report "First and last masks not both applied to the same byte"
        severity failure;
    end procedure test_data_transfer;

    procedure test_transaction_ordering is
      variable req_8_v    : avlst_request_header_t;
      variable req_128_v  : avlst_request_header_t;
      variable req_1023_v : avlst_request_header_t;
    begin
      report "TEST: multiple outstanding reads / response ordering"
      severity note;

      prepare_request(ONFI_READ, 1 * PAGE_BYTES_C, 8, req_8_v);
      prepare_request(ONFI_READ, 3 * PAGE_BYTES_C, 128, req_128_v);
      prepare_request(ONFI_READ, 5 * PAGE_BYTES_C, 1023, req_1023_v);

      -- Master holds its response until the tester begins receiving.
      send_request(req_8_v);
      send_request(req_128_v);
      send_request(req_1023_v);

      check_read_data(req_8_v);
      check_read_data(req_128_v);
      check_read_data(req_1023_v);
    end procedure test_transaction_ordering;

  begin
    avlsts_dout_o  <= (others => '0');
    avlsts_valid_o <= '0';
    avlsts_sop_o   <= '0';
    avlsts_eop_o   <= '0';
    avlstm_ready_o <= '0';

    wait_for_clock(startup => true);
    deadline_v := now + TIMEOUT_G;

    assert not is_x(EXPECTED_ID_G)
      report "Invalid expected NAND ID"
      severity failure;

    test_initialization;
    test_mode_switching;
    test_data_transfer;
    test_transaction_ordering;

    -- Catch trailing duplicate response.
    avlstm_ready_o <= '1';
    for i in 1 to 16 loop
      wait_for_clock;
      assert avlstm_valid_i = '0'
        report "Unexpected trailing Avalon-ST response"
        severity failure;
    end loop;

    report "PASS: ONFI integration, 4 groups, 6 HEX datasets, " &
           to_hstring(next_id_v) & " requests" severity note;
    std.env.finish;
    wait;
  end process run_tests;
end architecture behavioral;
