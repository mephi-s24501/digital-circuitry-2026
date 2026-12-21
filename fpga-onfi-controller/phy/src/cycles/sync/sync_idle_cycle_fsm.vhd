library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity SyncIdleCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i    : in  std_logic;
    delay_ns_i : in  std_logic_vector(15 downto 0);
    done_o     : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncIdleCycleFsm is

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
    WAIT_STATE,
    DONE_STATE
  );
  signal state_s : fsm_t;

  signal timer_s : std_logic_vector(13 downto 0);
  signal done_s  : std_logic;

  signal timer_done_cmb_s : std_logic;
  signal zero_delay_cmb_s : std_logic;

begin

  timer_done_cmb_s <= '1' when (timer_s = 1) else '0';
  zero_delay_cmb_s <= '1' when (delay_ns_i = 0) else '0';

  done_o <= done_s;
  bus_o  <= C_BUS_IDLE_C;

  -- Процесс 1. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE) then
        if (start_i = '1') then
          if (zero_delay_cmb_s = '1') then
            state_s <= DONE_STATE;
          else
            state_s <= WAIT_STATE;
          end if;
        end if;

      elsif (state_s = WAIT_STATE) then
        if (timer_done_cmb_s = '1') then
          state_s <= DONE_STATE;
        end if;

      elsif (state_s = DONE_STATE) then
        state_s <= IDLE_STATE;
      end if;
    end if;
  end process fsm;

  -- Процесс 2. Счётчик паузы.
  timer_clock : process (clk_i, rst_ni) is
    -- +1 такт: WAIT_STATE завершается при timer = 1, поэтому фактическая
    -- пауза на такт меньше загруженного значения.
    function ns_to_cycles(ns : natural) return natural is
    begin
      return (ns + CLK_LOGIC_PERIOD_NS_C - 1) / CLK_LOGIC_PERIOD_NS_C + 1;
    end function ns_to_cycles;
  begin
    if (rst_ni = '0') then
      timer_s <= (others => '0');
    elsif rising_edge(clk_i) then
      -- Сначала проверяем, нужно ли загрузить новое значение таймера.
      if (state_s = DONE_STATE or
          (state_s = IDLE_STATE and start_i = '1' and zero_delay_cmb_s = '0')) then
        if (state_s = DONE_STATE) then
          timer_s <= (others => '0');
        else
          timer_s <= conv_std_logic_vector(ns_to_cycles(conv_integer(delay_ns_i)), timer_s'length);
        end if;
      else
        -- Обычный счёт без дублирования по состояниям.
        if (timer_s > 1) then
          timer_s <= timer_s - 1;
        end if;
      end if;
    end if;
  end process timer_clock;

  -- Процесс 3. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      done_s <= '0';
      if (state_s = IDLE_STATE and start_i = '1' and zero_delay_cmb_s = '1') then
        done_s <= '1';
      elsif (state_s = WAIT_STATE and timer_done_cmb_s = '1') then
        done_s <= '1';
      end if;
    end if;
  end process done_clock;

end architecture;
