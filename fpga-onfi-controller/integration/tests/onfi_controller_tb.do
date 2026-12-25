onerror {abort}

set tests [pwd]
set root [file normalize ../..]
set fsm $root/fsm-control/rtl
set phy $root/phy
set disp $root/command-display
set nand [file normalize [file join $root .. .. nand-model-nda]]

if {![file exists modelsim.ini]} {vmap -c}

file delete -force work nand_sim
vlib work
vmap work work
vlib nand_sim
vmap nand_sim nand_sim

vlog -sv -work nand_sim +define+SHORT_RESET +incdir+$nand \
    $nand/nand_die_model.v \
    $nand/nand_model.v

vcom -2008 -work work $root/Onfi_Pkg.vhd
vcom -2008 -work work $tests/onfi_test_pkg.vhd
vcom -2008 -work work $fsm/onfi_fsm_pkg.vhd
vcom -2008 -work work $tests/onfi_controller_tester.vhd

vcom -2008 -work work \
    $root/buffering/async_fifo.vhd \
    $root/avalonst-slave/AvalonStreamInput.vhd \
    $root/avalonst-master/avalon_stream_master.vhd

vcom -2008 -work work \
    $fsm/onfi_intake.vhd \
    $fsm/onfi_parameter_page.vhd \
    $fsm/onfi_exchange.vhd \
    $fsm/onfi_publish.vhd \
    $fsm/onfi_fsm_control.vhd

vcom -2008 -work work \
    $phy/src/onfi_phy_pkg.vhd \
    $phy/src/onfi_timings.vhd \
    $phy/src/cycles/async/async_addr_cycle_fsm.vhd \
    $phy/src/cycles/async/async_cmd_cycle_fsm.vhd \
    $phy/src/cycles/async/async_din_cycle_fsm.vhd \
    $phy/src/cycles/async/async_dout_cycle_fsm.vhd \
    $phy/src/cycles/async/async_idle_cycle_fsm.vhd \
    $phy/src/cycles/async/cycle_async.vhd \
    $phy/src/cycles/sync/sync_cmd_adr_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_din_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_dout_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_idle_cycle_fsm.vhd \
    $phy/src/cycles/sync/cycle_sync.vhd \
    $phy/src/queues/payload_reader.vhd \
    $phy/src/queues/payload_writer.vhd \
    $phy/src/fsm/rb_wait.vhd \
    $phy/src/fsm/mode_ctrl.vhd \
    $phy/src/fsm/phy_fsm.vhd \
    $phy/ip/ALTDDIO_BIDIR_IP_1.vhd \
    $phy/ip/ALTDDIO_BIDIR_IP_8.vhd \
    $phy/src/io/onfi_io.vhd \
    $phy/src/onfi_phy.vhd

file copy -force $disp/Font.mif .

vcom -2008 -work work \
    $disp/Command_Display_Pkg.vhd \
    $disp/ip/Font_Memory.vhd \
    $disp/ip/Framebuffer_Memory.vhd \
    $disp/ip/debounce.vhd \
    $disp/ip/i2c_master_flow_mmode_behavior.vhd \
    $disp/Command_Receiver.vhd \
    $disp/Framebuffer.vhd \
    $disp/Display_Driver.vhd \
    $disp/Command_Display.vhd

vcom -2008 -work work \
    $root/integration/clock/ip/pll_core.vhd \
    $root/integration/clock/clock_manager.vhd \
    $root/integration/onfi_controller.vhd \
    $tests/onfi_controller_tb.vhd

vsim -t 1ps -onfinish stop -voptargs=+acc \
    -L altera_mf -L nand_sim \
    work.onfi_controller_tb

add wave -group Clocks sim:/onfi_controller_tb/clk_* sim:/onfi_controller_tb/rst_*
add wave -group Avalon -radix hexadecimal sim:/onfi_controller_tb/req_s sim:/onfi_controller_tb/rsp_s
add wave -group FSM \
    sim:/onfi_controller_tb/u_onfi_controller/u_fsm/u_intake/intake_state_r \
    sim:/onfi_controller_tb/u_onfi_controller/u_fsm/u_exchange/exchange_state_r \
    sim:/onfi_controller_tb/u_onfi_controller/u_fsm/u_publish/publish_state_r
add wave -group PHY sim:/onfi_controller_tb/u_onfi_controller/u_phy/fsm_inst/state_r
add wave -group NAND -radix hexadecimal sim:/onfi_controller_tb/nand_*

# temp
add wave -group NAND sim:/onfi_controller_tb/nand_rb_n_s
add wave -group PHY \
    sim:/onfi_controller_tb/u_onfi_controller/u_phy/rb_arm_s \
    sim:/onfi_controller_tb/u_onfi_controller/u_phy/rb_start_s \
    sim:/onfi_controller_tb/u_onfi_controller/u_phy/rb_ready_s \
    sim:/onfi_controller_tb/u_onfi_controller/u_phy/rb_timeout_s \
    sim:/onfi_controller_tb/u_onfi_controller/u_phy/rb_wait_inst/state_r

run -all
