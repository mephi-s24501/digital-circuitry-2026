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
[Код длины данных операции (см. раздел 1.5)],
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

=== Данные записи и условия приёма <request-checks>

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

*Приём записи.* При допустимом заголовке FSM переносит данные из `REQ_WDATA` в буфер `write_buffer_r` в ПЛИС. Если байты Set Features после применения масок не совпадают с образцом из раздела «Команды», FSM фиксирует `FSM_ERR_REQUEST_DATA_C`.

*Отказ по заголовку записи.* FSM вычитывает из `REQ_WDATA` и отбрасывает ровно `words(LENGTH)` слов по исходной длине, даже если она недопустима. FSM не записывает их в `write_buffer_r` и не передаёт в PHY ни данные, ни дескриптор.

*Ответ при отказе.* Заголовок ответа содержит `RESULT = FSM_RESULT_ERROR_C` и код причины в поле `ERROR_CODE` (см. раздел «Ошибки»). Нагрузки в ответе нет.

#pagebreak(weak: true)
=== Команды

Поле `OPCODE` содержит однобайтовый код команды. Поле `ADDRESS` задаёт место в памяти или выбирает набор настроек. `LENGTH` задаёт число байтов.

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
  [`85h`], [Change Write Column], [Задаёт новую позицию записи в уже начатой операции программирования.], [Смещение в странице. От 1 байта до её конца.], [Вход — `LENGTH` байт. FSM отклоняет запрос и отбрасывает данные.],
  [`EFh`], [Set Features], [Задаёт режим обмена с NAND. В проекте переключает интерфейс в синхронный режим 5.], [`ADDRESS = 01h`. Длина 4 байта.], [Вход — `15h 00h 00h 00h`.],
  [`EEh`], [Get Features], [Читает настройки интерфейса NAND, чтобы хост мог проверить выбранный режим.], [`ADDRESS = 01h`. Длина 4 байта.], [Выход — 4 байта.],
)
]
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

#block(breakable: false)[
  *Page Program* (`80h`) принимает любые байты. Второй код операции, Program Execute (`10h`), запускает запись в NAND после передачи данных в той же транзакции.

  *Change Write Column* (`85h`) требует незавершённого программирования. Поэтому даже при допустимых параметрах FSM возвращает `FSM_ERR_NO_OPEN_PROGRAM_C`.

  *Read* при успехе устанавливает признак открытой страницы.

  *Change Read Column* требует этого признака и сохраняет его при успехе. FSM снимает признак при сбросе, после выполнения другой команды или при ошибке PHY, требующей восстановления.
]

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

#let fields(widths, ..cells) = block(breakable: false, width: 100%, above: 8pt, below: 8pt)[
  #set par(first-line-indent: 0pt, leading: 0.4em, justify: false)
  #set text(size: 10pt)
  #table(
    columns: widths,
    align: left + horizon,
    stroke: 0.55pt,
    inset: (x: 4pt, y: 3.5pt),
    fill: (_, y) => if y == 0 { rgb("e8edf2") },
    ..cells,
  )
]

FSM обновляет режим после успешного ответа PHY.

#fields((1fr, 1.65fr),
  table.header([*Режим проекта*], [*Условие перехода*]),
  [0, асинхронный], [Общий сброс или Reset (`FFh`) #link("https://raw.githubusercontent.com/mephi-s24501/digital-circuitry-2026/b38544b42c696151c5a8ef93f8b3fdc8ff9c53c7/docs/specifications/onfi_2_0_gold.pdf#page=136")[\[1, с. 131\]]],
  [5, синхронный], [Set Features (`EFh`), адрес `01h`, данные `15h 00h 00h 00h`],
)

*Проверка в режиме 5.* Перед выдачей запроса в PHY FSM проверяет чётность `LENGTH` и смещения. Для Read и Page Program смещение задаёт `COLUMN`, для Change Read Column его задаёт `ADDRESS`. При нечётной длине или смещении FSM возвращает `FSM_ERR_REQUEST_DDR_C` без обращения к PHY.

