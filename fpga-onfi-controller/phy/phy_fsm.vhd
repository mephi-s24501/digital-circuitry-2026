library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity phy_fsm is
  generic (
    G_T_ADL_CYCLES : positive := 25
  );
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    hdr_in_data_i  : in  std_logic_vector(63 downto 0);
    hdr_in_empty_i : in  std_logic;
    hdr_in_rd_en_o : out std_logic;

    byte_data_i  : in  byte_t;
    byte_valid_i : in  std_logic;
    byte_ready_o : out std_logic;

    wr_byte_data_o  : out byte_t;
    wr_byte_valid_o : out std_logic;
    wr_byte_ready_i : in  std_logic;
    wr_flush_o      : out std_logic;
    wr_flush_ack_i  : in  std_logic;
    wr_clear_o      : out std_logic;
    wr_bytes_written_i : in std_logic_vector(15 downto 0);

    cycle_req_o : out onfi_cycle_req_t;
    cycle_rsp_i : in  onfi_cycle_rsp_t;

    mode_ss_i        : in  std_logic;
    mode_req_o       : out onfi_mode_t;
    mode_req_valid_o : out std_logic;
    mode_busy_i      : in  std_logic;
    mode_done_i      : in  std_logic;

    rb_start_o   : out std_logic;
    rb_ready_i   : in  std_logic;
    rb_timeout_i : in  std_logic;

    hdr_out_data_o  : out std_logic_vector(63 downto 0);
    hdr_out_wr_en_o : out std_logic;
    hdr_out_full_i  : in  std_logic
  );
end entity;

architecture rtl of phy_fsm is

  type state_t is (
    IDLE,
    GET_HDR,
    CMD1,
    COL,
    ROW,
    DIN,
    DIN_WAIT,
    CMD2,
    WAIT_RB,
    DOUT,
    DOUT_WR,
    FLUSH,
    WR_HDR,
    MODE_WAIT,
    ST_CYCLE
  );

  signal state_r        : state_t;
  signal next_state_r   : state_t;
  signal hdr_r          : onfi_header_t;
  signal cmd_r          : onfi_command_t;
  signal is_read_r      : std_logic;
  signal repeat_r       : std_logic;

  signal col_left_r     : natural range 0 to 15;
  signal row_left_r     : natural range 0 to 15;
  signal data_left_r    : natural range 0 to 65535;
  signal col_first_r    : byte_t;
  signal col_first_valid_r : std_logic;

  signal cycle_kind_r   : onfi_cycle_t;
  signal cycle_data_r   : byte_t;
  signal start_sent_r   : std_logic;
  signal dout_data_r    : byte_t;

  signal rb_started_r   : std_logic;
  signal status_timeout_r : std_logic;
  signal byte_cnt_r     : natural range 0 to 65535;
  signal status_s       : onfi_status_t;
  signal mode_req_r     : onfi_mode_t;
  signal mode_req_valid_r : std_logic;
  signal mode_next_state_r : state_t;
  signal delay_cnt_r    : natural range 0 to 1023;

