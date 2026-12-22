library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity AvalonStreamInput_regression_tb is
end entity;

architecture Test of AvalonStreamInput_regression_tb is
  subtype Word_t is std_logic_vector(63 downto 0);
  type queue_t is (DATA_FIFO, HEADER_FIFO, ERROR_FIFO);
  type opcodelist_t is array (natural range <>) of natural range 0 to 255;
  constant CONTROLLEROPCODES_C : OpcodeList_t :=
    (16#00#, 16#05#, 16#60#, 16#70#, 16#80#, 16#85#, 16#90#, 16#EC#, 16#EE#, 16#EF#, 16#FF#);
  type expectedwrite_t is record
    Target : Queue_t;
    Word : Word_t;
  end record;
  type expectedwrites_t is array (natural range <>) of ExpectedWrite_t;

  signal clk_s : std_logic := '0';
  signal resetn_s : std_logic := '0';
  signal valid_s : std_logic := '0';
  signal sop_s : std_logic := '0';
  signal eop_s : std_logic := '0';
  signal input_s : Word_t := (others => '0');
  signal ready_s : std_logic;
  signal datafull_s : std_logic := '0';
  signal hdrusedwords_s : std_logic_vector(4 downto 0) := (others => '0');
  signal errusedwords_s : std_logic_vector(4 downto 0) := (others => '0');
  signal dataout_s : Word_t;
  signal hdrout_s : Word_t;
  signal errout_s : Word_t;
  signal datawe_s : std_logic;
  signal hdrwe_s : std_logic;
  signal errwe_s : std_logic;

  function Header0(Opcode_v, Length : natural) return Word_t is
    variable word_v : Word_t := x"0000000000456700";
  begin
    word_v(7 downto 0) := std_logic_vector(to_unsigned(Opcode_v, 8));
    word_v(33 downto 24) := std_logic_vector(to_unsigned(Length, 10));
    return word_v;
  end function;

  function Header1(FirstMask : natural; LastMask : natural := 16#FF#) return Word_t is
    -- ADDRESS[39:32] is deliberately FF so checking the old mask field would accept invalid masks.
    variable word_v : Word_t := x"000012FF44556677";
  begin
    word_v(55 downto 48) := std_logic_vector(to_unsigned(FirstMask, 8));
    word_v(63 downto 56) := std_logic_vector(to_unsigned(LastMask, 8));
    return word_v;
  end function;

  function Payload(Index : natural) return Word_t is
  begin
    return x"ABCDEF00" & std_logic_vector(to_unsigned(Index, 32));
  end function;

  function ErrorWord(Code : natural; FirstWord : Word_t) return Word_t is
    variable expected_v : Word_t := (others => '0');
  begin
    expected_v(41 downto 34) := std_logic_vector(to_unsigned(Code, 8));
    expected_v(33 downto 0) := FirstWord(33 downto 0);
    return expected_v;
  end function;
begin
  clk_s <= not clk_s after 5 ns;

  dut : entity work.avalon_stream_input
    port map (
      sys_clock_i => clk_s,
      sys_reset_ni => resetn_s,
      avl_st_data_i => input_s,
      avl_st_valid_i => valid_s,
      avl_st_start_of_packet_i => sop_s,
      avl_st_end_of_packet_i => eop_s,
      avl_st_ready_o => ready_s,
      data_fifo_full_i => datafull_s,
      data_fifo_write_data_o => dataout_s,
      data_fifo_write_en_o => datawe_s,
      hdr_fifo_wr_usedw_i => hdrusedwords_s,
      hdr_fifo_write_data_o => hdrout_s,
      hdr_fifo_write_en_o => hdrwe_s,
      err_fifo_wr_usedw_i => errusedwords_s,
      err_fifo_write_data_o => errout_s,
      err_fifo_write_en_o => errwe_s
    );

  -- External stimulus must come from the same clock as the DUT.
  p_input_timing : process (resetn_s, valid_s, sop_s, eop_s, input_s,
                            datafull_s, hdrusedwords_s, errusedwords_s)
  begin
    if now > 0 ns then
      assert clk_s = '1' and clk_s'last_event = 0 ns
        report "External stimulus changed outside the rising edge of Clk_s" severity failure;
    end if;
  end process p_input_timing;

  p_test : process
    variable expected_v : ExpectedWrites_t(0 to 1023);
    variable enqueued_v : natural := 0;
    variable checked_v : natural := 0;
    variable inputtransfers_v : natural := 0;

    procedure Expect(Target : Queue_t; Word : Word_t) is
    begin
      Expected_v(Enqueued_v) := (Target => Target, Word => Word);
      Enqueued_v := Enqueued_v + 1;
    end procedure;

    procedure ExpectHeaders(FirstWord, SecondWord : Word_t) is
    begin
      Expect(HEADER_FIFO, FirstWord);
      Expect(HEADER_FIFO, SecondWord);
    end procedure;

    procedure CheckWrite(Target : Queue_t; Word : Word_t; Full : std_logic) is
    begin
      assert Full = '0' report "Write while " & Queue_t'image(Target) & " is full" severity failure;
      assert Checked_v < Enqueued_v report "Unexpected FIFO write" severity failure;
      assert Expected_v(Checked_v).Target = Target and Expected_v(Checked_v).Word = Word
        report "Output #" & integer'image(Checked_v) & ": got " & Queue_t'image(Target) &
               " 0x" & to_hstring(Word) & ", expected " &
               Queue_t'image(Expected_v(Checked_v).Target) &
               " 0x" & to_hstring(Expected_v(Checked_v).Word)
        severity failure;
      Checked_v := Checked_v + 1;
    end procedure;

    procedure Tick is
    begin
      wait until rising_edge(Clk_s);
      if ResetN_s = '0' then
        assert Ready_s = '0' and
               DataWe_s = '0' and HdrWe_s = '0' and ErrWe_s = '0'
          report "Outputs active during reset" severity failure;
      else
        if Valid_s = '1' and Ready_s = '1' then
          InputTransfers_v := InputTransfers_v + 1;
        end if;

        if DataWe_s = '1' then CheckWrite(DATA_FIFO, DataOut_s, DataFull_s); end if;
        if HdrWe_s = '1' then CheckWrite(HEADER_FIFO, HdrOut_s, '0'); end if;
        if ErrWe_s = '1' then CheckWrite(ERROR_FIFO, ErrOut_s, '0'); end if;
      end if;
    end procedure;

    -- Called at a rising edge. Hold the word and markers until a transfer.
    procedure SendWord(Word : Word_t; Sop, Eop : std_logic) is
    begin
      Input_s <= Word;
      Valid_s <= '1';
      Sop_s <= Sop;
      Eop_s <= Eop;
      for Cycle in 1 to 1500 loop
        Tick;
        if Valid_s = '1' and Ready_s = '1' then
          Valid_s <= '0';
          Sop_s <= '0';
          Eop_s <= '0';
          return;
        end if;
      end loop;
      assert false report "Timed out waiting for Avalon-ST READY" severity failure;
    end procedure;

    procedure SendHeaders(FirstWord, SecondWord : Word_t; HasData : boolean) is
    begin
      SendWord(FirstWord, '1', '0');
      if HasData then
        SendWord(SecondWord, '0', '0');
      else
        SendWord(SecondWord, '0', '1');
      end if;
    end procedure;

    procedure Drain is
    begin
      for Cycle in 1 to 1500 loop
        Tick;
        if Checked_v = Enqueued_v then
          for ExtraCycle in 1 to 8 loop Tick; end loop;
          return;
        end if;
      end loop;
      assert false report "Missing writes to the output FIFOs" severity failure;
    end procedure;

    procedure ResetDut is
    begin
      Tick;
      ResetN_s <= '0';
      wait for 1 ns;
      assert Ready_s = '0' and DataWe_s = '0' and HdrWe_s = '0' and ErrWe_s = '0'
        report "Reset must take effect before the next rising edge" severity failure;
      Tick;
      ResetN_s <= '1';
    end procedure;

    variable opcode_v : natural;
    variable length_v : natural;
    variable payloadcount_v : natural;
    variable checkedbefore_v : natural;
    variable acceptedbefore_v : natural;
  begin
    ResetDut;

    -- VALID=0 with SOP set must not start a packet.
    input_s <= Header0(16#00#, 8);
    sop_s <= '1';
    eop_s <= '1';
    Tick;
    SendWord(Payload(999), '0', '1');
    Drain;

    ExpectHeaders(Header0(16#00#, 24), Header1(16#A5#));
    checkedbefore_v := checked_v;
    SendWord(Header0(16#00#, 24), '1', '0');
    for Cycle in 1 to 8 loop
      Tick;
      assert checked_v = checkedbefore_v
        report "The parser must wait for Word1 without writing an output or reporting an error"
        severity failure;
    end loop;

    hdrusedwords_s <= std_logic_vector(to_unsigned(15, hdrusedwords_s'length));
    SendWord(Header1(16#A5#), '0', '1');
    for Cycle in 1 to 12 loop
      Tick;
      assert checked_v = checkedbefore_v and ready_s = '1'
        report "One free HeaderFIFO slot must block the pair without blocking the host"
        severity failure;
    end loop;
    hdrusedwords_s <= std_logic_vector(to_unsigned(14, hdrusedwords_s'length));
    while checked_v = checkedbefore_v loop Tick; end loop;
    hdrusedwords_s <= std_logic_vector(to_unsigned(15, hdrusedwords_s'length));
    Tick;
    assert checked_v = checkedbefore_v + 2
      report "Word1 must use the reserved slot on the next edge" severity failure;
    hdrusedwords_s <= std_logic_vector(to_unsigned(0, hdrusedwords_s'length));
    Drain;
    report "PASS: header register selection across an empty FIFO and HeaderFIFO stalls";

    SendWord(Header0(16#00#, 32), '1', '0');
    for Cycle in 1 to 8 loop Tick; end loop;
    ResetDut;
    ExpectHeaders(Header0(16#00#, 48), Header1(16#5A#));
    SendHeaders(Header0(16#00#, 48), Header1(16#5A#), false);
    Drain;
    report "PASS: reset clears a partially read header and returns the parser to IDLE";

    -- Cover every supported opcode and require data before either header word.
    for Index in CONTROLLEROPCODES_C'range loop
      opcode_v := ControllerOpcodes_c(Index);
      if opcode_v = 16#80# or opcode_v = 16#85# or opcode_v = 16#EF# then
        Expect(DATA_FIFO, Payload(opcode_v * 10));
        Expect(DATA_FIFO, Payload(opcode_v * 10 + 1));
        ExpectHeaders(Header0(opcode_v, 10), Header1(16#03#, 16#C0#));
        SendHeaders(Header0(opcode_v, 10), Header1(16#03#, 16#C0#), true);
        SendWord(Payload(opcode_v * 10), '0', '0');
        SendWord(Payload(opcode_v * 10 + 1), '0', '1');
      else
        length_v := 16;
        if opcode_v = 16#60# or opcode_v = 16#70# or opcode_v = 16#FF# then length_v := 0; end if;
        ExpectHeaders(Header0(opcode_v, length_v), Header1(0));
        SendHeaders(Header0(opcode_v, length_v), Header1(0), false);
      end if;
    end loop;
    Drain;
    report "PASS: all 11 controller opcodes and FIFO output order";

    -- The downstream FIFO fills on the edge that accepts the first payload word.
    Expect(DATA_FIFO, Payload(500));
    Expect(DATA_FIFO, Payload(501));
    Expect(DATA_FIFO, Payload(502));
    ExpectHeaders(Header0(16#80#, 24), Header1(16#FF#));
    checkedbefore_v := checked_v;
    SendHeaders(Header0(16#80#, 24), Header1(16#FF#), true);
    SendWord(Payload(500), '0', '0');
    SendWord(Payload(501), '0', '0');
    SendWord(Payload(502), '0', '1');
    while checked_v = checkedbefore_v loop Tick; end loop;
    assert checked_v = checkedbefore_v + 1 and hdrwe_s = '0'
      report "Only the first payload word may be written before the stall" severity failure;
    datafull_s <= '1';
    for Cycle in 1 to 3 loop
      Tick;
      assert dataout_s = Payload(501) and checked_v = checkedbefore_v + 1 and ready_s = '1'
        report "The second payload word must remain on the registered FIFO output during the stall" severity failure;
    end loop;

    datafull_s <= '0';
    for WordIndex in 1 to 2 loop
      Tick;
      assert datawe_s = '1' and hdrwe_s = '0' and checked_v = checkedbefore_v + 1 + WordIndex
        report "Expected one payload word per clock after clearing DataFIFO full" severity failure;
    end loop;
    Tick;
    assert hdrwe_s = '1' and datawe_s = '0' and checked_v = checkedbefore_v + 4
      report "Header word zero must follow the last payload on the next clock" severity failure;
    Drain;
    report "PASS: direct data forwarding, FIFO stall, one word per clock and headers last";

    -- Each rejected request must generate the existing encoded error word, then the original Word1.
    Expect(ERROR_FIFO, ErrorWord(5, Header0(16#80#, 10)));
    Expect(ERROR_FIFO, Header1(16#55#));
    Expect(ERROR_FIFO, ErrorWord(5, Header0(16#80#, 8)));
    Expect(ERROR_FIFO, Header1(16#03#, 16#0F#));
    Expect(ERROR_FIFO, ErrorWord(3, Header0(16#80#, 0)));
    Expect(ERROR_FIFO, Header1(16#55#));
    Expect(ERROR_FIFO, ErrorWord(3, Header0(16#90#, 0)));
    Expect(ERROR_FIFO, Header1(16#55#));
    Expect(ERROR_FIFO, ErrorWord(2, Header0(16#01#, 72)));
    Expect(ERROR_FIFO, Header1(16#55#));
    ExpectHeaders(Header0(16#00#, 8), Header1(0));
    SendHeaders(Header0(16#80#, 10), Header1(16#55#), true);
    SendWord(Payload(600), '0', '0');
    SendWord(Payload(601), '0', '1');
    checkedbefore_v := checked_v;
    errusedwords_s <= std_logic_vector(to_unsigned(15, errusedwords_s'length));
    for Cycle in 1 to 12 loop
      Tick;
      assert checked_v = checkedbefore_v
        report "One free ErrorFIFO slot must block the pair" severity failure;
    end loop;
    errusedwords_s <= std_logic_vector(to_unsigned(14, errusedwords_s'length));
    while checked_v = checkedbefore_v loop Tick; end loop;
    errusedwords_s <= std_logic_vector(to_unsigned(15, errusedwords_s'length));
    Tick;
    assert checked_v = checkedbefore_v + 2
      report "Error Word1 must use the reserved slot on the next edge" severity failure;
    errusedwords_s <= std_logic_vector(to_unsigned(0, errusedwords_s'length));
    SendHeaders(Header0(16#80#, 8), Header1(16#03#, 16#0F#), true);
    SendWord(Payload(602), '0', '1');
    SendHeaders(Header0(16#80#, 0), Header1(16#55#), false);
    SendHeaders(Header0(16#90#, 0), Header1(16#55#), false);
    SendHeaders(Header0(16#01#, 72), Header1(16#55#), false);
    SendHeaders(Header0(16#00#, 8), Header1(0), false);
    Drain;
    report "PASS: encoded error followed by Word1, ErrorFIFO backpressure, payload skip and recovery";

    -- Test both mask orientations independently and exercise zero masks.
    for Bits in 1 to 8 loop
      Expect(DATA_FIFO, Payload(700 + Bits));
      ExpectHeaders(Header0(16#80#, 8), Header1(2 ** Bits - 1, 256 - 2 ** (8 - Bits)));
      SendHeaders(Header0(16#80#, 8), Header1(2 ** Bits - 1, 256 - 2 ** (8 - Bits)), true);
      SendWord(Payload(700 + Bits), '0', '1');
    end loop;

    Expect(ERROR_FIFO, ErrorWord(5, Header0(16#80#, 8)));
    Expect(ERROR_FIFO, Header1(0, 16#80#));
    SendHeaders(Header0(16#80#, 8), Header1(0, 16#80#), true);
    SendWord(Payload(709), '0', '1');

    Expect(ERROR_FIFO, ErrorWord(5, Header0(16#80#, 8)));
    Expect(ERROR_FIFO, Header1(16#01#, 0));
    SendHeaders(Header0(16#80#, 8), Header1(16#01#, 0), true);
    SendWord(Payload(710), '0', '1');
    Drain;
    report "PASS: eight valid values per mask, reversed orientation and zero mask rejection";

    -- Block the parser and fill all 512 input cells with three maximum packets and one shorter packet.
    ResetDut;
    errusedwords_s <= std_logic_vector(to_unsigned(16, errusedwords_s'length));
    checkedbefore_v := checked_v;
    acceptedbefore_v := inputtransfers_v;
    for Packet in 0 to 3 loop
      length_v := 1023;
      if Packet = 3 then length_v := 960; end if;
      payloadcount_v := (length_v + 7) / 8;
      for WordIndex in 0 to payloadcount_v - 1 loop
        Expect(DATA_FIFO, Payload(1000 + Packet * 128 + WordIndex));
      end loop;
      ExpectHeaders(Header0(16#80#, length_v), Header1(16#FF#));
      SendHeaders(Header0(16#80#, length_v), Header1(16#FF#), true);
      for WordIndex in 0 to payloadcount_v - 2 loop
        SendWord(Payload(1000 + Packet * 128 + WordIndex), '0', '0');
      end loop;
      SendWord(Payload(1000 + Packet * 128 + payloadcount_v - 1), '0', '1');
    end loop;
    Tick;
    assert inputtransfers_v - acceptedbefore_v = 512 and ready_s = '0' and checked_v = checkedbefore_v
      report "Expected exactly 512 cells with the parser blocked" severity failure;

    ExpectHeaders(Header0(16#FF#, 0), Header1(0));
    input_s <= Header0(16#FF#, 0);
    valid_s <= '1';
    sop_s <= '1';
    eop_s <= '0';
    acceptedbefore_v := inputtransfers_v;
    for Cycle in 1 to 3 loop
      Tick;
      assert inputtransfers_v = acceptedbefore_v report "Accepted input while FIFO was full" severity failure;
    end loop;
    errusedwords_s <= std_logic_vector(to_unsigned(0, errusedwords_s'length));
    while inputtransfers_v = acceptedbefore_v loop Tick; end loop;
    valid_s <= '0';
    SendWord(Header1(0), '0', '1');
    Drain;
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
end architecture Test;
