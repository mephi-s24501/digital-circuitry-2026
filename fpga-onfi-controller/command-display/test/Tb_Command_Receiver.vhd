library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use work.Onfi_Pkg.all;

-- Wires Command_Receiver to Command_Receiver_Tester.
entity Tb_Command_Receiver is
end entity Tb_Command_Receiver;

architecture sim of Tb_Command_Receiver is

  -- 125 MHz, as required by the specification.
  constant CLK_PERIOD_C : time := 8 ns;

  signal clk_s : std_logic := '0';

  signal rst_n_s : std_logic := '0';

  signal header_s     : header_in_vector_t := (others => '0');
  signal header_req_s : std_logic           := '0';

  signal load_s : std_logic;
  signal cmd_s  : onfi_command_t;
  signal row_s  : std_logic_vector(15 downto 0);
  signal col_s  : std_logic_vector(15 downto 0);

begin

  dut : entity work.Command_Receiver
    port map (
      clk_i  => clk_s,
      rst_ni => rst_n_s,

      header_i     => header_s,
      header_req_i => header_req_s,

      load_o => load_s,
      row_o  => row_s,
      col_o  => col_s,
      cmd_o  => cmd_s
    );

  tester : entity work.Command_Receiver_Tester
    generic map (
      CLK_PERIOD_G => CLK_PERIOD_C
    )
    port map (
      clk_o  => clk_s,
      rst_no => rst_n_s,

      header_o     => header_s,
      header_req_o => header_req_s,

      load_i => load_s,
      cmd_i  => cmd_s,
      row_i  => row_s,
      col_i  => col_s
    );

end architecture sim;
