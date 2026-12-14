library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- Async address latch: len_i байт, CLE=0, ALE=1.
--
-- ALE остаётся высоким между байтами, WE# пульсирует на каждый байт.
-- Между байтами действуют tWH/tWC.
--
-- Тайминги: T_CLS_CYCLES_C, T_ALS_CYCLES_C, T_DS_CYCLES_C,
-- T_WP_CYCLES_C, T_WH_CYCLES_C, T_CLH_CYCLES_C, T_ALH_CYCLES_C,
-- T_DH_CYCLES_C, T_WC_CYCLES_C из work.onfi_timings.
entity async_addr_cycle_fsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i : in  std_logic;
    len_i   : in  natural range 0 to 65535;
    done_o  : out std_logic;

    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    bus_o : out onfi_bus_async_t
  );
end entity;

architecture rtl of async_addr_cycle_fsm is

  function max_natural(a, b : natural) return natural is
  begin
    if a > b then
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

  type state_type is (
    IDLE_STATE,
    LOAD_STATE,
    SETUP_STATE,
    ACTIVE_STATE,
    HOLD_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  signal addr_byte_r  : byte_t;
  signal bytes_left_r : natural range 0 to 65535;
  signal timer_r      : natural range 0 to 255;
  signal tx_ready_r   : std_logic;
  signal done_r       : std_logic;
  signal bus_r        : onfi_bus_async_t;

  signal tx_fire_cmb_s    : std_logic;
  signal timer_done_cmb_s : std_logic;
  signal last_byte_cmb_s  : std_logic;
  signal zero_len_cmb_s   : std_logic;

begin

  tx_fire_cmb_s    <= tx_valid_i and tx_ready_r;
  timer_done_cmb_s <= '1' when timer_r = 1 else '0';
  last_byte_cmb_s  <= '1' when bytes_left_r = 1 else '0';
  zero_len_cmb_s   <= '1' when len_i = 0 else '0';

  tx_ready_o <= tx_ready_r;
  done_o     <= done_r;
  bus_o      <= bus_r;

  -- Процесс 1. Конечный автомат.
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
            state_r <= SETUP_STATE;
          end if;

        when SETUP_STATE =>
          if timer_done_cmb_s = '1' then
            state_r <= ACTIVE_STATE;
          end if;

        when ACTIVE_STATE =>
          if timer_done_cmb_s = '1' then
            state_r <= HOLD_STATE;
          end if;

        when HOLD_STATE =>
          if timer_done_cmb_s = '1' then
            if last_byte_cmb_s = '1' then
              state_r <= DONE_STATE;
            else
              state_r <= LOAD_STATE;
            end if;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 2. Захват байта адреса.
  addr_byte_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      addr_byte_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if state_r = LOAD_STATE and tx_fire_cmb_s = '1' then
        addr_byte_r <= tx_data_i;
      end if;
    end if;
  end process addr_byte_process;

  -- Процесс 3. Счётчик оставшихся байт.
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

  -- Процесс 4. Загрузка и декремент фазового счётчика.
  timer_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      timer_r <= 0;
    elsif rising_edge(clk_i) then
      case state_r is
        when LOAD_STATE =>
          if tx_fire_cmb_s = '1' then
            timer_r <= C_SETUP_CYCLES_C;
          end if;

        when SETUP_STATE =>
          if timer_r = 1 then
            timer_r <= T_WP_CYCLES_C;
          else
            timer_r <= timer_r - 1;
          end if;

        when ACTIVE_STATE =>
          if timer_r = 1 then
            timer_r <= C_HOLD_CYCLES_C;
          else
            timer_r <= timer_r - 1;
          end if;

        when HOLD_STATE =>
          if timer_r > 1 then
            timer_r <= timer_r - 1;
          end if;

        when others =>
          timer_r <= 0;
      end case;
    end if;
  end process timer_process;

  -- Процесс 5. Готовность принять следующий байт.
  tx_ready_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      tx_ready_r <= '0';
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and start_i = '1' and zero_len_cmb_s = '0' then
        tx_ready_r <= '1';
      elsif state_r = LOAD_STATE and tx_fire_cmb_s = '1' then
        tx_ready_r <= '0';
      elsif state_r = HOLD_STATE and timer_done_cmb_s = '1' and
            last_byte_cmb_s = '0' then
        tx_ready_r <= '1';
      end if;
    end if;
  end process tx_ready_process;

  -- Процесс 6. Импульс завершения.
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

  -- Процесс 7. Формирование шины.
  bus_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      bus_r <= C_BUS_IDLE_C;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE | DONE_STATE =>
          bus_r <= C_BUS_IDLE_C;

        when LOAD_STATE =>
          bus_r.cle    <= '0';
          bus_r.ale    <= '1';
          bus_r.we_n   <= '1';
          bus_r.re_n   <= '1';
          bus_r.dq_oe  <= '1';
          if tx_fire_cmb_s = '1' then
            bus_r.dq_out <= tx_data_i;
          end if;

        when SETUP_STATE =>
          bus_r.cle    <= '0';
          bus_r.ale    <= '1';
          bus_r.we_n   <= '1';
          bus_r.re_n   <= '1';
          bus_r.dq_out <= addr_byte_r;
          bus_r.dq_oe  <= '1';

        when ACTIVE_STATE =>
          bus_r.cle    <= '0';
          bus_r.ale    <= '1';
          bus_r.we_n   <= '0';
          bus_r.re_n   <= '1';
          bus_r.dq_out <= addr_byte_r;
          bus_r.dq_oe  <= '1';

        when HOLD_STATE =>
          bus_r.cle    <= '0';
          bus_r.ale    <= '1';
          bus_r.we_n   <= '1';
          bus_r.re_n   <= '1';
          bus_r.dq_out <= addr_byte_r;
          bus_r.dq_oe  <= '1';
      end case;
    end if;
  end process bus_process;

end architecture;
