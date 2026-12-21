library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;


-- Master собирает ответ из трёх FIFO и отправляет его по Avalon-ST.
-- FIFO заголовков выдаёт корректные заголовки, FIFO ошибок — заголовки
-- пакетов с ошибками. FIFO данных содержит только корректную нагрузку.
-- Все FIFO работают в обычном режиме: слово появляется на выходе после
-- принятого запроса чтения (rd_en = 1) со следующего такта.

entity avalon_stream_master is
    generic (
        -- Ширина адреса заголовочных FIFO; ширина счётчиков равна
        -- HEADER_FIFO_ADDRESS_WIDTH_G + 1.
        HEADER_FIFO_ADDRESS_WIDTH_G : positive := 4;
        -- Ширина адреса FIFO данных; ширина счётчиков равна
        -- DATA_FIFO_ADDRESS_WIDTH_G + 1.
        DATA_FIFO_ADDRESS_WIDTH_G : positive := 4
    );
    port (
        -- Сброс действует асинхронно при нуле.
        clk_i   : in std_logic;
        rst_ni : in std_logic;

        -- Очередь корректных заголовков.
        hdr_fifo_data_i  : in  std_logic_vector(63 downto 0);
        hdr_fifo_empty_i : in  std_logic;
        hdr_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        hdr_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от slave.
        err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        err_fifo_empty_i : in  std_logic;
        err_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        err_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от FSM (ошибка ONFI PHY).
        fsm_err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        fsm_err_fifo_empty_i : in  std_logic;
        fsm_err_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        fsm_err_fifo_rd_en_o : out std_logic;

        -- Очередь полезных данных корректных пакетов.
        data_fifo_data_i  : in  std_logic_vector(63 downto 0);
        data_fifo_empty_i : in  std_logic;
        data_fifo_count_i : in  std_logic_vector(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
        data_fifo_rd_en_o : out std_logic;

        -- Слово принимается на фронте такта, когда Valid и Ready равны 1.
        -- SOP и EOP отмечают границы пакета.
        avlstm_dout_o  : out std_logic_vector(63 downto 0);
        avlstm_valid_o : out std_logic;
        avlstm_ready_i : in  std_logic;
        avlstm_sop_o   : out std_logic;
        avlstm_eop_o   : out std_logic
    );
end entity avalon_stream_master;

architecture rtl of avalon_stream_master is

    -- Этапы ожидания заголовка, чтения WORD 0/WORD 1, ожидания данных
    -- и выдачи ответа.
    type state_type is (
        IDLE_MASTER_STATE,
        READ_HEADERS_MASTER_STATE,
        WAIT_DATA_MASTER_STATE,
        SEND_WORD_0_MASTER_STATE,
        SEND_WORD_1_MASTER_STATE,
        SEND_DATA_MASTER_STATE,
        FINISH_PACKET_MASTER_STATE
    );
    signal state_master_state_r : state_type;

    -- Для чтения заголовка нужны оба слова: WORD 0 и WORD 1.
    constant HEADER_WORDS_MIN_C : std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0) :=
        (1 => '1', others => '0');

    -- Сохраняем заголовок и сведения о текущем ответе.
    signal word_0_r         : std_logic_vector(63 downto 0);
    signal word_1_r         : std_logic_vector(63 downto 0);
    alias word_1_first_mask   : std_logic_vector(7 downto 0) is word_1_r(23 downto 16);
    alias word_1_last_mask    : std_logic_vector(7 downto 0) is word_1_r(31 downto 24);
    signal payload_words_cnt_r  : std_logic_vector(7 downto 0);
    -- Этот счётчик уменьшается после захвата каждого слова данных.
    signal words_left_cnt_r     : std_logic_vector(7 downto 0);
    -- Номер читаемого слова заголовка: 0 — WORD 0, 1 — WORD 1.
    signal hdr_word_cnt_r       : std_logic_vector(1 downto 0);
    -- Место последнего полезного байта: 0 — [7:0], 7 — [63:56].
    signal last_byte_lane_r : std_logic_vector(2 downto 0);
    -- Источник текущего заголовка:
    -- 00 — FIFO корректных заголовков, 01 — FIFO ошибок от slave,
    -- 11 — FIFO ошибок от FSM. Бит 0 означает ошибку, бит 1 — источник FSM.
    constant HEADER_SRC_OK_C        : std_logic_vector(1 downto 0) := "00";
    constant HEADER_SRC_SLAVE_ERR_C : std_logic_vector(1 downto 0) := "01";
    constant HEADER_SRC_FSM_ERR_C   : std_logic_vector(1 downto 0) := "11";
    signal header_src_r : std_logic_vector(1 downto 0);
    -- Эти имена используются в FSM и на временных диаграммах.
    alias from_error_fifo_r     : std_logic is header_src_r(0);
    alias from_fsm_error_fifo_r : std_logic is header_src_r(1);

    -- Одно слово и его признаки хранятся здесь до приёма получателем.
    signal data_r  : std_logic_vector(63 downto 0);
    signal valid_r : std_logic;
    signal sop_r   : std_logic;
    signal eop_r   : std_logic;

    -- Запрошенное слово находится на выходе FIFO и ждёт захвата.
    signal hdr_read_pending_r  : std_logic;
    signal data_read_pending_r : std_logic;

    -- Общие условия чтения и рукопожатия
    signal header_available_cmb_s : std_logic;
    signal header_req_cmb_s       : std_logic;
    signal header_capture_cmb_s   : std_logic;
    signal data_req_cmb_s         : std_logic;
    signal data_capture_cmb_s     : std_logic;
    signal output_free_cmb_s      : std_logic;
    signal header_data_cmb_s      : std_logic_vector(63 downto 0);

    alias header_length_cmb : std_logic_vector(9 downto 0) is header_data_cmb_s(33 downto 24);

    -- Максимальная ширина для сравнения счётчика FIFO с восемью битами слов.
    function max_width(left_v : positive; right_v : positive) return positive is
    begin
        if left_v > right_v then
            return left_v;
        end if;
        return right_v;
    end function;

    constant COMPARE_WIDTH_C : positive :=
        max_width(DATA_FIFO_ADDRESS_WIDTH_G + 1, 8);

    -- Счётчик FIFO не меньше требуемого числа слов (8-битное значение).
    function count_at_least(
        count_v : std_logic_vector(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
        need_v  : std_logic_vector(7 downto 0)
    ) return boolean is
        variable count_ext_v : std_logic_vector(COMPARE_WIDTH_C - 1 downto 0);
        variable need_ext_v  : std_logic_vector(COMPARE_WIDTH_C - 1 downto 0);
    begin
        count_ext_v := (others => '0');
        need_ext_v := (others => '0');
        count_ext_v(DATA_FIFO_ADDRESS_WIDTH_G downto 0) := count_v;
        need_ext_v(7 downto 0) := need_v;
        return count_ext_v >= need_ext_v;
    end function;

    -- Число 64-битных слов для длины в байтах: (length + 7) / 8.
    function length_to_words(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable sum_v      : std_logic_vector(10 downto 0);
        variable extended_v : std_logic_vector(10 downto 0);
    begin
        extended_v := (others => '0');
        extended_v(9 downto 0) := length_bytes;

        sum_v := extended_v + 7;

        return sum_v(10 downto 3);
    end function length_to_words;

    -- Номер последнего байта в слове: (length - 1) mod 8.
    function last_byte_lane(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable decremented_v : std_logic_vector(9 downto 0);
    begin
        decremented_v := length_bytes - 1;

        return decremented_v(2 downto 0);
    end function last_byte_lane;

    -- Наложение LAST_MASK на выбранный байт 64-битного слова.
    function mask_last_byte(
        value : std_logic_vector(63 downto 0);
        lane  : std_logic_vector(2 downto 0);
        mask  : std_logic_vector(7 downto 0)
    ) return std_logic_vector is
        variable result_v : std_logic_vector(63 downto 0);
    begin
        result_v := value;

        if lane = "000" then
            result_v(7 downto 0) := value(7 downto 0) and mask;
        elsif lane = "001" then
            result_v(15 downto 8) := value(15 downto 8) and mask;
        elsif lane = "010" then
            result_v(23 downto 16) := value(23 downto 16) and mask;
        elsif lane = "011" then
            result_v(31 downto 24) := value(31 downto 24) and mask;
        elsif lane = "100" then
            result_v(39 downto 32) := value(39 downto 32) and mask;
        elsif lane = "101" then
            result_v(47 downto 40) := value(47 downto 40) and mask;
        elsif lane = "110" then
            result_v(55 downto 48) := value(55 downto 48) and mask;
        else
            result_v(63 downto 56) := value(63 downto 56) and mask;
        end if;

        return result_v;
    end function mask_last_byte;

begin
    -- Читаем только ту очередь заголовков, из которой взят текущий пакет.
    hdr_fifo_rd_en_o     <= header_req_cmb_s and not from_error_fifo_r;
    err_fifo_rd_en_o     <= header_req_cmb_s and from_error_fifo_r and
                            not from_fsm_error_fifo_r;
    fsm_err_fifo_rd_en_o <= header_req_cmb_s and from_fsm_error_fifo_r;
    data_fifo_rd_en_o    <= data_req_cmb_s;
    avlstm_dout_o          <= data_r;
    avlstm_valid_o         <= valid_r;
    avlstm_sop_o           <= sop_r;
    avlstm_eop_o           <= eop_r;

    -- Данные выбранной очереди заголовков. Это мультиплексор, а не условие:
    -- результат нужен сразу в процессах захвата WORD 0 и WORD 1.
    header_data_cmb_s <= fsm_err_fifo_data_i when from_fsm_error_fifo_r = '1'
                       else err_fifo_data_i when from_error_fifo_r = '1'
                       else hdr_fifo_data_i;

    -- Выбранная очередь заголовков не пуста.
    header_available_cmb_s <= '1'
        when (from_fsm_error_fifo_r = '1' and fsm_err_fifo_empty_i = '0') or
             (from_fsm_error_fifo_r = '0' and from_error_fifo_r = '1' and
              err_fifo_empty_i = '0') or
             (from_error_fifo_r = '0' and hdr_fifo_empty_i = '0')
        else '0';

    -- Запрос чтения заголовка. При захвате WORD 0 запрос WORD 1 может быть
    -- совмещён с ним, если очередь не пуста.
    header_req_cmb_s <= '1'
        when state_master_state_r = READ_HEADERS_MASTER_STATE and
             header_available_cmb_s = '1' and
             (hdr_read_pending_r = '0' or hdr_word_cnt_r = "00")
        else '0';

    -- Захват слова заголовка через такт после запроса.
    header_capture_cmb_s <= '1'
        when state_master_state_r = READ_HEADERS_MASTER_STATE and
             hdr_read_pending_r = '1'
        else '0';

    -- Регистр можно заполнить, когда он пуст или старое слово примут.
    output_free_cmb_s <= not valid_r or avlstm_ready_i;

    -- Запрос данных: первое слово запрашивается в SEND_WORD_1, чтобы к
    -- захвату WORD 1 в SEND_DATA оно уже было на выходе FIFO; остальные
    -- слова запрашиваются при захвате предыдущего. Последнее слово заранее
    -- не запрашивается.
    data_req_cmb_s <= '1'
        when data_fifo_empty_i = '0' and
             ((state_master_state_r = SEND_WORD_1_MASTER_STATE and
               output_free_cmb_s = '1' and from_error_fifo_r = '0' and
               payload_words_cnt_r /= "00000000") or
              (state_master_state_r = SEND_DATA_MASTER_STATE and
               output_free_cmb_s = '1' and
               (data_read_pending_r = '0' or
                words_left_cnt_r /= "00000001")))
        else '0';

    -- Захват слова данных, пришедшего на выход FIFO после запроса.
    data_capture_cmb_s <= '1'
        when state_master_state_r = SEND_DATA_MASTER_STATE and
             data_read_pending_r = '1' and output_free_cmb_s = '1'
        else '0';

    -- Процесс 1. Конечный автомат.
    fsm_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            state_master_state_r <= IDLE_MASTER_STATE;
        elsif rising_edge(clk_i) then
            case state_master_state_r is
                when IDLE_MASTER_STATE =>
                    -- Выбор и приоритет очереди задаются в процессе 2.2.
                    if hdr_fifo_count_i >= HEADER_WORDS_MIN_C or
                       err_fifo_count_i >= HEADER_WORDS_MIN_C or
                       fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                        state_master_state_r <= READ_HEADERS_MASTER_STATE;
                    end if;

                when READ_HEADERS_MASTER_STATE =>
                    if header_capture_cmb_s = '1' and hdr_word_cnt_r = "01" then
                        -- Для пакета из FIFO ошибок отправляем только его заголовок.
                        if from_error_fifo_r = '1' or
                           payload_words_cnt_r = 0 then
                            state_master_state_r <= SEND_WORD_0_MASTER_STATE;
                        else
                            state_master_state_r <= WAIT_DATA_MASTER_STATE;
                        end if;
                    end if;

                when WAIT_DATA_MASTER_STATE =>
                    -- count может включать слова следующего ответа, поэтому
                    -- сравниваем через >=. Ждём всю нагрузку текущего пакета.
                    if data_fifo_empty_i = '0' and
                       count_at_least(data_fifo_count_i, payload_words_cnt_r) then
                        state_master_state_r <= SEND_WORD_0_MASTER_STATE;
                    end if;

                when SEND_WORD_0_MASTER_STATE =>
                    if output_free_cmb_s = '1' then
                        state_master_state_r <= SEND_WORD_1_MASTER_STATE;
                    end if;

                when SEND_WORD_1_MASTER_STATE =>
                    if output_free_cmb_s = '1' then
                        if from_error_fifo_r = '1' or
                           payload_words_cnt_r = 0 then
                            state_master_state_r <= FINISH_PACKET_MASTER_STATE;
                        else
                            state_master_state_r <= SEND_DATA_MASTER_STATE;
                        end if;
                    end if;

                when SEND_DATA_MASTER_STATE =>
                    -- Последнее слово забирается из FIFO в выходной регистр.
                    if data_capture_cmb_s = '1' and
                       words_left_cnt_r = "00000001" then
                        state_master_state_r <= FINISH_PACKET_MASTER_STATE;
                    end if;

                when FINISH_PACKET_MASTER_STATE =>
                    -- Ждём, пока получатель заберёт последнее слово.
                    if valid_r = '1' and avlstm_ready_i = '1' then
                        state_master_state_r <= IDLE_MASTER_STATE;
                    end if;
            end case;
        end if;
    end process fsm_process;


    -- Процесс 2.1. Номер читаемого слова заголовка.
    header_word_index_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            hdr_word_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_master_state_r = READ_HEADERS_MASTER_STATE then
                if header_capture_cmb_s = '1' then
                    if hdr_word_cnt_r = "00" then
                        hdr_word_cnt_r <= "01";
                    else
                        hdr_word_cnt_r <= "00";
                    end if;
                end if;
            else
                hdr_word_cnt_r <= (others => '0');
            end if;
        end if;
    end process header_word_index_process;


    -- Процесс 2.1а. Ожидание захвата запрошенного слова заголовка.
    header_pending_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            hdr_read_pending_r <= '0';
        elsif rising_edge(clk_i) then
            if state_master_state_r /= READ_HEADERS_MASTER_STATE then
                hdr_read_pending_r <= '0';
            elsif header_req_cmb_s = '1' then
                hdr_read_pending_r <= '1';
            elsif header_capture_cmb_s = '1' then
                hdr_read_pending_r <= '0';
            end if;
        end if;
    end process header_pending_process;


    -- Процесс 2.2. Запоминание очереди, из которой взят текущий пакет.
    header_source_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            header_src_r <= HEADER_SRC_OK_C;
        elsif rising_edge(clk_i) then
            if state_master_state_r = IDLE_MASTER_STATE then
                if hdr_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_OK_C;
                elsif err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_SLAVE_ERR_C;
                elsif fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_FSM_ERR_C;
                end if;
            end if;
        end if;
    end process header_source_process;


    -- Процесс 2.3. Сохранение WORD 0.
    word_0_capture_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_0_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                word_0_r <= header_data_cmb_s;
            end if;
        end if;
    end process word_0_capture_process;


    -- Процесс 2.4. Сохранение WORD 1.
    word_1_capture_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_1_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "01" then
                word_1_r <= header_data_cmb_s;
            end if;
        end if;
    end process word_1_capture_process;


    -- Процесс 2.5. Расчёт количества 64-битных слов полезной нагрузки.
    payload_length_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            payload_words_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                -- Длина в WORD 0 задана в байтах и лежит в [33:24].
                payload_words_cnt_r <= length_to_words(header_length_cmb);
            end if;
        end if;
    end process payload_length_process;


    -- Процесс 2.6. Учёт оставшихся слов полезной нагрузки.
    payload_remaining_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            words_left_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                words_left_cnt_r <= length_to_words(header_length_cmb);
            elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                if data_capture_cmb_s = '1' then
                    words_left_cnt_r <= words_left_cnt_r - 1;
                end if;
            end if;
        end if;
    end process payload_remaining_process;


    -- Процесс 2.7. Определение позиции последнего полезного байта.
    last_byte_lane_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            last_byte_lane_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                if header_length_cmb /= 0 then
                    last_byte_lane_r <= last_byte_lane(header_length_cmb);
                else
                    last_byte_lane_r <= (others => '0');
                end if;
            end if;
        end if;
    end process last_byte_lane_process;


    -- Процесс 2.8. Ожидание захвата запрошенного слова данных.
    data_pending_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            data_read_pending_r <= '0';
        elsif rising_edge(clk_i) then
            if state_master_state_r = SEND_WORD_1_MASTER_STATE or
               state_master_state_r = SEND_DATA_MASTER_STATE then
                if data_req_cmb_s = '1' then
                    data_read_pending_r <= '1';
                elsif data_capture_cmb_s = '1' then
                    data_read_pending_r <= '0';
                end if;
            else
                data_read_pending_r <= '0';
            end if;
        end if;
    end process data_pending_process;


    -- Процесс 3.1. Заполнение выходного регистра данных.
    output_data_process: process(clk_i, rst_ni)
        variable masked_data_v : std_logic_vector(63 downto 0);
    begin
        if rst_ni = '0' then
            data_r <= (others => '0');
        elsif rising_edge(clk_i) then
            -- WORD 0 и WORD 1 передаются без масок.
            if output_free_cmb_s = '1' then
                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    data_r <= word_0_r;

                elsif state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    data_r <= word_1_r;
                end if;
            end if;

            masked_data_v := data_fifo_data_i;

            -- FIRST_MASK из WORD 1 [23:16] действует на первый байт.
            if words_left_cnt_r = payload_words_cnt_r then
                masked_data_v(7 downto 0) :=
                    masked_data_v(7 downto 0) and word_1_first_mask;
            end if;

            -- LAST_MASK из WORD 1 [31:24] действует на последний полезный байт.
            if words_left_cnt_r = "00000001" then
                masked_data_v := mask_last_byte(
                    masked_data_v,
                    last_byte_lane_r,
                    word_1_last_mask
                );
            end if;

            if data_capture_cmb_s = '1' then
                data_r <= masked_data_v;
            end if;
        end if;
    end process output_data_process;


    -- Процесс 3.2. Управление сигналом valid_r.
    output_valid_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            valid_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                valid_r <= '0';

                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    valid_r <= '1';

                elsif state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    valid_r <= '1';

                elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                    if data_capture_cmb_s = '1' then
                        valid_r <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process output_valid_process;


    -- Процесс 3.3. Управление сигналом sop_r.
    output_sop_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            sop_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                sop_r <= '0';

                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    sop_r <= '1';
                end if;
            end if;
        end if;
    end process output_sop_process;


    -- Процесс 3.4. Управление сигналом eop_r.
    output_eop_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            eop_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                eop_r <= '0';

                if state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    if payload_words_cnt_r = 0 or
                       from_error_fifo_r = '1' then
                        eop_r <= '1';
                    end if;

                elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                    if data_capture_cmb_s = '1' then
                        if words_left_cnt_r = "00000001" then
                            eop_r <= '1';
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process output_eop_process;


end architecture rtl;
