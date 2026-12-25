library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

-- Intake читает запрос из FIFO, проверяет его и готовит данные для exchange.
entity onfi_intake is
  generic (
    MAX_DATA_BYTES_G     : positive range 768 to request_length_t'high := request_length_t'high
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
    geometry_lun_pages_i : in std_logic_vector(32 downto 0);
    geometry_col_i       : in std_logic_vector(3 downto 0);
    geometry_row_i       : in std_logic_vector(3 downto 0);
    request_o           : out request_t;
    header_o            : out header_in_vector_t;
    payload_words_o     : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G)) - 1 downto 0);
    -- Exchange сообщает о начале и завершении использования буфера нагрузки.
    payload_start_i     : in  std_logic;
    payload_done_i      : in  std_logic;
    payload_wr_en_o     : out std_logic;
    payload_wr_addr_o   : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    payload_wr_data_o   : out word_t
  );
end entity onfi_intake;

architecture rtl of onfi_intake is
  -- Константы описывают размеры буферов и положение поля длины.
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant REQ_WORDS_C      : positive := words(request_length_t'high);
  constant LENGTH_LSB_C     : natural := 24;
  constant LENGTH_MSB_C     : natural := LENGTH_LSB_C + AVLST_LENGTH_WIDTH_C - 1;
  -- Два слова заголовка, затем при необходимости чтение или отбрасывание нагрузки.
  type intake_state_t is (wait_word_0, capture_word_0, wait_word_1, capture_word_1, check_request, dispatch_request,
                          read_write_data, capture_write_data, discard_write_data, request_ready);

  -- Проверки зависят от команды: возвращаем код первой обнаруженной ошибки.
  -- row — номер страницы, column — смещение байта внутри страницы.
  function check_parameters(
    command : onfi_command_t;
    address : unsigned(47 downto 0);
    row : unsigned(47 downto 0);
    column : unsigned(47 downto 0);
    length : request_length_vector_t;
    page_bytes : unsigned(16 downto 0);
    lun_pages : unsigned(32 downto 0);
    block_row_mask : unsigned(47 downto 0)
  ) return byte_t is
  begin
    if length > MAX_DATA_BYTES_G then
      return FSM_ERR_REQUEST_LEN_C;
    end if;

    case command is
      when ONFI_READ | ONFI_PAGE_PROGRAM =>
        if row >= lun_pages then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif conv_unsigned(column, 17) + unsigned(length) > page_bytes then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_CHANGE_READ_COLUMN | ONFI_CHANGE_WRITE_COLUMN =>
        if address >= page_bytes then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif conv_unsigned(address, 17) + unsigned(length) > page_bytes then
          return FSM_ERR_REQUEST_LEN_C;
        elsif command = ONFI_CHANGE_WRITE_COLUMN then
          -- Page Program всегда подтверждается 10h в той же транзакции.
          return FSM_ERR_NO_OPEN_PROGRAM_C;
        end if;
      when ONFI_BLOCK_ERASE =>
        if row >= lun_pages or column /= 0 or
           unsigned(std_logic_vector(row) and std_logic_vector(block_row_mask)) /= 0 then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif length /= 0 then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_READ_ID =>
        if address /= 16#00# and address /= 16#20# then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif (address = 16#00# and length /= 2) or (address = 16#20# and length /= 4) then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_READ_PARAMETER_PAGE =>
        if address /= 0 then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif length /= 256 and length /= 768 then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_RESET =>
        if address /= 0 then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif length /= 0 then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_READ_STATUS =>
        if address /= 0 then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif length /= 1 then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
        if address /= 1 then
          return FSM_ERR_REQUEST_ADDR_C;
        elsif length /= 4 then
          return FSM_ERR_REQUEST_LEN_C;
        end if;
      when others =>
        -- Коды операций на входе проверяет Slave.
        null;
    end case;
    return FSM_RESULT_SUCCESS_C;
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
  signal page_shift_r : std_logic_vector(4 downto 0);
  signal column_mask_r : std_logic_vector(15 downto 0);
  signal block_mask_r : std_logic_vector(47 downto 0);
  signal col_count_s : std_logic_vector(2 downto 0);
  signal row_count_s : std_logic_vector(2 downto 0);
  signal next_intake_index_s : std_logic_vector(counter_width(DATA_WORDS_C - 1) downto 0);
  signal remaining_r : request_length_vector_t := (others => '0');
  signal address_r : std_logic_vector(47 downto 0);
  signal row_r : std_logic_vector(47 downto 0);
  signal column_r : std_logic_vector(47 downto 0);
  signal wdata_s : word_t;
  signal first_mask_r : byte_t;
  signal last_mask_r : byte_t;
  signal intake_state_r : intake_state_t;
  signal intake_state_nr : intake_state_t;
  signal intake_request_r : request_t;
  signal intake_request_nr : request_t;
  signal intake_header_r : header_in_vector_t;
  signal intake_header_nr : header_in_vector_t;
  signal payload_words_r : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal payload_words_nr : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal intake_index_r : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal intake_index_nr : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal discard_words_r : std_logic_vector(counter_width(REQ_WORDS_C) - 1 downto 0);
  signal discard_words_nr : std_logic_vector(counter_width(REQ_WORDS_C) - 1 downto 0);
  signal payload_busy_r : std_logic;
  signal payload_busy_nr : std_logic;
begin
  -- Пока запрос готов, удерживаем valid и его поля до принятия этапом exchange.
  request_valid_o <= '1' when intake_state_r = request_ready else '0';
  request_o <= intake_request_r;
  header_o <= intake_header_r;
  payload_words_o <= payload_words_r;

  -- Разрешения FIFO учитывают сброс, наличие входного слова и место для записи.
  req_hdr_rd_en_o <= '1' when rst_ni = '1' and req_hdr_empty_i = '0' and
                              ((intake_state_r = wait_word_0 and startup_done_i = '1' and payload_busy_r = '0') or
                               intake_state_r = wait_word_1) else '0';
  req_wdata_rd_en_o <= '1' when rst_ni = '1' and req_wdata_empty_i = '0' and
                               (intake_state_r = read_write_data or intake_state_r = discard_write_data) else '0';
  payload_wr_en_o <= '1' when rst_ni = '1' and intake_state_r = capture_write_data else '0';

  -- Геометрия и тип операции определяют адресные циклы.
  with intake_request_r.command select col_count_s <=
    geometry_col_i(2 downto 0) when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_CHANGE_READ_COLUMN,
    "001" when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES,
    "000" when others;
  with intake_request_r.command select row_count_s <=
    geometry_row_i(2 downto 0) when ONFI_READ | ONFI_PAGE_PROGRAM | ONFI_BLOCK_ERASE,
    "000" when others;

  prepare_address : process (clk_i) is
  begin
    if rising_edge(clk_i) then
      -- До приёма адреса готовим сдвиг и маски. Размер страницы и число страниц в блоке равны степеням двойки.
      if intake_state_r = wait_word_0 then
        page_shift_r <= page_shift(geometry_page_i);
        column_mask_r <= geometry_page_i(15 downto 0) - 1;
        block_mask_r <= x"0000" & (geometry_pages_i - 1);
      end if;
      if intake_state_r = read_write_data then
        -- Пока FIFO выдаёт слово, вычисляем остаток в байтах. На следующем такте он задаст маску.
        remaining_r <= intake_request_r.length - (intake_index_r & "000");
      end if;
      if intake_state_r = capture_word_1 then
        address_r <= req_hdr_data_i(47 downto 0);
        -- Для страницы из 2**k байтов старшие биты адреса задают ROW, а младшие k бит задают COLUMN.
        row_r <= shr(req_hdr_data_i(47 downto 0), page_shift_r);
        column_r <= x"00000000" & (req_hdr_data_i(15 downto 0) and column_mask_r);
      end if;
    end if;
  end process prepare_address;

  next_intake_index_s <= ('0' & intake_index_r) + 1;

  mask_payload : process (all) is
    variable masked_v : word_t;
  begin
    masked_v := valid_bytes(req_wdata_data_i, remaining_r);
    if intake_index_r = 0 then
      masked_v(7 downto 0) := masked_v(7 downto 0) and first_mask_r;
    end if;
    for i in 0 to 7 loop
      if remaining_r = i + 1 then
        masked_v(8 * i + 7 downto 8 * i) := masked_v(8 * i + 7 downto 8 * i) and last_mask_r;
      end if;
    end loop;
    wdata_s <= masked_v;
  end process mask_payload;

  -- В буфер записываются только данные с применёнными масками.
  payload_wr_addr_o <= intake_index_r;
  payload_wr_data_o <= wdata_s;

  -- Асинхронный активный ноль сбрасывает регистры; иначе они обновляются по фронту.
  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      intake_state_r <= wait_word_0;
      intake_request_r <= EMPTY_REQUEST_C;
      intake_header_r <= (others => '0');
      payload_words_r <= (others => '0');
      intake_index_r <= (others => '0');
      discard_words_r <= (others => '0');
      payload_busy_r <= '0';
      first_mask_r <= (others => '0');
      last_mask_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if intake_state_r = capture_word_1 then
        first_mask_r <= req_hdr_data_i(55 downto 48);
        last_mask_r <= req_hdr_data_i(63 downto 56);
      end if;
      intake_state_r <= intake_state_nr;
      intake_request_r <= intake_request_nr;
      intake_header_r <= intake_header_nr;
      payload_words_r <= payload_words_nr;
      intake_index_r <= intake_index_nr;
      discard_words_r <= discard_words_nr;
      payload_busy_r <= payload_busy_nr;
    end if;
  end process registers;

  -- Комбинационная логика рассчитывает следующие значения, не ожидая фронта.
  actions : process (all) is
    variable command_v : onfi_command_t;
    variable length_code_v : avlst_length_t;
    variable validation_error_v : byte_t;
    variable write_length_v : request_length_vector_t;
    variable phy_address_v : word_t;
  begin
    -- По умолчанию сохраняем все значения; ветки ниже меняют нужные из них.
    validation_error_v := FSM_RESULT_SUCCESS_C;
    phy_address_v := (others => '0');
    write_length_v := (others => '0');
    command_v := ONFI_EMPTY;
    length_code_v := (others => '0');
    intake_state_nr <= intake_state_r;
    intake_request_nr <= intake_request_r;
    intake_header_nr <= intake_header_r;
    payload_words_nr <= payload_words_r;
    intake_index_nr <= intake_index_r;
    discard_words_nr <= discard_words_r;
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
        command_v := internal_id_to_command(req_hdr_data_i(7 downto 0));
        intake_request_nr.command <= command_v;
        length_code_v := req_hdr_data_i(LENGTH_MSB_C downto LENGTH_LSB_C);
        -- Нулевой код для команд с данными означает 1024 байта. У Reset и Block Erase данных нет.
        if length_code_v = 0 and command_v /= ONFI_RESET and command_v /= ONFI_BLOCK_ERASE then
          intake_request_nr.length <= '1' & length_code_v;
        else
          intake_request_nr.length <= '0' & length_code_v;
        end if;
        if req_hdr_data_i(63 downto LENGTH_MSB_C + 1) /= (63 downto LENGTH_MSB_C + 1 => '0') then
          intake_request_nr.validation_error <= FSM_ERR_REQUEST_RSV_C;
        else
          intake_request_nr.validation_error <= FSM_RESULT_SUCCESS_C;
        end if;
        intake_state_nr <= wait_word_1;

      when wait_word_1 =>
        if req_hdr_rd_en_o = '1' then
          intake_state_nr <= capture_word_1;
        end if;

      when capture_word_1 =>
        intake_state_nr <= check_request;

      when check_request =>
        -- Проверяем адрес и длину параллельно с формированием дескриптора PHY.
        intake_request_nr.odd_column <= column_r(0);
        if intake_request_r.command = ONFI_CHANGE_READ_COLUMN then
          intake_request_nr.odd_column <= address_r(0);
        end if;
        if intake_request_r.validation_error /= FSM_RESULT_SUCCESS_C then
          validation_error_v := FSM_ERR_REQUEST_RSV_C;
        else
          validation_error_v := check_parameters(
            intake_request_r.command, unsigned(address_r), unsigned(row_r), unsigned(column_r),
            intake_request_r.length, unsigned(geometry_page_i(16 downto 0)),
            unsigned(geometry_lun_pages_i), unsigned(block_mask_r)
          );
        end if;
        intake_request_nr.validation_error <= validation_error_v;
        case intake_request_r.command is
          when ONFI_READ | ONFI_PAGE_PROGRAM =>
            phy_address_v(15 downto 0) := column_r(15 downto 0);
            -- В дескрипторе ROW следует за всеми байтами COLUMN, включая нулевые старшие байты.
            case geometry_col_i is
              when x"2" => phy_address_v(47 downto 16) := row_r(31 downto 0);
              when x"3" => phy_address_v(55 downto 24) := row_r(31 downto 0);
              when others => phy_address_v(63 downto 32) := row_r(31 downto 0);
            end case;
          when ONFI_BLOCK_ERASE =>
            phy_address_v(31 downto 0) := row_r(31 downto 0);
          when ONFI_CHANGE_READ_COLUMN =>
            phy_address_v(15 downto 0) := address_r(15 downto 0);
          when ONFI_READ_ID | ONFI_SET_FEATURES | ONFI_GET_FEATURES =>
            phy_address_v(7 downto 0) := std_logic_vector(address_r(7 downto 0));
          when others => null;
        end case;
        intake_header_nr <= phy_header(
          intake_request_r.id, intake_request_r.command,
          col_count_s, row_count_s, intake_request_r.length, phy_address_v
        );
        intake_state_nr <= dispatch_request;

      -- Результат проверки уже в регистре. При ошибке заголовок PHY не нужен,
      -- но слова записи надо вычитать, чтобы следующий запрос получил свои данные.
      when dispatch_request =>
        if intake_request_r.command = ONFI_PAGE_PROGRAM or intake_request_r.command = ONFI_SET_FEATURES or
           intake_request_r.command = ONFI_CHANGE_WRITE_COLUMN then
          write_length_v := intake_request_r.length;
        end if;
        intake_index_nr <= (others => '0');
        if intake_request_r.validation_error /= FSM_RESULT_SUCCESS_C then
          intake_header_nr <= (others => '0');
          payload_words_nr <= (others => '0');
          if write_length_v = 0 then
            intake_state_nr <= request_ready;
          else
            -- LENGTH в заголовке определяет границу данных даже при ошибке.
            discard_words_nr <= words(write_length_v, discard_words_nr'length);
            intake_state_nr <= discard_write_data;
          end if;
        else
          if write_length_v = 0 then
            payload_words_nr <= (others => '0');
            intake_state_nr <= request_ready;
          else
            payload_words_nr <= words(write_length_v, payload_words_nr'length);
            intake_state_nr <= read_write_data;
          end if;
        end if;

      when read_write_data =>
        if req_wdata_rd_en_o = '1' then
          intake_state_nr <= capture_write_data;
        end if;

      when capture_write_data =>
        -- Проверяем данные Set Features после применения масок.
        if intake_request_r.command = ONFI_SET_FEATURES and wdata_s(31 downto 0) /= x"00000015" then
          intake_request_nr.validation_error <= FSM_ERR_REQUEST_DATA_C;
        end if;
        if next_intake_index_s = payload_words_r then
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
