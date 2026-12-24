library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity SyncIdleCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i    : in  std_logic;
    delay_ns_i : in  std_logic_vector(15 downto 0);
    done_o     : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncIdleCycleFsm is

  constant C_BUS_IDLE_C : onfi_bus_sync_t := (
    cle       => '0',
    ale       => '0',
    wr        => '1',
    dq_out_h  => x"FF",
    dq_out_l  => x"FF",
    dq_oe     => '0',
    dqs_out_h => '0',
    dqs_out_l => '0',
    dqs_oe    => '0'
  );

  type fsm_t is (
    IDLE_STATE,
    WAIT_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal timer_count_r : std_logic_vector(13 downto 0) := (others => '0');
  signal done_flag_r  : std_logic;

  signal timer_done_cmb_s : std_logic;
  signal zero_delay_cmb_s : std_logic;

begin

  timer_done_cmb_s <= '1' when (timer_count_r = 0) else '0';
  zero_delay_cmb_s <= '1' when (delay_ns_i = 0) else '0';

  done_o <= done_flag_r;
  bus_o  <= C_BUS_IDLE_C;

  -- Процесс 1. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if (start_i = '1') then
            if (zero_delay_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= WAIT_STATE;
            end if;
          end if;

        when WAIT_STATE =>
          if (timer_done_cmb_s = '1') then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Счётчик паузы.
  timer_clock : process (clk_i, rst_ni) is
    -- Таймер идёт до нуля; +1 такт учитывает завершение WAIT_STATE на нуле.
    function ns_to_cycles(ns : natural) return natural is
    begin
      return (ns + CLK_LOGIC_PERIOD_NS_C - 1) / CLK_LOGIC_PERIOD_NS_C + 1;
    end function ns_to_cycles;
  begin
    if (rst_ni = '0') then
      timer_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if timer_count_r = 0 then
        if (state_r = IDLE_STATE and start_i = '1' and zero_delay_cmb_s = '0') then
          timer_count_r <= conv_std_logic_vector(ns_to_cycles(conv_integer(delay_ns_i)) - 1, timer_count_r'length);
        end if;
      else
        timer_count_r <= timer_count_r - 1;
      end if;
    end if;
  end process timer_clock;

  -- Процесс 3. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if ((state_r = IDLE_STATE and start_i = '1' and zero_delay_cmb_s = '1') or
          (state_r = WAIT_STATE and timer_done_cmb_s = '1')) then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process done_clock;

end architecture;
