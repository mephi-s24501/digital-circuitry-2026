# Тесты PHY

Все тесты запускаются в Questa FPGA Edition с библиотекой `altera_mf`.
Сборка выполняется в отдельном пустом каталоге вне репозитория; NAND-модель и
результаты симуляции в Git не коммитятся.

## Подготовка

Нужны два пути:

- `phy` — каталог `fpga-onfi-controller/phy` (в нём должны быть `src/` и `ip/`);
- `nand` — каталог с распакованной внешней NAND-моделью. В нём должны лежать:
  - `nand_model.v`
  - `nand_die_model.v`
  - `nand_defines.vh`
  - `nand_parameters.vh`

В Questa откройте `Transcript` и выполните:

```tcl
cd {/path/to/build-sim-dir}
set phy {/path/to/fpga-onfi-controller/phy}
set nand {/path/to/nand-model}
```

Пути можно писать с прямыми слешами `/` на любой ОС.

## Сквозной тест `onfi_phy` (все команды через FIFO)

Тестирует `onfi_phy` целиком: `onfi_clkgen` + `onfi_fifo_if` + `onfi_phy` +
внешняя NAND-модель. Покрывает все команды PHY, async/sync, Repeat Bytes,
переходы режимов, `tCCS`, таймаут `R/B#` и границы 64-битных слов.

В `Transcript`:

```tcl
do "$phy/src/sim/phy_top_tb_compile.do"
add wave sim:/tb_onfi_phy/*
run -all
```

Ожидаемый результат в логе:

```text
ONFI PHY END-TO-END TEST PASSED
Errors: 0
```

Предупреждения `vopt-2182` могут приходить из внешней NAND-модели — это не
ошибки теста. Прогон занимает около 1–2 минут из-за моделирования Program/Erase.

## Тест цикловых автоматов `cycle_async` / `cycle_sync`

Проверяет циклы phy-уровня без `phy_fsm` и FIFO: `CMD/ADDR/DIN/DOUT/IDLE`,
async и sync, Read Status/ID/Parameter Page, Page Program/Read, Set Features,
zero-length циклы.

В `Transcript`:

```tcl
do "$phy/src/sim/phy_io_tb_compile.do"
add wave sim:/tb_onfi_cycles/*
run -all
```

Ожидаемый результат:

```text
TEST PASSED
Errors: 0
```

## Запуск из командной строки (без GUI)

Для сквозного теста `onfi_phy`:

```bash
mkdir -p /tmp/onfi-sim
cd /tmp/onfi-sim
vsim -c -do "set phy {/path/to/fpga-onfi-controller/phy}; set nand {/path/to/nand-model}; do \"\$phy/src/sim/phy_top_tb_compile.do\"; run -all; quit"
```

Для теста циклов замените имя `.do`-файла на `phy_io_tb_compile.do`, а запуск
симуляции — на:

```tcl
run 20 ms
quit
```
