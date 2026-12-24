library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

-- Intake читает запрос из FIFO, проверяет его и готовит данные для exchange.
-- Геометрия NAND поступает от инициализации; порты _i являются входами, _o — выходами.
entity onfi_intake is
  generic (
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
    -- Дескриптор передаётся на фронте, когда valid и ready одновременно равны '1'.
    request_valid_o     : out std_logic;
    request_ready_i     : in  std_logic;
    startup_done_i       : in  std_logic;
    geometry_page_i      : in std_logic_vector(31 downto 0);
    geometry_pages_i     : in std_logic_vector(31 downto 0);
    geometry_blocks_i    : in std_logic_vector(31 downto 0);
    geometry_col_i       : in std_logic_vector(3 downto 0);
    geometry_row_i       : in std_logic_vector(3 downto 0);
    request_o           : out request_t;
    header_o            : out word_t;
    payload_words_o     : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G + 6)) - 1 downto 0);
    buffered_words_o    : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G)) - 1 downto 0);
    carry_o             : out word_t;
    -- Exchange сообщает о начале и завершении использования буфера нагрузки.
    payload_start_i     : in  std_logic;
    payload_done_i      : in  std_logic;
    payload_wr_en_o     : out std_logic;
    payload_wr_addr_o   : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    payload_wr_data_o   : out word_t
  );
end entity onfi_intake;

