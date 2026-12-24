# Reference clock: 50 MHz (20 ns)
create_clock -name clk_ref -period 20.000 [get_ports {clk_ref_i}]

# Automatically derive PLL output clocks
derive_pll_clocks

derive_clock_uncertainty
