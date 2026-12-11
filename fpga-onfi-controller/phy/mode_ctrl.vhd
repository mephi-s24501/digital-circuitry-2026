library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.onfi_phy_pkg.all;

entity mode_ctrl is
  generic (
    G_T_ITC_CYCLES : positive := 125
  );
  port (
    clk_i            : in  std_logic;
    rst_ni           : in  std_logic;
    mode_req_i       : in  onfi_mode_t;
    mode_req_valid_i : in  std_logic;
    mode_ss_o        : out std_logic;
    mode_busy_o      : out std_logic;
    mode_done_o      : out std_logic;
    ce_n_o           : out std_logic;
    clk_en_o         : out std_logic;
    dqs_high_o       : out std_logic
  );
end entity;

architecture rtl of mode_ctrl is

  signal mode_r     : onfi_mode_t;
  signal busy_r     : std_logic;
  signal done_r     : std_logic;
  signal ce_n_r     : std_logic;
  signal clk_en_r   : std_logic;
  signal cnt_r      : natural range 0 to G_T_ITC_CYCLES;

begin

  mode_ss_o   <= '1' when mode_r = MODE_SYNC else '0';
  mode_busy_o <= busy_r;
  mode_done_o <= done_r;
  ce_n_o      <= ce_n_r;
  clk_en_o    <= clk_en_r;
  dqs_high_o  <= '1' when mode_r = MODE_ASYNC else '0';

  mode_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      mode_r   <= MODE_ASYNC;
      busy_r   <= '0';
      done_r   <= '0';
      ce_n_r   <= '0';
      clk_en_r <= '0';
      cnt_r    <= 0;
    elsif rising_edge(clk_i) then
      done_r <= '0';

      if busy_r = '0' then
        if mode_req_valid_i = '1' and mode_req_i /= mode_r then
          busy_r   <= '1';
          ce_n_r   <= '1';
          clk_en_r <= '0';
          cnt_r    <= G_T_ITC_CYCLES;
        end if;
      else
        if cnt_r <= 1 then
          mode_r   <= mode_req_i;
          busy_r   <= '0';
          done_r   <= '1';
          ce_n_r   <= '0';
          clk_en_r <= '1';
        else
          cnt_r <= cnt_r - 1;
        end if;
      end if;
    end if;
  end process;

end architecture;
