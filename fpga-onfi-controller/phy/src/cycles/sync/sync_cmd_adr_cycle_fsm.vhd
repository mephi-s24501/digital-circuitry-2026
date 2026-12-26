library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- SDR-цикл CMD/ADDR в ONFI Sync Mode 5 (NAND CLK 100 МГц).
-- Один байт выставляется на шину на один такт clk_i. OnfiIo регистрирует
-- управление и DQ, поэтому байт появляется на пинах в следующем такте и
-- защёлкивается NAND на rising NAND CLK через полпериода.
-- Между байтами FSM проходит DRIVE -> GAP -> LOAD -> DRIVE, что даёт
-- минимум 30 нс между активными фронтами NAND CLK (tCAD = 25 нс).
entity SyncCmdAdrCycleFsm is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    start_i : in  std_logic;
    cle_i   : in  std_logic;
    ale_i   : in  std_logic;
    len_i   : in  std_logic_vector(15 downto 0);
    done_o  : out std_logic;

    wr_byte_data_i  : in  byte_t;
    wr_byte_valid_i : in  std_logic;
    wr_byte_ready_o : out std_logic;

    bus_o : out onfi_bus_sync_t
  );
end entity;

architecture rtl of SyncCmdAdrCycleFsm is

  type fsm_t is (
    IDLE_STATE,
    LOAD_STATE,
    DRIVE_STATE,
    GAP_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal byte_r       : byte_t;
  signal bytes_left_count_r : std_logic_vector(15 downto 0);
  signal wr_byte_ready_s   : std_logic;
  signal done_flag_r       : std_logic;
  signal bus_cle_r      : std_logic;
  signal bus_ale_r      : std_logic;
  signal bus_dq_out_h_r : byte_t;
  signal bus_dq_out_l_r : byte_t;
  signal bus_dq_oe_r    : std_logic;

  signal wr_byte_fire_cmb_s  : std_logic;
  signal zero_len_cmb_s : std_logic;

begin

  wr_byte_ready_s        <= '1' when (state_r = LOAD_STATE) else '0';
  wr_byte_fire_cmb_s     <= wr_byte_valid_i and wr_byte_ready_s;
  zero_len_cmb_s    <= '1' when (len_i = 0) else '0';

  wr_byte_ready_o <= wr_byte_ready_s;
  done_o     <= done_flag_r;
  bus_o.cle       <= bus_cle_r;
  bus_o.ale       <= bus_ale_r;
  bus_o.wr        <= '1';
  bus_o.dq_out_h  <= bus_dq_out_h_r;
  bus_o.dq_out_l  <= bus_dq_out_l_r;
  bus_o.dq_oe     <= bus_dq_oe_r;
  bus_o.dqs_out_h <= '0';
  bus_o.dqs_out_l <= '0';
  bus_o.dqs_oe    <= '0';

  -- Процесс 1. Регистр состояния автомата.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if (start_i = '1') then
            if (zero_len_cmb_s = '1') then
              state_r <= DONE_STATE;
            else
              state_r <= LOAD_STATE;
            end if;
          end if;

        when LOAD_STATE =>
          if (wr_byte_fire_cmb_s = '1') then
            state_r <= DRIVE_STATE;
          end if;

        when DRIVE_STATE =>
          state_r <= GAP_STATE;

        when GAP_STATE =>
          if (bytes_left_count_r = 0) then
            state_r <= DONE_STATE;
          else
            state_r <= LOAD_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Захват байта.
  byte_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      byte_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1') then
        byte_r <= wr_byte_data_i;
      end if;
    end if;
  end process byte_clock;

  -- Процесс 3. Счётчик оставшихся байт.
  bytes_left_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_left_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1') then
        bytes_left_count_r <= len_i;
      elsif (state_r = LOAD_STATE and wr_byte_fire_cmb_s = '1' and
             bytes_left_count_r /= 0) then
        bytes_left_count_r <= bytes_left_count_r - x"0001";
      end if;
    end if;
  end process bytes_left_clock;

  -- Процесс 4. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and start_i = '1' and
          zero_len_cmb_s = '1') then
        done_flag_r <= '1';
      elsif (state_r = GAP_STATE and bytes_left_count_r = 0) then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process done_clock;

  -- Процесс 5. Формирование шины.
  bus_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bus_cle_r      <= '0';
      bus_ale_r      <= '0';
      bus_dq_out_h_r <= x"FF";
      bus_dq_out_l_r <= x"FF";
      bus_dq_oe_r    <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = DRIVE_STATE) then
        bus_cle_r <= cle_i;
      else
        bus_cle_r <= '0';
      end if;

      if (state_r = DRIVE_STATE) then
        bus_ale_r <= ale_i;
      else
        bus_ale_r <= '0';
      end if;

      if (state_r = DRIVE_STATE) then
        bus_dq_out_h_r <= byte_r;
      else
        bus_dq_out_h_r <= x"FF";
      end if;

      if (state_r = DRIVE_STATE) then
        bus_dq_out_l_r <= byte_r;
      else
        bus_dq_out_l_r <= x"FF";
      end if;

      if (state_r = DRIVE_STATE) then
        bus_dq_oe_r <= '1';
      else
        bus_dq_oe_r <= '0';
      end if;
    end if;
  end process bus_clock;

end architecture;
