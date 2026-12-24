library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;

package Command_Display_Pkg is

  constant DISPLAY_COLS_C     : positive := 10;
  constant DISPLAY_ROWS_C     : positive := 2;
  constant DISPLAY_PAGE_LEN_C : positive := DISPLAY_COLS_C * DISPLAY_ROWS_C;

  subtype display_char_t is std_logic_vector(5 downto 0);
  type    display_chars_t is array(natural range <>) of display_char_t;
  subtype display_chars_row_t is display_chars_t(0 to DISPLAY_COLS_C - 1);

  constant DISPLAY_BLANK_C     : display_char_t                           := (others => '0');
  constant DISPLAY_BLANK_ROW_C : display_chars_t(0 to DISPLAY_COLS_C - 1) := (others => DISPLAY_BLANK_C);

  constant GLYPH_WIDTH_C  : positive := 8;
  constant GLYPH_HEIGHT_C : positive := 12;
  constant GLYPH_BITS_C   : positive := GLYPH_WIDTH_C * GLYPH_HEIGHT_C;

  constant FONT_ADDR_WIDTH_C : positive := 6;
  constant FONT_DATA_WIDTH_C : positive := 108;

  subtype glyph_t is std_logic_vector(GLYPH_BITS_C - 1 downto 0);
  type    glyphs_t is array(natural range <>) of glyph_t;

  subtype display_page_t is glyphs_t(0 to DISPLAY_PAGE_LEN_C - 1);
  type    display_framebuffer_t is array(natural range <>) of display_page_t;

  constant DISPLAY_FRAMEBUFFER_LEN_C : natural := 10;

  constant GLYPH_BLANK_C : glyph_t := (others => '0');

end package Command_Display_Pkg;
