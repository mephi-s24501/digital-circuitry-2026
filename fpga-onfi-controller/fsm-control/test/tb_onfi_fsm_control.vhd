library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_onfi_fsm_control is
end entity;

architecture sim of tb_onfi_fsm_control is
  subtype word_t is std_logic_vector(63 downto 0);
  subtype enables_t is std_logic_vector(4 downto 0);
  signal clk_s : std_logic := '0';
  signal rst_n_s : std_logic := '0';
  signal req_s : word_t := (others => '0');
  signal wdata_s : word_t := (others => '0');
  signal completion_s : word_t := (others => '0');
  signal rdata_s : word_t := (others => '0');
  signal req_empty_s : std_logic := '1';
  signal wdata_empty_s : std_logic := '1';
  signal completion_empty_s : std_logic := '1';
  signal rdata_empty_s : std_logic := '1';
  signal req_rd_s : std_logic;
  signal wdata_rd_s : std_logic;
  signal completion_rd_s : std_logic;
  signal rdata_rd_s : std_logic;
  signal payload_s : word_t;
  signal hdr_s : word_t;
  signal resp_s : word_t;
  signal resp_data_s : word_t;
  signal err_s : word_t;
  signal payload_full_s : std_logic := '0';
  signal hdr_full_s : std_logic := '0';
  signal resp_full_s : std_logic := '0';
  signal resp_data_full_s : std_logic := '0';
  signal err_full_s : std_logic := '0';
  signal payload_wr_s : std_logic;
  signal hdr_wr_s : std_logic;
  signal resp_wr_s : std_logic;
  signal resp_data_wr_s : std_logic;
  signal err_wr_s : std_logic;
  signal writes_s : enables_t;
