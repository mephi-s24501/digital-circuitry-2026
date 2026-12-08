library ieee;
use ieee.std_logic_1164.all;

entity tb_async_fifo is
  generic (
    data_width_g : positive := 8;
    address_width_g : positive := 2
  );
end entity;

architecture structural of tb_async_fifo is
  signal wr_clk, rd_clk, nRst : std_logic;
  signal wr_req, rd_req : std_logic;
  signal write_data, read_data : std_logic_vector(data_width_g - 1 downto 0);
  signal wr_full, rd_empty : std_logic;
  signal wr_usedw, rd_usedw : std_logic_vector(address_width_g downto 0);
begin
  dut : entity work.async_fifo
    generic map (data_width_g => data_width_g, address_width_g => address_width_g)
    port map (
      nRst => nRst, wr_clk => wr_clk, rd_clk => rd_clk,
      wr_req => wr_req, rd_req => rd_req,
      write_data_i => write_data, read_data_o => read_data,
      wr_full => wr_full, rd_empty => rd_empty,
      wr_usedw => wr_usedw, rd_usedw => rd_usedw
    );

  tester : entity work.async_fifo_tester
    generic map (
      data_width_g => data_width_g, address_width_g => address_width_g
    )
    port map (
      wr_clk => wr_clk, rd_clk => rd_clk, nRst => nRst,
      wr_req => wr_req, rd_req => rd_req,
      write_data => write_data, dout => read_data,
      wr_full => wr_full, rd_empty => rd_empty,
      wr_usedw => wr_usedw, rd_usedw => rd_usedw
    );
end architecture;
