library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Логика простого сценария:
--   1. async Read Status 70h
--   2. async Set Features EFh / FA=01h / P1=10h
--   3. переключение mode_ss в sync
--   4. sync Read Status 70h (Repeat Bytes)
--
-- Тестер не содержит NAND-модели и не знает про пины.
-- Он общается только с cycle_async/cycle_sync через req/rsp и tx/rx.
entity cycle_tester is
  generic (
    -- ONFI 2.0, §2.15.1: после подачи питания R/B# не определён первые 50 мкс,
    -- а в Ready (единица) обязан перейти не позднее 1 мс.
    G_POWER_UP_TIME : time := 50 us;
    -- Страховка на случай, если модель не отпустит R/B#.
    G_RB_TIMEOUT    : time := 10 ms
  );
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;
    rb_n_i : in  std_logic;

    mode_ss_o : out std_logic;

    req_async_o : out onfi_cycle_req_t;
    rsp_async_i : in  onfi_cycle_rsp_t;
    req_sync_o  : out onfi_cycle_req_t;
    rsp_sync_i  : in  onfi_cycle_rsp_t;

    tx_data_o  : out byte_t;
    tx_valid_o : out std_logic;
    tx_ready_i : in  std_logic;

    rx_data_i  : in  byte_t;
    rx_valid_i : in  std_logic;
    rx_ready_o : out std_logic
  );
end entity;

architecture sim of cycle_tester is

  signal mode_ss_r : std_logic := '0';

  signal tx_queue_r : byte_array_t(0 to 15) := (others => (others => '0'));
  signal tx_len_r   : natural range 0 to 16 := 0;
  signal tx_index_r : natural range 0 to 16 := 0;
  signal tx_active_r : std_logic := '0';
  signal tx_new_r    : std_logic := '0';

  signal rx_byte_r  : byte_t := (others => '0');
  signal rx_count_r : natural range 0 to 1024 := 0;
  signal rx_clear_r : std_logic := '0';

