# Запуск тестов PHY в Questa

## Тест цикловых автоматов `TbOnfiCycles`

```bash
rm -rf /tmp/onfi-sim-cycles && mkdir -p /tmp/onfi-sim-cycles
cd /tmp/onfi-sim-cycles
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; set nand {/home/dmitry/Projects/nand_model}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/phy_io_tb_compile.do}; add wave -r sim:/tbonficycles/*; run 20 ms'
```


## Сквозной тест `TbOnfiPhy`

```bash
rm -rf /tmp/onfi-sim-phy && mkdir -p /tmp/onfi-sim-phy
cd /tmp/onfi-sim-phy
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; set nand {/home/dmitry/Projects/nand_model}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/phy_top_tb_compile.do}; add wave -r sim:/tbonfiphy/*; run -all'
```


## Unit-тест `RbWait`

```bash
rm -rf /tmp/onfi-sim-rb-wait && mkdir -p /tmp/onfi-sim-rb-wait
cd /tmp/onfi-sim-rb-wait
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/rb_wait_tb_compile.do}; add wave -r sim:/tbrbwait/*; run -all'
```
