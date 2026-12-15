library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

-- Board-facing byte bridge. The four 64-bit FIFOs and the PLL/clock
-- generation between this bridge and onfi_phy are connected at the top
-- level by the integration/build flow, not instantiated inside the PHY.
-- Words are transferred least-significant byte first in both directions.
entity onfi_phy_top is
  port (
    clk_50m_i, rst_ni : in std_logic;
    pll_locked_o : out std_logic;

    rx_data_i : in byte_t;
    rx_valid_i, rx_payload_i : in std_logic;
    rx_ready_o : out std_logic;

    tx_req_i, tx_payload_i : in std_logic;
    tx_req_ready_o : out std_logic;
    tx_data_o : out byte_t;
    tx_valid_o : out std_logic;
    tx_ready_i : in std_logic;

    ce_n_o, cle_o, ale_o, we_n_o, re_n_o : out std_logic;
    dq_io : inout byte_t;
    dqs_io : inout std_logic_vector(0 downto 0);
    rb_n_i : in std_logic;
    wp_n_o : out std_logic
  );
end entity;

architecture rtl of onfi_phy_top is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
