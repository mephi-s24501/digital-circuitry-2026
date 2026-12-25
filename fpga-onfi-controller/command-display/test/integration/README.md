# Интеграционный тест `Command_Display` с FSM и PHY

Стенд соединяет `Command_Display` с интеграционным стендом FSM → PHY → NAND
из проекта PHY. Сценарий команд задаёт `fsm_phy_tester`; он же проверяет
работу FSM и PHY, а `Command_Display` разбирает тот же поток `HDR_IN`, который
читает PHY.

Файлы PHY не копируются в проект: по умолчанию берётся ветка `origin/develop`
и распаковывается в `build/` во время сборки. PHY, FSM-зависимости тестера и
NAND-модель компилируются do-файлом `src/sim/integration/compile.do` из
проекта PHY. Путь к каталогу с `nand_model.v`, `nand_die_model.v`,
`nand_defines.vh` и `nand_parameters.vh` задаётся через переменную окружения
`NAND_MODEL` или make-файл `env.mk`.

```bash
git fetch origin
make run
```

Результат симуляции пишется в `run.log`, лог компиляции — в
`build/phy-compile.log`.

Для рендера кадров используется `render_fb.py`.

```bash
make render
```
