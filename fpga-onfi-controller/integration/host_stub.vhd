library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;

entity host_stub is
  generic (
    TIMEOUT_CYCLES_G     : positive range 2 to integer'high := 10_000_000;
    TEST_DATA_BYTES_G    : positive range 1 to 1023 := 128;
    TEST_BLOCK_ADDRESS_G : std_logic_vector(47 downto 0) := (others => '0');
    TEST_PAGE_ADDRESS_G  : std_logic_vector(47 downto 0) := (others => '0')
  );
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    avlsts_dout_o  : out avlst_word_t;
    avlsts_valid_o : out std_logic;
    avlsts_ready_i : in  std_logic;
    avlsts_sop_o   : out std_logic;
    avlsts_eop_o   : out std_logic;

    avlstm_din_i   : in  avlst_word_t;
    avlstm_valid_i : in  std_logic;
    avlstm_ready_o : out std_logic;
    avlstm_sop_i   : in  std_logic;
    avlstm_eop_i   : in  std_logic
  );
end entity host_stub;

architecture rtl of host_stub is
  type state_t is (
    IDLE,
    SEND_HEADER,
    SEND_DATA,
    RECEIVE_HEADER,
    RECEIVE_DATA,
    DONE,
    FAILED
  );

  type expected_data_t is (
    IGNORE_DATA,
    ERASED_DATA,
    PATTERN_DATA
  );

  type test_case_t is record
    command       : onfi_command_t;
    request_id    : std_logic_vector(15 downto 0);
    length        : natural range 0 to 1023;
    address       : std_logic_vector(47 downto 0);
    expected_data : expected_data_t;
  end record;

  type test_case_array_t is array (natural range <>) of test_case_t;

  constant ZERO_LENGTH_C  : avlst_length_t := (others => '0');
  constant ZERO_ADDRESS_C : std_logic_vector(47 downto 0) := (others => '0');

  constant TESTS_C : test_case_array_t := (
    (ONFI_READ_ID,      x"0001", 2,                 ZERO_ADDRESS_C,       IGNORE_DATA),
    (ONFI_BLOCK_ERASE,  x"0002", 0,                 TEST_BLOCK_ADDRESS_G, IGNORE_DATA),
    (ONFI_READ,         x"0003", TEST_DATA_BYTES_G, TEST_PAGE_ADDRESS_G,  ERASED_DATA),
    (ONFI_PAGE_PROGRAM, x"0004", TEST_DATA_BYTES_G, TEST_PAGE_ADDRESS_G,  IGNORE_DATA),
    (ONFI_READ,         x"0005", TEST_DATA_BYTES_G, TEST_PAGE_ADDRESS_G,  PATTERN_DATA),
    (ONFI_BLOCK_ERASE,  x"0006", 0,                 TEST_BLOCK_ADDRESS_G, IGNORE_DATA),
    (ONFI_READ,         x"0007", TEST_DATA_BYTES_G, TEST_PAGE_ADDRESS_G,  ERASED_DATA)
  );

  subtype test_index_t is std_logic_vector(clog2(TESTS_C'length) - 1 downto 0);

  constant TEST_LAST_INDEX_C : test_index_t :=
    conv_std_logic_vector(TESTS_C'high, test_index_t'length);

  constant TIMEOUT_WIDTH_C : positive := clog2(TIMEOUT_CYCLES_G);

  constant TIMEOUT_LIMIT_C : std_logic_vector(TIMEOUT_WIDTH_C - 1 downto 0) :=
    conv_std_logic_vector(TIMEOUT_CYCLES_G - 1, TIMEOUT_WIDTH_C);

  signal state_r : state_t;

  signal test_index_count  : test_index_t;
  signal header_word_count : std_logic_vector(0 downto 0);
  signal data_offset_count : avlst_length_t;
  signal timeout_count     : std_logic_vector(TIMEOUT_WIDTH_C - 1 downto 0);

  signal response_word0_r : avlst_word_t;

  signal tx_length_s : avlst_length_t;
  -- signal rx_length_s : avlst_length_t;

  signal req_fire_s : std_logic;
  signal rsp_fire_s : std_logic;

  signal response_ok_s      : std_logic;
  signal request_done_s     : std_logic;
  signal transaction_done_s : std_logic;
  signal timeout_expired_s  : std_logic;
  signal fail_s             : std_logic;

  function get_test(index : test_index_t) return test_case_t is
    variable index_v : natural;
  begin
    for i in index'range loop
      if index(i) /= '0' and index(i) /= '1' then
        return TESTS_C(TESTS_C'low);
      end if;
    end loop;

    index_v := conv_integer(index);

    if index_v < TESTS_C'length then
      return TESTS_C(TESTS_C'low + index_v);
    end if;

    return TESTS_C(TESTS_C'low);
  end function get_test;

  function get_tx_length(index : test_index_t) return avlst_length_t is
    variable test_v   : test_case_t;
    variable length_v : avlst_length_t := (others => '0');
  begin
    test_v := get_test(index);

    if test_v.command = ONFI_PAGE_PROGRAM then
      length_v := conv_std_logic_vector(test_v.length, length_v'length);
    end if;

    return length_v;
  end function get_tx_length;

  function get_rx_length(index : test_index_t) return avlst_length_t is
    variable test_v   : test_case_t;
    variable length_v : avlst_length_t := (others => '0');
  begin
    test_v := get_test(index);

    if is_read_command(test_v.command) then
      length_v := conv_std_logic_vector(test_v.length, length_v'length);
    end if;

    return length_v;
  end function get_rx_length;

  function make_request_word(
    index      : test_index_t;
    word_index : natural range 0 to 1
  ) return avlst_word_t is
    variable test_v   : test_case_t;
    variable header_v : avlst_request_header_t;
    variable words_v  : avlst_header_words_t;
  begin
    test_v := get_test(index);

    header_v := (
      opcode     => command_to_internal_id(test_v.command),
      request_id => test_v.request_id,
      length     => conv_std_logic_vector(test_v.length, AVLST_LENGTH_WIDTH_C),
      address    => test_v.address,
      first_mask => x"FF",
      last_mask  => x"FF"
    );

    words_v := avlst_encode_request_header(header_v);

    return words_v(word_index);
  end function make_request_word;

  function test_data_byte(index : natural) return byte_t is
  begin
    return conv_std_logic_vector(index mod 256, byte_t'length) xor x"A5";
  end function test_data_byte;

  function make_data_word(
    kind   : expected_data_t;
    offset : avlst_length_t;
    length : avlst_length_t
  ) return avlst_word_t is
    variable word_v   : avlst_word_t := (others => '0');
    variable offset_v : natural;
    variable length_v : natural;
  begin
    for i in offset'range loop
      if offset(i) /= '0' and offset(i) /= '1' then
        return word_v;
      end if;

      if length(i) /= '0' and length(i) /= '1' then
        return word_v;
      end if;
    end loop;

    offset_v := conv_integer(offset);
    length_v := conv_integer(length);

    for lane in 0 to AVLST_SYMBOLS_PER_BEAT_C - 1 loop
      if offset_v + lane < length_v then
        if kind = ERASED_DATA then
          word_v(lane * byte_t'length + 7 downto lane * byte_t'length) := x"FF";

        elsif kind = PATTERN_DATA then
          word_v(lane * byte_t'length + 7 downto lane * byte_t'length) :=
            test_data_byte(offset_v + lane);
        end if;
      end if;
    end loop;

    return word_v;
  end function make_data_word;

  function is_last_word(
    offset : avlst_length_t;
    length : avlst_length_t
  ) return boolean is
    variable next_offset_v : std_logic_vector(offset'length downto 0);
  begin
    for i in offset'range loop
      if offset(i) /= '0' and offset(i) /= '1' then
        return false;
      end if;

      if length(i) /= '0' and length(i) /= '1' then
        return false;
      end if;
    end loop;

    next_offset_v := ('0' & offset) +
      conv_std_logic_vector(AVLST_SYMBOLS_PER_BEAT_C, next_offset_v'length);

    return next_offset_v >= ('0' & length);
  end function is_last_word;

  function response_header_ok(
    word_0     : avlst_word_t;
    word_1     : avlst_word_t;
    test_index : test_index_t;
    sop        : std_logic;
    eop        : std_logic
  ) return boolean is
    variable test_v     : test_case_t;
    variable words_v    : avlst_header_words_t;
    variable response_v : avlst_response_header_t;
    variable length_v   : avlst_length_t;
  begin
    test_v := get_test(test_index);
    length_v := get_rx_length(test_index);

    if sop /= '0' then
      return false;
    end if;

    if length_v = ZERO_LENGTH_C then
      if eop /= '1' then
        return false;
      end if;
    elsif eop /= '0' then
      return false;
    end if;

    words_v(0) := word_0;
    words_v(1) := word_1;

    response_v := avlst_decode_response_header(words_v);

    if response_v.opcode /= command_to_internal_id(test_v.command) or
       response_v.request_id /= test_v.request_id or
       response_v.length /= length_v or
       response_v.error_code /= x"00" or
       response_v.result /= FSM_RESULT_SUCCESS_C or
       response_v.first_mask /= x"FF" or
       response_v.last_mask /= x"FF" then
      return false;
    end if;

    if test_v.command = ONFI_BLOCK_ERASE or test_v.command = ONFI_PAGE_PROGRAM then
      if response_v.nand_sr(6) /= '1' or response_v.nand_sr(0) /= '0' then
        return false;
      end if;
    end if;

    return true;
  end function response_header_ok;

  function response_data_ok(
    data       : avlst_word_t;
    test_index : test_index_t;
    offset     : avlst_length_t;
    sop        : std_logic;
    eop        : std_logic
  ) return boolean is
    variable test_v   : test_case_t;
    variable length_v : avlst_length_t;
  begin
    test_v := get_test(test_index);
    length_v := get_rx_length(test_index);

    if sop /= '0' then
      return false;
    end if;

    if is_last_word(offset, length_v) then
      if eop /= '1' then
        return false;
      end if;
    elsif eop /= '0' then
      return false;
    end if;

    if test_v.expected_data = IGNORE_DATA then
      return true;
    end if;

    return data = make_data_word(test_v.expected_data, offset, length_v);
  end function response_data_ok;

begin
  tx_length_s <= get_tx_length(test_index_count);
  -- rx_length_s <= get_rx_length(test_index_count);

  req_fire_s <= avlsts_valid_o and avlsts_ready_i;
  rsp_fire_s <= avlstm_valid_i and avlstm_ready_o;

  response_ok_s <= '1' when
    (state_r = RECEIVE_HEADER and header_word_count = "0" and
     avlstm_sop_i = '1' and avlstm_eop_i = '0') or
    (state_r = RECEIVE_HEADER and header_word_count = "1" and
     response_header_ok(
       response_word0_r,
       avlstm_din_i,
       test_index_count,
       avlstm_sop_i,
       avlstm_eop_i
     )) or
    (state_r = RECEIVE_DATA and
     response_data_ok(
       avlstm_din_i,
       test_index_count,
       data_offset_count,
       avlstm_sop_i,
       avlstm_eop_i
     ))
    else '0';

  request_done_s     <= req_fire_s and avlsts_eop_o;
  transaction_done_s <= rsp_fire_s and response_ok_s and avlstm_eop_i;

  timeout_expired_s <= '1' when
    (avlsts_valid_o = '1' or avlstm_ready_o = '1') and
    timeout_count = TIMEOUT_LIMIT_C and
    req_fire_s = '0' and rsp_fire_s = '0'
    else '0';

  fail_s <= timeout_expired_s or (rsp_fire_s and not response_ok_s);

  switch_state : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      state_r <= IDLE;

    elsif rising_edge(clk_i) then
      if fail_s = '1' then
        state_r <= FAILED;

      else
        case state_r is
          when IDLE =>
            state_r <= SEND_HEADER;

          when SEND_HEADER =>
            if request_done_s = '1' then
              state_r <= RECEIVE_HEADER;
            elsif req_fire_s = '1' and header_word_count = "1" then
              state_r <= SEND_DATA;
            end if;

          when SEND_DATA =>
            if request_done_s = '1' then
              state_r <= RECEIVE_HEADER;
            end if;

          when RECEIVE_HEADER | RECEIVE_DATA =>
            if transaction_done_s = '1' then
              if test_index_count = TEST_LAST_INDEX_C then
                state_r <= DONE;
              else
                state_r <= SEND_HEADER;
              end if;

            elsif rsp_fire_s = '1' and header_word_count = "1" then
              state_r <= RECEIVE_DATA;
            end if;

          when DONE | FAILED =>
            null;
        end case;
      end if;
    end if;
  end process switch_state;

  assign_signals : process (clk_i, rst_ni) is
    procedure clear_outputs is
    begin
      avlsts_dout_o  <= (others => '0');
      avlsts_valid_o <= '0';
      avlsts_sop_o   <= '0';
      avlsts_eop_o   <= '0';
      avlstm_ready_o <= '0';
    end procedure clear_outputs;

    procedure start_request(index : test_index_t) is
    begin
      test_index_count  <= index;
      header_word_count <= "0";
      data_offset_count <= (others => '0');

      avlsts_dout_o  <= make_request_word(index, 0);
      avlsts_valid_o <= '1';
      avlsts_sop_o   <= '1';
      avlsts_eop_o   <= '0';
      avlstm_ready_o <= '0';
    end procedure start_request;

    procedure load_data_word(offset : avlst_length_t) is
    begin
      data_offset_count <= offset;
      avlsts_dout_o <= make_data_word(PATTERN_DATA, offset, tx_length_s);

      if is_last_word(offset, tx_length_s) then
        avlsts_eop_o <= '1';
      else
        avlsts_eop_o <= '0';
      end if;
    end procedure load_data_word;
  begin
    if rst_ni = '0' then
      clear_outputs;
      test_index_count  <= (others => '0');
      header_word_count <= "0";
      data_offset_count <= (others => '0');
      timeout_count     <= (others => '0');
      response_word0_r  <= (others => '0');

    elsif rising_edge(clk_i) then
      if req_fire_s = '1' or rsp_fire_s = '1' then
        timeout_count <= (others => '0');

      elsif (avlsts_valid_o = '1' or avlstm_ready_o = '1') and
            timeout_count /= TIMEOUT_LIMIT_C then
        timeout_count <= timeout_count + 1;
      end if;

      if fail_s = '1' then
        clear_outputs;

      elsif request_done_s = '1' then
        header_word_count <= "0";
        data_offset_count <= (others => '0');
        avlsts_dout_o     <= (others => '0');
        avlsts_valid_o    <= '0';
        avlsts_sop_o      <= '0';
        avlsts_eop_o      <= '0';
        avlstm_ready_o    <= '1';

      elsif transaction_done_s = '1' then
        if test_index_count = TEST_LAST_INDEX_C then
          clear_outputs;
        else
          start_request(test_index_count + 1);
        end if;

      else
        case state_r is
          when IDLE =>
            start_request((others => '0'));

          when SEND_HEADER =>
            if req_fire_s = '1' then
              if header_word_count = "0" then
                header_word_count <= "1";
                avlsts_dout_o <= make_request_word(test_index_count, 1);
                avlsts_sop_o <= '0';

                if tx_length_s = ZERO_LENGTH_C then
                  avlsts_eop_o <= '1';
                end if;

              else
                header_word_count <= "0";
                load_data_word(ZERO_LENGTH_C);
              end if;
            end if;

          when SEND_DATA =>
            if req_fire_s = '1' then
              load_data_word(data_offset_count + AVLST_SYMBOLS_PER_BEAT_C);
            end if;

          when RECEIVE_HEADER =>
            if rsp_fire_s = '1' then
              if header_word_count = "0" then
                response_word0_r <= avlstm_din_i;
              end if;

              header_word_count <= not header_word_count;
            end if;

          when RECEIVE_DATA =>
            if rsp_fire_s = '1' then
              data_offset_count <= data_offset_count + AVLST_SYMBOLS_PER_BEAT_C;
            end if;

          when DONE | FAILED =>
            null;
        end case;
      end if;
    end if;
  end process assign_signals;

end architecture rtl;
