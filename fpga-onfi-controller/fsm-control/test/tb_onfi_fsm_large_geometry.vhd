library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_test_pages.all;

entity tb_onfi_fsm_large_geometry is
  generic (
    COL_CYCLES_TEST_G : positive range 2 to 4 := 2;
    ROW_CYCLES_TEST_G : positive range 1 to 4 := 3;
    FULL_RANGE_G : boolean := false;
    READ_PARAMETER_PAGE_G : boolean := true
  );
end entity;

architecture sim of tb_onfi_fsm_large_geometry is

  subtype word_t is std_logic_vector(63 downto 0);
  subtype enables_t is std_logic_vector(4 downto 0);
  signal clk_s : std_logic := '0';
  signal rst_n_s : std_logic := '0';
  signal req_s : word_t := (others => '0');
  signal wdata_s : word_t := (others => '0');
  signal completion_s : word_t := (others => '0');
  signal rdata_s : word_t := (others => '0');
  -- Модель FIFO с регистровым чтением: данные меняются только после принятого запроса.
  signal req_q_s : word_t := (others => '0');
  signal wdata_q_s : word_t := (others => '0');
  signal completion_q_s : word_t := (others => '0');
  signal rdata_q_s : word_t := (others => '0');
  signal req_empty_s : std_logic := '1';
  signal wdata_empty_s : std_logic := '1';
  signal completion_empty_s : std_logic := '1';
  signal rdata_empty_s : std_logic := '1';
  signal req_rd_s : std_logic;
  signal wdata_rd_s : std_logic;
  signal completion_rd_s : std_logic;
  signal rdata_rd_s : std_logic;
  signal payload_s : word_t;
  signal hdr_s : header_in_vector_t;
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

  fifo_outputs : process (clk_s, rst_n_s)
  begin
    if rst_n_s = '0' then
      req_q_s <= (others => '0');
      wdata_q_s <= (others => '0');
      completion_q_s <= (others => '0');
      rdata_q_s <= (others => '0');
    elsif rising_edge(clk_s) then
      if req_rd_s = '1' and req_empty_s = '0' then req_q_s <= req_s; end if;
      if wdata_rd_s = '1' and wdata_empty_s = '0' then wdata_q_s <= wdata_s; end if;
      if completion_rd_s = '1' and completion_empty_s = '0' then completion_q_s <= completion_s; end if;
      if rdata_rd_s = '1' and rdata_empty_s = '0' then rdata_q_s <= rdata_s; end if;
    end if;
  end process fifo_outputs;

  dut : entity work.onfi_fsm_control
    generic map (
      ENABLE_READ_PARAM_PAGE_G => READ_PARAMETER_PAGE_G,
      PAGE_DATA_BYTES_G => 16384,
      PAGES_PER_BLOCK_G => 512,
      BLOCKS_PER_LUN_G => 2192,
      COL_CYCLES_G => COL_CYCLES_TEST_G,
      ROW_CYCLES_G => ROW_CYCLES_TEST_G,
      MAX_DATA_BYTES_G => 1023,
      HDR_OUT_WAIT_CYCLES_G => 32,
      RDATA_WAIT_CYCLES_G => 4
    )
    port map (
      clk_i => clk_s,
      rst_ni => rst_n_s,
      req_hdr_data_i => req_q_s,
      req_hdr_empty_i => req_empty_s,
      req_hdr_rd_en_o => req_rd_s,
      req_wdata_data_i => wdata_q_s,
      req_wdata_empty_i => wdata_empty_s,
      req_wdata_rd_en_o => wdata_rd_s,
      hdr_in_data_o => hdr_s,
      hdr_in_full_i => hdr_full_s,
      hdr_in_wr_en_o => hdr_wr_s,
      payload_in_data_o => payload_s,
      payload_in_full_i => payload_full_s,
      payload_in_wr_en_o => payload_wr_s,
      hdr_out_data_i => completion_q_s,
      hdr_out_empty_i => completion_empty_s,
      hdr_out_rd_en_o => completion_rd_s,
      rdata_data_i => rdata_q_s,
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

    procedure expect_header(low_word : word_t; address : word_t := (others => '0')) is
    begin
      wait until rising_edge(clk_s) and writes_s /= "00000";
      assert writes_s = "01000" severity failure;
      assert hdr_s = ("0000000" & address & low_word(56 downto 0))
        report "Unexpected PHY header " & to_hstring(hdr_s) severity failure;
    end procedure;

    procedure expect_wide_header(cmd1, cmd2 : byte_t; cmd2_en : std_logic;
                                 col, row : natural; address : word_t) is
      variable hdr_v : fsm_header_in_t;
    begin
      wait until rising_edge(clk_s) and writes_s /= "00000";
      assert writes_s = "01000" report "Expected PHY header" severity failure;
      hdr_v := vector_to_fsm_header_in(hdr_s);
      assert hdr_v.cmd1 = cmd1 and hdr_v.cmd2 = cmd2 and hdr_v.cmd2_en = cmd2_en and
             hdr_v.col_cnt = conv_std_logic_vector(col, 4) and
             hdr_v.row_cnt = conv_std_logic_vector(row, 4) and hdr_v.addr = address
        report "Incorrect wide PHY address descriptor" severity failure;
    end procedure;

    procedure program_done(id : std_logic_vector(15 downto 0)) is
    begin
      complete(x"000000000000" & id);
      expect_header(x"000002000070" & id);
      rdata_s <= x"0000000000000040";
      rdata_empty_s <= '0';
      quiet;
      complete(x"000000000002" & id);
      pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0000000000000040");
      expect("00010", resp_s, x"0000000000" & id & x"80");
      expect("00010", resp_s, x"00000000FFFF4000");
    end procedure;

    procedure command(
      opcode : std_logic_vector(7 downto 0);
      id : std_logic_vector(15 downto 0);
      length : natural;
      address : std_logic_vector(47 downto 0)
    ) is
    begin
      request((63 downto 34 => '0') & conv_std_logic_vector(length, 10) & id & opcode,
              x"FFFF" & address);
    end procedure;

    procedure expect_error(
      opcode : std_logic_vector(7 downto 0);
      id : std_logic_vector(15 downto 0);
      code : natural
    ) is
    begin
      expect("00001", err_s, (63 downto 42 => '0') & conv_std_logic_vector(code, 8) &
                             (33 downto 24 => '0') & id & opcode);
      expect("00001", err_s, x"00000000FFFF0003");
    end procedure;

    procedure reject_request(
      opcode : std_logic_vector(7 downto 0);
      id : std_logic_vector(15 downto 0);
      length : natural;
      address : std_logic_vector(47 downto 0);
      code : natural
    ) is
    begin
      command(opcode, id, length, address);
      expect_error(opcode, id, code);
    end procedure;

    procedure successful_read(
      id : std_logic_vector(15 downto 0);
      length : positive;
      value : word_t;
      response : word_t
    ) is
    begin
      complete((63 downto 33 => '0') & conv_std_logic_vector(length, 16) & '0' & id);
      pop(rdata_s, rdata_empty_s, rdata_rd_s, value);
      expect("00100", resp_data_s, value);
      expect("00010", resp_s, response);
      expect("00010", resp_s, x"00000000FFFF0000");
    end procedure;
  begin
    quiet(2);
    rst_n_s <= '1';
    expect_header(x"0000000000FF0000");
    complete(x"0000000000000000");
    if READ_PARAMETER_PAGE_G then
      expect_header(x"0006000000EC0000");
      complete(x"0000000006000000");
      for i in 0 to 95 loop
        if COL_CYCLES_TEST_G = 3 then
          pop(rdata_s, rdata_empty_s, rdata_rd_s, PAGE_COL3_ROW4_C(i mod 32));
        elsif COL_CYCLES_TEST_G = 4 then
          pop(rdata_s, rdata_empty_s, rdata_rd_s, PAGE_COL4_ROW4_C(i mod 32));
        elsif FULL_RANGE_G then
          pop(rdata_s, rdata_empty_s, rdata_rd_s, PAGE_3_C(i mod 32));
        else
          pop(rdata_s, rdata_empty_s, rdata_rd_s, PAGE_1_C(i mod 32));
        end if;
      end loop;
    else
      -- Даже после интервала ожидания HDR_OUT нет стартовой команды ECh.
      quiet(40);
    end if;

    if COL_CYCLES_TEST_G > 2 then
      -- ROW = 040000h, COLUMN = 1234h. Extra column bytes must be zero.
      command(x"00", x"4001", 1, x"000100001234");
      if COL_CYCLES_TEST_G = 3 then
        expect_wide_header(x"00", x"30", '1', 3, 4, x"0000040000001234");
      else
        expect_wide_header(x"00", x"30", '1', 4, 4, x"0004000000001234");
      end if;
      successful_read(x"4001", 1, x"00000000000000A1", x"0000000001400100");
      command(x"05", x"4003", 1, x"000000001234");
      expect_wide_header(x"05", x"E0", '1', COL_CYCLES_TEST_G, 0, x"0000000000001234");
      successful_read(x"4003", 1, x"00000000000000A2", x"0000000001400305");
      command(x"80", x"4002", 1, x"000100001234");
      pop(wdata_s, wdata_empty_s, wdata_rd_s, x"000000000000005A");
      expect("10000", payload_s, x"000000000000005A");
      if COL_CYCLES_TEST_G = 3 then
        expect_wide_header(x"80", x"10", '1', 3, 4, x"0000040000001234");
      else
        expect_wide_header(x"80", x"10", '1', 4, 4, x"0004000000001234");
      end if;
      program_done(x"4002");
      command(x"60", x"4004", 0, x"000100000000");
      expect_wide_header(x"60", x"D0", '1', 0, 4, x"0000000000040000");
      complete(x"0000000000004004");
      expect_header(x"0000020000704004");
      complete(x"0000000000024004");
      pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0000000000000040");
      expect("00010", resp_s, x"0000000000400460");
      expect("00010", resp_s, x"00000000FFFF4000");
    elsif FULL_RANGE_G and READ_PARAMETER_PAGE_G then
      -- При максимально представимой геометрии проверяем 48-й бит адреса и верхнюю границу.
      command(x"00", x"2001", 1, x"800000000000");
      expect_header(x"0000028530002001", x"0000800000000000");
      successful_read(x"2001", 1, x"00000000000000A1", x"0000000001200100");
      command(x"00", x"2002", 1, x"FFFFFFFFFFFF");
      expect_header(x"0000028530002002", x"0000FFFFFFFFFFFF");
      successful_read(x"2002", 1, x"00000000000000A2", x"0000000001200200");
      command(x"00", x"2003", 2, x"FFFFFFFFFFFF");
      expect_error(x"00", x"2003", 16#8B#);
    else
      -- 4 ГиБ: ROW = 040000h, COLUMN = 0000h.
      command(x"00", x"1001", 1, x"000100000000");
      expect_header(x"0000026530001001", x"0000000400000000");
      successful_read(x"1001", 1, x"00000000000000A1", x"0000000001100100");

      -- Последний байт LUN; проверяем адрес в PHY и чтение и запись.
      command(x"00", x"1002", 1, x"000447FFFFFF");
      expect_header(x"0000026530001002", x"000000111FFF3FFF");
      successful_read(x"1002", 1, x"000000000000005A", x"0000000001100200");
      command(x"80", x"1003", 1, x"000447FFFFFF");
      pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAA5A");
      expect("10000", payload_s, x"000000000000005A");
      expect_header(x"0000026510801003", x"000000111FFF3FFF");
      program_done(x"1003");

      -- Первый адрес за пределом LUN отклоняется для чтения и записи.
      reject_request(x"00", x"1004", 1, x"000448000000", 16#8A#);
      command(x"80", x"1005", 1, x"000448000000");
      pop(wdata_s, wdata_empty_s, wdata_rd_s, x"00000000000000AA");
      expect_error(x"80", x"1005", 16#8A#);
      reject_request(x"00", x"1006", 1, x"FFFFFFFFFFFF", 16#8A#);

      -- 1023 байта точно заканчиваются на последнем байте последней страницы.
      command(x"80", x"1007", 1023, x"000447FFFC01");
      for i in 0 to 127 loop
        pop(wdata_s, wdata_empty_s, wdata_rd_s, conv_std_logic_vector(i, 8) & x"11223344556677");
      end loop;
      for i in 0 to 126 loop
        expect("10000", payload_s, conv_std_logic_vector(i, 8) & x"11223344556677");
      end loop;
      expect("10000", payload_s, x"0011223344556677");
      expect_header(x"0007FE6510801007", x"000000111FFF3C01");
      program_done(x"1007");

      -- Сдвиг на один байт пересекает страницу; вся нагрузка отбрасывается.
      command(x"80", x"1008", 1023, x"000447FFFC02");
      for i in 0 to 127 loop
        pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAAAA");
      end loop;
      expect_error(x"80", x"1008", 16#8B#);
      command(x"00", x"1009", 1, x"000100000000");
      expect_header(x"0000026530001009", x"0000000400000000");
      successful_read(x"1009", 1, x"00000000000000BB", x"0000000001100900");

      -- Последний блок выровнен; соседний адрес не подходит для Erase.
      reject_request(x"60", x"100A", 0, x"000447800001", 16#8A#);
      command(x"60", x"100B", 0, x"000447800000");
      expect_header(x"00000061D060100B", x"0000000000111E00");
      complete(x"000000000000100B");
      expect_header(x"000002000070100B");
      complete(x"000000000002100B");
      pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0000000000000040");
      expect("00010", resp_s, x"0000000000100B60");
      expect("00010", resp_s, x"00000000FFFF4000");

    end if;

    report "PASS: 48-bit NAND address and large geometry, READ_PARAMETER_PAGE_G = " &
           boolean'image(READ_PARAMETER_PAGE_G) severity note;
    std.env.finish;
  end process stimulus;
end architecture sim;