*Маски записи.* В обоих режимах `FIRST_MASK` действует на первый байт данных, а `LAST_MASK` на последний. Нулевой бит маски обнуляет соответствующий бит данных. При `LENGTH = 1` обе маски действуют на один байт.

#pagebreak(weak: true)
== Параметры и преобразование адреса

#block(breakable: false, width: 100%)[
  #set par(first-line-indent: 0pt, leading: 0.36em, justify: false)
  #set text(size: 9.5pt)
  #table(
    columns: (1.11fr, 0.96fr, 1.33fr),
    inset: (x: 4pt, y: 3.5pt),
    align: left + horizon,
    stroke: 0.55pt,
    fill: (_, y) => if y == 0 { rgb("e8edf2") },
    table.header([*Generic*], [*Допустимое значение*], [*Назначение*]),
    [#text(font: "Consolas", size: 0.85em)[ENABLE\_READ\_PARAM\_PAGE\_G]],
    [true по умолчанию],
    [При true FSM определяет геометрию через Parameter Page после Reset],
    [#text(font: "Consolas", size: 0.85em)[PAGE\_DATA\_BYTES\_G], #text(font: "Consolas", size: 0.85em)[PAGES\_PER\_BLOCK\_G], #text(font: "Consolas", size: 0.85em)[BLOCKS\_PER\_LUN\_G], #text(font: "Consolas", size: 0.85em)[COL\_CYCLES\_G], #text(font: "Consolas", size: 0.85em)[ROW\_CYCLES\_G]],
    [задаются при подключении],
    [Фиксированный профиль текущей NAND при ENABLE\_READ\_PARAM\_PAGE\_G = false],
    [#text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G]],
    [768…1024, задаётся при подключении],
    [Максимальная нагрузка запроса или ответа],
    [#text(font: "Consolas", size: 0.85em)[HDR\_OUT\_WAIT\_CYCLES\_G]],
    [Положительное, задаёт интеграция],
    [Предельное число тактов #text(font: "Consolas", size: 0.85em)[clk\_i] ожидания #text(font: "Consolas", size: 0.85em)[HDR\_OUT] после записи #text(font: "Consolas", size: 0.85em)[HDR\_IN]],
    [#text(font: "Consolas", size: 0.85em)[RDATA\_WAIT\_CYCLES\_G]],
    [Положительное, задаёт интеграция],
    [Предельное число подряд идущих тактов #text(font: "Consolas", size: 0.85em)[clk\_i] без принятого слова #text(font: "Consolas", size: 0.85em)[RDATA] при ожидании данных по полученному #text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
  )
]

*Кодирование длины.* Значения `LENGTH` от 1 до 1023 задают число байтов. Код `0` означает 1024 байта для команд с данными и 0 байтов для Reset, Block Erase и ответов без данных.

*Структура каждой копии Parameter Page* (256 байт) #link("https://raw.githubusercontent.com/mephi-s24501/digital-circuitry-2026/b38544b42c696151c5a8ef93f8b3fdc8ff9c53c7/docs/specifications/onfi_2_0_gold.pdf#page=110")[\[1, с. 105\]]

#fields((1.6fr, 1fr),
  table.header([*Байты 0–253*], [*Байты 254–255*]),
  [Данные Parameter Page], [CRC-16 по байтам 0–253],
)

FSM проверяет сигнатуру `ONFI` и CRC-16 всех трёх копий. Начальное значение CRC равно `4F4Eh`, полином равен `8005h`. FSM сохраняет параметры первой копии с верной сигнатурой, контрольной суммой и допустимой геометрией. Первым поступает младший байт числа.

#fields((0.79fr, 1.12fr, 2.25fr),
  table.header([*Байты копии*], [*Поле*], [*Допустимые значения*]),
  [80–83], [Байтов в странице], [Степень двойки от 512 до 65 536],
  [92–95], [Страниц в блоке], [Степень двойки от 32],
  [96–99], [Блоков в LUN], [Больше нуля],
  [100], [Число LUN], [От 1 до 255. Используется LUN 0],
  [101], [Адресные циклы], [Биты 7…4 для COLUMN (2–4), биты 3…0 для ROW (1–4)],
)

Число страниц LUN равно произведению числа блоков и числа страниц в блоке. При чтении слов 13–28 каждой копии FSM вычисляет его сдвигами. Отсчёт слов начинается с нуля. Для фиксированной геометрии это произведение известно при синтезе.

=== Преобразование линейного адреса в адрес NAND

Для страницы размером $2^k$ байтов младшие `k` бит адреса задают смещение `COLUMN`, остальные биты задают номер страницы `ROW`. До приёма первого слова автомат готовит величину сдвига и маски страницы и блока.

#fields((1.02fr, 1.51fr, 1.65fr),
  table.header([*Величина*], [*Вычисление*], [*Пример для страницы 2048 байт*]),
  [Номер страницы], [`ADDRESS >> k`], [`12345h >> 11 = 24h`],
  [Смещение], [`ADDRESS AND (размер страницы − 1)`], [`12345h AND 07FFh = 0345h`],
)

При четырёх циклах ROW в LUN помещается до $2^32$ страниц. Их число занимает 33 бита. Предел адресации равен $2^48$ байт. Проверка адреса и длины описана в разделе #ref(<request-checks>, supplement: none).

#fields((1.36fr, 1.63fr, 1.82fr),
  table.header([*Команда*], [*Поле `ADDRESS`*], [*Байты `ADDR` в порядке передачи*]),
  [Read, Page Program], [Смещение от начала основной области LUN], [`COLUMN`, затем `ROW`],
  [Block Erase], [Адрес начала блока], [Только `ROW` первой страницы блока],
  [Change Read Column], [Смещение в открытой странице], [Только `COLUMN`],
  [Read ID, Set Features, Get Features], [Селектор], [Один байт селектора],
)

Число байтов `COLUMN` и `ROW` задают `COL_CYCLES` и `ROW_CYCLES` соответственно. Каждое поле начинается с младшего байта. Первый байт адреса занимает биты `ADDR[7:0]`.

*#link(<page-program>)[Пример Page Program].* При размере страницы 2048 байт адресу `00012345h` соответствуют `COLUMN = 0345h` и `ROW = 000024h`. Данные записи передаются отдельно в `PAYLOAD_IN`.

#fields((1.5fr, 1fr, 1fr, 1fr, 1fr, 1fr),
  table.header([*Биты `ADDR`*], [*`[7:0]`*], [*`[15:8]`*], [*`[23:16]`*], [*`[31:24]`*], [*`[39:32]`*]),
  [Поле], [`COLUMN`], [`COLUMN`], [`ROW`], [`ROW`], [`ROW`],
  [Значение], [`45h`], [`03h`], [`24h`], [`00h`], [`00h`],
)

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

