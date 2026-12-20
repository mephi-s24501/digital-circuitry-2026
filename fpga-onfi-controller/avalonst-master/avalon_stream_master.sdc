# Целевая частота 50 МГц — период 20 нс
create_clock -name clk_i -period 20.000 [get_ports {clk_i}]
derive_clock_uncertainty

# Асинхронный сброс
set_false_path -from [get_ports {rst_ni}]

# Бюджет внешних синхронных интерфейсов.
# Значения 2.0 / 0.5 нс — пример; их нужно принять как допущение
# или заменить на реальные задержки FIFO/Avalon-ST.
set data_inputs [remove_from_collection [all_inputs] [get_ports {clk_i rst_ni}]]
set_input_delay  -clock clk_i -max 2.000 $data_inputs
set_input_delay  -clock clk_i -min 0.500 $data_inputs
set_output_delay -clock clk_i -max 2.000 [all_outputs]
set_output_delay -clock clk_i -min 0.500 [all_outputs]
