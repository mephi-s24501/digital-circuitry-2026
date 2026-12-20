library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;
  use std.env.all;

library work;
  use work.Onfi_Pkg.all;

-- Сквозной тестер `onfi_phy` через FIFO-интерфейс FSM.
--
-- Тестер общается с PHY через FIFO-порты FSM-стороны:
--   HDR_IN / PAYLOAD_IN   — запись;
--   HDR_OUT / RDATA       — чтение.
-- Сценарий покрывает все команды PHY в async и sync, переходы режимов,
-- Repeat Bytes, tCCS, границы 64-битных слов, таймаут R/B# и стартовый tCS.
--
-- `rb_n_i` нужен для проверки, что PHY не публикует HDR_OUT раньше
-- готовности NAND, и для сценария таймаута. `ce_n_i`/`we_n_i` — только для
-- проверки стартового интервала CE# low -> WE# rising после общего сброса.
entity phy_tester is
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;
    rb_n_i : in std_logic;
    ce_n_i : in std_logic;
    we_n_i : in std_logic;

    rb_force_low_o   : out std_logic;
    rb_force_ready_o : out std_logic;

    -- FSM-сторона HDR_IN.
    hdr_in_wr_data_o : out std_logic_vector(63 downto 0);
    hdr_in_wr_en_o   : out std_logic;
    hdr_in_full_i    : in  std_logic;

    -- FSM-сторона PAYLOAD_IN.
    payload_in_wr_data_o : out std_logic_vector(63 downto 0);
    payload_in_wr_en_o   : out std_logic;
    payload_in_full_i    : in  std_logic;

    -- FSM-сторона HDR_OUT.
    hdr_out_rd_data_i : in  std_logic_vector(63 downto 0);
    hdr_out_rd_en_o   : out std_logic;
    hdr_out_empty_i   : in  std_logic;

    -- FSM-сторона RDATA.
    rdata_rd_data_i : in  std_logic_vector(63 downto 0);
    rdata_rd_en_o   : out std_logic;
    rdata_empty_i   : in  std_logic
  );
end entity;

