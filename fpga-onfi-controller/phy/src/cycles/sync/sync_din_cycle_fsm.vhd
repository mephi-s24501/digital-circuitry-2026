library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity sync_din_cycle_fsm is
  port (
    clk_i      : in  std_logic;
    clk_onfi_i : in  std_logic;
    rst_ni     : in  std_logic;

    start_i  : in  std_logic;
    len_i    : in  natural range 0 to 65535;
    repeat_i : in  std_logic;
    done_o   : out std_logic;

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of sync_din_cycle_fsm is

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

  type state_type is (
    IDLE_STATE,
    ALIGN1_STATE,
    ALIGN2_STATE,
    DATA_STATE,
    POSTAMBLE_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  signal bytes_left_r : natural range 0 to 65535;
  signal tail_cnt_r   : natural range 0 to 3;
  signal post_cnt_r   : natural range 0 to 15;
  signal done_r       : std_logic;

  signal dq_h_r : byte_t;
  signal dq_l_r : byte_t;
  signal dq_h_pending_r       : byte_t;
  signal dq_h_pending_valid_r : std_logic;

  signal onfi_meta_r : std_logic;
  signal onfi_sync_r : std_logic;
  signal onfi_sync_d_r : std_logic;
  signal onfi_prev_r : std_logic;
  signal onfi_rise_tick_cmb_s : std_logic;
  signal onfi_fall_tick_cmb_s : std_logic;

  signal next_byte_r : byte_t;

  signal need_l_cmb_s          : std_logic;
  signal need_h_cmb_s          : std_logic;
  signal need_rep_first_cmb_s  : std_logic;
  signal need_rep_next_cmb_s   : std_logic;
  signal need_rep_copy_cmb_s   : std_logic;
  signal fetch_l_cmb_s         : std_logic;
  signal fetch_h_cmb_s         : std_logic;
  signal fetch_rep_first_cmb_s : std_logic;
  signal fetch_rep_next_cmb_s  : std_logic;

  signal last_fetch_cmb_s : std_logic;
  signal post_last_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;

begin

  -- Доп. такт синхронизации нужен для 200/20 МГц: при выравнивании фронтов
  -- clk_logic/clk_onfi и сдвиге clk_onfi_90 +90° тик не должен приходиться
  -- между rising clk_onfi и rising clk_onfi_90, иначе DQS стартует на цикл раньше DQ.
  onfi_rise_tick_cmb_s <= onfi_sync_d_r and not onfi_prev_r;
  onfi_fall_tick_cmb_s <= (not onfi_sync_d_r) and onfi_prev_r;

  post_last_cmb_s <= '1' when post_cnt_r = 1 else '0';
  zero_len_cmb_s  <= '1' when len_i = 0 else '0';

  -- Обычный DDR:
  --   D0/D2 -> dq_out_l (на падении CLK),
  --   D1/D3 -> dq_out_h (на фронте CLK).
  need_l_cmb_s <= '1' when
      ((state_r = ALIGN2_STATE and onfi_rise_tick_cmb_s = '1') or
       (state_r = DATA_STATE and onfi_rise_tick_cmb_s = '1'))
      and repeat_i = '0' and bytes_left_r > 0
      else '0';

  need_h_cmb_s <= '1' when
      state_r = DATA_STATE and onfi_fall_tick_cmb_s = '1' and
      repeat_i = '0' and bytes_left_r > 0
      else '0';

  -- Repeat Bytes:
  --   первый байт после B кладём сразу в h/l,
  --   следующие — h сразу, l копируем на падении CLK.
  need_rep_first_cmb_s <= '1' when
      state_r = ALIGN2_STATE and onfi_rise_tick_cmb_s = '1' and
      repeat_i = '1' and bytes_left_r > 0 else '0';

  need_rep_next_cmb_s <= '1' when
      state_r = DATA_STATE and onfi_rise_tick_cmb_s = '1' and
      repeat_i = '1' and bytes_left_r > 0 else '0';

  need_rep_copy_cmb_s <= '1' when
      state_r = DATA_STATE and onfi_fall_tick_cmb_s = '1' and
      repeat_i = '1' else '0';

  fetch_l_cmb_s         <= need_l_cmb_s and tx_valid_i;
  fetch_h_cmb_s         <= need_h_cmb_s and tx_valid_i;
  fetch_rep_first_cmb_s <= need_rep_first_cmb_s and tx_valid_i;
  fetch_rep_next_cmb_s  <= need_rep_next_cmb_s and tx_valid_i;

  last_fetch_cmb_s <= '1' when
      (fetch_l_cmb_s = '1' or fetch_h_cmb_s = '1' or
       fetch_rep_first_cmb_s = '1' or fetch_rep_next_cmb_s = '1')
      and bytes_left_r = 1 else '0';

  tx_ready_o <= '1' when need_l_cmb_s = '1' or need_h_cmb_s = '1' or
                         need_rep_first_cmb_s = '1' or
                         need_rep_next_cmb_s = '1' else '0';
  done_o     <= done_r;

  -- Процесс 1. Синхронизация clk_onfi и детект фронтов.
  onfi_edge_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      onfi_meta_r <= '0';
      onfi_sync_r <= '0';
      onfi_sync_d_r <= '0';
      onfi_prev_r <= '0';
    elsif rising_edge(clk_i) then
      onfi_meta_r <= clk_onfi_i;
      onfi_sync_r <= onfi_meta_r;
      onfi_sync_d_r <= onfi_sync_r;
      onfi_prev_r <= onfi_sync_d_r;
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
              state_r <= ALIGN1_STATE;
            end if;
          end if;

        when ALIGN1_STATE =>
          if onfi_rise_tick_cmb_s = '1' then
            state_r <= ALIGN2_STATE;
          end if;

        when ALIGN2_STATE =>
          if onfi_rise_tick_cmb_s = '1' then
            state_r <= DATA_STATE;
          end if;

        when DATA_STATE =>
          if onfi_fall_tick_cmb_s = '1' and tail_cnt_r = 1 then
            state_r <= POSTAMBLE_STATE;
          end if;

        when POSTAMBLE_STATE =>
          if onfi_fall_tick_cmb_s = '1' and post_last_cmb_s = '1' then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 3. Счётчик оставшихся уникальных байт.
  bytes_left_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      bytes_left_r <= 0;
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' then
        bytes_left_r <= len_i;
      elsif (fetch_l_cmb_s = '1' or fetch_h_cmb_s = '1' or
             fetch_rep_first_cmb_s = '1' or
             fetch_rep_next_cmb_s = '1') and bytes_left_r > 0 then
        bytes_left_r <= bytes_left_r - 1;
      end if;
    end if;
  end process bytes_left_process;

  -- Процесс 4. Хвост после последнего байта.
  --   normal: 1 fall tick, repeat: 2 fall ticks.
  tail_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      tail_cnt_r <= 0;
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' then
        tail_cnt_r <= 0;
      elsif last_fetch_cmb_s = '1' then
        if repeat_i = '1' then
          tail_cnt_r <= 2;
        else
          tail_cnt_r <= 1;
        end if;
      elsif onfi_fall_tick_cmb_s = '1' and state_r = DATA_STATE and
            tail_cnt_r > 1 then
        tail_cnt_r <= tail_cnt_r - 1;
      end if;
    end if;
  end process tail_process;

  -- Процесс 5. Счётчик постамбулы.
  post_count_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      post_cnt_r <= 0;
    elsif rising_edge(clk_i) then
      if state_r = DATA_STATE and onfi_fall_tick_cmb_s = '1' and
         tail_cnt_r = 1 then
        post_cnt_r <= T_WPST_PERIODS_C;
      elsif state_r = POSTAMBLE_STATE and onfi_fall_tick_cmb_s = '1' and
            post_cnt_r > 1 then
        post_cnt_r <= post_cnt_r - 1;
      end if;
    end if;
  end process post_count_process;

  -- Процесс 6. Захват DQ.
  dq_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      dq_h_r               <= (others => '0');
      dq_l_r               <= (others => '0');
      next_byte_r          <= (others => '0');
      dq_h_pending_r       <= (others => '0');
      dq_h_pending_valid_r <= '0';
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' then
        dq_h_pending_valid_r <= '0';
      end if;

      if fetch_rep_first_cmb_s = '1' then
        dq_h_r      <= tx_data_i;
        dq_l_r      <= tx_data_i;
        next_byte_r <= tx_data_i;
      elsif fetch_rep_next_cmb_s = '1' then
        dq_h_r      <= tx_data_i;
        next_byte_r <= tx_data_i;
      elsif fetch_l_cmb_s = '1' then
        dq_l_r <= tx_data_i;
      end if;

      -- Обычный DDR: нечётный байт приходит на fall_tick, но outclock
      -- ALTDDIO сэмплирует h/l одновременно на следующем rising_edge
      -- clk_onfi. Держим его в pending и выдаём на rise_tick, чтобы он
      -- попал в тот же clk_onfi-период, что и следующий чётный байт.
      if fetch_h_cmb_s = '1' then
        dq_h_pending_r       <= tx_data_i;
        dq_h_pending_valid_r <= '1';
      elsif state_r /= IDLE_STATE and onfi_rise_tick_cmb_s = '1' and
            dq_h_pending_valid_r = '1' then
        dq_h_r               <= dq_h_pending_r;
        dq_h_pending_valid_r <= '0';
      end if;

      if need_rep_copy_cmb_s = '1' then
        dq_l_r <= next_byte_r;
      end if;
    end if;
  end process dq_process;

  -- Процесс 7. Импульс завершения.
  done_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1' then
        done_r <= '1';
      elsif state_r = POSTAMBLE_STATE and onfi_fall_tick_cmb_s = '1' and
            post_last_cmb_s = '1' then
        done_r <= '1';
      end if;
    end if;
  end process done_process;

  -- Процесс 8. Формирование шины.
  -- Комбинационно, чтобы DQ/DQS менялись сразу после tick, без лишнего такта.
  bus_process : process (state_r, dq_h_r, dq_l_r)
  begin
    bus_o <= C_BUS_IDLE_C;

    case state_r is
      when ALIGN1_STATE | ALIGN2_STATE =>
        -- Преамбула: CLE/ALE ещё 0; они поднимутся в DATA_STATE,
        -- чтобы первый rising clk_onfi с CLE=ALE=1 был точкой отсчёта tDQSS.
        bus_o.cle       <= '0';
        bus_o.ale       <= '0';
        bus_o.wr        <= '1';
        bus_o.dq_out_h  <= dq_h_r;
        bus_o.dq_out_l  <= dq_l_r;
        bus_o.dq_oe     <= '1';
        bus_o.dqs_out_h <= '0';
        bus_o.dqs_out_l <= '0';
        bus_o.dqs_oe    <= '1';

      -- Figure 30: CLE/ALE снимаются к концу data state, постамбула
      -- продолжается уже в idle-состоянии шины.
      when POSTAMBLE_STATE =>
        bus_o.cle       <= '0';
        bus_o.ale       <= '0';
        bus_o.wr        <= '1';
        bus_o.dq_out_h  <= dq_h_r;
        bus_o.dq_out_l  <= dq_l_r;
        bus_o.dq_oe     <= '1';
        bus_o.dqs_out_h <= '0';
        bus_o.dqs_out_l <= '0';
        bus_o.dqs_oe    <= '1';

      when DATA_STATE =>
        bus_o.cle       <= '1';
        bus_o.ale       <= '1';
        bus_o.wr        <= '1';
        bus_o.dq_out_h  <= dq_h_r;
        bus_o.dq_out_l  <= dq_l_r;
        bus_o.dq_oe     <= '1';
        bus_o.dqs_out_h <= '0';
        bus_o.dqs_out_l <= '1';
        bus_o.dqs_oe    <= '1';

      when others =>
        null;
    end case;
  end process bus_process;

end architecture;
