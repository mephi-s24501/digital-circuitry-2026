create_clock -name board_clk -period 20.000 [get_ports {clk_50m_i}]
derive_pll_clocks
derive_clock_uncertainty

# Only the FIFOs and reset-release synchronizer cross from the board-side domain.
# Keep the three PLL outputs timed together.
set_clock_groups -asynchronous -group [get_clocks board_clk] \
    -group [remove_from_collection [all_clocks] [get_clocks board_clk]]

set_max_skew 4.0 -from [get_registers {*|wr_gray_r[*]}] -to [get_registers {*|wr_gray_rd_sync1_r[*]}]
set_max_skew 4.0 -from [get_registers {*|rd_gray_r[*]}] -to [get_registers {*|rd_gray_wr_sync1_r[*]}]
