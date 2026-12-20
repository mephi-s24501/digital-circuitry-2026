library ieee;
  use ieee.std_logic_1164.all;

library work;
  use work.Onfi_Pkg.all;
library nand_sim;

-- Только соединения компонентов сквозного теста `OnfiPhy`.
-- Сценарий и проверки находятся в `PhyTester`.
entity TbOnfiPhy is
end entity;

architecture sim of TbOnfiPhy is

  signal clk_50m_s     : std_logic := '0';
  signal clk_logic_s   : std_logic;
  signal clk_onfi_s    : std_logic;
  signal clk_onfi_90_s : std_logic;
  signal pll_locked_s  : std_logic;
  signal rst_n_s       : std_logic := '0';

  -- FSM-сторона FIFO.
  signal fs_hdr_in_wr_data_s     : std_logic_vector(63 downto 0);
  signal fs_hdr_in_wr_en_s       : std_logic;
  signal fs_hdr_in_full_s        : std_logic;
  signal fs_payload_in_wr_data_s : std_logic_vector(63 downto 0);
  signal fs_payload_in_wr_en_s   : std_logic;
  signal fs_payload_in_full_s    : std_logic;
  signal fs_hdr_out_rd_data_s    : std_logic_vector(63 downto 0);
  signal fs_hdr_out_rd_en_s      : std_logic;
  signal fs_hdr_out_empty_s      : std_logic;
  signal fs_rdata_rd_data_s      : std_logic_vector(63 downto 0);
  signal fs_rdata_rd_en_s        : std_logic;
  signal fs_rdata_empty_s        : std_logic;

  -- PHY-сторона FIFO.
  signal ph_hdr_in_rd_data_s     : std_logic_vector(63 downto 0);
  signal ph_hdr_in_rd_en_s       : std_logic;
  signal ph_hdr_in_empty_s       : std_logic;
  signal ph_payload_in_rd_data_s : std_logic_vector(63 downto 0);
  signal ph_payload_in_rd_en_s   : std_logic;
  signal ph_payload_in_empty_s   : std_logic;
  signal ph_hdr_out_wr_data_s    : std_logic_vector(63 downto 0);
  signal ph_hdr_out_wr_en_s      : std_logic;
  signal ph_hdr_out_full_s       : std_logic;
  signal ph_rdata_wr_data_s      : std_logic_vector(63 downto 0);
  signal ph_rdata_wr_en_s        : std_logic;
  signal ph_rdata_full_s         : std_logic;

  -- NAND-пины.
  signal nand_dq_s       : std_logic_vector(7 downto 0);
  signal nand_dqs_s      : std_logic_vector(0 downto 0);
  signal nand_ce_n_s     : std_logic;
  signal nand_wp_n_s     : std_logic;
  signal nand_cle_s      : std_logic;
  signal nand_ale_s      : std_logic;
  signal nand_clk_we_n_s : std_logic;
  signal nand_wr_re_n_s  : std_logic;
  signal nand_rb_n_s     : std_logic;
  signal phy_rb_n_s      : std_logic;

  signal rb_force_low_s   : std_logic;
  signal rb_force_ready_s : std_logic;

