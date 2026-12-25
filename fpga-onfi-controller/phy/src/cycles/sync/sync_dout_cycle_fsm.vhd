library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- DDR data output в ONFI Sync Mode 5 (NAND CLK 100 МГц).
-- За такт clk_i с входных DDR-регистров приходит пара байт:
-- dq_in_l_i — первый байт (от rising NAND CLK), dq_in_h_i — второй.
-- OnfiIo защёлкивает DQ на clk_logic_90, поэтому FSM видит пару через
-- пять тактов после появления DATA на пинах (tDQSCK + tAC + конвейер).
entity SyncDoutCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i  : in  std_logic;
    len_i    : in  std_logic_vector(15 downto 0);
    repeat_i : in  std_logic;
    done_o   : out std_logic;
    error_o  : out std_logic;
    bytes_done_o : out std_logic_vector(15 downto 0);

    -- Выходной поток payload: пара или одиночный байт.
    data0_o       : out byte_t;
    data1_o       : out byte_t;
    byte_valid_o  : out std_logic;
    pair_valid_o  : out std_logic;
    byte_ready_i  : in  std_logic;
    pair_ready_i  : in  std_logic;

    -- Пара DQ с DDR-входов OnfiIo.
    dq_in_h_i : in  byte_t;
    dq_in_l_i : in  byte_t;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncDoutCycleFsm is

  -- Задержка от появления DATA на пинах до первой выборки DQ:
  -- NAND выдаёт данные через tDQSCK (20 нс), DDR-регистр на clk_logic_90
  -- защёлкивает их ещё через полтакта, а FSM читает регистр на clk_logic.
  -- Один такт добавлен на регистрацию шины в bus_clock.
  constant DATA_LEAD_CYCLES_C : positive := 6;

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
    DATA_DRIVE_STATE,
    DATA_TAIL_STATE,
    END_STATE,
    RELEASE_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal timer_count_r       : std_logic_vector(7 downto 0) := (others => '0');
  signal timer_count_value_r : std_logic_vector(7 downto 0);

  -- Счётчик удержания CLE/ALE в DATA_DRIVE: сколько NAND-фронтов нужно,
  -- чтобы модель/устройство выдало запрошенное число байт.
  signal drive_count_r       : std_logic_vector(15 downto 0) := (others => '0');
  signal drive_count_value_r : std_logic_vector(15 downto 0) := (others => '0');
  signal drive_cycles_cmb_s  : std_logic_vector(15 downto 0) := (others => '0');

  signal done_flag_r        : std_logic;
  signal error_flag_r       : std_logic;
  signal bytes_done_count_r  : std_logic_vector(15 downto 0) := (others => '0');
  signal bytes_left_count_r  : std_logic_vector(15 downto 0) := (others => '0');
  signal bytes_captured_count_r : std_logic_vector(15 downto 0) := (others => '0');
  signal bus_r         : onfi_bus_sync_t;

  -- Выходной регистр и skid-буфер на один beat (пару или байт).
  signal out_valid_flag_r  : std_logic;
  signal out_pair_flag_r   : std_logic;
  signal out_data0_r  : byte_t;
  signal out_data1_r  : byte_t;
  signal skid_valid_flag_r : std_logic;
  signal skid_pair_flag_r  : std_logic;
  signal skid_data0_r : byte_t;
  signal skid_data1_r : byte_t;

  signal zero_len_cmb_s      : std_logic;
  signal timer_load_s        : std_logic;
  signal timer_done_s        : std_logic;
  signal out_taken_s         : std_logic;
  signal out_kept_s          : std_logic;
  signal skid_to_out_s       : std_logic;
  signal new_to_out_s        : std_logic;
  signal new_to_skid_s       : std_logic;
  signal capture_enable_s    : std_logic;
  signal capture_two_s       : std_logic;
  signal new_valid_s         : std_logic;
  signal new_pair_s          : std_logic;
  signal new_data0_s         : byte_t;
  signal new_data1_s         : byte_t;
  signal overflow_cmb_s      : std_logic;
  signal receiver_done_cmb_s : std_logic;
  signal data_finish_s       : std_logic;

