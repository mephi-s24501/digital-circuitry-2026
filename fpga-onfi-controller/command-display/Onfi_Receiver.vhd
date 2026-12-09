library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use ieee.std_logic_unsigned.all;
  use work.Onfi_Pkg.all;
  use work.Onfi_Receiver_Pkg.all;

-- ONFI 2.0 target-side command receiver (orchestrator).
--
-- Commands, addresses and input data are latched on the rising edge of WE#
-- while CE# is low. Commands are decoded and exposed on cmd_o/row_o/col_o;
-- load_o is a one-cycle pulse in the clk_i domain. Read requests are answered
-- with zeros (the parameter page is the only non-zero data source).
--
-- This entity owns command decoding, response selection, pin tri-state and the
-- load_o clock-domain crossing. Onfi_Async_Engine emits RE#-clocked bytes and
-- Onfi_Sync_Engine emits the source-synchronous DDR stream.
entity Onfi_Receiver is
  port (
    dq_io  : inout std_logic_vector(7 downto 0); -- Data bus
    dqs_io : inout std_logic; -- Data strobe
    re_ni  : in    std_logic; -- Read Enable
    we_ni  : in    std_logic; -- Write Enable
    cle_i  : in    std_logic; -- Command Latch Enable
    ale_i  : in    std_logic; -- Address Latch Enable
    rb_no  : out   std_logic; -- Ready/Busy (low = operation in progress)

    load_o : out std_logic;
    row_o  : out std_logic_vector(15 downto 0);
    col_o  : out std_logic_vector(15 downto 0);
    cmd_o  : out onfi_command_t;

    en_ni   : in std_logic; -- Chip Enable
    clk_i   : in std_logic;
    rst_ni  : in std_logic
  );
end entity Onfi_Receiver;

