# Сборка и запуск unit-теста RbWait в Questa.
# Требуется Questa; каталог сборки должен находиться вне репозитория.
#   `cd {<path/to/build-sim-dir>}`
#   `set phy {<path/to/fpga-onfi-controller/phy>}`
#   `do {<path/to/unit/compile.do>}`
# После успешной сборки:
#   `add wave -r sim:/tbrbwait/*`
#   `run -all`

onerror {abort}

if {![info exists phy]} {
    error "Set phy in the Questa Transcript before running this script."
}
if {![file isfile $phy/src/onfi_timings.vhd]} {
    error "Required file not found: $phy/src/onfi_timings.vhd"
}

vmap -c
vlib work
vmap work work

vcom -2008 -work work \
    $phy/src/onfi_timings.vhd \
    $phy/src/fsm/rb_wait.vhd \
    $phy/src/sim/unit/rb_wait_tester.vhd \
    $phy/src/sim/unit/tb_rb_wait.vhd

vsim -t 1ps -voptargs=+acc work.TbRbWait
