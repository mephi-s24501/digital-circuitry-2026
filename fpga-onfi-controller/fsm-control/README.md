# ONFI FSM Control

Контроллер принимает запросы от Avalon-ST Slave, формирует команды и данные для ONFI PHY и передаёт результаты Avalon-ST Master.

## Навигация

- [`rtl/onfi_fsm_control.vhd`](rtl/onfi_fsm_control.vhd) — верхний уровень FSM: соединяет приём запросов, обмен с PHY и публикацию ответов; содержит буферы данных.
- [`rtl/onfi_intake.vhd`](rtl/onfi_intake.vhd) — читает заголовки и данные запросов, проверяет их и подготавливает команду и нагрузку для PHY.
- [`rtl/onfi_parameter_page.vhd`](rtl/onfi_parameter_page.vhd) — проверяет CRC и геометрию копий Parameter Page.
- [`rtl/onfi_exchange.vhd`](rtl/onfi_exchange.vhd) — отправляет запросы в PHY, принимает завершение и данные, обрабатывает ошибки и состояние NAND.
- [`rtl/onfi_publish.vhd`](rtl/onfi_publish.vhd) — формирует заголовки, данные и ошибки для Avalon-ST Master.
- [`rtl/onfi_fsm_pkg.vhd`](rtl/onfi_fsm_pkg.vhd) — типы запросов, коды ошибок и функции упаковки данных.
- [`test/tb_onfi_parameter_page.vhd`](test/tb_onfi_parameter_page.vhd) — проверка CRC и выбора копии Parameter Page.
- [`test/tb_onfi_fsm_control.vhd`](test/tb_onfi_fsm_control.vhd) — тестовый стенд FSM.
- [`test/tb_onfi_fsm_large_geometry.vhd`](test/tb_onfi_fsm_large_geometry.vhd) — проверка 48-битной адресации и границ LUN.
- [`test/integration/`](test/integration/) — сквозные тесты Slave → FIFO → FSM → Master; инструкции по запуску — в [README тестов](test/integration/README.md).
- [`docs/SPECIFICATION.md`](docs/SPECIFICATION.md) — контракт команд, форматы FIFO, правила проверки запросов и обработки ответов PHY.
- [`docs/SPECIFICATION.pdf`](docs/SPECIFICATION.pdf) — оформленная спецификация. Исходник — [`docs/main.typ`](docs/main.typ).
- [`onfi_fsm_control.qpf`](onfi_fsm_control.qpf), [`onfi_fsm_control.qsf`](onfi_fsm_control.qsf) — файлы проекта Quartus.

Типы PHY ONFI берутся из общего `Onfi_Pkg.vhd` проекта. FIFO `HDR_IN` передаёт 128-битный дескриптор с адресом.
В `PAYLOAD_IN` передаются только данные записи. Очереди запросов от Slave и ответов для Master используют 64-битные слова.
