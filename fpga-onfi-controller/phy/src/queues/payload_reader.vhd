library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

entity payload_reader is
  generic (G_WIDTH : positive := 64);
  port (
    clk_i        : in  std_logic;
    rst_ni       : in  std_logic;
    start_i      : in  std_logic;
    byte_count_i : in  natural range 0 to 65565;
    fifo_data_i  : in  std_logic_vector(G_WIDTH - 1 downto 0);
    fifo_empty_i : in  std_logic;
    fifo_rd_en_o : out std_logic;
    byte_data_o  : out byte_t;
    byte_valid_o : out std_logic;
    byte_ready_i : in  std_logic
  );
end entity;

architecture rtl of payload_reader is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
