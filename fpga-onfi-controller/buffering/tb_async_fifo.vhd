library ieee;
use ieee.std_logic_1164.all;

entity tb_async_fifo is
  generic (
    DATA_WIDTH_G    : positive := 16;
    ADDRESS_WIDTH_G : positive := 9;
    PROFILE_G       : natural range 0 to 8 := 1
  );
end entity;

architecture structural of tb_async_fifo is
  signal wr_clk_s : std_logic;
  signal rd_clk_s : std_logic;
  signal nrst_ns : std_logic;
  signal wr_req_s : std_logic;
  signal rd_req_s : std_logic;
  signal write_data_s : std_logic_vector(DATA_WIDTH_G - 1 downto 0);
  signal read_data_s : std_logic_vector(DATA_WIDTH_G - 1 downto 0);
  signal wr_full_s : std_logic;
  signal rd_empty_s : std_logic;
  signal wr_usedw_s : std_logic_vector(ADDRESS_WIDTH_G downto 0);
  signal rd_usedw_s : std_logic_vector(ADDRESS_WIDTH_G downto 0);
begin
  dut : entity work.async_fifo
    generic map (
      DATA_WIDTH_G => DATA_WIDTH_G,
      ADDRESS_WIDTH_G => ADDRESS_WIDTH_G
    )
    port map (
      nrst_i => nrst_ns,
      wr_clk_i => wr_clk_s,
      rd_clk_i => rd_clk_s,
      wr_req_i => wr_req_s,
      rd_req_i => rd_req_s,
      write_data_i => write_data_s,
      read_data_o => read_data_s,
      wr_full_o => wr_full_s,
      rd_empty_o => rd_empty_s,
      wr_usedw_o => wr_usedw_s,
      rd_usedw_o => rd_usedw_s
    );

  tester : entity work.async_fifo_tester
    generic map (
      DATA_WIDTH_G => DATA_WIDTH_G,
      ADDRESS_WIDTH_G => ADDRESS_WIDTH_G,
      PROFILE_G => PROFILE_G
    )
    port map (
      wr_clk_o => wr_clk_s,
      rd_clk_o => rd_clk_s,
      nrst_no => nrst_ns,
      wr_req_o => wr_req_s,
      rd_req_o => rd_req_s,
      write_data_o => write_data_s,
      dout_i => read_data_s,
      wr_full_i => wr_full_s,
      rd_empty_i => rd_empty_s,
      wr_usedw_i => wr_usedw_s,
      rd_usedw_i => rd_usedw_s
    );
end architecture;
