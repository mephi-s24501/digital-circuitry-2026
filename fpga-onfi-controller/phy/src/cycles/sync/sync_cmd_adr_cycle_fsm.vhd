library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- Sync command/address cycle: SDR, один байт за период clk_onfi.
--
-- Верхний уровень задаёт:
--   CMD  -> cle_i=1, ale_i=0, len_i=1
--   ADDR -> cle_i=0, ale_i=1, len_i=N
--
-- W/R# = 1, DQS удерживается в 1. DQ меняется по фронтам clk_onfi.
-- Для ADDR между байтами вставляется Idle-пауза tCAD. Это медленнее
-- непрерывного address burst, но гарантирует tCAD/tCALS/tCALH/tCAS/tCAH.
--
-- Тайминги: T_CAD_CYCLES_C, T_SYNC_HOLD_CYCLES_C из work.onfi_timings.
entity sync_cmd_adr_cycle_fsm is
  port (
    clk_i      : in  std_logic;
    clk_onfi_i : in  std_logic;
    rst_ni     : in  std_logic;

    start_i : in  std_logic;
    cle_i   : in  std_logic;
    ale_i   : in  std_logic;
    len_i   : in  natural range 0 to 65535;
    done_o  : out std_logic;

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of sync_cmd_adr_cycle_fsm is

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

  type state_type is (
    IDLE_STATE,
    LOAD_STATE,
    ALIGN_STATE,
    CAD_STATE,
    DRIVE_STATE,
    HOLD_STATE,
    GAP_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  -- Задержка от обнаруженного фронта clk_onfi до выставления DQ/CLE/ALE.
  -- Значение подобрано под фазу clk_logic/clk_onfi и задержку детектора:
  -- данные должны измениться не раньше tCAD после предыдущего фронта CLK
  -- и успеть за tCAS/tCALS до следующего фронта.
  -- При другой фазе PLL это значение нужно пересчитать.
  constant C_ALIGN_CAD_CYCLES_C : positive := 11;

  signal byte_r       : byte_t;
  signal bytes_left_r : natural range 0 to 65535;
  signal timer_r      : natural range 0 to 255;
  signal tx_ready_r   : std_logic;
  signal done_r       : std_logic;
  signal bus_r        : onfi_bus_sync_t;

  signal onfi_meta_r  : std_logic;
  signal onfi_sync_r  : std_logic;
  signal onfi_prev_r  : std_logic;
  signal onfi_tick_cmb_s : std_logic;

  signal tx_fire_cmb_s    : std_logic;
  signal timer_done_cmb_s : std_logic;
  signal last_byte_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;

begin

  tx_fire_cmb_s    <= tx_valid_i and tx_ready_r;
  timer_done_cmb_s <= '1' when timer_r = 1 else '0';
  last_byte_cmb_s  <= '1' when bytes_left_r = 1 else '0';
  zero_len_cmb_s   <= '1' when len_i = 0 else '0';
  onfi_tick_cmb_s  <= onfi_sync_r and not onfi_prev_r;

  done_o     <= done_r;
  tx_ready_o <= tx_ready_r;
  bus_o      <= bus_r;

  -- Процесс 1. Синхронизация clk_onfi и детект переднего фронта.
  onfi_edge_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      onfi_meta_r <= '0';
      onfi_sync_r <= '0';
      onfi_prev_r <= '0';
    elsif rising_edge(clk_i) then
      onfi_meta_r <= clk_onfi_i;
      onfi_sync_r <= onfi_meta_r;
      onfi_prev_r <= onfi_sync_r;
    end if;
  end process onfi_edge_process;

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
              state_r <= LOAD_STATE;
            end if;
          end if;

        when LOAD_STATE =>
          if tx_fire_cmb_s = '1' then
            state_r <= ALIGN_STATE;
          end if;

        when ALIGN_STATE =>
          if onfi_tick_cmb_s = '1' then
            state_r <= CAD_STATE;
          end if;

        when CAD_STATE =>
          if timer_done_cmb_s = '1' then
            state_r <= DRIVE_STATE;
          end if;

        when DRIVE_STATE =>
          if onfi_tick_cmb_s = '1' then
            state_r <= HOLD_STATE;
          end if;

        when HOLD_STATE =>
          if timer_done_cmb_s = '1' then
            if last_byte_cmb_s = '1' then
              state_r <= DONE_STATE;
            else
              state_r <= GAP_STATE;
            end if;
          end if;

        when GAP_STATE =>
          if timer_done_cmb_s = '1' then
            state_r <= LOAD_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 3. Захват байта.
  byte_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      byte_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if state_r = LOAD_STATE and tx_fire_cmb_s = '1' then
        byte_r <= tx_data_i;
      end if;
    end if;
  end process byte_process;

  -- Процесс 4. Счётчик оставшихся байт.
  bytes_left_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      bytes_left_r <= 0;
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' then
        bytes_left_r <= len_i;
      elsif state_r = HOLD_STATE and timer_done_cmb_s = '1' and
            bytes_left_r > 0 then
        bytes_left_r <= bytes_left_r - 1;
      end if;
    end if;
  end process bytes_left_process;

  -- Процесс 5. Счётчик HOLD и GAP.
  timer_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      timer_r <= 0;
    elsif rising_edge(clk_i) then
      case state_r is
        when ALIGN_STATE =>
          if onfi_tick_cmb_s = '1' then
            timer_r <= C_ALIGN_CAD_CYCLES_C;
          end if;

        when CAD_STATE =>
          if timer_r > 1 then
            timer_r <= timer_r - 1;
          end if;

        when DRIVE_STATE =>
          if onfi_tick_cmb_s = '1' then
            timer_r <= T_SYNC_HOLD_CYCLES_C;
          end if;

        when HOLD_STATE =>
          if timer_r = 1 then
            timer_r <= T_CAD_CYCLES_C;
          else
            timer_r <= timer_r - 1;
          end if;

        when GAP_STATE =>
          if timer_r > 1 then
            timer_r <= timer_r - 1;
          end if;

        when others =>
          timer_r <= 0;
      end case;
    end if;
  end process timer_process;

  -- Процесс 6. Готовность принять байт.
  tx_ready_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      tx_ready_r <= '0';
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0' then
        tx_ready_r <= '1';
      elsif state_r = GAP_STATE and timer_done_cmb_s = '1' then
        tx_ready_r <= '1';
      elsif state_r = LOAD_STATE and tx_fire_cmb_s = '1' then
        tx_ready_r <= '0';
      end if;
    end if;
  end process tx_ready_process;

  -- Процесс 7. Импульс завершения.
  done_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1' then
        done_r <= '1';
      elsif state_r = HOLD_STATE and timer_done_cmb_s = '1' and
            last_byte_cmb_s = '1' then
        done_r <= '1';
      end if;
    end if;
  end process done_process;

  -- Процесс 8. Формирование шины.
  bus_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      bus_r <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE | LOAD_STATE | ALIGN_STATE | CAD_STATE | GAP_STATE | DONE_STATE =>
          bus_r <= C_BUS_IDLE_C;

        when DRIVE_STATE | HOLD_STATE =>
          bus_r.cle       <= cle_i;
          bus_r.ale       <= ale_i;
          bus_r.wr        <= '1';
          bus_r.dq_out_h  <= byte_r;
          bus_r.dq_out_l  <= byte_r;
          bus_r.dq_oe     <= '1';
          bus_r.dqs_out_h <= '1';
          bus_r.dqs_out_l <= '1';
          bus_r.dqs_oe    <= '1';
      end case;
    end if;
  end process bus_process;

end architecture;
