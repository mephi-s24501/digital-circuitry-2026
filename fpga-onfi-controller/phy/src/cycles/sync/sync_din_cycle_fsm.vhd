library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity SyncDinCycleFsm is
  port (
    clk_i      : in  std_logic;
    clk_onfi_i : in  std_logic;
    rst_ni     : in  std_logic;

    start_i  : in  std_logic;
    len_i    : in  std_logic_vector(15 downto 0);
    repeat_i : in  std_logic;
    done_o   : out std_logic;
    error_o  : out std_logic;

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncDinCycleFsm is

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
    ALIGN1_STATE,
    ALIGN2_STATE,
    DATA_STATE,
    POSTAMBLE_STATE,
    DONE_STATE
  );
  signal state_s : fsm_t;

  signal bytes_left_s : std_logic_vector(16 downto 0) := (others => '0');
  signal tail_cnt_s   : std_logic_vector(1 downto 0) := (others => '0');
  signal post_cnt_s   : std_logic_vector(3 downto 0) := (others => '0');
  signal done_s       : std_logic;
  signal error_s      : std_logic;

  signal dq_h_s : byte_t;
  signal dq_l_s : byte_t;
  signal repeat_hold_s        : byte_t;
  signal repeat_hold_valid_s  : std_logic;
  signal dq_h_pending_s       : byte_t;
  signal dq_h_pending_valid_s : std_logic;

  signal onfi_meta_s   : std_logic;
  signal onfi_sync_s   : std_logic;
  signal onfi_sync_d_s : std_logic;
  signal onfi_prev_s   : std_logic;
  signal onfi_rise_tick_cmb_s : std_logic;
  signal onfi_fall_tick_cmb_s : std_logic;

  signal wire_len_cmb_s : std_logic_vector(16 downto 0) := (others => '0');

  signal need_l_cmb_s    : std_logic;
  signal need_h_cmb_s    : std_logic;
  signal fetch_l_cmb_s   : std_logic;
  signal fetch_h_cmb_s   : std_logic;

  signal last_fetch_cmb_s : std_logic;
  signal post_last_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;
  signal data_missing_cmb_s : std_logic;

