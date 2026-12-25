library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- End-to-end test of the FSM -> PHY -> NAND path together with
-- Command_Display.  The command scenario and checks come from the PHY
-- integration bench (tb_fsm_phy_nand / fsm_phy_tester); Command_Display
-- taps the same HDR_IN stream that the PHY reads, as in onfi_controller.
entity Tb_Command_Display_Phy is
end entity Tb_Command_Display_Phy;

architecture sim of Tb_Command_Display_Phy is

  constant I2C_CLOCK_HZ_C : positive := 5_000_000;

  signal scl_s     : std_logic;
  signal sda_s     : std_logic;
  signal sda_ack_s : std_logic := 'Z';

  signal display_header_req_s : std_logic;

  signal prev_frame_cnt_s : natural := 0;
  signal frame_cnt_s      : natural := 0;
  signal shot_s           : natural range 0 to 15 := 0;

  alias phy_clk_s : std_logic is
    << signal .Tb_Command_Display_Phy.u_fsm_phy.harness.fsm_clk_s : std_logic >>;
  alias phy_rst_n_s : std_logic is
    << signal .Tb_Command_Display_Phy.u_fsm_phy.harness.rst_n_s : std_logic >>;
  alias phy_header_s : header_in_vector_t is
    << signal .Tb_Command_Display_Phy.u_fsm_phy.harness.phy_header_s : header_in_vector_t >>;
  alias phy_fifo_read_s : std_logic_vector(0 to 3) is
    << signal .Tb_Command_Display_Phy.u_fsm_phy.harness.phy_fifo_read_s : std_logic_vector(0 to 3) >>;
  alias phy_fifo_empty_s : std_logic_vector(0 to 3) is
    << signal .Tb_Command_Display_Phy.u_fsm_phy.harness.phy_fifo_empty_s : std_logic_vector(0 to 3) >>;

  alias display_load_s : std_logic is
    << signal .Tb_Command_Display_Phy.u_display.load_s : std_logic >>;
  alias display_cmd_s : onfi_command_t is
    << signal .Tb_Command_Display_Phy.u_display.cmd_s : onfi_command_t >>;
  alias display_row_s : std_logic_vector(15 downto 0) is
    << signal .Tb_Command_Display_Phy.u_display.row_s : std_logic_vector(15 downto 0) >>;
  alias display_col_s : std_logic_vector(15 downto 0) is
    << signal .Tb_Command_Display_Phy.u_display.col_s : std_logic_vector(15 downto 0) >>;

