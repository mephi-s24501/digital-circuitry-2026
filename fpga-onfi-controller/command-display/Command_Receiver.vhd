library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use ieee.numeric_std.all;
  use work.Onfi_Pkg.all;

-- A contract between the PHY and Command_Receiver:
--   * header_req_i is never asserted while a payload is being received;
--   * at least one idle cycle separates the last payload_req_i from the
--     next header_req_i.
entity Command_Receiver is
  generic (
    PAYLOAD_WIDTH_G : positive := 64
  );
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    -- ..._req_i are connected to rd_req_i of queues and pulsed by PHY.
    -- Command_Receiver latches queue data in the next cycle.

    header_i     : in std_logic_vector(63 downto 0);
    header_req_i : in std_logic;

    payload_i     : in std_logic_vector(PAYLOAD_WIDTH_G-1 downto 0);
    payload_req_i : in std_logic;

    load_o : out std_logic;
    row_o  : out std_logic_vector(15 downto 0);
    col_o  : out std_logic_vector(15 downto 0);
    cmd_o  : out onfi_command_t
  );
end entity Command_Receiver;

architecture rtl of Command_Receiver is

  constant PAYLOAD_BYTES_C : positive := PAYLOAD_WIDTH_G / 8;

  type state_t is (ST_IDLE, ST_PAYLOAD, ST_SEND, ST_ERROR_REPORT);
  signal state_s : state_t := ST_IDLE;

  signal payload_prefix_s     : std_logic_vector(4*PAYLOAD_WIDTH_G - 1 downto 0);
  signal payload_prefix_ptr_s : std_logic_vector(2 downto 0);

  signal payload_cnt_s : std_logic_vector(15 downto 0);

  signal header_s : fsm_header_in_t;
  signal row_s    : std_logic_vector(15 downto 0);
  signal col_s    : std_logic_vector(15 downto 0);
  signal cmd_s    : onfi_command_t;

  -- Registers to delay queue data latch for one cycle.
  signal header_req_s  : std_logic;
  signal payload_req_s : std_logic;

begin

  assert (PAYLOAD_WIDTH_G mod 8) = 0
    report "PAYLOAD_WIDTH_G must be divisible by 8"
    severity failure;

  load_o <= '1' when state_s = ST_SEND or state_s = ST_ERROR_REPORT else '0';
  row_o  <= row_s;
  col_o  <= col_s;
  cmd_o  <= ONFI_ERROR when state_s = ST_ERROR_REPORT else cmd_s;

  fsm : process(rst_ni, clk_i) is
  begin

    if (rst_ni = '0') then
      state_s <= ST_IDLE;
    elsif rising_edge(clk_i) then
      case state_s is

        when ST_IDLE =>
          if (header_req_s = '1') then
            state_s <= ST_PAYLOAD;
          end if;

        when ST_PAYLOAD =>
          -- Don't need to wait for a cycle if got unexpected header request
          if (header_req_s = '1') then
            state_s <= ST_ERROR_REPORT;
          elsif (payload_cnt_s = 0) then
            state_s <= ST_SEND;
          end if;

        when ST_SEND =>
          if (header_req_s = '1') then
            state_s <= ST_PAYLOAD;
          else
            state_s <= ST_IDLE;
          end if;

        when ST_ERROR_REPORT =>
          state_s <= ST_PAYLOAD;

      end case;
    end if;

  end process fsm;


  clock : process(rst_ni, clk_i) is

    procedure parse_address(
      row_cnt : std_logic_vector(3 downto 0);
      col_cnt : std_logic_vector(3 downto 0)
    ) is
      variable row_v : std_logic_vector(15 downto 0) := (others => '0');
      variable col_v : std_logic_vector(15 downto 0) := (others => '0');
      variable shifted_v : std_logic_vector(payload_prefix_s'range);
    begin

      if (col_cnt > 0) then
        col_v(7 downto 0) := payload_prefix_s(7 downto 0);
      end if;
      if (col_cnt > 1) then
        col_v(15 downto 8) := payload_prefix_s(15 downto 8);
      end if;

      if (row_cnt > 0) then
        shifted_v := shr(payload_prefix_s, col_cnt & "000");
        row_v(7 downto 0) := shifted_v(7 downto 0);
      end if;
      if (row_cnt > 1) then
        shifted_v := shr(payload_prefix_s, (("0" & col_cnt) + 1) & "000");
        row_v(15 downto 8) := shifted_v(7 downto 0);
      end if;

      row_s <= row_v;
      col_s <= col_v;

    end procedure;


    variable header_v     : fsm_header_in_t;
    variable prefix_ptr_v : integer range 0 to 4;

  begin

    if (rst_ni = '0') then
      payload_prefix_ptr_s <= (others => '0');
      payload_prefix_s     <= (others => '0');
      payload_cnt_s        <= (others => '0');
      header_req_s         <= '0';
      payload_req_s        <= '0';

      cmd_s <= ONFI_EMPTY;
      row_s <= (others => '0');
      col_s <= (others => '0');
    elsif rising_edge(clk_i) then
      header_v     := vector_to_fsm_header_in((others => '0'));
      prefix_ptr_v := 0;

      header_req_s  <= header_req_i;
      payload_req_s <= payload_req_i;

      if (header_req_s = '1') then
        header_v := vector_to_fsm_header_in(header_i);

        header_s      <= header_v;
        cmd_s         <= fsm_header_to_command(header_v);
        row_s         <= (others => '0');
        col_s         <= (others => '0');
        payload_cnt_s <= conv_std_logic_vector(
          conv_integer(header_v.col_cnt) + conv_integer(header_v.row_cnt),
          payload_cnt_s'length
        );
      end if;

      if (state_s = ST_PAYLOAD and header_req_s = '0') then
        if (payload_req_s = '1') then
          if (payload_cnt_s >= PAYLOAD_BYTES_C) then
            payload_cnt_s <= payload_cnt_s - PAYLOAD_BYTES_C;
          else
            payload_cnt_s <= (others => '0');
          end if;
        end if;

        if (payload_cnt_s = 0) then
          parse_address(header_s.row_cnt, header_s.col_cnt);
        end if;
      end if;

      if (state_s = ST_PAYLOAD and header_req_s = '0' and payload_req_s = '1' and payload_prefix_ptr_s <= 3) then
        prefix_ptr_v := conv_integer(payload_prefix_ptr_s);

        payload_prefix_ptr_s <= payload_prefix_ptr_s + 1;
        payload_prefix_s((prefix_ptr_v+1)*PAYLOAD_WIDTH_G - 1 downto prefix_ptr_v*PAYLOAD_WIDTH_G) <= payload_i;
      elsif (state_s /= ST_PAYLOAD or header_req_s = '1') then
        payload_prefix_ptr_s <= (others => '0');
        payload_prefix_s     <= (others => '0');
      end if;

    end if;

  end process clock;

end;
