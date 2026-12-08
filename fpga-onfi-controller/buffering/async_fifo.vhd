library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;

entity async_fifo is
  generic (
    DATA_WIDTH_G    : positive := 64;
    ADDRESS_WIDTH_G : positive := 4
  );
  port (
    nRst_ni      : in  std_logic;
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

architecture rtl of async_fifo is
  subtype pointer_t is std_logic_vector(ADDRESS_WIDTH_G downto 0);
  type memory_t is array (0 to 2 ** ADDRESS_WIDTH_G - 1) of
    std_logic_vector(DATA_WIDTH_G - 1 downto 0);

  -- Содержимое RAM после сброса скрыто до появления первого слова.
  signal memory_r : memory_t;

  -- Сторона записи: wr_clk.
  signal wr_bin_r, wr_bin_next : pointer_t;
  signal wr_gray_r, wr_gray_next : pointer_t;
  signal rd_gray_wr_sync1_r, rd_gray_wr_sync2_r : pointer_t;
  signal wr_full_r, wr_accept : std_logic;

  -- Сторона чтения: rd_clk.
  signal rd_bin_r, rd_bin_next : pointer_t;
  signal rd_gray_r, rd_gray_next : pointer_t;
  signal wr_gray_rd_sync1_r, wr_gray_rd_sync2_r : pointer_t;
  signal rd_empty_r, rd_empty_next, rd_accept : std_logic;
  signal memory_read_r : std_logic_vector(DATA_WIDTH_G - 1 downto 0);
  signal read_data_valid_r : std_logic;

  -- Вспомогательные функции.
  function gray_to_binary(value : std_logic_vector) return std_logic_vector is
    variable result : std_logic_vector(value'range);
  begin
    result(result'high) := value(value'high);
    for bit_index in result'high - 1 downto result'low loop
      result(bit_index) := result(bit_index + 1) xor value(bit_index);
    end loop;
    return result;
  end function;

begin
  -- Сторона записи: приём, указатели, CDC, управление, память и выходы.
  wr_accept <= wr_req_i and not wr_full_r;
  wr_bin_next <= wr_bin_r + "1" when wr_accept = '1' else wr_bin_r;
  wr_gray_next <= wr_bin_next xor SHR(wr_bin_next, "1");
  wr_full_o <= wr_full_r;

  -- Сторона чтения: приём, указатели, CDC, управление, память и выходы.
  rd_accept <= rd_req_i and not rd_empty_r;
  rd_bin_next <= rd_bin_r + "1" when rd_accept = '1' else rd_bin_r;
  rd_gray_next <= rd_bin_next xor SHR(rd_bin_next, "1");
  rd_empty_next <= '1' when rd_gray_next = wr_gray_rd_sync2_r else '0';

  rd_empty_o <= rd_empty_r;
  read_data_o <= memory_read_r when read_data_valid_r = '1' else (others => '0');

  read_pointer_to_write : process(wr_clk_i, nRst_ni)
  begin
    if nRst_ni = '0' then
      rd_gray_wr_sync1_r <= (others => '0');
      rd_gray_wr_sync2_r <= (others => '0');
    elsif rising_edge(wr_clk_i) then
      rd_gray_wr_sync1_r <= rd_gray_r;
      rd_gray_wr_sync2_r <= rd_gray_wr_sync1_r;
    end if;
  end process;

  write_control : process(wr_clk_i, nRst_ni)
    variable usedw_next : pointer_t;
  begin
    if nRst_ni = '0' then
      wr_bin_r <= (others => '0');
      wr_gray_r <= (others => '0');
      wr_usedw_o <= (others => '0');
      wr_full_r <= '1';
    elsif rising_edge(wr_clk_i) then
      wr_bin_r <= wr_bin_next;
      wr_gray_r <= wr_gray_next;
      usedw_next := wr_bin_next - gray_to_binary(rd_gray_wr_sync2_r);
      wr_usedw_o <= usedw_next;
      -- Число занятых слов лежит в диапазоне 0..2**address_width_g.
      wr_full_r <= usedw_next(ADDRESS_WIDTH_G);
    end if;
  end process;

  memory_write : process(wr_clk_i)
  begin
    if rising_edge(wr_clk_i) then
      if wr_accept = '1' then
        memory_r(CONV_INTEGER(wr_bin_r(ADDRESS_WIDTH_G - 1 downto 0))) <= write_data_i;
      end if;
    end if;
  end process;


  write_pointer_to_read : process(rd_clk_i, nRst_ni)
  begin
    if nRst_ni = '0' then
      wr_gray_rd_sync1_r <= (others => '0');
      wr_gray_rd_sync2_r <= (others => '0');
    elsif rising_edge(rd_clk_i) then
      wr_gray_rd_sync1_r <= wr_gray_r;
      wr_gray_rd_sync2_r <= wr_gray_rd_sync1_r;
    end if;
  end process;

  read_control : process(rd_clk_i, nRst_ni)
  begin
    if nRst_ni = '0' then
      rd_bin_r <= (others => '0');
      rd_gray_r <= (others => '0');
      rd_empty_r <= '1';
      rd_usedw_o <= (others => '0');
      read_data_valid_r <= '0';
    elsif rising_edge(rd_clk_i) then
      rd_bin_r <= rd_bin_next;
      rd_gray_r <= rd_gray_next;
      rd_empty_r <= rd_empty_next;
      rd_usedw_o <= gray_to_binary(wr_gray_rd_sync2_r) - rd_bin_next;
      if rd_empty_next = '0' then
        read_data_valid_r <= '1';
      end if;
    end if;
  end process;

  memory_read : process(rd_clk_i)
  begin
    if rising_edge(rd_clk_i) then
      -- После фронта на выходе должно быть первое доступное слово.
      if rd_empty_next = '0' then
        memory_read_r <= memory_r(CONV_INTEGER(rd_bin_next(ADDRESS_WIDTH_G - 1 downto 0)));
      end if;
    end if;
  end process;

end architecture;
