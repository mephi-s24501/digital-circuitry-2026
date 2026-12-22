# Сквозной тест FSM и Avalon-ST Master

Стенд запускает предоставленный `AvalonStreamInput.vhd` → FIFO → ONFI FSM →
Avalon-ST Master. PHY моделируется. Предоставленный Slave сохранён без изменений.
Число свободных мест для пары заголовков вычисляется по счётчику стороны записи FIFO.

**Известная несовместимость:** Slave отклоняет произвольные побитовые маски
записи с ошибкой `05`, хотя контракт FSM их разрешает. Поэтому сценарий `masks`
сейчас завершается ошибкой; это проверка несовместимости, а не успешный тест.

Нужны GHDL и локальные ссылки `origin/avalonst-master/team` и `origin/buffering/team`.
Скрипт использует эти версии Master и FIFO и выводит их хеши. Перед запуском проверьте
актуальность ссылок. Другие версии можно указать через `MASTER_REF` и `FIFO_REF`.

```bash
bash fpga-onfi-controller/fsm-control/test/integration/run.sh
bash fpga-onfi-controller/fsm-control/test/integration/run.sh common
```

Сценарии: Read и Reset (`common`), команды и SS (`opcodes`), запись с масками,
включая один и девять байтов (`masks`),
и вычитывание отклонённых записей (`fsm-drain`). Хост гарантирует число входных слов по
`LENGTH`. Контракт описан в [спецификации FSM](../../docs/SPECIFICATION.md#запрос-от-avalon-st-slave).
