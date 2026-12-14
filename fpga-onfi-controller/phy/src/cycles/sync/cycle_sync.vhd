library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Верхний диспетчер source synchronous burst-циклов.
--
-- Принимает один onfi_cycle_req_t, выбирает нужный подавтомат:
--   CMD/ADDR -> sync_cmd_adr_cycle_fsm
--   DIN      -> sync_din_cycle_fsm
--   DOUT     -> sync_dout_cycle_fsm
--   IDLE     -> sync_idle_cycle_fsm
-- и мультиплексирует bus_o, потоки tx/rx, done/error/bytes_done.
--
-- Handshake:
--   rsp_o.ready = 1  -> диспетчер в IDLE и готов принять start
--   req_i.start = 1  -> запуск выбранного подавтомата
--   rsp_o.done  = 1  -> burst завершён (один такт clk_i)
--
-- В IDLE bus_o должен быть: cle=0, ale=0, wr=1, dq_out_h/l=FFh,
-- dq_oe=1, dqs_out_h/l=1, dqs_oe=1.
entity cycle_sync is
  port (
    clk_i      : in  std_logic;  -- clk_logic
    clk_onfi_i : in  std_logic;  -- clk_onfi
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

architecture rtl of cycle_sync is

  constant C_BUS_IDLE_C : onfi_bus_sync_t := (
    cle       => '0',
    ale       => '0',
    wr        => '1',
    dq_out_h  => x"FF",
    dq_out_l  => x"FF",
    dq_oe     => '0',
    dqs_out_h => '1',
    dqs_out_l => '1',
    dqs_oe    => '0'
  );

  type state_type is (
    IDLE_STATE,
    DISPATCH_STATE,
    WAIT_SUB_STATE,
    DONE_STATE
  );
  signal state_r : state_type;

  signal kind_r      : onfi_cycle_t;
  signal len_r       : natural range 0 to 65535;
  signal delay_ns_r  : natural range 0 to 65535;
  signal repeat_r    : std_logic;
  signal error_r     : std_logic;
  signal bytes_done_r : natural range 0 to 65535;
  signal done_r      : std_logic;

  signal cle_cmb_s        : std_logic;
  signal ale_cmb_s        : std_logic;
  signal cmd_adr_len_cmb_s : natural range 0 to 65535;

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

  signal rx_data_dout_s  : byte_t;
  signal rx_valid_dout_s : std_logic;
  signal error_dout_s    : std_logic;
  signal bytes_dout_s    : natural range 0 to 65535;

  signal active_cmd_adr_cmb_s : std_logic;
  signal active_din_cmb_s     : std_logic;
  signal active_dout_cmb_s    : std_logic;
  signal active_idle_cmb_s    : std_logic;
  signal sub_done_cmb_s       : std_logic;

begin

  -- CMD: cle=1, ale=0, len=1.
  -- ADDR: cle=0, ale=1, len=req.len.
  cle_cmb_s <= '1' when kind_r = CYCLE_CMD else '0';
  ale_cmb_s <= '1' when kind_r = CYCLE_ADDR else '0';
  cmd_adr_len_cmb_s <= 1 when kind_r = CYCLE_CMD else len_r;

  active_cmd_adr_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      (kind_r = CYCLE_CMD or kind_r = CYCLE_ADDR) else '0';
  active_din_cmb_s  <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      kind_r = CYCLE_DIN else '0';
  active_dout_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      kind_r = CYCLE_DOUT else '0';
  active_idle_cmb_s <= '1' when
      (state_r = DISPATCH_STATE or state_r = WAIT_SUB_STATE) and
      kind_r = CYCLE_IDLE else '0';

  start_cmd_adr_s <= '1' when state_r = DISPATCH_STATE and
      (kind_r = CYCLE_CMD or kind_r = CYCLE_ADDR) else '0';
  start_din_s  <= '1' when state_r = DISPATCH_STATE and
      kind_r = CYCLE_DIN else '0';
  start_dout_s <= '1' when state_r = DISPATCH_STATE and
      kind_r = CYCLE_DOUT else '0';
  start_idle_s <= '1' when state_r = DISPATCH_STATE and
      kind_r = CYCLE_IDLE else '0';

  sub_done_cmb_s <= done_cmd_adr_s when kind_r = CYCLE_CMD or
                                      kind_r = CYCLE_ADDR else
                    done_din_s     when kind_r = CYCLE_DIN else
                    done_dout_s    when kind_r = CYCLE_DOUT else
                    done_idle_s    when kind_r = CYCLE_IDLE else
                    '0';

  rsp_o.ready      <= '1' when state_r = IDLE_STATE else '0';
  rsp_o.done       <= done_r;
  rsp_o.error      <= error_r;
  rsp_o.bytes_done <= bytes_done_r;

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

  -- Процесс 1. Конечный автомат диспетчера.
  fsm_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= IDLE_STATE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE_STATE =>
          if req_i.start = '1' then
            state_r <= DISPATCH_STATE;
          end if;

        when DISPATCH_STATE =>
          state_r <= WAIT_SUB_STATE;

        when WAIT_SUB_STATE =>
          if sub_done_cmb_s = '1' then
            state_r <= DONE_STATE;
          end if;

        when DONE_STATE =>
          state_r <= IDLE_STATE;
      end case;
    end if;
  end process fsm_process;

  -- Процесс 2. Захват запроса.
  request_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      kind_r     <= CYCLE_IDLE;
      len_r      <= 0;
      delay_ns_r <= 0;
      repeat_r   <= '0';
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and req_i.start = '1' then
        kind_r     <= req_i.kind;
        len_r      <= req_i.len;
        delay_ns_r <= req_i.delay_ns;
        repeat_r   <= req_i.repeat;
      end if;
    end if;
  end process request_process;

  -- Процесс 3. Захват результата.
  result_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      error_r      <= '0';
      bytes_done_r <= 0;
    elsif rising_edge(clk_i) then
      if state_r = IDLE_STATE and req_i.start = '1' then
        error_r      <= '0';
        bytes_done_r <= 0;
      elsif state_r = WAIT_SUB_STATE and sub_done_cmb_s = '1' then
        if kind_r = CYCLE_DOUT then
          error_r      <= error_dout_s;
          bytes_done_r <= bytes_dout_s;
        else
          error_r      <= '0';
          bytes_done_r <= 0;
        end if;
      end if;
    end if;
  end process result_process;

  -- Процесс 4. Импульс завершения.
  done_process : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      done_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if state_r = WAIT_SUB_STATE and sub_done_cmb_s = '1' then
        done_r <= '1';
      end if;
    end if;
  end process done_process;

  -- Подавтоматы.
  cmd_adr_inst : entity work.sync_cmd_adr_cycle_fsm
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

  din_inst : entity work.sync_din_cycle_fsm
    port map (
      clk_i      => clk_i,
      clk_onfi_i => clk_onfi_i,
      rst_ni     => rst_ni,
      start_i    => start_din_s,
      len_i      => len_r,
      repeat_i   => repeat_r,
      done_o     => done_din_s,
      tx_data_i  => tx_data_i,
      tx_valid_i => tx_valid_i,
      tx_ready_o => tx_ready_din_s,
      bus_o      => bus_din_s
    );

  dout_inst : entity work.sync_dout_cycle_fsm
    port map (
      clk_i        => clk_i,
      clk_onfi_i   => clk_onfi_i,
      rst_ni       => rst_ni,
      start_i      => start_dout_s,
      len_i        => len_r,
      repeat_i     => repeat_r,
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

  idle_inst : entity work.sync_idle_cycle_fsm
    port map (
      clk_i      => clk_i,
      rst_ni     => rst_ni,
      start_i    => start_idle_s,
      delay_ns_i => delay_ns_r,
      done_o     => done_idle_s,
      bus_o      => bus_idle_s
    );

end architecture;
