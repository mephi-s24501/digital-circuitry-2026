library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;

entity PayloadReader is
  -- ширина слова входной очереди
  generic (WIDTH_G : integer range 1 to integer'high := 64);
  port (
    clk_i        : in  std_logic;
    rst_ni       : in  std_logic;
    start_i      : in  std_logic;
    byte_count_i : in  std_logic_vector(16 downto 0);
    fifo_data_i  : in  std_logic_vector(WIDTH_G - 1 downto 0);
    fifo_empty_i : in  std_logic;
    fifo_rd_en_o : out std_logic;
    byte_data_o  : out byte_t;
    byte_valid_o : out std_logic;
    byte_ready_i : in  std_logic
  );
end entity;

architecture rtl of PayloadReader is

  -- размер байта и число байтов в слове очереди
  constant BYTE_BITS_C      : integer := byte_t'length;
  constant BYTES_PER_WORD_C : integer := WIDTH_G / BYTE_BITS_C;

  -- четырёх бит достаточно для счётчика от нуля до восьми байтов
  subtype word_byte_count_t is std_logic_vector(3 downto 0);

  -- состояния запроса захвата и предварительного чтения
  type reader_state_t is (ST_REQUEST_WORD, ST_CAPTURE_WORD, ST_PREFETCHED);
  signal state_r : reader_state_t;

  -- рабочее слово следующее слово и остатки действительных байтов
  signal word_shift_r                  : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal word_bytes_remaining_r        : word_byte_count_t := (others => '0');
  signal prefetched_word_r             : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal prefetched_word_byte_count_r  : word_byte_count_t := (others => '0');
  signal transaction_bytes_remaining_r : std_logic_vector(16 downto 0) := (others => '0');

  -- условия чтения очереди и передачи очередного байта
  signal unbuffered_bytes_s : std_logic_vector(16 downto 0) := (others => '0');
  signal fifo_word_bytes_s  : word_byte_count_t := (others => '0');
  signal word_slot_free_s   : std_logic;
  signal fifo_read_s        : std_logic;
  signal byte_valid_s       : std_logic;
  signal byte_accept_s      : std_logic;

begin

  -- проверяем что ширина слова кратна размеру байта
  assert (WIDTH_G mod BYTE_BITS_C = 0)
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- при передаче байта оба остатка уменьшаются вместе и их разность сохраняется
  unbuffered_bytes_s <= transaction_bytes_remaining_r -
                        ("0000000000000" & word_bytes_remaining_r);
  -- ограничиваем число действительных байтов следующего слова его ёмкостью
  fifo_word_bytes_s  <= unbuffered_bytes_s(3 downto 0)
                        when (unbuffered_bytes_s < BYTES_PER_WORD_C)
                        else conv_std_logic_vector(BYTES_PER_WORD_C, word_byte_count_t'length);

  -- запрашиваем следующее слово пока выдаются байты текущего
  fifo_read_s <= '1' when (rst_ni = '1' and state_r = ST_REQUEST_WORD and start_i = '0' and
                           unbuffered_bytes_s /= 0 and fifo_empty_i = '0') else '0';
  -- определяем действительность байта его приём и освобождение рабочего слова
  byte_valid_s <= '1' when (rst_ni = '1' and start_i = '0' and word_bytes_remaining_r /= 0) else '0';
  byte_accept_s <= byte_valid_s and byte_ready_i;
  word_slot_free_s <= '1' when (word_bytes_remaining_r = 0 or
                                (word_bytes_remaining_r = 1 and byte_accept_s = '1')) else '0';

  -- выдаём запрос чтения и младший байт рабочего слова
  fifo_rd_en_o <= fifo_read_s;
  byte_valid_o <= byte_valid_s;
  byte_data_o  <= word_shift_r(BYTE_BITS_C - 1 downto 0) when (byte_valid_s = '1') else (others => '0');

  -- управляем запросом слова его захватом и ожиданием свободного места
  reader_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_REQUEST_WORD;
    elsif (rising_edge(clk_i)) then
      case state_r is
        when ST_REQUEST_WORD =>
          if (fifo_read_s = '1') then
            state_r <= ST_CAPTURE_WORD;
          end if;

        when ST_CAPTURE_WORD =>
          if (start_i = '1' or word_slot_free_s = '1') then
            state_r <= ST_REQUEST_WORD;
          else
            state_r <= ST_PREFETCHED;
          end if;

        when ST_PREFETCHED =>
          if (start_i = '1' or word_slot_free_s = '1') then
            state_r <= ST_REQUEST_WORD;
          end if;
      end case;
    end if;
  end process reader_fsm;

  -- обновляем рабочее слово буфер предварительного чтения и общий остаток
  reader_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      word_shift_r                  <= (others => '0');
      word_bytes_remaining_r        <= (others => '0');
      prefetched_word_r             <= (others => '0');
      prefetched_word_byte_count_r  <= (others => '0');
      transaction_bytes_remaining_r <= (others => '0');
    elsif (rising_edge(clk_i)) then
      if (start_i = '1') then
        word_shift_r           <= (others => '0');
        word_bytes_remaining_r <= (others => '0');
      elsif (state_r = ST_CAPTURE_WORD and word_slot_free_s = '1') then
        -- захватываем слово на следующем фронте после запроса чтения fifo
        word_shift_r           <= fifo_data_i;
        word_bytes_remaining_r <= fifo_word_bytes_s;
      elsif (state_r = ST_PREFETCHED and word_slot_free_s = '1') then
        -- переносим следующее слово сразу после передачи последнего байта текущего
        word_shift_r           <= prefetched_word_r;
        word_bytes_remaining_r <= prefetched_word_byte_count_r;
      -- после приёма байта сдвигаем слово чтобы выдать следующий
      elsif (byte_accept_s = '1') then
        word_shift_r           <= (BYTE_BITS_C - 1 downto 0 => '0') & word_shift_r(WIDTH_G - 1 downto BYTE_BITS_C);
        word_bytes_remaining_r <= word_bytes_remaining_r - 1;
      end if;

      -- сохраняем следующее слово если текущее ещё используется
      if (start_i = '1') then
        prefetched_word_r <= (others => '0');
      elsif (state_r = ST_CAPTURE_WORD and word_slot_free_s = '0') then
        prefetched_word_r <= fifo_data_i;
      end if;

      -- храним число действительных байтов предварительно прочитанного слова
      if (start_i = '1' or (state_r = ST_PREFETCHED and word_slot_free_s = '1')) then
        prefetched_word_byte_count_r <= (others => '0');
      elsif (state_r = ST_CAPTURE_WORD and word_slot_free_s = '0') then
        prefetched_word_byte_count_r <= fifo_word_bytes_s;
      end if;

      -- загружаем длину транзакции и уменьшаем её остаток при приёме байта
      if (start_i = '1') then
        transaction_bytes_remaining_r <= byte_count_i;
      elsif (byte_accept_s = '1') then
        transaction_bytes_remaining_r <= transaction_bytes_remaining_r - 1;
      end if;
    end if;
  end process reader_clock;

end architecture;