begin

  scl_s <= 'H';
  sda_s <= 'H';
  sda_s <= sda_ack_s;

  display_header_req_s <= phy_fifo_read_s(0) and not phy_fifo_empty_s(0);

  u_fsm_phy : entity work.tb_fsm_phy_nand;

  u_display : entity work.Command_Display
    generic map (
      INPUT_CLOCK_HZ_G       => 100_000_000,
      I2C_CLOCK_HZ_G         => I2C_CLOCK_HZ_C,
      DEBOUNCE_WAIT_CYCLES_G => 1
    )
    port map (
      ctrl_pgup_ni   => '1',
      ctrl_pgdown_ni => '1',
      ctrl_draw_ni   => '1',

      header_i     => phy_header_s,
      header_req_i => display_header_req_s,

      display_sda_io => sda_s,
      display_scl_io => scl_s,

      clk_i  => phy_clk_s,
      rst_ni => phy_rst_n_s
    );

  u_ack_model : entity work.SSD1306_Model
    port map (
      sda_i => sda_s,
      scl_i => scl_s,
      ack_o => sda_ack_s
    );

  u_i2c_monitor : entity work.I2C_Monitor
    generic map (
      TESTER_NAME_G => "Tb_Command_Display_Phy",
      LAST_SHOT_G   => 15,
      IMG_NAMES_G   => (
        0  => string_to_name("cmd_0.hex"),
        1  => string_to_name("cmd_1.hex"),
        2  => string_to_name("cmd_2.hex"),
        3  => string_to_name("cmd_3.hex"),
        4  => string_to_name("cmd_4.hex"),
        5  => string_to_name("cmd_5.hex"),
        6  => string_to_name("cmd_6.hex"),
        7  => string_to_name("cmd_7.hex"),
        8  => string_to_name("cmd_8.hex"),
        9  => string_to_name("cmd_9.hex"),
        10 => string_to_name("cmd_10.hex"),
        11 => string_to_name("cmd_11.hex"),
        12 => string_to_name("cmd_12.hex"),
        13 => string_to_name("cmd_13.hex"),
        14 => string_to_name("cmd_14.hex"),
        15 => string_to_name("cmd_15.hex")
      )
    )
    port map (
      sda_i       => sda_s,
      scl_i       => scl_s,
      shot_i      => shot_s,
      frame_cnt_o => frame_cnt_s
    );

  monitor : process (phy_clk_s, phy_rst_n_s) is
    variable header_v      : fsm_header_in_t               := vector_to_fsm_header_in((others => '0'));
    variable shifted_v     : std_logic_vector(63 downto 0) := (others => '0');
    variable cmd_v         : onfi_command_t                := ONFI_EMPTY;
    variable col_v         : std_logic_vector(15 downto 0) := (others => '0');
    variable row_v         : std_logic_vector(15 downto 0) := (others => '0');
    variable pending_v     : boolean                       := false;
    variable header_time_v : time                          := 0 ns;
    variable prev_hdr_req_v : std_logic                    := '0';
  begin
    if (phy_rst_n_s = '0') then
      cmd_v          := ONFI_EMPTY;
      col_v          := (others => '0');
      row_v          := (others => '0');
      pending_v      := false;
      header_time_v  := 0 ns;
      prev_hdr_req_v := '0';
    elsif rising_edge(phy_clk_s) then

      if (display_load_s = '1') then
        pending_v := false;

        assert display_cmd_s = cmd_v
          report "Command_Display command mismatch: expected " &
                 onfi_command_t'image(cmd_v) & ", got " &
                 onfi_command_t'image(display_cmd_s)
          severity failure;

        assert display_col_s = col_v
          report "Command_Display COL mismatch: expected " & to_hstring(col_v) &
                 ", got " & to_hstring(display_col_s)
          severity failure;

        assert display_row_s = row_v
          report "Command_Display ROW mismatch: expected " & to_hstring(row_v) &
                 ", got " & to_hstring(display_row_s)
          severity failure;

        report "Command_Display: loaded " & onfi_command_t'image(display_cmd_s) &
               " row=" & to_hstring(display_row_s) &
               " col=" & to_hstring(display_col_s)
          severity note;

        prev_frame_cnt_s <= frame_cnt_s;
        if (frame_cnt_s > prev_frame_cnt_s) then
          shot_s <= shot_s + 1;
        end if;
      end if;

      if (phy_fifo_read_s(0) = '1') then
        assert not pending_v
          report "PHY read a new HDR_IN before Command_Display loaded the previous command"
          severity failure;
      end if;

      -- FIFO read data appears after the edge on which rd_en was sampled,
      -- and Command_Receiver latches it on the following edge.
      if (prev_hdr_req_v = '1') then
        header_v := vector_to_fsm_header_in(phy_header_s);
        cmd_v    := fsm_header_to_command(header_v);
        col_v    := (others => '0');
        row_v    := (others => '0');

        if (conv_integer(header_v.col_cnt) > 0) then
          col_v(7 downto 0) := header_v.addr(7 downto 0);
        end if;
        if (conv_integer(header_v.col_cnt) > 1) then
          col_v(15 downto 8) := header_v.addr(15 downto 8);
        end if;
        shifted_v := shr(header_v.addr, header_v.col_cnt & "000");
        if (conv_integer(header_v.row_cnt) > 0) then
          row_v(7 downto 0) := shifted_v(7 downto 0);
        end if;
        shifted_v := shr(header_v.addr, (("0" & header_v.col_cnt) + 1) & "000");
        if (conv_integer(header_v.row_cnt) > 1) then
          row_v(15 downto 8) := shifted_v(7 downto 0);
        end if;

        pending_v     := true;
        header_time_v := now;

        report "PHY header read: " & onfi_command_t'image(cmd_v)
          severity note;
      end if;

      if (pending_v and (now - header_time_v > 1 ms)) then
        assert false
          report "Command_Display did not produce load after PHY header"
          severity failure;
        pending_v := false;
      end if;

      prev_hdr_req_v := phy_fifo_read_s(0);
    end if;
  end process monitor;

end architecture sim;
