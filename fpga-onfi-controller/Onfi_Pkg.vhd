-- Onfi_Pkg.vhd: общие типы и функции
--
-- Релизы файла обладают обратной совместимостью, если не указано иначе.
-- Для предложения изменений файла: создать PR и тегнуть Вадима (@kotanys) для ревью.
--
-- История версий
--  v1 :
--   - Первая версия.
--  v2 :
--   - Добавлены функции, связывающие onfi_command_t и опкоды.
--  v3 :
--   - Добавлены типы хедеров FSM <-> PHY и вспомогательные функции.
--   - Изменено поведение get_param_page_byte при i >= 768.
--     Вообще, стандарт предписывает отвечать на команду Read Parameter Page
--     тремя копиями Parameter Page; остальные байты не определяются.
--     Пусть и далее отправляются байты Parameter Page, это упрощает код.
--   - Добавлен тип internal_id_t для внутреннего представления команд
--     контроллера и вспомогательные функции. В качестве идентификаторов
--     используются коды только первого командного цикла поддерживаемых команд
--     ONFI 2.0, чего сейчас достаточно.
--  v3.1 :
--   - Явно отключен синтез assertов для Quartus Lite Edition.
--  v3.2 :
--   - Убран неявный каст std_logic -> boolean
--     в функции fsm_header_to_command для поддержки VHDL-93.
--  v4 :
--   - Добавлен internal_id для ONFI_READ_STATUS.
--  v5 :
--   - Добавлены определения интерфейса Avalon-ST.
--  v6 :
--   - Добавлена функция применения побитовой маски на выбранный байт в avlst_word_t.
--   - Добавлены типы заголовков Avalon-ST, упаковка запроса и распаковка ответа.
--  v7 :
--   - Добавлена функция получения командных циклов NAND для команды контроллера.
--  v8 : BREAKING CHANGE
--   - Входной хедер из FSM в PHY расширен до 128 бит: добавлено поле ADDR[63:0].
--   - header_in_vector_t расширен до 128 бит, для выходного хедера введён
--     header_out_vector_t (64 бита).
--   - Изменение не обладает обратной совместимостью с v7.
--  v9 :
--   - Добавлены константы значений поля RESULT для ответов FSM.
--  v10 : BREAKING CHANGE
--   - Переименованы значения поля RESULT в word1 ответа FSM.
--   - Добавлены значения поля ERROR_CODE в word0 ответа FSM.
--   - Изменение не обладает обратной совместимостью с v9.
--  v11 :
--   - command_to_opcodes расширена на все команды ONFI 2.0.

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.math_real.all;

