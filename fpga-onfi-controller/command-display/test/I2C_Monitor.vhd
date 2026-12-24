library ieee;
  use ieee.std_logic_1164.all;
  use std.env.all;
  use std.textio.all;
  use work.Tb_Utils_Pkg.all;

-- Note: I2C monitor doesn't report ACKs.
-- Use SSD1306_Model for that.
entity I2C_Monitor is
  generic (
    TESTER_NAME_G : string;
    LAST_SHOT_G   : natural;
    IMG_NAMES_G   : img_name_map_t(0 to LAST_SHOT_G)
  );
  port (
    sda_i       : in  std_logic;
    scl_i       : in  std_logic;
    shot_i      : in  natural;
    frame_cnt_o : out natural
  );
end entity I2C_Monitor;

architecture behavioral of I2C_Monitor is
  constant GDDRAM_BYTES_C : natural := 128 * 8;

  signal frame_cnt_s : natural := 0;

  function img_name(shot : natural) return string is
  begin
    return name_to_string(IMG_NAMES_G(shot));
  end function img_name;

begin

  frame_cnt_o <= frame_cnt_s;

  monitor : process (sda_i, scl_i) is

    variable bit_cnt_v  : natural range 0 to 7           := 0;
    variable byte_v     : std_logic_vector(7 downto 0)   := (others => '0');
    variable byte_cnt_v : natural                        := 0;
    variable data_cnt_v : natural                        := 0;
    variable shot_v     : natural range 0 to LAST_SHOT_G := 0;
    variable in_data_v  : boolean                        := false;
    variable in_ack_v   : boolean                        := false;

    file     img_f : text;
    variable l_v   : line;

  begin

    if rising_edge(scl_i) then
      if in_ack_v then
        -- ACK clock: bit already handled on the 8th rising edge.
        in_ack_v := false;
      else
        byte_v := byte_v(6 downto 0) & To_X01(sda_i);

        if (bit_cnt_v /= 7) then
          bit_cnt_v := bit_cnt_v + 1;
        else
          bit_cnt_v := 0;
          in_ack_v  := true;

          if (byte_cnt_v = 0) then
            null; -- slave address
          elsif (byte_cnt_v = 1) then
            if (byte_v = x"40") then
              shot_v     := shot_i;
              file_open(img_f, img_name(shot_v), WRITE_MODE);
              in_data_v  := true;
              data_cnt_v := 0;
            end if;
          elsif (in_data_v and data_cnt_v < GDDRAM_BYTES_C) then
            write(l_v, to_hstring(byte_v));
            writeline(img_f, l_v);
            data_cnt_v := data_cnt_v + 1;

            if (data_cnt_v = GDDRAM_BYTES_C) then
              file_close(img_f);
              in_data_v   := false;
              frame_cnt_s   <= frame_cnt_s + 1;
              report TESTER_NAME_G & ": wrote " & integer'image(GDDRAM_BYTES_C) &
                     " bytes to " & img_name(shot_v)
                severity note;

              if (shot_v = LAST_SHOT_G) then
                finish;
              end if;
            end if;
          end if;

          byte_cnt_v := byte_cnt_v + 1;
        end if;
      end if;
    end if;

    -- START/STOP change SDA while SCL is high; only START starts a byte.
    if sda_i'event and To_X01(scl_i) = '1' then
      if (To_X01(sda_i) = '1' and in_data_v) then
        file_close(img_f);
        in_data_v   := false;
        frame_cnt_s   <= frame_cnt_s + 1;
        report TESTER_NAME_G & ": exported " & integer'image(data_cnt_v) &
               " bytes to " & img_name(shot_v)
          severity note;

        if (data_cnt_v /= GDDRAM_BYTES_C) then
          report TESTER_NAME_G & ": frame ended after " & integer'image(data_cnt_v) &
                 " bytes, expected " & integer'image(GDDRAM_BYTES_C)
            severity warning;
        end if;

        if (shot_v = LAST_SHOT_G) then
          finish;
        end if;
      end if;

      bit_cnt_v  := 0;
      in_ack_v   := false;
      byte_cnt_v := 0;
      byte_v     := (others => '0');
      if To_X01(sda_i) = '0' then
        in_data_v := false;
      end if;
    end if;

  end process monitor;

end architecture behavioral;
