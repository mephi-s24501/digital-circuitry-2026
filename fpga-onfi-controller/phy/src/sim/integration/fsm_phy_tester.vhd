library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;

-- Формирует запросы напрямую в FIFO FSM и проверяет ответы из FIFO FSM.
-- Сценарий повторяет верхнеуровневый тест PHY: async/sync страницы 18 и 100 байт,
-- Parameter Page, Read Status/ID, Get/Set Features, Change Read Column и Reset.
entity fsm_phy_tester is
  port (
    clk_i : in std_logic;
    rst_no : out std_logic;

    -- FIFO запросов тестер -> FSM.
    req_hdr_wr_data_o : out std_logic_vector(63 downto 0);
    req_hdr_wr_en_o : out std_logic;
    req_hdr_full_i : in std_logic;
    req_wdata_wr_data_o : out std_logic_vector(63 downto 0);
    req_wdata_wr_en_o : out std_logic;
    req_wdata_full_i : in std_logic;

    -- FIFO ответов FSM -> тестер.
    resp_hdr_rd_data_i : in std_logic_vector(63 downto 0);
    resp_hdr_rd_en_o : out std_logic;
    resp_hdr_empty_i : in std_logic;
    resp_rdata_rd_data_i : in std_logic_vector(63 downto 0);
    resp_rdata_rd_en_o : out std_logic;
    resp_rdata_empty_i : in std_logic;
    resp_err_empty_i : in std_logic
  );
end entity;

