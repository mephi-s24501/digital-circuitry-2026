library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;

entity payload_writer is
  generic (
    G_WIDTH : positive := 64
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
    fifo_data_o    : out std_logic_vector(G_WIDTH - 1 downto 0);
    fifo_wr_en_o   : out std_logic;
    fifo_full_i    : in  std_logic;
    bytes_written_o : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of payload_writer is

  constant C_BYTES_PER_WORD : positive := G_WIDTH / 8;

  signal acc_r          : std_logic_vector(G_WIDTH - 1 downto 0);
  signal cnt_r          : natural range 0 to C_BYTES_PER_WORD;
  signal total_r        : unsigned(15 downto 0);
  signal push_pending_r : std_logic;
  signal flush_pending_r : std_logic;
  signal fifo_wr_en_r   : std_logic;
  signal fifo_data_r    : std_logic_vector(G_WIDTH - 1 downto 0);
  signal flush_ack_r    : std_logic;
  signal byte_ready_r   : std_logic;

begin

  assert G_WIDTH mod 8 = 0 report "Payload width must be a whole number of bytes" severity failure;

  byte_ready_o    <= byte_ready_r;
  fifo_wr_en_o    <= fifo_wr_en_r;
  fifo_data_o     <= fifo_data_r;
  flush_ack_o     <= flush_ack_r;
  bytes_written_o <= std_logic_vector(total_r);

  byte_ready_r <= '1'
    when cnt_r < C_BYTES_PER_WORD and push_pending_r = '0' and flush_pending_r = '0'
    else '0';

  write_proc : process (clk_i, rst_ni)
    variable acc_v : std_logic_vector(G_WIDTH - 1 downto 0);
  begin
    if rst_ni = '0' then
      acc_r           <= (others => '0');
      cnt_r           <= 0;
      total_r         <= (others => '0');
      push_pending_r  <= '0';
      flush_pending_r <= '0';
      fifo_wr_en_r    <= '0';
      fifo_data_r     <= (others => '0');
      flush_ack_r     <= '0';
    elsif rising_edge(clk_i) then
      fifo_wr_en_r <= '0';
      flush_ack_r  <= '0';
      fifo_data_r  <= acc_r;

      if clear_i = '1' then
        total_r <= (others => '0');
      end if;

      if push_pending_r = '1' then
        if fifo_full_i = '0' then
          fifo_wr_en_r   <= '1';
          fifo_data_r    <= acc_r;
          push_pending_r <= '0';
          acc_r          <= (others => '0');
          cnt_r          <= 0;
        end if;
      elsif flush_pending_r = '1' then
        if fifo_full_i = '0' then
          fifo_wr_en_r    <= '1';
          fifo_data_r     <= acc_r;
          flush_pending_r <= '0';
          flush_ack_r     <= '1';
          acc_r           <= (others => '0');
          cnt_r           <= 0;
        end if;
      elsif byte_valid_i = '1' and byte_ready_r = '1' then
        acc_v := acc_r;
        acc_v(cnt_r * 8 + 7 downto cnt_r * 8) := byte_data_i;
        acc_r   <= acc_v;
        total_r <= total_r + 1;
        if cnt_r = C_BYTES_PER_WORD - 1 then
          cnt_r          <= C_BYTES_PER_WORD;
          push_pending_r <= '1';
        else
          cnt_r <= cnt_r + 1;
        end if;
      elsif flush_i = '1' and cnt_r /= 0 then
        flush_pending_r <= '1';
      elsif flush_i = '1' and cnt_r = 0 then
        flush_ack_r <= '1';
      end if;
    end if;
  end process;

end architecture;
