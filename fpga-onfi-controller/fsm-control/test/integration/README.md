# Сквозной тест Avalon-ST Slave

Стенд запускает Slave → FIFO → ONFI FSM → Avalon-ST Master. PHY моделируется.

Нужны GHDL, файл Slave и коммит Master `2e07495` из ветки `origin/avalonst-master/team`. Другую версию Master можно указать через `MASTER_REF`. Из корня репозитория запустите все сценарии или передайте имя нужного сценария после пути к Slave.

```bash
test_dir=fpga-onfi-controller/fsm-control/test/integration
slave=/path/to/AvalonStreamInput.vhd
bash "$test_dir/run.sh" "$slave"
bash "$test_dir/run.sh" "$slave" common
```

По умолчанию запускаются Read и Reset (`common`), команды и SS (`opcodes`), маски (`masks`) и вычитывание отклонённой записи FSM (`fsm-drain`). Хост гарантирует число входных слов по `LENGTH`.

Контракт команд и FIFO описан в [спецификации FSM](../../docs/SPECIFICATION.md#запрос-от-avalon-st-slave).
