#import "dozen_template.typ": *

#show: report.with(
  subjName: "СХЕМОТЕХНИКА ЦИФРОВЫХ УСТРОЙСТВ",
  semNum: "5",
  theme: "Разработка модуля интерфейса Avalon Stream Master для отправки ответов на запросы по обращению в NAND Flash",
  students: "Чесноков А. Н., Семянникова Д. Д.",
  studentInitials1: "Чесноков А. Н.",
  studentInitials2: "Семянникова Д. Д.",
  group: "С24-501",
  tutor: "Решетько Валерий Михайлович, старший преподаватель кафедры №12 НИЯУ МИФИ",
  tutorInitials: "Решетько В. М.",
  year: "2026",
)

#set text(font: "Liberation Serif", size: 12pt)
#set par(first-line-indent: (amount: 1.5cm, all: true))
#set math.equation(numbering: "(1)")

// Подсветка VHDL и нумерация строк в листинге приложения.
#let vhdl-keywords = (
  "abs", "access", "after", "alias", "all", "and", "architecture", "array", "assert",
  "attribute", "begin", "block", "body", "buffer", "bus", "case", "component",
  "configuration", "constant", "disconnect", "downto", "else", "elsif", "end",
  "entity", "exit", "file", "for", "function", "generate", "generic", "group",
  "guarded", "if", "impure", "in", "inertial", "inout", "is", "label", "library",
  "linkage", "literal", "loop", "map", "mod", "nand", "new", "next", "nor", "not",
  "null", "of", "on", "open", "or", "others", "out", "package", "port", "postponed",
  "procedure", "process", "pure", "range", "record", "register", "reject", "rem",
  "report", "return", "rol", "ror", "select", "severity", "signal", "shared", "sla",
  "sll", "sra", "srl", "subtype", "then", "to", "transport", "type", "unaffected",
  "units", "until", "use", "variable", "wait", "when", "while", "with", "xnor", "xor",
)
#let vhdl-types = (
  "std_logic", "std_logic_vector", "std_logic_1164", "std_logic_arith",
  "std_logic_unsigned", "unsigned", "signed", "integer", "natural", "positive",
  "boolean", "bit", "bit_vector", "character", "string", "time", "severity_level",
  "real", "rising_edge", "falling_edge", "to_integer", "conv_integer",
  "conv_std_logic_vector",
)

#let vhdl-token-re = regex(
  "(--.*)" +
  "|(\"(?:[^\"]|\"\")*\")" +
  "|('(?:[^']|'')*')" +
  "|(?i)\\b(" + vhdl-keywords.join("|") + "|" + vhdl-types.join("|") + ")\\b" +
  "|(\\b\\d+#[0-9A-Fa-f_]+#\\b|\\b\\d[0-9_]*\\b)" +
  "|([<>=:/&+*\\-]+)"
)

#let vhdl-token-fill(m) = {
  let c = m.captures
  if c.at(0) != none {
    luma(120)
  } else if c.at(1) != none or c.at(2) != none {
    rgb("#A31515")
  } else if c.at(3) != none {
    if lower(m.text) in vhdl-types { rgb("#267F99") } else { rgb("#0000B0") }
  } else if c.at(4) != none {
    rgb("#098658")
  } else if c.at(5) != none {
    rgb("#795E26")
  } else {
    black
  }
}

#let vhdl-highlight(line) = {
  let pos = 0
  for m in line.matches(vhdl-token-re) {
    if m.start > pos { text(line.slice(pos, m.start)) }
    text(fill: vhdl-token-fill(m), m.text)
    pos = m.end
  }
  if pos < line.len() { text(line.slice(pos)) }
  if line.len() == 0 { text(" ") }
}

#align(center)[#text(size: 16pt, weight: "bold")[ОГЛАВЛЕНИЕ]]
#outline(title: [], depth: 3)
#pagebreak()

= Задание

Цель группового курсового проекта — разработать модель контроллера NAND Flash
с интерфейсом ONFI на ПЛИС. Контроллер принимает запросы и данные по интерфейсу
Avalon Streaming, управляет операциями с памятью и передаёт ответы обратно.
Упрощённая структура контроллера показана на рисунке ниже.

#dozen_image(
  "static/controller_overview.svg",
  width: 100%,
  caption: [Упрощённая структурная схема контроллера ONFI],
)

Avalon Stream Slave принимает запросы, которые буферизуются в асинхронной FIFO
запросов. Блок ONFI FSM and control управляет выполнением операций и обменивается
сигналами с памятью через ONFI PHY. Ответы проходят через асинхронную FIFO ответов
к Avalon Stream Master и передаются внешней системе.

Общее задание предусматривает отдельную разработку и проверку каждого модуля,
синтез, сборку контроллера и проверку его работы на плате Cyc1000 или аналогичной
плате на базе Cyclone 10 LP. Требуется проверить взаимодействие с NAND Flash или
обмен по протоколу с помощью логического анализатора. Ширина шины Avalon Streaming
составляет 64 бита, запросы и отклики чтения и записи буферизуются раздельно,
параметры ONFI задаются через generics. Минимальный набор операций включает чтение,
запись и идентификацию NAND.

Команде требовалось разработать на VHDL модуль `avalon_stream_master` — выходной
интерфейс Avalon-ST контроллера, передающий ответы на запросы к NAND Flash.

Требования к модулю:

- ширина выходной шины данных Avalon-ST — 64 бита; модуль формирует признаки
  достоверности данных, начала и конца пакета и принимает сигнал готовности получателя;
- четыре входные FIFO: `hdr_fifo` для заголовков успешных ответов, `err_fifo` для
  ошибок Slave, `fsm_err_fifo` для ошибок FSM/PHY, `data_fifo` для данных успешных
  ответов; FIFO работают в обычном режиме чтения: слово появляется на выходе
  после принятого запроса `rd_en`;
- пакет ответа состоит из двух слов заголовка `WORD 0` и `WORD 1`, после которых
  для успешного ответа с ненулевой длиной передаётся `ceil(LENGTH/8)` слов данных;
- признак начала пакета выставляется на `WORD 0`; признак конца пакета выставляется на `WORD 1` для ответа без
  данных или ответа из очереди ошибок и на последнем слове данных для остальных
  ответов;
- из `WORD 0` используется поле `LENGTH[33:24]`; из `WORD 1` — маски
  `FIRST_MASK[23:16]` и `LAST_MASK[31:24]`;
- приоритет очередей: `hdr_fifo` → `err_fifo` → `fsm_err_fifo`; пакеты ошибок
  передаются только заголовком, `data_fifo` для них не читается;
- слово Avalon-ST принимается на положительном фронте такта при активных признаке
  достоверности данных и сигнале готовности получателя; пока получатель не готов,
  выходные данные и признаки достоверности, начала и конца пакета удерживаются,
  чтение `data_fifo` при этом не выполняется;
- сброс асинхронный, активный уровень — низкий; по сбросу автомат и выходные
  регистры возвращаются в исходное состояние, признак достоверности данных снимается.

