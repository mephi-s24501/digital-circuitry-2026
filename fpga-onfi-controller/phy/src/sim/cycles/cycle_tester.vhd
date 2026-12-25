library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use std.env.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Тестер всех циклов PHY:
--   async: CMD, ADDR, DIN, DOUT, IDLE
--   sync:  CMD/ADDR, DIN, DOUT, IDLE
--
-- Сценарий:
--   1. power-up + Reset (FFh)
--   2. async: Read Status, Read ID, Read Parameter Page, Program/Read Page,
--      zero-length и Set Features
--   3. переход в sync
--   4. sync: Read Status, Read ID, Read Parameter Page, zero-length,
--      Set Features, Program/Read Page
--   5. sync Read Page с периодическими паузами rd_byte_ready (backpressure)
--   6. sync DIN с задержкой wr_byte_valid и чтение записанной страницы
--   7. негативные сценарии: пропажа wr_byte_valid в середине DATA (обычный и
--      Repeat Bytes) и переполнение skid-буфера Sync DOUT
--
-- Тестер не знает про пины: он общается только с cycle_async/cycle_sync
-- через req/rsp и wr_byte/rd_byte.
entity CycleTester is
  generic (
    -- ONFI 2.0, §2.15.1: после подачи питания R/B# не определён первые 50 мкс,
    -- а в Ready (единица) обязан перейти не позднее 1 мс.
    POWER_UP_TIME_G : time := 50 us;
    -- Страховка на случай, если модель не отпустит R/B#.
    RB_TIMEOUT_G    : time := 10 ms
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

    wr_byte_data_o      : out byte_t;
    wr_byte_valid_o     : out std_logic;
    wr_byte_ready_i     : in  std_logic;
    wr_byte_pair_data_o : out std_logic_vector(15 downto 0);
    wr_byte_pair_valid_o : out std_logic;
    wr_byte_pair_ready_i : in  std_logic;

    rd_byte_data_i      : in  byte_t;
    rd_byte_valid_i     : in  std_logic;
    rd_byte_ready_o     : out std_logic;
    rd_byte_pair_data_i : in  std_logic_vector(15 downto 0);
    rd_byte_pair_valid_i : in  std_logic;
    rd_byte_pair_ready_o : out std_logic
  );
end entity;

architecture sim of CycleTester is

  constant C_STATUS_READY_C : byte_t := x"E0";
  constant C_ONFI_O_C       : byte_t := x"4F";
  constant C_ONFI_N_C       : byte_t := x"4E";
  constant C_ONFI_F_C       : byte_t := x"46";
  constant C_ONFI_I_C       : byte_t := x"49";

  constant C_ASYNC_PAGE_START_C : byte_t := x"10";
  constant C_SYNC_PAGE_START_C  : byte_t := x"20";
  constant C_SYNC_DELAYED_START_C : byte_t := x"40";

  -- Задержки и лимиты тестового сценария.
  constant C_T_RR_WAIT_C         : time := 50 ns;
  constant C_READ_RELEASE_WAIT_C : time := 20 ns;
  constant C_RB_BUSY_GUARD_C     : time := 300 ns;
  constant C_SET_FEATURES_WAIT_C : time := 5 us;
  constant C_DELAYED_TX_WAIT_C   : time := 350 ns;
  constant C_SYNC_CYCLE_GAP_C    : time := 100 ns;
  constant C_MODE_SWITCH_WAIT_C  : time := 1 us;
  constant C_WAIT_CYCLES_C       : natural := 20000;

  signal mode_ss_s : std_logic := '0';

  signal wr_byte_queue_s : byte_array_t(0 to 255) := (others => (others => '0'));
  signal wr_byte_len_s   : natural range 0 to 256 := 0;
  signal wr_byte_index_s : natural range 0 to 256 := 0;
  signal wr_byte_active_s : std_logic := '0';
  signal wr_byte_new_s    : std_logic := '0';
  signal wr_byte_valid_s      : std_logic;
  signal wr_byte_pair_valid_s : std_logic;
  signal wr_byte_gate_s       : std_logic := '1';

  signal rd_byte_buffer_s : byte_array_t(0 to 255) := (others => (others => '0'));
  signal rd_byte_count_s  : natural range 0 to 256 := 0;
  signal rd_byte_clear_s  : std_logic := '0';
  signal rd_byte_ready_s  : std_logic := '1';
  signal rd_byte_backpressure_s : std_logic := '0';
  signal rd_byte_stall_s  : std_logic := '0';
  signal bp_count_s  : natural range 0 to 6 := 0;

