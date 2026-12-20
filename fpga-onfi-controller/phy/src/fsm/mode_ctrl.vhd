library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- tITC, tCS и settle берутся из work.onfi_timings.
entity mode_ctrl is
  port (
    clk_i, rst_ni : in std_logic;
    mode_req_i : in onfi_mode_t;
    mode_req_valid_i : in std_logic;
    mode_ss_o, mode_done_o : out std_logic;
    mode_ready_o : out std_logic;
    ce_n_o, clk_en_o : out std_logic
  );
end entity;

architecture rtl of mode_ctrl is

  type state_t is (
    POWER_UP,
    WAIT_STARTUP_CE,
    IDLE,
    DESELECT,
    PARK_CLK,
    SELECT_CLOCK,
    WAIT_SAME_MODE,
    WAIT_INTERFACE,
    SELECT_NAND,
    FINISH
  );
  signal state_r : state_t;
  signal mode_r   : onfi_mode_t;
  signal target_r : onfi_mode_t;
  signal ce_n_r   : std_logic;
  signal clk_en_r : std_logic;
  signal left_r   : natural range 0 to T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C;

begin

  mode_ss_o  <= '1' when mode_r = MODE_SYNC else '0';
  mode_done_o <= '1' when state_r = FINISH else '0';
  mode_ready_o <= '1' when state_r = IDLE else '0';
  ce_n_o     <= ce_n_r;
  clk_en_o   <= clk_en_r;

  process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r  <= POWER_UP;
      mode_r   <= MODE_ASYNC;
      target_r <= MODE_ASYNC;
      ce_n_r   <= '1';
      clk_en_r <= '0';
      left_r   <= MODE_SETTLE_CYCLES_C;
    elsif rising_edge(clk_i) then
      case state_r is
        when POWER_UP =>
          if left_r = 1 then
            ce_n_r  <= '0';
            left_r  <= T_CS_CYCLES_C;
            state_r <= WAIT_STARTUP_CE;
          else
            left_r <= left_r - 1;
          end if;

        -- CE# должен быть активен до разрешения первой команды после сброса.
        when WAIT_STARTUP_CE =>
          if left_r = 1 then
            state_r <= IDLE;
          else
            left_r <= left_r - 1;
          end if;

        when IDLE =>
          if mode_req_valid_i = '1' then
            if mode_r = mode_req_i then
              -- Смена режима не требуется, но команда ещё может
              -- обрабатываться NAND (tFEAT/tITC): не завершаем сразу.
              left_r  <= T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C;
              state_r <= WAIT_SAME_MODE;
            else
              target_r <= mode_req_i;
              ce_n_r   <= '1';
              state_r  <= DESELECT;
            end if;
          end if;

        when WAIT_SAME_MODE =>
          if left_r = 1 then
            state_r <= FINISH;
          else
            left_r <= left_r - 1;
          end if;

        when DESELECT =>
          clk_en_r <= '0';
          left_r   <= MODE_SETTLE_CYCLES_C;
          state_r  <= PARK_CLK;

        when PARK_CLK =>
          if left_r = 1 then
            mode_r  <= target_r;
            state_r <= SELECT_CLOCK;
          else
            left_r <= left_r - 1;
          end if;

        when SELECT_CLOCK =>
          if target_r = MODE_SYNC then
            clk_en_r <= '1';
          end if;
          left_r  <= T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C;
          state_r <= WAIT_INTERFACE;

        when WAIT_INTERFACE =>
          if left_r = 1 then
            ce_n_r  <= '0';
            left_r  <= MODE_SETTLE_CYCLES_C;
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
