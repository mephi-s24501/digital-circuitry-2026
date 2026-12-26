library ieee;
use ieee.std_logic_1164.all;
entity tb_fsm_phy_pins is
end entity;

architecture sim of tb_fsm_phy_pins is
  subtype byte_t is std_logic_vector(7 downto 0);
  type bytes_t is array (natural range <>) of byte_t;
  constant PROGRAM_BYTES_C : bytes_t := (x"7F", x"02", x"03", x"04", x"05", x"06", x"07", x"08", x"00");
  constant FEATURE_BYTES_C : bytes_t := (x"3C", x"A5", x"00", x"7E");
  constant SYNC_PERIOD_C : time := 10 ns;
  constant SYNC_READ_ACCESS_C : time := 20 ns;

  signal ce_n_s : std_logic;
  signal cle_s : std_logic;
  signal ale_s : std_logic;
  signal we_n_s : std_logic;
  signal re_n_s : std_logic;
  signal wp_n_s : std_logic;
  signal rb_n_s : std_logic := '1';
  signal dq_s : std_logic_vector(7 downto 0);
  signal dqs_s : std_logic_vector(0 downto 0);
begin
  harness : entity work.tb_fsm_real_phy
    port map (
      nand_ce_n_o => ce_n_s,
      nand_cle_o => cle_s,
      nand_ale_o => ale_s,
      nand_we_n_o => we_n_s,
      nand_re_n_o => re_n_s,
      nand_wp_n_o => wp_n_s,
      nand_rb_n_i => rb_n_s,
      nand_dq_io => dq_s,
      nand_dqs_io => dqs_s
    );

  -- Линейный сценарий с эталонными циклами на пинах PHY.
  pin_stimulus : process
    procedure expect_write(data : byte_t; cle, ale : std_logic) is
    begin
      wait until falling_edge(we_n_s) and ce_n_s = '0';
      wait until rising_edge(we_n_s);
      assert ce_n_s = '0' and cle_s = cle and ale_s = ale and dq_s = data
        report "Unexpected PHY write: DQ=" & to_hstring(dq_s) &
               ", expected " & to_hstring(data)
        severity failure;
    end procedure;

    procedure expect_address(address_bytes : bytes_t) is
    begin
      for i in address_bytes'range loop
        expect_write(address_bytes(i), '0', '1');
      end loop;
    end procedure;

    procedure busy_pulse is
    begin
      rb_n_s <= '0' after 20 ns, '1' after 220 ns;
    end procedure;

    procedure drive_async_read(data : bytes_t) is
    begin
      for i in data'range loop
        wait until falling_edge(re_n_s) and ce_n_s = '0';
        dq_s <= data(i);
        wait until rising_edge(re_n_s);
        dq_s <= (others => 'Z');
      end loop;
    end procedure;
  begin
    dq_s <= (others => 'Z');
    dqs_s <= (others => 'Z');

    expect_write(x"FF", '1', '0');
    busy_pulse;

    expect_write(x"80", '1', '0');
    expect_address((x"00", x"00", x"00", x"00", x"00"));
    for i in PROGRAM_BYTES_C'range loop
      expect_write(PROGRAM_BYTES_C(i), '0', '0');
    end loop;
    expect_write(x"10", '1', '0');
    busy_pulse;
    expect_write(x"70", '1', '0');
    drive_async_read((0 => x"E0"));

    expect_write(x"00", '1', '0');
    expect_address((x"00", x"00", x"00", x"00", x"00"));
    expect_write(x"30", '1', '0');
    busy_pulse;
    drive_async_read((x"81", x"23", x"45", x"67", x"89", x"AB", x"CD", x"EF", x"5A"));

    expect_write(x"EF", '1', '0');
    expect_address((0 => x"01"));
    expect_write(x"15", '0', '0');
    for i in 1 to 3 loop
      expect_write(x"00", '0', '0');
    end loop;
    busy_pulse;

    -- После Set Features WE# становится тактом. CMD/ADDR передаются по фронту.
    wait until rising_edge(we_n_s) and ce_n_s = '0' and cle_s = '1';
    assert ale_s = '0' and dq_s = x"EE" report "Expected Get Features command" severity failure;
    wait until rising_edge(we_n_s) and ce_n_s = '0' and ale_s = '1';
    assert cle_s = '0' and dq_s = x"01" report "Unexpected Get Features address" severity failure;
    busy_pulse;

    -- В режиме Repeat Bytes на каждом периоде CLK передаётся один и тот же байт на обоих полутактах.
    wait until rising_edge(we_n_s) and ce_n_s = '0' and
      cle_s = '1' and ale_s = '1' and re_n_s = '0';
    wait for SYNC_READ_ACCESS_C;
    for i in FEATURE_BYTES_C'range loop
      dq_s <= FEATURE_BYTES_C(i);
      wait for SYNC_PERIOD_C;
    end loop;
    dq_s <= (others => 'Z');
    wait;
  end process pin_stimulus;
end architecture;
