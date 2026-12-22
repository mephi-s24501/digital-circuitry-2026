library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity AvalonStreamInput_tb is
end entity;

architecture Test of AvalonStreamInput_tb is
  subtype Word_t is std_logic_vector(63 downto 0);
  type Scenario_t is (READ_REQUEST, WRITE_REQUEST, INVALID_MASK_REQUEST);

  -- Word0[7:0] = opcode, Word0[33:24] = LENGTH in bytes.
  -- Word1: LAST_MASK[63:56], FIRST_MASK[55:48], ADDRESS[47:0].
  constant ReadWord0_c  : Word_t := x"0000000008000000";
  constant ReadWord1_c  : Word_t := x"0000123456789ABC";
  constant WriteWord0_c : Word_t := x"0000000010000080";
  constant WriteWord1_c : Word_t := x"FFFF123456789ABC";
  constant InvalidMaskWord0_c : Word_t := x"0000000010BEEF80";
  constant InvalidMaskWord1_c : Word_t := x"FF55FEDCBA987654";
  constant ExpectedMaskErrorWord0_c : Word_t := x"0000001410BEEF80";
  constant Data0_c      : Word_t := x"1111111111111111";
  constant Data1_c      : Word_t := x"2222222222222222";

  signal Clk_s : std_logic := '0';
  signal ResetN_s, Valid_s, Sop_s, Eop_s : std_logic := '0';
  signal Input_s : Word_t := (others => '0');
  signal Ready_s : std_logic;
  signal DataOut_s, HdrOut_s, ErrOut_s : Word_t;
  signal DataWe_s, HdrWe_s, ErrWe_s : std_logic;
