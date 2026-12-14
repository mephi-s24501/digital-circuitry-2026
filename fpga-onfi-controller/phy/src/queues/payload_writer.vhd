library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.Onfi_Pkg.all;

entity payload_writer is
  generic (
    G_WIDTH : positive := 64
  );
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;
    byte_data_i    : in  byte_t;
    byte_valid_i   : in  std_logic;
    byte_ready_o   : out std_logic;
    flush_i        : in  std_logic;
    flush_ack_o    : out std_logic;
    clear_i        : in  std_logic;
    fifo_data_o    : out std_logic_vector(G_WIDTH - 1 downto 0);
    fifo_wr_en_o   : out std_logic;
    fifo_full_i    : in  std_logic;
    bytes_written_o : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of payload_writer is
begin

  -- Interface-only stub. The previous implementation is saved in
  -- backup/phy_full_2026-12-11/ outside the repository.

end architecture;
