library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;

entity PayloadReader is
  generic (WIDTH_G : positive := 64);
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

  constant BYTE_BITS_C      : positive := byte_t'length;
  constant BYTES_PER_WORD_C : natural  := WIDTH_G / BYTE_BITS_C;

  -- Ширина счётчика байт в 64-битном слове: 0..8 -> 4 бита.
  subtype word_byte_count_t is std_logic_vector(3 downto 0);

  type reader_state_t is (ST_REQUEST_WORD, ST_CAPTURE_WORD, ST_PREFETCHED);
  signal state_s : reader_state_t;

  signal word_shift_s                  : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal word_bytes_remaining_s        : word_byte_count_t := (others => '0');
  signal prefetched_word_s             : std_logic_vector(WIDTH_G - 1 downto 0) := (others => '0');
  signal prefetched_word_byte_count_s  : word_byte_count_t := (others => '0');
  signal transaction_bytes_remaining_s : std_logic_vector(16 downto 0) := (others => '0');

  signal unbuffered_bytes_s : std_logic_vector(16 downto 0) := (others => '0');
  signal fifo_word_bytes_s  : word_byte_count_t := (others => '0');
  signal word_slot_free_s   : std_logic;
  signal fifo_read_s        : std_logic;
  signal byte_valid_s       : std_logic;
  signal byte_accept_s      : std_logic;

begin

  assert (WIDTH_G mod BYTE_BITS_C = 0)
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- Разность не меняется при выдаче байта: оба счётчика уменьшаются вместе.
  unbuffered_bytes_s <= transaction_bytes_remaining_s -
                        ("0000000000000" & word_bytes_remaining_s);
  fifo_word_bytes_s  <= unbuffered_bytes_s(3 downto 0)
                        when (unbuffered_bytes_s < BYTES_PER_WORD_C)
                        else conv_std_logic_vector(BYTES_PER_WORD_C, word_byte_count_t'length);

  -- Следующее слово можно запросить, пока из текущего ещё выдаются байты.
  fifo_read_s <= '1' when (rst_ni = '1' and state_s = ST_REQUEST_WORD and start_i = '0' and
                           unbuffered_bytes_s /= 0 and fifo_empty_i = '0') else '0';
  byte_valid_s <= '1' when (rst_ni = '1' and start_i = '0' and word_bytes_remaining_s /= 0) else '0';
  byte_accept_s <= byte_valid_s and byte_ready_i;
  word_slot_free_s <= '1' when (word_bytes_remaining_s = 0 or
                                (word_bytes_remaining_s = 1 and byte_accept_s = '1')) else '0';

  fifo_rd_en_o <= fifo_read_s;
  byte_valid_o <= byte_valid_s;
  byte_data_o  <= word_shift_s(BYTE_BITS_C - 1 downto 0) when (byte_valid_s = '1') else (others => '0');

  reader_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= ST_REQUEST_WORD;
    elsif (rising_edge(clk_i)) then
      case state_s is
        when ST_REQUEST_WORD =>
          if (fifo_read_s = '1') then
            state_s <= ST_CAPTURE_WORD;
          end if;

        when ST_CAPTURE_WORD =>
          if (start_i = '1' or word_slot_free_s = '1') then
            state_s <= ST_REQUEST_WORD;
          else
            state_s <= ST_PREFETCHED;
          end if;

        when ST_PREFETCHED =>
          if (start_i = '1' or word_slot_free_s = '1') then
            state_s <= ST_REQUEST_WORD;
          end if;
      end case;
    end if;
  end process reader_fsm;

  reader_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      word_shift_s                  <= (others => '0');
      word_bytes_remaining_s        <= (others => '0');
      prefetched_word_s             <= (others => '0');
      prefetched_word_byte_count_s  <= (others => '0');
      transaction_bytes_remaining_s <= (others => '0');
    elsif (rising_edge(clk_i)) then
      if (start_i = '1') then
        word_shift_s           <= (others => '0');
        word_bytes_remaining_s <= (others => '0');
      elsif (state_s = ST_CAPTURE_WORD and word_slot_free_s = '1') then
        -- В normal read захватываем данные на следующем фронте после запроса FIFO.
        word_shift_s           <= fifo_data_i;
        word_bytes_remaining_s <= fifo_word_bytes_s;
      elsif (state_s = ST_PREFETCHED and word_slot_free_s = '1') then
        -- Подменяем слово на том же фронте, на котором приняли последний байт.
        word_shift_s           <= prefetched_word_s;
        word_bytes_remaining_s <= prefetched_word_byte_count_s;
      elsif (byte_accept_s = '1') then
        word_shift_s           <= (BYTE_BITS_C - 1 downto 0 => '0') & word_shift_s(WIDTH_G - 1 downto BYTE_BITS_C);
        word_bytes_remaining_s <= word_bytes_remaining_s - 1;
      end if;

      if (start_i = '1') then
        prefetched_word_s <= (others => '0');
      elsif (state_s = ST_CAPTURE_WORD and word_slot_free_s = '0') then
        prefetched_word_s <= fifo_data_i;
      end if;

      if (start_i = '1' or (state_s = ST_PREFETCHED and word_slot_free_s = '1')) then
        prefetched_word_byte_count_s <= (others => '0');
      elsif (state_s = ST_CAPTURE_WORD and word_slot_free_s = '0') then
        prefetched_word_byte_count_s <= fifo_word_bytes_s;
      end if;

      if (start_i = '1') then
        transaction_bytes_remaining_s <= byte_count_i;
      elsif (byte_accept_s = '1') then
        transaction_bytes_remaining_s <= transaction_bytes_remaining_s - 1;
      end if;
    end if;
  end process reader_clock;

end architecture;
