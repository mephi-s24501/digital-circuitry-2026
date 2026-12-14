library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- Sync пауза между циклами.
--
-- CLE = ALE = 0, W/R# = 1, DQ = 1, DQS = 1.
-- delay_ns_i пересчитывается в такты clk_logic.
-- Используется для tCAD и межцикловых пауз верхнего уровня.
entity sync_idle_cycle_fsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i    : in  std_logic;
    delay_ns_i : in  natural range 0 to 65535;
    done_o     : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of sync_idle_cycle_fsm is

  constant C_BUS_IDLE_C : onfi_bus_sync_t := (
    cle       => '0',
    ale       => '0',
    wr        => '1',
    dq_out_h  => x"FF",
    dq_out_l  => x"FF",
    dq_oe     => '0',
    dqs_out_h => '1',
    dqs_out_l => '1',
    dqs_oe    => '0'
  );

  -- +1 такт: WAIT_STATE завершается при timer = 1, поэтому фактическая
  -- пауза на такт меньше загруженного значения.
  function ns_to_cycles(ns : natural) return natural is
  begin
    return (ns + CLK_LOGIC_PERIOD_NS_C - 1) / CLK_LOGIC_PERIOD_NS_C + 1;
  end function ns_to_cycles;

  type state_type is (
    IDLE_STATE,
    WAIT_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  signal timer_r : natural range 0 to 8192;
  signal done_r  : std_logic;

  signal timer_done_cmb_s : std_logic;
  signal zero_delay_cmb_s : std_logic;

begin

  timer_done_cmb_s <= '1' when timer_r = 1 else '0';
  zero_delay_cmb_s <= '1' when delay_ns_i = 0 else '0';

  done_o <= done_r;
  bus_o  <= C_BUS_IDLE_C;

  -- Процесс 1. Конечный автомат.
  fsm_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if start_i = '1' then
            if zero_delay_cmb_s = '1' then
              state_r <= DONE_STATE;
            else
              state_r <= WAIT_STATE;
            end if;
          end if;

        when WAIT_STATE =>
          if timer_done_cmb_s = '1' then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 2. Счётчик паузы.
  timer_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      timer_r <= 0;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if start_i = '1' and zero_delay_cmb_s = '0' then
            timer_r <= ns_to_cycles(delay_ns_i);
          end if;

        when WAIT_STATE =>
          if timer_r > 1 then
            timer_r <= timer_r - 1;
          end if;

        when others =>
          timer_r <= 0;
      end case;
    end if;
  end process timer_process;

  -- Процесс 3. Импульс завершения.
  done_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if state_r = IDLE_STATE and start_i = '1' and zero_delay_cmb_s = '1' then
        done_r <= '1';
      elsif state_r = WAIT_STATE and timer_done_cmb_s = '1' then
        done_r <= '1';
      end if;
    end if;
  end process done_process;

end architecture;
