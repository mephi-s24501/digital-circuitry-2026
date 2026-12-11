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

  constant C_HDR_ADDR_WIDTH  : positive := clog2(G_HDR_DEPTH);
  constant C_DATA_ADDR_WIDTH : positive := clog2(G_DATA_DEPTH);

begin

  hdr_in_fifo : entity work.async_fifo
    generic map (
      data_width_g    => G_HDR_WIDTH,
      address_width_g => C_HDR_ADDR_WIDTH
    )
    port map (
      nRst         => nRst_i,
      wr_clk       => clk_fsm_i,
      rd_clk       => clk_logic_i,
      wr_req       => hdr_in_wr_en_i,
      rd_req       => hdr_in_rd_en_i,
      write_data_i => hdr_in_wr_data_i,
      read_data_o  => hdr_in_rd_data_o,
      wr_full      => hdr_in_full_o,
      rd_empty     => hdr_in_empty_o,
      wr_usedw     => open,
      rd_usedw     => open
    );

  payload_in_fifo : entity work.async_fifo
    generic map (
      data_width_g    => G_DATA_WIDTH,
      address_width_g => C_DATA_ADDR_WIDTH
    )
    port map (
      nRst         => nRst_i,
      wr_clk       => clk_fsm_i,
      rd_clk       => clk_logic_i,
      wr_req       => payload_in_wr_en_i,
      rd_req       => payload_in_rd_en_i,
      write_data_i => payload_in_wr_data_i,
      read_data_o  => payload_in_rd_data_o,
      wr_full      => payload_in_full_o,
      rd_empty     => payload_in_empty_o,
      wr_usedw     => open,
      rd_usedw     => open
    );

  hdr_out_fifo : entity work.async_fifo
    generic map (
      data_width_g    => G_HDR_WIDTH,
      address_width_g => C_HDR_ADDR_WIDTH
    )
    port map (
      nRst         => nRst_i,
      wr_clk       => clk_logic_i,
      rd_clk       => clk_fsm_i,
      wr_req       => hdr_out_wr_en_i,
      rd_req       => hdr_out_rd_en_i,
      write_data_i => hdr_out_wr_data_i,
      read_data_o  => hdr_out_rd_data_o,
      wr_full      => hdr_out_full_o,
      rd_empty     => hdr_out_empty_o,
      wr_usedw     => open,
      rd_usedw     => open
    );

  rdata_fifo : entity work.async_fifo
    generic map (
      data_width_g    => G_DATA_WIDTH,
      address_width_g => C_DATA_ADDR_WIDTH
    )
    port map (
      nRst         => nRst_i,
      wr_clk       => clk_logic_i,
      rd_clk       => clk_fsm_i,
      wr_req       => rdata_wr_en_i,
      rd_req       => rdata_rd_en_i,
      write_data_i => rdata_wr_data_i,
      read_data_o  => rdata_rd_data_o,
      wr_full      => rdata_full_o,
      rd_empty     => rdata_empty_o,
      wr_usedw     => open,
      rd_usedw     => open
    );

end architecture;
