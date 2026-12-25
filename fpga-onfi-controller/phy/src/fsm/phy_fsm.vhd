library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity PhyFsm is
  -- предел длины одного чтения из nand
  generic (
    MAX_READ_BYTES_G : integer range 1 to integer'high := 4096
  );
  port (
    clk_i : in std_logic;
    rst_ni : in std_logic;
    -- чтение заголовка команды из входной очереди
    hdr_in_data_i : in std_logic_vector(127 downto 0);
    hdr_in_empty_i : in std_logic;
    hdr_in_rd_en_o : out std_logic;

    -- запуск распаковки входных байтов и выдача байта команды
    payload_start_o : out std_logic;
    payload_count_o : out std_logic_vector(16 downto 0);
    cmd_data_o : out byte_t;
    cmd_data_valid_o : out std_logic;
    cmd_data_ready_i : in std_logic;

    -- обмен запросами и ответами с автоматом шинного цикла
    cycle_req_o : out onfi_cycle_req_t;
    cycle_rsp_i : in onfi_cycle_rsp_t;

    -- управление выгрузкой прочитанных байтов в очередь
    wr_flush_o : out std_logic;
    wr_flush_ack_i : in std_logic;
    wr_clear_o : out std_logic;
    wr_bytes_written_i : in std_logic_vector(15 downto 0);

    -- обмен сигналами с автоматом переключения режима
    mode_ss_i : in std_logic;
    mode_req_o : out onfi_mode_t;
    mode_req_valid_o : out std_logic;
    mode_done_i : in std_logic;

    -- запуск ожидания и получение признака готовности nand
    rb_arm_o : out std_logic;
    rb_start_o : out std_logic;
    rb_ready_i : in std_logic;
    rb_timeout_i : in std_logic;

    -- запись заголовка ответа в выходную очередь
    hdr_out_data_o : out std_logic_vector(63 downto 0);
    hdr_out_wr_en_o : out std_logic;
    hdr_out_full_i : in std_logic
  );
end entity;

