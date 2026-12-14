library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;

-- Общие типы и функции PHY.
-- Пакет не содержит логики: только контракты между phy_fsm, cycle_*,
-- onfi_io и FIFO-слоем.
package onfi_phy_pkg is

  -- Ширина слов HDR_IN/HDR_OUT. Формат зафиксирован в docs/spec/SPECIFICATION.md.
  constant HDR_WIDTH_C : positive := 64;

  -- Режим NAND-интерфейса.
  type onfi_mode_t is (
    MODE_ASYNC,  -- асинхронный интерфейс, WE#/RE# — импульсы
    MODE_SYNC    -- source synchronous, WE#/CLK, RE#/W/R#, DQS
  );

  -- Тип burst-цикла на шине.
  type onfi_cycle_t is (
    CYCLE_CMD,   -- command latch: CLE = 1; len = 1
    CYCLE_ADDR,  -- address latch: ALE = 1; len = число байт адреса
    CYCLE_DIN,   -- data input: CLE = ALE = 0; len = уникальные байты
    CYCLE_DOUT,  -- data output: CLE = ALE = 0; len = уникальные байты
    CYCLE_IDLE   -- пауза; используется delay_ns, а не len
  );

  -- Запрос от phy_fsm к cycle_async/cycle_sync.
  -- Данные CMD/ADDR/DIN приходят отдельным потоком tx_data/tx_valid/tx_ready,
  -- данные DOUT уходят потоком rx_data/rx_valid/rx_ready.
  -- Корректность kind/len/repeat (чётность DDR, COL[0], длина) гарантирует
  -- внешний ONFI FSM; cycle-движок эти параметры не проверяет.
  type onfi_cycle_req_t is record
    kind     : onfi_cycle_t;  -- какой цикл выполнять
    start    : std_logic;     -- импульс запуска на один такт
    len      : natural range 0 to 65535;  -- байт для CMD/ADDR/DIN/DOUT
    delay_ns : natural range 0 to 65535;  -- пауза в нс для CYCLE_IDLE
    repeat   : std_logic;     -- sync Repeat Bytes: D0 D0 D1 D1...
  end record;

  -- Ответ cycle_async/cycle_sync обратно в phy_fsm.
  type onfi_cycle_rsp_t is record
    ready      : std_logic;  -- движок в IDLE и готов принять start
    done       : std_logic;  -- импульс завершения на один такт
    error      : std_logic;  -- ошибка цикла (timeout/DQS/недобор данных)
    bytes_done : natural range 0 to 65535;  -- сколько байт реально обработано
  end record;

  -- Пиновое состояние async-цикла для onfi_io.
  type onfi_bus_async_t is record
    cle    : std_logic;  -- CLE
    ale    : std_logic;  -- ALE
    we_n   : std_logic;  -- WE#
    re_n   : std_logic;  -- RE#
    dq_out : byte_t;     -- байт на DQ (SDR)
    dq_oe  : std_logic;  -- 1 — DQ выход, 0 — DQ вход/Hi-Z
  end record;

  -- Пиновое состояние sync-цикла для onfi_io.
  type onfi_bus_sync_t is record
    cle       : std_logic;  -- CLE
    ale       : std_logic;  -- ALE
    wr        : std_logic;  -- W/R#: 1 — PHY, 0 — NAND
    dq_out_h  : byte_t;     -- байт на передний фронт clk_onfi
    dq_out_l  : byte_t;     -- байт на задний фронт clk_onfi
    dq_oe     : std_logic;  -- 1 — DQ выход, 0 — DQ вход/Hi-Z
    dqs_out_h : std_logic;  -- уровень DQS на передний фронт clk_onfi_90
    dqs_out_l : std_logic;  -- уровень DQS на задний фронт clk_onfi_90
    dqs_oe    : std_logic;  -- 1 — DQS выход, 0 — DQS вход/Hi-Z
  end record;

  -- Разобранный HDR_IN из FIFO.
  type onfi_header_t is record
    id       : std_logic_vector(15 downto 0);  -- [15:0]  ID транзакции
    cmd1     : byte_t;                          -- [23:16] CMD1
    cmd2     : byte_t;                          -- [31:24] CMD2
    cmd2_en  : std_logic;                       -- [32]    CMD2_EN
    col_cnt  : natural range 0 to 15;           -- [36:33] число байт COLUMN
    row_cnt  : natural range 0 to 15;           -- [40:37] число байт ROW
    data_len : natural range 0 to 65535;        -- [56:41] число байт данных
  end record;

  -- Поля HDR_OUT.
  type onfi_status_t is record
    id              : std_logic_vector(15 downto 0);  -- [15:0]  эхо ID
    status          : std_logic;                       -- [16]    1 — ошибка PHY
    byte_cnt        : natural range 0 to 65535;        -- [32:17] принято байт
    invalid_request : std_logic;                       -- [33]    запрос отклонён
  end record;

  -- Разобрать 64-битный HDR_IN.
  function decode_header(
    h : std_logic_vector(HDR_WIDTH_C - 1 downto 0)
  ) return onfi_header_t;

  -- Собрать 64-битный HDR_OUT.
  function encode_status(
    st : onfi_status_t
  ) return std_logic_vector;

  -- true для команд, которые в sync передают данные с повтором байта.
  function repeat_command(cmd : onfi_command_t) return boolean;

end package onfi_phy_pkg;

package body onfi_phy_pkg is

  function decode_header(
    h : std_logic_vector(HDR_WIDTH_C - 1 downto 0)
  ) return onfi_header_t is
    variable v : onfi_header_t;
  begin
    v.id       := h(15 downto 0);
    v.cmd1     := h(23 downto 16);
    v.cmd2     := h(31 downto 24);
    v.cmd2_en  := h(32);
    v.col_cnt  := to_integer(unsigned(h(36 downto 33)));
    v.row_cnt  := to_integer(unsigned(h(40 downto 37)));
    v.data_len := to_integer(unsigned(h(56 downto 41)));
    return v;
  end function;

  function encode_status(
    st : onfi_status_t
  ) return std_logic_vector is
    variable v : std_logic_vector(HDR_WIDTH_C - 1 downto 0) := (others => '0');
  begin
    v(15 downto 0)  := st.id;
    v(16)           := st.status;
    v(32 downto 17) := std_logic_vector(to_unsigned(st.byte_cnt, 16));
    v(33)           := st.invalid_request;
    return v;
  end function;

  -- Список из ONFI 2.0 §4.1.3: Set Features, Read ID, Get Features,
  -- Read Status, Read Status Enhanced.
  function repeat_command(cmd : onfi_command_t) return boolean is
  begin
    case cmd is
      when ONFI_SET_FEATURES |
           ONFI_READ_ID |
           ONFI_GET_FEATURES |
           ONFI_READ_STATUS |
           ONFI_READ_STATUS_ENHANCED =>
        return true;
      when others =>
        return false;
    end case;
  end function;

end package body onfi_phy_pkg;
