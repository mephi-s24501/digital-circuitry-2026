library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity cycle_sync is
  generic (
    G_T_CYCLE : positive := 8;
    G_T_HALF  : positive := 4
  );
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;
    req_i  : in  onfi_cycle_req_t;
    rsp_o  : out onfi_cycle_rsp_t;
    bus_o  : out onfi_bus_sync_t;
    dq_in_i : in byte_t;
    dqs_in_i : in std_logic
  );
end entity;

architecture rtl of cycle_sync is

  type state_t is (IDLE, SETUP, ACTIVE, HOLD, DONE);

  signal state_r      : state_t;
  signal kind_r       : onfi_cycle_t;
  signal data_r       : byte_t;
  signal cnt_r        : natural range 0 to 1023;
  signal half_cnt_r   : natural range 0 to 1023;
  signal dqs_r        : std_logic;
  signal busy_r       : std_logic;
  signal done_r       : std_logic;
  signal data_valid_r : std_logic;

begin

  rsp_o.busy       <= busy_r;
  rsp_o.done       <= done_r;
  rsp_o.data       <= data_r;
  rsp_o.data_valid <= data_valid_r;
  rsp_o.data_ready <= '1' when state_r = IDLE else '0';

  bus_o.cle <= '1'
    when state_r /= IDLE and state_r /= DONE and
         (kind_r = CYCLE_CMD or kind_r = CYCLE_DIN or kind_r = CYCLE_DOUT)
    else '0';
  bus_o.ale <= '1'
    when state_r /= IDLE and state_r /= DONE and
         (kind_r = CYCLE_ADDR or kind_r = CYCLE_DIN or kind_r = CYCLE_DOUT)
    else '0';
  bus_o.wr      <= '0' when kind_r = CYCLE_DOUT else '1';
  bus_o.dq_out_h <= data_r;
  bus_o.dq_out_l <= data_r;
  bus_o.dq_oe   <= '1' when kind_r /= CYCLE_DOUT else '0';
  -- DQS: high in idle/CMD/ADDR, toggles on DIN, released on DOUT.
  bus_o.dqs_out_h <= '1'
    when kind_r = CYCLE_CMD or kind_r = CYCLE_ADDR or kind_r = CYCLE_IDLE
    else dqs_r;
  bus_o.dqs_out_l <= '1'
    when kind_r = CYCLE_CMD or kind_r = CYCLE_ADDR or kind_r = CYCLE_IDLE
    else not dqs_r;
  bus_o.dqs_oe  <= '1'
    when state_r /= IDLE and state_r /= DONE and kind_r /= CYCLE_DOUT
    else '0';

  fsm_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r      <= IDLE;
      kind_r       <= CYCLE_IDLE;
      data_r       <= (others => '0');
      cnt_r        <= 0;
      half_cnt_r   <= 0;
      dqs_r        <= '0';
      busy_r       <= '0';
      done_r       <= '0';
      data_valid_r <= '0';
    elsif rising_edge(clk_i) then
      done_r       <= '0';
      data_valid_r <= '0';

      case state_r is
        when IDLE =>
          if req_i.start = '1' then
            kind_r     <= req_i.kind;
            data_r     <= req_i.data;
            cnt_r      <= G_T_CYCLE;
            half_cnt_r <= G_T_HALF;
            dqs_r      <= '1';
            busy_r     <= '1';
            state_r    <= ACTIVE;
          end if;

        when ACTIVE =>
          if half_cnt_r <= 1 then
            half_cnt_r <= G_T_HALF;
            dqs_r      <= not dqs_r;
          else
            half_cnt_r <= half_cnt_r - 1;
          end if;

          if kind_r = CYCLE_DOUT and cnt_r = G_T_CYCLE / 2 then
            data_r       <= dq_in_i;
            data_valid_r <= '1';
          end if;

          if cnt_r <= 1 then
            state_r <= HOLD;
          else
            cnt_r <= cnt_r - 1;
          end if;

        when HOLD =>
          busy_r  <= '0';
          done_r  <= '1';
          state_r <= DONE;

        when DONE =>
          state_r <= IDLE;

        when others =>
          state_r <= IDLE;
      end case;
    end if;
  end process;

end architecture;
