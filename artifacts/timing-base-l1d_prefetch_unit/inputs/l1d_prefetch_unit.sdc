set_units -time ps -capacitance fF
create_clock -name clk -period 240 [get_ports clk]
set_clock_uncertainty [expr {0.05 * 240}] [get_clocks clk]
set in_ports [lsearch -all -inline -not -exact [all_inputs] [get_ports clk]]
set_input_delay 0 -clock clk $in_ports
set_output_delay 0 -clock clk [all_outputs]
