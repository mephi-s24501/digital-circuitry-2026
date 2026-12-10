library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

entity payload_reader is
  generic (G_WIDTH : positive := 64);
  port (
    clk_i        : in  std_logic;
    rst_ni       : in  std_logic;
    start_i      : in  std_logic;
    byte_count_i : in  natural range 0 to 65565;
    fifo_data_i  : in  std_logic_vector(G_WIDTH - 1 downto 0);
    fifo_empty_i : in  std_logic;
    fifo_rd_en_o : out std_logic;
    byte_data_o  : out byte_t;
    byte_valid_o : out std_logic;
    byte_ready_i : in  std_logic
  );
end entity;

architecture rtl of payload_reader is
  constant C_BYTES_PER_WORD : positive := G_WIDTH / 8;
  signal word_r : std_logic_vector(G_WIDTH - 1 downto 0);
  signal word_valid_r, load_pending_r : std_logic;
  signal byte_idx_r : natural range 0 to C_BYTES_PER_WORD - 1;
  signal bytes_left_r : natural range 0 to 65565;
begin
  assert G_WIDTH mod 8 = 0 report "Payload width must be a whole number of bytes" severity failure;

  fifo_rd_en_o <= '1' when bytes_left_r /= 0 and word_valid_r = '0' and
                           load_pending_r = '0' and fifo_empty_i = '0' else '0';
  byte_data_o <= word_r(byte_idx_r * 8 + 7 downto byte_idx_r * 8);
  byte_valid_o <= word_valid_r;

  process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      word_r <= (others => '0');
      word_valid_r <= '0';
      load_pending_r <= '0';
      byte_idx_r <= 0;
      bytes_left_r <= 0;
    elsif rising_edge(clk_i) then
      if start_i = '1' then
        bytes_left_r <= byte_count_i;
      elsif load_pending_r = '1' then
        -- The FIFO exposes the popped word after the read edge.
        word_r <= fifo_data_i;
        word_valid_r <= '1';
        load_pending_r <= '0';
      elsif fifo_rd_en_o = '1' then
        load_pending_r <= '1';
      elsif word_valid_r = '1' and byte_ready_i = '1' then
        bytes_left_r <= bytes_left_r - 1;
        if bytes_left_r = 1 or byte_idx_r = C_BYTES_PER_WORD - 1 then
          word_valid_r <= '0';
          byte_idx_r <= 0;
        else
          byte_idx_r <= byte_idx_r + 1;
        end if;
      end if;
    end if;
  end process;
end architecture;
