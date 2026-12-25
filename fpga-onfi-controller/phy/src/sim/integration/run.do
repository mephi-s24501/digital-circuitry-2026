# Пакетный запуск: компиляция через compile.do и run -all.
# Для интерактивного запуска в Questa можно выполнить:
#   set nand {<path/to/nand-model>}
#   do {<path/to/compile.do>}
#   run -all

onerror {quit -code 1 -f}

if {[info exists real_phy]} {
    set bench_dir [file normalize $real_phy]
} elseif {[info exists env(REAL_PHY_DIR)]} {
    set bench_dir [file normalize $env(REAL_PHY_DIR)]
} elseif {[info exists phy] && [file isfile [file join $phy src sim integration run.do]]} {
    set bench_dir [file normalize [file join $phy src sim integration]]
} else {
    set bench_dir ""
    set script_dir [file dirname [file normalize [info script]]]
    if {[file tail [info script]] eq "run.do"} {
        set bench_dir $script_dir
    } else {
        set search_dir [pwd]
        while {$bench_dir eq ""} {
            foreach candidate [list \
                [file join $search_dir run.do] \
                [file join $search_dir phy src sim integration run.do] \
                [file join $search_dir fpga-onfi-controller phy src sim integration run.do]] {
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
if {![info exists nand] && [info exists env(NAND_DIR)]} {
    set nand $env(NAND_DIR)
}

source [file join $bench_dir compile.do]
run -all
quit -code 0 -f