begin

  clk_50m_s <= not clk_50m_s after 10 ns;

  clkgen_inst : entity work.OnfiClkgen
    port map (
      clk_50m_i     => clk_50m_s,
      areset_i      => not rst_n_s,
      clk_logic_o   => clk_logic_s,
      clk_onfi_o    => clk_onfi_s,
      clk_onfi_90_o => clk_onfi_90_s,
      locked_o      => pll_locked_s
    );

  reset_process : process
  begin
    rst_n_s <= '0';
    wait for 1 us;
    rst_n_s <= '1';
    wait;
  end process;

  fifos_inst : entity work.OnfiFifoIf
    generic map (
      HDR_WIDTH_G  => 64,
      HDR_DEPTH_G  => 64,
      DATA_WIDTH_G => 64,
      DATA_DEPTH_G => 1024
    )
    port map (
      nRst_i      => rst_n_s,
      clk_fsm_i   => clk_logic_s,
      clk_logic_i => clk_logic_s,

      hdr_in_wr_data_i     => fs_hdr_in_wr_data_s,
      hdr_in_wr_en_i       => fs_hdr_in_wr_en_s,
      hdr_in_full_o        => fs_hdr_in_full_s,
      payload_in_wr_data_i => fs_payload_in_wr_data_s,
      payload_in_wr_en_i   => fs_payload_in_wr_en_s,
      payload_in_full_o    => fs_payload_in_full_s,
      hdr_out_rd_data_o    => fs_hdr_out_rd_data_s,
      hdr_out_rd_en_i      => fs_hdr_out_rd_en_s,
      hdr_out_empty_o      => fs_hdr_out_empty_s,
      rdata_rd_data_o      => fs_rdata_rd_data_s,
      rdata_rd_en_i        => fs_rdata_rd_en_s,
      rdata_empty_o        => fs_rdata_empty_s,

      hdr_in_rd_data_o     => ph_hdr_in_rd_data_s,
      hdr_in_rd_en_i       => ph_hdr_in_rd_en_s,
      hdr_in_empty_o       => ph_hdr_in_empty_s,
      payload_in_rd_data_o => ph_payload_in_rd_data_s,
      payload_in_rd_en_i   => ph_payload_in_rd_en_s,
      payload_in_empty_o   => ph_payload_in_empty_s,
      hdr_out_wr_data_i    => ph_hdr_out_wr_data_s,
      hdr_out_wr_en_i      => ph_hdr_out_wr_en_s,
      hdr_out_full_o       => ph_hdr_out_full_s,
      rdata_wr_data_i      => ph_rdata_wr_data_s,
      rdata_wr_en_i        => ph_rdata_wr_en_s,
      rdata_full_o         => ph_rdata_full_s
    );

  dut_inst : entity work.OnfiPhy
    generic map (
      FIFO_HDR_ADDR_WIDTH_G  => 6,
      FIFO_DATA_ADDR_WIDTH_G => 10,
      RB_TIMEOUT_CYCLES_G    => 400000
    )
    port map (
      clk_logic_i   => clk_logic_s,
      clk_onfi_i    => clk_onfi_s,
      clk_onfi_90_i => clk_onfi_90_s,
      rst_ni        => rst_n_s,

      hdr_in_rd_data_i     => ph_hdr_in_rd_data_s,
      hdr_in_rd_en_o       => ph_hdr_in_rd_en_s,
      hdr_in_empty_i       => ph_hdr_in_empty_s,
      payload_in_rd_data_i => ph_payload_in_rd_data_s,
      payload_in_rd_en_o   => ph_payload_in_rd_en_s,
      payload_in_empty_i   => ph_payload_in_empty_s,
      hdr_out_wr_data_o    => ph_hdr_out_wr_data_s,
      hdr_out_wr_en_o      => ph_hdr_out_wr_en_s,
      hdr_out_full_i       => ph_hdr_out_full_s,
      rdata_wr_data_o      => ph_rdata_wr_data_s,
      rdata_wr_en_o        => ph_rdata_wr_en_s,
      rdata_full_i         => ph_rdata_full_s,

      ce_n_o => nand_ce_n_s,
      cle_o  => nand_cle_s,
      ale_o  => nand_ale_s,
      we_n_o => nand_clk_we_n_s,
      re_n_o => nand_wr_re_n_s,
      dq_io  => nand_dq_s,
      dqs_io => nand_dqs_s,
      rb_n_i => phy_rb_n_s,
      wp_n_o => nand_wp_n_s
    );

  -- R/B# от NAND-модели — open-drain с подтяжкой к питанию.
  nand_rb_n_s <= 'H';

  -- Для теста таймаута и ускоренного Block Erase R/B# для PHY можно
  -- принудительно удерживать низким или высоким.
  phy_rb_n_s <= '0' when rb_force_low_s = '1' else
                '1' when rb_force_ready_s = '1' else
                nand_rb_n_s;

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

  tester_inst : entity work.PhyTester
    port map (
      clk_i  => clk_logic_s,
      rst_ni => rst_n_s,
      rb_n_i => phy_rb_n_s,
      ce_n_i => nand_ce_n_s,
      we_n_i => nand_clk_we_n_s,

      rb_force_low_o   => rb_force_low_s,
      rb_force_ready_o => rb_force_ready_s,

      hdr_in_wr_data_o     => fs_hdr_in_wr_data_s,
      hdr_in_wr_en_o       => fs_hdr_in_wr_en_s,
      hdr_in_full_i        => fs_hdr_in_full_s,
      payload_in_wr_data_o => fs_payload_in_wr_data_s,
      payload_in_wr_en_o   => fs_payload_in_wr_en_s,
      payload_in_full_i    => fs_payload_in_full_s,
      hdr_out_rd_data_i    => fs_hdr_out_rd_data_s,
      hdr_out_rd_en_o      => fs_hdr_out_rd_en_s,
      hdr_out_empty_i      => fs_hdr_out_empty_s,
      rdata_rd_data_i      => fs_rdata_rd_data_s,
      rdata_rd_en_o        => fs_rdata_rd_en_s,
      rdata_empty_i        => fs_rdata_empty_s
    );

end architecture;
