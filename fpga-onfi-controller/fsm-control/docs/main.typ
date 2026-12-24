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

== Разделение ответственности

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr,), inset: 4pt,
[Блок],
[Что делает],
[Хост],
[Формирует пакет Avalon-ST с известным кодом операции, двумя словами заголовка и точным числом слов нагрузки для указанной команды и длины. Неизвестный код операции от хоста невозможен по контракту.],
[Avalon-ST Slave],
[Публикует данные и заголовок во входных FIFO FSM.],
[ONFI FSM and Control],
[Проверяет поля, параметры и содержимое запроса с учётом геометрии NAND и состояния контроллера. Для принятого запроса собирает дескриптор и поток байтов для PHY. Формирует ответ для Master. После Page Program и Block Erase отдельно запрашивает регистр статуса NAND.],
[ONFI PHY],
[Выполняет циклы NAND, управляет режимом интерфейса и контролирует время ожидания #text(font: "Consolas", size: 0.85em)[R/B\#]. Возвращает данные и результат транзакции.],
[Avalon-ST Master],
[Передаёт два слова заголовка ответа, затем полезную нагрузку успешного чтения. Формирует #text(font: "Consolas", size: 0.85em)[sop] и #text(font: "Consolas", size: 0.85em)[eop] и применяет маски к крайним байтам нагрузки.],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

FSM может одновременно готовить следующий запрос, обслуживать текущую операцию PHY и публиковать предыдущий ответ. Master независимо выбирает очередь в порядке #text(font: "Consolas", size: 0.85em)[hdr\_fifo], #text(font: "Consolas", size: 0.85em)[err\_fifo], #text(font: "Consolas", size: 0.85em)[fsm\_err\_fifo]. Получатель сопоставляет ответы по идентификатору, поскольку ответы из разных очередей могут выйти в другом порядке.

== Профиль NAND

Raw NAND предоставляет доступ к страницам и блокам через команды чтения, программирования и стирания. Обозначение x8 задаёт ширину физической шины NAND #text(font: "Consolas", size: 0.85em)[DQ\[7:0\]]. Один цикл передачи данных переносит один байт. Ширина слов внутренних очередей приведена ниже.

== Физический интерфейс

Все операции FSM на сторонах FIFO выполняются по нарастающему фронту #text(font: "Consolas", size: 0.85em)[clk\_i] в домене управления. Интеграция задаёт частоту этого домена и соединяет раздельные домены через FIFO. #text(font: "Consolas", size: 0.85em)[rst\_ni] — асинхронный сброс с активным нулём. Слово #text(font: "Consolas", size: 0.85em)[HDR\_IN] занимает 128 бит. В остальных очередях слово занимает 64 бита.

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[FIFO],
[Направление относительно FSM],
[Содержимое],
[#text(font: "Consolas", size: 0.85em)[REQ\_HDR]],
[Вход от Slave],
[#text(font: "Consolas", size: 0.85em)[WORD\_0], #text(font: "Consolas", size: 0.85em)[WORD\_1]],
[#text(font: "Consolas", size: 0.85em)[REQ\_WDATA]],
[Вход от Slave],
[Данные операций записи],
[#text(font: "Consolas", size: 0.85em)[HDR\_IN]],
[Выход к PHY],
[Дескриптор транзакции с адресом],
[#text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]],
[Выход к PHY],
[Данные записи],
[#text(font: "Consolas", size: 0.85em)[HDR\_OUT]],
[Вход от PHY],
[Завершение транзакции],
[#text(font: "Consolas", size: 0.85em)[RDATA]],
[Вход от PHY],
[Данные чтения и байт статуса],
[#text(font: "Consolas", size: 0.85em)[RESP\_HDR]],
[Выход к Master, #text(font: "Consolas", size: 0.85em)[hdr\_fifo]],
[#text(font: "Consolas", size: 0.85em)[WORD\_0], #text(font: "Consolas", size: 0.85em)[WORD\_1] успешного ответа],
[#text(font: "Consolas", size: 0.85em)[RESP\_RDATA]],
[Выход к Master, #text(font: "Consolas", size: 0.85em)[data\_fifo]],
[Данные успешных ответов],
[#text(font: "Consolas", size: 0.85em)[RESP\_ERR]],
[Выход к Master, #text(font: "Consolas", size: 0.85em)[fsm\_err\_fifo]],
[#text(font: "Consolas", size: 0.85em)[WORD\_0], #text(font: "Consolas", size: 0.85em)[WORD\_1] ошибки FSM],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

Входная сторона каждой FIFO предоставляет #text(font: "Consolas", size: 0.85em)[data\[63:0\]] и #text(font: "Consolas", size: 0.85em)[empty], FSM управляет #text(font: "Consolas", size: 0.85em)[rd\_en]. FIFO принимает чтение на фронте с #text(font: "Consolas", size: 0.85em)[rd\_en = 1] и #text(font: "Consolas", size: 0.85em)[empty = 0], после этого фронта обновляет регистр выхода. FSM захватывает слово на следующем фронте; новое значение #text(font: "Consolas", size: 0.85em)[empty] при этом не влияет на уже принятое чтение. Это относится к #text(font: "Consolas", size: 0.85em)[REQ\_HDR], #text(font: "Consolas", size: 0.85em)[REQ\_WDATA], #text(font: "Consolas", size: 0.85em)[HDR\_OUT] и #text(font: "Consolas", size: 0.85em)[RDATA]. На выходной стороне FSM выставляет слово #text(font: "Consolas", size: 0.85em)[data] соответствующей ширины и #text(font: "Consolas", size: 0.85em)[wr\_en], запись происходит на фронте с #text(font: "Consolas", size: 0.85em)[wr\_en = 1] и #text(font: "Consolas", size: 0.85em)[full = 0]. При заполненной выходной FIFO FSM сохраняет текущее слово и ждёт места. Счётчики доступных слов для Master формируются на стороне чтения FIFO. Slave получает счётчики заполнения на стороне записи и публикует пару слов заголовка или ошибки, когда в соответствующей FIFO есть два свободных места.

Обозначим #text(font: "Consolas", size: 0.85em)[words(N) = ceil(N / 8)], где #text(font: "Consolas", size: 0.85em)[words(0) = 0]. Slave публикует полезную нагрузку записи целиком до заголовка. FSM публикует весь #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] до #text(font: "Consolas", size: 0.85em)[HDR\_IN], поскольку PHY начинает потребление по хедеру. Для чтения PHY вправе записать всю нагрузку в #text(font: "Consolas", size: 0.85em)[RDATA] до #text(font: "Consolas", size: 0.85em)[HDR\_OUT]. Обе очереди PHY должны вмещать соответствующую максимальную транзакцию целиком. При максимуме 1023 байта требуются не менее 128 слов в #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] и 128 слов в #text(font: "Consolas", size: 0.85em)[RDATA]. Если Slave передаёт записи со всей шириной поля #text(font: "Consolas", size: 0.85em)[LENGTH], #text(font: "Consolas", size: 0.85em)[REQ\_WDATA] должна вмещать 128 слов даже при меньшем #text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G]: FSM читает её только после заголовка. #text(font: "Consolas", size: 0.85em)[RESP\_RDATA] должна вмещать не менее #text(font: "Consolas", size: 0.85em)[words(MAX\_DATA\_BYTES\_G)] слов.

== Запрос от Avalon-ST Slave

=== WORD\_0 запроса

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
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
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== WORD\_1 запроса

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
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
#set par(first-line-indent: (amount: 1.5cm, all: true))

=== Данные записи и условия приёма

В очередях Avalon-ST байт с номером #text(font: "Consolas", size: 0.85em)[k] внутри 64-битного слова занимает #text(font: "Consolas", size: 0.85em)[\[8k+7:8k\]]. Полезная нагрузка каждого пакета начинается с младшего байта нового слова. Неиспользуемые старшие байты последнего слова игнорируются при приёме и заполняются нулями при формировании.

Хост выставляет SOP на первом слове пакета и EOP на последнем. Он передаёт только известные коды операций из таблицы ниже. Для Page Program, Change Write Column и Set Features хост гарантирует ровно #text(font: "Consolas", size: 0.85em)[words(LENGTH)] слов нагрузки, остальные команды передаются без нагрузки. Slave использует эту гарантию при записи в #text(font: "Consolas", size: 0.85em)[REQ\_HDR] и #text(font: "Consolas", size: 0.85em)[REQ\_WDATA]. Граница записи определяется исходным 10-битным полем #text(font: "Consolas", size: 0.85em)[LENGTH], даже если длина недопустима для команды или больше #text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G].

FSM проверяет нули в #text(font: "Consolas", size: 0.85em)[RSV] слова #text(font: "Consolas", size: 0.85em)[WORD\_0], предел #text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G], адрес, длину и их сочетание для каждой команды. Для Set Features FSM сравнивает четыре младших байта нагрузки после применения масок с последовательностью из таблицы. Старшие байты слова игнорируются. Байты Page Program произвольны. FSM также отклоняет неподдерживаемый код, если он всё же поступит без нагрузки.

Если заголовок записи отклонён, FSM дочитывает все объявленные слова этой записи в #text(font: "Consolas", size: 0.85em)[REQ\_WDATA] без записи в RAM. Для ошибки в данных Set Features слово уже принято, а при отказе по состоянию или режиму нагрузка уже вычитана. Затем FSM передаёт результат по обычному конвейеру. В #text(font: "Consolas", size: 0.85em)[HDR\_IN] и #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN] отклонённая команда ничего не записывает.

=== Команды

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr, 1fr, 1fr,), inset: 4pt,
[Операция],
[#text(font: "Consolas", size: 0.85em)[OPCODE]],
[Условие для #text(font: "Consolas", size: 0.85em)[ADDRESS] и #text(font: "Consolas", size: 0.85em)[LENGTH]],
[Данные входной FIFO],
[Данные успешного ответа],
[Read],
[#text(font: "Consolas", size: 0.85em)[00h]],
[Байтовый адрес, длина от 1 байта в пределах страницы],
[—],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[Page Program],
[#text(font: "Consolas", size: 0.85em)[80h]],
[Байтовый адрес, длина от 1 байта в пределах страницы],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[—],
[Read ID],
[#text(font: "Consolas", size: 0.85em)[90h]],
[#text(font: "Consolas", size: 0.85em)[ADDRESS = 00h], #text(font: "Consolas", size: 0.85em)[LENGTH = 2] для кодов производителя и устройства либо #text(font: "Consolas", size: 0.85em)[ADDRESS = 20h], #text(font: "Consolas", size: 0.85em)[LENGTH = 4] для подписи ONFI],
[—],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[Read Parameter Page],
[#text(font: "Consolas", size: 0.85em)[ECh]],
[Адрес 0, длина 256 или 768],
[—],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[Block Erase],
[#text(font: "Consolas", size: 0.85em)[60h]],
[Байтовый адрес начала блока, длина 0],
[—],
[—],
[Reset],
[#text(font: "Consolas", size: 0.85em)[FFh]],
[Адрес 0, длина 0],
[—],
[—],
[Read Status],
[#text(font: "Consolas", size: 0.85em)[70h]],
[Адрес 0, длина 1],
[—],
[1 байт регистра статуса],
[Change Read Column],
[#text(font: "Consolas", size: 0.85em)[05h]],
[Смещение в открытой странице, длина от 1 байта в пределах страницы],
[—],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[Change Write Column],
[#text(font: "Consolas", size: 0.85em)[85h]],
[Смещение в странице, длина от 1 байта в пределах страницы. Требуется открытая последовательность Program],
[#text(font: "Consolas", size: 0.85em)[LENGTH] байт],
[В текущей реализации ошибка #text(font: "Consolas", size: 0.85em)[90h] для корректных адреса и длины],
[Set Features],
[#text(font: "Consolas", size: 0.85em)[EFh]],
[#text(font: "Consolas", size: 0.85em)[ADDRESS = 01h], длина 4],
[#text(font: "Consolas", size: 0.85em)[15h 00h 00h 00h]],
[—],
[Get Features],
[#text(font: "Consolas", size: 0.85em)[EEh]],
[#text(font: "Consolas", size: 0.85em)[ADDRESS = 01h], длина 4],
[—],
[4 байта],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

Change Read Column использует страницу, оставленную открытой последней успешно выполненной командой Read или Change Read Column. FSM проверяет смещение и длину по геометрии. FSM хранит признак открытой страницы, сбрасывает его при сбросе, после выполнения команды другого типа или при ошибке PHY, требующей восстановления. При отсутствии открытой страницы FSM возвращает #text(font: "Consolas", size: 0.85em)[88h] сразу, сохраняя порядок выполнения запросов.

Коды в таблице соответствуют #text(font: "Consolas", size: 0.85em)[command\_to\_internal\_id] в #text(font: "Consolas", size: 0.85em)[Onfi\_Pkg.vhd], включая добавленный идентификатор Read Status #text(font: "Consolas", size: 0.85em)[70h]. Page Program завершает последовательность командой NAND #text(font: "Consolas", size: 0.85em)[10h] в той же транзакции. Для Change Write Column #text(font: "Consolas", size: 0.85em)[85h] нужна отдельная последовательность открытия программирования, передачи фрагментов и подтверждения. Интерфейс проекта пока задаёт только завершённый Page Program. Поэтому FSM должна распознавать #text(font: "Consolas", size: 0.85em)[85h], проверять параметры и вычитывать всю нагрузку с ошибкой. Для допустимых параметров код ошибки #text(font: "Consolas", size: 0.85em)[90h]. Команда #text(font: "Consolas", size: 0.85em)[85h] при этом не отправляется.

=== Асинхронный и source-synchronous режимы

При общем сбросе FSM и PHY переходят в асинхронный timing mode 0. Готовность NAND в этом режиме подтверждает стартовый Reset, описанный в разделе «Сброс». В рабочем режиме этап обмена обновляет режим по успешному #text(font: "Consolas", size: 0.85em)[HDR\_OUT]: Set Features с #text(font: "Consolas", size: 0.85em)[FA = 01h] и данными #text(font: "Consolas", size: 0.85em)[15h 00h 00h 00h] подтверждает переход в source-synchronous timing mode 5, Reset подтверждает возврат в асинхронный timing mode 0. Таймаут и ошибка контракта включают обычное восстановление. Режим проверяется при выдаче запроса в PHY после завершения предыдущей команды, в том числе для запросов, подготовленных параллельно с переходом.

В source-synchronous режиме Read, Page Program и Change Read Column требуют чётного байтового столбца и чётной длины данных. Для этих команд #text(font: "Consolas", size: 0.85em)[LENGTH] совпадает с физической длиной передачи, согласованного дополнения нечётной длины в интерфейсе PHY нет. Read Parameter Page передаётся обычным DDR, обе поддерживаемые длины (256 и 768) чётные. Block Erase и Reset не передают данные, а адрес строки Block Erase может иметь любое значение, допустимое для начала блока.

Read ID, Get Features, Set Features и Read Status используют Repeat Bytes в source-synchronous режиме. PHY удваивает каждый байт на проводе и возвращает одну копию прочитанного байта в FIFO. #text(font: "Consolas", size: 0.85em)[DATA\_LEN] и #text(font: "Consolas", size: 0.85em)[BYTE\_CNT] остаются логическими длинами, включая один байт явного и внутреннего Read Status. Селекторы Read ID и Features не являются столбцом страницы. Перед отправкой Reset #text(font: "Consolas", size: 0.85em)[FFh] из source-synchronous режима PHY должен переключить интерфейс хоста в асинхронный timing mode 0. Команда Synchronous Reset #text(font: "Consolas", size: 0.85em)[FCh] остаётся вне набора проекта. См. ONFI 2.0, разделы 4.1, 4.1.3, 4.1.4 и 5.3 (../../../docs/specifications/onfi\_2\_0\_gold.pdf\#page=44).

PHY хранит текущий режим и определяет переход по команде Set Features и текущему режиму. FSM передаёт только указанный выше вариант Set Features: в асинхронном режиме он переводит интерфейс в source-synchronous mode 5, а повторная команда в source-synchronous режиме не меняет режим. PHY по-прежнему передаёт параметры команды в NAND.

PHY подтверждает переход только после выполнения процедуры ONFI и готовности NAND к следующей команде. После неопределённого результата смены режима действуют правила восстановления FSM. Профиль NAND для Set Features должен поддерживать source-synchronous timing mode 5. При расширении набора Set Features потребуется пересмотреть правило определения перехода в PHY.

Для Page Program, Change Write Column и Set Features FSM применяет #text(font: "Consolas", size: 0.85em)[FIRST\_MASK] через побитовое AND к первому байту, а #text(font: "Consolas", size: 0.85em)[LAST\_MASK] — к последнему действительному байту. При #text(font: "Consolas", size: 0.85em)[LENGTH = 1] обе маски применяются к одному байту. Slave проверяет допустимость масок до передачи запроса в FSM; на своём интерфейсе FIFO FSM выполняет побитовое AND для любого значения. Маски не влияют на #text(font: "Consolas", size: 0.85em)[LENGTH] и число слов FIFO. Команды без входной нагрузки игнорируют обе маски. Порядок байтов сохраняется; неиспользуемые байты не передаются в PHY.

В ответе Master #text(font: "Consolas", size: 0.85em)[FIRST\_MASK] и #text(font: "Consolas", size: 0.85em)[LAST\_MASK] остаются побитными масками крайних байтов; FSM выставляет обе в #text(font: "Consolas", size: 0.85em)[FFh]. Маски запроса в ответ не копируются.

== Параметры и преобразование адреса

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
[Generic],
[Допустимое значение],
[Назначение],
[#text(font: "Consolas", size: 0.85em)[PAGE\_DATA\_BYTES\_G], #text(font: "Consolas", size: 0.85em)[PAGES\_PER\_BLOCK\_G], #text(font: "Consolas", size: 0.85em)[BLOCKS\_PER\_LUN\_G], #text(font: "Consolas", size: 0.85em)[COL\_CYCLES\_G], #text(font: "Consolas", size: 0.85em)[ROW\_CYCLES\_G]],
[Сохранены для совместимости],
[Не задают геометрию: FSM получает её из Parameter Page при запуске],
[#text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G]],
[768…1023, по умолчанию 1023],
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

При инициализации FSM проверяет сигнатуру #text(font: "Consolas", size: 0.85em)[ONFI] и CRC каждой из трёх
256-байтных копий Parameter Page. Используется первая копия, прошедшая
проверки целостности и поддерживаемой геометрии. CRC-16 вычисляется по байтам
0–253 с начальным значением #text(font: "Consolas", size: 0.85em)[4F4Eh] и полиномом #text(font: "Consolas", size: 0.85em)[8005h], результат сравнивается
с байтами 254–255. Из выбранной копии сохраняются число байтов
страницы, страниц в блоке, блоков в LUN, а также число адресных циклов COLUMN и
ROW. Все числа из страницы собираются младшим байтом первым. Используется LUN 0.

Поддерживаются страницы от 512 до 65536 байтов и число страниц в блоке от 32,
оба значения — степени двойки. Число блоков и LUN должно быть ненулевым;
COLUMN использует 1–2 байта, ROW — 1–4 байта. Геометрия должна помещаться в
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

Пример преобразования и упаковки Page Program приведён в разделе ниже (\#пример-page-program).

Для Read, Page Program и Block Erase FSM допускает только адреса основной области LUN. Для Read и Page Program она проверяет #text(font: "Consolas", size: 0.85em)[1 \<= LENGTH] и #text(font: "Consolas", size: 0.85em)[LENGTH \<= PAGE\_DATA\_BYTES - (ADDRESS mod PAGE\_DATA\_BYTES)]. Для Block Erase FSM проверяет, что #text(font: "Consolas", size: 0.85em)[ADDRESS] кратен #text(font: "Consolas", size: 0.85em)[PAGE\_DATA\_BYTES \* PAGES\_PER\_BLOCK]. Для Change Read Column FSM проверяет #text(font: "Consolas", size: 0.85em)[ADDRESS \< PAGE\_DATA\_BYTES] и #text(font: "Consolas", size: 0.85em)[1 \<= LENGTH \<= PAGE\_DATA\_BYTES - ADDRESS]. Общий предел нагрузки равен #text(font: "Consolas", size: 0.85em)[MAX\_DATA\_BYTES\_G].

При настройке проекта диапазоны #text(font: "Consolas", size: 0.85em)[column] и #text(font: "Consolas", size: 0.85em)[row] должны целиком помещаться в указанные адресные циклы. Линейный адрес занимает 48 бит; допустимый диапазон определяется геометрией NAND, полученной из Parameter Page. Текущая реализация контроллера поддерживает размер основной области LUN не более 2\*\*48 байт.

== Интерфейс ONFI PHY

=== Входной дескриптор и нагрузка

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr, 1fr,), inset: 4pt,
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

При #text(font: "Consolas", size: 0.85em)[STATUS = 1] FSM вычитывает и отбрасывает объявленные данные, затем возвращает #text(font: "Consolas", size: 0.85em)[82h]. Неверный #text(font: "Consolas", size: 0.85em)[ID], ненулевые #text(font: "Consolas", size: 0.85em)[RSV], несовпадение ожидаемой длины при успехе дают ошибку контракта #text(font: "Consolas", size: 0.85em)[84h]. FSM пытается вычитать и отбросить все объявленные слова и при такой ошибке. В #text(font: "Consolas", size: 0.85em)[RESP\_RDATA] попадают только данные успешного ответа.

Если объявленные слова ещё остались, FSM считает подряд идущие такты в #text(font: "Consolas", size: 0.85em)[READ\_RESULT\_DATA], на которых слово не было принято. Счётчик начинается с нуля после чтения #text(font: "Consolas", size: 0.85em)[HDR\_OUT] и обнуляется при каждом принятом слове. Слово, принятое на предельном такте, имеет приоритет над истечением времени ожидания. После #text(font: "Consolas", size: 0.85em)[RDATA\_WAIT\_CYCLES\_G] тактов подряд без принятого слова FSM прекращает вычитку, отбрасывает накопленный результат и публикует ошибку #text(font: "Consolas", size: 0.85em)[84h] с исходным #text(font: "Consolas", size: 0.85em)[ID]. Это правило действует и при #text(font: "Consolas", size: 0.85em)[STATUS = 1]. При нарушении контракта последующие запросы завершаются ошибкой #text(font: "Consolas", size: 0.85em)[87h] до общего сброса. Запоздавшие слова остаются в #text(font: "Consolas", size: 0.85em)[RDATA] до сброса FIFO.

Интеграция задаёт предел с учётом допустимой задержки выдачи слов PHY и задержки асинхронной FIFO. Счётчик действует только при ожидании объявленных данных из #text(font: "Consolas", size: 0.85em)[RDATA]. Время ожидания физической готовности NAND по #text(font: "Consolas", size: 0.85em)[R/B\#] по-прежнему задаёт PHY.

=== Ожидание заголовка PHY

После принятия #text(font: "Consolas", size: 0.85em)[HDR\_IN] FIFO FSM ждёт #text(font: "Consolas", size: 0.85em)[HDR\_OUT] не более #text(font: "Consolas", size: 0.85em)[HDR\_OUT\_WAIT\_CYCLES\_G] фронтов #text(font: "Consolas", size: 0.85em)[clk\_i]. Счётчик начинается с нуля при записи заголовка; чтение #text(font: "Consolas", size: 0.85em)[HDR\_OUT] на предельном фронте имеет приоритет. Если заголовок не принят за этот срок, FSM возвращает #text(font: "Consolas", size: 0.85em)[8Fh] с исходным ID, закрывает открытую страницу и блокирует последующие запросы ошибкой #text(font: "Consolas", size: 0.85em)[87h] до общего сброса FSM, PHY и связанных FIFO. Это относится и к внутреннему Read Status: результат Program или Erase неизвестен. Поздние ответы не используются; автоматического повтора нет.

При таймауте любой стартовой команды действует блокировка из раздела «Сброс». Интеграция задаёт предел по максимальной длительности полной транзакции PHY, включая её собственные таймауты, передачу данных и задержки FIFO между доменами, с запасом. Фиксированный параметр проекта Quartus служит для отдельного синтеза и не определяет безопасное значение для интеграции.

=== Проверка статуса NAND

Явный Read Status #text(font: "Consolas", size: 0.85em)[70h] возвращает исходный байт регистра как один байт данных и дублирует его в #text(font: "Consolas", size: 0.85em)[NAND\_SR]. При успешном ответе PHY значения #text(font: "Consolas", size: 0.85em)[RDY] и #text(font: "Consolas", size: 0.85em)[FAIL] передаются хосту как данные.

После успешного завершения PHY-транзакции Page Program или Block Erase FSM отправляет внутреннюю команду Read Status с тем же #text(font: "Consolas", size: 0.85em)[ID]. Ответ на исходный запрос формируется после получения одного байта статуса. При #text(font: "Consolas", size: 0.85em)[SR\[6\] = 0] FSM возвращает ошибку готовности. При #text(font: "Consolas", size: 0.85em)[SR\[6\] = 1] бит #text(font: "Consolas", size: 0.85em)[SR\[0\]] определяет результат: 0 — успех, 1 — NAND FAIL. Оригинальный байт #text(font: "Consolas", size: 0.85em)[SR] сохраняется в заголовке ответа. Если PHY сообщает таймаут при исполнении исходной операции, FSM переходит к публикации ошибки после вычитки данных. Если таймаут произошёл во время Read Status, FSM обрабатывает его так же.

== Ответ для Avalon-ST Master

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
[#text(font: "Consolas", size: 0.85em)[00h] при успехе, #text(font: "Consolas", size: 0.85em)[03h] при ошибке FSM],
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

Для успешного чтения FSM записывает ровно #text(font: "Consolas", size: 0.85em)[words(LENGTH)] слов в #text(font: "Consolas", size: 0.85em)[RESP\_RDATA], затем публикует #text(font: "Consolas", size: 0.85em)[WORD\_0] и #text(font: "Consolas", size: 0.85em)[WORD\_1] в #text(font: "Consolas", size: 0.85em)[RESP\_HDR]. Для успеха без нагрузки FSM пишет только эти два слова. При ошибке FSM пишет оба слова только в #text(font: "Consolas", size: 0.85em)[RESP\_ERR]. Master ждёт два слова в своей очереди заголовков. Для пакета с данными #text(font: "Consolas", size: 0.85em)[eop] ставится на последнем слове нагрузки, а #text(font: "Consolas", size: 0.85em)[empty = (8 - LENGTH mod 8) mod 8]; для пакета без данных #text(font: "Consolas", size: 0.85em)[eop] ставится на #text(font: "Consolas", size: 0.85em)[WORD\_1] с #text(font: "Consolas", size: 0.85em)[empty = 0].

=== Ошибки

Предлагаемый префикс FSM в #text(font: "Consolas", size: 0.85em)[ERROR\_CODE\[7:6\]] — #text(font: "Consolas", size: 0.85em)[10b], шесть младших бит задают причину.

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (1fr, 1fr,), inset: 4pt,
[Код],
[Причина],
[#text(font: "Consolas", size: 0.85em)[82h]],
[PHY сообщил о таймауте ожидания #text(font: "Consolas", size: 0.85em)[R/B\#] или ожидаемых фронтов #text(font: "Consolas", size: 0.85em)[DQS]],
[#text(font: "Consolas", size: 0.85em)[83h]],
[NAND вернула #text(font: "Consolas", size: 0.85em)[FAIL = 1] при #text(font: "Consolas", size: 0.85em)[RDY = 1]],
[#text(font: "Consolas", size: 0.85em)[84h]],
[Недопустимый ответ PHY или истечение ожидания объявленного слова #text(font: "Consolas", size: 0.85em)[RDATA]],
[#text(font: "Consolas", size: 0.85em)[85h]],
[NAND вернула #text(font: "Consolas", size: 0.85em)[RDY = 0] после завершения Program или Erase по мнению PHY],
[#text(font: "Consolas", size: 0.85em)[86h]],
[Для продолжения требуется успешная команда Reset],
[#text(font: "Consolas", size: 0.85em)[87h]],
[Для продолжения требуется общий сброс FSM, PHY и FIFO],
[#text(font: "Consolas", size: 0.85em)[88h]],
[Для Change Read Column требуется открытая страница после Read],
[#text(font: "Consolas", size: 0.85em)[89h]],
[Ненулевое поле #text(font: "Consolas", size: 0.85em)[RSV] в запросе],
[#text(font: "Consolas", size: 0.85em)[8Ah]],
[Адрес вне диапазона, недопустимый селектор или адрес не выровнен на начало блока для Erase],
[#text(font: "Consolas", size: 0.85em)[8Bh]],
[Недопустимая длина, в том числе превышение общего предела или выход за конец страницы],
[#text(font: "Consolas", size: 0.85em)[8Ch]],
[Недопустимые байты данных Set Features],
[#text(font: "Consolas", size: 0.85em)[8Dh]],
[Нечётный столбец или длина для Read, Page Program или Change Read Column в source-synchronous режиме],
[#text(font: "Consolas", size: 0.85em)[8Eh]],
[Неподдерживаемый код операции на входе FSM],
[#text(font: "Consolas", size: 0.85em)[8Fh]],
[Истекло ожидание заголовка #text(font: "Consolas", size: 0.85em)[HDR\_OUT] от PHY],
[#text(font: "Consolas", size: 0.85em)[90h]],
[Для Change Write Column требуется открытая последовательность программирования],
)
]
#set par(first-line-indent: (amount: 1.5cm, all: true))

При отклонении FSM отдаёт два слова в #text(font: "Consolas", size: 0.85em)[RESP\_ERR] с исходными #text(font: "Consolas", size: 0.85em)[OPCODE] и #text(font: "Consolas", size: 0.85em)[ID], нулевой длиной ответа и #text(font: "Consolas", size: 0.85em)[NAND\_SR = 0]. Конвейер публикует результаты в порядке принятия запросов. Master сохраняет свой арбитраж между очередями, поэтому внешний порядок успехов и ошибок может отличаться. Отказ до обращения к PHY не изменяет открытую страницу, режим или состояние восстановления.

Приоритет отказов на этапе обмена: #text(font: "Consolas", size: 0.85em)[87h], затем #text(font: "Consolas", size: 0.85em)[86h] для запросов, отличных от Reset, затем ошибка проверки входных полей, затем #text(font: "Consolas", size: 0.85em)[88h] и #text(font: "Consolas", size: 0.85em)[8Dh]. В статической проверке сначала проверяется #text(font: "Consolas", size: 0.85em)[RSV], затем общий предел длины, затем адрес и длина по команде. Reset с неверными параметрами тоже отклоняется и сохраняет блокировку.

После таймаута, о котором сообщил PHY, или #text(font: "Consolas", size: 0.85em)[RDY = 0] во внутреннем Read Status FSM завершает последующие запросы ошибкой #text(font: "Consolas", size: 0.85em)[86h] до успешного выполнения Reset. После ошибки контракта PHY или истечения ожидания #text(font: "Consolas", size: 0.85em)[HDR\_OUT] FSM завершает последующие запросы ошибкой #text(font: "Consolas", size: 0.85em)[87h] до общего сброса. Это также относится к запросу, который был подготовлен параллельно с завершившейся ошибкой операцией. К моменту проверки состояния восстановления входной этап уже вычитал всю нагрузку Page Program, Change Write Column и Set Features, поэтому следующий запрос начинает чтение с границы своего пакета. Автоматического повтора Program и Erase нет. При #text(font: "Consolas", size: 0.85em)[FAIL = 1] и #text(font: "Consolas", size: 0.85em)[RDY = 1] следующий запрос может выполняться штатно.

== Параллельная работа и управление потоком

=== Блок-схема

#block(width: 100%, breakable: true)[
#set text(size: 8pt)
```mermaid
block-beta
  columns 5

  req["FIFO запросов Slave<br/>REQ_HDR, REQ_WDATA"] request_flow<["Запрос"]>(right) intake["Приём и подготовка"] space:2
  space:2 intake_gap["&nbsp;"] space:2

  space:2 execute["Обмен с PHY"]
  block:phy_links
    columns 1
    to_phy<["HDR_IN, PAYLOAD_IN"]>(right)
    from_phy<["HDR_OUT, RDATA"]>(left)
  end
  phy["ONFI PHY"]

  space:2 publish_gap["&nbsp;"] space:2
  resp["FIFO ответов Master<br/>RESP_HDR, RESP_RDATA, RESP_ERR"] response_flow<["Ответ"]>(left) publish["Публикация ответа"] space:2

  intake --> execute
  execute --> publish

  style intake_gap fill:none,stroke:none
  style publish_gap fill:none,stroke:none
```
]

Вправо от автомата обмена с PHY идут #text(font: "Consolas", size: 0.85em)[HDR\_IN] и #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]. В обратном направлении идут #text(font: "Consolas", size: 0.85em)[HDR\_OUT] и #text(font: "Consolas", size: 0.85em)[RDATA].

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

Каждый этап передаёт запрос или ответ только при наличии места у следующего. Если Master приостанавливает выдачу, очереди ответа могут заполниться. Тогда публикация приостанавливается, этап PHY сохраняет завершённый результат в локальном буфере, а после заполнения буфера подготовки FSM прекращает чтение входных FIFO. Slave снимает Avalon-ST #text(font: "Consolas", size: 0.85em)[ready] заранее, учитывая уже принятые слова и возможные передачи после снятия #text(font: "Consolas", size: 0.85em)[ready] по правилам #text(font: "Consolas", size: 0.85em)[readyLatency] и #text(font: "Consolas", size: 0.85em)[readyAllowance]. Источник продвигается по пакету по факту принятых передач. После освобождения места поток возобновляется. Правила рукопожатия приведены в Avalon Interface Specifications, раздел 5.9 (https://docs.altera.com/r/docs/683091/22.3/avalon-interface-specifications/data-transfer-with-backpressure).

Для реализации с публикацией заголовка после нагрузки каждый Avalon-заголовочный FIFO вмещает пару слов соответствующего пакета, а каждая FIFO нагрузки вмещает максимальную нагрузку одной транзакции. FIFO поглощают всплески, а допустимую среднюю скорость приёма определяют скорость NAND и скорость выдачи ответов. Чтобы поднять среднюю скорость за счёт одновременных операций NAND, нужны дополнительные возможности PHY и памяти, например поддержка нескольких LUN с учётом занятости и статуса каждого.

=== Графы переходов

Верхний модуль #text(font: "Consolas", size: 0.85em)[onfi\_fsm\_control] сохраняет внешние порты FIFO и соединяет три отдельные сущности: #text(font: "Consolas", size: 0.85em)[onfi\_intake] (приём запроса), #text(font: "Consolas", size: 0.85em)[onfi\_exchange] (обмен с PHY) и #text(font: "Consolas", size: 0.85em)[onfi\_publish] (публикация ответа). В каждой сущности два процесса: тактовый регистр состояния и данных, и комбинационная логика действий и следующего состояния. Комбинационная логика задаёт значения по умолчанию для всех своих выходов.

Порядок записи и порядок чтения разных FIFO не следует смешивать: Slave сначала записывает данные, затем заголовок; FSM читает заголовок, чтобы определить, сколько уже опубликованных данных забрать. На выходах FSM сначала принимает подтверждение записи последнего слова нагрузки (если она есть), только затем разрешает запись заголовка в отдельную очередь. Внешний порядок слов Avalon-ST задаёт Master и этот рефакторинг его не меняет.

У каждого автомата свой регистр состояния. Если условие ни одного исходящего перехода не выполнено, автомат остаётся в текущем состоянии. При чтении и записи очередей счётчик слов изменяется только на фронте принятой передачи. Обозначение #text(font: "Consolas", size: 0.85em)[\[\*\]] указывает начальное состояние после сброса.

==== Приём и подготовка

#block(width: 100%, breakable: true)[
#set text(size: 8pt)
```mermaid
stateDiagram-v2
  [*] --> WAIT_WORD_0
  WAIT_WORD_0 --> CAPTURE_WORD_0: Запрос на чтение WORD_0 принят
  CAPTURE_WORD_0 --> WAIT_WORD_1: WORD_0 получено
  WAIT_WORD_1 --> CAPTURE_WORD_1: Запрос на чтение WORD_1 принят
  CAPTURE_WORD_1 --> READ_WRITE_DATA: Заголовок записи прошёл проверку
  CAPTURE_WORD_1 --> DISCARD_WRITE_DATA: Заголовок записи отклонён, есть данные
  CAPTURE_WORD_1 --> REQUEST_READY: Данных записи нет
  READ_WRITE_DATA --> CAPTURE_WRITE_DATA: Запрос на чтение данных принят
  CAPTURE_WRITE_DATA --> READ_WRITE_DATA: Есть ещё слова
  CAPTURE_WRITE_DATA --> REQUEST_READY: Получено последнее слово записи
  DISCARD_WRITE_DATA --> REQUEST_READY: Отброшено последнее слово записи
  REQUEST_READY --> WAIT_WORD_0: Запрос принят этапом обмена
```
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_WORD\_0] автомат ждёт свободного буфера и запрашивает первое слово #text(font: "Consolas", size: 0.85em)[REQ\_HDR]. В состояниях #text(font: "Consolas", size: 0.85em)[CAPTURE\_\*] он принимает слова после обновления выхода FIFO. После чтения обоих слов проверяет заголовок, а при сборе нагрузки применяет маски и проверяет данные Set Features. В #text(font: "Consolas", size: 0.85em)[DISCARD\_WRITE\_DATA] вычитывает #text(font: "Consolas", size: 0.85em)[words(LENGTH)] слов записи с отклонённым заголовком. В #text(font: "Consolas", size: 0.85em)[REQUEST\_READY] передаёт дескриптор и нагрузку либо код ошибки. После передачи дескриптора разрешение на чтение следующего #text(font: "Consolas", size: 0.85em)[WORD\_0] зависит от освобождения буфера нагрузки.

==== Обмен с PHY

#block(width: 100%, breakable: true)[
#set text(size: 8pt)
```mermaid
stateDiagram-v2
  [*] --> SEND_HEADER: Стартовый Reset
  WAIT_REQUEST --> SEND_PAYLOAD: Принят разрешённый запрос с нагрузкой PHY
  WAIT_REQUEST --> SEND_HEADER: Принят разрешённый запрос без нагрузки PHY
  WAIT_REQUEST --> RESULT_READY: Запрос отклонён
  SEND_PAYLOAD --> SEND_HEADER: Последнее слово PAYLOAD_IN записано
  SEND_HEADER --> WAIT_COMPLETION: HDR_IN записан
  WAIT_COMPLETION --> READ_RESULT_DATA: HDR_OUT прочитан, BYTE_CNT больше нуля
  WAIT_COMPLETION --> FINISH_COMMAND: HDR_OUT прочитан, BYTE_CNT равен нулю
  WAIT_COMPLETION --> FINISH_COMMAND: Истёк предел ожидания HDR_OUT
  READ_RESULT_DATA --> FINISH_COMMAND: Последнее слово RDATA прочитано
  READ_RESULT_DATA --> FINISH_COMMAND: Истёк предел ожидания очередного слова RDATA
  FINISH_COMMAND --> SEND_HEADER: Стартовый Reset завершён; читать Parameter Page
  FINISH_COMMAND --> WAIT_REQUEST: Parameter Page проверена
  FINISH_COMMAND --> STARTUP_FAILED: Ошибка инициализации
  FINISH_COMMAND --> SEND_HEADER: Program или Erase завершён, нужен Read Status
  FINISH_COMMAND --> RESULT_READY: Результат исходного запроса определён
  RESULT_READY --> WAIT_REQUEST: Результат принят этапом публикации
```
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_REQUEST] автомат проверяет состояние восстановления, результат проверки входных полей, наличие открытой страницы и ограничения режима перед отправкой запроса в PHY. В #text(font: "Consolas", size: 0.85em)[SEND\_PAYLOAD] и #text(font: "Consolas", size: 0.85em)[SEND\_HEADER] он по порядку записывает нагрузку и дескриптор. В #text(font: "Consolas", size: 0.85em)[WAIT\_COMPLETION] ожидает заголовок с ограничением времени, сохраняет результат его проверки и #text(font: "Consolas", size: 0.85em)[BYTE\_CNT]. В #text(font: "Consolas", size: 0.85em)[READ\_RESULT\_DATA] вычитывает объявленные слова и контролирует паузу после заголовка и между словами. При корректном заголовке сохраняет полезные данные. При таймауте NAND или нарушении контракта отбрасывает вычитанные слова. При истечении предела ожидания в #text(font: "Consolas", size: 0.85em)[RDATA] сбрасывает признак открытой страницы, устанавливает блокировку до общего сброса и передаёт ошибку на публикацию.

В #text(font: "Consolas", size: 0.85em)[FINISH\_COMMAND] после успешного ответа на исходный Program или Erase автомат отправляет внутренний Read Status с тем же #text(font: "Consolas", size: 0.85em)[ID] и пустым #text(font: "Consolas", size: 0.85em)[PAYLOAD\_IN]. Он сохраняет исходные поля запроса и признак фазы Read Status. После ответа на Read Status проверяет регистр NAND и формирует один результат для исходного запроса. При таймауте, о котором сообщил PHY, или ошибке контракта формирует ошибку после вычитки объявленных данных и обновляет состояние восстановления. Если истекает ожидание #text(font: "Consolas", size: 0.85em)[HDR\_OUT], автомат формирует ошибку без вычитки данных, поскольку их число неизвестно. Успешная команда Reset от хоста снимает блокировку, требующую Reset. После ошибки контракта блокировка сохраняется до общего сброса.

==== Публикация ответа

#block(width: 100%, breakable: true)[
#set text(size: 8pt)
```mermaid
stateDiagram-v2
  [*] --> WAIT_RESULT
  WAIT_RESULT --> WRITE_DATA: Принят успешный результат с нагрузкой
  WAIT_RESULT --> WRITE_WORD_0: Принят результат без нагрузки
  WRITE_DATA --> WRITE_WORD_0: Последнее слово RESP_RDATA записано
  WRITE_WORD_0 --> WRITE_WORD_1: Первое слово заголовка записано
  WRITE_WORD_1 --> WAIT_RESULT: Второе слово заголовка записано
```
]

В #text(font: "Consolas", size: 0.85em)[WAIT\_RESULT] автомат запоминает выбранную очередь заголовка, #text(font: "Consolas", size: 0.85em)[RESP\_HDR] при успехе или #text(font: "Consolas", size: 0.85em)[RESP\_ERR] при ошибке. В #text(font: "Consolas", size: 0.85em)[WRITE\_DATA] пишет нагрузку только в #text(font: "Consolas", size: 0.85em)[RESP\_RDATA]. В #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_0] и #text(font: "Consolas", size: 0.85em)[WRITE\_WORD\_1] пишет оба слова подряд в выбранную очередь. При #text(font: "Consolas", size: 0.85em)[full] удерживает слово и позицию. Передача ответа заканчивается после принятия #text(font: "Consolas", size: 0.85em)[WORD\_1] очередью. С этого момента автомат может принять очередной результат.

== Сброс

При общем сбросе FSM снимает запросы чтения и записи, очищает счётчики, буферы этапов и состояние восстановления. Интеграция одновременно сбрасывает связанные FIFO, PHY, Slave и Master. Прерванные транзакции отбрасываются. Интеграция обеспечивает безопасное снятие сброса в каждом домене. При передаче стартового Reset PHY должен выдержать #text(font: "Consolas", size: 0.85em)[tCS] от спада #text(font: "Consolas", size: 0.85em)[CE\#] до фронта #text(font: "Consolas", size: 0.85em)[WE\#].

После снятия #text(font: "Consolas", size: 0.85em)[rst\_ni] FSM записывает в #text(font: "Consolas", size: 0.85em)[HDR\_IN] внутренний Reset #text(font: "Consolas", size: 0.85em)[FFh] с #text(font: "Consolas", size: 0.85em)[ID = 0000h] и ожидает корректное завершение без данных. Затем она отправляет внутренний Read Parameter Page #text(font: "Consolas", size: 0.85em)[ECh] с тем же ID и длиной 768 байт. Полученные три копии проверяются по сигнатуре, CRC-16 ONFI и поддерживаемой геометрии; первая корректная копия сохраняется в регистрах. Ответы на эти внутренние команды в Avalon-ST не формируются.

FSM начинает чтение #text(font: "Consolas", size: 0.85em)[REQ\_HDR] только после получения всех 768 байтов и выбора корректной копии. При ошибке PHY, нарушении контракта, таймауте или отсутствии пригодной копии запросы остаются во входных FIFO до общего сброса. Повтор выполняется после общего сброса. Обычные пределы #text(font: "Consolas", size: 0.85em)[HDR\_OUT\_WAIT\_CYCLES\_G] и #text(font: "Consolas", size: 0.85em)[RDATA\_WAIT\_CYCLES\_G] действуют для каждой внутренней команды; время ожидания готовности NAND задаёт PHY. Хосту доступен ID #text(font: "Consolas", size: 0.85em)[0000h] после инициализации.

== Пример Page Program

Для примера взята страница 2048 байт и адрес из двух байтов COLUMN и трёх байтов ROW. Запрос #text(font: "Consolas", size: 0.85em)[ADDRESS = 00012345h], #text(font: "Consolas", size: 0.85em)[LENGTH = 5], #text(font: "Consolas", size: 0.85em)[ID = 1234h], #text(font: "Consolas", size: 0.85em)[FIRST\_MASK = FFh], #text(font: "Consolas", size: 0.85em)[LAST\_MASK = FFh] даёт #text(font: "Consolas", size: 0.85em)[column = 0345h] и #text(font: "Consolas", size: 0.85em)[row = 24h]. Ниже показана упаковка данных #text(font: "Consolas", size: 0.85em)[11h 22h 33h 44h 55h].

#set par(first-line-indent: 0pt)
#text(size: 9pt)[
#table(columns: (0.9fr, 1.8fr, 1.3fr,), inset: 4pt,
table.header([FIFO], [Слово], [Содержимое]),
[#text(font: "Consolas", size: 0.85em)[REQ\_WDATA]],
[#text(font: "Consolas", size: 0.85em)[0000005544332211h]],
[Пять байтов записи],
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