package Onfi_Pkg is

  subtype byte_t is std_logic_vector(7 downto 0);
  type byte_array_t is array(natural range <>) of byte_t;

  type onfi_command_t is (
    ONFI_EMPTY,
    ONFI_ERROR,

    ONFI_READ,
    ONFI_READ_COPYBACK,
    ONFI_CHANGE_READ_COLUMN,
    ONFI_READ_CACHE_RANDOM,
    ONFI_READ_CACHE_SEQUENTIAL,
    ONFI_READ_CACHE_END,
    ONFI_BLOCK_ERASE,
    ONFI_INTERLEAVED_1,
    ONFI_READ_STATUS,
    ONFI_READ_STATUS_ENHANCED,
    ONFI_PAGE_PROGRAM,
    ONFI_INTERLEAVED_2,
    ONFI_PAGE_CACHE_PROGRAM,
    ONFI_COPYBACK_PROGRAM,
    ONFI_INTERLEAVED_3,
    ONFI_CHANGE_WRITE_COLUMN,
    ONFI_READ_ID,
    ONFI_READ_PARAMETER_PAGE,
    ONFI_READ_UNIQUE_ID,
    ONFI_GET_FEATURES,
    ONFI_SET_FEATURES,
    ONFI_RESET_SYNC,
    ONFI_RESET
  );

  function op_to_command(op : byte_t) return onfi_command_t;
  function op_pair_to_command(first_op : byte_t; second_op : byte_t) return onfi_command_t;
  function is_first_cycle_op(op : byte_t) return boolean;
  function is_second_cycle_op(op : byte_t) return boolean;
  function is_standalone_op(op : byte_t) return boolean;
  function is_valid_op_pair(op1 : byte_t; op2 : byte_t) return boolean;
  function is_read_command(cmd : onfi_command_t) return boolean;

  type fsm_header_in_t is record
    id       : std_logic_vector(15 downto 0);
    cmd1     : std_logic_vector(7 downto 0);
    cmd2     : std_logic_vector(7 downto 0);
    cmd2_en  : std_logic;
    col_cnt  : std_logic_vector(3 downto 0);
    row_cnt  : std_logic_vector(3 downto 0);
    data_len : std_logic_vector(15 downto 0);
    addr     : std_logic_vector(63 downto 0);
  end record;

  type fsm_header_out_t is record
    id       : std_logic_vector(15 downto 0);
    status   : std_logic;
    byte_cnt : std_logic_vector(15 downto 0);
  end record;

  subtype header_in_vector_t is std_logic_vector(127 downto 0);
  subtype header_out_vector_t is std_logic_vector(63 downto 0);
  function fsm_header_to_vector(h : fsm_header_in_t) return header_in_vector_t;
  function fsm_header_to_vector(h : fsm_header_out_t) return header_out_vector_t;
  function fsm_header_to_command(h : fsm_header_in_t) return onfi_command_t;
  function vector_to_fsm_header_in(v : header_in_vector_t) return fsm_header_in_t;
  function vector_to_fsm_header_out(v : header_out_vector_t) return fsm_header_out_t;

  type onfi_param_page_t is record
    revision_info       : byte_array_t(0 to 31);
    manufacturer_info   : byte_array_t(32 to 79);
    memory_organization : byte_array_t(80 to 127);
    electrical_params   : byte_array_t(128 to 163);
    vendor_specific     : byte_array_t(164 to 253);
    integrity_crc       : byte_array_t(254 to 255);
  end record;

  -- Get i'th byte of pg.
  function get_param_page_byte(
    i : natural;
    pg : onfi_param_page_t
  ) return byte_t;

  subtype command_internal_id_t is byte_t;
  function command_to_internal_id(cmd : onfi_command_t) return command_internal_id_t;
  function internal_id_to_command(id : command_internal_id_t) return onfi_command_t;

  type nand_opcodes_t is record
    cmd1    : byte_t;
    cmd2    : byte_t;
    cmd2_en : std_logic;
  end record nand_opcodes_t;

  function command_to_opcodes(cmd : onfi_command_t) return nand_opcodes_t;

  -- Project Avalon-ST interface configuration.
  constant AVLST_SYMBOLS_PER_BEAT_C : positive := 8;
  constant AVLST_LENGTH_WIDTH_C     : positive := 10;

  -- byte_t'length here corresponds to dataBitsPerSymbol in the Avalon-ST specification.
  subtype avlst_word_t is std_logic_vector(
    AVLST_SYMBOLS_PER_BEAT_C * byte_t'length - 1 downto 0
  );

  -- Applies a bit mask to the selected byte lane of the word.
  function avlst_apply_mask_to_lane(
    word : avlst_word_t;
    lane : natural range 0 to AVLST_SYMBOLS_PER_BEAT_C - 1;
    mask : byte_t
  ) return avlst_word_t;

  -- Avalon-ST host headers.
  subtype avlst_length_t is std_logic_vector(AVLST_LENGTH_WIDTH_C - 1 downto 0);
  type avlst_header_words_t is array (0 to 1) of avlst_word_t;

  -- Request WORD0: OPCODE[7:0], ID[23:8], LENGTH[33:24], RSV[63:34] = 0.
  -- Request WORD1: ADDRESS[47:0], FIRST_MASK[55:48], LAST_MASK[63:56].
  --
  -- FIRST_MASK and LAST_MASK mask bits of the first/last payload byte.
  type avlst_request_header_t is record
    opcode     : command_internal_id_t;
    request_id : std_logic_vector(15 downto 0);
    length     : avlst_length_t;
    address    : std_logic_vector(47 downto 0);
    first_mask : byte_t;
    last_mask  : byte_t;
  end record;

  -- Response WORD0: OPCODE[7:0], ID[23:8], LENGTH[33:24], ERROR_CODE[41:34], RSV[63:42].
  -- Response WORD1 (normal/FSM): RESULT[7:0], NAND_SR[15:8], FIRST_MASK[23:16], LAST_MASK[31:24], RSV[63:32].
  --
  -- For Slave errors, WORD1 is passed through unchanged.
  -- Decoded WORD1 fields are not meaningful in this case;
  -- the caller must inspect the original words(1) if needed.
  type avlst_response_header_t is record
    opcode     : command_internal_id_t;
    request_id : std_logic_vector(15 downto 0);
    length     : avlst_length_t;
    error_code : byte_t;
    result     : byte_t;
    nand_sr    : byte_t;
    first_mask : byte_t;
    last_mask  : byte_t;
  end record;

  function avlst_encode_request_header(
    h : avlst_request_header_t
  ) return avlst_header_words_t;

  function avlst_decode_response_header(
    w : avlst_header_words_t
  ) return avlst_response_header_t;

  -- RESULT in WORD1 of FSM responses.
  constant FSM_RESULT_SUCCESS_C : byte_t := x"00";
  constant FSM_RESULT_ERROR_C   : byte_t := x"03";

  -- ERROR_CODE in WORD0 of FSM responses.
  constant FSM_ERR_PHY_TIMEOUT_C     : byte_t := x"82";
  constant FSM_ERR_NAND_FAIL_C       : byte_t := x"83";
  constant FSM_ERR_PHY_CONTRACT_C    : byte_t := x"84";
  constant FSM_ERR_NAND_NOT_RDY_C    : byte_t := x"85";
  constant FSM_ERR_NEED_RESET_C      : byte_t := x"86";
  constant FSM_ERR_NEED_RESTART_C    : byte_t := x"87";
  constant FSM_ERR_NO_OPEN_PAGE_C    : byte_t := x"88";
  constant FSM_ERR_REQUEST_RSV_C     : byte_t := x"89";
  constant FSM_ERR_REQUEST_ADDR_C    : byte_t := x"8A";
  constant FSM_ERR_REQUEST_LEN_C     : byte_t := x"8B";
  constant FSM_ERR_REQUEST_DATA_C    : byte_t := x"8C";
  constant FSM_ERR_REQUEST_DDR_C     : byte_t := x"8D";
  -- Kept for the protocol; Slave validates opcodes before forwarding requests.
  constant FSM_ERR_REQUEST_OPCODE_C  : byte_t := x"8E";
  constant FSM_ERR_HDR_OUT_TIMEOUT_C : byte_t := x"8F";
  constant FSM_ERR_NO_OPEN_PROGRAM_C : byte_t := x"90";

  -- ceil(log2(n))
  function clog2(n : natural) return natural;

