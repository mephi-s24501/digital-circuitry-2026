library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use work.Onfi_Pkg.all;

-- Wires Command_Receiver to Command_Receiver_Tester and watches the timing
-- contract from the PHY side:
--   * header_req_i is never asserted while a payload is being received;
--   * at least one idle cycle separates payload_req_i from the next
--     header_req_i.
entity Tb_Command_Receiver is
end entity Tb_Command_Receiver;

architecture sim of Tb_Command_Receiver is

  -- 125 MHz, as required by the specification.
  constant CLK_PERIOD_C : time := 8 ns;

  signal clk_s : std_logic := '0';

  signal rst_n_s : std_logic := '0';

  signal header_s     : std_logic_vector(63 downto 0) := (others => '0');
  signal header_req_s : std_logic                     := '0';

  signal payload_s     : std_logic_vector(63 downto 0) := (others => '0');
  signal payload_req_s : std_logic                     := '0';

  signal load_s : std_logic;
  signal cmd_s  : onfi_command_t;
  signal row_s  : std_logic_vector(15 downto 0);
  signal col_s  : std_logic_vector(15 downto 0);

begin

  dut : entity work.Command_Receiver
    generic map (
      PAYLOAD_WIDTH_G => 64
    )
    port map (
      clk_i  => clk_s,
      rst_ni => rst_n_s,

      header_i     => header_s,
      header_req_i => header_req_s,

      payload_i     => payload_s,
      payload_req_i => payload_req_s,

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

      payload_o     => payload_s,
      payload_req_o => payload_req_s,

      load_i => load_s,
      cmd_i  => cmd_s,
      row_i  => row_s,
      col_i  => col_s
    );

  -- Checks the stimulus itself, so an illegal header/payload combination can
  -- not silently pass as a DUT failure.
  contract_check : process (clk_s) is
    variable prev_payload_req_v : std_logic := '0';
  begin
    if rising_edge(clk_s) then
      assert not (header_req_s = '1' and payload_req_s = '1')
        report "contract: header_req_i asserted while payload_req_i is high"
        severity failure;
      assert not (header_req_s = '1' and prev_payload_req_v = '1')
        report "contract: no idle cycle between payload_req_i and header_req_i"
        severity failure;
      prev_payload_req_v := payload_req_s;
    end if;
  end process contract_check;

end architecture sim;
