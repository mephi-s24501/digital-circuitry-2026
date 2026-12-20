library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity SyncDoutCycleFsm is
  port (
    clk_i      : in  std_logic;
    clk_onfi_i : in  std_logic;
    rst_ni     : in  std_logic;

    start_i  : in  std_logic;
    len_i    : in  natural range 0 to 65535;
    repeat_i : in  std_logic;
    done_o   : out std_logic;
    error_o  : out std_logic;
    bytes_done_o : out natural range 0 to 65535;

    rx_data_o  : out byte_t;
    rx_valid_o : out std_logic;
    rx_ready_i : in  std_logic;

    dq_in_h_i : in  byte_t;
    dq_in_l_i : in  byte_t;
    dqs_in_i  : in  std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncDoutCycleFsm is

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
    TURN_STATE,
    DATA_STATE,
    END_STATE,
    RELEASE_STATE,
    DONE_STATE
  );
  signal state_s : fsm_t;

  signal turn_timer_s : natural range 0 to 15;
  signal rel_timer_s  : natural range 0 to 15;
  signal end_cnt_s    : natural range 0 to 3;
  signal done_s       : std_logic;
  signal error_s      : std_logic;

  signal bytes_done_s : natural range 0 to 65535;

  signal dqs_meta_s    : std_logic;
  signal dqs_sync_s    : std_logic;
  signal dqs_prev_s    : std_logic;
  signal dqs_started_s : std_logic;

  signal dqs_rise_cmb_s : std_logic;
  signal dqs_fall_cmb_s : std_logic;
  signal schedule_cmb_s : std_logic;

  signal dqs_wait_s : natural range 0 to DQS_TIMEOUT_CYCLES_C;

  signal rx_data_s  : byte_t;
  signal rx_valid_s : std_logic;

  signal onfi_meta_s : std_logic;
  signal onfi_sync_s : std_logic;
  signal onfi_prev_s : std_logic;
  signal onfi_rise_tick_cmb_s : std_logic;
  signal onfi_fall_tick_cmb_s : std_logic;

  signal zero_len_cmb_s       : std_logic;
  signal receiver_done_cmb_s  : std_logic;
  signal turn_done_cmb_s      : std_logic;
  signal rel_done_cmb_s       : std_logic;
  signal end_done_cmb_s       : std_logic;

