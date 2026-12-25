# Сборка интеграционного теста FSM -> PHY -> NAND-модель.
# NAND-модель остаётся внешней: перед запуском задайте переменную nand
# (или переменную окружения NAND_DIR), как в остальных тестах PHY.
#   set nand {<path/to/nand-model>}
#   do {<path/to/compile.do>}
#   run -all

onerror {abort}

# Определяем каталог стенда: переменная real_phy, окружение или поиск
# вверх от текущего каталога (Questa do не обновляет info script).
if {[info exists real_phy]} {
    set bench_dir [file normalize $real_phy]
} elseif {[info exists env(REAL_PHY_DIR)]} {
    set bench_dir [file normalize $env(REAL_PHY_DIR)]
} elseif {[info exists phy] && [file isfile [file join $phy src sim integration compile.do]]} {
    set bench_dir [file normalize [file join $phy src sim integration]]
} else {
    set bench_dir ""
    set script_dir [file dirname [file normalize [info script]]]
    if {[file tail [info script]] eq "compile.do"} {
        set bench_dir $script_dir
    } else {
        set search_dir [pwd]
        while {$bench_dir eq ""} {
            foreach candidate [list \
                [file join $search_dir compile.do] \
                [file join $search_dir phy src sim integration compile.do] \
                [file join $search_dir fpga-onfi-controller phy src sim integration compile.do]] {
                if {[file isfile $candidate]} {
                    set bench_dir [file dirname $candidate]
                    break
                }
            }
            set parent [file dirname $search_dir]
            if {$parent eq $search_dir} {
                break
            }
            set search_dir $parent
        }
    }
    if {$bench_dir eq ""} {
        error "Set real_phy variable to the integration test directory."
    }
}
set phy_root [file normalize [file join $bench_dir ../../..]]
set deps_dir [file join $bench_dir deps]
set fsm_dir [file join $deps_dir fsm]

if {![info exists nand]} {
    if {[info exists env(NAND_DIR)]} {
        set nand $env(NAND_DIR)
    } else {
        error "Set nand variable or NAND_DIR before running this script."
    }
}
set nand [file normalize $nand]

foreach path [list \
    $nand/nand_model.v \
    $nand/nand_die_model.v \
    $nand/nand_defines.vh \
    $nand/nand_parameters.vh \
    $phy_root/../Onfi_Pkg.vhd \
    $deps_dir/buffering/async_fifo.vhd \
    $deps_dir/avalonst-slave/AvalonStreamInput.vhd \
    $deps_dir/avalonst-master/avalon_stream_master.vhd \
    $fsm_dir/onfi_fsm_control.vhd \
    $phy_root/src/onfi_phy.vhd \
    $bench_dir/tb_fsm_phy_nand.vhd] {
    if {![file isfile $path]} {
        error "Required file not found: $path"
    }
}

vmap -c
vlib work
vmap work work
vlib nand_sim
vmap nand_sim nand_sim

# NAND-модель (внешняя, не из Git).
vlog -sv -work nand_sim \
    +define+SHORT_RESET \
    +incdir+$nand \
    $nand/nand_die_model.v \
    $nand/nand_model.v

# Зафиксированные зависимости теста (снимок из deps/).
vcom -2008 -work work \
    $deps_dir/buffering/async_fifo.vhd \
    $deps_dir/avalonst-slave/AvalonStreamInput.vhd \
    $deps_dir/avalonst-master/avalon_stream_master.vhd

# Общий пакет из рабочего дерева и снимок RTL FSM из deps/fsm.
vcom -2008 -work work \
    $phy_root/../Onfi_Pkg.vhd \
    $fsm_dir/onfi_fsm_pkg.vhd \
    $fsm_dir/onfi_intake.vhd \
    $fsm_dir/onfi_parameter_page.vhd \
    $fsm_dir/onfi_exchange.vhd \
    $fsm_dir/onfi_publish.vhd \
    $fsm_dir/onfi_fsm_control.vhd

# Актуальный PHY из нашей папки.
set phy $phy_root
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

# Тестер и верхний уровень стенда.
vcom -2008 -work work \
    $bench_dir/fsm_phy_tester.vhd \
    $bench_dir/tb_fsm_real_phy.vhd \
    $bench_dir/tb_fsm_phy_nand.vhd

vsim -onfinish stop -t 1ps -voptargs=+acc \
    -L altera_mf -L nand_sim \
    work.tb_fsm_phy_nand
