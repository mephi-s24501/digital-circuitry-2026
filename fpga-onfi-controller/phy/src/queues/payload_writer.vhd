library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;

-- Собирает payload в 64-битные слова очереди. Принимает либо пару байт
-- (sync DDR, 2 байта за такт), либо один байт (async).
entity PayloadWriter is
  -- ширина слова выходной очереди
  generic (
    WIDTH_G : integer range 1 to integer'high := 64
  );
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;

    data0_i        : in  byte_t;
    data1_i        : in  byte_t;
    byte_valid_i   : in  std_logic;
    pair_valid_i   : in  std_logic;
    byte_ready_o   : out std_logic;
    pair_ready_o   : out std_logic;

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

  subtype word_byte_count_t is std_logic_vector(3 downto 0);

  -- состояния накопления байтов и ожидания записи остатка
  type writer_state_t is (ST_COLLECT_BYTES, ST_WAIT_FLUSH_WRITE);
  signal state_r : writer_state_t;

  -- буфер слова и счётчики принятых байтов
  signal word_buffer_r                : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal last_written_word_r          : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal word_byte_count_r            : word_byte_count_t := (others => '0');
  signal transaction_bytes_accepted_count_r : std_logic_vector(bytes_written_o'range) := (others => '0');

  -- сигналы следующего состояния слова
  signal base_buffer_s     : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal base_count_s      : word_byte_count_t := (others => '0');
  signal word_buffer_next_s : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal word_count_next_s : word_byte_count_t := (others => '0');

  -- признаки запроса выгрузки готовности и записи слова
  signal previous_flush_flag_r  : std_logic;
  signal flush_requested_s : std_logic;
  signal flush_complete_s  : std_logic;
  signal flush_ack_flag_r       : std_logic;
  signal word_pending_s    : std_logic;
  signal byte_ready_s      : std_logic;
  signal pair_ready_s      : std_logic;
  signal byte_accept_s     : std_logic;
  signal pair_accept_s     : std_logic;
  signal fifo_write_s      : std_logic;

begin

  -- проверяем что ширина слова кратна размеру байта
  assert (WIDTH_G mod BYTE_BITS_C = 0)
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- принимаем запрос выгрузки один раз и храним его до подтверждения
  flush_requested_s <= '1' when (state_r = ST_WAIT_FLUSH_WRITE) else
                       (flush_i and not previous_flush_flag_r);
  flush_complete_s <= '1' when (flush_requested_s = '1' and
                                (fifo_write_s = '1' or word_byte_count_r = 0)) else '0';

  -- записываем полное слово либо неполное слово по запросу выгрузки
  word_pending_s <= '1' when (word_byte_count_r = BYTES_PER_WORD_C or
                              (flush_requested_s = '1' and
                               word_byte_count_r /= 0)) else '0';
  fifo_write_s <= '1' when (rst_ni = '1' and clear_i = '0' and
                            word_pending_s = '1' and fifo_full_i = '0') else '0';

  -- при записи полного слова буфер освобождается в том же такте,
  -- поэтому новый beat можно принимать без пузыря между словами
  base_buffer_s <= (others => '0') when (fifo_write_s = '1') else word_buffer_r;
  base_count_s  <= (others => '0') when (fifo_write_s = '1') else word_byte_count_r;

  -- разрешаем приём байта/пары пока в буфере есть место
  byte_ready_s <= '1' when (rst_ni = '1' and clear_i = '0' and flush_i = '0' and
                            state_r = ST_COLLECT_BYTES and
                            base_count_s < BYTES_PER_WORD_C) else '0';
  pair_ready_s <= '1' when (rst_ni = '1' and clear_i = '0' and flush_i = '0' and
                            state_r = ST_COLLECT_BYTES and
                            base_count_s <= BYTES_PER_WORD_C - 2) else '0';

  -- pair_valid имеет приоритет, если вдруг оба ready активны
  pair_accept_s <= pair_valid_i and pair_ready_s;
  byte_accept_s <= byte_valid_i and byte_ready_s and not pair_accept_s;

  -- выдаём слово для очереди и подтверждение выгрузки
  byte_ready_o    <= byte_ready_s;
  pair_ready_o    <= pair_ready_s;
  fifo_wr_en_o    <= fifo_write_s;
  fifo_data_o     <= word_buffer_r when (word_pending_s = '1') else last_written_word_r;
  flush_ack_o     <= flush_ack_flag_r when (clear_i = '0') else '0';
  bytes_written_o <= transaction_bytes_accepted_count_r;

  -- вычисляем содержимое и длину буфера после приёма очередного beat
  word_next_comb : process (base_buffer_s, base_count_s,
                            pair_accept_s, byte_accept_s,
                            data0_i, data1_i) is
    variable buffer_v  : std_logic_vector(WIDTH_G - 1 downto 0);
    variable index_v   : natural range 0 to BYTES_PER_WORD_C;
    variable low_bit_v : natural range 0 to WIDTH_G;
  begin
    buffer_v  := base_buffer_s;
    index_v   := conv_integer(base_count_s);
    low_bit_v := index_v * BYTE_BITS_C;

    if (pair_accept_s = '1' and index_v <= BYTES_PER_WORD_C - 2) then
      buffer_v(low_bit_v + BYTE_BITS_C - 1 downto low_bit_v) := data0_i;
      low_bit_v := low_bit_v + BYTE_BITS_C;
      buffer_v(low_bit_v + BYTE_BITS_C - 1 downto low_bit_v) := data1_i;
      index_v := index_v + 2;
    elsif (byte_accept_s = '1' and index_v < BYTES_PER_WORD_C) then
      buffer_v(low_bit_v + BYTE_BITS_C - 1 downto low_bit_v) := data0_i;
      index_v := index_v + 1;
    end if;

    word_buffer_next_s <= buffer_v;
    word_count_next_s  <= conv_std_logic_vector(index_v, word_byte_count_t'length);
  end process word_next_comb;

  -- ждём свободного места в очереди если остаток нельзя записать сразу
  writer_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_COLLECT_BYTES;
    elsif (rising_edge(clk_i)) then
      case state_r is
        when ST_COLLECT_BYTES =>
          if (clear_i /= '1' and flush_requested_s = '1' and
              flush_complete_s = '0') then
            state_r <= ST_WAIT_FLUSH_WRITE;
          end if;

        when ST_WAIT_FLUSH_WRITE =>
          if (clear_i = '1' or flush_complete_s = '1') then
            state_r <= ST_COLLECT_BYTES;
          end if;
      end case;
    end if;
  end process writer_fsm;

  -- обновляем буфер слова счётчики и служебные флаги
  writer_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      word_buffer_r                <= (others => '0');
      last_written_word_r          <= (others => '0');
      word_byte_count_r            <= (others => '0');
      transaction_bytes_accepted_count_r <= (others => '0');
      previous_flush_flag_r             <= '0';
      flush_ack_flag_r                  <= '0';
    elsif (rising_edge(clk_i)) then
      if (clear_i = '1') then
        word_buffer_r     <= (others => '0');
        word_byte_count_r <= (others => '0');
      else
        word_buffer_r     <= word_buffer_next_s;
        word_byte_count_r <= word_count_next_s;
      end if;

      if (clear_i = '1') then
        last_written_word_r <= (others => '0');
      elsif (fifo_write_s = '1') then
        last_written_word_r <= word_buffer_r;
      end if;

      if (clear_i = '1') then
        transaction_bytes_accepted_count_r <= (others => '0');
      elsif (pair_accept_s = '1') then
        transaction_bytes_accepted_count_r <= transaction_bytes_accepted_count_r + 2;
      elsif (byte_accept_s = '1') then
        transaction_bytes_accepted_count_r <= transaction_bytes_accepted_count_r + 1;
      end if;

      previous_flush_flag_r <= flush_i;

      if (clear_i /= '1' and flush_complete_s = '1') then
        flush_ack_flag_r <= '1';
      else
        flush_ack_flag_r <= '0';
      end if;
    end if;
  end process writer_clock;

end architecture;
