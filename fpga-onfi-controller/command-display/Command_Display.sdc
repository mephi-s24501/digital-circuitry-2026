# Command_Display timing constraints for Quartus Timing Analyzer.

# System input clock: 100 MHz.
create_clock -name clk_i -period 10.000 [get_ports {clk_i}]

# I2C SCL: nominal 300 kHz, generated from clk_i in i2c_master_flow_mmode.
# With 100 MHz / 300 kHz, the RTL divider is (100e6 / 300e3) / 4 = 83
# clocks per SCL quarter, so the real SCL period is 4 * 83 = 332 core
# clocks (3.320 us, about 301.2 kHz).
create_generated_clock -name i2c_scl \
    -source [get_ports {clk_i}] \
    -divide_by 332 \
    [get_pins {u_display|u_i2c|scl_clk|q}]

derive_clock_uncertainty

# Asynchronous reset and debounced pushbuttons.
set_false_path -from [get_ports {rst_ni}]
set_false_path -from [get_ports {ctrl_pgup_ni ctrl_pgdown_ni ctrl_draw_ni}]

# PHY header interface, synchronous to clk_i.
# External budget is a placeholder; replace with board/PHY delays if known.
set_input_delay -clock clk_i -max 2.000 [get_ports {header_i[*] header_req_i}]
set_input_delay -clock clk_i -min 0.500 [get_ports {header_i[*] header_req_i}]

# I2C inputs are asynchronous to the 100 MHz core (SCL feedback and slave ACK).
set_false_path -from [get_ports {display_scl_io display_sda_io}]

# SSD1306 I2C write data setup: tSD >= 100 ns before SCL rising edge.
# Hold (tHD) is met by construction: SDA changes while SCL is low.
set_output_delay -clock i2c_scl -max 0.100 [get_ports {display_sda_io}]
set_output_delay -clock i2c_scl -min 0.000 [get_ports {display_sda_io}]

# SCL is the bus reference clock output; allow zero external skew budget.
set_output_delay -clock i2c_scl -max 0.000 [get_ports {display_scl_io}]
set_output_delay -clock i2c_scl -min 0.000 [get_ports {display_scl_io}]
