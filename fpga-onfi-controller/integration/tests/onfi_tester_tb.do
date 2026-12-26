onerror {abort}

set tests [pwd]
set root [file normalize ../..]

if {![info exists mode]} {set mode normal}

if {![file exists modelsim.ini]} {vmap -c}

file delete -force work
vlib work
vmap work work

vcom -2008 -work work $root/Onfi_Pkg.vhd
vcom -2008 -work work $tests/onfi_test_pkg.vhd
vcom -2008 -work work $root/fsm-control/rtl/onfi_fsm_pkg.vhd
vcom -2008 -work work $tests/onfi_controller_tester.vhd
vcom -2008 -work work $tests/onfi_tester_tb.vhd

vsim -t 1ps -onfinish stop -voptargs=+acc \
    -gMODE_G=$mode \
    work.onfi_tester_tb

add wave sim:/onfi_tester_tb/clk_s sim:/onfi_tester_tb/rst_ns
add wave -radix unsigned sim:/onfi_tester_tb/test_id_s
add wave -radix hexadecimal sim:/onfi_tester_tb/req_s sim:/onfi_tester_tb/rsp_s

run -all