#block(breakable: false)[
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
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

Для многоразрядных COLUMN и ROW младший байт идёт первым. В поле #text(font: "Consolas", size: 0.85em)[ADDR] помещается до восьми адресных байтов, остальные байты поля равны нулю. В #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] идут только данные записи. В последнем слове используются младшие байты, старшие заполняются нулями. PHY сам выдаёт команды и обрабатывает Repeat Bytes. Для Read Parameter Page (`ECh`) FSM задаёт #text(font: "Consolas", size: 0.85em)[COL\_CNT = 0] и #text(font: "Consolas", size: 0.85em)[ROW\_CNT = 0] и оставляет #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] пустым. PHY передаёт команду в NAND, выполняет адресный цикл с байтом #text(font: "Consolas", size: 0.85em)[00h] по рисунку 49 #link("https://raw.githubusercontent.com/mephi-s24501/digital-circuitry-2026/b38544b42c696151c5a8ef93f8b3fdc8ff9c53c7/docs/specifications/onfi_2_0_gold.pdf#page=98")[\[1, с. 93\]] и ждёт готовности NAND.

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
[Код длины данных ответа (см. раздел 1.5). Без данных код равен 0],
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

Модуль `onfi_fsm_control` соединяет три автомата. `onfi_intake` принимает запрос, `onfi_exchange` управляет обменом с PHY, а `onfi_publish` передаёт ответ. У каждого автомата свой регистр состояния. Переходы происходят по восходящему фронту `clk_i`.

