library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;

-- Small helpers shared by the testbenches.
package Tb_Utils_Pkg is

  -- All this exists to support generic IMG_NAMES_G in I2C_Monitor.
  -- Instantiators of I2C_Monitor should use string_to_name() when
  -- defining image names in generic map.
  subtype img_name_t is string(1 to 64);
  type img_name_map_t is array (natural range <>) of img_name_t;
  function string_to_name(s : string) return img_name_t;
  function name_to_string(s : img_name_t) return string;

  procedure wait_cycles(
    signal clk : in std_logic;
    constant n : in natural);

  procedure wait_frames(
    signal clk : in std_logic;
    signal cnt : in natural;
    constant n : in natural);

  procedure press_button(
    signal clk : in  std_logic;
    signal btn : out std_logic;
    constant n : in  natural);

  procedure send_page(
    signal clk       : in  std_logic;
    signal load      : out std_logic;
    signal cmd       : out onfi_command_t;
    signal row       : out std_logic_vector(15 downto 0);
    signal col       : out std_logic_vector(15 downto 0);
    signal busy      : in  std_logic;
    constant command : in  onfi_command_t;
    constant row_val : in  std_logic_vector(15 downto 0);
    constant col_val : in  std_logic_vector(15 downto 0));

  -- Drive the PHY-side header/payload interface of Command_Receiver with a
  -- two-byte column and two-byte row address.  The queues are not show-ahead:
  -- each request is asserted for one cycle and its data follows on the next.
  procedure send_receiver_command(
    signal clk         : in  std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    constant command   : in  onfi_command_t;
    constant row_val   : in  std_logic_vector(15 downto 0);
    constant col_val   : in  std_logic_vector(15 downto 0));

end package Tb_Utils_Pkg;

package body Tb_Utils_Pkg is

  function string_to_name(s : string) return img_name_t is
    variable result_v : img_name_t := (others => NUL);
  begin
    result_v(1 to s'length) := s;
    return result_v;
  end function string_to_name;

  function name_to_string(s : img_name_t) return string is
    variable last_v : integer := s'high;
  begin
    for i in s'high downto s'low loop
      if s(i) /= NUL then
        last_v := i;
        exit;
      end if;
    end loop;

    return s(s'low to last_v);
  end;

  procedure wait_cycles(
    signal clk : in std_logic;
    constant n : in natural) is
  begin
    for i in 1 to n loop
      wait until rising_edge(clk);
    end loop;
  end procedure wait_cycles;

  procedure wait_frames(
    signal clk : in std_logic;
    signal cnt : in natural;
    constant n : in natural
  ) is
  begin
    while cnt < n loop
      wait until rising_edge(clk);
    end loop;
  end procedure wait_frames;

  -- Active-low button press: hold long enough for the DUT synchronizer,
  -- then release and let it settle before the next press.
  procedure press_button(
    signal clk : in  std_logic;
    signal btn : out std_logic;
    constant n : in  natural
  ) is
  begin
    btn <= '0';
    wait_cycles(clk, n);
    btn <= '1';
    wait_cycles(clk, n);
  end procedure press_button;

  procedure send_page(
    signal clk       : in  std_logic;
    signal load      : out std_logic;
    signal cmd       : out onfi_command_t;
    signal row       : out std_logic_vector(15 downto 0);
    signal col       : out std_logic_vector(15 downto 0);
    signal busy      : in  std_logic;
    constant command : in  onfi_command_t;
    constant row_val : in  std_logic_vector(15 downto 0);
    constant col_val : in  std_logic_vector(15 downto 0)) is
  begin
    wait until rising_edge(clk);
    cmd  <= command;
    row  <= row_val;
    col  <= col_val;
    load <= '1';

    -- load is sampled on the next edge; drop it afterwards.
    wait until rising_edge(clk);
    load <= '0';

    wait until rising_edge(clk);
    assert (busy = '1')
      report "busy did not assert after load"
      severity failure;

    while (busy = '1') loop
      wait until rising_edge(clk);
    end loop;
  end procedure send_page;

  procedure send_receiver_command(
    signal clk         : in  std_logic;
    signal header      : out std_logic_vector(63 downto 0);
    signal header_req  : out std_logic;
    signal payload     : out std_logic_vector(63 downto 0);
    signal payload_req : out std_logic;
    constant command   : in  onfi_command_t;
    constant row_val   : in  std_logic_vector(15 downto 0);
    constant col_val   : in  std_logic_vector(15 downto 0)
  ) is
    variable header_v : fsm_header_in_t;
    variable word_v   : std_logic_vector(63 downto 0) := (others => '0');
  begin
    header_v.id       := x"1234";
    header_v.cmd2     := x"00";
    header_v.cmd2_en  := '0';
    header_v.col_cnt  := conv_std_logic_vector(2, 4);
    header_v.row_cnt  := conv_std_logic_vector(2, 4);
    header_v.data_len := (others => '0');

    case command is
      when ONFI_READ =>
        header_v.cmd1    := x"00";
        header_v.cmd2    := x"30";
        header_v.cmd2_en := '1';
      when ONFI_PAGE_PROGRAM =>
        header_v.cmd1    := x"80";
        header_v.cmd2    := x"10";
        header_v.cmd2_en := '1';
      when ONFI_RESET_SYNC =>
        header_v.cmd1 := x"FC";
      when ONFI_RESET =>
        header_v.cmd1 := x"FF";
      when others =>
        assert false
          report "Tb_Utils_Pkg: unsupported receiver command"
          severity failure;
    end case;

    word_v(7 downto 0)   := col_val(7 downto 0);
    word_v(15 downto 8)  := col_val(15 downto 8);
    word_v(23 downto 16) := row_val(7 downto 0);
    word_v(31 downto 24) := row_val(15 downto 8);

    wait until falling_edge(clk);
    header_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header_req <= '0';
    header     <= fsm_header_to_vector(header_v);
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    header     <= (others => '0');

    payload_req <= '1';
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    payload_req <= '0';
    payload     <= word_v;
    wait until rising_edge(clk);
    wait until falling_edge(clk);
    payload     <= (others => '0');

    -- Give Command_Receiver and Framebuffer time to store the page.
    wait_cycles(clk, 64);
  end procedure send_receiver_command;

end package body Tb_Utils_Pkg;