architecture rtl of PhyFsm is

  -- пределы длины адреса данных и входной полезной нагрузки
  constant MAX_ADDRESS_BYTES_C : integer := 8;
  constant MAX_DATA_BYTES_C    : integer := 65535;
  constant MAX_PAYLOAD_BYTES_C : integer := MAX_DATA_BYTES_C;

  -- нулевые значения полей заголовка при сбросе
  constant EMPTY_HEADER_C : fsm_header_in_t := (
    id       => (others => '0'),
    cmd1     => (others => '0'),
    cmd2     => (others => '0'),
    cmd2_en  => '0',
    col_cnt  => (others => '0'),
    row_cnt  => (others => '0'),
    data_len => (others => '0'),
    addr     => (others => '0')
  );

  -- разрядность счётчиков байтов адреса данных и входного потока
  subtype address_byte_count_t is std_logic_vector(4 downto 0);
  subtype data_byte_count_t is std_logic_vector(15 downto 0);
  subtype payload_byte_count_t is std_logic_vector(16 downto 0);

  -- состояния основного автомата транзакции
  type fsm_t is (
    ST_IDLE,
    ST_CAPTURE_HEADER,
    ST_DECODE_HEADER,
    ST_START_PAYLOAD,
    ST_FIRST_COMMAND,
    ST_ADDRESS,
    ST_AFTER_ADDRESS,
    ST_WRITE_DATA,
    ST_SECOND_COMMAND,
    ST_AFTER_COMMAND,
    ST_START_RB_WAIT,
    ST_WAIT_RB,
    ST_TIMING_DELAY,
    ST_READ_DATA,
    ST_FLUSH_PAYLOAD,
    ST_WRITE_HEADER,
    ST_WAIT_MODE,
    ST_RUN_CYCLE
  );
  -- текущее состояние и точки продолжения после ожидания
  signal state_r              : fsm_t;
  signal cycle_resume_state_r : fsm_t;
  signal delay_resume_state_r : fsm_t;
  signal mode_resume_state_r  : fsm_t;

  -- захваченный заголовок и параметры текущей транзакции
  signal raw_header_r               : std_logic_vector(127 downto 0) := (others => '0');
  signal header_r                   : fsm_header_in_t;
  signal command_r                  : onfi_command_t;
  signal read_operation_flag_r           : std_logic;
  signal repeat_bytes_flag_r             : std_logic;
  signal insert_parameter_address_flag_r : std_logic;
  signal address_byte_count_r       : address_byte_count_t := (others => '0');
  signal data_byte_count_r          : data_byte_count_t := (others => '0');
  signal payload_byte_count_r       : payload_byte_count_t := (others => '0');

  -- статус завершения и фактическая длина ответа
  signal transaction_status_flag_r  : std_logic;
  signal response_byte_count_r : data_byte_count_t := (others => '0');

  -- параметры запроса шинного цикла и байт опкода
  signal cycle_kind_r       : onfi_cycle_t;
  signal cycle_byte_count_r : data_byte_count_t := (others => '0');
  signal cycle_repeat_r     : std_logic;
  signal cmd_shift_sr_r        : std_logic_vector(63 downto 0) := (others => '0');
  signal cmd_valid_flag_r        : std_logic;
  signal cmd_bytes_left_count_r   : std_logic_vector(3 downto 0) := (others => '0');
  signal cmd_fire_s         : std_logic;
  signal cmd_clear_s        : std_logic;
  signal address_load_data_s : std_logic_vector(63 downto 0) := (others => '0');
  signal cycle_start_sent_flag_r : std_logic;

  -- счётчик межоперационной паузы и запрошенный режим nand
  signal delay_timer_count_r       : std_logic_vector(6 downto 0) := (others => '0');
  signal delay_timer_count_value_r : std_logic_vector(6 downto 0) := (others => '0');
  signal mode_request_r : onfi_mode_t;

  -- результаты разбора заголовка до фиксации в регистрах
  signal decoded_header_s                   : fsm_header_in_t;
  signal decoded_command_s                  : onfi_command_t;
  signal decoded_read_operation_s           : std_logic;
  signal decoded_repeat_bytes_s             : std_logic;
  signal decoded_insert_parameter_address_s : std_logic;
  signal decoded_address_byte_count_s       : address_byte_count_t := (others => '0');
  signal decoded_data_byte_count_s          : data_byte_count_t := (others => '0');
  signal decoded_payload_byte_count_s       : payload_byte_count_t := (others => '0');
  signal decoded_header_invalid_s           : std_logic;
  signal reset_to_async_s                    : std_logic;

  -- условия выбора этапа транзакции и запуска задержек
  signal busy_wait_required_s   : std_logic;
  signal read_data_requested_s  : std_logic;
  signal write_data_requested_s : std_logic;
  signal address_delay_start_s  : std_logic;
  signal command_read_delay_s   : std_logic;
  signal rb_ready_seen_s        : std_logic;
  signal post_read_delay_start_s : std_logic;
  signal delay_timer_load_cmb_s  : std_logic;
  signal delay_timer_done_s      : std_logic;

  -- условия запуска и завершения шинного цикла
  signal second_command_selected_s : std_logic;
  signal read_cycle_selected_s     : std_logic;
  signal cycle_start_s             : std_logic;
  signal cycle_complete_s          : std_logic;

