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
    -- ctrl_pgup_ni   : in std_logic;
    -- ctrl_pgdown_ni : in std_logic;
    -- ctrl_draw_ni   : in std_logic;

    display_sda_io : inout std_logic;
    display_scl_io : inout std_logic;

    clk_i  : in  std_logic
  );
end entity Command_Display_Demo;

architecture behavioral of Command_Display_Demo is

  signal framebuf_addr_s : std_logic_vector(7 downto 0);
  signal framebuf_data_s : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

  signal clk_s           : std_logic;
  signal pgup_s           : std_logic;
  signal pll_locked_s    : std_logic;
  signal pgup_counter_s  : std_logic_vector(25 downto 0);

begin

  pgup_counter : process (pll_locked_s, clk_s) is
  begin
    if (pll_locked_s = '0') then
      pgup_s <= '1';
      pgup_counter_s <= (others => '1');
    elsif rising_edge(clk_s) then
      pgup_counter_s <= pgup_counter_s - 1;
      pgup_s <= '1';
      if pgup_counter_s = 1 then
        pgup_counter_s <= (others => '1');
        pgup_s <= '0';
      end if;
    end if;

  end process pgup_counter;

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

  u_pll: entity work.PLL
    port map (
      areset => '0',
      inclk0 => clk_i,
      c0     => clk_s,
      locked => pll_locked_s
    );

  u_rom : entity work.Demo_Framebuffer_Memory
    port map (
      address => framebuf_addr_s,
      clock   => clk_s,
      q       => framebuf_data_s
    );

end architecture behavioral;

