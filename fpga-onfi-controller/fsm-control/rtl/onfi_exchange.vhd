library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

-- Exchange выполняет одну транзакцию PHY и передаёт её результат в publish.
-- Порты _i — входы, _o — выходы; rst_ni активен при нуле.
entity onfi_exchange is
  generic (
    ENABLE_READ_PARAM_PAGE_G : boolean;
    PAGE_DATA_BYTES_G     : positive;
    PAGES_PER_BLOCK_G     : positive;
    BLOCKS_PER_LUN_G      : positive;
    COL_CYCLES_G          : positive range 1 to 4;
    ROW_CYCLES_G          : positive range 1 to 4;
    MAX_DATA_BYTES_G      : positive range 768 to request_length_t'high := request_length_t'high;
    HDR_OUT_WAIT_CYCLES_G : positive;
    RDATA_WAIT_CYCLES_G   : positive
  );
  port (
    clk_i               : in  std_logic;
    rst_ni              : in  std_logic;
    -- Исходящие команды и входящие результаты PHY.
    hdr_in_data_o       : out header_in_vector_t;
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
    request_valid_i     : in  std_logic;
    request_ready_o     : out std_logic;
    startup_done_o      : out std_logic;
    geometry_page_o     : out std_logic_vector(31 downto 0);
    geometry_pages_o    : out std_logic_vector(31 downto 0);
    geometry_lun_pages_o : out std_logic_vector(32 downto 0);
    geometry_col_o      : out std_logic_vector(3 downto 0);
    geometry_row_o      : out std_logic_vector(3 downto 0);
    request_i           : in  request_t;
    header_i            : in  header_in_vector_t;
    payload_words_i     : in  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G)) - 1 downto 0);
    payload_start_o     : out std_logic;
    payload_done_o      : out std_logic;
    payload_rd_addr_o   : out  std_logic_vector(counter_width(words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    payload_rd_data_i   : in  word_t;
    result_valid_o      : out std_logic;
    result_ready_i      : in  std_logic;
    result_request_o    : out request_t;
    expected_bytes_o    : out  std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
    error_code_o        : out byte_t;
    nand_status_o       : out byte_t;
    status_phase_o      : out std_logic;
    result_bank_o       : out  std_logic;
    result_wr_en_o      : out std_logic;
    result_wr_addr_o    : out  std_logic_vector(counter_width(2 * words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    result_wr_data_o    : out word_t
  );
end entity onfi_exchange;

architecture rtl of onfi_exchange is
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  constant PAYLOAD_WORDS_C  : positive := words(MAX_DATA_BYTES_G);
  constant PHY_WORDS_C      : positive := words(65535);
  -- После общего сброса первым отправляется внутренний Reset без данных.
  constant STARTUP_RESET_HEADER_C : header_in_vector_t := phy_header(EMPTY_REQUEST_C.id, ONFI_RESET, 0, 0, 0);
  constant STARTUP_PARAMETER_HEADER_C : header_in_vector_t :=
    phy_header(EMPTY_REQUEST_C.id, ONFI_READ_PARAMETER_PAGE, 0, 0, 768);
  type exchange_state_t is (
    wait_request, send_payload, send_header, wait_completion, capture_completion,
    read_result_data, capture_result_data, finish_command, result_ready,
    startup_failed
  );
  -- Состояние восстановления определяет, можно ли выполнять следующие запросы.
  type recovery_t is (normal, reset_required, restart_required);
  -- _r хранит текущее значение, _nr — подготовленное следующее, _s — вычисление.
  signal dispatch_error_s : byte_t;
  signal completion_s : fsm_header_out_t;
  signal byte_count_s : std_logic_vector(counter_width(65535) - 1 downto 0);
  signal exchange_state_r : exchange_state_t;
  signal exchange_state_nr : exchange_state_t;
  signal parameter_phase_r : std_logic;
  signal parameter_phase_nr : std_logic;
  signal parameter_valid_s : std_logic;
  signal startup_done_r : std_logic;
  signal startup_done_nr : std_logic;
  signal active_request_r : request_t;
  signal active_request_nr : request_t;
  signal active_header_r : header_in_vector_t;
  signal active_header_nr : header_in_vector_t;
  signal payload_index_r : std_logic_vector(counter_width(PAYLOAD_WORDS_C - 1) - 1 downto 0);
  -- Дополнительный бит сохраняет перенос при переходе через степень двойки.
  signal next_payload_index_s : std_logic_vector(counter_width(PAYLOAD_WORDS_C - 1) downto 0);
  signal payload_index_nr : std_logic_vector(counter_width(PAYLOAD_WORDS_C - 1) - 1 downto 0);
  signal expected_bytes_r : std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
  signal expected_bytes_nr : std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
  signal remaining_words_r : std_logic_vector(counter_width(PHY_WORDS_C) - 1 downto 0);
  signal remaining_words_nr : std_logic_vector(counter_width(PHY_WORDS_C) - 1 downto 0);
  signal read_index_r : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal read_index_nr : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  -- Отдельные счётчики ограничивают ожидание заголовка и очередного слова данных.
  signal hdr_wait_cycles_r : std_logic_vector(counter_width(HDR_OUT_WAIT_CYCLES_G - 1) - 1 downto 0);
  signal hdr_wait_cycles_nr : std_logic_vector(counter_width(HDR_OUT_WAIT_CYCLES_G - 1) - 1 downto 0);
  signal wait_cycles_r : std_logic_vector(counter_width(RDATA_WAIT_CYCLES_G - 1) - 1 downto 0);
  signal wait_cycles_nr : std_logic_vector(counter_width(RDATA_WAIT_CYCLES_G - 1) - 1 downto 0);
  signal error_code_r : byte_t;
  signal error_code_nr : byte_t;
  signal nand_status_r : byte_t;
  signal nand_status_nr : byte_t;
  signal status_phase_r : std_logic;
  signal status_phase_nr : std_logic;
  signal page_open_r : std_logic;
  signal page_open_nr : std_logic;
  signal recovery_r : recovery_t;
  signal recovery_nr : recovery_t;
  signal source_sync_r : std_logic;
  signal source_sync_nr : std_logic;
  signal exchange_bank_r : std_logic;
  signal exchange_bank_nr : std_logic;
  signal result_wr_base_s : std_logic_vector(result_wr_addr_o'range);
  signal read_bytes_r : std_logic_vector(expected_bytes_r'range) := (others => '0');
begin
  -- Соседние этапы передают данные на фронте при одновременных valid и ready.
  request_ready_o <= '1' when exchange_state_r = wait_request else '0';
  startup_done_o <= startup_done_r;
  read_geometry : if ENABLE_READ_PARAM_PAGE_G generate
    signal parameter_start_s : std_logic;
    signal parameter_word_valid_s : std_logic;
  begin
    parameter_start_s <= '1' when exchange_state_r = finish_command and startup_done_r = '0' and
                                  parameter_phase_r = '0' and error_code_r = FSM_RESULT_SUCCESS_C else '0';
    parameter_word_valid_s <= '1' when exchange_state_r = capture_result_data and
                                        startup_done_r = '0' and parameter_phase_r = '1' and
                                        error_code_r = FSM_RESULT_SUCCESS_C else '0';
    parameter_page : entity work.onfi_parameter_page
      port map (
        clk_i => clk_i,
        rst_ni => rst_ni,
        start_i => parameter_start_s,
        word_valid_i => parameter_word_valid_s,
        word_i => rdata_data_i,
        done_o => open,
        valid_o => parameter_valid_s,
        page_bytes_o => geometry_page_o,
        pages_per_block_o => geometry_pages_o,
        blocks_per_lun_o => open,
        lun_pages_o => geometry_lun_pages_o,
        column_cycles_o => geometry_col_o,
        row_cycles_o => geometry_row_o
      );
  end generate read_geometry;

  fixed_geometry : if not ENABLE_READ_PARAM_PAGE_G generate
    constant FIXED_PAGE_C : std_logic_vector(31 downto 0) := conv_std_logic_vector(PAGE_DATA_BYTES_G, 32);
    constant FIXED_PAGES_C : std_logic_vector(31 downto 0) := conv_std_logic_vector(PAGES_PER_BLOCK_G, 32);
    constant FIXED_BLOCKS_C : std_logic_vector(31 downto 0) := conv_std_logic_vector(BLOCKS_PER_LUN_G, 32);
    -- При фиксированной геометрии произведение известно при синтезе и не требует умножителя в тракте запроса.
    constant FIXED_LUN_PAGES_C : std_logic_vector(63 downto 0) := FIXED_PAGES_C * FIXED_BLOCKS_C;
    constant FIXED_ROW_LIMIT_C : std_logic_vector(63 downto 0) :=
      shl(conv_std_logic_vector(1, 64), conv_std_logic_vector(8 * ROW_CYCLES_G, 8));
    constant FIXED_LUN_BYTES_C : std_logic_vector(95 downto 0) := FIXED_LUN_PAGES_C * FIXED_PAGE_C;
    constant LINEAR_LIMIT_C : std_logic_vector(95 downto 0) := (48 => '1', others => '0');
  begin
    assert PAGE_DATA_BYTES_G >= 512 and PAGE_DATA_BYTES_G <= 65536 and
           (FIXED_PAGE_C and (FIXED_PAGE_C - 1)) = 0
      report "Fixed geometry: page size must be a power of two in 512..65536" severity failure;
    assert COL_CYCLES_G > 1
      report "Fixed geometry: one column cycle cannot address a page of at least 512 bytes" severity failure;
    assert PAGES_PER_BLOCK_G >= 32 and (FIXED_PAGES_C and (FIXED_PAGES_C - 1)) = 0
      report "Fixed geometry: pages per block must be a power of two and at least 32" severity failure;
    assert FIXED_LUN_PAGES_C <= FIXED_ROW_LIMIT_C and FIXED_LUN_BYTES_C <= LINEAR_LIMIT_C
      report "Fixed geometry does not fit the row cycles or 48-bit address" severity failure;
    parameter_valid_s <= '0';
    geometry_page_o <= conv_std_logic_vector(PAGE_DATA_BYTES_G, geometry_page_o'length);
    geometry_pages_o <= conv_std_logic_vector(PAGES_PER_BLOCK_G, geometry_pages_o'length);
    geometry_lun_pages_o <= FIXED_LUN_PAGES_C(32 downto 0);
    geometry_col_o <= conv_std_logic_vector(COL_CYCLES_G, geometry_col_o'length);
    geometry_row_o <= conv_std_logic_vector(ROW_CYCLES_G, geometry_row_o'length);
  end generate fixed_geometry;
  result_valid_o <= '1' when exchange_state_r = result_ready else '0';
  -- Запись разрешена только в нужном состоянии и при незаполненной FIFO.
  hdr_in_wr_en_o <= '1' when rst_ni = '1' and exchange_state_r = send_header and hdr_in_full_i = '0' else '0';
  hdr_in_data_o <= active_header_r;
  payload_in_wr_en_o <= '1' when rst_ni = '1' and exchange_state_r = send_payload and
                                 payload_in_full_i = '0' else '0';
  next_payload_index_s <= ('0' & payload_index_r) + 1;
  payload_in_data_o <= payload_rd_data_i;
  -- Чтение разрешено только при наличии слова: empty = '0'.
  hdr_out_rd_en_o <= '1' when rst_ni = '1' and exchange_state_r = wait_completion and
                              hdr_out_empty_i = '0' else '0';
  rdata_rd_en_o <= '1' when rst_ni = '1' and exchange_state_r = read_result_data and rdata_empty_i = '0' else '0';

  -- Состояние проверяется при выдаче запроса, после завершения предыдущей команды.
  dispatch_error_s <= FSM_ERR_NEED_RESTART_C when recovery_r = restart_required else
                      FSM_ERR_NEED_RESET_C when recovery_r = reset_required and
                                                        request_i.command /= ONFI_RESET else
                      request_i.validation_error when request_i.validation_error /= FSM_RESULT_SUCCESS_C else
                      FSM_ERR_NO_OPEN_PAGE_C when request_i.command = ONFI_CHANGE_READ_COLUMN and
                                                         page_open_r = '0' else
                      FSM_ERR_REQUEST_DDR_C when source_sync_r = '1' and
                                         (request_i.command = ONFI_READ or request_i.command = ONFI_PAGE_PROGRAM or
                                          request_i.command = ONFI_CHANGE_READ_COLUMN) and
                                         (request_i.odd_column = '1' or
                                          request_i.length(0) = '1') else
                      FSM_RESULT_SUCCESS_C;

  payload_start_o <= '1' when dispatch_error_s = FSM_RESULT_SUCCESS_C and payload_words_i /= 0 else '0';
  payload_done_o <= '1' when payload_in_wr_en_o = '1' and
    next_payload_index_s = payload_words_i else '0';
  completion_s <= vector_to_fsm_header_out(hdr_out_data_i);
  byte_count_s <= completion_s.byte_cnt when exchange_state_r = capture_completion else (others => '0');

  -- Поля результата удерживаются для publish; данные чтения сохраняются в выбранный банк.
  result_request_o <= active_request_r;
  expected_bytes_o <= expected_bytes_r;
  error_code_o <= error_code_r;
  nand_status_o <= nand_status_r;
  status_phase_o <= status_phase_r;
  result_bank_o <= exchange_bank_r;
  result_wr_en_o <= '1' when rst_ni = '1' and exchange_state_r = capture_result_data and
                             error_code_r = FSM_RESULT_SUCCESS_C and status_phase_r = '0' and
                             startup_done_r = '1' else '0';
  result_wr_base_s <= conv_std_logic_vector(DATA_WORDS_C, result_wr_addr_o'length)
    when exchange_bank_r = '1' else (others => '0');
  result_wr_addr_o <= result_wr_base_s + read_index_r;
  result_wr_data_o <= valid_bytes(rdata_data_i, read_bytes_r);

  read_size : process (clk_i) is
  begin
    if rising_edge(clk_i) then
      if exchange_state_r = read_result_data then
        -- Пока FIFO выдаёт данные, готовим число оставшихся байтов для маски последнего слова.
        read_bytes_r <= expected_bytes_r - (read_index_r & "000");
      end if;
    end if;
  end process read_size;

  -- Сброс асинхронный; в обычной работе регистры обновляются на фронте clk_i.
  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      exchange_state_r <= send_header;
      startup_done_r <= '0';
      parameter_phase_r <= '0';
      active_request_r <= EMPTY_REQUEST_C;
      active_header_r <= STARTUP_RESET_HEADER_C;
      payload_index_r <= (others => '0');
      expected_bytes_r <= (others => '0');
      remaining_words_r <= (others => '0');
      read_index_r <= (others => '0');
      hdr_wait_cycles_r <= (others => '0');
      wait_cycles_r <= (others => '0');
      error_code_r <= FSM_RESULT_SUCCESS_C;
      nand_status_r <= (others => '0');
      status_phase_r <= '0';
      page_open_r <= '0';
      recovery_r <= normal;
      source_sync_r <= '0';
      exchange_bank_r <= '0';
    elsif rising_edge(clk_i) then
      exchange_state_r <= exchange_state_nr;
      startup_done_r <= startup_done_nr;
      parameter_phase_r <= parameter_phase_nr;
      active_request_r <= active_request_nr;
      active_header_r <= active_header_nr;
      payload_index_r <= payload_index_nr;
      expected_bytes_r <= expected_bytes_nr;
      remaining_words_r <= remaining_words_nr;
      read_index_r <= read_index_nr;
      hdr_wait_cycles_r <= hdr_wait_cycles_nr;
      wait_cycles_r <= wait_cycles_nr;
      error_code_r <= error_code_nr;
      nand_status_r <= nand_status_nr;
      status_phase_r <= status_phase_nr;
      page_open_r <= page_open_nr;
      recovery_r <= recovery_nr;
      source_sync_r <= source_sync_nr;
      exchange_bank_r <= exchange_bank_nr;
    end if;
  end process registers;

  -- Комбинационная логика готовит следующие значения для регистров.
  actions : process (all) is
  begin
    -- Без выполненного условия регистры и состояние сохраняют прежние значения.
    exchange_state_nr <= exchange_state_r;
    startup_done_nr <= startup_done_r;
    parameter_phase_nr <= parameter_phase_r;
    active_request_nr <= active_request_r;
    active_header_nr <= active_header_r;
    payload_index_nr <= payload_index_r;
    expected_bytes_nr <= expected_bytes_r;
    remaining_words_nr <= remaining_words_r;
    read_index_nr <= read_index_r;
    hdr_wait_cycles_nr <= hdr_wait_cycles_r;
    wait_cycles_nr <= wait_cycles_r;
    error_code_nr <= error_code_r;
    nand_status_nr <= nand_status_r;
    status_phase_nr <= status_phase_r;
    page_open_nr <= page_open_r;
    recovery_nr <= recovery_r;
    source_sync_nr <= source_sync_r;
    exchange_bank_nr <= exchange_bank_r;

    -- Синхронная RAM: при остановке оставляем адрес текущего слова.
    payload_rd_addr_o <= (others => '0');
    if exchange_state_r = send_payload and payload_index_r < payload_words_i then
      payload_rd_addr_o <= payload_index_r(payload_rd_addr_o'range);
      if payload_in_wr_en_o = '1' and next_payload_index_s < payload_words_i then
        payload_rd_addr_o <= next_payload_index_s(payload_rd_addr_o'range);
      end if;
    end if;

    case exchange_state_r is
      when wait_request =>
        -- Захватываем запрос; при ошибке сразу готовим результат без обращения к PHY.
        if request_valid_i = '1' then
          active_request_nr <= request_i;
          active_header_nr <= header_i;
          payload_index_nr <= (others => '0');
          status_phase_nr <= '0';
          nand_status_nr <= (others => '0');
          error_code_nr <= dispatch_error_s;
          expected_bytes_nr <= (others => '0');
          if is_read_command(request_i.command) then
            expected_bytes_nr <= request_i.length(expected_bytes_nr'range);
          end if;
          if dispatch_error_s /= FSM_RESULT_SUCCESS_C then
            exchange_state_nr <= result_ready;
          else
            if payload_words_i = 0 then
              exchange_state_nr <= send_header;
            else
              exchange_state_nr <= send_payload;
            end if;
          end if;
        end if;

      -- Только после приёма последнего слова разрешаем заголовок.
      when send_payload =>
        if payload_in_wr_en_o = '1' then
          if next_payload_index_s = payload_words_i then
            exchange_state_nr <= send_header;
          else
            payload_index_nr <= next_payload_index_s(payload_index_nr'range);
          end if;
        end if;

      when send_header =>
        -- После записи дескриптора начинаем ограниченное по времени ожидание PHY.
        if hdr_in_wr_en_o = '1' then
          hdr_wait_cycles_nr <= (others => '0');
          exchange_state_nr <= wait_completion;
        end if;

      when wait_completion =>
        if hdr_out_rd_en_o = '1' then
          exchange_state_nr <= capture_completion;
        elsif hdr_wait_cycles_r = HDR_OUT_WAIT_CYCLES_G - 1 then
          error_code_nr <= FSM_ERR_HDR_OUT_TIMEOUT_C;
          exchange_state_nr <= finish_command;
        else
          hdr_wait_cycles_nr <= hdr_wait_cycles_r + 1;
        end if;

      when capture_completion =>
        -- FIFO обновила выход после фронта принятого запроса чтения.
        remaining_words_nr <= words(byte_count_s, remaining_words_nr'length);
        read_index_nr <= (others => '0');
        wait_cycles_nr <= (others => '0');
        if completion_s.id /= active_request_r.id or
           hdr_out_data_i(63 downto 33) /= (63 downto 33 => '0') then
          error_code_nr <= FSM_ERR_PHY_CONTRACT_C;
        elsif completion_s.status = '1' then
          error_code_nr <= FSM_ERR_PHY_TIMEOUT_C;
        elsif byte_count_s /= expected_bytes_r then
          error_code_nr <= FSM_ERR_PHY_CONTRACT_C;
        end if;
        if byte_count_s = 0 then
          exchange_state_nr <= finish_command;
        else
          exchange_state_nr <= read_result_data;
        end if;

      when read_result_data =>
        -- Вычитываем объявленные слова и при ошибке заголовка.
        -- Приём слова на предельном такте имеет приоритет над истечением ожидания.
        if rdata_rd_en_o = '1' then
          exchange_state_nr <= capture_result_data;
        elsif wait_cycles_r = RDATA_WAIT_CYCLES_G - 1 then
          error_code_nr <= FSM_ERR_PHY_CONTRACT_C;
          exchange_state_nr <= finish_command;
        else
          wait_cycles_nr <= wait_cycles_r + 1;
        end if;

      when capture_result_data =>
        remaining_words_nr <= remaining_words_r - 1;
        wait_cycles_nr <= (others => '0');
        if error_code_r = FSM_RESULT_SUCCESS_C then
          if status_phase_r = '1' or active_request_r.command = ONFI_READ_STATUS then
            nand_status_nr <= rdata_data_i(7 downto 0);
          elsif remaining_words_r > 1 then
            read_index_nr <= read_index_r + 1;
          end if;
        end if;
        if remaining_words_r = 1 then
          exchange_state_nr <= finish_command;
        else
          exchange_state_nr <= read_result_data;
        end if;

      when finish_command =>
        -- Завершаем стартовый Reset, обрабатываем ошибки либо результат команды.
        if startup_done_r = '0' then
          if error_code_r /= FSM_RESULT_SUCCESS_C then
            exchange_state_nr <= startup_failed;
          elsif ENABLE_READ_PARAM_PAGE_G and parameter_phase_r = '0' then
            parameter_phase_nr <= '1';
            active_header_nr <= STARTUP_PARAMETER_HEADER_C;
            expected_bytes_nr <= conv_std_logic_vector(768, expected_bytes_nr'length);
            exchange_state_nr <= send_header;
          elsif not ENABLE_READ_PARAM_PAGE_G or parameter_valid_s = '1' then
            startup_done_nr <= '1';
            exchange_state_nr <= wait_request;
          else
            exchange_state_nr <= startup_failed;
          end if;
        elsif error_code_r /= FSM_RESULT_SUCCESS_C then
          page_open_nr <= '0';
          if error_code_r = FSM_ERR_PHY_TIMEOUT_C then
            recovery_nr <= reset_required;
          else
            recovery_nr <= restart_required;
          end if;
          exchange_state_nr <= result_ready;
        elsif status_phase_r = '1' then
          if nand_status_r(6) = '0' then
            error_code_nr <= FSM_ERR_NAND_NOT_RDY_C;
            recovery_nr <= reset_required;
          elsif nand_status_r(0) = '1' then
            error_code_nr <= FSM_ERR_NAND_FAIL_C;
          end if;
          exchange_state_nr <= result_ready;
        elsif active_request_r.command = ONFI_PAGE_PROGRAM or active_request_r.command = ONFI_BLOCK_ERASE then
          -- Внутренний Read Status сохраняет ID исходного запроса и возвращает один байт.
          page_open_nr <= '0';
          active_header_nr <= phy_header(active_request_r.id, ONFI_READ_STATUS, 0, 0, 1);
          expected_bytes_nr <= conv_std_logic_vector(1, expected_bytes_nr'length);
          status_phase_nr <= '1';
          exchange_state_nr <= send_header;
        else
          page_open_nr <= '0';
          if active_request_r.command = ONFI_READ or active_request_r.command = ONFI_CHANGE_READ_COLUMN then
            page_open_nr <= '1';
          elsif active_request_r.command = ONFI_RESET then
            recovery_nr <= normal;
            source_sync_nr <= '0';
          elsif active_request_r.command = ONFI_SET_FEATURES then
            source_sync_nr <= '1';
          end if;
          exchange_state_nr <= result_ready;
        end if;

      when result_ready =>
        -- После передачи результата переключаем банк для следующего чтения.
        if result_ready_i = '1' then
          exchange_bank_nr <= not exchange_bank_r;
          exchange_state_nr <= wait_request;
        end if;

      when startup_failed =>
        -- null означает отсутствие действий: повтор возможен после общего сброса.
        null;
    end case;
  end process actions;
end architecture rtl;
