library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.Onfi_Pkg.all;

entity onfi_fsm_control is
  generic (
    PAGE_DATA_BYTES_G    : positive := 2048;
    PAGES_PER_BLOCK_G    : positive := 64;
    BLOCKS_PER_LUN_G     : positive := 1024;
    COL_CYCLES_G         : positive range 1 to 2 := 2;
    ROW_CYCLES_G         : positive range 1 to 4 := 3;
    MAX_DATA_BYTES_G     : positive range 768 to 1023 := 1023;
    RDATA_WAIT_CYCLES_G  : positive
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

    -- Исходящие команды и входящие результаты PHY.
    hdr_in_data_o       : out std_logic_vector(63 downto 0);
    hdr_in_full_i       : in  std_logic;
    hdr_in_wr_en_o      : out std_logic;
    payload_in_data_o   : out std_logic_vector(63 downto 0);
    payload_in_full_i   : in  std_logic;
    payload_in_wr_en_o  : out std_logic;
    hdr_out_data_i      : in  std_logic_vector(63 downto 0);
    hdr_out_empty_i     : in  std_logic;
    hdr_out_rd_en_o     : out std_logic;
    rdata_data_i        : in  std_logic_vector(63 downto 0);
    rdata_empty_i       : in  std_logic;
    rdata_rd_en_o       : out std_logic;

    -- Очереди ответов для Avalon-ST Master.
    resp_hdr_data_o     : out std_logic_vector(63 downto 0);
    resp_hdr_full_i     : in  std_logic;
    resp_hdr_wr_en_o    : out std_logic;
    resp_rdata_data_o   : out std_logic_vector(63 downto 0);
    resp_rdata_full_i   : in  std_logic;
    resp_rdata_wr_en_o  : out std_logic;
    resp_err_data_o     : out std_logic_vector(63 downto 0);
    resp_err_full_i     : in  std_logic;
    resp_err_wr_en_o    : out std_logic
  );
end entity onfi_fsm_control;

