library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;

package onfi_phy_pkg is

  constant C_HDR_WIDTH  : positive := 64;
  constant C_DATA_WIDTH : positive := 64;

  type onfi_mode_t is (
    MODE_ASYNC,
    MODE_SYNC
  );

  type onfi_cycle_t is (
    CYCLE_CMD,
    CYCLE_ADDR,
    CYCLE_DIN,
    CYCLE_DOUT,
    CYCLE_IDLE
  );

  type onfi_cycle_req_t is record
    kind   : onfi_cycle_t;
    start  : std_logic;
    data   : byte_t;
    data2  : byte_t;
    repeat : std_logic;
    last   : std_logic;
  end record;

  type onfi_cycle_rsp_t is record
    busy       : std_logic;
    done       : std_logic;
    data       : byte_t;
    data2      : byte_t;
    error      : std_logic;
    data_valid : std_logic;
    data_ready : std_logic;
  end record;

  type onfi_bus_async_t is record
    cle    : std_logic;
    ale    : std_logic;
    we_n   : std_logic;
    re_n   : std_logic;
    dq_out : byte_t;
    dq_oe  : std_logic;
  end record;

  type onfi_bus_sync_t is record
    cle     : std_logic;
    ale     : std_logic;
    wr      : std_logic;
    dq_out_h : byte_t;
    dq_out_l : byte_t;
    dq_oe   : std_logic;
    dqs_out_h : std_logic;
    dqs_out_l : std_logic;
    dqs_oe  : std_logic;
  end record;

  type onfi_header_t is record
    id      : std_logic_vector(15 downto 0);
    cmd1    : byte_t;
    cmd2    : byte_t;
    cmd2_en : std_logic;
    col_cnt : natural range 0 to 15;
    row_cnt : natural range 0 to 15;
    data_len : natural range 0 to 65535;
  end record;

  type onfi_status_t is record
    id       : std_logic_vector(15 downto 0);
    status   : std_logic;
    byte_cnt : natural range 0 to 65535;
    invalid_request : std_logic;
  end record;

  constant CYCLE_REQ_IDLE : onfi_cycle_req_t := (
    kind   => CYCLE_IDLE,
    start  => '0',
    data   => (others => '0'),
    data2  => (others => '0'),
    repeat => '0',
    last   => '1'
  );

  constant CYCLE_RSP_IDLE : onfi_cycle_rsp_t := (
    busy       => '0',
    done       => '0',
    data       => (others => '0'),
    data2      => (others => '0'),
    error      => '0',
    data_valid => '0',
    data_ready => '0'
  );

  function decode_header(
    h : std_logic_vector(C_HDR_WIDTH - 1 downto 0)
  ) return onfi_header_t;

  function encode_status(
    st : onfi_status_t
  ) return std_logic_vector;

  function repeat_command(cmd : onfi_command_t) return boolean;

end package onfi_phy_pkg;

package body onfi_phy_pkg is

  function decode_header(
    h : std_logic_vector(C_HDR_WIDTH - 1 downto 0)
  ) return onfi_header_t is
    variable v : onfi_header_t;
  begin
    v.id       := h(15 downto 0);
    v.cmd1     := h(23 downto 16);
    v.cmd2     := h(31 downto 24);
    v.cmd2_en  := h(32);
    v.col_cnt  := to_integer(unsigned(h(36 downto 33)));
    v.row_cnt  := to_integer(unsigned(h(40 downto 37)));
    v.data_len := to_integer(unsigned(h(56 downto 41)));
    return v;
  end function;

  function encode_status(
    st : onfi_status_t
  ) return std_logic_vector is
    variable v : std_logic_vector(C_HDR_WIDTH - 1 downto 0) := (others => '0');
  begin
    v(15 downto 0)  := st.id;
    v(16)           := st.status;
    v(32 downto 17) := std_logic_vector(to_unsigned(st.byte_cnt, 16));
    v(33)           := st.invalid_request;
    return v;
  end function;

  function repeat_command(cmd : onfi_command_t) return boolean is
  begin
    case cmd is
      when ONFI_SET_FEATURES |
           ONFI_READ_ID |
           ONFI_GET_FEATURES |
           ONFI_READ_STATUS |
           ONFI_READ_STATUS_ENHANCED =>
        return true;
      when others =>
        return false;
    end case;
  end function;

end package body onfi_phy_pkg;
