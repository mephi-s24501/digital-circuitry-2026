# Сборка и загрузка сквозного тестбенча `OnfiPhy` с внешней NAND-моделью.
# Требуется Questa FPGA Edition с библиотекой altera_mf.
#
# В Questa->Transcript выполните команды, подставив свои пути:
#   `cd {<path/to/build-sim-dir>}`
#   `set phy {<path/to/fpga-onfi-controller/phy>}`
#   `set nand {<path/to/extracted-NAND-model>}`
#   `do {<path/to/phy_top_tb_compile.do>}`
# Используйте прямые слеши (/) в путях на любой ОС.
# Каталог сборки должен существовать, быть пустым и находиться вне репозитория.
# В каталоге phy должны находиться src/ и ip/, а общий Onfi_Pkg.vhd — в родительском каталоге.
#
# Распакуйте предоставленный архив NAND-модели в отдельный локальный каталог.
# Непосредственно в каталоге nand должны находиться файлы:
#   nand_model.v
#   nand_die_model.v
#   nand_defines.vh
#   nand_parameters.vh
# NAND-модель и результаты сборки НЕ коммитьте в Git!
#
# После успешной сборки запустите симуляцию:
#   `add wave sim:/TbOnfiPhy/*`
#   `run -all`

onerror {abort}

# Validate input directories before creating libraries.
foreach var {phy nand} {
    if {![info exists $var]} {
        error "Set $var in the Questa Transcript before running this script."
    }
}
foreach path [list $phy/../Onfi_Pkg.vhd \
                   $nand/nand_model.v \
                   $nand/nand_die_model.v \
                   $nand/nand_defines.vh \
                   $nand/nand_parameters.vh] {
    if {![file isfile $path]} {
        error "Required file not found: $path"
    }
}

# Initialize simulation libraries.
vmap -c
vlib work
vmap work work
vlib nand_sim
vmap nand_sim nand_sim

# NAND model.
# SHORT_RESET сокращает длительный power-up Reset модели в симуляции.
vlog -sv -work nand_sim \
    +define+SHORT_RESET \
    +incdir+$nand \
    $nand/nand_die_model.v \
    $nand/nand_model.v

# Common packages.
vcom -2008 -work work \
    $phy/../Onfi_Pkg.vhd \
    $phy/src/onfi_phy_pkg.vhd \
    $phy/src/onfi_timings.vhd

# Asynchronous cycles.
vcom -2008 -work work \
    $phy/src/cycles/async/async_addr_cycle_fsm.vhd \
    $phy/src/cycles/async/async_cmd_cycle_fsm.vhd \
    $phy/src/cycles/async/async_din_cycle_fsm.vhd \
    $phy/src/cycles/async/async_dout_cycle_fsm.vhd \
    $phy/src/cycles/async/async_idle_cycle_fsm.vhd \
    $phy/src/cycles/async/cycle_async.vhd

# Source synchronous cycles.
vcom -2008 -work work \
    $phy/src/cycles/sync/sync_cmd_adr_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_din_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_dout_cycle_fsm.vhd \
    $phy/src/cycles/sync/sync_idle_cycle_fsm.vhd \
    $phy/src/cycles/sync/cycle_sync.vhd

# Payload queues.
vcom -2008 -work work \
    $phy/src/queues/payload_reader.vhd \
    $phy/src/queues/payload_writer.vhd

# PHY control FSMs.
vcom -2008 -work work \
    $phy/src/fsm/rb_wait.vhd \
    $phy/src/fsm/mode_ctrl.vhd \
    $phy/src/fsm/phy_fsm.vhd

# DDR IP and physical interface.
vcom -2008 -work work \
    $phy/ip/ALTDDIO_BIDIR_IP_1.vhd \
    $phy/ip/ALTDDIO_BIDIR_IP_8.vhd \
    $phy/src/io/onfi_io.vhd

# Integrated PHY.
vcom -2008 -work work \
    $phy/src/onfi_phy.vhd

# Test-only FIFO model and wrapper (production FIFO IP is instantiated at top level).
vcom -2008 -work work \
    $phy/src/sim/queues/async_fifo.vhd \
    $phy/src/sim/queues/onfi_fifo_if.vhd

# Test-only PLL/clock generator fixture (production PLL IP stays in ip/ for Quartus editing).
vcom -2008 -work work \
    $phy/ip/ALTPLL_IP.vhd \
    $phy/src/sim/clk/onfi_clkgen.vhd

# Testbench and tester.
vcom -2008 -work work \
    $phy/src/sim/phy_top_tests/onfi_test_pkg.vhd \
    $phy/src/sim/phy_top_tests/phy_tester.vhd \
    $phy/src/sim/phy_top_tests/tb_onfi_phy.vhd

# Elaborate design.
vsim -t 1ps -voptargs=+acc \
    -L altera_mf -L nand_sim \
    work.TbOnfiPhy
