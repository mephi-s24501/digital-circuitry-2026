library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity cycle_sync is
  generic (G_DQS_TIMEOUT_CYCLES : positive := 128);
  port (
    clk_i, clk_onfi_i, rst_ni : in std_logic;
    req_i : in onfi_cycle_req_t;
    rsp_o : out onfi_cycle_rsp_t;
    bus_o : out onfi_bus_sync_t;
    dq_in_i : in byte_t;
    dqs_in_i : in std_logic
  );
end entity;

architecture rtl of cycle_sync is
  type state_t is (IDLE, CMD_SETUP, CMD_ACTIVE, CMD_HOLD,
                   WRITE_PREAMBLE, WRITE_QUALIFY, WRITE_PAIR, WRITE_POSTAMBLE,
                   READ_RELEASE, READ_TURN, READ_QUALIFY, READ_CAPTURE,
                   READ_DRAIN, READ_RESTORE, DONE);
  signal state_r : state_t;
  signal kind_r : onfi_cycle_t;
  signal first_r, second_r : byte_t;
  signal error_r, last_r, read_open_r, write_open_r : std_logic;
  signal dqs_prev_r, sample_pending_r, first_sampled_r : std_logic;
  signal onfi_meta_r, onfi_sync_r, onfi_prev_r, period_tick_s : std_logic;
  signal period_count_r : natural range 0 to 3;
  signal read_wait_r : natural range 0 to G_DQS_TIMEOUT_CYCLES;
