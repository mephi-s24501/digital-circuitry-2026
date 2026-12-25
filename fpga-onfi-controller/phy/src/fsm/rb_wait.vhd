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

  function min_natural(a, b : natural) return natural is
  begin
    if (a < b) then
      return a;
    else
      return b;
    end if;
  end function min_natural;

  constant C_BUSY_WAIT_CYCLES_C : positive :=
    min_natural(RB_BUSY_START_CYCLES_C, TIMEOUT_CYCLES_G);

  type fsm_t is (ST_IDLE, ST_WAIT_BUSY, ST_WAIT_READY);
  signal state_r : fsm_t;

  signal rb_meta_r : std_logic;
  signal rb_sync_r : std_logic;
  signal armed_flag_r : std_logic;
  signal saw_busy_flag_r : std_logic;
  signal wait_cycles_left_count_r : integer range 0 to TIMEOUT_CYCLES_G := 0;
  signal ready_flag_r : std_logic;
  signal timeout_flag_r : std_logic;

  signal rb_busy_cmb_s : std_logic;
  signal rb_ready_cmb_s : std_logic;
  signal busy_seen_cmb_s : std_logic;
  signal ready_pulse_cmb_s : std_logic;
  signal timeout_pulse_cmb_s : std_logic;

begin

  -- Комбинационные условия R/B#.
  rb_busy_cmb_s  <= '1' when (rb_sync_r = '0') else '0';
  rb_ready_cmb_s <= '1' when (rb_sync_r = '1') else '0';
  busy_seen_cmb_s <= '1' when
    (saw_busy_flag_r = '1' or rb_busy_cmb_s = '1') else '0';

  ready_pulse_cmb_s <= '1' when
    (state_r = ST_WAIT_READY and rb_ready_cmb_s = '1') else '0';

  -- Таймаут срабатывает на такте, который дочитывает последний цикл ожидания.
  timeout_pulse_cmb_s <= '1' when
    (wait_cycles_left_count_r = 1 and
     ((state_r = ST_WAIT_BUSY and rb_busy_cmb_s = '0') or
      (state_r = ST_WAIT_READY and rb_ready_cmb_s = '0')))
    else '0';

  -- Выходы.
  busy_o    <= '0' when (state_r = ST_IDLE) else '1';
  ready_o   <= ready_flag_r;
  timeout_o <= timeout_flag_r;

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
          if (rb_busy_cmb_s = '1') then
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

  -- Процесс 2. Синхронизация R/B#.
  rb_sync_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rb_meta_r <= '1';
      rb_sync_r <= '1';
    elsif rising_edge(clk_i) then
      -- R/B# — открытый коллектор: всё, что не притянуто к '0',
      -- считаем высоким уровнем готовности (включая слабую '1' в симуляции).
      if (rb_n_i = '0') then
        rb_meta_r <= '0';
      else
        rb_meta_r <= '1';
      end if;
      rb_sync_r <= rb_meta_r;
    end if;
  end process rb_sync_clock;

  -- Процесс 3. Флаг армирования ожидания.
  armed_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      armed_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (ready_pulse_cmb_s = '1' or timeout_pulse_cmb_s = '1') then
        armed_flag_r <= '0';
      elsif (arm_i = '1') then
        armed_flag_r <= '1';
      end if;
    end if;
  end process armed_clock;

  -- Процесс 4. Флаг обнаружения busy после армирования.
  saw_busy_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      saw_busy_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (arm_i = '1') then
        saw_busy_flag_r <= '0';
      elsif (armed_flag_r = '1' and rb_busy_cmb_s = '1') then
        saw_busy_flag_r <= '1';
      end if;
    end if;
  end process saw_busy_clock;

  -- Процесс 5. Счётчик оставшихся циклов ожидания.
  wait_cycles_left_clock : process (clk_i, rst_ni) is
    variable wait_cycles_load_v : integer range 1 to TIMEOUT_CYCLES_G;
  begin
    if (rst_ni = '0') then
      wait_cycles_left_count_r <= 0;
    elsif rising_edge(clk_i) then
      if (state_r = ST_IDLE and busy_seen_cmb_s = '0') then
        wait_cycles_load_v := C_BUSY_WAIT_CYCLES_C;
      else
        wait_cycles_load_v := TIMEOUT_CYCLES_G;
      end if;

      if ((state_r = ST_IDLE and start_i = '1') or
          (state_r = ST_WAIT_BUSY and rb_busy_cmb_s = '1')) then
        wait_cycles_left_count_r <= wait_cycles_load_v;
      elsif (state_r /= ST_IDLE and ready_pulse_cmb_s = '0' and
             wait_cycles_left_count_r /= 0) then
        wait_cycles_left_count_r <= wait_cycles_left_count_r - 1;
      end if;
    end if;
  end process wait_cycles_left_clock;

  -- Процесс 6. Однотактовые импульсы готовности и таймаута.
  outputs_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      ready_flag_r   <= '0';
      timeout_flag_r <= '0';
    elsif rising_edge(clk_i) then
      ready_flag_r   <= ready_pulse_cmb_s;
      timeout_flag_r <= timeout_pulse_cmb_s;
    end if;
  end process outputs_clock;

end architecture;
