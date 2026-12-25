#import "dozen_template.typ": *
#show: report.with(
  subjName: "СХЕМОТЕХНИКА ЦИФРОВЫХ УСТРОЙСТВ",
  semNum: "5",
  theme: "Разработка модуля ONFI FSM and Control контроллера NAND Flash",
  students: "Коротаев С. А., Моря К. О.",
  studentInitials1: "Коротаев С. А.",
  studentInitials2: "Моря К. О.",
  group: "С24-501",
  tutor: "Решетько Валерий Михайлович, старший преподаватель кафедры №12 НИЯУ МИФИ",
  tutorInitials: "Решетько В. М.",
  year: "2026",
)
#set text(font: "Times New Roman", size: 12pt, lang: "ru")
#set par(first-line-indent: (amount: 1.5cm, all: true))
#align(center)[#text(size: 16pt, weight: "bold")[ОГЛАВЛЕНИЕ]]
#outline(title: [], depth: 3)
#pagebreak()
= ONFI FSM and Control

== Требования к модулю ONFI FSM and Control

- принимать от Avalon-ST Slave заголовки запросов и данные записи через отдельные очереди FIFO; FIFO — очередь, которая выдаёт слова в порядке поступления;
- декодировать команды, код которых проверен блоком Slave, и проверять параметры заголовка и данные Set Features; отклонённую нагрузку записи вычитывать и отбрасывать;
- преобразовывать адрес NAND и формировать для ONFI PHY дескриптор команды и данные записи; дескриптор занимает 128 бит, остальные слова интерфейса — 64 бита;
- принимать от PHY заголовок завершения и данные, проверять ответ и формировать для Avalon-ST Master заголовок результата и, при успешном чтении, полезные данные;
- после Page Program и Block Erase запрашивать статус NAND и возвращать один итоговый ответ на исходный запрос;
- учитывать заполнение и пустоту очередей, сохранять границы запросов и ответов и обрабатывать ошибки и таймауты PHY;
- после общего сброса выполнить начальный Reset NAND и, если включено чтение Parameter Page, определить геометрию памяти до приёма запросов; сброс модуля асинхронный и активен при низком уровне.

Работа модуля проверяется модульными стендами FSM, геометрии и Parameter Page, а также интеграционными стендами со Slave, Master и PHY.

== Проект FPGA ONFI Controller

Цель курсового проекта «Схемотехника цифровых устройств» — создать контроллер флеш-памяти NAND на программируемой логической интегральной схеме (ПЛИС). Хост, то есть внешняя система, отправляет запросы на чтение, программирование и стирание. Контроллер передаёт их микросхеме по протоколу ONFI и возвращает данные или результат. Данные в NAND организованы в страницы, а страницы объединены в блоки. Чтение и программирование работают с данными одной страницы. Стирание охватывает весь блок и подготавливает его страницы к повторной записи.

#dozen_image("controller-structure.svg", width: 100%, caption: [Структурная схема контроллера ONFI])

Хост обменивается данными с контроллером по потоковому интерфейсу Avalon-ST. Его входной блок Avalon-ST Slave принимает запросы. ONFI FSM and Control проверяет запрос, рассчитывает адрес NAND и определяет последовательность команд. ONFI PHY передаёт команды и данные по линиям NAND. Avalon-ST Master отправляет хосту данные и результаты.

== Зона ответственности и интерфейсы FSM

ONFI FSM and Control — модуль управления на основе конечных автоматов (FSM). Конечный автомат хранит текущее состояние, например «ожидание ответа», и выбирает следующее действие по входным сигналам. При записи FSM сначала проверяет запрос и передаёт адрес и байты в PHY. Затем запрашивает у NAND результат записи и передаёт хосту один ответ.

#dozen_image("fsm-interfaces.svg", width: 100%, caption: [Этапы FSM и обмен со Slave, PHY и Master])

Заголовок запроса содержит служебные поля, например код операции, адрес и длину. Полезная нагрузка — байты, которые хост передаёт при записи или получает при чтении. Slave передаёт FSM заголовок и данные записи. FSM собирает для PHY дескриптор — служебное слово с командой и адресом — и отдельно передаёт данные записи. После выполнения PHY возвращает заголовок завершения и, если нужно, данные или байт статуса. FSM формирует для Master заголовок ответа и данные чтения либо заголовок ошибки. Слова в этих очередях занимают 64 бита (8 байтов). Дескриптор в очереди `HDR_IN` занимает 128 бит.

Очереди FIFO хранят слова в порядке поступления. FSM работает по фронту `clk_i` и сбрасывается, когда `rst_ni = 0`. Она читает только из непустой очереди и забирает слово на следующем фронте. При заполненной выходной очереди FSM ждёт места. Slave помещает в очередь все данные записи до того, как выдаёт FSM заголовок. FSM так же передаёт данные записи в PHY перед дескриптором операции. В ответе FSM публикует данные перед заголовком. Каждая очередь данных должна вмещать полную транзакцию. Длина задаётся 10-битным полем `LENGTH`, поэтому на пакет приходится до 128 слов. Для `N` байтов число слов `words(N) = ceil(N / 8)` получается делением на восемь с округлением вверх.

== Запрос от Avalon-ST Slave

#dozen_image("interface-slave.svg", width: 100%, caption: [Интерфейс Avalon-ST Slave])

Пакет хоста начинается с двух 64-битных слов заголовка. `WORD_0` задаёт операцию и длину, `WORD_1` содержит адрес и маски. Маски определяют, какие биты крайних байтов записи сохраняются. Если пакет содержит данные, хост передаёт их после заголовка. Slave раскладывает заголовок и данные по отдельным очередям FSM.

=== WORD\_0 запроса

