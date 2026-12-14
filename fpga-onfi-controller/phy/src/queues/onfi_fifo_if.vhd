library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

entity onfi_fifo_if is
  generic (
    G_HDR_WIDTH  : positive := 64;
    G_HDR_DEPTH  : positive := 64;
    G_DATA_WIDTH : positive := 64;
    G_DATA_DEPTH : positive := 1024
  );
  port (
    nRst_i      : in  std_logic;
    clk_fsm_i   : in  std_logic;
    clk_logic_i : in  std_logic;

    -- FSM side
    hdr_in_wr_data_i   : in  std_logic_vector(G_HDR_WIDTH - 1 downto 0);
    hdr_in_wr_en_i     : in  std_logic;
    hdr_in_full_o      : out std_logic;
    payload_in_wr_data_i : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    payload_in_wr_en_i : in  std_logic;
    payload_in_full_o  : out std_logic;
    hdr_out_rd_data_o  : out std_logic_vector(G_HDR_WIDTH - 1 downto 0);
    hdr_out_rd_en_i    : in  std_logic;
    hdr_out_empty_o    : out std_logic;
    rdata_rd_data_o    : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    rdata_rd_en_i      : in  std_logic;
    rdata_empty_o      : out std_logic;

    -- PHY side
    hdr_in_rd_data_o   : out std_logic_vector(G_HDR_WIDTH - 1 downto 0);
    hdr_in_rd_en_i     : in  std_logic;
    hdr_in_empty_o     : out std_logic;
    payload_in_rd_data_o : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    payload_in_rd_en_i : in  std_logic;
    payload_in_empty_o : out std_logic;
    hdr_out_wr_data_i  : in  std_logic_vector(G_HDR_WIDTH - 1 downto 0);
    hdr_out_wr_en_i    : in  std_logic;
    hdr_out_full_o     : out std_logic;
    rdata_wr_data_i    : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    rdata_wr_en_i      : in  std_logic;
    rdata_full_o       : out std_logic
  );
end entity;

architecture rtl of onfi_fifo_if is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
