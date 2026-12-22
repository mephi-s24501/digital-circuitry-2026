library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.onfi_phy_pkg.all;
library nand_sim;

-- Только соединение компонентов. Сценарий находится в CycleTester.
entity TbOnfiCycles is
end entity;

architecture sim of TbOnfiCycles is

  signal clk_50m_s     : std_logic := '0';
  signal clk_logic_s   : std_logic;
  signal pll_locked_s  : std_logic;
  signal rst_n_s       : std_logic := '0';

  signal phase_s        : std_logic_vector(3 downto 0) := (others => '0');
  signal clk_onfi_ref_s : std_logic;
  signal nand_clk_s     : std_logic;

  signal mode_ss_s : std_logic;
  signal clk_en_s  : std_logic := '1';
  signal ce_n_s    : std_logic := '0';
  signal wp_n_s    : std_logic := '1';
  signal rb_n_s    : std_logic;

  signal req_async_s : onfi_cycle_req_t;
  signal rsp_async_s : onfi_cycle_rsp_t;
  signal bus_async_s : onfi_bus_async_t;

  signal req_sync_s : onfi_cycle_req_t;
  signal rsp_sync_s : onfi_cycle_rsp_t;
  signal bus_sync_s : onfi_bus_sync_t;

  signal tx_data_s  : byte_t;
  signal tx_valid_s : std_logic;
  signal tx_ready_s : std_logic;
  signal tx_ready_async_s : std_logic;
  signal tx_ready_sync_s  : std_logic;

  signal rx_data_s  : byte_t;
  signal rx_valid_s : std_logic;
  signal rx_ready_s : std_logic;
  signal rx_data_async_s : byte_t;
  signal rx_data_sync_s  : byte_t;
  signal rx_valid_async_s : std_logic;
  signal rx_valid_sync_s  : std_logic;

  signal dq_in_h_s : byte_t;
  signal dq_in_l_s : byte_t;
  signal dqs_in_s  : std_logic;

  -- PHY <-> NAND physical interface.
  signal nand_dq_s       : std_logic_vector(7 downto 0);
  signal nand_cle_s      : std_logic;
  signal nand_ale_s      : std_logic;
  signal nand_clk_we_n_s : std_logic;
  signal nand_wr_re_n_s  : std_logic;
  signal nand_dqs_s      : std_logic_vector(0 downto 0);
  signal nand_ce_n_s     : std_logic;
  signal nand_wp_n_s     : std_logic;
  signal nand_rb_n_s     : std_logic;

begin

  -- Тактирование: тестовая PLL-фикстура (production PLL — на top-level).
  clk_50m_s <= not clk_50m_s after 10 ns;

  clkgen_inst : entity work.OnfiClkgen
    port map (
      clk_50m_i     => clk_50m_s,
      areset_i      => not rst_n_s,
      clk_logic_o   => clk_logic_s,
      locked_o      => pll_locked_s
    );

  phase_gen_inst : entity work.OnfiPhaseGen
    port map (
      clk_i          => clk_logic_s,
      rst_ni         => rst_n_s,
      clk_en_i       => clk_en_s,
      phase_o        => phase_s,
      clk_onfi_ref_o => clk_onfi_ref_s,
      nand_clk_o     => nand_clk_s
    );

  -- Reset.
  reset_process : process
  begin
    rst_n_s <= '0';
    wait for 100 ns;
    rst_n_s <= '1';
    wait;
  end process reset_process;

  -- Общие потоки.
  tx_ready_s <= tx_ready_async_s or tx_ready_sync_s;
  rx_valid_s <= rx_valid_async_s or rx_valid_sync_s;
  rx_data_s  <= rx_data_async_s when mode_ss_s = '0' else rx_data_sync_s;

  -- R/B# — open-drain: подтяжка к питанию.
  nand_rb_n_s <= 'H';

  tester_inst : entity work.CycleTester
    port map (
      clk_i       => clk_logic_s,
      rst_ni      => rst_n_s,
      mode_ss_o   => mode_ss_s,
      rb_n_i      => rb_n_s,
      req_async_o => req_async_s,
      rsp_async_i => rsp_async_s,
      req_sync_o  => req_sync_s,
      rsp_sync_i  => rsp_sync_s,
      tx_data_o   => tx_data_s,
      tx_valid_o  => tx_valid_s,
      tx_ready_i  => tx_ready_s,
      rx_data_i   => rx_data_s,
      rx_valid_i  => rx_valid_s,
      rx_ready_o  => rx_ready_s
    );

  io_inst : entity work.OnfiIo
    port map (
      clk_logic_i   => clk_logic_s,
      rst_ni        => rst_n_s,
      phase_i       => phase_s,
      nand_clk_i    => nand_clk_s,
      mode_ss_i     => mode_ss_s,
      ce_n_i        => ce_n_s,
      wp_n_i        => wp_n_s,
      bus_async_i   => bus_async_s,
      bus_sync_i    => bus_sync_s,
      ce_n_o        => nand_ce_n_s,
      wp_n_o        => nand_wp_n_s,
      cle_o         => nand_cle_s,
      ale_o         => nand_ale_s,
      we_n_o        => nand_clk_we_n_s,
      re_n_o        => nand_wr_re_n_s,
      dq_io         => nand_dq_s,
      dqs_io        => nand_dqs_s,
      rb_n_i        => nand_rb_n_s,
      rb_n_o        => rb_n_s,
      dq_in_h_o     => dq_in_h_s,
      dq_in_l_o     => dq_in_l_s,
      dqs_in_o      => dqs_in_s
    );

  async_inst : entity work.CycleAsync
    port map (
      clk_i      => clk_logic_s,
      rst_ni     => rst_n_s,
      req_i      => req_async_s,
      rsp_o      => rsp_async_s,
      bus_o      => bus_async_s,
      tx_data_i  => tx_data_s,
      tx_valid_i => tx_valid_s,
      tx_ready_o => tx_ready_async_s,
      rx_data_o  => rx_data_async_s,
      rx_valid_o => rx_valid_async_s,
      rx_ready_i => rx_ready_s,
      dq_in_i    => dq_in_h_s
    );

  sync_inst : entity work.CycleSync
    port map (
      clk_i      => clk_logic_s,
      clk_onfi_i => clk_onfi_ref_s,
      rst_ni     => rst_n_s,
      req_i      => req_sync_s,
      rsp_o      => rsp_sync_s,
      bus_o      => bus_sync_s,
      tx_data_i  => tx_data_s,
      tx_valid_i => tx_valid_s,
      tx_ready_o => tx_ready_sync_s,
      rx_data_o  => rx_data_sync_s,
      rx_valid_o => rx_valid_sync_s,
      rx_ready_i => rx_ready_s,
      dq_in_h_i  => dq_in_h_s,
      dq_in_l_i  => dq_in_l_s,
      dqs_in_i   => dqs_in_s
    );

  nand_model_inst : entity nand_sim.nand_model
    port map (
      Dq_Io    => nand_dq_s,
      Cle      => nand_cle_s,
      Ale      => nand_ale_s,
      Clk_We_n => nand_clk_we_n_s,
      Wr_Re_n  => nand_wr_re_n_s,
      Dqs      => nand_dqs_s(0),
      Ce_n     => nand_ce_n_s,
      Wp_n     => nand_wp_n_s,
      Rb_n     => nand_rb_n_s,

      -- ONFI extensions not used by the controller.
      ENi   => '1',
      ENo   => open,
      Dqs_c => open,
      Re_c  => '1'
    );

end architecture;
