library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

entity onfi_intake is
  generic (
    PAGE_DATA_BYTES_G    : positive := 2048;
    COL_CYCLES_G         : positive range 1 to 2 := 2;
    ROW_CYCLES_G         : positive range 1 to 4 := 3;
    MAX_DATA_BYTES_G     : positive range 768 to 1023 := 1023
  );
  port (
    clk_i               : in  std_logic;
    rst_ni              : in  std_logic;
    -- Очереди запросов от Slave.
    req_hdr_data_i      : in  std_logic_vector(63 downto 0);
    req_hdr_empty_i     : in  std_logic;
    req_hdr_rd_en_o     : out std_logic;
    req_wdata_data_i    : in  std_logic_vector(63 downto 0);
    req_wdata_empty_i   : in  std_logic;
    req_wdata_rd_en_o   : out std_logic;
    request_valid_o     : out std_logic;
    request_ready_i     : in  std_logic;
    request_o           : out request_t;
    header_o            : out word_t;
    payload_words_o     : out natural range 0 to words(MAX_DATA_BYTES_G + COL_CYCLES_G + ROW_CYCLES_G);
    buffered_words_o    : out natural range 0 to words(MAX_DATA_BYTES_G);
    carry_o             : out word_t;
    payload_start_i     : in  std_logic;
    payload_done_i      : in  std_logic;
    payload_wr_addr_o   : out natural range 0 to words(MAX_DATA_BYTES_G) - 1;
    payload_wr_data_o   : out word_t
  );
end entity onfi_intake;

architecture rtl of onfi_intake is
  type nand_opcodes_t is record
    cmd1 : byte_t;
    cmd2 : byte_t;
  end record nand_opcodes_t;

  -- Slave передаёт коды операций проекта. Здесь переводим их в командные байты NAND.
  function nand_opcodes(project_opcode : byte_t) return nand_opcodes_t is
  begin
    case project_opcode is
      when x"01" => return (cmd1 => x"00", cmd2 => x"30");
      when x"02" => return (cmd1 => x"80", cmd2 => x"10");
      when x"03" => return (cmd1 => x"90", cmd2 => x"00");
      when x"04" => return (cmd1 => x"60", cmd2 => x"D0");
      when x"05" => return (cmd1 => x"EC", cmd2 => x"00");
      when x"06" => return (cmd1 => x"FF", cmd2 => x"00");
      when x"07" => return (cmd1 => x"05", cmd2 => x"E0");
      when x"09" => return (cmd1 => x"EF", cmd2 => x"00");
      when x"0A" => return (cmd1 => x"EE", cmd2 => x"00");
      when others => return (cmd1 => x"FF", cmd2 => x"00"); -- Остальные коды отсекает Slave.
    end case;
  end function nand_opcodes;

  constant PAGE_SHIFT_C     : natural := clog2(PAGE_DATA_BYTES_G);
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant PAYLOAD_WORDS_C  : positive := words(MAX_DATA_BYTES_G + COL_CYCLES_G + ROW_CYCLES_G);
  type intake_state_t is (wait_word_0, wait_word_1, read_write_data, request_ready);

  signal opcodes_s : nand_opcodes_t;
  signal col_count_s : natural range 0 to 2;
  signal row_count_s : natural range 0 to 4;
  signal write_length_s : natural range 0 to MAX_DATA_BYTES_G;
  signal remaining_s : natural range 0 to MAX_DATA_BYTES_G;
  signal address_s : unsigned(31 downto 0);
  signal row_s : unsigned(31 downto 0);
  signal column_s : unsigned(31 downto 0);
  signal first_bits_s : word_t;
  signal last_bits_s : word_t;
  signal wdata_s : word_t;
  signal packed_s : unsigned(127 downto 0);
  signal intake_state_r : intake_state_t;
  signal intake_state_nr : intake_state_t;
  signal intake_request_r : request_t;
  signal intake_request_nr : request_t;
  signal intake_opcodes_r : nand_opcodes_t;
  signal intake_opcodes_nr : nand_opcodes_t;
  signal intake_cmd2_en_r : std_logic;
  signal intake_cmd2_en_nr : std_logic;
  signal intake_header_r : word_t;
  signal intake_header_nr : word_t;
  signal address_bytes_r : natural range 0 to 6;
  signal address_bytes_nr : natural range 0 to 6;
  signal payload_words_r : natural range 0 to PAYLOAD_WORDS_C;
  signal payload_words_nr : natural range 0 to PAYLOAD_WORDS_C;
  signal intake_index_r : natural range 0 to DATA_WORDS_C - 1;
  signal intake_index_nr : natural range 0 to DATA_WORDS_C - 1;
  signal buffered_words_r : natural range 0 to DATA_WORDS_C;
  signal buffered_words_nr : natural range 0 to DATA_WORDS_C;
  signal carry_word_r : word_t;
  signal carry_word_nr : word_t;
  signal payload_busy_r : std_logic;
  signal payload_busy_nr : std_logic;
