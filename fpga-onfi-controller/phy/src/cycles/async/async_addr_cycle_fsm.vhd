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

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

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

  constant C_BUS_IDLE_C : onfi_bus_async_t := (
    cle    => '0',
    ale    => '0',
    we_n   => '1',
    re_n   => '1',
    dq_out => (others => '0'),
    dq_oe  => '0'
  );

  type fsm_t is (
    IDLE_STATE,
    LOAD_STATE,
    SETUP_STATE,
    ACTIVE_STATE,
    HOLD_STATE,
    DONE_STATE
  );
  signal state_s : fsm_t;

  signal addr_byte_s  : byte_t;
  signal bytes_left_s : std_logic_vector(15 downto 0) := (others => '0');
  signal timer_s             : std_logic_vector(7 downto 0) := (others => '0');
  signal timer_count_value_r : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_ready_s   : std_logic;
  signal done_s       : std_logic;
  signal bus_s        : onfi_bus_async_t;

  signal tx_fire_cmb_s    : std_logic;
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

  tx_fire_cmb_s    <= tx_valid_i and tx_ready_s;
  timer_done_cmb_s <= '1' when (timer_s = 0) else '0';
  last_byte_cmb_s  <= '1' when (bytes_left_s = 1) else '0';
  zero_len_cmb_s   <= '1' when (len_i = 0) else '0';

  tx_ready_o <= tx_ready_s;
  done_o     <= done_s;
  bus_o      <= bus_s;

  -- Процесс 1. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_s is
        when IDLE_STATE =>
          if (start_i = '1') then
            if (zero_len_cmb_s = '1') then
              state_s <= DONE_STATE;
            else
              state_s <= LOAD_STATE;
            end if;
          end if;

        when LOAD_STATE =>
          if (tx_fire_cmb_s = '1') then
            state_s <= SETUP_STATE;
          end if;

        when SETUP_STATE =>
          if (timer_done_cmb_s = '1') then
            state_s <= ACTIVE_STATE;
          end if;

        when ACTIVE_STATE =>
          if (timer_done_cmb_s = '1') then
            state_s <= HOLD_STATE;
          end if;

        when HOLD_STATE =>
          if (timer_done_cmb_s = '1') then
            if (last_byte_cmb_s = '1') then
              state_s <= DONE_STATE;
            else
              state_s <= LOAD_STATE;
            end if;
          end if;

        when DONE_STATE =>
          state_s <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Захват байта адреса.
  addr_byte_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      addr_byte_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = LOAD_STATE and tx_fire_cmb_s = '1') then
        addr_byte_s <= tx_data_i;
      end if;
    end if;
  end process addr_byte_clock;

  -- Процесс 3. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        bytes_left_s <= len_i;
      elsif (state_s = HOLD_STATE and timer_done_cmb_s = '1' and
             bytes_left_s > 0) then
        bytes_left_s <= bytes_left_s - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 4. Выбор значения таймера, загрузка и декремент.
  -- timer_count_value_r регистрируется в этом же процессе, поэтому значение
  -- для следующей фазы выбирается заранее, за такт до загрузки.
  timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      timer_s             <= (others => '0');
      timer_count_value_r <= (others => '0');
    elsif rising_edge(clk_i) then

      if (timer_s = 0) then
        if ((state_s = LOAD_STATE and tx_fire_cmb_s = '1') or
            state_s = SETUP_STATE or
            state_s = ACTIVE_STATE) then
          timer_s <= timer_count_value_r;
        end if;
      else
        timer_s <= timer_s - 1;
      end if;

      if (state_s = LOAD_STATE) then
        if (tx_fire_cmb_s = '1') then
          timer_count_value_r <=
            conv_std_logic_vector(T_WP_CYCLES_C - 1, timer_count_value_r'length);
        else
          timer_count_value_r <=
            conv_std_logic_vector(C_SETUP_CYCLES_C - 1, timer_count_value_r'length);
        end if;
      elsif (state_s = SETUP_STATE) then
        timer_count_value_r <=
          conv_std_logic_vector(T_WP_CYCLES_C - 1, timer_count_value_r'length);
      elsif (state_s = ACTIVE_STATE) then
        timer_count_value_r <=
          conv_std_logic_vector(C_HOLD_CYCLES_C - 1, timer_count_value_r'length);
      else
        timer_count_value_r <=
          conv_std_logic_vector(C_SETUP_CYCLES_C - 1, timer_count_value_r'length);
      end if;

    end if;
  end process timer_clock;

  -- Процесс 5. Готовность принять следующий байт.
  tx_ready_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      tx_ready_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') then
        tx_ready_s <= '1';
      elsif (state_s = LOAD_STATE and tx_fire_cmb_s = '1') then
        tx_ready_s <= '0';
      elsif (state_s = HOLD_STATE and timer_done_cmb_s = '1' and
             last_byte_cmb_s = '0') then
        tx_ready_s <= '1';
      end if;
    end if;
  end process tx_ready_clock;

  -- Процесс 6. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      if ((state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
          (state_s = HOLD_STATE and timer_done_cmb_s = '1' and last_byte_cmb_s = '1')) then
        done_s <= '1';
      else
        done_s <= '0';
      end if;
    end if;
  end process done_clock;

  -- Процесс 7. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_s <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      if ((state_s = LOAD_STATE and tx_fire_cmb_s = '1') or
          state_s = SETUP_STATE or
          state_s = ACTIVE_STATE or
          state_s = HOLD_STATE) then
        bus_s.cle  <= '0';
        bus_s.ale  <= '1';
        if (state_s = ACTIVE_STATE) then
          bus_s.we_n <= '0';
        else
          bus_s.we_n <= '1';
        end if;
        bus_s.re_n <= '1';
        if (state_s = LOAD_STATE) then
          bus_s.dq_out <= tx_data_i;
        else
          bus_s.dq_out <= addr_byte_s;
        end if;
        bus_s.dq_oe <= '1';
      else
        bus_s <= C_BUS_IDLE_C;
      end if;
    end if;
  end process bus_clock;

end architecture;
