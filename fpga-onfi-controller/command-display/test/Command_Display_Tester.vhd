library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the top-level Command_Display through the PHY-side header/payload
-- interface that Command_Receiver expects, then captures the I2C traffic.
--
-- Command_Display has a single reset for the receiver, framebuffer and display
-- driver, so the initial pages are written while the display driver is still
-- inside its own power-on reset.  The snapshots are the same as for
-- Tb_Display_Driver:
--
--   i2c.hex          live view after reset
--   i2c_pgup.hex     after one PgUp
--   i2c_pgdown1.hex  after the first PgDown (back at the live view)
--   i2c_pgdown2.hex  after the second PgDown
entity Command_Display_Tester is
  generic (
    CLK_PERIOD_G : time := 20 ns
  );
  port (
    clk_o         : out std_logic;
    header_o      : out std_logic_vector(63 downto 0);
    header_req_o  : out std_logic;
    payload_o     : out std_logic_vector(63 downto 0);
    payload_req_o : out std_logic;
    rst_no        : out std_logic;
    pgup_no       : out std_logic;
    pgdown_no     : out std_logic;
    shot_o        : out natural range 0 to 3;
    sda_io        : inout std_logic;
    scl_io        : inout std_logic
  );
end entity Command_Display_Tester;

architecture sim of Command_Display_Tester is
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

  stimulus : process is
  begin
    rst_no        <= '0';
    pgup_no       <= '1';
    pgdown_no     <= '1';
    shot_s        <= 0;
    header_o      <= (others => '0');
    header_req_o  <= '0';
    payload_o     <= (others => '0');
    payload_req_o <= '0';

    wait_cycles(clk_s, 5);
    rst_no <= '1';
    wait_cycles(clk_s, 2);

    send_receiver_command(clk_s, header_o, header_req_o, payload_o,
                          payload_req_o, ONFI_READ, x"1111", x"0012");

    send_receiver_command(clk_s, header_o, header_req_o, payload_o,
                          payload_req_o, ONFI_PAGE_PROGRAM, x"2222", x"1234");

    send_receiver_command(clk_s, header_o, header_req_o, payload_o,
                          payload_req_o, ONFI_RESET_SYNC, x"3333", x"3456");

    wait_frames(clk_s, frame_cnt_s, 1);

    -- Move one page back.  A single PgUp only leaves one older page, so a
    -- new command page is sent afterwards while the view is detached: live
    -- moves on but the view stays, which gives the two PgDown presses two
    -- distinct steps to walk (back to live).
    shot_s <= 1;
    press_button(clk_s, pgup_no, BTN_HOLD_CYCLES_C);
    wait_frames(clk_s, frame_cnt_s, 2);

    send_receiver_command(clk_s, header_o, header_req_o, payload_o,
                          payload_req_o, ONFI_RESET, x"4444", x"5678");

    shot_s <= 2;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);
    wait_frames(clk_s, frame_cnt_s, 3);

    shot_s <= 3;
    press_button(clk_s, pgdown_no, BTN_HOLD_CYCLES_C);

    wait;
  end process stimulus;

  i2c_monitor: entity work.I2C_Monitor
    generic map (
      TESTER_NAME_G => "Command_Display_Tester",
      LAST_SHOT_G => 3,
      IMG_NAMES_G => (
        0 => string_to_name("e2e_i2c.hex"),
        1 => string_to_name("e2e_i2c_pgup.hex"),
        2 => string_to_name("e2e_i2c_pgdown1.hex"),
        3 => string_to_name("e2e_i2c_pgdown2.hex")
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
      report "Tb_Command_Display: timeout waiting for the image frame"
      severity failure;
    finish;
  end process watchdog;

end architecture sim;
