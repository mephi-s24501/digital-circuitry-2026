# Сквозной тест FSM и Avalon-ST Master

Стенд запускает модель Slave → FIFO → ONFI FSM → Avalon-ST Master. PHY также моделируется.
Модель Slave предназначена только для тестирования: она принимает корректно обрамлённые
пакеты, передаёт заголовки и слова данных без перестановки и публикует данные до заголовка.
Она не проверяет новый `LAST_MASK`: это позволяет проверить обработку ошибок в FSM.
Поведение реального Slave при нарушениях протокола здесь не проверяется.

Нужны GHDL и локальная ссылка `origin/avalonst-master/team`. Скрипт использует её коммит
и выводит хеш. Перед запуском проверьте актуальность ссылки. Другую версию Master можно
указать через `MASTER_REF`.

```bash
bash fpga-onfi-controller/fsm-control/test/integration/run.sh
bash fpga-onfi-controller/fsm-control/test/integration/run.sh common
```

Сценарии: Read и Reset (`common`), команды и SS (`opcodes`), запись с маской (`masks`)
и вычитывание отклонённых записей (`fsm-drain`). Хост гарантирует число входных слов по
`LENGTH`. Контракт описан в [спецификации FSM](../../docs/SPECIFICATION.md#запрос-от-avalon-st-slave).
