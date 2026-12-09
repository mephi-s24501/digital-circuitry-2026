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

  -- ceil(log2(n))
  function clog2(n : natural) return natural;

  -- Controller command opcodes.
  constant READ_C            : byte_t := x"01";
  constant PAGE_PROGRAM_C    : byte_t := x"02";
  constant READ_ID_C         : byte_t := x"03";
  constant BLOCK_ERASE_C     : byte_t := x"04";
  constant READ_PARAM_PAGE_C : byte_t := x"05";
  constant RESET_C           : byte_t := x"06";
  constant READ_COLUMN_C     : byte_t := x"07";
  constant WRITE_COLUMN_C    : byte_t := x"08";
  constant SET_FEATURE_C     : byte_t := x"09";
  constant GET_FEATURE_C     : byte_t := x"0A";

  -- Controller interface types.
  subtype avlst_word_t is std_logic_vector(63 downto 0);
  subtype request_id_t is std_logic_vector(15 downto 0);
  subtype nand_address_t is std_logic_vector(31 downto 0);

end package Onfi_Pkg;

package body Onfi_Pkg is

  function get_param_page_byte(
    i : natural;
    pg : onfi_param_page_t
  ) return byte_t is
    variable offset_v : natural;
  begin
    if i < 768 then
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
    else
      return x"FF";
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
          when x"35"  => return ONFI_READ_COPYBACK;
          when x"31"  => return ONFI_READ_CACHE_RANDOM;
          when others => return ONFI_READ;
        end case;

      when x"05" =>
        return ONFI_CHANGE_READ_COLUMN;

      when x"60" =>
        return ONFI_BLOCK_ERASE;

      when x"80" =>
        case second_op is
          when x"15"  => return ONFI_PAGE_CACHE_PROGRAM;
          when x"11"  => return ONFI_INTERLEAVED_2;
          when others => return ONFI_PAGE_PROGRAM;
        end case;

      when x"85" =>
        case second_op is
          when x"11"  => return ONFI_INTERLEAVED_3;
          when others => return ONFI_COPYBACK_PROGRAM;
        end case;

      when others =>
        return op_to_command(second_op);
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


end package body Onfi_Pkg;
