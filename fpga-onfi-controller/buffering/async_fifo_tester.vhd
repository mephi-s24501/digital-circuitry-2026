library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity async_fifo_tester is
  generic (
    DATA_WIDTH_G    : positive := 8;
    ADDRESS_WIDTH_G : positive := 2;
    PROFILE_G       : natural range 0 to 8 := 0
  );
  port (
    wr_clk_o     : out std_logic := '0';
    rd_clk_o     : out std_logic := '0';
    nrst_no      : out std_logic;
    wr_req_o     : out std_logic;
    rd_req_o     : out std_logic;
    write_data_o : out std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    dout_i       : in  std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    wr_full_i    : in  std_logic;
    rd_empty_i   : in  std_logic;
    wr_usedw_i   : in  std_logic_vector(ADDRESS_WIDTH_G downto 0);
    rd_usedw_i   : in  std_logic_vector(ADDRESS_WIDTH_G downto 0)
  );
end entity;

architecture test of async_fifo_tester is
  constant SETTLE_C    : time := 100 ps;
  constant DEPTH_C     : positive := 2 ** ADDRESS_WIDTH_G;
  type periods_t is array (0 to 2) of time;
  constant PERIODS_C   : periods_t := (20 ns, 8 ns, 2500 ns);
  constant WR_PERIOD_C : time := PERIODS_C(PROFILE_G / 3);
  constant RD_PERIOD_C : time := PERIODS_C(PROFILE_G mod 3);
  subtype word_t is std_logic_vector(DATA_WIDTH_G - 1 downto 0);

  function word(value : natural) return word_t is
  begin
    return std_logic_vector(resize(to_unsigned(value, 31), DATA_WIDTH_G));
  end function;