architecture rtl of Onfi_Receiver is

  type read_state_t is (
    READ_IDLE,         -- waiting for the first command opcode
    READ_ADDR_COLLECT, -- first opcode latched; collect addresses, wait for second opcode
    READ_FEATURE       -- SET FEATURES data phase; capture timing-mode bytes
  );

  -- Command decoder state
  signal read_state_s : read_state_t; -- current state of the WE#-clocked command FSM

  -- Command / address capture
  signal pending_op_s   : byte_t;                 -- first opcode of a multi-cycle command
  signal addr_bytes_s   : byte_array_t(0 to 4);   -- captured address cycles
  signal addr_cnt_s     : std_logic_vector(clog2(5) - 1 downto 0);   -- number of valid address bytes
  signal feature_addr_s : byte_t;                 -- SET FEATURES feature address
  signal feat_cnt_s     : std_logic_vector(clog2(3) - 1 downto 0);   -- SET FEATURES data byte counter

  -- Shared response selection passed to both engines
  signal resp_active_s : std_logic;               -- a read response is selected
  signal resp_new_s    : std_logic;               -- toggles for every new response
  signal resp_cmd_s    : onfi_command_t;

  signal we_chain_s  : std_logic_vector(2 downto 0);
  signal re_chain_s  : std_logic_vector(2 downto 0);

  -- Asynchronous engine outputs
  signal async_dq_s    : byte_t;    -- current RE#-clocked read byte
  signal async_valid_s : std_logic; -- async byte is valid

  -- Sync engine outputs and control
  signal sync_mode_s  : std_logic; -- timing mode is NV-DDR
  signal sync_valid_s : std_logic; -- sync DDR pair has been primed
  signal sync_oe_s    : std_logic; -- DQ/DQS DDR output enable
  signal sync_h_s     : byte_t;    -- byte driven on the rising clk_i edge
  signal sync_l_s     : byte_t;    -- byte driven on the falling clk_i edge

  -- Data bus and tri-state control
  signal async_oe_s     : std_logic; -- asynchronous DQ output enable
  signal dq_ddr_h_s  : byte_t;    -- ALTDDIO_OUT datain_h
  signal dq_ddr_l_s  : byte_t;    -- ALTDDIO_OUT datain_l
  signal dq_ddr_oe_s : std_logic; -- ALTDDIO_OUT DQ output enable
  signal dqs_ddr_s   : std_logic_vector(0 downto 0); -- ALTDDIO_OUT DQS dataout

  -- load_o clock-domain crossing
  signal load_toggle_chain_s : std_logic_vector(3 downto 0);
  signal load_toggle_s : std_logic; -- toggles once per decoded command

  signal async_index_s     : std_logic_vector(clog2(2048) - 1 downto 0);
  signal async_resp_seen_s : std_logic;
  signal async_resp_kind_s : onfi_resp_kind_t;
  signal async_resp_len_s  : std_logic_vector(clog2(1024) - 1 downto 0);

  signal sync_index_s     : std_logic_vector(clog2(2048) - 1 downto 0);
  signal sync_resp_seen_s : std_logic;
  signal sync_resp_kind_s : onfi_resp_kind_t;

  function decode_row(
    cmd      : onfi_command_t;
    addr     : byte_array_t;
    addr_cnt : std_logic_vector
  ) return std_logic_vector is
    variable row_v : std_logic_vector(15 downto 0) := (others => '0');
  begin
    case cmd is
      when ONFI_READ | ONFI_READ_CACHE_RANDOM | ONFI_PAGE_PROGRAM | ONFI_PAGE_CACHE_PROGRAM | ONFI_INTERLEAVED_2 =>
        assert addr_cnt >= 4
          report "addr_cnt < 4!"
          severity error;
        row_v := addr(3) & addr(2);

      when ONFI_READ_COPYBACK | ONFI_BLOCK_ERASE | ONFI_COPYBACK_PROGRAM | ONFI_INTERLEAVED_3 =>
        assert addr_cnt >= 2
          report "addr_cnt < 2!"
          severity error;
        row_v := addr(1) & addr(0);

      when others => null;
    end case;
    return row_v;
  end function;

  function decode_col(
    cmd      : onfi_command_t;
    addr     : byte_array_t;
    addr_cnt : std_logic_vector
  ) return std_logic_vector is
    variable col_v : std_logic_vector(15 downto 0) := (others => '0');
  begin
    case cmd is
      when ONFI_READ | ONFI_CHANGE_READ_COLUMN | ONFI_READ_CACHE_RANDOM |
           ONFI_PAGE_PROGRAM | ONFI_PAGE_CACHE_PROGRAM | ONFI_INTERLEAVED_2 |
           ONFI_CHANGE_WRITE_COLUMN =>
        if addr_cnt >= 2 then
          col_v := addr(1) & addr(0);
        end if;
      when ONFI_READ_ID | ONFI_READ_PARAMETER_PAGE | ONFI_READ_UNIQUE_ID |
           ONFI_GET_FEATURES | ONFI_SET_FEATURES =>
        if addr_cnt >= 1 then
          col_v := x"00" & addr(0);
        end if;
      when others =>
        null;
    end case;
    return col_v;
  end function;

