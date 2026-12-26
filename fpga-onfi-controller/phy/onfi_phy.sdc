# Основной такт PHY 100 МГц.
create_clock -name clk_logic -period 10.000 [get_ports {clk_logic_i}]

# Тот же 100 МГц со сдвигом +90° (2.5 нс) для DQS.
create_clock -name clk_logic_90 -period 10.000 -waveform {2.500 7.500} \
    [get_ports {clk_logic_90_i}]

derive_clock_uncertainty
set_false_path -from [get_ports {rst_ni}]
