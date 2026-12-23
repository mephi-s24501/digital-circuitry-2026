library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

-- Формирование виртуального 10 МГц такта NAND из 100 МГц clk_logic.
-- phase_o: 0..9 — номер такта clk_logic внутри периода 100 нс.
-- clk_onfi_ref_o: свободный опорный меандр 10 МГц для sync-автоматов.
-- nand_clk_o: такт на пине NAND CLK, паркуется в 1 при clk_en_i = '0'.
entity OnfiPhaseGen is
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;
    clk_en_i       : in  std_logic;
    phase_o        : out std_logic_vector(3 downto 0);
    clk_onfi_ref_o : out std_logic;
    nand_clk_o     : out std_logic
  );
end entity;

architecture rtl of OnfiPhaseGen is

  signal phase_r     : std_logic_vector(3 downto 0) := (others => '0');
  signal ref_clk_r   : std_logic;
  signal nand_clk_r  : std_logic;

begin

  phase_clock : process (clk_i, rst_ni)
    variable next_phase_v : natural range 0 to 9;
  begin
    if rst_ni = '0' then
      phase_r    <= conv_std_logic_vector(9, phase_r'length);
      ref_clk_r  <= '0';
      nand_clk_r <= '1';
    elsif rising_edge(clk_i) then
      if phase_r = 9 then
        next_phase_v := 0;
      else
        next_phase_v := conv_integer(phase_r) + 1;
      end if;

      phase_r <= conv_std_logic_vector(next_phase_v, phase_r'length);

      if next_phase_v < 5 then
        ref_clk_r <= '1';
      else
        ref_clk_r <= '0';
      end if;

      if clk_en_i = '0' then
        nand_clk_r <= '1';
      elsif next_phase_v < 5 then
        nand_clk_r <= '1';
      else
        nand_clk_r <= '0';
      end if;
    end if;
  end process phase_clock;

  phase_o        <= phase_r;
  clk_onfi_ref_o <= ref_clk_r;
  nand_clk_o     <= nand_clk_r;

end architecture;
