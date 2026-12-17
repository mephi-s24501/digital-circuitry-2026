library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use work.Onfi_Pkg.all;

package onfi_fsm_pkg is
  subtype id_t is std_logic_vector(15 downto 0);
  subtype word_t is std_logic_vector(63 downto 0);
  subtype request_length_t is natural range 0 to 1023;

  type request_t is record
    opcode      : byte_t;
    command     : onfi_command_t;
    id          : id_t;
    length      : std_logic_vector(9 downto 0);
    odd_column  : std_logic;
    validation_error : byte_t;
  end record request_t;

  -- Коды результата в заголовке ответа Master.
  constant SUCCESS_C       : byte_t := x"00";
  constant HDR_OUT_TIMEOUT_C : byte_t := x"8F";
  constant PHY_TIMEOUT_C   : byte_t := x"82";
  constant NAND_FAIL_C     : byte_t := x"83";
  constant PHY_CONTRACT_C  : byte_t := x"84";
  constant NAND_NOT_RDY_C  : byte_t := x"85";
  constant NEED_RESET_C    : byte_t := x"86";
  constant NEED_RESTART_C  : byte_t := x"87";
  constant NO_OPEN_PAGE_C  : byte_t := x"88";
  constant REQUEST_RSV_C   : byte_t := x"89";
  constant REQUEST_ADDR_C  : byte_t := x"8A";
  constant REQUEST_LEN_C   : byte_t := x"8B";
  constant REQUEST_DATA_C  : byte_t := x"8C";
  constant REQUEST_DDR_C   : byte_t := x"8D";
  constant REQUEST_OPCODE_C : byte_t := x"8E";
  constant NO_OPEN_PROGRAM_C : byte_t := x"90";

  constant EMPTY_REQUEST_C : request_t := (
    opcode => x"00", command => ONFI_EMPTY, id => x"0000", length => (others => '0'),
    odd_column => '0', validation_error => SUCCESS_C
  );

  function counter_width(maximum : natural) return positive;
  function iv(data : std_logic_vector) return natural;
  function words(bytes : natural) return natural;
  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : natural;
    row_count : natural;
    data_len : natural
  ) return word_t;
  function valid_bytes(data : word_t; byte_count : natural) return word_t;
end package onfi_fsm_pkg;

package body onfi_fsm_pkg is
  function counter_width(maximum : natural) return positive is
    variable value_v : natural := maximum;
    variable width_v : positive := 1;
  begin
    while value_v > 1 loop
      value_v := value_v / 2;
      width_v := width_v + 1;
    end loop;
    return width_v;
  end function counter_width;

  function iv(data : std_logic_vector) return natural is
  begin
    return conv_integer(unsigned(data));
  end function iv;

  function words(bytes : natural) return natural is
  begin
    return (bytes + 7) / 8;
  end function words;

  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : natural;
    row_count : natural;
    data_len : natural
  ) return word_t is
  begin
    return fsm_header_to_vector(fsm_header_in_t'(
      id => id,
      cmd1 => cmd1,
      cmd2 => cmd2,
      cmd2_en => cmd2_en,
      col_cnt => std_logic_vector(conv_unsigned(col_count, 4)),
      row_cnt => std_logic_vector(conv_unsigned(row_count, 4)),
      data_len => std_logic_vector(conv_unsigned(data_len, 16))
    ));
  end function phy_header;

  -- Полезные байты занимают младшие позиции слова. Остальные байты обнуляем.
  function valid_bytes(data : word_t; byte_count : natural) return word_t is
  begin
    case byte_count is
      when 0 => return (others => '0');
      when 1 => return x"00000000000000" & data(7 downto 0);
      when 2 => return x"000000000000" & data(15 downto 0);
      when 3 => return x"0000000000" & data(23 downto 0);
      when 4 => return x"00000000" & data(31 downto 0);
      when 5 => return x"000000" & data(39 downto 0);
      when 6 => return x"0000" & data(47 downto 0);
      when 7 => return x"00" & data(55 downto 0);
      when others => return data;
    end case;
  end function valid_bytes;
end package body onfi_fsm_pkg;
