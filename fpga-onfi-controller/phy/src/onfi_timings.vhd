-- Тайминги ONFI PHY в тактах clk_logic (100 МГц, период 10 нс).
-- Значения Async Mode 0 — ONFI 2.0, Table 18.
package onfi_timings is

  constant CLK_LOGIC_PERIOD_NS_C : positive := 10;

  -- Async Mode 0, в тактах clk_logic.
  constant T_CLS_CYCLES_C  : positive := 6;   -- tCLS  = 50 нс (60 нс)
  constant T_ALS_CYCLES_C  : positive := 6;   -- tALS  = 50 нс (60 нс)
  constant T_DS_CYCLES_C   : positive := 4;   -- tDS   = 40 нс
  constant T_WP_CYCLES_C   : positive := 6;   -- tWP   = 50 нс (60 нс)
  constant T_WH_CYCLES_C   : positive := 4;   -- tWH   = 30 нс (40 нс)
  constant T_RP_CYCLES_C   : positive := 6;   -- tRP   = 50 нс (60 нс)
  constant T_REH_CYCLES_C  : positive := 4;   -- tREH  = 30 нс (40 нс)
  constant T_REA_CYCLES_C  : positive := 5;   -- tREA  = 40 нс + запас (50 нс)
  constant T_CLH_CYCLES_C  : positive := 3;   -- tCLH  = 20 нс (30 нс)
  constant T_ALH_CYCLES_C  : positive := 3;   -- tALH  = 20 нс (30 нс)
  constant T_DH_CYCLES_C   : positive := 3;   -- tDH   = 20 нс (30 нс)
  constant T_WC_CYCLES_C   : positive := 11;  -- tWC   = 100 нс (110 нс)
  constant T_RC_CYCLES_C   : positive := 11;  -- tRC   = 100 нс (110 нс)
  constant T_ADL_CYCLES_C  : positive := 20;  -- tADL  = 200 нс
  constant T_WHR_CYCLES_C  : positive := 12;  -- tWHR  = 120 нс
  constant T_RHW_CYCLES_C  : positive := 20;  -- tRHW  = 200 нс
  constant T_RR_CYCLES_C   : positive := 4;   -- tRR   = 40 нс
  constant T_CS_CYCLES_C   : positive := 8;   -- tCS   = 70 нс (80 нс)
  constant T_CH_CYCLES_C   : positive := 3;   -- tCH   = 20 нс (30 нс)
  constant T_ITC_CYCLES_C  : positive := 100; -- tITC  = 1 мкс

  -- Source synchronous Mode 0, SDR command/address.
  constant T_CAD_CYCLES_C        : positive := 5;   -- tCADs = 45 нс (50 нс)
  constant T_SYNC_HOLD_CYCLES_C  : positive := 1;   -- снятие шины после единственного
                                                    -- rising clk_onfi, до следующего rising
  constant T_WPRE_PERIODS_C      : positive := 2;   -- tWPRE >= 1.5 tCK
  constant T_WPST_PERIODS_C      : positive := 2;   -- tWPST >= 1.5 tCK

  -- Source synchronous read (tDQSD/tDQSHZ/tCKWR).
  constant T_DQSD_CYCLES_C        : positive := 2;  -- tDQSD = 20 нс max
  constant T_DQSHZ_CYCLES_C       : positive := 2;  -- tDQSHZ = 20 нс max
  constant T_CKWR_PERIODS_C       : positive := 2;  -- ceil((tDQSCK + tCK) / tCK)

  -- Change Read/Write Column: tCCS = 400 нс (Parameter Page bytes 139-140,
  -- профиль NAND-модели: tCCS_min = 400 нс).
  constant T_CCS_CYCLES_C         : positive := 40;  -- tCCS = 400 нс

  -- Политика PHY, не из Table 18.
  constant MODE_SETTLE_CYCLES_C   : positive := 13;       -- пауза вокруг CE#/CLK (~130 нс)
  constant DQS_TIMEOUT_CYCLES_C   : positive := 103;      -- ожидание фронта DQS (~1 мкс)
  constant RB_TIMEOUT_CYCLES_C    : positive := 4_000_000; -- 40 мс при 100 МГц, перекрывает tBERS max
  constant RB_BUSY_START_CYCLES_C : positive := 26;       -- tWB + margin (~260 нс)

end package onfi_timings;
