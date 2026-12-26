library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- DDR data input в ONFI Sync Mode 5 (NAND CLK 100 МГц).
-- За один такт clk_i выдаётся пара байт dq_out_h/dq_out_l. OnfiIo
-- регистрирует её и выдаёт на пины в следующем такте; DQS формируется
-- со сдвигом +90° относительно DQ.
-- Для Repeat Bytes и последнего непарного байта используется одиночный
-- байт, который дублируется в оба полутакта.
entity SyncDinCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i  : in  std_logic;
    len_i    : in  std_logic_vector(15 downto 0);
    repeat_i : in  std_logic;
    done_o   : out std_logic;
    error_o  : out std_logic;

    -- Поток payload: data0/data1 — очередные байты, byte_valid — есть хотя
    -- бы один, pair_valid — есть два; ready взаимно исключающие.
    data0_i      : in  byte_t;
    data1_i      : in  byte_t;
    byte_valid_i : in  std_logic;
    pair_valid_i : in  std_logic;
    byte_ready_o : out std_logic;
    pair_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncDinCycleFsm is

  -- Один такт POST нужен, потому что пара ещё проходит выходной конвейер
  -- OnfiIo, а tWPST >= 1.5 tCK должен удерживать DQS низким уже после неё.
  constant POST_CYCLES_C : positive := T_WPST_PERIODS_C + 1;

  type fsm_t is (
    IDLE_STATE,
    WAIT_STATE,
    START_STATE,
    DATA_STATE,
    POST_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal dq_out_h_r : byte_t;
  signal dq_out_l_r : byte_t;
  signal bus_cle_r      : std_logic;
  signal bus_ale_r      : std_logic;
  signal bus_dq_out_h_r : byte_t;
  signal bus_dq_out_l_r : byte_t;
  signal bus_dq_oe_r    : std_logic;
  signal bus_dqs_out_h_r : std_logic;
  signal bus_dqs_oe_r   : std_logic;

  signal bytes_left_count_r       : std_logic_vector(15 downto 0);
  signal last_cycle_flag_r       : std_logic;
  signal done_flag_r             : std_logic;
  signal error_flag_r            : std_logic;
  signal post_count_r       : std_logic_vector(3 downto 0);

  signal source_ready_s : std_logic;
  signal pick_pair_s    : std_logic;
  signal pick_byte_s    : std_logic;
  signal byte_ready_s   : std_logic;
  signal pair_ready_s   : std_logic;
  signal pair_fire_s    : std_logic;
  signal byte_fire_s    : std_logic;
  signal load_s         : std_logic;
  signal load_h_s       : byte_t;
  signal load_l_s       : byte_t;
  signal consume_two_s  : std_logic;
  signal data_missing_s : std_logic;
  signal data_finish_s  : std_logic;
  signal zero_len_cmb_s : std_logic;
  signal post_done_s    : std_logic;

begin

  -- выбор пары или одиночного байта для очередного DDR-такта
  pick_pair_s <= '1' when (repeat_i = '0' and bytes_left_count_r >= 2) else '0';
  pick_byte_s <= '1' when (repeat_i = '1' or bytes_left_count_r = 1) else '0';

  source_ready_s <= '1' when (state_r = WAIT_STATE or
                              (state_r = DATA_STATE and last_cycle_flag_r = '0'))
                    else '0';
  pair_ready_s <= source_ready_s and pick_pair_s;
  byte_ready_s <= source_ready_s and pick_byte_s;

  pair_fire_s <= pair_ready_s and pair_valid_i;
  byte_fire_s <= byte_ready_s and byte_valid_i;
  load_s      <= pair_fire_s or byte_fire_s;

  load_h_s       <= data0_i;
  load_l_s       <= data1_i when (pair_fire_s = '1') else data0_i;
  consume_two_s  <= pair_fire_s;

  data_missing_s <= '1' when (state_r = DATA_STATE and last_cycle_flag_r = '0' and
                              source_ready_s = '1' and load_s = '0') else '0';
  data_finish_s  <= '1' when (state_r = DATA_STATE and
                              (last_cycle_flag_r = '1' or data_missing_s = '1')) else '0';

  zero_len_cmb_s <= '1' when (len_i = 0) else '0';
  post_done_s    <= '1' when (post_count_r = 0) else '0';

  byte_ready_o <= byte_ready_s;
  pair_ready_o <= pair_ready_s;
  done_o       <= done_flag_r;
  error_o      <= error_flag_r;
  bus_o.cle       <= bus_cle_r;
  bus_o.ale       <= bus_ale_r;
  bus_o.wr        <= '1';
  bus_o.dq_out_h  <= bus_dq_out_h_r;
  bus_o.dq_out_l  <= bus_dq_out_l_r;
  bus_o.dq_oe     <= bus_dq_oe_r;
  bus_o.dqs_out_h <= bus_dqs_out_h_r;
  bus_o.dqs_out_l <= '0';
  bus_o.dqs_oe    <= bus_dqs_oe_r;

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
              state_r <= WAIT_STATE;
            end if;
          end if;

        when WAIT_STATE =>
          if (load_s = '1') then
            state_r <= START_STATE;
          end if;

        when START_STATE =>
          state_r <= DATA_STATE;

        when DATA_STATE =>
          if (data_finish_s = '1') then
            state_r <= POST_STATE;
          end if;

        when POST_STATE =>
          if (post_done_s = '1') then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Захват пары/байта и счётчик оставшихся байт.
  data_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      dq_out_h_r  <= (others => '0');
      dq_out_l_r  <= (others => '0');
      bytes_left_count_r <= (others => '0');
      last_cycle_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_count_r <= len_i;
      elsif (load_s = '1') then
        if (consume_two_s = '1') then
          bytes_left_count_r <= bytes_left_count_r - 2;
        else
          bytes_left_count_r <= bytes_left_count_r - 1;
        end if;
      end if;

      if (state_r = IDLE_STATE and start_i = '1') then
        last_cycle_flag_r <= '0';
      elsif (load_s = '1') then
        if (consume_two_s = '1') then
          if (bytes_left_count_r <= 2) then
            last_cycle_flag_r <= '1';
          else
            last_cycle_flag_r <= '0';
          end if;
        else
          if (bytes_left_count_r <= 1) then
            last_cycle_flag_r <= '1';
          else
            last_cycle_flag_r <= '0';
          end if;
        end if;
      end if;

      if (load_s = '1') then
        dq_out_h_r <= load_h_s;
      end if;

      if (load_s = '1') then
        dq_out_l_r <= load_l_s;
      end if;
    end if;
  end process data_clock;

  -- Процесс 3. Таймер постамбулы.
  post_timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      post_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (post_count_r = 0) then
        if (data_finish_s = '1') then
          post_count_r <= conv_std_logic_vector(POST_CYCLES_C - 1,
                                                post_count_r'length);
        end if;
      else
        post_count_r <= post_count_r - 1;
      end if;
    end if;
  end process post_timer_clock;

  -- Процесс 4. Импульс завершения и признак ошибки.
  status_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r  <= '0';
      error_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        error_flag_r <= '0';
      elsif (data_missing_s = '1') then
        error_flag_r <= '1';
      end if;

      if ((state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
          (state_r = POST_STATE and post_done_s = '1')) then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process status_clock;

  -- Процесс 5. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_cle_r       <= '0';
      bus_ale_r       <= '0';
      bus_dq_out_h_r  <= x"FF";
      bus_dq_out_l_r  <= x"FF";
      bus_dq_oe_r     <= '0';
      bus_dqs_out_h_r <= '0';
      bus_dqs_oe_r    <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = START_STATE or state_r = DATA_STATE) then
        bus_cle_r <= '1';
      else
        bus_cle_r <= '0';
      end if;

      if (state_r = START_STATE or state_r = DATA_STATE) then
        bus_ale_r <= '1';
      else
        bus_ale_r <= '0';
      end if;

      if (state_r = DATA_STATE) then
        bus_dq_out_h_r <= dq_out_h_r;
      else
        bus_dq_out_h_r <= x"FF";
      end if;

      if (state_r = DATA_STATE) then
        bus_dq_out_l_r <= dq_out_l_r;
      else
        bus_dq_out_l_r <= x"FF";
      end if;

      if (state_r = DATA_STATE) then
        bus_dq_oe_r <= '1';
      else
        bus_dq_oe_r <= '0';
      end if;

      if (state_r = DATA_STATE) then
        bus_dqs_out_h_r <= '1';
      else
        bus_dqs_out_h_r <= '0';
      end if;

      if (state_r = WAIT_STATE or state_r = START_STATE or
          state_r = DATA_STATE or state_r = POST_STATE) then
        bus_dqs_oe_r <= '1';
      else
        bus_dqs_oe_r <= '0';
      end if;
    end if;
  end process bus_clock;

end architecture;
