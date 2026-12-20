library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;

entity PayloadWriter is
  generic (
    WIDTH_G : positive := 64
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

  constant BYTE_BITS_C      : positive := byte_t'length;
  constant BYTES_PER_WORD_C : natural  := WIDTH_G / BYTE_BITS_C;

  signal word_buffer_s                 : std_logic_vector(WIDTH_G - 1 downto 0);
  signal last_fifo_word_s              : std_logic_vector(WIDTH_G - 1 downto 0);
  signal buffered_byte_count_s         : natural range 0 to BYTES_PER_WORD_C;
  signal transaction_bytes_accepted_s  : std_logic_vector(15 downto 0);
  signal flush_input_previous_s        : std_logic;
  signal flush_pending_s               : std_logic;
  signal flush_ack_s                   : std_logic;

  signal flush_requested_s : std_logic;
  signal word_pending_s    : std_logic;
  signal byte_ready_s      : std_logic;
  signal fifo_write_s      : std_logic;

begin

  assert WIDTH_G mod BYTE_BITS_C = 0
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- Remember a pulse until completion and accept a held request only once.
  flush_requested_s <= flush_pending_s or (flush_i and not flush_input_previous_s);
  word_pending_s <= '1' when buffered_byte_count_s = BYTES_PER_WORD_C or
                             (flush_requested_s = '1' and buffered_byte_count_s /= 0) else '0';
  byte_ready_s <= '1' when rst_ni = '1' and clear_i = '0' and flush_i = '0' and
                           flush_pending_s = '0' and buffered_byte_count_s < BYTES_PER_WORD_C else '0';
  fifo_write_s <= '1' when rst_ni = '1' and clear_i = '0' and
                           word_pending_s = '1' and fifo_full_i = '0' else '0';

  byte_ready_o    <= byte_ready_s;
  fifo_wr_en_o    <= fifo_write_s;
  fifo_data_o     <= word_buffer_s when word_pending_s = '1' else last_fifo_word_s;
  flush_ack_o     <= flush_ack_s when clear_i = '0' else '0';
  bytes_written_o <= transaction_bytes_accepted_s;

  write_payload : process (clk_i, rst_ni)
    variable byte_low_bit_v : natural;
  begin
    if rst_ni = '0' then
      word_buffer_s                <= (others => '0');
      last_fifo_word_s             <= (others => '0');
      buffered_byte_count_s        <= 0;
      transaction_bytes_accepted_s <= (others => '0');
      flush_input_previous_s       <= '0';
      flush_pending_s              <= '0';
      flush_ack_s                  <= '0';
    elsif rising_edge(clk_i) then
      flush_input_previous_s <= flush_i;
      flush_ack_s            <= '0';

      if clear_i = '1' then
        word_buffer_s                <= (others => '0');
        last_fifo_word_s             <= (others => '0');
        buffered_byte_count_s        <= 0;
        transaction_bytes_accepted_s <= (others => '0');
        flush_pending_s              <= '0';
      else
        if fifo_write_s = '1' then
          -- Hold the accepted word on the output through the flush acknowledgement.
          last_fifo_word_s      <= word_buffer_s;
          word_buffer_s         <= (others => '0');
          buffered_byte_count_s <= 0;
        elsif byte_valid_i = '1' and byte_ready_s = '1' then
          -- Untouched byte lanes remain zero for a partial word.
          byte_low_bit_v := buffered_byte_count_s * BYTE_BITS_C;
          word_buffer_s(byte_low_bit_v + BYTE_BITS_C - 1 downto byte_low_bit_v) <= byte_data_i;
          buffered_byte_count_s        <= buffered_byte_count_s + 1;
          transaction_bytes_accepted_s <= transaction_bytes_accepted_s + "0000000000000001";
        end if;

        if flush_requested_s = '1' then
          if fifo_write_s = '1' or buffered_byte_count_s = 0 then
            flush_pending_s <= '0';
            flush_ack_s     <= '1';
          else
            flush_pending_s <= '1';
          end if;
        end if;
      end if;
    end if;
  end process write_payload;

end architecture;
