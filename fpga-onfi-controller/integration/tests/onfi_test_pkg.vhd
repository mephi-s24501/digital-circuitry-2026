library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;

package onfi_tests_pkg is

  type avlst_bus_t is record
    data  : avlst_word_t;
    valid : std_logic;
    ready : std_logic;
    sop   : std_logic;
    eop   : std_logic;
  end record avlst_bus_t;

end package onfi_tests_pkg;
