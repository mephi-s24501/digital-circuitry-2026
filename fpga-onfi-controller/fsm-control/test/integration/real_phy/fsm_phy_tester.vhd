library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

-- Передаёт полные пакеты Avalon и проверяет каждое принятое слово ответа.
-- Ожидаемые статус и данные соответствуют профилю Micron NAND из тестов PHY.
entity fsm_phy_tester is
  port (
    slave_clk_i : in std_logic;
    master_clk_i : in std_logic;
    rst_no : out std_logic;
    input_o : out std_logic_vector(63 downto 0);
    valid_o : out std_logic;
    sop_o : out std_logic;
    eop_o : out std_logic;
    ready_i : in std_logic;
    output_i : in std_logic_vector(63 downto 0);
    out_valid_i : in std_logic;
    out_ready_o : out std_logic;
    out_sop_i : in std_logic;
    out_eop_i : in std_logic
  );
end entity;

architecture sim of fsm_phy_tester is
  subtype word_t is std_logic_vector(63 downto 0);
  function header(opcode : std_logic_vector(7 downto 0);
                  id : std_logic_vector(15 downto 0); len : natural) return word_t is
  begin
    return (63 downto 34 => '0') & conv_std_logic_vector(len, 10) & id & opcode;
  end function;
begin
  watchdog : process
  begin
    wait for 200 ms;
    assert false report "FSM/PHY integration timeout" severity failure;
  end process watchdog;

  stimulus : process
    procedure send(data : word_t; sop, eop : std_logic) is
    begin
      input_o <= data;
      sop_o <= sop;
      eop_o <= eop;
      valid_o <= '1';
      wait until rising_edge(slave_clk_i) and ready_i = '1';
      valid_o <= '0';
    end procedure;
    procedure receive(data : word_t; sop, eop : std_logic) is
    begin
      out_ready_o <= '1';
      wait until rising_edge(master_clk_i) and out_valid_i = '1';
      assert output_i = data and out_sop_i = sop and out_eop_i = eop
        report "Unexpected Avalon response: " & to_hstring(output_i) &
               ", expected: " & to_hstring(data) severity failure;
      out_ready_o <= '0';
    end procedure;
  begin
    rst_no <= '0';
    input_o <= (others => '0');
    valid_o <= '0'; sop_o <= '0'; eop_o <= '0'; out_ready_o <= '0';
    wait for 1 us;
    rst_no <= '1';

    -- Стартовый Reset формируется FSM и не создаёт ответа Avalon.
    -- Записываем девять байтов в столбец 0, строку 0. К крайним байтам применяются маски.
    send(header(x"80", x"0101", 9), '1', '0');
    send(x"C07F000000000000", '0', '0');
    send(x"08070605040302FF", '0', '0');
    send(x"BBBBBBBBBBBBBB09", '0', '1');
    -- Удерживаем READY в нуле после появления первого действительного слова ответа.
    if out_valid_i /= '1' then
      wait until out_valid_i = '1';
    end if;
    for i in 1 to 20 loop
      wait until rising_edge(master_clk_i);
      assert out_valid_i = '1' and output_i = header(x"80", x"0101", 0) and
             out_sop_i = '1' and out_eop_i = '0'
        report "Response changed during backpressure" severity failure;
    end loop;
    receive(header(x"80", x"0101", 0), '1', '0');
    receive(x"00000000FFFFE000", '0', '1');

    -- Читаем ту же страницу; сравниваем оба слова и границы пакета.
    send(header(x"00", x"0102", 9), '1', '0');
    send(x"FFFF000000000000", '0', '1');
    receive(header(x"00", x"0102", 9), '1', '0');
    receive(x"00000000FFFF0000", '0', '0');
    receive(x"080706050403027F", '0', '0');
    receive(x"0000000000000000", '0', '1');

    -- Переход режима и значение Get Features соответствуют тесту команды PHY.
    send(header(x"EF", x"0103", 4), '1', '0');
    send(x"FFFF000000000001", '0', '0');
    send(x"0000000000000015", '0', '1');
    receive(header(x"EF", x"0103", 0), '1', '0');
    receive(x"00000000FFFF0000", '0', '1');
    send(header(x"EE", x"0104", 4), '1', '0');
    send(x"FFFF000000000001", '0', '1');
    receive(header(x"EE", x"0104", 4), '1', '0');
    receive(x"00000000FFFF0000", '0', '0');
    receive(x"0000000000000015", '0', '1');

    out_ready_o <= '1';
    for i in 1 to 30 loop
      wait until rising_edge(master_clk_i);
      assert out_valid_i = '0' report "Unexpected extra response" severity failure;
    end loop;
    report "PASS: real PHY and NAND model" severity note;
    std.env.finish;
  end process stimulus;
end architecture;
