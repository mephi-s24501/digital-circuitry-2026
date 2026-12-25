library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity AsyncAddrCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i : in  std_logic;
    len_i   : in  std_logic_vector(15 downto 0);
    done_o  : out std_logic;

    wr_byte_data_i  : in  byte_t;
    wr_byte_valid_i : in  std_logic;
    wr_byte_ready_o : out std_logic;

    bus_o : out onfi_bus_async_t
  );
end entity;

architecture rtl of AsyncAddrCycleFsm is

  function max_natural(a, b : natural) return natural is
  begin
    if (a > b) then
      return a;
    else
      return b;
    end if;
  end function max_natural;

  constant C_SETUP_CYCLES_C : positive :=
    max_natural(T_CLS_CYCLES_C, max_natural(T_ALS_CYCLES_C, T_DS_CYCLES_C));
  constant C_HOLD_CYCLES_C : positive :=
    max_natural(T_WH_CYCLES_C, max_natural(T_CLH_CYCLES_C,
      max_natural(T_ALH_CYCLES_C, T_DH_CYCLES_C)));

  type fsm_t is (
    IDLE_STATE,
    LOAD_STATE,
    SETUP_STATE,
    ACTIVE_STATE,
    HOLD_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal addr_byte_r  : byte_t;
  signal bytes_left_count_r : std_logic_vector(15 downto 0);
  signal timer_count_r             : std_logic_vector(7 downto 0);
  signal timer_count_value_r : std_logic_vector(7 downto 0);
  signal wr_byte_ready_flag_r   : std_logic;
  signal done_flag_r       : std_logic;
  signal bus_ale_r      : std_logic;
  signal bus_we_n_r     : std_logic;
  signal bus_dq_out_r   : byte_t;
  signal bus_dq_oe_r    : std_logic;

  signal wr_byte_fire_cmb_s    : std_logic;
  signal timer_done_cmb_s : std_logic;
  signal last_byte_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;

begin

  -- Lookahead-схема требует, чтобы каждая фаза длилась минимум 2 такта.
  assert C_SETUP_CYCLES_C > 1
    report "AsyncAddrCycleFsm: C_SETUP_CYCLES_C must be > 1"
    severity failure;

  assert T_WP_CYCLES_C > 1
    report "AsyncAddrCycleFsm: T_WP_CYCLES_C must be > 1"
    severity failure;

  assert C_HOLD_CYCLES_C > 1
    report "AsyncAddrCycleFsm: C_HOLD_CYCLES_C must be > 1"
    severity failure;

  wr_byte_fire_cmb_s    <= wr_byte_valid_i and wr_byte_ready_flag_r;
  timer_done_cmb_s <= '1' when (timer_count_r = 0) else '0';
  last_byte_cmb_s  <= '1' when (bytes_left_count_r = 1) else '0';
  zero_len_cmb_s   <= '1' when (len_i = 0) else '0';

  wr_byte_ready_o <= wr_byte_ready_flag_r;
  done_o     <= done_flag_r;
  bus_o.cle    <= '0';
  bus_o.ale    <= bus_ale_r;
  bus_o.we_n   <= bus_we_n_r;
  bus_o.re_n   <= '1';
  bus_o.dq_out <= bus_dq_out_r;
  bus_o.dq_oe  <= bus_dq_oe_r;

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
              state_r <= LOAD_STATE;
            end if;
          end if;

        when LOAD_STATE =>
          if (wr_byte_fire_cmb_s = '1') then
            state_r <= SETUP_STATE;
          end if;

        when SETUP_STATE =>
          if (timer_done_cmb_s = '1') then
            state_r <= ACTIVE_STATE;
          end if;

        when ACTIVE_STATE =>
          if (timer_done_cmb_s = '1') then
            state_r <= HOLD_STATE;
          end if;

        when HOLD_STATE =>
          if (timer_done_cmb_s = '1') then
            if (last_byte_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= LOAD_STATE;
            end if;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Захват байта адреса.
  addr_byte_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      addr_byte_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') then
        addr_byte_r <= wr_byte_data_i;
      end if;
    end if;
  end process addr_byte_clock;

  -- Процесс 3. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_count_r <= len_i;
      elsif (state_r = HOLD_STATE and timer_done_cmb_s = '1' and
             bytes_left_count_r > 0) then
        bytes_left_count_r <= bytes_left_count_r - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 4. Выбор значения таймера, загрузка и декремент.
  -- timer_count_value_r регистрируется в этом же процессе, поэтому значение
  -- для следующей фазы выбирается заранее, за такт до загрузки.
  timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      timer_count_r             <= (others => '0');
      timer_count_value_r <= (others => '0');
    elsif rising_edge(clk_i) then

      if (timer_count_r = 0) then
        if ((state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') or
            state_r = SETUP_STATE or
            state_r = ACTIVE_STATE) then
          timer_count_r <= timer_count_value_r;
        end if;
      else
        timer_count_r <= timer_count_r - 1;
      end if;

      if (state_r = LOAD_STATE) then
        if (wr_byte_fire_cmb_s = '1') then
          timer_count_value_r <=
            conv_std_logic_vector(T_WP_CYCLES_C - 1, timer_count_value_r'length);
        else
          timer_count_value_r <=
            conv_std_logic_vector(C_SETUP_CYCLES_C - 1, timer_count_value_r'length);
        end if;
      elsif (state_r = SETUP_STATE) then
        timer_count_value_r <=
          conv_std_logic_vector(T_WP_CYCLES_C - 1, timer_count_value_r'length);
      elsif (state_r = ACTIVE_STATE) then
        timer_count_value_r <=
          conv_std_logic_vector(C_HOLD_CYCLES_C - 1, timer_count_value_r'length);
      else
        timer_count_value_r <=
          conv_std_logic_vector(C_SETUP_CYCLES_C - 1, timer_count_value_r'length);
      end if;

    end if;
  end process timer_clock;

  -- Процесс 5. Готовность принять следующий байт.
  wr_byte_ready_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      wr_byte_ready_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') then
        wr_byte_ready_flag_r <= '1';
      elsif (state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') then
        wr_byte_ready_flag_r <= '0';
      elsif (state_r = HOLD_STATE and timer_done_cmb_s = '1' and
             last_byte_cmb_s = '0') then
        wr_byte_ready_flag_r <= '1';
      end if;
    end if;
  end process wr_byte_ready_clock;

  -- Процесс 6. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if ((state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
          (state_r = HOLD_STATE and timer_done_cmb_s = '1' and last_byte_cmb_s = '1')) then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process done_clock;

  -- Процесс 7. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_ale_r    <= '0';
      bus_we_n_r   <= '1';
      bus_dq_out_r <= (others => '0');
      bus_dq_oe_r  <= '0';
    elsif rising_edge(clk_i) then
      if ((state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') or
          state_r = SETUP_STATE or
          state_r = ACTIVE_STATE or
          state_r = HOLD_STATE) then
        bus_ale_r <= '1';
      else
        bus_ale_r <= '0';
      end if;

      if (state_r = ACTIVE_STATE) then
        bus_we_n_r <= '0';
      else
        bus_we_n_r <= '1';
      end if;

      if ((state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') or
          state_r = SETUP_STATE or
          state_r = ACTIVE_STATE or
          state_r = HOLD_STATE) then
        if (state_r = LOAD_STATE) then
          bus_dq_out_r <= wr_byte_data_i;
        else
          bus_dq_out_r <= addr_byte_r;
        end if;
      else
        bus_dq_out_r <= (others => '0');
      end if;

      if ((state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') or
          state_r = SETUP_STATE or
          state_r = ACTIVE_STATE or
          state_r = HOLD_STATE) then
        bus_dq_oe_r <= '1';
      else
        bus_dq_oe_r <= '0';
      end if;
    end if;
  end process bus_clock;

end architecture;
