library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity SyncCmdAdrCycleFsm is
  port (
    clk_i      : in  std_logic;
    clk_onfi_i : in  std_logic;
    rst_ni     : in  std_logic;

    start_i : in  std_logic;
    cle_i   : in  std_logic;
    ale_i   : in  std_logic;
    len_i   : in  std_logic_vector(15 downto 0);
    done_o  : out std_logic;

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncCmdAdrCycleFsm is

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
    LOAD_STATE,
    ALIGN_STATE,
    DRIVE_STATE,
    HOLD_STATE,
    GAP_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal byte_r       : byte_t;
  signal bytes_left_r : std_logic_vector(15 downto 0) := (others => '0');
  signal timer_count_r             : std_logic_vector(7 downto 0) := (others => '0');
  signal timer_count_value_r : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_ready_r   : std_logic;
  signal done_r       : std_logic;

  signal onfi_meta_r : std_logic;
  signal onfi_sync_r : std_logic;
  signal onfi_prev_r : std_logic;
  signal onfi_tick_cmb_s : std_logic;

  signal tx_fire_cmb_s    : std_logic;
  signal timer_done_cmb_s : std_logic;
  signal last_byte_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;

begin

  -- Lookahead-схема рассчитана на однотактовый HOLD: значение T_CAD,
  -- выставленное на onfi_tick в DRIVE, должно дойти до загрузки в HOLD.
  assert T_SYNC_HOLD_CYCLES_C = 1
    report "SyncCmdAdrCycleFsm: T_SYNC_HOLD_CYCLES_C must be 1"
    severity failure;

  tx_fire_cmb_s    <= tx_valid_i and tx_ready_r;
  timer_done_cmb_s <= '1' when (timer_count_r = 0) else '0';
  last_byte_cmb_s  <= '1' when (bytes_left_r = 1) else '0';
  zero_len_cmb_s   <= '1' when (len_i = 0) else '0';
  onfi_tick_cmb_s  <= onfi_sync_r and not onfi_prev_r;

  done_o     <= done_r;
  tx_ready_o <= tx_ready_r;

  -- Процесс 1. Синхронизация clk_onfi и детект переднего фронта.
  onfi_edge_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      onfi_meta_r <= '0';
      onfi_sync_r <= '0';
      onfi_prev_r <= '0';
    elsif rising_edge(clk_i) then
      onfi_meta_r <= clk_onfi_i;
      onfi_sync_r <= onfi_meta_r;
      onfi_prev_r <= onfi_sync_r;
    end if;
  end process onfi_edge_clock;

  -- Процесс 2. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if (start_i = '1') then
            if (zero_len_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= LOAD_STATE;
            end if;
          end if;

        when LOAD_STATE =>
          if (tx_fire_cmb_s = '1') then
            state_r <= ALIGN_STATE;
          end if;

        when ALIGN_STATE =>
          if (onfi_tick_cmb_s = '1') then
            state_r <= DRIVE_STATE;
          end if;

        when DRIVE_STATE =>
          if (onfi_tick_cmb_s = '1') then
            state_r <= HOLD_STATE;
          end if;

        when HOLD_STATE =>
          if (timer_done_cmb_s = '1') then
            if (last_byte_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= GAP_STATE;
            end if;
          end if;

        when GAP_STATE =>
          if (timer_done_cmb_s = '1') then
            state_r <= LOAD_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 3. Захват байта.
  byte_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      byte_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = LOAD_STATE and tx_fire_cmb_s = '1') then
        byte_r <= tx_data_i;
      end if;
    end if;
  end process byte_clock;

  -- Процесс 4. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_r <= len_i;
      elsif (state_r = HOLD_STATE and timer_done_cmb_s = '1' and
             bytes_left_r > 0) then
        bytes_left_r <= bytes_left_r - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 5. Выбор значения таймера, загрузка и декремент.
  -- timer_count_value_r регистрируется в этом же процессе, поэтому значение
  -- для следующей фазы выбирается заранее, за такт до загрузки.
  timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      timer_count_r             <= (others => '0');
      timer_count_value_r <= (others => '0');
    elsif rising_edge(clk_i) then

      if (timer_count_r = 0) then
        if ((state_r = DRIVE_STATE and onfi_tick_cmb_s = '1') or
            (state_r = HOLD_STATE and last_byte_cmb_s = '0')) then
          timer_count_r <= timer_count_value_r;
        end if;
      else
        timer_count_r <= timer_count_r - 1;
      end if;

      if (state_r = DRIVE_STATE and onfi_tick_cmb_s = '1') then
        timer_count_value_r <=
          conv_std_logic_vector(T_CAD_CYCLES_C - 1, timer_count_value_r'length);
      else
        timer_count_value_r <=
          conv_std_logic_vector(T_SYNC_HOLD_CYCLES_C - 1, timer_count_value_r'length);
      end if;

    end if;
  end process timer_clock;

  -- Процесс 6. Готовность принять байт.
  tx_ready_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      tx_ready_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') then
        tx_ready_r <= '1';
      elsif (state_r = GAP_STATE and timer_done_cmb_s = '1') then
        tx_ready_r <= '1';
      elsif (state_r = LOAD_STATE and tx_fire_cmb_s = '1') then
        tx_ready_r <= '0';
      end if;
    end if;
  end process tx_ready_clock;

  -- Процесс 7. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      if ((state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
          (state_r = HOLD_STATE and timer_done_cmb_s = '1' and last_byte_cmb_s = '1')) then
        done_r <= '1';
      else
        done_r <= '0';
      end if;
    end if;
  end process done_clock;

  -- Процесс 8. Формирование шины.
  -- Комбинационно от state_r: шина должна появиться заранее до falling clk_onfi
  -- (регистрация CLE/ALE) и сняться после единственного rising clk_onfi, не
  -- попадая на следующий rising. Раньше регистрация добавляла лишний такт и
  -- требовала держать шину через период, что давало двойной захват.
  bus_comb : process (state_r, cle_i, ale_i, byte_r)
  begin
    bus_o.wr        <= '1';
    -- DQS не используется в командных/адресных циклах (ONFI §4.1.1):
    -- не управляем им, чтобы не создавать фронтов/уровня DQS до начала данных.
    bus_o.dqs_out_h <= '0';
    bus_o.dqs_out_l <= '0';
    bus_o.dqs_oe    <= '0';

    if (state_r = DRIVE_STATE or state_r = HOLD_STATE) then
      bus_o.cle      <= cle_i;
      bus_o.ale      <= ale_i;
      bus_o.dq_out_h <= byte_r;
      bus_o.dq_out_l <= byte_r;
      bus_o.dq_oe    <= '1';
    else
      bus_o.cle      <= '0';
      bus_o.ale      <= '0';
      bus_o.dq_out_h <= x"FF";
      bus_o.dq_out_l <= x"FF";
      bus_o.dq_oe    <= '0';
    end if;
  end process bus_comb;

end architecture;
