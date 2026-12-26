library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;
  use work.Onfi_Pkg.all;
  use work.onfi_test_pkg.all;

-- Standalone Avalon-ST peer for the 29-request integration tester.
entity onfi_tester_tb is
  generic (
    MODE_G : string := "normal"
  );
end entity onfi_tester_tb;

architecture behavioral of onfi_tester_tb is
  constant CLK_PERIOD_C : time := 20 ns;

  -- Golden wire values for 16 KiB pages. No DUT header codec or HEX loader.
  type packet_t is record
    word0 : avlst_word_t;
    word1 : avlst_word_t;
  end record packet_t;

  type packets_t is array (positive range <>) of packet_t;

  constant REQUESTS_C : packets_t := (
     1 => (x"0000000002000190", x"FFFF000000000000"),
     2 => (x"0000000000000260", x"FFFF000000000000"),
     3 => (x"00000000040003EF", x"FFFF000000000001"),
     4 => (x"00000000040004EE", x"FFFF000000000001"),
     5 => (x"0000000002000590", x"FFFF000000000000"),
     6 => (x"0000000008000680", x"FFFF00000001C000"),
     7 => (x"0000000008000700", x"FFFF00000001C000"),
     8 => (x"0000000007000800", x"FFFF00000001C000"),
     9 => (x"00000000000009FF", x"FFFF000000000000"),
    10 => (x"0000000007000A00", x"FFFF00000001C000"),
    11 => (x"0000000002000B90", x"FFFF000000000000"),
    12 => (x"0000000000000C60", x"FFFF000000000000"),
    13 => (x"0000000001000D80", x"FFFF000000000000"),
    14 => (x"0000000001000E00", x"FFFF000000000000"),
    15 => (x"0000000008000F80", x"FFFF000000004000"),
    16 => (x"0000000008001000", x"FFFF000000004000"),
    17 => (x"0000000063001180", x"F00F000000008000"),
    18 => (x"0000000063001200", x"FFFF000000008000"),
    19 => (x"0000000080001380", x"FC7F00000000C000"),
    20 => (x"0000000080001400", x"FFFF00000000C000"),
    21 => (x"00000003F8001580", x"FFFF000000010000"),
    22 => (x"00000003F8001600", x"FFFF000000010000"),
    23 => (x"00000003FF001780", x"FFFF000000014000"),
    24 => (x"00000003FF001800", x"FFFF000000014000"),
    25 => (x"0000000001001980", x"F83F000000018000"),
    26 => (x"0000000001001A00", x"FFFF000000018000"),
    27 => (x"0000000008001B00", x"FFFF000000004000"),
    28 => (x"0000000080001C00", x"FFFF00000000C000"),
    29 => (x"00000003FF001D00", x"FFFF000000014000")
  );

  signal clk_s   : std_logic := '0';
  signal rst_ns  : std_logic := '0';
  signal req_s   : avlst_bus_t;
  signal rsp_s   : avlst_bus_t;
  signal test_id_s : std_logic_vector(7 downto 0) := (others => '0');

  -- data_NB.hex starts at N mod 256 and increments by one per byte.
  -- Masked read endpoints below are fixed golden values for these files.
  function data_byte(id : positive; offset : unsigned) return byte_t is
    variable seed_v : unsigned(7 downto 0);
  begin
    seed_v := unsigned(REQUESTS_C(id).word0(31 downto 24));

    case id is
      when 1 | 5 | 11 =>
        if offset = 0 then
          return x"2C";
        end if;

        return x"A4";
      when 3 | 4 =>
        if offset = 0 then
          return x"10";
        end if;

        return x"00";
      when 10 =>
        seed_v := x"08";  -- Seven bytes from the earlier eight-byte program.
      when 18 =>
        if offset = 0 then
          return x"03";
        elsif offset = 98 then
          return x"C0";
        end if;
      when 20 | 28 =>
        if offset = 0 then
          return x"00";
        elsif offset = 127 then
          return x"FC";
        end if;
      when 25 =>
        return x"FF";
      when 26 =>
        return x"38";  -- FF AND 3F AND F8 on the same byte.
      when others =>
        null;
    end case;

    return std_logic_vector(seed_v + offset(7 downto 0));
  end function data_byte;

