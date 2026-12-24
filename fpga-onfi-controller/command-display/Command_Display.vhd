library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;

entity Command_Display is
  generic (
    INPUT_CLOCK_HZ_G       : positive := 50_000_000;
    I2C_CLOCK_HZ_G         : positive := 300_000;
    DEBOUNCE_WAIT_CYCLES_G : natural  := 0 -- leave default for 1 ms
  );
  port (
    ctrl_pgup_ni   : in std_logic;
    ctrl_pgdown_ni : in std_logic;
    ctrl_draw_ni   : in std_logic;

    header_i      : in std_logic_vector(63 downto 0);
    header_req_i  : in std_logic;
    payload_i     : in std_logic_vector(63 downto 0);
    payload_req_i : in std_logic;

    display_sda_io : inout std_logic;
    display_scl_io : inout std_logic;

    clk_i  : in std_logic;
    rst_ni : in std_logic
  );
end entity Command_Display;

architecture behavioral of Command_Display is

  function debounce_period return positive is
  begin

    if (DEBOUNCE_WAIT_CYCLES_G = 0) then
      return INPUT_CLOCK_HZ_G / 1000;
    else
      return DEBOUNCE_WAIT_CYCLES_G;
    end if;

  end function debounce_period;

  signal load_s : std_logic;
  signal row_s  : std_logic_vector(15 downto 0);
  signal col_s  : std_logic_vector(15 downto 0);
  signal cmd_s  : onfi_command_t;

  signal framebuf_ptr_s  : std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0);
  signal framebuf_busy_s : std_logic;
  signal framebuf_addr_s : std_logic_vector(7 downto 0);
  signal framebuf_data_s : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

  signal pgup_debounced_s   : std_logic;
  signal pgdown_debounced_s : std_logic;
  signal draw_debounced_s   : std_logic;

begin

  u_receiver: entity work.Command_Receiver
    generic map (
      PAYLOAD_WIDTH_G => 64
    )
    port map (
      clk_i  => clk_i,
      rst_ni => rst_ni,

      header_i      => header_i,
      header_req_i  => header_req_i,
      payload_i     => payload_i,
      payload_req_i => payload_req_i,

      load_o => load_s,
      row_o  => row_s,
      col_o  => col_s,
      cmd_o  => cmd_s
    );

  u_framebuffer : entity work.Framebuffer
    port map (
      clk_i  => clk_i,
      rst_ni => rst_ni,

      load_i => load_s,
      row_i  => row_s,
      col_i  => col_s,
      cmd_i  => cmd_s,

      busy_o         => framebuf_busy_s,
      framebuf_ptr_o => framebuf_ptr_s,

      framebuf_addr_i => framebuf_addr_s,
      framebuf_data_o => framebuf_data_s
    );

  u_display : entity work.Display_Driver
    generic map (
      INPUT_CLOCK_HZ_G => INPUT_CLOCK_HZ_G,
      I2C_CLOCK_HZ_G   => I2C_CLOCK_HZ_G
    )
    port map (
      clk_i  => clk_i,
      rst_ni => rst_ni,

      framebuf_ptr_i  => framebuf_ptr_s,
      framebuf_busy_i => framebuf_busy_s,

      framebuf_addr_o => framebuf_addr_s,
      framebuf_data_i => framebuf_data_s,

      pgup_ni   => pgup_debounced_s,
      pgdown_ni => pgdown_debounced_s,
      draw_ni   => draw_debounced_s,

      display_scl_io => display_scl_io,
      display_sda_io => display_sda_io
    );

  pgup_debounce: entity work.debounce
    generic map (
      WAIT_CYCLES => debounce_period
    )
    port map (
      signal_in  => ctrl_pgup_ni,
      signal_out => pgup_debounced_s,
      clk        => clk_i
    );
  pgdown_debounce: entity work.debounce
    generic map (
      WAIT_CYCLES => debounce_period
    )
    port map (
      signal_in  => ctrl_pgdown_ni,
      signal_out => pgdown_debounced_s,
      clk        => clk_i
    );
  draw_debounce: entity work.debounce
    generic map (
      WAIT_CYCLES => debounce_period
    )
    port map (
      signal_in  => ctrl_draw_ni,
      signal_out => draw_debounced_s,
      clk        => clk_i
    );

end architecture behavioral;