architecture rtl of onfi_fsm_control is
  subtype id_t is std_logic_vector(15 downto 0);
  subtype word_t is std_logic_vector(63 downto 0);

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

  -- Коды результата в заголовке ответа Master.
  constant SUCCESS_C       : byte_t := x"00";
  constant PHY_TIMEOUT_C   : byte_t := x"82";
  constant NAND_FAIL_C     : byte_t := x"83";
  constant PHY_CONTRACT_C  : byte_t := x"84";
  constant NAND_NOT_RDY_C  : byte_t := x"85";
  constant NEED_RESET_C    : byte_t := x"86";
  constant NEED_RESTART_C  : byte_t := x"87";
  constant NO_OPEN_PAGE_C  : byte_t := x"88";

  function words(bytes : natural) return natural is
  begin
    return (bytes + 7) / 8;
  end function words;

  function phy_header(
    id : id_t;
    cmd1 : byte_t;
    cmd2 : byte_t;
    cmd2_en : std_logic;
    col_count : natural;
    row_count : natural;
    data_len : natural
  ) return word_t is
    variable header_v : word_t := (others => '0');
  begin
    header_v(15 downto 0) := id;
    header_v(23 downto 16) := cmd1;
    header_v(31 downto 24) := cmd2;
    header_v(32) := cmd2_en;
    header_v(36 downto 33) := std_logic_vector(to_unsigned(col_count, 4));
    header_v(40 downto 37) := std_logic_vector(to_unsigned(row_count, 4));
    header_v(56 downto 41) := std_logic_vector(to_unsigned(data_len, 16));
    return header_v;
  end function phy_header;

  -- Полезные байты занимают младшие позиции слова. Остальные байты обнуляем.
  function valid_bytes(data : word_t; byte_count : natural) return word_t is
    variable result_v : word_t := (others => '0');
  begin
    for lane in 0 to 7 loop
      if lane < byte_count then
        result_v(8 * lane + 7 downto 8 * lane) := data(8 * lane + 7 downto 8 * lane);
      end if;
    end loop;
    return result_v;
  end function valid_bytes;

  -- Геометрия NAND и размеры буферов в 64-битных словах.
  constant PAGE_SHIFT_C     : natural := clog2(PAGE_DATA_BYTES_G);
  constant LUN_PAGES_C      : unsigned(63 downto 0) :=
    to_unsigned(PAGES_PER_BLOCK_G, 32) * to_unsigned(BLOCKS_PER_LUN_G, 32);
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant PAYLOAD_WORDS_C  : positive := words(MAX_DATA_BYTES_G + COL_CYCLES_G + ROW_CYCLES_G);
  constant PHY_WORDS_C      : positive := words(65535);

  type request_t is record
    opcode      : byte_t;
    command     : onfi_command_t;
    id          : id_t;
    length      : natural range 0 to MAX_DATA_BYTES_G;
    first_mask  : byte_t;
    last_mask   : byte_t;
  end record request_t;

  constant EMPTY_REQUEST_C : request_t := (
    opcode => x"00", command => ONFI_EMPTY, id => x"0000", length => 0, first_mask => x"FF", last_mask => x"FF"
  );

  type intake_state_t is (wait_word_0, wait_word_1, read_write_data, request_ready);
  type exchange_state_t is (
    wait_request, send_payload, send_header, wait_completion, read_result_data, finish_command, result_ready
  );
  type publish_state_t is (wait_result, write_data, write_word_0, write_word_1);
  type recovery_t is (normal, reset_required, restart_required);
  type write_buffer_t is array (0 to DATA_WORDS_C - 1) of word_t;
  type result_buffers_t is array (0 to 2 * DATA_WORDS_C - 1) of word_t;

  -- Приём следующего запроса и хранение его нагрузки до передачи в PHY.
  signal intake_state_r : intake_state_t;
  signal intake_request_r : request_t;
  signal intake_opcodes_r : nand_opcodes_t;
  signal intake_cmd2_en_r : std_logic;
  signal intake_header_r : word_t;
  signal address_bytes_r : natural range 0 to 6;
  signal payload_words_r : natural range 0 to PAYLOAD_WORDS_C;
  signal intake_index_r : natural range 0 to DATA_WORDS_C - 1;
  signal buffered_words_r : natural range 0 to DATA_WORDS_C;
  signal carry_word_r : word_t;
  signal payload_busy_r : std_logic;
  signal write_buffer_r : write_buffer_t;
  signal write_buffer_data_r : word_t;

  -- Текущая операция PHY и банк, в который поступают данные чтения.
  signal exchange_state_r : exchange_state_t;
  signal active_request_r : request_t;
  signal active_header_r : word_t;
  signal payload_index_r : natural range 0 to PAYLOAD_WORDS_C - 1;
  signal expected_bytes_r : natural range 0 to MAX_DATA_BYTES_G;
  signal remaining_words_r : natural range 0 to PHY_WORDS_C;
  signal read_index_r : natural range 0 to DATA_WORDS_C - 1;
  signal wait_cycles_r : natural range 0 to RDATA_WAIT_CYCLES_G - 1;
  signal error_code_r : byte_t;
  signal nand_status_r : byte_t;
  signal status_phase_r : std_logic;
  signal page_open_r : std_logic;
  signal recovery_r : recovery_t;
  signal exchange_bank_r : natural range 0 to 1;
  signal result_buffers_r : result_buffers_t;
  signal result_buffer_data_r : word_t;

  -- Публикация предыдущего ответа из отдельного банка.
  signal publish_state_r : publish_state_t;
  signal publish_bank_r : natural range 0 to 1;
  signal publish_words_r : natural range 0 to DATA_WORDS_C;
  signal publish_index_r : natural range 0 to DATA_WORDS_C - 1;
  signal publish_error_r : std_logic;
  signal response_word_0_r : word_t;
  signal response_word_1_r : word_t;
  signal response_header_s : word_t;
  signal write_header_s : std_logic;

  signal request_valid_s : std_logic;
  signal request_ready_s : std_logic;
  signal result_valid_s : std_logic;
  signal result_ready_s : std_logic;
  signal dispatch_error_s : byte_t;
