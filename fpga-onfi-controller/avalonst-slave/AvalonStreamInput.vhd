library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.AvalonStreamInput_Pkg.all;

entity avalon_stream_input is
  generic (
    HDR_FIFO_ADDRESS_WIDTH_G : integer := 4;
    ERR_FIFO_ADDRESS_WIDTH_G : integer := 4;
    DATA_FIFO_ADDRESS_WIDTH_G : integer := 9
  );
  port (
    sys_clock_i : in std_logic;
    sys_reset_ni : in std_logic;
    avl_st_data_i : in std_logic_vector(63 downto 0);
    avl_st_valid_i : in std_logic;
    avl_st_start_of_packet_i : in std_logic;
    avl_st_end_of_packet_i : in std_logic;
    avl_st_ready_o : out std_logic;
    data_fifo_full_i : in std_logic;
    data_fifo_wr_usedw_i : in std_logic_vector(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
    data_fifo_write_data_o : out std_logic_vector(63 downto 0);
    data_fifo_write_en_o : out std_logic;
    hdr_fifo_wr_usedw_i : in std_logic_vector(HDR_FIFO_ADDRESS_WIDTH_G downto 0);
    hdr_fifo_write_data_o : out std_logic_vector(63 downto 0);
    hdr_fifo_write_en_o : out std_logic;
    err_fifo_wr_usedw_i : in std_logic_vector(ERR_FIFO_ADDRESS_WIDTH_G downto 0);
    err_fifo_write_data_o : out std_logic_vector(63 downto 0);
    err_fifo_write_en_o : out std_logic
  );
end entity avalon_stream_input;

architecture rtl of avalon_stream_input is
  -- глубина data fifo и пределы для отправки пары слов
  constant DATA_FIFO_DEPTH_C : integer := 2 ** DATA_FIFO_ADDRESS_WIDTH_G;
  constant HDR_FIFO_PAIR_LIMIT_C : integer := 2 ** HDR_FIFO_ADDRESS_WIDTH_G - 2;
  constant ERR_FIFO_PAIR_LIMIT_C : integer := 2 ** ERR_FIFO_ADDRESS_WIDTH_G - 2;
  type parser_state_t is (
    idle,
    read_headers,
    check_header,
    wait_data,
    forward_data,
    skip_data,
    send_header_word0,
    send_header_word1,
    send_error_word0,
    send_error_word1
  );

  signal in_packet_r : std_logic;
  signal fifo_full_s : std_logic;
  signal fifo_write_req_s : std_logic;
  signal fifo_rd_usedw_s : std_logic_vector(FIFO_ADDRESS_WIDTH_C downto 0);

  signal fifo_read_req_r : std_logic;
  signal fifo_read_req_d_r : std_logic;
  signal fifo_read_data_s : std_logic_vector(63 downto 0);
  signal data_fifo_write_en_r : std_logic;
  signal hdr_fifo_write_en_r : std_logic;
  signal err_fifo_write_en_r : std_logic;
  -- команда с данными, которые придут от хоста следом за заголовком
  signal payload_opcode_s : std_logic;

  signal parser_state_r : parser_state_t;
  -- результат проверки уже сохранён и автомат может им пользоваться
  signal check_done_r : std_logic;
  signal word0_r : std_logic_vector(63 downto 0);
  signal word1_r : std_logic_vector(63 downto 0);
  -- для нагрузки счётчик начинается с числа слов плюс один на запуск чтения
  signal remaining_words_count : std_logic_vector(7 downto 0);
	--сделать _count
	
  signal error_code_r : std_logic_vector(7 downto 0);

  alias opcode_s : std_logic_vector(7 downto 0) is word0_r(7 downto 0);
  alias first_mask_s : mask_byte_t is word1_r(55 downto 48);
  alias last_mask_s : mask_byte_t is word1_r(63 downto 56);
begin
  input_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
    )
    port map (
      nrst_i => sys_reset_ni,
      wr_clk_i => sys_clock_i,
      rd_clk_i => sys_clock_i,
      wr_req_i => fifo_write_req_s,
      rd_req_i => fifo_read_req_r,
      write_data_i => avl_st_data_i,
      read_data_o => fifo_read_data_s,
      wr_full_o => fifo_full_s,
      rd_empty_o => open,
      wr_usedw_o => open,
      rd_usedw_o => fifo_rd_usedw_s
    );


  avl_st_ready_o <= not fifo_full_s;
  fifo_write_req_s <= (not( fifo_full_s)) and avl_st_valid_i and (in_packet_r or avl_st_start_of_packet_i);

  -- формирует запрос на чтение и его копию с задержкой на такт
  fifo_read_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    
    if sys_reset_ni = '0' then
      fifo_read_req_r <= '0';
      fifo_read_req_d_r <= '0';
    elsif rising_edge(sys_clock_i) then
      -- сохраняем запрос, который fifo увидела на этом фронте
			--(создаем двойника)
      fifo_read_req_d_r <= fifo_read_req_r;

      -- читаем два слова подряд
			-- снимаем запрос перед захватом word1
      if parser_state_r = read_headers then
        fifo_read_req_r <= not fifo_read_req_d_r;

      elsif parser_state_r = forward_data then

        if remaining_words_count > 1 then
          fifo_read_req_r <= '1';
        else
          fifo_read_req_r <= '0';
        end if;

      elsif parser_state_r = skip_data then
        -- пропускаем слова подряд и снимаем запрос на фронте последнего чтения
        if remaining_words_count > 1 then
          fifo_read_req_r <= '1';
        else
          fifo_read_req_r <= '0';
        end if;

      else
        fifo_read_req_r <= '0';
      end if;
    end if;
  end process fifo_read_proc;

  payload_opcode_s <= '1' when opcode_s = PAGE_PROGRAM_OPCODE_C or
                              opcode_s = CHANGE_WRITE_COLUMN_OPCODE_C or
                              opcode_s = SET_FEATURES_OPCODE_C else '0';

  data_fifo_write_data_o <= fifo_read_data_s;
  data_fifo_write_en_o <= data_fifo_write_en_r;
  hdr_fifo_write_en_o <= hdr_fifo_write_en_r;
  err_fifo_write_en_o <= err_fifo_write_en_r;
  hdr_fifo_write_data_o <= word0_r;
  err_fifo_write_data_o <= word0_r when parser_state_r = send_error_word1 or parser_state_r = send_header_word1 else
                           ERROR_PADDING_C & error_code_r & word0_r(33 downto 0);

  -- поднимает разрешения записи в выходные fifo
  output_write_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      data_fifo_write_en_r <= '0';
      hdr_fifo_write_en_r <= '0';
      err_fifo_write_en_r <= '0';
    elsif rising_edge(sys_clock_i) then
      -- если входная fifo читает слово нагрузки, после фронта можно разрешить его запись
      if parser_state_r = forward_data then
        data_fifo_write_en_r <= fifo_read_req_r;
      else
        data_fifo_write_en_r <= '0';
      end if;

      -- выставляем разрешение записи заголовка; после записи одного слова снимаем его на такт
      if hdr_fifo_write_en_r = '0' and
         (parser_state_r = send_header_word0 or parser_state_r = send_header_word1) then
        hdr_fifo_write_en_r <= '1';
      else
        hdr_fifo_write_en_r <= '0';
      end if;

      -- для слов ошибки разрешение работает так же
      if err_fifo_write_en_r = '0' and
         (parser_state_r = send_error_word0 or parser_state_r = send_error_word1) then
        err_fifo_write_en_r <= '1';
      else
        err_fifo_write_en_r <= '0';
      end if;
    end if;
  end process output_write_proc;

	--Смена состояний конечного автомата
  parser_state_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      parser_state_r <= idle;
    elsif rising_edge(sys_clock_i) then
      case parser_state_r is
        when idle =>
          -- начинаем разбор, когда есть два слова и по два места в очередях заголовков и ошибок
          if fifo_rd_usedw_s >= 2 and
             hdr_fifo_wr_usedw_i <= HDR_FIFO_PAIR_LIMIT_C and
             err_fifo_wr_usedw_i <= ERR_FIFO_PAIR_LIMIT_C then
            parser_state_r <= read_headers;
          end if;

        when read_headers =>
          -- запрос уже снят, но его копия ещё равна единице: на этом фронте забираем word1
          if fifo_read_req_d_r = '1' and fifo_read_req_r = '0' then
            parser_state_r <= check_header;
          end if;

        when check_header =>
          -- пока результат не записан, остаёмся на проверке
          if (check_done_r = '1') then

            if error_code_r /= NO_ERROR_C and error_code_r /= INVALID_MASK_C then
              parser_state_r <= send_error_word0;

            -- у команды нет входной нагрузки
            -- сразу отправляем заголовок
            elsif error_code_r = NO_ERROR_C and-- remaining_words_count = CONV_STD_LOGIC_VECTOR(0,remaining_words_count'LENGTH) then
								payload_opcode_s = '0' then
              parser_state_r <= send_header_word0;

            -- ещё не весь пакет считан, переходим в ожидание
            elsif conv_integer(fifo_rd_usedw_s) < conv_integer(remaining_words_count) - 1 then
              parser_state_r <= wait_data;

            -- можно начать её пропуск
            elsif error_code_r = INVALID_MASK_C then
              parser_state_r <= skip_data;

            -- начинаем передачу, когда уже есть все слова и в data fifo хватит места
            elsif conv_integer(data_fifo_wr_usedw_i) +
                  (conv_integer(remaining_words_count) - 1) <= DATA_FIFO_DEPTH_C then
              parser_state_r <= forward_data;
            end if;
          end if;

        when wait_data =>
          if conv_integer(fifo_rd_usedw_s) >= conv_integer(remaining_words_count) - 1 then
            -- после накопления ошибочного пакета пропускаем его данные
            if error_code_r = INVALID_MASK_C then
              parser_state_r <= skip_data;

            -- правильный пакет передаём, как только в data fifo хватит места на всю нагрузку
            elsif conv_integer(data_fifo_wr_usedw_i) +
                  (conv_integer(remaining_words_count) - 1) <= DATA_FIFO_DEPTH_C then
              parser_state_r <= forward_data;
            end if;
          end if;

        when forward_data =>
          -- всё прочита и на этом фронте уходит последнее слово данных
          if remaining_words_count = 0 then
            parser_state_r <= send_header_word0;
          end if;

        when skip_data =>
          -- входная fifo сейчас прочитает последнее слово, которое надо пропустить
          if remaining_words_count = 1 then
            parser_state_r <= send_error_word0;
          end if;

        when send_header_word0 =>
          -- первое слово заголовка записано
          if hdr_fifo_write_en_r = '1' then
            parser_state_r <= send_header_word1;
          end if;

        when send_error_word0 =>
          -- первое слово ошибки записано
          if err_fifo_write_en_r = '1' then
            parser_state_r <= send_error_word1;
          end if;

        when send_header_word1 | send_error_word1 =>
          -- ждём новый пакет
          if hdr_fifo_write_en_r = '1' or err_fifo_write_en_r = '1' then
            parser_state_r <= idle;
          end if;
      end case;
    end if;
  end process parser_state_proc;

  -- отслеживает границы пакета на входе авалон стрим
  input_packet_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      in_packet_r <= '0';
    elsif rising_edge(sys_clock_i) then
      -- меняем признак пакета только при принятой записи
      if fifo_write_req_s = '1' then
        in_packet_r <= not avl_st_end_of_packet_i;
      end if;
    end if;
  end process input_packet_proc;

  -- захватывает заголовок из входной fifo и подаёт его слова на выход по очереди
  header_registers_proc : process (sys_clock_i) is
  begin
    if rising_edge(sys_clock_i) then
      -- первое слово уже на выходе, а второе fifo только читает на этом фронте
      if parser_state_r = read_headers and
         fifo_read_req_d_r = '1' and fifo_read_req_r = '1' then
        word0_r <= fifo_read_data_s;

      -- запрос снят после чтения второго слова, теперь его можно сохранить
      elsif parser_state_r = read_headers and
            fifo_read_req_d_r = '1' and fifo_read_req_r = '0' then
        word1_r <= fifo_read_data_s;

      -- после записи первого слова переносим второе на общую шину пары
      elsif (parser_state_r = send_header_word0 and hdr_fifo_write_en_r = '1') or
            (parser_state_r = send_error_word0 and err_fifo_write_en_r = '1') then
        word0_r <= word1_r;
      end if;
    end if;
  end process header_registers_proc;

  -- проверяет заголовок и ведёт счётчик непрочитанных слов нагрузки
  header_check_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      remaining_words_count <= (others => '0');
      error_code_r <= NO_ERROR_C;
      check_done_r <= '0';
    elsif rising_edge(sys_clock_i) then
      -- после первого фронта проверки автомат увидит готовый результат
      if parser_state_r = check_header then
        check_done_r <= '1';
      else
        check_done_r <= '0';
      end if;

      -- проверяем пакет один раз, когда оба слова заголовка уже в регистрах
      if parser_state_r = check_header and check_done_r = '0' then
        -- для команды без входных данных читать дальше нечего
        if payload_opcode_s = '0' then
          remaining_words_count <= (others => '0');
        -- нулевой код длины означает 1024 байта: 128 слов и один такт на запуск чтения
        elsif word0_r(33 downto 24) = 0 then
          remaining_words_count <= conv_std_logic_vector(129, remaining_words_count'length);
        -- неполное последнее слово тоже занимает одно место в fifo
        else
          remaining_words_count <=
            conv_std_logic_vector((conv_integer(word0_r(33 downto 24)) + 7) / 8 + 1,
                                  remaining_words_count'length);
        end if;

        -- если код не относится ни к одной поддерживаемой команде, сообщаем об ошибке
        if payload_opcode_s = '0' and opcode_s /= READ_OPCODE_C and
           opcode_s /= CHANGE_READ_COLUMN_OPCODE_C and
           opcode_s /= ERASE_BLOCK_OPCODE_C and
           opcode_s /= READ_STATUS_OPCODE_C and
           opcode_s /= READ_ID_OPCODE_C and
           opcode_s /= READ_PARAMETER_OPCODE_C and
           opcode_s /= GET_FEATURES_OPCODE_C and
           opcode_s /= RESET_OPCODE_C then
          error_code_r <= UNKNOWN_OPCODE_C;

        -- у команды с данными обе маски должны подходить
        elsif payload_opcode_s = '1' and
              (not mask_is_valid(first_mask_s, from_msb => false) or
               not mask_is_valid(last_mask_s, from_msb => true)) then
          error_code_r <= INVALID_MASK_C;

        -- если код и маски допустимы, ошибки нет
        else
          error_code_r <= NO_ERROR_C;
        end if;

      -- первый такт запускает чтение, на остальных fifo читает по слову
      elsif (parser_state_r = forward_data or parser_state_r = skip_data) and
            remaining_words_count > 0 then
        remaining_words_count <= remaining_words_count - 1;
      end if;
    end if;
  end process header_check_proc;

end architecture rtl;
