library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity async_fifo_tester is
  generic (
    data_width_g    : positive := 8;
    address_width_g : positive := 2;
    wr_period       : time := 20 ns;
    rd_period       : time := 8 ns
  );
  port (
    wr_clk, rd_clk       : out std_logic := '0';
    nRst                 : out std_logic;
    done                 : out boolean := false;
    wr_req, rd_req       : out std_logic;
    write_data           : out std_logic_vector(data_width_g - 1 downto 0);
    dout                 : in  std_logic_vector(data_width_g - 1 downto 0);
    wr_full, rd_empty    : in  std_logic;
    wr_usedw, rd_usedw   : in  std_logic_vector(address_width_g downto 0)
  );
end entity;

architecture test of async_fifo_tester is
  constant settle    : time := 100 ps;
  constant depth     : positive := 2 ** address_width_g;
  subtype word_t is std_logic_vector(data_width_g - 1 downto 0);

  function word(value : natural) return word_t is
  begin
    return std_logic_vector(resize(to_unsigned(value, 31), data_width_g));
  end function;
begin
  wr_clk <= not wr_clk after wr_period / 2;
  rd_clk <= not rd_clk after rd_period / 2;

  stimulus : process
    procedure write_word(value : natural) is
    begin
      wait until falling_edge(wr_clk);
      write_data <= word(value);
      wr_req <= '1';
      wait until rising_edge(wr_clk);
      wait for settle;
      wr_req <= '0';
    end procedure;

    procedure read_word(expected : natural) is
    begin
      wait until falling_edge(rd_clk);
      rd_req <= '1';
      wait until rising_edge(rd_clk);
      assert rd_empty = '0' and dout = word(expected)
        report "Incorrect word on read edge, expected " & integer'image(expected) severity failure;
      wait for settle;
      rd_req <= '0';
    end procedure;

    -- Два фронта синхронизатора и один фронт для флага и счётчика.
    procedure wait_for_sync(signal clk : in std_logic) is
    begin
      for i in 1 to 3 loop
        wait until rising_edge(clk);
      end loop;
      wait for settle;
    end procedure;

    procedure reset_fifo is
    begin
      nRst <= '0';
      wait for settle;
      assert wr_full = '1' and rd_empty = '1' and
             unsigned(wr_usedw) = 0 and unsigned(rd_usedw) = 0 and dout = word(0)
        report "Reset failed to clear the FIFO interface" severity failure;
      nRst <= '1';
      wait until rising_edge(wr_clk);
      wait for settle;
      assert wr_full = '0' and unsigned(wr_usedw) = 0
        report "Writer did not become ready after reset" severity failure;
    end procedure;
  begin
    wr_req <= '0';
    rd_req <= '0';
    write_data <= word(0);
    reset_fifo;

    -- Первое слово видно до запроса. При паузе оно остаётся на выходе.
    write_word(1);
    for i in 1 to 2 loop
      wait until rising_edge(rd_clk);
      wait for settle;
      assert rd_empty = '1' and unsigned(rd_usedw) = 0
        report "Word visible before the pointer crossed both synchronizer stages" severity failure;
    end loop;
    wait until rising_edge(rd_clk);
    wait for settle;
    assert rd_empty = '0' and unsigned(rd_usedw) = 1 and dout = word(1)
      report "First word did not appear before rd_req" severity failure;
    wait until rising_edge(rd_clk);
    wait for settle;
    assert dout = word(1) and unsigned(rd_usedw) = 1
      report "Head changed while the reader was idle" severity failure;

    -- В очереди одно слово. Каждый порт получает запрос ровно на один свой такт.
    write_data <= word(2);
    wr_req <= '1', '0' after wr_period;
    rd_req <= '1', '0' after rd_period;
    if wr_period > rd_period then
      wait for wr_period;
    else
      wait for rd_period;
    end if;
    wait_for_sync(rd_clk);
    assert rd_empty = '0' and unsigned(rd_usedw) = 1 and dout = word(2)
      report "Overlapping read and write lost the replacement word" severity failure;
    read_word(2);
    wait_for_sync(wr_clk);
    assert wr_full = '0' and unsigned(wr_usedw) = 0
      report "Writer did not observe the read" severity failure;
    report "PASS show-ahead, pause and concurrent requests";

    -- Записываем и считываем всю RAM с переходом указателей через границу.
    for i in 1 to depth loop
      assert wr_full = '0' report "Full asserted early" severity failure;
      write_word(i);
      assert unsigned(wr_usedw) = i report "Incorrect write count" severity failure;
    end loop;
    assert wr_full = '1' report "Missing full flag" severity failure;
    write_word(0);
    assert wr_full = '1' and unsigned(wr_usedw) = depth
      report "Write while full changed the FIFO" severity failure;
    wait_for_sync(rd_clk);
    assert unsigned(rd_usedw) = depth report "Reader did not see a full FIFO" severity failure;

    for i in 1 to depth loop
      read_word(i);
      assert unsigned(rd_usedw) = depth - i report "Incorrect read count" severity failure;
    end loop;
    assert rd_empty = '1' report "Missing empty flag after last word" severity failure;
    rd_req <= '1';
    wait until rising_edge(rd_clk);
    wait for settle;
    rd_req <= '0';
    assert rd_empty = '1' and unsigned(rd_usedw) = 0 and dout = word(depth)
      report "Read while empty changed the FIFO" severity failure;
    report "PASS fill, wrap, consecutive reads, overflow and underflow";

    -- Короткий сброс непустой очереди между фронтами обоих тактов.
    wait_for_sync(wr_clk);
    write_word(3);
    wait_for_sync(rd_clk);
    assert rd_empty = '0' and dout = word(3) report "Missing word before reset" severity failure;
    reset_fifo;
    write_word(4);
    wait_for_sync(rd_clk);
    read_word(4);
    assert rd_empty = '1' and unsigned(rd_usedw) = 0
      report "Stale word survived reset" severity failure;
    report "PASS reset of a nonempty FIFO and restart";
    report "PASS FIFO wr_period=" & time'image(wr_period) & " rd_period=" & time'image(rd_period);
    done <= true;
    wait;
  end process;
end architecture;
