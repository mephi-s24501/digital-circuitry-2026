library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use std.env.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives Command_Receiver with a header containing the command and address
-- bytes, then checks cmd_o, col_o and row_o on load_o.
entity Command_Receiver_Tester is
  generic (
    CLK_PERIOD_G : time := 8 ns
  );
  port (
    clk_o  : out std_logic;
    rst_no : out std_logic;

    header_o     : out header_in_vector_t;
    header_req_o : out std_logic;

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
    title     : string(1 to NAME_LEN_C);
    cmd1      : byte_t;
    cmd2      : byte_t;
    cmd2_en   : std_logic;
    col_cnt   : natural range 0 to 8;
    row_cnt   : natural range 0 to 8;
    data_len  : natural range 0 to 768;
    col_bytes : byte_array_t(0 to 7);
    row_bytes : byte_array_t(0 to 7);
    expected  : onfi_command_t;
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
      col_bytes  => (0 => x"34", 1 => x"12", others => x"00"),
      row_bytes  => (0 => x"78", 1 => x"56", 2 => x"9A", others => x"00"),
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
      col_bytes  => (0 => x"0F", 1 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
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
      col_bytes  => (others => x"00"),
      row_bytes  => (0 => x"AB", 1 => x"CD", 2 => x"EF", others => x"00"),
      expected   => ONFI_BLOCK_ERASE
    ),
    -- 70h: Read Status, no address.
    (
      title      => pad_name("read status"),
      cmd1       => x"70",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 1,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      expected   => ONFI_READ_STATUS
    ),
    -- 80h / 10h: Page Program.
    (
      title      => pad_name("page program"),
      cmd1       => x"80",
      cmd2       => x"10",
      cmd2_en    => '1',
      col_cnt    => 2,
      row_cnt    => 3,
      data_len   => 8,
      col_bytes  => (0 => x"22", 1 => x"11", others => x"00"),
      row_bytes  => (0 => x"44", 1 => x"33", 2 => x"99", others => x"00"),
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
      col_bytes  => (0 => x"08", 1 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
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
      col_bytes  => (0 => x"00", others => x"00"),
      row_bytes  => (others => x"00"),
      expected   => ONFI_READ_ID
    ),
    -- ECh: Read Parameter Page, no address.
    (
      title      => pad_name("read parameter page"),
      cmd1       => x"EC",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 256,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      expected   => ONFI_READ_PARAMETER_PAGE
    ),
    -- FFh: Reset, no address.
    (
      title      => pad_name("reset"),
      cmd1       => x"FF",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 0,
      row_cnt    => 0,
      data_len   => 0,
      col_bytes  => (others => x"00"),
      row_bytes  => (others => x"00"),
      expected   => ONFI_RESET
    ),
    -- EFh: Set Features, FA is the column.
    (
      title      => pad_name("set features"),
      cmd1       => x"EF",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 0,
      data_len   => 4,
      col_bytes  => (0 => x"01", others => x"00"),
      row_bytes  => (others => x"00"),
      expected   => ONFI_SET_FEATURES
    ),
    -- EEh: Get Features, FA is the column.
    (
      title      => pad_name("get features"),
      cmd1       => x"EE",
      cmd2       => x"00",
      cmd2_en    => '0',
      col_cnt    => 1,
      row_cnt    => 0,
      data_len   => 4,
      col_bytes  => (0 => x"01", others => x"00"),
      row_bytes  => (others => x"00"),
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
      col_bytes  => (0 => x"7E", others => x"00"),
      row_bytes  => (0 => x"2B", others => x"00"),
      expected   => ONFI_READ
    ),
    -- Full 8-byte address field: 4 column bytes followed by 4 row bytes.
    (
      title      => pad_name("address 8 bytes"),
      cmd1       => x"00",
      cmd2       => x"30",
      cmd2_en    => '1',
      col_cnt    => 4,
      row_cnt    => 4,
      data_len   => 0,
      col_bytes  => (0 => x"01", 1 => x"02", 2 => x"03", 3 => x"04",
                     others => x"00"),
      row_bytes  => (0 => x"05", 1 => x"06", 2 => x"07", 3 => x"08",
                     others => x"00"),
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
      col_bytes  => (0 => x"11", others => x"00"),
      row_bytes  => (0 => x"55", others => x"00"),
      expected   => ONFI_ERROR
    )
  );

  signal clk_s : std_logic := '0';

  -- The row/col outputs are 16 bits wide, so only the first two bytes of each
  -- field are visible.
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
    variable header_v : fsm_header_in_t := vector_to_fsm_header_in((others => '0'));
    variable addr_v   : std_logic_vector(63 downto 0) := (others => '0');
  begin
    header_v.id       := x"1234";
    header_v.cmd1     := tc.cmd1;
    header_v.cmd2     := tc.cmd2;
    header_v.cmd2_en  := tc.cmd2_en;
    header_v.col_cnt  := conv_std_logic_vector(tc.col_cnt, 4);
    header_v.row_cnt  := conv_std_logic_vector(tc.row_cnt, 4);
    header_v.data_len := conv_std_logic_vector(tc.data_len, 16);

    for i in 0 to 7 loop
      if (i < tc.col_cnt) then
        addr_v(8 * i + 7 downto 8 * i) := tc.col_bytes(i);
      elsif (i < tc.col_cnt + tc.row_cnt) then
        addr_v(8 * i + 7 downto 8 * i) := tc.row_bytes(i - tc.col_cnt);
      end if;
    end loop;
    header_v.addr := addr_v;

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

  -- The header queue is not show-ahead: pulse header_req for one cycle, then
  -- drive the header word so that the receiver latches it on the next edge.
  procedure send_header (
    signal clk        : in  std_logic;
    signal header     : out header_in_vector_t;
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

  procedure wait_for_load (
    signal clk  : in    std_logic;
    signal load : in    std_logic;
    signal cmd  : in    onfi_command_t;
    signal row  : in    std_logic_vector(15 downto 0);
    signal col  : in    std_logic_vector(15 downto 0);
    constant tc : in    test_case_t
  ) is
    variable load_seen_v : boolean := false;
  begin
    for i in 1 to LOAD_TIMEOUT_C loop
      exit when load_seen_v;

      if (load = '1') then
        check_outputs(tc, cmd, row, col);
        load_seen_v := true;
      else
        wait until falling_edge(clk);
      end if;
    end loop;

    assert load_seen_v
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
    signal clk        : in  std_logic;
    signal header     : out header_in_vector_t;
    signal header_req : out std_logic;
    signal load       : in  std_logic;
    signal cmd        : in  onfi_command_t;
    signal row        : in  std_logic_vector(15 downto 0);
    signal col        : in  std_logic_vector(15 downto 0);
    constant tc       : in  test_case_t
  ) is
  begin
    send_header(clk, header, header_req, tc);
    wait_for_load(clk, load, cmd, row, col, tc);
    check_load_pulse(clk, load, tc);
  end procedure run_case;

  procedure run_reset_test (
    signal clk        : in  std_logic;
    signal rst_n      : out std_logic;
    signal header     : out header_in_vector_t;
    signal header_req : out std_logic;
    signal load       : in  std_logic;
    constant tc       : in  test_case_t
  ) is
  begin
    send_header(clk, header, header_req, tc);
    assert (load = '1')
      report "reset: load_o did not assert before reset"
      severity failure;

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

    wait_cycles(clk_s, 5);
    rst_no <= '1';
    wait_cycles(clk_s, 3);

    -- Header data without a request must not produce a load.
    header_o <= (others => '1');
    wait_cycles(clk_s, 2);
    header_o <= (others => '0');
    assert (load_i = '0')
      report "stray header produced load_o"
      severity failure;

    -- Every command from the ONFI command set, with several address shapes.
    for i in TEST_CASES_C'range loop
      run_case(clk_s, header_o, header_req_o,
               load_i, cmd_i, row_i, col_i, TEST_CASES_C(i));
    end loop;

    -- Reset while load_o is active, then check that the receiver still works.
    run_reset_test(clk_s, rst_no, header_o, header_req_o, load_i,
                   TEST_CASES_C(0));

    run_case(clk_s, header_o, header_req_o,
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