begin
  clk_s <= not clk_s after 5 ns;
  writes_s <= payload_wr_s & hdr_wr_s & resp_data_wr_s & resp_wr_s & err_wr_s;

  dut : entity work.onfi_fsm_control
    generic map (RDATA_WAIT_CYCLES_G => 4)
    port map (
      clk_i => clk_s,
      rst_ni => rst_n_s,
      req_hdr_data_i => req_s,
      req_hdr_empty_i => req_empty_s,
      req_hdr_rd_en_o => req_rd_s,
      req_wdata_data_i => wdata_s,
      req_wdata_empty_i => wdata_empty_s,
      req_wdata_rd_en_o => wdata_rd_s,
      hdr_in_data_o => hdr_s,
      hdr_in_full_i => hdr_full_s,
      hdr_in_wr_en_o => hdr_wr_s,
      payload_in_data_o => payload_s,
      payload_in_full_i => payload_full_s,
      payload_in_wr_en_o => payload_wr_s,
      hdr_out_data_i => completion_s,
      hdr_out_empty_i => completion_empty_s,
      hdr_out_rd_en_o => completion_rd_s,
      rdata_data_i => rdata_s,
      rdata_empty_i => rdata_empty_s,
      rdata_rd_en_o => rdata_rd_s,
      resp_hdr_data_o => resp_s,
      resp_hdr_full_i => resp_full_s,
      resp_hdr_wr_en_o => resp_wr_s,
      resp_rdata_data_o => resp_data_s,
      resp_rdata_full_i => resp_data_full_s,
      resp_rdata_wr_en_o => resp_data_wr_s,
      resp_err_data_o => err_s,
      resp_err_full_i => err_full_s,
      resp_err_wr_en_o => err_wr_s
    );

  watchdog : process
  begin
    wait for 30 us;
    assert false report "FSM stalled" severity failure;
  end process watchdog;

  check_fifo : process (clk_s)
  begin
    if rising_edge(clk_s) then
      assert (writes_s and (payload_full_s & hdr_full_s & resp_data_full_s & resp_full_s & err_full_s)) = "00000"
        report "Write to full FIFO" severity failure;
      assert (std_logic_vector'(req_rd_s & wdata_rd_s & completion_rd_s & rdata_rd_s) and
              (req_empty_s & wdata_empty_s & completion_empty_s & rdata_empty_s)) = "0000"
        report "Read from empty FIFO" severity failure;
    end if;
  end process check_fifo;

  stimulus : process
    -- В паузах и при чтении входов запрещена любая внеочередная запись.
    procedure quiet(cycles : positive := 1) is
    begin
      for i in 1 to cycles loop
        wait until rising_edge(clk_s);
        assert writes_s = "00000" report "Unexpected FIFO write: " & to_string(writes_s) severity failure;
      end loop;
    end procedure;

    procedure pop(signal data : out word_t; signal empty : out std_logic;
                  signal rd : in std_logic; value : word_t) is
    begin
      data <= value;
      empty <= '0';
      loop
        quiet;
        exit when rd = '1';
      end loop;
      empty <= '1';
    end procedure;

    procedure request(first, second : word_t) is
    begin
      pop(req_s, req_empty_s, req_rd_s, first);
      pop(req_s, req_empty_s, req_rd_s, second);
    end procedure;

    procedure complete(value : word_t) is
    begin
      pop(completion_s, completion_empty_s, completion_rd_s, value);
    end procedure;

    -- Каждое ожидаемое слово принимается на отдельном фронте.
    -- Одновременная запись данных и заголовка также считается ошибкой.
    procedure expect(channel : enables_t; signal data : in word_t; value : word_t) is
    begin
      wait until rising_edge(clk_s) and writes_s /= "00000";
      assert writes_s = channel
        report "Expected channel " & to_string(channel) & ", got " & to_string(writes_s) severity failure;
      assert data = value
        report "Expected " & to_hstring(value) & ", got " & to_hstring(data) severity failure;
    end procedure;

    procedure stall(signal full : out std_logic; cycles : positive := 3) is
    begin
      full <= '1';
      quiet(cycles);
      full <= '0';
    end procedure;

    procedure program_done(id : std_logic_vector(15 downto 0)) is
    begin
      complete(x"000000000000" & id);
      expect("01000", hdr_s, x"000002000070" & id);
      rdata_s <= x"0000000000000040";
      rdata_empty_s <= '0';
      quiet;
      complete(x"000000000002" & id);
      pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0000000000000040");
      expect("00010", resp_s, x"0000000000" & id & x"02");
      expect("00010", resp_s, x"00000000FFFF4000");
    end procedure;
  begin
    quiet(2);
    rst_n_s <= '1';

    -- Page Program из спецификации. REQ_WDATA доступна раньше REQ_HDR.
    wdata_s <= x"AAAAAA5544332211";
    wdata_empty_s <= '0';
    quiet(2);
    request(x"0000000005123402", x"00012345FFFF0000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAA5544332211");
    stall(payload_full_s, 5);
    expect("10000", payload_s, x"3322110000240345");
    stall(payload_full_s);
    expect("10000", payload_s, x"0000000000005544");
    stall(hdr_full_s);
    expect("01000", hdr_s, x"00000A6510801234");
    program_done(x"1234");

    -- 1023 байта: 128 входных слов и 129 выходных с учётом адреса.
    wdata_s <= x"0011223344556677";
    wdata_empty_s <= '0';
    quiet;
    request(x"00000003FF567802", x"00000000FFFF0000");
    for i in 0 to 127 loop
      pop(wdata_s, wdata_empty_s, wdata_rd_s, std_logic_vector(to_unsigned(i, 8)) & x"11223344556677");
    end loop;
    expect("10000", payload_s, x"5566770000000000");
    for i in 0 to 126 loop
      expect("10000", payload_s, x"556677" & std_logic_vector(to_unsigned(i, 8)) & x"11223344");
    end loop;
    stall(payload_full_s);
    expect("10000", payload_s, x"0000000011223344");
    expect("01000", hdr_s, x"0007FE6510805678");
    program_done(x"5678");

    -- Read: блокируем RESP_RDATA независимо от свободной RESP_HDR.
    request(x"0000000011ABCD01", x"00012345F00F0000");
    expect("10000", payload_s, x"0000000000240345");
    expect("01000", hdr_s, x"000022653000ABCD");
    rdata_s <= x"0123456789ABCDEF";
    rdata_empty_s <= '0';
    quiet(2);
    complete(x"000000000022ABCD");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0123456789ABCDEF");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"FEDCBA9876543210");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"AAAAAAAAAAAAAA55");
    -- Пока первый ответ заблокирован, в другой банк поступает второй.
    resp_data_full_s <= '1';
    request(x"0000000008456701", x"00000001FFFF0000");
    expect("10000", payload_s, x"0000000000000001");
    expect("01000", hdr_s, x"0000106530004567");
    complete(x"0000000000104567");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"CAFEBABEABBAABBA");
    quiet(4);
    resp_data_full_s <= '0';
    expect("00100", resp_data_s, x"0123456789ABCDEF");
    stall(resp_data_full_s);
    expect("00100", resp_data_s, x"FEDCBA9876543210");
    expect("00100", resp_data_s, x"0000000000000055");
    stall(resp_full_s);
    expect("00010", resp_s, x"0000000011ABCD01");
    stall(resp_full_s);
    expect("00010", resp_s, x"00000000F00F0000");

    expect("00100", resp_data_s, x"CAFEBABEABBAABBA");
    expect("00010", resp_s, x"0000000008456701");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Read Parameter Page: 768 байт без адреса в PAYLOAD_IN.
    request(x"0000000300010005", x"00000000FFFF0000");
    expect("01000", hdr_s, x"0006000000EC0100");
    complete(x"0000000006000100");
    for i in 0 to 95 loop
      pop(rdata_s, rdata_empty_s, rdata_rd_s, std_logic_vector(to_unsigned(i, 64)));
    end loop;
    for i in 0 to 95 loop
      expect("00100", resp_data_s, std_logic_vector(to_unsigned(i, 64)));
    end loop;
    expect("00010", resp_s, x"0000000300010005");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Reset: нет ни адреса, ни данных.
    request(x"0000000000000106", x"00000000FFFF0000");
    expect("01000", hdr_s, x"0000000000FF0001");
    complete(x"0000000000000001");
    expect("00010", resp_s, x"0000000000000106");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- PHY обещает два слова, но отдаёт одно. Частичный ответ не публикуется.
    request(x"0000000009000201", x"00000000FFFF0000");
    expect("10000", payload_s, x"0000000000000000");
    expect("01000", hdr_s, x"0000126530000002");
    complete(x"0000000000120002");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0102030405060708");
    quiet(4);
    stall(err_full_s, 5);
    expect("00001", err_s, x"0000021000000201");
    expect("00001", err_s, x"00000000FFFF0003");
    quiet(5);
    report "PASS: ONFI FIFO ordering, stalls, status, parameter page, reset and timeout" severity note;
    std.env.finish;
  end process stimulus;
end architecture;
