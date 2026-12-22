library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the real Framebuffer and Display_Driver, then captures the I2C
-- traffic from the SDA/SCL lines.  Each 0x40 frame is written as one hex byte
-- per line (same text format as the framebuffer dump):
--
--   demo.hex          live view after reset and Draw
--   demo_pgup.hex     after two PgUps
--   demo_pgdown1.hex  after the first PgDown
--   demo_pgdown2.hex  after the second PgDown (back at the live view)

entity Tb_Demo is
end entity Tb_Demo;

architecture sim of Tb_Demo is

  constant CLK_PERIOD_C   : time     := 20 ns;

  -- This is an unrealistic clock rate for I2C,
  -- but it makes the testing faster, so why not? (10 MHz breaks it tho)
  constant I2C_CLOCK_HZ_C : positive := 5_000_000;

  signal clk_s          : std_logic := '0';
  signal display_rst_ns : std_logic := '0';

  signal scl_s : std_logic;
  signal sda_s : std_logic;

  signal pgup_n_s   : std_logic;
  signal pgdown_n_s : std_logic;
  signal draw_n_s   : std_logic;

  signal shot_s : natural range 0 to 3 := 0;

  signal sda_ack_s : std_logic := 'Z';

begin

  scl_s <= 'H';
  sda_s <= 'H';
  sda_s <= sda_ack_s;

  u_ack_model : entity work.SSD1306_Model
    port map (
      sda_i => sda_s,
      scl_i => scl_s,
      ack_o => sda_ack_s
    );

  dut : entity work.Command_Display_Demo
    generic map (
      INPUT_CLOCK_HZ_G => 50_000_000,
      I2C_CLOCK_HZ_G   => I2C_CLOCK_HZ_C
    )
    port map (
      clk_i  => clk_s,
      rst_ni => display_rst_ns,

      ctrl_pgup_ni   => pgup_n_s,
      ctrl_pgdown_ni => pgdown_n_s,
      ctrl_draw_ni   => draw_n_s,

      display_scl_io => scl_s,
      display_sda_io => sda_s
    );

  tester : entity work.Demo_Tester
    generic map (
      CLK_PERIOD_G => CLK_PERIOD_C
    )
    port map (
      clk_o => clk_s,

      pgup_no   => pgup_n_s,
      pgdown_no => pgdown_n_s,
      draw_no   => draw_n_s,

      display_rst_no => display_rst_ns,
      shot_o         => shot_s,
      sda_io         => sda_s,
      scl_io         => scl_s
    );

end architecture sim;
