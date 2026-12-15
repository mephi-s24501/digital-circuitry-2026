library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity AvalonStreamInput is
  port (
    Sys_Clock_i : in std_logic;
    Sys_ResetN_i : in std_logic;
    AvlST_Data_i : in std_logic_vector(63 downto 0);
    AvlST_Valid_i : in std_logic;
    AvlST_StartOfPacket_i : in std_logic;
    AvlST_EndOfPacket_i : in std_logic;
    AvlST_Ready_o : out std_logic;
    DataFifo_Full_i : in std_logic;
    DataFifo_WriteData_o : out std_logic_vector(63 downto 0);
    DataFifo_WriteEn_o : out std_logic;
    HdrFifo_Full_i : in std_logic;
    HdrFifo_WriteData_o : out std_logic_vector(63 downto 0);
    HdrFifo_WriteEn_o : out std_logic;
    ErrFifo_Full_i : in std_logic;
    ErrFifo_WriteData_o : out std_logic_vector(63 downto 0);
    ErrFifo_WriteEn_o : out std_logic
  );
end entity AvalonStreamInput;

architecture rtl of AvalonStreamInput is
  constant FifoAddressWidth_c : positive := 9;
  type ParserState_t is (IDLE, READ_HEADERS, CHECK_HEADER, FORWARD_DATA,
                         SKIP_DATA, SEND_HEADER0, SEND_HEADER1, SEND_ERROR0, SEND_ERROR1);

  -- Word0 uses the NAND controller's internal command IDs.
  constant ReadOpcode_c : std_logic_vector(7 downto 0) := x"00";
  constant ChangeReadColumnOpcode_c : std_logic_vector(7 downto 0) := x"05";
  constant EraseBlockOpcode_c : std_logic_vector(7 downto 0) := x"60";
  constant PageProgramOpcode_c : std_logic_vector(7 downto 0) := x"80";
  constant ChangeWriteColumnOpcode_c : std_logic_vector(7 downto 0) := x"85";
  constant ReadIdOpcode_c : std_logic_vector(7 downto 0) := x"90";
  constant ReadParameterOpcode_c : std_logic_vector(7 downto 0) := x"EC";
  constant GetFeaturesOpcode_c : std_logic_vector(7 downto 0) := x"EE";
  constant SetFeaturesOpcode_c : std_logic_vector(7 downto 0) := x"EF";
  constant ResetOpcode_c : std_logic_vector(7 downto 0) := x"FF";

  constant NoError_c : std_logic_vector(7 downto 0) := x"00";
  constant UnknownOpcode_c : std_logic_vector(7 downto 0) := x"02";
  constant InvalidLength_c : std_logic_vector(7 downto 0) := x"03";
  constant InvalidMask_c : std_logic_vector(7 downto 0) := x"05";
  constant ErrorPadding_c : std_logic_vector(21 downto 0) := (others => '0');

  function IsMaskValid(Mask : std_logic_vector(7 downto 0)) return boolean is
  begin
    return Mask = x"80" or Mask = x"C0" or Mask = x"E0" or Mask = x"F0" or
           Mask = x"F8" or Mask = x"FC" or Mask = x"FE" or Mask = x"FF";
  end function IsMaskValid;

  signal InPacket_r : std_logic;
  signal FifoWriteReq_s : std_logic;
  signal FifoReadReq_s : std_logic;
  signal FifoFull_s : std_logic;
  signal FifoEmpty_s : std_logic;
  signal FifoReadData_s : std_logic_vector(63 downto 0);

  signal ParserState_r : ParserState_t;
  signal Word0Captured_r : boolean;
  signal Word0_r : std_logic_vector(63 downto 0);
  -- Word1: RESERVED[63:56], LAST_MASK[55:48], ADDRESS[47:0].
  signal Word1_r : std_logic_vector(63 downto 0);
  signal DataWord_r : std_logic_vector(63 downto 0);
  signal DataPending_r : boolean;
  signal RemainingWords_r : natural range 0 to 128;
  signal ErrorCode_r : std_logic_vector(7 downto 0);

  signal Ready_s : boolean;
  signal Push_s : boolean;
  signal ReadAllowed_s : boolean;
  signal Pop_s : boolean;
  signal CaptureHeader_s : boolean;
  signal CaptureWord0_s : boolean;
  signal CaptureWord1_s : boolean;
  signal CaptureData_s : boolean;
  signal Opcode_s : std_logic_vector(7 downto 0);
  signal Length_s : natural range 0 to 1023;
  signal HasInputData_s : boolean;
  signal HasReadLength_s : boolean;
  signal PayloadWords_s : natural range 0 to 128;
  signal HeaderError_s : std_logic_vector(7 downto 0);
  signal DataWrite_s : boolean;
  signal HeaderWrite_s : boolean;
  signal ErrorWrite_s : boolean;
