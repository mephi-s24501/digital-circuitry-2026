library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

-- Разбор последовательных 256-байтных копий ONFI Parameter Page; младший байт слова первый.
entity onfi_parameter_page is
  port (
    clk_i : in std_logic;
    rst_ni : in std_logic;
    start_i : in std_logic;
    word_valid_i : in std_logic;
    word_i : in std_logic_vector(63 downto 0);
    done_o : out std_logic;
    valid_o : out std_logic;
    page_bytes_o : out std_logic_vector(31 downto 0);
    pages_per_block_o : out std_logic_vector(31 downto 0);
    blocks_per_lun_o : out std_logic_vector(31 downto 0);
    column_cycles_o : out std_logic_vector(3 downto 0);
    row_cycles_o : out std_logic_vector(3 downto 0)
  );
end entity;

architecture rtl of onfi_parameter_page is
  subtype value_t is std_logic_vector(31 downto 0);
  signal index_r : std_logic_vector(5 downto 0);
  signal crc_r : std_logic_vector(15 downto 0);
  signal signature_r : std_logic;
  signal page_r : value_t;
  signal pages_r : value_t;
  signal blocks_r : value_t;
  signal luns_r : std_logic_vector(7 downto 0);
  signal col_r : std_logic_vector(3 downto 0);
  signal row_r : std_logic_vector(3 downto 0);
  signal selected_page_r : value_t;
  signal selected_pages_r : value_t;
  signal selected_blocks_r : value_t;
  signal selected_col_r : std_logic_vector(3 downto 0);
  signal selected_row_r : std_logic_vector(3 downto 0);
  signal done_r : std_logic;
  signal valid_r : std_logic;

  function crc_byte(crc : std_logic_vector(15 downto 0);
                    data : std_logic_vector(7 downto 0)) return std_logic_vector is
    variable value_v : std_logic_vector(15 downto 0) := crc;
    variable bit_v : std_logic;
  begin
    for i in 7 downto 0 loop
      bit_v := value_v(15) xor data(i);
      value_v := value_v(14 downto 0) & '0';
      if bit_v = '1' then
        value_v := value_v xor x"8005";
      end if;
    end loop;
    return value_v;
  end function;

  function supported(page, pages, blocks : value_t;
                     luns : std_logic_vector(7 downto 0);
                     col, row : std_logic_vector(3 downto 0)) return boolean is
    variable count_v : std_logic_vector(63 downto 0);
    variable row_limit_v : std_logic_vector(63 downto 0);
    variable byte_limit_v : std_logic_vector(63 downto 0);
    variable shift_v : natural range 0 to 16 := 0;
  begin
    if page < 512 or page > 65536 or (page and (page - 1)) /= 0 or
       pages < 32 or (pages and (pages - 1)) /= 0 or blocks = 0 or luns = 0 or
       col < 1 or col > 2 or row < 1 or row > 4 then
      return false;
    end if;
    for i in 0 to 16 loop
      if page(i) = '1' then
        shift_v := i;
      end if;
    end loop;
    if shift_v > 8 * conv_integer(col) then
      return false;
    end if;
    count_v := pages * blocks;
    row_limit_v := shl(conv_std_logic_vector(1, 64), conv_std_logic_vector(8 * conv_integer(row), 8));
    byte_limit_v := shl(conv_std_logic_vector(1, 64), conv_std_logic_vector(48 - shift_v, 8));
    return count_v <= row_limit_v and count_v <= byte_limit_v;
  end function;
begin
  done_o <= done_r;
  valid_o <= valid_r;
  page_bytes_o <= selected_page_r;
  pages_per_block_o <= selected_pages_r;
  blocks_per_lun_o <= selected_blocks_r;
  column_cycles_o <= selected_col_r;
  row_cycles_o <= selected_row_r;

  parse_page : process (clk_i, rst_ni) is
    variable crc_v : std_logic_vector(15 downto 0);
  begin
    if rst_ni = '0' then
      index_r <= (others => '0');
      crc_r <= x"4F4E";
      signature_r <= '0';
      page_r <= (others => '0');
      pages_r <= (others => '0');
      blocks_r <= (others => '0');
      luns_r <= (others => '0');
      col_r <= (others => '0');
      row_r <= (others => '0');
      selected_page_r <= (others => '0');
      selected_pages_r <= (others => '0');
      selected_blocks_r <= (others => '0');
      selected_col_r <= (others => '0');
      selected_row_r <= (others => '0');
      done_r <= '0';
      valid_r <= '0';
    elsif rising_edge(clk_i) then
      done_r <= '0';
      if start_i = '1' then
        index_r <= (others => '0');
        crc_r <= x"4F4E";
        signature_r <= '0';
        valid_r <= '0';
      elsif word_valid_i = '1' and index_r < 32 then
        crc_v := crc_r;
        for i in 0 to 7 loop
          if index_r /= 31 or i < 6 then
            crc_v := crc_byte(crc_v, word_i(i * 8 + 7 downto i * 8));
          end if;
        end loop;
        crc_r <= crc_v;
        index_r <= index_r + 1;
        if index_r = 31 then
          index_r <= (others => '0');
          crc_r <= x"4F4E";
          signature_r <= '0';
        end if;
        case conv_integer(index_r) is
          when 0 =>
            if word_i(31 downto 0) = x"49464E4F" then
              signature_r <= '1';
            end if;
          when 10 => page_r <= word_i(31 downto 0);
          when 11 => pages_r <= word_i(63 downto 32);
          when 12 =>
            blocks_r <= word_i(31 downto 0);
            luns_r <= word_i(39 downto 32);
            row_r <= word_i(43 downto 40);
            col_r <= word_i(47 downto 44);
          when 31 =>
            done_r <= '1';
            if valid_r = '0' and signature_r = '1' and word_i(63 downto 48) = crc_v and
               supported(page_r, pages_r, blocks_r, luns_r, col_r, row_r) then
              selected_page_r <= page_r;
              selected_pages_r <= pages_r;
              selected_blocks_r <= blocks_r;
              selected_col_r <= col_r;
              selected_row_r <= row_r;
              valid_r <= '1';
            end if;
          when others => null;
        end case;
      end if;
    end if;
  end process parse_page;
end architecture;