begin

  -- DQS input synchronizer and edge detector.
  dqs_rise_cmb_s <= dqs_sync_s and not dqs_prev_s;
  dqs_fall_cmb_s <= (not dqs_sync_s) and dqs_prev_s;

  -- Первый фронт DQS после преамбулы — rising. Падение преамбулы игнорируем.
  -- repeat: захватываем только rising, иначе каждый физический beat.
  schedule_cmb_s <= '1' when (state_s = DATA_STATE and
      ((dqs_started_s = '0' and dqs_rise_cmb_s = '1') or
       (dqs_started_s = '1' and repeat_i = '0' and
        (dqs_rise_cmb_s = '1' or dqs_fall_cmb_s = '1')) or
       (dqs_started_s = '1' and repeat_i = '1' and dqs_rise_cmb_s = '1')))
      else '0';

  -- clk_onfi edge detector for tCKWR.
  onfi_rise_tick_cmb_s <= onfi_sync_s and not onfi_prev_s;
  onfi_fall_tick_cmb_s <= (not onfi_sync_s) and onfi_prev_s;

  zero_len_cmb_s      <= '1' when (len_i = 0) else '0';
  receiver_done_cmb_s <= '1' when (bytes_done_s = len_i and rx_valid_s = '0')
                         else '0';
  turn_done_cmb_s     <= '1' when (turn_timer_s = 1) else '0';
  rel_done_cmb_s      <= '1' when (rel_timer_s = 1) else '0';
  end_done_cmb_s      <= '1' when (end_cnt_s = 1) else '0';

  done_o       <= done_s;
  error_o      <= error_s;
  bytes_done_o <= bytes_done_s;
  rx_data_o    <= rx_data_s;
  rx_valid_o   <= rx_valid_s;

  -- Процесс 1. Синхронизация DQS.
  dqs_sync_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dqs_meta_s <= '1';
      dqs_sync_s <= '1';
      dqs_prev_s <= '1';
    elsif rising_edge(clk_i) then
      dqs_meta_s <= dqs_in_i;
      dqs_sync_s <= dqs_meta_s;
      dqs_prev_s <= dqs_sync_s;
    end if;
  end process dqs_sync_clock;

  -- Процесс 2. Синхронизация clk_onfi.
  onfi_edge_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      onfi_meta_s <= '0';
      onfi_sync_s <= '0';
      onfi_prev_s <= '0';
    elsif rising_edge(clk_i) then
      onfi_meta_s <= clk_onfi_i;
      onfi_sync_s <= onfi_meta_s;
      onfi_prev_s <= onfi_sync_s;
    end if;
  end process onfi_edge_clock;

  -- Процесс 3. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE) then
        if (start_i = '1') then
          if (zero_len_cmb_s = '1') then
            state_s <= DONE_STATE;
          else
            state_s <= TURN_STATE;
          end if;
        end if;

      elsif (state_s = TURN_STATE) then
        if (turn_done_cmb_s = '1') then
          state_s <= DATA_STATE;
        end if;

      elsif (state_s = DATA_STATE) then
        if (receiver_done_cmb_s = '1') then
          state_s <= END_STATE;
        elsif (error_s = '1') then
          state_s <= END_STATE;
        end if;

      elsif (state_s = END_STATE) then
        if (onfi_rise_tick_cmb_s = '1' and end_done_cmb_s = '1') then
          state_s <= RELEASE_STATE;
        end if;

      elsif (state_s = RELEASE_STATE) then
        if (rel_done_cmb_s = '1') then
          state_s <= DONE_STATE;
        end if;

      elsif (state_s = DONE_STATE) then
        state_s <= IDLE_STATE;
      end if;
    end if;
  end process fsm;

  -- Процесс 4. Таймер TURN (tDQSD).
  turn_timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      turn_timer_s <= 0;
    elsif rising_edge(clk_i) then
      -- Сначала проверяем, нужно ли загрузить новое значение таймера.
      if (state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') then
        turn_timer_s <= T_DQSD_CYCLES_C;
      else
        -- Обычный счёт без дублирования по состояниям.
        if (state_s = TURN_STATE and turn_timer_s > 1) then
          turn_timer_s <= turn_timer_s - 1;
        end if;
      end if;
    end if;
  end process turn_timer_clock;

  -- Процесс 5. Счётчик END (tCKWR).
  end_cnt_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      end_cnt_s <= 0;
    elsif rising_edge(clk_i) then
      -- Сначала проверяем, нужно ли загрузить новое значение таймера.
      if (state_s = DATA_STATE and
          (receiver_done_cmb_s = '1' or error_s = '1')) then
        end_cnt_s <= T_CKWR_PERIODS_C;
      else
        -- Обычный счёт без дублирования по состояниям.
        if (state_s = END_STATE and onfi_rise_tick_cmb_s = '1' and
            end_cnt_s > 1) then
          end_cnt_s <= end_cnt_s - 1;
        end if;
      end if;
    end if;
  end process end_cnt_clock;

  -- Процесс 6. Таймер RELEASE (tDQSHZ).
  rel_timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rel_timer_s <= 0;
    elsif rising_edge(clk_i) then
      -- Сначала проверяем, нужно ли загрузить новое значение таймера.
      if (state_s = END_STATE and onfi_rise_tick_cmb_s = '1' and
          end_cnt_s = 1) then
        rel_timer_s <= T_DQSHZ_CYCLES_C;
      else
        -- Обычный счёт без дублирования по состояниям.
        if (state_s = RELEASE_STATE and rel_timer_s > 1) then
          rel_timer_s <= rel_timer_s - 1;
        end if;
      end if;
    end if;
  end process rel_timer_clock;

  -- Процесс 7. Признак начала приёма DQS.
  dqs_started_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dqs_started_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        dqs_started_s <= '0';
      elsif (state_s = DATA_STATE and schedule_cmb_s = '1') then
        dqs_started_s <= '1';
      end if;
    end if;
  end process dqs_started_clock;

  -- Процесс 8. Таймаут DQS.
  dqs_wait_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dqs_wait_s <= 0;
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        dqs_wait_s <= 0;
      elsif (state_s = DATA_STATE) then
        if (schedule_cmb_s = '1' or dqs_rise_cmb_s = '1' or
            dqs_fall_cmb_s = '1') then
          dqs_wait_s <= 0;
        elsif (dqs_wait_s /= DQS_TIMEOUT_CYCLES_C - 1) then
          dqs_wait_s <= dqs_wait_s + 1;
        end if;
      end if;
    end if;
  end process dqs_wait_clock;

  -- Процесс 9. Захват принятого байта.
  rx_data_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rx_data_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = DATA_STATE and schedule_cmb_s = '1') then
        if (dqs_fall_cmb_s = '1') then
          rx_data_s <= dq_in_l_i;
        else
          rx_data_s <= dq_in_h_i;
        end if;
      end if;
    end if;
  end process rx_data_clock;

  -- Процесс 10. Готовность принятого байта.
  rx_valid_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rx_valid_s <= '0';
    elsif rising_edge(clk_i) then
      if (rx_valid_s = '1' and rx_ready_i = '1') then
        rx_valid_s <= '0';
      elsif (state_s = IDLE_STATE and start_i = '1') then
        rx_valid_s <= '0';
      elsif (state_s = DATA_STATE and schedule_cmb_s = '1') then
        rx_valid_s <= '1';
      end if;
    end if;
  end process rx_valid_clock;

  -- Процесс 11. Счётчик принятых байт.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_s <= 0;
    elsif rising_edge(clk_i) then
      if (rx_valid_s = '1' and rx_ready_i = '1') then
        bytes_done_s <= bytes_done_s + 1;
      elsif (state_s = IDLE_STATE and start_i = '1') then
        bytes_done_s <= 0;
      end if;
    end if;
  end process bytes_done_clock;

  -- Процесс 12. Признак ошибки/таймаута DQS.
  error_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      error_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        error_s <= '0';
      elsif (state_s = DATA_STATE and schedule_cmb_s = '0' and
             dqs_rise_cmb_s = '0' and dqs_fall_cmb_s = '0' and
             dqs_wait_s = DQS_TIMEOUT_CYCLES_C - 1) then
        error_s <= '1';
      end if;
    end if;
  end process error_clock;

  -- Процесс 13. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      done_s <= '0';
      if (state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') then
        done_s <= '1';
      elsif (state_s = RELEASE_STATE and rel_done_cmb_s = '1') then
        done_s <= '1';
      end if;
    end if;
  end process done_clock;

  -- Процесс 14. Формирование шины, комбинационно.
  bus_comb : process (state_s)
  begin
    bus_o <= C_BUS_IDLE_C;

    if (state_s = TURN_STATE) then
      bus_o.cle    <= '0';
      bus_o.ale    <= '0';
      bus_o.wr     <= '0';
      bus_o.dq_oe  <= '0';
      bus_o.dqs_oe <= '0';

    elsif (state_s = DATA_STATE) then
      bus_o.cle    <= '1';
      bus_o.ale    <= '1';
      bus_o.wr     <= '0';
      bus_o.dq_oe  <= '0';
      bus_o.dqs_oe <= '0';

    elsif (state_s = END_STATE) then
      bus_o.cle    <= '0';
      bus_o.ale    <= '0';
      bus_o.wr     <= '0';
      bus_o.dq_oe  <= '0';
      bus_o.dqs_oe <= '0';

    elsif (state_s = RELEASE_STATE) then
      bus_o.cle    <= '0';
      bus_o.ale    <= '0';
      bus_o.wr     <= '1';
      bus_o.dq_oe  <= '0';
      bus_o.dqs_oe <= '0';
    end if;
  end process bus_comb;

end architecture;
