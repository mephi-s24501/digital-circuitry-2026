library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;


-- Master собирает ответ из трёх FIFO и отправляет его по Avalon-ST.
-- FIFO заголовков выдаёт корректные заголовки, FIFO ошибок — заголовки
-- пакетов с ошибками. FIFO данных содержит только корректную нагрузку.
-- Все FIFO работают в режиме show-ahead. Слово видно до запроса чтения.
--
-- Арифметика и сравнения std_logic_vector выполняются стандартными
-- операторами из ieee.std_logic_unsigned, типы берутся из std_logic_arith.
entity avalon_stream_master is
    port (
        -- Сброс действует асинхронно при нуле.
        clk_i   : in std_logic;
        rst_ni : in std_logic;

        -- Очередь корректных заголовков.
        hdr_fifo_data_i  : in  std_logic_vector(63 downto 0);
        hdr_fifo_empty_i : in  std_logic;
        hdr_fifo_full_i  : in  std_logic;
        hdr_fifo_count_i : in  std_logic_vector(10 downto 0);
        hdr_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от slave.
        err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        err_fifo_empty_i : in  std_logic;
        err_fifo_full_i  : in  std_logic;
        err_fifo_count_i : in  std_logic_vector(10 downto 0);
        err_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от FSM (ошибка ONFI PHY).
        fsm_err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        fsm_err_fifo_empty_i : in  std_logic;
        fsm_err_fifo_full_i  : in  std_logic;
        fsm_err_fifo_count_i : in  std_logic_vector(10 downto 0);
        fsm_err_fifo_rd_en_o : out std_logic;

        -- Очередь полезных данных корректных пакетов.
        data_fifo_data_i  : in  std_logic_vector(63 downto 0);
        data_fifo_empty_i : in  std_logic;
        data_fifo_full_i  : in  std_logic;
        data_fifo_count_i : in  std_logic_vector(10 downto 0);
        data_fifo_rd_en_o : out std_logic;

        -- Слово принимается на фронте такта, когда Valid и Ready равны 1.
        -- SOP и EOP отмечают границы пакета. Empty считает пустые байтовые места.
        AvlSTM_Dout_o  : out std_logic_vector(63 downto 0);
        AvlSTM_Valid_o : out std_logic;
        AvlSTM_Ready_i : in  std_logic;
        AvlSTM_SOP_o   : out std_logic;
        AvlSTM_EOP_o   : out std_logic;
        AvlSTM_Empty_o : out std_logic_vector(2 downto 0)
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
    signal state_MASTER_STATE : state_type;

    -- Для чтения заголовка нужны оба слова: WORD 0 и WORD 1.
    constant HEADER_WORDS_MIN_C : std_logic_vector(10 downto 0) := "00000000010";

    -- Сохраняем заголовок и сведения о текущем ответе.
    signal word_0_reg         : std_logic_vector(63 downto 0);
    signal word_1_reg         : std_logic_vector(63 downto 0);
    alias word_1_first_mask   : std_logic_vector(7 downto 0) is word_1_reg(23 downto 16);
    alias word_1_last_mask    : std_logic_vector(7 downto 0) is word_1_reg(31 downto 24);
    signal payload_words_cnt  : std_logic_vector(7 downto 0);
    -- Этот счётчик уменьшается после каждого чтения данных из FIFO.
    signal words_left_cnt     : std_logic_vector(7 downto 0);
    -- Номер читаемого слова заголовка: 0 — WORD 0, 1 — WORD 1.
    signal hdr_word_cnt       : std_logic_vector(1 downto 0);
    -- Место последнего полезного байта: 0 — [7:0], 7 — [63:56].
    signal last_byte_lane_reg : std_logic_vector(2 downto 0);
    -- Источник текущего заголовка:
    -- 00 — FIFO корректных заголовков, 01 — FIFO ошибок от slave,
    -- 11 — FIFO ошибок от FSM. Бит 0 означает ошибку, бит 1 — источник FSM.
    constant HEADER_SRC_OK_C        : std_logic_vector(1 downto 0) := "00";
    constant HEADER_SRC_SLAVE_ERR_C : std_logic_vector(1 downto 0) := "01";
    constant HEADER_SRC_FSM_ERR_C   : std_logic_vector(1 downto 0) := "11";
    signal header_src_reg : std_logic_vector(1 downto 0);
    -- Эти имена используются в FSM и на временных диаграммах.
    alias from_error_fifo_reg     : std_logic is header_src_reg(0);
    alias from_fsm_error_fifo_reg : std_logic is header_src_reg(1);

    -- Одно слово и его признаки хранятся здесь до приёма получателем.
    signal data_reg  : std_logic_vector(63 downto 0);
    signal valid_reg : std_logic;
    signal sop_reg   : std_logic;
    signal eop_reg   : std_logic;
    signal empty_reg : std_logic_vector(2 downto 0);

    -- Общие условия чтения и рукопожатия. Остальные проверки записаны
    -- непосредственно в процессах, чтобы не плодить одноразовые сигналы.
    signal header_read_cmb : std_logic;
    signal data_read_cmb   : std_logic;
    signal output_free_cmb : std_logic;
    signal header_data_cmb : std_logic_vector(63 downto 0);

    alias header_length_cmb : std_logic_vector(9 downto 0) is header_data_cmb(33 downto 24);

    -- Число 64-битных слов для длины в байтах: (length + 7) / 8.
    -- Сложение и деление на 8 (сдвиг) выполняет std_logic_unsigned.
    function length_to_words(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable sum_val      : std_logic_vector(10 downto 0);
        variable extended_val : std_logic_vector(10 downto 0);
    begin
        extended_val := (others => '0');
        extended_val(9 downto 0) := length_bytes;

        sum_val := extended_val + 7;

        return sum_val(10 downto 3);
    end function length_to_words;

    -- Номер последнего байта в слове: (length - 1) mod 8.
    function last_byte_lane(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable decremented_val : std_logic_vector(9 downto 0);
    begin
        decremented_val := length_bytes - 1;

        return decremented_val(2 downto 0);
    end function last_byte_lane;

    -- Наложение LAST_MASK на выбранный байт 64-битного слова.
    function mask_last_byte(
        value : std_logic_vector(63 downto 0);
        lane  : std_logic_vector(2 downto 0);
        mask  : std_logic_vector(7 downto 0)
    ) return std_logic_vector is
        variable result_val : std_logic_vector(63 downto 0);
    begin
        result_val := value;

        if lane = "000" then
            result_val(7 downto 0) := value(7 downto 0) and mask;
        elsif lane = "001" then
            result_val(15 downto 8) := value(15 downto 8) and mask;
        elsif lane = "010" then
            result_val(23 downto 16) := value(23 downto 16) and mask;
        elsif lane = "011" then
            result_val(31 downto 24) := value(31 downto 24) and mask;
        elsif lane = "100" then
            result_val(39 downto 32) := value(39 downto 32) and mask;
        elsif lane = "101" then
            result_val(47 downto 40) := value(47 downto 40) and mask;
        elsif lane = "110" then
            result_val(55 downto 48) := value(55 downto 48) and mask;
        else
            result_val(63 downto 56) := value(63 downto 56) and mask;
        end if;

        return result_val;
    end function mask_last_byte;

begin
    -- Соединяем внутренние сигналы с выходами модуля.
    -- Читаем только ту очередь заголовков, из которой взят текущий пакет.
    hdr_fifo_rd_en_o     <= header_read_cmb and not from_error_fifo_reg;
    err_fifo_rd_en_o     <= header_read_cmb and from_error_fifo_reg and
                            not from_fsm_error_fifo_reg;
    fsm_err_fifo_rd_en_o <= header_read_cmb and from_fsm_error_fifo_reg;
    data_fifo_rd_en_o    <= data_read_cmb;
    AvlSTM_Dout_o          <= data_reg;
    AvlSTM_Valid_o         <= valid_reg;
    AvlSTM_SOP_o           <= sop_reg;
    AvlSTM_EOP_o           <= eop_reg;
    AvlSTM_Empty_o         <= empty_reg;

    -- Флаги full сохранены в интерфейсе. Они нужны стороне записи FIFO.
    -- Полную очередь можно читать, поэтому full не блокирует чтение.

    -- Данные выбранной очереди заголовков. Это мультиплексор, а не условие:
    -- результат нужен сразу в процессах захвата WORD 0 и WORD 1.
    header_data_cmb <= fsm_err_fifo_data_i when from_fsm_error_fifo_reg = '1'
                       else err_fifo_data_i when from_error_fifo_reg = '1'
                       else hdr_fifo_data_i;

    -- Читаем заголовок, когда выбранная очередь не пуста.
    header_read_cmb <= '1'
        when state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
             ((from_fsm_error_fifo_reg = '1' and fsm_err_fifo_empty_i = '0') or
              (from_fsm_error_fifo_reg = '0' and from_error_fifo_reg = '1' and
               err_fifo_empty_i = '0') or
              (from_error_fifo_reg = '0' and hdr_fifo_empty_i = '0'))
        else '0';

    -- Регистр можно заполнить, когда он пуст или старое слово примут.
    output_free_cmb <= not valid_reg or AvlSTM_Ready_i;

    -- Читаем данные, только если сейчас их выдаём и можем сохранить слово.
    data_read_cmb <= '1'
        when state_MASTER_STATE = SEND_DATA_MASTER_STATE and
             data_fifo_empty_i = '0' and output_free_cmb = '1'
        else '0';

    -- Процесс 1. Конечный автомат.
    -- Здесь присваивается только state_MASTER_STATE: так RTL Viewer
    -- распознаёт блок как конечный автомат. Остальные регистры — в процессах 2.x и 3.x.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            state_MASTER_STATE <= IDLE_MASTER_STATE;
        elsif rising_edge(clk_i) then
            case state_MASTER_STATE is
                when IDLE_MASTER_STATE =>
                    -- Ждём два слова заголовка в любой из трёх очередей.
                    -- Приоритет: корректные, затем ошибки от slave,
                    -- затем ошибки от FSM.
                    if hdr_fifo_empty_i = '0' and
                       hdr_fifo_count_i >= HEADER_WORDS_MIN_C then
                        state_MASTER_STATE <= READ_HEADERS_MASTER_STATE;
                    elsif err_fifo_empty_i = '0' and
                          err_fifo_count_i >= HEADER_WORDS_MIN_C then
                        state_MASTER_STATE <= READ_HEADERS_MASTER_STATE;
                    elsif fsm_err_fifo_empty_i = '0' and
                          fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                        state_MASTER_STATE <= READ_HEADERS_MASTER_STATE;
                    end if;

                when READ_HEADERS_MASTER_STATE =>
                    if header_read_cmb = '1' and hdr_word_cnt = "01" then
                        -- Для пакета из FIFO ошибок нагрузку не читаем и не ждём:
                        -- отправляем только его заголовок.
                        if from_error_fifo_reg = '1' or
                           payload_words_cnt = 0 then
                            state_MASTER_STATE <= SEND_WORD_0_MASTER_STATE;
                        else
                            state_MASTER_STATE <= WAIT_DATA_MASTER_STATE;
                        end if;
                    end if;

                when WAIT_DATA_MASTER_STATE =>
                    -- count может включать слова следующего ответа, поэтому
                    -- сравниваем через >=. Ждём всю нагрузку текущего пакета.
                    if data_fifo_empty_i = '0' and
                       data_fifo_count_i >= ("000" & payload_words_cnt) then
                        state_MASTER_STATE <= SEND_WORD_0_MASTER_STATE;
                    end if;

                when SEND_WORD_0_MASTER_STATE =>
                    if output_free_cmb = '1' then
                        state_MASTER_STATE <= SEND_WORD_1_MASTER_STATE;
                    end if;

                when SEND_WORD_1_MASTER_STATE =>
                    if output_free_cmb = '1' then
                        if from_error_fifo_reg = '1' or
                           payload_words_cnt = 0 then
                            state_MASTER_STATE <= FINISH_PACKET_MASTER_STATE;
                        else
                            state_MASTER_STATE <= SEND_DATA_MASTER_STATE;
                        end if;
                    end if;

                when SEND_DATA_MASTER_STATE =>
                    -- Последнее слово забирается из FIFO в выходной регистр.
                    if data_read_cmb = '1' and words_left_cnt = "00000001" then
                        state_MASTER_STATE <= FINISH_PACKET_MASTER_STATE;
                    end if;

                when FINISH_PACKET_MASTER_STATE =>
                    -- Ждём, пока получатель заберёт последнее слово.
                    if valid_reg = '1' and AvlSTM_Ready_i = '1' then
                        state_MASTER_STATE <= IDLE_MASTER_STATE;
                    end if;
            end case;
        end if;
    end process;


    -- Процесс 2.1. Номер читаемого слова заголовка.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            hdr_word_cnt <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = IDLE_MASTER_STATE then
                hdr_word_cnt <= (others => '0');

            elsif state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
                  header_read_cmb = '1' then
                if hdr_word_cnt = "00" then
                    -- Прочитано WORD 0, следующим тактом читаем WORD 1.
                    hdr_word_cnt <= "01";
                else
                    hdr_word_cnt <= "00";
                end if;
            end if;
        end if;
    end process;


    -- Процесс 2.2. Запоминание очереди, из которой взят текущий пакет.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            header_src_reg <= HEADER_SRC_OK_C;
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = IDLE_MASTER_STATE then
                if hdr_fifo_empty_i = '0' and
                   hdr_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_reg <= HEADER_SRC_OK_C;
                elsif err_fifo_empty_i = '0' and
                      err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_reg <= HEADER_SRC_SLAVE_ERR_C;
                elsif fsm_err_fifo_empty_i = '0' and
                      fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_reg <= HEADER_SRC_FSM_ERR_C;
                end if;
            end if;
        end if;
    end process;


    -- Процесс 2.3. Сохранение WORD 0.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_0_reg <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
               hdr_word_cnt = "00" and header_read_cmb = '1' then
                word_0_reg <= header_data_cmb;
            end if;
        end if;
    end process;


    -- Процесс 2.4. Сохранение WORD 1. Слово передаётся без изменений.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_1_reg <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
               hdr_word_cnt = "01" and header_read_cmb = '1' then
                word_1_reg <= header_data_cmb;
            end if;
        end if;
    end process;


    -- Процесс 2.5. Расчёт количества 64-битных слов полезной нагрузки.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            payload_words_cnt <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
               hdr_word_cnt = "00" and header_read_cmb = '1' then
                -- Длина в WORD 0 задана в байтах и лежит в [33:24].
                payload_words_cnt <= length_to_words(header_length_cmb);
            end if;
        end if;
    end process;


    -- Процесс 2.6. Учёт оставшихся слов полезной нагрузки.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            words_left_cnt <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
               hdr_word_cnt = "00" and header_read_cmb = '1' then
                words_left_cnt <= length_to_words(header_length_cmb);
            elsif state_MASTER_STATE = SEND_DATA_MASTER_STATE then
                if data_read_cmb = '1' then
                    words_left_cnt <= words_left_cnt - 1;
                end if;
            end if;
        end if;
    end process;


    -- Процесс 2.7. Определение позиции последнего полезного байта.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            last_byte_lane_reg <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_MASTER_STATE = READ_HEADERS_MASTER_STATE and
               hdr_word_cnt = "00" and header_read_cmb = '1' then
                if header_length_cmb /= 0 then
                    last_byte_lane_reg <= last_byte_lane(header_length_cmb);
                else
                    last_byte_lane_reg <= (others => '0');
                end if;
            end if;
        end if;
    end process;


    -- Процесс 3.1. Заполнение выходного регистра данных.
    process(clk_i, rst_ni)
        variable masked_data_val : std_logic_vector(63 downto 0);
    begin
        if rst_ni = '0' then
            data_reg <= (others => '0');
        elsif rising_edge(clk_i) then
            -- WORD 0 и WORD 1 передаются без масок.
            if output_free_cmb = '1' then
                if state_MASTER_STATE = SEND_WORD_0_MASTER_STATE then
                    data_reg <= word_0_reg;

                elsif state_MASTER_STATE = SEND_WORD_1_MASTER_STATE then
                    data_reg <= word_1_reg;
                end if;
            end if;

            -- Каждый if ниже присваивает только одну переменную или один сигнал.
            -- Исходное слово загружается один раз, чтобы маскирование всегда
            -- работало с определённым значением.
            masked_data_val := data_fifo_data_i;

            -- FIRST_MASK из WORD 1 [23:16] действует на первый байт.
            if words_left_cnt = payload_words_cnt then
                masked_data_val(7 downto 0) :=
                    masked_data_val(7 downto 0) and word_1_first_mask;
            end if;

            -- LAST_MASK из WORD 1 [31:24] действует на последний полезный байт.
            if words_left_cnt = "00000001" then
                masked_data_val := mask_last_byte(
                    masked_data_val,
                    last_byte_lane_reg,
                    word_1_last_mask
                );
            end if;

            if data_read_cmb = '1' then
                data_reg <= masked_data_val;
            end if;
        end if;
    end process;


    -- Процесс 3.2. Управление сигналом valid_reg.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            valid_reg <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb = '1' then
                valid_reg <= '0';

                if state_MASTER_STATE = SEND_WORD_0_MASTER_STATE then
                    valid_reg <= '1';

                elsif state_MASTER_STATE = SEND_WORD_1_MASTER_STATE then
                    valid_reg <= '1';

                elsif state_MASTER_STATE = SEND_DATA_MASTER_STATE then
                    if data_read_cmb = '1' then
                        valid_reg <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process;


    -- Процесс 3.3. Управление сигналом sop_reg.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            sop_reg <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb = '1' then
                sop_reg <= '0';

                if state_MASTER_STATE = SEND_WORD_0_MASTER_STATE then
                    sop_reg <= '1';
                end if;
            end if;
        end if;
    end process;


    -- Процесс 3.4. Управление сигналом eop_reg.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            eop_reg <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb = '1' then
                eop_reg <= '0';

                if state_MASTER_STATE = SEND_WORD_1_MASTER_STATE then
                    if payload_words_cnt = 0 or
                       from_error_fifo_reg = '1' then
                        eop_reg <= '1';
                    end if;

                elsif state_MASTER_STATE = SEND_DATA_MASTER_STATE then
                    if data_read_cmb = '1' then
                        if words_left_cnt = "00000001" then
                            eop_reg <= '1';
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;


    -- Процесс 3.5. Управление количеством пустых байтов empty_reg.
    process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            empty_reg <= (others => '0');
        elsif rising_edge(clk_i) then
            if output_free_cmb = '1' then
                empty_reg <= (others => '0');

                if state_MASTER_STATE = SEND_DATA_MASTER_STATE then
                    if data_read_cmb = '1' then
                        if words_left_cnt = "00000001" then
                            empty_reg <= not last_byte_lane_reg;
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
