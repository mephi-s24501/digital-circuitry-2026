# Стиль VHDL

Соглашения проекта FPGA ONFI Controller. Автоматическая проверка — [VHDL Style Guide (VSG)](https://vhdl-style-guide.readthedocs.io/en/latest/) 3.35.0, настройки — [`config/vsg.yaml`](../../config/vsg.yaml). Запуск проверок описан в [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Именование

Используйте понятные имена в `lower_case` или `UPPER_CASE` согласно таблице. Разделяйте слова символом `_` (`snake_case`). VSG проверяет регистр и суффиксы, но не разделение слов.

| Объект | Требование и пример | Правила VSG |
| --- | --- | --- |
| Ключевые слова и метки | `lower_case`: `process`, `count_proc` | [`case::keyword`](https://vhdl-style-guide.readthedocs.io/en/latest/configuring_rule_groups.html), [`case::label`](https://vhdl-style-guide.readthedocs.io/en/latest/configuring_rule_groups.html) |
| Константы | `UPPER_CASE`, `_C`: `FIFO_DEPTH_C` | [`constant_004`](https://vhdl-style-guide.readthedocs.io/en/latest/constant_rules.html#constant-004), [`constant_600`](https://vhdl-style-guide.readthedocs.io/en/latest/constant_rules.html#constant-600) |
| Generics | `UPPER_CASE`, `_G`: `DATA_WIDTH_G` | [`generic_007`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_rules.html#generic-007), [`generic_600`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_rules.html#generic-600) |
| Порты | `lower_case`: `data_i` | [`port_010`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-010) |
| Входы | `_i`, `_ni`: `clk_i`, `reset_ni` | [`port_605`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-605) |
| Выходы | `_o`, `_no`: `valid_o`, `busy_no` | [`port_606`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-606) |
| Двунаправленные порты | `_io`, `_nio`: `data_io` | [`port_607`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-607) |
| Сигналы | `lower_case`, `_s`, `_ns`, `_r`, `_nr`: `ready_s`, `count_r` | [`signal_004`](https://vhdl-style-guide.readthedocs.io/en/latest/signal_rules.html#signal-004), [`signal_600`](https://vhdl-style-guide.readthedocs.io/en/latest/signal_rules.html#signal-600) |
| Переменные | `lower_case`, `_v`: `index_v` | [`variable_004`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_rules.html#variable-004), [`variable_600`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_rules.html#variable-600) |
| Типы | `lower_case`: `state_t` | [`type_004`](https://vhdl-style-guide.readthedocs.io/en/latest/type_rules.html#type-004) |
| Обращения к объектам | Регистр совпадает с объявлением: `count_r <= count_r + STEP_C;` | [`architecture_600`](https://vhdl-style-guide.readthedocs.io/en/latest/architecture_rules.html#architecture-600), [`architecture_601`](https://vhdl-style-guide.readthedocs.io/en/latest/architecture_rules.html#architecture-601), [`constant_013`](https://vhdl-style-guide.readthedocs.io/en/latest/constant_rules.html#constant-013), [`signal_014`](https://vhdl-style-guide.readthedocs.io/en/latest/signal_rules.html#signal-014), [`variable_011`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_rules.html#variable-011) |

Для портов с активным низким уровнем используйте суффиксы с `n`. VSG проверяет допустимость суффикса, а не его смысл.

## Форматирование

- Стандарт проекта — **2 пробела** на уровень вложенности. Для совместимости с существующим кодом CI принимает и 4 пробела при последовательном использовании в пределах файла.
- Выравнивание продолжений многострочных выражений и аргументов оставлено на усмотрение разработчика.
- Каждый вложенный блок получает дополнительный уровень отступа. Закрывающие конструкции выравнивайте с открывающими.
- Нарушения включенных правил VSG считаются ошибками, кроме превышения длины строки.

| Конструкция | Требование | Правила VSG |
| --- | --- | --- |
| Пробелы и длина строки | Без табуляции и пробелов в конце строк; превышение 120 символов — предупреждение. | [`whitespace_001`](https://vhdl-style-guide.readthedocs.io/en/latest/whitespace_rules.html#whitespace-001), [`whitespace_002`](https://vhdl-style-guide.readthedocs.io/en/latest/whitespace_rules.html#whitespace-002), [`length_001`](https://vhdl-style-guide.readthedocs.io/en/latest/length_rules.html#length-001) |
| `entity`, `architecture` | `entity`, `architecture`, `begin` архитектуры и завершающие `end` — без отступа. | [`entity_001`](https://vhdl-style-guide.readthedocs.io/en/latest/entity_rules.html#entity-001), [`entity_009`](https://vhdl-style-guide.readthedocs.io/en/latest/entity_rules.html#entity-009), [`architecture_001`](https://vhdl-style-guide.readthedocs.io/en/latest/architecture_rules.html#architecture-001), [`architecture_007`](https://vhdl-style-guide.readthedocs.io/en/latest/architecture_rules.html#architecture-007), [`architecture_008`](https://vhdl-style-guide.readthedocs.io/en/latest/architecture_rules.html#architecture-008) |
| `generic`, `port` | На один уровень глубже объявления `entity` или `component`; параметры и порты — еще на один уровень глубже; `)` выровнена с `generic` или `port`. | [`generic_002`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_rules.html#generic-002), [`generic_004`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_rules.html#generic-004), [`generic_008`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_rules.html#generic-008), [`port_002`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-002), [`port_004`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-004), [`port_015`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-015) |
| Объявления | `constant`, `signal`, `type`, `subtype`, `variable` — на один уровень глубже начала содержащей их конструкции. | [`constant_001`](https://vhdl-style-guide.readthedocs.io/en/latest/constant_rules.html#constant-001), [`signal_001`](https://vhdl-style-guide.readthedocs.io/en/latest/signal_rules.html#signal-001), [`type_001`](https://vhdl-style-guide.readthedocs.io/en/latest/type_rules.html#type-001), [`subtype_001`](https://vhdl-style-guide.readthedocs.io/en/latest/subtype_rules.html#subtype-001), [`variable_001`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_rules.html#variable-001) |
| `package`, `package body` | Начальное объявление и завершающий `end` — без отступа. | [`package_001`](https://vhdl-style-guide.readthedocs.io/en/latest/package_rules.html#package-001), [`package_015`](https://vhdl-style-guide.readthedocs.io/en/latest/package_rules.html#package-015), [`package_body_300`](https://vhdl-style-guide.readthedocs.io/en/latest/package_body_rules.html#package-body-300), [`package_body_301`](https://vhdl-style-guide.readthedocs.io/en/latest/package_body_rules.html#package-body-301) |
| `process` | Метка и `process`, `begin`, `end process` — с одинаковым отступом; объявления и операторы внутри — на один уровень глубже. | [`process_001`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-001), [`process_003`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-003), [`process_006`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-006) |
| Присваивания (`<=`, `:=`) | Начало присваивания — на уровне других операторов в том же блоке. | [`concurrent_001`](https://vhdl-style-guide.readthedocs.io/en/latest/concurrent_rules.html#concurrent-001), [`sequential_001`](https://vhdl-style-guide.readthedocs.io/en/latest/sequential_rules.html#sequential-001), [`variable_assignment_001`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_assignment_rules.html#variable-assignment-001) |
| `if`, `case` | `if`, `elsif`, `else`, `end if` — с одинаковым отступом. `case` и `end case` — тоже; `when` — на один уровень глубже `case`. | [`if_001`](https://vhdl-style-guide.readthedocs.io/en/latest/if_rules.html#if-001), [`if_012`](https://vhdl-style-guide.readthedocs.io/en/latest/if_rules.html#if-012), [`if_013`](https://vhdl-style-guide.readthedocs.io/en/latest/if_rules.html#if-013), [`if_014`](https://vhdl-style-guide.readthedocs.io/en/latest/if_rules.html#if-014), [`case_001`](https://vhdl-style-guide.readthedocs.io/en/latest/case_rules.html#case-001) |
| Циклы (`for`, `while`, `loop`) | Начало цикла (включая метку, если есть) и `end loop` — с одинаковым отступом; тело — на один уровень глубже. | [`iteration_scheme_300`](https://vhdl-style-guide.readthedocs.io/en/latest/iteration_scheme_rules.html#iteration-scheme-300), [`iteration_scheme_301`](https://vhdl-style-guide.readthedocs.io/en/latest/iteration_scheme_rules.html#iteration-scheme-301), [`loop_statement_300`](https://vhdl-style-guide.readthedocs.io/en/latest/loop_statement_rules.html#loop-statement-300), [`loop_statement_301`](https://vhdl-style-guide.readthedocs.io/en/latest/loop_statement_rules.html#loop-statement-301), [`loop_statement_302`](https://vhdl-style-guide.readthedocs.io/en/latest/loop_statement_rules.html#loop-statement-302) |
| `generate` | Начало конструкции, `begin` (если есть) и `end generate` — с одинаковым отступом; объявления и операторы внутри — на один уровень глубже. | [`generate_001`](https://vhdl-style-guide.readthedocs.io/en/latest/generate_rules.html#generate-001), [`generate_006`](https://vhdl-style-guide.readthedocs.io/en/latest/generate_rules.html#generate-006), [`generate_007`](https://vhdl-style-guide.readthedocs.io/en/latest/generate_rules.html#generate-007) |
| Экземпляры модулей | `generic map` и `port map` — на один уровень глубже метки экземпляра; ассоциации — еще на один уровень глубже; `)` выровнена с соответствующим `map`. | [`instantiation_300`](https://vhdl-style-guide.readthedocs.io/en/latest/instantiation_rules.html#instantiation-300), [`generic_map_300`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_map_rules.html#generic-map-300), [`generic_map_301`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_map_rules.html#generic-map-301), [`generic_map_302`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_map_rules.html#generic-map-302), [`port_map_300`](https://vhdl-style-guide.readthedocs.io/en/latest/port_map_rules.html#port-map-300), [`port_map_301`](https://vhdl-style-guide.readthedocs.io/en/latest/port_map_rules.html#port-map-301), [`port_map_302`](https://vhdl-style-guide.readthedocs.io/en/latest/port_map_rules.html#port-map-302) |

## Оформление конструкций

| Требование | Правила VSG |
| --- | --- |
| Один порт на строку, направление указано явно | [`port_013`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-013), [`port_023`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-023), [`port_026`](https://vhdl-style-guide.readthedocs.io/en/latest/port_rules.html#port-026) |
| Один сигнал или переменная в объявлении | [`signal_015`](https://vhdl-style-guide.readthedocs.io/en/latest/signal_rules.html#signal-015), [`variable_015`](https://vhdl-style-guide.readthedocs.io/en/latest/variable_rules.html#variable-015) |
| Именованные ассоциации `имя => значение`; в `port map` одна ассоциация на строку | [`generic_map_008`](https://vhdl-style-guide.readthedocs.io/en/latest/generic_map_rules.html#generic-map-008), [`port_map_008`](https://vhdl-style-guide.readthedocs.io/en/latest/port_map_rules.html#port-map-008), [`port_map_009`](https://vhdl-style-guide.readthedocs.io/en/latest/port_map_rules.html#port-map-009) |
| Метка в начале и конце каждого процесса | [`process_016`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-016), [`process_018`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-018) |
| Проверка фронта через `rising_edge` или `falling_edge`, а не через атрибут `'event` | [`process_029`](https://vhdl-style-guide.readthedocs.io/en/latest/process_rules.html#process-029) |

## Примеры

Интерфейс и тактовый процесс:

```vhdl
entity controller is
  generic (
    DATA_WIDTH_G : positive := 8
  );
  port (
    clk_i    : in std_logic;
    reset_ni : in std_logic;
    valid_o  : out std_logic
  );
end entity controller;

architecture rtl of controller is
  signal valid_r : std_logic;
begin
  valid_proc : process (clk_i, reset_ni) is
  begin
    if reset_ni = '0' then
      valid_r <= '0';
    elsif rising_edge(clk_i) then
      valid_r <= '1';
    end if;
  end process valid_proc;

  valid_o <= valid_r;
end architecture rtl;
```

Подключение модуля:

```vhdl
u_controller : entity work.controller
  generic map (
    DATA_WIDTH_G => 8
  )
  port map (
    clk_i    => clk_i,
    reset_ni => reset_ni,
    valid_o  => valid_s
  );
```

Пакет и вложенные конструкции (фрагменты):

```vhdl
package fifo_pkg is
  constant DEPTH_C : positive := 16;
  subtype index_t is natural range 0 to DEPTH_C - 1;
end package fifo_pkg;
```

```vhdl
case state_r is
  when idle =>
    valid_r <= '0';
  when others =>
    valid_r <= '1';
end case;
```

```vhdl
for i in data_v'range loop
  data_v(i) := '0';
end loop;
```

```vhdl
gen_outputs : for i in data_i'range generate
  data_o(i) <= data_i(i);
end generate gen_outputs;
```