begin

  -- декодируем заголовок и определяем длины адреса данных и входного потока
  decode_header : process (raw_header_r, rst_ni, mode_ss_i) is
    variable header_v                   : fsm_header_in_t;
    variable command_v                  : onfi_command_t;
    variable header_address_bytes_v     : integer range 0 to 30;
    variable cycle_address_bytes_v      : integer range 0 to MAX_ADDRESS_BYTES_C;
    variable data_bytes_v               : integer range 0 to MAX_DATA_BYTES_C;
    variable payload_bytes_v            : integer range 0 to MAX_PAYLOAD_BYTES_C;
    variable read_operation_v           : std_logic;
    variable insert_parameter_address_v : std_logic;
  begin
    if (rst_ni = '1') then
      header_v := vector_to_fsm_header_in(raw_header_r);
    else
      header_v := EMPTY_HEADER_C;
    end if;

    command_v := fsm_header_to_command(header_v);
    header_address_bytes_v := conv_integer(header_v.col_cnt) + conv_integer(header_v.row_cnt);
    data_bytes_v := conv_integer(header_v.data_len);

    -- адрес всегда берётся из хедера; в PAYLOAD_IN только данные записи
    if (is_read_command(command_v)) then
      read_operation_v := '1';
      payload_bytes_v  := 0;
    else
      read_operation_v := '0';
      payload_bytes_v  := data_bytes_v;
    end if;

    -- если адрес страницы параметров отсутствует то передаём нулевой байт адреса
    if (command_v = ONFI_READ_PARAMETER_PAGE and header_address_bytes_v = 0) then
      insert_parameter_address_v := '1';
      cycle_address_bytes_v      := 1;
    elsif (header_address_bytes_v <= MAX_ADDRESS_BYTES_C) then
      insert_parameter_address_v := '0';
      cycle_address_bytes_v      := header_address_bytes_v;
    else
      insert_parameter_address_v := '0';
      cycle_address_bytes_v      := 0;
    end if;

    decoded_header_s                   <= header_v;
    decoded_command_s                  <= command_v;
    decoded_read_operation_s           <= read_operation_v;
    decoded_insert_parameter_address_s <= insert_parameter_address_v;
    decoded_address_byte_count_s       <= conv_std_logic_vector(cycle_address_bytes_v, address_byte_count_t'length);
    decoded_data_byte_count_s          <= conv_std_logic_vector(data_bytes_v, data_byte_count_t'length);
    decoded_payload_byte_count_s       <= conv_std_logic_vector(payload_bytes_v, payload_byte_count_t'length);

    -- отклоняем чтение/команду с некорректной длиной чтения или адресом
    if ((read_operation_v = '1' and data_bytes_v > MAX_READ_BYTES_G) or
        header_address_bytes_v > MAX_ADDRESS_BYTES_C) then
      decoded_header_invalid_s <= '1';
    else
      decoded_header_invalid_s <= '0';
    end if;

    if (repeat_command(command_v)) then
      decoded_repeat_bytes_s <= '1';
    else
      decoded_repeat_bytes_s <= '0';
    end if;

    if (command_v = ONFI_RESET and mode_ss_i = '1') then
      reset_to_async_s <= '1';
    else
      reset_to_async_s <= '0';
    end if;
  end process decode_header;

  -- выбираем команды после которых нужно дождаться готовности nand
  with command_r select busy_wait_required_s <=
    '1' when ONFI_READ | ONFI_READ_COPYBACK | ONFI_READ_CACHE_RANDOM |
             ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_CACHE_END |
             ONFI_BLOCK_ERASE | ONFI_PAGE_PROGRAM | ONFI_PAGE_CACHE_PROGRAM |
             ONFI_COPYBACK_PROGRAM | ONFI_READ_PARAMETER_PAGE |
             ONFI_READ_UNIQUE_ID | ONFI_GET_FEATURES | ONFI_SET_FEATURES |
             ONFI_RESET | ONFI_RESET_SYNC,
    '0' when others;

  -- определяем нужные циклы данных и условия запуска задержек
  read_data_requested_s  <= '1' when (read_operation_flag_r = '1' and data_byte_count_r /= 0) else '0';
  write_data_requested_s <= '1' when (read_operation_flag_r = '0' and data_byte_count_r /= 0) else '0';
  address_delay_start_s <= '1' when (state_r = ST_AFTER_ADDRESS and
                                     (write_data_requested_s = '1' or command_r = ONFI_CHANGE_WRITE_COLUMN)) else '0';
  command_read_delay_s   <= '1' when (state_r = ST_AFTER_COMMAND and busy_wait_required_s = '0' and
                                      command_r /= ONFI_SET_FEATURES and read_data_requested_s = '1') else '0';
  rb_ready_seen_s    <= '1' when (state_r = ST_WAIT_RB and rb_ready_i = '1' and rb_timeout_i /= '1') else '0';
  delay_timer_load_cmb_s <= '1' when
      address_delay_start_s = '1' or
      command_read_delay_s = '1' or
      (rb_ready_seen_s = '1' and
       (command_r = ONFI_RESET or read_data_requested_s = '1')) or
      post_read_delay_start_s = '1'
    else '0';
  delay_timer_done_s <= '1' when (delay_timer_count_r = 0) else '0';

  -- согласуем одиночный запуск шинного цикла и фиксируем успешное чтение
  second_command_selected_s <= '1' when (state_r = ST_SECOND_COMMAND and header_r.cmd2_en = '1') else '0';
  read_cycle_selected_s     <= '1' when (state_r = ST_READ_DATA and data_byte_count_r /= 0) else '0';
  cycle_start_s    <= '1' when (state_r = ST_RUN_CYCLE and cycle_start_sent_flag_r = '0' and
                                cycle_rsp_i.ready = '1') else '0';
  cycle_complete_s <= '1' when (state_r = ST_RUN_CYCLE and cycle_start_sent_flag_r = '1' and
                                cycle_rsp_i.done = '1') else '0';
  post_read_delay_start_s <= '1' when (cycle_complete_s = '1' and cycle_kind_r = CYCLE_DOUT and
                                       cycle_rsp_i.error /= '1') else '0';

  -- формируем команды для очередей распаковщика упаковщика и вспомогательных автоматов
  hdr_in_rd_en_o  <= '1' when (state_r = ST_IDLE and hdr_in_empty_i = '0') else '0';
  payload_start_o <= '1' when (state_r = ST_START_PAYLOAD) else '0';
  payload_count_o <= payload_byte_count_r;
  cmd_data_o       <= cmd_shift_sr_r(7 downto 0); --проход по байтам
  cmd_data_valid_o <= cmd_valid_flag_r;
  cmd_fire_s       <= cmd_valid_flag_r and cmd_data_ready_i;
  cmd_clear_s      <= '1' when (state_r = ST_DECODE_HEADER or
                                state_r = ST_IDLE or
                                state_r = ST_FLUSH_PAYLOAD or
                                state_r = ST_WRITE_HEADER or
                                state_r = ST_WAIT_MODE) else '0';
  address_load_data_s <= (others => '0') when insert_parameter_address_flag_r = '1'
                         else header_r.addr;

  wr_clear_o <= '1' when (state_r = ST_DECODE_HEADER) else '0';
  wr_flush_o <= '1' when (state_r = ST_FLUSH_PAYLOAD) else '0';

  mode_req_o       <= mode_request_r;
  mode_req_valid_o <= '1' when (state_r = ST_WAIT_MODE) else '0';

  rb_arm_o   <= '1' when (state_r = ST_FIRST_COMMAND) else '0';
  rb_start_o <= '1' when (state_r = ST_START_RB_WAIT) else '0';

  hdr_out_wr_en_o <= '1' when (state_r = ST_WRITE_HEADER and hdr_out_full_i = '0') else '0';

  -- передаём параметры и импульс запуска шинного цикла
  cycle_req_o.kind     <= cycle_kind_r;
  cycle_req_o.start    <= cycle_start_s;
  cycle_req_o.len      <= cycle_byte_count_r;
  cycle_req_o.delay_ns <= (others => '0');
  cycle_req_o.repeat   <= cycle_repeat_r;

  -- упаковываем идентификатор статус и длину в слово ответа
  encode_response : process (header_r, transaction_status_flag_r, response_byte_count_r) is
    variable response_v : fsm_header_out_t;
  begin
    response_v.id       := header_r.id;
    response_v.status   := transaction_status_flag_r;
    response_v.byte_cnt := response_byte_count_r;
    hdr_out_data_o      <= fsm_header_to_vector(response_v);
  end process encode_response;

  -- выбираем следующий этап транзакции по текущему состоянию и входным сигналам
  phy_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_IDLE;
    elsif (rising_edge(clk_i)) then
      case state_r is
        -- читаем и разбираем входной заголовок
        when ST_IDLE =>
          if (hdr_in_empty_i = '0') then
            state_r <= ST_CAPTURE_HEADER;
          end if;

        when ST_CAPTURE_HEADER =>
          state_r <= ST_DECODE_HEADER;

        when ST_DECODE_HEADER =>
          if (decoded_header_invalid_s = '1') then
            state_r <= ST_FLUSH_PAYLOAD;
          elsif (reset_to_async_s = '1') then
            state_r <= ST_WAIT_MODE;
          else
            state_r <= ST_START_PAYLOAD;
          end if;

        -- запускаем распаковку и передаём команду адрес и данные записи
        when ST_START_PAYLOAD =>
          state_r <= ST_FIRST_COMMAND;

        when ST_FIRST_COMMAND | ST_ADDRESS | ST_WRITE_DATA =>
          state_r <= ST_RUN_CYCLE;

        when ST_SECOND_COMMAND =>
          if (second_command_selected_s = '1') then
            state_r <= ST_RUN_CYCLE;
          else
            state_r <= ST_AFTER_COMMAND;
          end if;

        when ST_AFTER_ADDRESS =>
          if (address_delay_start_s = '1') then
            state_r <= ST_TIMING_DELAY;
          else
            state_r <= ST_SECOND_COMMAND;
          end if;

        -- после передачи команд ждём nand начинаем чтение или завершаем операцию
        when ST_AFTER_COMMAND =>
          if (busy_wait_required_s = '1') then
            state_r <= ST_START_RB_WAIT;
          elsif (read_data_requested_s = '1') then
            state_r <= ST_TIMING_DELAY;
          else
            state_r <= ST_FLUSH_PAYLOAD;
          end if;

        when ST_START_RB_WAIT =>
          state_r <= ST_WAIT_RB;

        when ST_WAIT_RB =>
          if (rb_timeout_i = '1') then
            state_r <= ST_FLUSH_PAYLOAD;
          elsif (rb_ready_seen_s = '1') then
            if (command_r = ONFI_RESET or read_data_requested_s = '1') then
              state_r <= ST_TIMING_DELAY;
            elsif (command_r = ONFI_SET_FEATURES) then
              state_r <= ST_WAIT_MODE;
            else
              state_r <= ST_FLUSH_PAYLOAD;
            end if;
          end if;

        -- дожидаемся конца паузы и запускаем цикл чтения если нужны данные
        when ST_TIMING_DELAY =>
          if (delay_timer_done_s = '1') then
            state_r <= delay_resume_state_r;
          end if;

        when ST_READ_DATA =>
          if (read_cycle_selected_s = '1') then
            state_r <= ST_RUN_CYCLE;
          else
            state_r <= ST_FLUSH_PAYLOAD;
          end if;

        -- выгружаем хвост данных и отправляем ответ
        when ST_FLUSH_PAYLOAD =>
          if (wr_flush_ack_i = '1') then
            state_r <= ST_WRITE_HEADER;
          end if;

        when ST_WRITE_HEADER =>
          if (hdr_out_full_i = '0') then
            state_r <= ST_IDLE;
          end if;

        -- ждём завершения переключения режима
        when ST_WAIT_MODE =>
          if (mode_done_i = '1') then
            state_r <= mode_resume_state_r;
          end if;

        -- ждём завершения шинного цикла и обрабатываем его ошибку
        when ST_RUN_CYCLE =>
          if (cycle_complete_s = '1') then
            if (cycle_rsp_i.error = '1') then
              state_r <= ST_FLUSH_PAYLOAD;
            else
              state_r <= cycle_resume_state_r;
            end if;
          end if;
      end case;
    end if;
  end process phy_fsm;

  -- фиксируем полученное слово заголовка и вычисленные параметры команды
  header_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      raw_header_r               <= (others => '0');
      header_r                   <= EMPTY_HEADER_C;
      command_r                  <= ONFI_EMPTY;
      read_operation_flag_r           <= '0';
      repeat_bytes_flag_r             <= '0';
      insert_parameter_address_flag_r <= '0';
      address_byte_count_r       <= (others => '0');
      data_byte_count_r          <= (others => '0');
      payload_byte_count_r       <= (others => '0');
    elsif (rising_edge(clk_i)) then
      -- захватываем заголовок на следующем фронте после запроса слова из fifo
      if (state_r = ST_CAPTURE_HEADER) then
        raw_header_r <= hdr_in_data_i;
      end if;

      if (state_r = ST_DECODE_HEADER) then
        header_r                   <= decoded_header_s;
        command_r                  <= decoded_command_s;
        read_operation_flag_r           <= decoded_read_operation_s;
        repeat_bytes_flag_r             <= decoded_repeat_bytes_s;
        insert_parameter_address_flag_r <= decoded_insert_parameter_address_s;
        address_byte_count_r       <= decoded_address_byte_count_s;
        data_byte_count_r          <= decoded_data_byte_count_s;
        payload_byte_count_r       <= decoded_payload_byte_count_s;
      end if;
    end if;
  end process header_clock;

  -- фиксируем ошибки и число байтов после подтверждения выгрузки
  response_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      transaction_status_flag_r  <= '0';
      response_byte_count_r <= (others => '0');
    elsif (rising_edge(clk_i)) then
      if (state_r = ST_DECODE_HEADER) then
        transaction_status_flag_r <= decoded_header_invalid_s;
      elsif ((state_r = ST_WAIT_RB and rb_timeout_i = '1') or
             (cycle_complete_s = '1' and cycle_rsp_i.error = '1')) then
        transaction_status_flag_r <= '1';
      end if;

      if (state_r = ST_DECODE_HEADER) then
        response_byte_count_r <= (others => '0');
      elsif (state_r = ST_FLUSH_PAYLOAD and wr_flush_ack_i = '1') then
        response_byte_count_r <= wr_bytes_written_i;
      end if;
    end if;
  end process response_clock;

  -- подготавливаем тип длину байт и продолжение шинного цикла
  cycle_request_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      cycle_kind_r         <= CYCLE_IDLE;
      cycle_byte_count_r   <= (others => '0');
      cycle_repeat_r       <= '0';
      cycle_resume_state_r <= ST_IDLE;
    elsif (rising_edge(clk_i)) then
      -- выбираем командный адресный или информационный цикл
      if (state_r = ST_FIRST_COMMAND or second_command_selected_s = '1') then
        cycle_kind_r <= CYCLE_CMD;
      elsif (state_r = ST_ADDRESS) then
        cycle_kind_r <= CYCLE_ADDR;
      elsif (state_r = ST_WRITE_DATA) then
        cycle_kind_r <= CYCLE_DIN;
      elsif (read_cycle_selected_s = '1') then
        cycle_kind_r <= CYCLE_DOUT;
      end if;

      -- задаём число байтов для выбранного цикла
      if (state_r = ST_FIRST_COMMAND or second_command_selected_s = '1') then
        cycle_byte_count_r <= conv_std_logic_vector(1, cycle_byte_count_r'length);
      elsif (state_r = ST_ADDRESS) then
        cycle_byte_count_r <= conv_std_logic_vector(conv_integer(address_byte_count_r), cycle_byte_count_r'length);
      elsif (state_r = ST_WRITE_DATA or read_cycle_selected_s = '1') then
        cycle_byte_count_r <= data_byte_count_r;
      end if;

      -- разрешаем повтор байтов для отдельных циклов данных
      if (state_r = ST_WRITE_DATA or read_cycle_selected_s = '1') then
        cycle_repeat_r <= repeat_bytes_flag_r;
      elsif (state_r = ST_FIRST_COMMAND or second_command_selected_s = '1' or state_r = ST_ADDRESS) then
        cycle_repeat_r <= '0';
      end if;

      -- запоминаем состояние продолжения после успешного шинного цикла
      if (state_r = ST_FIRST_COMMAND) then
        if (address_byte_count_r /= 0) then
          cycle_resume_state_r <= ST_ADDRESS;
        else
          cycle_resume_state_r <= ST_AFTER_ADDRESS;
        end if;
      elsif (state_r = ST_ADDRESS) then
        cycle_resume_state_r <= ST_AFTER_ADDRESS;
      elsif (state_r = ST_WRITE_DATA) then
        cycle_resume_state_r <= ST_SECOND_COMMAND;
      elsif (second_command_selected_s = '1') then
        cycle_resume_state_r <= ST_AFTER_COMMAND;
      elsif (read_cycle_selected_s = '1') then
        cycle_resume_state_r <= ST_TIMING_DELAY;
      end if;
    end if;
  end process cycle_request_clock;

  -- передаём опкод и байты адреса из хедера через поток cmd_data
  cmd_stream_clock : process (clk_i, rst_ni) is
  begin
      -- обнуляем регистры потока при сбросе
    if (rst_ni = '0') then
      --64-битный сдвиговый регистр в младших 8 битах лежит байт который сейчас выставлен на выходе.
      cmd_shift_sr_r      <= (others => '0');
      --Признак того, что байт на выходе действителен.
      cmd_valid_flag_r      <= '0';
      --число байтов которые осталось передать включая текущий.
      cmd_bytes_left_count_r <= (others => '0');
    elsif rising_edge(clk_i) then

      -- загружаем команду или адрес в сдвиговый регистр
      if (cmd_clear_s = '0') then
        if (state_r = ST_FIRST_COMMAND) then
          cmd_shift_sr_r <= x"00000000000000" & header_r.cmd1;
        elsif (second_command_selected_s = '1') then
          cmd_shift_sr_r <= x"00000000000000" & header_r.cmd2;
        --автомат теперь проходится по адресу в хедере и передает его в цикловой автомат
        elsif (state_r = ST_ADDRESS) then
          cmd_shift_sr_r <= address_load_data_s; --header_r.addr
                -- после приёма байта выставляем следующий если он есть
        elsif (cmd_fire_s = '1' and cmd_bytes_left_count_r > 1) then
          --каждый разкогда цикловой автомат принял байт и остались ещё байты регистр сдвигается на 8 бит
          cmd_shift_sr_r <= (7 downto 0 => '0') & cmd_shift_sr_r(63 downto 8);
        end if;
      end if;

    -- выставляем valid при загрузке и снимаем после приёма последнего байта
      if (cmd_clear_s = '1') then
        cmd_valid_flag_r <= '0';
      elsif (state_r = ST_FIRST_COMMAND or
             second_command_selected_s = '1' or
             state_r = ST_ADDRESS) then
        cmd_valid_flag_r <= '1';
      elsif (cmd_fire_s = '1' and cmd_bytes_left_count_r <= 1) then
        cmd_valid_flag_r <= '0';
      end if;

        -- задаём длину команды или адреса и считаем оставшиеся байты
      if (cmd_clear_s = '1') then
        cmd_bytes_left_count_r <= (others => '0');
      elsif (state_r = ST_FIRST_COMMAND or
             second_command_selected_s = '1') then
        cmd_bytes_left_count_r <= conv_std_logic_vector(1, cmd_bytes_left_count_r'length);
      elsif (state_r = ST_ADDRESS) then
        cmd_bytes_left_count_r <= address_byte_count_r(3 downto 0);
      elsif (cmd_fire_s = '1') then
        if (cmd_bytes_left_count_r > 1) then
          cmd_bytes_left_count_r <= cmd_bytes_left_count_r - 1;
        else
          cmd_bytes_left_count_r <= (others => '0');
        end if;
      end if;
    end if;
  end process cmd_stream_clock;

  -- загружаем нужную межоперационную паузу и отсчитываем её в тактах
  delay_timer_clock : process (clk_i, rst_ni) is
    function max_cycles(l, r : integer) return integer is
    begin
      if (l > r) then
        return l;
      else
        return r;
      end if;
    end function max_cycles;

    -- перед выводом данных из nand выдерживаем обе задержки и выбираем большую
    constant READ_DELAY_CYCLES_C : integer :=
      max_cycles(T_RR_CYCLES_C, T_WHR_CYCLES_C);
  begin
    if (rst_ni = '0') then
      delay_timer_count_r       <= (others => '0');
      delay_timer_count_value_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (delay_timer_count_r = 0) then
        if (delay_timer_load_cmb_s = '1') then
          delay_timer_count_r <= delay_timer_count_value_r;
        end if;
      else
        delay_timer_count_r <= delay_timer_count_r - 1;
      end if;

      if (state_r = ST_RUN_CYCLE) then
        if (cycle_resume_state_r = ST_AFTER_ADDRESS) then
          if (command_r = ONFI_CHANGE_WRITE_COLUMN) then
            delay_timer_count_value_r <=
              conv_std_logic_vector(T_CCS_CYCLES_C - 1,
                                    delay_timer_count_value_r'length);
          else
            delay_timer_count_value_r <=
              conv_std_logic_vector(T_ADL_CYCLES_C - 1,
                                    delay_timer_count_value_r'length);
          end if;
        elsif (cycle_resume_state_r = ST_AFTER_COMMAND) then
          if (command_r = ONFI_CHANGE_READ_COLUMN) then
            delay_timer_count_value_r <=
              conv_std_logic_vector(T_CCS_CYCLES_C - 1,
                                    delay_timer_count_value_r'length);
          else
            delay_timer_count_value_r <=
              conv_std_logic_vector(READ_DELAY_CYCLES_C - 1,
                                    delay_timer_count_value_r'length);
          end if;
        elsif (cycle_resume_state_r = ST_TIMING_DELAY) then
          delay_timer_count_value_r <=
            conv_std_logic_vector(T_RHW_CYCLES_C - 1,
                                  delay_timer_count_value_r'length);
        else
          delay_timer_count_value_r <= (others => '0');
        end if;
      elsif (state_r = ST_SECOND_COMMAND) then
        if (command_r = ONFI_CHANGE_READ_COLUMN) then
          delay_timer_count_value_r <=
            conv_std_logic_vector(T_CCS_CYCLES_C - 1,
                                  delay_timer_count_value_r'length);
        else
          delay_timer_count_value_r <=
            conv_std_logic_vector(READ_DELAY_CYCLES_C - 1,
                                  delay_timer_count_value_r'length);
        end if;
      elsif (state_r = ST_START_RB_WAIT or state_r = ST_WAIT_RB) then
        if (command_r = ONFI_RESET) then
          delay_timer_count_value_r <=
            conv_std_logic_vector(T_ITC_CYCLES_C - 1,
                                  delay_timer_count_value_r'length);
        else
          delay_timer_count_value_r <=
            conv_std_logic_vector(READ_DELAY_CYCLES_C - 1,
                                  delay_timer_count_value_r'length);
        end if;
      else
        delay_timer_count_value_r <= (others => '0');
      end if;
    end if;
  end process delay_timer_clock;

  -- запоминаем следующую операцию после окончания паузы
  delay_resume_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      delay_resume_state_r <= ST_IDLE;
    elsif (rising_edge(clk_i)) then
      if (address_delay_start_s = '1') then
        if (write_data_requested_s = '1') then
          delay_resume_state_r <= ST_WRITE_DATA;
        else
          delay_resume_state_r <= ST_SECOND_COMMAND;
        end if;
      elsif ((rb_ready_seen_s = '1' and command_r = ONFI_RESET) or post_read_delay_start_s = '1') then
        delay_resume_state_r <= ST_FLUSH_PAYLOAD;
      elsif (command_read_delay_s = '1' or (rb_ready_seen_s = '1' and read_data_requested_s = '1')) then
        delay_resume_state_r <= ST_READ_DATA;
      end if;
    end if;
  end process delay_resume_clock;

  -- выбираем целевой режим nand и точку продолжения после его смены
  mode_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      mode_request_r      <= MODE_ASYNC;
      mode_resume_state_r <= ST_IDLE;
    elsif (rising_edge(clk_i)) then
      if (state_r = ST_DECODE_HEADER and reset_to_async_s = '1') then
        mode_request_r <= MODE_ASYNC;
      elsif (state_r = ST_AFTER_COMMAND and command_r = ONFI_SET_FEATURES) then
        mode_request_r <= MODE_SYNC;
      end if;

      if (state_r = ST_DECODE_HEADER and reset_to_async_s = '1') then
        mode_resume_state_r <= ST_START_PAYLOAD;
      elsif (state_r = ST_AFTER_COMMAND and command_r = ONFI_SET_FEATURES) then
        mode_resume_state_r <= ST_FLUSH_PAYLOAD;
      end if;
    end if;
  end process mode_clock;

  -- запоминаем запуск чтобы не выдавать повторный импульс до завершения цикла
  cycle_start_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      cycle_start_sent_flag_r <= '0';
    elsif (rising_edge(clk_i)) then
      if (state_r /= ST_RUN_CYCLE) then
        cycle_start_sent_flag_r <= '0';
      elsif (cycle_start_s = '1') then
        cycle_start_sent_flag_r <= '1';
      elsif (cycle_complete_s = '1') then
        cycle_start_sent_flag_r <= '0';
      end if;
    end if;
  end process cycle_start_clock;

end architecture;
