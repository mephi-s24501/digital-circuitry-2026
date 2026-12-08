library ieee;
use ieee.std_logic_1164.all;

entity tb_async_fifo is
  generic (
    DATA_WIDTH_G : positive := 8;
    ADDRESS_WIDTH_G : positive := 2
  );
end entity;

architecture structural of tb_async_fifo is
  type periods_t is array (natural range <>) of time;
  constant PERIODS_C : periods_t := (20 ns, 8 ns, 2500 ns); -- 50 MHz, 125 MHz, 400 kHz
  type results_t is array (PERIODS_C'range, PERIODS_C'range) of boolean;
  signal done : results_t := (others => (others => false));
begin
  writers : for w in PERIODS_C'range generate
    readers : for r in PERIODS_C'range generate
      signal wr_clk, rd_clk, nRst : std_logic;
      signal wr_req, rd_req : std_logic;
      signal write_data, read_data : std_logic_vector(DATA_WIDTH_G - 1 downto 0);
      signal wr_full, rd_empty : std_logic;
      signal wr_usedw, rd_usedw : std_logic_vector(ADDRESS_WIDTH_G downto 0);
    begin
      dut : entity work.async_fifo
        generic map (DATA_WIDTH_G => DATA_WIDTH_G, ADDRESS_WIDTH_G => ADDRESS_WIDTH_G)
        port map (
          nRst_ni => nRst, wr_clk_i => wr_clk, rd_clk_i => rd_clk,
          wr_req_i => wr_req, rd_req_i => rd_req,
          write_data_i => write_data, read_data_o => read_data,
          wr_full_o => wr_full, rd_empty_o => rd_empty,
          wr_usedw_o => wr_usedw, rd_usedw_o => rd_usedw
        );

      tester : entity work.async_fifo_tester
        generic map (
          DATA_WIDTH_G => DATA_WIDTH_G, ADDRESS_WIDTH_G => ADDRESS_WIDTH_G,
          WR_PERIOD_G => PERIODS_C(w), RD_PERIOD_G => PERIODS_C(r)
        )
        port map (
          wr_clk_o => wr_clk, rd_clk_o => rd_clk, nRst_no => nRst,
          wr_req_o => wr_req, rd_req_o => rd_req,
          done_o => done(w,r), write_data_o => write_data, dout_i => read_data,
          wr_full_i => wr_full, rd_empty_i => rd_empty,
          wr_usedw_i => wr_usedw, rd_usedw_i => rd_usedw
        );
    end generate;
  end generate;

  finish_tests : process
  begin
    wait until done = results_t'(others => (others => true));
    report "All FIFO clock combinations passed";
    std.env.finish;
    wait;
  end process;
end architecture;
