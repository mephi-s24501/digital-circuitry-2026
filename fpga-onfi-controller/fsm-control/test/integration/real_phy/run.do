# Inputs are absolute paths supplied by run_questa.sh.
onerror {quit -code 1 -f}
vmap -c
vlib work
vmap work work
vlib nand_sim
vmap nand_sim nand_sim
set phy $env(PHY_DIR)
set fsm $env(FSM_DIR)
set bench $env(BENCH_DIR)
set nand $env(NAND_DIR)
vlog -sv -work nand_sim +define+SHORT_RESET +incdir+$nand $nand/nand_die_model.v $nand/nand_model.v
vcom -2008 -work work $env(FIFO_FILE) $env(MASTER_FILE) $bench/../model/AvalonStreamInput.vhd
set qsf [open "$fsm/onfi_fsm_control.qsf" r]
while {[gets $qsf line] >= 0} {
    if {[regexp {^-?set_global_assignment -name VHDL_FILE (\S+)} $line -> source]} {
        vcom -2008 -work work [file normalize [file join $fsm $source]]
    }
}
close $qsf
vcom -2008 -work work $phy/src/onfi_phy_pkg.vhd $phy/src/onfi_timings.vhd
vcom -2008 -work work $phy/src/cycles/async/async_addr_cycle_fsm.vhd $phy/src/cycles/async/async_cmd_cycle_fsm.vhd $phy/src/cycles/async/async_din_cycle_fsm.vhd $phy/src/cycles/async/async_dout_cycle_fsm.vhd $phy/src/cycles/async/async_idle_cycle_fsm.vhd $phy/src/cycles/async/cycle_async.vhd
vcom -2008 -work work $phy/src/cycles/onfi_phase_gen.vhd $phy/src/cycles/sync/sync_cmd_adr_cycle_fsm.vhd $phy/src/cycles/sync/sync_din_cycle_fsm.vhd $phy/src/cycles/sync/sync_dout_cycle_fsm.vhd $phy/src/cycles/sync/sync_idle_cycle_fsm.vhd $phy/src/cycles/sync/cycle_sync.vhd
vcom -2008 -work work $phy/src/queues/payload_reader.vhd $phy/src/queues/payload_writer.vhd $phy/src/fsm/rb_wait.vhd $phy/src/fsm/mode_ctrl.vhd $phy/src/fsm/phy_fsm.vhd
vcom -2008 -work work $phy/ip/ALTDDIO_BIDIR_IP_1.vhd $phy/ip/ALTDDIO_BIDIR_IP_8.vhd $phy/src/io/onfi_io.vhd $phy/src/onfi_phy.vhd
vcom -2008 -work work $bench/fsm_phy_tester.vhd $bench/tb_fsm_real_phy.vhd $bench/tb_fsm_phy_nand.vhd
vsim -onfinish stop -t 1ps -voptargs=+acc -L altera_mf -L nand_sim work.tb_fsm_phy_nand
onbreak {quit -code 1 -f}
run -all
quit -code 0 -f