Требовалось подтвердить работу модуля шестью сценариями в unit-тесте с
поведенческими моделями FIFO и теми же шестью сценариями в интеграционном окружении
с реальными экземплярами `async_fifo` из модуля `buffering`.

Ограничения и допущения модуля:

1. Модуль отвечает только за чтение очередей и формирование Avalon-ST. Запись в
   FIFO, контроль сигнала заполнения и полноту входных заголовков обеспечивает сторона записи.
2. Для успешного пакета с нагрузкой выдача начинается только после наличия в
   `data_fifo` всех `ceil(LENGTH/8)` слов; при неполной нагрузке признак
   достоверности выходных данных остаётся неактивным.
3. Поле `LENGTH` имеет ширину 10 бит (0…1023 байта), поэтому число слов нагрузки
   не превышает 128 и помещается в 8-битный счётчик.
4. Приоритет очередей фиксированный, не round-robin: при непрерывном поступлении
   заголовков в `hdr_fifo` очереди `err_fifo` и `fsm_err_fifo` могут ожидать.
5. Отдельный сигнал числа пустых байтов не формируется; получатель определяет число
   неиспользуемых байтов последнего слова по полю `LENGTH`.
6. Когда получатель не готов, мастер удерживает выход и не читает `data_fifo`;
   сторона записи должна учитывать сигнал заполнения FIFO, чтобы не допустить
   переполнения при длительной остановке.

= Порты и внутренние сигналы

Модуль параметризуется двумя generic-параметрами (таблица 1). Ширина счётчиков
`*_fifo_count_i` равна ширине адреса соответствующего generic плюс 1 и
соответствует `rd_usedw_o` FIFO глубиной `2 ** <ширина адреса>` слов. Порты
модуля приведены в таблице 2.

#dozen_table(
  {
    set text(size: 10pt)
    table(
      columns: (auto, auto, 2fr),
      stroke: 0.5pt,
      inset: 4pt,
      align: (left, left, left),
      [*Generic*], [*Тип и значение*], [*Назначение*],
      [`HEADER_FIFO_ADDRESS_WIDTH_G`], [`positive := 4`],
      [Ширина адреса трёх заголовочных FIFO (`hdr_fifo`, `err_fifo`, `fsm_err_fifo`); глубина каждого — `2 ** HEADER_FIFO_ADDRESS_WIDTH_G` слов],
      [`DATA_FIFO_ADDRESS_WIDTH_G`], [`positive := 4`],
      [Ширина адреса FIFO данных `data_fifo`; глубина — `2 ** DATA_FIFO_ADDRESS_WIDTH_G` слов],
    )
  },
  caption: [Generic-параметры модуля `avalon_stream_master`],
)

#dozen_table(
  {
    set text(size: 10pt)
    table(
    columns: (auto, 2fr),
    stroke: 0.5pt,
    inset: 4pt,
    align: (left, left),
    [*Сигнал*], [*Назначение*],
    table.cell(colspan: 2)[*Такт и сброс*],
    [`clk_i`], [Вход тактового сигнала],
    [`rst_ni`], [Вход асинхронного сброса, активный уровень — ноль],
    table.cell(colspan: 2)[*Очередь заголовков успешных ответов*],
    [`hdr_fifo_data_i[63:0]`], [Вход слова из очереди заголовков успешных ответов],
    [`hdr_fifo_empty_i`], [Вход признака пустой очереди],
    [`hdr_fifo_count_i[HEADER_FIFO_ADDRESS_WIDTH_G:0]`], [Вход числа доступных слов в очереди],
    [`hdr_fifo_rd_en_o`], [Выход разрешения чтения из очереди],
    table.cell(colspan: 2)[*Очередь заголовков ошибок от Slave*],
    [`err_fifo_data_i[63:0]`], [Вход слова из очереди заголовков ошибок от Slave],
    [`err_fifo_empty_i`], [Вход признака пустой очереди],
    [`err_fifo_count_i[HEADER_FIFO_ADDRESS_WIDTH_G:0]`], [Вход числа доступных слов в очереди],
    [`err_fifo_rd_en_o`], [Выход разрешения чтения из очереди],
    table.cell(colspan: 2)[*Очередь заголовков ошибок от FSM/PHY*],
    [`fsm_err_fifo_data_i[63:0]`], [Вход слова из очереди заголовков ошибок от FSM/PHY],
    [`fsm_err_fifo_empty_i`], [Вход признака пустой очереди],
    [`fsm_err_fifo_count_i[HEADER_FIFO_ADDRESS_WIDTH_G:0]`], [Вход числа доступных слов в очереди],
    [`fsm_err_fifo_rd_en_o`], [Выход разрешения чтения из очереди],
    table.cell(colspan: 2)[*Очередь полезных данных успешных ответов*],
    [`data_fifo_data_i[63:0]`], [Вход слова из очереди полезных данных успешных ответов],
    [`data_fifo_empty_i`], [Вход признака пустой очереди],
    [`data_fifo_count_i[DATA_FIFO_ADDRESS_WIDTH_G:0]`], [Вход числа доступных слов в очереди],
    [`data_fifo_rd_en_o`], [Выход разрешения чтения из очереди],
    table.cell(colspan: 2)[*Интерфейс Avalon-ST*],
    [`avlstm_dout_o[63:0]`], [Выход передаваемого слова],
    [`avlstm_valid_o`], [Выход признака достоверности слова],
    [`avlstm_ready_i`], [Вход готовности получателя],
    [`avlstm_sop_o`], [Выход признака начала пакета],
    [`avlstm_eop_o`], [Выход признака конца пакета],
    )
  },
  caption: [Порты модуля `avalon_stream_master`],
)


#dozen_image(
  "static/schematic_symbol.png",
  width: 115%,
  caption: [Условное графическое обозначение модуля `avalon_stream_master`],
)

На структурной схеме показан путь сигналов от входных FIFO через внутренние
блоки модуля к выходу Avalon-ST, а также обратное управление чтением и готовность
получателя.

#dozen_image(
  "static/master_structure.svg",
  width: 100%,
  caption: [Структурная схема модуля `avalon_stream_master`],
)


== Формат пакета

Пакет запроса состоит из двух 64-битных слов заголовка и, если операция
требует передачи данных, следующих за ними 64-битных слов полезной
нагрузки. Например, в запросе на запись нагрузка содержит данные для
записи в NAND Flash.

Модуль Avalon Stream Master передаёт ответ на запрос. Сначала передаются
два 64-битных слова заголовка (`WORD 0` и `WORD 1`), затем — слова полезной
нагрузки, если они есть. Ответ без данных и ответ из очереди ошибок
состоят только из двух слов заголовка.



