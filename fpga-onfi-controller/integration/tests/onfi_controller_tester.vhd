library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use ieee.std_logic_textio.all;
  use std.textio.all;
  use work.Onfi_Pkg.all;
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
    cmd            : onfi_command_t;
    page           : page_t;
    bytes          : natural range 0 to MAX_BYTES_C;
    first_mask     : byte_t;
    last_mask      : byte_t;
    expected_error : byte_t;
  end record transaction_t;

  type scenario_t is array (positive range <>) of transaction_t;

  constant TESTS_C : scenario_t := (
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", SUCCESS_C),
    (ONFI_BLOCK_ERASE, 0, 0, x"FF", x"FF", SUCCESS_C),
    (ONFI_SET_FEATURES, 0, 4, x"FF", x"FF", SUCCESS_C),
    (ONFI_GET_FEATURES, 0, 4, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 7, 8, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 7, 8, x"FF", x"FF", SUCCESS_C),

    (ONFI_READ, 7, 7, x"FF", x"FF", REQUEST_DDR_C),
    (ONFI_RESET, 0, 0, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 7, 7, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ_ID, 0, 2, x"FF", x"FF", SUCCESS_C),

    (ONFI_BLOCK_ERASE, 0, 0, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 0, 1, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 0, 1, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 1, 8, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 1, 8, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 2, 99, x"0F", x"F0", SUCCESS_C),
    (ONFI_READ, 2, 99, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 3, 128, x"7F", x"FC", SUCCESS_C),
    (ONFI_READ, 3, 128, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 4, 1016, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 4, 1016, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 5, 1023, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 5, 1023, x"FF", x"FF", SUCCESS_C),
    (ONFI_PAGE_PROGRAM, 6, 1, x"3F", x"F8", SUCCESS_C),
    (ONFI_READ, 6, 1, x"FF", x"FF", SUCCESS_C),

    (ONFI_READ, 1, 8, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 3, 128, x"FF", x"FF", SUCCESS_C),
    (ONFI_READ, 5, 1023, x"FF", x"FF", SUCCESS_C)
    -- 29шт.
  );

  -- Send last requests without waiting responses.
  constant FIRST_QUEUED_ID_C : positive := TESTS_C'high - 2;

  impure function load_data(n : positive) return payload_t is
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
  end function load_data;

  type input_data_t is array (page_t) of payload_t;

  constant INPUT_C : input_data_t := (
    0 => load_data(1),
    1 => load_data(8),
    2 => load_data(99),
    3 => load_data(128),
    4 => load_data(1016),
    5 => load_data(1023),
    6 => (others => x"FF"),
    7 => load_data(8)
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
    variable expected_v : payload_t;
    variable beat_v     : avlst_word_t;
    variable actual_v   : byte_t;
    variable lane_v     : natural;

    procedure receive_word(
      signal avlst  : inout avlst_bus_t;
      variable id   : positive;
      variable data : out avlst_word_t;
      variable sop  : boolean := false
      variable eop  : boolean := false
    ) is
      constant DEADLINE_C : time := now + TIMEOUT_G;
      variable held_v     : boolean := false;
      variable saved_v    : avlst_word_t;
    begin
      loop
        wait until rising_edge(clk_i) or rst_ni /= '1' for DEADLINE_C - now;

        assert rst_ni = '1'
          report "Reset during response"
          severity failure;

        assert rising_edge(clk_i)
          report "Response timeout, ID " & integer'image(id)
          severity failure;

        avlst.ready <= '1';

        if held_v then
          assert avlst.valid = '1' and avlst.data = saved_v
            report "Response changed during stall"
            severity failure;
        end if;

        if avlst.valid = '1' then
          assert not is_x(avlst.sop) and not is_x(avlst.eop) and
                 (avlst.sop = '1') = sop and (avlst.eop = '1') = eop
            report "Response SOP/EOP mismatch, ID " & integer'image(id)
            severity failure;

          exit when avlst.ready = '1';
          saved_v := avlst.data;
          held_v := true;
        end if;
      end loop;

      data := avlst.data;
    end procedure receive_word;
  begin
    avlst_rsp_io <= (data => (others => 'Z'), ready => '0', others => 'Z');

    wait until rising_edge(clk_i) and rst_ni = '1' for TIMEOUT_G;

    assert rising_edge(clk_i) and rst_ni = '1'
      report "Startup timeout"
      severity failure;

    assert not is_x(EXPECTED_ID_G)
      report "Invalid expected NAND ID"
      severity failure;

    avlst_rsp_io.ready <= '1';

    for id in TESTS_C'range loop
      item_v := TESTS_C(id);
      rx_bytes_v := 0;

      if is_read_command(item_v.cmd) and item_v.expected_error = SUCCESS_C then
        rx_bytes_v := item_v.bytes;
      end if;

      receive_word(avlst_rsp_io, id, words_v(0), sop => true);

      if id = FIRST_QUEUED_ID_C then
        avlst_rsp_io.ready <= '0';
      end if;

      receive_word(avlst_rsp_io, id, words_v(1), eop => rx_bytes_v = 0);
      header_v := avlst_decode_response_header(words_v);

      assert not is_x(words_v(0)) and not is_x(words_v(1))
        report "Invalid response header, ID " & integer'image(id)
        severity failure;

      assert header_v.request_id = conv_std_logic_vector(id, 16) and
             header_v.opcode = command_to_internal_id(item_v.cmd)
        report "Response ID or opcode mismatch, ID " & integer'image(id)
        severity failure;

      assert header_v.error_code = item_v.expected_error and
             header_v.length = conv_std_logic_vector(rx_bytes_v, AVLST_LENGTH_WIDTH_C)
        report "Response status or length mismatch, ID " & integer'image(id)
        severity failure;

      assert words_v(0)(63 downto 42) = (63 downto 42 => '0') and
             words_v(1)(63 downto 16) = x"00000000FFFF"
        report "Invalid response header fields, ID " & integer'image(id)
        severity failure;

      assert (item_v.expected_error = SUCCESS_C and header_v.result = SUCCESS_C) or
             (item_v.expected_error = REQUEST_DDR_C and header_v.result = x"03")
        report "Response result mismatch, ID " & integer'image(id)
        severity failure;

      if item_v.cmd = ONFI_BLOCK_ERASE or item_v.cmd = ONFI_PAGE_PROGRAM then
        assert header_v.nand_sr(6) = '1' and header_v.nand_sr(0) = '0'
          report "NAND status error, ID " & integer'image(id)
          severity failure;
      else
        assert header_v.nand_sr = x"00"
          report "Unexpected NAND status, ID " & integer'image(id)
          severity failure;
      end if;

      if item_v.cmd = ONFI_READ then
        expected_v := (others => x"FF");

        for prev_id in TESTS_C'low to id - 1 loop
          if TESTS_C(prev_id).cmd = ONFI_BLOCK_ERASE and
             TESTS_C(prev_id).expected_error = SUCCESS_C then
            expected_v := (others => x"FF");
          elsif TESTS_C(prev_id).cmd = ONFI_PAGE_PROGRAM and
                TESTS_C(prev_id).expected_error = SUCCESS_C and
                TESTS_C(prev_id).page = item_v.page then
            for i in 0 to TESTS_C(prev_id).bytes - 1 loop
              expected_v(i) := expected_v(i) and INPUT_C(item_v.page)(i);
            end loop;

            expected_v(0) := expected_v(0) and TESTS_C(prev_id).first_mask;
            expected_v(TESTS_C(prev_id).bytes - 1) :=
              expected_v(TESTS_C(prev_id).bytes - 1) and TESTS_C(prev_id).last_mask;
          end if;
        end loop;
      elsif item_v.cmd = ONFI_READ_ID then
        expected_v(0 to 1) := (EXPECTED_ID_G(7 downto 0), EXPECTED_ID_G(15 downto 8));
      elsif item_v.cmd = ONFI_GET_FEATURES then
        expected_v(SYNC_TIMING_MODE_C'range) := SYNC_TIMING_MODE_C;
      end if;

      for i in 0 to rx_bytes_v - 1 loop
        lane_v := i mod LANES_C;

        if lane_v = 0 then
          receive_word(avlst_rsp_io, id, beat_v, eop => i + LANES_C >= rx_bytes_v);
        end if;

        actual_v := beat_v(8 * lane_v + 7 downto 8 * lane_v);

        assert actual_v = expected_v(i)
          report "Read data mismatch, ID " & integer'image(id) & ", byte " & integer'image(i)
          severity failure;
      end loop;

      checked_s <= conv_std_logic_vector(id, checked_s'length);
      report "PASS ID " & integer'image(id);
    end loop;

    report "PASS: all " & integer'image(TESTS_C'length) & " requests";
    std.env.finish;
    wait;
  end process monitor;
end architecture behavioral;
