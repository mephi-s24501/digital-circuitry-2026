library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- tITC, tCS и settle берутся из work.onfi_timings.
entity ModeCtrl is
  port (
    clk_i         : in  std_logic;
    rst_ni        : in  std_logic;
    mode_req_i : in onfi_mode_t;
    mode_req_valid_i : in std_logic;
    mode_ss_o     : out std_logic;
    mode_done_o   : out std_logic;
    mode_ready_o : out std_logic;
    ce_n_o        : out std_logic;
    clk_en_o      : out std_logic
  );
end entity;

architecture rtl of ModeCtrl is

  type fsm_t is (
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
  signal state_s : fsm_t;
  signal mode_s   : onfi_mode_t;
  signal target_s : onfi_mode_t;
  signal ce_n_s   : std_logic;
  signal clk_en_s : std_logic;
  signal left_s   : std_logic_vector(6 downto 0) := (others => '0');

begin

  mode_ss_o  <= '1' when mode_s = MODE_SYNC else '0';
  mode_done_o <= '1' when state_s = FINISH else '0';
  mode_ready_o <= '1' when state_s = IDLE else '0';
  ce_n_o     <= ce_n_s;
  clk_en_o   <= clk_en_s;

  mode_ctrl_clock : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_s  <= POWER_UP;
      mode_s   <= MODE_ASYNC;
      target_s <= MODE_ASYNC;
      ce_n_s   <= '1';
      clk_en_s <= '0';
      left_s   <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C, left_s'length);
    elsif rising_edge(clk_i) then
      case state_s is
        when POWER_UP =>
          if left_s = 1 then
            ce_n_s  <= '0';
            left_s  <= conv_std_logic_vector(T_CS_CYCLES_C, left_s'length);
            state_s <= WAIT_STARTUP_CE;
          else
            left_s <= left_s - "0000001";
          end if;

        -- CE# должен быть активен до разрешения первой команды после сброса.
        when WAIT_STARTUP_CE =>
          if left_s = 1 then
            state_s <= IDLE;
          else
            left_s <= left_s - "0000001";
          end if;

        when IDLE =>
          if mode_req_valid_i = '1' then
            if mode_s = mode_req_i then
              -- Смена режима не требуется, но команда ещё может
              -- обрабатываться NAND (tFEAT/tITC): не завершаем сразу.
              left_s  <= conv_std_logic_vector(T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C, left_s'length);
              state_s <= WAIT_SAME_MODE;
            else
              target_s <= mode_req_i;
              ce_n_s   <= '1';
              state_s  <= DESELECT;
            end if;
          end if;

        when WAIT_SAME_MODE =>
          if left_s = 1 then
            state_s <= FINISH;
          else
            left_s <= left_s - "0000001";
          end if;

        when DESELECT =>
          clk_en_s <= '0';
          left_s   <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C, left_s'length);
          state_s  <= PARK_CLK;

        when PARK_CLK =>
          if left_s = 1 then
            mode_s  <= target_s;
            state_s <= SELECT_CLOCK;
          else
            left_s <= left_s - "0000001";
          end if;

        when SELECT_CLOCK =>
          if target_s = MODE_SYNC then
            clk_en_s <= '1';
          end if;
          left_s  <= conv_std_logic_vector(T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C, left_s'length);
          state_s <= WAIT_INTERFACE;

        when WAIT_INTERFACE =>
          if left_s = 1 then
            ce_n_s  <= '0';
            left_s  <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C, left_s'length);
            state_s <= SELECT_NAND;
          else
            left_s <= left_s - "0000001";
          end if;

        when SELECT_NAND =>
          if left_s = 1 then
            state_s <= FINISH;
          else
            left_s <= left_s - "0000001";
          end if;

        when FINISH =>
          state_s <= IDLE;
      end case;
    end if;
  end process mode_ctrl_clock;

end architecture;
