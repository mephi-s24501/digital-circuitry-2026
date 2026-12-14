library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_timings.all;

-- Таймаут и tWB берутся из work.onfi_timings.
entity rb_wait is
  port (
    clk_i     : in  std_logic;
    rst_ni    : in  std_logic;
    arm_i     : in  std_logic;
    start_i   : in  std_logic;
    rb_n_i    : in  std_logic;
    busy_o    : out std_logic;
    ready_o   : out std_logic;
    timeout_o : out std_logic
  );
end entity;

architecture rtl of rb_wait is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
