library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;

entity AsyncFifo is
  generic (
    DATA_WIDTH_G    : positive := 64;
    ADDRESS_WIDTH_G : positive := 4
  );
  port (
    nrst_i       : in  std_logic;
    wr_clk_i     : in  std_logic;
    rd_clk_i     : in  std_logic;
    wr_req_i     : in  std_logic;
    rd_req_i     : in  std_logic;
    write_data_i : in  std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    read_data_o  : out std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    wr_full_o    : out std_logic;
    rd_empty_o   : out std_logic;
    wr_usedw_o   : out std_logic_vector(ADDRESS_WIDTH_G downto 0);
    rd_usedw_o   : out std_logic_vector(ADDRESS_WIDTH_G downto 0)
  );
end entity;

architecture rtl of AsyncFifo is
  subtype pointer_t is std_logic_vector(ADDRESS_WIDTH_G downto 0);
  type memory_t is array (0 to 2 ** ADDRESS_WIDTH_G - 1) of
    std_logic_vector(DATA_WIDTH_G - 1 downto 0);

  -- Содержимое RAM после сброса скрыто до первого принятого чтения.
  signal memory_s : memory_t;

  -- Сторона записи: wr_clk.
  signal wr_bin_s : pointer_t := (others => '0');
  signal wr_bin_next_s : pointer_t := (others => '0');
  signal wr_gray_s : pointer_t := (others => '0');
  signal wr_gray_next_s : pointer_t := (others => '0');
  signal rd_gray_wr_sync1_s : pointer_t := (others => '0');
  signal rd_gray_wr_sync2_s : pointer_t := (others => '0');
  signal wr_full_s : std_logic := '1';
  signal wr_accept_s : std_logic := '0';

  -- Сторона чтения: rd_clk.
  signal rd_bin_s : pointer_t := (others => '0');
  signal rd_bin_next_s : pointer_t := (others => '0');
  signal rd_gray_s : pointer_t := (others => '0');
  signal rd_gray_next_s : pointer_t := (others => '0');
  signal wr_gray_rd_sync1_s : pointer_t := (others => '0');
  signal wr_gray_rd_sync2_s : pointer_t := (others => '0');
  signal rd_empty_s : std_logic := '1';
  signal rd_empty_next_s : std_logic := '1';
  signal rd_accept_s : std_logic := '0';
  signal memory_read_s : std_logic_vector(DATA_WIDTH_G - 1 downto 0) := (others => '0');
  signal read_data_valid_s : std_logic := '0';

  -- Вспомогательные функции.
  function gray_to_binary(value : std_logic_vector) return std_logic_vector is
    variable result_v : std_logic_vector(value'range);
  begin
    result_v(result_v'high) := value(value'high);
    for bit_index in result_v'high - 1 downto result_v'low loop
      result_v(bit_index) := result_v(bit_index + 1) xor value(bit_index);
    end loop;
    return result_v;
  end function;

begin
  -- Сторона записи: приём, указатели, CDC, управление, память и выходы.
  wr_accept_s <= wr_req_i and not wr_full_s;
  wr_bin_next_s <= wr_bin_s + "1" when wr_accept_s = '1' else wr_bin_s;
  wr_gray_next_s <= wr_bin_next_s xor SHR(wr_bin_next_s, "1");
  wr_full_o <= wr_full_s;

  -- Сторона чтения: приём, указатели, CDC, управление, память и выходы.
  rd_accept_s <= rd_req_i and not rd_empty_s;
  rd_bin_next_s <= rd_bin_s + "1" when rd_accept_s = '1' else rd_bin_s;
  rd_gray_next_s <= rd_bin_next_s xor SHR(rd_bin_next_s, "1");
  rd_empty_next_s <= '1' when rd_gray_next_s = wr_gray_rd_sync2_s else '0';

  rd_empty_o <= rd_empty_s;
  read_data_o <= memory_read_s when read_data_valid_s = '1' else (others => '0');

  read_pointer_to_write : process(wr_clk_i, nrst_i)
  begin
    if nrst_i = '0' then
      rd_gray_wr_sync1_s <= (others => '0');
      rd_gray_wr_sync2_s <= (others => '0');
    elsif rising_edge(wr_clk_i) then
      rd_gray_wr_sync1_s <= rd_gray_s;
      rd_gray_wr_sync2_s <= rd_gray_wr_sync1_s;
    end if;
  end process read_pointer_to_write;

  write_control : process(wr_clk_i, nrst_i)
    variable usedw_next_v : pointer_t;
  begin
    if nrst_i = '0' then
      wr_bin_s <= (others => '0');
      wr_gray_s <= (others => '0');
      wr_usedw_o <= (others => '0');
      wr_full_s <= '1';
    elsif rising_edge(wr_clk_i) then
      wr_bin_s <= wr_bin_next_s;
      wr_gray_s <= wr_gray_next_s;
      usedw_next_v := wr_bin_next_s - gray_to_binary(rd_gray_wr_sync2_s);
      wr_usedw_o <= usedw_next_v;
      -- Число занятых слов лежит в диапазоне 0..2**address_width_g.
      wr_full_s <= usedw_next_v(ADDRESS_WIDTH_G);
    end if;
  end process write_control;

  memory_write : process(wr_clk_i)
  begin
    if rising_edge(wr_clk_i) then
      if wr_accept_s = '1' then
        memory_s(CONV_INTEGER(wr_bin_s(ADDRESS_WIDTH_G - 1 downto 0))) <= write_data_i;
      end if;
    end if;
  end process memory_write;


  write_pointer_to_read : process(rd_clk_i, nrst_i)
  begin
    if nrst_i = '0' then
      wr_gray_rd_sync1_s <= (others => '0');
      wr_gray_rd_sync2_s <= (others => '0');
    elsif rising_edge(rd_clk_i) then
      wr_gray_rd_sync1_s <= wr_gray_s;
      wr_gray_rd_sync2_s <= wr_gray_rd_sync1_s;
    end if;
  end process write_pointer_to_read;

  read_control : process(rd_clk_i, nrst_i)
  begin
    if nrst_i = '0' then
      rd_bin_s <= (others => '0');
      rd_gray_s <= (others => '0');
      rd_empty_s <= '1';
      rd_usedw_o <= (others => '0');
      read_data_valid_s <= '0';
    elsif rising_edge(rd_clk_i) then
      rd_bin_s <= rd_bin_next_s;
      rd_gray_s <= rd_gray_next_s;
      rd_empty_s <= rd_empty_next_s;
      rd_usedw_o <= gray_to_binary(wr_gray_rd_sync2_s) - rd_bin_next_s;
      if rd_accept_s = '1' then
        read_data_valid_s <= '1';
      end if;
    end if;
  end process read_control;

  memory_read : process(rd_clk_i)
  begin
    if rising_edge(rd_clk_i) then
      -- Принятое чтение выставляет текущее слово после фронта.
      if rd_accept_s = '1' then
        memory_read_s <= memory_s(CONV_INTEGER(rd_bin_s(ADDRESS_WIDTH_G - 1 downto 0)));
      end if;
    end if;
  end process memory_read;

end architecture;
