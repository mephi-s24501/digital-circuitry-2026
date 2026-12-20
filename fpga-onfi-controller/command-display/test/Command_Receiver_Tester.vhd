library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use std.env.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives Command_Receiver with a header and the matching PAYLOAD_IN words,
-- then checks cmd_o, col_o and row_o on load_o.
--
-- The stimulus follows the contract between the PHY and Command_Receiver:
--   * queue data is driven on the cycle after the corresponding req_i pulse;
--   * header_req_i is never asserted while a payload is being received;
--   * at least one idle cycle separates the last payload_req_i from the
--     next header_req_i.
--
-- Each test case is one command from the ONFI command set.  The address
-- bytes are chosen so that byte order and the mapping to the 16-bit row/col
-- outputs are visible in the checks.  The unused high bytes of the last
-- payload word are left at zero, as the specification requires.
entity Command_Receiver_Tester is
  generic (
    CLK_PERIOD_G : time := 8 ns
  );
  port (
    clk_o  : out std_logic;
    rst_no : out std_logic;

    header_o     : out std_logic_vector(63 downto 0);
    header_req_o : out std_logic;

    payload_o     : out std_logic_vector(63 downto 0);
    payload_req_o : out std_logic;

    load_i : in std_logic;
    cmd_i  : in onfi_command_t;
    row_i  : in std_logic_vector(15 downto 0);
    col_i  : in std_logic_vector(15 downto 0)
  );
end entity Command_Receiver_Tester;

