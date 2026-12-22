library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.onfi_timings.all;

-- Таймаут и tWB берутся из work.onfi_timings.
entity RbWait is
  generic (
    TIMEOUT_CYCLES_G : positive := RB_TIMEOUT_CYCLES_C
  );
  port (
    clk_i     : in  std_logic;
    rst_ni    : in  std_logic;
    arm_i     : in  std_logic;
    start_i   : in  std_logic;
    rb_n_i    : in  std_logic;
    busy_o    : out std_logic;
    ready_o   : out std_logic;
    timeout_o : out std_logic
  );
end entity;

architecture rtl of RbWait is

  type fsm_t is (IDLE, WAIT_BUSY, WAIT_READY);
  signal state_s : fsm_t;

  signal rb_meta_s : std_logic;
  signal rb_sync_s : std_logic;
  signal armed_s : std_logic;
  signal saw_busy_s : std_logic;
  signal count_s : std_logic_vector(21 downto 0) := (others => '0');
  signal ready_pulse_cmb_s   : std_logic;
  signal timeout_pulse_cmb_s : std_logic;

begin

  busy_o <= '0' when state_s = IDLE else '1';

  ready_pulse_cmb_s <= '1' when (state_s = WAIT_READY and rb_sync_s = '1')
                       else '0';
  timeout_pulse_cmb_s <= '1' when
      (state_s = WAIT_BUSY and rb_sync_s /= '0' and
       (count_s = RB_BUSY_START_CYCLES_C - 1 or
        count_s = TIMEOUT_CYCLES_G - 1)) or
      (state_s = WAIT_READY and rb_sync_s /= '1' and
       count_s = TIMEOUT_CYCLES_G - 1)
    else '0';

  rb_clock : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      rb_meta_s <= '1';
      rb_sync_s <= '1';
      armed_s <= '0';
      saw_busy_s <= '0';
      state_s <= IDLE;
      count_s <= (others => '0');
      ready_o <= '0';
      timeout_o <= '0';
    elsif rising_edge(clk_i) then
      rb_meta_s <= to_X01(rb_n_i);
      rb_sync_s <= rb_meta_s;

      ready_o   <= ready_pulse_cmb_s;
      timeout_o <= timeout_pulse_cmb_s;

      -- Arm до начала команды: запоминаем, что R/B# уходил в busy.
      if arm_i = '1' then
        armed_s <= '1';
        saw_busy_s <= '0';
      elsif armed_s = '1' and rb_sync_s = '0' then
        saw_busy_s <= '1';
      end if;

      case state_s is
        when IDLE =>
          if start_i = '1' then
            count_s <= (others => '0');
            if saw_busy_s = '1' or rb_sync_s = '0' then
              state_s <= WAIT_READY;
            else
              state_s <= WAIT_BUSY;
            end if;
          end if;

        when WAIT_BUSY =>
          if rb_sync_s = '0' then
            count_s <= (others => '0');
            state_s <= WAIT_READY;
          elsif count_s = RB_BUSY_START_CYCLES_C - 1 or
                count_s = TIMEOUT_CYCLES_G - 1 then
            armed_s <= '0';
            state_s <= IDLE;
          else
            count_s <= count_s + 1;
          end if;

        when WAIT_READY =>
          if rb_sync_s = '1' then
            armed_s <= '0';
            state_s <= IDLE;
          elsif count_s = TIMEOUT_CYCLES_G - 1 then
            armed_s <= '0';
            state_s <= IDLE;
          else
            count_s <= count_s + 1;
          end if;
      end case;
    end if;
  end process rb_clock;

end architecture;
