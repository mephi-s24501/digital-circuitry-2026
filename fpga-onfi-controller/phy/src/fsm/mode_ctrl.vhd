library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- tITC, tCS и settle берутся из work.onfi_timings.
entity ModeCtrl is
  port (
    clk_i            : in  std_logic;
    rst_ni           : in  std_logic;
    mode_req_i       : in  onfi_mode_t;
    mode_req_valid_i : in  std_logic;
    mode_ss_o        : out std_logic;
    mode_done_o      : out std_logic;
    mode_ready_o     : out std_logic;
    ce_n_o           : out std_logic;
    clk_en_o         : out std_logic
  );
end entity;

architecture rtl of ModeCtrl is

  type fsm_t is (
    ST_POWER_UP,
    ST_WAIT_STARTUP_CE,
    ST_IDLE,
    ST_DESELECT,
    ST_PARK_CLK,
    ST_SELECT_CLOCK,
    ST_WAIT_SAME_MODE,
    ST_WAIT_INTERFACE,
    ST_SELECT_NAND,
    ST_FINISH
  );
  signal state_r : fsm_t;

  signal mode_r       : onfi_mode_t;
  signal target_r     : onfi_mode_t;
  signal ce_n_r       : std_logic;
  signal clk_en_r     : std_logic;
  signal settle_count_r : std_logic_vector(6 downto 0) := (others => '0');

begin

  mode_ss_o    <= '1' when (mode_r = MODE_SYNC) else '0';
  mode_done_o  <= '1' when (state_r = ST_FINISH) else '0';
  mode_ready_o <= '1' when (state_r = ST_IDLE) else '0';
  ce_n_o       <= ce_n_r;
  clk_en_o     <= clk_en_r;

  -- Процесс 1. Регистр состояния автомата.
  mode_ctrl_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= ST_POWER_UP;
    elsif rising_edge(clk_i) then
      case state_r is
        when ST_POWER_UP =>
          if (settle_count_r = 1) then
            state_r <= ST_WAIT_STARTUP_CE;
          end if;

        -- CE# должен быть активен до разрешения первой команды после сброса.
        when ST_WAIT_STARTUP_CE =>
          if (settle_count_r = 1) then
            state_r <= ST_IDLE;
          end if;

        when ST_IDLE =>
          if (mode_req_valid_i = '1') then
            if (mode_r = mode_req_i) then
              -- Смена режима не требуется, но команда ещё может
              -- обрабатываться NAND (tFEAT/tITC): не завершаем сразу.
              state_r <= ST_WAIT_SAME_MODE;
            else
              state_r <= ST_DESELECT;
            end if;
          end if;

        when ST_WAIT_SAME_MODE =>
          if (settle_count_r = 1) then
            state_r <= ST_FINISH;
          end if;

        when ST_DESELECT =>
          state_r <= ST_PARK_CLK;

        when ST_PARK_CLK =>
          if (settle_count_r = 1) then
            state_r <= ST_SELECT_CLOCK;
          end if;

        when ST_SELECT_CLOCK =>
          state_r <= ST_WAIT_INTERFACE;

        when ST_WAIT_INTERFACE =>
          if (settle_count_r = 1) then
            state_r <= ST_SELECT_NAND;
          end if;

        when ST_SELECT_NAND =>
          if (settle_count_r = 1) then
            state_r <= ST_FINISH;
          end if;

        when ST_FINISH =>
          state_r <= ST_IDLE;
      end case;
    end if;
  end process mode_ctrl_fsm;

  -- Процесс 2. Регистры режима и управляющих выходов.
  mode_ctrl_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      mode_r   <= MODE_ASYNC;
      target_r <= MODE_ASYNC;
      ce_n_r   <= '1';
      clk_en_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = ST_PARK_CLK and settle_count_r = 1) then
        mode_r <= target_r;
      end if;

      if (state_r = ST_IDLE and mode_req_valid_i = '1' and
          mode_r /= mode_req_i) then
        target_r <= mode_req_i;
      end if;

      if (state_r = ST_POWER_UP and settle_count_r = 1) then
        ce_n_r <= '0';
      elsif (state_r = ST_WAIT_INTERFACE and settle_count_r = 1) then
        ce_n_r <= '0';
      elsif (state_r = ST_IDLE and mode_req_valid_i = '1' and
             mode_r /= mode_req_i) then
        ce_n_r <= '1';
      end if;

      if (state_r = ST_DESELECT) then
        clk_en_r <= '0';
      elsif (state_r = ST_SELECT_CLOCK and target_r = MODE_SYNC) then
        clk_en_r <= '1';
      end if;
    end if;
  end process mode_ctrl_clock;

  -- Процесс 3. Счётчик выдержек режима.
  left_count_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      settle_count_r <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C,
                                            settle_count_r'length);
    elsif rising_edge(clk_i) then
      if (state_r = ST_POWER_UP) then
        if (settle_count_r = 1) then
          settle_count_r <= conv_std_logic_vector(T_CS_CYCLES_C,
                                                settle_count_r'length);
        else
          settle_count_r <= settle_count_r - "0000001";
        end if;
      elsif (state_r = ST_WAIT_STARTUP_CE) then
        if (settle_count_r /= 1) then
          settle_count_r <= settle_count_r - "0000001";
        end if;
      elsif (state_r = ST_IDLE) then
        if (mode_req_valid_i = '1' and mode_r = mode_req_i) then
          settle_count_r <= conv_std_logic_vector(
            T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C,
            settle_count_r'length
          );
        end if;
      elsif (state_r = ST_WAIT_SAME_MODE) then
        if (settle_count_r /= 1) then
          settle_count_r <= settle_count_r - "0000001";
        end if;
      elsif (state_r = ST_DESELECT) then
        settle_count_r <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C,
                                              settle_count_r'length);
      elsif (state_r = ST_PARK_CLK) then
        if (settle_count_r /= 1) then
          settle_count_r <= settle_count_r - "0000001";
        end if;
      elsif (state_r = ST_SELECT_CLOCK) then
        settle_count_r <= conv_std_logic_vector(
          T_ITC_CYCLES_C + MODE_SETTLE_CYCLES_C,
          settle_count_r'length
        );
      elsif (state_r = ST_WAIT_INTERFACE) then
        if (settle_count_r = 1) then
          settle_count_r <= conv_std_logic_vector(MODE_SETTLE_CYCLES_C,
                                                settle_count_r'length);
        else
          settle_count_r <= settle_count_r - "0000001";
        end if;
      elsif (state_r = ST_SELECT_NAND) then
        if (settle_count_r /= 1) then
          settle_count_r <= settle_count_r - "0000001";
        end if;
      end if;
    end if;
  end process left_count_clock;

end architecture;
