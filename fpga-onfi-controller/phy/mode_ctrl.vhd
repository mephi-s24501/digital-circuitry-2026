library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_phy_pkg.all;

entity mode_ctrl is
  generic (
    G_T_ITC_CYCLES : positive := 125;
    G_SETTLE_CYCLES : positive := 16
  );
  port (
    clk_i, rst_ni : in std_logic;
    mode_req_i : in onfi_mode_t;
    mode_req_valid_i : in std_logic;
    mode_ss_o, mode_done_o : out std_logic;
    ce_n_o, clk_en_o, dqs_high_o : out std_logic
  );
end entity;

architecture rtl of mode_ctrl is
  type state_t is (POWER_UP, IDLE, DESELECT, PARK_CLK, SELECT_CLOCK,
                   WAIT_INTERFACE, SELECT_NAND, FINISH);
  signal state_r : state_t;
  signal mode_r, target_r : onfi_mode_t;
  signal ce_n_r, clk_en_r : std_logic;
  signal left_r : natural;
begin
  mode_ss_o <= '1' when mode_r = MODE_SYNC else '0';
  mode_done_o <= '1' when state_r = FINISH else '0';
  ce_n_o <= ce_n_r;
  clk_en_o <= clk_en_r;
  dqs_high_o <= '1' when mode_r = MODE_ASYNC or ce_n_r = '1' else '0';

  process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= POWER_UP;
      mode_r <= MODE_ASYNC;
      target_r <= MODE_ASYNC;
      ce_n_r <= '1';
      clk_en_r <= '0';
      left_r <= G_SETTLE_CYCLES;
    elsif rising_edge(clk_i) then
      case state_r is
        when POWER_UP =>
          if left_r = 1 then
            ce_n_r <= '0';
            state_r <= IDLE;
          else
            left_r <= left_r - 1;
          end if;
        when IDLE =>
          if mode_req_valid_i = '1' then
            if mode_r = mode_req_i then
              state_r <= FINISH;
            else
              target_r <= mode_req_i;
              ce_n_r <= '1';
              state_r <= DESELECT;
            end if;
          end if;
        when DESELECT =>
          clk_en_r <= '0';
          left_r <= G_SETTLE_CYCLES;
          state_r <= PARK_CLK;
        when PARK_CLK =>
          if left_r = 1 then
            mode_r <= target_r;
            state_r <= SELECT_CLOCK;
          else
            left_r <= left_r - 1;
          end if;
        when SELECT_CLOCK =>
          if target_r = MODE_SYNC then
            clk_en_r <= '1';
          end if;
          left_r <= G_T_ITC_CYCLES + G_SETTLE_CYCLES;
          state_r <= WAIT_INTERFACE;
        when WAIT_INTERFACE =>
          if left_r = 1 then
            ce_n_r <= '0';
            left_r <= G_SETTLE_CYCLES;
            state_r <= SELECT_NAND;
          else
            left_r <= left_r - 1;
          end if;
        when SELECT_NAND =>
          if left_r = 1 then
            state_r <= FINISH;
          else
            left_r <= left_r - 1;
          end if;
        when FINISH =>
          state_r <= IDLE;
      end case;
    end if;
  end process;
end architecture;
