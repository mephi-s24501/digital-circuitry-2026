library ieee;
use ieee.std_logic_1164.all;

entity OnfiClkgen is
  port (
    clk_50m_i     : in  std_logic;
    areset_i      : in  std_logic;
    clk_logic_o   : out std_logic;
    locked_o      : out std_logic
  );
end entity;

architecture rtl of OnfiClkgen is

begin

  -- Test-only PLL fixture. Production PLL (and its constraints) is
  -- instantiated by the top-level integration/build flow.
  -- PLL формирует только 100 МГц; 10 МГц и сдвиг фазы формируются
  -- внутри PHY из 100 МГц (OnfiPhaseGen).
  pll_inst : entity work.ALTPLL_IP
    port map (
      areset  => areset_i,
      inclk0  => clk_50m_i,
      c0      => clk_logic_o,
      locked  => locked_o
    );

end architecture;
