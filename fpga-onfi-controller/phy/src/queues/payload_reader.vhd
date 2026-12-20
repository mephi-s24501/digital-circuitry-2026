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
  signal prefetch_word_s               : std_logic_vector(WIDTH_G - 1 downto 0);
  signal prefetch_bytes_remaining_s    : natural range 0 to BYTES_PER_WORD_C;
  signal prefetch_valid_s              : std_logic;
  signal transaction_bytes_remaining_s : natural range 0 to 65565;
  signal fifo_read_s                    : std_logic;
  signal fifo_read_pending_s            : std_logic;
  signal byte_valid_s                   : std_logic;

begin

  assert WIDTH_G mod BYTE_BITS_C = 0
    report "Payload width must be a whole number of bytes"
    severity failure;

  -- Читаем следующее слово, пока текущее ещё выдаётся: prefetch-слот
  -- свободен, запрос не в полёте, и в транзакции остались байты сверх
  -- уже загруженного текущего слова.
  fifo_read_s <= '1' when rst_ni = '1' and start_i = '0' and
                          transaction_bytes_remaining_s >
                            buffered_bytes_remaining_s and
                          prefetch_valid_s = '0' and
                          fifo_read_pending_s = '0' and
                          fifo_empty_i = '0' else '0';
  byte_valid_s <= '1' when rst_ni = '1' and start_i = '0' and
                           buffered_bytes_remaining_s /= 0 else '0';

  fifo_rd_en_o <= fifo_read_s;
  byte_valid_o <= byte_valid_s;
  byte_data_o  <= fifo_word_shift_s(BYTE_BITS_C - 1 downto 0)
                  when byte_valid_s = '1' else (others => '0');

  read_payload : process (clk_i, rst_ni)
    variable word_v      : std_logic_vector(WIDTH_G - 1 downto 0);
    variable cur_v       : natural range 0 to BYTES_PER_WORD_C;
    variable pf_word_v   : std_logic_vector(WIDTH_G - 1 downto 0);
    variable pf_cnt_v    : natural range 0 to BYTES_PER_WORD_C;
    variable pf_valid_v  : std_logic;
    variable tr_v        : natural range 0 to 65565;
    variable pending_v   : std_logic;
    variable remaining_v : natural range 0 to 65565;
  begin
    if rst_ni = '0' then
      fifo_word_shift_s             <= (others => '0');
      buffered_bytes_remaining_s    <= 0;
      prefetch_word_s               <= (others => '0');
      prefetch_bytes_remaining_s    <= 0;
      prefetch_valid_s              <= '0';
      transaction_bytes_remaining_s <= 0;
      fifo_read_pending_s           <= '0';
    elsif rising_edge(clk_i) then
      word_v     := fifo_word_shift_s;
      cur_v      := buffered_bytes_remaining_s;
      pf_word_v  := prefetch_word_s;
      pf_cnt_v   := prefetch_bytes_remaining_s;
      pf_valid_v := prefetch_valid_s;
      tr_v       := transaction_bytes_remaining_s;
      pending_v  := fifo_read_pending_s;

      if start_i = '1' then
        word_v     := (others => '0');
        cur_v      := 0;
        pf_word_v  := (others => '0');
        pf_cnt_v   := 0;
        pf_valid_v := '0';
        tr_v       := byte_count_i;
        pending_v  := '0';
      else
        -- Normal-mode FIFO: read_data_o обновляется после фронта запроса,
        -- поэтому слово захватывается на следующем такте.
        if pending_v = '1' then
          pf_word_v := fifo_data_i;
          remaining_v := tr_v - cur_v;
          if remaining_v < BYTES_PER_WORD_C then
            pf_cnt_v := remaining_v;
          else
            pf_cnt_v := BYTES_PER_WORD_C;
          end if;
          pf_valid_v := '1';
          pending_v  := '0';
        end if;

        if byte_valid_s = '1' and byte_ready_i = '1' then
          word_v := (BYTE_BITS_C - 1 downto 0 => '0') &
                    word_v(WIDTH_G - 1 downto BYTE_BITS_C);
          cur_v := cur_v - 1;
          tr_v  := tr_v - 1;
        end if;

        -- Текущее слово опустело — переносим prefetch без разрыва потока.
        if cur_v = 0 and pf_valid_v = '1' then
          word_v     := pf_word_v;
          cur_v      := pf_cnt_v;
          pf_valid_v := '0';
          pf_cnt_v   := 0;
        end if;

        if fifo_read_s = '1' then
          pending_v := '1';
        end if;
      end if;

      fifo_word_shift_s             <= word_v;
      buffered_bytes_remaining_s    <= cur_v;
      prefetch_word_s               <= pf_word_v;
      prefetch_bytes_remaining_s    <= pf_cnt_v;
      prefetch_valid_s              <= pf_valid_v;
      transaction_bytes_remaining_s <= tr_v;
      fifo_read_pending_s           <= pending_v;
    end if;
  end process read_payload;

end architecture;
