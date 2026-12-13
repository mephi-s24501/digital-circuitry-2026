library ieee;
  use ieee.std_logic_1164.all;
  use work.Tb_Utils_Pkg.all;

-- Wires the top-level Command_Display to Command_Display_Tester.  The tester
-- drives the PHY-side header/payload interface, presses the view buttons and
-- exports the I2C frames.
entity Tb_Command_Display is
end entity Tb_Command_Display;

architecture sim of Tb_Command_Display is

  constant CLK_PERIOD_C   : time     := 20 ns;
  constant I2C_CLOCK_HZ_C : positive := 5_000_000;

  signal clk_s : std_logic := '0';

  signal rst_n_s : std_logic;

  signal header_s      : std_logic_vector(63 downto 0) := (others => '0');
  signal header_req_s  : std_logic                     := '0';
  signal payload_s     : std_logic_vector(63 downto 0) := (others => '0');
  signal payload_req_s : std_logic                     := '0';

  signal scl_s : std_logic;
  signal sda_s : std_logic;

  signal pgup_n_s   : std_logic;
  signal pgdown_n_s : std_logic;
  signal draw_n_s   : std_logic;

  signal sda_ack_s : std_logic := 'Z';

begin

  scl_s <= 'H';
  sda_s <= 'H';
  sda_s <= sda_ack_s;

  draw_n_s <= '1';

  u_ack_model : entity work.SSD1306_Model
    port map (
      sda_i => sda_s,
      scl_i => scl_s,
      ack_o => sda_ack_s
    );

  u_dut : entity work.Command_Display
    generic map (
      INPUT_CLOCK_HZ_G => 50_000_000,
      I2C_CLOCK_HZ_G   => I2C_CLOCK_HZ_C
    )
    port map (
      ctrl_pgup_ni   => pgup_n_s,
      ctrl_pgdown_ni => pgdown_n_s,
      ctrl_draw_ni   => draw_n_s,

      header_i      => header_s,
      header_req_i  => header_req_s,
      payload_i     => payload_s,
      payload_req_i => payload_req_s,

      display_rst_no  => open,
      display_cs_no   => open,
      display_dc_no   => open,
      display_sda_io  => sda_s,
      display_sdai_io => sda_s,
      display_scl_io  => scl_s,

      clk_i  => clk_s,
      rst_ni => rst_n_s
    );

  tester : entity work.Command_Display_Tester
    generic map (
      CLK_PERIOD_G => CLK_PERIOD_C
    )
    port map (
      clk_o => clk_s,

      header_o      => header_s,
      header_req_o  => header_req_s,
      payload_o     => payload_s,
      payload_req_o => payload_req_s,

      rst_no    => rst_n_s,
      pgup_no   => pgup_n_s,
      pgdown_no => pgdown_n_s,
      shot_o    => open,
      sda_io    => sda_s,
      scl_io    => scl_s
    );

end architecture sim;