begin
  request_valid_o <= '1' when intake_state_r = request_ready else '0';
  request_o <= intake_request_r;
  header_o <= intake_header_r;
  payload_words_o <= payload_words_r;
  buffered_words_o <= buffered_words_r;
  carry_o <= carry_word_r;

  -- Разрешения FIFO учитывают сброс, наличие входного слова и место для записи.
  req_hdr_rd_en_o <= '1' when rst_ni = '1' and req_hdr_empty_i = '0' and
                              ((intake_state_r = wait_word_0 and payload_busy_r = '0') or
                               intake_state_r = wait_word_1) else '0';
  req_wdata_rd_en_o <= '1' when rst_ni = '1' and intake_state_r = read_write_data and
                                req_wdata_empty_i = '0' else '0';

  opcodes_s <= nand_opcodes(req_hdr_data_i(7 downto 0));
  with intake_request_r.command select col_count_s <=
    COL_CYCLES_G when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_CHANGE_READ_COLUMN,
    1 when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES,
    0 when others;
  with intake_request_r.command select row_count_s <=
    ROW_CYCLES_G when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_BLOCK_ERASE,
    0 when others;
  write_length_s <= intake_request_r.length when intake_request_r.command = ONFI_PAGE_PROGRAM or
                                                intake_request_r.command = ONFI_SET_FEATURES else 0;

  address_s <= unsigned(req_hdr_data_i(63 downto 32));
  row_s <= shift_right(address_s, PAGE_SHIFT_C);
  column_s <= address_s - shift_left(row_s, PAGE_SHIFT_C);

  -- Обе маски действуют одновременно, если длина равна одному байту.
  remaining_s <= intake_request_r.length - 8 * intake_index_r when intake_state_r = read_write_data else 0;
  first_bits_s <= x"00000000000000" & (not intake_request_r.first_mask)
    when intake_request_r.command = ONFI_PAGE_PROGRAM and intake_index_r = 0 else (others => '0');
  last_bits_s <= std_logic_vector(shift_left(resize(unsigned(not intake_request_r.last_mask), 64),
                                             8 * (remaining_s - 1)))
    when intake_request_r.command = ONFI_PAGE_PROGRAM and remaining_s >= 1 and remaining_s <= 8 else (others => '0');
  wdata_s <= valid_bytes(req_wdata_data_i, remaining_s) or first_bits_s or last_bits_s;

  -- Младшая часть заполняет текущее слово, старшая переносится в следующее.
  packed_s <= shift_left(resize(unsigned(wdata_s), 128), 8 * address_bytes_r);
  payload_wr_addr_o <= intake_index_r;
  payload_wr_data_o <= std_logic_vector(packed_s(63 downto 0)) or carry_word_r;

  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      intake_state_r <= wait_word_0;
      intake_request_r <= EMPTY_REQUEST_C;
      intake_opcodes_r <= (cmd1 => x"00", cmd2 => x"00");
      intake_cmd2_en_r <= '0';
      intake_header_r <= (others => '0');
      address_bytes_r <= 0;
      payload_words_r <= 0;
      intake_index_r <= 0;
      buffered_words_r <= 0;
      payload_busy_r <= '0';
      carry_word_r <= (others => '0');
    elsif rising_edge(clk_i) then
      intake_state_r <= intake_state_nr;
      intake_request_r <= intake_request_nr;
      intake_opcodes_r <= intake_opcodes_nr;
      intake_cmd2_en_r <= intake_cmd2_en_nr;
      intake_header_r <= intake_header_nr;
      address_bytes_r <= address_bytes_nr;
      payload_words_r <= payload_words_nr;
      intake_index_r <= intake_index_nr;
      buffered_words_r <= buffered_words_nr;
      carry_word_r <= carry_word_nr;
      payload_busy_r <= payload_busy_nr;
    end if;
  end process registers;

  actions : process (all) is
  begin
    intake_state_nr <= intake_state_r;
    intake_request_nr <= intake_request_r;
    intake_opcodes_nr <= intake_opcodes_r;
    intake_cmd2_en_nr <= intake_cmd2_en_r;
    intake_header_nr <= intake_header_r;
    address_bytes_nr <= address_bytes_r;
    payload_words_nr <= payload_words_r;
    intake_index_nr <= intake_index_r;
    buffered_words_nr <= buffered_words_r;
    carry_word_nr <= carry_word_r;
    payload_busy_nr <= payload_busy_r;

    -- Новый запрос может занять буфер после записи последнего слова в PAYLOAD_IN.
    if payload_done_i = '1' then
      payload_busy_nr <= '0';
    end if;
    case intake_state_r is
      when wait_word_0 =>
        if req_hdr_rd_en_o = '1' then
          intake_request_nr.opcode <= req_hdr_data_i(7 downto 0);
          intake_request_nr.id <= req_hdr_data_i(23 downto 8);
          intake_request_nr.length <= to_integer(unsigned(req_hdr_data_i(33 downto 24)));
          intake_opcodes_nr <= opcodes_s;
          if is_first_cycle_op(opcodes_s.cmd1) then
            intake_cmd2_en_nr <= '1';
            intake_request_nr.command <= op_pair_to_command(opcodes_s.cmd1, opcodes_s.cmd2);
          else
            intake_cmd2_en_nr <= '0';
            intake_request_nr.command <= op_to_command(opcodes_s.cmd1);
          end if;
          intake_state_nr <= wait_word_1;
        end if;

      when wait_word_1 =>
        if req_hdr_rd_en_o = '1' then
          intake_request_nr.first_mask <= req_hdr_data_i(23 downto 16);
          intake_request_nr.last_mask <= req_hdr_data_i(31 downto 24);
          carry_word_nr <= (others => '0');
          case intake_request_r.command is
            when ONFI_READ | ONFI_PAGE_PROGRAM =>
              carry_word_nr(COL_CYCLES_G * 8 - 1 downto 0) <=
                std_logic_vector(column_s(COL_CYCLES_G * 8 - 1 downto 0));
              carry_word_nr((COL_CYCLES_G + ROW_CYCLES_G) * 8 - 1 downto COL_CYCLES_G * 8) <=
                std_logic_vector(row_s(ROW_CYCLES_G * 8 - 1 downto 0));
            when ONFI_BLOCK_ERASE =>
              carry_word_nr(ROW_CYCLES_G * 8 - 1 downto 0) <=
                std_logic_vector(row_s(ROW_CYCLES_G * 8 - 1 downto 0));
            when ONFI_CHANGE_READ_COLUMN =>
              carry_word_nr(COL_CYCLES_G * 8 - 1 downto 0) <=
                std_logic_vector(address_s(COL_CYCLES_G * 8 - 1 downto 0));
            when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
              carry_word_nr(7 downto 0) <= std_logic_vector(address_s(7 downto 0));
            when others => null;
          end case;
          intake_header_nr <= phy_header(
            intake_request_r.id, intake_opcodes_r.cmd1, intake_opcodes_r.cmd2, intake_cmd2_en_r,
            col_count_s, row_count_s, intake_request_r.length
          );
          address_bytes_nr <= col_count_s + row_count_s;
          payload_words_nr <= words(col_count_s + row_count_s + write_length_s);
          intake_index_nr <= 0;
          buffered_words_nr <= 0;
          if write_length_s = 0 then
            intake_state_nr <= request_ready;
          else
            intake_state_nr <= read_write_data;
          end if;
        end if;

      when read_write_data =>
        if req_wdata_rd_en_o = '1' then
          carry_word_nr <= std_logic_vector(packed_s(127 downto 64));
          if intake_index_r + 1 = words(intake_request_r.length) then
            buffered_words_nr <= intake_index_r + 1;
            intake_state_nr <= request_ready;
          else
            intake_index_nr <= intake_index_r + 1;
          end if;
        end if;

      when request_ready =>
        if request_ready_i = '1' then
          if payload_start_i = '1' then
            payload_busy_nr <= '1';
          end if;
          intake_state_nr <= wait_word_0;
        end if;
    end case;
  end process actions;
end architecture rtl;
