library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;
  use std.env.all;
  use std.textio.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the ONFI target interface of Onfi_Receiver with command, address and
-- data cycles and checks the fields it latches.  Every completed command
-- sequence must produce exactly one load_o pulse (one clk_i cycle wide) with
-- the expected cmd_o/row_o/col_o.
--
-- Address cycles are sent in ONFI order:
--   READ-class (5 cycles): CA0 CA1 PA0 PA1 PA2
--   row-only  (3 cycles):  PA0 PA1 PA2
--   column    (2 cycles):  CA0 CA1
-- The receiver maps row_o from the PA1/PA0 bytes and col_o from the CA1/CA0
-- bytes, so the expected values below repeat that mapping explicitly.
entity Onfi_Receiver_Tester is
  generic (
    CLK_PERIOD_G : time := 20 ns;
    T_SETUP_G    : time := 15 ns;
    T_WE_LOW_G   : time := 40 ns;
    T_HOLD_G     : time := 15 ns;
    T_IDLE_G     : time := 100 ns
  );
  port (
    clk_o  : out std_logic;
    rst_no : out std_logic;

    dq_io : inout std_logic_vector(7 downto 0);

    we_no : out std_logic;
    re_no : out std_logic;
    cle_o : out std_logic;
    ale_o : out std_logic;
    en_no : out std_logic;

    rb_ni  : in std_logic;
    load_i : in std_logic;
    cmd_i  : in onfi_command_t;
    row_i  : in std_logic_vector(15 downto 0);
    col_i  : in std_logic_vector(15 downto 0)
  );
end entity Onfi_Receiver_Tester;