architecture sim of Command_Receiver_Tester is

  constant NAME_LEN_C     : natural := 24;
  constant LOAD_TIMEOUT_C : natural := 16;

  type test_case_t is record
    title      : string(1 to NAME_LEN_C);
    cmd1       : byte_t;
    cmd2       : byte_t;
    cmd2_en    : std_logic;
    col_cnt    : natural range 0 to 15;
    row_cnt    : natural range 0 to 15;
    data_len   : natural range 0 to 768;
    has_data   : boolean;
    col_bytes  : byte_array_t(0 to 15);
    row_bytes  : byte_array_t(0 to 15);
    data_bytes : byte_array_t(0 to 7);
    expected   : onfi_command_t;
  end record;

  type test_case_array_t is array (natural range <>) of test_case_t;

  -- Fixed-width title, so that the record type stays constrained.
  function pad_name (
    constant s : in string
  ) return string is
    variable title_v : string(1 to NAME_LEN_C) := (others => ' ');
  begin
    for i in 1 to NAME_LEN_C loop
      if (i <= s'length) then
        title_v(i) := s(s'low + i - 1);
      end if;
    end loop;
    return title_v;
  end function pad_name;

  constant TEST_CASES_C : test_case_array_t := (
    -- 00h / 30h: Read, 2-byte column and 3-byte row address.
    (
      title      => pad_name("read 00/30"),
      cmd1       => x"00",
      cmd2       => x"30",
      cmd2_en    => '1',
      col_cnt    => 2,
      row_cnt    => 3,
      data_len   => 16,
      has_data   => false,
      col_bytes  => (0 => x"34", 1 => x"12", others => x"00"),
      row_bytes  => (0 => x"78", 1 => x"56", 2 => x"9A", others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ
    ),
    -- 05h / E0h: Change Read Column, column address only.
    (
      title      => pad_name("change read column"),
      cmd1       => x"05",
      cmd2       => x"E0",
      cmd2_en    => '1',
      col_cnt    => 2,
      row_cnt    => 0,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0 => x"0F", 1 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_CHANGE_READ_COLUMN
    ),
    -- 60h / D0h: Block Erase, row address only.
    (
      title      => pad_name("block erase"),
      cmd1       => x"60",
      cmd2       => x"D0",
      cmd2_en    => '1',
      col_cnt    => 0,
      row_cnt    => 3,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (others => x"00"),
      row_bytes  => (0 => x"AB", 1 => x"CD", 2 => x"EF", others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_BLOCK_ERASE
    ),
    -- 70h: Read Status, no address and no payload.
    (
      title      => pad_name("read status"),
      cmd1       => x"70",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 1,
      has_data   => false,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ_STATUS
    ),
    -- 80h / 10h: Page Program, address followed by write data.
    (
      title      => pad_name("page program"),
      cmd1       => x"80",
      cmd2       => x"10",
      cmd2_en    => '1',
      col_cnt    => 2,
      row_cnt    => 3,
      data_len   => 8,
      has_data   => true,
      col_bytes  => (0 => x"22", 1 => x"11", others => x"00"),
      row_bytes  => (0 => x"44", 1 => x"33", 2 => x"99", others => x"00"),
      data_bytes => (0 => x"80", 1 => x"81", 2 => x"82", 3 => x"83",
                     4 => x"84", 5 => x"85", 6 => x"86", 7 => x"87"),
      expected   => ONFI_PAGE_PROGRAM
    ),
    -- 85h: Change Write Column, column address only.
    (
      title      => pad_name("change write column"),
      cmd1       => x"85",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 2,
      row_cnt    => 0,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0 => x"08", 1 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_CHANGE_WRITE_COLUMN
    ),
    -- 90h: Read ID, one address byte 00h.
    (
      title      => pad_name("read id"),
      cmd1       => x"90",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 0,
      data_len   => 4,
      has_data   => false,
      col_bytes  => (0 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ_ID
    ),
    -- ECh: Read Parameter Page, no address, READ DATA_LEN bytes.
    (
      title      => pad_name("read parameter page"),
      cmd1       => x"EC",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 256,
      has_data   => false,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ_PARAMETER_PAGE
    ),
    -- FFh: Reset, no address and no payload.
    (
      title      => pad_name("reset"),
      cmd1       => x"FF",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_RESET
    ),
    -- EFh: Set Features, FA is the column, P1..P4 are the data bytes.
    (
      title      => pad_name("set features"),
      cmd1       => x"EF",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 0,
      data_len   => 4,
      has_data   => true,
      col_bytes  => (0 => x"01", others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (0 => x"10", 1 => x"00", 2 => x"00", 3 => x"00",
                     others => x"00"),
      expected   => ONFI_SET_FEATURES
    ),
    -- EEh: Get Features, FA is the column, P1..P4 are read back.
    (
      title      => pad_name("get features"),
      cmd1       => x"EE",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 0,
      data_len   => 4,
      has_data   => false,
      col_bytes  => (0 => x"01", others => x"00"),
      row_bytes  => (others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_GET_FEATURES
    ),
    -- 00h with CMD2_EN = 0: only the first command cycle is encoded.
    (
      title      => pad_name("read single-cycle"),
      cmd1       => x"00",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 1,
      data_len   => 8,
      has_data   => false,
      col_bytes  => (0 => x"7E", others => x"00"),
      row_bytes  => (0 => x"2B", others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ
    ),
    -- Maximum address width supported by the header fields: 30 bytes.
    (
      title      => pad_name("wide address"),
      cmd1       => x"00",
      cmd2       => x"30",
      cmd2_en    => '1',
      col_cnt    => 15,
      row_cnt    => 15,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0  => x"10", 1  => x"11", 2  => x"12", 3  => x"13",
                     4  => x"14", 5  => x"15", 6  => x"16", 7  => x"17",
                     8  => x"18", 9  => x"19", 10 => x"1A", 11 => x"1B",
                     12 => x"1C", 13 => x"1D", 14 => x"1E", 15 => x"00"),
      row_bytes  => (0  => x"40", 1  => x"41", 2  => x"42", 3  => x"43",
                     4  => x"44", 5  => x"45", 6  => x"46", 7  => x"47",
                     8  => x"48", 9  => x"49", 10 => x"4A", 11 => x"4B",
                     12 => x"4C", 13 => x"4D", 14 => x"4E", 15 => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ
    ),
    -- Exactly one payload word of address bytes (8 bytes).
    (
      title      => pad_name("address 8 bytes"),
      cmd1       => x"00",
      cmd2       => x"30",
      cmd2_en    => '1',
      col_cnt    => 4,
      row_cnt    => 4,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0 => x"01", 1 => x"02", 2 => x"03", 3 => x"04",
                     others => x"00"),
      row_bytes  => (0 => x"05", 1 => x"06", 2 => x"07", 3 => x"08",
                     others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ
    ),
    -- Address crosses a payload-word boundary (9 bytes).
    (
      title      => pad_name("address 9 bytes"),
      cmd1       => x"00",
      cmd2       => x"30",
      cmd2_en    => '1',
      col_cnt    => 4,
      row_cnt    => 5,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0 => x"11", 1 => x"22", 2 => x"33", 3 => x"44",
                     others => x"00"),
      row_bytes  => (0 => x"55", 1 => x"66", 2 => x"77", 3 => x"88",
                     4 => x"99", others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_READ
    ),
    (
      title      => pad_name("bad command"),
      cmd1       => x"62",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 1,
      data_len   => 0,
      has_data   => false,
      col_bytes  => (0 => x"11", others => x"00"),
      row_bytes  => (0 => x"55", others => x"00"),
      data_bytes => (others => x"00"),
      expected   => ONFI_ERROR
    )
  );

  signal clk_s : std_logic := '0';

  -- Total number of bytes the PHY would read for this transaction.  For a
  -- write command the data bytes follow the address in PAYLOAD_IN.
  function payload_len (
    constant tc : in test_case_t
  ) return natural is
  begin
    if (tc.has_data) then
      return tc.col_cnt + tc.row_cnt + tc.data_len;
    end if;
    return tc.col_cnt + tc.row_cnt;
  end function payload_len;

  function payload_words (
    constant tc : in test_case_t
  ) return natural is
    constant LEN_C : natural := payload_len(tc);
  begin
    return (LEN_C + 7) / 8;
  end function payload_words;

  function address_words (
    constant tc : in test_case_t
  ) return natural is
    constant LEN_C : natural := tc.col_cnt + tc.row_cnt;
  begin
    return (LEN_C + 7) / 8;
  end function address_words;

  function payload_byte (
    constant tc : in test_case_t;
    constant i  : in natural
  ) return byte_t is
  begin
    if (i < tc.col_cnt) then
      return tc.col_bytes(i);
    elsif (i < tc.col_cnt + tc.row_cnt) then
      return tc.row_bytes(i - tc.col_cnt);
    end if;
    return tc.data_bytes(i - tc.col_cnt - tc.row_cnt);
  end function payload_byte;

  function payload_word (
    constant tc : in test_case_t;
    constant w  : in natural
  ) return std_logic_vector is
    constant LEN_C : natural := payload_len(tc);
    variable word_v : std_logic_vector(63 downto 0) := (others => '0');
    variable idx_v  : natural;
  begin
    for b in 0 to 7 loop
      idx_v := w * 8 + b;
      if (idx_v < LEN_C) then
        word_v(8 * b + 7 downto 8 * b) := payload_byte(tc, idx_v);
      end if;
    end loop;
    return word_v;
  end function payload_word;

  -- The row/col outputs are 16 bits wide, so a wider address is truncated
  -- to its least significant two bytes (the first two bytes in the payload).
  function expected_col (
    constant tc : in test_case_t
  ) return std_logic_vector is
    variable col_v : std_logic_vector(15 downto 0) := (others => '0');
  begin
    for i in 0 to 1 loop
      if (i < tc.col_cnt) then
        col_v(8 * i + 7 downto 8 * i) := tc.col_bytes(i);
      end if;
    end loop;
    return col_v;
  end function expected_col;

  function expected_row (
    constant tc : in test_case_t
  ) return std_logic_vector is
    variable row_v : std_logic_vector(15 downto 0) := (others => '0');
  begin
    for i in 0 to 1 loop
      if (i < tc.row_cnt) then
        row_v(8 * i + 7 downto 8 * i) := tc.row_bytes(i);
      end if;
    end loop;
    return row_v;
  end function expected_row;

  function make_header (
    constant tc : in test_case_t
  ) return fsm_header_in_t is
    variable header_v : fsm_header_in_t;
  begin
    header_v.id       := x"1234";
    header_v.cmd1     := tc.cmd1;
    header_v.cmd2     := tc.cmd2;
    header_v.cmd2_en  := tc.cmd2_en;
    header_v.col_cnt  := conv_std_logic_vector(tc.col_cnt, 4);
    header_v.row_cnt  := conv_std_logic_vector(tc.row_cnt, 4);
    header_v.data_len := conv_std_logic_vector(tc.data_len, 16);
    return header_v;
  end function make_header;

  procedure check_outputs (
    constant tc  : in test_case_t;
    signal cmd   : in onfi_command_t;
    signal row   : in std_logic_vector(15 downto 0);
    signal col   : in std_logic_vector(15 downto 0)
  ) is
    constant EXP_COL_C : std_logic_vector(15 downto 0) := expected_col(tc);
    constant EXP_ROW_C : std_logic_vector(15 downto 0) := expected_row(tc);
  begin
    assert (cmd = tc.expected)
      report tc.title & ": expected command " & onfi_command_t'image(tc.expected) &
             ", got " & onfi_command_t'image(cmd)
      severity failure;
    assert (col = EXP_COL_C)
      report tc.title & ": expected col 0x" & to_hstring(EXP_COL_C) &
             ", got 0x" & to_hstring(col)
      severity failure;
    assert (row = EXP_ROW_C)
      report tc.title & ": expected row 0x" & to_hstring(EXP_ROW_C) &
             ", got 0x" & to_hstring(row)
      severity failure;
  end procedure check_outputs;

  -- Sample load_o and, when it is asserted, check that the outputs belong to
  -- the transaction and that at least the whole address has been read.
  procedure check_load (
    constant tc             : in    test_case_t;
    signal load             : in    std_logic;
    signal cmd              : in    onfi_command_t;
    signal row              : in    std_logic_vector(15 downto 0);
    signal col              : in    std_logic_vector(15 downto 0);
    constant captured_words : in    natural;
    constant address_words  : in    natural;
    variable load_seen      : inout boolean
  ) is
  begin
    if (load = '1') then
      assert (not load_seen)
        report tc.title & ": load_o asserted more than once"
        severity failure;
      assert (captured_words >= address_words)
        report tc.title & ": load_o asserted before the whole address was read"
        severity failure;
      check_outputs(tc, cmd, row, col);
      load_seen := true;
    end if;
  end procedure check_load;

  -- The queues feeding Command_Receiver are not show-ahead: a read request
  -- only makes the data available on the following cycle.  Assert
  -- header_req for one cycle, then drive the header word on the next cycle
  -- so that the receiver latches it on the next rising edge.
  procedure send_header (
    signal clk        : in  std_logic;
    signal header     : out std_logic_vector(63 downto 0);
    signal header_req : out std_logic;
    constant tc       : in  test_case_t
  ) is
  begin
    wait until falling_edge(clk);
    header_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header_req <= '0';
    header     <= fsm_header_to_vector(make_header(tc));
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header     <= (others => '0');
  end procedure send_header;

  -- Stream COL + ROW (+ DATA for writes) words into PAYLOAD_IN.  Each word
  -- takes two cycles: the request is asserted first, and the word itself is
  -- driven on the following cycle, as required by a non-show-ahead queue.
  -- load_o may assert before the tail of a write payload, so it is checked
  -- on every word.  It must never assert before all address bytes have been
  -- read.
  procedure send_payload (
    signal clk         : in    std_logic;
    signal payload     : out   std_logic_vector(63 downto 0);
    signal payload_req : out   std_logic;
    signal load        : in    std_logic;
    signal cmd         : in    onfi_command_t;
    signal row         : in    std_logic_vector(15 downto 0);
    signal col         : in    std_logic_vector(15 downto 0);
    constant tc        : in    test_case_t;
    variable load_seen : inout boolean
  ) is
    constant WORDS_C      : natural := payload_words(tc);
    constant ADDR_WORDS_C : natural := address_words(tc);
  begin
    for w in 0 to WORDS_C - 1 loop
      -- The load for a wide address may already be visible at the start of
      -- the request cycle for the following word.
      wait until falling_edge(clk);
      check_load(tc, load, cmd, row, col, w, ADDR_WORDS_C, load_seen);

      -- Request cycle: the queue output is not valid yet.
      payload_req <= '1';
      wait until rising_edge(clk);

      -- Data cycle: the word is valid now and is latched on this edge.
      wait until falling_edge(clk);
      payload_req <= '0';
      payload     <= payload_word(tc, w);
      wait until rising_edge(clk);
      wait until falling_edge(clk);
      check_load(tc, load, cmd, row, col, w + 1, ADDR_WORDS_C, load_seen);
    end loop;

    -- A transaction without address bytes has no payload words, but its
    -- load_o still appears one cycle after the header data was latched.
    if (WORDS_C = 0) then
      wait until falling_edge(clk);
      check_load(tc, load, cmd, row, col, 0, 0, load_seen);
    end if;

    payload_req <= '0';
    payload     <= (others => '0');
  end procedure send_payload;

  procedure wait_for_load (
    signal clk         : in    std_logic;
    signal load        : in    std_logic;
    signal cmd         : in    onfi_command_t;
    signal row         : in    std_logic_vector(15 downto 0);
    signal col         : in    std_logic_vector(15 downto 0);
    constant tc        : in    test_case_t;
    variable load_seen : inout boolean
  ) is
  begin
    for i in 1 to LOAD_TIMEOUT_C loop
      exit when load_seen;

      if (load = '1') then
        check_outputs(tc, cmd, row, col);
        load_seen := true;
      else
        wait until falling_edge(clk);
      end if;
    end loop;

    assert load_seen
      report tc.title & ": load_o did not assert"
      severity failure;
  end procedure wait_for_load;

  -- load_o is a strobe: after the transaction it must drop and stay low.
  procedure check_load_pulse (
    signal clk  : in std_logic;
    signal load : in std_logic;
    constant tc : in test_case_t
  ) is
  begin
    for i in 1 to 3 loop
      wait until falling_edge(clk);
      assert (load = '0')
        report tc.title & ": load_o did not return low"
        severity failure;
    end loop;
  end procedure check_load_pulse;

  procedure run_case (
    signal clk         : in  std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    signal load        : in  std_logic;
    signal cmd         : in  onfi_command_t;
    signal row         : in  std_logic_vector(15 downto 0);
    signal col         : in  std_logic_vector(15 downto 0);
    constant tc        : in  test_case_t
  ) is
    variable load_seen_v : boolean := false;
  begin
    send_header(clk, header, header_req, tc);
    send_payload(clk, payload, payload_req, load, cmd, row, col, tc, load_seen_v);
    wait_for_load(clk, load, cmd, row, col, tc, load_seen_v);
    check_load_pulse(clk, load, tc);
  end procedure run_case;

  -- Send the second header exactly when the contract allows it: one idle
  -- cycle after the last payload_req_i.  At that edge the first load_o is
  -- still visible, while the new header is being latched.
  procedure run_min_gap (
    signal clk         : in  std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    signal load        : in  std_logic;
    signal cmd         : in  onfi_command_t;
    signal row         : in  std_logic_vector(15 downto 0);
    signal col         : in  std_logic_vector(15 downto 0);
    constant tc_a      : in  test_case_t;
    constant tc_b      : in  test_case_t
  ) is
    variable load_a_v : boolean := false;
    variable load_b_v : boolean := false;
  begin
    send_header(clk, header, header_req, tc_a);
    send_payload(clk, payload, payload_req, load, cmd, row, col, tc_a, load_a_v);

    -- send_payload returned on the falling edge after the last payload word
    -- was latched.  The last payload_req_i was one cycle earlier, so this
    -- cycle is exactly the single idle cycle the contract requires.  Assert
    -- the next header request now; its header word follows one cycle later.
    header_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);

    assert (load = '1')
      report "min gap: first transaction lost its load_o"
      severity failure;
    assert (not load_a_v)
      report "min gap: load_o asserted more than once"
      severity failure;
    check_outputs(tc_a, cmd, row, col);
    load_a_v := true;

    header_req <= '0';
    header     <= fsm_header_to_vector(make_header(tc_b));
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header     <= (others => '0');

    send_payload(clk, payload, payload_req, load, cmd, row, col, tc_b, load_b_v);
    wait_for_load(clk, load, cmd, row, col, tc_b, load_b_v);
    check_load_pulse(clk, load, tc_b);
  end procedure run_min_gap;

  -- Send a second header before the first transaction's payload was read.
  -- The receiver must report ONFI_ERROR and must not lose the second header:
  -- its payload and load_o must still be processed afterwards.
  procedure run_unexpected_header_test (
    signal clk         : in  std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    signal load        : in  std_logic;
    signal cmd         : in  onfi_command_t;
    signal row         : in  std_logic_vector(15 downto 0);
    signal col         : in  std_logic_vector(15 downto 0);
    constant tc_a      : in  test_case_t;
    constant tc_b      : in  test_case_t
  ) is
    variable load_b_v     : boolean := false;
    variable error_seen_v : boolean := false;
  begin
    send_header(clk, header, header_req, tc_a);

    -- The first transaction still expects payload.  Send the next header now.
    wait until falling_edge(clk);
    header_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header_req <= '0';
    header     <= fsm_header_to_vector(make_header(tc_b));
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header     <= (others => '0');

    -- The receiver reports the protocol error once.
    for i in 1 to LOAD_TIMEOUT_C loop
      exit when error_seen_v;
      if (load = '1') then
        assert (cmd = ONFI_ERROR)
          report "unexpected header: expected ONFI_ERROR, got " & onfi_command_t'image(cmd)
          severity failure;
        error_seen_v := true;
      else
        wait until falling_edge(clk);
      end if;
    end loop;

    assert error_seen_v
      report "unexpected header: ONFI_ERROR load_o did not assert"
      severity failure;

    -- The second header must still be processed normally.
    send_payload(clk, payload, payload_req, load, cmd, row, col, tc_b, load_b_v);
    wait_for_load(clk, load, cmd, row, col, tc_b, load_b_v);
    check_load_pulse(clk, load, tc_b);
  end procedure run_unexpected_header_test;

  procedure run_reset_test (
    signal clk         : in  std_logic;
    signal rst_n       : out std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    signal load        : in  std_logic;
    constant tc        : in  test_case_t
  ) is
  begin
    send_header(clk, header, header_req, tc);

    -- Start the address payload.  Assert the request first, then present the
    -- first word on the following cycle (non-show-ahead queue), and reset
    -- right after that word has been latched.
    wait until falling_edge(clk);
    payload_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    payload_req <= '0';
    payload     <= payload_word(tc, 0);
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    payload     <= (others => '0');

    rst_n <= '0';
    wait_cycles(clk, 3);
    assert (load = '0')
      report "reset: load_o asserted during reset"
      severity failure;

    rst_n <= '1';
    wait_cycles(clk, 3);
    assert (load = '0')
      report "reset: load_o asserted after reset"
      severity failure;
  end procedure run_reset_test;

begin

  clk_s <= not clk_s after CLK_PERIOD_G / 2;
  clk_o <= clk_s;

  stimulus : process is
  begin
    rst_no       <= '0';
    header_o     <= (others => '0');
    header_req_o <= '0';
    payload_o    <= (others => '0');
    payload_req_o <= '0';

    wait_cycles(clk_s, 5);
    rst_no <= '1';
    wait_cycles(clk_s, 3);

    -- Payload words without a header must not produce a load.
    payload_o     <= (others => '1');
    payload_req_o <= '1';
    wait_cycles(clk_s, 2);
    payload_req_o <= '0';
    payload_o     <= (others => '0');
    wait_cycles(clk_s, 2);
    assert (load_i = '0')
      report "stray payload produced load_o"
      severity failure;

    -- Every command from the ONFI command set, with several address shapes.
    for i in TEST_CASES_C'range loop
      run_case(clk_s, header_o, header_req_o, payload_o, payload_req_o,
               load_i, cmd_i, row_i, col_i, TEST_CASES_C(i));
    end loop;

    -- Tightest header/payload spacing allowed by the contract.
    run_min_gap(clk_s, header_o, header_req_o, payload_o, payload_req_o,
                load_i, cmd_i, row_i, col_i,
                TEST_CASES_C(0), TEST_CASES_C(4));

    -- An unexpected header during payload must report an error without
    -- dropping that header frame.
    run_unexpected_header_test(clk_s, header_o, header_req_o, payload_o,
                               payload_req_o, load_i, cmd_i, row_i, col_i,
                               TEST_CASES_C(0), TEST_CASES_C(1));

    -- Reset in the middle of a transaction, then check that the receiver
    -- still works.
    run_reset_test(clk_s, rst_no, header_o, header_req_o, payload_o,
                   payload_req_o, load_i, TEST_CASES_C(0));

    run_case(clk_s, header_o, header_req_o, payload_o, payload_req_o,
             load_i, cmd_i, row_i, col_i, TEST_CASES_C(3));

    report "Tb_Command_Receiver: PASS"
      severity note;
    finish;
  end process stimulus;


  watchdog : process is
  begin
    wait for 100 us;
    assert false
      report "Tb_Command_Receiver: timeout"
      severity failure;
    finish;
  end process watchdog;

end architecture sim;
