library ieee;
use ieee.std_logic_1164.all;

entity onfi_clkgen is
  port (
    clk_50m_i     : in  std_logic;
    areset_i      : in  std_logic;
    clk_logic_o   : out std_logic;
    clk_onfi_o    : out std_logic;
    clk_onfi_90_o : out std_logic;
    locked_o      : out std_logic
  );
end entity;

architecture rtl of onfi_clkgen is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