#let header-strip(widths, ranges, fields, caption) = figure(
  block(width: 100%)[
    #set text(size: 8pt)
    #grid(
      columns: widths,
      align: center,
      inset: (bottom: 3pt),
      ..ranges,
    )
    #table(
      columns: widths,
      align: center + horizon,
      inset: (x: 1pt, y: 7pt),
      stroke: 0.6pt + rgb("#475569"),
      fill: (x, y) => if x == 0 { rgb("#f1f3f5") } else { rgb("#dce9f5") },
      ..fields,
    )
  ],
  kind: image,
  supplement: [Рисунок],
  numbering: "1",
  caption: caption,
)

#header-strip(
  (22fr, 8fr, 10fr, 16fr, 8fr),
  ([63:42], [41:34], [33:24], [23:8], [7:0]),
  ([`RSV`], [`ERROR_CODE`], [`LENGTH`], [`ID`], [`OPCODE`]),
  [Разбиение слова `WORD 0` ответа на поля],
)

#header-strip(
  (32fr, 8fr, 8fr, 8fr, 8fr),
  ([63:32], [31:24], [23:16], [15:8], [7:0]),
  ([`RSV`], [`LAST_MASK`], [`FIRST_MASK`], [`NAND_SR`], [`RESULT`]),
  [Разбиение слова `WORD 1` ответа на поля],
)

В `WORD 0` поле `OPCODE` задаёт код операции, `ID` содержит идентификатор
запроса, `LENGTH` — длину полезных данных в байтах, а `ERROR_CODE` — код ошибки.
В `WORD 1` поле `RESULT` содержит результат выполнения, `NAND_SR` — байт
статуса NAND, а `FIRST_MASK` и `LAST_MASK` — маски крайних байтов нагрузки.
`RSV` обозначает зарезервированные разряды. Мастер передаёт оба слова
заголовка без изменений и использует длину и маски при обработке нагрузки.

При ошибке Slave (`err_fifo`) `WORD 0` содержит код ошибки, а `WORD 1` —
исходный `WORD 1` запроса; данные запроса Slave игнорирует, хост распознаёт
ошибку по полю `ERROR_CODE`.

Байт с номером `k` занимает разряды `[8k+7:8k]`. Признак начала пакета
передаётся с `WORD 0`. Признак конца передаётся с последним словом нагрузки
или с `WORD 1`, если нагрузки нет либо ответ взят из очереди ошибок.
Получатель определяет число неиспользуемых байтов последнего слова по полю
`LENGTH`.

Число слов полезной нагрузки:

$ N = ceil("LENGTH" / 8), quad N = 0 " при " "LENGTH" = 0. $

Первый байт нагрузки `[7:0]` первого слова данных побитно маскируется
`FIRST_MASK`, последний действительный байт с номером `(LENGTH - 1) mod 8` —
`LAST_MASK`. Для пакета длиной 1 байт обе маски применяются к `[7:0]`
единственного слова. Для пакетов без данных и ошибок нагрузка не передаётся,
`data_fifo` не читается.

#dozen_table(
  table(
    columns: (1.2fr, 0.44fr, 2.6fr),
    stroke: 0.5pt,
    inset: 4pt,
    align: (left, center, left),
    [*Сигнал*], [*Разрядность*], [*Назначение*],
    [`state_master_state_r`], [—], [Состояние конечного автомата],
    [`header_src_r`], [2], [Источник текущего заголовка: успешный, Slave-ошибка, FSM-ошибка],
    [`header_data_cmb_s`], [64], [Выбранное слово заголовка из мультиплексора очередей],
    [`word_0_r`, `word_1_r`], [64], [Захваченные слова `WORD 0` и `WORD 1`],
    [`hdr_word_cnt_r`], [2], [Номер захватываемого слова заголовка],
    [`payload_words_cnt_r`], [8], [Число слов полезной нагрузки `ceil(LENGTH/8)`],
    [`words_left_cnt_r`], [8], [Сколько слов нагрузки осталось захватить],
    [`last_byte_lane_r`], [3], [Номер последнего байта в слове: `(LENGTH - 1) mod 8`],
    [`data_r`], [64], [Выходной регистр данных],
    [`valid_r`, `sop_r`, `eop_r`], [1], [Выходные признаки Avalon-ST],
    [`hdr_read_pending_r`, `data_read_pending_r`], [1], [Запрошенное слово находится на выходе FIFO и ждёт захвата],
    [`header_available_cmb_s`], [1], [Выбранная очередь заголовков не пуста (`empty_i = '0'`)],
    [`header_req_cmb_s`, `header_capture_cmb_s`], [1], [Запрос чтения заголовка и захват пришедшего слова],
    [`data_req_cmb_s`, `data_capture_cmb_s`], [1], [Запрос чтения данных и захват пришедшего слова],
    [`output_free_cmb_s`], [1], [Готовность выходного регистра: `not valid_r or ready`],
  ),
  caption: [Основные внутренние сигналы],
)

= Внутренняя структура и работа

#text(size: 9pt)[
```text
hdr_fifo ─┐
err_fifo ─┼─> арбитр -> заголовок ─┐
fsm_err ──┘                        ├─> выходной регистр -> Avalon-ST
data_fifo ─> чтение и маски ───────┘
```
]

== Арбитраж очередей и чтение заголовка

Модуль начинает обработку ответа с выбора одной из трёх очередей заголовков.
Очередь готова к чтению, когда в ней доступны оба слова заголовка. Если готовы
несколько очередей, мастер отдаёт приоритет заголовкам успешных ответов,
затем ошибкам от Avalon Stream Slave и затем ошибкам от автомата ONFI.
Выбранная очередь остаётся источником обоих слов заголовка.

Сигнал `header_available_cmb_s` проверяет `empty_i = '0'` только выбранной
очереди. FIFO работает в обычном режиме чтения: принятый на фронте запрос
`header_req_cmb_s` выставляет слово на выход FIFO после этого фронта, а мастер
захватывает его на следующем фронте при `header_capture_cmb_s = 1`. Ожидание
захвата хранит `hdr_read_pending_r`. Запрос `WORD 1` может быть выдан в такт
захвата `WORD 0`, если очередь не пуста, поэтому `hdr_read_pending_r` остаётся
равным 1. Счётчик `hdr_word_cnt_r` переключается `0 → 1 → 0` при захвате: при
захвате `WORD 0` мастер запоминает `LENGTH` и вычисляет
`payload_words_cnt_r`, начальные `words_left_cnt_r` и `last_byte_lane_r`; при
захвате `WORD 1` запоминаются `FIRST_MASK` и `LAST_MASK`.

Дальнейшие действия зависят от типа ответа. Для ответа об ошибке или
ответа без данных мастер сразу готовит к передаче два слова заголовка.
Для успешного ответа с данными мастер сначала ждёт, пока в очереди полезной
нагрузки появятся все слова текущего пакета. Затем он передаёт заголовок,
а за ним — полезные данные.

== Конечный автомат

