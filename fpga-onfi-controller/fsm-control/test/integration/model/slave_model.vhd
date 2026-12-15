-- Simulation-only model, adapted from the previously supplied Slave snapshot.
-- Assumes complete, well-formed packets and forwards header and data verbatim.
-- Header and mask validation belongs to the FSM in this test.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity slave_model is
  port (
    sys_clock_i : in std_logic;
    sys_resetn_i : in std_logic;
    avlst_data_i : in std_logic_vector(63 downto 0);
    avlst_valid_i : in std_logic;
    avlst_startofpacket_i : in std_logic;
    avlst_endofpacket_i : in std_logic;
    avlst_ready_o : out std_logic;
    datafifo_full_i : in std_logic;
    datafifo_writedata_o : out std_logic_vector(63 downto 0);
    datafifo_writeen_o : out std_logic;
    hdrfifo_full_i : in std_logic;
    hdrfifo_writedata_o : out std_logic_vector(63 downto 0);
    hdrfifo_writeen_o : out std_logic;
    errfifo_full_i : in std_logic;
    errfifo_writedata_o : out std_logic_vector(63 downto 0);
    errfifo_writeen_o : out std_logic;
    diag_busy_o : out std_logic;
    diag_protocolerror_o : out std_logic
  );
end entity slave_model;

