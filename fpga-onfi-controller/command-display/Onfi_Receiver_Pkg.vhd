library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;

package Onfi_Receiver_Pkg is

  type onfi_resp_kind_t is (
    ONFI_RESP_NONE,   -- no read response (program, erase, reset, ...)
    ONFI_RESP_ZERO,   -- fixed zero data (array reads, ID, unique ID, features)
    ONFI_RESP_PARAM,  -- ONFI parameter page bytes
    ONFI_RESP_STATUS  -- ready status byte
  );

  function onfi_response_byte(
    kind  : onfi_resp_kind_t;
    index : natural
  ) return byte_t;
  function onfi_response_byte(
    kind  : onfi_resp_kind_t;
    index : std_logic_vector
  ) return byte_t;

  function response_kind_for(cmd : onfi_command_t) return onfi_resp_kind_t;
  function response_len_for(cmd : onfi_command_t) return natural;

end package Onfi_Receiver_Pkg;

package body Onfi_Receiver_Pkg is

  constant ONFI_PARAM_PAGE_C : onfi_param_page_t := (
    revision_info => (
      -- "ONFI"
      0 => x"4F",  1 => x"4E",  2 => x"46",  3 => x"49",

      -- ONFI 2.0 revision
      4 => x"04",  5 => x"00",

      -- source-synchronous supported
      6 => x"20", 7 => x"00",

      -- optional commands (Get Features & Set Features)
      8 => x"04", 9 => x"00",

      -- Reserved (0)
      10 to 31 => x"00"
    ),

    manufacturer_info => (
      -- Manufacturer Name: "Vadim Inc.  "
      32 => x"56", 33 => x"61", 34 => x"64", 35 => x"69",
      36 => x"6D", 37 => x"20", 38 => x"49", 39 => x"6E",
      40 => x"63", 41 => x"2E", 42 => x"20", 43 => x"20",

      -- Device Model: "ONFI Command Display"
      44 => x"4F", 45 => x"4E", 46 => x"46", 47 => x"49",
      48 => x"20", 49 => x"43", 50 => x"6F", 51 => x"6D",
      52 => x"6D", 53 => x"61", 54 => x"6E", 55 => x"64",
      56 => x"20", 57 => x"44", 58 => x"69", 59 => x"73",
      60 => x"70", 61 => x"6C", 62 => x"61", 63 => x"79",

      -- JEDEC ID/date placeholder
      64 to 66 => x"00",

      -- Reserved (0)
      67 to 79 => x"00"
    ),

    memory_organization => (
       80 => x"00", 81 => x"08", 82 => x"00", 83 => x"00", -- 2048 bytes/page
       84 => x"40", 85 => x"00", -- 64 spare bytes/page
       86 => x"00", 87 => x"08", 88 => x"00", 89 => x"00", -- partial data
       90 => x"40", 91 => x"00", -- partial spare
       92 => x"40", 93 => x"00", 94 => x"00", 95 => x"00", -- 64 pages/block
       96 => x"00", 97 => x"04", 98 => x"00", 99 => x"00", -- 1024 blocks/LUN
      100 => x"01", -- one LUN
      101 => x"22", -- 2 column + 3 row address cycles
      102 => x"01", -- one bit/cell
      103 => x"28", 104 => x"00", -- maximum bad blocks
      105 => x"1E", 106 => x"02", -- endurance: 30 x 10^2
      107 => x"01", -- guaranteed valid blocks at beginning
      108 => x"B8", 109 => x"0B", -- endurance for guaranteed blocks: 3000
      110 => x"04", -- programs/page
      111 => x"00", -- partial-page programming attributes
      112 => x"04", -- ECC bits required
      113 => x"00", 114 => x"00", -- interleaved operation

      -- Reserved (0)
      115 to 127 => x"00"
    ),

    electrical_params => (
      128 => x"0A", -- maximum I/O pin capacitance (illustrative)
      129 => x"00", 130 => x"00", -- asynchronous timing mode 0
      131 => x"00", 132 => x"00", -- cache timing modes
      133 => x"BC", 134 => x"02", -- tPROG = 700 us
      135 => x"88", 136 => x"13", -- tBERS = 5000 us
      137 => x"C8", 138 => x"00", -- tR = 200 us
      139 => x"F4", 140 => x"01", -- tCCS = 500 ns
      141 => x"00", 142 => x"00", -- source synchronous timing mode 0
      143 => x"00", -- source synchronous features
      144 => x"00", 145 => x"00", 146 => x"00",
      147 => x"00", 148 => x"00", 149 => x"00", -- typical capacitances
      150 => x"0A", -- maximum input pin capacitance
      151 => x"07", -- source-sync driver strengths supported

      -- Reserved (0)
      152 to 163 => x"00"
    ),

    vendor_specific => (others => x"00"),

    -- polynomial 8005h
    -- init 4F4Eh
    -- 8 bits @ a time
    -- no XOR applied
    integrity_crc => (254 => x"00", 255 => x"00") -- TODO! calculate

  );

  function onfi_response_byte(
    kind  : onfi_resp_kind_t;
    index : natural
  ) return byte_t is
  begin
    case kind is
      when ONFI_RESP_STATUS => return "11100000";
      when ONFI_RESP_PARAM  => return get_param_page_byte(index, ONFI_PARAM_PAGE_C);
      when others           => return x"00";
    end case;
  end function;

  function onfi_response_byte(
    kind  : onfi_resp_kind_t;
    index : std_logic_vector
  ) return byte_t is
  begin
    case kind is
      when ONFI_RESP_STATUS => return "11100000";
      when ONFI_RESP_PARAM  => return get_param_page_byte(conv_integer(index), ONFI_PARAM_PAGE_C);
      when others           => return x"00";
    end case;
  end function;

  function response_kind_for(cmd : onfi_command_t) return onfi_resp_kind_t is
  begin
    case cmd is
      when ONFI_READ_STATUS | ONFI_READ_STATUS_ENHANCED =>
        return ONFI_RESP_STATUS;
      when ONFI_READ_PARAMETER_PAGE =>
        return ONFI_RESP_PARAM;
      when ONFI_READ | ONFI_READ_COPYBACK | ONFI_CHANGE_READ_COLUMN |
           ONFI_READ_CACHE_RANDOM | ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_ID |
           ONFI_READ_UNIQUE_ID | ONFI_GET_FEATURES =>
        return ONFI_RESP_ZERO;
      when others =>
        return ONFI_RESP_NONE;
    end case;
  end function;

  function response_len_for(cmd : onfi_command_t) return natural is
  begin
    case cmd is
      when ONFI_READ_STATUS | ONFI_READ_STATUS_ENHANCED => return 1;
      when ONFI_READ_ID                               => return 5;
      when ONFI_READ_PARAMETER_PAGE                  => return 768;
      when ONFI_GET_FEATURES                         => return 4;
      when others                                    => return 0;
    end case;
  end function;


end package body Onfi_Receiver_Pkg;
