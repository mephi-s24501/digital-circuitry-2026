library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;
use work.onfi_phy_pkg.all;

-- Clock and FIFO-side ports connect to the top-level integration/build flow.
-- PLL/clock generation and the four FIFO IPs are instantiated outside PHY;
-- this module contains neither PLL nor FIFO IP.
entity onfi_phy is
  generic (
    G_FIFO_HDR_WIDTH   : positive := 64;
    G_FIFO_HDR_DEPTH   : positive := 64;
    G_FIFO_DATA_WIDTH  : positive := 64;
    G_FIFO_DATA_DEPTH  : positive := 1024;
    G_RB_TIMEOUT_CYCLES : positive := 625000
  );
  port (
    clk_logic_i   : in  std_logic;
    clk_onfi_i    : in  std_logic;
    clk_onfi_90_i : in  std_logic;
    rst_ni        : in  std_logic;

    hdr_in_wr_data_i     : in  std_logic_vector(G_FIFO_HDR_WIDTH - 1 downto 0);
    hdr_in_wr_en_i       : in  std_logic;
    hdr_in_full_o        : out std_logic;
    payload_in_wr_data_i : in  std_logic_vector(G_FIFO_DATA_WIDTH - 1 downto 0);
    payload_in_wr_en_i   : in  std_logic;
    payload_in_full_o    : out std_logic;
    hdr_out_rd_data_o    : out std_logic_vector(G_FIFO_HDR_WIDTH - 1 downto 0);
    hdr_out_rd_en_i      : in  std_logic;
    hdr_out_empty_o      : out std_logic;
    rdata_rd_data_o      : out std_logic_vector(G_FIFO_DATA_WIDTH - 1 downto 0);
    rdata_rd_en_i        : in  std_logic;
    rdata_empty_o        : out std_logic;

    ce_n_o : out std_logic;
    cle_o  : out std_logic;
    ale_o  : out std_logic;
    we_n_o : out std_logic;
    re_n_o : out std_logic;
    dq_io  : inout std_logic_vector(7 downto 0);
    dqs_io : inout std_logic_vector(0 downto 0);
    rb_n_i : in  std_logic;
    wp_n_o : out std_logic
  );
end entity;

architecture rtl of onfi_phy is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
