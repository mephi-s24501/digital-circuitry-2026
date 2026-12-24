library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;

-- Builds a 2x10 glyph page from an ONFI command and stores it in the
-- Framebuffer_Memory RAM (256 x 108, the glyph lives in the low 96 bits).
-- The module owns the RAM: it drives the write port and exposes the read
-- port so that Display_Driver can fetch glyphs by address.
--
-- RAM word address is page * DISPLAY_PAGE_LEN_C + glyph index, so the ten
-- pages occupy addresses 0..199 of the 256-word memory.
entity Framebuffer is
  port (
    clk_i  : in  std_logic;
    rst_ni : in  std_logic;

    load_i : in  std_logic;
    cmd_i  : in  onfi_command_t;
    row_i  : in  std_logic_vector(15 downto 0);
    col_i  : in  std_logic_vector(15 downto 0);

    -- read port of the shared framebuffer RAM
    framebuf_addr_i : in  std_logic_vector(7 downto 0);
    framebuf_data_o : out std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

    framebuf_ptr_o : out std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0);
    busy_o         : out std_logic
  );
end entity Framebuffer;

architecture rtl of Framebuffer is

  type fsm_t is (IDLE, MEM_FETCH, MEM_CAPTURE);

  signal state_s        : fsm_t;
  signal framebuf_ptr_s : std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0);
  signal char_idx_s     : std_logic_vector(clog2(DISPLAY_PAGE_LEN_C) - 1 downto 0);
  signal page_s         : display_chars_t(0 to DISPLAY_PAGE_LEN_C - 1);
  signal font_addr_s    : std_logic_vector(FONT_ADDR_WIDTH_C - 1 downto 0);
  signal font_data_s    : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);
  signal font_glyph_s   : glyph_t;

  signal framebuf_addr_s : std_logic_vector(7 downto 0);
  signal framebuf_data_s : std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);
  signal framebuf_wren_s : std_logic;

  signal fetch_wait_s : std_logic;

  type command_name_t is array(onfi_command_t) of string(1 to DISPLAY_COLS_C);
  constant COMMAND_NAME_C : command_name_t :=
  (
    ONFI_EMPTY => "          ",
    ONFI_ERROR => "BAD OP!!! ",

    ONFI_READ                  => "READ      ",
    ONFI_READ_COPYBACK         => "READ COPYB",
    ONFI_CHANGE_READ_COLUMN    => "CHGREADCOL",
    ONFI_READ_CACHE_RANDOM     => "RDCACH RND",
    ONFI_READ_CACHE_SEQUENTIAL => "RDCACH SEQ",
    ONFI_READ_CACHE_END        => "RDCACH END",
    ONFI_BLOCK_ERASE           => "BLCK ERASE",
    ONFI_INTERLEAVED_1         => "INTERLV 1 ",
    ONFI_READ_STATUS           => "READSTAT  ",
    ONFI_READ_STATUS_ENHANCED  => "READSTATEN",
    ONFI_PAGE_PROGRAM          => "PAGE PROGM",
    ONFI_INTERLEAVED_2         => "INTERLV 2 ",
    ONFI_PAGE_CACHE_PROGRAM    => "PGCACHEPGM",
    ONFI_COPYBACK_PROGRAM      => "COPY PGM  ",
    ONFI_INTERLEAVED_3         => "INTERLV 3 ",
    ONFI_CHANGE_WRITE_COLUMN   => "CHGWRITCOL",
    ONFI_READ_ID               => "READ ID   ",
    ONFI_READ_PARAMETER_PAGE   => "READ PARAM",
    ONFI_READ_UNIQUE_ID        => "READ UNIQ ",
    ONFI_GET_FEATURES          => "GET FEAT  ",
    ONFI_SET_FEATURES          => "SET FEAT  ",
    ONFI_RESET_SYNC            => "RESET SYNC",
    ONFI_RESET                 => "RESET     "
  );

  -- Font_Memory mapping:
  --   0x00 blank, A..Z 0x01..0x1A, a..z 0x1B..0x34, 0..9 0x35..0x3E, ! 0x3F.
  function ascii_to_display(c : character) return display_char_t is
    variable code_v : natural;
  begin
    case c is
      when ' ' =>
        return DISPLAY_BLANK_C;
      when 'A' to 'Z' =>
        code_v := character'pos(c) - character'pos('A') + 1;
      when 'a' to 'z' =>
        code_v := character'pos(c) - character'pos('a') + 16#1B#;
      when '0' to '9' =>
        code_v := character'pos(c) - character'pos('0') + 16#35#;
      when '!' =>
        code_v := 16#3F#;
      when others =>
        return DISPLAY_BLANK_C;
    end case;

    return std_logic_vector(conv_unsigned(code_v, display_char_t'length));
  end function ascii_to_display;

  function hex_to_display(nibble : std_logic_vector(3 downto 0)) return display_char_t is
  begin
    case nibble is
      when "0000" => return ascii_to_display('0');
      when "0001" => return ascii_to_display('1');
      when "0010" => return ascii_to_display('2');
      when "0011" => return ascii_to_display('3');
      when "0100" => return ascii_to_display('4');
      when "0101" => return ascii_to_display('5');
      when "0110" => return ascii_to_display('6');
      when "0111" => return ascii_to_display('7');
      when "1000" => return ascii_to_display('8');
      when "1001" => return ascii_to_display('9');
      when "1010" => return ascii_to_display('A');
      when "1011" => return ascii_to_display('B');
      when "1100" => return ascii_to_display('C');
      when "1101" => return ascii_to_display('D');
      when "1110" => return ascii_to_display('E');
      when "1111" => return ascii_to_display('F');
      when others => return DISPLAY_BLANK_C;
    end case;
  end function hex_to_display;

  function command_row(
    cmd : onfi_command_t
  ) return display_chars_row_t is
    variable name_v : string(1 to DISPLAY_COLS_C);
    variable row_v    : display_chars_row_t;
  begin
    name_v := COMMAND_NAME_C(cmd);

    for i in name_v'range loop
      row_v(i - 1) := ascii_to_display(name_v(i));
    end loop;

    return row_v;
  end function command_row;

  function address_row(
    row_addr : std_logic_vector(15 downto 0);
    col_addr : std_logic_vector(15 downto 0)
  ) return display_chars_row_t is
    variable row_v : display_chars_row_t;
  begin
    row_v(0) := DISPLAY_BLANK_C;
    row_v(1) := hex_to_display(row_addr(15 downto 12));
    row_v(2) := hex_to_display(row_addr(11 downto 8));
    row_v(3) := hex_to_display(row_addr(7 downto 4));
    row_v(4) := hex_to_display(row_addr(3 downto 0));
    row_v(5) := DISPLAY_BLANK_C;
    row_v(6) := hex_to_display(col_addr(15 downto 12));
    row_v(7) := hex_to_display(col_addr(11 downto 8));
    row_v(8) := hex_to_display(col_addr(7 downto 4));
    row_v(9) := hex_to_display(col_addr(3 downto 0));
    return row_v;
  end function address_row;


begin

  assert GLYPH_BITS_C <= FONT_DATA_WIDTH_C
    report "Glyph size exceeds Font_Memory output width"
    severity failure;

  assert DISPLAY_FRAMEBUFFER_LEN_C * DISPLAY_PAGE_LEN_C <= 256
    report "Framebuffer does not fit into Framebuffer_Memory"
    severity failure;

  font_glyph_s <= font_data_s(GLYPH_BITS_C - 1 downto 0);

  framebuf_ptr_o  <= framebuf_ptr_s;
  busy_o          <= '0' when state_s = IDLE else '1';

  -- One RAM word per glyph: page * 20 + index inside the page.
  framebuf_addr_s <= conv_std_logic_vector(
    conv_integer(framebuf_ptr_s) * DISPLAY_PAGE_LEN_C + conv_integer(char_idx_s), 8);
  framebuf_data_s <= conv_std_logic_vector(0, FONT_DATA_WIDTH_C - GLYPH_BITS_C) & font_glyph_s;
  framebuf_wren_s <= '1' when state_s = MEM_CAPTURE else '0';


  u_framebuffer_memory : entity work.Framebuffer_Memory
    port map (
      clock     => clk_i,
      data      => framebuf_data_s,
      rdaddress => framebuf_addr_i,
      wraddress => framebuf_addr_s,
      wren      => framebuf_wren_s,
      q         => framebuf_data_o
    );

  u_font_memory : entity work.Font_Memory
    port map (
      address => font_addr_s,
      clock   => clk_i,
      q       => font_data_s
    );

  fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      state_s <= IDLE;
    elsif rising_edge(clk_i) then
      case state_s is
        when IDLE =>
          if (load_i = '1') then
            state_s <= MEM_FETCH;
          end if;

        when MEM_FETCH =>
          if (fetch_wait_s = '0') then
            state_s <= MEM_CAPTURE;
          end if;

        when MEM_CAPTURE =>
          if (char_idx_s = DISPLAY_PAGE_LEN_C - 1) then
            state_s <= IDLE;
          else
            state_s <= MEM_FETCH;
          end if;
      end case;
    end if;
  end process fsm;

  clock : process (clk_i, rst_ni) is

    variable page_v : display_chars_t(0 to DISPLAY_PAGE_LEN_C - 1);

  begin
    if (rst_ni = '0') then

      framebuf_ptr_s <= conv_std_logic_vector(DISPLAY_FRAMEBUFFER_LEN_C - 1, clog2(DISPLAY_FRAMEBUFFER_LEN_C));
      char_idx_s     <= (others => '0');
      page_s         <= (others => DISPLAY_BLANK_C);
      font_addr_s    <= (others => '0');
      fetch_wait_s   <= '1';

    elsif rising_edge(clk_i) then

      if (state_s = IDLE and load_i = '1') then

        page_v(0 to DISPLAY_COLS_C - 1) := command_row(cmd_i);
        page_v(DISPLAY_COLS_C to DISPLAY_PAGE_LEN_C - 1) := address_row(row_i, col_i);

        page_s      <= page_v;
        font_addr_s <= page_v(0);
        char_idx_s  <= (others => '0');

        -- the new command goes into the next slot, which becomes current
        if (framebuf_ptr_s = DISPLAY_FRAMEBUFFER_LEN_C - 1) then
          framebuf_ptr_s <= (others => '0');
        else
          framebuf_ptr_s <= framebuf_ptr_s + 1;
        end if;

      elsif (state_s = MEM_CAPTURE) then

        if (char_idx_s /= DISPLAY_PAGE_LEN_C - 1) then
          char_idx_s  <= char_idx_s + 1;
          font_addr_s <= page_s(conv_integer(char_idx_s) + 1);
        end if;

      end if;

      fetch_wait_s <= '1';
      if (state_s = MEM_FETCH) then
        fetch_wait_s <= '0';
      end if;

    end if;

  end process clock;

end architecture rtl;
