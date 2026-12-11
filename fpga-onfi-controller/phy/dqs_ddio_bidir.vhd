library ieee;
use ieee.std_logic_1164.all;

library altera_mf;
use altera_mf.altera_mf_components.all;

entity dqs_ddio_bidir is
  port (
    aclr        : in  std_logic;
    datain_h    : in  std_logic;
    datain_l    : in  std_logic;
    inclock     : in  std_logic;
    inclocken   : in  std_logic;
    oe          : in  std_logic;
    outclock    : in  std_logic;
    outclocken  : in  std_logic;
    dataout_h   : out std_logic;
    dataout_l   : out std_logic;
    padio       : inout std_logic_vector(0 downto 0)
  );
end entity;

architecture rtl of dqs_ddio_bidir is

  signal datain_h_s : std_logic_vector(0 downto 0);
  signal datain_l_s : std_logic_vector(0 downto 0);
  signal dataout_h_s : std_logic_vector(0 downto 0);
  signal dataout_l_s : std_logic_vector(0 downto 0);

begin

  datain_h_s(0) <= datain_h;
  datain_l_s(0) <= datain_l;
  dataout_h     <= dataout_h_s(0);
  dataout_l     <= dataout_l_s(0);

  ddio_bidir_inst : ALTDDIO_BIDIR
    generic map (
      width                   => 1,
      intended_device_family  => "Cyclone 10 LP",
      implement_input_in_lcell => "OFF",
      invert_output           => "OFF",
      oe_reg                  => "UNREGISTERED",
      power_up_high           => "OFF",
      extend_oe_disable       => "OFF"
    )
    port map (
      datain_h   => datain_h_s,
      datain_l   => datain_l_s,
      inclock    => inclock,
      inclocken  => inclocken,
      oe         => oe,
      outclock   => outclock,
      outclocken => outclocken,
      dataout_h  => dataout_h_s,
      dataout_l  => dataout_l_s,
      padio      => padio
    );

end architecture;