begin
  -- Controls change after CLK rising and before the next rising edge.
  -- DQ is launched by the -90 degree clock, DQS by CLK itself.
  period_tick_s <= onfi_sync_r and not onfi_prev_r;

  rsp_o.busy <= '0' when state_r = IDLE or state_r = DONE else '1';
  rsp_o.done <= '1' when state_r = DONE else '0';
  rsp_o.data <= first_r;
  rsp_o.data2 <= second_r;
  rsp_o.data_valid <= '1' when state_r = DONE and
    kind_r = CYCLE_DOUT and error_r = '0' else '0';
  rsp_o.error <= error_r when state_r = DONE else '0';
  rsp_o.data_ready <= '1' when state_r = IDLE else '0';

  bus_o.cle <= '1' when (state_r = CMD_ACTIVE and kind_r = CYCLE_CMD) or
    state_r = WRITE_QUALIFY or state_r = READ_QUALIFY else '0';
  bus_o.ale <= '1' when (state_r = CMD_ACTIVE and kind_r = CYCLE_ADDR) or
    state_r = WRITE_QUALIFY or state_r = READ_QUALIFY else '0';
  bus_o.wr <= not read_open_r;
  bus_o.dq_out_h <= first_r;
  bus_o.dq_out_l <= second_r when kind_r = CYCLE_DIN else first_r;
  bus_o.dq_oe <= '1' when state_r = CMD_SETUP or state_r = CMD_ACTIVE or
    state_r = CMD_HOLD or state_r = WRITE_PREAMBLE or state_r = WRITE_QUALIFY or
    state_r = WRITE_PAIR or state_r = WRITE_POSTAMBLE else '0';

  bus_o.dqs_oe <= '0' when read_open_r = '1' or state_r = READ_RELEASE or
    state_r = READ_RESTORE else '1';
  bus_o.dqs_out_h <= '1' when write_open_r = '0' or state_r = WRITE_PAIR else '0';
  bus_o.dqs_out_l <= not write_open_r;

  -- Sample the PLL reference halfway between logic-clock rising edges.
  process (clk_i)
  begin
    if falling_edge(clk_i) then
      onfi_meta_r <= clk_onfi_i;
    end if;
  end process;

  process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= IDLE;
      kind_r <= CYCLE_IDLE;
      first_r <= (others => '0');
      second_r <= (others => '0');
      error_r <= '0';
      last_r <= '1';
      read_open_r <= '0';
      write_open_r <= '0';
      dqs_prev_r <= '0';
      sample_pending_r <= '0';
      first_sampled_r <= '0';
      onfi_sync_r <= '0';
      onfi_prev_r <= '0';
      period_count_r <= 0;
      read_wait_r <= 0;
    elsif rising_edge(clk_i) then
      onfi_sync_r <= onfi_meta_r;
      onfi_prev_r <= onfi_sync_r;
      dqs_prev_r <= dqs_in_i;

      case state_r is
        when IDLE =>
          if req_i.start = '1' then
            kind_r <= req_i.kind;
            last_r <= req_i.last;
            first_r <= req_i.data;
            if req_i.repeat = '1' then
              second_r <= req_i.data;
            else
              second_r <= req_i.data2;
            end if;
            error_r <= '0';
            case req_i.kind is
              when CYCLE_CMD | CYCLE_ADDR => state_r <= CMD_SETUP;
              when CYCLE_DIN =>
                if write_open_r = '0' then
                  period_count_r <= 2;
                else
                  period_count_r <= 0;
                end if;
                write_open_r <= '1';
                state_r <= WRITE_PREAMBLE;
              when CYCLE_DOUT =>
                if read_open_r = '1' then
                  state_r <= READ_TURN;
                else
                  state_r <= READ_RELEASE;
                end if;
              when CYCLE_IDLE => state_r <= DONE;
            end case;
          end if;

        when CMD_SETUP =>
          if period_tick_s = '1' then
            state_r <= CMD_ACTIVE;
          end if;
        when CMD_ACTIVE =>
          if period_tick_s = '1' then
            state_r <= CMD_HOLD;
          end if;
        when CMD_HOLD =>
          if period_tick_s = '1' then
            state_r <= DONE;
          end if;

        when WRITE_PREAMBLE =>
          if period_tick_s = '1' then
            if period_count_r = 0 then
              state_r <= WRITE_QUALIFY;
            else
              period_count_r <= period_count_r - 1;
            end if;
          end if;
        when WRITE_QUALIFY =>
          if period_tick_s = '1' then
            state_r <= WRITE_PAIR;
          end if;
        when WRITE_PAIR =>
          if period_tick_s = '1' then
            if last_r = '1' then
              period_count_r <= 2;
              state_r <= WRITE_POSTAMBLE;
            else
              state_r <= DONE;
            end if;
          end if;
        when WRITE_POSTAMBLE =>
          if period_tick_s = '1' then
            if period_count_r = 0 then
              write_open_r <= '0';
              state_r <= DONE;
            else
              period_count_r <= period_count_r - 1;
            end if;
          end if;

        when READ_RELEASE =>
          if period_tick_s = '1' then
            read_open_r <= '1';
            state_r <= READ_TURN;
          end if;
        when READ_TURN =>
          if period_tick_s = '1' then
            state_r <= READ_QUALIFY;
          end if;
        when READ_QUALIFY =>
          if period_tick_s = '1' then
            sample_pending_r <= '0';
            first_sampled_r <= '0';
            read_wait_r <= 0;
            state_r <= READ_CAPTURE;
          end if;
        when READ_CAPTURE =>
          if sample_pending_r = '1' then
            sample_pending_r <= '0';
            if first_sampled_r = '0' then
              first_r <= dq_in_i;
              first_sampled_r <= '1';
            else
              second_r <= dq_in_i;
              if last_r = '1' then
                period_count_r <= 2;
                state_r <= READ_DRAIN;
              else
                state_r <= DONE;
              end if;
            end if;
          elsif (first_sampled_r = '0' and dqs_prev_r = '0' and dqs_in_i = '1') or
                (first_sampled_r = '1' and dqs_prev_r = '1' and dqs_in_i = '0') then
            -- Sample one 125 MHz tick after the sampled DQS transition.
            sample_pending_r <= '1';
          elsif read_wait_r = G_DQS_TIMEOUT_CYCLES - 1 then
            error_r <= '1';
            period_count_r <= 2;
            state_r <= READ_DRAIN;
          end if;
          if read_wait_r < G_DQS_TIMEOUT_CYCLES - 1 then
            read_wait_r <= read_wait_r + 1;
          end if;
        when READ_DRAIN =>
          if period_tick_s = '1' then
            if period_count_r = 0 then
              read_open_r <= '0';
              state_r <= READ_RESTORE;
            else
              period_count_r <= period_count_r - 1;
            end if;
          end if;
        when READ_RESTORE =>
          if period_tick_s = '1' then
            state_r <= DONE;
          end if;
        when DONE =>
          state_r <= IDLE;
      end case;
    end if;
  end process;
end architecture;
