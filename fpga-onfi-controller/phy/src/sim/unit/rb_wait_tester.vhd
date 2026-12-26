library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use std.env.all;

use work.onfi_timings.all;

-- Сценарий проверки RbWait: busy->ready, таймаут, восстановление после
-- таймаута и таймаут при отсутствии busy.
entity RbWaitTester is
  generic (
    TIMEOUT_CYCLES_G : positive := 60
  );
  port (
    clk_i     : in  std_logic;
    rst_ni    : in  std_logic;
    rb_n_o    : out std_logic;
    arm_o     : out std_logic;
    start_o   : out std_logic;
    busy_i    : in  std_logic;
    ready_i   : in  std_logic;
    timeout_i : in  std_logic
  );
end entity;

architecture sim of RbWaitTester is

  signal rb_n_s  : std_logic := '1';
  signal arm_s   : std_logic := '0';
  signal start_s : std_logic := '0';

begin

  rb_n_o    <= rb_n_s;
  arm_o     <= arm_s;
  start_o   <= start_s;

  test_process : process

    procedure wait_clk is
    begin
      wait until rising_edge(clk_i);
      wait for 200 ps;
    end procedure;

    procedure wait_clks(count : natural) is
    begin
      for i in 1 to count loop
        wait_clk;
      end loop;
    end procedure;

    procedure pulse_arm is
    begin
      arm_s <= '1';
      wait_clk;
      arm_s <= '0';
    end procedure;

    procedure pulse_start is
    begin
      start_s <= '1';
      wait_clk;
      start_s <= '0';
    end procedure;

  begin
    rb_n_s  <= '1';
    arm_s   <= '0';
    start_s <= '0';

    wait until rst_ni = '1';
    wait_clks(3);

    -- 1. R/B# уходит в busy и возвращается в ready.
    rb_n_s <= '0';
    wait_clks(2);
    pulse_arm;
    wait_clks(2);
    pulse_start;
    wait_clks(3);
    assert busy_i = '1'
      report "RbWait: busy_o must be high while R/B# is low"
      severity failure;
    assert ready_i = '0' and timeout_i = '0'
      report "RbWait: unexpected ready/timeout while R/B# is low"
      severity failure;

    rb_n_s <= '1';
    for i in 0 to 15 loop
      wait_clk;
      if ready_i = '1' then
        assert timeout_i = '0'
          report "RbWait: timeout asserted together with ready"
          severity failure;
        exit;
      end if;
      assert timeout_i = '0'
        report "RbWait: unexpected timeout during normal busy->ready"
        severity failure;
    end loop;
    assert ready_i = '1'
      report "RbWait: ready_o was not asserted after R/B# became high"
      severity failure;
    wait_clk;
    assert ready_i = '0' and timeout_i = '0' and busy_i = '0'
      report "RbWait: ready_o must be a single-cycle pulse and busy_o must clear"
      severity failure;

    -- 2. R/B# завис в busy — должен сработать таймаут.
    rb_n_s <= '0';
    wait_clks(2);
    pulse_arm;
    wait_clks(2);
    pulse_start;
    wait_clks(3);
    assert busy_i = '1'
      report "RbWait: busy_o must be high while waiting in busy"
      severity failure;

    for i in 0 to TIMEOUT_CYCLES_G + 10 loop
      wait_clk;
      if timeout_i = '1' then
        assert ready_i = '0'
          report "RbWait: ready asserted together with timeout"
          severity failure;
        exit;
      end if;
      assert ready_i = '0'
        report "RbWait: unexpected ready while R/B# is stuck low"
        severity failure;
    end loop;
    assert timeout_i = '1'
      report "RbWait: timeout_o was not asserted for stuck busy"
      severity failure;
    wait_clk;
    assert timeout_i = '0' and ready_i = '0' and busy_i = '0'
      report "RbWait: timeout_o must be a single-cycle pulse and busy_o must clear"
      severity failure;

    rb_n_s <= '1';
    wait_clks(4);

    -- 3. Восстановление после таймаута: следующий цикл снова доходит до ready.
    pulse_arm;
    wait_clks(1);
    rb_n_s <= '0';
    wait_clks(2);
    pulse_start;
    wait_clks(3);
    assert busy_i = '1'
      report "RbWait: busy_o must be high after timeout recovery start"
      severity failure;
    rb_n_s <= '1';

    for i in 0 to 15 loop
      wait_clk;
      if ready_i = '1' then
        assert timeout_i = '0'
          report "RbWait: timeout asserted together with ready after recovery"
          severity failure;
        exit;
      end if;
      assert timeout_i = '0'
        report "RbWait: unexpected timeout after recovery"
        severity failure;
    end loop;
    assert ready_i = '1'
      report "RbWait: no ready_o after recovery from timeout"
      severity failure;
    wait_clk;
    assert ready_i = '0' and timeout_i = '0' and busy_i = '0'
      report "RbWait: busy_o must clear after recovery ready pulse"
      severity failure;

    -- 4. R/B# не уходит в busy — стартовый таймаут.
    rb_n_s <= '1';
    wait_clks(3);
    pulse_arm;
    wait_clks(1);
    pulse_start;

    for i in 0 to RB_BUSY_START_CYCLES_C + 15 loop
      wait_clk;
      if timeout_i = '1' then
        assert ready_i = '0'
          report "RbWait: ready asserted together with start timeout"
          severity failure;
        exit;
      end if;
      assert ready_i = '0'
        report "RbWait: unexpected ready when R/B# never went busy"
        severity failure;
    end loop;
    assert timeout_i = '1'
      report "RbWait: start timeout_o was not asserted when R/B# did not go busy"
      severity failure;
    wait_clk;
    assert timeout_i = '0' and ready_i = '0' and busy_i = '0'
      report "RbWait: busy_o must clear after start timeout"
      severity failure;

    report "RB WAIT TEST PASSED" severity note;
    finish;
    wait;
  end process test_process;

end architecture;
