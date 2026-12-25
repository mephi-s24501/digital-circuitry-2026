# Сквозной тест FSM и Avalon-ST Master

Стенд запускает Avalon-ST Slave → FIFO → ONFI FSM → Avalon-ST Master.
Модель PHY проверяет 128-битные дескрипторы с адресами и отдельный поток данных записи.
Slave получает счётчики заполнения на стороне записи FIFO и резервирует два места под заголовок.

Slave проверяет маски записи и отклоняет недопустимые значения с ошибкой `05`.
FSM получает запросы с уже проверенными масками; её отдельные тесты также проверяют
побитовое применение масок на интерфейсе FIFO.

Нужны GHDL и локальные ссылки `origin/develop`, `origin/avalonst-master/team`
и `origin/buffering/team`. Скрипт использует RTL из этих веток и выводит их хеши.
Другие версии можно указать через `SLAVE_REF`, `MASTER_REF` и `FIFO_REF`.

```bash
bash fpga-onfi-controller/fsm-control/test/integration/run.sh
bash fpga-onfi-controller/fsm-control/test/integration/run.sh common
```

Сценарии: Read и Reset (`common`), команды и SS (`opcodes`), запись с масками,
включая один и девять байтов (`masks`),
вычитывание отклонённых записей при лимите 768 байт (`fsm-drain`) и передача 128 слов при
`LENGTH = 0` (`max-length`). Последний сценарий проверяет Page Program, отказ для Change Write Column
и Set Features и приём следующей записи. Хост гарантирует число входных слов по
`LENGTH`. Контракт описан в [спецификации FSM](../../docs/SPECIFICATION.md#запрос-от-avalon-st-slave).
