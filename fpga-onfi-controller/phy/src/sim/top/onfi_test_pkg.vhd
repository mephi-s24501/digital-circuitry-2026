library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;

-- Вспомогательный пакет для тестов верхнего уровня OnfiPhy.
-- Содержит упаковку/распаковку байт и FIFO-транспорт (4 очереди FSM-стороны).
package onfi_test_pkg is

  constant C_TXN_TIMEOUT_C : time := 20 ms;

  function pattern(len : natural; repeat_first : natural) return byte_array_t;
  function join_bytes(a, b : byte_array_t) return byte_array_t;
  function bytes1(b0 : byte_t) return byte_array_t;
  function bytes2(b0, b1 : byte_t) return byte_array_t;
  function bytes4(b0, b1, b2, b3 : byte_t) return byte_array_t;
  function bytes5(b0, b1, b2, b3, b4 : byte_t) return byte_array_t;

  -- Адрес NAND: COLUMN (2 байта) + ROW (3 байта), младший байт первым.
  function addr5(col, row : natural) return byte_array_t;
  function col2(col : natural) return byte_array_t;
  function row3(row : natural) return byte_array_t;

  function make_header(
    id        : natural;
    cmd1      : byte_t;
    cmd2      : byte_t;
    cmd2_en   : std_logic;
    col_cnt   : natural;
    row_cnt   : natural;
    data_len  : natural;
    addr      : byte_array_t
  ) return fsm_header_in_t;

  procedure push_hdr_word(
    signal clk_i     : in  std_logic;
    signal wr_data_o : out std_logic_vector(127 downto 0);
    signal wr_en_o   : out std_logic;
    signal full_i    : in  std_logic;
    constant word_i  : in  std_logic_vector(127 downto 0)
  );

  procedure push_payload_word(
    signal clk_i     : in  std_logic;
    signal wr_data_o : out std_logic_vector(63 downto 0);
    signal wr_en_o   : out std_logic;
    signal full_i    : in  std_logic;
    constant word_i  : in  std_logic_vector(63 downto 0)
  );

  -- Отправить запрос без payload: только заголовок в HDR_IN.
  procedure send_header_request(
    signal clk_i         : in  std_logic;
    signal hdr_wr_data_o : out std_logic_vector(127 downto 0);
    signal hdr_wr_en_o   : out std_logic;
    signal hdr_full_i    : in  std_logic;
    constant header_i    : in  fsm_header_in_t
  );

  -- Отправить запрос: сначала payload в PAYLOAD_IN, затем заголовок в HDR_IN.
  procedure send_request(
    signal clk_i              : in  std_logic;
    signal hdr_wr_data_o      : out std_logic_vector(127 downto 0);
    signal hdr_wr_en_o        : out std_logic;
    signal hdr_full_i         : in  std_logic;
    signal payload_wr_data_o  : out std_logic_vector(63 downto 0);
    signal payload_wr_en_o    : out std_logic;
    signal payload_full_i     : in  std_logic;
    constant header_i         : in  fsm_header_in_t;
    constant payload_i        : in  byte_array_t
  );

  procedure read_hdr_word(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable word_out_v   : out std_logic_vector(63 downto 0);
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  );

  procedure read_header(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable header_out_v : out fsm_header_out_t;
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  );

  procedure read_rdata_word(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable word_out_v   : out std_logic_vector(63 downto 0);
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  );

  -- Прочитать из RDATA expected_i'length байт и проверить их и нулевой хвост.
  procedure read_rdata_bytes(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    constant expected_i : in byte_array_t;
    constant timeout_i  : in time := C_TXN_TIMEOUT_C
  );

end package onfi_test_pkg;

