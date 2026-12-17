library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the real Framebuffer and Display_Driver with raw page commands, then
-- captures the I2C traffic from the SDA/SCL lines.  Each 0x40 frame is written
-- as one hex byte per line (same text format as the framebuffer dump):
--
--   demo.hex          live view after reset and Draw
--   demo_pgup.hex     after two PgUps
--   demo_pgdown1.hex  after the first PgDown
--   demo_pgdown2.hex  after the second PgDown (back at the live view)
entity Demo_Tester is
  generic (
    CLK_PERIOD_G   : time    := 20 ns
  );
  port (
    clk_o          : out std_logic;
    pgup_no        : out std_logic;
    pgdown_no      : out std_logic;
    draw_no        : out std_logic;
    display_rst_no : out std_logic;
    shot_o         : out natural range 0 to 3;
    sda_io         : inout std_logic;
    scl_io         : inout std_logic
  );
end entity Demo_Tester;

architecture sim of Demo_Tester is
  constant BTN_HOLD_CYCLES_C : natural := 10;

  signal clk_s       : std_logic := '0';
  signal shot_s      : natural   := 0;

  -- Incremented by the monitor each time a full 1024-byte frame has been
  -- captured, so the stimulus can wait for a frame before moving the view.
  signal frame_cnt_s : natural   := 0;

  -- Peek into Display_Driver's view pointer to check button handling.
  alias view_ptr_s : std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0) is
    << signal .tb_demo.dut.u_display.view_ptr_s :
       std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0) >>;

begin

  clk_s  <= not clk_s after CLK_PERIOD_G / 2;
  clk_o  <= clk_s;
  shot_o <= shot_s;

  -- Fill the ring while the driver is held in reset, then release it and
  -- write the page that becomes the live view.  The driver draws once, so
  -- the exported frame is deterministic.
  stimulus : process is
  begin
    pgup_no        <= '1';
    pgdown_no      <= '1';
    draw_no        <= '1';
    display_rst_no <= '0';
    shot_s         <= 0;
    wait_cycles(clk_s, 5);

    display_rst_no <= '1';
    wait_cycles(clk_s, 1);

    press_button(clk_s, draw_no, BTN_HOLD_CYCLES_C);

    wait_frames(clk_s, frame_cnt_s, 1);
    report "Demo_Tester: initially, view_ptr_s = " & to_hstring(view_ptr_s);

    -- Step two pages back from the live view, which gives the two PgDown
    -- presses two distinct steps to walk (back to live).
    shot_s <= 1;
    press_button(clk_s, pgup_no, BTN_HOLD_CYCLES_C);
    wait_frames(clk_s, frame_cnt_s, 2);

    press_button(clk_s, pgup_no, BTN_HOLD_CYCLES_C);
    report "Demo_Tester: after PgUp, view_ptr_s = " & to_hstring(view_ptr_s);
    wait_frames(clk_s, frame_cnt_s, 3);

    shot_s <= 2;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);
    report "Demo_Tester: after PgDown, view_ptr_s = " & to_hstring(view_ptr_s);
    wait_frames(clk_s, frame_cnt_s, 4);

    shot_s <= 3;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);
    report "Demo_Tester: after PgDown, view_ptr_s = " & to_hstring(view_ptr_s);

    wait;
  end process stimulus;

  i2c_monitor: entity work.I2C_Monitor
    generic map (
      TESTER_NAME_G => "Demo_Tester",
      LAST_SHOT_G => 3,
      IMG_NAMES_G => (
        0 => string_to_name("demo.hex"),
        1 => string_to_name("demo_pgup.hex"),
        2 => string_to_name("demo_pgdown1.hex"),
        3 => string_to_name("demo_pgdown2.hex")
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
      report "Demo_Tester: timeout waiting for the image frame"
      severity failure;
    finish;
  end process watchdog;

end architecture sim;
