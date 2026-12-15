-- Тайминги ONFI PHY в тактах clk_logic (200 МГц, период 5 нс).
-- Значения Async Mode 0 — ONFI 2.0, Table 18.
package onfi_timings is

  constant CLK_LOGIC_PERIOD_NS_C : positive := 5;

  -- Async Mode 0, в тактах clk_logic.
  constant T_CLS_CYCLES_C  : positive := 12;  -- tCLS  = 50 нс
  constant T_ALS_CYCLES_C  : positive := 12;  -- tALS  = 50 нс
  constant T_DS_CYCLES_C   : positive := 8;   -- tDS   = 40 нс
  constant T_WP_CYCLES_C   : positive := 12;  -- tWP   = 50 нс
  constant T_WH_CYCLES_C   : positive := 7;   -- tWH   = 30 нс
  constant T_RP_CYCLES_C   : positive := 12;  -- tRP   = 50 нс
  constant T_REH_CYCLES_C  : positive := 7;   -- tREH  = 30 нс
  constant T_REA_CYCLES_C  : positive := 10;  -- tREA  = 40 нс + запас
  constant T_CLH_CYCLES_C  : positive := 5;   -- tCLH  = 20 нс
  constant T_ALH_CYCLES_C  : positive := 5;   -- tALH  = 20 нс
  constant T_DH_CYCLES_C   : positive := 5;   -- tDH   = 20 нс
  constant T_WC_CYCLES_C   : positive := 21;  -- tWC   = 100 нс
  constant T_RC_CYCLES_C   : positive := 21;  -- tRC   = 100 нс
  constant T_ADL_CYCLES_C  : positive := 40;  -- tADL  = 200 нс
  constant T_WHR_CYCLES_C  : positive := 24;  -- tWHR  = 120 нс
  constant T_RHW_CYCLES_C  : positive := 40;  -- tRHW  = 200 нс
  constant T_RR_CYCLES_C   : positive := 8;   -- tRR   = 40 нс
  constant T_CS_CYCLES_C   : positive := 15;  -- tCS   = 70 нс
  constant T_CH_CYCLES_C   : positive := 5;   -- tCH   = 20 нс
  constant T_ITC_CYCLES_C  : positive := 200; -- tITC  = 1 мкс

  -- Source synchronous Mode 0, SDR command/address.
  constant T_CAD_CYCLES_C        : positive := 10;  -- tCADs = 45 нс
  constant T_SYNC_HOLD_CYCLES_C  : positive := 1;   -- снятие шины после единственного rising clk_onfi, до следующего rising
  constant T_WPRE_PERIODS_C      : positive := 2;   -- tWPRE >= 1.5 tCK
  constant T_WPST_PERIODS_C      : positive := 2;   -- tWPST >= 1.5 tCK

  -- Source synchronous read (tDQSD/tDQSHZ/tCKWR).
  constant T_DQSD_CYCLES_C        : positive := 5;  -- tDQSD = 20 нс max
  constant T_DQSHZ_CYCLES_C       : positive := 5;  -- tDQSHZ = 20 нс max
  constant T_CKWR_PERIODS_C       : positive := 2;  -- ceil((tDQSCK + tCK) / tCK)

  -- Change Read/Write Column: tCCS = 400 нс (Parameter Page bytes 139-140,
  -- профиль NAND-модели: tCCS_min = 400 нс).
  constant T_CCS_CYCLES_C         : positive := 80;  -- tCCS = 400 нс

  -- Политика PHY, не из Table 18.
  constant MODE_SETTLE_CYCLES_C   : positive := 26;       -- пауза вокруг CE#/CLK
  constant DQS_TIMEOUT_CYCLES_C   : positive := 205;      -- ожидание фронта DQS (1 мкс)
  constant RB_TIMEOUT_CYCLES_C    : positive := 8_000_000; -- 40 мс при 200 МГц, перекрывает tBERS max
  constant RB_BUSY_START_CYCLES_C : positive := 52;       -- tWB + margin

end package onfi_timings;
