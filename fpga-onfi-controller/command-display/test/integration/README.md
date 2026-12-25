# Интеграционный тест `Command_Display` с PHY

Стенд соединяет реальные `Command_Display` и `onfi_phy`.
Сценарий команд задаёт `phy_tester` из проекта PHY; он же проверяет работу PHY.

Файлы PHY не копируются в проект: по умолчанию берётся ветка `origin/phy/team`
и распаковывается в `build/` во время сборки. PHY и
NAND-модель компилируются do-файлом `src/sim/phy_top_tb_compile.do` из проекта
PHY. Сценарий PHY требует внешнюю NAND-модель, путь к каталогу с
`nand_model.v`, `nand_die_model.v`, `nand_defines.vh` и `nand_parameters.vh`
задаётся через переменную окружения `NAND_MODEL` или make-файл `env.mk`.

```bash
git fetch origin
make run
```

Результат симуляции пишется в `run.log`, лог компиляции PHY — в
`build/phy-compile.log`.

Для рендера кадров используется `render_fb.py`.

```bash
make render
```
