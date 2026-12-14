library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;

entity async_fifo is
  generic (
    data_width_g    : positive := 64;
    address_width_g : positive := 4
  );
  port (
    nRst         : in  std_logic;
    wr_clk       : in  std_logic;
    rd_clk       : in  std_logic;
    wr_req       : in  std_logic;
    rd_req       : in  std_logic;
    write_data_i : in  std_logic_vector(data_width_g - 1 downto 0);
    read_data_o  : out std_logic_vector(data_width_g - 1 downto 0);
    wr_full      : out std_logic;
    rd_empty     : out std_logic;
    wr_usedw     : out std_logic_vector(address_width_g downto 0);
    rd_usedw     : out std_logic_vector(address_width_g downto 0)
  );
end entity;

architecture rtl of async_fifo is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
