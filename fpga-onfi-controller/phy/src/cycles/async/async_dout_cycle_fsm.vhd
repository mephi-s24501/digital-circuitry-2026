library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity AsyncDoutCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i : in  std_logic;
    len_i   : in  std_logic_vector(15 downto 0);
    done_o  : out std_logic;
    error_o : out std_logic;
    bytes_done_o : out std_logic_vector(15 downto 0);

    dq_in_i : in  byte_t;

    rx_data_o  : out byte_t;
    rx_valid_o : out std_logic;
    rx_ready_i : in  std_logic;

    bus_o : out onfi_bus_async_t
  );
end entity;

architecture rtl of AsyncDoutCycleFsm is

  function max_natural(a, b : natural) return natural is
  begin
    if (a > b) then
      return a;
    else
      return b;
    end if;
  end function max_natural;

  -- RE_LOW: tRP. Входной DDR-регистр OnfiIo защёлкивает DQ на фронте
  -- clk_logic, а FSM читает dq_in_i на том же фронте и видит предыдущее
  -- значение. Поэтому выборка делается на первом такте RE_HIGH: к этому
  -- моменту DDR-регистр уже содержит байт, принятый на последнем такте RE_LOW.
  -- RE_HIGH: tREH и остаток tRC.
  constant C_RE_HIGH_CYCLES_C : positive :=
    max_natural(T_REH_CYCLES_C, T_RC_CYCLES_C - T_RP_CYCLES_C);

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
    RE_LOW_STATE,
    RE_HIGH_STATE,
    DONE_STATE
  );
  signal state_s : fsm_t;

  signal bytes_left_s : std_logic_vector(15 downto 0) := (others => '0');
  signal bytes_done_s : std_logic_vector(15 downto 0) := (others => '0');
  signal timer_s      : std_logic_vector(7 downto 0) := (others => '0');
  signal done_s       : std_logic;
  signal bus_s        : onfi_bus_async_t;

  signal rx_data_s  : byte_t;
  signal rx_valid_s : std_logic;
  signal rx_ack_s   : std_logic;

  signal timer_done_cmb_s    : std_logic;
  signal sample_cmb_s        : std_logic;
  signal last_byte_cmb_s     : std_logic;
  signal zero_len_cmb_s      : std_logic;
  signal byte_complete_cmb_s : std_logic;

begin

  timer_done_cmb_s <= '1' when (timer_s = 1) else '0';
  sample_cmb_s     <= '1' when (state_s = RE_HIGH_STATE and
                                timer_s = C_RE_HIGH_CYCLES_C) else '0';
  last_byte_cmb_s  <= '1' when (bytes_left_s = 1) else '0';
  zero_len_cmb_s   <= '1' when (len_i = 0) else '0';
  byte_complete_cmb_s <= '1' when (state_s = RE_HIGH_STATE and
                                   timer_done_cmb_s = '1' and
                                   rx_ack_s = '1') else '0';

  done_o       <= done_s;
  error_o      <= '0';
  bytes_done_o <= bytes_done_s;
  rx_data_o    <= rx_data_s;
  rx_valid_o   <= rx_valid_s;
  bus_o        <= bus_s;

  -- Процесс 1. Регистр состояния автомата.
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
            state_s <= RE_LOW_STATE;
          end if;
        end if;

      elsif (state_s = RE_LOW_STATE) then
        if (timer_done_cmb_s = '1') then
          state_s <= RE_HIGH_STATE;
        end if;

      elsif (state_s = RE_HIGH_STATE) then
        if (byte_complete_cmb_s = '1') then
          if (last_byte_cmb_s = '1') then
            state_s <= DONE_STATE;
          else
            state_s <= RE_LOW_STATE;
          end if;
        end if;

      elsif (state_s = DONE_STATE) then
        state_s <= IDLE_STATE;
      end if;
    end if;
  end process fsm;

  -- Процесс 2. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        bytes_left_s <= len_i;
      elsif (byte_complete_cmb_s = '1' and bytes_left_s > 0) then
        bytes_left_s <= bytes_left_s - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 3. Счётчик принятых байт для BYTE_CNT.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and start_i = '1') then
        bytes_done_s <= (others => '0');
      elsif (byte_complete_cmb_s = '1') then
        bytes_done_s <= bytes_done_s + x"0001";
      end if;
    end if;
  end process bytes_done_clock;

  -- Процесс 4. Загрузка и декремент фазового счётчика.
  timer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      timer_s <= (others => '0');
    elsif rising_edge(clk_i) then
      -- Сначала проверяем, нужно ли загрузить новое значение таймера.
      if (state_s = IDLE_STATE or state_s = DONE_STATE or
          (state_s = RE_LOW_STATE and timer_done_cmb_s = '1') or
          (state_s = RE_HIGH_STATE and byte_complete_cmb_s = '1' and
           last_byte_cmb_s = '0')) then
        if (state_s = DONE_STATE) then
          timer_s <= (others => '0');
        elsif (state_s = IDLE_STATE) then
          if (start_i = '1' and zero_len_cmb_s = '0') then
            timer_s <= conv_std_logic_vector(T_RP_CYCLES_C, timer_s'length);
          else
            timer_s <= (others => '0');
          end if;
        elsif (state_s = RE_LOW_STATE) then
          timer_s <= conv_std_logic_vector(C_RE_HIGH_CYCLES_C, timer_s'length);
        else
          -- Следующий байт: снова выдерживаем tRP.
          timer_s <= conv_std_logic_vector(T_RP_CYCLES_C, timer_s'length);
        end if;
      else
        if (timer_s > 1) then
          timer_s <= timer_s - 1;
        end if;
      end if;
    end if;
  end process timer_clock;

  -- Процесс 5. Приём DQ и handshake с rx.
  rx_data_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rx_data_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (sample_cmb_s = '1') then
        rx_data_s <= dq_in_i;
      end if;
    end if;
  end process rx_data_clock;

  rx_valid_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rx_valid_s <= '0';
    elsif rising_edge(clk_i) then
      if (rx_valid_s = '1' and rx_ready_i = '1') then
        rx_valid_s <= '0';
      elsif (sample_cmb_s = '1') then
        rx_valid_s <= '1';
      end if;
    end if;
  end process rx_valid_clock;

  rx_ack_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rx_ack_s <= '0';
    elsif rising_edge(clk_i) then
      if (byte_complete_cmb_s = '1') then
        rx_ack_s <= '0';
      elsif (rx_valid_s = '1' and rx_ready_i = '1') then
        rx_ack_s <= '1';
      end if;
    end if;
  end process rx_ack_clock;

  -- Процесс 6. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      done_s <= '0';
      if (state_s = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') then
        done_s <= '1';
      elsif (byte_complete_cmb_s = '1' and last_byte_cmb_s = '1') then
        done_s <= '1';
      end if;
    end if;
  end process done_clock;

  -- Процесс 7. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_s <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE or state_s = DONE_STATE) then
        bus_s <= C_BUS_IDLE_C;

      elsif (state_s = RE_LOW_STATE) then
        bus_s.cle    <= '0';
        bus_s.ale    <= '0';
        bus_s.we_n   <= '1';
        bus_s.re_n   <= '0';
        bus_s.dq_out <= (others => '0');
        bus_s.dq_oe  <= '0';

      elsif (state_s = RE_HIGH_STATE) then
        bus_s.cle    <= '0';
        bus_s.ale    <= '0';
        bus_s.we_n   <= '1';
        bus_s.re_n   <= '1';
        bus_s.dq_out <= (others => '0');
        bus_s.dq_oe  <= '0';
      end if;
    end if;
  end process bus_clock;

end architecture;