begin

  -- No array is implemented, so every operation completes immediately.
  rb_no <= '1';

  async_oe_s <= (not sync_mode_s) and async_valid_s and resp_active_s and
                (not en_ni) and (not cle_i) and (not ale_i);
  sync_oe_s  <= sync_mode_s and sync_valid_s and resp_active_s and
                (not en_ni) and (not cle_i) and (not ale_i);

  -- The DDR primitive must be the only driver of its pin. Therefore, both
  -- async and sync paths must be driven by the DDR primitive, but on async
  -- path both halfcycles are the same.
  dq_ddr_h_s  <= sync_h_s when sync_mode_s = '1' else async_dq_s;
  dq_ddr_l_s  <= sync_l_s when sync_mode_s = '1' else async_dq_s;
  dq_ddr_oe_s <= sync_oe_s or async_oe_s;

  u_dq_ddr : entity work.Onfi_DQ_DDR
    port map (
      datain_h => dq_ddr_h_s,
      datain_l => dq_ddr_l_s,
      outclock => clk_i,
      aclr     => not rst_ni,
      oe       => dq_ddr_oe_s,
      dataout  => dq_io
    );

  u_dqs_ddr : entity work.Onfi_DQS_DDR
    port map (
      datain_h => "1",
      datain_l => "0",
      outclock => clk_i,
      aclr     => not rst_ni,
      oe       => sync_oe_s,
      dataout  => dqs_ddr_s
    );

  dqs_io <= dqs_ddr_s(0); -- DDR primitive tristates when sync_oe_s = '0'

  -- Command sequence tracking: collect addresses after the first opcode and
  -- complete on the second opcode (or after the single address cycle).
  cmd_fsm : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      read_state_s <= READ_IDLE;
    elsif rising_edge(clk_i) then
      case read_state_s is
        when READ_IDLE =>
          if we_chain_s(1) = '0' and we_chain_s(0) = '1' and en_ni = '0' and cle_i = '1' then
            if is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
              read_state_s <= READ_ADDR_COLLECT;
            end if;
          end if;

        when READ_ADDR_COLLECT =>
          if we_chain_s(1) = '0' and we_chain_s(0) = '1' and en_ni = '0' then
            if cle_i = '1' then
              if is_valid_op_pair(pending_op_s, dq_io) then
                read_state_s <= READ_IDLE;
              elsif pending_op_s = x"85" and addr_cnt_s >= 2 then
                if is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
                  read_state_s <= READ_ADDR_COLLECT;
                else
                  read_state_s <= READ_IDLE;
                end if;
              elsif is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
                read_state_s <= READ_ADDR_COLLECT;
              else
                read_state_s <= READ_IDLE;
              end if;
            elsif ale_i = '1' then
              if pending_op_s = x"EF" and addr_cnt_s = 0 then
                read_state_s <= READ_FEATURE;
              elsif is_second_cycle_op(pending_op_s) and addr_cnt_s = 0 then
                read_state_s <= READ_IDLE;
              end if;
            elsif pending_op_s = x"85" and addr_cnt_s >= 2 then
              read_state_s <= READ_IDLE;
            end if;
          end if;

        when READ_FEATURE =>
          if we_chain_s(1) = '0' and we_chain_s(0) = '1' and en_ni = '0' then
            if cle_i = '1' then
              if is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
                read_state_s <= READ_ADDR_COLLECT;
              else
                read_state_s <= READ_IDLE;
              end if;
            elsif ale_i = '0' then
              if feat_cnt_s = 3 then
                read_state_s <= READ_IDLE;
              end if;
            end if;
          end if;
      end case;
    end if;
  end process cmd_fsm;

  cmd_clock : process (clk_i, rst_ni) is
    variable next_pending_op_v   : byte_t;
    variable next_addr_bytes_v   : byte_array_t(0 to 4);
    variable next_addr_cnt_v     : std_logic_vector(clog2(5) - 1 downto 0);
    variable final_cmd_v         : onfi_command_t;
    variable final_row_v         : std_logic_vector(15 downto 0);
    variable final_col_v         : std_logic_vector(15 downto 0);
    variable do_load_v           : boolean;
    variable addr_v              : byte_array_t(0 to 4);
    variable next_feature_addr_v : byte_t;
    variable next_feat_cnt_v     : std_logic_vector(clog2(3) - 1 downto 0);
    variable next_sync_mode_v    : std_logic;
  begin
    if rst_ni = '0' then
      pending_op_s   <= x"00";
      addr_bytes_s   <= (others => (others => '0'));
      addr_cnt_s     <= (others => '0');
      feature_addr_s <= x"00";
      feat_cnt_s     <= (others => '0');
      cmd_o          <= ONFI_EMPTY;
      resp_cmd_s     <= ONFI_EMPTY;
      row_o          <= (others => '0');
      col_o          <= (others => '0');
      load_toggle_s  <= '0';
      resp_active_s  <= '0';
      resp_new_s     <= '0';
      sync_mode_s    <= '0';
    elsif rising_edge(clk_i) then
      if (we_chain_s(1) = '0' and we_chain_s(0) = '1') then

        next_pending_op_v   := pending_op_s;
        next_addr_bytes_v   := addr_bytes_s;
        next_addr_cnt_v     := addr_cnt_s;
        next_feature_addr_v := feature_addr_s;
        next_feat_cnt_v     := feat_cnt_s;
        next_sync_mode_v    := sync_mode_s;
        final_cmd_v         := ONFI_EMPTY;
        final_row_v         := (others => '0');
        final_col_v         := (others => '0');
        do_load_v           := false;
        addr_v              := addr_bytes_s;

        if en_ni = '0' then
          if cle_i = '1' and (read_state_s = READ_IDLE or read_state_s = READ_FEATURE) then
            if is_standalone_op(dq_io) then
              final_cmd_v     := op_to_command(dq_io);
              do_load_v       := true;
              next_addr_cnt_v := (others => '0');
            elsif is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
              next_pending_op_v := dq_io;
              next_addr_cnt_v   := (others => '0');
              next_addr_bytes_v := (others => (others => '0'));
            end if;
            next_feat_cnt_v := (others => '0');
          elsif read_state_s = READ_FEATURE then
            if ale_i = '0' then
              if feat_cnt_s = 0 and feature_addr_s = x"01" then
                next_sync_mode_v := dq_io(4) or dq_io(5);
              end if;
              if feat_cnt_s = 3 then
                next_feat_cnt_v := (others => '0');
              else
                next_feat_cnt_v := feat_cnt_s + 1;
              end if;
            end if;
          elsif read_state_s = READ_ADDR_COLLECT then
            if cle_i = '1' then
              if is_valid_op_pair(pending_op_s, dq_io) then
                final_cmd_v     := op_pair_to_command(pending_op_s, dq_io);
                final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
                final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
                do_load_v       := true;
                next_addr_cnt_v := (others => '0');
              elsif pending_op_s = x"85" and addr_cnt_s >= 2 then
                final_cmd_v     := ONFI_CHANGE_WRITE_COLUMN;
                final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
                final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
                do_load_v       := true;
                next_addr_cnt_v := (others => '0');
                if is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
                  next_pending_op_v := dq_io;
                  next_addr_bytes_v := (others => (others => '0'));
                end if;
              elsif is_standalone_op(dq_io) then
                final_cmd_v     := op_to_command(dq_io);
                do_load_v       := true;
                next_addr_cnt_v := (others => '0');
              elsif is_first_cycle_op(dq_io) or is_second_cycle_op(dq_io) then
                next_pending_op_v := dq_io;
                next_addr_cnt_v   := (others => '0');
                next_addr_bytes_v := (others => (others => '0'));
              end if;
            elsif ale_i = '1' then
              if is_second_cycle_op(pending_op_s) then
                addr_v      := (others => (others => '0'));
                addr_v(0)   := dq_io;
                final_cmd_v := op_to_command(pending_op_s);
                final_row_v := decode_row(final_cmd_v, addr_v, conv_std_logic_vector(1, 1));
                final_col_v := decode_col(final_cmd_v, addr_v, conv_std_logic_vector(1, 1));
                do_load_v   := true;
                next_addr_cnt_v := (others => '0');
                next_feature_addr_v := dq_io;
                next_feat_cnt_v     := (others => '0');
              elsif addr_cnt_s < 5 then
                addr_v                           := addr_bytes_s;
                addr_v(conv_integer(addr_cnt_s)) := dq_io;
                next_addr_bytes_v                := addr_v;
                next_addr_cnt_v                  := addr_cnt_s + 1;
              end if;
            else
              if pending_op_s = x"85" and addr_cnt_s >= 2 then
                final_cmd_v     := ONFI_CHANGE_WRITE_COLUMN;
                final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
                final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
                do_load_v       := true;
                next_addr_cnt_v := (others => '0');
              end if;
            end if;
          end if;
        end if;

        pending_op_s   <= next_pending_op_v;
        addr_bytes_s   <= next_addr_bytes_v;
        addr_cnt_s     <= next_addr_cnt_v;
        feature_addr_s <= next_feature_addr_v;
        feat_cnt_s     <= next_feat_cnt_v;
        sync_mode_s    <= next_sync_mode_v;

        if do_load_v then
          load_toggle_s <= not load_toggle_s;
          cmd_o         <= final_cmd_v;
          row_o         <= final_row_v;
          col_o         <= final_col_v;

          resp_cmd_s    <= final_cmd_v;
          resp_active_s <= '0';

          if is_read_command(final_cmd_v) then
            resp_new_s <= not resp_new_s;
            resp_active_s <= '1';
          end if;
        end if;

      end if;

    end if;
  end process cmd_clock;

  -- Asynchronous engine, sampling data on RE# falling edge.
  async_clock : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      async_index_s     <= (others => '0');
      async_resp_seen_s <= '0';
      async_resp_len_s  <= (others => '0');
      async_resp_kind_s <= ONFI_RESP_NONE;
      async_dq_s        <= x"00";
      async_valid_s     <= '0';
      re_chain_s  <= (others => '1');
    elsif rising_edge(clk_i) then
      async_resp_len_s  <= conv_std_logic_vector(response_len_for(resp_cmd_s), async_resp_len_s'length);
      async_resp_kind_s <= response_kind_for(resp_cmd_s);

      if (sync_mode_s = '0' or async_resp_seen_s /= resp_new_s) then
        async_index_s     <= (others => '0');
        async_resp_seen_s <= resp_new_s;
        async_dq_s        <= x"00";
        async_valid_s     <= '0';
      elsif (re_chain_s(0) = '0' and re_chain_s(1) = '1') then
        if (async_index_s = 0) then
          async_dq_s    <= onfi_response_byte(async_resp_kind_s, 0);
          async_index_s <= conv_std_logic_vector(1, async_index_s'length);
          async_valid_s <= '1';
        elsif (async_resp_len_s = 0 or async_index_s < async_resp_len_s) then
          async_dq_s    <= onfi_response_byte(async_resp_kind_s, async_index_s);
          async_index_s <= async_index_s + 1;
          async_valid_s <= '1';
        else
          async_dq_s    <= onfi_response_byte(async_resp_kind_s, async_resp_len_s - 1);
          async_valid_s <= '1';
        end if;
      end if;
    end if;
  end process async_clock;

  -- Source-synchronous DDR read engine.
  sync_clock : process (clk_i, rst_ni) is
  begin

    if (rst_ni = '0') then
      sync_index_s     <= (others => '0');
      sync_resp_seen_s <= '0';
      sync_resp_kind_s <= ONFI_RESP_NONE;
      sync_h_s         <= x"00";
      sync_l_s         <= x"00";
      async_valid_s    <= '0';
    elsif falling_edge(clk_i) then
      sync_resp_kind_s <= response_kind_for(resp_cmd_s);

      if (sync_mode_s = '0' or sync_resp_seen_s /= resp_new_s) then
        sync_h_s         <= x"00";
        sync_l_s         <= x"00";
        sync_index_s     <= (others => '0');
        sync_valid_s     <= '0';
        sync_resp_seen_s <= resp_new_s;
      elsif (sync_valid_s = '0') then
        sync_h_s     <= onfi_response_byte(sync_resp_kind_s, 0);
        sync_l_s     <= onfi_response_byte(sync_resp_kind_s, 1);
        sync_index_s <= conv_std_logic_vector(2, sync_index_s'length);
        sync_valid_s <= '1';
      else
        sync_h_s <= onfi_response_byte(sync_resp_kind_s, sync_index_s);
        sync_l_s <= onfi_response_byte(sync_resp_kind_s, sync_index_s + 1);
        if sync_index_s < 2046 then
          sync_index_s <= sync_index_s + 2;
        end if;

      end if;
    end if;

  end process sync_clock;

  -- load_o is a single clk_i pulse. The toggle handshake keeps the slow
  -- asynchronous WE# side out of the framebuffer clock domain.
  load_sync : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      load_toggle_chain_s <= (others => '0');
      load_o              <= '0';
      re_chain_s          <= (others => '1');
      we_chain_s          <= (others => '1');
    elsif rising_edge(clk_i) then
      load_toggle_chain_s <= load_toggle_s & load_toggle_chain_s(load_toggle_chain_s'high downto 1);
      load_o              <= load_toggle_chain_s(1) xor load_toggle_chain_s(0);
      re_chain_s          <= re_ni & re_chain_s(re_chain_s'high downto 1);
      we_chain_s          <= we_ni & we_chain_s(we_chain_s'high downto 1);
    end if;
  end process load_sync;

end architecture rtl;