architecture rtl of onfi_intake is
  -- record объединяет два возможных командных байта одной операции NAND.
  type nand_opcodes_t is record
    cmd1 : byte_t;
    cmd2 : byte_t;
  end record nand_opcodes_t;

  -- Slave передаёт коды операций проекта. Здесь переводим их в командные байты NAND.
  function nand_opcodes(project_opcode : byte_t) return nand_opcodes_t is
  begin
    case project_opcode is
      when x"00" => return (cmd1 => x"00", cmd2 => x"30");
      when x"80" => return (cmd1 => x"80", cmd2 => x"10");
      when x"90" => return (cmd1 => x"90", cmd2 => x"00");
      when x"EC" => return (cmd1 => x"EC", cmd2 => x"00");
      when x"60" => return (cmd1 => x"60", cmd2 => x"D0");
      when x"FF" => return (cmd1 => x"FF", cmd2 => x"00");
      when x"70" => return (cmd1 => x"70", cmd2 => x"00");
      when x"05" => return (cmd1 => x"05", cmd2 => x"E0");
      when x"85" => return (cmd1 => x"85", cmd2 => x"00");
      when x"EF" => return (cmd1 => x"EF", cmd2 => x"00");
      when x"EE" => return (cmd1 => x"EE", cmd2 => x"00");
      when others => return (cmd1 => x"01", cmd2 => x"00"); -- op_to_command возвращает ONFI_ERROR.
    end case;
  end function nand_opcodes;

  -- Константы описывают размеры буферов и положение поля длины.
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant PAYLOAD_WORDS_C  : positive := words(MAX_DATA_BYTES_G + 6);
  constant REQ_WORDS_C      : positive := words(request_length_t'high);
  constant LENGTH_LSB_C     : natural := 24;
  constant LENGTH_MSB_C     : natural := LENGTH_LSB_C + request_length_vector_t'length - 1;
  -- Два слова заголовка, затем при необходимости чтение или отбрасывание нагрузки.
  type intake_state_t is (wait_word_0, capture_word_0, wait_word_1, capture_word_1,
                          read_write_data, capture_write_data, discard_write_data, request_ready);

  -- Проверки зависят от команды: возвращаем код первой обнаруженной ошибки.
  -- row — номер страницы, column — смещение байта внутри страницы.
  function check_parameters(
    command : onfi_command_t;
    address : unsigned(47 downto 0);
    row : unsigned(47 downto 0);
    column : unsigned(47 downto 0);
    length : request_length_vector_t;
    page_bytes : unsigned(48 downto 0);
    lun_pages : unsigned(63 downto 0);
    block_row_mask : unsigned(47 downto 0)
  ) return byte_t is
  begin
    if length > MAX_DATA_BYTES_G then
      return REQUEST_LEN_C;
    end if;

    case command is
      when ONFI_READ | ONFI_PAGE_PROGRAM =>
        if row >= lun_pages then
          return REQUEST_ADDR_C;
        elsif length = 0 or conv_unsigned(column, 49) + unsigned(length) > page_bytes then
          return REQUEST_LEN_C;
        end if;
      when ONFI_CHANGE_READ_COLUMN | ONFI_CHANGE_WRITE_COLUMN =>
        if address >= page_bytes then
          return REQUEST_ADDR_C;
        elsif length = 0 or conv_unsigned(address, 49) + unsigned(length) > page_bytes then
          return REQUEST_LEN_C;
        elsif command = ONFI_CHANGE_WRITE_COLUMN then
          -- Page Program всегда подтверждается 10h в той же транзакции.
          return NO_OPEN_PROGRAM_C;
        end if;
      when ONFI_BLOCK_ERASE =>
        if row >= lun_pages or column /= 0 or
           unsigned(std_logic_vector(row) and std_logic_vector(block_row_mask)) /= 0 then
          return REQUEST_ADDR_C;
        elsif length /= 0 then
          return REQUEST_LEN_C;
        end if;
      when ONFI_READ_ID =>
        if address /= 16#00# and address /= 16#20# then
          return REQUEST_ADDR_C;
        elsif (address = 16#00# and length /= 2) or (address = 16#20# and length /= 4) then
          return REQUEST_LEN_C;
        end if;
      when ONFI_READ_PARAMETER_PAGE =>
        if address /= 0 then
          return REQUEST_ADDR_C;
        elsif length /= 256 and length /= 768 then
          return REQUEST_LEN_C;
        end if;
      when ONFI_RESET =>
        if address /= 0 then
          return REQUEST_ADDR_C;
        elsif length /= 0 then
          return REQUEST_LEN_C;
        end if;
      when ONFI_READ_STATUS =>
        if address /= 0 then
          return REQUEST_ADDR_C;
        elsif length /= 1 then
          return REQUEST_LEN_C;
        end if;
      when ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
        if address /= 1 then
          return REQUEST_ADDR_C;
        elsif length /= 4 then
          return REQUEST_LEN_C;
        end if;
      when others =>
        return REQUEST_OPCODE_C;
    end case;
    return SUCCESS_C;
  end function check_parameters;

  function page_shift(page : std_logic_vector(31 downto 0)) return std_logic_vector is
    variable shift_v : std_logic_vector(4 downto 0) := (others => '0');
  begin
    for i in 0 to 16 loop
      if page(i) = '1' then
        shift_v := conv_std_logic_vector(i, shift_v'length);
      end if;
    end loop;
    return shift_v;
  end function;

  -- _s — вычисляемый сигнал; _r — регистр; _nr — следующее значение регистра.
  signal page_shift_s : std_logic_vector(4 downto 0);
  signal lun_pages_s : std_logic_vector(63 downto 0);
  signal block_mask_s : std_logic_vector(47 downto 0);
  signal opcodes_s : nand_opcodes_t;
  signal col_count_s : std_logic_vector(1 downto 0);
  signal row_count_s : std_logic_vector(2 downto 0);
  signal address_bytes_s : std_logic_vector(2 downto 0);
  signal next_intake_index_s : std_logic_vector(counter_width(DATA_WORDS_C - 1) downto 0);
  signal remaining_s : request_length_vector_t;
  signal address_s : std_logic_vector(47 downto 0);
  signal row_s : std_logic_vector(47 downto 0);
  signal column_s : std_logic_vector(47 downto 0);
  signal wdata_s : word_t;
  signal first_mask_r : byte_t;
  signal last_mask_r : byte_t;
  signal packed_s : std_logic_vector(127 downto 0);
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
  signal address_bytes_r : std_logic_vector(counter_width(6) - 1 downto 0);
  signal address_bytes_nr : std_logic_vector(counter_width(6) - 1 downto 0);
  signal payload_words_r : std_logic_vector(counter_width(PAYLOAD_WORDS_C) - 1 downto 0);
  signal payload_words_nr : std_logic_vector(counter_width(PAYLOAD_WORDS_C) - 1 downto 0);
  signal intake_index_r : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal intake_index_nr : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal discard_words_r : std_logic_vector(counter_width(REQ_WORDS_C) - 1 downto 0);
  signal discard_words_nr : std_logic_vector(counter_width(REQ_WORDS_C) - 1 downto 0);
  signal buffered_words_r : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal buffered_words_nr : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal carry_word_r : word_t;
  signal carry_word_nr : word_t;
  signal payload_busy_r : std_logic;
  signal payload_busy_nr : std_logic;
begin
  -- Пока запрос готов, удерживаем valid и его поля до принятия этапом exchange.
  request_valid_o <= '1' when intake_state_r = request_ready else '0';
  request_o <= intake_request_r;
  header_o <= intake_header_r;
  payload_words_o <= payload_words_r;
  buffered_words_o <= buffered_words_r;
  carry_o <= carry_word_r;

  -- Разрешения FIFO учитывают сброс, наличие входного слова и место для записи.
  req_hdr_rd_en_o <= '1' when rst_ni = '1' and req_hdr_empty_i = '0' and
                              ((intake_state_r = wait_word_0 and startup_done_i = '1' and payload_busy_r = '0') or
                               intake_state_r = wait_word_1) else '0';
  req_wdata_rd_en_o <= '1' when rst_ni = '1' and req_wdata_empty_i = '0' and
                               (intake_state_r = read_write_data or intake_state_r = discard_write_data) else '0';
  payload_wr_en_o <= '1' when rst_ni = '1' and intake_state_r = capture_write_data else '0';

  -- Выбор командных байтов и числа адресных циклов зависит от операции.
  -- with ... select задаёт одно значение для каждого перечисленного варианта.
  opcodes_s <= nand_opcodes(req_hdr_data_i(7 downto 0));
  page_shift_s <= page_shift(geometry_page_i);
  lun_pages_s <= geometry_pages_i * geometry_blocks_i;
  block_mask_s <= (x"0000" & geometry_pages_i) - 1;
  with intake_request_r.command select col_count_s <=
    geometry_col_i(1 downto 0) when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_CHANGE_READ_COLUMN,
    "01" when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES,
    "00" when others;
  with intake_request_r.command select row_count_s <=
    geometry_row_i(2 downto 0) when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_BLOCK_ERASE,
    "000" when others;
  -- Делим линейный адрес на номер страницы и смещение в ней сдвигами.
  address_s <= req_hdr_data_i(47 downto 0);
  row_s <= shr(address_s, page_shift_s);
  column_s <= address_s - shl(row_s, page_shift_s);

  address_bytes_s <= col_count_s + row_count_s;
  next_intake_index_s <= ('0' & intake_index_r) + 1;
  remaining_s <= intake_request_r.length - (intake_index_r & "000")
    when intake_state_r = capture_write_data else (others => '0');
  mask_payload : process (all) is
    variable masked_v : word_t;
  begin
    masked_v := valid_bytes(req_wdata_data_i, remaining_s);
    if intake_index_r = 0 then
      masked_v(7 downto 0) := masked_v(7 downto 0) and first_mask_r;
    end if;
    for i in 0 to 7 loop
      if remaining_s = i + 1 then
        masked_v(8 * i + 7 downto 8 * i) := masked_v(8 * i + 7 downto 8 * i) and last_mask_r;
      end if;
    end loop;
    wdata_s <= masked_v;
  end process mask_payload;

  -- Младшая часть заполняет текущее слово, старшая переносится в следующее.
  packed_s <= shl(x"0000000000000000" & wdata_s, address_bytes_r & "000");
  payload_wr_addr_o <= intake_index_r;
  payload_wr_data_o <= std_logic_vector(packed_s(63 downto 0)) or carry_word_r;

  -- Асинхронный активный ноль сбрасывает регистры; иначе они обновляются по фронту.
  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      intake_state_r <= wait_word_0;
      intake_request_r <= EMPTY_REQUEST_C;
      intake_opcodes_r <= (cmd1 => x"00", cmd2 => x"00");
      intake_cmd2_en_r <= '0';
      intake_header_r <= (others => '0');
      address_bytes_r <= (others => '0');
      payload_words_r <= (others => '0');
      intake_index_r <= (others => '0');
      discard_words_r <= (others => '0');
      buffered_words_r <= (others => '0');
      payload_busy_r <= '0';
      carry_word_r <= (others => '0');
      first_mask_r <= (others => '0');
      last_mask_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if intake_state_r = capture_word_1 then
        first_mask_r <= req_hdr_data_i(55 downto 48);
        last_mask_r <= req_hdr_data_i(63 downto 56);
      end if;
      intake_state_r <= intake_state_nr;
      intake_request_r <= intake_request_nr;
      intake_opcodes_r <= intake_opcodes_nr;
      intake_cmd2_en_r <= intake_cmd2_en_nr;
      intake_header_r <= intake_header_nr;
      address_bytes_r <= address_bytes_nr;
      payload_words_r <= payload_words_nr;
      intake_index_r <= intake_index_nr;
      discard_words_r <= discard_words_nr;
      buffered_words_r <= buffered_words_nr;
      carry_word_r <= carry_word_nr;
      payload_busy_r <= payload_busy_nr;
    end if;
  end process registers;

  -- Комбинационная логика рассчитывает следующие значения, не ожидая фронта.
  -- Переменные _v используются для промежуточных вычислений внутри процесса.
  actions : process (all) is
    variable validation_error_v : byte_t;
    variable write_length_v : request_length_vector_t;
    -- LENGTH + COLUMN + ROW может превысить 1023 байта.
    variable payload_bytes_v : std_logic_vector(request_length_vector_t'length downto 0);
  begin
    -- По умолчанию сохраняем все значения; ветки ниже меняют нужные из них.
    intake_state_nr <= intake_state_r;
    intake_request_nr <= intake_request_r;
    intake_opcodes_nr <= intake_opcodes_r;
    intake_cmd2_en_nr <= intake_cmd2_en_r;
    intake_header_nr <= intake_header_r;
    address_bytes_nr <= address_bytes_r;
    payload_words_nr <= payload_words_r;
    intake_index_nr <= intake_index_r;
    discard_words_nr <= discard_words_r;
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
          intake_state_nr <= capture_word_0;
        end if;

      when capture_word_0 =>
        -- Из первого слова извлекаем код операции, ID и длину и проверяем резерв.
        intake_request_nr.opcode <= req_hdr_data_i(7 downto 0);
        intake_request_nr.id <= req_hdr_data_i(23 downto 8);
        intake_request_nr.length <= req_hdr_data_i(LENGTH_MSB_C downto LENGTH_LSB_C);
        if req_hdr_data_i(63 downto LENGTH_MSB_C + 1) /= (63 downto LENGTH_MSB_C + 1 => '0') then
          intake_request_nr.validation_error <= REQUEST_RSV_C;
        else
          intake_request_nr.validation_error <= SUCCESS_C;
        end if;
        intake_opcodes_nr <= opcodes_s;
        -- В таблице команд проекта 00h в CMD2 обозначает отсутствие второго цикла.
        if opcodes_s.cmd2 /= x"00" then
          intake_cmd2_en_nr <= '1';
          intake_request_nr.command <= op_pair_to_command(opcodes_s.cmd1, opcodes_s.cmd2);
        else
          intake_cmd2_en_nr <= '0';
          intake_request_nr.command <= op_to_command(opcodes_s.cmd1);
        end if;
        intake_state_nr <= wait_word_1;

      when wait_word_1 =>
        if req_hdr_rd_en_o = '1' then
          intake_state_nr <= capture_word_1;
        end if;

      when capture_word_1 =>
        -- Второе слово содержит адрес и маску; проверяем поля с учётом команды.
        intake_request_nr.odd_column <= column_s(0);
        if intake_request_r.command = ONFI_CHANGE_READ_COLUMN then
          intake_request_nr.odd_column <= address_s(0);
        end if;
        if intake_request_r.validation_error /= SUCCESS_C then
          validation_error_v := REQUEST_RSV_C;
        else
          validation_error_v := check_parameters(
            intake_request_r.command, unsigned(address_s), unsigned(row_s), unsigned(column_s),
            intake_request_r.length, conv_unsigned(unsigned(geometry_page_i), 49),
            unsigned(lun_pages_s), unsigned(block_mask_s)
          );
        end if;
        write_length_v := (others => '0');
        if intake_request_r.command = ONFI_PAGE_PROGRAM or intake_request_r.command = ONFI_SET_FEATURES or
           intake_request_r.command = ONFI_CHANGE_WRITE_COLUMN then
          write_length_v := intake_request_r.length;
        end if;
        intake_request_nr.validation_error <= validation_error_v;
        carry_word_nr <= (others => '0');
        case intake_request_r.command is
          when ONFI_READ | ONFI_PAGE_PROGRAM =>
            for i in 0 to 1 loop
              if i < conv_integer(geometry_col_i) then
                carry_word_nr(i * 8 + 7 downto i * 8) <= column_s(i * 8 + 7 downto i * 8);
              end if;
            end loop;
            for i in 0 to 3 loop
              if i < conv_integer(geometry_row_i) then
                carry_word_nr((i + conv_integer(geometry_col_i)) * 8 + 7 downto
                (i + conv_integer(geometry_col_i)) * 8) <= row_s(i * 8 + 7 downto i * 8);
              end if;
            end loop;
          when ONFI_BLOCK_ERASE =>
            for i in 0 to 3 loop
              if i < conv_integer(geometry_row_i) then
                carry_word_nr(i * 8 + 7 downto i * 8) <= row_s(i * 8 + 7 downto i * 8);
              end if;
            end loop;
          when ONFI_CHANGE_READ_COLUMN =>
            for i in 0 to 1 loop
              if i < conv_integer(geometry_col_i) then
                carry_word_nr(i * 8 + 7 downto i * 8) <= address_s(i * 8 + 7 downto i * 8);
              end if;
            end loop;
          when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
            carry_word_nr(7 downto 0) <= std_logic_vector(address_s(7 downto 0));
          when others => null;
        end case;
        intake_header_nr <= phy_header(
          intake_request_r.id, intake_opcodes_r.cmd1, intake_opcodes_r.cmd2, intake_cmd2_en_r,
          col_count_s, row_count_s, intake_request_r.length
        );
        address_bytes_nr <= address_bytes_s;
        intake_index_nr <= (others => '0');
        buffered_words_nr <= (others => '0');
        if validation_error_v /= SUCCESS_C then
          payload_words_nr <= (others => '0');
          if write_length_v = 0 then
            intake_state_nr <= request_ready;
          else
            -- LENGTH в заголовке определяет границу данных даже при ошибке.
            discard_words_nr <= words(write_length_v, discard_words_nr'length);
            intake_state_nr <= discard_write_data;
          end if;
        elsif write_length_v = 0 then
          payload_words_nr <= words(address_bytes_s, payload_words_nr'length);
          intake_state_nr <= request_ready;
        else
          payload_bytes_v := ('0' & write_length_v) + address_bytes_s;
          payload_words_nr <= words(payload_bytes_v, payload_words_nr'length);
          intake_state_nr <= read_write_data;
        end if;

      when read_write_data =>
        if req_wdata_rd_en_o = '1' then
          intake_state_nr <= capture_write_data;
        end if;

      when capture_write_data =>
        -- Принимаем данные записи и формируем слова нагрузки для PHY.
        carry_word_nr <= std_logic_vector(packed_s(127 downto 64));
        -- Для Set Features заголовок уже подтвердил длину 4.
        if intake_request_r.command = ONFI_SET_FEATURES and wdata_s(31 downto 0) /= x"00000010" then
          intake_request_nr.validation_error <= REQUEST_DATA_C;
          payload_words_nr <= (others => '0');
        end if;
        if next_intake_index_s = words(intake_request_r.length, buffered_words_r'length) then
          buffered_words_nr <= next_intake_index_s(buffered_words_nr'range);
          intake_state_nr <= request_ready;
        else
          intake_index_nr <= next_intake_index_s(intake_index_nr'range);
          intake_state_nr <= read_write_data;
        end if;

      when discard_write_data =>
        -- Вычитываем отклонённую нагрузку, чтобы сохранить границу следующего пакета.
        if req_wdata_rd_en_o = '1' then
          discard_words_nr <= discard_words_r - 1;
          if discard_words_r = 1 then
            intake_state_nr <= request_ready;
          end if;
        end if;

      when request_ready =>
        -- Удерживаем подготовленный запрос, пока exchange не выставит ready.
        if request_ready_i = '1' then
          if payload_start_i = '1' then
            payload_busy_nr <= '1';
          end if;
          intake_state_nr <= wait_word_0;
        end if;
    end case;
  end process actions;
end architecture rtl;
