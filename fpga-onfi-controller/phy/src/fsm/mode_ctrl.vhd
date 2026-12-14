library ieee;
use ieee.std_logic_1164.all;

library work;
use work.onfi_phy_pkg.all;
use work.onfi_timings.all;

-- tITC и settle берутся из work.onfi_timings.
entity mode_ctrl is
  port (
    clk_i, rst_ni : in std_logic;
    mode_req_i : in onfi_mode_t;
    mode_req_valid_i : in std_logic;
    mode_ss_o, mode_done_o : out std_logic;
    ce_n_o, clk_en_o : out std_logic
  );
end entity;

architecture rtl of mode_ctrl is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