package body onfi_test_pkg is

  function pattern(len : natural; repeat_first : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to len - 1);
  begin
    for i in 0 to len - 1 loop
      result_v(i) := conv_std_logic_vector((repeat_first + i) mod 256, 8);
    end loop;
    return result_v;
  end function pattern;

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
  end function join_bytes;

  function bytes1(b0 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 0);
  begin
    result_v(0) := b0;
    return result_v;
  end function bytes1;

  function bytes2(b0, b1 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 1);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    return result_v;
  end function bytes2;

  function bytes4(b0, b1, b2, b3 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 3);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    result_v(2) := b2;
    result_v(3) := b3;
    return result_v;
  end function bytes4;

  function bytes5(b0, b1, b2, b3, b4 : byte_t) return byte_array_t is
    variable result_v : byte_array_t(0 to 4);
  begin
    result_v(0) := b0;
    result_v(1) := b1;
    result_v(2) := b2;
    result_v(3) := b3;
    result_v(4) := b4;
    return result_v;
  end function bytes5;

  function addr5(col, row : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 4);
    variable col_v    : std_logic_vector(15 downto 0) := conv_std_logic_vector(col, 16);
    variable row_v    : std_logic_vector(23 downto 0) := conv_std_logic_vector(row, 24);
  begin
    result_v(0) := col_v(7 downto 0);
    result_v(1) := col_v(15 downto 8);
    result_v(2) := row_v(7 downto 0);
    result_v(3) := row_v(15 downto 8);
    result_v(4) := row_v(23 downto 16);
    return result_v;
  end function addr5;

  function col2(col : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 1);
    variable col_v    : std_logic_vector(15 downto 0) := conv_std_logic_vector(col, 16);
  begin
    result_v(0) := col_v(7 downto 0);
    result_v(1) := col_v(15 downto 8);
    return result_v;
  end function col2;

  function row3(row : natural) return byte_array_t is
    variable result_v : byte_array_t(0 to 2);
    variable row_v    : std_logic_vector(23 downto 0) := conv_std_logic_vector(row, 24);
  begin
    result_v(0) := row_v(7 downto 0);
    result_v(1) := row_v(15 downto 8);
    result_v(2) := row_v(23 downto 16);
    return result_v;
  end function row3;

  function make_header(
    id        : natural;
    cmd1      : byte_t;
    cmd2      : byte_t;
    cmd2_en   : std_logic;
    col_cnt   : natural;
    row_cnt   : natural;
    data_len  : natural;
    addr      : byte_array_t
  ) return fsm_header_in_t is
    variable hdr_v  : fsm_header_in_t;
    variable addr_v : std_logic_vector(63 downto 0) := (others => '0');
  begin
    assert addr'length <= 8
      report "Header ADDR supports at most 8 bytes" severity failure;
    for i in 0 to addr'length - 1 loop
      addr_v(i * 8 + 7 downto i * 8) := addr(addr'low + i);
    end loop;
    hdr_v.id       := conv_std_logic_vector(id, 16);
    hdr_v.cmd1     := cmd1;
    hdr_v.cmd2     := cmd2;
    hdr_v.cmd2_en  := cmd2_en;
    hdr_v.col_cnt  := conv_std_logic_vector(col_cnt, 4);
    hdr_v.row_cnt  := conv_std_logic_vector(row_cnt, 4);
    hdr_v.data_len := conv_std_logic_vector(data_len, 16);
    hdr_v.addr     := addr_v;
    return hdr_v;
  end function make_header;

  procedure push_hdr_word(
    signal clk_i     : in  std_logic;
    signal wr_data_o : out std_logic_vector(127 downto 0);
    signal wr_en_o   : out std_logic;
    signal full_i    : in  std_logic;
    constant word_i  : in  std_logic_vector(127 downto 0)
  ) is
  begin
    while full_i = '1' loop
      wait until rising_edge(clk_i);
    end loop;
    wr_data_o <= word_i;
    wr_en_o   <= '1';
    wait until rising_edge(clk_i);
    wait for 200 ps;
    wr_en_o <= '0';
  end procedure push_hdr_word;

  procedure push_payload_word(
    signal clk_i     : in  std_logic;
    signal wr_data_o : out std_logic_vector(63 downto 0);
    signal wr_en_o   : out std_logic;
    signal full_i    : in  std_logic;
    constant word_i  : in  std_logic_vector(63 downto 0)
  ) is
  begin
    while full_i = '1' loop
      wait until rising_edge(clk_i);
    end loop;
    wr_data_o <= word_i;
    wr_en_o   <= '1';
    wait until rising_edge(clk_i);
    wait for 200 ps;
    wr_en_o <= '0';
  end procedure push_payload_word;

  procedure send_header_request(
    signal clk_i         : in  std_logic;
    signal hdr_wr_data_o : out std_logic_vector(127 downto 0);
    signal hdr_wr_en_o   : out std_logic;
    signal hdr_full_i    : in  std_logic;
    constant header_i    : in  fsm_header_in_t
  ) is
  begin
    push_hdr_word(clk_i, hdr_wr_data_o, hdr_wr_en_o, hdr_full_i,
                  fsm_header_to_vector(header_i));
  end procedure send_header_request;

  procedure send_request(
    signal clk_i              : in  std_logic;
    signal hdr_wr_data_o      : out std_logic_vector(127 downto 0);
    signal hdr_wr_en_o        : out std_logic;
    signal hdr_full_i         : in  std_logic;
    signal payload_wr_data_o  : out std_logic_vector(63 downto 0);
    signal payload_wr_en_o    : out std_logic;
    signal payload_full_i     : in  std_logic;
    constant header_i         : in  fsm_header_in_t;
    constant payload_i        : in  byte_array_t
  ) is
    variable word_v  : std_logic_vector(63 downto 0);
    variable idx_v   : natural := 0;
    variable words_v : natural;
  begin
    if payload_i'length /= 0 then
      words_v := (payload_i'length + 7) / 8;
      for w in 0 to words_v - 1 loop
        word_v := (others => '0');
        for lane in 0 to 7 loop
          if idx_v < payload_i'length then
            word_v(lane * 8 + 7 downto lane * 8) := payload_i(payload_i'low + idx_v);
            idx_v := idx_v + 1;
          end if;
        end loop;
        push_payload_word(clk_i, payload_wr_data_o, payload_wr_en_o,
                          payload_full_i, word_v);
      end loop;
    end if;

    push_hdr_word(clk_i, hdr_wr_data_o, hdr_wr_en_o, hdr_full_i,
                  fsm_header_to_vector(header_i));
  end procedure send_request;

  procedure read_hdr_word(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable word_out_v   : out std_logic_vector(63 downto 0);
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  ) is
    variable start_v : time;
  begin
    start_v := now;
    while empty_i = '1' loop
      assert now - start_v < timeout_i
        report "Timeout waiting for HDR_OUT" severity failure;
      wait until rising_edge(clk_i);
    end loop;
    rd_en_o <= '1';
    wait until rising_edge(clk_i);
    wait for 200 ps;
    rd_en_o <= '0';
    word_out_v := rd_data_i;
  end procedure read_hdr_word;

  procedure read_header(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable header_out_v : out fsm_header_out_t;
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  ) is
    variable word_v : std_logic_vector(63 downto 0);
  begin
    read_hdr_word(clk_i, rd_data_i, rd_en_o, empty_i, word_v, timeout_i);
    header_out_v := vector_to_fsm_header_out(word_v);
  end procedure read_header;

  procedure read_rdata_word(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    variable word_out_v   : out std_logic_vector(63 downto 0);
    constant timeout_i : in time := C_TXN_TIMEOUT_C
  ) is
    variable start_v : time;
  begin
    start_v := now;
    while empty_i = '1' loop
      assert now - start_v < timeout_i
        report "Timeout waiting for RDATA" severity failure;
      wait until rising_edge(clk_i);
    end loop;
    rd_en_o <= '1';
    wait until rising_edge(clk_i);
    wait for 200 ps;
    rd_en_o <= '0';
    word_out_v := rd_data_i;
  end procedure read_rdata_word;

  procedure read_rdata_bytes(
    signal clk_i      : in  std_logic;
    signal rd_data_i  : in  std_logic_vector(63 downto 0);
    signal rd_en_o    : out std_logic;
    signal empty_i    : in  std_logic;
    constant expected_i : in byte_array_t;
    constant timeout_i  : in time := C_TXN_TIMEOUT_C
  ) is
    variable word_v  : std_logic_vector(63 downto 0);
    variable idx_v   : natural := 0;
    variable words_v : natural;
  begin
    if expected_i'length = 0 then
      return;
    end if;
    words_v := (expected_i'length + 7) / 8;
    for w in 0 to words_v - 1 loop
      read_rdata_word(clk_i, rd_data_i, rd_en_o, empty_i, word_v, timeout_i);
      for lane in 0 to 7 loop
        if idx_v < expected_i'length then
          assert word_v(lane * 8 + 7 downto lane * 8) =
                 expected_i(expected_i'low + idx_v)
            report "RDATA byte " & integer'image(idx_v) &
                   " expected " & to_hstring(expected_i(expected_i'low + idx_v)) &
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
  end procedure read_rdata_bytes;

end package body onfi_test_pkg;