begin
  Clk_s <= not Clk_s after 5 ns;

  DUT : entity work.avalon_stream_input
    port map (
      sys_clock_i => Clk_s,
      sys_reset_ni => ResetN_s,
      avl_st_data_i => Input_s,
      avl_st_valid_i => Valid_s,
      avl_st_start_of_packet_i => Sop_s,
      avl_st_end_of_packet_i => Eop_s,
      avl_st_ready_o => ready_s,
      data_fifo_full_i => '0',
      data_fifo_write_data_o => DataOut_s,
      data_fifo_write_en_o => DataWe_s,
      hdr_fifo_wr_usedw_i => (others => '0'),
      hdr_fifo_write_data_o => HdrOut_s,
      hdr_fifo_write_en_o => HdrWe_s,
      err_fifo_wr_usedw_i => (others => '0'),
      err_fifo_write_data_o => ErrOut_s,
      err_fifo_write_en_o => ErrWe_s
    );

  -- External stimulus must come from the same clock as the DUT.
  P_INPUT_TIMING : process (ResetN_s, Valid_s, Sop_s, Eop_s, Input_s)
  begin
    if now > 0 ns then
      if not (Clk_s = '1' and Clk_s'last_event = 0 ns) then
        report "External stimulus changed outside the rising edge of Clk_s" severity failure;
      end if;
    end if;
  end process P_INPUT_TIMING;

  P_TEST : process
    variable ExpectedWord0_v, ExpectedWord1_v : Word_t;
    variable Scenario_v : Scenario_t := READ_REQUEST;
    variable ExpectedPayloadWords_v : natural := 0;
    variable AcceptedInputWords_v, AcceptedPayloadWords_v : natural := 0;
    variable WrittenDataWords_v, WrittenHeaderWords_v, WrittenErrorWords_v : natural := 0;

    procedure StartScenario(Scenario : Scenario_t; Word0, Word1 : Word_t;
                            PayloadWords : natural) is
    begin
      wait until rising_edge(Clk_s);
      Scenario_v := Scenario;
      ExpectedWord0_v := Word0;
      ExpectedWord1_v := Word1;
      ExpectedPayloadWords_v := PayloadWords;
      AcceptedInputWords_v := 0;
      AcceptedPayloadWords_v := 0;
      WrittenDataWords_v := 0;
      WrittenHeaderWords_v := 0;
      WrittenErrorWords_v := 0;
    end procedure;

    procedure Tick is
      variable Length_v : natural;
    begin
      wait until rising_edge(Clk_s);
      if ErrWe_s = '1' then
        if not (Scenario_v = INVALID_MASK_REQUEST and WrittenErrorWords_v < 2) then
          report "Unexpected write to ErrorFIFO" severity failure;
        end if;
        if WrittenErrorWords_v = 0 then
          if not (ErrOut_s = ExpectedMaskErrorWord0_c) then
            report "Wrong ErrorFIFO Word0: expected error code 0x05 in bits [41:34]" severity failure;
          end if;
        else
          if not (ErrOut_s = ExpectedWord1_v) then
            report "ErrorFIFO must preserve the original Word1" severity failure;
          end if;
        end if;
        report "OUT ErrFIFO Word" & integer'image(WrittenErrorWords_v) &
               "=0x" & to_hstring(ErrOut_s);
        WrittenErrorWords_v := WrittenErrorWords_v + 1;
      end if;

      if Valid_s = '1' and Ready_s = '1' then
        if AcceptedInputWords_v = 0 then
          Length_v := to_integer(unsigned(Input_s(33 downto 24)));
          report "IN  Word0=0x" & to_hstring(Input_s) &
                 "  OPCODE=0x" & to_hstring(Input_s(7 downto 0)) &
                 "  LENGTH=" & integer'image(Length_v) & " bytes";
        elsif AcceptedInputWords_v = 1 then
          if Scenario_v = READ_REQUEST then
            report "IN  Word1=0x" & to_hstring(Input_s) & "  Masks not used for READ";
          else
            report "IN  Word1=0x" & to_hstring(Input_s) &
                   "  FIRST_MASK=0x" & to_hstring(Input_s(55 downto 48)) &
                   "  LAST_MASK=0x" & to_hstring(Input_s(63 downto 56));
          end if;
        else
          report "IN  DATA[" & integer'image(AcceptedPayloadWords_v) &
                 "]=0x" & to_hstring(Input_s);
          AcceptedPayloadWords_v := AcceptedPayloadWords_v + 1;
        end if;
        AcceptedInputWords_v := AcceptedInputWords_v + 1;
      end if;

      if DataWe_s = '1' then
        if not (Scenario_v /= INVALID_MASK_REQUEST and WrittenDataWords_v < ExpectedPayloadWords_v) then
          report "Unexpected write to DataFIFO" severity failure;
        end if;
        if WrittenDataWords_v = 0 then
          if not (DataOut_s = Data0_c) then
            report "Wrong first payload word" severity failure;
          end if;
        else
          if not (DataOut_s = Data1_c) then
            report "Wrong second payload word" severity failure;
          end if;
        end if;
        report "OUT DataFIFO DATA[" & integer'image(WrittenDataWords_v) &
               "]=0x" & to_hstring(DataOut_s);
        WrittenDataWords_v := WrittenDataWords_v + 1;
      end if;

      if HdrWe_s = '1' then
        if not (Scenario_v /= INVALID_MASK_REQUEST) then
          report "An invalid packet must not write to HeaderFIFO" severity failure;
        end if;
        if not (DataWe_s = '0' and WrittenDataWords_v = ExpectedPayloadWords_v) then
          report "Header was written before all data words reached DataFIFO" severity failure;
        end if;
        if not (WrittenHeaderWords_v < 2) then
          report "Extra header word" severity failure;
        end if;
        if WrittenHeaderWords_v = 0 then
          if not (HdrOut_s = ExpectedWord0_v) then
            report "Wrong header Word0" severity failure;
          end if;
        else
          if not (HdrOut_s = ExpectedWord1_v) then
            report "Wrong header Word1" severity failure;
          end if;
        end if;
        report "OUT HdrFIFO Word" & integer'image(WrittenHeaderWords_v) &
               "=0x" & to_hstring(HdrOut_s);
        WrittenHeaderWords_v := WrittenHeaderWords_v + 1;
      end if;
    end procedure;

    -- Called at a rising edge. This word can transfer starting at the next edge.
    procedure SendWord(Word : Word_t; Sop, Eop : std_logic) is
    begin
      Input_s <= Word;
      Sop_s <= Sop;
      Eop_s <= Eop;
      Valid_s <= '1';
      for Cycle in 1 to 20 loop
        Tick;
        if Valid_s = '1' and Ready_s = '1' then
          Valid_s <= '0';
          Sop_s <= '0';
          Eop_s <= '0';
          return;
        end if;
      end loop;
      report "Timed out waiting for Avalon-ST READY" severity failure;
    end procedure;

    procedure CheckScenario is
      variable ExpectedDataWrites_v : natural := ExpectedPayloadWords_v;
      variable ExpectedHeaderWrites_v : natural := 2;
      variable ExpectedErrorWrites_v : natural := 0;
    begin
      if Scenario_v = INVALID_MASK_REQUEST then
        ExpectedDataWrites_v := 0;
        ExpectedHeaderWrites_v := 0;
        ExpectedErrorWrites_v := 2;
      end if;

      for Cycle in 1 to 16 loop
        Tick;
        exit when WrittenDataWords_v = ExpectedDataWrites_v and
                  WrittenHeaderWords_v = ExpectedHeaderWrites_v and
                  WrittenErrorWords_v = ExpectedErrorWrites_v;
      end loop;
      if not (AcceptedInputWords_v = 2 + ExpectedPayloadWords_v and
              AcceptedPayloadWords_v = ExpectedPayloadWords_v and
              WrittenDataWords_v = ExpectedDataWrites_v and
              WrittenHeaderWords_v = ExpectedHeaderWrites_v and
              WrittenErrorWords_v = ExpectedErrorWrites_v) then
        report "Wrong number of accepted or written words" severity failure;
      end if;
      report "PASS " & Scenario_t'image(Scenario_v) &
             "  input=" & integer'image(AcceptedInputWords_v) &
             "  payload=" & integer'image(AcceptedPayloadWords_v) &
             "  DataFIFO writes=" & integer'image(WrittenDataWords_v) &
             "  HdrFIFO writes=" & integer'image(WrittenHeaderWords_v) &
             "  ErrFIFO writes=" & integer'image(WrittenErrorWords_v);
      for Cycle in 1 to 4 loop
        Tick;
      end loop;
    end procedure;
  begin
    for Cycle in 1 to 2 loop Tick; end loop;
    ResetN_s <= '1';

    StartScenario(READ_REQUEST, ReadWord0_c, ReadWord1_c, 0);
    report "=== 1. READ: request 8 bytes, send only Word0 and Word1 ===";
    SendWord(ReadWord0_c, '1', '0');
    SendWord(ReadWord1_c, '0', '1');
    CheckScenario;

    StartScenario(WRITE_REQUEST, WriteWord0_c, WriteWord1_c, 2);
    report "=== 2. WRITE: 16 bytes, two payload words ===";
    SendWord(WriteWord0_c, '1', '0');
    SendWord(WriteWord1_c, '0', '0');
    SendWord(Data0_c, '0', '0');
    SendWord(Data1_c, '0', '1');
    CheckScenario;

    StartScenario(INVALID_MASK_REQUEST, InvalidMaskWord0_c, InvalidMaskWord1_c, 2);
    report "=== 3. WRITE with invalid FIRST_MASK=0x55: discard two data words and report 0x05 ===";
    SendWord(InvalidMaskWord0_c, '1', '0');
    SendWord(InvalidMaskWord1_c, '0', '0');
    SendWord(Data0_c, '0', '0');
    SendWord(Data1_c, '0', '1');
    CheckScenario;

    wait for 1 ns;
    report "ALL TESTS PASSED";
    stop;
    wait;
  end process P_TEST;

  P_TIMEOUT : process
  begin
    wait for 2 us;
    report "Testbench watchdog timeout" severity failure;
    wait;
  end process P_TIMEOUT;
end architecture Test;
