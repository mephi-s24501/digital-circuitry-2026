library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

entity phy_fsm is
  generic (
    MAX_READ_BYTES_G : positive := 8192
  );
  port (
    clk_i, rst_ni : in std_logic;
    hdr_in_data_i : in std_logic_vector(63 downto 0);
    hdr_in_empty_i : in std_logic;
    hdr_in_rd_en_o : out std_logic;

    payload_start_o : out std_logic;
    payload_count_o : out natural range 0 to 65565;
    byte_data_i : in byte_t;
    byte_valid_i : in std_logic;
    byte_ready_o : out std_logic;

    wr_byte_data_o : out byte_t;
    wr_byte_valid_o : out std_logic;
    wr_byte_ready_i : in std_logic;
    wr_flush_o : out std_logic;
    wr_flush_ack_i : in std_logic;
    wr_clear_o : out std_logic;
    wr_bytes_written_i : in std_logic_vector(15 downto 0);

    cycle_req_o : out onfi_cycle_req_t;
    cycle_rsp_i : in onfi_cycle_rsp_t;

    mode_ss_i : in std_logic;
    mode_req_o : out onfi_mode_t;
    mode_req_valid_o : out std_logic;
    mode_done_i : in std_logic;

    rb_arm_o, rb_start_o : out std_logic;
    rb_ready_i, rb_timeout_i : in std_logic;

    hdr_out_data_o : out std_logic_vector(63 downto 0);
    hdr_out_wr_en_o : out std_logic;
    hdr_out_full_i : in std_logic
  );
end entity;

architecture rtl of phy_fsm is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
