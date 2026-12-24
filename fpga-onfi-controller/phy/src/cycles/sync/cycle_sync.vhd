library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity CycleSync is
  port (
    clk_i  : in  std_logic;  -- clk_logic (100 МГц)
    rst_ni : in  std_logic;

    req_i : in  onfi_cycle_req_t;
    rsp_o : out onfi_cycle_rsp_t;
    bus_o : out onfi_bus_sync_t;

    -- Передача байт для CMD/ADDR.
    wr_byte_data_i  : in  byte_t;
    wr_byte_valid_i : in  std_logic;
    wr_byte_ready_o : out std_logic;

    -- Двухбайтовый поток payload для sync DIN.
    din_data0_i      : in  byte_t;
    din_data1_i      : in  byte_t;
    din_byte_valid_i : in  std_logic;
    din_pair_valid_i : in  std_logic;
    din_byte_ready_o : out std_logic;
    din_pair_ready_o : out std_logic;

    -- Приём payload для sync DOUT: пара или одиночный байт.
    dout_data0_o      : out byte_t;
    dout_data1_o      : out byte_t;
    dout_byte_valid_o : out std_logic;
    dout_pair_valid_o : out std_logic;
    dout_byte_ready_i : in  std_logic;
    dout_pair_ready_i : in  std_logic;

    -- DQ/DQS, защёлкнутые на clk_logic (oversampling).
    dq_in_h_i : in  byte_t;
    dq_in_l_i : in  byte_t
  );
end entity;

architecture rtl of CycleSync is

  constant C_BUS_IDLE_C : onfi_bus_sync_t := (
    cle       => '0',
    ale       => '0',
    wr        => '1',
    dq_out_h  => x"FF",
    dq_out_l  => x"FF",
    dq_oe     => '0',
    dqs_out_h => '0',
    dqs_out_l => '0',
    dqs_oe    => '0'
  );

  type fsm_t is (
    IDLE_STATE,
    DISPATCH_STATE,
    WAIT_SUB_STATE,
    DONE_STATE
  );
  signal state_r : fsm_t;

  signal cycle_kind_r      : onfi_cycle_t;
  signal cycle_len_r       : std_logic_vector(15 downto 0) := (others => '0');
  signal cycle_delay_ns_r  : std_logic_vector(15 downto 0) := (others => '0');
  signal cycle_repeat_flag_r    : std_logic;
  signal error_flag_r     : std_logic;
  signal bytes_done_count_r : std_logic_vector(15 downto 0) := (others => '0');
  signal done_flag_r      : std_logic;

  signal cle_cmb_s        : std_logic;
  signal ale_cmb_s        : std_logic;
  signal cmd_adr_len_cmb_s : std_logic_vector(15 downto 0) := (others => '0');

  -- Start-импульсы подавтоматов.
  signal start_cmd_adr_s : std_logic;
  signal start_din_s     : std_logic;
  signal start_dout_s    : std_logic;
  signal start_idle_s    : std_logic;

  -- Выходы подавтоматов.
  signal bus_cmd_adr_s : onfi_bus_sync_t;
  signal bus_din_s     : onfi_bus_sync_t;
  signal bus_dout_s    : onfi_bus_sync_t;
  signal bus_idle_s    : onfi_bus_sync_t;

  signal done_cmd_adr_s : std_logic;
  signal done_din_s     : std_logic;
  signal done_dout_s    : std_logic;
  signal done_idle_s    : std_logic;

  signal wr_byte_ready_cmd_adr_s : std_logic;
  signal din_byte_ready_s   : std_logic;
  signal din_pair_ready_s   : std_logic;
  signal error_din_s        : std_logic;

  signal dout_data0_s      : byte_t;
  signal dout_data1_s      : byte_t;
  signal dout_byte_valid_s : std_logic;
  signal dout_pair_valid_s : std_logic;
  signal dout_byte_ready_s : std_logic;
  signal dout_pair_ready_s : std_logic;
  signal error_dout_s      : std_logic;
  signal bytes_dout_s      : std_logic_vector(15 downto 0) := (others => '0');

  signal active_cmd_adr_cmb_s : std_logic;
  signal active_din_cmb_s     : std_logic;
  signal active_dout_cmb_s    : std_logic;
  signal active_idle_cmb_s    : std_logic;
  signal sub_done_cmb_s       : std_logic;