begin

  zero_len_cmb_s <= '1' when (len_i = 0) else '0';
  timer_done_s   <= '1' when (timer_count_r = 0) else '0';

  -- Repeat Bytes: один уникальный байт на NAND-период, иначе пара байт
  -- за период; для нечётной длины последний период всё равно нужен целиком.
  drive_cycles_cmb_s <= len_i when (repeat_i = '1') else
                        ('0' & len_i(15 downto 1)) +
                        ("000000000000000" & len_i(0));

  -- Загрузка таймера по событиям переходов. Значение на следующую фазу
  -- заранее лежит в timer_count_value_r (lookahead, как в цикловых FSM).
  timer_load_s <= '1' when
      (state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') or
      (state_r = TURN_STATE and timer_done_s = '1') or
      (state_r = DATA_TAIL_STATE and timer_done_s = '1' and data_finish_s = '1') or
      (state_r = END_STATE and timer_done_s = '1')
    else '0';

  receiver_done_cmb_s <= '1' when (bytes_captured_count_r = len_i and
                                   bytes_done_count_r = len_i and
                                   out_valid_flag_r = '0' and
                                   skid_valid_flag_r = '0') else '0';
  data_finish_s <= '1' when (state_r = DATA_TAIL_STATE and
                             (receiver_done_cmb_s = '1' or
                              error_flag_r = '1' or overflow_cmb_s = '1')) else '0';

  -- Захват очередного beat после окончания стартовой задержки.
  capture_enable_s <= '1' when ((state_r = DATA_DRIVE_STATE or
                                 state_r = DATA_TAIL_STATE) and
                                timer_done_s = '1' and
                                bytes_left_count_r /= 0) else '0';
  capture_two_s    <= '1' when (capture_enable_s = '1' and
                                repeat_i = '0' and bytes_left_count_r >= 2) else '0';
  new_valid_s      <= capture_enable_s;
  new_pair_s       <= capture_two_s;
  new_data0_s      <= dq_in_l_i;
  new_data1_s      <= dq_in_h_i;

  -- Приём выходного beat: пара забирается pair_ready, байт — byte_ready.
  out_taken_s <= '1' when (out_valid_flag_r = '1' and
                           ((out_pair_flag_r = '1' and pair_ready_i = '1') or
                            (out_pair_flag_r = '0' and byte_ready_i = '1'))) else '0';

  -- Маршрутизация beat между выходным регистром и skid-буфером.
  out_kept_s    <= out_valid_flag_r and not out_taken_s;
  skid_to_out_s <= skid_valid_flag_r and not out_kept_s;
  new_to_out_s  <= new_valid_s and not out_kept_s and not skid_valid_flag_r;
  new_to_skid_s <= new_valid_s and (out_kept_s xor skid_valid_flag_r);

  -- Переполнение, если новый beat пришёл, а выход занят и skid уже полон.
  overflow_cmb_s <= '1' when (new_valid_s = '1' and out_valid_flag_r = '1' and
                              out_taken_s = '0' and skid_valid_flag_r = '1') else '0';

  done_o       <= done_flag_r;
  error_o      <= error_flag_r;
  bytes_done_o <= bytes_done_count_r;

  data0_o      <= out_data0_r;
  data1_o      <= out_data1_r;
  byte_valid_o <= out_valid_flag_r and not out_pair_flag_r;
  pair_valid_o <= out_valid_flag_r and out_pair_flag_r;
  bus_o        <= bus_r;

  -- Процесс 1. Регистр состояния автомата.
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
              state_r <= TURN_STATE;
            end if;
          end if;

        when TURN_STATE =>
          if (timer_done_s = '1') then
            state_r <= DATA_DRIVE_STATE;
          end if;

        when DATA_DRIVE_STATE =>
          if (drive_count_r = 0) then
            state_r <= DATA_TAIL_STATE;
          end if;

        when DATA_TAIL_STATE =>
          if (data_finish_s = '1') then
            state_r <= END_STATE;
          end if;

        when END_STATE =>
          if (timer_done_s = '1') then
            state_r <= RELEASE_STATE;
          end if;

        when RELEASE_STATE =>
          if (timer_done_s = '1') then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Таймер фаз TURN/DATA-lead/END/RELEASE.
  timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      timer_count_r       <= (others => '0');
      timer_count_value_r <= conv_std_logic_vector(T_DQSD_CYCLES_C - 1,
                                                   timer_count_value_r'length);
    elsif rising_edge(clk_i) then
      if (timer_count_r = 0) then
        if (timer_load_s = '1') then
          timer_count_r <= timer_count_value_r;
        end if;
      else
        timer_count_r <= timer_count_r - 1;
      end if;

      if (state_r = IDLE_STATE) then
        timer_count_value_r <= conv_std_logic_vector(T_DQSD_CYCLES_C - 1,
                                                     timer_count_value_r'length);
      elsif (state_r = TURN_STATE) then
        timer_count_value_r <= conv_std_logic_vector(DATA_LEAD_CYCLES_C - 1,
                                                     timer_count_value_r'length);
      elsif (state_r = DATA_DRIVE_STATE or state_r = DATA_TAIL_STATE) then
        timer_count_value_r <= conv_std_logic_vector(T_CKWR_PERIODS_C - 1,
                                                     timer_count_value_r'length);
      elsif (state_r = END_STATE) then
        timer_count_value_r <= conv_std_logic_vector(T_DQSHZ_CYCLES_C - 1,
                                                     timer_count_value_r'length);
      else
        timer_count_value_r <= (others => '0');
      end if;
    end if;
  end process timer_clock;

  -- Процесс 2a. Счётчик удержания шины DATA.
  drive_counter_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      drive_count_r       <= (others => '0');
      drive_count_value_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = TURN_STATE) then
        drive_count_value_r <= drive_cycles_cmb_s - 1;
      end if;

      if (state_r = TURN_STATE and timer_done_s = '1') then
        drive_count_r <= drive_count_value_r;
      elsif (state_r = DATA_DRIVE_STATE and drive_count_r /= 0) then
        drive_count_r <= drive_count_r - 1;
      end if;
    end if;
  end process drive_counter_clock;

  -- Процесс 3. Счётчики захваченных и оставшихся байт.
  bytes_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_count_r     <= (others => '0');
      bytes_captured_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_count_r     <= len_i;
        bytes_captured_count_r <= (others => '0');
      elsif (capture_enable_s = '1') then
        if (capture_two_s = '1') then
          bytes_left_count_r     <= bytes_left_count_r - 2;
          bytes_captured_count_r <= bytes_captured_count_r + 2;
        else
          bytes_left_count_r     <= bytes_left_count_r - 1;
          bytes_captured_count_r <= bytes_captured_count_r + 1;
        end if;
      end if;
    end if;
  end process bytes_clock;

  -- Процесс 4. Выходной регистр и skid-буфер на один beat.
  rd_byte_buffer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      out_valid_flag_r  <= '0';
      out_pair_flag_r   <= '0';
      out_data0_r       <= (others => '0');
      out_data1_r       <= (others => '0');
      skid_valid_flag_r <= '0';
      skid_pair_flag_r  <= '0';
      skid_data0_r      <= (others => '0');
      skid_data1_r      <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        out_valid_flag_r  <= '0';
        out_pair_flag_r   <= '0';
        out_data0_r       <= (others => '0');
        out_data1_r       <= (others => '0');
        skid_valid_flag_r <= '0';
        skid_pair_flag_r  <= '0';
        skid_data0_r      <= (others => '0');
        skid_data1_r      <= (others => '0');
      else
        if (out_kept_s = '1' or skid_valid_flag_r = '1' or
            new_valid_s = '1') then
          out_valid_flag_r <= '1';
        else
          out_valid_flag_r <= '0';
        end if;

        if (skid_to_out_s = '1') then
          out_pair_flag_r <= skid_pair_flag_r;
          out_data0_r     <= skid_data0_r;
          out_data1_r     <= skid_data1_r;
        elsif (new_to_out_s = '1') then
          out_pair_flag_r <= new_pair_s;
          out_data0_r     <= new_data0_s;
          out_data1_r     <= new_data1_s;
        else
          out_pair_flag_r <= out_pair_flag_r;
          out_data0_r     <= out_data0_r;
          out_data1_r     <= out_data1_r;
        end if;

        if ((skid_valid_flag_r = '1' and out_kept_s = '1') or
            new_to_skid_s = '1') then
          skid_valid_flag_r <= '1';
        else
          skid_valid_flag_r <= '0';
        end if;

        if (new_to_skid_s = '1') then
          skid_pair_flag_r <= new_pair_s;
          skid_data0_r     <= new_data0_s;
          skid_data1_r     <= new_data1_s;
        else
          skid_pair_flag_r <= skid_pair_flag_r;
          skid_data0_r     <= skid_data0_r;
          skid_data1_r     <= skid_data1_r;
        end if;
      end if;
    end if;
  end process rd_byte_buffer_clock;

  -- Процесс 5. Счётчик байт, реально переданных downstream.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_done_count_r <= (others => '0');
      elsif (out_taken_s = '1') then
        if (out_pair_flag_r = '1') then
          bytes_done_count_r <= bytes_done_count_r + 2;
        else
          bytes_done_count_r <= bytes_done_count_r + 1;
        end if;
      end if;
    end if;
  end process bytes_done_clock;

  -- Процесс 6. Признак ошибки переполнения буфера.
  error_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      error_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        error_flag_r <= '0';
      elsif (overflow_cmb_s = '1') then
        error_flag_r <= '1';
      end if;
    end if;
  end process error_clock;

  -- Процесс 7. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if ((state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
          (state_r = RELEASE_STATE and timer_done_s = '1')) then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process done_clock;

  -- Процесс 8. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_r <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      if (state_r = DATA_DRIVE_STATE) then
        bus_r.cle <= '1';
      else
        bus_r.cle <= '0';
      end if;

      if (state_r = DATA_DRIVE_STATE) then
        bus_r.ale <= '1';
      else
        bus_r.ale <= '0';
      end if;

      if (state_r = TURN_STATE or state_r = DATA_DRIVE_STATE or
          state_r = DATA_TAIL_STATE or state_r = END_STATE) then
        bus_r.wr <= '0';
      else
        bus_r.wr <= '1';
      end if;

      --bus_r.dq_out_h  <= x"FF";
      --bus_r.dq_out_l  <= x"FF";
      --bus_r.dq_oe     <= '0';
      --bus_r.dqs_out_h <= '0';
      --bus_r.dqs_out_l <= '0';
      --bus_r.dqs_oe    <= '0';
    end if;
  end process bus_clock;

end architecture;
