# Сквозной тест FSM и Avalon-ST Master

Стенд запускает модель Slave → FIFO → ONFI FSM → Avalon-ST Master. PHY также моделируется.
Модель Slave предназначена только для тестирования: она принимает корректно обрамлённые
пакеты, передаёт заголовки и слова данных без перестановки и публикует данные до заголовка.
Она передаёт обе маски без проверки и преобразования, как поля запроса.
Поведение реального Slave при нарушениях протокола здесь не проверяется.

Нужны GHDL и локальные ссылки `origin/avalonst-master/team` и `origin/buffering/team`.
Скрипт использует эти версии Master и FIFO и выводит их хеши. Перед запуском проверьте
актуальность ссылок. Другие версии можно указать через `MASTER_REF` и `FIFO_REF`.

```bash
bash fpga-onfi-controller/fsm-control/test/integration/run.sh
bash fpga-onfi-controller/fsm-control/test/integration/run.sh common
```

Сценарии: Read и Reset (`common`), команды и SS (`opcodes`), запись с маской (`masks`)
и вычитывание отклонённых записей (`fsm-drain`). Хост гарантирует число входных слов по
`LENGTH`. Контракт описан в [спецификации FSM](../../docs/SPECIFICATION.md#запрос-от-avalon-st-slave).
