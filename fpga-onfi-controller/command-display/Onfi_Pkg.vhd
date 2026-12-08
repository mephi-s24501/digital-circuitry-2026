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

end package Onfi_Pkg;

package body Onfi_Pkg is

  function get_param_page_byte(
    i : natural;
    pg : onfi_param_page_t
  ) return byte_t is
      variable offset : natural;
  begin
      if i < 768 then
          offset := i mod 256;

          if offset <= pg.revision_info'high then
              return pg.revision_info(offset);
          elsif offset <= pg.manufacturer_info'high then
              return pg.manufacturer_info(offset);
          elsif offset <= pg.memory_organization'high then
              return pg.memory_organization(offset);
          elsif offset <= pg.electrical_params'high then
              return pg.electrical_params(offset);
          elsif offset <= pg.vendor_specific'high then
              return pg.vendor_specific(offset);
          else
              return pg.integrity_crc(offset);
          end if;
      else
          return x"FF";
      end if;
  end function;

  function clog2(n : natural) return natural is
  begin
    return natural(ceil(log2(real(n))));
  end function clog2;


end package body Onfi_Pkg;
