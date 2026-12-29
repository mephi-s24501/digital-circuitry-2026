library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Command_Display_Pkg.all;

-- Renders the 10x4 character area of a 128x64 SSD1306 from the rolling framebuffer.
--
-- Every byte of the GDDRAM stream is generated on the fly from the two
-- displayed glyph pages.  The glyphs live in Framebuffer_Memory and are
-- fetched through its read port, one glyph ahead of the byte being sent.
-- Only the displayed page index is latched per transaction.
--
-- Default view is live: framebuf_ptr_i-1 (previous command) on the upper two
-- text rows and framebuf_ptr_i (newest command) on the lower two rows.
--
-- PgUp#/PgDown# browse older/newer framebuffer slots; Draw# returns to the
-- live view and forces a redraw.
entity Display_Driver is
  generic (
    INPUT_CLOCK_HZ_G : positive := 50_000_000;
    I2C_CLOCK_HZ_G   : positive := 300_000;

    -- RES# low pulse. The SSD1306 needs only 3 us; init follows immediately
    -- after the pin goes high, so there is no post-reset wait.
    RESET_LOW_US_G : positive := 5
  );
  port (
    clk_i  : in std_logic;
    rst_ni : in std_logic;

    framebuf_ptr_i  : in std_logic_vector(clog2(DISPLAY_FRAMEBUFFER_LEN_C) - 1 downto 0);
    framebuf_busy_i : in std_logic;

    -- read port of Framebuffer_Memory
    framebuf_addr_o : out std_logic_vector(7 downto 0);
    framebuf_data_i : in  std_logic_vector(FONT_DATA_WIDTH_C - 1 downto 0);

    -- buttons are assumed to be bounce-free
    pgup_ni   : in std_logic;
    pgdown_ni : in std_logic;
    draw_ni   : in std_logic;

    display_scl_io : inout std_logic;
    display_sda_io : inout std_logic
  );
end entity Display_Driver;