Точка на графе обозначает состояние после сброса. Стрелка без подписи задаёт безусловный переход. Если ни одно условие не выполнено, автомат сохраняет состояние. При остановке очереди автомат сохраняет текущую позицию.

*Согласование приёма и обмена с PHY*

Готовый дескриптор остаётся в `onfi_intake`, пока `onfi_exchange` занят. На фронте при `request_valid_s = 1` и `request_ready_s = 1` этап обмена принимает дескриптор. Если нужны данные записи, он получает доступ к буферу нагрузки.

#fields((1fr, 1.46fr, 2.06fr),
  table.header([*Событие*], [*Условие*], [*Что меняется*]),
  [Чтение заголовка], [Инициализация завершена, буфер свободен, в FIFO есть слово], [Приём запрашивает первое слово. Второе слово читается, когда оно доступно.],
  [Передача запроса], [Оба этапа готовы], [Обмен сохраняет дескриптор. Для записи с данными приём блокирует повторное использование буфера.],
  [Ожидание места], [Очередь `PAYLOAD_IN` заполнена], [Обмен удерживает адрес текущего слова. Дескриптор в PHY ещё не отправлен.],
  [Освобождение буфера], [Принято последнее слово нагрузки], [Приём может начать следующий запрос. Обмен передаёт заголовок текущей команды.],
)

*Пример обмена для Page Program*

В симуляции запроса `ID = 1234h` такт длится 10 нс. Таблица показывает фронты, на которых FIFO и автомат принимают данные или меняют состояние.

#fields((0.95fr, 3.6fr),
  table.header([*Фронт, нс*], [*Событие*]),
  [2415 и 2435], [FIFO принимает два запроса чтения заголовка.],
  [2445], [Автомат сохраняет адрес, ROW, COLUMN и маски.],
  [2455], [Завершается проверка заголовка и подготовка дескриптора.],
  [2465], [Автомат разрешает чтение нагрузки.],
  [2475 и 2485], [FIFO выдаёт слово. На следующем фронте автомат записывает пять полезных байтов в буфер.],
  [2535], [После снятия `PAYLOAD_FULL` очередь PHY принимает слово данных.],
  [2575], [Очередь `HDR_IN` принимает дескриптор Page Program.],
)

#pagebreak(weak: true)
==== Приём и подготовка

#dozen_image("fsm-intake.svg", width: 100%, caption: [Переходы автомата приёма запроса])

После `STARTUP_DONE` автомат читает заголовок, если буфер записи свободен. Захват второго слова и подготовка запроса занимают три такта.

#fields((1fr, 2.34fr),
  table.header([*Состояние*], [*Действие на такте*]),
  [`CAPTURE_WORD_1`], [Фиксирует адрес, ROW, COLUMN и обе маски данных.],
  [`CHECK_REQUEST`], [Проверяет поля запроса и параллельно формирует дескриптор PHY.],
  [`DISPATCH_REQUEST`], [Выбирает приём данных, их отбрасывание или передачу запроса без данных записи.],
)

Для разрешённой записи автомат применяет маски к каждому слову. Для Set Features он проверяет четыре младших байта после маскирования. При ошибке заголовка записи автомат вычитывает всю объявленную нагрузку. В `REQUEST_READY` он удерживает запрос и результат проверки до подтверждения от `onfi_exchange`.

==== Обмен с PHY

#block(breakable: false)[
#dozen_image("fsm-exchange.svg", width: 85%, caption: [Схема состояний автомата обмена с PHY])

Цифры у стрелок обозначают условия переходов: 1 — стартовый Reset; 2 — дескриптор отправлен; 3 — чтение HDR_OUT; 4 — таймаут HDR_OUT; 5 — запрос без нагрузки; 6 — запрос с нагрузкой; 7 — отказ; 8 — нагрузка отправлена; 9 — результат принят; 10 — данных нет; 11 — есть данные; 12 — Parameter Page или Read Status; 13 — старт завершён; 14 — результат готов; 15 — ошибка запуска; 16 — таймаут RDATA; 17 — чтение RDATA; 18 — последнее слово; 19 — есть ещё слова.
]

