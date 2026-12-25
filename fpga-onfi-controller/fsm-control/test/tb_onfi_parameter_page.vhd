library ieee;
use ieee.std_logic_1164.all;

entity tb_onfi_parameter_page is
end entity;

architecture sim of tb_onfi_parameter_page is
  type words_t is array (0 to 31) of std_logic_vector(63 downto 0);
  constant PAGE_0_C : words_t := (
    0 => x"0000000049464E4F",
    1 => x"0000000000000000",
    2 => x"0000000000000000",
    3 => x"0000000000000000",
    4 => x"0000000000000000",
    5 => x"0000000000000000",
    6 => x"0000000000000000",
    7 => x"0000000000000000",
    8 => x"0000000000000000",
    9 => x"0000000000000000",
    10 => x"0000000000000800",
    11 => x"0000004000000000",
    12 => x"0000230100000400",
    13 => x"0000000000000000",
    14 => x"0000000000000000",
    15 => x"0000000000000000",
    16 => x"0000000000000000",
    17 => x"0000000000000000",
    18 => x"0000000000000000",
    19 => x"0000000000000000",
    20 => x"0000000000000000",
    21 => x"0000000000000000",
    22 => x"0000000000000000",
    23 => x"0000000000000000",
    24 => x"0000000000000000",
    25 => x"0000000000000000",
    26 => x"0000000000000000",
    27 => x"0000000000000000",
    28 => x"0000000000000000",
    29 => x"0000000000000000",
    30 => x"0000000000000000",
    31 => x"31AF000000000000"
  );
  constant PAGE_1_C : words_t := (
    0 => x"0000000049464E4F",
    1 => x"0000000000000000",
    2 => x"0000000000000000",
    3 => x"0000000000000000",
    4 => x"0000000000000000",
    5 => x"0000000000000000",
    6 => x"0000000000000000",
    7 => x"0000000000000000",
    8 => x"0000000000000000",
    9 => x"0000000000000000",
    10 => x"0000000000004000",
    11 => x"0000020000000000",
    12 => x"0000230100000890",
    13 => x"0000000000000000",
    14 => x"0000000000000000",
    15 => x"0000000000000000",
    16 => x"0000000000000000",
    17 => x"0000000000000000",
    18 => x"0000000000000000",
    19 => x"0000000000000000",
    20 => x"0000000000000000",
    21 => x"0000000000000000",
    22 => x"0000000000000000",
    23 => x"0000000000000000",
    24 => x"0000000000000000",
    25 => x"0000000000000000",
    26 => x"0000000000000000",
    27 => x"0000000000000000",
    28 => x"0000000000000000",
    29 => x"0000000000000000",
    30 => x"0000000000000000",
    31 => x"5190000000000000"
  );
  constant PAGE_2_C : words_t := (
    0 => x"0000000049464E4F",
    1 => x"0000000000000000",
    2 => x"0000000000000000",
    3 => x"0000000000000000",
    4 => x"0000000000000000",
    5 => x"0000000000000000",
    6 => x"0000000000000000",
    7 => x"0000000000000000",
    8 => x"0000000000000000",
    9 => x"0000000000000000",
    10 => x"0000000000000800",
    11 => x"0000006000000000",
    12 => x"0000230100000400",
    13 => x"0000000000000000",
    14 => x"0000000000000000",
    15 => x"0000000000000000",
    16 => x"0000000000000000",
    17 => x"0000000000000000",
    18 => x"0000000000000000",
    19 => x"0000000000000000",
    20 => x"0000000000000000",
    21 => x"0000000000000000",
    22 => x"0000000000000000",
    23 => x"0000000000000000",
    24 => x"0000000000000000",
    25 => x"0000000000000000",
    26 => x"0000000000000000",
    27 => x"0000000000000000",
    28 => x"0000000000000000",
    29 => x"0000000000000000",
    30 => x"0000000000000000",
    31 => x"B392000000000000"
  );
  constant BAD_SIGNATURE_C : words_t := (
    0 => x"0000000049464E50",
    1 => x"0000000000000000",
    2 => x"0000000000000000",
    3 => x"0000000000000000",
    4 => x"0000000000000000",
    5 => x"0000000000000000",
    6 => x"0000000000000000",
    7 => x"0000000000000000",
    8 => x"0000000000000000",
    9 => x"0000000000000000",
    10 => x"0000000000000800",
    11 => x"0000004000000000",
    12 => x"0000230100000400",
    13 => x"0000000000000000",
    14 => x"0000000000000000",
    15 => x"0000000000000000",
    16 => x"0000000000000000",
    17 => x"0000000000000000",
    18 => x"0000000000000000",
    19 => x"0000000000000000",
    20 => x"0000000000000000",
    21 => x"0000000000000000",
    22 => x"0000000000000000",
    23 => x"0000000000000000",
    24 => x"0000000000000000",
    25 => x"0000000000000000",
    26 => x"0000000000000000",
    27 => x"0000000000000000",
    28 => x"0000000000000000",
    29 => x"0000000000000000",
    30 => x"0000000000000000",
    31 => x"73B0000000000000"
  );
  function with_cycles(col_row : std_logic_vector(7 downto 0); crc : std_logic_vector(15 downto 0)) return words_t is
    variable result_v : words_t := PAGE_1_C;
  begin
    result_v(12)(47 downto 40) := col_row;
    result_v(31)(63 downto 48) := crc;
    return result_v;
  end function;
  constant PAGE_SHORT_ROW_C : words_t := with_cycles(x"22", x"BB3F");
  constant PAGE_COL3_ROW4_C : words_t := with_cycles(x"34", x"6E05");
  constant PAGE_COL4_ROW4_C : words_t := with_cycles(x"44", x"BA20");
  constant PAGE_COL5_ROW4_C : words_t := with_cycles(x"54", x"90F7");
  function with_page_size(page_size : std_logic_vector(31 downto 0); crc : std_logic_vector(15 downto 0)) return words_t is
    variable result_v : words_t := PAGE_COL4_ROW4_C;
  begin
    result_v(10)(31 downto 0) := page_size;
    result_v(31)(63 downto 48) := crc;
    return result_v;
  end function;
  constant PAGE_MAX_C : words_t := with_page_size(x"00010000", x"8B11");
  constant PAGE_TOO_LARGE_C : words_t := with_page_size(x"00020000", x"2DB7");
  function with_large_block(blocks : std_logic_vector(31 downto 0); crc : std_logic_vector(15 downto 0))
    return words_t is
    variable result_v : words_t := with_cycles(x"24", crc);
  begin
    result_v(11)(63 downto 32) := x"80000000";
    result_v(12)(31 downto 0) := blocks;
    return result_v;
  end function;
  constant PAGE_FULL_ROW_C : words_t := with_large_block(x"00000002", x"8A23");
  constant PAGE_OVERFLOW_C : words_t := with_large_block(x"00000003", x"E823");
  signal clk_s : std_logic := '0';
  signal rst_n_s : std_logic := '0';
  signal start_s : std_logic := '0';
  signal word_valid_s : std_logic := '0';
  signal word_s : std_logic_vector(63 downto 0) := (others => '0');
  signal lun_pages_s : std_logic_vector(32 downto 0);
  signal done_s : std_logic;
  signal valid_s : std_logic;
  signal page_s : std_logic_vector(31 downto 0);
  signal pages_s : std_logic_vector(31 downto 0);
  signal blocks_s : std_logic_vector(31 downto 0);
  signal col_s : std_logic_vector(3 downto 0);
  signal row_s : std_logic_vector(3 downto 0);