architecture rtl of Display_Driver is

  -- 8x12 glyphs in 12x16 cells (4 px gaps on both axes).  Four rows fill
  -- the 64 px panel exactly, so every SSD1306 page lies in a single text row.
  constant X_MARGIN_C : natural := 4;
  constant X_GAP_C    : natural := 4;
  constant Y_GAP_C    : natural := 4;
  constant CELL_W_C   : natural := GLYPH_WIDTH_C + X_GAP_C;
  constant CELL_H_C   : natural := GLYPH_HEIGHT_C + Y_GAP_C;

  constant GDDRAM_PAGE_H_C : natural := 8;
  constant GDDRAM_COLS_C   : natural := 128;
  constant GDDRAM_PAGES_C  : natural := 8;
  constant PAGES_PER_ROW_C : natural := CELL_H_C / GDDRAM_PAGE_H_C; -- 2

  constant FB_PTR_W_C : natural := clog2(DISPLAY_FRAMEBUFFER_LEN_C);
  constant DATA_LEN_C : natural := 1 + GDDRAM_PAGES_C * GDDRAM_COLS_C;
  constant TX_IDX_W_C : natural := clog2(DATA_LEN_C + 1);

  constant RESET_LOW_CYCLES_C : natural := (INPUT_CLOCK_HZ_G / 1_000_000) * RESET_LOW_US_G;
  constant RESET_CNT_W_C      : natural := clog2(RESET_LOW_CYCLES_C + 1);

  constant RESET_LOW_LOAD_C : std_logic_vector(RESET_CNT_W_C - 1 downto 0)
    := conv_std_logic_vector(RESET_LOW_CYCLES_C, RESET_CNT_W_C);

  -- 0x00: control byte, Co=0 / D/C#=0 -> command bytes follow.
  -- Commands left at their RESET defaults (AE, D5 80, A8 3F, D3 00, 40,
  -- DA 12, A4, A6) are omitted; the window 21h/22h is re-sent before every
  -- frame.  AFh is last so the panel turns on after configuration.
  constant INIT_CMDS_C : byte_array_t :=
  (
    x"00", x"8D", x"14", x"20", x"00", x"A1", x"C8",
    x"81", x"CF", x"D9", x"F1", x"DB", x"40", x"AF"
  );

  -- Re-issued before every frame so a failed transfer cannot leave the
  -- GDDRAM pointer outside the start of the 128-column, 8-page window.
  constant WINDOW_CMDS_C : byte_array_t :=
  (
    x"00", x"21", x"00", x"7F", x"22", x"00", x"07"
  );

  type tx_kind_t is (TX_KIND_SETUP, TX_KIND_WINDOW, TX_KIND_DATA);
  type tx_state_t is (TX_IDLE, TX_ACTIVE, TX_STOP);

  signal tx_state_s   : tx_state_t;

  -- Cycles left until reset is done
  signal reset_cnt_s : std_logic_vector(RESET_CNT_W_C - 1 downto 0);

  signal tx_start_s     : std_logic;
  signal tx_kind_s      : tx_kind_t;
  signal tx_len_s       : std_logic_vector(TX_IDX_W_C - 1 downto 0);
  signal tx_idx_s       : std_logic_vector(TX_IDX_W_C - 1 downto 0); -- one-based index
  signal tx_retry_s     : std_logic;
  signal init_done_s    : std_logic;
  signal window_ready_s : std_logic;
  signal can_start_tx_s : boolean;
  signal start_setup_s  : boolean;
  signal start_window_s : boolean;
  signal start_data_s   : boolean;
  signal tx_done_s      : boolean;

  signal i2c_ena_s       : std_logic;
  signal i2c_data_wr_s   : std_logic_vector(7 downto 0);
  signal i2c_idle_s      : std_logic;
  signal i2c_ack_s       : std_logic;
  signal i2c_ack_d_s     : std_logic;
  signal i2c_ack_error_s : std_logic;
  signal ack_skip_s      : std_logic;
  signal ack_rise_s      : std_logic;

  signal view_ptr_s  : std_logic_vector(FB_PTR_W_C - 1 downto 0);
  signal draw_ptr_s  : std_logic_vector(FB_PTR_W_C - 1 downto 0);
  signal live_s      : std_logic;
  signal dirty_s     : std_logic;
  signal dirty_clr_s : std_logic;
  signal framebuf_busy_d_s    : std_logic;

  signal tx_kind_comb_s  : tx_kind_t;
  signal tx_idx_comb_s   : std_logic_vector(TX_IDX_W_C - 1 downto 0);
  signal glyph_comb_s    : glyph_t;
  signal draw_ptr_comb_s : std_logic_vector(FB_PTR_W_C - 1 downto 0);

  signal glyph_s   : glyph_t;
  signal rd_addr_s : std_logic_vector(7 downto 0);

  signal pgup_sync_s   : std_logic_vector(3 downto 0);
  signal pgdown_sync_s : std_logic_vector(3 downto 0);
  signal draw_sync_s   : std_logic_vector(3 downto 0);

  function prev_page_ptr(p : std_logic_vector) return std_logic_vector is
  begin
    if (p = 0) then
      return conv_std_logic_vector(DISPLAY_FRAMEBUFFER_LEN_C - 1, p'length);
    else
      return p - 1;
    end if;
  end function prev_page_ptr;

  function next_page_ptr(p : std_logic_vector) return std_logic_vector is
  begin
    if (p = DISPLAY_FRAMEBUFFER_LEN_C - 1) then
      return conv_std_logic_vector(0, p'length);
    else
      return p + 1;
    end if;
  end function next_page_ptr;

  -- One GDDRAM byte: bit b is display row 8*page+b of column col.  Rows
  -- 0..1 of a text row come from the latched page, rows 2..3 from its
  -- predecessor; the glyph for the cell has already been fetched from RAM.
  function data_byte(
    idx   : std_logic_vector(TX_IDX_W_C - 1 downto 0);
    glyph : glyph_t
  ) return std_logic_vector is
    variable page_v : natural range 0 to GDDRAM_PAGES_C - 1;
    variable col_v  : natural range 0 to GDDRAM_COLS_C - 1;
    variable dx_v   : integer range -X_MARGIN_C to GDDRAM_COLS_C - X_MARGIN_C - 1;
    variable gx_v   : natural range 0 to CELL_W_C - 1;
    variable gy_v   : natural range 0 to CELL_H_C - 1;
    variable byte_v : std_logic_vector(7 downto 0) := (others => '0');
  begin
    page_v := conv_integer(idx) / GDDRAM_COLS_C;
    col_v  := conv_integer(idx) mod GDDRAM_COLS_C;
    dx_v   := col_v - X_MARGIN_C;

    if (dx_v >= 0 and dx_v < DISPLAY_COLS_C * CELL_W_C) then
      gx_v := dx_v mod CELL_W_C;

      if (gx_v < GLYPH_WIDTH_C) then
        for b in 0 to 7 loop
          gy_v := (page_v mod PAGES_PER_ROW_C) * GDDRAM_PAGE_H_C + b;
          if (gy_v < GLYPH_HEIGHT_C) then
            byte_v(b) := glyph(gy_v * GLYPH_WIDTH_C +
                               GLYPH_WIDTH_C - 1 - gx_v);
          end if;
        end loop;
      end if;
    end if;

    return byte_v;
  end function data_byte;

  -- RAM address of the glyph that owns byte idx.  The selected page fills
  -- the lower two text rows and its predecessor the upper two, so older
  -- commands scroll in at the top.  Bytes that fall outside the text area
  -- map to address 0 and are discarded by data_byte.
  function glyph_addr(
    idx     : std_logic_vector(TX_IDX_W_C - 1 downto 0);
    fb_view : std_logic_vector(FB_PTR_W_C - 1 downto 0)
  ) return std_logic_vector is
    variable page_v : natural range 0 to GDDRAM_PAGES_C - 1;
    variable col_v  : natural range 0 to GDDRAM_COLS_C - 1;
    variable dx_v   : integer range -X_MARGIN_C to GDDRAM_COLS_C - X_MARGIN_C - 1;
    variable ch_v   : natural range 0 to DISPLAY_COLS_C - 1;
    variable gx_v   : natural range 0 to CELL_W_C - 1;
    variable row_v  : natural range 0 to GDDRAM_PAGES_C / PAGES_PER_ROW_C - 1;
    variable sel_v  : std_logic_vector(FB_PTR_W_C - 1 downto 0);
    variable addr_v : natural := 0;
  begin
    -- tx_idx_comb_s is set without this guard,
    -- so have to guard here
    if conv_integer(idx) >= DATA_LEN_C - 1 then
      return conv_std_logic_vector(0, 8);
    end if;

    page_v := conv_integer(idx) / GDDRAM_COLS_C;
    col_v  := conv_integer(idx) mod GDDRAM_COLS_C;
    dx_v   := col_v - X_MARGIN_C;

    if (dx_v >= 0 and dx_v < DISPLAY_COLS_C * CELL_W_C) then
      ch_v := dx_v / CELL_W_C;
      gx_v := dx_v mod CELL_W_C;

      if (gx_v < GLYPH_WIDTH_C) then
        row_v := page_v / PAGES_PER_ROW_C;
        if (row_v < DISPLAY_ROWS_C) then
          sel_v := prev_page_ptr(fb_view);
        else
          sel_v := fb_view;
        end if;

        addr_v := conv_integer(sel_v) * DISPLAY_PAGE_LEN_C +
                  (row_v mod 2) * DISPLAY_COLS_C + ch_v;
      end if;
    end if;

    return conv_std_logic_vector(addr_v, 8);
  end function glyph_addr;

  function tx_byte(
    kind  : tx_kind_t;
    idx   : std_logic_vector(TX_IDX_W_C - 1 downto 0);
    glyph : glyph_t
  ) return std_logic_vector is
    variable idx_v : natural range 0 to DATA_LEN_C - 1;
  begin
    if (kind = TX_KIND_SETUP) then
      idx_v := conv_integer(idx);
      if (idx_v < INIT_CMDS_C'length) then
        return INIT_CMDS_C(idx_v);
      else
        return x"00";
      end if;
    elsif (kind = TX_KIND_WINDOW) then
      idx_v := conv_integer(idx);
      if (idx_v < WINDOW_CMDS_C'length) then
        return WINDOW_CMDS_C(idx_v);
      else
        return x"00";
      end if;
    elsif (idx = 0) then
      return x"40"; -- data control byte
    else
      return data_byte(idx - 1, glyph);
    end if;
  end function tx_byte;

begin

  assert I2C_CLOCK_HZ_G <= 400_000
    report "SSD1306 doesn't allow i2c clock rate greater than 400 kHz"
    severity warning;

  assert RESET_LOW_US_G >= 3
    report "SSD1306 requires waiting for 3 us after reset pulse"
    severity warning;

  assert CELL_H_C = PAGES_PER_ROW_C * GDDRAM_PAGE_H_C
    report "CELL_H_C must be a multiple of the 8-pixel GDDRAM page height"
    severity failure;

  framebuf_addr_o <= rd_addr_s;

  ack_rise_s     <= i2c_ack_s and not i2c_ack_d_s and not ack_skip_s;
  can_start_tx_s <= reset_cnt_s = 0 and tx_state_s = TX_IDLE and tx_start_s = '0';
  start_setup_s  <= can_start_tx_s and init_done_s = '0';
  start_window_s <= can_start_tx_s and init_done_s = '1' and
                    dirty_s = '1' and framebuf_busy_i = '0' and window_ready_s = '0';
  start_data_s   <= can_start_tx_s and init_done_s = '1' and
                    dirty_s = '1' and framebuf_busy_i = '0' and window_ready_s = '1';
  tx_done_s      <= tx_state_s = TX_STOP and i2c_idle_s = '1';

  -- process is
  --   variable addr_v : std_logic_vector(rd_addr_s'range);
  -- begin
  --
  --   addr_v := glyph_addr(tx_idx_comb_s, draw_ptr_comb_s);
  --   wait for 17 ns;
  --   rd_addr_s <= addr_v;
  --
  -- end process;
  --
  -- process is
  --   variable byte_v : std_logic_vector(i2c_data_wr_s'range);
  -- begin
  --
  --   byte_v := tx_byte(tx_kind_comb_s, tx_idx_comb_s, glyph_comb_s);
  --   wait for 17 ns;
  --   i2c_data_wr_s  <= byte_v;
  --
  -- end process;

  -- Multi-cycle processing: set *_comb_s in clocked process,
  -- use function results much later
  i2c_data_wr_s  <= tx_byte(tx_kind_comb_s, tx_idx_comb_s, glyph_comb_s);
  rd_addr_s      <= glyph_addr(tx_idx_comb_s, draw_ptr_comb_s);

  u_i2c : entity work.i2c_master_flow_mmode(behavior)
    generic map (
      input_clk => INPUT_CLOCK_HZ_G,
      bus_clk   => I2C_CLOCK_HZ_G
    )
    port map (
      addr       => "0111100",
      clk        => clk_i,
      data_wr    => i2c_data_wr_s,
      ena        => i2c_ena_s,
      nRst       => rst_ni,
      rw         => '0',
      busy       => open,
      idle       => i2c_idle_s,
      data_rd    => open,
      scl        => display_scl_io,
      sda        => display_sda_io,
      ack_error  => i2c_ack_error_s,
      data_valid => open,
      ack        => i2c_ack_s,
      mode       => "00"
    );

  main_clock : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      reset_cnt_s    <= RESET_LOW_LOAD_C;
      draw_ptr_s     <= (others => '0');
      tx_start_s     <= '0';
      tx_kind_s      <= TX_KIND_SETUP;
      tx_len_s       <= (others => '0');
      init_done_s    <= '0';
      window_ready_s <= '0';
      tx_retry_s     <= '0';
      dirty_clr_s    <= '0';
    elsif rising_edge(clk_i) then

      if (reset_cnt_s /= 0) then
        reset_cnt_s <= reset_cnt_s - 1;
      end if;

      if (start_setup_s) then
        tx_kind_s <= TX_KIND_SETUP;
        tx_len_s  <= conv_std_logic_vector(INIT_CMDS_C'length, TX_IDX_W_C);
      elsif (start_window_s) then
        tx_kind_s <= TX_KIND_WINDOW;
        tx_len_s  <= conv_std_logic_vector(WINDOW_CMDS_C'length, TX_IDX_W_C);
      elsif (start_data_s) then
        tx_kind_s <= TX_KIND_DATA;
        tx_len_s  <= conv_std_logic_vector(DATA_LEN_C, TX_IDX_W_C);
      end if;

      if (start_data_s) then
        draw_ptr_s <= view_ptr_s;
      end if;

      tx_start_s <= '0';
      if (start_setup_s or start_window_s or start_data_s) then
        tx_start_s <= '1';
      end if;

      if (start_setup_s) then
        init_done_s <= '1';
      elsif (tx_done_s and tx_kind_s = TX_KIND_SETUP and i2c_ack_error_s = '1') then
        init_done_s <= '0';
      end if;

      dirty_clr_s <= '0';
      if (start_data_s) then
        dirty_clr_s <= '1';
      end if;

      if (tx_done_s and i2c_ack_error_s = '0' and tx_kind_s = TX_KIND_WINDOW) then
        window_ready_s <= '1';
      elsif (start_data_s or (tx_done_s and i2c_ack_error_s = '1')) then
        window_ready_s <= '0';
      end if;

      tx_retry_s <= '0';
      if (tx_done_s and i2c_ack_error_s = '1') then
        tx_retry_s <= '1';
      end if;
    end if;
  end process main_clock;

  -- I2C transaction state register.
  tx_fsm : process (clk_i, rst_ni) is
  begin
    if (rst_ni = '0') then
      tx_state_s <= TX_IDLE;
    elsif rising_edge(clk_i) then
      case tx_state_s is

        when TX_IDLE =>
          if (tx_start_s = '1') then
            tx_state_s <= TX_ACTIVE;
          end if;

        when TX_ACTIVE =>
          if (ack_rise_s = '1' and tx_idx_s = tx_len_s) then
            tx_state_s <= TX_STOP;
          end if;

        when TX_STOP =>
          if (i2c_idle_s = '1') then
            tx_state_s <= TX_IDLE;
          end if;

      end case;
    end if;
  end process tx_fsm;

  -- I2C byte-stream engine.  ena is held high for the whole block; the
  -- next data_wr is presented on every ACK rising edge.  The last ACK drops
  -- ena, which makes the master generate STOP.
  tx_clock : process (clk_i, rst_ni) is

  begin
    if (rst_ni = '0') then
      tx_idx_s      <= (others => '0');
      i2c_ena_s     <= '0';
      i2c_ack_d_s   <= '0';
      ack_skip_s    <= '0';
      glyph_s       <= (others => '0');

      tx_kind_comb_s  <= TX_KIND_SETUP;
      tx_idx_comb_s   <= (others => '0');
      glyph_comb_s    <= (others => '0');
      draw_ptr_comb_s <= (others => '0');
    elsif rising_edge(clk_i) then
      i2c_ack_d_s <= i2c_ack_s;
      glyph_s     <= framebuf_data_i(GLYPH_BITS_C - 1 downto 0);

      -- The first ACK of a transaction acknowledges the slave address, not
      -- a payload byte.  Skipping it keeps the byte counter aligned with
      -- tx_len_s, so the final payload byte is not dropped.
      -- ack_rise_s is masked with ack_skip_s, so must not use former to
      -- reset ack_skip_s.
      if (tx_start_s = '1') then
        ack_skip_s <= '1';
      elsif (tx_state_s = TX_ACTIVE and i2c_ack_s = '1' and i2c_ack_d_s = '0') then
        ack_skip_s <= '0';
      end if;

      if (tx_start_s = '1') then
        tx_idx_s <= conv_std_logic_vector(1, tx_idx_s'length);
      elsif (tx_state_s = TX_ACTIVE and ack_rise_s = '1' and tx_idx_s /= tx_len_s) then
        tx_idx_s <= tx_idx_s + 1;
      end if;

      if (tx_start_s = '1') then
        i2c_ena_s <= '1';
      elsif (tx_state_s = TX_STOP) then
        i2c_ena_s <= '0';
      end if;

      if (tx_start_s = '1') then
        tx_kind_comb_s <= tx_kind_s;
        tx_idx_comb_s  <= (others => '0');
        glyph_comb_s   <= glyph_s;
      elsif (tx_state_s = TX_ACTIVE and ack_rise_s = '1' and tx_idx_s /= tx_len_s) then
        tx_kind_comb_s <= tx_kind_s;
        tx_idx_comb_s  <= tx_idx_s;
        glyph_comb_s   <= glyph_s;
      end if;

      -- Fetch the glyph for the byte after the one just presented; the RAM
      -- latency is far shorter than the ACK interval.  The first data glyph
      -- is fetched while the control byte goes out.
      if (tx_start_s = '1' and tx_kind_s = TX_KIND_DATA) then
        draw_ptr_comb_s <= draw_ptr_s;
      elsif (tx_state_s = TX_ACTIVE and ack_rise_s = '1' and
             tx_idx_s /= tx_len_s and
             tx_kind_s = TX_KIND_DATA and tx_idx_s < DATA_LEN_C - 1) then
        draw_ptr_comb_s <= draw_ptr_s;
      end if;
    end if;
  end process tx_clock;

  -- View selection and redraw request.
  control : process (clk_i, rst_ni) is

    function pressed(sync_vector : std_logic_vector) return boolean is
    begin
      return sync_vector(0) = '0' and sync_vector(1) = '1';
    end;

  begin

    if (rst_ni = '0') then

      view_ptr_s        <= conv_std_logic_vector(DISPLAY_FRAMEBUFFER_LEN_C - 1, FB_PTR_W_C);
      live_s            <= '1';
      dirty_s           <= '1';
      framebuf_busy_d_s <= '0';

      pgup_sync_s   <= (others => '1');
      pgdown_sync_s <= (others => '1');
      draw_sync_s   <= (others => '1');

    elsif rising_edge(clk_i) then

      framebuf_busy_d_s <= framebuf_busy_i;

      pgup_sync_s   <= pgup_sync_s(pgup_sync_s'high - 1 downto 0)     & pgup_ni;
      pgdown_sync_s <= pgdown_sync_s(pgdown_sync_s'high - 1 downto 0) & pgdown_ni;
      draw_sync_s   <= draw_sync_s(draw_sync_s'high - 1 downto 0)     & draw_ni;

      if pressed(pgup_sync_s) then
        view_ptr_s <= prev_page_ptr(view_ptr_s);
      elsif (pressed(pgdown_sync_s) and view_ptr_s /= framebuf_ptr_i) then
        view_ptr_s <= next_page_ptr(view_ptr_s);
      elsif pressed(draw_sync_s) then
        view_ptr_s <= framebuf_ptr_i;
      elsif (framebuf_busy_i = '0' and framebuf_busy_d_s = '1' and live_s = '1') then
        view_ptr_s <= framebuf_ptr_i;
      end if;

      if pressed(pgup_sync_s) then
        live_s <= '0';
      elsif (pressed(pgdown_sync_s) and next_page_ptr(view_ptr_s) = framebuf_ptr_i) then
        live_s <= '1';
      elsif pressed(draw_sync_s) then
        live_s <= '1';
      end if;

      if (pressed(pgup_sync_s) or
          boolean(pressed(pgdown_sync_s) and view_ptr_s /= framebuf_ptr_i) or
          pressed(draw_sync_s) or
          tx_retry_s = '1' or
          boolean(framebuf_busy_i = '0' and framebuf_busy_d_s = '1' and live_s = '1')) then
        dirty_s <= '1';
      elsif (dirty_clr_s = '1') then
        dirty_s <= '0';
      end if;

    end if;

  end process control;

end architecture rtl;