begin

  byte_ready_o <= '1'
    when (state_r = COL or state_r = ROW or state_r = DIN) and byte_valid_i = '1'
    else '0';

  wr_byte_data_o  <= dout_data_r;
  wr_byte_valid_o <= '1' when state_r = DOUT_WR else '0';
  wr_flush_o      <= '1' when state_r = FLUSH else '0';
  wr_clear_o      <= '1' when state_r = GET_HDR else '0';

  hdr_in_rd_en_o <= '1' when state_r = IDLE and hdr_in_empty_i = '0' else '0';
  rb_start_o     <= '1' when state_r = WAIT_RB and rb_started_r = '0' else '0';

  status_s.id       <= hdr_r.id;
  status_s.status   <= status_timeout_r;
  status_s.byte_cnt <= byte_cnt_r;
  hdr_out_data_o    <= encode_status(status_s);
  hdr_out_wr_en_o <= '1'
    when state_r = WR_HDR and hdr_out_full_i = '0'
    else '0';

  cycle_req_o.kind   <= cycle_kind_r;
  cycle_req_o.data   <= cycle_data_r;
  cycle_req_o.repeat <= repeat_r;
  cycle_req_o.start  <= '1'
    when state_r = ST_CYCLE and start_sent_r = '0'
    else '0';

  mode_req_o       <= mode_req_r;
  mode_req_valid_o <= mode_req_valid_r;

  seq_proc : process (clk_i, rst_ni)
    variable hdr_v : onfi_header_t;
    variable cmd_v : onfi_command_t;
  begin
    if rst_ni = '0' then
      state_r           <= IDLE;
      next_state_r      <= IDLE;
      hdr_r             <= (id => (others => '0'), cmd1 => (others => '0'),
                            cmd2 => (others => '0'), cmd2_en => '0',
                            col_cnt => 0, row_cnt => 0, data_len => 0);
      cmd_r             <= ONFI_EMPTY;
      is_read_r         <= '0';
      repeat_r          <= '0';
      col_left_r        <= 0;
      row_left_r        <= 0;
      data_left_r       <= 0;
      col_first_r       <= (others => '0');
      col_first_valid_r <= '0';
      cycle_kind_r      <= CYCLE_IDLE;
      cycle_data_r      <= (others => '0');
      start_sent_r      <= '0';
      dout_data_r       <= (others => '0');
      rb_started_r      <= '0';
      status_timeout_r  <= '0';
      byte_cnt_r        <= 0;
      mode_req_r        <= MODE_ASYNC;
      mode_req_valid_r  <= '0';
      mode_next_state_r <= IDLE;
      delay_cnt_r       <= 0;
    elsif rising_edge(clk_i) then
      case state_r is

        when IDLE =>
          start_sent_r <= '0';
          if hdr_in_empty_i = '0' then
            state_r <= GET_HDR;
          end if;

        when GET_HDR =>
          hdr_v := decode_header(hdr_in_data_i);
          if hdr_v.cmd2_en = '1' then
            cmd_v := op_pair_to_command(hdr_v.cmd1, hdr_v.cmd2);
          else
            cmd_v := op_to_command(hdr_v.cmd1);
          end if;

          hdr_r             <= hdr_v;
          cmd_r             <= cmd_v;
          if is_read_command(cmd_v) then
            is_read_r <= '1';
          else
            is_read_r <= '0';
          end if;
          if repeat_command(cmd_v) and mode_ss_i = '1' then
            repeat_r <= '1';
          else
            repeat_r <= '0';
          end if;
          col_left_r        <= hdr_v.col_cnt;
          row_left_r        <= hdr_v.row_cnt;
          data_left_r       <= hdr_v.data_len;
          col_first_r       <= (others => '0');
          col_first_valid_r <= '0';
          status_timeout_r  <= '0';
          byte_cnt_r        <= 0;
          mode_req_valid_r  <= '0';
          if cmd_v = ONFI_RESET and mode_ss_i = '1' then
            mode_req_r        <= MODE_ASYNC;
            mode_req_valid_r  <= '1';
            mode_next_state_r <= CMD1;
            state_r           <= MODE_WAIT;
          else
            state_r <= CMD1;
          end if;

        when CMD1 =>
          cycle_kind_r <= CYCLE_CMD;
          cycle_data_r <= hdr_r.cmd1;
          next_state_r <= COL;
          start_sent_r <= '0';
          state_r      <= ST_CYCLE;

        when COL =>
          if col_left_r = 0 then
            if row_left_r = 0 then
              if is_read_r = '0' and data_left_r /= 0 then
                delay_cnt_r <= G_T_ADL_CYCLES;
                state_r     <= DIN_WAIT;
              else
                state_r <= CMD2;
              end if;
            else
              state_r <= ROW;
            end if;
          elsif byte_valid_i = '1' then
            cycle_kind_r <= CYCLE_ADDR;
            cycle_data_r <= byte_data_i;
            if col_first_valid_r = '0' then
              col_first_r       <= byte_data_i;
              col_first_valid_r <= '1';
            end if;
            col_left_r   <= col_left_r - 1;
            next_state_r <= COL;
            start_sent_r <= '0';
            state_r      <= ST_CYCLE;
          end if;

        when ROW =>
          if row_left_r = 0 then
            if is_read_r = '0' and data_left_r /= 0 then
              delay_cnt_r <= G_T_ADL_CYCLES;
              state_r     <= DIN_WAIT;
            else
              state_r <= DIN;
            end if;
          elsif byte_valid_i = '1' then
            cycle_kind_r <= CYCLE_ADDR;
            cycle_data_r <= byte_data_i;
            row_left_r   <= row_left_r - 1;
            next_state_r <= ROW;
            start_sent_r <= '0';
            state_r      <= ST_CYCLE;
          end if;

        when DIN_WAIT =>
          if delay_cnt_r <= 1 then
            state_r <= DIN;
          else
            delay_cnt_r <= delay_cnt_r - 1;
          end if;

        when DIN =>
          if is_read_r = '1' or data_left_r = 0 then
            state_r <= CMD2;
          elsif byte_valid_i = '1' then
            cycle_kind_r <= CYCLE_DIN;
            cycle_data_r <= byte_data_i;
            data_left_r  <= data_left_r - 1;
            next_state_r <= DIN;
            start_sent_r <= '0';
            state_r      <= ST_CYCLE;
          end if;

        when CMD2 =>
          if hdr_r.cmd2_en = '1' then
            cycle_kind_r <= CYCLE_CMD;
            cycle_data_r <= hdr_r.cmd2;
            next_state_r <= WAIT_RB;
            start_sent_r <= '0';
            state_r      <= ST_CYCLE;
          else
            rb_started_r <= '0';
            state_r      <= WAIT_RB;
          end if;

        when WAIT_RB =>
          if rb_started_r = '0' then
            rb_started_r <= '1';
          elsif rb_ready_i = '1' then
            rb_started_r <= '0';
            if cmd_r = ONFI_SET_FEATURES and
               col_first_valid_r = '1' and col_first_r = x"01" and
               mode_ss_i = '0' then
              mode_req_r        <= MODE_SYNC;
              mode_req_valid_r  <= '1';
              mode_next_state_r <= FLUSH;
              state_r           <= MODE_WAIT;
            elsif is_read_r = '1' and data_left_r /= 0 then
              state_r <= DOUT;
            else
              state_r <= FLUSH;
            end if;
          elsif rb_timeout_i = '1' then
            rb_started_r     <= '0';
            status_timeout_r <= '1';
            state_r          <= FLUSH;
          end if;

        when DOUT =>
          if data_left_r = 0 then
            state_r <= FLUSH;
          else
            cycle_kind_r <= CYCLE_DOUT;
            cycle_data_r <= (others => '0');
            next_state_r <= DOUT_WR;
            start_sent_r <= '0';
            state_r      <= ST_CYCLE;
          end if;

        when DOUT_WR =>
          if wr_byte_ready_i = '1' then
            data_left_r <= data_left_r - 1;
            state_r     <= DOUT;
          end if;

        when FLUSH =>
          if wr_flush_ack_i = '1' then
            byte_cnt_r <= to_integer(unsigned(wr_bytes_written_i));
            state_r    <= WR_HDR;
          end if;

        when WR_HDR =>
          if hdr_out_full_i = '0' then
            state_r <= IDLE;
          end if;

        when MODE_WAIT =>
          if mode_done_i = '1' then
            mode_req_valid_r <= '0';
            state_r          <= mode_next_state_r;
          end if;

        when ST_CYCLE =>
          if cycle_rsp_i.data_valid = '1' then
            dout_data_r <= cycle_rsp_i.data;
          end if;

          if start_sent_r = '0' then
            start_sent_r <= '1';
          elsif cycle_rsp_i.done = '1' then
            start_sent_r <= '0';
            state_r      <= next_state_r;
          end if;

        when others =>
          state_r <= IDLE;

      end case;
    end if;
  end process;

end architecture;
