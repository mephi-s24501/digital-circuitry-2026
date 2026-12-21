library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

entity CycleSync is
  port (
    clk_i      : in  std_logic;  -- clk_logic (100 МГц)
    clk_onfi_i : in  std_logic;  -- опорный меандр NAND CLK 10 МГц (не такт) для sync-автоматов
    rst_ni     : in  std_logic;

    req_i : in  onfi_cycle_req_t;
    rsp_o : out onfi_cycle_rsp_t;
    bus_o : out onfi_bus_sync_t;

    -- Передача байт для CMD/ADDR/DIN.
    tx_data_i  : in  byte_t;
    tx_valid_i : in  std_logic;
    tx_ready_o : out std_logic;

    -- Приём байт для DOUT.
    rx_data_o  : out byte_t;
    rx_valid_o : out std_logic;
    rx_ready_i : in  std_logic;

    -- DQ/DQS, защёлкнутые на clk_logic (oversampling).
    dq_in_h_i : in  byte_t;
    dq_in_l_i : in  byte_t;
    dqs_in_i  : in  std_logic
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
  signal state_s : fsm_t;

  signal kind_s      : onfi_cycle_t;
  signal len_s       : std_logic_vector(15 downto 0) := (others => '0');
  signal delay_ns_s  : std_logic_vector(15 downto 0) := (others => '0');
  signal repeat_s    : std_logic;
  signal error_s     : std_logic;
  signal bytes_done_s : std_logic_vector(15 downto 0) := (others => '0');
  signal done_s      : std_logic;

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

  signal tx_ready_cmd_adr_s : std_logic;
  signal tx_ready_din_s     : std_logic;
  signal error_din_s        : std_logic;

  signal rx_data_dout_s  : byte_t;
  signal rx_valid_dout_s : std_logic;
  signal error_dout_s    : std_logic;
  signal bytes_dout_s    : std_logic_vector(15 downto 0) := (others => '0');

  signal active_cmd_adr_cmb_s : std_logic;
  signal active_din_cmb_s     : std_logic;
  signal active_dout_cmb_s    : std_logic;
  signal active_idle_cmb_s    : std_logic;
  signal sub_done_cmb_s       : std_logic;

begin

  -- CMD: cle=1, ale=0, len=1.
  -- ADDR: cle=0, ale=1, len=req.len.
  cle_cmb_s <= '1' when kind_s = CYCLE_CMD else '0';
  ale_cmb_s <= '1' when kind_s = CYCLE_ADDR else '0';
  cmd_adr_len_cmb_s <= conv_std_logic_vector(1, cmd_adr_len_cmb_s'length) when kind_s = CYCLE_CMD else len_s;

  active_cmd_adr_cmb_s <= '1' when
      (state_s = DISPATCH_STATE or state_s = WAIT_SUB_STATE) and
      (kind_s = CYCLE_CMD or kind_s = CYCLE_ADDR) else '0';
  active_din_cmb_s  <= '1' when
      (state_s = DISPATCH_STATE or state_s = WAIT_SUB_STATE) and
      kind_s = CYCLE_DIN else '0';
  active_dout_cmb_s <= '1' when
      (state_s = DISPATCH_STATE or state_s = WAIT_SUB_STATE) and
      kind_s = CYCLE_DOUT else '0';
  active_idle_cmb_s <= '1' when
      (state_s = DISPATCH_STATE or state_s = WAIT_SUB_STATE) and
      kind_s = CYCLE_IDLE else '0';

  start_cmd_adr_s <= '1' when state_s = DISPATCH_STATE and
      (kind_s = CYCLE_CMD or kind_s = CYCLE_ADDR) else '0';
  start_din_s  <= '1' when state_s = DISPATCH_STATE and
      kind_s = CYCLE_DIN else '0';
  start_dout_s <= '1' when state_s = DISPATCH_STATE and
      kind_s = CYCLE_DOUT else '0';
  start_idle_s <= '1' when state_s = DISPATCH_STATE and
      kind_s = CYCLE_IDLE else '0';

  sub_done_cmb_s <= done_cmd_adr_s when kind_s = CYCLE_CMD or
                                      kind_s = CYCLE_ADDR else
                    done_din_s     when kind_s = CYCLE_DIN else
                    done_dout_s    when kind_s = CYCLE_DOUT else
                    done_idle_s    when kind_s = CYCLE_IDLE else
                    '0';

  rsp_o.ready      <= '1' when state_s = IDLE_STATE else '0';
  rsp_o.done       <= done_s;
  rsp_o.error      <= error_s;
  rsp_o.bytes_done <= bytes_done_s;

  bus_o <= bus_cmd_adr_s when active_cmd_adr_cmb_s = '1' else
           bus_din_s     when active_din_cmb_s = '1' else
           bus_dout_s    when active_dout_cmb_s = '1' else
           bus_idle_s    when active_idle_cmb_s = '1' else
           C_BUS_IDLE_C;

  tx_ready_o <= tx_ready_cmd_adr_s when active_cmd_adr_cmb_s = '1' else
                tx_ready_din_s     when active_din_cmb_s = '1' else
                '0';

  rx_valid_o <= rx_valid_dout_s when active_dout_cmb_s = '1' else '0';
  rx_data_o  <= rx_data_dout_s  when active_dout_cmb_s = '1'
                else (others => '0');

  -- Процесс 1. Регистр состояния диспетчера.
  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE) then
        if (req_i.start = '1') then
          state_s <= DISPATCH_STATE;
        end if;

      elsif (state_s = DISPATCH_STATE) then
        state_s <= WAIT_SUB_STATE;

      elsif (state_s = WAIT_SUB_STATE) then
        if (sub_done_cmb_s = '1') then
          state_s <= DONE_STATE;
        end if;

      elsif (state_s = DONE_STATE) then
        state_s <= IDLE_STATE;
      end if;
    end if;
  end process fsm;

  -- Процесс 2. Захват запроса.
  request_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      kind_s     <= CYCLE_IDLE;
      len_s      <= (others => '0');
      delay_ns_s <= (others => '0');
      repeat_s   <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and req_i.start = '1') then
        kind_s     <= req_i.kind;
        len_s      <= req_i.len;
        delay_ns_s <= req_i.delay_ns;
        repeat_s   <= req_i.repeat;
      end if;
    end if;
  end process request_clock;

  -- Процесс 3. Захват ошибки результата.
  error_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      error_s <= '0';
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and req_i.start = '1') then
        error_s <= '0';
      elsif (state_s = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        if (kind_s = CYCLE_DOUT) then
          error_s <= error_dout_s;
        elsif (kind_s = CYCLE_DIN) then
          error_s <= error_din_s;
        else
          error_s <= '0';
        end if;
      end if;
    end if;
  end process error_clock;

  -- Процесс 4. Захват количества переданных байт.
  bytes_done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      bytes_done_s <= (others => '0');
    elsif rising_edge(clk_i) then
      if (state_s = IDLE_STATE and req_i.start = '1') then
        bytes_done_s <= (others => '0');
      elsif (state_s = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        if (kind_s = CYCLE_DOUT) then
          bytes_done_s <= bytes_dout_s;
        else
          bytes_done_s <= (others => '0');
        end if;
      end if;
    end if;
  end process bytes_done_clock;

  -- Процесс 5. Импульс завершения.
  done_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      done_s <= '0';
    elsif rising_edge(clk_i) then
      done_s <= '0';
      if (state_s = WAIT_SUB_STATE and sub_done_cmb_s = '1') then
        done_s <= '1';
      end if;
    end if;
  end process done_clock;

  -- Подавтоматы.
  cmd_adr_inst : entity work.SyncCmdAdrCycleFsm
    port map (
      clk_i      => clk_i,
      clk_onfi_i => clk_onfi_i,
      rst_ni     => rst_ni,
      start_i    => start_cmd_adr_s,
      cle_i      => cle_cmb_s,
      ale_i      => ale_cmb_s,
      len_i      => cmd_adr_len_cmb_s,
      done_o     => done_cmd_adr_s,
      tx_data_i  => tx_data_i,
      tx_valid_i => tx_valid_i,
      tx_ready_o => tx_ready_cmd_adr_s,
      bus_o      => bus_cmd_adr_s
    );

  din_inst : entity work.SyncDinCycleFsm
    port map (
      clk_i      => clk_i,
      clk_onfi_i => clk_onfi_i,
      rst_ni     => rst_ni,
      start_i    => start_din_s,
      len_i      => len_s,
      repeat_i   => repeat_s,
      done_o     => done_din_s,
      error_o    => error_din_s,
      tx_data_i  => tx_data_i,
      tx_valid_i => tx_valid_i,
      tx_ready_o => tx_ready_din_s,
      bus_o      => bus_din_s
    );

  dout_inst : entity work.SyncDoutCycleFsm
    port map (
      clk_i        => clk_i,
      clk_onfi_i   => clk_onfi_i,
      rst_ni       => rst_ni,
      start_i      => start_dout_s,
      len_i        => len_s,
      repeat_i     => repeat_s,
      done_o       => done_dout_s,
      error_o      => error_dout_s,
      bytes_done_o => bytes_dout_s,
      rx_data_o    => rx_data_dout_s,
      rx_valid_o   => rx_valid_dout_s,
      rx_ready_i   => rx_ready_i,
      dq_in_h_i    => dq_in_h_i,
      dq_in_l_i    => dq_in_l_i,
      dqs_in_i     => dqs_in_i,
      bus_o        => bus_dout_s
    );

  idle_inst : entity work.SyncIdleCycleFsm
    port map (
      clk_i      => clk_i,
      rst_ni     => rst_ni,
      start_i    => start_idle_s,
      delay_ns_i => delay_ns_s,
      done_o     => done_idle_s,
      bus_o      => bus_idle_s
    );

end architecture;
