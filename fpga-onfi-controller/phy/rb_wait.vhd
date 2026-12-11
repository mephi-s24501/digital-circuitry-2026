library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity rb_wait is
  generic (
    G_TIMEOUT_CYCLES : positive := 625000
  );
  port (
    clk_i     : in  std_logic;
    rst_ni    : in  std_logic;
    start_i   : in  std_logic;
    rb_n_i    : in  std_logic;
    busy_o    : out std_logic;
    ready_o   : out std_logic;
    timeout_o : out std_logic
  );
end entity;

architecture rtl of rb_wait is

  signal rb_meta_r : std_logic;
  signal rb_sync_r : std_logic;
  signal busy_r    : std_logic;
  signal ready_r   : std_logic;
  signal timeout_r : std_logic;
  signal count_r   : unsigned(31 downto 0);

begin

  busy_o    <= busy_r;
  ready_o   <= ready_r;
  timeout_o <= timeout_r;

  sync_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      rb_meta_r <= '1';
      rb_sync_r <= '1';
    elsif rising_edge(clk_i) then
      rb_meta_r <= rb_n_i;
      rb_sync_r <= rb_meta_r;
    end if;
  end process;

  wait_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      busy_r    <= '0';
      ready_r   <= '0';
      timeout_r <= '0';
      count_r   <= (others => '0');
    elsif rising_edge(clk_i) then
      ready_r   <= '0';
      timeout_r <= '0';

      if start_i = '1' and busy_r = '0' then
        busy_r  <= '1';
        count_r <= (others => '0');
      elsif busy_r = '1' then
        if rb_sync_r = '1' then
          busy_r  <= '0';
          ready_r <= '1';
        elsif count_r >= to_unsigned(G_TIMEOUT_CYCLES - 1, count_r'length) then
          busy_r    <= '0';
          timeout_r <= '1';
        else
          count_r <= count_r + 1;
        end if;
      end if;
    end if;
  end process;

end architecture;