begin

  mode_ss_o           <= mode_ss_s;
  rd_byte_ready_o          <= rd_byte_ready_s;
  rd_byte_pair_ready_o     <= rd_byte_ready_s;
  wr_byte_data_o           <= wr_byte_queue_s(wr_byte_index_s);
  wr_byte_valid_s          <= wr_byte_active_s and wr_byte_gate_s;
  wr_byte_valid_o          <= wr_byte_valid_s;
  wr_byte_pair_data_o      <= wr_byte_queue_s(wr_byte_index_s + 1) & wr_byte_queue_s(wr_byte_index_s);
  wr_byte_pair_valid_s     <= '1' when (wr_byte_active_s = '1' and wr_byte_gate_s = '1' and
                                   wr_byte_index_s + 1 < wr_byte_len_s) else '0';
  wr_byte_pair_valid_o     <= wr_byte_pair_valid_s;

  -- Передача байт в cycle-движки.
  wr_byte_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      wr_byte_index_s <= 0;
    elsif rising_edge(clk_i) then
      if wr_byte_new_s = '1' then
        wr_byte_index_s <= 0;
      elsif wr_byte_pair_valid_s = '1' and wr_byte_pair_ready_i = '1' then
        if wr_byte_index_s + 2 < wr_byte_len_s then
          wr_byte_index_s <= wr_byte_index_s + 2;
        else
          wr_byte_index_s <= wr_byte_len_s - 1;
        end if;
      elsif wr_byte_valid_s = '1' and wr_byte_ready_i = '1' then
        if wr_byte_index_s + 1 < wr_byte_len_s then
          wr_byte_index_s <= wr_byte_index_s + 1;
        end if;
      end if;
    end if;
  end process wr_byte_process;

  -- Управляемые паузы rd_byte_ready для проверки backpressure Sync DOUT.
  rd_byte_backpressure_clock : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      bp_count_s <= 0;
      rd_byte_ready_s <= '1';
    elsif rising_edge(clk_i) then
      if rd_byte_stall_s = '1' then
        rd_byte_ready_s <= '0';
      elsif rd_byte_backpressure_s = '1' then
        -- Период 4 такта: 1 такт паузы, 3 такта готовности (skid на beat).
        if bp_count_s = 3 then
          bp_count_s <= 0;
        else
          bp_count_s <= bp_count_s + 1;
        end if;
        if bp_count_s = 0 then
          rd_byte_ready_s <= '0';
        else
          rd_byte_ready_s <= '1';
        end if;
      else
        bp_count_s <= 0;
        rd_byte_ready_s <= '1';
      end if;
    end if;
  end process rd_byte_backpressure_clock;

  -- Приём байт от DOUT.
  rd_byte_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      rd_byte_count_s <= 0;
    elsif rising_edge(clk_i) then
      if rd_byte_clear_s = '1' then
        rd_byte_count_s <= 0;
      elsif rd_byte_pair_valid_i = '1' and rd_byte_ready_s = '1' then
        if rd_byte_count_s + 1 < 256 then
          rd_byte_buffer_s(rd_byte_count_s) <= rd_byte_pair_data_i(7 downto 0);
          rd_byte_buffer_s(rd_byte_count_s + 1) <= rd_byte_pair_data_i(15 downto 8);
          rd_byte_count_s <= rd_byte_count_s + 2;
        end if;
      elsif rd_byte_valid_i = '1' and rd_byte_ready_s = '1' then
        if rd_byte_count_s < 256 then
          rd_byte_buffer_s(rd_byte_count_s) <= rd_byte_data_i;
          rd_byte_count_s <= rd_byte_count_s + 1;
        end if;
      end if;
    end if;
  end process rd_byte_process;

  -- Сценарий.
  test_process : process

    procedure start_tx(len : natural) is
    begin
      wr_byte_len_s    <= len;
      wr_byte_active_s <= '1';
      wr_byte_new_s    <= '1';
      wait until rising_edge(clk_i);
      wr_byte_new_s <= '0';
    end procedure;

    procedure set_wr_byte_1(b : byte_t) is
    begin
      wr_byte_queue_s(0) <= b;
      start_tx(1);
    end procedure;

    procedure set_wr_byte_4(b0, b1, b2, b3 : byte_t) is
    begin
      wr_byte_queue_s(0) <= b0;
      wr_byte_queue_s(1) <= b1;
      wr_byte_queue_s(2) <= b2;
      wr_byte_queue_s(3) <= b3;
      start_tx(4);
    end procedure;

    procedure set_wr_byte_const(len : natural; b : byte_t) is
    begin
      for i in 0 to len - 1 loop
        wr_byte_queue_s(i) <= b;
      end loop;
      start_tx(len);
    end procedure;

    procedure set_wr_byte_5(b0, b1, b2, b3, b4 : byte_t) is
    begin
      wr_byte_queue_s(0) <= b0;
      wr_byte_queue_s(1) <= b1;
      wr_byte_queue_s(2) <= b2;
      wr_byte_queue_s(3) <= b3;
      wr_byte_queue_s(4) <= b4;
      start_tx(5);
    end procedure;

    procedure set_wr_byte_pattern(len : natural; first : byte_t) is
    begin
      for i in 0 to len - 1 loop
        wr_byte_queue_s(i) <= conv_std_logic_vector(conv_integer(first) + i, 8);
      end loop;
      start_tx(len);
    end procedure;

    procedure clear_rx is
    begin
      rd_byte_clear_s <= '1';
      wait until rising_edge(clk_i);
      rd_byte_clear_s <= '0';
    end procedure;

    -- Хост обязан выдавать команды только при R/B# = 1 (ONFI 2.0, §2.15).
    procedure wait_rb_ready is
      variable start_v : time;
    begin
      start_v := now;
      while to_X01(rb_n_i) /= '1' loop
        if now - start_v > RB_TIMEOUT_G then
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
      variable timeout_v : natural := 0;
      variable done_v    : boolean := false;
    begin
      wait_rb_ready;
      -- В тестере роль верхнего FSM: tRR от готовности R/B# до первого RE#/DQS read.
      if kind = CYCLE_DOUT then
        wait for C_T_RR_WAIT_C;
      end if;
      while rsp_async_i.ready /= '1' loop
        assert timeout_v < C_WAIT_CYCLES_C
          report "Async cycle ready timeout"
          severity failure;
        timeout_v := timeout_v + 1;
        wait until rising_edge(clk_i);
      end loop;
      req_async_o.kind     <= kind;
      req_async_o.len      <= conv_std_logic_vector(len, req_async_o.len'length);
      req_async_o.delay_ns <= conv_std_logic_vector(delay_ns, req_async_o.delay_ns'length);
      req_async_o.repeat   <= rep;
      req_async_o.start    <= '1';
      wait until rising_edge(clk_i);
      req_async_o.start    <= '0';
      for timeout_i in 0 to C_WAIT_CYCLES_C loop
        wait until rising_edge(clk_i);
        if rsp_async_i.done = '1' then
          done_v := true;
          exit;
        end if;
      end loop;
      assert done_v
        report "Async cycle timeout"
        severity failure;
      assert rsp_async_i.error = '0'
        report "Async cycle error" severity failure;
      wait until rising_edge(clk_i);
    end procedure;

    procedure sync_cycle_begin(
      kind     : onfi_cycle_t;
      len      : natural;
      delay_ns : natural;
      rep      : std_logic
    ) is
      variable timeout_v : natural := 0;
    begin
      wait_rb_ready;
      -- В тестере роль верхнего FSM: tRR от готовности R/B# до первого RE#/DQS read.
      if kind = CYCLE_DOUT then
        wait for C_T_RR_WAIT_C;
      end if;
      while rsp_sync_i.ready /= '1' loop
        assert timeout_v < C_WAIT_CYCLES_C
          report "Sync cycle ready timeout"
          severity failure;
        timeout_v := timeout_v + 1;
        wait until rising_edge(clk_i);
      end loop;
      req_sync_o.kind     <= kind;
      req_sync_o.len      <= conv_std_logic_vector(len, req_sync_o.len'length);
      req_sync_o.delay_ns <= conv_std_logic_vector(delay_ns, req_sync_o.delay_ns'length);
      req_sync_o.repeat   <= rep;
      req_sync_o.start    <= '1';
      wait until rising_edge(clk_i);
      req_sync_o.start    <= '0';
    end procedure;

    procedure sync_cycle_wait(
      expect_error : boolean;
      context_msg  : string
    ) is
      variable done_v : boolean := false;
    begin
      for timeout_i in 0 to C_WAIT_CYCLES_C loop
        wait until rising_edge(clk_i);
        if rsp_sync_i.done = '1' then
          done_v := true;
          exit;
        end if;
      end loop;
      assert done_v
        report "Sync cycle timeout: " & context_msg
        severity failure;
      if expect_error then
        assert rsp_sync_i.error = '1'
          report "Sync cycle expected error: " & context_msg
          severity failure;
      else
        assert rsp_sync_i.error = '0'
          report "Sync cycle unexpected error: " & context_msg
          severity failure;
      end if;
      wait until rising_edge(clk_i);
    end procedure;

    procedure sync_cycle(
      kind     : onfi_cycle_t;
      len      : natural;
      delay_ns : natural;
      rep      : std_logic
    ) is
    begin
      sync_cycle_begin(kind, len, delay_ns, rep);
      sync_cycle_wait(false, "sync cycle");
    end procedure;

    -- Обёртки над отдельными циклами.
    procedure async_cmd(b : byte_t) is
    begin
      set_wr_byte_1(b);
      async_cycle(CYCLE_CMD, 1, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure async_addr(b : byte_t) is
    begin
      set_wr_byte_1(b);
      async_cycle(CYCLE_ADDR, 1, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure async_addr_5(b0, b1, b2, b3, b4 : byte_t) is
    begin
      set_wr_byte_5(b0, b1, b2, b3, b4);
      async_cycle(CYCLE_ADDR, 5, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure async_din_4(b0, b1, b2, b3 : byte_t) is
    begin
      set_wr_byte_4(b0, b1, b2, b3);
      async_cycle(CYCLE_DIN, 4, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure async_din_pattern(len : natural; first : byte_t) is
    begin
      set_wr_byte_pattern(len, first);
      async_cycle(CYCLE_DIN, len, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure async_dout(len : natural) is
    begin
      clear_rx;
      async_cycle(CYCLE_DOUT, len, 0, '0');
      assert rsp_async_i.bytes_done = len
        report "Async DOUT bytes_done: expected " & integer'image(len) &
               ", got " & integer'image(conv_integer(rsp_async_i.bytes_done))
        severity failure;
      wait for C_READ_RELEASE_WAIT_C;
      -- tRHW: RE# high -> WE# low перед следующей командой.
      async_cycle(CYCLE_IDLE, 0, 200, '0');
    end procedure;

    procedure async_idle(delay_ns : natural) is
    begin
      async_cycle(CYCLE_IDLE, 0, delay_ns, '0');
    end procedure;

    procedure sync_cmd(b : byte_t) is
    begin
      set_wr_byte_1(b);
      sync_cycle(CYCLE_CMD, 1, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure sync_addr(b : byte_t) is
    begin
      set_wr_byte_1(b);
      sync_cycle(CYCLE_ADDR, 1, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure sync_addr_5(b0, b1, b2, b3, b4 : byte_t) is
    begin
      set_wr_byte_5(b0, b1, b2, b3, b4);
      sync_cycle(CYCLE_ADDR, 5, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure sync_din_4(b0, b1, b2, b3 : byte_t) is
    begin
      set_wr_byte_4(b0, b1, b2, b3);
      sync_cycle(CYCLE_DIN, 4, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure sync_din_pattern(len : natural; first : byte_t) is
    begin
      set_wr_byte_pattern(len, first);
      sync_cycle(CYCLE_DIN, len, 0, '0');
      wr_byte_active_s <= '0';
    end procedure;

    procedure sync_dout(len : natural; rep : std_logic) is
    begin
      clear_rx;
      sync_cycle(CYCLE_DOUT, len, 0, rep);
      assert rsp_sync_i.bytes_done = len
        report "Sync DOUT bytes_done: expected " & integer'image(len) &
               ", got " & integer'image(conv_integer(rsp_sync_i.bytes_done))
        severity failure;
      wait for C_SYNC_CYCLE_GAP_C;
    end procedure;

    procedure sync_idle(delay_ns : natural) is
    begin
      sync_cycle(CYCLE_IDLE, 0, delay_ns, '0');
    end procedure;

    -- Reset (FFh) — первая команда после power-up.
    procedure reset_nand is
    begin
      async_cmd(x"FF");
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
    end procedure;

    -- Set Features: EFh, FA=01h, P1..P4 = 15 00 00 00 (sync mode 5).
    procedure set_features_async is
    begin
      async_cmd(x"EF");
      async_addr(x"01");
      async_idle(200);
      async_din_4(x"15", x"00", x"00", x"00");
      wait for C_SET_FEATURES_WAIT_C;
      wait_rb_ready;
    end procedure;

    procedure set_features_sync is
    begin
      sync_cmd(x"EF");
      sync_addr(x"01");
      sync_idle(200);
      sync_din_4(x"15", x"00", x"00", x"00");
      wait for C_SET_FEATURES_WAIT_C;
      wait_rb_ready;
    end procedure;

    procedure read_status_async is
    begin
      async_cmd(x"70");
      async_idle(120);
      async_dout(1);
      assert rd_byte_count_s >= 1 and rd_byte_buffer_s(0) = C_STATUS_READY_C
        report "Async Read Status: expected E0, got " &
               to_hstring(rd_byte_buffer_s(0))
        severity failure;
    end procedure;

    procedure read_status_sync is
    begin
      sync_cmd(x"70");
      sync_idle(120);
      sync_dout(1, '1');
      assert rd_byte_count_s >= 1 and rd_byte_buffer_s(0) = C_STATUS_READY_C
        report "Sync Read Status: expected E0, got " &
               to_hstring(rd_byte_buffer_s(0))
        severity failure;
    end procedure;

    procedure read_id_async is
    begin
      async_cmd(x"90");
      async_addr(x"20");
      async_idle(120);
      async_dout(4);
      assert rd_byte_count_s >= 4 and
             rd_byte_buffer_s(0) = C_ONFI_O_C and
             rd_byte_buffer_s(1) = C_ONFI_N_C and
             rd_byte_buffer_s(2) = C_ONFI_F_C and
             rd_byte_buffer_s(3) = C_ONFI_I_C
        report "Async Read ID: expected ONFI signature, got " &
               to_hstring(rd_byte_buffer_s(0)) & to_hstring(rd_byte_buffer_s(1)) &
               to_hstring(rd_byte_buffer_s(2)) & to_hstring(rd_byte_buffer_s(3))
        severity failure;
    end procedure;

    procedure read_id_sync is
    begin
      sync_cmd(x"90");
      sync_addr(x"20");
      sync_idle(120);
      sync_dout(4, '1');
      assert rd_byte_count_s >= 4 and
             rd_byte_buffer_s(0) = C_ONFI_O_C and
             rd_byte_buffer_s(1) = C_ONFI_N_C and
             rd_byte_buffer_s(2) = C_ONFI_F_C and
             rd_byte_buffer_s(3) = C_ONFI_I_C
        report "Sync Read ID: expected ONFI signature, got " &
               to_hstring(rd_byte_buffer_s(0)) & to_hstring(rd_byte_buffer_s(1)) &
               to_hstring(rd_byte_buffer_s(2)) & to_hstring(rd_byte_buffer_s(3))
        severity failure;
    end procedure;

    procedure read_param_async is
    begin
      async_cmd(x"EC");
      async_addr(x"00");
      wait_rb_ready;
      async_idle(300);
      async_dout(4);
      assert rd_byte_count_s >= 4 and
             rd_byte_buffer_s(0) = C_ONFI_O_C and
             rd_byte_buffer_s(1) = C_ONFI_N_C and
             rd_byte_buffer_s(2) = C_ONFI_F_C and
             rd_byte_buffer_s(3) = C_ONFI_I_C
        report "Async Read Parameter Page: expected ONFI signature, got " &
               to_hstring(rd_byte_buffer_s(0)) & to_hstring(rd_byte_buffer_s(1)) &
               to_hstring(rd_byte_buffer_s(2)) & to_hstring(rd_byte_buffer_s(3))
        severity failure;
    end procedure;

    -- Read Parameter Page — обычный DDR-доступ (Repeat Bytes не используется).
    -- Читаем 8 байт, чтобы проверить не только сигнатуру, но и то, что
    -- приёмник не теряет байты на соседних фронтах DQS.
    procedure read_param_sync is
    begin
      sync_cmd(x"EC");
      sync_addr(x"00");
      wait_rb_ready;
      sync_idle(200);
      sync_dout(8, '0');
      assert rd_byte_count_s >= 8 and
             rd_byte_buffer_s(0) = C_ONFI_O_C and
             rd_byte_buffer_s(1) = C_ONFI_N_C and
             rd_byte_buffer_s(2) = C_ONFI_F_C and
             rd_byte_buffer_s(3) = C_ONFI_I_C
        report "Sync Read Parameter Page: expected 8 bytes and ONFI signature, got " &
               integer'image(rd_byte_count_s) & " bytes: " &
               to_hstring(rd_byte_buffer_s(0)) & to_hstring(rd_byte_buffer_s(1)) &
               to_hstring(rd_byte_buffer_s(2)) & to_hstring(rd_byte_buffer_s(3))
        severity failure;
    end procedure;

    -- Page Program: 80h + 5-байтовый адрес + 8 байт данных + 10h.
    procedure program_page_async is
    begin
      async_cmd(x"80");
      async_addr_5(x"00", x"00", x"00", x"00", x"00");
      async_din_pattern(8, C_ASYNC_PAGE_START_C);
      async_cmd(x"10");
      -- tWB: дать R/B# успеть стать busy, затем ждать tPROG.
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
    end procedure;

    procedure read_page_async is
    begin
      async_cmd(x"00");
      async_addr_5(x"00", x"00", x"00", x"00", x"00");
      async_cmd(x"30");
      -- tWB: дать R/B# успеть стать busy, затем ждать tR.
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
      async_idle(300);
      async_dout(8);
      assert rd_byte_count_s >= 8
        report "Async Page Read: expected 8 bytes, got " &
               integer'image(rd_byte_count_s)
        severity failure;
      for i in 0 to 7 loop
        assert rd_byte_buffer_s(i) =
               conv_std_logic_vector(conv_integer(C_ASYNC_PAGE_START_C) + i, 8)
          report "Async Page Read: byte " & integer'image(i) &
                 " mismatch, got " & to_hstring(rd_byte_buffer_s(i))
          severity failure;
      end loop;
    end procedure;

    procedure program_page_sync is
    begin
      sync_cmd(x"80");
      sync_addr_5(x"00", x"00", x"01", x"00", x"00");
      -- tADL: адрес -> данные.
      sync_idle(200);
      sync_din_pattern(8, C_SYNC_PAGE_START_C);
      sync_cmd(x"10");
      -- tWB: дать R/B# успеть стать busy, затем ждать tPROG.
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
    end procedure;

    -- Программирование страницы с задержкой wr_byte_valid на старте DIN:
    -- SyncDinCycleFsm должен ждать в ALIGN2, не запускать DATA/DQS и затем
    -- корректно передать весь payload, когда wr_byte_valid появится.
    procedure program_page_sync_delayed_tx is
    begin
      sync_cmd(x"80");
      sync_addr_5(x"00", x"00", x"02", x"00", x"00");
      sync_idle(200);
      set_wr_byte_pattern(8, C_SYNC_DELAYED_START_C);
      wr_byte_gate_s <= '0';
      sync_cycle_begin(CYCLE_DIN, 8, 0, '0');
      wait for C_DELAYED_TX_WAIT_C;
      assert rsp_sync_i.done = '0'
        report "Sync DIN: cycle must not finish without wr_byte_valid"
        severity failure;
      wr_byte_gate_s <= '1';
      sync_cycle_wait(false, "Sync DIN delayed wr_byte_valid");
      wr_byte_active_s <= '0';
      sync_cmd(x"10");
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
    end procedure;

    procedure read_page_sync(page : byte_t; first : byte_t) is
    begin
      sync_cmd(x"00");
      sync_addr_5(x"00", x"00", page, x"00", x"00");
      sync_cmd(x"30");
      -- tWB: дать R/B# успеть стать busy, затем ждать tR.
      wait for C_RB_BUSY_GUARD_C;
      wait_rb_ready;
      sync_idle(300);
      sync_dout(8, '0');
      assert rd_byte_count_s >= 8
        report "Sync Page Read: expected 8 bytes, got " &
               integer'image(rd_byte_count_s)
        severity failure;
      report "Sync Page Read bytes: " &
             to_hstring(rd_byte_buffer_s(0)) & " " & to_hstring(rd_byte_buffer_s(1)) & " " &
             to_hstring(rd_byte_buffer_s(2)) & " " & to_hstring(rd_byte_buffer_s(3)) & " " &
             to_hstring(rd_byte_buffer_s(4)) & " " & to_hstring(rd_byte_buffer_s(5)) & " " &
             to_hstring(rd_byte_buffer_s(6)) & " " & to_hstring(rd_byte_buffer_s(7));
      for i in 0 to 7 loop
        assert rd_byte_buffer_s(i) =
               conv_std_logic_vector(conv_integer(first) + i, 8)
          report "Sync Page Read: byte " & integer'image(i) &
                 " mismatch, got " & to_hstring(rd_byte_buffer_s(i))
          severity failure;
      end loop;
    end procedure;

    -- Пропажа wr_byte_valid уже в DATA (в т.ч. Repeat Bytes): цикл должен
    -- завершиться с error=1, не передавая stale repeat_hold.
    procedure test_sync_din_missing_mid(
      rep : std_logic;
      len : natural
    ) is
      variable fired_v : natural := 0;
    begin
      if rep = '1' then
        set_wr_byte_const(len, x"A5");
      else
        set_wr_byte_const(len, x"5A");
      end if;
      wr_byte_gate_s <= '1';
      sync_cycle_begin(CYCLE_DIN, len, 0, rep);
      for timeout_i in 0 to C_WAIT_CYCLES_C loop
        wait until rising_edge(clk_i);
        if (wr_byte_valid_s = '1' and wr_byte_ready_i = '1') or
           (wr_byte_pair_valid_s = '1' and wr_byte_pair_ready_i = '1') then
          fired_v := fired_v + 1;
          exit;
        end if;
      end loop;
      assert fired_v > 0
        report "Sync DIN missing-mid test: write-byte handshake did not happen"
        severity failure;
      wr_byte_gate_s <= '0';
      sync_cycle_wait(true, "Sync DIN missing wr_byte_valid mid-DATA");
      wr_byte_gate_s <= '1';
      wr_byte_active_s <= '0';
      wait until rising_edge(clk_i);
    end procedure;

    -- Переполнение skid-буфера Sync DOUT при длительной паузе rd_byte_ready:
    -- должен появиться error=1, а не потеря байта.
    procedure test_sync_dout_overflow is
    begin
      sync_cmd(x"EC");
      sync_addr(x"00");
      wait_rb_ready;
      sync_idle(200);
      clear_rx;
      rd_byte_stall_s <= '1';
      wait until rising_edge(clk_i);
      sync_cycle_begin(CYCLE_DOUT, 8, 0, '0');
      sync_cycle_wait(true, "Sync DOUT skid buffer overflow");
      rd_byte_stall_s <= '0';
      wait until rising_edge(clk_i);
      wait for C_SYNC_CYCLE_GAP_C;
    end procedure;

    -- Граничные случаи: len=0 для DOUT/DIN и delay_ns=0 для IDLE.
    procedure test_zero_len_async is
    begin
      async_cycle(CYCLE_DOUT, 0, 0, '0');
      assert rsp_async_i.bytes_done = 0
        report "Async zero-length DOUT: bytes_done /= 0" severity failure;
      async_cycle(CYCLE_IDLE, 0, 0, '0');
      async_cycle(CYCLE_DIN, 0, 0, '0');
    end procedure;

    procedure test_zero_len_sync is
    begin
      sync_cycle(CYCLE_DOUT, 0, 0, '0');
      assert rsp_sync_i.bytes_done = 0
        report "Sync zero-length DOUT: bytes_done /= 0" severity failure;
      sync_cycle(CYCLE_IDLE, 0, 0, '0');
      sync_cycle(CYCLE_DIN, 0, 0, '0');
    end procedure;

  begin
    req_async_o <= (kind => CYCLE_IDLE, start => '0', len => (others => '0'),
      delay_ns => (others => '0'), repeat => '0');
    req_sync_o  <= (kind => CYCLE_IDLE, start => '0', len => (others => '0'),
      delay_ns => (others => '0'), repeat => '0');

    wait until rst_ni = '1';
    -- Дать NAND прийти в себя после включения питания.
    wait for POWER_UP_TIME_G;
    wait_rb_ready;

    -- 0. Reset (FFh).
    reset_nand;

    -- 1. Async-циклы.
    read_status_async;
    read_id_async;
    read_param_async;
    program_page_async;
    read_page_async;
    test_zero_len_async;
    set_features_async;

    -- 2. Переход в sync.
    wait for C_MODE_SWITCH_WAIT_C;
    mode_ss_s <= '1';
    -- После старта CLK модель делает внутренний reset смены timing mode.
    wait for C_MODE_SWITCH_WAIT_C;
    wait_rb_ready;
    wait for C_MODE_SWITCH_WAIT_C;

    -- 3. Sync-циклы.
    read_status_sync;
    read_id_sync;
    read_param_sync;
    test_zero_len_sync;
    set_features_sync;
    read_status_sync;
    program_page_sync;
    read_page_sync(x"01", C_SYNC_PAGE_START_C);

    -- Sync DOUT с периодическими паузами rd_byte_ready (skid-буфер).
    rd_byte_backpressure_s <= '1';
    read_page_sync(x"01", C_SYNC_PAGE_START_C);
    rd_byte_backpressure_s <= '0';
    wait until rising_edge(clk_i);

    -- Sync DIN с пропажей wr_byte_valid на старте ALIGN2/ALIGN1.
    program_page_sync_delayed_tx;
    read_page_sync(x"02", C_SYNC_DELAYED_START_C);

    -- Нарушение контракта wr_byte_valid в середине DATA и переполнение DOUT.
    test_sync_din_missing_mid('0', 6);
    test_sync_din_missing_mid('1', 4);
    test_sync_dout_overflow;

    report "TEST PASSED" severity note;
    wait;
  end process test_process;

end architecture;
