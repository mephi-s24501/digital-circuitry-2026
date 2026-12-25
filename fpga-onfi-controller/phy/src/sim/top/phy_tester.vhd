library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use std.env.all;

  use work.Onfi_Pkg.all;
  use work.onfi_test_pkg.all;

-- Сквозной тестер `OnfiPhy` через FIFO-интерфейс внешнего FSM.
-- Работает только с четырьмя очередями: HDR_IN/PAYLOAD_IN на запись,
-- HDR_OUT/RDATA на чтение. Сценарий и проверки — в этом файле,
-- транспорт и упаковка байт — в пакете onfi_test_pkg.
entity PhyTester is
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    -- FSM-сторона HDR_IN.
    hdr_in_wr_data_o : out std_logic_vector(127 downto 0);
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

architecture sim of PhyTester is

  constant C_PARAM_PAGE_LEN_C    : natural := 256;
  constant C_PARAM_PAGE_SUM_C    : natural := 6129;
  constant C_PARAM_PAGE_PREFIX_C : byte_array_t(0 to 7) := (
    x"4F", x"4E", x"46", x"49", x"FE", x"03", x"FA", x"4D"
  );

  signal hdr_in_wr_data_s     : std_logic_vector(127 downto 0) := (others => '0');
  signal hdr_in_wr_en_s       : std_logic := '0';
  signal payload_in_wr_data_s : std_logic_vector(63 downto 0) := (others => '0');
  signal payload_in_wr_en_s   : std_logic := '0';
  signal hdr_out_rd_en_s      : std_logic := '0';
  signal rdata_rd_en_s        : std_logic := '0';

