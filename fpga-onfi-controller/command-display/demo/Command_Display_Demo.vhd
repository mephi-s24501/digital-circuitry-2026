library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use work.Command_Display_Pkg.all;
  use work.Onfi_Pkg.all;

entity Command_Display_Demo is
  generic (
    INPUT_CLOCK_HZ_G : positive := 12_000_000;
    I2C_CLOCK_HZ_G   : positive := 300_000
  );
  port (
    ctrl_pgup_ni   : in std_logic;
    ctrl_pgdown_ni : in std_logic;
    ctrl_draw_ni   : in std_logic;

    display_sda_io : inout std_logic;
    display_scl_io : inout std_logic;

    clk_i  : in  std_logic;
    rst_ni : in  std_logic
  );
end entity Command_Display_Demo;

architecture behavioral of Command_Display_Demo is

  signal framebuf_addr_s : std_logic_vector(7 downto 0);
  signal framebuf_data_s : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

begin

  u_display : entity work.Display_Driver
    generic map (
      INPUT_CLOCK_HZ_G => INPUT_CLOCK_HZ_G,
      I2C_CLOCK_HZ_G => I2C_CLOCK_HZ_G
    )
    port map (
      clk_i  => clk_i,
      rst_ni => rst_ni,

      framebuf_ptr_i  => conv_std_logic_vector(1, clog2(DISPLAY_FRAMEBUFFER_LEN_C)),
      framebuf_busy_i => '0',
      framebuf_addr_o => framebuf_addr_s,
      framebuf_data_i => framebuf_data_s,

      pgup_ni   => ctrl_pgup_ni,
      pgdown_ni => ctrl_pgdown_ni,
      draw_ni   => ctrl_draw_ni,

      display_scl_io => display_scl_io,
      display_sda_io => display_sda_io
    );

  u_rom : entity work.Demo_Framebuffer_Memory
    port map (
      address => framebuf_addr_s,
      clock   => clk_i,
      q       => framebuf_data_s
    );

end architecture behavioral;

