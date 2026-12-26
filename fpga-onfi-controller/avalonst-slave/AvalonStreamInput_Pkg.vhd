library ieee;
use ieee.std_logic_1164.all;

package AvalonStreamInput_Pkg is
  constant FIFO_ADDRESS_WIDTH_C : integer := 9;

  constant READ_OPCODE_C : std_logic_vector(7 downto 0) := x"00";
  constant CHANGE_READ_COLUMN_OPCODE_C : std_logic_vector(7 downto 0) := x"05";
  constant ERASE_BLOCK_OPCODE_C : std_logic_vector(7 downto 0) := x"60";
  constant READ_STATUS_OPCODE_C : std_logic_vector(7 downto 0) := x"70";
  constant PAGE_PROGRAM_OPCODE_C : std_logic_vector(7 downto 0) := x"80";
  constant CHANGE_WRITE_COLUMN_OPCODE_C : std_logic_vector(7 downto 0) := x"85";
  constant READ_ID_OPCODE_C : std_logic_vector(7 downto 0) := x"90";
  constant READ_PARAMETER_OPCODE_C : std_logic_vector(7 downto 0) := x"EC";
  constant GET_FEATURES_OPCODE_C : std_logic_vector(7 downto 0) := x"EE";
  constant SET_FEATURES_OPCODE_C : std_logic_vector(7 downto 0) := x"EF";
  constant RESET_OPCODE_C : std_logic_vector(7 downto 0) := x"FF";

  constant NO_ERROR_C : std_logic_vector(7 downto 0) := x"00";
  constant UNKNOWN_OPCODE_C : std_logic_vector(7 downto 0) := x"02";
  constant INVALID_LENGTH_C : std_logic_vector(7 downto 0) := x"03";
  constant INVALID_MASK_C : std_logic_vector(7 downto 0) := x"05";
  constant ERROR_PADDING_C : std_logic_vector(21 downto 0) := (others => '0');

  subtype mask_byte_t is std_logic_vector(7 downto 0);

  function mask_is_valid(mask : mask_byte_t; from_msb : boolean) return boolean;
end package AvalonStreamInput_Pkg;

package body AvalonStreamInput_Pkg is
  function mask_is_valid(mask : mask_byte_t; from_msb : boolean) return boolean is
  begin
    if from_msb then
      return mask = x"80" or mask = x"C0" or
             mask = x"E0" or mask = x"F0" or
             mask = x"F8" or mask = x"FC" or
             mask = x"FE" or mask = x"FF";
    else
      return mask = x"01" or mask = x"03" or
             mask = x"07" or mask = x"0F" or
             mask = x"1F" or mask = x"3F" or
             mask = x"7F" or mask = x"FF";
    end if;
  end function mask_is_valid;
end package body AvalonStreamInput_Pkg;
