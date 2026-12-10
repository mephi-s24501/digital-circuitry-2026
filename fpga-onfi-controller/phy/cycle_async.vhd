library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity cycle_async is
  generic (
    G_T_CLS : positive := 7;
    G_T_ALS : positive := 7;
    G_T_DS  : positive := 5;
    G_T_WP  : positive := 7;
    G_T_WH  : positive := 4;
    G_T_RP  : positive := 7;
    G_T_REH : positive := 4;
    G_T_REA : positive := 6
  );
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;
    req_i  : in  onfi_cycle_req_t;
    rsp_o  : out onfi_cycle_rsp_t;
    bus_o  : out onfi_bus_async_t;
    dq_in_i : in byte_t
  );
end entity;

architecture rtl of cycle_async is

  type state_t is (IDLE, SETUP, ACTIVE, HOLD, DONE);

  signal state_r    : state_t;
  signal kind_r     : onfi_cycle_t;
  signal data_r     : byte_t;
  signal cnt_r      : natural range 0 to 1023;
  signal busy_r     : std_logic;
  signal done_r     : std_logic;
  signal data_valid_r : std_logic;

  function setup_cycles(kind : onfi_cycle_t) return natural is
  begin
    case kind is
      when CYCLE_CMD  => return G_T_CLS;
      when CYCLE_ADDR => return G_T_ALS;
      when CYCLE_DIN  => return G_T_DS;
      when CYCLE_DOUT => return G_T_RP;
      when others     => return 1;
    end case;
  end function;

  function active_cycles(kind : onfi_cycle_t) return natural is
  begin
    case kind is
      when CYCLE_CMD | CYCLE_ADDR | CYCLE_DIN => return G_T_WP;
      when CYCLE_DOUT                        => return G_T_RP;
      when others                            => return 1;
    end case;
  end function;

  function hold_cycles(kind : onfi_cycle_t) return natural is
  begin
    case kind is
      when CYCLE_CMD | CYCLE_ADDR | CYCLE_DIN => return G_T_WH;
      when CYCLE_DOUT                        => return G_T_REH;
      when others                            => return 1;
    end case;
  end function;

begin

  rsp_o.busy       <= busy_r;
  rsp_o.done       <= done_r;
  rsp_o.data       <= data_r;
  rsp_o.data2      <= (others => '0');
  rsp_o.error      <= '0';
  rsp_o.data_valid <= data_valid_r;
  rsp_o.data_ready <= '1' when state_r = IDLE else '0';

  bus_o.cle <= '1'
    when state_r /= IDLE and state_r /= DONE and kind_r = CYCLE_CMD
    else '0';
  bus_o.ale <= '1'
    when state_r /= IDLE and state_r /= DONE and kind_r = CYCLE_ADDR
    else '0';
  bus_o.we_n <= '0'
    when state_r = ACTIVE and
         (kind_r = CYCLE_CMD or kind_r = CYCLE_ADDR or kind_r = CYCLE_DIN)
    else '1';
  bus_o.re_n <= '0'
    when state_r = ACTIVE and kind_r = CYCLE_DOUT
    else '1';
  bus_o.dq_out <= data_r;
  bus_o.dq_oe <= '1'
    when state_r /= IDLE and state_r /= DONE and kind_r /= CYCLE_DOUT
    else '0';

  fsm_proc : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r        <= IDLE;
      kind_r         <= CYCLE_IDLE;
      data_r         <= (others => '0');
      cnt_r          <= 0;
      busy_r         <= '0';
      done_r         <= '0';
      data_valid_r   <= '0';
    elsif rising_edge(clk_i) then
      done_r       <= '0';
      data_valid_r <= '0';

      case state_r is
        when IDLE =>
          if req_i.start = '1' then
            kind_r  <= req_i.kind;
            data_r  <= req_i.data;
            cnt_r   <= setup_cycles(req_i.kind);
            busy_r  <= '1';
            state_r <= SETUP;
          end if;

        when SETUP =>
          if cnt_r <= 1 then
            cnt_r   <= active_cycles(kind_r);
            state_r <= ACTIVE;
          else
            cnt_r <= cnt_r - 1;
          end if;

        when ACTIVE =>
          if kind_r = CYCLE_DOUT and G_T_REA < G_T_RP and
             cnt_r = G_T_RP - G_T_REA then
            data_r       <= dq_in_i;
            data_valid_r <= '1';
          end if;

          if cnt_r <= 1 then
            cnt_r   <= hold_cycles(kind_r);
            state_r <= HOLD;
          else
            cnt_r <= cnt_r - 1;
          end if;

        when HOLD =>
          if cnt_r <= 1 then
            busy_r  <= '0';
            done_r  <= '1';
            state_r <= DONE;
          else
            cnt_r <= cnt_r - 1;
          end if;

        when DONE =>
          state_r <= IDLE;

        when others =>
          state_r <= IDLE;
      end case;
    end if;
  end process;

end architecture;
