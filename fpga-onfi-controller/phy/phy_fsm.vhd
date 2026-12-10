library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity phy_fsm is
  generic (
    G_T_ADL_CYCLES  : positive := 25;
    G_MAX_READ_BYTES : positive := 8192
  );
  port (
    clk_i, rst_ni : in std_logic;
    hdr_in_data_i : in std_logic_vector(63 downto 0);
    hdr_in_empty_i : in std_logic;
    hdr_in_rd_en_o : out std_logic;

    payload_start_o : out std_logic;
    payload_count_o : out natural range 0 to 65565;
    byte_data_i : in byte_t;
    byte_valid_i : in std_logic;
    byte_ready_o : out std_logic;

    wr_byte_data_o : out byte_t;
    wr_byte_valid_o : out std_logic;
    wr_byte_ready_i : in std_logic;
    wr_flush_o : out std_logic;
    wr_flush_ack_i : in std_logic;
    wr_clear_o : out std_logic;
    wr_bytes_written_i : in std_logic_vector(15 downto 0);

    cycle_req_o : out onfi_cycle_req_t;
    cycle_rsp_i : in onfi_cycle_rsp_t;

    mode_ss_i : in std_logic;
    mode_req_o : out onfi_mode_t;
    mode_req_valid_o : out std_logic;
    mode_done_i : in std_logic;

    rb_arm_o, rb_start_o : out std_logic;
    rb_ready_i, rb_timeout_i : in std_logic;

    hdr_out_data_o : out std_logic_vector(63 downto 0);
    hdr_out_wr_en_o : out std_logic;
    hdr_out_full_i : in std_logic
  );
end entity;

architecture rtl of phy_fsm is
  type state_t is (IDLE, LATCH_HDR, GET_HDR, INIT_PAYLOAD, START_PAYLOAD, PREFETCH, DISPATCH, DRAIN,
                   CMD1, ADDRESS, AFTER_ADDRESS, DIN, DIN_SECOND, CMD2,
                   AFTER_COMMAND, START_RB, WAIT_RB, DELAY, DOUT, DOUT_WR,
                   DOUT_WR_SECOND, FLUSH, WR_HDR, MODE_WAIT, ST_CYCLE);

  signal state_r, next_state_r, delay_next_r, mode_next_r : state_t;
  signal raw_hdr_r : std_logic_vector(63 downto 0);
  signal bad_opcode_r : std_logic;
  signal hdr_r : onfi_header_t;
  signal cmd_r : onfi_command_t;
  signal is_read_r, repeat_r : std_logic;
  signal invalid_r, error_r : std_logic;
  signal prefix_r : byte_array_t(0 to 33);
  signal prefix_count_r, prefix_pos_r : natural range 0 to 34;
  signal addr_count_r : natural range 0 to 30;
  signal payload_count_r, payload_left_r : natural range 0 to 65565;
  signal data_left_r : natural range 0 to 65535;
  signal data_step_s : natural range 1 to 2;

  signal cycle_kind_r : onfi_cycle_t;
  signal cycle_data_r, cycle_data2_r, dout_data_r, dout_data2_r : byte_t;
  signal start_sent_r : std_logic;
  signal has_dout_r : std_logic;
  signal byte_cnt_r : natural range 0 to 65535;
  signal mode_req_r : onfi_mode_t;
  signal delay_cnt_r : natural range 0 to G_T_ADL_CYCLES + 125;

  function waits_for_busy(cmd : onfi_command_t) return boolean is
  begin
    case cmd is
      when ONFI_READ | ONFI_READ_COPYBACK | ONFI_READ_CACHE_RANDOM |
           ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_CACHE_END |
           ONFI_BLOCK_ERASE | ONFI_PAGE_PROGRAM | ONFI_PAGE_CACHE_PROGRAM |
           ONFI_COPYBACK_PROGRAM | ONFI_READ_PARAMETER_PAGE | ONFI_READ_UNIQUE_ID |
           ONFI_GET_FEATURES | ONFI_SET_FEATURES | ONFI_RESET | ONFI_RESET_SYNC =>
        return true;
      when others => return false;
    end case;
  end function;