begin
  wr_clk_o <= not wr_clk_o after WR_PERIOD_C / 2;
  rd_clk_o <= not rd_clk_o after RD_PERIOD_C / 2;

  stimulus : process
    procedure write_word(value : natural) is
    begin
      wait until falling_edge(wr_clk_o);
      write_data_o <= word(value);
      wr_req_o <= '1';
      wait until rising_edge(wr_clk_o);
      wait for SETTLE_C;
      wr_req_o <= '0';
    end procedure;

    procedure read_word(expected : natural) is
    begin
      wait until falling_edge(rd_clk_o);
      rd_req_o <= '1';
      wait until rising_edge(rd_clk_o);
      assert rd_empty_i = '0' and dout_i = word(expected)
        report "Incorrect word on read edge, expected " & integer'image(expected) severity failure;
      wait for SETTLE_C;
      rd_req_o <= '0';
    end procedure;

    procedure wait_wr_clk(periods : natural) is
    begin
      for i in 1 to periods loop
        wait until rising_edge(wr_clk_o);
      end loop;
    end procedure wait_wr_clk;

    procedure wait_rd_clk(periods : natural) is
    begin
      for i in 1 to periods loop
        wait until rising_edge(rd_clk_o);
      end loop;
    end procedure wait_rd_clk;

    procedure reset_fifo is
    begin
      nrst_no <= '0';
      wait for SETTLE_C;
      assert wr_full_i = '1' and rd_empty_i = '1' and
             unsigned(wr_usedw_i) = 0 and unsigned(rd_usedw_i) = 0 and dout_i = word(0)
        report "Reset failed to clear the FIFO interface" severity failure;
      nrst_no <= '1';
      wait until rising_edge(wr_clk_o);
      wait for SETTLE_C;
      assert wr_full_i = '0' and unsigned(wr_usedw_i) = 0
        report "Writer did not become ready after reset" severity failure;
    end procedure;
    variable start_time_v : time;
  begin
    wr_req_o <= '0';
    rd_req_o <= '0';
    write_data_o <= word(0);
    nrst_no <= '0';

    -- Проверка ожидания нуля, одного и нескольких фронтов обоих тактов.
    wait_wr_clk(1);
    start_time_v := now;
    wait_wr_clk(0);
    assert now = start_time_v report "wait_wr_clk(0) waited" severity failure;
    wait_wr_clk(1);
    assert now = start_time_v + WR_PERIOD_C report "wait_wr_clk(1) failed" severity failure;
    start_time_v := now;
    wait_wr_clk(3);
    assert now = start_time_v + 3 * WR_PERIOD_C report "wait_wr_clk(3) failed" severity failure;

    wait_rd_clk(1);
    start_time_v := now;
    wait_rd_clk(0);
    assert now = start_time_v report "wait_rd_clk(0) waited" severity failure;
    wait_rd_clk(1);
    assert now = start_time_v + RD_PERIOD_C report "wait_rd_clk(1) failed" severity failure;
    start_time_v := now;
    wait_rd_clk(3);
    assert now = start_time_v + 3 * RD_PERIOD_C report "wait_rd_clk(3) failed" severity failure;
    report "PASS clock wait procedures";
    reset_fifo;

    -- Первое слово видно до запроса. При паузе оно остаётся на выходе.
    write_word(1);
    for i in 1 to 2 loop
      wait until rising_edge(rd_clk_o);
      wait for SETTLE_C;
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "Word visible before the pointer crossed both synchronizer stages" severity failure;
    end loop;
    wait until rising_edge(rd_clk_o);
    wait for SETTLE_C;
    assert rd_empty_i = '0' and unsigned(rd_usedw_i) = 1 and dout_i = word(1)
      report "First word did not appear before rd_req" severity failure;
    wait until rising_edge(rd_clk_o);
    wait for SETTLE_C;
    assert dout_i = word(1) and unsigned(rd_usedw_i) = 1
      report "Head changed while the reader was idle" severity failure;

    -- В очереди одно слово. Каждый порт получает запрос ровно на один свой такт.
    write_data_o <= word(2);
    wr_req_o <= '1', '0' after WR_PERIOD_C;
    rd_req_o <= '1', '0' after RD_PERIOD_C;
    if WR_PERIOD_C > RD_PERIOD_C then
      wait for WR_PERIOD_C;
    else
      wait for RD_PERIOD_C;
    end if;
    wait_rd_clk(3);
    wait for SETTLE_C;
    assert rd_empty_i = '0' and unsigned(rd_usedw_i) = 1 and dout_i = word(2)
      report "Overlapping read and write lost the replacement word" severity failure;
    read_word(2);
    wait_wr_clk(3);
    wait for SETTLE_C;
    assert wr_full_i = '0' and unsigned(wr_usedw_i) = 0
      report "Writer did not observe the read" severity failure;
    report "PASS show-ahead, pause and concurrent requests";

    -- Записываем и считываем всю RAM с переходом указателей через границу.
    for i in 1 to DEPTH_C loop
      assert wr_full_i = '0' report "Full asserted early" severity failure;
      write_word(i);
      assert unsigned(wr_usedw_i) = i report "Incorrect write count" severity failure;
    end loop;
    assert wr_full_i = '1' report "Missing full flag" severity failure;
    write_word(0);
    assert wr_full_i = '1' and unsigned(wr_usedw_i) = DEPTH_C
      report "Write while full changed the FIFO" severity failure;
    wait_rd_clk(3);
    wait for SETTLE_C;
    assert unsigned(rd_usedw_i) = DEPTH_C report "Reader did not see a full FIFO" severity failure;

    for i in 1 to DEPTH_C loop
      read_word(i);
      assert unsigned(rd_usedw_i) = DEPTH_C - i report "Incorrect read count" severity failure;
    end loop;
    assert rd_empty_i = '1' report "Missing empty flag after last word" severity failure;
    rd_req_o <= '1';
    wait until rising_edge(rd_clk_o);
    wait for SETTLE_C;
    rd_req_o <= '0';
    assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0 and dout_i = word(DEPTH_C)
      report "Read while empty changed the FIFO" severity failure;
    report "PASS fill, wrap, consecutive reads, overflow and underflow";

    -- Короткий сброс непустой очереди между фронтами обоих тактов.
    wait_wr_clk(3);
    wait for SETTLE_C;
    write_word(3);
    wait_rd_clk(3);
    wait for SETTLE_C;
    assert rd_empty_i = '0' and dout_i = word(3) report "Missing word before reset" severity failure;
    reset_fifo;
    write_word(4);
    wait_rd_clk(3);
    wait for SETTLE_C;
    read_word(4);
    assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
      report "Stale word survived reset" severity failure;
    report "PASS reset of a nonempty FIFO and restart";
    report "PASS FIFO wr_period=" & time'image(WR_PERIOD_C) & " rd_period=" & time'image(RD_PERIOD_C);
    std.env.finish;
    wait;
  end process stimulus;
end architecture;