#dozen_table(
  table(
    columns: (auto, 2.3fr, 0.85fr),
    stroke: 0.5pt,
    inset: 4pt,
    align: (left, left, left),
    [*Состояние*], [*Действие*], [*Переход*],
    [`IDLE_MASTER_STATE`], [Ожидание двух слов заголовка в одной из очередей], [`READ_HEADERS`],
    [`READ_HEADERS_MASTER_STATE`], [Запрос и захват `WORD 0` и `WORD 1` с учётом задержки чтения FIFO], [`WAIT_DATA` или `SEND_WORD_0`],
    [`WAIT_DATA_MASTER_STATE`], [Ожидание полного объёма данных в `data_fifo`], [`SEND_WORD_0`],
    [`SEND_WORD_0_MASTER_STATE`], [Выдача `WORD 0` с `sop = 1` при готовности выхода], [`SEND_WORD_1`],
    [`SEND_WORD_1_MASTER_STATE`], [Выдача `WORD 1`; запрос первого слова данных; `eop = 1` для пакета без данных или ошибки], [`SEND_DATA` или `FINISH_PACKET`],
    [`SEND_DATA_MASTER_STATE`], [Захват и выдача данных с предвыборкой следующего слова; на последнем слове `eop = 1`], [`FINISH_PACKET`],
    [`FINISH_PACKET_MASTER_STATE`], [Ожидание приёма последнего слова с `eop = 1`], [`IDLE`],
  ),
  caption: [Состояния конечного автомата],
)

#dozen_image(
  "static/fsm.png",
  width: 58%,
  caption: [Граф переходов конечного автомата `avalon_stream_master`],
)

== Выходной регистр и управление потоком

Выходные данные и признаки хранятся в `data_r`, `valid_r`, `sop_r`, `eop_r`;
запись разрешена при

$ "output_free" = not "valid" or "ready". $

При `ready = 0` и `valid = 1` регистры и состояние автомата не меняются. В
`SEND_DATA_MASTER_STATE` запрос чтения `data_fifo` (`data_req_cmb_s`) требует
`empty_i = '0'` и `output_free = 1`, а захват пришедшего через такт слова
(`data_capture_cmb_s`) дополнительно требует `data_read_pending_r = 1` и
`output_free = 1`. Поэтому при остановке данные не читаются, а выход
удерживается. Первое слово данных запрашивается в `SEND_WORD_1_MASTER_STATE`,
чтобы его захват совмещался с приёмом `WORD 1`; следующее слово запрашивается
в такт захвата предыдущего (кроме последнего), что даёт выдачу по слову за такт
при `ready = 1`.

== Маскирование нагрузки

Перед записью в `data_r`:

- для первого слова нагрузки (`words_left_cnt_r = payload_words_cnt_r`) байт
  `data[7:0]` маскируется `FIRST_MASK`;
- для последнего слова (`words_left_cnt_r = 1`) байт с номером
  `last_byte_lane_r` маскируется `LAST_MASK`.

Функция `mask_last_byte` выбирает байт по `last_byte_lane_r`, функция
`length_to_words` вычисляет `ceil(LENGTH/8)` как `(LENGTH + 7) / 8`. После
каждого захвата слова данных счётчик `words_left_cnt_r` уменьшается; на последнем
слове формируется `eop = 1` и выполняется переход в
`FINISH_PACKET_MASTER_STATE`.

= Тактовая организация, FIFO и сброс

Все регистры модуля изменяются по положительному фронту `clk_i`. Сброс `rst_ni`
асинхронный, активный низкий: при `rst_ni = '0'` автомат переводится в
`IDLE_MASTER_STATE`, обнуляются счётчики, захваченные заголовки, выходные
регистры `data_r`, `valid_r`, `sop_r`, `eop_r`. Выход `valid` после сброса равен
нулю.

FIFO работают в обычном режиме чтения: принятый запрос `rd_en` выставляет
очередное слово на выход FIFO после положительного фронта, а мастер захватывает
его на следующем фронте по сигналу `header_capture_cmb_s` или
`data_capture_cmb_s`; ожидание слова хранят `hdr_read_pending_r` и
`data_read_pending_r`. Заголовок читается только из выбранной очереди в
`READ_HEADERS_MASTER_STATE` при `empty_i = '0'`, данные — в
`SEND_DATA_MASTER_STATE` при `empty_i = '0'` и `output_free = 1` (первое слово
запрашивается в `SEND_WORD_1_MASTER_STATE`). Сигналов `full_i` в интерфейсе нет:
контроль заполнения обеспечивает сторона записи.

В интеграционном окружении применяются `async_fifo` с `DATA_WIDTH_G = 64` и
`ADDRESS_WIDTH_G = 4` (глубина 16 слов для всех очередей); мастеру заданы
`HEADER_FIFO_ADDRESS_WIDTH_G = 4` и `DATA_FIFO_ADDRESS_WIDTH_G = 4`, поэтому
ширина всех `*_fifo_count_i` равна 5 бит и `rd_usedw_o` подключается к мастеру
напрямую. Двухступенчатая синхронизация указателей даёт задержку видимости
записи 2–3 такта, поэтому мастер ориентируется на `empty_i` и `count_i`.

= Тестирование

Один и тот же набор из шести сценариев проверяется в двух окружениях:

- unit-стенд `avalon_stream_master_tb` с тестером
  `avalon_stream_master_tester` и поведенческими моделями FIFO;
- интеграционное окружение `avalon_stream_master_fifo_tb` с тестером
  `avalon_stream_master_fifo_tester`, четырьмя реальными `async_fifo` и модулем
  `avalon_stream_master`.

Период такта в обоих окружениях — 10 нс. Тестер проверяет данные, `valid`, `sop`,
`eop` при `valid = ready = 1`, удержание выхода при `ready = 0`, отсутствие
чтения пустых FIFO и чтения `data_fifo` во время остановки и для пакетов ошибок;
в интеграционном окружении дополнительно считаются фактические чтения каждой
очереди.

#set figure.caption(separator: [ -- ])

#let compact-figure-refs(..labels) = context {
  let numbers = labels.pos().map(label => counter(figure.where(kind: image)).at(label).first())
  [#numbers.map(str).join(", ")]
}

#let wave-image(file, page: 1, width: 92%, caption: []) = figure(
  supplement: "Рисунок",
  numbering: "1",
  caption: caption,
  image(file, page: page, width: width),
)

