library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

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

    rd_byte_data_o  : out byte_t;
    rd_byte_valid_o : out std_logic;
    rd_byte_ready_i : in  std_logic;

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
  signal state_r : fsm_t;

  signal bytes_left_count_r : std_logic_vector(15 downto 0) := (others => '0');
  signal bytes_done_count_r : std_logic_vector(15 downto 0) := (others => '0');
  signal timer_count_r             : std_logic_vector(7 downto 0) := (others => '0');
  signal timer_count_value_r : std_logic_vector(7 downto 0) := (others => '0');
  signal done_flag_r       : std_logic;
  signal bus_r        : onfi_bus_async_t;

  signal rd_byte_data_r  : byte_t;
  signal rd_byte_valid_flag_r : std_logic;
  signal rd_byte_ack_flag_r   : std_logic;

  signal timer_done_cmb_s    : std_logic;
  signal sample_cmb_s        : std_logic;
  signal last_byte_cmb_s     : std_logic;
  signal zero_len_cmb_s      : std_logic;
  signal byte_complete_cmb_s : std_logic;

begin

  -- Lookahead-схема требует, чтобы фазы RE_LOW и RE_HIGH длились минимум 2 такта.
  assert T_RP_CYCLES_C > 1
    report "AsyncDoutCycleFsm: T_RP_CYCLES_C must be > 1"
    severity failure;

  assert C_RE_HIGH_CYCLES_C > 1
    report "AsyncDoutCycleFsm: C_RE_HIGH_CYCLES_C must be > 1"
    severity failure;

  timer_done_cmb_s <= '1' when (timer_count_r = 0) else '0';
  sample_cmb_s     <= '1' when (state_r = RE_HIGH_STATE and
                                timer_count_r = C_RE_HIGH_CYCLES_C - 1) else '0';
  last_byte_cmb_s  <= '1' when (bytes_left_count_r = 1) else '0';
  zero_len_cmb_s   <= '1' when (len_i = 0) else '0';
  byte_complete_cmb_s <= '1' when (state_r = RE_HIGH_STATE and
                                   timer_done_cmb_s = '1' and
                                   rd_byte_ack_flag_r = '1') else '0';

  done_o       <= done_flag_r;
  error_o      <= '0';
  bytes_done_o <= bytes_done_count_r;
  rd_byte_data_o    <= rd_byte_data_r;
  rd_byte_valid_o   <= rd_byte_valid_flag_r;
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
              state_r <= RE_LOW_STATE;
            end if;
          end if;

        when RE_LOW_STATE =>
          if (timer_done_cmb_s = '1') then
            state_r <= RE_HIGH_STATE;
          end if;

        when RE_HIGH_STATE =>
          if (byte_complete_cmb_s = '1') then
            if (last_byte_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= RE_LOW_STATE;
            end if;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_count_r <= len_i;
      elsif (byte_complete_cmb_s = '1' and bytes_left_count_r > 0) then
        bytes_left_count_r <= bytes_left_count_r - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 3. Счётчик принятых байт для BYTE_CNT.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_done_count_r <= (others => '0');
      elsif (byte_complete_cmb_s = '1') then
        bytes_done_count_r <= bytes_done_count_r + x"0001";
      end if;
    end if;
  end process bytes_done_clock;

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
        if ((state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0') or
            state_r = RE_LOW_STATE or
            (state_r = RE_HIGH_STATE and byte_complete_cmb_s = '1' and
             last_byte_cmb_s = '0')) then
          timer_count_r <= timer_count_value_r;
        end if;
      else
        timer_count_r <= timer_count_r - 1;
      end if;

      if (state_r = RE_LOW_STATE) then
        timer_count_value_r <=
          conv_std_logic_vector(C_RE_HIGH_CYCLES_C - 1, timer_count_value_r'length);
      else
        timer_count_value_r <=
          conv_std_logic_vector(T_RP_CYCLES_C - 1, timer_count_value_r'length);
      end if;

    end if;
  end process timer_clock;

  -- Процесс 5. Приём DQ и handshake с rx.
  rd_byte_data_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rd_byte_data_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (sample_cmb_s = '1') then
        rd_byte_data_r <= dq_in_i;
      end if;
    end if;
  end process rd_byte_data_clock;

  rd_byte_valid_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rd_byte_valid_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (rd_byte_valid_flag_r = '1' and rd_byte_ready_i = '1') then
        rd_byte_valid_flag_r <= '0';
      elsif (sample_cmb_s = '1') then
        rd_byte_valid_flag_r <= '1';
      end if;
    end if;
  end process rd_byte_valid_clock;

  rd_byte_ack_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      rd_byte_ack_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (byte_complete_cmb_s = '1') then
        rd_byte_ack_flag_r <= '0';
      elsif (rd_byte_valid_flag_r = '1' and rd_byte_ready_i = '1') then
        rd_byte_ack_flag_r <= '1';
      end if;
    end if;
  end process rd_byte_ack_clock;

  -- Процесс 6. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '1') or
         (byte_complete_cmb_s = '1' and last_byte_cmb_s = '1') then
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
      bus_r <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      if (state_r = RE_LOW_STATE) then
        bus_r.re_n <= '0';
      else
        bus_r.re_n <= '1';
      end if;

      bus_r.cle    <= '0';
      bus_r.ale    <= '0';
      bus_r.we_n   <= '1';
      bus_r.dq_out <= (others => '0');
      bus_r.dq_oe  <= '0';
    end if;
  end process bus_clock;

end architecture;
