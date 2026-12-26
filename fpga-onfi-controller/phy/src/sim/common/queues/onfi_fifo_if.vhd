library ieee;
use ieee.std_logic_1164.all;

use work.Onfi_Pkg.all;

entity OnfiFifoIf is
  generic (
    HDR_IN_WIDTH_G  : positive := 128;
    HDR_OUT_WIDTH_G : positive := 64;
    HDR_DEPTH_G     : positive := 64;
    DATA_WIDTH_G    : positive := 64;
    DATA_DEPTH_G    : positive := 1024
  );
  port (
    nrst_i      : in  std_logic;
    clk_fsm_i   : in  std_logic;
    clk_logic_i : in  std_logic;

    -- FSM side
    hdr_in_wr_data_i   : in  std_logic_vector(HDR_IN_WIDTH_G - 1 downto 0);
    hdr_in_wr_en_i     : in  std_logic;
    hdr_in_full_o      : out std_logic;
    payload_in_wr_data_i : in  std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    payload_in_wr_en_i : in  std_logic;
    payload_in_full_o  : out std_logic;
    hdr_out_rd_data_o  : out std_logic_vector(HDR_OUT_WIDTH_G - 1 downto 0);
    hdr_out_rd_en_i    : in  std_logic;
    hdr_out_empty_o    : out std_logic;
    rdata_rd_data_o    : out std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    rdata_rd_en_i      : in  std_logic;
    rdata_empty_o      : out std_logic;

    -- PHY side
    hdr_in_rd_data_o   : out std_logic_vector(HDR_IN_WIDTH_G - 1 downto 0);
    hdr_in_rd_en_i     : in  std_logic;
    hdr_in_empty_o     : out std_logic;
    payload_in_rd_data_o : out std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    payload_in_rd_en_i : in  std_logic;
    payload_in_empty_o : out std_logic;
    hdr_out_wr_data_i  : in  std_logic_vector(HDR_OUT_WIDTH_G - 1 downto 0);
    hdr_out_wr_en_i    : in  std_logic;
    hdr_out_full_o     : out std_logic;
    rdata_wr_data_i    : in  std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    rdata_wr_en_i      : in  std_logic;
    rdata_full_o       : out std_logic
  );
end entity;

architecture rtl of OnfiFifoIf is

  constant C_HDR_ADDR_WIDTH_C  : positive := clog2(HDR_DEPTH_G);
  constant C_DATA_ADDR_WIDTH_C : positive := clog2(DATA_DEPTH_G);

begin

  assert HDR_DEPTH_G = 2 ** C_HDR_ADDR_WIDTH_C
    report "Header FIFO depth must be a power of two" severity failure;

  assert DATA_DEPTH_G = 2 ** C_DATA_ADDR_WIDTH_C
    report "Data FIFO depth must be a power of two" severity failure;

  -- Simulation-only wrapper: production FIFOs are instantiated by the
  -- top-level integration/build flow and connected to OnfiPhy directly.
  hdr_in_fifo : entity work.AsyncFifo
    generic map (
      DATA_WIDTH_G    => HDR_IN_WIDTH_G,
      ADDRESS_WIDTH_G => C_HDR_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => nrst_i,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_logic_i,
      wr_req_i     => hdr_in_wr_en_i,
      rd_req_i     => hdr_in_rd_en_i,
      write_data_i => hdr_in_wr_data_i,
      read_data_o  => hdr_in_rd_data_o,
      wr_full_o    => hdr_in_full_o,
      rd_empty_o   => hdr_in_empty_o,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  payload_in_fifo : entity work.AsyncFifo
    generic map (
      DATA_WIDTH_G    => DATA_WIDTH_G,
      ADDRESS_WIDTH_G => C_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => nrst_i,
      wr_clk_i     => clk_fsm_i,
      rd_clk_i     => clk_logic_i,
      wr_req_i     => payload_in_wr_en_i,
      rd_req_i     => payload_in_rd_en_i,
      write_data_i => payload_in_wr_data_i,
      read_data_o  => payload_in_rd_data_o,
      wr_full_o    => payload_in_full_o,
      rd_empty_o   => payload_in_empty_o,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  hdr_out_fifo : entity work.AsyncFifo
    generic map (
      DATA_WIDTH_G    => HDR_OUT_WIDTH_G,
      ADDRESS_WIDTH_G => C_HDR_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => nrst_i,
      wr_clk_i     => clk_logic_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => hdr_out_wr_en_i,
      rd_req_i     => hdr_out_rd_en_i,
      write_data_i => hdr_out_wr_data_i,
      read_data_o  => hdr_out_rd_data_o,
      wr_full_o    => hdr_out_full_o,
      rd_empty_o   => hdr_out_empty_o,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  rdata_fifo : entity work.AsyncFifo
    generic map (
      DATA_WIDTH_G    => DATA_WIDTH_G,
      ADDRESS_WIDTH_G => C_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => nrst_i,
      wr_clk_i     => clk_logic_i,
      rd_clk_i     => clk_fsm_i,
      wr_req_i     => rdata_wr_en_i,
      rd_req_i     => rdata_rd_en_i,
      write_data_i => rdata_wr_data_i,
      read_data_o  => rdata_rd_data_o,
      wr_full_o    => rdata_full_o,
      rd_empty_o   => rdata_empty_o,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

end architecture;