architecture sim of Onfi_Receiver_Tester is

  -- One WE# cycle: the byte on DQ plus the state of CLE/ALE while it is
  -- latched.
  type cycle_t is record
    data : byte_t;
    cle  : std_logic;
    ale  : std_logic;
  end record cycle_t;

  type cycles_t is array (natural range <>) of cycle_t;

  type standalone_t is record
    op  : byte_t;
    cmd : onfi_command_t;
  end record standalone_t;

  type standalone_array_t is array (natural range <>) of standalone_t;

  function cmd_cycle (
    constant data : in byte_t
  ) return cycle_t is
  begin
    return (data => data, cle => '1', ale => '0');
  end function cmd_cycle;

  function addr_cycle (
    constant data : in byte_t
  ) return cycle_t is
  begin
    return (data => data, cle => '0', ale => '1');
  end function addr_cycle;

  function data_cycle (
    constant data : in byte_t
  ) return cycle_t is
  begin
    return (data => data, cle => '0', ale => '0');
  end function data_cycle;

  -- READ: 00h, five address cycles, 30h.  col_o = CA1&CA0, row_o = PA1&PA0.
  constant READ_SEQ_C : cycles_t := (
    cmd_cycle(x"00"),
    addr_cycle(x"12"), addr_cycle(x"34"),
    addr_cycle(x"56"), addr_cycle(x"78"), addr_cycle(x"9A"),
    cmd_cycle(x"30")
  );

  constant READ_COPYB_SEQ_C : cycles_t := (
    cmd_cycle(x"00"),
    addr_cycle(x"11"), addr_cycle(x"22"),
    addr_cycle(x"33"), addr_cycle(x"44"), addr_cycle(x"55"),
    cmd_cycle(x"35")
  );

  constant RDCACH_RND_SEQ_C : cycles_t := (
    cmd_cycle(x"00"),
    addr_cycle(x"A1"), addr_cycle(x"B2"),
    addr_cycle(x"C3"), addr_cycle(x"D4"), addr_cycle(x"E5"),
    cmd_cycle(x"31")
  );

  constant CHGREADCOL_SEQ_C : cycles_t := (
    cmd_cycle(x"05"),
    addr_cycle(x"21"), addr_cycle(x"43"),
    cmd_cycle(x"E0")
  );

  constant BLCK_ERASE_SEQ_C : cycles_t := (
    cmd_cycle(x"60"),
    addr_cycle(x"0A"), addr_cycle(x"0B"), addr_cycle(x"0C"),
    cmd_cycle(x"D0")
  );

  constant PAGE_PROGM_SEQ_C : cycles_t := (
    cmd_cycle(x"80"),
    addr_cycle(x"31"), addr_cycle(x"42"),
    addr_cycle(x"53"), addr_cycle(x"64"), addr_cycle(x"75"),
    cmd_cycle(x"10")
  );

  constant PGCACHEPGM_SEQ_C : cycles_t := (
    cmd_cycle(x"80"),
    addr_cycle(x"36"), addr_cycle(x"47"),
    addr_cycle(x"58"), addr_cycle(x"69"), addr_cycle(x"7A"),
    cmd_cycle(x"15")
  );

  constant INTERLV_2_SEQ_C : cycles_t := (
    cmd_cycle(x"80"),
    addr_cycle(x"92"), addr_cycle(x"83"),
    addr_cycle(x"74"), addr_cycle(x"65"), addr_cycle(x"56"),
    cmd_cycle(x"11")
  );

  constant COPY_PGM_SEQ_C : cycles_t := (
    cmd_cycle(x"85"),
    addr_cycle(x"13"), addr_cycle(x"24"),
    addr_cycle(x"35"), addr_cycle(x"46"), addr_cycle(x"57"),
    cmd_cycle(x"10")
  );

  constant INTERLV_3_SEQ_C : cycles_t := (
    cmd_cycle(x"85"),
    addr_cycle(x"15"), addr_cycle(x"26"),
    addr_cycle(x"37"), addr_cycle(x"48"), addr_cycle(x"59"),
    cmd_cycle(x"11")
  );

  -- 85h with two address cycles and no second opcode: the following
  -- CLE/ALE-low cycle completes the change-write-column command.
  constant CHGWRITCOL_SEQ_C : cycles_t := (
    cmd_cycle(x"85"),
    addr_cycle(x"65"), addr_cycle(x"87"),
    data_cycle(x"00")
  );

  constant READ_ID_SEQ_C : cycles_t := (
    cmd_cycle(x"90"),
    addr_cycle(x"5A")
  );

  constant READ_PARAM_SEQ_C : cycles_t := (
    cmd_cycle(x"EC"),
    addr_cycle(x"A5")
  );

  constant READ_UNIQ_SEQ_C : cycles_t := (
    cmd_cycle(x"ED"),
    addr_cycle(x"B6")
  );

  constant GET_FEAT_SEQ_C : cycles_t := (
    cmd_cycle(x"EE"),
    addr_cycle(x"C7")
  );

  -- Four feature bytes follow the address; they end the ST_FEATURE sequence.
  constant SET_FEAT_SEQ_C : cycles_t := (
    cmd_cycle(x"EF"),
    addr_cycle(x"D8"),
    data_cycle(x"00"), data_cycle(x"00"),
    data_cycle(x"00"), data_cycle(x"00")
  );

  constant STANDALONE_C : standalone_array_t := (
    (op => x"11", cmd => ONFI_INTERLEAVED_2),
    (op => x"31", cmd => ONFI_READ_CACHE_SEQUENTIAL),
    (op => x"3F", cmd => ONFI_READ_CACHE_END),
    (op => x"70", cmd => ONFI_READ_STATUS),
    (op => x"78", cmd => ONFI_READ_STATUS_ENHANCED),
    (op => x"D1", cmd => ONFI_INTERLEAVED_1),
    (op => x"FC", cmd => ONFI_RESET_SYNC),
    (op => x"FF", cmd => ONFI_RESET)
  );

  signal clk_s : std_logic := '0';

  -- Load-strobe bookkeeping, filled by the monitor process.
  signal load_count_s   : natural := 0;
  signal expect_count_s : natural := 0;
  signal load_prev_s    : std_logic := '0';
  signal obs_cmd_s      : onfi_command_t := ONFI_EMPTY;
  signal obs_row_s      : std_logic_vector(15 downto 0) := (others => '0');
  signal obs_col_s      : std_logic_vector(15 downto 0) := (others => '0');

  -- Emit one command/address/data sequence: CE# low, one WE# pulse per cycle,
  -- then release DQ and CE#.
  procedure send_cycles (
    signal dq       : inout std_logic_vector(7 downto 0);
    signal we_n     : out std_logic;
    signal cle      : out std_logic;
    signal ale      : out std_logic;
    signal en_n     : out std_logic;
    constant cycles : in cycles_t;
    constant ce_no  : in std_logic := '0'
  ) is
  begin
    en_n <= ce_no;
    wait for T_SETUP_G;

    for i in cycles'range loop
      dq  <= cycles(i).data;
      cle <= cycles(i).cle;
      ale <= cycles(i).ale;
      wait for T_SETUP_G;

      we_n <= '0';
      wait for T_WE_LOW_G;

      -- The receiver latches DQ and CLE/ALE on this rising edge.
      we_n <= '1';
      wait for T_HOLD_G;
    end loop;

    cle <= '0';
    ale <= '0';
    wait for T_HOLD_G;

    dq  <= (others => 'Z');
    wait for T_IDLE_G;

    en_n <= '1';
    wait for T_IDLE_G;
  end procedure send_cycles;

  -- Wait for the next load_o pulse and compare the fields captured with it.
  procedure expect_load (
    signal expect   : inout natural;
    constant exp_cmd : in onfi_command_t;
    constant exp_row : in std_logic_vector(15 downto 0);
    constant exp_col : in std_logic_vector(15 downto 0);
    constant what    : in string
  ) is
    variable expected_v : natural;
  begin
    expected_v := expect + 1;
    expect     <= expected_v;

    if load_count_s < expected_v then
      wait until load_count_s >= expected_v for 20 us;
    end if;

    assert load_count_s >= expected_v
      report what & ": no load_o strobe"
      severity failure;

    assert load_count_s = expected_v
      report what & ": extra load_o strobe, got " & integer'image(load_count_s) &
             " strobes for " & integer'image(expected_v) & " command(s)"
      severity failure;

    assert obs_cmd_s = exp_cmd
      report what & ": cmd_o expected " & onfi_command_t'image(exp_cmd) &
             ", got " & onfi_command_t'image(obs_cmd_s)
      severity failure;

    assert obs_row_s = exp_row
      report what & ": row_o expected 0x" & to_hstring(exp_row) &
             ", got 0x" & to_hstring(obs_row_s)
      severity failure;

    assert obs_col_s = exp_col
      report what & ": col_o expected 0x" & to_hstring(exp_col) &
             ", got 0x" & to_hstring(obs_col_s)
      severity failure;
  end procedure expect_load;

  procedure expect_no_load (
    constant what : in string
  ) is
    variable before_v : natural;
  begin
    before_v := load_count_s;
    wait for 1 us;

    assert load_count_s = before_v
      report what & ": unexpected load_o strobe"
      severity failure;
  end procedure expect_no_load;

