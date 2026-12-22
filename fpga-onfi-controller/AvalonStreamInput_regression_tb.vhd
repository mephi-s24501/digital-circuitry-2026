library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity AvalonStreamInput_regression_tb is
end entity;

architecture test of AvalonStreamInput_regression_tb is
  subtype word_t is std_logic_vector(63 downto 0);
  type queue_t is (data_fifo, header_fifo, error_fifo);
  type opcode_list_t is array (natural range <>) of natural range 0 to 255;
  constant CONTROLLER_OPCODES_C : opcode_list_t :=
    (16#00#, 16#05#, 16#60#, 16#70#, 16#80#, 16#85#, 16#90#, 16#EC#, 16#EE#, 16#EF#, 16#FF#);
  type expected_write_t is record
    target : queue_t;
    word : word_t;
  end record;
  type expected_writes_t is array (natural range <>) of expected_write_t;

  signal clk_s : std_logic := '0';
  signal reset_n_s : std_logic := '0';
  signal valid_s : std_logic := '0';
  signal sop_s : std_logic := '0';
  signal eop_s : std_logic := '0';
  signal input_s : word_t := (others => '0');
  signal ready_s : std_logic;
  signal data_full_s : std_logic := '0';
  signal hdr_used_words_s : std_logic_vector(4 downto 0) := (others => '0');
  signal err_used_words_s : std_logic_vector(4 downto 0) := (others => '0');
  signal data_out_s : word_t;
  signal hdr_out_s : word_t;
  signal err_out_s : word_t;
  signal data_we_s : std_logic;
  signal hdr_we_s : std_logic;
  signal err_we_s : std_logic;

  function header0(opcode_v, length : natural) return word_t is
    variable word_v : word_t := x"0000000000456700";
  begin
    word_v(7 downto 0) := std_logic_vector(to_unsigned(opcode_v, 8));
    word_v(33 downto 24) := std_logic_vector(to_unsigned(length, 10));
    return word_v;
  end function;

  function header1(first_mask : natural; last_mask : natural := 16#FF#) return word_t is
    -- ADDRESS[39:32] is deliberately FF so checking the old mask field would accept invalid masks.
    variable word_v : word_t := x"000012FF44556677";
  begin
    word_v(55 downto 48) := std_logic_vector(to_unsigned(first_mask, 8));
    word_v(63 downto 56) := std_logic_vector(to_unsigned(last_mask, 8));
    return word_v;
  end function;

  function payload(index_v : natural) return word_t is
  begin
    return x"ABCDEF00" & std_logic_vector(to_unsigned(index_v, 32));
  end function;

  function error_word(code : natural; first_word : word_t) return word_t is
    variable expected_v : word_t := (others => '0');
  begin
    expected_v(41 downto 34) := std_logic_vector(to_unsigned(code, 8));
    expected_v(33 downto 0) := first_word(33 downto 0);
    return expected_v;
  end function;
begin
  clk_s <= not clk_s after 5 ns;

  dut : entity work.avalon_stream_input
    port map (
      sys_clock_i => clk_s,
      sys_reset_ni => reset_n_s,
      avl_st_data_i => input_s,
      avl_st_valid_i => valid_s,
      avl_st_start_of_packet_i => sop_s,
      avl_st_end_of_packet_i => eop_s,
      avl_st_ready_o => ready_s,
      data_fifo_full_i => data_full_s,
      data_fifo_write_data_o => data_out_s,
      data_fifo_write_en_o => data_we_s,
      hdr_fifo_wr_usedw_i => hdr_used_words_s,
      hdr_fifo_write_data_o => hdr_out_s,
      hdr_fifo_write_en_o => hdr_we_s,
      err_fifo_wr_usedw_i => err_used_words_s,
      err_fifo_write_data_o => err_out_s,
      err_fifo_write_en_o => err_we_s
    );

  -- External stimulus must come from the same clock as the DUT.
  p_input_timing : process (reset_n_s, valid_s, sop_s, eop_s, input_s,
                            data_full_s, hdr_used_words_s, err_used_words_s)
  begin
    if now > 0 ns then
      assert clk_s = '1' and clk_s'last_event = 0 ns
        report "External stimulus changed outside the rising edge of Clk_s" severity failure;
    end if;
  end process p_input_timing;

  p_test : process
    variable expected_v : expected_writes_t(0 to 1023);
    variable enqueued_v : natural := 0;
    variable checked_v : natural := 0;
    variable input_transfers_v : natural := 0;

    procedure expect(target : queue_t; word : word_t) is
    begin
      expected_v(enqueued_v) := (target => target, word => word);
      enqueued_v := enqueued_v + 1;
    end procedure;

    procedure expect_headers(first_word, second_word : word_t) is
    begin
      expect(header_fifo, first_word);
      expect(header_fifo, second_word);
    end procedure;

    procedure check_write(target : queue_t; word : word_t; full : std_logic) is
    begin
      assert full = '0' report "Write while " & queue_t'image(target) & " is full" severity failure;
      assert checked_v < enqueued_v report "Unexpected FIFO write" severity failure;
      assert expected_v(checked_v).target = target and expected_v(checked_v).word = word
        report "Output #" & integer'image(checked_v) & ": got " & queue_t'image(target) &
               " 0x" & to_hstring(word) & ", expected " &
               queue_t'image(expected_v(checked_v).target) &
               " 0x" & to_hstring(expected_v(checked_v).word)
        severity failure;
      checked_v := checked_v + 1;
    end procedure;

    procedure tick is
    begin
      wait until rising_edge(clk_s);
      if reset_n_s = '0' then
        assert ready_s = '0' and
               data_we_s = '0' and hdr_we_s = '0' and err_we_s = '0'
          report "Outputs active during reset" severity failure;
      else
        if valid_s = '1' and ready_s = '1' then
          input_transfers_v := input_transfers_v + 1;
        end if;

        if data_we_s = '1' then check_write(data_fifo, data_out_s, data_full_s); end if;
        if hdr_we_s = '1' then check_write(header_fifo, hdr_out_s, '0'); end if;
        if err_we_s = '1' then check_write(error_fifo, err_out_s, '0'); end if;
      end if;
    end procedure;

    -- Called at a rising edge. Hold the word and markers until a transfer.
    procedure send_word(word : word_t; sop, eop : std_logic) is
    begin
      input_s <= word;
      valid_s <= '1';
      sop_s <= sop;
      eop_s <= eop;
      for cycle_v in 1 to 1500 loop
        tick;
        if valid_s = '1' and ready_s = '1' then
          valid_s <= '0';
          sop_s <= '0';
          eop_s <= '0';
          return;
        end if;
      end loop;
      assert false report "Timed out waiting for Avalon-ST READY" severity failure;
    end procedure;

    procedure send_headers(first_word, second_word : word_t; has_data : boolean) is
    begin
      send_word(first_word, '1', '0');
      if has_data then
        send_word(second_word, '0', '0');
      else
        send_word(second_word, '0', '1');
      end if;
    end procedure;

    procedure drain is
    begin
      for cycle_v in 1 to 1500 loop
        tick;
        if checked_v = enqueued_v then
          for extra_cycle_v in 1 to 8 loop tick; end loop;
          return;
        end if;
      end loop;
      assert false report "Missing writes to the output FIFOs" severity failure;
    end procedure;

    procedure reset_dut is
    begin
      tick;
      reset_n_s <= '0';
      wait for 1 ns;
      assert ready_s = '0' and data_we_s = '0' and hdr_we_s = '0' and err_we_s = '0'
        report "Reset must take effect before the next rising edge" severity failure;
      tick;
      reset_n_s <= '1';
    end procedure;

    variable opcode_v : natural;
    variable length_v : natural;
    variable payload_count_v : natural;
    variable checked_before_v : natural;
    variable accepted_before_v : natural;
  begin
    reset_dut;

    -- VALID=0 with SOP set must not start a packet.
    input_s <= header0(16#00#, 8);
    sop_s <= '1';
    eop_s <= '1';
    tick;
    send_word(payload(999), '0', '1');
    drain;

    expect_headers(header0(16#00#, 24), header1(16#A5#));
    checked_before_v := checked_v;
    send_word(header0(16#00#, 24), '1', '0');
    for cycle_v in 1 to 8 loop
      tick;
      assert checked_v = checked_before_v
        report "The parser must wait for Word1 without writing an output or reporting an error"
        severity failure;
    end loop;

    hdr_used_words_s <= std_logic_vector(to_unsigned(15, hdr_used_words_s'length));
    send_word(header1(16#A5#), '0', '1');
    for cycle_v in 1 to 12 loop
      tick;
      assert checked_v = checked_before_v and ready_s = '1'
        report "One free HeaderFIFO slot must block the pair without blocking the host"
        severity failure;
    end loop;
    hdr_used_words_s <= std_logic_vector(to_unsigned(14, hdr_used_words_s'length));
    while checked_v = checked_before_v loop tick; end loop;
    hdr_used_words_s <= std_logic_vector(to_unsigned(15, hdr_used_words_s'length));
    tick;
    assert checked_v = checked_before_v + 2
      report "Word1 must use the reserved slot on the next edge" severity failure;
    hdr_used_words_s <= std_logic_vector(to_unsigned(0, hdr_used_words_s'length));
    drain;
    report "PASS: header register selection across an empty FIFO and HeaderFIFO stalls";

    send_word(header0(16#00#, 32), '1', '0');
    for cycle_v in 1 to 8 loop tick; end loop;
    reset_dut;
    expect_headers(header0(16#00#, 48), header1(16#5A#));
    send_headers(header0(16#00#, 48), header1(16#5A#), false);
    drain;
    report "PASS: reset clears a partially read header and returns the parser to IDLE";

    -- Cover every supported opcode and require data before either header word.
    for index_v in CONTROLLER_OPCODES_C'range loop
      opcode_v := CONTROLLER_OPCODES_C(index_v);
      if opcode_v = 16#80# or opcode_v = 16#85# or opcode_v = 16#EF# then
        expect(data_fifo, payload(opcode_v * 10));
        expect(data_fifo, payload(opcode_v * 10 + 1));
        expect_headers(header0(opcode_v, 10), header1(16#03#, 16#C0#));
        send_headers(header0(opcode_v, 10), header1(16#03#, 16#C0#), true);
        send_word(payload(opcode_v * 10), '0', '0');
        send_word(payload(opcode_v * 10 + 1), '0', '1');
      else
        length_v := 16;
        if opcode_v = 16#60# or opcode_v = 16#70# or opcode_v = 16#FF# then length_v := 0; end if;
        expect_headers(header0(opcode_v, length_v), header1(0));
        send_headers(header0(opcode_v, length_v), header1(0), false);
      end if;
    end loop;
    drain;
    report "PASS: all 11 controller opcodes and FIFO output order";

    -- The downstream FIFO fills on the edge that accepts the first payload word.
    expect(data_fifo, payload(500));
    expect(data_fifo, payload(501));
    expect(data_fifo, payload(502));
    expect_headers(header0(16#80#, 24), header1(16#FF#));
    checked_before_v := checked_v;
    send_headers(header0(16#80#, 24), header1(16#FF#), true);
    send_word(payload(500), '0', '0');
    send_word(payload(501), '0', '0');
    send_word(payload(502), '0', '1');
    while checked_v = checked_before_v loop tick; end loop;
    assert checked_v = checked_before_v + 1 and hdr_we_s = '0'
      report "Only the first payload word may be written before the stall" severity failure;
    data_full_s <= '1';
    for cycle_v in 1 to 3 loop
      tick;
      assert data_out_s = payload(501) and checked_v = checked_before_v + 1 and ready_s = '1'
        report "The second payload word must remain on the registered FIFO output during the stall" severity failure;
    end loop;

    data_full_s <= '0';
    for word_index_v in 1 to 2 loop
      tick;
      assert data_we_s = '1' and hdr_we_s = '0' and checked_v = checked_before_v + 1 + word_index_v
        report "Expected one payload word per clock after clearing DataFIFO full" severity failure;
    end loop;
    tick;
    assert hdr_we_s = '1' and data_we_s = '0' and checked_v = checked_before_v + 4
      report "Header word zero must follow the last payload on the next clock" severity failure;
    drain;
    report "PASS: direct data forwarding, FIFO stall, one word per clock and headers last";

    -- Each rejected request must generate the existing encoded error word, then the original Word1.
    expect(error_fifo, error_word(5, header0(16#80#, 10)));
    expect(error_fifo, header1(16#55#));
    expect(error_fifo, error_word(5, header0(16#80#, 8)));
    expect(error_fifo, header1(16#03#, 16#0F#));
    expect(error_fifo, error_word(3, header0(16#80#, 0)));
    expect(error_fifo, header1(16#55#));
    expect(error_fifo, error_word(3, header0(16#90#, 0)));
    expect(error_fifo, header1(16#55#));
    expect(error_fifo, error_word(2, header0(16#01#, 72)));
    expect(error_fifo, header1(16#55#));
    expect_headers(header0(16#00#, 8), header1(0));
    send_headers(header0(16#80#, 10), header1(16#55#), true);
    send_word(payload(600), '0', '0');
    send_word(payload(601), '0', '1');
    checked_before_v := checked_v;
    err_used_words_s <= std_logic_vector(to_unsigned(15, err_used_words_s'length));
    for cycle_v in 1 to 12 loop
      tick;
      assert checked_v = checked_before_v
        report "One free ErrorFIFO slot must block the pair" severity failure;
    end loop;
    err_used_words_s <= std_logic_vector(to_unsigned(14, err_used_words_s'length));
    while checked_v = checked_before_v loop tick; end loop;
    err_used_words_s <= std_logic_vector(to_unsigned(15, err_used_words_s'length));
    tick;
    assert checked_v = checked_before_v + 2
      report "Error Word1 must use the reserved slot on the next edge" severity failure;
    err_used_words_s <= std_logic_vector(to_unsigned(0, err_used_words_s'length));
    send_headers(header0(16#80#, 8), header1(16#03#, 16#0F#), true);
    send_word(payload(602), '0', '1');
    send_headers(header0(16#80#, 0), header1(16#55#), false);
    send_headers(header0(16#90#, 0), header1(16#55#), false);
    send_headers(header0(16#01#, 72), header1(16#55#), false);
    send_headers(header0(16#00#, 8), header1(0), false);
    drain;
    report "PASS: encoded error followed by Word1, ErrorFIFO backpressure, payload skip and recovery";

    -- Test both mask orientations independently and exercise zero masks.
    for bits_v in 1 to 8 loop
      expect(data_fifo, payload(700 + bits_v));
      expect_headers(header0(16#80#, 8), header1(2 ** bits_v - 1, 256 - 2 ** (8 - bits_v)));
      send_headers(header0(16#80#, 8), header1(2 ** bits_v - 1, 256 - 2 ** (8 - bits_v)), true);
      send_word(payload(700 + bits_v), '0', '1');
    end loop;

    expect(error_fifo, error_word(5, header0(16#80#, 8)));
    expect(error_fifo, header1(0, 16#80#));
    send_headers(header0(16#80#, 8), header1(0, 16#80#), true);
    send_word(payload(709), '0', '1');

    expect(error_fifo, error_word(5, header0(16#80#, 8)));
    expect(error_fifo, header1(16#01#, 0));
    send_headers(header0(16#80#, 8), header1(16#01#, 0), true);
    send_word(payload(710), '0', '1');
    drain;
    report "PASS: eight valid values per mask, reversed orientation and zero mask rejection";

    -- Block the parser and fill all 512 input cells with three maximum packets and one shorter packet.
    reset_dut;
    err_used_words_s <= std_logic_vector(to_unsigned(16, err_used_words_s'length));
    checked_before_v := checked_v;
    accepted_before_v := input_transfers_v;
    for packet_v in 0 to 3 loop
      length_v := 1023;
      if packet_v = 3 then length_v := 960; end if;
      payload_count_v := (length_v + 7) / 8;
      for word_index_v in 0 to payload_count_v - 1 loop
        expect(data_fifo, payload(1000 + packet_v * 128 + word_index_v));
      end loop;
      expect_headers(header0(16#80#, length_v), header1(16#FF#));
      send_headers(header0(16#80#, length_v), header1(16#FF#), true);
      for word_index_v in 0 to payload_count_v - 2 loop
        send_word(payload(1000 + packet_v * 128 + word_index_v), '0', '0');
      end loop;
      send_word(payload(1000 + packet_v * 128 + payload_count_v - 1), '0', '1');
    end loop;
    tick;
    assert input_transfers_v - accepted_before_v = 512 and ready_s = '0' and checked_v = checked_before_v
      report "Expected exactly 512 cells with the parser blocked" severity failure;

    expect_headers(header0(16#FF#, 0), header1(0));
    input_s <= header0(16#FF#, 0);
    valid_s <= '1';
    sop_s <= '1';
    eop_s <= '0';
    accepted_before_v := input_transfers_v;
    for cycle_v in 1 to 3 loop
      tick;
      assert input_transfers_v = accepted_before_v report "Accepted input while FIFO was full" severity failure;
    end loop;
    err_used_words_s <= std_logic_vector(to_unsigned(0, err_used_words_s'length));
    while input_transfers_v = accepted_before_v loop tick; end loop;
    valid_s <= '0';
    send_word(header1(0), '0', '1');
    drain;
    report "PASS: exact 512-word capacity, READY stall and FIFO address wraparound";

    wait for 1 ns;
    report "ALL TESTS PASSED";
    stop;
    wait;
  end process p_test;

  p_timeout : process
  begin
    wait for 50 us;
    assert false report "Testbench watchdog timeout" severity failure;
    wait;
  end process p_timeout;
end architecture test;