architecture sim of fsm_phy_tester is
  subtype word_t is std_logic_vector(63 downto 0);

  constant C_PAGE_BYTES_C : natural := 16384;
  constant C_PAGE_ROW_ASYNC_100_C : natural := 512;
  constant C_PAGE_ROW_SYNC_100_C  : natural := 513;
  constant C_PARAM_PAGE_LEN_C : natural := 256;
  constant C_PARAM_PAGE_SUM_C : natural := 6129;
  constant C_WAIT_CYCLES_C : natural := 2000000;
  constant C_PARAM_PAGE_PREFIX_C : byte_array_t(0 to 7) := (
    x"4F", x"4E", x"46", x"49", x"FE", x"03", x"FA", x"4D"
  );

  function pattern(len : natural; first : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to len - 1);
  begin
    for i in 0 to len - 1 loop
      result_v(i) := conv_std_logic_vector((first + i) mod 256, 8);
    end loop;
    return result_v;
  end function;

  constant C_PAGE_ASYNC_18_C : byte_array_t(0 to 17) := pattern(18, 16#40#);
  constant C_PAGE_SYNC_18_C  : byte_array_t(0 to 17) := pattern(18, 16#20#);
  constant C_PAGE_ASYNC_100_C : byte_array_t(0 to 99) := pattern(100, 16#60#);
  constant C_PAGE_SYNC_100_C  : byte_array_t(0 to 99) := pattern(100, 16#A0#);
  constant C_FEATURES_C : byte_array_t(0 to 3) := (x"15", x"00", x"00", x"00");
  constant C_ONFI_ID_C  : byte_array_t(0 to 3) := (x"4F", x"4E", x"46", x"49");
  constant C_STATUS_READY_C : byte_array_t(0 to 0) := (0 => x"E0");

  function make_word0(
    opcode : byte_t;
    id : natural;
    len : natural
  ) return word_t is
  begin
    return (63 downto 34 => '0') & conv_std_logic_vector(len, 10) &
           conv_std_logic_vector(id, 16) & opcode;
  end function;

  function make_request_word1(address : natural) return word_t is
  begin
    return x"FFFF" & conv_std_logic_vector(address, 48);
  end function;

  function make_response_word1(nand_sr : byte_t) return word_t is
  begin
    return x"00000000FFFF" & nand_sr & x"00";
  end function;

  function payload_word(data : byte_array_t; word_index : natural) return word_t is
    variable word_v : word_t := (others => '0');
    variable idx_v  : natural;
  begin
    for lane in 0 to 7 loop
      idx_v := word_index * 8 + lane;
      if idx_v < data'length then
        word_v(lane * 8 + 7 downto lane * 8) := data(data'low + idx_v);
      end if;
    end loop;
    return word_v;
  end function;

begin
  watchdog : process
  begin
    wait for 200 ms;
    assert false report "FSM/PHY integration timeout" severity failure;
  end process watchdog;

  stimulus : process
    procedure push_hdr_word(constant data : word_t) is
    begin
      while req_hdr_full_i = '1' loop
        wait until rising_edge(clk_i);
      end loop;
      req_hdr_wr_data_o <= data;
      req_hdr_wr_en_o <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      req_hdr_wr_en_o <= '0';
    end procedure;

    procedure push_wdata_word(constant data : word_t) is
    begin
      while req_wdata_full_i = '1' loop
        wait until rising_edge(clk_i);
      end loop;
      req_wdata_wr_data_o <= data;
      req_wdata_wr_en_o <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      req_wdata_wr_en_o <= '0';
    end procedure;

    procedure read_hdr_word(variable data_v : out word_t) is
      variable timeout_v : natural := 0;
    begin
      while resp_hdr_empty_i = '1' loop
        timeout_v := timeout_v + 1;
        assert timeout_v < C_WAIT_CYCLES_C
          report "Timeout waiting for FSM response header" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      resp_hdr_rd_en_o <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      resp_hdr_rd_en_o <= '0';
      data_v := resp_hdr_rd_data_i;
    end procedure;

    procedure read_rdata_word(variable data_v : out word_t) is
      variable timeout_v : natural := 0;
    begin
      while resp_rdata_empty_i = '1' loop
        timeout_v := timeout_v + 1;
        assert timeout_v < C_WAIT_CYCLES_C
          report "Timeout waiting for FSM response data" severity failure;
        wait until rising_edge(clk_i);
      end loop;
      resp_rdata_rd_en_o <= '1';
      wait until rising_edge(clk_i);
      wait for 200 ps;
      resp_rdata_rd_en_o <= '0';
      data_v := resp_rdata_rd_data_i;
    end procedure;

    procedure send_command(
      opcode  : byte_t;
      id      : natural;
      len     : natural;
      address : natural
    ) is
    begin
      push_hdr_word(make_word0(opcode, id, len));
      push_hdr_word(make_request_word1(address));
    end procedure;

    procedure send_write(
      opcode  : byte_t;
      id      : natural;
      address : natural;
      payload : byte_array_t
    ) is
      variable words_v : natural := (payload'length + 7) / 8;
    begin
      assert payload'length > 0
        report "Write payload must not be empty" severity failure;
      for w in 0 to words_v - 1 loop
        push_wdata_word(payload_word(payload, w));
      end loop;
      push_hdr_word(make_word0(opcode, id, payload'length));
      push_hdr_word(make_request_word1(address));
    end procedure;

    procedure expect_header_word(
      constant expected : word_t;
      constant msg      : string
    ) is
      variable actual_v : word_t;
    begin
      read_hdr_word(actual_v);
      assert actual_v = expected
        report msg & ": unexpected response header " & to_hstring(actual_v) &
               ", expected " & to_hstring(expected) severity failure;
    end procedure;

    procedure expect_empty_response(
      opcode : byte_t;
      id     : natural;
      nand_sr : byte_t
    ) is
    begin
      expect_header_word(make_word0(opcode, id, 0), "empty response word0");
      expect_header_word(make_response_word1(nand_sr), "empty response word1");
    end procedure;

    procedure expect_data_response(
      opcode : byte_t;
      id     : natural;
      expected : byte_array_t;
      nand_sr : byte_t
    ) is
      variable words_v : natural := (expected'length + 7) / 8;
      variable actual_v : word_t;
    begin
      assert expected'length > 0
        report "Expected data must not be empty" severity failure;
      expect_header_word(make_word0(opcode, id, expected'length),
                         "data response word0");
      expect_header_word(make_response_word1(nand_sr), "data response word1");
      for w in 0 to words_v - 1 loop
        read_rdata_word(actual_v);
        assert actual_v = payload_word(expected, w)
          report "Unexpected response data word " & integer'image(w) &
                 ": got " & to_hstring(actual_v) &
                 ", expected " & to_hstring(payload_word(expected, w))
          severity failure;
      end loop;
    end procedure;

    procedure expect_param_page(id : natural) is
      variable sum_v : natural := 0;
      variable byte_v : byte_t;
      variable idx_v : natural := 0;
      variable word_v : word_t;
    begin
      expect_header_word(make_word0(x"EC", id, C_PARAM_PAGE_LEN_C),
                         "parameter page word0");
      expect_header_word(make_response_word1(x"00"), "parameter page word1");
      for w in 0 to (C_PARAM_PAGE_LEN_C / 8) - 1 loop
        read_rdata_word(word_v);
        for lane in 0 to 7 loop
          byte_v := word_v(lane * 8 + 7 downto lane * 8);
          if idx_v < C_PARAM_PAGE_PREFIX_C'length then
            assert byte_v = C_PARAM_PAGE_PREFIX_C(idx_v)
              report "Parameter Page byte " & integer'image(idx_v) &
                     " expected " & to_hstring(C_PARAM_PAGE_PREFIX_C(idx_v)) &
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

  begin
    rst_no <= '0';
    req_hdr_wr_data_o <= (others => '0');
    req_hdr_wr_en_o <= '0';
    req_wdata_wr_data_o <= (others => '0');
    req_wdata_wr_en_o <= '0';
    resp_hdr_rd_en_o <= '0';
    resp_rdata_rd_en_o <= '0';
    wait for 1 us;
    rst_no <= '1';

    -- 1. Явный Reset (стартовый Reset FSM уже выполнила сам).
    send_command(x"FF", 1, 0, 0);
    expect_empty_response(x"FF", 1, x"00");

    -- 2. Async: Read Status, Read ID, Read Parameter Page.
    send_command(x"70", 2, 1, 0);
    expect_data_response(x"70", 2, C_STATUS_READY_C, x"E0");

    send_command(x"90", 3, 4, 16#20#);
    expect_data_response(x"90", 3, C_ONFI_ID_C, x"00");

    send_command(x"EC", 4, C_PARAM_PAGE_LEN_C, 0);
    expect_param_page(4);

    -- 3. Async: страницы 18 байт и Change Read Column.
    send_write(x"80", 5, 0, C_PAGE_ASYNC_18_C);
    expect_empty_response(x"80", 5, x"E0");
    send_command(x"00", 6, 18, 0);
    expect_data_response(x"00", 6, C_PAGE_ASYNC_18_C, x"00");
    send_command(x"05", 7, 6, 2);
    expect_data_response(x"05", 7, pattern(6, 16#42#), x"00");

    -- 4. Async: страница 100 байт (блок 1, страница 0).
    send_write(x"80", 20, C_PAGE_ROW_ASYNC_100_C * C_PAGE_BYTES_C, C_PAGE_ASYNC_100_C);
    expect_empty_response(x"80", 20, x"E0");
    send_command(x"00", 21, 100, C_PAGE_ROW_ASYNC_100_C * C_PAGE_BYTES_C);
    expect_data_response(x"00", 21, C_PAGE_ASYNC_100_C, x"00");

    -- 5. Async -> Sync.
    send_write(x"EF", 8, 1, C_FEATURES_C);
    expect_empty_response(x"EF", 8, x"00");

    -- 6. Sync: Read Status, Read ID, Get Features, повторный Set Features.
    send_command(x"70", 9, 1, 0);
    expect_data_response(x"70", 9, C_STATUS_READY_C, x"E0");

    send_command(x"90", 10, 4, 16#20#);
    expect_data_response(x"90", 10, C_ONFI_ID_C, x"00");

    send_command(x"EE", 11, 4, 1);
    expect_data_response(x"EE", 11, C_FEATURES_C, x"00");

    send_write(x"EF", 12, 1, C_FEATURES_C);
    expect_empty_response(x"EF", 12, x"00");

    -- 7. Sync: чтение страницы, записанной в async; Change Read Column.
    send_command(x"00", 13, 18, 0);
    expect_data_response(x"00", 13, C_PAGE_ASYNC_18_C, x"00");
    send_command(x"05", 14, 8, 4);
    expect_data_response(x"05", 14, pattern(8, 16#44#), x"00");

    -- 8. Sync: Program/Read страницы 18 байт и Change Read Column.
    send_write(x"80", 15, C_PAGE_BYTES_C, C_PAGE_SYNC_18_C);
    expect_empty_response(x"80", 15, x"E0");
    send_command(x"00", 16, 18, C_PAGE_BYTES_C);
    expect_data_response(x"00", 16, C_PAGE_SYNC_18_C, x"00");
    send_command(x"05", 17, 8, 4);
    expect_data_response(x"05", 17, pattern(8, 16#24#), x"00");

    -- 9. Sync: страница 100 байт (блок 1, страница 1).
    send_write(x"80", 22, C_PAGE_ROW_SYNC_100_C * C_PAGE_BYTES_C, C_PAGE_SYNC_100_C);
    expect_empty_response(x"80", 22, x"E0");
    send_command(x"00", 23, 100, C_PAGE_ROW_SYNC_100_C * C_PAGE_BYTES_C);
    expect_data_response(x"00", 23, C_PAGE_SYNC_100_C, x"00");

    -- 10. Sync -> Async через Reset и Read Status.
    send_command(x"FF", 18, 0, 0);
    expect_empty_response(x"FF", 18, x"00");
    send_command(x"70", 19, 1, 0);
    expect_data_response(x"70", 19, C_STATUS_READY_C, x"E0");

    wait for 100 ns;
    assert resp_hdr_empty_i = '1' and resp_rdata_empty_i = '1' and
           resp_err_empty_i = '1'
      report "Unexpected extra words left in FSM response FIFOs" severity failure;
    report "PASS: real PHY and NAND model" severity note;
    std.env.finish;
    wait;
  end process stimulus;
end architecture;