begin
  clk_s <= not clk_s after 5 ns;
  dut : entity work.onfi_parameter_page
    port map (
      clk_i => clk_s,
      rst_ni => rst_n_s,
      start_i => start_s,
      word_valid_i => word_valid_s,
      word_i => word_s,
      done_o => done_s,
      valid_o => valid_s,
      page_bytes_o => page_s,
      pages_per_block_o => pages_s,
      blocks_per_lun_o => blocks_s,
      lun_pages_o => lun_pages_s,
      column_cycles_o => col_s,
      row_cycles_o => row_s
    );
  stimulus : process
    procedure feed(page : words_t; corrupt : boolean; expected : std_logic;
                   corrupt_crc : boolean := false) is
    begin
      start_s <= '1';
      wait until rising_edge(clk_s);
      start_s <= '0';
      for i in 0 to 31 loop
        word_s <= page(i);
        if corrupt and i = 13 then
          word_s <= not page(i);
        elsif corrupt_crc and i = 31 then
          word_s <= page(i) xor x"0100000000000000";
        end if;
        word_valid_s <= '1';
        wait until rising_edge(clk_s);
        word_valid_s <= '0';
        wait until rising_edge(clk_s);
      end loop;
      wait for 1 ns;
      assert valid_s = expected report "Parameter Page acceptance mismatch" severity failure;
    end procedure;
  begin
    wait for 20 ns;
    rst_n_s <= '1';
    feed(PAGE_0_C, false, '1');
    assert page_s = x"00000800" and pages_s = x"00000040" and blocks_s = x"00000400" and
           col_s = x"2" and row_s = x"3" report "Decoded geometry mismatch" severity failure;
    assert lun_pages_s = ('0' & x"00010000") severity failure;
    feed(PAGE_1_C, false, '1');
    assert lun_pages_s = ('0' & x"00112000") severity failure;
    assert page_s = x"00004000" and pages_s = x"00000200" and blocks_s = x"00000890" and
           col_s = x"2" and row_s = x"3" report "Large geometry mismatch" severity failure;
    feed(PAGE_COL3_ROW4_C, false, '1');
    assert col_s = x"3" and row_s = x"4" report "COL=3 ROW=4 rejected" severity failure;
    feed(PAGE_COL4_ROW4_C, false, '1');
    assert col_s = x"4" and row_s = x"4" report "COL=4 ROW=4 rejected" severity failure;
    feed(PAGE_COL5_ROW4_C, false, '0');
    feed(PAGE_MAX_C, false, '1');
    assert page_s = x"00010000" and col_s = x"4" report "Maximum page rejected" severity failure;
    feed(PAGE_TOO_LARGE_C, false, '0');
    feed(PAGE_0_C, true, '0');
    feed(PAGE_0_C, false, '0', true);
    -- Общий сброс во время получения страницы очищает результат и индекс.
    start_s <= '1';
    wait until rising_edge(clk_s);
    start_s <= '0';
    for i in 0 to 10 loop
      word_s <= PAGE_0_C(i);
      word_valid_s <= '1';
      wait until rising_edge(clk_s);
    end loop;
    word_valid_s <= '0';
    rst_n_s <= '0';
    wait for 1 ns;
    assert valid_s = '0' report "Reset did not clear Parameter Page validity" severity failure;
    wait until rising_edge(clk_s);
    rst_n_s <= '1';
    feed(PAGE_0_C, false, '1');
    feed(BAD_SIGNATURE_C, false, '0');
    feed(PAGE_2_C, false, '0');
    -- Повреждённую первую копию пропускаем, вторую сохраняем,
    -- последующие копии не должны менять выбранную геометрию.
    start_s <= '1';
    wait until rising_edge(clk_s);
    start_s <= '0';
    for i in 0 to 95 loop
      if i < 32 then
        if i = 13 then
          word_s <= not PAGE_0_C(i mod 32);
        else
          word_s <= PAGE_0_C(i mod 32);
        end if;
      elsif i < 64 then
        word_s <= PAGE_1_C(i mod 32);
      else
        word_s <= PAGE_0_C(i mod 32);
      end if;
      word_valid_s <= '1';
      wait until rising_edge(clk_s);
      word_valid_s <= '0';
      wait until rising_edge(clk_s);
    end loop;
    wait for 1 ns;
    assert valid_s = '1' and page_s = x"00004000" and pages_s = x"00000200" and
           blocks_s = x"00000890" report "Redundant Parameter Page selection failed" severity failure;
    feed(PAGE_SHORT_ROW_C, false, '0');
    feed(PAGE_OVERFLOW_C, false, '0');
    start_s <= '1';
    wait until rising_edge(clk_s);
    start_s <= '0';
    word_valid_s <= '1';
    for i in 0 to 95 loop
      if i < 32 then
        word_s <= PAGE_SHORT_ROW_C(i);
      elsif i < 64 then
        word_s <= PAGE_OVERFLOW_C(i mod 32);
      else
        word_s <= PAGE_FULL_ROW_C(i mod 32);
      end if;
      wait until rising_edge(clk_s);
    end loop;
    word_valid_s <= '0';
    wait for 1 ns;
    assert done_s = '1' and valid_s = '1' and lun_pages_s = ('1' & x"00000000")
      report "Third copy with exactly 2**32 pages rejected" severity failure;
    report "PASS: Parameter Page CRC and supported geometry" severity note;
    std.env.finish;
  end process stimulus;
end architecture;
