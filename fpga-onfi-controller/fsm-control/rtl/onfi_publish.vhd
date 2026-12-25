-- library и use делают доступными стандартные и проектные типы и функции.
-- std_logic — отдельный логический сигнал, std_logic_vector — набор битов.
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

-- entity описывает внешний интерфейс блока; его работа задана в architecture ниже.
-- Суффиксы портов: _i — вход, _o — выход, _ni — вход с активным нулём.
entity onfi_publish is
  generic (
    -- Параметр блока: максимальная длина данных ответа в байтах.
    MAX_DATA_BYTES_G     : positive range 768 to request_length_t'high := request_length_t'high
  );
  port (
    -- Тактовый сигнал и асинхронный сброс: rst_ni = '0' сбрасывает регистры.
    clk_i               : in  std_logic;
    rst_ni              : in  std_logic;
    -- Очереди ответов для Avalon-ST Master.
    resp_hdr_data_o     : out std_logic_vector(63 downto 0);
    resp_hdr_full_i     : in  std_logic;
    resp_hdr_wr_en_o    : out std_logic;
    resp_rdata_data_o   : out std_logic_vector(63 downto 0);
    resp_rdata_full_i   : in  std_logic;
    resp_rdata_wr_en_o  : out std_logic;
    resp_err_data_o     : out std_logic_vector(63 downto 0);
    resp_err_full_i     : in  std_logic;
    resp_err_wr_en_o    : out std_logic;
    -- Обмен с этапом exchange: передача результата на фронте при valid = ready = '1'.
    result_valid_i      : in  std_logic;
    result_ready_o      : out std_logic;
    -- Поля принятого запроса, длина данных, код ошибки и статус NAND.
    result_request_i    : in  request_t;
    expected_bytes_i    : in  std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
    error_code_i        : in  byte_t;
    nand_status_i       : in  byte_t;
    status_phase_i      : in  std_logic;
    -- Номер банка буфера данных и адрес/данные его порта чтения.
    result_bank_i       : in  std_logic;
    result_rd_addr_o    : out  std_logic_vector(counter_width(2 * words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    result_rd_data_i    : in  word_t
  );
end entity onfi_publish;

-- architecture описывает внутреннюю логику объявленного выше интерфейса.
architecture rtl of onfi_publish is
  -- words округляет число байтов вверх до количества 64-битных слов.
  -- Второй банк начинается сразу после DATA_WORDS_C слов первого банка.
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant BANK_OFFSET_C : std_logic_vector(result_rd_addr_o'range) :=
    conv_std_logic_vector(DATA_WORDS_C, result_rd_addr_o'length);
  -- Перечисляем допустимые состояния автомата публикации.
  type publish_state_t is (wait_result, write_data, write_word_0, write_word_1);
  -- _s — вычисляемый сигнал; _r — значение регистра; _nr — его следующее значение.
  signal response_header_s : word_t;
  signal write_header_s : std_logic;
  signal response_length_s : std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
  signal publish_state_r : publish_state_t;
  signal publish_state_nr : publish_state_t;
  -- Выбранный банк, количество слов ответа и индекс текущего слова.
  signal publish_bank_r : std_logic;
  signal publish_bank_nr : std_logic;
  signal publish_words_r : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal publish_words_nr : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal publish_index_r : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal publish_index_nr : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal next_publish_index_s : std_logic_vector(counter_width(DATA_WORDS_C - 1) downto 0);
  signal result_rd_base_s : std_logic_vector(result_rd_addr_o'range);
  -- Признак ошибки выбирает очередь заголовка; два регистра хранят его слова.
  signal publish_error_r : std_logic;
  signal publish_error_nr : std_logic;
  signal response_word_0_r : word_t;
  signal response_word_0_nr : word_t;
  signal response_word_1_r : word_t;
  signal response_word_1_nr : word_t;
begin
  -- Параллельные присваивания описывают непрерывно работающую логику.
  -- Принимать новый результат можно только в состоянии ожидания.
  result_ready_o <= '1' when publish_state_r = wait_result else '0';
  write_header_s <= '1' when rst_ni = '1' and (publish_state_r = write_word_0 or
                                             publish_state_r = write_word_1) else '0';
  response_header_s <= response_word_1_r when publish_state_r = write_word_1 else response_word_0_r;
  resp_hdr_data_o <= response_header_s;
  resp_err_data_o <= response_header_s;
  -- Записываем заголовок в очередь успеха или ошибки, только если она не полна.
  -- Запись в FIFO происходит на фронте clk_i при соответствующем wr_en = '1'.
  resp_hdr_wr_en_o <= write_header_s and not publish_error_r and not resp_hdr_full_i;
  resp_err_wr_en_o <= write_header_s and publish_error_r and not resp_err_full_i;
  resp_rdata_wr_en_o <= '1' when rst_ni = '1' and publish_state_r = write_data and
                                 resp_rdata_full_i = '0' else '0';
  resp_rdata_data_o <= result_rd_data_i;

  -- Ошибка и внутренняя фаза чтения статуса не публикуют нагрузку ответа.
  response_length_s <= expected_bytes_i when error_code_i = FSM_RESULT_SUCCESS_C and status_phase_i = '0'
    else (others => '0');

  -- & соединяет биты: добавленный старший ноль сохраняет перенос при увеличении индекса.
  next_publish_index_s <= ('0' & publish_index_r) + 1;
  result_rd_base_s <= BANK_OFFSET_C when publish_bank_r = '1' else (others => '0');

  -- Регистровый процесс хранит состояние и данные между фронтами такта.
  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      publish_state_r <= wait_result;
      publish_bank_r <= '0';
      publish_words_r <= (others => '0');
      publish_index_r <= (others => '0');
      publish_error_r <= '0';
      response_word_0_r <= (others => '0');
      response_word_1_r <= (others => '0');
    -- После снятия сброса на каждом нарастающем фронте сохраняем значения _nr.
    elsif rising_edge(clk_i) then
      publish_state_r <= publish_state_nr;
      publish_bank_r <= publish_bank_nr;
      publish_words_r <= publish_words_nr;
      publish_index_r <= publish_index_nr;
      publish_error_r <= publish_error_nr;
      response_word_0_r <= response_word_0_nr;
      response_word_1_r <= response_word_1_nr;
    end if;
  end process registers;

  -- Комбинационный процесс вычисляет следующие значения из текущих входов и регистров.
  -- process (all) учитывает все сигналы, которые читаются внутри процесса.
  actions : process (all) is
  begin
    -- По умолчанию сохраняем прежние значения; условия ниже могут их переопределить.
    publish_state_nr <= publish_state_r;
    publish_bank_nr <= publish_bank_r;
    publish_words_nr <= publish_words_r;
    publish_index_nr <= publish_index_r;
    publish_error_nr <= publish_error_r;
    response_word_0_nr <= response_word_0_r;
    response_word_1_nr <= response_word_1_r;

    -- Предвыборка первого слова из банка, который передаёт автомат обмена.
    -- При записи слова заранее выбираем адрес следующего, если оно есть.
    result_rd_addr_o <= result_rd_base_s;
    if publish_state_r = wait_result then
      if result_bank_i = '1' then
        result_rd_addr_o <= BANK_OFFSET_C;
      else
        result_rd_addr_o <= (others => '0');
      end if;
    elsif publish_state_r = write_data then
      result_rd_addr_o <= result_rd_base_s + publish_index_r;
      if resp_rdata_wr_en_o = '1' and next_publish_index_s < publish_words_r then
        result_rd_addr_o <= result_rd_base_s + next_publish_index_s;
      end if;
    end if;

    -- case выбирает действия по текущему состоянию; переход применяется на фронте.
    case publish_state_r is
      when wait_result =>
        -- Здесь ready уже равен '1', поэтому valid разрешает принять результат.
        if result_valid_i = '1' then
          -- & объединяет поля в одно 64-битное слово: слева старшие биты.
          -- В заголовок помещаются младшие 10 бит длины. Для 1024 байтов код равен нулю,
          -- а число слов для отправки вычисляем по полной длине.
          response_word_0_nr <= (63 downto 42 => '0') & error_code_i &
                               response_length_s(avlst_length_t'range) &
                               result_request_i.id & result_request_i.opcode;
          publish_error_nr <= '0';
          -- /= означает «не равно». Ошибки и успешные ответы идут в разные FIFO.
          if error_code_i /= FSM_RESULT_SUCCESS_C then
            publish_error_nr <= '1';
            response_word_1_nr <= x"00000000FFFF" & nand_status_i & FSM_RESULT_ERROR_C;
          else
            response_word_1_nr <= x"00000000FFFF" & nand_status_i & FSM_RESULT_SUCCESS_C;
          end if;
          -- Запоминаем банк и размер нагрузки; начинаем с нулевого индекса.
          publish_bank_nr <= result_bank_i;
          publish_words_nr <= words(response_length_s, publish_words_nr'length);
          publish_index_nr <= (others => '0');
          -- Без нагрузки сразу переходим к заголовку, иначе сначала пишем данные.
          if response_length_s = 0 then
            publish_state_nr <= write_word_0;
          else
            publish_state_nr <= write_data;
          end if;
        end if;

      -- Сначала весь RESP_RDATA, затем заголовок в RESP_HDR или RESP_ERR.
      when write_data =>
        -- Индекс меняется только при разрешённой записи; при full ждём.
        if resp_rdata_wr_en_o = '1' then
          if next_publish_index_s = publish_words_r then
            publish_state_nr <= write_word_0;
          else
            publish_index_nr <= next_publish_index_s(publish_index_nr'range);
          end if;
        end if;

      when write_word_0 =>
        -- После принятия первого слова очередью готовим запись второго.
        if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
          publish_state_nr <= write_word_1;
        end if;

      when write_word_1 =>
        -- После принятия второго слова блок снова может принять результат.
        if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
          publish_state_nr <= wait_result;
        end if;
    end case;
  end process actions;
end architecture rtl;
