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
    byte_count_i : in  natural range 0 to 65565;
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

  signal fifo_word_shift_s             : std_logic_vector(WIDTH_G - 1 downto 0);
  signal buffered_bytes_remaining_s    : natural range 0 to BYTES_PER_WORD_C;
  signal transaction_bytes_remaining_s : natural range 0 to 65565;
  signal fifo_read_s                    : std_logic;
  signal fifo_read_pending_s            : std_logic;
  signal byte_valid_s                   : std_logic;

begin

  assert WIDTH_G mod BYTE_BITS_C = 0
    report "Payload width must be a whole number of bytes"
    severity failure;

  fifo_read_s <= '1' when rst_ni = '1' and start_i = '0' and
                          transaction_bytes_remaining_s /= 0 and
                          buffered_bytes_remaining_s = 0 and
                          fifo_read_pending_s = '0' and fifo_empty_i = '0' else '0';
  byte_valid_s <= '1' when rst_ni = '1' and start_i = '0' and
                           buffered_bytes_remaining_s /= 0 else '0';

  fifo_rd_en_o <= fifo_read_s;
  byte_valid_o <= byte_valid_s;
  byte_data_o  <= fifo_word_shift_s(BYTE_BITS_C - 1 downto 0)
                  when byte_valid_s = '1' else (others => '0');

  read_payload : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      fifo_word_shift_s             <= (others => '0');
      buffered_bytes_remaining_s    <= 0;
      transaction_bytes_remaining_s <= 0;
      fifo_read_pending_s           <= '0';
    elsif rising_edge(clk_i) then
      if start_i = '1' then
        fifo_word_shift_s             <= (others => '0');
        buffered_bytes_remaining_s    <= 0;
        transaction_bytes_remaining_s <= byte_count_i;
        fifo_read_pending_s           <= '0';
      elsif fifo_read_s = '1' then
        -- Normal-mode FIFO: read_data_o обновляется после фронта запроса,
        -- поэтому слово захватывается на следующем такте.
        fifo_read_pending_s <= '1';
      elsif fifo_read_pending_s = '1' then
        fifo_word_shift_s <= fifo_data_i;
        if transaction_bytes_remaining_s < BYTES_PER_WORD_C then
          buffered_bytes_remaining_s <= transaction_bytes_remaining_s;
        else
          buffered_bytes_remaining_s <= BYTES_PER_WORD_C;
        end if;
        fifo_read_pending_s <= '0';
      elsif byte_valid_s = '1' and byte_ready_i = '1' then
        fifo_word_shift_s             <= (BYTE_BITS_C - 1 downto 0 => '0') &
                                          fifo_word_shift_s(WIDTH_G - 1 downto BYTE_BITS_C);
        buffered_bytes_remaining_s    <= buffered_bytes_remaining_s - 1;
        transaction_bytes_remaining_s <= transaction_bytes_remaining_s - 1;
      end if;
    end if;
  end process read_payload;

end architecture;
