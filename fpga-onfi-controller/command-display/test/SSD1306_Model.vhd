library ieee;
  use ieee.std_logic_1164.all;

-- Simulates ACK behavior of SSD1306,
-- After the 8th SCL rising edge of a byte,
-- it pulls SDA low on the next SCL falling edge — this is the ACK bit.
entity SSD1306_Model is
  port (
    sda_i : in  std_logic;
    scl_i : in  std_logic;
    ack_o : out std_logic
  );
end entity SSD1306_Model;

architecture behavioral of SSD1306_Model is

  signal bit_cnt_s : natural range 0 to 8 := 0;
  signal ack_held_s : boolean := false;

begin

  ack_o <= '0' when ack_held_s else 'Z';

  model : process (sda_i, scl_i) is
  begin

    if rising_edge(scl_i) then
      if (bit_cnt_s < 8) then
        bit_cnt_s <= bit_cnt_s + 1;
      end if;
    elsif falling_edge(scl_i) then
      if (bit_cnt_s = 8 and not ack_held_s) then
        ack_held_s <= true;
      elsif ack_held_s then
        ack_held_s <= false;
        bit_cnt_s  <= 0;
      end if;
    elsif rising_edge(sda_i) and (To_X01(scl_i) = '1') then
      ack_held_s <= false;
      bit_cnt_s  <= 0;
    elsif falling_edge(sda_i) and (To_X01(scl_i) = '1') then
      ack_held_s <= false;
      bit_cnt_s  <= 0;
    end if;

  end process model;

end architecture behavioral;
