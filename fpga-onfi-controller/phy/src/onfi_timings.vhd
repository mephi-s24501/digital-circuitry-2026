-- Тайминги ONFI PHY в тактах clk_logic (125 МГц, период 8 нс).
-- Значения Async Mode 0 — ONFI 2.0, Table 18.
package onfi_timings is

  constant CLK_LOGIC_PERIOD_NS_C : positive := 8;

  -- Async Mode 0, в тактах clk_logic.
  constant T_CLS_CYCLES_C  : positive := 7;   -- tCLS  = 50 нс
  constant T_ALS_CYCLES_C  : positive := 7;   -- tALS  = 50 нс
  constant T_DS_CYCLES_C   : positive := 5;   -- tDS   = 40 нс
  constant T_WP_CYCLES_C   : positive := 7;   -- tWP   = 50 нс
  constant T_WH_CYCLES_C   : positive := 4;   -- tWH   = 30 нс
  constant T_RP_CYCLES_C   : positive := 7;   -- tRP   = 50 нс
  constant T_REH_CYCLES_C  : positive := 4;   -- tREH  = 30 нс
  constant T_REA_CYCLES_C  : positive := 6;   -- tREA  = 40 нс + запас
  constant T_CLH_CYCLES_C  : positive := 3;   -- tCLH  = 20 нс
  constant T_ALH_CYCLES_C  : positive := 3;   -- tALH  = 20 нс
  constant T_DH_CYCLES_C   : positive := 3;   -- tDH   = 20 нс
  constant T_WC_CYCLES_C   : positive := 13;  -- tWC   = 100 нс
  constant T_RC_CYCLES_C   : positive := 13;  -- tRC   = 100 нс
  constant T_ADL_CYCLES_C  : positive := 25;  -- tADL  = 200 нс
  constant T_WHR_CYCLES_C  : positive := 15;  -- tWHR  = 120 нс
  constant T_RHW_CYCLES_C  : positive := 25;  -- tRHW  = 200 нс
  constant T_RR_CYCLES_C   : positive := 5;   -- tRR   = 40 нс
  constant T_CS_CYCLES_C   : positive := 9;   -- tCS   = 70 нс
  constant T_CH_CYCLES_C   : positive := 3;   -- tCH   = 20 нс
  constant T_ITC_CYCLES_C  : positive := 125; -- tITC  = 1 мкс

  -- Source synchronous Mode 0, SDR command/address.
  constant T_CAD_CYCLES_C        : positive := 6;  -- tCADs = 45 нс
  constant T_SYNC_HOLD_CYCLES_C  : positive := 6;  -- tCALH/tCAH = 10 нс, держим шину через фронт выборки
  constant T_WPRE_PERIODS_C      : positive := 2;  -- tWPRE >= 1.5 tCK
  constant T_WPST_PERIODS_C      : positive := 2;  -- tWPST >= 1.5 tCK

  -- Source synchronous read (tDQSD/tDQSHZ/tCKWR).
  constant T_DQSD_CYCLES_C        : positive := 3;  -- tDQSD = 20 нс max
  constant T_DQSHZ_CYCLES_C       : positive := 3;  -- tDQSHZ = 20 нс max
  constant T_CKWR_PERIODS_C       : positive := 2;  -- ceil((tDQSCK + tCK) / tCK)
  constant DQS_SAMPLE_DELAY_CYCLES_C : positive := 3; -- выборка в центре окна DQ

  -- Политика PHY, не из Table 18.
  constant MODE_SETTLE_CYCLES_C   : positive := 16;      -- пауза вокруг CE#/CLK
  constant DQS_TIMEOUT_CYCLES_C   : positive := 128;     -- ожидание фронта DQS
  constant RB_TIMEOUT_CYCLES_C    : positive := 625_000; -- 5 мс при 125 МГц
  constant RB_BUSY_START_CYCLES_C : positive := 32;      -- tWB + margin

end package onfi_timings;