architecture sim of slave_model is
  constant FIFODEPTH_C : positive := 260;
  type fifomemory_t is array (0 to FIFODEPTH_C - 1) of std_logic_vector(63 downto 0);
  type parserstate_t is (WAIT_WORD0, WAIT_WORD1, CHECK_HEADER, FORWARD_DATA,
                         SKIP_DATA, SEND_HEADER0, SEND_HEADER1, SEND_ERROR);

  constant READOPCODE_C : std_logic_vector(7 downto 0) := x"00";
  constant WRITEOPCODE_C : std_logic_vector(7 downto 0) := x"80";
  constant READIDOPCODE_C : std_logic_vector(7 downto 0) := x"90";
  constant READPARAMETEROPCODE_C : std_logic_vector(7 downto 0) := x"EC";
  constant ERASEBLOCKOPCODE_C : std_logic_vector(7 downto 0) := x"60";
  constant RESETOPCODE_C : std_logic_vector(7 downto 0) := x"FF";
  constant READSTATUSOPCODE_C : std_logic_vector(7 downto 0) := x"70";
  constant CHANGEREADCOLUMNOPCODE_C : std_logic_vector(7 downto 0) := x"05";
  constant CHANGEWRITECOLUMNOPCODE_C : std_logic_vector(7 downto 0) := x"85";
  constant SETFEATURESOPCODE_C : std_logic_vector(7 downto 0) := x"EF";
  constant GETFEATURESOPCODE_C : std_logic_vector(7 downto 0) := x"EE";

  constant NOERROR_C : std_logic_vector(7 downto 0) := x"00";
  constant UNKNOWNOPCODE_C : std_logic_vector(7 downto 0) := x"02";
  constant INVALIDLENGTH_C : std_logic_vector(7 downto 0) := x"03";

  function NextFifoAddress(Address : unsigned) return unsigned is
  begin
    if Address = to_unsigned(FIFODEPTH_C - 1, Address'length) then
      return (Address'range => '0');
    end if;
    return Address + 1;
  end function NextFifoAddress;

  signal inpacket_r : std_logic;
  signal fifomemory_r : fifomemory_t;
  signal writeaddress_r : unsigned(8 downto 0);
  signal readaddress_r : unsigned(8 downto 0);
  signal usedwords_r : natural range 0 to FIFODEPTH_C;

  signal parserstate_r : parserstate_t;
  signal word0_r : std_logic_vector(63 downto 0);
  signal word1_r : std_logic_vector(63 downto 0);
  signal dataword_r : std_logic_vector(63 downto 0);
  signal datapending_r : boolean;
  signal remainingwords_r : natural range 0 to 128;
  signal errorcode_r : std_logic_vector(7 downto 0);
  signal protocolerror_r : std_logic;

  signal ready_s : boolean;
  signal push_s : boolean;
  signal readallowed_s : boolean;
  signal pop_s : boolean;
  signal captureword0_s : boolean;
  signal captureword1_s : boolean;
  signal capturedata_s : boolean;
  signal opcode_s : std_logic_vector(7 downto 0);
  signal length_s : natural range 0 to 1023;
  signal hasinputdata_s : boolean;
  signal hasreadlength_s : boolean;
  signal payloadwords_s : natural range 0 to 128;
  signal headererror_s : std_logic_vector(7 downto 0);
  signal datawrite_s : boolean;
  signal headerwrite_s : boolean;
  signal errorwrite_s : boolean;
begin
  ready_s <= sys_resetn_i = '1' and usedwords_r < FIFODEPTH_C;
  push_s <= ready_s and avlst_valid_i = '1' and
            (inpacket_r = '1' or avlst_startofpacket_i = '1');
  avlst_ready_o <= '1' when ready_s else '0';

  readallowed_s <= sys_resetn_i = '1' and usedwords_r > 0 and
                   datafifo_full_i = '0' and hdrfifo_full_i = '0' and errfifo_full_i = '0';
  captureword0_s <= readallowed_s and parserstate_r = WAIT_WORD0;
  captureword1_s <= readallowed_s and parserstate_r = WAIT_WORD1;
  capturedata_s <= readallowed_s and parserstate_r = FORWARD_DATA and
                   remainingwords_r > 0 and (not datapending_r or datawrite_s);
  pop_s <= captureword0_s or captureword1_s or capturedata_s or
           (readallowed_s and parserstate_r = SKIP_DATA);

  opcode_s <= word0_r(7 downto 0);
  length_s <= to_integer(unsigned(word0_r(33 downto 24))) when parserstate_r = CHECK_HEADER else 0;
  hasinputdata_s <= opcode_s = WRITEOPCODE_C or opcode_s = CHANGEWRITECOLUMNOPCODE_C or
                    opcode_s = SETFEATURESOPCODE_C;
  hasreadlength_s <= opcode_s = READOPCODE_C or opcode_s = READIDOPCODE_C or
                     opcode_s = READPARAMETEROPCODE_C or opcode_s = READSTATUSOPCODE_C or
                     opcode_s = CHANGEREADCOLUMNOPCODE_C or opcode_s = GETFEATURESOPCODE_C;
  payloadwords_s <= (length_s + 7) / 8 when hasinputdata_s else 0;

  p_header_check : process (all)
  begin
    headererror_s <= NOERROR_C;
    if parserstate_r = CHECK_HEADER then
      if not hasinputdata_s and not hasreadlength_s and
         opcode_s /= ERASEBLOCKOPCODE_C and opcode_s /= RESETOPCODE_C then
        headererror_s <= UNKNOWNOPCODE_C;
      elsif (hasinputdata_s or hasreadlength_s) and length_s = 0 then
        headererror_s <= INVALIDLENGTH_C;
      end if;
    end if;
  end process p_header_check;

  datawrite_s <= sys_resetn_i = '1' and datapending_r and datafifo_full_i = '0';
  headerwrite_s <= sys_resetn_i = '1' and hdrfifo_full_i = '0' and
                   (parserstate_r = SEND_HEADER0 or parserstate_r = SEND_HEADER1);
  errorwrite_s <= sys_resetn_i = '1' and errfifo_full_i = '0' and parserstate_r = SEND_ERROR;

  datafifo_writedata_o <= dataword_r;
  datafifo_writeen_o <= '1' when datawrite_s else '0';
  hdrfifo_writedata_o <= word1_r when parserstate_r = SEND_HEADER1 else word0_r;
  hdrfifo_writeen_o <= '1' when headerwrite_s else '0';
  errfifo_writedata_o <= (63 downto 42 => '0') & errorcode_r & word0_r(33 downto 0);
  errfifo_writeen_o <= '1' when errorwrite_s else '0';
  diag_busy_o <= '1' when sys_resetn_i = '1' and
                 (usedwords_r > 0 or inpacket_r = '1' or parserstate_r /= WAIT_WORD0) else '0';
  diag_protocolerror_o <= sys_resetn_i and protocolerror_r;

  p_registers : process (sys_clock_i, sys_resetn_i)
  begin
    if sys_resetn_i = '0' then
      inpacket_r <= '0';
      writeaddress_r <= (others => '0');
      readaddress_r <= (others => '0');
      usedwords_r <= 0;
      parserstate_r <= WAIT_WORD0;
      datapending_r <= false;
      remainingwords_r <= 0;
      errorcode_r <= NOERROR_C;
      protocolerror_r <= '0';
    elsif rising_edge(sys_clock_i) then
      if push_s then
        inpacket_r <= not avlst_endofpacket_i;
        writeaddress_r <= NextFifoAddress(writeaddress_r);
      end if;

      if pop_s then
        readaddress_r <= NextFifoAddress(readaddress_r);
      end if;

      if push_s and not pop_s then
        usedwords_r <= usedwords_r + 1;
      elsif pop_s and not push_s then
        usedwords_r <= usedwords_r - 1;
      end if;

      if capturedata_s then
        datapending_r <= true;
      elsif datawrite_s then
        datapending_r <= false;
      end if;

      protocolerror_r <= '0';
      case parserstate_r is
        when WAIT_WORD0 =>
          if captureword0_s then
            parserstate_r <= WAIT_WORD1;
          end if;

        when WAIT_WORD1 =>
          if captureword1_s then
            parserstate_r <= CHECK_HEADER;
          end if;

        when CHECK_HEADER =>
          remainingwords_r <= payloadwords_s;
          if headererror_s /= NOERROR_C then
            errorcode_r <= headererror_s;
            protocolerror_r <= '1';
            if payloadwords_s > 0 then
              parserstate_r <= SKIP_DATA;
            else
              parserstate_r <= SEND_ERROR;
            end if;
          elsif payloadwords_s > 0 then
            parserstate_r <= FORWARD_DATA;
          else
            parserstate_r <= SEND_HEADER0;
          end if;

        when FORWARD_DATA =>
          if capturedata_s then
            remainingwords_r <= remainingwords_r - 1;
          elsif datawrite_s and remainingwords_r = 0 then
            parserstate_r <= SEND_HEADER0;
          end if;

        when SKIP_DATA =>
          if pop_s then
            remainingwords_r <= remainingwords_r - 1;
            if remainingwords_r = 1 then
              parserstate_r <= SEND_ERROR;
            end if;
          end if;

        when SEND_HEADER0 =>
          if headerwrite_s then
            parserstate_r <= SEND_HEADER1;
          end if;

        when SEND_HEADER1 =>
          if headerwrite_s then
            parserstate_r <= WAIT_WORD0;
          end if;

        when SEND_ERROR =>
          if errorwrite_s then
            parserstate_r <= WAIT_WORD0;
          end if;
      end case;
    end if;
  end process p_registers;

  p_fifo_memory : process (sys_clock_i)
    variable readword_v : std_logic_vector(63 downto 0);
  begin
    if rising_edge(sys_clock_i) then
      if push_s then
        fifomemory_r(to_integer(writeaddress_r)) <= avlst_data_i;
      end if;

      if captureword0_s or captureword1_s or capturedata_s then
        readword_v := fifomemory_r(to_integer(readaddress_r));
        if captureword0_s then
          word0_r <= readword_v;
        elsif captureword1_s then
          word1_r <= readword_v;
        else
          dataword_r <= readword_v;
        end if;
      end if;
    end if;
  end process p_fifo_memory;
end architecture sim;