begin

  -- Доп. такт синхронизации нужен для 100/10 МГц: тик детектируется
  -- с задержкой и не должен приходиться между фронтами NAND CLK и
  -- опорной фазы DQS, иначе DQS стартует на цикл раньше DQ.
  onfi_rise_tick_cmb_s <= onfi_sync_d_s and not onfi_prev_s;
  onfi_fall_tick_cmb_s <= (not onfi_sync_d_s) and onfi_prev_s;

  post_last_cmb_s <= '1' when (post_cnt_s = 1) else '0';
  zero_len_cmb_s  <= '1' when (len_i = 0) else '0';
  wire_len_cmb_s  <= (len_i & '0') when repeat_i = '1' else ('0' & len_i);

  -- DDR-поток по полутактам CLK:
  --   чётные слоты (D0/D2/...) -> dq_out_l (падение CLK),
  --   нечётные (D1/D3/...)      -> dq_out_h (фронт CLK).
  -- Repeat Bytes разворачиваются в поток из двух копий каждого байта:
  -- чётный слот берёт новый байт из потока, нечётный повторяет его.
  need_l_cmb_s <= '1' when
      ((state_s = ALIGN2_STATE and onfi_rise_tick_cmb_s = '1') or
       (state_s = DATA_STATE and onfi_rise_tick_cmb_s = '1'))
      and bytes_left_s > 0
      else '0';

  need_h_cmb_s <= '1' when
      state_s = DATA_STATE and onfi_fall_tick_cmb_s = '1' and
      bytes_left_s > 0
      else '0';

  fetch_l_cmb_s <= need_l_cmb_s and tx_valid_i;
  fetch_h_cmb_s <= '1' when need_h_cmb_s = '1' and
      ((repeat_i = '0' and tx_valid_i = '1') or
       (repeat_i = '1' and repeat_hold_valid_s = '1')) else '0';

  -- В DATA пропажа байта на нужном слоте — нарушение контракта потока.
  -- В ALIGN2 отсутствие tx_valid просто удерживает DQS в преамбуле.
  data_missing_cmb_s <= '1' when state_s = DATA_STATE and bytes_left_s > 0 and
      ((onfi_rise_tick_cmb_s = '1' and tx_valid_i = '0') or
       (onfi_fall_tick_cmb_s = '1' and
        ((repeat_i = '0' and tx_valid_i = '0') or
         (repeat_i = '1' and repeat_hold_valid_s = '0')))) else '0';

  last_fetch_cmb_s <= '1' when
      (fetch_l_cmb_s = '1' or fetch_h_cmb_s = '1') and
      bytes_left_s = 1 else '0';

  -- В Repeat Bytes новый байт запрашивается только на чётном слоте.
  tx_ready_o <= '1' when need_l_cmb_s = '1' or
                         (need_h_cmb_s = '1' and repeat_i = '0') else '0';
  done_o     <= done_s;
  error_o    <= error_s;

  -- Процесс 1. Синхронизация clk_onfi и детект фронтов.
  onfi_edge_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      onfi_meta_s <= '0';
      onfi_sync_s <= '0';
      onfi_sync_d_s <= '0';
      onfi_prev_s <= '0';
    elsif rising_edge(clk_i) then
      onfi_meta_s <= clk_onfi_i;
      onfi_sync_s <= onfi_meta_s;
      onfi_sync_d_s <= onfi_sync_s;
      onfi_prev_s <= onfi_sync_d_s;
    end if;
  end process onfi_edge_clock;

  -- Процесс 2. Регистр состояния автомата.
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
            state_s <= ALIGN1_STATE;
          end if;
        end if;

      elsif (state_s = ALIGN1_STATE) then
        if (onfi_rise_tick_cmb_s = '1') then
          state_s <= ALIGN2_STATE;
        end if;

      elsif (state_s = ALIGN2_STATE) then
        if (onfi_rise_tick_cmb_s = '1' and fetch_l_cmb_s = '1') then
          state_s <= DATA_STATE;
        end if;

      elsif (state_s = DATA_STATE) then
        if (onfi_fall_tick_cmb_s = '1' and tail_cnt_s = 1) then
          state_s <= POSTAMBLE_STATE;
        elsif (error_s = '1' or data_missing_cmb_s = '1') then
          state_s <= POSTAMBLE_STATE;
        end if;

      elsif (state_s = POSTAMBLE_STATE) then
        if (onfi_fall_tick_cmb_s = '1' and post_last_cmb_s = '1') then
          state_s <= DONE_STATE;
        end if;

      elsif (state_s = DONE_STATE) then
        state_s <= IDLE_STATE;
      end if;
    end if;
  end process fsm;

  -- Процесс 3. Счётчик оставшихся слотов DDR (с учётом Repeat Bytes).
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        bytes_left_s <= wire_len_cmb_s;
      elsif (fetch_l_cmb_s = '1' or fetch_h_cmb_s = '1') and bytes_left_s > 0 then
        bytes_left_s <= bytes_left_s - 1;
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 4. Хвост после последнего слота: 1 fall tick.
  tail_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      tail_cnt_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        tail_cnt_s <= (others => '0');
      elsif (last_fetch_cmb_s = '1') then
        tail_cnt_s <= conv_std_logic_vector(1, tail_cnt_s'length);
      end if;
    end if;
  end process tail_clock;

  -- Процесс 5. Счётчик постамбулы.
  post_count_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      post_cnt_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = DATA_STATE and onfi_fall_tick_cmb_s = '1' and
          tail_cnt_s = 1) then
        post_cnt_s <= conv_std_logic_vector(T_WPST_PERIODS_C, post_cnt_s'length);
      elsif (state_s = DATA_STATE and
             (data_missing_cmb_s = '1' or error_s = '1')) then
        post_cnt_s <= conv_std_logic_vector(T_WPST_PERIODS_C, post_cnt_s'length);
      elsif (state_s = POSTAMBLE_STATE and onfi_fall_tick_cmb_s = '1' and
             post_cnt_s > 1) then
        post_cnt_s <= post_cnt_s - 1;
      end if;
    end if;
  end process post_count_clock;

  -- Процесс 6. Захват DQ: младший байт слота.
  dq_l_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dq_l_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (fetch_l_cmb_s = '1') then
        dq_l_s <= tx_data_i;
      end if;
    end if;
  end process dq_l_clock;

  -- Процесс 7. Захват DQ: повтор текущего байта для Repeat Bytes.
  repeat_hold_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      repeat_hold_s       <= (others => '0');
      repeat_hold_valid_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        repeat_hold_s       <= (others => '0');
        repeat_hold_valid_s <= '0';
      elsif (fetch_l_cmb_s = '1' and repeat_i = '1') then
        repeat_hold_s       <= tx_data_i;
        repeat_hold_valid_s <= '1';
      end if;
    end if;
  end process repeat_hold_clock;

  -- Процесс 8. Захват DQ: нечётный байт приходит на fall_tick, но outclock
  -- ALTDDIO сэмплирует h/l на фронтах clk_onfi. Держим его в pending и
  -- выдаём на rise_tick, чтобы он попал в нужный период clk_onfi.
  dq_h_pending_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dq_h_pending_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (fetch_h_cmb_s = '1') then
        if (repeat_i = '1') then
          dq_h_pending_s <= repeat_hold_s;
        else
          dq_h_pending_s <= tx_data_i;
        end if;
      end if;
    end if;
  end process dq_h_pending_clock;

  dq_h_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dq_h_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s /= IDLE_STATE and onfi_rise_tick_cmb_s = '1' and
          dq_h_pending_valid_s = '1' and fetch_h_cmb_s /= '1') then
        dq_h_s <= dq_h_pending_s;
      end if;
    end if;
  end process dq_h_clock;

  dq_h_pending_valid_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dq_h_pending_valid_s <= '0';
    elsif rising_edge(clk_i) then
      if (fetch_h_cmb_s = '1') then
        dq_h_pending_valid_s <= '1';
      elsif (state_s /= IDLE_STATE and onfi_rise_tick_cmb_s = '1' and
             dq_h_pending_valid_s = '1') then
        dq_h_pending_valid_s <= '0';
      elsif (state_s = IDLE_STATE and start_i = '1') then
        dq_h_pending_valid_s <= '0';
      end if;
    end if;
  end process dq_h_pending_valid_clock;

  -- Процесс 9. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      done_s <= '0';
      if (state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') then
        done_s <= '1';
      elsif (state_s = POSTAMBLE_STATE and onfi_fall_tick_cmb_s = '1' and
             post_last_cmb_s = '1') then
        done_s <= '1';
      end if;
    end if;
  end process done_clock;

  -- Процесс 10. Признак ошибки: пропажа tx_valid в DATA.
  error_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      error_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        error_s <= '0';
      elsif (state_s = DATA_STATE and data_missing_cmb_s = '1') then
        error_s <= '1';
      end if;
    end if;
  end process error_clock;

  -- Процесс 11. Формирование шины.
  -- Комбинационно, чтобы DQ/DQS менялись сразу после tick, без лишнего такта.
  bus_comb : process (state_s, dq_h_s, dq_l_s)
  begin
    bus_o <= C_BUS_IDLE_C;

    if (state_s = ALIGN1_STATE or state_s = ALIGN2_STATE or
        state_s = POSTAMBLE_STATE) then
      -- Преамбула/постамбула: CLE/ALE сняты; DQS удерживается нулём.
      bus_o.cle       <= '0';
      bus_o.ale       <= '0';
      bus_o.wr        <= '1';
      bus_o.dq_out_h  <= dq_h_s;
      bus_o.dq_out_l  <= dq_l_s;
      bus_o.dq_oe     <= '1';
      bus_o.dqs_out_h <= '0';
      bus_o.dqs_out_l <= '0';
      bus_o.dqs_oe    <= '1';

    elsif (state_s = DATA_STATE) then
      bus_o.cle       <= '1';
      bus_o.ale       <= '1';
      bus_o.wr        <= '1';
      bus_o.dq_out_h  <= dq_h_s;
      bus_o.dq_out_l  <= dq_l_s;
      bus_o.dq_oe     <= '1';
      bus_o.dqs_out_h <= '0';
      bus_o.dqs_out_l <= '1';
      bus_o.dqs_oe    <= '1';
    end if;
  end process bus_comb;

end architecture;
