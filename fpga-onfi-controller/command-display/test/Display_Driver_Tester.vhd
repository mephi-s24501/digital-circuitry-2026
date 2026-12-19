library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the real Framebuffer and Display_Driver with raw page commands, then
-- captures the I2C traffic from the SDA/SCL lines.  Each 0x40 frame is written
-- as one hex byte per line (same text format as the framebuffer dump):
--
--   i2c.hex          live view after reset
--   i2c_pgup.hex     after one PgUp
--   i2c_pgdown1.hex  after the first PgDown (back at the live view)
--   i2c_pgdown2.hex  after the second PgDown
entity Display_Driver_Tester is
  generic (
    CLK_PERIOD_G   : time    := 20 ns;
    SHARED_RESET_G : boolean := false
  );
  port (
    clk_o          : out std_logic;
    busy_i         : in  std_logic;
    load_o         : out std_logic;
    cmd_o          : out onfi_command_t;
    row_o          : out std_logic_vector(15 downto 0);
    col_o          : out std_logic_vector(15 downto 0);
    fb_rst_no      : out std_logic;
    display_rst_no : out std_logic;
    pgup_no        : out std_logic;
    pgdown_no      : out std_logic;
    shot_o         : out natural range 0 to 3;
    sda_io         : inout std_logic;
    scl_io         : inout std_logic
  );
end entity Display_Driver_Tester;

architecture sim of Display_Driver_Tester is
  constant BTN_HOLD_CYCLES_C : natural := 10;

  signal clk_s       : std_logic := '0';
  signal shot_s      : natural   := 0;

  -- Incremented by the monitor each time a full 1024-byte frame has been
  -- captured, so the stimulus can wait for a frame before moving the view.
  signal frame_cnt_s : natural   := 0;

begin

  clk_s  <= not clk_s after CLK_PERIOD_G / 2;
  clk_o  <= clk_s;
  shot_o <= shot_s;

  -- Fill the ring while the driver is held in reset, then release it and
  -- write the page that becomes the live view.  The driver draws once, so
  -- the exported frame is deterministic.
  stimulus : process is
  begin
    fb_rst_no      <= '0';
    display_rst_no <= '0';
    pgup_no        <= '1';
    pgdown_no      <= '1';
    shot_s         <= 0;
    load_o         <= '0';
    cmd_o          <= ONFI_EMPTY;
    row_o          <= (others => '0');
    col_o          <= (others => '0');
    wait_cycles(clk_s, 5);
    fb_rst_no <= '1';
    if SHARED_RESET_G then
      display_rst_no <= '1';
    end if;

    wait_cycles(clk_s, 2);

    send_page(clk_s, load_o, cmd_o, row_o, col_o, busy_i,
              ONFI_READ, x"1111", x"0012");

    send_page(clk_s, load_o, cmd_o, row_o, col_o, busy_i,
              ONFI_PAGE_PROGRAM, x"2222", x"1234");

    if not SHARED_RESET_G then
      display_rst_no <= '1';
      wait_cycles(clk_s, 2);
    end if;

    send_page(clk_s, load_o, cmd_o, row_o, col_o, busy_i,
              ONFI_RESET_SYNC, x"3333", x"3456");

    wait_frames(clk_s, frame_cnt_s, 1);

    -- Move one page back.  A single PgUp only leaves one older page, so a
    -- new command page is sent afterwards while the view is detached: live
    -- moves on but the view stays, which gives the two PgDown presses two
    -- distinct steps to walk (back to live).
    shot_s <= 1;
    press_button(clk_s, pgup_no, BTN_HOLD_CYCLES_C);
    wait_frames(clk_s, frame_cnt_s, 2);

    send_page(clk_s, load_o, cmd_o, row_o, col_o, busy_i,
              ONFI_RESET, x"4444", x"5678");

    shot_s <= 2;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);
    wait_frames(clk_s, frame_cnt_s, 3);

    shot_s <= 3;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);

    wait;
  end process stimulus;

  i2c_monitor: entity work.I2C_Monitor
    generic map (
      TESTER_NAME_G => "Display_Driver_Tester",
      LAST_SHOT_G => 3,
      IMG_NAMES_G => (
        0 => string_to_name("i2c.hex"),
        1 => string_to_name("i2c_pgup.hex"),
        2 => string_to_name("i2c_pgdown1.hex"),
        3 => string_to_name("i2c_pgdown2.hex")
      )
    )
    port map (
      sda_i => sda_io,
      scl_i => scl_io,
      shot_i => shot_s,
      frame_cnt_o => frame_cnt_s
    );

  watchdog : process is
  begin
    wait for 20 ms;
    assert false
      report "Tb_Display_Driver: timeout waiting for the image frame"
      severity failure;
    finish;
  end process watchdog;

end architecture sim;