begin

  -- CMD: cle=1, ale=0, len=1.
  -- ADDR: cle=0, ale=1, len=req.len.
  cle_cmb_s <= '1' when cycle_kind_r = CYCLE_CMD else '0';
  ale_cmb_s <= '1' when cycle_kind_r = CYCLE_ADDR else '0';
  cmd_adr_len_cmb_s <= conv_std_logic_vector(1, cmd_adr_len_cmb_s'length)
                       when cycle_kind_r = CYCLE_CMD else cycle_len_r;

  active_cmd_adr_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      (cycle_kind_r = CYCLE_CMD or cycle_kind_r = CYCLE_ADDR) else '0';
  active_din_cmb_s  <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      cycle_kind_r = CYCLE_DIN else '0';
  active_dout_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      cycle_kind_r = CYCLE_DOUT else '0';
  active_idle_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      cycle_kind_r = CYCLE_IDLE else '0';

  start_cmd_adr_s <= '1' when state_r = DISPATCH_STATE and
      (cycle_kind_r = CYCLE_CMD or cycle_kind_r = CYCLE_ADDR) else '0';
  start_din_s  <= '1' when state_r = DISPATCH_STATE and
      cycle_kind_r = CYCLE_DIN else '0';
  start_dout_s <= '1' when state_r = DISPATCH_STATE and
      cycle_kind_r = CYCLE_DOUT else '0';
  start_idle_s <= '1' when state_r = DISPATCH_STATE and
      cycle_kind_r = CYCLE_IDLE else '0';

  sub_done_cmb_s <= done_cmd_adr_s when cycle_kind_r = CYCLE_CMD or
                                      cycle_kind_r = CYCLE_ADDR else
                    done_din_s     when cycle_kind_r = CYCLE_DIN else
                    done_dout_s    when cycle_kind_r = CYCLE_DOUT else
                    done_idle_s    when cycle_kind_r = CYCLE_IDLE else
                    '0';

  rsp_o.ready      <= '1' when state_r = IDLE_STATE else '0';
  rsp_o.done       <= done_flag_r;
  rsp_o.error      <= error_flag_r;
  rsp_o.bytes_done <= bytes_done_count_r;

  bus_o <= bus_cmd_adr_s when active_cmd_adr_cmb_s = '1' else
           bus_din_s     when active_din_cmb_s = '1' else
           bus_dout_s    when active_dout_cmb_s = '1' else
           bus_idle_s    when active_idle_cmb_s = '1' else
           C_BUS_IDLE_C;

  wr_byte_ready_o <= wr_byte_ready_cmd_adr_s when active_cmd_adr_cmb_s = '1' else '0';
  din_byte_ready_o <= din_byte_ready_s;
  din_pair_ready_o <= din_pair_ready_s;

  dout_data0_o      <= dout_data0_s      when active_dout_cmb_s = '1' else (others => '0');
  dout_data1_o      <= dout_data1_s      when active_dout_cmb_s = '1' else (others => '0');
  dout_byte_valid_o <= dout_byte_valid_s when active_dout_cmb_s = '1' else '0';
  dout_pair_valid_o <= dout_pair_valid_s when active_dout_cmb_s = '1' else '0';
  dout_byte_ready_s <= dout_byte_ready_i when active_dout_cmb_s = '1' else '0';
  dout_pair_ready_s <= dout_pair_ready_i when active_dout_cmb_s = '1' else '0';

  -- Процесс 1. Регистр состояния диспетчера.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if (req_i.start = '1') then
            state_r <= DISPATCH_STATE;
          end if;

        when DISPATCH_STATE =>
          state_r <= WAIT_SUB_STATE;

        when WAIT_SUB_STATE =>
          if (sub_done_cmb_s = '1') then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm;

  -- Процесс 2. Захват запроса.
  request_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      cycle_kind_r     <= CYCLE_IDLE;
      cycle_len_r      <= (others => '0');
      cycle_delay_ns_r <= (others => '0');
      cycle_repeat_flag_r   <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and req_i.start = '1') then
        cycle_kind_r     <= req_i.kind;
        cycle_len_r      <= req_i.len;
        cycle_delay_ns_r <= req_i.delay_ns;
        cycle_repeat_flag_r   <= req_i.repeat;
      end if;
    end if;
  end process request_clock;

  -- Процесс 3. Захват ошибки результата.
  error_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      error_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and req_i.start = '1') then
        error_flag_r <= '0';
      elsif (state_r = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        if (cycle_kind_r = CYCLE_DOUT) then
          error_flag_r <= error_dout_s;
        elsif (cycle_kind_r = CYCLE_DIN) then
          error_flag_r <= error_din_s;
        else
          error_flag_r <= '0';
        end if;
      end if;
    end if;
  end process error_clock;

  -- Процесс 4. Захват количества переданных байт.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_count_r <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_r = IDLE_STATE and req_i.start = '1') then
        bytes_done_count_r <= (others => '0');
      elsif (state_r = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        if (cycle_kind_r = CYCLE_DOUT) then
          bytes_done_count_r <= bytes_dout_s;
        else
          bytes_done_count_r <= (others => '0');
        end if;
      end if;
    end if;
  end process bytes_done_clock;

  -- Процесс 5. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_flag_r <= '0';
    elsif rising_edge(clk_i) then
      if (state_r = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        done_flag_r <= '1';
      else
        done_flag_r <= '0';
      end if;
    end if;
  end process done_clock;

  -- Подавтоматы.
  cmd_adr_inst : entity work.SyncCmdAdrCycleFsm
    port map (
      clk_i      => clk_i,
      rst_ni     => rst_ni,
      start_i    => start_cmd_adr_s,
      cle_i      => cle_cmb_s,
      ale_i      => ale_cmb_s,
      len_i      => cmd_adr_len_cmb_s,
      done_o     => done_cmd_adr_s,
      wr_byte_data_i  => wr_byte_data_i,
      wr_byte_valid_i => wr_byte_valid_i,
      wr_byte_ready_o => wr_byte_ready_cmd_adr_s,
      bus_o      => bus_cmd_adr_s
    );

  din_inst : entity work.SyncDinCycleFsm
    port map (
      clk_i        => clk_i,
      rst_ni       => rst_ni,
      start_i      => start_din_s,
      len_i        => cycle_len_r,
      repeat_i     => cycle_repeat_flag_r,
      done_o       => done_din_s,
      error_o      => error_din_s,
      data0_i      => din_data0_i,
      data1_i      => din_data1_i,
      byte_valid_i => din_byte_valid_i,
      pair_valid_i => din_pair_valid_i,
      byte_ready_o => din_byte_ready_s,
      pair_ready_o => din_pair_ready_s,
      bus_o        => bus_din_s
    );

  dout_inst : entity work.SyncDoutCycleFsm
    port map (
      clk_i         => clk_i,
      rst_ni        => rst_ni,
      start_i       => start_dout_s,
      len_i         => cycle_len_r,
      repeat_i      => cycle_repeat_flag_r,
      done_o        => done_dout_s,
      error_o       => error_dout_s,
      bytes_done_o  => bytes_dout_s,
      data0_o       => dout_data0_s,
      data1_o       => dout_data1_s,
      byte_valid_o  => dout_byte_valid_s,
      pair_valid_o  => dout_pair_valid_s,
      byte_ready_i  => dout_byte_ready_s,
      pair_ready_i  => dout_pair_ready_s,
      dq_in_h_i     => dq_in_h_i,
      dq_in_l_i     => dq_in_l_i,
      bus_o         => bus_dout_s
    );

  idle_inst : entity work.SyncIdleCycleFsm
    port map (
      clk_i      => clk_i,
      rst_ni     => rst_ni,
      start_i    => start_idle_s,
      delay_ns_i => cycle_delay_ns_r,
      done_o     => done_idle_s,
      bus_o      => bus_idle_s
    );

end architecture;
