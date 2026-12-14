-- Reference NAND model instantiation for testbenches.

library ieee;
  use ieee.std_logic_1164.all;
library nand_sim;

entity nand_model_ref_inst is
end entity nand_model_ref_inst;

architecture behavioral of nand_model_ref_inst is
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
  u_nand_model : entity nand_sim.nand_model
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
end architecture behavioral;