#set par(first-line-indent: 0pt)
#block(breakable: false)[
#text(size: 9pt)[
#table(columns: (17mm, 27mm, 1fr), inset: 4pt,
[Биты],
[Поле],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[\[7:0\]]],
[#text(font: "Consolas", size: 0.85em)[OPCODE]],
[Код операции проекта],
[#text(font: "Consolas", size: 0.85em)[\[23:8\]]],
[#text(font: "Consolas", size: 0.85em)[ID]],
[Идентификатор запроса],
[#text(font: "Consolas", size: 0.85em)[\[33:24\]]],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[Длина данных операции в байтах, 0…1023],
[#text(font: "Consolas", size: 0.85em)[\[63:34\]]],
[#text(font: "Consolas", size: 0.85em)[RSV]],
[Нули в запросе],
)
]
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== WORD\_1 запроса

#set par(first-line-indent: 0pt)
#block(breakable: false)[
#text(size: 9pt)[
#table(columns: (17mm, 27mm, 1fr), inset: 4pt,
[Биты],
[Поле],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[\[47:0\]]],
[#text(font: "Consolas", size: 0.85em)[ADDRESS]],
[Беззнаковый 48-битный адрес или селектор операции],
[#text(font: "Consolas", size: 0.85em)[\[55:48\]]],
[#text(font: "Consolas", size: 0.85em)[FIRST\_MASK]],
[Побитная маска первого байта входной нагрузки],
[#text(font: "Consolas", size: 0.85em)[\[63:56\]]],
[#text(font: "Consolas", size: 0.85em)[LAST\_MASK]],
[Побитная маска последнего байта входной нагрузки],
)
]
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== Данные записи и условия приёма

*Пакет.* Хост отмечает начало пакета сигналом SOP, конец сигналом EOP. Только для Page Program, Change Write Column и Set Features хост передаёт данные записи после заголовка. `LENGTH` задаёт число байтов, а `words(LENGTH)` определяет число 64-битных слов с округлением вверх.

Нагрузка начинается с младшего байта нового слова. Байт `k` занимает биты `[8k+7:8k]`, где `k = 0…7`. Неиспользуемые старшие байты FSM игнорирует на входе и обнуляет на выходе.

*Заголовок.* Slave проверяет `OPCODE` до передачи заголовка в `REQ_HDR`. FSM декодирует команду из `WORD_0`. При ненулевом `RSV` она фиксирует `FSM_ERR_REQUEST_RSV_C`. Иначе после чтения `WORD_1` FSM вызывает `check_parameters`. Функция возвращает код первой найденной ошибки или признак успеха.

#block(breakable: false)[
  #set par(first-line-indent: 0pt, leading: 0.45em, justify: false)
  #set text(size: 10pt)
  #table(
    columns: (1fr, 59mm),
    inset: (x: 4pt, y: 3pt),
    align: left + horizon,
    table.header([*Условия в порядке проверки*], [*Результат `check_parameters`*]),
    [`LENGTH > MAX_DATA_BYTES_G` (общий предел)], [`FSM_ERR_REQUEST_LEN_C`],
    [Адрес не соответствует команде], [`FSM_ERR_REQUEST_ADDR_C`],
    [Длина недопустима для команды по этому адресу], [`FSM_ERR_REQUEST_LEN_C`],
    [Change Write Column (`85h`) с допустимыми полями. Интерфейс задаёт только завершённый Page Program.], [`FSM_ERR_NO_OPEN_PROGRAM_C`],
    [Остальные команды с допустимыми полями], [`FSM_RESULT_SUCCESS_C`],
  )
]

*Адрес и длина.* Логическое устройство NAND (LUN) содержит `lun_pages` страниц по `page_bytes` байт. `ROW` задаёт номер страницы, `COLUMN` указывает смещение байта в ней.

#block(breakable: false)[
  #set par(first-line-indent: 0pt, leading: 0.45em, justify: false)
  #set text(size: 10pt)
  #table(
    columns: (43mm, 58mm, 1fr),
    inset: (x: 4pt, y: 3pt),
    align: left + horizon,
    table.header([*Команда*], [*Условие для адреса*], [*`LENGTH`, байт*]),
    [Read, Page Program], [`ROW < lun_pages`], [`1 ≤ LENGTH ≤ page_bytes − COLUMN`],
    [Change Read Column, Change Write Column], [`ADDRESS < page_bytes`], [`1 ≤ LENGTH ≤ page_bytes − ADDRESS`],
    [Block Erase], [`ROW < lun_pages`, `ROW` указывает на первую страницу блока, `COLUMN = 0`], [`0`],
    [Read ID], [`ADDRESS = 00h`], [`2`],
    [Read ID], [`ADDRESS = 20h`], [`4`],
    [Read Parameter Page], [`ADDRESS = 0`], [`256` или `768`],
    [Reset], [`ADDRESS = 0`], [`0`],
    [Read Status], [`ADDRESS = 0`], [`1`],
    [Set Features, Get Features], [`ADDRESS = 1`], [`4`],
  )
]

*Приём записи.* При допустимом заголовке FSM переносит данные из `REQ_WDATA` в буфер `write_buffer_r` в ПЛИС. Буфер временно хранит байты перед отправкой в PHY. Если байты Set Features после применения масок не совпадают с образцом из раздела «Команды», FSM фиксирует `FSM_ERR_REQUEST_DATA_C`.

*Отказ по заголовку записи.* FSM вычитывает из `REQ_WDATA` и отбрасывает ровно `words(LENGTH)` слов по исходной длине, даже если она недопустима. FSM не записывает их в `write_buffer_r` и не передаёт в PHY ни данные, ни дескриптор.

*Ответ при отказе.* Заголовок ответа содержит `RESULT = FSM_RESULT_ERROR_C` и код причины в поле `ERROR_CODE` (см. раздел «Ошибки»). Нагрузки в ответе нет.

#pagebreak(weak: true)
=== Команды

Поле `OPCODE` содержит однобайтовый код команды. Суффикс `h` означает шестнадцатеричную запись. Поле `ADDRESS` задаёт место в памяти или выбирает набор настроек. `LENGTH` задаёт число байтов. В столбце «Данные» входом названы байты от хоста, выходом — байты для хоста. Прочерк означает, что отдельных данных нет. Заголовок ответа с результатом операции передаётся и при прочерке.

#set par(first-line-indent: 0pt)
#block(breakable: false)[
#set par(justify: false)
#text(size: 9pt)[
#table(
  columns: (14mm, 27mm, 1.3fr, 1.15fr, 0.85fr),
  inset: (x: 3pt, y: 3pt),
  align: (center + top, left + top, left + top, left + top, left + top),
  table.header([`OPCODE`], [Команда], [Зачем нужна], [Адрес и длина], [Данные]),
  [`00h`], [Read], [Читает данные из указанного места страницы.], [Байтовый адрес. От 1 байта до конца страницы.], [Выход — `LENGTH` байт.],
  [`80h`], [Page Program], [Записывает переданные хостом байты в указанное место страницы.], [Байтовый адрес. От 1 байта до конца страницы.], [Вход — `LENGTH` байт.],
[`90h`], [Read ID], [Возвращает коды производителя и устройства или подпись о поддержке ONFI.], [`00h` и 2 байта для кодов производителя и устройства. `20h` и 4 байта для подписи `ONFI`.], [Выход — `LENGTH` байт.],
  [`ECh`], [Read Parameter Page], [Читает служебную страницу с параметрами NAND, например размером страницы и блока. Контроллер использует её для расчёта адресов.], [Адрес 0. Длина 256 или 768 байт.], [Выход — `LENGTH` байт.],
  [`60h`], [Block Erase], [Стирает сразу все страницы выбранного блока перед их повторным программированием.], [Байтовый адрес начала блока. Длина 0.], [—],
  [`FFh`], [Reset], [Сбрасывает NAND и возвращает обмен в исходный асинхронный режим. Нужна при запуске и восстановлении после некоторых ошибок.], [Адрес 0. Длина 0.], [—],
  [`70h`], [Read Status], [Показывает, готова ли NAND к следующей команде и завершилась ли последняя операция записи или стирания с ошибкой.], [Адрес 0. Длина 1 байт.], [Выход — 1 байт статуса.],
  [`05h`], [Change Read Column], [Читает другой участок той же страницы, которую NAND уже подготовила предыдущим чтением.], [Смещение в открытой странице. От 1 байта до её конца.], [Выход — `LENGTH` байт.],
  [`85h`], [Change Write Column], [Задаёт новую позицию записи в уже начатой операции программирования.], [Смещение в странице. От 1 байта до её конца. Требуется незавершённое программирование.], [Вход — `LENGTH` байт. При допустимых параметрах FSM возвращает `FSM_ERR_NO_OPEN_PROGRAM_C`.],
  [`EFh`], [Set Features], [Задаёт режим обмена с NAND. В проекте переключает интерфейс в синхронный режим 5.], [`ADDRESS = 01h`. Длина 4 байта.], [Вход — `15h 00h 00h 00h`.],
  [`EEh`], [Get Features], [Читает настройки интерфейса NAND, чтобы хост мог проверить выбранный режим.], [`ADDRESS = 01h`. Длина 4 байта.], [Выход — 4 байта.],
)
]
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

#block(breakable: false)[
  Байты Page Program могут принимать любые значения. Для Set Features FSM сравнивает четыре младших байта нагрузки после применения масок с последовательностью из таблицы. Старшие байты слова игнорируются. При ошибке в этих данных слово уже принято. При отказе по состоянию или режиму нагрузка также уже вычитана.
]

Например, чтобы прочитать восемь байтов с адреса `2048`, хост передаёт `OPCODE = 00h`, `ADDRESS = 2048`, `LENGTH = 8` и выбранный им `ID`. Запрос содержит два слова заголовка. При успешном чтении хост получает заголовок с тем же `ID` и восемь запрошенных байтов.

Avalon-ST Slave проверяет `OPCODE` по списку команд из таблицы и записывает в `REQ_HDR` только заголовки с допустимым кодом. FSM использует этот код, чтобы выбрать операцию и проверить её параметры.

Change Read Column использует страницу, оставленную открытой последней успешно выполненной командой Read или Change Read Column. FSM проверяет смещение и длину по геометрии. FSM хранит признак открытой страницы, сбрасывает его при сбросе, после выполнения команды другого типа или при ошибке PHY, требующей восстановления. При отсутствии открытой страницы FSM возвращает `FSM_ERR_NO_OPEN_PAGE_C` сразу, сохраняя порядок выполнения запросов.

Коды в таблице соответствуют #text(font: "Consolas", size: 0.85em)[command\_to\_internal\_id] в #text(font: "Consolas", size: 0.85em)[Onfi\_Pkg.vhd], включая добавленный идентификатор Read Status #text(font: "Consolas", size: 0.85em)[70h]. Page Program завершает последовательность командой NAND #text(font: "Consolas", size: 0.85em)[10h] в той же транзакции. Для Change Write Column `85h` нужна отдельная последовательность открытия программирования, передачи фрагментов и подтверждения. Интерфейс проекта пока задаёт только завершённый Page Program. Поэтому FSM должна распознавать `85h`, проверять параметры и вычитывать всю нагрузку с ошибкой. Для допустимых параметров код ошибки `FSM_ERR_NO_OPEN_PROGRAM_C`. Команда `85h` при этом не отправляется.

#block(width: 100%, breakable: false)[
  #set par(first-line-indent: 0pt, leading: 0.4em, justify: false)
  #set text(size: 11pt)
  #align(center)[*Код `OPCODE` и имя команды в пакете `Onfi_Pkg.vhd`*]
  #align(center)[
    #table(
      columns: (27mm, 75mm),
      inset: (x: 5pt, y: 3pt),
      align: (center, left),
      table.header([*`OPCODE`*], [*Имя команды в VHDL*]),
      [`00h`], [`ONFI_READ`],
      [`05h`], [`ONFI_CHANGE_READ_COLUMN`],
      [`60h`], [`ONFI_BLOCK_ERASE`],
      [`70h`], [`ONFI_READ_STATUS`],
      [`80h`], [`ONFI_PAGE_PROGRAM`],
      [`85h`], [`ONFI_CHANGE_WRITE_COLUMN`],
      [`90h`], [`ONFI_READ_ID`],
      [`ECh`], [`ONFI_READ_PARAMETER_PAGE`],
      [`EEh`], [`ONFI_GET_FEATURES`],
      [`EFh`], [`ONFI_SET_FEATURES`],
      [`FFh`], [`ONFI_RESET`],
    )
  ]
]

=== Асинхронный и source-synchronous режимы