begin
  InputFifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => FifoAddressWidth_c
    )
    port map (
      nrst_i => Sys_ResetN_i,
      wr_clk_i => Sys_Clock_i,
      rd_clk_i => Sys_Clock_i,
      wr_req_i => FifoWriteReq_s,
      rd_req_i => FifoReadReq_s,
      write_data_i => AvlST_Data_i,
      read_data_o => FifoReadData_s,
      wr_full_o => FifoFull_s,
      rd_empty_o => FifoEmpty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  Ready_s <= Sys_ResetN_i = '1' and FifoFull_s = '0';
  Push_s <= Ready_s and AvlST_Valid_i = '1' and
            (InPacket_r = '1' or AvlST_StartOfPacket_i = '1');
  FifoWriteReq_s <= '1' when Push_s else '0';
  AvlST_Ready_o <= '1' when Ready_s else '0';

  ReadAllowed_s <= Sys_ResetN_i = '1' and FifoEmpty_s = '0' and
                   DataFifo_Full_i = '0' and HdrFifo_Full_i = '0' and ErrFifo_Full_i = '0';
  CaptureHeader_s <= ReadAllowed_s and ParserState_r = READ_HEADERS;
  CaptureWord0_s <= CaptureHeader_s and not Word0Captured_r;
  CaptureWord1_s <= CaptureHeader_s and Word0Captured_r;
  CaptureData_s <= ReadAllowed_s and ParserState_r = FORWARD_DATA and
                   RemainingWords_r > 0 and (not DataPending_r or DataWrite_s);
  Pop_s <= CaptureHeader_s or CaptureData_s or
           (ReadAllowed_s and ParserState_r = SKIP_DATA);

  FifoReadReq_s <= '1' when Pop_s else '0';

  Opcode_s <= Word0_r(7 downto 0);
  Length_s <= to_integer(unsigned(Word0_r(33 downto 24))) when ParserState_r = CHECK_HEADER else 0;
  HasInputData_s <= Opcode_s = PageProgramOpcode_c or Opcode_s = ChangeWriteColumnOpcode_c or
                    Opcode_s = SetFeaturesOpcode_c;
  HasReadLength_s <= Opcode_s = ReadOpcode_c or Opcode_s = ReadIdOpcode_c or
                     Opcode_s = ReadParameterOpcode_c or
                     Opcode_s = ChangeReadColumnOpcode_c or Opcode_s = GetFeaturesOpcode_c;
  PayloadWords_s <= (Length_s + 7) / 8 when HasInputData_s else 0;

  P_HEADER_CHECK : process (all)
  begin
    HeaderError_s <= NoError_c;
    if ParserState_r = CHECK_HEADER then
      if not HasInputData_s and not HasReadLength_s and
         Opcode_s /= EraseBlockOpcode_c and Opcode_s /= ResetOpcode_c then
        HeaderError_s <= UnknownOpcode_c;
      elsif (HasInputData_s or HasReadLength_s) and Length_s = 0 then
        HeaderError_s <= InvalidLength_c;
      elsif HasInputData_s and not IsMaskValid(Word1_r(55 downto 48)) then
        HeaderError_s <= InvalidMask_c;
      end if;
    end if;
  end process P_HEADER_CHECK;

  DataWrite_s <= Sys_ResetN_i = '1' and DataPending_r and DataFifo_Full_i = '0';
  HeaderWrite_s <= Sys_ResetN_i = '1' and HdrFifo_Full_i = '0' and
                   (ParserState_r = SEND_HEADER0 or ParserState_r = SEND_HEADER1);
  ErrorWrite_s <= Sys_ResetN_i = '1' and ErrFifo_Full_i = '0' and
                  (ParserState_r = SEND_ERROR0 or ParserState_r = SEND_ERROR1);

  DataFifo_WriteData_o <= DataWord_r;
  DataFifo_WriteEn_o <= '1' when DataWrite_s else '0';
  HdrFifo_WriteData_o <= Word1_r when ParserState_r = SEND_HEADER1 else Word0_r;
  HdrFifo_WriteEn_o <= '1' when HeaderWrite_s else '0';
  ErrFifo_WriteData_o <= Word1_r when ParserState_r = SEND_ERROR1 else
                        ErrorPadding_c & ErrorCode_r & Word0_r(33 downto 0);
  ErrFifo_WriteEn_o <= '1' when ErrorWrite_s else '0';

  P_REGISTERS : process (Sys_Clock_i, Sys_ResetN_i)
  begin
    if Sys_ResetN_i = '0' then
      InPacket_r <= '0';
      ParserState_r <= IDLE;
      Word0Captured_r <= false;
      DataPending_r <= false;
      RemainingWords_r <= 0;
      ErrorCode_r <= NoError_c;
    elsif rising_edge(Sys_Clock_i) then
      if Push_s then
        InPacket_r <= not AvlST_EndOfPacket_i;
      end if;

      if CaptureData_s then
        DataPending_r <= true;
      elsif DataWrite_s then
        DataPending_r <= false;
      end if;

      case ParserState_r is
        when IDLE =>
          if ReadAllowed_s then
            ParserState_r <= READ_HEADERS;
          end if;

        when READ_HEADERS =>
          if CaptureWord0_s then
            Word0Captured_r <= true;
          elsif CaptureWord1_s then
            Word0Captured_r <= false;
            ParserState_r <= CHECK_HEADER;
          end if;

        when CHECK_HEADER =>
          RemainingWords_r <= PayloadWords_s;
          if HeaderError_s /= NoError_c then
            ErrorCode_r <= HeaderError_s;
            if PayloadWords_s > 0 then
              ParserState_r <= SKIP_DATA;
            else
              ParserState_r <= SEND_ERROR0;
            end if;
          elsif PayloadWords_s > 0 then
            ParserState_r <= FORWARD_DATA;
          else
            ParserState_r <= SEND_HEADER0;
          end if;

        when FORWARD_DATA =>
          if CaptureData_s then
            RemainingWords_r <= RemainingWords_r - 1;
          elsif DataWrite_s and RemainingWords_r = 0 then
            ParserState_r <= SEND_HEADER0;
          end if;

        when SKIP_DATA =>
          if Pop_s then
            RemainingWords_r <= RemainingWords_r - 1;
            if RemainingWords_r = 1 then
              ParserState_r <= SEND_ERROR0;
            end if;
          end if;

        when SEND_HEADER0 =>
          if HeaderWrite_s then
            ParserState_r <= SEND_HEADER1;
          end if;

        when SEND_HEADER1 =>
          if HeaderWrite_s then
            ParserState_r <= IDLE;
          end if;

        when SEND_ERROR0 =>
          if ErrorWrite_s then
            ParserState_r <= SEND_ERROR1;
          end if;

        when SEND_ERROR1 =>
          if ErrorWrite_s then
            ParserState_r <= IDLE;
          end if;
      end case;
    end if;
  end process P_REGISTERS;

  -- The FIFO presents the current word whenever FifoEmpty_s is low.
  P_FIFO_CAPTURE : process (Sys_Clock_i)
  begin
    if rising_edge(Sys_Clock_i) then
      if CaptureWord0_s then
        Word0_r <= FifoReadData_s;
      elsif CaptureWord1_s then
        Word1_r <= FifoReadData_s;
      elsif CaptureData_s then
        DataWord_r <= FifoReadData_s;
      end if;
    end if;
  end process P_FIFO_CAPTURE;
end architecture rtl;