begin
  assert to_unsigned(PAGE_DATA_BYTES_G, 64) = shift_left(to_unsigned(1, 64), PAGE_SHIFT_C) and
         to_unsigned(PAGES_PER_BLOCK_G, 64) = shift_left(to_unsigned(1, 64), clog2(PAGES_PER_BLOCK_G))
    report "Page size and pages per block must be powers of two" severity failure;
  assert PAGE_SHIFT_C <= 8 * COL_CYCLES_G
    report "Column does not fit the configured address cycles" severity failure;
  assert LUN_PAGES_C <= shift_left(to_unsigned(1, 64), 8 * ROW_CYCLES_G) and
         LUN_PAGES_C <= shift_left(to_unsigned(1, 64), 32 - PAGE_SHIFT_C)
    report "LUN geometry exceeds the row or linear address range" severity failure;

  -- Этап передаёт работу на фронте, когда valid и ready одновременно равны единице.
  request_valid_s <= '1' when intake_state_r = request_ready else '0';
  request_ready_s <= '1' when exchange_state_r = wait_request else '0';
  result_valid_s <= '1' when exchange_state_r = result_ready else '0';
  result_ready_s <= '1' when publish_state_r = wait_result else '0';

  -- Разрешения FIFO учитывают сброс, наличие входного слова и место для записи.
  req_hdr_rd_en_o <= '1' when rst_ni = '1' and req_hdr_empty_i = '0' and
                              ((intake_state_r = wait_word_0 and payload_busy_r = '0') or
                               intake_state_r = wait_word_1) else '0';
  req_wdata_rd_en_o <= '1' when rst_ni = '1' and intake_state_r = read_write_data and
                                req_wdata_empty_i = '0' else '0';
  hdr_in_wr_en_o <= '1' when rst_ni = '1' and exchange_state_r = send_header and hdr_in_full_i = '0' else '0';
  hdr_in_data_o <= active_header_r;
  payload_in_wr_en_o <= '1' when rst_ni = '1' and exchange_state_r = send_payload and
                                 payload_in_full_i = '0' else '0';
  payload_in_data_o <= carry_word_r when payload_index_r = buffered_words_r else write_buffer_data_r;
  hdr_out_rd_en_o <= '1' when rst_ni = '1' and exchange_state_r = wait_completion and
                              hdr_out_empty_i = '0' else '0';
  rdata_rd_en_o <= '1' when rst_ni = '1' and exchange_state_r = read_result_data and rdata_empty_i = '0' else '0';

  write_header_s <= '1' when rst_ni = '1' and (publish_state_r = write_word_0 or
                                             publish_state_r = write_word_1) else '0';
  response_header_s <= response_word_1_r when publish_state_r = write_word_1 else response_word_0_r;
  resp_hdr_data_o <= response_header_s;
  resp_err_data_o <= response_header_s;
  resp_hdr_wr_en_o <= write_header_s and not publish_error_r and not resp_hdr_full_i;
  resp_err_wr_en_o <= write_header_s and publish_error_r and not resp_err_full_i;
  resp_rdata_wr_en_o <= '1' when rst_ni = '1' and publish_state_r = write_data and
                                 resp_rdata_full_i = '0' else '0';
  resp_rdata_data_o <= result_buffer_data_r;

  -- Запросы, заблокированные восстановлением или отсутствием открытой страницы,
  -- сразу получают ответ об ошибке.
  dispatch_error_s <= NEED_RESTART_C when recovery_r = restart_required else
                      NEED_RESET_C when recovery_r = reset_required and intake_request_r.command /= ONFI_RESET else
                      NO_OPEN_PAGE_C when intake_request_r.command = ONFI_CHANGE_READ_COLUMN and page_open_r = '0' else
                      SUCCESS_C;

  -- 1. Приём запроса. Первое слово задаёт операцию, ID и длину,
  -- второе содержит адрес и маски. Затем считываем данные записи, если они есть.
  intake_proc : process (clk_i, rst_ni) is
    variable col_count_v : natural range 0 to 2;
    variable row_count_v : natural range 0 to 4;
    variable write_length_v : natural range 0 to MAX_DATA_BYTES_G;
    variable opcodes_v : nand_opcodes_t;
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
    elsif rising_edge(clk_i) then
      -- Новый запрос может занять буфер после записи последнего слова в PAYLOAD_IN.
      if payload_in_wr_en_o = '1' and payload_index_r + 1 = payload_words_r then
        payload_busy_r <= '0';
      end if;
      case intake_state_r is
        when wait_word_0 =>
          if req_hdr_rd_en_o = '1' then
            intake_request_r.opcode <= req_hdr_data_i(7 downto 0);
            intake_request_r.id <= req_hdr_data_i(23 downto 8);
            intake_request_r.length <= to_integer(unsigned(req_hdr_data_i(33 downto 24)));
            opcodes_v := nand_opcodes(req_hdr_data_i(7 downto 0));
            intake_opcodes_r <= opcodes_v;
            if is_first_cycle_op(opcodes_v.cmd1) then
              intake_cmd2_en_r <= '1';
              intake_request_r.command <= op_pair_to_command(opcodes_v.cmd1, opcodes_v.cmd2);
            else
              intake_cmd2_en_r <= '0';
              intake_request_r.command <= op_to_command(opcodes_v.cmd1);
            end if;
            intake_state_r <= wait_word_1;
          end if;

        when wait_word_1 =>
          if req_hdr_rd_en_o = '1' then
            intake_request_r.first_mask <= req_hdr_data_i(23 downto 16);
            intake_request_r.last_mask <= req_hdr_data_i(31 downto 24);
            col_count_v := 0;
            row_count_v := 0;
            write_length_v := 0;
            case intake_request_r.command is
              when ONFI_READ | ONFI_PAGE_PROGRAM =>
                col_count_v := COL_CYCLES_G;
                row_count_v := ROW_CYCLES_G;
                if intake_request_r.command = ONFI_PAGE_PROGRAM then
                  write_length_v := intake_request_r.length;
                end if;
              when ONFI_BLOCK_ERASE =>
                row_count_v := ROW_CYCLES_G;
              when ONFI_CHANGE_READ_COLUMN =>
                col_count_v := COL_CYCLES_G;
              when ONFI_READ_ID | ONFI_GET_FEATURES =>
                col_count_v := 1;
              when ONFI_SET_FEATURES =>
                col_count_v := 1;
                write_length_v := intake_request_r.length;
              when others =>
                -- Для Read Parameter Page и Reset адрес в PAYLOAD_IN отсутствует.
                null;
            end case;
            intake_header_r <= phy_header(
              intake_request_r.id, intake_opcodes_r.cmd1, intake_opcodes_r.cmd2, intake_cmd2_en_r,
              col_count_v, row_count_v, intake_request_r.length
            );
            address_bytes_r <= col_count_v + row_count_v;
            payload_words_r <= words(col_count_v + row_count_v + write_length_v);
            intake_index_r <= 0;
            buffered_words_r <= 0;
            if write_length_v = 0 then
              intake_state_r <= request_ready;
            else
              intake_state_r <= read_write_data;
            end if;
          end if;

        when read_write_data =>
          if req_wdata_rd_en_o = '1' then
            if intake_index_r + 1 = words(intake_request_r.length) then
              buffered_words_r <= intake_index_r + 1;
              intake_state_r <= request_ready;
            else
              intake_index_r <= intake_index_r + 1;
            end if;
          end if;

        when request_ready =>
          if request_ready_s = '1' then
            if dispatch_error_s = SUCCESS_C and payload_words_r /= 0 then
              payload_busy_r <= '1';
            end if;
            intake_state_r <= wait_word_0;
          end if;
      end case;
    end if;
  end process intake_proc;

  -- Упаковка для PHY. В carry_word_r сначала лежит адрес, затем остаток предыдущего слова.
  -- Сдвигаем новые байты, оставляя место для carry_word_r. Верхние байты переносим в следующее слово.
  payload_buffer_proc : process (clk_i) is
    variable address_v : unsigned(31 downto 0);
    variable row_v : unsigned(31 downto 0);
    variable column_v : unsigned(31 downto 0);
    variable phy_payload_v : word_t;
    variable packed_v : unsigned(127 downto 0);
    variable wdata_v : word_t;
    variable last_lane_v : natural range 0 to 7;
    variable remaining_v : natural;
    variable read_address_v : natural range 0 to DATA_WORDS_C - 1;
  begin
    if rising_edge(clk_i) then
      if intake_state_r = wait_word_1 and req_hdr_rd_en_o = '1' then
        address_v := unsigned(req_hdr_data_i(63 downto 32));
        row_v := shift_right(address_v, PAGE_SHIFT_C);
        column_v := address_v - shift_left(row_v, PAGE_SHIFT_C);
        phy_payload_v := (others => '0');
        case intake_request_r.command is
          when ONFI_READ | ONFI_PAGE_PROGRAM =>
            phy_payload_v(COL_CYCLES_G * 8 - 1 downto 0) :=
              std_logic_vector(column_v(COL_CYCLES_G * 8 - 1 downto 0));
            phy_payload_v((COL_CYCLES_G + ROW_CYCLES_G) * 8 - 1 downto COL_CYCLES_G * 8) :=
              std_logic_vector(row_v(ROW_CYCLES_G * 8 - 1 downto 0));
          when ONFI_BLOCK_ERASE =>
            phy_payload_v(ROW_CYCLES_G * 8 - 1 downto 0) := std_logic_vector(row_v(ROW_CYCLES_G * 8 - 1 downto 0));
          when ONFI_CHANGE_READ_COLUMN =>
            phy_payload_v(COL_CYCLES_G * 8 - 1 downto 0) := std_logic_vector(address_v(COL_CYCLES_G * 8 - 1 downto 0));
          when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
            phy_payload_v(7 downto 0) := std_logic_vector(address_v(7 downto 0));
          when others =>
            null;
        end case;
        carry_word_r <= phy_payload_v;
      end if;
      if req_wdata_rd_en_o = '1' then
        remaining_v := intake_request_r.length - 8 * intake_index_r;
        wdata_v := valid_bytes(req_wdata_data_i, remaining_v);
        if intake_request_r.command = ONFI_PAGE_PROGRAM then
          if intake_index_r = 0 then
            wdata_v(7 downto 0) := wdata_v(7 downto 0) or not intake_request_r.first_mask;
          end if;
          if remaining_v <= 8 then
            last_lane_v := remaining_v - 1;
            wdata_v(8 * last_lane_v + 7 downto 8 * last_lane_v) :=
              wdata_v(8 * last_lane_v + 7 downto 8 * last_lane_v) or not intake_request_r.last_mask;
          end if;
        end if;
        packed_v := shift_left(resize(unsigned(wdata_v), 128), 8 * address_bytes_r);
        write_buffer_r(intake_index_r) <= std_logic_vector(packed_v(63 downto 0)) or carry_word_r;
        carry_word_r <= std_logic_vector(packed_v(127 downto 64));
      end if;

      -- Синхронная RAM выдаст следующее слово после приёма текущего.
      -- При заполнении PAYLOAD_IN адрес чтения остаётся прежним.
      read_address_v := 0;
      if exchange_state_r = send_payload and payload_index_r < buffered_words_r then
        read_address_v := payload_index_r;
        if payload_in_wr_en_o = '1' and payload_index_r + 1 < buffered_words_r then
          read_address_v := payload_index_r + 1;
        end if;
      end if;
      write_buffer_data_r <= write_buffer_r(read_address_v);
    end if;
  end process payload_buffer_proc;

  -- 2. Обмен с PHY. Сначала передаём нагрузку, затем дескриптор,
  -- по которому PHY начинает операцию.
  exchange_proc : process (clk_i, rst_ni) is
    variable byte_count_v : natural range 0 to 65535;
  begin
    if rst_ni = '0' then
      exchange_state_r <= wait_request;
      active_request_r <= EMPTY_REQUEST_C;
      active_header_r <= (others => '0');
      payload_index_r <= 0;
      expected_bytes_r <= 0;
      remaining_words_r <= 0;
      read_index_r <= 0;
      wait_cycles_r <= 0;
      error_code_r <= SUCCESS_C;
      nand_status_r <= (others => '0');
      status_phase_r <= '0';
      page_open_r <= '0';
      recovery_r <= normal;
      exchange_bank_r <= 0;
    elsif rising_edge(clk_i) then
      case exchange_state_r is
        when wait_request =>
          if request_valid_s = '1' then
            active_request_r <= intake_request_r;
            active_header_r <= intake_header_r;
            payload_index_r <= 0;
            status_phase_r <= '0';
            nand_status_r <= (others => '0');
            error_code_r <= dispatch_error_s;
            if intake_request_r.command = ONFI_GET_FEATURES then
              expected_bytes_r <= 4;
            elsif is_read_command(intake_request_r.command) then
              expected_bytes_r <= intake_request_r.length;
            else
              expected_bytes_r <= 0;
            end if;
            if dispatch_error_s /= SUCCESS_C then
              exchange_state_r <= result_ready;
            else
              if intake_request_r.command /= ONFI_READ and intake_request_r.command /= ONFI_CHANGE_READ_COLUMN then
                page_open_r <= '0';
              end if;
              if payload_words_r = 0 then
                exchange_state_r <= send_header;
              else
                exchange_state_r <= send_payload;
              end if;
            end if;
          end if;

        when send_payload =>
          if payload_in_wr_en_o = '1' then
            if payload_index_r + 1 = payload_words_r then
              exchange_state_r <= send_header;
            else
              payload_index_r <= payload_index_r + 1;
            end if;
          end if;

        when send_header =>
          if hdr_in_wr_en_o = '1' then
            exchange_state_r <= wait_completion;
          end if;

        when wait_completion =>
          if hdr_out_rd_en_o = '1' then
            byte_count_v := to_integer(unsigned(hdr_out_data_i(32 downto 17)));
            remaining_words_r <= words(byte_count_v);
            read_index_r <= 0;
            wait_cycles_r <= 0;
            -- Неверные ID или RSV имеют приоритет над таймаутом NAND.
            if hdr_out_data_i(15 downto 0) /= active_request_r.id or
               hdr_out_data_i(63 downto 33) /= (63 downto 33 => '0') then
              error_code_r <= PHY_CONTRACT_C;
            elsif hdr_out_data_i(16) = '1' then
              error_code_r <= PHY_TIMEOUT_C;
            elsif byte_count_v /= expected_bytes_r then
              error_code_r <= PHY_CONTRACT_C;
            end if;
            if byte_count_v = 0 then
              exchange_state_r <= finish_command;
            else
              exchange_state_r <= read_result_data;
            end if;
          end if;

        when read_result_data =>
          -- Вычитываем объявленные слова и при ошибке заголовка.
          -- Приём слова на предельном такте имеет приоритет над истечением ожидания.
          if rdata_rd_en_o = '1' then
            remaining_words_r <= remaining_words_r - 1;
            wait_cycles_r <= 0;
            if error_code_r = SUCCESS_C then
              if status_phase_r = '1' then
                nand_status_r <= rdata_data_i(7 downto 0);
              elsif remaining_words_r > 1 then
                read_index_r <= read_index_r + 1;
              end if;
            end if;
            if remaining_words_r = 1 then
              exchange_state_r <= finish_command;
            end if;
          elsif wait_cycles_r = RDATA_WAIT_CYCLES_G - 1 then
            error_code_r <= PHY_CONTRACT_C;
            page_open_r <= '0';
            recovery_r <= restart_required;
            exchange_state_r <= result_ready;
          else
            wait_cycles_r <= wait_cycles_r + 1;
          end if;

        when finish_command =>
          if error_code_r /= SUCCESS_C then
            page_open_r <= '0';
            if error_code_r = PHY_CONTRACT_C then
              recovery_r <= restart_required;
            else
              recovery_r <= reset_required;
            end if;
            exchange_state_r <= result_ready;
          elsif status_phase_r = '1' then
            if nand_status_r(6) = '0' then
              error_code_r <= NAND_NOT_RDY_C;
              recovery_r <= reset_required;
            elsif nand_status_r(0) = '1' then
              error_code_r <= NAND_FAIL_C;
            end if;
            exchange_state_r <= result_ready;
          elsif active_request_r.command = ONFI_PAGE_PROGRAM or active_request_r.command = ONFI_BLOCK_ERASE then
            -- Внутренний Read Status сохраняет ID исходного запроса и возвращает один байт.
            active_header_r <= phy_header(active_request_r.id, x"70", x"00", '0', 0, 0, 1);
            expected_bytes_r <= 1;
            status_phase_r <= '1';
            exchange_state_r <= send_header;
          else
            if active_request_r.command = ONFI_READ or active_request_r.command = ONFI_CHANGE_READ_COLUMN then
              page_open_r <= '1';
            elsif active_request_r.command = ONFI_RESET then
              recovery_r <= normal;
            end if;
            exchange_state_r <= result_ready;
          end if;

        when result_ready =>
          if result_ready_s = '1' then
            exchange_bank_r <= 1 - exchange_bank_r;
            exchange_state_r <= wait_request;
          end if;
      end case;
    end if;
  end process exchange_proc;

  -- Два банка данных чтения. После передачи результата публикация читает его банк,
  -- а автомат обмена заполняет другой. Сброс снимает готовность результата,
  -- поэтому старое содержимое RAM недоступно для публикации.
  result_buffer_proc : process (clk_i) is
    variable read_bank_v : natural range 0 to 1;
    variable read_address_v : natural range 0 to DATA_WORDS_C - 1;
  begin
    if rising_edge(clk_i) then
      if rdata_rd_en_o = '1' and error_code_r = SUCCESS_C and status_phase_r = '0' then
        result_buffers_r(exchange_bank_r * DATA_WORDS_C + read_index_r) <=
          valid_bytes(rdata_data_i, expected_bytes_r - 8 * read_index_r);
      end if;

      read_bank_v := publish_bank_r;
      read_address_v := 0;
      -- Заранее читаем первое слово из банка, который может принять публикация.
      if publish_state_r = wait_result then
        read_bank_v := exchange_bank_r;
      elsif publish_state_r = write_data then
        read_address_v := publish_index_r;
        if resp_rdata_wr_en_o = '1' and publish_index_r + 1 < publish_words_r then
          read_address_v := publish_index_r + 1;
        end if;
      end if;
      result_buffer_data_r <= result_buffers_r(read_bank_v * DATA_WORDS_C + read_address_v);
    end if;
  end process result_buffer_proc;

  -- 3. Публикация ответа. При успехе с данными сначала заполняем RESP_RDATA.
  -- Пару слов заголовка пишем последней в RESP_HDR при успехе или в RESP_ERR при ошибке.
  publish_proc : process (clk_i, rst_ni) is
    variable response_length_v : natural range 0 to MAX_DATA_BYTES_G;
    variable word_0_v : word_t;
    variable word_1_v : word_t;
  begin
    if rst_ni = '0' then
      publish_state_r <= wait_result;
      publish_bank_r <= 0;
      publish_words_r <= 0;
      publish_index_r <= 0;
      publish_error_r <= '0';
      response_word_0_r <= (others => '0');
      response_word_1_r <= (others => '0');
    elsif rising_edge(clk_i) then
      case publish_state_r is
        when wait_result =>
          if result_valid_s = '1' then
            word_0_v := (others => '0');
            word_1_v := x"00000000FFFF0000";
            response_length_v := 0;
            publish_error_r <= '0';
            if error_code_r /= SUCCESS_C then
              publish_error_r <= '1';
              word_1_v(7 downto 0) := x"03";
            elsif status_phase_r = '0' then
              response_length_v := expected_bytes_r;
              if active_request_r.command = ONFI_READ then
                word_1_v(23 downto 16) := active_request_r.first_mask;
                word_1_v(31 downto 24) := active_request_r.last_mask;
              end if;
            end if;
            word_0_v(7 downto 0) := active_request_r.opcode;
            word_0_v(23 downto 8) := active_request_r.id;
            word_0_v(33 downto 24) := std_logic_vector(to_unsigned(response_length_v, 10));
            word_0_v(41 downto 34) := error_code_r;
            word_1_v(15 downto 8) := nand_status_r;
            response_word_0_r <= word_0_v;
            response_word_1_r <= word_1_v;
            publish_bank_r <= exchange_bank_r;
            publish_words_r <= words(response_length_v);
            publish_index_r <= 0;
            if response_length_v = 0 then
              publish_state_r <= write_word_0;
            else
              publish_state_r <= write_data;
            end if;
          end if;

        when write_data =>
          if resp_rdata_wr_en_o = '1' then
            if publish_index_r + 1 = publish_words_r then
              publish_state_r <= write_word_0;
            else
              publish_index_r <= publish_index_r + 1;
            end if;
          end if;

        when write_word_0 =>
          if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
            publish_state_r <= write_word_1;
          end if;

        when write_word_1 =>
          if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
            publish_state_r <= wait_result;
          end if;
      end case;
    end if;
  end process publish_proc;
end architecture rtl;
