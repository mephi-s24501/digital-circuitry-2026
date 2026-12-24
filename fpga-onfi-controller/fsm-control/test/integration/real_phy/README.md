# Интеграционный стенд FSM с реальным PHY

`fsm_phy_tester.vhd` формирует Avalon-ST запросы и сравнивает каждый принятый
ответ. `tb_fsm_real_phy.vhd` соединяет предоставленный Slave, FIFO, FSM, Master
и реальный PHY. Он оставляет NAND-пины внешними, чтобы интеграционная команда
могла подключить свою модель. `tb_fsm_phy_nand.vhd` — адаптер для внешней
модели `nand_sim.nand_model`, по аналогии с тестом команды PHY. В Git модель
не включена. Старый быстрый стенд с моделью PHY не изменяется.

Сценарий проверяет стартовый Reset, Page Program на странице 0 с масками и
чтение обратно девяти байтов, а также Set Features / Get Features. Проверяются
содержимое слов, порядок, SOP/EOP, заголовки и отсутствие лишнего ответа. Он
ожидает статус программирования `E0`, а Get Features — `15 00 00 00`, как в
тесте команды PHY. Для каждого запуска модель должна стартовать с чистой
памятью. Тестер не подменяет NAND и не реализует её поведение.

## Запуск в Questa

Нужны Questa с лицензией и библиотекой `altera_mf`, GHDL не используется при
этом запуске. Внешний каталог `NAND_DIR` содержит `nand_model.v`,
`nand_die_model.v`, `nand_defines.vh` и `nand_parameters.vh` из тестов PHY.

```bash
NAND_DIR=/path/to/nand-model \
VSIM_BIN=/path/to/questa/bin/vsim \
bash fpga-onfi-controller/fsm-control/test/integration/real_phy/run_questa.sh
```

Скрипт собирает RTL FSM из рабочего дерева, а PHY, Slave, Master и FIFO —
из локальных Git-ссылок `origin/phy/team`, `origin/avalonst-slave/team`,
`origin/avalonst-master/team`, `origin/buffering/team`.
Ветви можно переопределить через `PHY_REF`, `SLAVE_REF`, `MASTER_REF`, `FIFO_REF`.
Скрипт выводит хеши выбранных коммитов. Флаг `SHORT_RESET` и
подтяжка R/B# взяты из стенда PHY. В случае ошибки скрипт возвращает ненулевой
код; успешное завершение теста сопровождается `PASS: real PHY and NAND model`.

## Параметры и ограничения

- Стенд подаёт такт PHY 100 МГц и второй такт той же частоты со сдвигом на 2,5 нс.
- Стенд запускает FSM с `ENABLE_READ_PARAM_PAGE_G = false`. После успешного Reset
  используется профиль модели из `integration/team`: 16384 байта на страницу,
  512 страниц на блок, 2192 блока на LUN, 2 байта COLUMN и 3 байта ROW.
- Заголовочные FIFO вмещают по 8 слов, FIFO данных — по 1024 слова.
  Ширина `HDR_IN` составляет 128 бит, ширина остальных очередей PHY — 64 бита.
- Интерфейс стенда соответствует PHY `c608ffe` и Slave `28d12a8`.
  Для полной симуляции требуется внешняя модель NAND.
