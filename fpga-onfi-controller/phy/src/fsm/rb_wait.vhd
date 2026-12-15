library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_timings.all;

-- Таймаут и tWB берутся из work.onfi_timings.
entity rb_wait is
  generic (
    G_TIMEOUT_CYCLES_G : positive := RB_TIMEOUT_CYCLES_C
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

architecture rtl of rb_wait is

  type state_t is (IDLE, WAIT_BUSY, WAIT_READY);
  signal state_r : state_t;

  signal rb_meta_r : std_logic;
  signal rb_sync_r : std_logic;
  signal armed_r : std_logic;
  signal saw_busy_r : std_logic;
  signal count_r : natural range 0 to G_TIMEOUT_CYCLES_G;

begin

  busy_o <= '0' when state_r = IDLE else '1';

  process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      rb_meta_r <= '1';
      rb_sync_r <= '1';
      armed_r <= '0';
      saw_busy_r <= '0';
      state_r <= IDLE;
      count_r <= 0;
      ready_o <= '0';
      timeout_o <= '0';
    elsif rising_edge(clk_i) then
      rb_meta_r <= to_X01(rb_n_i);
      rb_sync_r <= rb_meta_r;

      ready_o <= '0';
      timeout_o <= '0';

      -- Arm до начала команды: запоминаем, что R/B# уходил в busy.
      if arm_i = '1' then
        armed_r <= '1';
        saw_busy_r <= '0';
      elsif armed_r = '1' and rb_sync_r = '0' then
        saw_busy_r <= '1';
      end if;

      case state_r is
        when IDLE =>
          if start_i = '1' then
            count_r <= 0;
            if saw_busy_r = '1' or rb_sync_r = '0' then
              state_r <= WAIT_READY;
            else
              state_r <= WAIT_BUSY;
            end if;
          end if;

        when WAIT_BUSY =>
          if rb_sync_r = '0' then
            count_r <= 0;
            state_r <= WAIT_READY;
          elsif count_r = RB_BUSY_START_CYCLES_C - 1 or
                count_r = G_TIMEOUT_CYCLES_G - 1 then
            timeout_o <= '1';
            armed_r <= '0';
            state_r <= IDLE;
          else
            count_r <= count_r + 1;
          end if;

        when WAIT_READY =>
          if rb_sync_r = '1' then
            ready_o <= '1';
            armed_r <= '0';
            state_r <= IDLE;
          elsif count_r = G_TIMEOUT_CYCLES_G - 1 then
            timeout_o <= '1';
            armed_r <= '0';
            state_r <= IDLE;
          else
            count_r <= count_r + 1;
          end if;
      end case;
    end if;
  end process;

end architecture;