begin

  clk_s <= not clk_s after CLK_PERIOD_G / 2;
  clk_o <= clk_s;

  monitor : process (clk_s) is
  begin
    if rising_edge(clk_s) then
      load_prev_s <= load_i;

      if load_i = '1' then
        assert load_prev_s = '0'
          report "load_o stayed high for more than one clk_i cycle"
          severity failure;

        obs_cmd_s    <= cmd_i;
        obs_row_s    <= row_i;
        obs_col_s    <= col_i;
        load_count_s <= load_count_s + 1;
      end if;
    end if;
  end process monitor;

  stimulus : process is
  begin
    dq_io  <= (others => 'Z');
    we_no  <= '1';
    re_no  <= '1';
    cle_o  <= '0';
    ale_o  <= '0';
    en_no  <= '1';
    rst_no <= '0';

    wait_cycles(clk_s, 5);

    assert rb_ni = '1'
      report "rb_no is not ready during reset"
      severity failure;
    assert cmd_i = ONFI_EMPTY
      report "cmd_o is not ONFI_EMPTY during reset"
      severity failure;
    assert row_i = x"0000"
      report "row_o is not zero during reset"
      severity failure;
    assert col_i = x"0000"
      report "col_o is not zero during reset"
      severity failure;
    assert load_count_s = 0
      report "load_o pulsed during reset"
      severity failure;

    rst_no <= '1';
    wait_cycles(clk_s, 2);

    -- Two-cycle commands with full address sequences.
    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, READ_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ, x"7856", x"3412", "READ 00h/30h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, READ_COPYB_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ_COPYBACK, x"2211", x"0000", "READ COPYBACK 00h/35h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, RDCACH_RND_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ_CACHE_RANDOM, x"D4C3", x"B2A1", "RDCACH RND 00h/31h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, CHGREADCOL_SEQ_C);
    expect_load(expect_count_s,
                ONFI_CHANGE_READ_COLUMN, x"0000", x"4321", "CHGREADCOL 05h/E0h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, BLCK_ERASE_SEQ_C);
    expect_load(expect_count_s,
                ONFI_BLOCK_ERASE, x"0B0A", x"0000", "BLCK ERASE 60h/D0h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, PAGE_PROGM_SEQ_C);
    expect_load(expect_count_s,
                ONFI_PAGE_PROGRAM, x"6453", x"4231", "PAGE PROGM 80h/10h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, PGCACHEPGM_SEQ_C);
    expect_load(expect_count_s,
                ONFI_PAGE_CACHE_PROGRAM, x"6958", x"4736", "PGCACHEPGM 80h/15h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, INTERLV_2_SEQ_C);
    expect_load(expect_count_s,
                ONFI_INTERLEAVED_2, x"6574", x"8392", "INTERLV 2 80h/11h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, COPY_PGM_SEQ_C);
    expect_load(expect_count_s,
                ONFI_COPYBACK_PROGRAM, x"2413", x"0000", "COPY PGM 85h/10h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, INTERLV_3_SEQ_C);
    expect_load(expect_count_s,
                ONFI_INTERLEAVED_3, x"2615", x"0000", "INTERLV 3 85h/11h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, CHGWRITCOL_SEQ_C);
    expect_load(expect_count_s,
                ONFI_CHANGE_WRITE_COLUMN, x"0000", x"8765", "CHGWRITCOL 85h");

    -- Commands that latch a single address cycle.
    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, READ_ID_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ_ID, x"0000", x"005A", "READ ID 90h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, READ_PARAM_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ_PARAMETER_PAGE, x"0000", x"00A5", "READ PARAM ECh");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, READ_UNIQ_SEQ_C);
    expect_load(expect_count_s,
                ONFI_READ_UNIQUE_ID, x"0000", x"00B6", "READ UNIQ EDh");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, GET_FEAT_SEQ_C);
    expect_load(expect_count_s,
                ONFI_GET_FEATURES, x"0000", x"00C7", "GET FEAT EEh");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no, SET_FEAT_SEQ_C);
    expect_load(expect_count_s,
                ONFI_SET_FEATURES, x"0000", x"00D8", "SET FEAT EFh");

    -- Single-cycle commands.
    for i in STANDALONE_C'range loop
      send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                  cycles_t'(0 => cmd_cycle(STANDALONE_C(i).op)));
      expect_load(expect_count_s,
                  STANDALONE_C(i).cmd, x"0000", x"0000",
                  "standalone " & to_hstring(STANDALONE_C(i).op));
    end loop;

    assert rb_ni = '1'
      report "rb_no dropped although the receiver has no busy operation"
      severity failure;

    -- Negative cases: these must not produce a load strobe.
    send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                cycles_t'(0 => cmd_cycle(x"42")));
    expect_no_load("unknown opcode 42h");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                cycles_t'(0 => addr_cycle(x"77")));
    expect_no_load("address cycle without a command");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                cycles_t'(0 => data_cycle(x"55")));
    expect_no_load("data cycle without a command");

    send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                cycles_t'(0 => cmd_cycle(x"FF")), ce_no => '1');
    expect_no_load("command cycle while CE# is high");

    -- Last: leaves a prefix opcode pending in the receiver.
    send_cycles(dq_io, we_no, cle_o, ale_o, en_no,
                cycles_t'(0 => cmd_cycle(x"00")));
    expect_no_load("prefix opcode without addresses or second opcode");

    assert expect_count_s = load_count_s
      report "load_o count mismatch: expected " & integer'image(expect_count_s) &
             ", observed " & integer'image(load_count_s)
      severity failure;

    report "Onfi_Receiver_Tester: PASS (" & integer'image(load_count_s) &
           " command loads)"
      severity note;
    finish;
  end process stimulus;

  watchdog : process is
  begin
    wait for 2 ms;
    assert false
      report "Onfi_Receiver_Tester: timeout waiting for command cycles"
      severity failure;
    finish;
  end process watchdog;

end architecture sim;
