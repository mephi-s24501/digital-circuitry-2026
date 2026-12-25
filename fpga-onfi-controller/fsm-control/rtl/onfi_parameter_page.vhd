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
    lun_pages_o : out std_logic_vector(32 downto 0);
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
  signal factor_r : value_t;
  signal count_r : std_logic_vector(63 downto 0);
  signal row_limit_r : std_logic_vector(63 downto 0);
  signal page_mask_r : value_t;
  signal pages_mask_r : value_t;
  signal geometry_valid_r : std_logic;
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

  function supported(page, pages, blocks, page_mask, pages_mask : value_t;
                     luns : std_logic_vector(7 downto 0);
                     col, row : std_logic_vector(3 downto 0)) return boolean is
  begin
    return page >= 512 and page <= 65536 and (page and page_mask) = 0 and
           pages >= 32 and (pages and pages_mask) = 0 and blocks /= 0 and luns /= 0 and
           col >= 2 and col <= 4 and row >= 1 and row <= 4;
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
      lun_pages_o <= (others => '0');
      factor_r <= (others => '0');
      count_r <= (others => '0');
      row_limit_r <= (others => '0');
      page_mask_r <= (others => '0');
      pages_mask_r <= (others => '0');
      geometry_valid_r <= '0';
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
        -- В последнем слове байты 248..253 завершают расчёт CRC. Байты 254 и 255 содержат саму сумму.
        -- Для остальных слов в crc_r записываем результат после всех восьми байтов.
        for i in 0 to 5 loop
          crc_v := crc_byte(crc_v, word_i(i * 8 + 7 downto i * 8));
        end loop;
        crc_r <= crc_byte(crc_byte(crc_v, word_i(55 downto 48)), word_i(63 downto 56));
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
          -- Индекс отсчитывается от нуля. Поля геометрии занимают байты 80..83 и 92..101.
          when 10 => page_r <= word_i(31 downto 0);
          when 11 => pages_r <= word_i(63 downto 32);
          when 12 =>
            blocks_r <= word_i(31 downto 0);
            luns_r <= word_i(39 downto 32);
            row_r <= word_i(43 downto 40);
            col_r <= word_i(47 downto 44);
            page_mask_r <= page_r - 1;
            pages_mask_r <= pages_r - 1;
            factor_r <= pages_r;
            count_r <= x"00000000" & word_i(31 downto 0);
            -- Для N байтов ROW допустимо ровно 2**(8*N) страниц, включая страницу с номером ноль.
            case word_i(43 downto 40) is
              when x"1" => row_limit_r <= (8 => '1', others => '0');
              when x"2" => row_limit_r <= (16 => '1', others => '0');
              when x"3" => row_limit_r <= (24 => '1', others => '0');
              when others => row_limit_r <= (32 => '1', others => '0');
            end case;
          -- Число страниц в блоке должно быть степенью двойки. Пока приходят следующие 16 слов,
          -- делим factor_r на 4 или 2 и во столько же раз увеличиваем count_r. При factor_r = 1
          -- в count_r уже хранится число страниц в LUN. Для 32-битного множителя хватит 31 сдвига.
          when 13 to 28 =>
            if factor_r(1) = '1' then
              count_r <= count_r(62 downto 0) & '0';
              factor_r <= '0' & factor_r(31 downto 1);
            elsif factor_r(0) = '0' then
              count_r <= count_r(61 downto 0) & "00";
              factor_r <= "00" & factor_r(31 downto 2);
            end if;
          -- Сначала проверяем поля, затем вместимость ROW. На последнем слове остаётся сверить CRC.
          when 29 =>
            if supported(page_r, pages_r, blocks_r, page_mask_r, pages_mask_r, luns_r, col_r, row_r) then
              geometry_valid_r <= '1';
            else
              geometry_valid_r <= '0';
            end if;
          when 30 =>
            if count_r > row_limit_r then
              geometry_valid_r <= '0';
            end if;
          when 31 =>
            done_r <= '1';
            -- Следующие копии проверяем до конца, но сохраняем геометрию первой пригодной копии.
            if valid_r = '0' and signature_r = '1' and word_i(63 downto 48) = crc_v and
               geometry_valid_r = '1' then
              selected_page_r <= page_r;
              selected_pages_r <= pages_r;
              selected_blocks_r <= blocks_r;
              lun_pages_o <= count_r(32 downto 0);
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