В `WAIT_REQUEST` автомат проверяет запрос, состояние восстановления, открытую страницу и режим передачи. Для записи он передаёт данные перед дескриптором. В `WAIT_COMPLETION` автомат ждёт заголовок PHY, в `CAPTURE_COMPLETION` проверяет его и сохраняет число слов. В `READ_RESULT_DATA` он контролирует паузы между словами.

После успешного завершения Page Program или Block Erase автомат в `FINISH_COMMAND` запускает Read Status с исходным `ID`. Хост получает один ответ с учётом статуса NAND. При ошибке заголовка PHY автомат вычитывает объявленные слова. При таймауте заголовка число слов неизвестно, поэтому чтение не начинается.

Таймаут NAND требует команды Reset от хоста. При нарушении контракта PHY, таймауте заголовка или данных запросы блокируются до общего сброса.

==== Публикация ответа

#block(breakable: false)[
#dozen_image("fsm-publish.svg", width: 36%, caption: [Схема состояний автомата публикации ответа])

Цифры у стрелок обозначают условия переходов: 1 — успех с данными; 2 — без данных или ошибка; 3 — данные записаны; 4 — WORD_0 записано; 5 — WORD_1 записано.
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_RESULT] автомат запоминает выбранную очередь заголовка, #text(font: "Consolas", size: 0.85em)[RESP\_HDR] при успехе или #text(font: "Consolas", size: 0.85em)[RESP\_ERR] при ошибке. В #text(font: "Consolas", size: 0.85em)[WRITE\_DATA] пишет нагрузку только в #text(font: "Consolas", size: 0.85em)[RESP\_RDATA]. В #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_0] и #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_1] пишет оба слова подряд в выбранную очередь. При #text(font: "Consolas", size: 0.85em)[full] удерживает слово и позицию. Передача ответа заканчивается после принятия #text(font: "Consolas", size: 0.85em)[WORD\_1] очередью. С этого момента автомат может принять очередной результат.

#pagebreak(weak: true)
== Сброс

При общем сбросе FSM снимает запросы чтения и записи, сбрасывает счётчики, признаки занятости и состояние восстановления. Содержимое буферной памяти сохраняется до перезаписи, но прерванные данные больше не выдаются. Интеграция одновременно сбрасывает связанные FIFO, PHY, Slave и Master. Интеграция обеспечивает безопасное снятие сброса в каждом домене. При передаче стартового Reset PHY должен выдержать #text(font: "Consolas", size: 0.85em)[tCS] от спада #text(font: "Consolas", size: 0.85em)[CE\#] до фронта #text(font: "Consolas", size: 0.85em)[WE\#].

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
[Page Program `80h`, подтверждение `10h`],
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

Все 17 прогонов в ModelSim завершились с результатом `PASS`. Для повторения 11 модульных прогонов в GHDL из корня репозитория выполняют команду

`bash fpga-onfi-controller/fsm-control/test/run.sh`

#fields((1.89fr, 0.69fr, 2.45fr),
  table.header([*Стенд*], [*Прогоны*], [*Что проверяет*]),
  [`tb_onfi_parameter_page`], [1 из 1], [Сигнатура, CRC, границы ROW и выбор копии.],
  [`tb_onfi_fsm_control`], [3 из 3], [Пределы 768, 1023 и 1024 байта, очередность запросов, режимы, статус и восстановление.],
  [`tb_onfi_fsm_large_geometry`], [7 из 7], [48-битный адрес, границы LUN и варианты COLUMN и ROW при фиксированной и считываемой геометрии.],
  [`tb_onfi_slave_fsm`], [5 из 5], [Обмен со Slave и Master через FIFO. Проверка команд, масок и границ пакетов.],
  [`tb_fsm_phy_pins`], [1 из 1], [Обмен FSM с RTL-моделью PHY на выводах NAND.],
)

*Граница адресации*