#dozen_table(
  table(
    columns: (0.1fr, 0.9fr, 1.6fr, 0.2fr),
    stroke: 0.5pt,
    inset: 4pt,
    align: (center, left, left, center),
    [*№*], [*Сценарий*], [*Проверяемые условия*], [*Рис.*],
    [1], [Пакет без данных и остановка],
    [При наличии только `WORD 0` сигнал `valid = 0`; после прихода `WORD 1` выдаётся `WORD 0` с `sop = 1`, при `ready = 0` выход удерживается и `data_fifo` не читается; затем `WORD 1` с `eop = 1`],
    [—],
    [2], [Задержка данных и маски],
    [При одном слове данных в `data_fifo` мастер ждёт в `WAIT_DATA`; после поступления всех слов выдаются 9 байт с `FIRST_MASK` и `LAST_MASK`, проверяется удержание при `ready = 0`; для пакета 1 байт обе маски применяются к одному байту],
    [#compact-figure-refs(<fig:unit-test-2>, <fig:integration-test-2>)],
    [3], [Пакеты разной длины],
    [Пакеты 5, 8 и 16 байт: проверяются `LAST_MASK`, `sop` и `eop`, два слова данных последнего пакета],
    [#compact-figure-refs(<fig:unit-test-3>, <fig:integration-test-3>)],
    [4], [Приоритет очередей и ошибки],
    [Одновременно готовы `hdr_fifo`, `err_fifo`, `fsm_err_fifo`; порядок выдачи `hdr` → `err` → `fsm_err`; пакеты ошибок заканчиваются `eop` на `WORD 1`, `data_fifo` не читается],
    [#compact-figure-refs(<fig:unit-test-4-1>, <fig:unit-test-4-2>, <fig:integration-test-4-1>, <fig:integration-test-4-2>)],
    [5], [Последнее слово при длине 2, 3, 4, 6, 7 байт],
    [Для каждого пакета выдаются два слова заголовка и одно слово данных; `eop = 1` на слове данных, байты не искажаются],
    [—],
    [6], [Сброс во время передачи],
    [После выдачи первого слова данных при `ready = 0` выход удерживается; асинхронный сброс сбрасывает активный пакет, `valid` и счётчики чтения; после снятия сброса передаётся новый пакет без данных, лишних передач нет],
    [—],
  ),
  caption: [Сценарии unit- и интеграционного тестирования],
)

#wave-image(
  "static/wave_unit_test_2.pdf",
  caption: [Временная диаграмма unit-теста, сценарий 2, интервал 195–435 нс],
) <fig:unit-test-2>

#wave-image(
  "static/wave_unit_test_3.pdf",
  caption: [Временная диаграмма unit-теста, сценарий 3, интервал 435–715 нс],
) <fig:unit-test-3>

#wave-image(
  "static/wave_unit_test_4.pdf",
  page: 1,
  caption: [Временная диаграмма unit-теста, сценарий 4, интервал 715–925 нс],
) <fig:unit-test-4-1>

#wave-image(
  "static/wave_unit_test_4.pdf",
  page: 2,
  caption: [Временная диаграмма unit-теста, сценарий 4, интервал 715–925 нс],
) <fig:unit-test-4-2>

#wave-image(
  "static/wave_integration_test_2.pdf",
  caption: [Временная диаграмма интеграционного теста, сценарий 2, интервал 295–665 нс],
) <fig:integration-test-2>

#wave-image(
  "static/wave_integration_test_3.pdf",
  caption: [Временная диаграмма интеграционного теста, сценарий 3, интервал 665–1045 нс],
) <fig:integration-test-3>

#wave-image(
  "static/wave_integration_test_4.pdf",
  page: 1,
  caption: [Временная диаграмма интеграционного теста, сценарий 4, интервал 1045–1305 нс],
) <fig:integration-test-4-1>

#wave-image(
  "static/wave_integration_test_4.pdf",
  page: 2,
  caption: [Временная диаграмма интеграционного теста, сценарий 4, интервал 1045–1305 нс],
) <fig:integration-test-4-2>

= Компиляция и синтез

Модуль `avalon_stream_master` синтезирован в Quartus Prime 20.1.1 Lite для
Cyclone 10 LP `10CL080YF780C6G`: синтез и размещение завершены успешно. Верхний
уровень — сам модуль без внешних FIFO. Для Timing Analyzer подключён файл
ограничений `avalon_stream_master.sdc`: задан такт `clk_i` с периодом 20 нс
(50 МГц), асинхронный сброс `rst_ni` исключён из анализа, для внешних
синхронных входов и выходов принят бюджет задержек 2.0 нс (max) и 0.5 нс (min).
Результаты анализа приведены в таблице. Ресурсы: 405 логических элементов
(< 1 %), 372 комбинационные функции, 226 регистров, 0 блоков памяти, 0 PLL.

#dozen_table(
  table(
    columns: (1.25fr, 1.2fr, 0.95fr),
    stroke: 0.5pt,
    inset: 4pt,
    align: (left, center, center),
    [*Показатель*], [*Угол*], [*Значение*],
    [Setup slack], [Slow 1200 мВ, 85 °C], [+4.471 нс],
    [Hold slack], [Fast 1200 мВ, 0 °C], [+0.183 нс],
    [Minimum pulse width slack], [Fast 1200 мВ, 0 °C], [+9.420 нс],
    [Fmax], [Slow 1200 мВ, 85 °C], [64.4 МГц],
    [TNS], [все углы], [0.000 нс],
    [Неограниченные пути], [—], [0],
  ),
  caption: [Результаты Timing Analyzer для частоты 50 МГц],
)

#dozen_image(
  "static/compilation_report.png",
  width: 85%,
  caption: [Сводка ресурсов проекта `avalon_stream_master` в Quartus Prime],
)

#dozen_image(
  "static/rtl_schematic.pdf",
  height: 99%,
  caption: [RTL-схема модуля `avalon_stream_master` в Quartus Prime],
)

= Заключение

Разработан модуль `avalon_stream_master` на VHDL, реализующий приём заголовков из
трёх очередей с приоритетом, чтение данных, маскирование крайних байтов,
формирование `sop`/`eop` и управление потоком `valid`/`ready`. Все шесть
сценариев пройдены в unit-тесте с поведенческими FIFO и в интеграционном тесте с
реальными `async_fifo`. Синтез в Quartus Prime для Cyclone 10 LP выполнен
успешно, временные ограничения 50 МГц выполнены с положительным slack; модуль
готов к использованию в составе контроллера с очередями `buffering`.

= Приложение

