library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;

entity clock_manager is
  port (
    clk_ref_i  : in std_logic; -- 50 MHz
    rst_ext_ni : in std_logic;

    clk_avalon_o    : out std_logic; -- 50 MHz
    clk_fsm_o       : out std_logic; -- 125 MHz
    clk_phy_o       : out std_logic; -- 100 MHz
    clk_phy_phase_o : out std_logic; -- 100 MHz, +90° phase

    rst_core_no : out std_logic
  );
end entity clock_manager;

architecture rtl of clock_manager is
  -- Additional reset hold after PLL lock (in reference clock cycles).
  constant RESET_DELAY_CYCLES_C : positive := 10;

  -- PLL status.
  signal pll_locked_s    : std_logic;
  signal lock_sync_r     : std_logic_vector(1 downto 0) := (others => '0');
  signal rst_delay_count : std_logic_vector(clog2(RESET_DELAY_CYCLES_C + 1) - 1 downto 0) := (others => '0');

begin
  -- PLL.
  u_pll : entity work.pll_core
    port map (
      inclk0 => clk_ref_i,
      areset => not rst_ext_ni,
      c0     => clk_avalon_o,
      c1     => clk_fsm_o,
      c2     => clk_phy_o,
      c3     => clk_phy_phase_o,
      locked => pll_locked_s
    );

  -- Release reset after PLL lock sync and RESET_DELAY_CYCLES_C.
  reset_release : process (clk_ref_i, rst_ext_ni, pll_locked_s) is
  begin
    if rst_ext_ni /= '1' or pll_locked_s /= '1' then
      lock_sync_r     <= (others => '0');
      rst_delay_count <= (others => '0');
      rst_core_no     <= '0';

    elsif rising_edge(clk_ref_i) then
      lock_sync_r(0) <= '1';
      lock_sync_r(1) <= lock_sync_r(0);

      if lock_sync_r(1) = '1' and rst_core_no /= '1' then
        if rst_delay_count = 0 then
          rst_delay_count <= conv_std_logic_vector(RESET_DELAY_CYCLES_C, rst_delay_count'length);
        elsif rst_delay_count = 1 then
          rst_core_no <= '1';
        else
          rst_delay_count <= rst_delay_count - 1;
        end if;
      end if;

    end if;
  end process reset_release;
end architecture rtl;
