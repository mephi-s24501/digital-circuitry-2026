library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use ieee.math_real.all;
use work.Onfi_Pkg.all;

-- package собирает общие определения, доступные всем этапам FSM через use.
package onfi_fsm_pkg is
  -- subtype задаёт удобные имена существующим типам и диапазонам битов.
  subtype id_t is std_logic_vector(15 downto 0);
  subtype word_t is std_logic_vector(63 downto 0);
  subtype request_length_vector_t is std_logic_vector(9 downto 0);
  subtype request_length_t is natural range 0 to 2 ** request_length_vector_t'length - 1;

  -- record объединяет поля одного запроса; доступ к полю записывается через точку.
  type request_t is record
    opcode      : byte_t;
    command     : onfi_command_t;
    id          : id_t;
    length      : request_length_vector_t;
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

  -- Начальное значение записи; => связывает имя поля с его значением.
  constant EMPTY_REQUEST_C : request_t := (
    opcode => x"00", command => ONFI_EMPTY, id => x"0000", length => (others => '0'),
    odd_column => '0', validation_error => SUCCESS_C
  );

  -- Здесь объявлены интерфейсы функций; их реализация находится в package body.
  -- counter_width подбирает число битов для счётчика с включительной границей.
  function counter_width(maximum : natural) return positive;
  -- words округляет число байтов вверх до количества 64-битных слов.
  function words(bytes : natural) return natural;
  function words(bytes : std_logic_vector; width : positive) return std_logic_vector;
  -- Две версии phy_header принимают числа разных типов и собирают заголовок PHY.
  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : natural;
    row_count : natural;
    data_len : natural;
    address : word_t := (others => '0')
  ) return header_vector_t;
  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : std_logic_vector;
    row_count : std_logic_vector;
    data_len : std_logic_vector;
    address : word_t := (others => '0')
  ) return header_vector_t;
  function valid_bytes(data : word_t; byte_count : std_logic_vector) return word_t;
end package onfi_fsm_pkg;

-- Тела функций описывают вычисления, объявленные в интерфейсе пакета.
package body onfi_fsm_pkg is
  function counter_width(maximum : natural) return positive is
  begin
    if maximum = 0 then
      return 1;
    end if;
    -- Полушаг даёт ширину для включительной границы и исключает округление на степенях двойки.
    return natural(ceil(log2(real(maximum) + 0.5)));
  end function counter_width;

  function words(bytes : natural) return natural is
  begin
    return (bytes + 7) / 8;
  end function words;

  function words(bytes : std_logic_vector; width : positive) return std_logic_vector is
    -- alias задаёт альтернативное имя с удобной нумерацией разрядов.
    alias bytes_v : std_logic_vector(bytes'length - 1 downto 0) is bytes;
    variable whole_words_v : std_logic_vector(width - 1 downto 0);
  begin
    -- Старшие биты дают целые слова; ненулевой остаток добавляет ещё одно.
    -- := присваивает значение переменной внутри процесса или функции.
    whole_words_v := conv_std_logic_vector(shr(unsigned('0' & bytes_v), conv_unsigned(3, 2)), width);
    if bytes_v(2 downto 0) /= 0 then
      return whole_words_v + 1;
    end if;
    return whole_words_v;
  end function words;

  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : natural;
    row_count : natural;
    data_len : natural;
    address : word_t := (others => '0')
  ) return header_vector_t is
  begin
    return phy_header(id, cmd1, cmd2, cmd2_en, conv_std_logic_vector(col_count, 4),
      conv_std_logic_vector(row_count, 4), conv_std_logic_vector(data_len, 16), address);
  end function phy_header;

  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : std_logic_vector;
    row_count : std_logic_vector;
    data_len : std_logic_vector;
    address : word_t := (others => '0')
  ) return header_vector_t is
  begin
    -- Создаём запись с именованными полями и упаковываем её в слово PHY.
    return fsm_header_to_vector(fsm_header_in_t'(
      id => id,
      cmd1 => cmd1,
      cmd2 => cmd2,
      cmd2_en => cmd2_en,
      col_cnt => conv_std_logic_vector(unsigned(col_count), 4),
      row_cnt => conv_std_logic_vector(unsigned(row_count), 4),
      data_len => conv_std_logic_vector(unsigned(data_len), 16),
      addr => address
    ));
  end function phy_header;

  -- Полезные байты занимают младшие позиции слова. Остальные байты обнуляем.
  function valid_bytes(data : word_t; byte_count : std_logic_vector) return word_t is
    variable masked_data_v : word_t := (others => '0');
  begin
    for byte_index in 0 to 7 loop
      if byte_count > byte_index then
        masked_data_v(8 * byte_index + 7 downto 8 * byte_index) :=
          data(8 * byte_index + 7 downto 8 * byte_index);
      end if;
    end loop;
    return masked_data_v;
  end function valid_bytes;
end package body onfi_fsm_pkg;