end package Onfi_Pkg;

package body Onfi_Pkg is

  function get_param_page_byte(
    i : natural;
    pg : onfi_param_page_t
  ) return byte_t is
    variable offset_v : natural;
  begin
    offset_v := i mod 256;

    if offset_v <= pg.revision_info'high then
      return pg.revision_info(offset_v);
    elsif offset_v <= pg.manufacturer_info'high then
      return pg.manufacturer_info(offset_v);
    elsif offset_v <= pg.memory_organization'high then
      return pg.memory_organization(offset_v);
    elsif offset_v <= pg.electrical_params'high then
      return pg.electrical_params(offset_v);
    elsif offset_v <= pg.vendor_specific'high then
      return pg.vendor_specific(offset_v);
    else
      return pg.integrity_crc(offset_v);
    end if;
  end function;

  function clog2(n : natural) return natural is
  begin
    return natural(ceil(log2(real(n))));
  end function clog2;

  -- Decode a single-cycle opcode.
  function op_to_command(op : byte_t) return onfi_command_t is
  begin
    case op is
      when x"00"  => return ONFI_READ;
      when x"05"  => return ONFI_CHANGE_READ_COLUMN;
      when x"11"  => return ONFI_INTERLEAVED_2;
      when x"31"  => return ONFI_READ_CACHE_SEQUENTIAL;
      when x"3F"  => return ONFI_READ_CACHE_END;
      when x"60"  => return ONFI_BLOCK_ERASE;
      when x"70"  => return ONFI_READ_STATUS;
      when x"78"  => return ONFI_READ_STATUS_ENHANCED;
      when x"80"  => return ONFI_PAGE_PROGRAM;
      when x"85"  => return ONFI_CHANGE_WRITE_COLUMN;
      when x"90"  => return ONFI_READ_ID;
      when x"D1"  => return ONFI_INTERLEAVED_1;
      when x"EC"  => return ONFI_READ_PARAMETER_PAGE;
      when x"ED"  => return ONFI_READ_UNIQUE_ID;
      when x"EE"  => return ONFI_GET_FEATURES;
      when x"EF"  => return ONFI_SET_FEATURES;
      when x"FC"  => return ONFI_RESET_SYNC;
      when x"FF"  => return ONFI_RESET;
      when others => return ONFI_ERROR;
    end case;
  end function;

  -- Decode a two-cycle opcode.
  function op_pair_to_command(first_op : byte_t; second_op : byte_t) return onfi_command_t is
  begin
    case first_op is
      when x"00" =>
        case second_op is
          when x"30"  => return ONFI_READ;
          when x"35"  => return ONFI_READ_COPYBACK;
          when x"31"  => return ONFI_READ_CACHE_RANDOM;
          when others => return ONFI_ERROR;
        end case;

      when x"05" =>
        case second_op is
          when x"E0" => return ONFI_CHANGE_READ_COLUMN;
          when others => return ONFI_ERROR;
        end case;

      when x"60" =>
        case second_op is
          when x"D0" => return ONFI_BLOCK_ERASE;
          when others => return ONFI_ERROR;
        end case;

      when x"80" =>
        case second_op is
          when x"10"  => return ONFI_PAGE_PROGRAM;
          when x"15"  => return ONFI_PAGE_CACHE_PROGRAM;
          when x"11"  => return ONFI_INTERLEAVED_2;
          when others => return ONFI_ERROR;
        end case;

      when x"85" =>
        case second_op is
          when x"10"  => return ONFI_COPYBACK_PROGRAM;
          when x"11"  => return ONFI_INTERLEAVED_3;
          when others => return ONFI_ERROR;
        end case;

      when others =>
        return ONFI_ERROR;
    end case;
  end function;


  function is_first_cycle_op(op : byte_t) return boolean is
  begin
    case op is
      when x"00" | x"05" | x"60" | x"80" | x"85" => return true;
      when others                                => return false;
    end case;
  end function;

  function is_second_cycle_op(op : byte_t) return boolean is
  begin
    case op is
      when x"90" | x"EC" | x"ED" | x"EE" | x"EF" => return true;
      when others                                => return false;
    end case;
  end function;

  function is_standalone_op(op : byte_t) return boolean is
  begin
    case op is
      when x"11" | x"31" | x"3F" | x"70" | x"78" | x"D1" | x"FC" | x"FF" => return true;
      when others                                                        => return false;
    end case;
  end function;

  function is_valid_op_pair(op1 : byte_t; op2 : byte_t) return boolean is
  begin
    case op1 is
      when x"00"  => return (op2 = x"30" or op2 = x"35" or op2 = x"31");
      when x"05"  => return (op2 = x"E0");
      when x"60"  => return (op2 = x"D0");
      when x"80"  => return (op2 = x"10" or op2 = x"15" or op2 = x"11");
      when x"85"  => return (op2 = x"10" or op2 = x"11");
      when others => return false;
    end case;
  end function;

  function is_read_command(cmd : onfi_command_t) return boolean is
  begin
    case cmd is
      when ONFI_READ | ONFI_READ_COPYBACK | ONFI_CHANGE_READ_COLUMN |
           ONFI_READ_CACHE_RANDOM | ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_STATUS |
           ONFI_READ_STATUS_ENHANCED | ONFI_READ_ID | ONFI_READ_PARAMETER_PAGE |
           ONFI_READ_UNIQUE_ID | ONFI_GET_FEATURES => return true;
      when others => return false;
    end case;
  end function;

  function fsm_header_to_vector(h : fsm_header_in_t) return header_in_vector_t is
    variable vector_v : header_in_vector_t := (others => '0');
  begin
    vector_v(15 downto 0)   := h.id;
    vector_v(23 downto 16)  := h.cmd1;
    vector_v(31 downto 24)  := h.cmd2;
    vector_v(32)            := h.cmd2_en;
    vector_v(36 downto 33)  := h.col_cnt;
    vector_v(40 downto 37)  := h.row_cnt;
    vector_v(56 downto 41)  := h.data_len;
    vector_v(120 downto 57) := h.addr;
    return vector_v;
  end function;

  function fsm_header_to_vector(h : fsm_header_out_t) return header_out_vector_t is
    variable vector_v : header_out_vector_t := (others => '0');
  begin
    vector_v(15 downto 0)  := h.id;
    vector_v(16)           := h.status;
    vector_v(32 downto 17) := h.byte_cnt;
    return vector_v;
  end function;

  function vector_to_fsm_header_in(v : header_in_vector_t) return fsm_header_in_t is
    variable header_v : fsm_header_in_t;
  begin
    header_v.id       := v(15 downto 0);
    header_v.cmd1     := v(23 downto 16);
    header_v.cmd2     := v(31 downto 24);
    header_v.cmd2_en  := v(32);
    header_v.col_cnt  := v(36 downto 33);
    header_v.row_cnt  := v(40 downto 37);
    header_v.data_len := v(56 downto 41);
    header_v.addr     := v(120 downto 57);
    return header_v;
  end function;

  function vector_to_fsm_header_out(v : header_out_vector_t) return fsm_header_out_t is
    variable header_v : fsm_header_out_t;
  begin
    header_v.id       := v(15 downto 0);
    header_v.status   := v(16);
    header_v.byte_cnt := v(32 downto 17);
    return header_v;
  end function;

  function fsm_header_to_command(h : fsm_header_in_t) return onfi_command_t is
  begin
    if (h.cmd2_en = '1') then
      return op_pair_to_command(h.cmd1, h.cmd2);
    else
      return op_to_command(h.cmd1);
    end if;
  end function;

  function command_to_internal_id(cmd : onfi_command_t) return command_internal_id_t is
  begin
    case cmd is
      when ONFI_READ                => return x"00";
      when ONFI_CHANGE_READ_COLUMN  => return x"05";
      when ONFI_BLOCK_ERASE         => return x"60";
      when ONFI_READ_STATUS         => return x"70";
      when ONFI_PAGE_PROGRAM        => return x"80";
      when ONFI_CHANGE_WRITE_COLUMN => return x"85";
      when ONFI_READ_ID             => return x"90";
      when ONFI_READ_PARAMETER_PAGE => return x"EC";
      when ONFI_GET_FEATURES        => return x"EE";
      when ONFI_SET_FEATURES        => return x"EF";
      when ONFI_RESET               => return x"FF";

      when others =>
        -- synthesis translate_off
        assert false
          report "Unsupported controller command: " & onfi_command_t'image(cmd)
          severity error;
        -- synthesis translate_on
        return x"01";
    end case;
  end function command_to_internal_id;

  function internal_id_to_command(id : command_internal_id_t) return onfi_command_t is
  begin
    case id is
      when x"00" => return ONFI_READ;
      when x"05" => return ONFI_CHANGE_READ_COLUMN;
      when x"60" => return ONFI_BLOCK_ERASE;
      when x"70" => return ONFI_READ_STATUS;
      when x"80" => return ONFI_PAGE_PROGRAM;
      when x"85" => return ONFI_CHANGE_WRITE_COLUMN;
      when x"90" => return ONFI_READ_ID;
      when x"EC" => return ONFI_READ_PARAMETER_PAGE;
      when x"EE" => return ONFI_GET_FEATURES;
      when x"EF" => return ONFI_SET_FEATURES;
      when x"FF" => return ONFI_RESET;

      when others =>
        -- synthesis translate_off
        assert false
          report "Unknown internal id: " & to_hstring(id)
          severity note;
        -- synthesis translate_on
        return ONFI_ERROR;
    end case;
  end function internal_id_to_command;

  function command_to_opcodes(cmd : onfi_command_t) return nand_opcodes_t is
  begin
    case cmd is
      when ONFI_READ                   => return (x"00", x"30", '1');
      when ONFI_READ_COPYBACK          => return (x"00", x"35", '1');
      when ONFI_CHANGE_READ_COLUMN     => return (x"05", x"E0", '1');
      when ONFI_READ_CACHE_RANDOM      => return (x"00", x"31", '1');
      when ONFI_READ_CACHE_SEQUENTIAL  => return (x"31", x"00", '0');
      when ONFI_READ_CACHE_END         => return (x"3F", x"00", '0');
      when ONFI_BLOCK_ERASE            => return (x"60", x"D0", '1');
      when ONFI_INTERLEAVED_1          => return (x"D1", x"00", '0');
      when ONFI_READ_STATUS            => return (x"70", x"00", '0');
      when ONFI_READ_STATUS_ENHANCED   => return (x"78", x"00", '0');
      when ONFI_PAGE_PROGRAM           => return (x"80", x"10", '1');
      when ONFI_INTERLEAVED_2          => return (x"80", x"11", '1');
      when ONFI_PAGE_CACHE_PROGRAM     => return (x"80", x"15", '1');
      when ONFI_COPYBACK_PROGRAM       => return (x"85", x"10", '1');
      when ONFI_INTERLEAVED_3          => return (x"85", x"11", '1');
      when ONFI_CHANGE_WRITE_COLUMN    => return (x"85", x"00", '0');
      when ONFI_READ_ID                => return (x"90", x"00", '0');
      when ONFI_READ_PARAMETER_PAGE    => return (x"EC", x"00", '0');
      when ONFI_READ_UNIQUE_ID         => return (x"ED", x"00", '0');
      when ONFI_GET_FEATURES           => return (x"EE", x"00", '0');
      when ONFI_SET_FEATURES           => return (x"EF", x"00", '0');
      when ONFI_RESET_SYNC             => return (x"FC", x"00", '0');
      when ONFI_RESET                  => return (x"FF", x"00", '0');

      when others =>
        -- synthesis translate_off
        assert false
          report "Unsupported controller command: " & onfi_command_t'image(cmd)
          severity error;
        -- synthesis translate_on
        return (x"01", x"00", '0');
    end case;
  end function command_to_opcodes;

  function avlst_apply_mask_to_lane(
    word : avlst_word_t;
    lane : natural range 0 to AVLST_SYMBOLS_PER_BEAT_C - 1;
    mask : byte_t
  ) return avlst_word_t is
    variable result_v : avlst_word_t := word;
    constant OFFSET_C : natural := lane * byte_t'length;
  begin
    result_v(OFFSET_C + byte_t'length - 1 downto OFFSET_C) :=
      word(OFFSET_C + byte_t'length - 1 downto OFFSET_C) and mask;

    return result_v;
  end function avlst_apply_mask_to_lane;

  function avlst_encode_request_header(
    h : avlst_request_header_t
  ) return avlst_header_words_t is
    variable words_v : avlst_header_words_t := (others => (others => '0'));
  begin
    words_v(0)(7 downto 0)   := h.opcode;
    words_v(0)(23 downto 8)  := h.request_id;
    words_v(0)(33 downto 24) := h.length;

    words_v(1)(47 downto 0)  := h.address;
    words_v(1)(55 downto 48) := h.first_mask;
    words_v(1)(63 downto 56) := h.last_mask;

    return words_v;
  end function avlst_encode_request_header;

  function avlst_decode_response_header(
    w : avlst_header_words_t
  ) return avlst_response_header_t is
  begin
    return (
      opcode     => w(0)(7 downto 0),
      request_id => w(0)(23 downto 8),
      length     => w(0)(33 downto 24),
      error_code => w(0)(41 downto 34),
      result     => w(1)(7 downto 0),
      nand_sr    => w(1)(15 downto 8),
      first_mask => w(1)(23 downto 16),
      last_mask  => w(1)(31 downto 24)
    );
  end function avlst_decode_response_header;


end package body Onfi_Pkg;