Стенд подаёт три копии Parameter Page без пауз между словами. У первой копии не хватает адресных циклов ROW. У второй число страниц превышает $2^32$. Третья содержит ровно $2^32$ страниц. После её приёма автомат устанавливает `VALID` и сохраняет число страниц без потери старшего бита.

*Код длины и граница пакета*

В заголовке длина занимает 10 бит. Внутри FSM длина занимает 11 бит, поэтому 0 и 1024 байта различимы. Передача 1024 байт занимает 128 полных слов. В поле `DATA_LEN` дескриптора PHY записывается `0400h`.

#fields((1.5fr, 2.55fr),
  table.header([*Сценарий*], [*Ожидаемый результат*]),
  [Read и Change Read Column с `LENGTH = 0`], [На выходе FSM перед заголовком ответа записаны 128 слов данных. В заголовке код длины равен нулю.],
  [Page Program с `LENGTH = 0`], [Перед дескриптором PHY отправлены 128 слов. После Read Status сформирован один ответ.],
  [Set Features с `LENGTH = 0`], [Отклонены 1024 байта вместо допустимых четырёх. Все 128 слов вычитаны. Следующая однобайтная запись получает свои данные.],
  [Reset и Block Erase с `LENGTH = 0`], [Длина остаётся нулевой. Автомат не запрашивает данные записи.],
)

Проверка чтения 1024 байт заканчивается на выходных FIFO модуля FSM. В сценарии `max-length` стенд со Slave и Master проверяет запись и вычитку отклонённой нагрузки.

#pagebreak(weak: true)
== Синтез и временной анализ

Quartus Prime Lite 20.1.1 выполнил размещение и трассировку модуля `onfi_fsm_control` для Cyclone 10 LP (10CL080YU484C8G). В `onfi_fsm_control.sdc` для `clk_i` задан период 8 нс (125 МГц). TimeQuest учитывает неопределённость тактового сигнала.

#dozen_image("timing-fmax.svg", width: 100%, caption: [Предельная частота FSM при чтении Parameter Page])

*Изменение критического пути.* В исходной схеме путь от `selected_page_r` до `intake_header_r` включал расчёт адреса и проверку запроса за один такт. Теперь число страниц LUN вычисляется при запуске. Подготовка адреса, проверка и выбор действия занимают три такта. Обработка запроса занимает на два такта больше (16 нс). Самый длинный путь теперь идёт от `row_r` до `intake_request_r.validation_error` внутри автомата приёма.

#fields((1.6fr, 1fr, 1.12fr),
  table.header([*Показатель*], [*До изменений*], [*После изменений*]),
  [Худший запас setup, нс], [−15,190], [+0,504],
  [Логические элементы], [2 872], [2 158],
  [Регистры], [724], [1 079],
  [9-битные умножители], [16], [0],
  [Биты памяти], [24 576], [24 576],
)

*Запасы по времени после трассировки.* При чтении Parameter Page и пределе 1024 байта все три модели при 1,2 В дают положительные запасы по установке (setup) и удержанию (hold). Сумма отрицательных запасов времени (TNS) равна нулю.

#fields((0.72fr, 1.06fr, 0.78fr, 0.78fr, 1.43fr),
  table.header([*Модель*], [*Температура*], [*Setup, нс*], [*Hold, нс*], [*Запас по ширине импульса, нс*]),
  [Slow], [85 °C], [+0,504], [+0,428], [+3,651],
  [Slow], [0 °C], [+0,985], [+0,378], [+3,646],
  [Fast], [0 °C], [+4,649], [+0,175], [+3,353],
)

При фиксированной геометрии из `onfi_controller` (2048 байт в странице, 64 страницы в блоке, 1024 блока, предел передачи 1023 байта) предельная частота отдельного модуля равна 125,63 МГц. Минимальный запас setup составляет +0,040 нс, hold составляет +0,130 нс.

Оба варианта проходят проверку внутренних путей на 125 МГц. Для виртуальных выводов FIFO входные и выходные задержки не заданы. Пути между модулями проверяются при сборке всего контроллера.

#pagebreak()
== Временные диаграммы

