library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Tb_Utils_Pkg.all;

-- Drives the PHY-side interface with PhyTester, checks that Command_Display
-- parses every command read by the PHY in exactly the same way as the
-- HDR_IN stream, and captures the rendered I2C frames.
entity Command_Display_Phy_Tester is
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    hdr_in_wr_data_o     : out header_in_vector_t;
    hdr_in_wr_en_o       : out std_logic;
    hdr_in_full_i        : in  std_logic;
    payload_in_wr_data_o : out std_logic_vector(63 downto 0);
    payload_in_wr_en_o   : out std_logic;
    payload_in_full_i    : in  std_logic;
    hdr_out_rd_data_i    : in  std_logic_vector(63 downto 0);
    hdr_out_rd_en_o      : out std_logic;
    hdr_out_empty_i      : in  std_logic;
    rdata_rd_data_i      : in  std_logic_vector(63 downto 0);
    rdata_rd_en_o        : out std_logic;
    rdata_empty_i        : in  std_logic;

    ph_hdr_in_rd_data_i : in header_in_vector_t;
    ph_hdr_in_rd_en_i   : in std_logic;

    display_load_i : in std_logic;
    display_cmd_i  : in onfi_command_t;
    display_row_i  : in std_logic_vector(15 downto 0);
    display_col_i  : in std_logic_vector(15 downto 0);

    sda_i : in std_logic;
    scl_i : in std_logic
  );
end entity Command_Display_Phy_Tester;

architecture sim of Command_Display_Phy_Tester is

  signal prev_frame_cnt_s : natural := 0;
  signal frame_cnt_s      : natural := 0;
  signal shot_s           : natural := 0;

begin

  u_tester : entity work.PhyTester
    port map (
      clk_i  => clk_i,
      rst_ni => rst_ni,

      hdr_in_wr_data_o     => hdr_in_wr_data_o,
      hdr_in_wr_en_o       => hdr_in_wr_en_o,
      hdr_in_full_i        => hdr_in_full_i,
      payload_in_wr_data_o => payload_in_wr_data_o,
      payload_in_wr_en_o   => payload_in_wr_en_o,
      payload_in_full_i    => payload_in_full_i,
      hdr_out_rd_data_i    => hdr_out_rd_data_i,
      hdr_out_rd_en_o      => hdr_out_rd_en_o,
      hdr_out_empty_i      => hdr_out_empty_i,
      rdata_rd_data_i      => rdata_rd_data_i,
      rdata_rd_en_o        => rdata_rd_en_o,
      rdata_empty_i        => rdata_empty_i
    );

  u_i2c_monitor : entity work.I2C_Monitor
    generic map (
      TESTER_NAME_G => "Command_Display_Phy_Tester",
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
      sda_i       => sda_i,
      scl_i       => scl_i,
      shot_i      => shot_s,
      frame_cnt_o => frame_cnt_s
    );

  monitor : process (clk_i, rst_ni) is
    variable header_v      : fsm_header_in_t               := vector_to_fsm_header_in((others => '0'));
    variable shifted_v     : std_logic_vector(63 downto 0) := (others => '0');
    variable cmd_v         : onfi_command_t                := ONFI_EMPTY;
    variable col_v         : std_logic_vector(15 downto 0) := (others => '0');
    variable row_v         : std_logic_vector(15 downto 0) := (others => '0');
    variable pending_v     : boolean                       := false;
    variable header_time_v : time                          := 0 ns;
    variable prev_hdr_req_v : std_logic                    := '0';
  begin
    if (rst_ni = '0') then
      cmd_v          := ONFI_EMPTY;
      col_v          := (others => '0');
      row_v          := (others => '0');
      pending_v      := false;
      header_time_v  := 0 ns;
      prev_hdr_req_v := '0';
    elsif rising_edge(clk_i) then

      if (display_load_i = '1') then
        pending_v := false;

        assert display_cmd_i = cmd_v
          report "Command_Display command mismatch: expected " &
                 onfi_command_t'image(cmd_v) & ", got " &
                 onfi_command_t'image(display_cmd_i)
          severity failure;

        assert display_col_i = col_v
          report "Command_Display COL mismatch: expected " & to_hstring(col_v) &
                 ", got " & to_hstring(display_col_i)
          severity failure;

        assert display_row_i = row_v
          report "Command_Display ROW mismatch: expected " & to_hstring(row_v) &
                 ", got " & to_hstring(display_row_i)
          severity failure;

        report "Command_Display: loaded " & onfi_command_t'image(display_cmd_i) &
               " row=" & to_hstring(display_row_i) &
               " col=" & to_hstring(display_col_i)
          severity note;

        prev_frame_cnt_s <= frame_cnt_s;
        if (frame_cnt_s > prev_frame_cnt_s) then
          shot_s <= shot_s + 1;
        end if;
      end if;

      if (ph_hdr_in_rd_en_i = '1') then
        assert not pending_v
          report "PHY read a new HDR_IN before Command_Display loaded the previous command"
          severity failure;
      end if;

      -- FIFO read data appears after the edge on which rd_en was sampled,
      -- and Command_Receiver latches it on the following edge.
      if (prev_hdr_req_v = '1') then
        header_v := vector_to_fsm_header_in(ph_hdr_in_rd_data_i);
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

      prev_hdr_req_v := ph_hdr_in_rd_en_i;
    end if;
  end process monitor;

end architecture sim;
