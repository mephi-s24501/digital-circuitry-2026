# Запуск тестов PHY в Questa

Структура тестовых файлов:

```text
phy/src/sim/
  common/       общие тестовые фикстуры: клокгенератор и FIFO-обёртки
  cycles/       цикловые тесты (TbOnfiCycles)
  top/          сквозной тест PHY (TbOnfiPhy)
  integration/  интеграционный тест FSM -> PHY -> NAND
  unit/         unit-тест RbWait (TbRbWait)
```

## Тест цикловых автоматов `TbOnfiCycles`

```bash
rm -rf /tmp/onfi-sim-cycles && mkdir -p /tmp/onfi-sim-cycles
cd /tmp/onfi-sim-cycles
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; set nand {/home/dmitry/Projects/nand_model}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/cycles/compile.do}; add wave -r sim:/tbonficycles/*; run 20 ms'
```

## Сквозной тест `TbOnfiPhy`

```bash
rm -rf /tmp/onfi-sim-phy && mkdir -p /tmp/onfi-sim-phy
cd /tmp/onfi-sim-phy
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; set nand {/home/dmitry/Projects/nand_model}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/top/compile.do}; add wave -r sim:/tbonfiphy/*; run -all'
```

## Unit-тест `RbWait`

```bash
rm -rf /tmp/onfi-sim-rb-wait && mkdir -p /tmp/onfi-sim-rb-wait
cd /tmp/onfi-sim-rb-wait
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/unit/compile.do}; add wave -r sim:/tbrbwait/*; run -all'
```

## Интеграционный тест `FSM -> PHY -> NAND`

```bash
rm -rf /tmp/onfi-sim-fsm-phy && mkdir -p /tmp/onfi-sim-fsm-phy
cd /tmp/onfi-sim-fsm-phy
vsim -do 'set phy {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy}; set nand {/home/dmitry/Projects/nand_model}; do {/home/dmitry/Projects/ONFI/digital-circuitry-2026/fpga-onfi-controller/phy/src/sim/integration/compile.do}; add wave -r sim:/tb_fsm_phy_nand/*; run -all'
```