#dozen_code(caption: [Модуль `avalon_stream_master.vhd`])[
  #show raw.line: it => block(
    above: 0pt,
    below: 0pt,
    grid(
      columns: (1.5em, 1fr),
      column-gutter: 0.6em,
      align: (right, left),
      text(fill: luma(130), str(it.number)),
      vhdl-highlight(it.text),
    ),
  )
  ```vhdl
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;


-- Master собирает ответ из трёх FIFO и отправляет его по Avalon-ST.
-- FIFO заголовков выдаёт корректные заголовки, FIFO ошибок — заголовки
-- пакетов с ошибками. FIFO данных содержит только корректную нагрузку.
-- Все FIFO работают в обычном режиме: слово появляется на выходе после
-- принятого запроса чтения (rd_en = 1) со следующего такта.

entity avalon_stream_master is
    generic (
        -- Ширина адреса заголовочных FIFO; ширина счётчиков равна
        -- HEADER_FIFO_ADDRESS_WIDTH_G + 1.
        HEADER_FIFO_ADDRESS_WIDTH_G : positive := 4;
        -- Ширина адреса FIFO данных; ширина счётчиков равна
        -- DATA_FIFO_ADDRESS_WIDTH_G + 1.
        DATA_FIFO_ADDRESS_WIDTH_G : positive := 4
    );
    port (
        -- Сброс действует асинхронно при нуле.
        clk_i   : in std_logic;
        rst_ni : in std_logic;

        -- Очередь корректных заголовков.
        hdr_fifo_data_i  : in  std_logic_vector(63 downto 0);
        hdr_fifo_empty_i : in  std_logic;
        hdr_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        hdr_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от slave.
        err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        err_fifo_empty_i : in  std_logic;
        err_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        err_fifo_rd_en_o : out std_logic;

        -- Очередь заголовков пакетов с ошибками от FSM (ошибка ONFI PHY).
        fsm_err_fifo_data_i  : in  std_logic_vector(63 downto 0);
        fsm_err_fifo_empty_i : in  std_logic;
        fsm_err_fifo_count_i : in  std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0);
        fsm_err_fifo_rd_en_o : out std_logic;

        -- Очередь полезных данных корректных пакетов.
        data_fifo_data_i  : in  std_logic_vector(63 downto 0);
        data_fifo_empty_i : in  std_logic;
        data_fifo_count_i : in  std_logic_vector(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
        data_fifo_rd_en_o : out std_logic;

        -- Слово принимается на фронте такта, когда Valid и Ready равны 1.
        -- SOP и EOP отмечают границы пакета.
        avlstm_dout_o  : out std_logic_vector(63 downto 0);
        avlstm_valid_o : out std_logic;
        avlstm_ready_i : in  std_logic;
        avlstm_sop_o   : out std_logic;
        avlstm_eop_o   : out std_logic
    );
end entity avalon_stream_master;

architecture rtl of avalon_stream_master is

    -- Этапы ожидания заголовка, чтения WORD 0/WORD 1, ожидания данных
    -- и выдачи ответа.
    type state_type is (
        IDLE_MASTER_STATE,
        READ_HEADERS_MASTER_STATE,
        WAIT_DATA_MASTER_STATE,
        SEND_WORD_0_MASTER_STATE,
        SEND_WORD_1_MASTER_STATE,
        SEND_DATA_MASTER_STATE,
        FINISH_PACKET_MASTER_STATE
    );
    signal state_master_state_r : state_type;

    -- Для чтения заголовка нужны оба слова: WORD 0 и WORD 1.
    constant HEADER_WORDS_MIN_C : std_logic_vector(HEADER_FIFO_ADDRESS_WIDTH_G downto 0) :=
        (1 => '1', others => '0');

    -- Сохраняем заголовок и сведения о текущем ответе.
    signal word_0_r         : std_logic_vector(63 downto 0);
    signal word_1_r         : std_logic_vector(63 downto 0);
    alias word_1_first_mask   : std_logic_vector(7 downto 0) is word_1_r(23 downto 16);
    alias word_1_last_mask    : std_logic_vector(7 downto 0) is word_1_r(31 downto 24);
    signal payload_words_cnt_r  : std_logic_vector(7 downto 0);
    -- Этот счётчик уменьшается после захвата каждого слова данных.
    signal words_left_cnt_r     : std_logic_vector(7 downto 0);
    -- Номер читаемого слова заголовка: 0 — WORD 0, 1 — WORD 1.
    signal hdr_word_cnt_r       : std_logic_vector(1 downto 0);
    -- Место последнего полезного байта: 0 — [7:0], 7 — [63:56].
    signal last_byte_lane_r : std_logic_vector(2 downto 0);
    -- Источник текущего заголовка:
    -- 00 — FIFO корректных заголовков, 01 — FIFO ошибок от slave,
    -- 11 — FIFO ошибок от FSM. Бит 0 означает ошибку, бит 1 — источник FSM.
    constant HEADER_SRC_OK_C        : std_logic_vector(1 downto 0) := "00";
    constant HEADER_SRC_SLAVE_ERR_C : std_logic_vector(1 downto 0) := "01";
    constant HEADER_SRC_FSM_ERR_C   : std_logic_vector(1 downto 0) := "11";
    signal header_src_r : std_logic_vector(1 downto 0);
    -- Эти имена используются в FSM и на временных диаграммах.
    alias from_error_fifo_r     : std_logic is header_src_r(0);
    alias from_fsm_error_fifo_r : std_logic is header_src_r(1);

    -- Одно слово и его признаки хранятся здесь до приёма получателем.
    signal data_r  : std_logic_vector(63 downto 0);
    signal valid_r : std_logic;
    signal sop_r   : std_logic;
    signal eop_r   : std_logic;

    -- Запрошенное слово находится на выходе FIFO и ждёт захвата.
    signal hdr_read_pending_r  : std_logic;
    signal data_read_pending_r : std_logic;

    -- Общие условия чтения и рукопожатия
    signal header_available_cmb_s : std_logic;
    signal header_req_cmb_s       : std_logic;
    signal header_capture_cmb_s   : std_logic;
    signal data_req_cmb_s         : std_logic;
    signal data_capture_cmb_s     : std_logic;
    signal output_free_cmb_s      : std_logic;
    signal header_data_cmb_s      : std_logic_vector(63 downto 0);

    alias header_length_cmb : std_logic_vector(9 downto 0) is header_data_cmb_s(33 downto 24);

    -- Максимальная ширина для сравнения счётчика FIFO с восемью битами слов.
    function max_width(left_v : positive; right_v : positive) return positive is
    begin
        if left_v > right_v then
            return left_v;
        end if;
        return right_v;
    end function;

    constant COMPARE_WIDTH_C : positive :=
        max_width(DATA_FIFO_ADDRESS_WIDTH_G + 1, 8);

    -- Счётчик FIFO не меньше требуемого числа слов (8-битное значение).
    function count_at_least(
        count_v : std_logic_vector(DATA_FIFO_ADDRESS_WIDTH_G downto 0);
        need_v  : std_logic_vector(7 downto 0)
    ) return boolean is
        variable count_ext_v : std_logic_vector(COMPARE_WIDTH_C - 1 downto 0);
        variable need_ext_v  : std_logic_vector(COMPARE_WIDTH_C - 1 downto 0);
    begin
        count_ext_v := (others => '0');
        need_ext_v := (others => '0');
        count_ext_v(DATA_FIFO_ADDRESS_WIDTH_G downto 0) := count_v;
        need_ext_v(7 downto 0) := need_v;
        return count_ext_v >= need_ext_v;
    end function;

    -- Число 64-битных слов для длины в байтах: (length + 7) / 8.
    function length_to_words(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable sum_v      : std_logic_vector(10 downto 0);
        variable extended_v : std_logic_vector(10 downto 0);
    begin
        extended_v := (others => '0');
        extended_v(9 downto 0) := length_bytes;

        sum_v := extended_v + 7;

        return sum_v(10 downto 3);
    end function length_to_words;

    -- Номер последнего байта в слове: (length - 1) mod 8.
    function last_byte_lane(length_bytes : std_logic_vector(9 downto 0))
        return std_logic_vector is
        variable decremented_v : std_logic_vector(9 downto 0);
    begin
        decremented_v := length_bytes - 1;

        return decremented_v(2 downto 0);
    end function last_byte_lane;

    -- Наложение LAST_MASK на выбранный байт 64-битного слова.
    function mask_last_byte(
        value : std_logic_vector(63 downto 0);
        lane  : std_logic_vector(2 downto 0);
        mask  : std_logic_vector(7 downto 0)
    ) return std_logic_vector is
        variable result_v : std_logic_vector(63 downto 0);
    begin
        result_v := value;

        if lane = "000" then
            result_v(7 downto 0) := value(7 downto 0) and mask;
        elsif lane = "001" then
            result_v(15 downto 8) := value(15 downto 8) and mask;
        elsif lane = "010" then
            result_v(23 downto 16) := value(23 downto 16) and mask;
        elsif lane = "011" then
            result_v(31 downto 24) := value(31 downto 24) and mask;
        elsif lane = "100" then
            result_v(39 downto 32) := value(39 downto 32) and mask;
        elsif lane = "101" then
            result_v(47 downto 40) := value(47 downto 40) and mask;
        elsif lane = "110" then
            result_v(55 downto 48) := value(55 downto 48) and mask;
        else
            result_v(63 downto 56) := value(63 downto 56) and mask;
        end if;

        return result_v;
    end function mask_last_byte;

begin
    -- Читаем только ту очередь заголовков, из которой взят текущий пакет.
    hdr_fifo_rd_en_o     <= header_req_cmb_s and not from_error_fifo_r;
    err_fifo_rd_en_o     <= header_req_cmb_s and from_error_fifo_r and
                            not from_fsm_error_fifo_r;
    fsm_err_fifo_rd_en_o <= header_req_cmb_s and from_fsm_error_fifo_r;
    data_fifo_rd_en_o    <= data_req_cmb_s;
    avlstm_dout_o          <= data_r;
    avlstm_valid_o         <= valid_r;
    avlstm_sop_o           <= sop_r;
    avlstm_eop_o           <= eop_r;

    -- Данные выбранной очереди заголовков. Это мультиплексор, а не условие:
    -- результат нужен сразу в процессах захвата WORD 0 и WORD 1.
    header_data_cmb_s <= fsm_err_fifo_data_i when from_fsm_error_fifo_r = '1'
                       else err_fifo_data_i when from_error_fifo_r = '1'
                       else hdr_fifo_data_i;

    -- Выбранная очередь заголовков не пуста.
    header_available_cmb_s <= '1'
        when (from_fsm_error_fifo_r = '1' and fsm_err_fifo_empty_i = '0') or
             (from_fsm_error_fifo_r = '0' and from_error_fifo_r = '1' and
              err_fifo_empty_i = '0') or
             (from_error_fifo_r = '0' and hdr_fifo_empty_i = '0')
        else '0';

    -- Запрос чтения заголовка. При захвате WORD 0 запрос WORD 1 может быть
    -- совмещён с ним, если очередь не пуста.
    header_req_cmb_s <= '1'
        when state_master_state_r = READ_HEADERS_MASTER_STATE and
             header_available_cmb_s = '1' and
             (hdr_read_pending_r = '0' or hdr_word_cnt_r = "00")
        else '0';

    -- Захват слова заголовка через такт после запроса.
    header_capture_cmb_s <= '1'
        when state_master_state_r = READ_HEADERS_MASTER_STATE and
             hdr_read_pending_r = '1'
        else '0';

    -- Регистр можно заполнить, когда он пуст или старое слово примут.
    output_free_cmb_s <= not valid_r or avlstm_ready_i;

    -- Запрос данных: первое слово запрашивается в SEND_WORD_1, чтобы к
    -- захвату WORD 1 в SEND_DATA оно уже было на выходе FIFO; остальные
    -- слова запрашиваются при захвате предыдущего. Последнее слово заранее
    -- не запрашивается.
    data_req_cmb_s <= '1'
        when data_fifo_empty_i = '0' and
             ((state_master_state_r = SEND_WORD_1_MASTER_STATE and
               output_free_cmb_s = '1' and from_error_fifo_r = '0' and
               payload_words_cnt_r /= "00000000") or
              (state_master_state_r = SEND_DATA_MASTER_STATE and
               output_free_cmb_s = '1' and
               (data_read_pending_r = '0' or
                words_left_cnt_r /= "00000001")))
        else '0';

    -- Захват слова данных, пришедшего на выход FIFO после запроса.
    data_capture_cmb_s <= '1'
        when state_master_state_r = SEND_DATA_MASTER_STATE and
             data_read_pending_r = '1' and output_free_cmb_s = '1'
        else '0';

    -- Процесс 1. Конечный автомат.
    fsm_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            state_master_state_r <= IDLE_MASTER_STATE;
        elsif rising_edge(clk_i) then
            case state_master_state_r is
                when IDLE_MASTER_STATE =>
                    -- Выбор и приоритет очереди задаются в процессе 2.2.
                    if hdr_fifo_count_i >= HEADER_WORDS_MIN_C or
                       err_fifo_count_i >= HEADER_WORDS_MIN_C or
                       fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                        state_master_state_r <= READ_HEADERS_MASTER_STATE;
                    end if;

                when READ_HEADERS_MASTER_STATE =>
                    if header_capture_cmb_s = '1' and hdr_word_cnt_r = "01" then
                        -- Для пакета из FIFO ошибок отправляем только его заголовок.
                        if from_error_fifo_r = '1' or
                           payload_words_cnt_r = 0 then
                            state_master_state_r <= SEND_WORD_0_MASTER_STATE;
                        else
                            state_master_state_r <= WAIT_DATA_MASTER_STATE;
                        end if;
                    end if;

                when WAIT_DATA_MASTER_STATE =>
                    -- count может включать слова следующего ответа, поэтому
                    -- сравниваем через >=. Ждём всю нагрузку текущего пакета.
                    if data_fifo_empty_i = '0' and
                       count_at_least(data_fifo_count_i, payload_words_cnt_r) then
                        state_master_state_r <= SEND_WORD_0_MASTER_STATE;
                    end if;

                when SEND_WORD_0_MASTER_STATE =>
                    if output_free_cmb_s = '1' then
                        state_master_state_r <= SEND_WORD_1_MASTER_STATE;
                    end if;

                when SEND_WORD_1_MASTER_STATE =>
                    if output_free_cmb_s = '1' then
                        if from_error_fifo_r = '1' or
                           payload_words_cnt_r = 0 then
                            state_master_state_r <= FINISH_PACKET_MASTER_STATE;
                        else
                            state_master_state_r <= SEND_DATA_MASTER_STATE;
                        end if;
                    end if;

                when SEND_DATA_MASTER_STATE =>
                    -- Последнее слово забирается из FIFO в выходной регистр.
                    if data_capture_cmb_s = '1' and
                       words_left_cnt_r = "00000001" then
                        state_master_state_r <= FINISH_PACKET_MASTER_STATE;
                    end if;

                when FINISH_PACKET_MASTER_STATE =>
                    -- Ждём, пока получатель заберёт последнее слово.
                    if valid_r = '1' and avlstm_ready_i = '1' then
                        state_master_state_r <= IDLE_MASTER_STATE;
                    end if;
            end case;
        end if;
    end process fsm_process;


    -- Процесс 2.1. Номер читаемого слова заголовка.
    header_word_index_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            hdr_word_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if state_master_state_r = READ_HEADERS_MASTER_STATE then
                if header_capture_cmb_s = '1' then
                    if hdr_word_cnt_r = "00" then
                        hdr_word_cnt_r <= "01";
                    else
                        hdr_word_cnt_r <= "00";
                    end if;
                end if;
            else
                hdr_word_cnt_r <= (others => '0');
            end if;
        end if;
    end process header_word_index_process;


    -- Процесс 2.1а. Ожидание захвата запрошенного слова заголовка.
    header_pending_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            hdr_read_pending_r <= '0';
        elsif rising_edge(clk_i) then
            if state_master_state_r /= READ_HEADERS_MASTER_STATE then
                hdr_read_pending_r <= '0';
            elsif header_req_cmb_s = '1' then
                hdr_read_pending_r <= '1';
            elsif header_capture_cmb_s = '1' then
                hdr_read_pending_r <= '0';
            end if;
        end if;
    end process header_pending_process;


    -- Процесс 2.2. Запоминание очереди, из которой взят текущий пакет.
    header_source_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            header_src_r <= HEADER_SRC_OK_C;
        elsif rising_edge(clk_i) then
            if state_master_state_r = IDLE_MASTER_STATE then
                if hdr_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_OK_C;
                elsif err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_SLAVE_ERR_C;
                elsif fsm_err_fifo_count_i >= HEADER_WORDS_MIN_C then
                    header_src_r <= HEADER_SRC_FSM_ERR_C;
                end if;
            end if;
        end if;
    end process header_source_process;


    -- Процесс 2.3. Сохранение WORD 0.
    word_0_capture_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_0_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                word_0_r <= header_data_cmb_s;
            end if;
        end if;
    end process word_0_capture_process;


    -- Процесс 2.4. Сохранение WORD 1.
    word_1_capture_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            word_1_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "01" then
                word_1_r <= header_data_cmb_s;
            end if;
        end if;
    end process word_1_capture_process;


    -- Процесс 2.5. Расчёт количества 64-битных слов полезной нагрузки.
    payload_length_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            payload_words_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                -- Длина в WORD 0 задана в байтах и лежит в [33:24].
                payload_words_cnt_r <= length_to_words(header_length_cmb);
            end if;
        end if;
    end process payload_length_process;


    -- Процесс 2.6. Учёт оставшихся слов полезной нагрузки.
    payload_remaining_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            words_left_cnt_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                words_left_cnt_r <= length_to_words(header_length_cmb);
            elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                if data_capture_cmb_s = '1' then
                    words_left_cnt_r <= words_left_cnt_r - 1;
                end if;
            end if;
        end if;
    end process payload_remaining_process;


    -- Процесс 2.7. Определение позиции последнего полезного байта.
    last_byte_lane_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            last_byte_lane_r <= (others => '0');
        elsif rising_edge(clk_i) then
            if header_capture_cmb_s = '1' and hdr_word_cnt_r = "00" then
                if header_length_cmb /= 0 then
                    last_byte_lane_r <= last_byte_lane(header_length_cmb);
                else
                    last_byte_lane_r <= (others => '0');
                end if;
            end if;
        end if;
    end process last_byte_lane_process;


    -- Процесс 2.8. Ожидание захвата запрошенного слова данных.
    data_pending_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            data_read_pending_r <= '0';
        elsif rising_edge(clk_i) then
            if state_master_state_r = SEND_WORD_1_MASTER_STATE or
               state_master_state_r = SEND_DATA_MASTER_STATE then
                if data_req_cmb_s = '1' then
                    data_read_pending_r <= '1';
                elsif data_capture_cmb_s = '1' then
                    data_read_pending_r <= '0';
                end if;
            else
                data_read_pending_r <= '0';
            end if;
        end if;
    end process data_pending_process;


    -- Процесс 3.1. Заполнение выходного регистра данных.
    output_data_process: process(clk_i, rst_ni)
        variable masked_data_v : std_logic_vector(63 downto 0);
    begin
        if rst_ni = '0' then
            data_r <= (others => '0');
        elsif rising_edge(clk_i) then
            -- WORD 0 и WORD 1 передаются без масок.
            if output_free_cmb_s = '1' then
                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    data_r <= word_0_r;

                elsif state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    data_r <= word_1_r;
                end if;
            end if;

            masked_data_v := data_fifo_data_i;

            -- FIRST_MASK из WORD 1 [23:16] действует на первый байт.
            if words_left_cnt_r = payload_words_cnt_r then
                masked_data_v(7 downto 0) :=
                    masked_data_v(7 downto 0) and word_1_first_mask;
            end if;

            -- LAST_MASK из WORD 1 [31:24] действует на последний полезный байт.
            if words_left_cnt_r = "00000001" then
                masked_data_v := mask_last_byte(
                    masked_data_v,
                    last_byte_lane_r,
                    word_1_last_mask
                );
            end if;

            if data_capture_cmb_s = '1' then
                data_r <= masked_data_v;
            end if;
        end if;
    end process output_data_process;


    -- Процесс 3.2. Управление сигналом valid_r.
    output_valid_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            valid_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                valid_r <= '0';

                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    valid_r <= '1';

                elsif state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    valid_r <= '1';

                elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                    if data_capture_cmb_s = '1' then
                        valid_r <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process output_valid_process;


    -- Процесс 3.3. Управление сигналом sop_r.
    output_sop_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            sop_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                sop_r <= '0';

                if state_master_state_r = SEND_WORD_0_MASTER_STATE then
                    sop_r <= '1';
                end if;
            end if;
        end if;
    end process output_sop_process;


    -- Процесс 3.4. Управление сигналом eop_r.
    output_eop_process: process(clk_i, rst_ni)
    begin
        if rst_ni = '0' then
            eop_r <= '0';
        elsif rising_edge(clk_i) then
            if output_free_cmb_s = '1' then
                eop_r <= '0';

                if state_master_state_r = SEND_WORD_1_MASTER_STATE then
                    if payload_words_cnt_r = 0 or
                       from_error_fifo_r = '1' then
                        eop_r <= '1';
                    end if;

                elsif state_master_state_r = SEND_DATA_MASTER_STATE then
                    if data_capture_cmb_s = '1' then
                        if words_left_cnt_r = "00000001" then
                            eop_r <= '1';
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process output_eop_process;


end architecture rtl;
  ```
]
