library ieee;
use ieee.std_logic_1164.all;
library nand_sim;

-- Адаптер модели повторяет TbOnfiPhy команды PHY. Файлы NAND остаются внешними.
entity tb_fsm_phy_nand is
end entity;

architecture sim of tb_fsm_phy_nand is
  signal ce_n_s : std_logic;
  signal cle_s : std_logic;
  signal ale_s : std_logic;
  signal we_n_s : std_logic;
  signal re_n_s : std_logic;
  signal wp_n_s : std_logic;
  signal rb_n_s : std_logic;
  signal dq_s : std_logic_vector(7 downto 0);
  signal dqs_s : std_logic_vector(0 downto 0);
begin
  rb_n_s <= 'H'; -- Выход NAND R/B# имеет открытый сток.
  harness : entity work.tb_fsm_real_phy
    port map (
      nand_ce_n_o => ce_n_s,
      nand_cle_o => cle_s,
      nand_ale_o => ale_s,
      nand_we_n_o => we_n_s,
      nand_re_n_o => re_n_s,
      nand_wp_n_o => wp_n_s,
      nand_rb_n_i => rb_n_s,
      nand_dq_io => dq_s,
      nand_dqs_io => dqs_s
    );
  nand_inst : entity nand_sim.nand_model
    port map (
      Dq_Io => dq_s,
      Cle => cle_s,
      Ale => ale_s,
      Clk_We_n => we_n_s,
      Wr_Re_n => re_n_s,
      Dqs => dqs_s(0),
      Ce_n => ce_n_s,
      Wp_n => wp_n_s,
      Rb_n => rb_n_s,
      ENi => '1',
      ENo => open,
      Dqs_c => open,
      Re_c => '1'
    );
end architecture;