begin

  mode_ss_o <= mode_ss_r;
  rx_ready_o <= '1';
  tx_data_o  <= tx_queue_r(tx_index_r);
  tx_valid_o <= tx_active_r;

  -- Передача байт в cycle-движки.
  tx_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      tx_index_r <= 0;
    elsif rising_edge(clk_i) then
      if tx_new_r = '1' then
        tx_index_r <= 0;
      elsif tx_active_r = '1' and tx_ready_i = '1' then
        if tx_index_r + 1 < tx_len_r then
          tx_index_r <= tx_index_r + 1;
        end if;
      end if;
    end if;
  end process;

  -- Приём байт от DOUT.
  rx_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      rx_byte_r  <= (others => '0');
      rx_count_r <= 0;
    elsif rising_edge(clk_i) then
      if rx_clear_r = '1' then
        rx_count_r <= 0;
      elsif rx_valid_i = '1' then
        rx_byte_r  <= rx_data_i;
        rx_count_r <= rx_count_r + 1;
      end if;
    end if;
  end process;

  -- Сценарий.
  test_process : process
    procedure set_tx_1(b : byte_t) is
    begin
      tx_queue_r(0) <= b;
      tx_len_r    <= 1;
      tx_active_r <= '1';
      tx_new_r    <= '1';
      wait until rising_edge(clk_i);
      tx_new_r <= '0';
    end procedure;

    procedure set_tx_4(b0, b1, b2, b3 : byte_t) is
    begin
      tx_queue_r(0) <= b0;
      tx_queue_r(1) <= b1;
      tx_queue_r(2) <= b2;
      tx_queue_r(3) <= b3;
      tx_len_r    <= 4;
      tx_active_r <= '1';
      tx_new_r    <= '1';
      wait until rising_edge(clk_i);
      tx_new_r <= '0';
    end procedure;

    procedure clear_rx is
    begin
      rx_clear_r <= '1';
      wait until rising_edge(clk_i);
      rx_clear_r <= '0';
    end procedure;

    -- Хост обязан выдавать команды только при R/B# = 1 (ONFI 2.0, §2.15).
    procedure wait_rb_ready is
      variable start_v : time;
    begin
      start_v := now;
      while to_X01(rb_n_i) /= '1' loop
        if now - start_v > G_RB_TIMEOUT then
          report "NAND R/B# timeout: device is not ready" severity failure;
        end if;
        wait until rising_edge(clk_i);
      end loop;
    end procedure;

    procedure async_cycle(
      kind     : onfi_cycle_t;
      len      : natural;
      delay_ns : natural;
      rep      : std_logic
    ) is
    begin
      wait_rb_ready;
      req_async_o.kind     <= kind;
      req_async_o.len      <= len;
      req_async_o.delay_ns <= delay_ns;
      req_async_o.repeat   <= rep;
      req_async_o.start    <= '1';
      wait until rising_edge(clk_i);
      req_async_o.start    <= '0';
      loop
        wait until rising_edge(clk_i);
        exit when rsp_async_i.done = '1';
      end loop;
      wait until rising_edge(clk_i);
    end procedure;

    procedure sync_cycle(
      kind     : onfi_cycle_t;
      len      : natural;
      delay_ns : natural;
      rep      : std_logic
    ) is
    begin
      wait_rb_ready;
      req_sync_o.kind     <= kind;
      req_sync_o.len      <= len;
      req_sync_o.delay_ns <= delay_ns;
      req_sync_o.repeat   <= rep;
      req_sync_o.start    <= '1';
      wait until rising_edge(clk_i);
      req_sync_o.start    <= '0';
      loop
        wait until rising_edge(clk_i);
        exit when rsp_sync_i.done = '1';
      end loop;
      wait until rising_edge(clk_i);
    end procedure;

    -- Первая команда после power-up — Reset (FFh).
    -- Модель NAND уходит в busy на tRST (для Micron — 1 мс после power-up).
    procedure reset_nand is
    begin
      set_tx_1(x"FF");
      async_cycle(CYCLE_CMD, 1, 0, '0');
      tx_active_r <= '0';
      -- R/B# опускается после tWB (200 нс для async Mode 0),
      -- поэтому сначала даём ему время стать busy, затем ждём Ready.
      wait for 300 ns;
      wait_rb_ready;
    end procedure;

  begin
    req_async_o <= (kind => CYCLE_IDLE, start => '0', len => 0,
                    delay_ns => 0, repeat => '0');
    req_sync_o  <= (kind => CYCLE_IDLE, start => '0', len => 0,
                    delay_ns => 0, repeat => '0');

    wait until rst_ni = '1';
    -- Дать NAND прийти в себя после включения питания: R/B# валиден
    -- только после 50 мкс и обязан стать Ready не позднее 1 мс.
    wait for G_POWER_UP_TIME;
    wait_rb_ready;

    -- 0. Reset (FFh) — обязательная первая команда после power-up.
    reset_nand;

    -- 1. Async Read Status 70h.
    set_tx_1(x"70");
    async_cycle(CYCLE_CMD, 1, 0, '0');
    tx_active_r <= '0';

    async_cycle(CYCLE_IDLE, 0, 120, '0');

    clear_rx;
    async_cycle(CYCLE_DOUT, 1, 0, '0');
    wait for 20 ns;
    assert rx_count_r >= 1 and rx_byte_r = x"E0"
      report "Async Read Status: unexpected status byte " &
             to_hstring(rx_byte_r) & " (count=" & integer'image(rx_count_r) & ")"
      severity failure;
    report "Async Read Status OK: " & to_hstring(rx_byte_r);

    -- tRHW: RE# high -> WE# low.
    async_cycle(CYCLE_IDLE, 0, 200, '0');

    -- 2. Async Set Features: EFh, FA=01h, P1..P4 = 10 00 00 00.
    set_tx_1(x"EF");
    async_cycle(CYCLE_CMD, 1, 0, '0');
    tx_active_r <= '0';

    set_tx_1(x"01");
    async_cycle(CYCLE_ADDR, 1, 0, '0');
    tx_active_r <= '0';

    async_cycle(CYCLE_IDLE, 0, 200, '0');

    set_tx_4(x"10", x"00", x"00", x"00");
    async_cycle(CYCLE_DIN, 4, 0, '0');
    tx_active_r <= '0';

    -- tWB + tFEAT + внутренний reset после Set Features.
    -- Ждём достаточно долго, чтобы попасть в busy внутреннего reset:
    -- иначе R/B# ещё высок, wait_rb_ready проскочит, и mode_ss
    -- переключится прямо во время reset.
    wait for 5 us;
    wait_rb_ready;

    -- 3. tITC и переход в sync.
    wait for 1 us;
    mode_ss_r <= '1';
    wait for 100 ns;

    -- 4. Sync Read Status 70h (Repeat Bytes).
    set_tx_1(x"70");
    sync_cycle(CYCLE_CMD, 1, 0, '0');
    tx_active_r <= '0';

    sync_cycle(CYCLE_IDLE, 0, 120, '0');

    clear_rx;
    sync_cycle(CYCLE_DOUT, 1, 0, '1');
    wait for 100 ns;
    assert rx_count_r >= 1 and rx_byte_r = x"E0"
      report "Sync Read Status: unexpected status byte " &
             to_hstring(rx_byte_r) & " (count=" & integer'image(rx_count_r) & ")"
      severity failure;
    report "Sync Read Status OK: " & to_hstring(rx_byte_r);

    report "TEST PASSED" severity note;
    std.env.finish;
  end process;

end architecture;
