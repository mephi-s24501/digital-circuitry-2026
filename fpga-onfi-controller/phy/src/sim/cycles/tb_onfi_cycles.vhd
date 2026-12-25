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
  signal clk_logic_s    : std_logic;
  signal clk_logic_90_s : std_logic;
  signal pll_locked_s   : std_logic;
  signal rst_n_s       : std_logic := '0';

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

  signal wr_byte_data_s  : byte_t;
  signal wr_byte_valid_s : std_logic;
  signal wr_byte_ready_s : std_logic;
  signal wr_byte_ready_async_s : std_logic;
  signal wr_byte_ready_sync_s  : std_logic;

  signal wr_byte_pair_data_s  : std_logic_vector(15 downto 0);
  signal wr_byte_pair_valid_s : std_logic;
  signal wr_byte_pair_ready_s : std_logic;

  signal rd_byte_pair_data_s  : std_logic_vector(15 downto 0);
  signal rd_byte_pair_valid_s : std_logic;

  signal rd_byte_data_s  : byte_t;
  signal rd_byte_valid_s : std_logic;
  signal rd_byte_ready_s : std_logic;
  signal rd_byte_data_async_s : byte_t;
  signal rd_byte_data_sync_s  : byte_t;
  signal rd_byte_valid_async_s : std_logic;
  signal rd_byte_valid_sync_s  : std_logic;

  signal din_data0_s      : byte_t;
  signal din_data1_s      : byte_t;
  signal din_byte_valid_s : std_logic;
  signal din_pair_valid_s : std_logic;
  signal din_byte_ready_s : std_logic;
  signal din_pair_ready_s : std_logic;

  signal dout_data0_s      : byte_t;
  signal dout_data1_s      : byte_t;
  signal dout_byte_valid_s : std_logic;
  signal dout_pair_valid_s : std_logic;
  signal dout_byte_ready_s : std_logic;
  signal dout_pair_ready_s : std_logic;

  signal dq_in_h_s : byte_t;
  signal dq_in_l_s : byte_t;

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
      clk_50m_i      => clk_50m_s,
      areset_i       => not rst_n_s,
      clk_logic_o    => clk_logic_s,
      clk_logic_90_o => clk_logic_90_s,
      locked_o       => pll_locked_s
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
  din_data0_s      <= wr_byte_pair_data_s(7 downto 0);
  din_data1_s      <= wr_byte_pair_data_s(15 downto 8);
  din_byte_valid_s <= wr_byte_valid_s;
  din_pair_valid_s <= wr_byte_pair_valid_s;
  wr_byte_ready_s       <= wr_byte_ready_async_s or wr_byte_ready_sync_s or din_byte_ready_s;
  wr_byte_pair_ready_s  <= din_pair_ready_s;

  rd_byte_pair_data_s    <= dout_data1_s & dout_data0_s;
  rd_byte_pair_valid_s   <= dout_pair_valid_s when mode_ss_s = '1' else '0';
  dout_byte_ready_s <= rd_byte_ready_s when mode_ss_s = '1' else '0';
  dout_pair_ready_s <= rd_byte_ready_s when mode_ss_s = '1' else '0';
  rd_byte_valid_s        <= rd_byte_valid_async_s when mode_ss_s = '0' else dout_byte_valid_s;
  rd_byte_data_s         <= rd_byte_data_async_s  when mode_ss_s = '0' else dout_data0_s;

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
      wr_byte_data_o       => wr_byte_data_s,
      wr_byte_valid_o      => wr_byte_valid_s,
      wr_byte_ready_i      => wr_byte_ready_s,
      wr_byte_pair_data_o  => wr_byte_pair_data_s,
      wr_byte_pair_valid_o => wr_byte_pair_valid_s,
      wr_byte_pair_ready_i => wr_byte_pair_ready_s,
      rd_byte_data_i       => rd_byte_data_s,
      rd_byte_valid_i      => rd_byte_valid_s,
      rd_byte_ready_o      => rd_byte_ready_s,
      rd_byte_pair_data_i  => rd_byte_pair_data_s,
      rd_byte_pair_valid_i => rd_byte_pair_valid_s,
      rd_byte_pair_ready_o => open
    );

  io_inst : entity work.OnfiIo
    port map (
      clk_logic_i    => clk_logic_s,
      clk_logic_90_i => clk_logic_90_s,
      rst_ni         => rst_n_s,
      clk_en_i       => clk_en_s,
      mode_ss_i      => mode_ss_s,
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
      dq_in_l_o     => dq_in_l_s
    );

  async_inst : entity work.CycleAsync
    port map (
      clk_i      => clk_logic_s,
      rst_ni     => rst_n_s,
      req_i      => req_async_s,
      rsp_o      => rsp_async_s,
      bus_o      => bus_async_s,
      wr_byte_data_i  => wr_byte_data_s,
      wr_byte_valid_i => wr_byte_valid_s,
      wr_byte_ready_o => wr_byte_ready_async_s,
      rd_byte_data_o  => rd_byte_data_async_s,
      rd_byte_valid_o => rd_byte_valid_async_s,
      rd_byte_ready_i => rd_byte_ready_s,
      dq_in_i    => dq_in_h_s
    );

  sync_inst : entity work.CycleSync
    port map (
      clk_i      => clk_logic_s,
      rst_ni     => rst_n_s,
      req_i      => req_sync_s,
      rsp_o      => rsp_sync_s,
      bus_o      => bus_sync_s,
      wr_byte_data_i  => wr_byte_data_s,
      wr_byte_valid_i => wr_byte_valid_s,
      wr_byte_ready_o => wr_byte_ready_sync_s,
      din_data0_i      => din_data0_s,
      din_data1_i      => din_data1_s,
      din_byte_valid_i => din_byte_valid_s,
      din_pair_valid_i => din_pair_valid_s,
      din_byte_ready_o => din_byte_ready_s,
      din_pair_ready_o => din_pair_ready_s,
      dout_data0_o      => dout_data0_s,
      dout_data1_o      => dout_data1_s,
      dout_byte_valid_o => dout_byte_valid_s,
      dout_pair_valid_o => dout_pair_valid_s,
      dout_byte_ready_i => dout_byte_ready_s,
      dout_pair_ready_i => dout_pair_ready_s,
      dq_in_h_i  => dq_in_h_s,
      dq_in_l_i  => dq_in_l_s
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
