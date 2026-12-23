library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;

entity PayloadWriter is
  -- ширина слова выходной очереди
  generic (
    WIDTH_G : integer range 1 to integer'high := 64
  );
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;
    byte_data_i    : in  byte_t;
    byte_valid_i   : in  std_logic;
    byte_ready_o   : out std_logic;
    flush_i        : in  std_logic;
    flush_ack_o    : out std_logic;
    clear_i        : in  std_logic;
    fifo_data_o    : out std_logic_vector(WIDTH_G - 1 downto 0);
    fifo_wr_en_o   : out std_logic;
    fifo_full_i    : in  std_logic;
    bytes_written_o : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of PayloadWriter is

  -- размер байта и число байтов в слове очереди
  constant BYTE_BITS_C      : integer := byte_t'length;
  constant BYTES_PER_WORD_C : integer := WIDTH_G / BYTE_BITS_C;

  -- состояния накопления байтов и ожидания записи остатка
  type writer_state_t is (ST_COLLECT_BYTES, ST_WAIT_FLUSH_WRITE);
  signal state_r : writer_state_t;

  -- буфер слова и счётчики принятых байтов
  signal word_buffer_r                : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal last_written_word_r          : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal word_byte_count_r            : std_logic_vector(3 downto 0) := (others => '0');
  signal transaction_bytes_accepted_r : std_logic_vector(bytes_written_o'range) := (others => '0');

  -- признаки запроса выгрузки готовности и записи слова
  signal previous_flush_r  : std_logic;
  signal flush_requested_s : std_logic;
  signal flush_complete_s  : std_logic;
  signal flush_ack_r       : std_logic;
  signal word_pending_s    : std_logic;
  signal byte_ready_s      : std_logic;
  signal byte_accept_s     : std_logic;
  signal fifo_write_s      : std_logic;

begin

  -- проверяем что ширина слова кратна размеру байта
  assert (WIDTH_G mod BYTE_BITS_C = 0)
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- принимаем запрос выгрузки один раз и храним его до подтверждения
  flush_requested_s <= '1' when (state_r = ST_WAIT_FLUSH_WRITE) else (flush_i and not previous_flush_r);
  flush_complete_s <= '1' when (flush_requested_s = '1' and
                                (fifo_write_s = '1' or word_byte_count_r = 0)) else '0';

  -- записываем полное слово либо неполное слово по запросу выгрузки
  word_pending_s <= '1' when (word_byte_count_r = BYTES_PER_WORD_C or
                              (flush_requested_s = '1' and word_byte_count_r /= 0)) else '0';
  -- разрешаем приём байта пока в буфере есть свободная позиция
  byte_ready_s <= '1' when (rst_ni = '1' and clear_i = '0' and flush_i = '0' and
                            state_r = ST_COLLECT_BYTES and word_byte_count_r < BYTES_PER_WORD_C) else '0';
  byte_accept_s <= byte_valid_i and byte_ready_s;
  -- разрешаем запись подготовленного слова при наличии места в очереди
  fifo_write_s <= '1' when (rst_ni = '1' and clear_i = '0' and
                            word_pending_s = '1' and fifo_full_i = '0') else '0';

  -- выдаём слово для очереди и подтверждение выгрузки
  byte_ready_o    <= byte_ready_s;
  fifo_wr_en_o    <= fifo_write_s;
  fifo_data_o     <= word_buffer_r when (word_pending_s = '1') else last_written_word_r;
  flush_ack_o     <= flush_ack_r when (clear_i = '0') else '0';
  bytes_written_o <= transaction_bytes_accepted_r;

  -- ждём свободного места в очереди если остаток нельзя записать сразу
  writer_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_COLLECT_BYTES;
    elsif (rising_edge(clk_i)) then
      case state_r is
        when ST_COLLECT_BYTES =>
          if (clear_i /= '1' and flush_requested_s = '1' and flush_complete_s = '0') then
            state_r <= ST_WAIT_FLUSH_WRITE;
          end if;

        when ST_WAIT_FLUSH_WRITE =>
          if (clear_i = '1' or flush_complete_s = '1') then
            state_r <= ST_COLLECT_BYTES;
          end if;
      end case;
    end if;
  end process writer_fsm;

  -- собираем слово и обновляем общее число принятых байтов
  writer_clock : process (clk_i, rst_ni) is
    variable byte_low_bit_v : integer range 0 to WIDTH_G;
  begin
    if (rst_ni = '0') then
      word_buffer_r                <= (others => '0');
      last_written_word_r          <= (others => '0');
      word_byte_count_r            <= (others => '0');
      transaction_bytes_accepted_r <= (others => '0');
      previous_flush_r             <= '0';
      flush_ack_r                  <= '0';
    elsif (rising_edge(clk_i)) then
      -- после записи очищаем буфер а при приёме кладём байт в очередную позицию
      if (clear_i = '1' or fifo_write_s = '1') then
        word_buffer_r     <= (others => '0');
        word_byte_count_r <= (others => '0');
      elsif (byte_accept_s = '1') then
        -- незаполненные старшие позиции остаются нулевыми
        byte_low_bit_v := conv_integer(word_byte_count_r) * BYTE_BITS_C;
        word_buffer_r(byte_low_bit_v + BYTE_BITS_C - 1 downto byte_low_bit_v) <= byte_data_i;
        word_byte_count_r <= word_byte_count_r + 1;
      end if;

      -- сохраняем последнее записанное слово на выходе при подтверждении выгрузки
      if (clear_i = '1') then
        last_written_word_r <= (others => '0');
      elsif (fifo_write_s = '1') then
        last_written_word_r <= word_buffer_r;
      end if;

      -- считаем принятые байты за всю транзакцию
      if (clear_i = '1') then
        transaction_bytes_accepted_r <= (others => '0');
      elsif (byte_accept_s = '1') then
        transaction_bytes_accepted_r <= transaction_bytes_accepted_r + x"0001";
      end if;

      -- запоминаем уровень запроса и подтверждаем завершённую выгрузку
      previous_flush_r <= flush_i;
      if (clear_i /= '1' and flush_complete_s = '1') then
        flush_ack_r <= '1';
      else
        flush_ack_r <= '0';
      end if;
    end if;
  end process writer_clock;

end architecture;