architecture sim of phy_tester is

  constant C_TXN_TIMEOUT_C       : time := 20 ms;
  constant C_PARAM_PAGE_LEN_C    : natural := 256;
  constant C_PARAM_PAGE_SUM_C    : natural := 6129;  -- сумма 256 байт эталонной Parameter Page
  constant C_PARAM_PAGE_PREFIX_C : byte_array_t(0 to 7) := (
    x"4F", x"4E", x"46", x"49", x"FE", x"03", x"FA", x"4D"
  );

  signal hdr_in_wr_data_s : std_logic_vector(63 downto 0) := (others => '0');
  signal hdr_in_wr_en_s   : std_logic := '0';
  signal payload_in_wr_data_s : std_logic_vector(63 downto 0) := (others => '0');
  signal payload_in_wr_en_s   : std_logic := '0';
  signal hdr_out_rd_en_s      : std_logic := '0';
  signal rdata_rd_en_s        : std_logic := '0';
  signal rb_force_low_s       : std_logic := '0';
  signal rb_force_ready_s     : std_logic := '0';

  function pattern(len : natural; first : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to len - 1);
  begin
    for i in 0 to len - 1 loop
      result_v(i) := std_logic_vector(to_unsigned((first + i) mod 256, 8));
    end loop;
    return result_v;
  end function;

  function join_bytes(a, b : byte_array_t) return byte_array_t is
    variable result_v : byte_array_t(0 to a'length + b'length - 1);
  begin
    for i in 0 to a'length - 1 loop
      result_v(i) := a(a'low + i);
    end loop;
    for i in 0 to b'length - 1 loop
      result_v(a'length + i) := b(b'low + i);
    end loop;
    return result_v;
  end function;

  function bytes1(b0 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 0);
  begin
    result_v(0) := b0;
    return result_v;
  end function;

  function bytes2(b0, b1 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 1);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    return result_v;
  end function;

  function bytes4(b0, b1, b2, b3 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 3);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    result_v(2) := b2;
    result_v(3) := b3;
    return result_v;
  end function;

  function bytes5(b0, b1, b2, b3, b4 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 4);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    result_v(2) := b2;
    result_v(3) := b3;
    result_v(4) := b4;
    return result_v;
  end function;

  -- Адрес NAND: COLUMN (2 байта) + ROW (3 байта), младший байт первым.
  function addr5(col, row : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 4);
    variable col_v   : unsigned(15 downto 0) := to_unsigned(col, 16);
    variable row_v   : unsigned(23 downto 0) := to_unsigned(row, 24);
  begin
    result_v(0) := std_logic_vector(col_v(7 downto 0));
    result_v(1) := std_logic_vector(col_v(15 downto 8));
    result_v(2) := std_logic_vector(row_v(7 downto 0));
    result_v(3) := std_logic_vector(row_v(15 downto 8));
    result_v(4) := std_logic_vector(row_v(23 downto 16));
    return result_v;
  end function;

  -- Двухбайтовый COLUMN для Change Read/Write Column.
  function col2(col : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 1);
    variable col_v    : unsigned(15 downto 0) := to_unsigned(col, 16);
  begin
    result_v(0) := std_logic_vector(col_v(7 downto 0));
    result_v(1) := std_logic_vector(col_v(15 downto 8));
    return result_v;
  end function;

  -- Трёхбайтовый ROW для Block Erase.
  function row3(row : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 2);
    variable row_v    : unsigned(23 downto 0) := to_unsigned(row, 24);
  begin
    result_v(0) := std_logic_vector(row_v(7 downto 0));
    result_v(1) := std_logic_vector(row_v(15 downto 8));
    result_v(2) := std_logic_vector(row_v(23 downto 16));
    return result_v;
  end function;

begin

  rb_force_low_o   <= rb_force_low_s;
  rb_force_ready_o <= rb_force_ready_s;

  hdr_in_wr_data_o     <= hdr_in_wr_data_s;
  hdr_in_wr_en_o       <= hdr_in_wr_en_s;
  payload_in_wr_data_o <= payload_in_wr_data_s;
  payload_in_wr_en_o   <= payload_in_wr_en_s;
  hdr_out_rd_en_o      <= hdr_out_rd_en_s;
  rdata_rd_en_o        <= rdata_rd_en_s;

  test_process : process

    procedure push_hdr_word(word : std_logic_vector(63 downto 0)) is
    begin
      while hdr_in_full_i = '1' loop
        wait until rising_edge(clk_i);
      end loop;
      hdr_in_wr_data_s <= word;
      hdr_in_wr_en_s   <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      hdr_in_wr_en_s <= '0';
    end procedure;

    procedure push_payload_word(word : std_logic_vector(63 downto 0)) is
    begin
      while payload_in_full_i = '1' loop
        wait until rising_edge(clk_i);
      end loop;
      payload_in_wr_data_s <= word;
      payload_in_wr_en_s   <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      payload_in_wr_en_s <= '0';
    end procedure;

    procedure push_header(
      id        : natural;
      cmd1      : byte_t;
      cmd2      : byte_t;
      cmd2_en   : std_logic;
      col_cnt   : natural;
      row_cnt   : natural;
      data_len  : natural
    ) is
      variable hdr_v : fsm_header_in_t;
    begin
      hdr_v.id       := std_logic_vector(to_unsigned(id, 16));
      hdr_v.cmd1     := cmd1;
      hdr_v.cmd2     := cmd2;
      hdr_v.cmd2_en  := cmd2_en;
      hdr_v.col_cnt  := std_logic_vector(to_unsigned(col_cnt, 4));
      hdr_v.row_cnt  := std_logic_vector(to_unsigned(row_cnt, 4));
      hdr_v.data_len := std_logic_vector(to_unsigned(data_len, 16));
      push_hdr_word(fsm_header_to_vector(hdr_v));
    end procedure;

    -- Упаковка произвольного массива байт в 64-битные слова LSB-first.
    procedure push_payload_bytes(data : byte_array_t) is
      variable word_v : std_logic_vector(63 downto 0);
      variable idx_v  : natural := 0;
      variable words_v : natural;
    begin
      if data'length = 0 then
        return;
      end if;
      words_v := (data'length + 7) / 8;
      for w in 0 to words_v - 1 loop
        word_v := (others => '0');
        for lane in 0 to 7 loop
          if idx_v < data'length then
            word_v(lane * 8 + 7 downto lane * 8) := data(data'low + idx_v);
            idx_v := idx_v + 1;
          end if;
        end loop;
        push_payload_word(word_v);
      end loop;
    end procedure;

    procedure pop_header(
      variable hdr_v : out fsm_header_out_t;
      check_rb_ready : boolean := false
    ) is
      variable start_v : time;
    begin
      start_v := now;
      while hdr_out_empty_i = '1' loop
        assert now - start_v < C_TXN_TIMEOUT_C
          report "Timeout waiting for HDR_OUT" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      if check_rb_ready then
        assert to_X01(rb_n_i) = '1'
          report "HDR_OUT published before NAND R/B# became ready"
          severity failure;
      end if;
      hdr_v := vector_to_fsm_header_out(hdr_out_rd_data_i);
      report "HDR_OUT t=" & time'image(now) &
             " id=" & integer'image(to_integer(unsigned(hdr_v.id))) &
             " status=" & std_logic'image(hdr_v.status) &
             " byte_cnt=" & integer'image(to_integer(unsigned(hdr_v.byte_cnt)));
      hdr_out_rd_en_s <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      hdr_out_rd_en_s <= '0';
    end procedure;

    procedure expect_header(
      id            : natural;
      status        : std_logic;
      byte_cnt      : natural;
      check_rb_ready : boolean := false
    ) is
      variable hdr_v : fsm_header_out_t;
    begin
      pop_header(hdr_v, check_rb_ready);
      assert to_integer(unsigned(hdr_v.id)) = id
        report "HDR_OUT ID expected " & integer'image(id) &
               ", got " & integer'image(to_integer(unsigned(hdr_v.id)))
        severity failure;
      assert hdr_v.status = status
        report "HDR_OUT status expected " & std_logic'image(status) &
               ", got " & std_logic'image(hdr_v.status)
        severity failure;
      assert to_integer(unsigned(hdr_v.byte_cnt)) = byte_cnt
        report "HDR_OUT BYTE_CNT expected " & integer'image(byte_cnt) &
               ", got " & integer'image(to_integer(unsigned(hdr_v.byte_cnt)))
        severity failure;
    end procedure;

    procedure pop_rdata_word(variable word_v : out std_logic_vector(63 downto 0)) is
      variable start_v : time;
    begin
      start_v := now;
      while rdata_empty_i = '1' loop
        assert now - start_v < C_TXN_TIMEOUT_C
          report "Timeout waiting for RDATA" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      word_v := rdata_rd_data_i;
      rdata_rd_en_s <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      rdata_rd_en_s <= '0';
    end procedure;

    procedure read_rdata_bytes(expected : byte_array_t) is
      variable word_v  : std_logic_vector(63 downto 0);
      variable idx_v   : natural := 0;
      variable words_v : natural;
    begin
      if expected'length = 0 then
        return;
      end if;
      words_v := (expected'length + 7) / 8;
      for w in 0 to words_v - 1 loop
        pop_rdata_word(word_v);
        for lane in 0 to 7 loop
          if idx_v < expected'length then
            assert word_v(lane * 8 + 7 downto lane * 8) =
                   expected(expected'low + idx_v)
              report "RDATA byte " & integer'image(idx_v) &
                     " expected " & to_hstring(expected(expected'low + idx_v)) &
                     ", got " & to_hstring(word_v(lane * 8 + 7 downto lane * 8))
              severity failure;
            idx_v := idx_v + 1;
          else
            assert word_v(lane * 8 + 7 downto lane * 8) = x"00"
              report "RDATA: unused high byte in last word is not zero"
              severity failure;
          end if;
        end loop;
      end loop;
    end procedure;

    -- Чтение полной Parameter Page и проверка сигнатуры/контрольной суммы.
    procedure check_param_page(id : natural) is
      variable word_v : std_logic_vector(63 downto 0);
      variable byte_v : byte_t;
      variable sum_v  : natural := 0;
      variable idx_v  : natural := 0;
    begin
      expect_header(id, '0', C_PARAM_PAGE_LEN_C);
      for w in 0 to (C_PARAM_PAGE_LEN_C / 8) - 1 loop
        pop_rdata_word(word_v);
        for lane in 0 to 7 loop
          byte_v := word_v(lane * 8 + 7 downto lane * 8);
          if idx_v < C_PARAM_PAGE_PREFIX_C'length then
            assert byte_v = C_PARAM_PAGE_PREFIX_C(C_PARAM_PAGE_PREFIX_C'low + idx_v)
              report "Parameter Page byte " & integer'image(idx_v) &
                     " expected " & to_hstring(C_PARAM_PAGE_PREFIX_C(C_PARAM_PAGE_PREFIX_C'low + idx_v)) &
                     ", got " & to_hstring(byte_v)
              severity failure;
          end if;
          sum_v := (sum_v + to_integer(unsigned(byte_v))) mod 65536;
          idx_v := idx_v + 1;
        end loop;
      end loop;
      assert sum_v = C_PARAM_PAGE_SUM_C
        report "Parameter Page checksum expected " & integer'image(C_PARAM_PAGE_SUM_C) &
               ", got " & integer'image(sum_v)
        severity failure;
    end procedure;

    -- Адресная последовательность команды Read/Program.
    procedure write_read_cmd(
      id        : natural;
      cmd1      : byte_t;
      cmd2      : byte_t;
      cmd2_en   : std_logic;
      col, row  : natural;
      data_len  : natural
    ) is
    begin
      push_header(id, cmd1, cmd2, cmd2_en, 2, 3, data_len);
      push_payload_bytes(addr5(col, row));
      expect_header(id, '0', data_len);
    end procedure;

    procedure program_page(
      id        : natural;
      row       : natural;
      data      : byte_array_t
    ) is
    begin
      push_header(id, x"80", x"10", '1', 2, 3, data'length);
      push_payload_bytes(join_bytes(addr5(0, row), data));
      expect_header(id, '0', 0);
    end procedure;

    procedure read_page(
      id        : natural;
      row       : natural;
      expected  : byte_array_t
    ) is
    begin
      write_read_cmd(id, x"00", x"30", '1', 0, row, expected'length);
      read_rdata_bytes(expected);
    end procedure;

    procedure change_read_column(
      id        : natural;
      col       : natural;
      expected  : byte_array_t
    ) is
    begin
      push_header(id, x"05", x"E0", '1', 2, 0, expected'length);
      push_payload_bytes(col2(col));
      expect_header(id, '0', expected'length);
      read_rdata_bytes(expected);
    end procedure;

    procedure change_write_column(
      id        : natural;
      col       : natural;
      data      : byte_array_t
    ) is
    begin
      push_header(id, x"85", x"00", '0', 2, 0, data'length);
      push_payload_bytes(join_bytes(col2(col), data));
      expect_header(id, '0', 0);
    end procedure;

    procedure read_status(id : natural; expected : byte_t) is
    begin
      push_header(id, x"70", x"00", '0', 0, 0, 1);
      expect_header(id, '0', 1);
      read_rdata_bytes(bytes1(expected));
    end procedure;

    -- Проверка tCS после общего сброса: первый заголовок уже лежит в HDR_IN,
    -- но PHY обязан выдержать CE# low -> WE# rising не менее 70 нс.
    procedure wait_startup_tcs is
      variable start_v : time;
    begin
      start_v := now;
      while ce_n_i /= '0' loop
        assert now - start_v < 10 us
          report "Startup: CE# did not assert after reset" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      while we_n_i /= '0' loop
        assert now - start_v < 20 us
          report "Startup: WE# did not assert for first command" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      while we_n_i /= '1' loop
        assert now - start_v < 30 us
          report "Startup: WE# did not release after first command" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      assert ce_n_i = '0'
        report "Startup: CE# released before first WE# rising" severity failure;
      assert ce_n_i'last_event >= 70 ns
        report "Startup tCS violation: CE# setup to WE# rising = " &
               time'image(ce_n_i'last_event)
        severity failure;
      report "Startup tCS OK: CE# setup to WE# rising = " &
             time'image(ce_n_i'last_event) severity note;
    end procedure;

    -- Ускоренная проверка Block Erase: команда реально уходит в NAND-модель,
    -- но ожидание R/B# маскируется, чтобы не моделировать tBERS = 10…30 мс.
    procedure block_erase_fast(id : natural; row : natural) is
    begin
      rb_force_low_s <= '1';
      wait for 100 ns;
      push_header(id, x"60", x"D0", '1', 0, 3, 0);
      push_payload_bytes(row3(row));
      wait for 5 us;
      rb_force_low_s   <= '0';
      rb_force_ready_s <= '1';
      wait for 100 ns;
      expect_header(id, '0', 0);
    end procedure;

    variable page_sync_v  : byte_array_t(0 to 17) := pattern(18, 16#20#);
    variable page_async_v : byte_array_t(0 to 17) := pattern(18, 16#40#);

  begin
    hdr_in_wr_data_s     <= (others => '0');
    hdr_in_wr_en_s       <= '0';
    payload_in_wr_data_s <= (others => '0');
    payload_in_wr_en_s   <= '0';
    hdr_out_rd_en_s      <= '0';
    rdata_rd_en_s        <= '0';
    rb_force_low_s       <= '0';

    wait until rst_ni = '1';

    -- 1. Общий сброс: заголовок ставится в очередь сразу после снятия сброса.
    -- PHY должен выдержать стартовый tCS перед первым WE#.
    push_header(1, x"FF", x"00", '0', 0, 0, 0);
    wait_startup_tcs;
    expect_header(1, '0', 0);

    read_status(2, x"E0");

    -- Read ID: селектор 00h, 2 байта.
    push_header(3, x"90", x"00", '0', 1, 0, 2);
    push_payload_bytes(bytes1(x"00"));
    expect_header(3, '0', 2);
    read_rdata_bytes(bytes2(x"2C", x"A4"));

    -- Read ID: селектор 20h, 4 байта ONFI.
    push_header(4, x"90", x"00", '0', 1, 0, 4);
    push_payload_bytes(bytes1(x"20"));
    expect_header(4, '0', 4);
    read_rdata_bytes(bytes4(x"4F", x"4E", x"46", x"49"));

    -- Read Parameter Page: COL_CNT=ROW_CNT=0, PHY сам добавляет адрес 00h.
    push_header(5, x"EC", x"00", '0', 0, 0, C_PARAM_PAGE_LEN_C);
    check_param_page(5);

    -- 2. Async: Page Program, Page Read, Change Read Column, Change Write Column.
    program_page(6, 0, page_async_v);
    read_page(7, 0, page_async_v);
    change_read_column(8, 2, pattern(6, 16#42#));
    change_write_column(9, 0, pattern(4, 16#60#));

    -- 3. Async -> Sync.
    push_header(10, x"EF", x"00", '0', 1, 0, 4);
    push_payload_bytes(bytes5(x"01", x"10", x"00", x"00", x"00"));
    expect_header(10, '0', 0);

    -- 4. Sync: Parameter Page, Read Status, Read ID, Get Features.
    push_header(11, x"EC", x"00", '0', 0, 0, C_PARAM_PAGE_LEN_C);
    check_param_page(11);

    read_status(12, x"E0");

    push_header(13, x"90", x"00", '0', 1, 0, 4);
    push_payload_bytes(bytes1(x"20"));
    expect_header(13, '0', 4);
    read_rdata_bytes(bytes4(x"4F", x"4E", x"46", x"49"));

    -- Get Features: FA=01h, в ответ приходит выбранный timing mode.
    push_header(14, x"EE", x"00", '0', 1, 0, 4);
    push_payload_bytes(bytes1(x"01"));
    expect_header(14, '0', 4);
    read_rdata_bytes(bytes4(x"10", x"00", x"00", x"00"));

    -- Повторный Set Features в sync: режим не меняется, HDR_OUT не раньше R/B#.
    push_header(15, x"EF", x"00", '0', 1, 0, 4);
    push_payload_bytes(bytes5(x"01", x"10", x"00", x"00", x"00"));
    expect_header(15, '0', 0, check_rb_ready => true);

    -- 5. Sync: чтение страницы, записанной в async; затем Program/Read в sync.
    read_page(16, 0, page_async_v);
    change_read_column(17, 4, pattern(8, 16#44#));

    program_page(18, 1, page_sync_v);
    read_page(19, 1, page_sync_v);
    change_read_column(20, 4, pattern(8, 16#24#));

    -- 6. Sync -> Async.
    push_header(21, x"FF", x"00", '0', 0, 0, 0);
    expect_header(21, '0', 0);
    read_status(22, x"E0");

    -- 7. Таймаут R/B#: удерживаем R/B# низким, затем восстанавливаемся Reset.
    -- Таймаут PHY в тесте сокращён generic-параметром.
    rb_force_low_s <= '1';
    wait for 100 ns;
    push_header(23, x"FF", x"00", '0', 0, 0, 0);
    expect_header(23, '1', 0);
    rb_force_low_s <= '0';
    wait for 1 us;
    push_header(24, x"FF", x"00", '0', 0, 0, 0);
    expect_header(24, '0', 0);
    read_status(25, x"E0");

    -- 8. Block Erase (последняя команда: ускоренное ожидание R/B#).
    block_erase_fast(26, 0);

    wait for 100 ns;
    assert hdr_out_empty_i = '1' and rdata_empty_i = '1'
      report "Unexpected extra words left in HDR_OUT/RDATA" severity failure;

    report "ONFI PHY END-TO-END TEST PASSED" severity note;
    std.env.finish;
    wait;
  end process;

end architecture;
