set_units -time ps -capacitance fF
create_clock -name vclk -period 240
set_clock_uncertainty [expr {0.05 * 240}] [get_clocks vclk]
set_input_delay 0 -clock vclk [all_inputs]
set_output_delay 0 -clock vclk [all_outputs]
