library ieee;
use ieee.std_logic_1164.all;

-- Только соединение RbWait и RbWaitTester.
entity TbRbWait is
end entity;

architecture sim of TbRbWait is

  constant C_TIMEOUT_CYCLES_C : positive := 60;

  signal clk_s     : std_logic := '0';
  signal rst_n_s   : std_logic := '0';
  signal rb_n_s    : std_logic;
  signal arm_s     : std_logic;
  signal start_s   : std_logic;
  signal busy_s    : std_logic;
  signal ready_s   : std_logic;
  signal timeout_s : std_logic;

begin

  clk_s <= not clk_s after 5 ns;

  reset_process : process
  begin
    rst_n_s <= '0';
    wait for 100 ns;
    rst_n_s <= '1';
    wait;
  end process reset_process;

  rb_wait_inst : entity work.RbWait
    generic map (
      TIMEOUT_CYCLES_G => C_TIMEOUT_CYCLES_C
    )
    port map (
      clk_i     => clk_s,
      rst_ni    => rst_n_s,
      arm_i     => arm_s,
      start_i   => start_s,
      rb_n_i    => rb_n_s,
      busy_o    => busy_s,
      ready_o   => ready_s,
      timeout_o => timeout_s
    );

  tester_inst : entity work.RbWaitTester
    generic map (
      TIMEOUT_CYCLES_G => C_TIMEOUT_CYCLES_C
    )
    port map (
      clk_i     => clk_s,
      rst_ni    => rst_n_s,
      rb_n_o    => rb_n_s,
      arm_o     => arm_s,
      start_o   => start_s,
      busy_i    => busy_s,
      ready_i   => ready_s,
      timeout_i => timeout_s
    );

end architecture;
