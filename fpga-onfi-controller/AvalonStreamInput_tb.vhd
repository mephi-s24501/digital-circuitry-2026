library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity AvalonStreamInput_tb is
end entity;

architecture test of AvalonStreamInput_tb is
  subtype word_t is std_logic_vector(63 downto 0);
  type scenario_t is (read_request, write_request, invalid_mask_request);

  -- Word0[7:0] = opcode, Word0[33:24] = LENGTH in bytes.
  -- Word1: LAST_MASK[63:56], FIRST_MASK[55:48], ADDRESS[47:0].
  constant READ_WORD0_C  : word_t := x"0000000008000000";
  constant READ_WORD1_C  : word_t := x"0000123456789ABC";
  constant WRITE_WORD0_C : word_t := x"0000000010000080";
  constant WRITE_WORD1_C : word_t := x"FFFF123456789ABC";
  constant INVALID_MASK_WORD0_C : word_t := x"0000000010BEEF80";
  constant INVALID_MASK_WORD1_C : word_t := x"FF55FEDCBA987654";
  constant EXPECTED_MASK_ERROR_WORD0_C : word_t := x"0000001410BEEF80";
  constant DATA0_C      : word_t := x"1111111111111111";
  constant DATA1_C      : word_t := x"2222222222222222";

  signal clk_s : std_logic := '0';
  signal reset_n_s : std_logic := '0';
  signal valid_s : std_logic := '0';
  signal sop_s : std_logic := '0';
  signal eop_s : std_logic := '0';
  signal input_s : word_t := (others => '0');
  signal ready_s : std_logic;
  signal data_out_s : word_t;
  signal hdr_out_s : word_t;
  signal err_out_s : word_t;
  signal data_we_s : std_logic;
  signal hdr_we_s : std_logic;
  signal err_we_s : std_logic;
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
      data_fifo_full_i => '0',
      data_fifo_write_data_o => data_out_s,
      data_fifo_write_en_o => data_we_s,
      hdr_fifo_wr_usedw_i => (others => '0'),
      hdr_fifo_write_data_o => hdr_out_s,
      hdr_fifo_write_en_o => hdr_we_s,
      err_fifo_wr_usedw_i => (others => '0'),
      err_fifo_write_data_o => err_out_s,
      err_fifo_write_en_o => err_we_s
    );

  -- External stimulus must come from the same clock as the DUT.
  p_input_timing : process (reset_n_s, valid_s, sop_s, eop_s, input_s)
  begin
    if now > 0 ns then
      if not (clk_s = '1' and clk_s'last_event = 0 ns) then
        report "External stimulus changed outside the rising edge of Clk_s" severity failure;
      end if;
    end if;
  end process p_input_timing;

  p_test : process
    variable expected_word0_v : word_t;
    variable expected_word1_v : word_t;
    variable scenario_v : scenario_t := read_request;
    variable expected_payload_words_v : natural := 0;
    variable accepted_input_words_v : natural := 0;
    variable accepted_payload_words_v : natural := 0;
    variable written_data_words_v : natural := 0;
    variable written_header_words_v : natural := 0;
    variable written_error_words_v : natural := 0;

    procedure start_scenario(scenario : scenario_t; word0, word1 : word_t;
                            payload_words : natural) is
    begin
      wait until rising_edge(clk_s);
      scenario_v := scenario;
      expected_word0_v := word0;
      expected_word1_v := word1;
      expected_payload_words_v := payload_words;
      accepted_input_words_v := 0;
      accepted_payload_words_v := 0;
      written_data_words_v := 0;
      written_header_words_v := 0;
      written_error_words_v := 0;
    end procedure;

    procedure tick is
      variable length_v : natural;
    begin
      wait until rising_edge(clk_s);
      if err_we_s = '1' then
        if not (scenario_v = invalid_mask_request and written_error_words_v < 2) then
          report "Unexpected write to ErrorFIFO" severity failure;
        end if;
        if written_error_words_v = 0 then
          if not (err_out_s = EXPECTED_MASK_ERROR_WORD0_C) then
            report "Wrong ErrorFIFO Word0: expected error code 0x05 in bits [41:34]" severity failure;
          end if;
        else
          if not (err_out_s = expected_word1_v) then
            report "ErrorFIFO must preserve the original Word1" severity failure;
          end if;
        end if;
        report "OUT ErrFIFO Word" & integer'image(written_error_words_v) &
               "=0x" & to_hstring(err_out_s);
        written_error_words_v := written_error_words_v + 1;
      end if;

      if valid_s = '1' and ready_s = '1' then
        if accepted_input_words_v = 0 then
          length_v := to_integer(unsigned(input_s(33 downto 24)));
          report "IN  Word0=0x" & to_hstring(input_s) &
                 "  OPCODE=0x" & to_hstring(input_s(7 downto 0)) &
                 "  LENGTH=" & integer'image(length_v) & " bytes";
        elsif accepted_input_words_v = 1 then
          if scenario_v = read_request then
            report "IN  Word1=0x" & to_hstring(input_s) & "  Masks not used for READ";
          else
            report "IN  Word1=0x" & to_hstring(input_s) &
                   "  FIRST_MASK=0x" & to_hstring(input_s(55 downto 48)) &
                   "  LAST_MASK=0x" & to_hstring(input_s(63 downto 56));
          end if;
        else
          report "IN  DATA[" & integer'image(accepted_payload_words_v) &
                 "]=0x" & to_hstring(input_s);
          accepted_payload_words_v := accepted_payload_words_v + 1;
        end if;
        accepted_input_words_v := accepted_input_words_v + 1;
      end if;

      if data_we_s = '1' then
        if not (scenario_v /= invalid_mask_request and written_data_words_v < expected_payload_words_v) then
          report "Unexpected write to DataFIFO" severity failure;
        end if;
        if written_data_words_v = 0 then
          if not (data_out_s = DATA0_C) then
            report "Wrong first payload word" severity failure;
          end if;
        else
          if not (data_out_s = DATA1_C) then
            report "Wrong second payload word" severity failure;
          end if;
        end if;
        report "OUT DataFIFO DATA[" & integer'image(written_data_words_v) &
               "]=0x" & to_hstring(data_out_s);
        written_data_words_v := written_data_words_v + 1;
      end if;

      if hdr_we_s = '1' then
        if not (scenario_v /= invalid_mask_request) then
          report "An invalid packet must not write to HeaderFIFO" severity failure;
        end if;
        if not (data_we_s = '0' and written_data_words_v = expected_payload_words_v) then
          report "Header was written before all data words reached DataFIFO" severity failure;
        end if;
        if not (written_header_words_v < 2) then
          report "Extra header word" severity failure;
        end if;
        if written_header_words_v = 0 then
          if not (hdr_out_s = expected_word0_v) then
            report "Wrong header Word0" severity failure;
          end if;
        else
          if not (hdr_out_s = expected_word1_v) then
            report "Wrong header Word1" severity failure;
          end if;
        end if;
        report "OUT HdrFIFO Word" & integer'image(written_header_words_v) &
               "=0x" & to_hstring(hdr_out_s);
        written_header_words_v := written_header_words_v + 1;
      end if;
    end procedure;

    -- Called at a rising edge. This word can transfer starting at the next edge.
    procedure send_word(word : word_t; sop, eop : std_logic) is
    begin
      input_s <= word;
      sop_s <= sop;
      eop_s <= eop;
      valid_s <= '1';
      for cycle_v in 1 to 20 loop
        tick;
        if valid_s = '1' and ready_s = '1' then
          valid_s <= '0';
          sop_s <= '0';
          eop_s <= '0';
          return;
        end if;
      end loop;
      report "Timed out waiting for Avalon-ST READY" severity failure;
    end procedure;

    procedure check_scenario is
      variable expected_data_writes_v : natural := expected_payload_words_v;
      variable expected_header_writes_v : natural := 2;
      variable expected_error_writes_v : natural := 0;
    begin
      if scenario_v = invalid_mask_request then
        expected_data_writes_v := 0;
        expected_header_writes_v := 0;
        expected_error_writes_v := 2;
      end if;

      for cycle_v in 1 to 16 loop
        tick;
        exit when written_data_words_v = expected_data_writes_v and
                  written_header_words_v = expected_header_writes_v and
                  written_error_words_v = expected_error_writes_v;
      end loop;
      if not (accepted_input_words_v = 2 + expected_payload_words_v and
              accepted_payload_words_v = expected_payload_words_v and
              written_data_words_v = expected_data_writes_v and
              written_header_words_v = expected_header_writes_v and
              written_error_words_v = expected_error_writes_v) then
        report "Wrong number of accepted or written words" severity failure;
      end if;
      report "PASS " & scenario_t'image(scenario_v) &
             "  input=" & integer'image(accepted_input_words_v) &
             "  payload=" & integer'image(accepted_payload_words_v) &
             "  DataFIFO writes=" & integer'image(written_data_words_v) &
             "  HdrFIFO writes=" & integer'image(written_header_words_v) &
             "  ErrFIFO writes=" & integer'image(written_error_words_v);
      for cycle_v in 1 to 4 loop
        tick;
      end loop;
    end procedure;
  begin
    for cycle_v in 1 to 2 loop tick; end loop;
    reset_n_s <= '1';

    start_scenario(read_request, READ_WORD0_C, READ_WORD1_C, 0);
    report "=== 1. READ: request 8 bytes, send only Word0 and Word1 ===";
    send_word(READ_WORD0_C, '1', '0');
    send_word(READ_WORD1_C, '0', '1');
    check_scenario;

    start_scenario(write_request, WRITE_WORD0_C, WRITE_WORD1_C, 2);
    report "=== 2. WRITE: 16 bytes, two payload words ===";
    send_word(WRITE_WORD0_C, '1', '0');
    send_word(WRITE_WORD1_C, '0', '0');
    send_word(DATA0_C, '0', '0');
    send_word(DATA1_C, '0', '1');
    check_scenario;

    start_scenario(invalid_mask_request, INVALID_MASK_WORD0_C, INVALID_MASK_WORD1_C, 2);
    report "=== 3. WRITE with invalid FIRST_MASK=0x55: discard two data words and report 0x05 ===";
    send_word(INVALID_MASK_WORD0_C, '1', '0');
    send_word(INVALID_MASK_WORD1_C, '0', '0');
    send_word(DATA0_C, '0', '0');
    send_word(DATA1_C, '0', '1');
    check_scenario;

    wait for 1 ns;
    report "ALL TESTS PASSED";
    stop;
    wait;
  end process p_test;

  p_timeout : process
  begin
    wait for 2 us;
    report "Testbench watchdog timeout" severity failure;
    wait;
  end process p_timeout;
end architecture test;