При общем сбросе FSM и PHY переходят в асинхронный timing mode 0. Готовность NAND в этом режиме подтверждает стартовый Reset, описанный в разделе «Сброс». В рабочем режиме этап обмена обновляет режим по успешному #text(font: "Consolas", size: 0.85em)[HDR\_OUT]: Set Features с #text(font: "Consolas", size: 0.85em)[FA = 01h] и данными #text(font: "Consolas", size: 0.85em)[15h 00h 00h 00h] подтверждает переход в source-synchronous timing mode 5, Reset подтверждает возврат в асинхронный timing mode 0. Таймаут и ошибка контракта включают обычное восстановление. Режим проверяется при выдаче запроса в PHY после завершения предыдущей команды, в том числе для запросов, подготовленных параллельно с переходом.

В source-synchronous режиме Read, Page Program и Change Read Column требуют чётного байтового столбца и чётной длины данных. Для этих команд #text(font: "Consolas", size: 0.85em)[LENGTH] совпадает с физической длиной передачи, согласованного дополнения нечётной длины в интерфейсе PHY нет. Read Parameter Page передаётся обычным DDR, обе поддерживаемые длины (256 и 768) чётные. Block Erase и Reset не передают данные, а адрес строки Block Erase может иметь любое значение, допустимое для начала блока.

Read ID, Get Features, Set Features и Read Status используют Repeat Bytes в source-synchronous режиме. PHY удваивает каждый байт на проводе и возвращает одну копию прочитанного байта в FIFO. #text(font: "Consolas", size: 0.85em)[DATA\_LEN] и #text(font: "Consolas", size: 0.85em)[BYTE\_CNT] остаются логическими длинами, включая один байт явного и внутреннего Read Status. Селекторы Read ID и Features не являются столбцом страницы. Перед отправкой Reset #text(font: "Consolas", size: 0.85em)[FFh] из source-synchronous режима PHY должен переключить интерфейс хоста в асинхронный timing mode 0. Команда Synchronous Reset #text(font: "Consolas", size: 0.85em)[FCh] остаётся вне набора проекта. См. ONFI 2.0, разделы 4.1, 4.1.3, 4.1.4 и 5.3 (../../../docs/specifications/onfi\_2\_0\_gold.pdf\#page=44).

PHY хранит текущий режим и определяет переход по команде Set Features и текущему режиму. FSM передаёт только указанный выше вариант Set Features: в асинхронном режиме он переводит интерфейс в source-synchronous mode 5, а повторная команда в source-synchronous режиме не меняет режим. PHY по-прежнему передаёт параметры команды в NAND.

PHY подтверждает переход только после выполнения процедуры ONFI и готовности NAND к следующей команде. После неопределённого результата смены режима действуют правила восстановления FSM. Профиль NAND для Set Features должен поддерживать source-synchronous timing mode 5.

Для Page Program, Change Write Column и Set Features FSM применяет #text(font: "Consolas", size: 0.85em)[FIRST\_MASK] через побитовое AND к первому байту, а #text(font: "Consolas", size: 0.85em)[LAST\_MASK] — к последнему действительному байту. При #text(font: "Consolas", size: 0.85em)[LENGTH = 1] обе маски применяются к одному байту. Slave проверяет допустимость масок до передачи запроса в FSM; на своём интерфейсе FIFO FSM выполняет побитовое AND для любого значения. Маски не влияют на #text(font: "Consolas", size: 0.85em)[LENGTH] и число слов FIFO. Команды без входной нагрузки игнорируют обе маски. Порядок байтов сохраняется; неиспользуемые байты не передаются в PHY.

В ответе Master #text(font: "Consolas", size: 0.85em)[FIRST\_MASK] и #text(font: "Consolas", size: 0.85em)[LAST\_MASK] остаются побитными масками крайних байтов; FSM выставляет обе в #text(font: "Consolas", size: 0.85em)[FFh]. Маски запроса в ответ не копируются.

