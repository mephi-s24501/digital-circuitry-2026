library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Command_Display_Pkg.all;
  use work.Onfi_Pkg.all;

entity Command_Display_Demo is
  generic (
    INPUT_CLOCK_HZ_G : positive := 36_000_000;
    I2C_CLOCK_HZ_G   : positive := 300_000
  );
  port (
    display_sda_io : inout std_logic;
    display_scl_io : inout std_logic;

    pgup_ni : in std_logic;
    led_o   : out std_logic;

    clk_i : in  std_logic
  );
end entity Command_Display_Demo;

architecture behavioral of Command_Display_Demo is

  signal framebuf_addr_s : std_logic_vector(7 downto 0);
  signal framebuf_data_s : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

  signal clk_s           : std_logic;
  signal pll_locked_s    : std_logic;
  signal pgup_s          : std_logic;

begin

  led_o <= not pgup_ni;

  u_pll: entity work.PLL
    port map (
      areset => '0',
      inclk0 => clk_i,
      c0     => clk_s,
      locked => pll_locked_s
    );

  u_debounce: entity work.debounce
    generic map (
      WAIT_CYCLES => INPUT_CLOCK_HZ_G / 1000 -- 1 ms
    )
    port map (
      signal_in => pgup_ni,
      signal_out => pgup_s,
      clk => clk_s
    );

  u_display : entity work.Display_Driver
    generic map (
      INPUT_CLOCK_HZ_G => INPUT_CLOCK_HZ_G,
      I2C_CLOCK_HZ_G => I2C_CLOCK_HZ_G
    )
    port map (
      clk_i  => clk_s,
      rst_ni => pll_locked_s,

      framebuf_ptr_i  => conv_std_logic_vector(1, clog2(DISPLAY_FRAMEBUFFER_LEN_C)),
      framebuf_busy_i => '0',
      framebuf_addr_o => framebuf_addr_s,
      framebuf_data_i => framebuf_data_s,

      pgup_ni   => pgup_s,
      pgdown_ni => '1',
      draw_ni   => '1',

      display_scl_io => display_scl_io,
      display_sda_io => display_sda_io
    );

  u_rom : entity work.Demo_Framebuffer_Memory
    port map (
      address => framebuf_addr_s,
      clock   => clk_s,
      q       => framebuf_data_s
    );

end architecture behavioral;

