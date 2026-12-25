library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_test_pages.all;

entity tb_onfi_fsm_control is
  generic (
    MAX_DATA_BYTES_G : positive range 768 to 1024 := 1024
  );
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
      ENABLE_READ_PARAM_PAGE_G => true,
      PAGE_DATA_BYTES_G => 16384,
      PAGES_PER_BLOCK_G => 512,
      BLOCKS_PER_LUN_G => 2192,
      COL_CYCLES_G => 2,
      ROW_CYCLES_G => 3,
      MAX_DATA_BYTES_G => MAX_DATA_BYTES_G,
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
    wait for 100 us;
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

    procedure stall(signal full : out std_logic; cycles : positive := 3) is
    begin
      full <= '1';
      quiet(cycles);
      full <= '0';
    end procedure;

    procedure expect_startup_reset is
    begin
      expect_header(x"0000000000FF0000");
      assert req_rd_s = '0' and wdata_rd_s = '0'
        report "Host request read during startup Reset" severity failure;
    end procedure;

    procedure complete_startup_page(page : words_t := PAGE_0_C; corrupt : boolean := false;
                                    corrupt_first : boolean := false) is
    begin
      expect_header(x"0006000000EC0000");
      complete(x"0000000006000000");
      for i in 0 to 95 loop
        if (corrupt or (corrupt_first and i < 32)) and (i mod 32) = 13 then
          pop(rdata_s, rdata_empty_s, rdata_rd_s, not page(i mod 32));
        else
          pop(rdata_s, rdata_empty_s, rdata_rd_s, page(i mod 32));
        end if;
      end loop;
    end procedure;

    procedure complete_startup_reset is
    begin
      expect_startup_reset;
      complete(x"0000000000000000");
      complete_startup_page;
    end procedure;

    procedure expect_startup_blocked(cycles : positive) is
    begin
      for i in 1 to cycles loop
        quiet;
        assert req_rd_s = '0' and wdata_rd_s = '0'
          report "Host request read before successful startup Reset" severity failure;
      end loop;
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
      address : std_logic_vector(31 downto 0)
    ) is
    begin
      request((63 downto 34 => '0') & conv_std_logic_vector(length, 10) & id & opcode,
              x"FFFF0000" & address);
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
      address : std_logic_vector(31 downto 0);
      code : natural
    ) is
    begin
      command(opcode, id, length, address);
      expect_error(opcode, id, code);
    end procedure;

    procedure read_1024_bytes(opcode : std_logic_vector(7 downto 0); id : std_logic_vector(15 downto 0);
                                  header : word_t) is
    begin
      command(opcode, id, 0, x"00000400");
      expect_header(header, x"0000000000000400");
      complete(x"000000000800" & id);
      for i in 0 to 127 loop
        pop(rdata_s, rdata_empty_s, rdata_rd_s, x"FFEEDDCCBBAA99" & conv_std_logic_vector(i, 8));
      end loop;
      stall(resp_data_full_s);
      for i in 0 to 127 loop
        expect("00100", resp_data_s, x"FFEEDDCCBBAA99" & conv_std_logic_vector(i, 8));
      end loop;
      expect("00010", resp_s, x"0000000000" & id & opcode);
      expect("00010", resp_s, x"00000000FFFF0000");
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
    -- Разрядности счётчиков включают максимальное значение, в том числе степени двойки.
    assert work.onfi_fsm_pkg.counter_width(0) = 1 severity failure;
    assert work.onfi_fsm_pkg.counter_width(1) = 1 severity failure;
    assert work.onfi_fsm_pkg.counter_width(2) = 2 severity failure;
    assert work.onfi_fsm_pkg.counter_width(127) = 7 severity failure;
    assert work.onfi_fsm_pkg.counter_width(128) = 8 severity failure;
    assert work.onfi_fsm_pkg.counter_width(8192) = 14 severity failure;
    for i in 0 to 1023 loop
      assert work.onfi_fsm_pkg.words(conv_std_logic_vector(i, 10), 8) = (i + 7) / 8
        report "words failed for 10-bit byte count" severity failure;
      if i < 8 then
        assert work.onfi_fsm_pkg.words(conv_std_logic_vector(i, 3), 8) = (i + 7) / 8
          report "words failed for 3-bit byte count" severity failure;
      end if;
    end loop;
    assert work.Onfi_Pkg.command_to_internal_id(work.Onfi_Pkg.ONFI_READ_STATUS) = x"70" severity failure;
    assert work.Onfi_Pkg.internal_id_to_command(x"70") = work.Onfi_Pkg.ONFI_READ_STATUS severity failure;
    quiet(2);
    -- Page Program из спецификации. REQ_WDATA доступна раньше REQ_HDR.
    wdata_s <= x"AAAAAA5544332211";
    wdata_empty_s <= '0';
    req_s <= x"0000000005123480";
    req_empty_s <= '0';
    hdr_full_s <= '1';
    rst_n_s <= '1';
    expect_startup_blocked(35);
    hdr_full_s <= '0';
    expect_startup_reset;
    expect_startup_blocked(4);
    complete(x"0000000000000000");
    assert req_rd_s = '0' report "Host request read on startup completion edge" severity failure;
    -- Первая копия повреждена: инициализация должна выбрать резервную.
    complete_startup_page(PAGE_0_C, false, true);
    request(x"0000000005123480", x"FFFF000000012345");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAA5544332211");
    stall(payload_full_s, 5);
    expect("10000", payload_s, x"0000005544332211");
    stall(hdr_full_s);
    expect_header(x"00000A6510801234", x"0000000000240345");
    program_done(x"1234");

    -- Границы слов: данные идут от младшего байта к старшему, без побитного изменения.
    request(x"0000000001100180", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0807060504030201");
    expect("10000", payload_s, x"0000000000000001");
    expect_header(x"0000026510801001");
    program_done(x"1001");
    request(x"0000000005100580", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0807060504030201");
    expect("10000", payload_s, x"0000000504030201");
    expect_header(x"00000A6510801005");
    program_done(x"1005");
    request(x"0000000008100880", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0807060504030201");
    expect("10000", payload_s, x"0807060504030201");
    expect_header(x"0000106510801008");
    program_done(x"1008");
    request(x"0000000009100980", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0807060504030201");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"100F0E0D0C0B0A09");
    expect("10000", payload_s, x"0807060504030201");
    expect("10000", payload_s, x"0000000000000009");
    expect_header(x"0000126510801009");
    program_done(x"1009");
    request(x"000000000D100D80", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0807060504030201");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"100F0E0D0C0B0A09");
    expect("10000", payload_s, x"0807060504030201");
    expect("10000", payload_s, x"0000000D0C0B0A09");
    expect_header(x"00001A651080100D");
    program_done(x"100D");
    -- Произвольные маски действуют на крайние байты, включая единственный байт.
    request(x"0000000001102080", x"3CF0000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFFFFF");
    expect("10000", payload_s, x"0000000000000030");
    expect_header(x"0000026510801020");
    program_done(x"1020");
    request(x"0000000009102180", x"F00F000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"08070605040302FF");
    quiet(3);
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFFFFF");
    expect("10000", payload_s, x"080706050403020F");
    expect("10000", payload_s, x"00000000000000F0");
    expect_header(x"0000126510801021");
    program_done(x"1021");
    request(x"0000000005102480", x"000F000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFFFFF");
    expect("10000", payload_s, x"00000000FFFFFF0F");
    expect_header(x"00000A6510801024");
    program_done(x"1024");
    request(x"0000000008102580", x"F00F000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FF070605040302FF");
    expect("10000", payload_s, x"F00706050403020F");
    expect_header(x"0000106510801025");
    program_done(x"1025");

    -- Старшие биты 48-битного адреса нельзя терять.
    request(x"0000000001102200", x"00FF000100000000");
    expect_error(x"00", x"1022", 16#8A#);
    request(x"0000000001102300", x"00FF800000000000");
    expect_error(x"00", x"1023", 16#8A#);

    if MAX_DATA_BYTES_G >= 1023 then
      -- 1023 байта: 128 слов нагрузки; адрес передаётся в заголовке.
      wdata_s <= x"0011223344556677";
      wdata_empty_s <= '0';
      quiet;
      request(x"00000003FF567880", x"FFFF000000000000");
      for i in 0 to 127 loop
        pop(wdata_s, wdata_empty_s, wdata_rd_s, conv_std_logic_vector(i, 8) & x"11223344556677");
      end loop;
      for i in 0 to 126 loop
        expect("10000", payload_s, conv_std_logic_vector(i, 8) & x"11223344556677");
      end loop;
      stall(payload_full_s);
      expect("10000", payload_s, x"0011223344556677");
      expect_header(x"0007FE6510805678");
      program_done(x"5678");
    else
      -- Поле LENGTH шире настроенного буфера: отбросить все 128 заявленных слов.
      command(x"80", x"5678", 1023, x"00000000");
      for i in 0 to 127 loop
        pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAAAA");
      end loop;
      expect_error(x"80", x"5678", 16#8B#);
      reject_request(x"00", x"5679", 1023, x"00000000", 16#8B#);
    end if;

    request(x"0000000000568080", x"F00F000000000400");
    for i in 0 to 127 loop
      pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FF1122334455" & conv_std_logic_vector(i, 8) & x"FF");
    end loop;
    if MAX_DATA_BYTES_G = 1024 then
      expect("10000", payload_s, x"FF1122334455000F");
      for i in 1 to 126 loop
        expect("10000", payload_s, x"FF1122334455" & conv_std_logic_vector(i, 8) & x"FF");
      end loop;
      stall(payload_full_s);
      expect("10000", payload_s, x"F011223344557FFF");
      expect_header(x"0008006510805680", x"0000000000000400");
      program_done(x"5680");

      read_1024_bytes(x"00", x"5681", x"0008006530005681");
      read_1024_bytes(x"05", x"5682", x"00080005E0055682");
    else
      expect_error(x"80", x"5680", 16#8B#);
      reject_request(x"00", x"5681", 0, x"00000400", 16#8B#);
    end if;

    -- Read: блокируем RESP_RDATA независимо от свободной RESP_HDR.
    request(x"0000000011ABCD00", x"FFFF000000012345");
    expect_header(x"000022653000ABCD", x"0000000000240345");
    rdata_s <= x"0123456789ABCDEF";
    rdata_empty_s <= '0';
    quiet(2);
    complete(x"000000000022ABCD");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0123456789ABCDEF");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"FEDCBA9876543210");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"AAAAAAAAAAAAAA55");
    -- Пока первый ответ заблокирован, в другой банк поступает второй.
    resp_data_full_s <= '1';
    request(x"0000000008456700", x"FFFF000000000001");
    expect_header(x"0000106530004567", x"0000000000000001");
    complete(x"0000000000104567");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"CAFEBABEABBAABBA");
    quiet(4);
    resp_data_full_s <= '0';
    expect("00100", resp_data_s, x"0123456789ABCDEF");
    stall(resp_data_full_s);
    expect("00100", resp_data_s, x"FEDCBA9876543210");
    expect("00100", resp_data_s, x"0000000000000055");
    stall(resp_full_s);
    expect("00010", resp_s, x"0000000011ABCD00");
    stall(resp_full_s);
    expect("00010", resp_s, x"00000000FFFF0000");

    expect("00100", resp_data_s, x"CAFEBABEABBAABBA");
    expect("00010", resp_s, x"0000000008456700");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Read Parameter Page: 768 байт без адреса в PAYLOAD_IN.
    request(x"00000003000100EC", x"FFFF000000000000");
    expect_header(x"0006000000EC0100");
    complete(x"0000000006000100");
    for i in 0 to 95 loop
      pop(rdata_s, rdata_empty_s, rdata_rd_s, conv_std_logic_vector(i, 64));
    end loop;
    for i in 0 to 95 loop
      expect("00100", resp_data_s, conv_std_logic_vector(i, 64));
    end loop;
    expect("00010", resp_s, x"00000003000100EC");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Reset: нет ни адреса, ни данных.
    request(x"00000000000001FF", x"FFFF000000000000");
    expect_header(x"0000000000FF0001");
    complete(x"0000000000000001");
    expect("00010", resp_s, x"00000000000001FF");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Проверка RSV в WORD_0 и параметров распознанных команд.
    request(x"80000000000310FF", x"FFFF000000000000");
    expect_error(x"FF", x"0310", 16#89#);
    request(x"00000000000311FF", x"0102000000000000");
    expect_header(x"0000000000FF0311");
    complete(x"0000000000000311");
    expect("00010", resp_s, x"00000000000311FF");
    expect("00010", resp_s, x"00000000FFFF0000");
    reject_request(x"FF", x"0313", 1, x"00000000", 16#8B#);
    reject_request(x"FF", x"0314", 0, x"00000001", 16#8A#);
    reject_request(x"90", x"0315", 2, x"00000020", 16#8B#);
    reject_request(x"90", x"0316", 4, x"FFFFFF20", 16#8A#);
    reject_request(x"EC", x"0317", 512, x"00000000", 16#8B#);
    reject_request(x"EC", x"0318", 256, x"00000001", 16#8A#);
    reject_request(x"EE", x"0319", 4, x"00000101", 16#8A#);
    reject_request(x"EE", x"031A", 3, x"00000001", 16#8B#);
    reject_request(x"00", x"031B", 0, x"00000401", 16#8B#);
    reject_request(x"00", x"031C", 2, x"000007FF", 16#8B#);
    reject_request(x"00", x"031D", 1, x"08000000", 16#8A#);
    reject_request(x"00", x"031E", 1, x"FFFFFFFF", 16#8A#);
    reject_request(x"60", x"031F", 0, x"00000800", 16#8A#);
    reject_request(x"60", x"0320", 1, x"00020000", 16#8B#);
    reject_request(x"05", x"0321", 1, x"00000800", 16#8A#);
    reject_request(x"05", x"0322", 2, x"000007FF", 16#8B#);
    reject_request(x"05", x"0323", 2, x"00000000", 16#88#);
    command(x"80", x"0324", 0, x"00000401");
    for i in 0 to 127 loop
      pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAAAA");
    end loop;
    expect_error(x"80", x"0324", 16#8B#);
    reject_request(x"70", x"0350", 2, x"00000000", 16#8B#);
    reject_request(x"70", x"0351", 1, x"00000001", 16#8A#);

    -- Отклонённые записи вычитываются по объявленной длине, даже без места в RESP_ERR.
    err_full_s <= '1';
    request(x"8000000009032580", x"FFFF000000000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAAAA");
    quiet(2);
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFFFFF");
    command(x"EF", x"0326", 9, x"00000001");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AAAAAAAAAAAAAAAA");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFFFFF");
    err_full_s <= '0';
    expect_error(x"80", x"0325", 16#89#);
    expect_error(x"EF", x"0326", 16#8B#);
    command(x"EF", x"0327", 4, x"00000001");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000010010");
    expect_error(x"EF", x"0327", 16#8C#);
    request(x"00000000040329EF", x"FF00000000000001");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000000010");
    expect_error(x"EF", x"0329", 16#8C#);
    command(x"80", x"0328", 2, x"000007FF");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFFAAAA");
    expect_error(x"80", x"0328", 16#8B#);
    command(x"85", x"0352", 9, x"00000002");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"1111111111111111");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"2222222222222222");
    expect_error(x"85", x"0352", 16#90#);

    -- Последний байт LUN доступен в Async, включая нечётный столбец и длину.
    command(x"00", x"0330", 1, x"07FFFFFF");
    expect_header(x"0000026530000330", x"00000000FFFF07FF");
    successful_read(x"0330", 1, x"000000000000005A", x"0000000001033000");

    request(x"00000000040331EF", x"0015000000000001");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"AABBCCDDFF0000FF");
    expect("10000", payload_s, x"0000000000000015");
    expect_header(x"0000080200EF0331", x"0000000000000001");
    -- Следующий запрос уже подготовлен, когда переключение режима ещё не подтверждено.
    command(x"00", x"0332", 2, x"00000001");
    complete(x"0000000000000331");
    expect("00010", resp_s, x"00000000000331EF");
    expect("00010", resp_s, x"00000000FFFF0000");
    expect_error(x"00", x"0332", 16#8D#);
    reject_request(x"00", x"0333", 1, x"00000002", 16#8D#);
    command(x"80", x"0334", 1, x"00000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000000066");
    expect_error(x"80", x"0334", 16#8D#);

    -- FA = 01h не является столбцом. Repeat Bytes скрыт внутри PHY.
    -- Повторный Set Features не переключает уже установленный режим.
    command(x"EF", x"035A", 4, x"00000001");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000000015");
    expect("10000", payload_s, x"0000000000000015");
    expect_header(x"0000080200EF035A", x"0000000000000001");
    complete(x"000000000000035A");
    expect("00010", resp_s, x"0000000000035AEF");
    expect("00010", resp_s, x"00000000FFFF0000");

    command(x"EE", x"0335", 4, x"00000001");
    expect_header(x"0000080200EE0335", x"0000000000000001");
    successful_read(x"0335", 4, x"0000000000000015", x"00000000040335EE");
    command(x"90", x"0336", 4, x"00000020");
    expect_header(x"0000080200900336", x"0000000000000020");
    successful_read(x"0336", 4, x"0000000049464E4F", x"0000000004033690");

    -- Явный Read Status в SS возвращает один байт, включая FAIL как данные.
    command(x"70", x"0353", 1, x"00000000");
    expect_header(x"0000020000700353");
    complete(x"0000000000020353");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"AAAAAAAAAAAAAA41");
    expect("00100", resp_data_s, x"0000000000000041");
    expect("00010", resp_s, x"0000000001035370");
    expect("00010", resp_s, x"00000000FFFF4100");

    command(x"00", x"0337", 2, x"00000004");
    expect_header(x"0000046530000337", x"0000000000000004");
    successful_read(x"0337", 2, x"000000000000BBAA", x"0000000002033700");

    reject_request(x"05", x"0338", 2, x"000007FD", 16#8D#);
    reject_request(x"05", x"0339", 1, x"000007FE", 16#8D#);
    command(x"05", x"033A", 2, x"000007FE");
    expect_header(x"00000405E005033A", x"00000000000007FE");
    successful_read(x"033A", 2, x"000000000000DDCC", x"0000000002033A05");

    command(x"80", x"033B", 2, x"00000002");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000004433");
    expect("10000", payload_s, x"0000000000004433");
    expect_header(x"000004651080033B", x"0000000000000002");
    program_done(x"033B"); -- Read Status: в SS по-прежнему один логический байт.

    command(x"60", x"033C", 0, x"07FE0000");
    expect_header(x"00000061D060033C", x"000000000000FFC0");
    complete(x"000000000000033C");
    expect_header(x"000002000070033C");
    complete(x"000000000002033C");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0000000000000040");
    expect("00010", resp_s, x"0000000000033C60");
    expect("00010", resp_s, x"00000000FFFF4000");

    -- Таймаут Reset оставляет FSM в восстановлении. Запись всё равно вычитывается.
    command(x"FF", x"0341", 0, x"00000000");
    expect_header(x"0000000000FF0341");
    complete(x"0000000000010341");
    expect_error(x"FF", x"0341", 16#82#);
    command(x"80", x"0342", 2, x"00000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000001234");
    expect_error(x"80", x"0342", 16#86#);
    reject_request(x"FF", x"0343", 1, x"00000000", 16#8B#);
    command(x"FF", x"0346", 0, x"00000000");
    expect_header(x"0000000000FF0346");
    complete(x"0000000000010346");
    expect_error(x"FF", x"0346", 16#82#);
    reject_request(x"00", x"0344", 2, x"00000000", 16#86#);

    command(x"FF", x"033D", 0, x"00000000");
    expect_header(x"0000000000FF033D");
    command(x"00", x"033E", 1, x"00000001");
    hdr_full_s <= '1';
    complete(x"000000000000033D");
    expect("00010", resp_s, x"0000000000033DFF");
    expect("00010", resp_s, x"00000000FFFF0000");
    hdr_full_s <= '0';
    expect_header(x"000002653000033E", x"0000000000000001");
    successful_read(x"033E", 1, x"0000000000000012", x"0000000001033E00");

    -- PHY обещает два слова, но отдаёт одно. Частичный ответ не публикуется.
    request(x"0000000009000200", x"FFFF000000000000");
    expect_header(x"0000126530000002");
    complete(x"0000000000120002");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"0102030405060708");
    quiet(4);
    stall(err_full_s, 5);
    expect("00001", err_s, x"0000021000000200");
    expect("00001", err_s, x"00000000FFFF0003");
    command(x"80", x"033F", 2, x"00000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"FFFFFFFFFFFF1234");
    expect_error(x"80", x"033F", 16#87#);
    reject_request(x"FF", x"0340", 0, x"00000000", 16#87#);

    -- Установленный резервный бит нарушает контракт, но RDATA дочитывается.
    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    complete_startup_reset;
    command(x"FF", x"0347", 0, x"00000000");
    expect_header(x"0000000000FF0347");
    complete(x"0000000200030347");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"00000000000000AA");
    expect_error(x"FF", x"0347", 16#84#);
    reject_request(x"FF", x"0348", 0, x"00000000", 16#87#);

    -- Резервный бит в ответе внутреннего Read Status нарушает контракт.
    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    complete_startup_reset;
    command(x"80", x"0349", 1, x"00000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000000044");
    expect("10000", payload_s, x"0000000000000044");
    expect_header(x"0000026510800349");
    complete(x"0000000000000349");
    expect_header(x"0000020000700349");
    complete(x"0000000200010349");
    expect_error(x"80", x"0349", 16#84#);
    reject_request(x"FF", x"034A", 0, x"00000000", 16#87#);

    -- Ответ на последнем допустимом такте принимается без таймаута.
    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    complete_startup_reset;
    command(x"FF", x"0354", 0, x"00000000");
    expect_header(x"0000000000FF0354");
    quiet(31);
    complete(x"0000000000000354");
    expect("00010", resp_s, x"00000000000354FF");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Нет ответа PHY: ошибка, затем блокировка даже для Reset.
    command(x"FF", x"0355", 0, x"00000000");
    expect_header(x"0000000000FF0355");
    quiet(32);
    expect_error(x"FF", x"0355", 16#8F#);
    reject_request(x"FF", x"0356", 0, x"00000000", 16#87#);

    -- Общий сброс снимает блокировку.
    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    complete_startup_reset;
    command(x"FF", x"0357", 0, x"00000000");
    expect_header(x"0000000000FF0357");
    complete(x"0000000000000357");
    expect("00010", resp_s, x"00000000000357FF");
    expect("00010", resp_s, x"00000000FFFF0000");

    -- Таймаут внутреннего Read Status сохраняет ID исходного Program.
    command(x"80", x"0358", 1, x"00000000");
    pop(wdata_s, wdata_empty_s, wdata_rd_s, x"0000000000000044");
    expect("10000", payload_s, x"0000000000000044");
    expect_header(x"0000026510800358");
    complete(x"0000000000000358");
    expect_header(x"0000020000700358");
    quiet(32);
    expect_error(x"80", x"0358", 16#8F#);
    reject_request(x"FF", x"0359", 0, x"00000000", 16#87#);

    -- Ошибка PHY, неожиданные данные и пропавший HDR_OUT удерживают запрос в FIFO.
    rst_n_s <= '0';
    quiet(2);
    req_s <= x"00000000000000FF";
    req_empty_s <= '0';
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000010000");
    expect_startup_blocked(35);

    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000020000");
    pop(rdata_s, rdata_empty_s, rdata_rd_s, x"00000000000000AA");
    expect_startup_blocked(35);

    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    expect_startup_reset;
    expect_startup_blocked(35);
    completion_s <= x"0000000000000000";
    completion_empty_s <= '0';
    expect_startup_blocked(3);
    assert completion_rd_s = '0' report "Late startup completion accepted after timeout" severity failure;

    -- Ошибка завершения или пропавшие данные Parameter Page блокируют запуск.
    rst_n_s <= '0';
    quiet(2);
    completion_empty_s <= '1';
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000000000");
    expect_header(x"0006000000EC0000");
    complete(x"0000000000000000");
    expect_startup_blocked(35);

    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000000000");
    expect_header(x"0006000000EC0000");
    complete(x"0000000006000000");
    expect_startup_blocked(35);

    -- Неверный CRC и неподдерживаемая геометрия блокируют запросы до общего сброса.
    rst_n_s <= '0';
    quiet(2);
    completion_empty_s <= '1';
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000000000");
    complete_startup_page(PAGE_0_C, true);
    expect_startup_blocked(35);

    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    expect_startup_reset;
    complete(x"0000000000000000");
    complete_startup_page(PAGE_2_C);
    expect_startup_blocked(35);

    rst_n_s <= '0';
    quiet(2);
    rst_n_s <= '1';
    complete_startup_reset;
    command(x"FF", x"0000", 0, x"00000000");
    expect_header(x"0000000000FF0000");
    complete(x"0000000000000000");
    expect("00010", resp_s, x"00000000000000FF");
    expect("00010", resp_s, x"00000000FFFF0000");

    quiet(5);
    report "PASS: ONFI startup Reset, validation, FIFO ordering, Async/SS transitions, status and recovery"
      severity note;
    std.env.finish;
  end process stimulus;
end architecture;
