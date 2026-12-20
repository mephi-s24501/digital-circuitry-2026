library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;

entity onfi_controller is
  port (
    -- Reference clock and reset.
    clk_ref_i : in std_logic;
    rst_ni    : in std_logic;

    -- Avalon Stream Slave.
    avlsts_sop_i   : in  std_logic;
    avlsts_eop_i   : in  std_logic;
    avlsts_valid_i : in  std_logic;
    avlsts_din_i   : in  std_logic_vector(63 downto 0); -- hardcode(
    avlsts_ready_o : out std_logic;

    -- Avalon Stream Master.
    avlstm_ready_i : in  std_logic;
    avlstm_sop_o   : out std_logic;
    avlstm_eop_o   : out std_logic;
    avlstm_valid_o : out std_logic;
    avlstm_dout_o  : out std_logic_vector(63 downto 0); -- hardcode(

    -- ONFI NAND.
    nand_rb_ni  : in    std_logic;
    nand_ale_o  : out   std_logic;
    nand_ce_no  : out   std_logic;
    nand_cle_o  : out   std_logic;
    nand_re_no  : out   std_logic; -- RE# / W/R#
    nand_we_no  : out   std_logic; -- WE# / CLK
    nand_wp_no  : out   std_logic;
    nand_dqs_io : inout std_logic;
    nand_dq_io  : inout std_logic_vector(7 downto 0);

    -- Command Display.
    ctrl_draw_ni   : in    std_logic;
    ctrl_pgdown_ni : in    std_logic;
    ctrl_pgup_ni   : in    std_logic;
    display_scl_io : inout std_logic;
    display_sda_io : inout std_logic
  );
end entity onfi_controller;

architecture rtl of onfi_controller is
  -- Internal FIFO connections.
  type fifo_bus_t is record
    wr_data  : avlst_word_t;
    wr_req   : std_logic;
    wr_full  : std_logic;
    rd_data  : avlst_word_t;
    rd_req   : std_logic;
    rd_empty : std_logic;
  end record fifo_bus_t;

  -- Clock frequencies, from PLL.
  constant CLK_LOGIC_HZ_C : positive := 125_000_000;

  -- Additional reset hold after PLL lock (in reference clock cycles).
  constant RESET_RELEASE_CYCLES_C : positive := 10;

  -- FSM timeouts.
  constant PHY_HDR_OUT_TIMEOUT_MS_C : positive := 60; -- must be >40ms (RB_TIMEOUT_CYCLES_C in PHY code)
  constant FIFO_RDATA_TIMEOUT_MS_C  : positive := 10;
  constant HDR_OUT_WAIT_CYCLES_C    : positive := (CLK_LOGIC_HZ_C / 1000) * PHY_HDR_OUT_TIMEOUT_MS_C;
  constant RDATA_WAIT_CYCLES_C      : positive := (CLK_LOGIC_HZ_C / 1000) * FIFO_RDATA_TIMEOUT_MS_C;

  -- Maximum payload size determined by the Avalon-ST LENGTH field.
  constant MAX_DATA_BYTES_C : positive := 2 ** AVLST_LENGTH_WIDTH_C - 1;

  -- TODO: choose optimal width for each FIFO!

  -- 1 word = 8B
  -- FIFO_DEPTH[words] = 2**(FIFO_WIDTH)
  --
  -- 10-bit length
  --   => max data = 2**10 - 1 = 1023 B (maybe limit to 1016 B)
  --   => max data < ceil(1023/8) words = 128 words = 2**7 words
  --   => 7 is min value of width for data fifo
  --
  -- headers ... ?

  -- Avalon-ST FIFO depths.
  constant HEADER_ADDR_WIDTH_C : positive := 4; -- 16 words
  constant DATA_ADDR_WIDTH_C   : positive :=
    clog2((MAX_DATA_BYTES_C + AVLST_SYMBOLS_PER_BEAT_C - 1) / AVLST_SYMBOLS_PER_BEAT_C); -- it's min (7 now)!

  -- FSM <-> PHY FIFO depths (see PHY specification).
  constant PHY_HEADER_ADDR_WIDTH_C : positive := 6;  -- 64 words
  constant PHY_DATA_ADDR_WIDTH_C   : positive := 10; -- 1024 words

  -- NAND model geometry.
  constant PAGE_DATA_BYTES_C : positive := 16_384;
  constant PAGES_PER_BLOCK_C : positive := 512;
  constant BLOCKS_PER_LUN_C  : positive := 2192;
  constant COL_CYCLES_C      : positive := 2;
  constant ROW_CYCLES_C      : positive := 3;

  -- Avalon-ST FIFO occupancy counter types.
  subtype header_count_t is std_logic_vector(HEADER_ADDR_WIDTH_C downto 0);
  subtype data_count_t is std_logic_vector(DATA_ADDR_WIDTH_C downto 0);

  -- PLL output clocks.
  signal clk_avalon_s  : std_logic; -- 50 MHz
  signal clk_logic_s   : std_logic; -- 125 MHz
  signal clk_onfi_s    : std_logic; -- 15.625 MHz
  signal clk_onfi_90_s : std_logic; -- 15.625 MHz, +90° phase

  -- PLL status.
  signal pll_locked_s  : std_logic;
  signal lock_sync_r   : std_logic_vector(1 downto 0) := (others => '0');
  signal rst_delay_counter_r : std_logic_vector(clog2(RESET_RELEASE_CYCLES_C + 1) - 1 downto 0) := (others => '0');
  signal rst_delayed_ns       : std_logic := '0';

  -- PHY -> Command Display read notifications.
  signal display_header_req_s  : std_logic;
  signal display_payload_req_s : std_logic;

  -- FIFO occupancy counters for Avalon-ST Master.
  signal resp_hdr_usedw_s   : header_count_t;
  signal resp_rdata_usedw_s : data_count_t;
  signal slave_err_usedw_s  : header_count_t;
  signal fsm_err_usedw_s    : header_count_t;

  -- FIFO.
  signal req_hdr_s    : fifo_bus_t; -- Slave -> FSM
  signal req_wdata_s  : fifo_bus_t; -- Slave -> FSM
  signal slave_err_s  : fifo_bus_t; -- Slave -> Master
  signal resp_hdr_s   : fifo_bus_t; -- FSM -> MASTER
  signal resp_rdata_s : fifo_bus_t; -- FSM -> MASTER
  signal fsm_err_s    : fifo_bus_t; -- FSM -> MASTER
  signal hdr_in_s     : fifo_bus_t; -- FSM -> PHY
  signal payload_in_s : fifo_bus_t; -- FSM -> PHY
  signal hdr_out_s    : fifo_bus_t; -- PHY -> FSM
  signal rdata_s      : fifo_bus_t; -- PHY -> FSM

begin
  -- PLL.
  u_pll : entity work.pll_core
    port map (
      inclk0 => clk_ref_i,
      areset => not rst_ni, -- require VHDL-2008?
      c0     => clk_avalon_s,
      c1     => clk_logic_s,
      c2     => clk_onfi_s,
      c3     => clk_onfi_90_s,
      locked => pll_locked_s
    );

  -- Release reset after PLL lock sync and RESET_RELEASE_CYCLES_C reference clock cycles.
  reset_release : process (clk_ref_i, rst_ni, pll_locked_s) is
  begin
    if rst_ni = '0' or pll_locked_s = '0' then
      lock_sync_r         <= (others => '0');
      rst_delay_counter_r <= conv_std_logic_vector(RESET_RELEASE_CYCLES_C, rst_delay_counter_r'length);
      rst_delayed_ns      <= '0';

    elsif rising_edge(clk_ref_i) then
      lock_sync_r(0) <= '1';
      lock_sync_r(1) <= lock_sync_r(0);

      -- Start countdown on the 3rd reference clock edge after PLL lock.
      if lock_sync_r(1) = '1' and rst_delay_counter_r /= 0 then
        if rst_delay_counter_r = 1 then
          rst_delayed_ns <= '1';
        end if;

        rst_delay_counter_r <= rst_delay_counter_r - 1;
      end if;
    end if;
  end process reset_release;

  -- Avalon data FIFOs must hold a full transaction.
  assert 2 ** DATA_ADDR_WIDTH_C * AVLST_SYMBOLS_PER_BEAT_C >= MAX_DATA_BYTES_C
    report "Avalon data FIFO cannot hold a maximum-size transaction"
    severity failure;

  -- PHY payload FIFO must hold data and address bytes.
  assert 2 ** PHY_DATA_ADDR_WIDTH_C * AVLST_SYMBOLS_PER_BEAT_C >=
         MAX_DATA_BYTES_C + COL_CYCLES_C + ROW_CYCLES_C
    report "PHY payload FIFO cannot hold maximum data and address bytes"
    severity failure;

  -- Avalon Stream Slave.

  u_slave : entity work.AvalonStreamInput(rtl)
    port map (
      Sys_Clock_i           => clk_avalon_s,
      Sys_ResetN_i          => rst_delayed_ns,
      AvlST_Data_i          => avlsts_din_i,
      AvlST_Valid_i         => avlsts_valid_i,
      AvlST_StartOfPacket_i => avlsts_sop_i,
      AvlST_EndOfPacket_i   => avlsts_eop_i,
      AvlST_Ready_o         => avlsts_ready_o,
      DataFifo_Full_i       => req_wdata_s.wr_full,
      DataFifo_WriteData_o  => req_wdata_s.wr_data,
      DataFifo_WriteEn_o    => req_wdata_s.wr_req,
      HdrFifo_Full_i        => req_hdr_s.wr_full,
      HdrFifo_WriteData_o   => req_hdr_s.wr_data,
      HdrFifo_WriteEn_o     => req_hdr_s.wr_req,
      ErrFifo_Full_i        => slave_err_s.wr_full,
      ErrFifo_WriteData_o   => slave_err_s.wr_data,
      ErrFifo_WriteEn_o     => slave_err_s.wr_req
    );

  -- Avalon Stream Master.

  u_master : entity work.avalon_stream_master(rtl)
    -- generic map (
    --   -- TODO: your generics could be here(
    --   -- (widths of counters)
    -- )
    port map (
      clk_i                => clk_avalon_s,
      rst_ni               => rst_delayed_ns,
      hdr_fifo_data_i      => resp_hdr_s.rd_data,
      hdr_fifo_empty_i     => resp_hdr_s.rd_empty,
      hdr_fifo_count_i     => master_count(resp_hdr_usedw_s), -- TODO: remove hardcoded 11‑bit width in Master
      hdr_fifo_rd_en_o     => resp_hdr_s.rd_req,
      err_fifo_data_i      => slave_err_s.rd_data,
      err_fifo_empty_i     => slave_err_s.rd_empty,
      err_fifo_count_i     => master_count(slave_err_usedw_s),
      err_fifo_rd_en_o     => slave_err_s.rd_req,
      fsm_err_fifo_data_i  => fsm_err_s.rd_data,
      fsm_err_fifo_empty_i => fsm_err_s.rd_empty,
      fsm_err_fifo_count_i => master_count(fsm_err_usedw_s),
      fsm_err_fifo_rd_en_o => fsm_err_s.rd_req,
      data_fifo_data_i     => resp_rdata_s.rd_data,
      data_fifo_empty_i    => resp_rdata_s.rd_empty,
      data_fifo_count_i    => master_count(resp_rdata_usedw_s),
      data_fifo_rd_en_o    => resp_rdata_s.rd_req,
      avlstm_dout_o        => avlstm_dout_o,
      avlstm_valid_o       => avlstm_valid_o,
      avlstm_ready_i       => avlstm_ready_i,
      avlstm_sop_o         => avlstm_sop_o,
      avlstm_eop_o         => avlstm_eop_o
    );

  -- FSM-control.

  u_fsm : entity work.onfi_fsm_control(rtl)
    generic map (
      PAGE_DATA_BYTES_G     => PAGE_DATA_BYTES_C,
      PAGES_PER_BLOCK_G     => PAGES_PER_BLOCK_C,
      BLOCKS_PER_LUN_G      => BLOCKS_PER_LUN_C,
      COL_CYCLES_G          => COL_CYCLES_C,
      ROW_CYCLES_G          => ROW_CYCLES_C,
      MAX_DATA_BYTES_G      => MAX_DATA_BYTES_C,
      HDR_OUT_WAIT_CYCLES_G => HDR_OUT_WAIT_CYCLES_C,
      RDATA_WAIT_CYCLES_G   => RDATA_WAIT_CYCLES_C
    )
    port map (
      clk_i              => clk_logic_s,
      rst_ni             => rst_delayed_ns,
      req_hdr_data_i     => req_hdr_s.rd_data,
      req_hdr_empty_i    => req_hdr_s.rd_empty,
      req_hdr_rd_en_o    => req_hdr_s.rd_req,
      req_wdata_data_i   => req_wdata_s.rd_data,
      req_wdata_empty_i  => req_wdata_s.rd_empty,
      req_wdata_rd_en_o  => req_wdata_s.rd_req,
      hdr_out_data_i     => hdr_out_s.rd_data,
      hdr_out_empty_i    => hdr_out_s.rd_empty,
      hdr_out_rd_en_o    => hdr_out_s.rd_req,
      rdata_data_i       => rdata_s.rd_data,
      rdata_empty_i      => rdata_s.rd_empty,
      rdata_rd_en_o      => rdata_s.rd_req,
      hdr_in_data_o      => hdr_in_s.wr_data,
      hdr_in_full_i      => hdr_in_s.wr_full,
      hdr_in_wr_en_o     => hdr_in_s.wr_req,
      payload_in_data_o  => payload_in_s.wr_data,
      payload_in_full_i  => payload_in_s.wr_full,
      payload_in_wr_en_o => payload_in_s.wr_req,
      resp_hdr_data_o    => resp_hdr_s.wr_data,
      resp_hdr_full_i    => resp_hdr_s.wr_full,
      resp_hdr_wr_en_o   => resp_hdr_s.wr_req,
      resp_rdata_data_o  => resp_rdata_s.wr_data,
      resp_rdata_full_i  => resp_rdata_s.wr_full,
      resp_rdata_wr_en_o => resp_rdata_s.wr_req,
      resp_err_data_o    => fsm_err_s.wr_data,
      resp_err_full_i    => fsm_err_s.wr_full,
      resp_err_wr_en_o   => fsm_err_s.wr_req
    );

  -- ONFI PHY.

  u_phy : entity work.onfi_phy(rtl)
    generic map (
      G_FIFO_HDR_WIDTH  => avlst_word_t'length,
      G_FIFO_DATA_WIDTH => avlst_word_t'length
    )
    port map (
      clk_logic_i          => clk_logic_s,
      clk_onfi_i           => clk_onfi_s,
      clk_onfi_90_i        => clk_onfi_90_s,
      rst_ni               => rst_delayed_ns,
      hdr_in_rd_data_i     => hdr_in_s.rd_data,
      hdr_in_rd_en_o       => hdr_in_s.rd_req,
      hdr_in_empty_i       => hdr_in_s.rd_empty,
      payload_in_rd_data_i => payload_in_s.rd_data,
      payload_in_rd_en_o   => payload_in_s.rd_req,
      payload_in_empty_i   => payload_in_s.rd_empty,
      hdr_out_wr_data_o    => hdr_out_s.wr_data,
      hdr_out_wr_en_o      => hdr_out_s.wr_req,
      hdr_out_full_i       => hdr_out_s.wr_full,
      rdata_wr_data_o      => rdata_s.wr_data,
      rdata_wr_en_o        => rdata_s.wr_req,
      rdata_full_i         => rdata_s.wr_full,
      ce_n_o               => nand_ce_no,
      cle_o                => nand_cle_o,
      ale_o                => nand_ale_o,
      we_n_o               => nand_we_no,
      re_n_o               => nand_re_no,
      dq_io                => nand_dq_io,
      dqs_io(0)            => nand_dqs_io, -- TODO: PHY, mb simple std_logic?
      rb_n_i               => nand_rb_ni,
      wp_n_o               => nand_wp_no
    );

  -- Command Display.

  display_header_req_s  <= hdr_in_s.rd_req and not hdr_in_s.rd_empty;
  display_payload_req_s <= payload_in_s.rd_req and not payload_in_s.rd_empty;

  u_display : entity work.Command_Display(behavioral)
    generic map (
      INPUT_CLOCK_HZ_G => CLK_LOGIC_HZ_C
    )
    port map (
      ctrl_pgup_ni    => ctrl_pgup_ni,
      ctrl_pgdown_ni  => ctrl_pgdown_ni,
      ctrl_draw_ni    => ctrl_draw_ni,
      header_i        => hdr_in_s.rd_data,
      header_req_i    => display_header_req_s,
      payload_i       => payload_in_s.rd_data,
      payload_req_i   => display_payload_req_s,
      display_sda_io  => display_sda_io,
      display_scl_io  => display_scl_io,
      clk_i           => clk_logic_s,
      rst_ni          => rst_delayed_ns
    );

  -- FIFO: Slave -> Master (errors).

  u_slave_err_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_avalon_s,
      rd_clk_i     => clk_avalon_s,
      wr_req_i     => slave_err_s.wr_req,
      rd_req_i     => slave_err_s.rd_req,
      write_data_i => slave_err_s.wr_data,
      read_data_o  => slave_err_s.rd_data,
      wr_full_o    => slave_err_s.wr_full,
      rd_empty_o   => slave_err_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => slave_err_usedw_s
    );

  -- FIFO: Slave -> FSM.

  u_req_hdr_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_avalon_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => req_hdr_s.wr_req,
      rd_req_i     => req_hdr_s.rd_req,
      write_data_i => req_hdr_s.wr_data,
      read_data_o  => req_hdr_s.rd_data,
      wr_full_o    => req_hdr_s.wr_full,
      rd_empty_o   => req_hdr_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  u_req_wdata_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_avalon_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => req_wdata_s.wr_req,
      rd_req_i     => req_wdata_s.rd_req,
      write_data_i => req_wdata_s.wr_data,
      read_data_o  => req_wdata_s.rd_data,
      wr_full_o    => req_wdata_s.wr_full,
      rd_empty_o   => req_wdata_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  -- FIFO: FSM -> Master.

  u_resp_hdr_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_avalon_s,
      wr_req_i     => resp_hdr_s.wr_req,
      rd_req_i     => resp_hdr_s.rd_req,
      write_data_i => resp_hdr_s.wr_data,
      read_data_o  => resp_hdr_s.rd_data,
      wr_full_o    => resp_hdr_s.wr_full,
      rd_empty_o   => resp_hdr_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => resp_hdr_usedw_s
    );

  u_resp_rdata_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_avalon_s,
      wr_req_i     => resp_rdata_s.wr_req,
      rd_req_i     => resp_rdata_s.rd_req,
      write_data_i => resp_rdata_s.wr_data,
      read_data_o  => resp_rdata_s.rd_data,
      wr_full_o    => resp_rdata_s.wr_full,
      rd_empty_o   => resp_rdata_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => resp_rdata_usedw_s
    );

  u_fsm_err_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_avalon_s,
      wr_req_i     => fsm_err_s.wr_req,
      rd_req_i     => fsm_err_s.rd_req,
      write_data_i => fsm_err_s.wr_data,
      read_data_o  => fsm_err_s.rd_data,
      wr_full_o    => fsm_err_s.wr_full,
      rd_empty_o   => fsm_err_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => fsm_err_usedw_s
    );

  -- FIFO: FSM -> PHY.

  u_hdr_in_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => PHY_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => hdr_in_s.wr_req,
      rd_req_i     => hdr_in_s.rd_req,
      write_data_i => hdr_in_s.wr_data,
      read_data_o  => hdr_in_s.rd_data,
      wr_full_o    => hdr_in_s.wr_full,
      rd_empty_o   => hdr_in_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  u_payload_in_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => PHY_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => payload_in_s.wr_req,
      rd_req_i     => payload_in_s.rd_req,
      write_data_i => payload_in_s.wr_data,
      read_data_o  => payload_in_s.rd_data,
      wr_full_o    => payload_in_s.wr_full,
      rd_empty_o   => payload_in_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  -- FIFO: PHY -> FSM.

  u_hdr_out_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => PHY_HEADER_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => hdr_out_s.wr_req,
      rd_req_i     => hdr_out_s.rd_req,
      write_data_i => hdr_out_s.wr_data,
      read_data_o  => hdr_out_s.rd_data,
      wr_full_o    => hdr_out_s.wr_full,
      rd_empty_o   => hdr_out_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );

  u_rdata_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G    => avlst_word_t'length,
      ADDRESS_WIDTH_G => PHY_DATA_ADDR_WIDTH_C
    )
    port map (
      nrst_i       => rst_delayed_ns,
      wr_clk_i     => clk_logic_s,
      rd_clk_i     => clk_logic_s,
      wr_req_i     => rdata_s.wr_req,
      rd_req_i     => rdata_s.rd_req,
      write_data_i => rdata_s.wr_data,
      read_data_o  => rdata_s.rd_data,
      wr_full_o    => rdata_s.wr_full,
      rd_empty_o   => rdata_s.rd_empty,
      wr_usedw_o   => open,
      rd_usedw_o   => open
    );
end architecture rtl;
