# Интеграционный стенд FSM с реальным PHY

Стенд запускает Avalon-ST Slave, FIFO, FSM, Avalon-ST Master и реальный RTL PHY.
`fsm_phy_tester.vhd` подаёт запросы Avalon-ST и проверяет ответы, включая SOP/EOP,
удержание данных при backpressure и отсутствие лишнего ответа.
`tb_fsm_phy_pins.vhd` проверяет циклы на пинах PHY и подаёт заданные сигналы
R/B# и DQ. Для всех чтений используются независимые тестовые векторы.
Модель памяти NAND для запуска не нужна.

Сценарий проверяет стартовый Reset, команду Page Program и маски на крайних
байтах записи, Read Status, чтение девяти заданных байтов и переход в
синхронный режим через Set Features с последующим Get Features.

## Запуск

Нужны Bash, Git и Questa или ModelSim с библиотекой `altera_mf`.

```bash
VSIM_BIN=/path/to/vsim bash fpga-onfi-controller/fsm-control/test/integration/real_phy/run_questa.sh
```

Если `vsim` доступен в PATH, `VSIM_BIN` можно опустить. Скрипт берёт FSM из
рабочего дерева и выводит хеши RTL из локальных ссылок `origin/phy/team`,
`origin/avalonst-slave/team`, `origin/avalonst-master/team` и `origin/buffering/team`.
Ссылки можно переопределить через `PHY_REF`, `SLAVE_REF`, `MASTER_REF` и `FIFO_REF`.
Успешный прогон выводит `PASS: real PHY pin integration`.

Стенд подаёт на PHY такт 100 МГц и второй такт со сдвигом на 2,5 нс. FSM
использует фиксированную тестовую геометрию с двумя циклами COLUMN и тремя
циклами ROW. Parameter Page проверяется отдельным стендом.