Диаграммы экспортированы из окна Wave в ModelSim для стендов `tb_onfi_fsm_control` и `tb_onfi_parameter_page`. Период тактового сигнала на стендах равен 10 нс. FIFO принимает слово на восходящем фронте при активном разрешении.

#let trace(file, caption, body) = block(breakable: false, above: 16pt, below: 12pt)[
  #set par(first-line-indent: 0pt, leading: 0.62em, spacing: 0.72em)
  #set text(size: 11pt)
  #dozen_image("timing/" + file + ".svg", width: 100%, caption: caption)
  #body
]

#trace("01-startup", [Запуск FSM и разрешение приёма запросов])[
  После снятия сброса очередь уже содержит запрос (`REQ_HDR_EMPTY = 0`). Первые два импульса `PHY_HDR_WRITE` соответствуют внутренним командам.

  #fields((1.9fr, 1.4fr, 0.53fr, 0.68fr),
    table.header([*`PHY_HDR_IN` на импульсе `PHY_HDR_WRITE`*], [*`CMD1`*], [*`ID`*], [*`DATA_LEN`*]),
    [`00000000000000000000000000FF0000h`], [Reset `FFh`], [`0000h`], [0 байт],
    [`00000000000000000006000000EC0000h`], [Read Parameter Page `ECh`], [`0000h`], [768 байт],
  )

  После проверки трёх копий по 256 байт на отметке 2405 нс FSM поднимает `STARTUP_DONE` и запрашивает первое слово заголовка.
]

#trace("05-parameter-page", [Выбор исправной копии Parameter Page])[
  Первый импульс `DONE` отмечает отказ по CRC. При втором импульсе на отметке 9225 нс FSM устанавливает `VALID = 1` и сохраняет геометрию.

  #fields((1fr, 0.8fr, 1fr, 1.2fr),
    table.header([*Сигнал*], [*До `START`*], [*После второй копии*], [*Значение*]),
    [`PAGE_BYTES`], [`00000800h`], [`00004000h`], [16 384 байта в странице],
    [`PAGES_PER_BLOCK`], [`00000040h`], [`00000200h`], [512 страниц в блоке],
    [`BLOCKS_PER_LUN`], [`00000400h`], [`00000890h`], [2192 блока в LUN],
  )

  При третьем импульсе `DONE` выбранные параметры сохраняются. В `LUN_PAGES` остаётся 512 × 2192 = 1 122 304 (`112000h`).
]

#pagebreak(weak: true)
#trace("02-page-program", [Page Program и внутреннее чтение статуса])[
  На фронте 2535 нс PHY принимает пять байтов `11h 22h 33h 44h 55h`. Следующие два импульса `PHY_HDR_WRITE` передают Page Program (2575 нс) и Read Status (2615 нс).

  #fields((0.7fr, 1.77fr, 1.78fr),
    table.header([*Сигнал*], [*Полное значение шины*], [*Поля*]),
    [`HOST_HDR`], [`FFFF000000012345h`], [Обе маски `FFh`, адрес `000000012345h`],
    [`PAYLOAD_IN`], [`0000005544332211h`], [Биты [39:0] содержат пять байтов, старшие 24 бита равны нулю],
    [`PHY_HDR_IN`], [`00000000000048068A000A6510801234h`], [Page Program `80h`, подтверждение `10h`, 5 байт, `ID = 1234h`],
    [`PHY_HDR_IN`], [`00000000000000000000020000701234h`], [Read Status `70h`, 1 байт, `ID = 1234h`],
  )

  Во втором слове ответа `00000000FFFF4000h` байт `40h` задаёт статус NAND (`RDY = 1`, `FAIL = 0`), младший байт `00h` соответствует `FSM_RESULT_SUCCESS_C`.
]