begin

  hdr_in_wr_data_o     <= hdr_in_wr_data_s;
  hdr_in_wr_en_o       <= hdr_in_wr_en_s;
  payload_in_wr_data_o <= payload_in_wr_data_s;
  payload_in_wr_en_o   <= payload_in_wr_en_s;
  hdr_out_rd_en_o      <= hdr_out_rd_en_s;
  rdata_rd_en_o        <= rdata_rd_en_s;

  test_process : process

    procedure send_cmd(
      id       : natural;
      cmd1     : byte_t;
      cmd2     : byte_t;
      cmd2_en  : std_logic;
      col_cnt  : natural;
      row_cnt  : natural;
      data_len : natural;
      addr     : byte_array_t;
      payload  : byte_array_t
    ) is
    begin
      send_request(
        clk_i             => clk_i,
        hdr_wr_data_o     => hdr_in_wr_data_s,
        hdr_wr_en_o       => hdr_in_wr_en_s,
        hdr_full_i        => hdr_in_full_i,
        payload_wr_data_o => payload_in_wr_data_s,
        payload_wr_en_o   => payload_in_wr_en_s,
        payload_full_i    => payload_in_full_i,
        header_i          => make_header(id, cmd1, cmd2, cmd2_en,
                                         col_cnt, row_cnt, data_len, addr),
        payload_i         => payload
      );
    end procedure;

    procedure send_cmd_no_payload(
      id       : natural;
      cmd1     : byte_t;
      cmd2     : byte_t;
      cmd2_en  : std_logic;
      col_cnt  : natural;
      row_cnt  : natural;
      data_len : natural;
      addr     : byte_array_t
    ) is
    begin
      send_header_request(
        clk_i         => clk_i,
        hdr_wr_data_o => hdr_in_wr_data_s,
        hdr_wr_en_o   => hdr_in_wr_en_s,
        hdr_full_i    => hdr_in_full_i,
        header_i      => make_header(id, cmd1, cmd2, cmd2_en,
                                     col_cnt, row_cnt, data_len, addr)
      );
    end procedure;

    procedure expect_header(
      id       : natural;
      status   : std_logic;
      byte_cnt : natural
    ) is
      variable hdr_v : fsm_header_out_t;
    begin
      read_header(
        clk_i     => clk_i,
        rd_data_i => hdr_out_rd_data_i,
        rd_en_o   => hdr_out_rd_en_s,
        empty_i   => hdr_out_empty_i,
        header_out_v  => hdr_v
      );
      assert conv_integer(hdr_v.id) = id
        report "HDR_OUT ID expected " & integer'image(id) &
               ", got " & integer'image(conv_integer(hdr_v.id))
        severity failure;
      assert hdr_v.status = status
        report "HDR_OUT status expected " & std_logic'image(status) &
               ", got " & std_logic'image(hdr_v.status)
        severity failure;
      assert conv_integer(hdr_v.byte_cnt) = byte_cnt
        report "HDR_OUT BYTE_CNT expected " & integer'image(byte_cnt) &
               ", got " & integer'image(conv_integer(hdr_v.byte_cnt))
        severity failure;
    end procedure;

    procedure read_rdata(expected : byte_array_t) is
    begin
      read_rdata_bytes(
        clk_i      => clk_i,
        rd_data_i  => rdata_rd_data_i,
        rd_en_o    => rdata_rd_en_s,
        empty_i    => rdata_empty_i,
        expected_i => expected
      );
    end procedure;

    procedure read_status(id : natural; expected : byte_t) is
    begin
      send_cmd_no_payload(id, x"70", x"00", '0', 0, 0, 1, bytes1(x"00"));
      expect_header(id, '0', 1);
      read_rdata(bytes1(expected));
    end procedure;

    procedure program_page(id : natural; row : natural; data : byte_array_t) is
    begin
      send_cmd(id, x"80", x"10", '1', 2, 3, data'length,
               addr5(0, row), data);
      expect_header(id, '0', 0);
    end procedure;

    procedure read_page(id : natural; row : natural; expected : byte_array_t) is
    begin
      send_cmd_no_payload(id, x"00", x"30", '1', 2, 3, expected'length,
                          addr5(0, row));
      expect_header(id, '0', expected'length);
      read_rdata(expected);
    end procedure;

    procedure change_read_column(
      id       : natural;
      col      : natural;
      expected : byte_array_t
    ) is
    begin
      send_cmd_no_payload(id, x"05", x"E0", '1', 2, 0, expected'length,
                          col2(col));
      expect_header(id, '0', expected'length);
      read_rdata(expected);
    end procedure;

    -- После чтения в FIFO не должно оставаться лишних слов.
    procedure check_fifos_empty(msg : string) is
    begin
      wait for 100 ns;
      assert hdr_out_empty_i = '1' and rdata_empty_i = '1'
        report msg & ": unexpected extra words left in HDR_OUT/RDATA"
        severity failure;
    end procedure;

    procedure check_param_page(id : natural) is
      variable word_v : std_logic_vector(63 downto 0);
      variable byte_v : byte_t;
      variable sum_v  : natural := 0;
      variable idx_v  : natural := 0;
    begin
      expect_header(id, '0', C_PARAM_PAGE_LEN_C);
      for w in 0 to (C_PARAM_PAGE_LEN_C / 8) - 1 loop
        read_rdata_word(
          clk_i     => clk_i,
          rd_data_i => rdata_rd_data_i,
          rd_en_o   => rdata_rd_en_s,
          empty_i   => rdata_empty_i,
          word_out_v    => word_v
        );
        for lane in 0 to 7 loop
          byte_v := word_v(lane * 8 + 7 downto lane * 8);
          if idx_v < C_PARAM_PAGE_PREFIX_C'length then
            assert byte_v = C_PARAM_PAGE_PREFIX_C(C_PARAM_PAGE_PREFIX_C'low + idx_v)
              report "Parameter Page byte " & integer'image(idx_v) &
                     " expected " & to_hstring(C_PARAM_PAGE_PREFIX_C(C_PARAM_PAGE_PREFIX_C'low + idx_v)) &
                     ", got " & to_hstring(byte_v)
              severity failure;
          end if;
          sum_v := (sum_v + conv_integer(byte_v)) mod 65536;
          idx_v := idx_v + 1;
        end loop;
      end loop;
      assert sum_v = C_PARAM_PAGE_SUM_C
        report "Parameter Page checksum expected " & integer'image(C_PARAM_PAGE_SUM_C) &
               ", got " & integer'image(sum_v)
        severity failure;
    end procedure;

    variable page_sync_v  : byte_array_t(0 to 17) := pattern(18, 16#20#);
    variable page_async_v : byte_array_t(0 to 17) := pattern(18, 16#40#);
    variable page_sync_100_v  : byte_array_t(0 to 99) := pattern(100, 16#A0#);
    variable page_async_100_v : byte_array_t(0 to 99) := pattern(100, 16#60#);

  begin
    hdr_in_wr_data_s     <= (others => '0');
    hdr_in_wr_en_s       <= '0';
    payload_in_wr_data_s <= (others => '0');
    payload_in_wr_en_s   <= '0';
    hdr_out_rd_en_s      <= '0';
    rdata_rd_en_s        <= '0';

    wait until rst_ni = '1';

    -- 1. Сброс и базовая проверка канала HDR_OUT.
    send_cmd_no_payload(1, x"FF", x"00", '0', 0, 0, 0, bytes1(x"00"));
    expect_header(1, '0', 0);

    read_status(2, x"E0");

    -- Read ID: селектор 20h, 4 байта ONFI.
    send_cmd_no_payload(3, x"90", x"00", '0', 1, 0, 4, bytes1(x"20"));
    expect_header(3, '0', 4);
    read_rdata(bytes4(x"4F", x"4E", x"46", x"49"));

    -- Read Parameter Page: COL_CNT=ROW_CNT=0, PHY сам добавляет адрес 00h.
    send_cmd_no_payload(4, x"EC", x"00", '0', 0, 0, C_PARAM_PAGE_LEN_C,
                        bytes1(x"00"));
    check_param_page(4);

    -- 2. Async: страницы и Change Read Column.
    program_page(5, 0, page_async_v);
    read_page(6, 0, page_async_v);
    change_read_column(7, 2, pattern(6, 16#42#));

    -- 2a. Async: 100 байт запись/чтение с побайтовой проверкой.
    -- Блок 1, страница 0: не конфликтует с последовательной записью
    -- страниц 0 и 1 в блоке 0 в остальной части сценария.
    program_page(20, 512, page_async_100_v);
    read_page(21, 512, page_async_100_v);
    check_fifos_empty("Async 100-byte page");

    -- 3. Async -> Sync.
    send_cmd(8, x"EF", x"00", '0', 1, 0, 4, bytes1(x"01"),
             bytes4(x"15", x"00", x"00", x"00"));
    expect_header(8, '0', 0);

    -- 4. Sync: Read Status, Read ID, Get Features, повторный Set Features.
    read_status(9, x"E0");

    send_cmd_no_payload(10, x"90", x"00", '0', 1, 0, 4, bytes1(x"20"));
    expect_header(10, '0', 4);
    read_rdata(bytes4(x"4F", x"4E", x"46", x"49"));

    send_cmd_no_payload(11, x"EE", x"00", '0', 1, 0, 4, bytes1(x"01"));
    expect_header(11, '0', 4);
    read_rdata(bytes4(x"15", x"00", x"00", x"00"));

    send_cmd(12, x"EF", x"00", '0', 1, 0, 4, bytes1(x"01"),
             bytes4(x"15", x"00", x"00", x"00"));
    expect_header(12, '0', 0);

    -- 5. Sync: чтение страницы, записанной в async; Program/Read в sync.
    read_page(13, 0, page_async_v);
    change_read_column(14, 4, pattern(8, 16#44#));

    program_page(15, 1, page_sync_v);
    read_page(16, 1, page_sync_v);
    change_read_column(17, 4, pattern(8, 16#24#));

    -- 5a. Sync: 100 байт запись/чтение с побайтовой проверкой.
    -- Блок 1, страница 1: следующая страница после async-теста.
    program_page(22, 513, page_sync_100_v);
    read_page(23, 513, page_sync_100_v);
    check_fifos_empty("Sync 100-byte page");

    -- 6. Sync -> Async через Reset.
    send_cmd_no_payload(18, x"FF", x"00", '0', 0, 0, 0, bytes1(x"00"));
    expect_header(18, '0', 0);
    read_status(19, x"E0");

    wait for 100 ns;
    assert hdr_out_empty_i = '1' and rdata_empty_i = '1'
      report "Unexpected extra words left in HDR_OUT/RDATA" severity failure;

    report "ONFI PHY END-TO-END TEST PASSED" severity note;
    std.env.finish;
    wait;
  end process test_process;

end architecture;
