library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- Sync data output: DDR, CLE=ALE=1, W/R#=0, DQS вход.
--
-- len_i — число уникальных байт.
-- repeat_i=0: два байта за период DQS.
-- repeat_i=1: защёлкнуть одну копию байта за период.
--
-- Последовательность:
--   TURN    -> W/R#=0, CLE=ALE=0, ждём tDQSD/tWRCK
--   DATA    -> CLE=ALE=1, W/R#=0, приём DQ/DQS
--   END     -> CLE=ALE=0, W/R#=0, ждём tCKWR
--   RELEASE -> W/R#=1, DQ/DQS OE=0, ждём tDQSHZ
--   DONE    -> idle high
--
-- error_o — таймаут DQS.
-- bytes_done_o — сколько уникальных байт успели принять (для BYTE_CNT).
entity sync_dout_cycle_fsm is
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

architecture rtl of sync_dout_cycle_fsm is

  constant C_BUS_IDLE_C : onfi_bus_sync_t := (
    cle       => '0',
    ale       => '0',
    wr        => '1',
    dq_out_h  => x"FF",
    dq_out_l  => x"FF",
    dq_oe     => '1',
    dqs_out_h => '1',
    dqs_out_l => '1',
    dqs_oe    => '1'
  );

  type state_type is (
    IDLE_STATE,
    TURN_STATE,
    DATA_STATE,
    END_STATE,
    RELEASE_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  signal turn_timer_r : natural range 0 to 15;
  signal rel_timer_r  : natural range 0 to 15;
  signal end_cnt_r    : natural range 0 to 3;
  signal done_r       : std_logic;
  signal error_r      : std_logic;

  signal bytes_done_r : natural range 0 to 65535;

  signal dqs_meta_r : std_logic;
  signal dqs_sync_r : std_logic;
  signal dqs_prev_r : std_logic;
  signal dqs_started_r : std_logic;

  signal dqs_rise_cmb_s : std_logic;
  signal dqs_fall_cmb_s : std_logic;
  signal schedule_cmb_s : std_logic;

  signal sample_delay_r : natural range 0 to 15;
  signal dqs_wait_r     : natural range 0 to DQS_TIMEOUT_CYCLES_C;

  signal rx_data_r  : byte_t;
  signal rx_valid_r : std_logic;

  signal onfi_meta_r : std_logic;
  signal onfi_sync_r : std_logic;
  signal onfi_prev_r : std_logic;
  signal onfi_rise_tick_cmb_s : std_logic;
  signal onfi_fall_tick_cmb_s : std_logic;

  signal zero_len_cmb_s       : std_logic;
  signal receiver_done_cmb_s  : std_logic;
  signal turn_done_cmb_s      : std_logic;
  signal rel_done_cmb_s       : std_logic;
  signal end_done_cmb_s       : std_logic;

begin

  -- DQS input synchronizer and edge detector.
  dqs_rise_cmb_s <= dqs_sync_r and not dqs_prev_r;
  dqs_fall_cmb_s <= (not dqs_sync_r) and dqs_prev_r;

  -- Первый фронт DQS после преамбулы — rising. Падение преамбулы игнорируем.
  -- repeat: захватываем только rising, иначе каждый физический beat.
  schedule_cmb_s <= '1' when state_r = DATA_STATE and
      ((dqs_started_r = '0' and dqs_rise_cmb_s = '1') or
       (dqs_started_r = '1' and repeat_i = '0' and
        (dqs_rise_cmb_s = '1' or dqs_fall_cmb_s = '1')) or
       (dqs_started_r = '1' and repeat_i = '1' and dqs_rise_cmb_s = '1'))
      else '0';

  -- clk_onfi edge detector for tCKWR.
  onfi_rise_tick_cmb_s <= onfi_sync_r and not onfi_prev_r;
  onfi_fall_tick_cmb_s <= (not onfi_sync_r) and onfi_prev_r;

  zero_len_cmb_s      <= '1' when len_i = 0 else '0';
  receiver_done_cmb_s <= '1' when bytes_done_r = len_i and rx_valid_r = '0'
                         else '0';
  turn_done_cmb_s     <= '1' when turn_timer_r = 1 else '0';
  rel_done_cmb_s      <= '1' when rel_timer_r = 1 else '0';
  end_done_cmb_s      <= '1' when end_cnt_r = 1 else '0';

  done_o       <= done_r;
  error_o      <= error_r;
  bytes_done_o <= bytes_done_r;
  rx_data_o    <= rx_data_r;
  rx_valid_o   <= rx_valid_r;

  -- Процесс 1. Синхронизация DQS и clk_onfi.
  sync_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      dqs_meta_r <= '1';
      dqs_sync_r <= '1';
      dqs_prev_r <= '1';
      onfi_meta_r <= '0';
      onfi_sync_r <= '0';
      onfi_prev_r <= '0';
    elsif rising_edge(clk_i) then
      dqs_meta_r <= dqs_in_i;
      dqs_sync_r <= dqs_meta_r;
      dqs_prev_r <= dqs_sync_r;
      onfi_meta_r <= clk_onfi_i;
      onfi_sync_r <= onfi_meta_r;
      onfi_prev_r <= onfi_sync_r;
    end if;
  end process sync_process;

  -- Процесс 2. Конечный автомат.
  fsm_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if start_i = '1' then
            if zero_len_cmb_s = '1' then
              state_r <= DONE_STATE;
            else
              state_r <= TURN_STATE;
            end if;
          end if;

        when TURN_STATE =>
          if turn_done_cmb_s = '1' then
            state_r <= DATA_STATE;
          end if;

        when DATA_STATE =>
          if receiver_done_cmb_s = '1' then
            state_r <= END_STATE;
          elsif error_r = '1' then
            state_r <= END_STATE;
          end if;

        when END_STATE =>
          if onfi_rise_tick_cmb_s = '1' and end_done_cmb_s = '1' then
            state_r <= RELEASE_STATE;
          end if;

        when RELEASE_STATE =>
          if rel_done_cmb_s = '1' then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 3. Таймеры TURN/END/RELEASE.
  timer_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      turn_timer_r <= 0;
      rel_timer_r  <= 0;
      end_cnt_r    <= 0;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if start_i = '1' and zero_len_cmb_s = '0' then
            turn_timer_r <= T_DQSD_CYCLES_C;
          end if;

        when TURN_STATE =>
          if turn_timer_r > 1 then
            turn_timer_r <= turn_timer_r - 1;
          end if;

        when DATA_STATE =>
          if receiver_done_cmb_s = '1' or error_r = '1' then
            end_cnt_r <= T_CKWR_PERIODS_C;
          end if;

        when END_STATE =>
          if onfi_rise_tick_cmb_s = '1' then
            if end_cnt_r > 1 then
              end_cnt_r <= end_cnt_r - 1;
            end if;
          end if;

        when RELEASE_STATE =>
          if rel_timer_r > 1 then
            rel_timer_r <= rel_timer_r - 1;
          end if;

        when others =>
          null;
      end case;

      if state_r = END_STATE and onfi_rise_tick_cmb_s = '1' and
         end_cnt_r = 1 then
        rel_timer_r <= T_DQSHZ_CYCLES_C;
      end if;
    end if;
  end process timer_process;

  -- Процесс 4. Приём DQS/DQ.
  receiver_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      dqs_started_r <= '0';
      sample_delay_r <= 0;
      dqs_wait_r <= 0;
      bytes_done_r <= 0;
      rx_data_r <= (others => '0');
      rx_valid_r <= '0';
      error_r <= '0';
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' then
        dqs_started_r <= '0';
        sample_delay_r <= 0;
        dqs_wait_r <= 0;
        bytes_done_r <= 0;
        rx_valid_r <= '0';
        error_r <= '0';
      elsif state_r = DATA_STATE then
        -- Первый rising DQS после преамбулы.
        if schedule_cmb_s = '1' then
          dqs_started_r <= '1';
          sample_delay_r <= DQS_SAMPLE_DELAY_CYCLES_C;
          dqs_wait_r <= 0;
        else
          if sample_delay_r > 1 then
            sample_delay_r <= sample_delay_r - 1;
          elsif sample_delay_r = 1 then
            sample_delay_r <= 0;
            rx_data_r <= dq_in_h_i;
            rx_valid_r <= '1';
          else
            if dqs_rise_cmb_s = '1' or dqs_fall_cmb_s = '1' then
              dqs_wait_r <= 0;
            elsif dqs_wait_r = DQS_TIMEOUT_CYCLES_C - 1 then
              error_r <= '1';
            else
              dqs_wait_r <= dqs_wait_r + 1;
            end if;
          end if;
        end if;
      end if;

      if rx_valid_r = '1' and rx_ready_i = '1' then
        rx_valid_r <= '0';
        bytes_done_r <= bytes_done_r + 1;
      end if;
    end if;
  end process receiver_process;

  -- Процесс 5. Импульс завершения.
  done_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1' then
        done_r <= '1';
      elsif state_r = RELEASE_STATE and rel_done_cmb_s = '1' then
        done_r <= '1';
      end if;
    end if;
  end process done_process;

  -- Процесс 6. Формирование шины, комбинационно.
  bus_process : process (state_r)
  begin
    bus_o <= C_BUS_IDLE_C;

    case state_r is
      when TURN_STATE =>
        bus_o.cle    <= '0';
        bus_o.ale    <= '0';
        bus_o.wr     <= '0';
        bus_o.dq_oe  <= '0';
        bus_o.dqs_oe <= '0';

      when DATA_STATE =>
        bus_o.cle    <= '1';
        bus_o.ale    <= '1';
        bus_o.wr     <= '0';
        bus_o.dq_oe  <= '0';
        bus_o.dqs_oe <= '0';

      when END_STATE =>
        bus_o.cle    <= '0';
        bus_o.ale    <= '0';
        bus_o.wr     <= '0';
        bus_o.dq_oe  <= '0';
        bus_o.dqs_oe <= '0';

      when RELEASE_STATE =>
        bus_o.cle    <= '0';
        bus_o.ale    <= '0';
        bus_o.wr     <= '1';
        bus_o.dq_oe  <= '0';
        bus_o.dqs_oe <= '0';

      when others =>
        null;
    end case;
  end process bus_process;

end architecture;
