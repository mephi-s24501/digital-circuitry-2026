library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity avalon_stream_master_tester is
    generic (
        HEADER_FIFO_ADDRESS_WIDTH_G : positive := 4;
        DATA_FIFO_ADDRESS_WIDTH_G   : positive := 4
    );
    port (
        clk_o             : out std_logic;
        rst_no           : out std_logic;

        hdr_fifo_data_o   : out std_logic_vector(63 downto 0);
        hdr_fifo_empty_o  : out std_logic;
        hdr_fifo_count_o  : out unsigned(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        hdr_fifo_rd_en_i  : in  std_logic;

        err_fifo_data_o   : out std_logic_vector(63 downto 0);
        err_fifo_empty_o  : out std_logic;
        err_fifo_count_o  : out unsigned(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        err_fifo_rd_en_i  : in  std_logic;

        fsm_err_fifo_data_o   : out std_logic_vector(63 downto 0);
        fsm_err_fifo_empty_o  : out std_logic;
        fsm_err_fifo_count_o  : out unsigned(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        fsm_err_fifo_rd_en_i  : in  std_logic;

        data_fifo_data_o  : out std_logic_vector(63 downto 0);
        data_fifo_empty_o : out std_logic;
        data_fifo_count_o : out unsigned(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
        data_fifo_rd_en_i : in  std_logic;

        st_data_i         : in  std_logic_vector(63 downto 0);
        st_valid_i        : in  std_logic;
        st_ready_o        : out std_logic;
        st_sop_i          : in  std_logic;
        st_eop_i          : in  std_logic
    );
end entity avalon_stream_master_tester;

architecture behavior of avalon_stream_master_tester is

    type word_array is array (natural range <>) of std_logic_vector(63 downto 0);
    type length_array is array (natural range <>) of natural;

    constant CLK_PERIOD_C   : time := 10 ns;
    constant STATUS_OK_C    : std_logic_vector(63 downto 0) := x"00000000FFFF4000";
    constant EXTRA_LENGTH_C : length_array := (2, 3, 4, 6, 7);

    constant HEADER_WORDS_C : word_array := (
        x"0000000000000102", x"00000000FFFF4000",      -- No payload.
        x"0000000009000201", x"00000000F81F0000",      -- 9 bytes.
        x"0000000001000301", x"00000000F03C0000",      -- Both masks on one byte.
        x"0000000005000401", x"000000000FFF0000",      -- Mask byte five.
        x"0000000008000501", x"00000000FFFF4000",
        x"0000000010000601", x"00000000FFFF4000",      -- 16 bytes.
        x"0000029400000801", x"00000001FFFF4000",      -- ERROR_CODE=0xA5 and reserved bit: passed as is.
        x"0000000002000901", x"00000000FFFF4000",
        x"0000000003000A01", x"00000000FFFF4000",
        x"0000000004000B01", x"00000000FFFF4000",
        x"0000000006000C01", x"00000000FFFF4000",
        x"0000000007000D01", x"00000000FFFF4000",
        x"0000000010000E01", x"00000000FFFF4000"       -- Reset during transfer.
    );

    constant ERROR_WORDS_C : word_array := (
        x"0000000008000F02", x"00000000FFFF4002"       -- Bad header from slave, 8 bytes.
    );

    constant FSM_ERROR_WORDS_C : word_array := (
        x"0000029410101003", x"00000000FFFF4003"       -- Bad header from FSM, 16 bytes, ERROR_CODE=0xA5.
    );

    constant DATA_WORDS_C : word_array := (
        x"080706050403A2FF", x"17161514131211FF",
        x"00000000000000FF", x"000000FE40302010",
        x"EFCDAB8967452301", x"7766554433221100",
        x"FFEEDDCCBBAA9988",
        x"0000000000000201", -- 2 байта
        x"0000000000030201", -- 3 байта
        x"0000000004030201", -- 4 байта
        x"0000060504030201", -- 6 байт
        x"0007060504030201", -- 7 байт
        x"8877665544332211", x"00FFEEDDCCBBAA99"
    );

    signal clk_internal_s : std_logic := '0';
    signal reset_n_r  : std_logic := '0';
    signal ready_r    : std_logic := '0';
    signal finished_r     : std_logic := '0';

    signal header_index_s : natural range 0 to HEADER_WORDS_C'length := 0;
    signal header_limit_s : natural range 0 to HEADER_WORDS_C'length := 0;
    signal error_index_s  : natural range 0 to ERROR_WORDS_C'length := 0;
    signal error_limit_s  : natural range 0 to ERROR_WORDS_C'length := 0;
    signal fsm_error_index_s : natural range 0 to FSM_ERROR_WORDS_C'length := 0;
    signal fsm_error_limit_s : natural range 0 to FSM_ERROR_WORDS_C'length := 0;
    signal data_index_s   : natural range 0 to DATA_WORDS_C'length := 0;
    signal data_limit_s   : natural range 0 to DATA_WORDS_C'length := 0;

    -- Выходные регистры FIFO в обычном режиме чтения. Слово появляется на
    -- выходе после такта с принятым rd_en и удерживается до следующего чтения.
    signal hdr_fifo_read_data_s  : std_logic_vector(63 downto 0) := (others => '0');
    signal hdr_fifo_read_valid_s : std_logic := '0';
    signal err_fifo_read_data_s  : std_logic_vector(63 downto 0) := (others => '0');
    signal err_fifo_read_valid_s : std_logic := '0';
    signal fsm_err_fifo_read_data_s  : std_logic_vector(63 downto 0) := (others => '0');
    signal fsm_err_fifo_read_valid_s : std_logic := '0';
    signal data_fifo_read_data_s  : std_logic_vector(63 downto 0) := (others => '0');
    signal data_fifo_read_valid_s : std_logic := '0';
begin

    clk_internal_s <= not clk_internal_s after CLK_PERIOD_C / 2 when finished_r = '0' else '0';

    clk_o      <= clk_internal_s;
    rst_no    <= reset_n_r;
    st_ready_o <= ready_r;

    -- Моделирование FIFO заголовков, ошибок и данных в обычном режиме чтения.
    hdr_fifo_data_o <= hdr_fifo_read_data_s
        when hdr_fifo_read_valid_s = '1' else (others => '0');

    hdr_fifo_empty_o <= '1' when header_index_s >= header_limit_s else '0';
    hdr_fifo_count_o <= to_unsigned(header_limit_s - header_index_s,
                                    HEADER_FIFO_ADDRESS_WIDTH_G + 1)
        when header_index_s < header_limit_s else (others => '0');

    err_fifo_data_o <= err_fifo_read_data_s
        when err_fifo_read_valid_s = '1' else (others => '0');

    err_fifo_empty_o <= '1' when error_index_s >= error_limit_s else '0';
    err_fifo_count_o <= to_unsigned(error_limit_s - error_index_s,
                                    HEADER_FIFO_ADDRESS_WIDTH_G + 1)
        when error_index_s < error_limit_s else (others => '0');

    fsm_err_fifo_data_o <= fsm_err_fifo_read_data_s
        when fsm_err_fifo_read_valid_s = '1' else (others => '0');

    fsm_err_fifo_empty_o <= '1' when fsm_error_index_s >= fsm_error_limit_s else '0';
    fsm_err_fifo_count_o <= to_unsigned(fsm_error_limit_s - fsm_error_index_s,
                                        HEADER_FIFO_ADDRESS_WIDTH_G + 1)
        when fsm_error_index_s < fsm_error_limit_s else (others => '0');

    data_fifo_data_o <= data_fifo_read_data_s
        when data_fifo_read_valid_s = '1' else (others => '0');

    data_fifo_empty_o <= '1' when data_index_s >= data_limit_s else '0';
    data_fifo_count_o <= to_unsigned(data_limit_s - data_index_s,
                                     DATA_FIFO_ADDRESS_WIDTH_G + 1)
        when data_index_s < data_limit_s else (others => '0');

    -- Чтение данных из FIFO.
    fifo_process: process(clk_internal_s)
    begin
        if rising_edge(clk_internal_s) then
            if reset_n_r = '0' then
                header_index_s        <= 0;
                error_index_s         <= 0;
                fsm_error_index_s     <= 0;
                data_index_s          <= 0;
                hdr_fifo_read_valid_s <= '0';
                err_fifo_read_valid_s <= '0';
                fsm_err_fifo_read_valid_s <= '0';
                data_fifo_read_valid_s    <= '0';
            else
                if hdr_fifo_rd_en_i = '1' then
                    assert header_index_s < header_limit_s
                        report "Read from an empty header FIFO" severity failure;
                    hdr_fifo_read_data_s  <= HEADER_WORDS_C(header_index_s);
                    hdr_fifo_read_valid_s <= '1';
                    header_index_s <= header_index_s + 1;
                end if;
                if err_fifo_rd_en_i = '1' then
                    assert error_index_s < error_limit_s
                        report "Read from an empty error FIFO" severity failure;
                    err_fifo_read_data_s  <= ERROR_WORDS_C(error_index_s);
                    err_fifo_read_valid_s <= '1';
                    error_index_s <= error_index_s + 1;
                end if;
                if fsm_err_fifo_rd_en_i = '1' then
                    assert fsm_error_index_s < fsm_error_limit_s
                        report "Read from an empty FSM error FIFO" severity failure;
                    fsm_err_fifo_read_data_s  <= FSM_ERROR_WORDS_C(fsm_error_index_s);
                    fsm_err_fifo_read_valid_s <= '1';
                    fsm_error_index_s <= fsm_error_index_s + 1;
                end if;
                if data_fifo_rd_en_i = '1' then
                    assert data_index_s < data_limit_s
                        report "Read from an empty data FIFO" severity failure;
                    data_fifo_read_data_s  <= DATA_WORDS_C(data_index_s);
                    data_fifo_read_valid_s <= '1';
                    data_index_s <= data_index_s + 1;
                end if;
            end if;
        end if;
    end process fifo_process;

    -- Проверка переданного слова.

    stimulus_process: process
        procedure expect_word(
            expected_data  : std_logic_vector(63 downto 0);
            expected_sop   : std_logic;
            expected_eop   : std_logic
        ) is
        begin
            for cycle in 1 to 20 loop
                wait until rising_edge(clk_internal_s);
                if st_valid_i = '1' and ready_r = '1' then
                    assert st_data_i = expected_data
                        report "Unexpected Avalon-ST word" severity failure;
                    assert st_sop_i = expected_sop and st_eop_i = expected_eop
                        report "Unexpected SOP or EOP" severity failure;
                    return;
                end if;
            end loop;
            assert false
                report "Timed out waiting for an Avalon-ST word" severity failure;
        end procedure;

        -- Проверка удержания данных при остановке.
        procedure check_hold(
            expected_data  : std_logic_vector(63 downto 0);
            expected_sop   : std_logic;
            expected_eop   : std_logic
        ) is
        begin
            for cycle in 1 to 3 loop
                wait until rising_edge(clk_internal_s);
                assert st_valid_i = '1' and st_data_i = expected_data and
                       st_sop_i = expected_sop and st_eop_i = expected_eop
                    report "Output changed while ready was low" severity failure;
                assert data_fifo_rd_en_i = '0'
                    report "Read from data FIFO while output was stalled" severity failure;
            end loop;
        end procedure;
    begin

        -- Подготовка: удерживаем сброс и проверяем, что выход не активен.
        wait for 2 * CLK_PERIOD_C;
        assert st_valid_i = '0'
            report "Incorrect state after reset" severity failure;
        wait until rising_edge(clk_internal_s);
        reset_n_r <= '1';

        -- ТЕСТ 1 [25 нс, 195 нс]: Пакет без данных и остановка передачи.
        -- В FIFO заголовков сначала только WORD 0 (header_limit_s = 1), поэтому
        -- мастер не должен начинать пакет: valid остаётся равным 0. После
        -- появления WORD 1 (header_limit_s = 2) мастер читает оба слова
        -- заголовка и выставляет WORD 0 с SOP = 1. При ready = 0 выход
        -- удерживается, а data_fifo_rd_en остаётся равным 0. При ready = 1
        -- WORD 0 принимается, затем выдаётся WORD 1 (STATUS_OK) с EOP = 1.
        -- Пакет имеет length = 0, поэтому очередь данных не читается:
        -- data_index_s остаётся равным 0.
        header_limit_s <= 1;
        for cycle in 1 to 4 loop
            wait until rising_edge(clk_internal_s);

            assert st_valid_i = '0'
                report "Packet started before WORD 1 was available" severity failure;
        end loop;

        header_limit_s <= 2;

        wait until st_valid_i = '1' for 100 ns;

        check_hold(HEADER_WORDS_C(0), '1', '0');
        ready_r <= '1';

        expect_word(HEADER_WORDS_C(0), '1', '0');
        ready_r <= '0';

        check_hold(STATUS_OK_C, '0', '1');
        ready_r <= '1';

        expect_word(STATUS_OK_C, '0', '1');

        assert data_index_s = 0
            report "Zero-length packet read payload" severity failure;

        -- ТЕСТ 2 [195 нс, 435 нс]: Задержка данных и маски.
        -- Тест проверяет два пакета: длиной 9 и 1 байт. В очереди данных
        -- сначала только одно слово (data_limit_s = 1). Первый пакет имеет
        -- length = 9 байт и требует два слова данных, поэтому мастер ждёт
        -- в WAIT_DATA: шесть тактов подряд valid = 0 и data_fifo_rd_en = 0.
        -- После data_limit_s = 3 мастер выдаёт
        -- WORD 0 (SOP), WORD 1 и первое слово данных, к первому байту которого
        -- применена FIRST_MASK = 0x1F (0xFF -> 0x1F). Второе слово данных
        -- удерживается при ready = 0, а к его последнему байту применена
        -- LAST_MASK = 0xF8 (0xFF -> 0xF8). Затем идёт пакет длиной 1 байт:
        -- FIRST_MASK = 0x3C и LAST_MASK = 0xF0 действуют на один и тот же байт
        -- (0xFF -> 0x30), EOP выставляется на единственном слове данных.
        header_limit_s <= 6;
        data_limit_s   <= 1;
        for cycle in 1 to 6 loop
            wait until rising_edge(clk_internal_s);

            assert st_valid_i = '0' and data_fifo_rd_en_i = '0'
                report "Packet started before its payload was available" severity failure;
        end loop;

        data_limit_s <= 3;

        expect_word(HEADER_WORDS_C(2), '1', '0');
        expect_word(HEADER_WORDS_C(3), '0', '0');
        expect_word(x"080706050403A21F", '0', '0');

        ready_r <= '0';
        check_hold(x"17161514131211F8", '0', '1');

        ready_r <= '1';
        expect_word(x"17161514131211F8", '0', '1');

        expect_word(HEADER_WORDS_C(4), '1', '0');
        expect_word(HEADER_WORDS_C(5), '0', '0');
        expect_word(x"0000000000000030", '0', '1');

        -- ТЕСТ 3 [435 нс, 715 нс]: Пакеты разной длины.
        -- Тест проверяет три пакета: длиной 5, 8 и 16 байт. Сначала идёт пакет
        -- длиной 5 байт: одно слово данных, LAST_MASK = 0x0F обнуляет старшие
        -- полубайты последнего (пятого) байта, поэтому 0xFE -> 0x0E. Затем пакет
        -- длиной 8 байт: одно слово данных без изменения масок. Последним идёт
        -- пакет длиной 16 байт: WORD 0 с SOP, WORD 1 и два слова данных, EOP
        -- выставляется на последнем слове данных. Проверяется применение
        -- LAST_MASK к последнему байту и правильная расстановка SOP/EOP.
        header_limit_s <= 10;
        data_limit_s   <= 5;

        expect_word(HEADER_WORDS_C(6), '1', '0');
        expect_word(HEADER_WORDS_C(7), '0', '0');
        expect_word(x"0000000E40302010", '0', '1');

        expect_word(HEADER_WORDS_C(8), '1', '0');
        expect_word(STATUS_OK_C, '0', '0');
        expect_word(DATA_WORDS_C(4), '0', '1');

        header_limit_s <= 12;
        data_limit_s   <= 7;

        expect_word(HEADER_WORDS_C(10), '1', '0');
        expect_word(STATUS_OK_C, '0', '0');
        expect_word(DATA_WORDS_C(5), '0', '0');
        expect_word(DATA_WORDS_C(6), '0', '1');

        -- ТЕСТ 4 [715 нс, 925 нс]: Приоритет очередей и ошибки.
        -- В трёх очередях одновременно есть по два слова: корректный заголовок,
        -- ошибка от slave и ошибка от FSM. Мастер должен выбрать корректный
        -- заголовок первым. Пакет имеет length = 0, поэтому после WORD 1 сразу
        -- выставляется EOP. Затем по очереди идут заголовок ошибки slave и
        -- заголовок ошибки FSM: каждый занимает два слова, а полезная нагрузка
        -- из data FIFO для них не читается (data_index_s остаётся равным 7).
        header_limit_s    <= 14;
        error_limit_s     <= 2;
        fsm_error_limit_s <= 2;

        expect_word(HEADER_WORDS_C(12), '1', '0');
        expect_word(HEADER_WORDS_C(13), '0', '1');

        expect_word(ERROR_WORDS_C(0), '1', '0');
        expect_word(ERROR_WORDS_C(1), '0', '1');

        expect_word(FSM_ERROR_WORDS_C(0), '1', '0');
        expect_word(FSM_ERROR_WORDS_C(1), '0', '1');

        assert data_index_s = 7
            report "Payload of an error packet was read" severity failure;

        -- ТЕСТ 5 [925 нс, 1375 нс]: Последнее слово при разной длине.
        -- Последовательно проверяются пакеты длиной 2, 3, 4, 6 и 7 байт.
        -- Каждый пакет занимает два слова заголовка и одно слово данных.
        -- На последнем слове данных должны одновременно стоять EOP = 1 и
        -- корректные данные. LAST_MASK = 0xFF не меняет байты, поэтому здесь
        -- важно, что EOP выставляется именно на последнем слове данных,
        -- а переданные байты не искажаются.
        for test_index in EXTRA_LENGTH_C'range loop
            header_limit_s <= 16 + 2 * test_index;
            data_limit_s   <= 8 + test_index;

            expect_word(HEADER_WORDS_C(14 + 2 * test_index), '1', '0');
            expect_word(STATUS_OK_C, '0', '0');

            expect_word(
                DATA_WORDS_C(7 + test_index),
                '0',
                '1'
            );
        end loop;

        -- ТЕСТ 6 [1375 нс, 1595 нс]: Сброс во время передачи.
        -- Начинается передача пакета длиной 16 байт (два слова данных).
        -- После выдачи WORD 0, WORD 1 и первого слова данных ready опускается:
        -- мастер удерживает первое слово данных и не читает второе. Затем
        -- reset_n = 0 и все очереди очищаются: активный пакет сбрасывается,
        -- valid становится равным 0. После снятия сброса отправляется новый
        -- пакет без данных (WORD 0 и STATUS_OK), после чего в течение трёх
        -- тактов проверяется, что лишних передач нет и data_index_s = 0.
        header_limit_s <= 26;
        data_limit_s   <= 14;

        expect_word(HEADER_WORDS_C(24), '1', '0');
        expect_word(STATUS_OK_C, '0', '0');

        ready_r <= '0';
        check_hold(DATA_WORDS_C(12), '0', '0');

        reset_n_r  <= '0';
        header_limit_s <= 0;
        error_limit_s  <= 0;
        fsm_error_limit_s <= 0;
        data_limit_s   <= 0;

        wait until rising_edge(clk_internal_s);

        assert st_valid_i = '0'
            report "Reset did not clear the active packet" severity failure;

        reset_n_r <= '1';
        ready_r   <= '1';
        header_limit_s <= 2;

        expect_word(HEADER_WORDS_C(0), '1', '0');
        expect_word(STATUS_OK_C, '0', '1');

        for cycle in 1 to 3 loop
            wait until rising_edge(clk_internal_s);

            assert st_valid_i = '0' and data_index_s = 0
                report "Extra transfer after the last packet" severity failure;
        end loop;

        report "All Avalon-ST Master tests passed" severity note;

        finished_r <= '1';
        wait;
    end process stimulus_process;

end architecture behavior;
