library ieee;
use ieee.std_logic_1164.all;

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

  constant BUSY_WAIT_CYCLES_C : positive :=
    minimum(RB_BUSY_START_CYCLES_C, TIMEOUT_CYCLES_G);

  type fsm_t is (ST_IDLE, ST_WAIT_BUSY, ST_WAIT_READY);
  signal state_r : fsm_t;

  signal rb_meta_r : std_logic;
  signal rb_sync_r : std_logic;
  signal armed_flag_r   : std_logic;
  signal saw_busy_flag_r : std_logic;
  signal wait_cycles_left_count_r : integer range 0 to TIMEOUT_CYCLES_G := 0;
  signal busy_seen_cmb_s    : std_logic;
  signal ready_pulse_cmb_s   : std_logic;
  signal timeout_pulse_cmb_s : std_logic;

begin

  busy_o <= '0' when (state_r = ST_IDLE) else '1';

  busy_seen_cmb_s <= '1' when (saw_busy_flag_r = '1' or rb_sync_r = '0') else '0';

  ready_pulse_cmb_s <= '1' when (state_r = ST_WAIT_READY and
                                 rb_sync_r = '1') else '0';
  -- signal timeout on the clock edge that consumes the last wait cycle
  timeout_pulse_cmb_s <= '1' when
      wait_cycles_left_count_r = 1 and
      ((state_r = ST_WAIT_BUSY and rb_sync_r /= '0') or
       (state_r = ST_WAIT_READY and rb_sync_r /= '1'))
    else '0';

  -- Процесс 1. Регистр состояния автомата.
  rb_wait_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_IDLE;
    elsif rising_edge(clk_i) then
      case state_r is
        when ST_IDLE =>
          if (start_i = '1') then
            if (busy_seen_cmb_s = '1') then
              state_r <= ST_WAIT_READY;
            else
              state_r <= ST_WAIT_BUSY;
            end if;
          end if;

        when ST_WAIT_BUSY =>
          if (rb_sync_r = '0') then
            state_r <= ST_WAIT_READY;
          elsif (timeout_pulse_cmb_s = '1') then
            state_r <= ST_IDLE;
          end if;

        when ST_WAIT_READY =>
          if (ready_pulse_cmb_s = '1' or timeout_pulse_cmb_s = '1') then
            state_r <= ST_IDLE;
          end if;
      end case;
    end if;
  end process rb_wait_fsm;

  -- synchronize ready busy and register flags and outputs
  rb_wait_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rb_meta_r  <= '1';
      rb_sync_r  <= '1';
      armed_flag_r    <= '0';
      saw_busy_flag_r <= '0';
      ready_o    <= '0';
      timeout_o  <= '0';
    elsif rising_edge(clk_i) then
      rb_meta_r <= to_X01(rb_n_i);
      rb_sync_r <= rb_meta_r;

      ready_o   <= ready_pulse_cmb_s;
      timeout_o <= timeout_pulse_cmb_s;

      if (ready_pulse_cmb_s = '1' or timeout_pulse_cmb_s = '1') then
        armed_flag_r <= '0';
      elsif (arm_i = '1') then
        armed_flag_r <= '1';
      end if;

      if (arm_i = '1') then
        saw_busy_flag_r <= '0';
      elsif (armed_flag_r = '1' and rb_sync_r = '0') then
        saw_busy_flag_r <= '1';
      end if;
    end if;
  end process rb_wait_clock;

  -- count the cycles left in the current wait phase
  wait_cycles_left_clock : process (clk_i, rst_ni) is
    variable wait_cycles_load_v : integer range 1 to TIMEOUT_CYCLES_G;
  begin
    if (rst_ni = '0') then
      wait_cycles_left_count_r <= 0;
    elsif rising_edge(clk_i) then
      if (state_r = ST_IDLE and busy_seen_cmb_s = '0') then
        wait_cycles_load_v := BUSY_WAIT_CYCLES_C;
      else
        wait_cycles_load_v := TIMEOUT_CYCLES_G;
      end if;

      if ((state_r = ST_IDLE and start_i = '1') or
          (state_r = ST_WAIT_BUSY and rb_sync_r = '0')) then
        wait_cycles_left_count_r <= wait_cycles_load_v;
      elsif (state_r /= ST_IDLE and ready_pulse_cmb_s = '0' and
             wait_cycles_left_count_r /= 0) then
        wait_cycles_left_count_r <= wait_cycles_left_count_r - 1;
      end if;
    end if;
  end process wait_cycles_left_clock;

end architecture;