begin
  clk_s  <= not clk_s after CLK_PERIOD_C / 2;
  rst_ns <= '1' after 100 ns;

  u_tester : entity work.onfi_controller_tester
    generic map (
      -- A stalled 1023-byte program takes 130 x 4 clocks (10.4 us).
      TIMEOUT_G => 20 us
    )
    port map (
      clk_i        => clk_s,
      rst_ni       => rst_ns,
      avlst_req_io => req_s,
      avlst_rsp_io => rsp_s
    );

  peer : process
    procedure expect_word(
      constant data : avlst_word_t;
      constant sop  : std_logic;
      constant eop  : std_logic
    ) is
    begin
      if MODE_G = "stall" then
        req_s.ready <= '0';
        wait until rising_edge(clk_s) and req_s.valid = '1';

        for cycle in 1 to 2 loop
          assert req_s.valid = '1' and req_s.data = data and req_s.sop = sop and req_s.eop = eop
            report "Unstable request under backpressure"
            severity failure;

          wait until rising_edge(clk_s);
        end loop;

        assert req_s.valid = '1' and req_s.data = data and req_s.sop = sop and req_s.eop = eop
          report "Dropped request under backpressure"
          severity failure;
      end if;

      req_s.ready <= '1';
      if MODE_G = "stall" then
        wait until rising_edge(clk_s);
      else
        wait until rising_edge(clk_s) and req_s.valid = '1';
      end if;

      assert req_s.valid = '1' and req_s.ready = '1'
        report "Missing request at handshake"
        severity failure;

      assert req_s.data = data and req_s.sop = sop and req_s.eop = eop
        report "Request mismatch, expected " & to_hstring(data) & ", got " & to_hstring(req_s.data)
        severity failure;

      req_s.ready <= '0';
    end procedure expect_word;

    procedure reply_word(
      constant data : avlst_word_t;
      constant sop  : std_logic;
      constant eop  : std_logic
    ) is
    begin
      if MODE_G = "stall" then
        wait until rising_edge(clk_s);
      end if;

      rsp_s.data  <= data;
      rsp_s.sop   <= sop;
      rsp_s.eop   <= eop;
      rsp_s.valid <= '1';

      loop
        wait until rising_edge(clk_s);

        assert req_s.valid = '0'
          report "Unexpected request while sending a response"
          severity failure;

        exit when rsp_s.ready = '1';
      end loop;

      rsp_s.valid <= '0';
      rsp_s.sop   <= '0';
      rsp_s.eop   <= '0';
    end procedure reply_word;

    procedure payload(constant id : positive; constant sending : boolean) is
      constant BYTES_C : positive := to_integer(unsigned(REQUESTS_C(id).word0(33 downto 24)));
      variable word_v  : avlst_word_t;
      variable eop_v   : std_logic;
    begin
      for i in 0 to BYTES_C - 1 loop
        if i mod 8 = 0 then
          word_v := (others => '0');
        end if;

        word_v(8 * (i mod 8) + 7 downto 8 * (i mod 8)) := data_byte(id, to_unsigned(i, 10));

        if i mod 8 = 7 or i = BYTES_C - 1 then
          if i = BYTES_C - 1 then
            eop_v := '1';
          else
            eop_v := '0';
          end if;

          if sending then
            if MODE_G = "bad_data" and id = 29 and eop_v = '1' then
              word_v(48) := not word_v(48);  -- Byte 1022, last valid lane.
            elsif MODE_G = "bad_mask" and id = 26 then
              word_v(7 downto 0) := x"FF";
            end if;

            reply_word(word_v, '0', eop_v);
          else
            expect_word(word_v, '0', eop_v);
          end if;
        end if;
      end loop;
    end procedure payload;

    procedure accept_request(constant id : positive) is
    begin
      test_id_s <= std_logic_vector(to_unsigned(id, test_id_s'length));
      expect_word(REQUESTS_C(id).word0, '1', '0');

      case id is
        when 3 | 6 | 13 | 15 | 17 | 19 | 21 | 23 | 25 =>
          expect_word(REQUESTS_C(id).word1, '0', '0');
          payload(id, false);
        when others =>
          expect_word(REQUESTS_C(id).word1, '0', '1');
      end case;

      report "PEER: request " & to_string(id) & " checked";
    end procedure accept_request;

    procedure respond(constant id : positive) is
      variable word0_v : avlst_word_t := REQUESTS_C(id).word0;
      variable word1_v : avlst_word_t := x"00000000FFFFE000";
    begin
      test_id_s <= std_logic_vector(to_unsigned(id, test_id_s'length));
      case id is
        when 2 | 3 | 6 | 9 | 12 | 13 | 15 | 17 | 19 | 21 | 23 | 25 =>
          word0_v(33 downto 24) := (others => '0');
        when 8 =>
          -- Odd-length read while DDR is enabled: error without payload.
          word0_v(33 downto 24) := (others => '0');
          word0_v(41 downto 34) := x"8D";
          word1_v := x"00000000FFFF0003";
        when others =>
          null;
      end case;

      if MODE_G = "bad_id" and id = 27 then
        word0_v(23 downto 8) := x"001C";
      elsif MODE_G = "bad_ddr" and id = 8 then
        word0_v(41 downto 34) := x"00";
      elsif MODE_G = "timeout" and id = 1 then
        wait;
      end if;

      reply_word(word0_v, '1', '0');

      if word0_v(33 downto 24) = "0000000000" then
        reply_word(word1_v, '0', '1');
      else
        reply_word(word1_v, '0', '0');
        payload(id, true);
      end if;
    end procedure respond;

  begin
    req_s.ready <= '0';
    rsp_s.data  <= (others => '0');
    rsp_s.valid <= '0';
    rsp_s.sop   <= '0';
    rsp_s.eop   <= '0';
    wait until rising_edge(clk_s) and rst_ns = '1';

    for id in 1 to 26 loop
      accept_request(id);
      respond(id);
    end loop;

    -- Withhold every queued response until all three reads have arrived.
    for id in 27 to 29 loop
      accept_request(id);
    end loop;

    report "PEER: all 29 requests checked, three reads queued";

    for id in 27 to 29 loop
      respond(id);
    end loop;

    wait;
  end process peer;

  watchdog : process
  begin
    wait for 100 us;

    assert false
      report "Testbench timeout"
      severity failure;
  end process watchdog;
end architecture behavioral;
