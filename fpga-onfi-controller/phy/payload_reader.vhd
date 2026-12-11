library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

entity payload_reader is
  generic (
    G_WIDTH : positive := 64
  );
  port (
    clk_i        : in  std_logic;
    rst_ni       : in  std_logic;
    fifo_data_i  : in  std_logic_vector(G_WIDTH - 1 downto 0);
    fifo_empty_i : in  std_logic;
    fifo_rd_en_o : out std_logic;
    byte_data_o  : out byte_t;
    byte_valid_o : out std_logic;
    byte_ready_i : in  std_logic
  );
end entity;

architecture rtl of payload_reader is

  signal word_r        : std_logic_vector(G_WIDTH - 1 downto 0);
  signal word_valid_r  : std_logic;
  signal byte_idx_r    : natural range 0 to 7;
  signal load_pending_r : std_logic;

begin

  byte_data_o  <= word_r(byte_idx_r * 8 + 7 downto byte_idx_r * 8)
                  when word_valid_r = '1' else (others => '0');
  byte_valid_o <= word_valid_r;

  fifo_rd_en_o <= '1'
    when word_valid_r = '0' and load_pending_r = '0' and fifo_empty_i = '0'
    else '0';

  read_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      word_r         <= (others => '0');
      word_valid_r   <= '0';
      byte_idx_r     <= 0;
      load_pending_r <= '0';
    elsif rising_edge(clk_i) then
      if load_pending_r = '1' then
        word_r         <= fifo_data_i;
        word_valid_r   <= '1';
        byte_idx_r     <= 0;
        load_pending_r <= '0';
      elsif word_valid_r = '0' and fifo_empty_i = '0' then
        load_pending_r <= '1';
      elsif word_valid_r = '1' and byte_ready_i = '1' then
        if byte_idx_r = 7 then
          word_valid_r <= '0';
          byte_idx_r   <= 0;
        else
          byte_idx_r <= byte_idx_r + 1;
        end if;
      end if;
    end if;
  end process;

end architecture;
