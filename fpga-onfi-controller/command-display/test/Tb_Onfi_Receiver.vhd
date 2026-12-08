library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;

-- Wires Onfi_Receiver to Onfi_Receiver_Tester.  The tester sends ONFI
-- command/address/data cycles and checks every load_o strobe and the latched
-- cmd_o/row_o/col_o fields.
entity Tb_Onfi_Receiver is
end entity Tb_Onfi_Receiver;

architecture sim of Tb_Onfi_Receiver is

  constant CLK_PERIOD_C : time := 20 ns;

  signal clk_s  : std_logic := '0';
  signal rst_n_s : std_logic := '0';

  -- Weak pull-ups model the idle ONFI bus.
  signal dq_s  : std_logic_vector(7 downto 0);
  signal dqs_s : std_logic;

  signal we_n_s : std_logic := '1';
  signal re_n_s : std_logic := '1';
  signal cle_s  : std_logic := '0';
  signal ale_s  : std_logic := '0';
  signal en_n_s : std_logic := '1';

  signal rb_n_s : std_logic;
  signal load_s : std_logic;
  signal cmd_s  : onfi_command_t;
  signal row_s  : std_logic_vector(15 downto 0);
  signal col_s  : std_logic_vector(15 downto 0);

begin

  dq_s  <= (others => 'H');
  dqs_s <= 'H';

  dut : entity work.Onfi_Receiver
    port map (
      dq_io  => dq_s,
      dqs_io => dqs_s,
      re_ni  => re_n_s,
      we_ni  => we_n_s,
      cle_i  => cle_s,
      ale_i  => ale_s,
      rb_no  => rb_n_s,

      load_o => load_s,
      row_o  => row_s,
      col_o  => col_s,
      cmd_o  => cmd_s,

      en_ni  => en_n_s,
      clk_i  => clk_s,
      rst_ni => rst_n_s
    );

  tester : entity work.Onfi_Receiver_Tester
    generic map (
      CLK_PERIOD_G => CLK_PERIOD_C
    )
    port map (
      clk_o  => clk_s,
      rst_no => rst_n_s,

      dq_io => dq_s,

      we_no => we_n_s,
      re_no => re_n_s,
      cle_o => cle_s,
      ale_o => ale_s,
      en_no => en_n_s,

      rb_ni  => rb_n_s,
      load_i => load_s,
      cmd_i  => cmd_s,
      row_i  => row_s,
      col_i  => col_s
    );

end architecture sim;
