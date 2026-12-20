library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity PhyFsm is
  generic (
    MAX_READ_BYTES_G : positive := 8192
  );
  port (
    clk_i, rst_ni : in std_logic;
    hdr_in_data_i : in std_logic_vector(63 downto 0);
    hdr_in_empty_i : in std_logic;
    hdr_in_rd_en_o : out std_logic;

    payload_start_o : out std_logic;
    payload_count_o : out natural range 0 to 65565;
    cmd_data_o : out byte_t;
    cmd_data_valid_o : out std_logic;

    cycle_req_o : out onfi_cycle_req_t;
    cycle_rsp_i : in onfi_cycle_rsp_t;

    wr_flush_o : out std_logic;
    wr_flush_ack_i : in std_logic;
    wr_clear_o : out std_logic;
    wr_bytes_written_i : in std_logic_vector(15 downto 0);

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

architecture rtl of PhyFsm is

  constant C_ZERO_HDR_C : fsm_header_in_t := (
    id       => (others => '0'),
    cmd1     => (others => '0'),
    cmd2     => (others => '0'),
    cmd2_en  => '0',
    col_cnt  => (others => '0'),
    row_cnt  => (others => '0'),
    data_len => (others => '0')
  );

  -- Максимум из двух натуральных чисел для расчёта паузы перед DOUT.
  function max_natural(a, b : natural) return natural is
  begin
    if a > b then
      return a;
    else
      return b;
    end if;
  end function max_natural;

  -- Перед первым DOUT должны быть выполнены и tRR, и tWHR.
  constant C_READ_DELAY_CYCLES_C : positive :=
    max_natural(T_RR_CYCLES_C, T_WHR_CYCLES_C);

  type fsm_t is (
    IDLE_STATE,
    CAPTURE_HDR_STATE,
    GET_HDR_STATE,
    START_PAYLOAD_STATE,
    CMD1_STATE,
    ADDRESS_STATE,
    AFTER_ADDRESS_STATE,
    DIN_STATE,
    CMD2_STATE,
    AFTER_COMMAND_STATE,
    START_RB_STATE,
    WAIT_RB_STATE,
    DELAY_STATE,
    DOUT_STATE,
    FLUSH_STATE,
    WR_HDR_STATE,
    MODE_WAIT_STATE,
    ST_CYCLE_STATE
  );
  signal state_s          : fsm_t;
  signal next_state_s     : fsm_t;
  signal delay_next_s     : fsm_t;
  signal mode_next_s      : fsm_t;

  signal raw_hdr_s : std_logic_vector(63 downto 0);
  signal hdr_s     : fsm_header_in_t;
  signal cmd_s     : onfi_command_t;
  signal is_read_s : std_logic;
  signal repeat_s  : std_logic;
  signal status_s  : std_logic;

  signal addr_count_s    : natural range 0 to 30;
  signal data_len_s      : natural range 0 to 65535;
  signal payload_count_s : natural range 0 to 65565;
  signal byte_cnt_s      : natural range 0 to 65535;

  signal cycle_kind_s   : onfi_cycle_t;
  signal cycle_len_s    : natural range 0 to 65535;
  signal cycle_repeat_s : std_logic;
  signal cmd_data_s     : byte_t;
  signal cmd_data_valid_s : std_logic;
  signal start_sent_s   : std_logic;
  signal synth_addr_s   : std_logic;

  signal delay_cnt_s : natural range 0 to T_ITC_CYCLES_C;
  signal mode_req_s  : onfi_mode_t;

  -- Разобранный хедер.
  signal hdr_decoded_cmb_s : fsm_header_in_t;
  signal cmd_decoded_cmb_s : onfi_command_t;
  signal addr_count_cmb_s  : natural range 0 to 30;
  signal addr_count_eff_cmb_s : natural range 0 to 30;
  signal data_len_cmb_s    : natural range 0 to 65535;
  signal payload_count_cmb_s : natural range 0 to 65565;
  signal is_read_cmb_s     : std_logic;
  signal repeat_cmb_s      : std_logic;
  signal synth_addr_cmb_s  : std_logic;
  signal hdr_invalid_cmb_s : std_logic;
  signal reset_switch_cmb_s : std_logic;

  signal cycle_start_cmb_s : std_logic;
  signal delay_done_cmb_s  : std_logic;
  signal read_data_cmb_s   : std_logic;

  function waits_for_busy(cmd : onfi_command_t) return boolean is
  begin
    case cmd is
      when ONFI_READ | ONFI_READ_COPYBACK | ONFI_READ_CACHE_RANDOM |
           ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_CACHE_END |
           ONFI_BLOCK_ERASE | ONFI_PAGE_PROGRAM | ONFI_PAGE_CACHE_PROGRAM |
           ONFI_COPYBACK_PROGRAM | ONFI_READ_PARAMETER_PAGE |
           ONFI_READ_UNIQUE_ID | ONFI_GET_FEATURES | ONFI_SET_FEATURES |
           ONFI_RESET | ONFI_RESET_SYNC =>
        return true;
      when others =>
        return false;
    end case;
  end function waits_for_busy;

begin

  -- Комбинационное декодирование HDR_IN.
  hdr_decode_process : process (raw_hdr_s, rst_ni, mode_ss_i)
    variable header_v     : fsm_header_in_t;
    variable cmd_v        : onfi_command_t;
    variable addr_count_v : natural range 0 to 30;
    variable data_len_v   : natural range 0 to 65535;
    variable is_read_v    : std_logic;
    variable repeat_v     : std_logic;
    variable synth_v      : std_logic;
    variable addr_eff_v   : natural range 0 to 30;
    variable payload_v    : natural range 0 to 65565;
    variable invalid_v    : std_logic;
  begin
    if rst_ni = '1' then
      header_v := vector_to_fsm_header_in(raw_hdr_s);
    else
      header_v := C_ZERO_HDR_C;
    end if;

    cmd_v := fsm_header_to_command(header_v);
    addr_count_v := to_integer(unsigned(header_v.col_cnt)) +
                    to_integer(unsigned(header_v.row_cnt));
    data_len_v := to_integer(unsigned(header_v.data_len));

    if is_read_command(cmd_v) then
      is_read_v := '1';
    else
      is_read_v := '0';
    end if;
    if repeat_command(cmd_v) then
      repeat_v := '1';
    else
      repeat_v := '0';
    end if;

    -- Read Parameter Page без адреса в хедере: PHY сам добавляет адрес 00h.
    if cmd_v = ONFI_READ_PARAMETER_PAGE and addr_count_v = 0 then
      synth_v := '1';
      addr_eff_v := 1;
    else
      synth_v := '0';
      addr_eff_v := addr_count_v;
    end if;

    if is_read_v = '1' then
      payload_v := addr_count_v;
    else
      payload_v := addr_count_v + data_len_v;
    end if;

    invalid_v := '0';
    if is_read_v = '1' then
      if data_len_v > MAX_READ_BYTES_G then
        invalid_v := '1';
      end if;
    elsif addr_count_v + data_len_v > 65565 then
      invalid_v := '1';
    end if;

    hdr_decoded_cmb_s <= header_v;
    cmd_decoded_cmb_s <= cmd_v;
    addr_count_cmb_s <= addr_count_v;
    addr_count_eff_cmb_s <= addr_eff_v;
    data_len_cmb_s <= data_len_v;
    payload_count_cmb_s <= payload_v;
    is_read_cmb_s <= is_read_v;
    repeat_cmb_s <= repeat_v;
    synth_addr_cmb_s <= synth_v;
    hdr_invalid_cmb_s <= invalid_v;
    if cmd_v = ONFI_RESET and mode_ss_i = '1' then
      reset_switch_cmb_s <= '1';
    else
      reset_switch_cmb_s <= '0';
    end if;
  end process hdr_decode_process;

  read_data_cmb_s  <= '1' when is_read_s = '1' and data_len_s /= 0 else '0';
  delay_done_cmb_s <= '1' when delay_cnt_s <= 1 else '0';

  -- Выходы на другие модули PHY.
  hdr_in_rd_en_o <= '1' when state_s = IDLE_STATE and hdr_in_empty_i = '0'
                    else '0';
  payload_start_o <= '1' when state_s = START_PAYLOAD_STATE else '0';
  payload_count_o <= payload_count_s;
  cmd_data_o <= cmd_data_s;
  cmd_data_valid_o <= cmd_data_valid_s;

  wr_clear_o <= '1' when state_s = GET_HDR_STATE else '0';
  wr_flush_o <= '1' when state_s = FLUSH_STATE else '0';

  mode_req_o <= mode_req_s;
  mode_req_valid_o <= '1' when state_s = MODE_WAIT_STATE else '0';

  rb_arm_o <= '1' when state_s = CMD1_STATE else '0';
  rb_start_o <= '1' when state_s = START_RB_STATE else '0';

  hdr_out_wr_en_o <= '1' when state_s = WR_HDR_STATE and hdr_out_full_i = '0'
                    else '0';

  cycle_start_cmb_s <= '1'
    when state_s = ST_CYCLE_STATE and start_sent_s = '0' and
         cycle_rsp_i.ready = '1'
    else '0';
  cycle_req_o.kind     <= cycle_kind_s;
  cycle_req_o.start    <= cycle_start_cmb_s;
  cycle_req_o.len      <= cycle_len_s;
  cycle_req_o.delay_ns <= 0;
  cycle_req_o.repeat   <= cycle_repeat_s;

  hdr_out_encode : process (hdr_s, status_s, byte_cnt_s)
    variable out_v : fsm_header_out_t;
  begin
    out_v.id              := hdr_s.id;
    out_v.status          := status_s;
    out_v.byte_cnt        := std_logic_vector(to_unsigned(byte_cnt_s, 16));
    hdr_out_data_o        <= fsm_header_to_vector(out_v);
  end process hdr_out_encode;

  -- Процесс 1. Конечный автомат.
  fsm_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_s is
        when IDLE_STATE =>
          if hdr_in_empty_i = '0' then
            state_s <= CAPTURE_HDR_STATE;
          end if;

        when CAPTURE_HDR_STATE =>
          state_s <= GET_HDR_STATE;

        when GET_HDR_STATE =>
          if hdr_invalid_cmb_s = '1' then
            state_s <= FLUSH_STATE;
          elsif reset_switch_cmb_s = '1' then
            state_s <= MODE_WAIT_STATE;
          else
            state_s <= START_PAYLOAD_STATE;
          end if;

        when START_PAYLOAD_STATE =>
          state_s <= CMD1_STATE;

        when CMD1_STATE | ADDRESS_STATE | DIN_STATE =>
          state_s <= ST_CYCLE_STATE;

        when CMD2_STATE =>
          if hdr_s.cmd2_en = '1' then
            state_s <= ST_CYCLE_STATE;
          else
            state_s <= AFTER_COMMAND_STATE;
          end if;

        when AFTER_ADDRESS_STATE =>
          if (is_read_s = '0' and data_len_s /= 0) or
             cmd_s = ONFI_CHANGE_WRITE_COLUMN then
            state_s <= DELAY_STATE;
          else
            state_s <= CMD2_STATE;
          end if;

        when AFTER_COMMAND_STATE =>
          if cmd_s = ONFI_SET_FEATURES then
            state_s <= MODE_WAIT_STATE;
          elsif waits_for_busy(cmd_s) then
            state_s <= START_RB_STATE;
          elsif read_data_cmb_s = '1' then
            state_s <= DELAY_STATE;
          else
            state_s <= FLUSH_STATE;
          end if;

        when START_RB_STATE =>
          state_s <= WAIT_RB_STATE;

        when WAIT_RB_STATE =>
          if rb_timeout_i = '1' then
            state_s <= FLUSH_STATE;
          elsif rb_ready_i = '1' then
            if cmd_s = ONFI_RESET then
              state_s <= DELAY_STATE;
            elsif read_data_cmb_s = '1' then
              state_s <= DELAY_STATE;
            else
              state_s <= FLUSH_STATE;
            end if;
          end if;

        when DELAY_STATE =>
          if delay_done_cmb_s = '1' then
            state_s <= delay_next_s;
          end if;

        when DOUT_STATE =>
          if data_len_s /= 0 then
            state_s <= ST_CYCLE_STATE;
          else
            state_s <= FLUSH_STATE;
          end if;

        when FLUSH_STATE =>
          if wr_flush_ack_i = '1' then
            state_s <= WR_HDR_STATE;
          end if;

        when WR_HDR_STATE =>
          if hdr_out_full_i = '0' then
            state_s <= IDLE_STATE;
          end if;

        when MODE_WAIT_STATE =>
          if mode_done_i = '1' then
            state_s <= mode_next_s;
          end if;

        when ST_CYCLE_STATE =>
          if start_sent_s = '1' and cycle_rsp_i.done = '1' then
            if cycle_rsp_i.error = '1' then
              state_s <= FLUSH_STATE;
            else
              state_s <= next_state_s;
            end if;
          end if;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 2. Захват и декодирование HDR_IN.
  header_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      raw_hdr_s       <= (others => '0');
      hdr_s           <= C_ZERO_HDR_C;
      cmd_s           <= ONFI_EMPTY;
      is_read_s       <= '0';
      repeat_s        <= '0';
      addr_count_s    <= 0;
      data_len_s      <= 0;
      payload_count_s <= 0;
      synth_addr_s    <= '0';
    elsif rising_edge(clk_i) then
      if state_s = CAPTURE_HDR_STATE then
        -- Normal-mode FIFO: read_data обновляется после фронта в IDLE,
        -- поэтому захватываем слово на следующем такте.
        raw_hdr_s <= hdr_in_data_i;
      elsif state_s = GET_HDR_STATE then
        hdr_s           <= hdr_decoded_cmb_s;
        cmd_s           <= cmd_decoded_cmb_s;
        is_read_s       <= is_read_cmb_s;
        repeat_s        <= repeat_cmb_s;
        addr_count_s    <= addr_count_eff_cmb_s;
        data_len_s      <= data_len_cmb_s;
        payload_count_s <= payload_count_cmb_s;
        synth_addr_s    <= synth_addr_cmb_s;
      end if;
    end if;
  end process header_process;

  -- Процесс 3. Статус и BYTE_CNT текущей транзакции.
  status_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      status_s   <= '0';
      byte_cnt_s <= 0;
    elsif rising_edge(clk_i) then
      if state_s = GET_HDR_STATE then
        if hdr_invalid_cmb_s = '1' then
          status_s <= '1';
        else
          status_s <= '0';
        end if;
        byte_cnt_s <= 0;
      elsif state_s = WAIT_RB_STATE and rb_timeout_i = '1' then
        status_s <= '1';
      elsif state_s = ST_CYCLE_STATE and start_sent_s = '1' and
            cycle_rsp_i.done = '1' and cycle_rsp_i.error = '1' then
        status_s <= '1';
      elsif state_s = FLUSH_STATE and wr_flush_ack_i = '1' then
        byte_cnt_s <= to_integer(unsigned(wr_bytes_written_i));
      end if;
    end if;
  end process status_process;

  -- Процесс 4. Формирование запроса цикла и следующего состояния.
  cycle_req_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      cycle_kind_s     <= CYCLE_IDLE;
      cycle_len_s      <= 0;
      cycle_repeat_s   <= '0';
      cmd_data_s       <= (others => '0');
      cmd_data_valid_s <= '0';
      next_state_s     <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_s is
        when CMD1_STATE =>
          cycle_kind_s     <= CYCLE_CMD;
          cycle_len_s      <= 1;
          cycle_repeat_s   <= '0';
          cmd_data_s       <= hdr_s.cmd1;
          cmd_data_valid_s <= '1';
          if addr_count_s /= 0 then
            next_state_s <= ADDRESS_STATE;
          else
            next_state_s <= AFTER_ADDRESS_STATE;
          end if;

        when ADDRESS_STATE =>
          cycle_kind_s   <= CYCLE_ADDR;
          cycle_len_s    <= addr_count_s;
          cycle_repeat_s <= '0';
          if synth_addr_s = '1' then
            cmd_data_s       <= x"00";
            cmd_data_valid_s <= '1';
          else
            cmd_data_valid_s <= '0';
          end if;
          next_state_s <= AFTER_ADDRESS_STATE;

        when DIN_STATE =>
          cycle_kind_s     <= CYCLE_DIN;
          cycle_len_s      <= data_len_s;
          cycle_repeat_s   <= repeat_s;
          cmd_data_valid_s <= '0';
          next_state_s     <= CMD2_STATE;

        when CMD2_STATE =>
          if hdr_s.cmd2_en = '1' then
            cycle_kind_s     <= CYCLE_CMD;
            cycle_len_s      <= 1;
            cycle_repeat_s   <= '0';
            cmd_data_s       <= hdr_s.cmd2;
            cmd_data_valid_s <= '1';
            next_state_s     <= AFTER_COMMAND_STATE;
          else
            cmd_data_valid_s <= '0';
          end if;

        when DOUT_STATE =>
          cmd_data_valid_s <= '0';
          if data_len_s /= 0 then
            cycle_kind_s   <= CYCLE_DOUT;
            cycle_len_s    <= data_len_s;
            cycle_repeat_s <= repeat_s;
            next_state_s   <= DELAY_STATE;
          end if;

        when others =>
          null;
      end case;
    end if;
  end process cycle_req_process;

  -- Процесс 5. Счётчик паузы и состояние после паузы.
  delay_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      delay_cnt_s  <= 0;
      delay_next_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_s is
        when AFTER_ADDRESS_STATE =>
          if (is_read_s = '0' and data_len_s /= 0) or
             cmd_s = ONFI_CHANGE_WRITE_COLUMN then
            if cmd_s = ONFI_CHANGE_WRITE_COLUMN then
              delay_cnt_s <= T_CCS_CYCLES_C;
            else
              delay_cnt_s <= T_ADL_CYCLES_C;
            end if;
            if is_read_s = '0' and data_len_s /= 0 then
              delay_next_s <= DIN_STATE;
            else
              delay_next_s <= CMD2_STATE;
            end if;
          end if;

        when AFTER_COMMAND_STATE =>
          if (not waits_for_busy(cmd_s)) and cmd_s /= ONFI_SET_FEATURES and
             read_data_cmb_s = '1' then
            if cmd_s = ONFI_CHANGE_READ_COLUMN then
              delay_cnt_s <= T_CCS_CYCLES_C;
            else
              delay_cnt_s <= C_READ_DELAY_CYCLES_C;
            end if;
            delay_next_s <= DOUT_STATE;
          end if;

        when WAIT_RB_STATE =>
          if rb_ready_i = '1' then
            if cmd_s = ONFI_RESET then
              delay_cnt_s  <= T_ITC_CYCLES_C;
              delay_next_s <= FLUSH_STATE;
            elsif read_data_cmb_s = '1' then
              delay_cnt_s  <= C_READ_DELAY_CYCLES_C;
              delay_next_s <= DOUT_STATE;
            end if;
          end if;

        when DOUT_STATE =>
          if data_len_s /= 0 then
            delay_cnt_s  <= T_RHW_CYCLES_C;
            delay_next_s <= FLUSH_STATE;
          end if;

        when DELAY_STATE =>
          if delay_cnt_s > 1 then
            delay_cnt_s <= delay_cnt_s - 1;
          end if;

        when others =>
          null;
      end case;
    end if;
  end process delay_process;

  -- Процесс 6. Запрос перехода режима.
  mode_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      mode_req_s  <= MODE_ASYNC;
      mode_next_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      if state_s = GET_HDR_STATE and reset_switch_cmb_s = '1' then
        mode_req_s  <= MODE_ASYNC;
        mode_next_s <= START_PAYLOAD_STATE;
      elsif state_s = AFTER_COMMAND_STATE and cmd_s = ONFI_SET_FEATURES then
        mode_req_s  <= MODE_SYNC;
        mode_next_s <= FLUSH_STATE;
      end if;
    end if;
  end process mode_process;

  -- Процесс 7. Отметка отправки start в cycle-движок.
  start_sent_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      start_sent_s <= '0';
    elsif rising_edge(clk_i) then
      if state_s /= ST_CYCLE_STATE then
        start_sent_s <= '0';
      elsif cycle_start_cmb_s = '1' then
        start_sent_s <= '1';
      elsif start_sent_s = '1' and cycle_rsp_i.done = '1' then
        start_sent_s <= '0';
      end if;
    end if;
  end process start_sent_process;

end architecture;
