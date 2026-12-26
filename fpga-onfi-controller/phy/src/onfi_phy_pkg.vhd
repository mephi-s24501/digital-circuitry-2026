library ieee;
use ieee.std_logic_1164.all;

use work.Onfi_Pkg.all;

-- Общие типы PHY.
-- Хедеры FSM <-> PHY берутся из глобального Onfi_Pkg:
-- fsm_header_in_t / fsm_header_out_t и fsm_header_* функции.
package onfi_phy_pkg is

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

  -- Запрос от PhyFsm к CycleAsync/CycleSync.
  -- Данные CMD/ADDR/DIN приходят отдельным потоком wr_byte_data/wr_byte_valid/wr_byte_ready,
  -- данные DOUT уходят потоком rd_byte_data/rd_byte_valid/rd_byte_ready.
  -- Корректность kind/len/repeat (чётность DDR, COL[0], длина) гарантирует
  -- внешний ONFI FSM; cycle-движок эти параметры не проверяет.
  type onfi_cycle_req_t is record
    kind     : onfi_cycle_t;  -- какой цикл выполнять
    start    : std_logic;     -- импульс запуска на один такт
    len      : std_logic_vector(15 downto 0);  -- байт для CMD/ADDR/DIN/DOUT
    delay_ns : std_logic_vector(15 downto 0);  -- пауза в нс для CYCLE_IDLE
    repeat   : std_logic;     -- sync Repeat Bytes: D0 D0 D1 D1...
  end record;

  -- Ответ CycleAsync/CycleSync обратно в PhyFsm.
  type onfi_cycle_rsp_t is record
    ready      : std_logic;  -- движок в IDLE и готов принять start
    done       : std_logic;  -- импульс завершения на один такт
    error      : std_logic;  -- ошибка цикла (timeout/DQS/недобор данных)
    bytes_done : std_logic_vector(15 downto 0);  -- сколько байт реально обработано
  end record;

  -- Пиновое состояние async-цикла для OnfiIo.
  type onfi_bus_async_t is record
    cle    : std_logic;  -- CLE
    ale    : std_logic;  -- ALE
    we_n   : std_logic;  -- WE#
    re_n   : std_logic;  -- RE#
    dq_out : byte_t;     -- байт на DQ (SDR)
    dq_oe  : std_logic;  -- 1 — DQ выход, 0 — DQ вход/Hi-Z
  end record;

  -- Пиновое состояние sync-цикла для OnfiIo.
  type onfi_bus_sync_t is record
    cle       : std_logic;  -- CLE
    ale       : std_logic;  -- ALE
    wr        : std_logic;  -- W/R#: 1 — PHY, 0 — NAND
    dq_out_h  : byte_t;     -- байт на первой половине периода NAND CLK
    dq_out_l  : byte_t;     -- байт на второй половине периода NAND CLK
    dq_oe     : std_logic;  -- 1 — DQ выход, 0 — DQ вход/Hi-Z
    dqs_out_h : std_logic;  -- уровень DQS на первой половине периода NAND CLK
    dqs_out_l : std_logic;  -- уровень DQS на второй половине периода NAND CLK
    dqs_oe    : std_logic;  -- 1 — DQS выход, 0 — DQS вход/Hi-Z
  end record;

  -- true для команд, которые в sync передают данные с повтором байта.
  function repeat_command(cmd : onfi_command_t) return boolean;

end package onfi_phy_pkg;

package body onfi_phy_pkg is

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