begin
  hdr_in_rd_en_o <= '1' when state_r = IDLE and hdr_in_empty_i = '0' else '0';
  payload_start_o <= '1' when state_r = START_PAYLOAD else '0';
  payload_count_o <= payload_count_r;
  byte_ready_o <= '1' when payload_left_r /= 0 and
    (state_r = PREFETCH or state_r = DRAIN or state_r = DIN_SECOND or
     (state_r = DIN and cmd_r /= ONFI_SET_FEATURES and data_left_r /= 0)) else '0';

  data_step_s <= 2 when mode_ss_i = '1' and repeat_r = '0' else 1;
  wr_byte_data_o <= dout_data2_r when state_r = DOUT_WR_SECOND else dout_data_r;
  wr_byte_valid_o <= '1' when state_r = DOUT_WR or state_r = DOUT_WR_SECOND else '0';
  wr_flush_o <= '1' when state_r = FLUSH else '0';
  wr_clear_o <= '1' when state_r = GET_HDR else '0';
  hdr_out_data_o <= encode_status((id => hdr_r.id, status => error_r,
                                 byte_cnt => byte_cnt_r, invalid_request => invalid_r));
  hdr_out_wr_en_o <= '1' when state_r = WR_HDR and hdr_out_full_i = '0' else '0';

  cycle_req_o.kind <= cycle_kind_r;
  cycle_req_o.data <= cycle_data_r;
  cycle_req_o.data2 <= cycle_data2_r;
  cycle_req_o.repeat <= repeat_r;
  cycle_req_o.last <= '0' when (cycle_kind_r = CYCLE_DIN and data_left_r /= 0) or
    (cycle_kind_r = CYCLE_DOUT and data_left_r > data_step_s) else '1';
  cycle_req_o.start <= '1' when state_r = ST_CYCLE and start_sent_r = '0' and
                               cycle_rsp_i.data_ready = '1' else '0';
  rb_arm_o <= '1' when state_r = CMD1 else '0';
  rb_start_o <= '1' when state_r = START_RB else '0';
  mode_req_o <= mode_req_r;
  mode_req_valid_o <= '1' when state_r = MODE_WAIT else '0';

  process (clk_i, rst_ni)
    variable header_v : onfi_header_t;
    variable command_v : onfi_command_t;
    variable addresses_v, payload_v, prefix_v : natural;
    variable invalid_v : boolean;
  begin
    if rst_ni = '0' then
      state_r <= IDLE;
      next_state_r <= IDLE;
      delay_next_r <= IDLE;
      mode_next_r <= IDLE;
      raw_hdr_r <= (others => '0');
      bad_opcode_r <= '0';
      hdr_r <= (id => (others => '0'), cmd1 => (others => '0'),
                cmd2 => (others => '0'), cmd2_en => '0', col_cnt => 0,
                row_cnt => 0, data_len => 0);
      cmd_r <= ONFI_EMPTY;
      is_read_r <= '0';
      repeat_r <= '0';
      invalid_r <= '0';
      error_r <= '0';
      prefix_count_r <= 0;
      prefix_pos_r <= 0;
      addr_count_r <= 0;
      payload_count_r <= 0;
      payload_left_r <= 0;
      data_left_r <= 0;
      cycle_kind_r <= CYCLE_IDLE;
      cycle_data_r <= (others => '0');
      cycle_data2_r <= (others => '0');
      dout_data_r <= (others => '0');
      dout_data2_r <= (others => '0');
      start_sent_r <= '0';
      has_dout_r <= '0';
      byte_cnt_r <= 0;
      mode_req_r <= MODE_ASYNC;
      delay_cnt_r <= 0;
    elsif rising_edge(clk_i) then
      if byte_ready_o = '1' and byte_valid_i = '1' then
        payload_left_r <= payload_left_r - 1;
      end if;

      case state_r is
        when IDLE =>
          if hdr_in_empty_i = '0' then
            state_r <= LATCH_HDR;
          end if;

        when LATCH_HDR =>
          raw_hdr_r <= hdr_in_data_i;
          state_r <= GET_HDR;

        when GET_HDR =>
          header_v := decode_header(raw_hdr_r);
          command_v := op_to_command(header_v.cmd1);
          invalid_v := command_v = ONFI_ERROR;
          if header_v.cmd2_en = '1' then
            invalid_v := not is_valid_op_pair(header_v.cmd1, header_v.cmd2);
            command_v := op_pair_to_command(header_v.cmd1, header_v.cmd2);
          end if;

          hdr_r <= header_v;
          cmd_r <= command_v;
          if invalid_v then
            bad_opcode_r <= '1';
          else
            bad_opcode_r <= '0';
          end if;
          state_r <= INIT_PAYLOAD;

        when INIT_PAYLOAD =>
          header_v := hdr_r;
          command_v := cmd_r;
          invalid_v := bad_opcode_r = '1';
          addresses_v := header_v.col_cnt + header_v.row_cnt;
          payload_v := addresses_v;
          prefix_v := addresses_v;
          if is_read_command(command_v) then
            is_read_r <= '1';
            invalid_v := invalid_v or header_v.data_len > G_MAX_READ_BYTES;
          else
            is_read_r <= '0';
            payload_v := payload_v + header_v.data_len;
            if command_v = ONFI_SET_FEATURES then
              invalid_v := invalid_v or addresses_v /= 1 or header_v.data_len /= 4;
              if not invalid_v then
                prefix_v := prefix_v + 4;
              end if;
            end if;
          end if;

          if mode_ss_i = '1' and not repeat_command(command_v) then
            invalid_v := invalid_v or header_v.data_len mod 2 /= 0;
          end if;
          if repeat_command(command_v) then
            repeat_r <= '1';
          else
            repeat_r <= '0';
          end if;
          if invalid_v then
            invalid_r <= '1';
            error_r <= '1';
          else
            invalid_r <= '0';
            error_r <= '0';
          end if;

          data_left_r <= header_v.data_len;
          addr_count_r <= addresses_v;
          payload_count_r <= payload_v;
          payload_left_r <= payload_v;
          prefix_count_r <= prefix_v;
          prefix_pos_r <= 0;
          byte_cnt_r <= 0;
          state_r <= START_PAYLOAD;

        when START_PAYLOAD =>
          if invalid_r = '1' then
            state_r <= DRAIN;
          elsif prefix_count_r = 0 then
            state_r <= DISPATCH;
          else
            state_r <= PREFETCH;
          end if;

        when PREFETCH =>
          if byte_valid_i = '1' then
            prefix_r(prefix_pos_r) <= byte_data_i;
            prefix_pos_r <= prefix_pos_r + 1;
            if prefix_pos_r + 1 = prefix_count_r then
              state_r <= DISPATCH;
            end if;
          end if;

        when DISPATCH =>
          prefix_pos_r <= 0;
          if (mode_ss_i = '1' and not repeat_command(cmd_r) and
              hdr_r.col_cnt /= 0 and prefix_r(0)(0) = '1') or
             (cmd_r = ONFI_SET_FEATURES and prefix_r(0) = x"01" and
              (prefix_r(2) /= x"00" or prefix_r(3) /= x"00" or prefix_r(4) /= x"00" or
               (prefix_r(1) /= x"10" and (prefix_r(1) /= x"00" or mode_ss_i = '1')))) then
            invalid_r <= '1';
            error_r <= '1';
            state_r <= DRAIN;
          elsif cmd_r = ONFI_RESET and mode_ss_i = '1' then
            mode_req_r <= MODE_ASYNC;
            mode_next_r <= CMD1;
            state_r <= MODE_WAIT;
          else
            state_r <= CMD1;
          end if;

        when DRAIN =>
          if payload_left_r = 0 then
            state_r <= FLUSH;
          end if;

        when CMD1 =>
          cycle_kind_r <= CYCLE_CMD;
          cycle_data_r <= hdr_r.cmd1;
          next_state_r <= ADDRESS;
          state_r <= ST_CYCLE;

        when ADDRESS =>
          if prefix_pos_r = addr_count_r then
            state_r <= AFTER_ADDRESS;
          else
            cycle_kind_r <= CYCLE_ADDR;
            cycle_data_r <= prefix_r(prefix_pos_r);
            prefix_pos_r <= prefix_pos_r + 1;
            next_state_r <= ADDRESS;
            state_r <= ST_CYCLE;
          end if;

        when AFTER_ADDRESS =>
          if is_read_r = '0' and data_left_r /= 0 then
            delay_cnt_r <= G_T_ADL_CYCLES;
            delay_next_r <= DIN;
            state_r <= DELAY;
          else
            state_r <= CMD2;
          end if;

        when DIN =>
          if data_left_r = 0 then
            state_r <= CMD2;
          elsif cmd_r = ONFI_SET_FEATURES then
            cycle_kind_r <= CYCLE_DIN;
            cycle_data_r <= prefix_r(prefix_pos_r);
            prefix_pos_r <= prefix_pos_r + 1;
            data_left_r <= data_left_r - 1;
            next_state_r <= DIN;
            state_r <= ST_CYCLE;
          elsif byte_valid_i = '1' then
            cycle_kind_r <= CYCLE_DIN;
            cycle_data_r <= byte_data_i;
            if data_step_s = 2 then
              state_r <= DIN_SECOND;
            else
              data_left_r <= data_left_r - 1;
              next_state_r <= DIN;
              state_r <= ST_CYCLE;
            end if;
          end if;

        when DIN_SECOND =>
          if byte_valid_i = '1' then
            cycle_data2_r <= byte_data_i;
            data_left_r <= data_left_r - 2;
            next_state_r <= DIN;
            state_r <= ST_CYCLE;
          end if;

        when CMD2 =>
          if hdr_r.cmd2_en = '1' then
            cycle_kind_r <= CYCLE_CMD;
            cycle_data_r <= hdr_r.cmd2;
            next_state_r <= AFTER_COMMAND;
            state_r <= ST_CYCLE;
          else
            state_r <= AFTER_COMMAND;
          end if;

        when AFTER_COMMAND =>
          if cmd_r = ONFI_SET_FEATURES and prefix_r(0) = x"01" then
            if prefix_r(1) = x"10" and mode_ss_i = '0' then
              mode_req_r <= MODE_SYNC;
              mode_next_r <= FLUSH;
              state_r <= MODE_WAIT;
            else
              delay_cnt_r <= 125;
              delay_next_r <= FLUSH;
              state_r <= DELAY;
            end if;
          elsif waits_for_busy(cmd_r) then
            state_r <= START_RB;
          elsif is_read_r = '1' and data_left_r /= 0 then
            delay_cnt_r <= 15;
            delay_next_r <= DOUT;
            state_r <= DELAY;
          else
            state_r <= FLUSH;
          end if;

        when START_RB =>
          state_r <= WAIT_RB;

        when WAIT_RB =>
          if rb_timeout_i = '1' then
            error_r <= '1';
            state_r <= FLUSH;
          elsif rb_ready_i = '1' then
            if cmd_r = ONFI_RESET or cmd_r = ONFI_RESET_SYNC then
              delay_cnt_r <= 125;
              delay_next_r <= FLUSH;
              state_r <= DELAY;
            elsif is_read_r = '1' and data_left_r /= 0 then
              delay_cnt_r <= 15;
              delay_next_r <= DOUT;
              state_r <= DELAY;
            else
              state_r <= FLUSH;
            end if;
          end if;

        when DELAY =>
          if delay_cnt_r <= 1 then
            state_r <= delay_next_r;
          else
            delay_cnt_r <= delay_cnt_r - 1;
          end if;

        when DOUT =>
          if data_left_r = 0 then
            -- tRHW before reusing DQ for another command.
            delay_cnt_r <= 25;
            delay_next_r <= FLUSH;
            state_r <= DELAY;
          else
            cycle_kind_r <= CYCLE_DOUT;
            has_dout_r <= '0';
            next_state_r <= DOUT_WR;
            state_r <= ST_CYCLE;
          end if;

        when DOUT_WR =>
          if wr_byte_ready_i = '1' then
            data_left_r <= data_left_r - 1;
            if data_step_s = 2 then
              state_r <= DOUT_WR_SECOND;
            else
              state_r <= DOUT;
            end if;
          end if;

        when DOUT_WR_SECOND =>
          if wr_byte_ready_i = '1' then
            data_left_r <= data_left_r - 1;
            state_r <= DOUT;
          end if;

        when FLUSH =>
          if wr_flush_ack_i = '1' then
            byte_cnt_r <= to_integer(unsigned(wr_bytes_written_i));
            state_r <= WR_HDR;
          end if;

        when WR_HDR =>
          if hdr_out_full_i = '0' then
            state_r <= IDLE;
          end if;

        when MODE_WAIT =>
          if mode_done_i = '1' then
            state_r <= mode_next_r;
          end if;

        when ST_CYCLE =>
          if cycle_rsp_i.data_valid = '1' then
            dout_data_r <= cycle_rsp_i.data;
            dout_data2_r <= cycle_rsp_i.data2;
            has_dout_r <= '1';
          end if;
          if cycle_req_o.start = '1' then
            start_sent_r <= '1';
          elsif start_sent_r = '1' and cycle_rsp_i.done = '1' then
            start_sent_r <= '0';
            if cycle_rsp_i.error = '1' or
               (cycle_kind_r = CYCLE_DOUT and has_dout_r = '0' and
                cycle_rsp_i.data_valid = '0') then
              error_r <= '1';
              state_r <= FLUSH;
            else
              state_r <= next_state_r;
            end if;
          end if;
      end case;
    end if;
  end process;
end architecture;