#trace("03-read-flow", [Два чтения при заполненной очереди ответа])[
  Два импульса `PHY_HDR_WRITE` соответствуют запросам `ABCDh` и `4567h`. Второй запрос поступает в PHY при `RESP_DATA_FULL = 1`. После освобождения очереди FSM выдаёт ответы в порядке приёма.

  #fields((1.38fr, 1fr, 0.7fr, 0.87fr, 0.8fr),
    table.header([*`RESP_HDR`, первое слово*], [*`LENGTH` [33:24]*], [*`ID` [23:8]*], [*`OPCODE` [7:0]*], [*Слов данных*]),
    [`0000000011ABCD00h`], [`11h` = 17 байт], [`ABCDh`], [Read `00h`], [3],
    [`0000000008456700h`], [`08h` = 8 байт], [`4567h`], [Read `00h`], [1],
  )

  Для каждого запроса импульсы `RESP_DATA_WRITE` предшествуют `RESP_HDR_WRITE`. В третьем слове первого ответа полезен только младший байт `55h`.
]

#pagebreak(weak: true)
#trace("04a-data-timeout", [Таймаут после первого слова данных])[
  Для `ID = 0002h` PHY объявляет 9 байтов, но передаёт только одно 64-битное слово. После четырёх тактов ожидания FSM отбрасывает частичный результат.

  #fields((0.87fr, 1.08fr, 2fr),
    table.header([*Сигнал*], [*Слово*], [*Расшифровка*]),
    [`PHY_HDR_OUT`], [`0000000000120002h`], [`BYTE_CNT [32:17] = 9`, `STATUS = 0`, `ID = 0002h`],
    [`ERR_FIFO_DATA`], [`0000021000000200h`], [`ERROR_CODE [41:34] = 84h`, `LENGTH = 0`, `ID = 0002h`, Read `00h`],
    [`ERR_FIFO_DATA`], [`00000000FFFF0003h`], [`RESULT [7:0] = 03h` (`FSM_RESULT_ERROR_C`)],
  )

  При `ERR_FIFO_FULL = 0` FSM публикует `FSM_ERR_PHY_CONTRACT_C`. Импульсов `RESP_DATA_WRITE` для этого запроса нет.
]

#trace("04b-header-timeout", [Таймаут заголовка и восстановление после общего сброса])[
  Стенд отправляет четыре запроса Reset (`FFh`). Для каждого запроса указано начало первого импульса `REQ_HDR_READ`. Предел ожидания `HDR_OUT` равен 32 тактам.

  #fields((0.55fr, 0.81fr, 2.14fr, 1.78fr),
    table.header([*`ID`*], [*Начало, нс*], [*Событие*], [*Результат FSM*]),
    [`0354h`], [39415], [Ответ на 32-м такте], [`FSM_RESULT_SUCCESS_C`],
    [`0355h`], [39865], [За 32 такта ответ не получен], [`FSM_ERR_HDR_OUT_TIMEOUT_C`],
    [`0356h`], [40305], [Запрос заблокирован до общего сброса], [`FSM_ERR_NEED_RESTART_C`],
    [`0357h`], [42425], [После сброса и повторной инициализации], [`FSM_RESULT_SUCCESS_C`],
  )

  Для `0356h` нет импульса `PHY_HDR_WRITE`. После общего сброса FSM вновь выполняет стартовые команды и поднимает `STARTUP_DONE`.
]

#pagebreak()
== Заключение

Модуль ONFI FSM and Control принимает запросы хоста, управляет обменом с PHY и выдаёт ответы в порядке приёма. В симуляции проверены выбор исправной копии Parameter Page, границы адресов, передача 1024 байт, маскирование и восстановление после ошибок.

Разделение подготовки запроса на три такта и расчёт геометрии при запуске позволили повысить предельную частоту с 43,12 до 133,40 МГц. В отдельной сборке с чтением Parameter Page минимальный запас на частоте 125 МГц составил +0,504 нс по установке и +0,175 нс по удержанию.

== Список использованных источников

+ #link("https://raw.githubusercontent.com/mephi-s24501/digital-circuitry-2026/b38544b42c696151c5a8ef93f8b3fdc8ff9c53c7/docs/specifications/onfi_2_0_gold.pdf")[Open NAND Flash Interface Specification. Rev. 2.0]. [Б. м.] : ONFI Workgroup, 2008. 174 с.