#pagebreak(weak: true)
== Параметры и преобразование адреса

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Generic],
[Допустимое значение],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[ENABLE\_READ\_PARAM\_PAGE\_G]],
[true по умолчанию],
[При true FSM определяет геометрию через Parameter Page после Reset],
[#text(font: "Consolas", size: 0.85em)[PAGE\_DATA\_BYTES\_G], #text(font: "Consolas", size: 0.85em)[PAGES\_PER\_BLOCK\_G], #text(font: "Consolas", size: 0.85em)[BLOCKS\_PER\_LUN\_G], #text(font: "Consolas", size: 0.85em)[COL\_CYCLES\_G], #text(font: "Consolas", size: 0.85em)[ROW\_CYCLES\_G]],
[задаются при подключении],
[Фиксированный профиль текущей NAND при ENABLE\_READ\_PARAM\_PAGE\_G = false],
[#text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G]],
[768…1023, задаётся при подключении],
[Максимальная нагрузка запроса или ответа],
[#text(font: "Consolas", size: 0.85em)[HDR\_OUT\_WAIT\_CYCLES\_G]],
[Положительное, задаёт интеграция],
[Предельное число тактов #text(font: "Consolas", size: 0.85em)[clk\_i] ожидания #text(font: "Consolas", size: 0.85em)[HDR\_OUT] после записи #text(font: "Consolas", size: 0.85em)[HDR\_IN]],
[#text(font: "Consolas", size: 0.85em)[RDATA\_WAIT\_CYCLES\_G]],
[Положительное, задаёт интеграция],
[Предельное число подряд идущих тактов #text(font: "Consolas", size: 0.85em)[clk\_i] без принятого слова #text(font: "Consolas", size: 0.85em)[RDATA] при ожидании данных по полученному #text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

При включённом чтении Parameter Page FSM проверяет сигнатуру #text(font: "Consolas", size: 0.85em)[ONFI] и CRC каждой из трёх
256-байтных копий Parameter Page. Используется первая копия, прошедшая
проверки целостности и поддерживаемой геометрии. CRC-16 вычисляется по байтам
0–253 с начальным значением #text(font: "Consolas", size: 0.85em)[4F4Eh] и полиномом #text(font: "Consolas", size: 0.85em)[8005h], результат сравнивается
с байтами 254–255. Из выбранной копии сохраняются число байтов
страницы, страниц в блоке, блоков в LUN, а также число адресных циклов COLUMN и
ROW. Все числа из страницы собираются младшим байтом первым. Используется LUN 0.

Поддерживаются страницы от 512 до 65536 байтов и число страниц в блоке от 32,
оба значения — степени двойки. Число блоков и LUN должно быть ненулевым;
COLUMN и ROW используют по 1–4 байта; число циклов должно вмещать геометрию. При фиксированной геометрии также проверяются размер страницы, число страниц в блоке и вместимость адреса. Геометрия должна помещаться в
адресные циклы и 48-битный линейный адрес. Значения вне этого профиля, включая
допустимое ONFI число страниц в блоке не степень двойки, отклоняются.

=== Преобразование линейного адреса в адрес NAND

Для Read, Page Program и Block Erase поле #text(font: "Consolas", size: 0.85em)[ADDRESS] задаёт байтовое смещение от начала основной области LUN. FSM преобразует его в номер страницы #text(font: "Consolas", size: 0.85em)[ROW] и смещение байта внутри страницы #text(font: "Consolas", size: 0.85em)[COLUMN]:

#block(width: 100%, breakable: true)[
#set text(size: 8pt)
```text
ROW    = ADDRESS div PAGE_DATA_BYTES
COLUMN = ADDRESS mod PAGE_DATA_BYTES
```
]

Для Read и Page Program FSM записывает в поле #text(font: "Consolas", size: 0.85em)[ADDR] #text(font: "Consolas", size: 0.85em)[COL\_CYCLES] байтов #text(font: "Consolas", size: 0.85em)[COLUMN], затем #text(font: "Consolas", size: 0.85em)[ROW\_CYCLES] байтов #text(font: "Consolas", size: 0.85em)[ROW]. В каждом поле первым идёт младший байт: например, при двух байтах #text(font: "Consolas", size: 0.85em)[COLUMN] и трёх байтах #text(font: "Consolas", size: 0.85em)[ROW] порядок такой: #text(font: "Consolas", size: 0.85em)[COLUMN\[7:0\]], #text(font: "Consolas", size: 0.85em)[COLUMN\[15:8\]], #text(font: "Consolas", size: 0.85em)[ROW\[7:0\]], #text(font: "Consolas", size: 0.85em)[ROW\[15:8\]], #text(font: "Consolas", size: 0.85em)[ROW\[23:16\]]. Первый байт занимает #text(font: "Consolas", size: 0.85em)[\[7:0\]] поля #text(font: "Consolas", size: 0.85em)[ADDR]. Данные Page Program передаются отдельно в #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN].

Block Erase принимает линейный адрес начала блока. FSM вычисляет для него #text(font: "Consolas", size: 0.85em)[ROW] первой страницы блока и передаёт только байты #text(font: "Consolas", size: 0.85em)[ROW], начиная с младшего; #text(font: "Consolas", size: 0.85em)[COLUMN] не передаётся. Для Change Read Column поле #text(font: "Consolas", size: 0.85em)[ADDRESS] уже задаёт смещение в открытой странице: FSM передаёт его как #text(font: "Consolas", size: 0.85em)[COLUMN] без #text(font: "Consolas", size: 0.85em)[ROW]. Адреса Read ID и Features являются селекторами, а не линейными адресами памяти.

Пример преобразования и упаковки Page Program приведён в разделе @page-program.

Для Read, Page Program и Block Erase FSM допускает только адреса основной области LUN. Для Read и Page Program она проверяет #text(font: "Consolas", size: 0.85em)[1 \<= LENGTH] и #text(font: "Consolas", size: 0.85em)[LENGTH \<= PAGE\_DATA\_BYTES - (ADDRESS mod PAGE\_DATA\_BYTES)]. Для Block Erase FSM проверяет, что #text(font: "Consolas", size: 0.85em)[ADDRESS] кратен #text(font: "Consolas", size: 0.85em)[PAGE\_DATA\_BYTES \* PAGES\_PER\_BLOCK]. Для Change Read Column FSM проверяет #text(font: "Consolas", size: 0.85em)[ADDRESS \< PAGE\_DATA\_BYTES] и #text(font: "Consolas", size: 0.85em)[1 \<= LENGTH \<= PAGE\_DATA\_BYTES - ADDRESS]. Общий предел нагрузки равен #text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G].

При настройке проекта диапазоны #text(font: "Consolas", size: 0.85em)[column] и #text(font: "Consolas", size: 0.85em)[row] должны целиком помещаться в указанные адресные циклы. Линейный адрес занимает 48 бит; допустимый диапазон определяется геометрией NAND, полученной из Parameter Page. Текущая реализация контроллера поддерживает размер основной области LUN не более 2\*\*48 байт.

== Интерфейс ONFI PHY

#dozen_image("interface-phy.svg", width: 100%, caption: [Интерфейс ONFI PHY])

=== Входной дескриптор и нагрузка

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (27mm, 27mm, 1fr), inset: 4pt,
[Биты #text(font: "Consolas", size: 0.85em)[HDR\_IN]],
[Поле],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[\[15:0\]]],
[#text(font: "Consolas", size: 0.85em)[ID]],
[ID текущего запроса, включая внутренний Read Status. Для внутренних стартовых Reset и Read Parameter Page — #text(font: "Consolas", size: 0.85em)[0000h]],
[#text(font: "Consolas", size: 0.85em)[\[23:16\]]],
[#text(font: "Consolas", size: 0.85em)[CMD1]],
[Первый командный байт],
[#text(font: "Consolas", size: 0.85em)[\[31:24\]]],
[#text(font: "Consolas", size: 0.85em)[CMD2]],
[Второй командный байт, ноль при #text(font: "Consolas", size: 0.85em)[CMD2\_EN = 0]],
[#text(font: "Consolas", size: 0.85em)[\[32\]]],
[#text(font: "Consolas", size: 0.85em)[CMD2\_EN]],
[Наличие второго командного байта],
[#text(font: "Consolas", size: 0.85em)[\[36:33\]]],
[#text(font: "Consolas", size: 0.85em)[COL\_CNT]],
[Число байтов COLUMN],
[#text(font: "Consolas", size: 0.85em)[\[40:37\]]],
[#text(font: "Consolas", size: 0.85em)[ROW\_CNT]],
[Число байтов ROW],
[#text(font: "Consolas", size: 0.85em)[\[56:41\]]],
[#text(font: "Consolas", size: 0.85em)[DATA\_LEN]],
[Число байтов чтения или записи, без адреса],
[#text(font: "Consolas", size: 0.85em)[\[120:57\]]],
[#text(font: "Consolas", size: 0.85em)[ADDR]],
[Байты COLUMN, затем ROW, до восьми байтов],
[#text(font: "Consolas", size: 0.85em)[\[127:121\]]],
[#text(font: "Consolas", size: 0.85em)[RSV]],
[Нули],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1.55fr, 0.65fr, 0.65fr, 0.9fr, 0.9fr, 0.9fr, 1fr, 1.45fr,), inset: 4pt,
table.header(
[Операция],
[#text(font: "Consolas", size: 0.85em)[CMD1]],
[#text(font: "Consolas", size: 0.85em)[CMD2]],
[#text(font: "Consolas", size: 0.85em)[CMD2\_EN]],
[#text(font: "Consolas", size: 0.85em)[COL\_CNT]],
[#text(font: "Consolas", size: 0.85em)[ROW\_CNT]],
[#text(font: "Consolas", size: 0.85em)[DATA\_LEN]],
[Байты #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]],
),
[Read],
[#text(font: "Consolas", size: 0.85em)[00h]],
[#text(font: "Consolas", size: 0.85em)[30h]],
[1],
[#text(font: "Consolas", size: 0.85em)[COL\_CYCLES]],
[#text(font: "Consolas", size: 0.85em)[ROW\_CYCLES]],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[—],
[Change Read Column],
[#text(font: "Consolas", size: 0.85em)[05h]],
[#text(font: "Consolas", size: 0.85em)[E0h]],
[1],
[#text(font: "Consolas", size: 0.85em)[COL\_CYCLES]],
[0],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[—],
[Block Erase],
[#text(font: "Consolas", size: 0.85em)[60h]],
[#text(font: "Consolas", size: 0.85em)[D0h]],
[1],
[0],
[#text(font: "Consolas", size: 0.85em)[ROW\_CYCLES]],
[0],
[—],
[Read Status (явный и внутренний)],
[#text(font: "Consolas", size: 0.85em)[70h]],
[-],
[0],
[0],
[0],
[1],
[—],
[Page Program],
[#text(font: "Consolas", size: 0.85em)[80h]],
[#text(font: "Consolas", size: 0.85em)[10h]],
[1],
[#text(font: "Consolas", size: 0.85em)[COL\_CYCLES]],
[#text(font: "Consolas", size: 0.85em)[ROW\_CYCLES]],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[Данные записи],
[Read ID],
[#text(font: "Consolas", size: 0.85em)[90h]],
[-],
[0],
[1],
[0],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[—],
[Read Parameter Page],
[#text(font: "Consolas", size: 0.85em)[ECh]],
[-],
[0],
[0],
[0],
[256 или 768],
[—],
[Reset (явный и стартовый)],
[#text(font: "Consolas", size: 0.85em)[FFh]],
[-],
[0],
[0],
[0],
[0],
[—],
[Set Features (опционально)],
[#text(font: "Consolas", size: 0.85em)[EFh]],
[-],
[0],
[1],
[0],
[4],
[#text(font: "Consolas", size: 0.85em)[P1], #text(font: "Consolas", size: 0.85em)[P2], #text(font: "Consolas", size: 0.85em)[P3], #text(font: "Consolas", size: 0.85em)[P4]],
[Get Features (опционально)],
[#text(font: "Consolas", size: 0.85em)[EEh]],
[-],
[0],
[1],
[0],
[4],
[—],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

Для многоразрядных COLUMN и ROW младший байт идёт первым. В поле #text(font: "Consolas", size: 0.85em)[ADDR] помещается до восьми адресных байтов, остальные байты поля равны нулю. В #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] идут только данные записи. В последнем слове используются младшие байты, старшие заполняются нулями. PHY сам выдаёт команды и обрабатывает Repeat Bytes. Для Read Parameter Page FSM задаёт #text(font: "Consolas", size: 0.85em)[COL\_CNT = 0] и #text(font: "Consolas", size: 0.85em)[ROW\_CNT = 0] и оставляет #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] пустым. PHY выдаёт на шину NAND команду #text(font: "Consolas", size: 0.85em)[ECh], затем сам выполняет адресный цикл с байтом #text(font: "Consolas", size: 0.85em)[00h] по ONFI 2.0, рисунок 49, и ждёт готовности NAND.

=== Выходной дескриптор и данные

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Биты #text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
[Поле],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[\[15:0\]]],
[#text(font: "Consolas", size: 0.85em)[ID]],
[Эхо идентификатора],
[#text(font: "Consolas", size: 0.85em)[\[16\]]],
[#text(font: "Consolas", size: 0.85em)[STATUS]],
[0 — успех, 1 — ошибка PHY],
[#text(font: "Consolas", size: 0.85em)[\[32:17\]]],
[#text(font: "Consolas", size: 0.85em)[BYTE\_CNT]],
[Фактическое число байтов в #text(font: "Consolas", size: 0.85em)[RDATA]],
[#text(font: "Consolas", size: 0.85em)[\[63:33\]]],
[#text(font: "Consolas", size: 0.85em)[RSV]],
[Нули],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

После #text(font: "Consolas", size: 0.85em)[HDR\_OUT] FSM считывает до #text(font: "Consolas", size: 0.85em)[words(BYTE\_CNT)] слов из #text(font: "Consolas", size: 0.85em)[RDATA]. При #text(font: "Consolas", size: 0.85em)[BYTE\_CNT = 0] FSM сразу обрабатывает завершение. Ответ считается успешным при совпадении #text(font: "Consolas", size: 0.85em)[ID], нулевых #text(font: "Consolas", size: 0.85em)[RSV], #text(font: "Consolas", size: 0.85em)[STATUS = 0], ожидаемом #text(font: "Consolas", size: 0.85em)[BYTE\_CNT] и получении всех объявленных слов. Для Read, Change Read Column, Read ID и Read Parameter Page ожидается #text(font: "Consolas", size: 0.85em)[LENGTH], для Get Features — 4, для Read Status — 1, для Page Program, Block Erase, Reset и Set Features — 0.

При #text(font: "Consolas", size: 0.85em)[STATUS = 1] FSM вычитывает и отбрасывает объявленные данные, затем возвращает `FSM_ERR_PHY_TIMEOUT_C`. Неверный #text(font: "Consolas", size: 0.85em)[ID], ненулевые #text(font: "Consolas", size: 0.85em)[RSV], несовпадение ожидаемой длины при успехе дают ошибку контракта `FSM_ERR_PHY_CONTRACT_C`. FSM пытается вычитать и отбросить все объявленные слова и при такой ошибке. В #text(font: "Consolas", size: 0.85em)[RESP\_RDATA] попадают только данные успешного ответа.

Если объявленные слова ещё остались, FSM считает подряд идущие такты в #text(font: "Consolas", size: 0.85em)[READ\_RESULT\_DATA], на которых слово не было принято. Счётчик начинается с нуля после чтения #text(font: "Consolas", size: 0.85em)[HDR\_OUT] и обнуляется при каждом принятом слове. Слово, принятое на предельном такте, имеет приоритет над истечением времени ожидания. После #text(font: "Consolas", size: 0.85em)[RDATA\_WAIT\_CYCLES\_G] тактов подряд без принятого слова FSM прекращает вычитку, отбрасывает накопленный результат и публикует ошибку `FSM_ERR_PHY_CONTRACT_C` с исходным #text(font: "Consolas", size: 0.85em)[ID]. Это правило действует и при #text(font: "Consolas", size: 0.85em)[STATUS = 1]. При нарушении контракта последующие запросы завершаются ошибкой `FSM_ERR_NEED_RESTART_C` до общего сброса. Запоздавшие слова остаются в #text(font: "Consolas", size: 0.85em)[RDATA] до сброса FIFO.

Интеграция задаёт предел с учётом допустимой задержки выдачи слов PHY и задержки асинхронной FIFO. Счётчик действует только при ожидании объявленных данных из #text(font: "Consolas", size: 0.85em)[RDATA]. Время ожидания физической готовности NAND по #text(font: "Consolas", size: 0.85em)[R/B\#] по-прежнему задаёт PHY.

=== Ожидание заголовка PHY

После принятия #text(font: "Consolas", size: 0.85em)[HDR\_IN] FIFO FSM ждёт #text(font: "Consolas", size: 0.85em)[HDR\_OUT] не более #text(font: "Consolas", size: 0.85em)[HDR\_OUT\_WAIT\_CYCLES\_G] фронтов #text(font: "Consolas", size: 0.85em)[clk\_i]. Счётчик начинается с нуля при записи заголовка; чтение #text(font: "Consolas", size: 0.85em)[HDR\_OUT] на предельном фронте имеет приоритет. Если заголовок не принят за этот срок, FSM возвращает `FSM_ERR_HDR_OUT_TIMEOUT_C` с исходным ID, закрывает открытую страницу и блокирует последующие запросы ошибкой `FSM_ERR_NEED_RESTART_C` до общего сброса FSM, PHY и связанных FIFO. Это относится и к внутреннему Read Status: результат Program или Erase неизвестен. Поздние ответы не используются; автоматического повтора нет.

При таймауте любой стартовой команды действует блокировка из раздела «Сброс». Интеграция задаёт предел по максимальной длительности полной транзакции PHY, включая её собственные таймауты, передачу данных и задержки FIFO между доменами, с запасом. Фиксированный параметр проекта Quartus служит для отдельного синтеза и не определяет безопасное значение для интеграции.

=== Проверка статуса NAND

Явный Read Status #text(font: "Consolas", size: 0.85em)[70h] возвращает исходный байт регистра как один байт данных и дублирует его в #text(font: "Consolas", size: 0.85em)[NAND\_SR]. При успешном ответе PHY значения #text(font: "Consolas", size: 0.85em)[RDY] и #text(font: "Consolas", size: 0.85em)[FAIL] передаются хосту как данные.

После успешного завершения PHY-транзакции Page Program или Block Erase FSM отправляет внутреннюю команду Read Status с тем же #text(font: "Consolas", size: 0.85em)[ID]. Ответ на исходный запрос формируется после получения одного байта статуса. При #text(font: "Consolas", size: 0.85em)[SR\[6\] = 0] FSM возвращает ошибку готовности. При #text(font: "Consolas", size: 0.85em)[SR\[6\] = 1] бит #text(font: "Consolas", size: 0.85em)[SR\[0\]] определяет результат: 0 — успех, 1 — NAND FAIL. Оригинальный байт #text(font: "Consolas", size: 0.85em)[SR] сохраняется в заголовке ответа. Если PHY сообщает таймаут при исполнении исходной операции, FSM переходит к публикации ошибки после вычитки данных. Если таймаут произошёл во время Read Status, FSM обрабатывает его так же.

== Ответ для Avalon-ST Master

#dozen_image("interface-master.svg", width: 100%, caption: [Интерфейс Avalon-ST Master])

=== WORD\_0 ответа

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Биты],
[Поле],
[Значение],
[#text(font: "Consolas", size: 0.85em)[\[7:0\]]],
[#text(font: "Consolas", size: 0.85em)[OPCODE]],
[Эхо кода операции],
[#text(font: "Consolas", size: 0.85em)[\[23:8\]]],
[#text(font: "Consolas", size: 0.85em)[ID]],
[Эхо идентификатора запроса],
[#text(font: "Consolas", size: 0.85em)[\[33:24\]]],
[#text(font: "Consolas", size: 0.85em)[LENGTH]],
[Фактическая длина публикуемых данных, 0 для ответа без нагрузки],
[#text(font: "Consolas", size: 0.85em)[\[41:34\]]],
[#text(font: "Consolas", size: 0.85em)[ERROR\_CODE]],
[0 при успехе, код из таблицы ошибок в остальных случаях],
[#text(font: "Consolas", size: 0.85em)[\[63:42\]]],
[#text(font: "Consolas", size: 0.85em)[RSV]],
[Нули],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== WORD\_1 ответа

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Биты],
[Поле],
[Значение],
[#text(font: "Consolas", size: 0.85em)[\[7:0\]]],
[#text(font: "Consolas", size: 0.85em)[RESULT]],
[`FSM_RESULT_SUCCESS_C` при успехе, `FSM_RESULT_ERROR_C` при ошибке FSM],
[#text(font: "Consolas", size: 0.85em)[\[15:8\]]],
[#text(font: "Consolas", size: 0.85em)[NAND\_SR]],
[Байт статуса при корректном ответе Read Status, иначе #text(font: "Consolas", size: 0.85em)[00h]],
[#text(font: "Consolas", size: 0.85em)[\[23:16\]]],
[#text(font: "Consolas", size: 0.85em)[FIRST\_MASK]],
[Побитная маска первого байта, #text(font: "Consolas", size: 0.85em)[FFh]],
[#text(font: "Consolas", size: 0.85em)[\[31:24\]]],
[#text(font: "Consolas", size: 0.85em)[LAST\_MASK]],
[Побитная маска последнего байта, #text(font: "Consolas", size: 0.85em)[FFh]],
[#text(font: "Consolas", size: 0.85em)[\[63:32\]]],
[#text(font: "Consolas", size: 0.85em)[RSV]],
[Нули],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== Публикация ответа

Для успешного чтения FSM записывает ровно #text(font: "Consolas", size: 0.85em)[words(LENGTH)] слов в #text(font: "Consolas", size: 0.85em)[RESP\_RDATA], затем публикует #text(font: "Consolas", size: 0.85em)[WORD\_0] и #text(font: "Consolas", size: 0.85em)[WORD\_1] в #text(font: "Consolas", size: 0.85em)[RESP\_HDR]. Для успеха без нагрузки FSM пишет только эти два слова. При ошибке FSM пишет оба слова только в #text(font: "Consolas", size: 0.85em)[RESP\_ERR].

=== Ошибки

#table(columns: (80mm, 20mm, 1fr), inset: 4pt, [Константа], [Значение], [Назначение], [`FSM_RESULT_SUCCESS_C`], [`00h`], [Успех], [`FSM_RESULT_ERROR_C`], [`03h`], [Ошибка FSM])

Предлагаемый префикс FSM в #text(font: "Consolas", size: 0.85em)[ERROR\_CODE\[7:6\]] — #text(font: "Consolas", size: 0.85em)[10b], шесть младших бит задают причину.

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (72mm, 15mm, 1fr), inset: 3pt,
[Константа],
[Код],
[Причина],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_PHY\_TIMEOUT\_C]],
[#text(font: "Consolas", size: 0.85em)[82h]],
[PHY сообщил о таймауте ожидания #text(font: "Consolas", size: 0.85em)[R/B\#] или ожидаемых фронтов #text(font: "Consolas", size: 0.85em)[DQS]],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NAND\_FAIL\_C]],
[#text(font: "Consolas", size: 0.85em)[83h]],
[NAND вернула #text(font: "Consolas", size: 0.85em)[FAIL = 1] при #text(font: "Consolas", size: 0.85em)[RDY = 1]],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_PHY\_CONTRACT\_C]],
[#text(font: "Consolas", size: 0.85em)[84h]],
[Недопустимый ответ PHY или истечение ожидания объявленного слова #text(font: "Consolas", size: 0.85em)[RDATA]],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NAND\_NOT\_RDY\_C]],
[#text(font: "Consolas", size: 0.85em)[85h]],
[NAND вернула #text(font: "Consolas", size: 0.85em)[RDY = 0] после завершения Program или Erase по мнению PHY],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NEED\_RESET\_C]],
[#text(font: "Consolas", size: 0.85em)[86h]],
[Для продолжения требуется успешная команда Reset],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NEED\_RESTART\_C]],
[#text(font: "Consolas", size: 0.85em)[87h]],
[Для продолжения требуется общий сброс FSM, PHY и FIFO],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NO\_OPEN\_PAGE\_C]],
[#text(font: "Consolas", size: 0.85em)[88h]],
[Для Change Read Column требуется открытая страница после Read],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_RSV\_C]],
[#text(font: "Consolas", size: 0.85em)[89h]],
[Ненулевое поле #text(font: "Consolas", size: 0.85em)[RSV] в запросе],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_ADDR\_C]],
[#text(font: "Consolas", size: 0.85em)[8Ah]],
[Адрес вне диапазона, недопустимый селектор или адрес не выровнен на начало блока для Erase],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_LEN\_C]],
[#text(font: "Consolas", size: 0.85em)[8Bh]],
[Недопустимая длина запроса],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_DATA\_C]],
[#text(font: "Consolas", size: 0.85em)[8Ch]],
[Недопустимые байты данных Set Features],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_DDR\_C]],
[#text(font: "Consolas", size: 0.85em)[8Dh]],
[Нечётный столбец или длина для Read, Page Program или Change Read Column в source-synchronous режиме],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_REQUEST\_OPCODE\_C]],
[`8Eh`],
[Зарезервирован для протокола; допустимость OPCODE проверяет Slave, FSM этот код не возвращает],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_HDR\_OUT\_TIMEOUT\_C]],
[#text(font: "Consolas", size: 0.85em)[8Fh]],
[Истекло ожидание заголовка #text(font: "Consolas", size: 0.85em)[HDR\_OUT] от PHY],
[#text(font: "Consolas", size: 0.8em)[FSM\_ERR\_NO\_OPEN\_PROGRAM\_C]],
[#text(font: "Consolas", size: 0.85em)[90h]],
[Для Change Write Column требуется открытая последовательность программирования],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

При отклонении FSM отдаёт два слова в #text(font: "Consolas", size: 0.85em)[RESP\_ERR] с исходными #text(font: "Consolas", size: 0.85em)[OPCODE] и #text(font: "Consolas", size: 0.85em)[ID], нулевой длиной ответа и #text(font: "Consolas", size: 0.85em)[NAND\_SR = 0]. Конвейер публикует результаты в порядке принятия запросов. Master сохраняет свой арбитраж между очередями, поэтому внешний порядок успехов и ошибок может отличаться. Отказ до обращения к PHY не изменяет открытую страницу, режим или состояние восстановления.

Приоритет отказов на этапе обмена: `FSM_ERR_NEED_RESTART_C`, затем `FSM_ERR_NEED_RESET_C` для запросов, отличных от Reset, затем ошибка проверки входных полей, затем `FSM_ERR_NO_OPEN_PAGE_C` и `FSM_ERR_REQUEST_DDR_C`. В статической проверке сначала проверяется #text(font: "Consolas", size: 0.85em)[RSV], затем общий предел длины, затем адрес и длина по команде. Reset с неверными параметрами тоже отклоняется и сохраняет блокировку.

После таймаута, о котором сообщил PHY, или #text(font: "Consolas", size: 0.85em)[RDY = 0] во внутреннем Read Status FSM завершает последующие запросы ошибкой `FSM_ERR_NEED_RESET_C` до успешного выполнения Reset. После ошибки контракта PHY или истечения ожидания #text(font: "Consolas", size: 0.85em)[HDR\_OUT] FSM завершает последующие запросы ошибкой `FSM_ERR_NEED_RESTART_C` до общего сброса. Это также относится к запросу, который был подготовлен параллельно с завершившейся ошибкой операцией. К моменту проверки состояния восстановления входной этап уже вычитал всю нагрузку Page Program, Change Write Column и Set Features, поэтому следующий запрос начинает чтение с границы своего пакета. Автоматического повтора Program и Erase нет. При #text(font: "Consolas", size: 0.85em)[FAIL = 1] и #text(font: "Consolas", size: 0.85em)[RDY = 1] следующий запрос может выполняться штатно.

== Параллельная работа и управление потоком

=== Обмен между автоматами

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Этап],
[Хранит],
[Действия],
[Приём и подготовка],
[Один следующий дескриптор и буфер нагрузки для PHY],
[Читает #text(font: "Consolas", size: 0.85em)[REQ\_HDR] и #text(font: "Consolas", size: 0.85em)[REQ\_WDATA], вычисляет адрес и формирует дескриптор и данные. Передаёт подготовленный запрос, когда этап PHY может его принять.],
[Обмен с PHY],
[Один выполняемый запрос и место для его результата],
[Учитывает состояние восстановления. Для выполняемой команды записывает #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] и #text(font: "Consolas", size: 0.85em)[HDR\_IN], принимает #text(font: "Consolas", size: 0.85em)[HDR\_OUT] и #text(font: "Consolas", size: 0.85em)[RDATA]. Для Program или Erase завершает также Read Status. Удерживает результат до освобождения этапа публикации.],
[Публикация],
[Один завершённый ответ и его нагрузку],
[Независимо записывает результат в очереди Master. Удерживает данные при #text(font: "Consolas", size: 0.85em)[full]. Освобождает место после записи последнего слова заголовка.],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

На этапах могут одновременно находиться три разных запроса. Например, пока PHY выполняет Page Program запроса B, FSM может готовить C и публиковать результат A. Следующий внешний запрос поступает в PHY после завершения предыдущего, включая чтение и обработку его статуса, если он предусмотрен. Такая последовательность сохраняет принадлежность #text(font: "Consolas", size: 0.85em)[SR] исходной операции без дополнительной адресации статуса.

Этапы работают по одному #text(font: "Consolas", size: 0.85em)[clk\_i] и передают запрос или результат на фронте с одновременными #text(font: "Consolas", size: 0.85em)[valid = 1] и #text(font: "Consolas", size: 0.85em)[ready = 1]. Отправитель удерживает передаваемые поля и #text(font: "Consolas", size: 0.85em)[valid] до этого фронта. После передачи дескриптора автомат обмена читает подготовленную нагрузку непосредственно из буфера приёма. Приём освобождает буфер после записи последнего слова в #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]. При ответе без обращения к PHY или при команде с пустым #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] место освобождается при передаче дескриптора. Пока место занято, новый заголовок ждёт во входной FIFO.

Два буфера для данных чтения позволяют одновременно заполнять результат текущего запроса и публиковать предыдущий. При передаче результата этап публикации получает номер заполненного буфера и заголовок. Этап обмена получает свободный буфер только после того, как публикация приняла текущий результат. Такой обмен не требует копирования всей нагрузки между этапами.

Если Master приостанавливает выдачу, публикация ждёт места в очередях ответа. Этап обмена сохраняет завершённый результат. Когда буфер приёма занят следующим запросом, FSM прекращает чтение входных очередей до освобождения места.

=== Графы переходов

Верхний модуль #text(font: "Consolas", size: 0.85em)[onfi\_fsm\_control] сохраняет внешние порты FIFO и соединяет три отдельные сущности: #text(font: "Consolas", size: 0.85em)[onfi\_intake] (приём запроса), #text(font: "Consolas", size: 0.85em)[onfi\_exchange] (обмен с PHY) и #text(font: "Consolas", size: 0.85em)[onfi\_publish] (публикация ответа). В каждой сущности два процесса: тактовый регистр состояния и данных, и комбинационная логика действий и следующего состояния. Комбинационная логика задаёт значения по умолчанию для всех своих выходов.

У каждого автомата свой регистр состояния. Если условие ни одного исходящего перехода не выполнено, автомат остаётся в текущем состоянии. При чтении и записи очередей счётчик слов изменяется только на фронте принятой передачи. Точка указывает начальное состояние после сброса.

==== Приём и подготовка

#block(breakable: false)[
#dozen_image("fsm-intake.svg", width: 70%, caption: [Схема состояний автомата приёма и подготовки запроса])

Цифры у стрелок обозначают условия переходов: 1 — чтение WORD_0; 2 — чтение WORD_1; 3 — запись разрешена; 4 — запись отклонена, есть данные; 5 — нет данных записи; 6 — чтение слова; 7 — последнее слово отброшено; 8 — запрос принят этапом обмена; 9 — есть ещё слова; 10 — последнее слово.
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_WORD\_0] автомат ждёт свободного буфера и запрашивает первое слово #text(font: "Consolas", size: 0.85em)[REQ\_HDR]. В состояниях #text(font: "Consolas", size: 0.85em)[CAPTURE\_\*] он принимает слова после обновления выхода FIFO. После чтения обоих слов проверяет заголовок, а при сборе нагрузки применяет маски и проверяет данные Set Features. В #text(font: "Consolas", size: 0.85em)[DISCARD\_WRITE\_DATA] вычитывает #text(font: "Consolas", size: 0.85em)[words(LENGTH)] слов записи с отклонённым заголовком. В #text(font: "Consolas", size: 0.85em)[REQUEST\_READY] передаёт дескриптор и нагрузку либо код ошибки. После передачи дескриптора разрешение на чтение следующего #text(font: "Consolas", size: 0.85em)[WORD\_0] зависит от освобождения буфера нагрузки.

==== Обмен с PHY

#block(breakable: false)[
#dozen_image("fsm-exchange.svg", width: 85%, caption: [Схема состояний автомата обмена с PHY])

Цифры у стрелок обозначают условия переходов: 1 — стартовый Reset; 2 — дескриптор отправлен; 3 — чтение HDR_OUT; 4 — таймаут HDR_OUT; 5 — запрос без нагрузки; 6 — запрос с нагрузкой; 7 — отказ; 8 — нагрузка отправлена; 9 — результат принят; 10 — данных нет; 11 — есть данные; 12 — Parameter Page или Read Status; 13 — старт завершён; 14 — результат готов; 15 — ошибка запуска; 16 — таймаут RDATA; 17 — чтение RDATA; 18 — последнее слово; 19 — есть ещё слова.
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_REQUEST] автомат проверяет состояние восстановления, результат проверки входных полей, наличие открытой страницы и ограничения режима перед отправкой запроса в PHY. В #text(font: "Consolas", size: 0.85em)[SEND\_PAYLOAD] и #text(font: "Consolas", size: 0.85em)[SEND\_HEADER] он по порядку записывает нагрузку и дескриптор. В #text(font: "Consolas", size: 0.85em)[WAIT\_COMPLETION] ожидает заголовок с ограничением времени, сохраняет результат его проверки и #text(font: "Consolas", size: 0.85em)[BYTE\_CNT]. В #text(font: "Consolas", size: 0.85em)[READ\_RESULT\_DATA] вычитывает объявленные слова и контролирует паузу после заголовка и между словами. При корректном заголовке сохраняет полезные данные. При таймауте NAND или нарушении контракта отбрасывает вычитанные слова. При истечении предела ожидания в #text(font: "Consolas", size: 0.85em)[RDATA] сбрасывает признак открытой страницы, устанавливает блокировку до общего сброса и передаёт ошибку на публикацию.

В #text(font: "Consolas", size: 0.85em)[FINISH\_COMMAND] после успешного ответа на исходный Program или Erase автомат отправляет внутренний Read Status с тем же #text(font: "Consolas", size: 0.85em)[ID] и пустым #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]. Он сохраняет исходные поля запроса и признак фазы Read Status. После ответа на Read Status проверяет регистр NAND и формирует один результат для исходного запроса. При таймауте, о котором сообщил PHY, или ошибке контракта формирует ошибку после вычитки объявленных данных и обновляет состояние восстановления. Если истекает ожидание #text(font: "Consolas", size: 0.85em)[HDR\_OUT], автомат формирует ошибку без вычитки данных, поскольку их число неизвестно. Успешная команда Reset от хоста снимает блокировку, требующую Reset. После ошибки контракта блокировка сохраняется до общего сброса.

==== Публикация ответа

#block(breakable: false)[
#dozen_image("fsm-publish.svg", width: 45%, caption: [Схема состояний автомата публикации ответа])

Цифры у стрелок обозначают условия переходов: 1 — успех с данными; 2 — без данных или ошибка; 3 — данные записаны; 4 — WORD_0 записано; 5 — WORD_1 записано.
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_RESULT] автомат запоминает выбранную очередь заголовка, #text(font: "Consolas", size: 0.85em)[RESP\_HDR] при успехе или #text(font: "Consolas", size: 0.85em)[RESP\_ERR] при ошибке. В #text(font: "Consolas", size: 0.85em)[WRITE\_DATA] пишет нагрузку только в #text(font: "Consolas", size: 0.85em)[RESP\_RDATA]. В #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_0] и #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_1] пишет оба слова подряд в выбранную очередь. При #text(font: "Consolas", size: 0.85em)[full] удерживает слово и позицию. Передача ответа заканчивается после принятия #text(font: "Consolas", size: 0.85em)[WORD\_1] очередью. С этого момента автомат может принять очередной результат.

== Сброс

При общем сбросе FSM снимает запросы чтения и записи, очищает счётчики, буферы этапов и состояние восстановления. Интеграция одновременно сбрасывает связанные FIFO, PHY, Slave и Master. Прерванные транзакции отбрасываются. Интеграция обеспечивает безопасное снятие сброса в каждом домене. При передаче стартового Reset PHY должен выдержать #text(font: "Consolas", size: 0.85em)[tCS] от спада #text(font: "Consolas", size: 0.85em)[CE\#] до фронта #text(font: "Consolas", size: 0.85em)[WE\#].

После снятия #text(font: "Consolas", size: 0.85em)[rst\_ni] FSM записывает в #text(font: "Consolas", size: 0.85em)[HDR\_IN] внутренний Reset #text(font: "Consolas", size: 0.85em)[FFh] с #text(font: "Consolas", size: 0.85em)[ID = 0000h] и ожидает корректное завершение без данных. При выключенном чтении Parameter Page FSM сразу после успешного Reset начинает принимать запросы с фиксированной геометрией. При включённом чтении FSM отправляет Read Parameter Page ECh с тем же ID и длиной 768 байт и ждёт выбора корректной копии. Ответы на эти внутренние команды в Avalon-ST не формируются.

При ошибке стартового Reset или включённого чтения Parameter Page запросы остаются во входных FIFO до общего сброса. Для каждой внутренней команды действуют настроенные пределы ожидания заголовка и данных. Время ожидания готовности NAND задаёт PHY. Хосту доступен ID 0000h после инициализации. Generic управляет только стартовым чтением.

== Проверочный пример Page Program <page-program>

Для примера взята страница 2048 байт и адрес из двух байтов COLUMN и трёх байтов ROW. Запрос #text(font: "Consolas", size: 0.85em)[ADDRESS = 00012345h], #text(font: "Consolas", size: 0.85em)[LENGTH = 5], #text(font: "Consolas", size: 0.85em)[ID = 1234h], #text(font: "Consolas", size: 0.85em)[FIRST\_MASK = FFh], #text(font: "Consolas", size: 0.85em)[LAST\_MASK = FFh] даёт #text(font: "Consolas", size: 0.85em)[column = 0345h] и #text(font: "Consolas", size: 0.85em)[row = 24h]. Ниже показана упаковка данных #text(font: "Consolas", size: 0.85em)[11h 22h 33h 44h 55h].

В #text(font: "Consolas", size: 0.85em)[WORD\_1] маски #text(font: "Consolas", size: 0.85em)[FIRST\_MASK] и #text(font: "Consolas", size: 0.85em)[LAST\_MASK] занимают по 8 бит, вместе 16 бит. В этом примере #text(font: "Consolas", size: 0.85em)[FFh] разрешает все биты первого и последнего байтов. Длина нагрузки #text(font: "Consolas", size: 0.85em)[LENGTH = 5] соответствует одному слову из пяти полезных байтов. Стенд подаёт #text(font: "Consolas", size: 0.85em)[AAh] в трёх старших байтах этого слова и проверяет, что FSM обнуляет их перед передачей в PHY.

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (0.9fr, 1.8fr, 1.3fr,), inset: 4pt,
table.header([FIFO], [Слово], [Содержимое]),
[#text(font: "Consolas", size: 0.85em)[REQ\_WDATA]],
[#text(font: "Consolas", size: 0.85em)[AAAAAA5544332211h]],
[Пять байтов записи и три байта заполнения],
[#text(font: "Consolas", size: 0.85em)[REQ\_HDR]],
[#text(font: "Consolas", size: 0.85em)[0000000005123480h]],
[#text(font: "Consolas", size: 0.85em)[WORD\_0] запроса],
[#text(font: "Consolas", size: 0.85em)[REQ\_HDR]],
[#text(font: "Consolas", size: 0.85em)[FFFF000000012345h]],
[#text(font: "Consolas", size: 0.85em)[WORD\_1] запроса],
[#text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]],
[#text(font: "Consolas", size: 0.85em)[0000005544332211h]],
[Пять байтов записи],
[#text(font: "Consolas", size: 0.85em)[HDR\_IN]],
[#text(font: "Consolas", size: 0.85em)[00000000000048068A000A6510801234h]],
[Page Program #text(font: "Consolas", size: 0.85em)[80h/10h]],
[#text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
[#text(font: "Consolas", size: 0.85em)[0000000000001234h]],
[Program завершён на уровне PHY],
[#text(font: "Consolas", size: 0.85em)[HDR\_IN]],
[#text(font: "Consolas", size: 0.85em)[00000000000000000000020000701234h]],
[Read Status #text(font: "Consolas", size: 0.85em)[70h]],
[#text(font: "Consolas", size: 0.85em)[RDATA]],
[#text(font: "Consolas", size: 0.85em)[0000000000000040h]],
[#text(font: "Consolas", size: 0.85em)[RDY = 1], #text(font: "Consolas", size: 0.85em)[FAIL = 0]],
[#text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
[#text(font: "Consolas", size: 0.85em)[0000000000021234h]],
[В #text(font: "Consolas", size: 0.85em)[RDATA] один байт статуса],
[#text(font: "Consolas", size: 0.85em)[RESP\_HDR]],
[#text(font: "Consolas", size: 0.85em)[0000000000123480h]],
[#text(font: "Consolas", size: 0.85em)[WORD\_0] ответа без нагрузки],
[#text(font: "Consolas", size: 0.85em)[RESP\_HDR]],
[#text(font: "Consolas", size: 0.85em)[00000000FFFF4000h]],
[#text(font: "Consolas", size: 0.85em)[WORD\_1] ответа с байтом статуса],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

== Проверка в симуляторе

Запустите #text(font: "Consolas", size: 0.85em)[bash fpga-onfi-controller/fsm-control/test/run.sh] из корня репозитория. Скрипт компилирует файлы из #text(font: "Consolas", size: 0.85em)[onfi\_fsm\_control.qsf] и выполняет базовые тесты и проверку 48-битной адресации и границ LUN с GHDL и #text(font: "Consolas", size: 0.85em)[--std=08 -fsynopsys].

В стенде #text(font: "Consolas", size: 0.85em)[tb\_onfi\_fsm\_control] пятибитный вектор #text(font: "Consolas", size: 0.85em)[writes\_s] показывает, в какую из пяти выходных очередей FSM записывает слово. Число полезных байтов в проверочном примере задано полем #text(font: "Consolas", size: 0.85em)[LENGTH].

== Компиляция и синтез

Для отдельной компиляции модуля Quartus использует виртуальные выводы на шинах FIFO. Это позволяет проверить модуль, когда его входы и выходы превышают число доступных физических выводов ПЛИС. При сборке контроллера эти шины соединяют блоки внутри ПЛИС.

На рисунке показан результат полной компиляции модуля в Quartus. Статус Successful означает, что компиляция завершилась успешно.

#dozen_image("quartus-compilation.png", width: 100%, caption: [Результат компиляции в Quartus])

#pagebreak()
== Временные диаграммы

Временная диаграмма показывает, как меняются сигналы во время симуляции. Читайте её слева направо. По горизонтали отложено время в наносекундах. Высокий уровень соответствует `1`, низкий — `0`. У сигналов с суффиксом `_N`, например `RESET_N` и `RE_N`, активен низкий уровень.

Шина объединяет несколько битов. Значения на шинах показаны в шестнадцатеричном виде без суффикса `h`. Символ `X` означает неизвестное значение. Когда передатчик отпускает шину `DQ`, она переходит в состояние `Z`, которое показано одиночной линией. Для FIFO, очереди слов, передача происходит на восходящем фронте такта с `WRITE = 1` или `READ = 1`. В Avalon-ST слово принято на восходящем фронте при одновременных `VALID = 1` и `READY = 1`. `SOP` отмечает первое слово пакета, `EOP` — последнее. Значение может оставаться на шине после передачи, поэтому считайте операции по управляющим сигналам.

Кадры экспортированы из ModelSim 2020.1 по сохранённым трассам. Стенд `tb_onfi_fsm_control` подаёт контролируемые ответы PHY, в том числе ошибочные. Стенд `tb_onfi_parameter_page` проверяет выбор копии Parameter Page. Стенд `tb_fsm_phy_pins` включает RTL PHY и подаёт заранее заданные сигналы на его выводы. Модель памяти NAND в этом стенде не используется.

#let timing_diagram(file, caption, notes) = block(breakable: false, above: 10pt, below: 12pt)[
  #dozen_image(file, width: 100%, caption: caption)
  #par(first-line-indent: 0pt)[#notes]
]

#timing_diagram("timing/01-startup.png", [Запуск FSM и разрешение приёма запросов], [Начните с подъёма `RESET_N`. Запрос хоста уже лежит в FIFO (`HOST_FIFO_EMPTY = 0`), однако `HOST_FIFO_READ` остаётся нулём. Когда очередь в сторону PHY освобождается, импульс `PHY_HDR_WRITE` передаёт внутренний Reset `FFh`. После чтения его ответа FSM передаёт Read Parameter Page `ECh` и вычитывает данные. Только после проверки страницы около 2405 нс поднимается `STARTUP_DONE`, а FSM начинает читать запрос хоста.])

#timing_diagram("timing/02-page-program.png", [Пять байтов записи и внутреннее чтение статуса], [Найдите запрос с ID `1234h`. Пока `PAYLOAD_FULL = 1`, импульса записи нагрузки нет. Затем `PAYLOAD_WRITE` передаёт `0000005544332211h` — пять полезных байтов с нулевым заполнением. Следующий импульс `PHY_HDR_WRITE` передаёт дескриптор `80h/10h`. После завершения записи FSM отправляет `70h` с тем же ID, читает статус и публикует два слова ответа. Во втором слове `00000000FFFF4000h` байт статуса равен `40h`.])

#timing_diagram("timing/03-read-flow.png", [Чтение двух запросов при заполненной очереди ответа], [Сначала PHY возвращает данные запроса `ABCDh`, но заполненная очередь удерживает их в FSM (`RESP_DATA_FULL = 1`). За время паузы PHY принимает и завершает следующий запрос `4567h`. После освобождения места FSM записывает данные первого запроса. Для каждого ответа импульсы `RESP_DATA_WRITE` идут перед `RESP_HDR_WRITE`, поэтому Master получает заголовок после записи всей соответствующей нагрузки.])

#timing_diagram("timing/04a-data-timeout.png", [Таймаут данных после частичного ответа PHY], [Для ID `0002h` PHY объявляет 9 байтов, то есть два слова FIFO, но передаёт только одно. После импульса `PHY_DATA_READ` очередь остаётся пустой. Счётчик `RDATA_WAIT_COUNT` отсчитывает паузу в четыре такта, заданную в стенде. Частичный результат не публикуется. После освобождения очереди ошибок появляется `ERR_FIFO_WRITE`, а первое слово `0000021000000200h` кодирует ошибку `FSM_ERR_PHY_CONTRACT_C` для исходного ID.])

#timing_diagram("timing/04b-header-timeout.png", [Таймаут заголовка и восстановление после общего сброса], [В начале кадра для ID `0354h` PHY успевает вернуть заголовок на последнем разрешённом такте. Для следующего запроса `0355h` очередь `PHY_HDR_OUT` остаётся пустой, и FSM выдаёт `FSM_ERR_HDR_OUT_TIMEOUT_C`. Запрос `0356h` получает `FSM_ERR_NEED_RESTART_C` без импульса записи нового дескриптора в PHY. После общего сброса повторяется стартовая инициализация. Когда `STARTUP_DONE` снова поднимается, запрос `0357h` выполняется успешно.])

#timing_diagram("timing/05-parameter-page.png", [Выбор исправной копии Parameter Page], [После `START` стенд подаёт три копии страницы. Каждый импульс `DONE` отмечает завершение проверки одной копии. Около 8585 нс первая копия отклоняется (`VALID = 0`). Около 9225 нс вторая проходит проверку и задаёт `PAGE_BYTES = 4000h`, то есть 16 384 байта. Импульс `DONE` для третьей копии не меняет выбранную геометрию.])

#timing_diagram("timing/06-avalon-backpressure.png", [Удержание первого слова ответа Avalon-ST], [При `VALID = 1` и `READY = 0` Master удерживает первое слово `0000000000010180h` и признак `SOP = 1`. Приём происходит на первом восходящем фронте `MASTER_CLK`, на котором оба сигнала равны единице. Второе слово содержит статус `E0h` и передаётся с `EOP = 1`.])

#timing_diagram("timing/07a-async-read.png", [Асинхронное чтение с реальным PHY], [Для запроса `0102h` PHY отправляет `00h`, адрес и подтверждение `30h`. Уровень `CLE = 1` отмечает команду на `DQ`, а `ALE = 1` — байты адреса. После подтверждения стенд опускает `RB_N`, обозначая занятость, и поднимает его при готовности. Затем низкие импульсы `RE_N` задают моменты выдачи байтов на `DQ`. На Avalon-ST девять байтов появляются в двух словах `EFCDAB8967452381h` и `000000000000005Ah`. Первый байт каждого слова находится справа, в младших разрядах.])

#timing_diagram("timing/07b-async-bytes.png", [Девять байтов на DQ при асинхронном чтении], [На увеличенном участке виден один байт на каждый низкий импульс `RE_N`. Читайте байты слева направо — от `81h` до `5Ah`. Между импульсами стенд отпускает шину, что соответствует состоянию `Z`.])

#timing_diagram("timing/08-sync-switch.png", [Переход в синхронный режим и Get Features], [Хост отправляет Set Features `EFh` с ID `0103h` и параметром `15h`. FSM поднимает `SYNC_MODE` после успешного ответа PHY. Следующий запрос Get Features `EEh` с ID `0104h` выполняется в синхронном режиме. Стенд подаёт на `DQ` четыре заданных байта `3Ch`, `A5h`, `00h`, `7Eh`. Master выдаёт их упакованными в слово `000000007E00A53Ch`.])

#timing_diagram("timing/08b-sync-bytes.png", [Четыре байта Get Features на DQ в синхронном режиме], [На этом участке верхняя линия показывает такт PHY. Каждый байт на `DQ` удерживается один полный период. Это соответствует режиму Repeat Bytes, в котором два полутакта относятся к одному логическому байту.])


#pagebreak()
== Заключение

В рамках проекта разработан модуль ONFI FSM and Control: созданы автоматы приёма запросов, обмена с PHY и публикации ответов, а также проверочные стенды. Подготовлены структурная схема, схемы состояний и временные диаграммы. На рисунке в разделе «Компиляция и синтез» показан успешный результат компиляции модуля в Quartus.
