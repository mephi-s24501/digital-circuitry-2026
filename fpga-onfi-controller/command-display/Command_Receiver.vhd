library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;

-- Receives the PHY header stream.  header_req_i is pulsed by the PHY and
-- the header data is latched on the next clock edge.
entity Command_Receiver is
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    header_i     : in header_in_vector_t;
    header_req_i : in std_logic;

    load_o : out std_logic;
    row_o  : out std_logic_vector(15 downto 0);
    col_o  : out std_logic_vector(15 downto 0);
    cmd_o  : out onfi_command_t
  );
end entity Command_Receiver;

architecture rtl of Command_Receiver is

  signal header_req_s : std_logic;
  signal load_s       : std_logic;

  signal row_s : std_logic_vector(15 downto 0);
  signal col_s : std_logic_vector(15 downto 0);
  signal cmd_s : onfi_command_t;

begin

  load_o <= load_s;
  row_o  <= row_s;
  col_o  <= col_s;
  cmd_o  <= cmd_s;

  clock : process(rst_ni, clk_i) is

    procedure parse_address(
      addr    : std_logic_vector(63 downto 0);
      row_cnt : std_logic_vector(3 downto 0);
      col_cnt : std_logic_vector(3 downto 0)
    ) is
      variable row_v : std_logic_vector(15 downto 0) := (others => '0');
      variable col_v : std_logic_vector(15 downto 0) := (others => '0');
      variable shifted_v : std_logic_vector(addr'range);
    begin

      if (col_cnt > 0) then
        col_v(7 downto 0) := addr(7 downto 0);
      end if;
      if (col_cnt > 1) then
        col_v(15 downto 8) := addr(15 downto 8);
      end if;

      if (row_cnt > 0) then
        shifted_v := shr(addr, col_cnt & "000");
        row_v(7 downto 0) := shifted_v(7 downto 0);
      end if;
      if (row_cnt > 1) then
        shifted_v := shr(addr, (("0" & col_cnt) + 1) & "000");
        row_v(15 downto 8) := shifted_v(7 downto 0);
      end if;

      row_s <= row_v;
      col_s <= col_v;

    end procedure;

    variable header_v : fsm_header_in_t;

  begin

    if (rst_ni = '0') then
      header_req_s <= '0';
      load_s       <= '0';

      cmd_s <= ONFI_EMPTY;
      row_s <= (others => '0');
      col_s <= (others => '0');
    elsif rising_edge(clk_i) then
      header_req_s <= header_req_i;
      load_s       <= header_req_s;

      if (header_req_s = '1') then
        header_v := vector_to_fsm_header_in(header_i);

        cmd_s <= fsm_header_to_command(header_v);
        parse_address(header_v.addr, header_v.row_cnt, header_v.col_cnt);
      end if;
    end if;

  end process clock;

end architecture rtl;
