library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Onfi_Receiver_Pkg.all;

-- Asynchronous RE#-clocked read engine.
entity Onfi_Async_Engine is
  port (
    clk_i    : in  std_logic;
    rst_ni   : in  std_logic;
    active_i : in  std_logic; -- a read response is selected
    seq_i    : in  std_logic; -- toggles for every new response
    kind_i   : in  onfi_resp_kind_t;
    len_i    : in  natural range 0 to 1024; -- 0 = unlimited

    re_ni    : in  std_logic; -- Read Enable#
    data_o   : out byte_t;
    valid_o  : out std_logic -- RE# edge has been seen
  );
end entity Onfi_Async_Engine;

architecture rtl of Onfi_Async_Engine is

  signal index_s    : natural range 0 to 2048; -- next byte index
  signal seen_s     : std_logic;               -- sequence value consumed by this engine
  signal data_s     : byte_t;                  -- current read byte
  signal valid_s    : std_logic;               -- data_s is valid
  signal re_shift_s : std_logic_vector(1 downto 0); -- RE# synchronizer / edge detector

begin

  read_clock : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      index_s    <= 0;
      seen_s     <= seq_i;
      data_s     <= x"00";
      valid_s    <= '0';
      re_shift_s <= (others => '1');
    elsif rising_edge(clk_i) then
      -- Shift older sample into bit 0, newest RE# sample into bit 1.
      re_shift_s <= re_ni & re_shift_s(1);

      if active_i = '0' then
        index_s <= 0;
        seen_s  <= seq_i;
        data_s  <= x"00";
        valid_s <= '0';
      elsif seen_s /= seq_i then
        index_s <= 0;
        seen_s  <= seq_i;
        data_s  <= x"00";
        valid_s <= '0';
      elsif re_shift_s(0) = '1' and re_shift_s(1) = '0' then
        if index_s = 0 then
          data_s  <= onfi_response_byte(kind_i, 0);
          index_s <= 1;
          valid_s <= '1';
        elsif len_i = 0 or index_s < len_i then
          data_s  <= onfi_response_byte(kind_i, index_s);
          index_s <= index_s + 1;
          valid_s <= '1';
        else
          data_s  <= onfi_response_byte(kind_i, len_i - 1);
          valid_s <= '1';
        end if;
      end if;
    end if;
  end process read_clock;

  data_o  <= data_s;
  valid_o <= valid_s;

end architecture rtl;


library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Onfi_Receiver_Pkg.all;

-- Source-synchronous DDR read engine.
--
-- Loads a byte pair on every falling clk_i edge and emits them with
-- ALTDDIO_OUT on both clock edges. The orchestrator owns the pin tri-state
-- selection and passes oe_i into the DDR primitives.
entity Onfi_Sync_Engine is
  port (
    clk_i    : in  std_logic;
    rst_ni   : in  std_logic;
    active_i : in  std_logic; -- a read response is selected
    seq_i    : in  std_logic; -- toggles for every new response
    kind_i   : in  onfi_resp_kind_t;
    oe_i     : in  std_logic; -- DQ/DQS DDR output enable

    valid_o  : out std_logic; -- DDR pair has been primed
    dq_o     : out std_logic_vector(7 downto 0);
    dqs_o    : out std_logic
  );
end entity Onfi_Sync_Engine;

architecture rtl of Onfi_Sync_Engine is

  signal index_s : natural range 0 to 2048; -- next byte index (two per clock)
  signal seen_s  : std_logic;               -- sequence value consumed by this engine
  signal valid_s : std_logic;               -- DDR pair has been primed
  signal h_s     : byte_t;                  -- byte emitted on the rising clock edge
  signal l_s     : byte_t;                  -- byte emitted on the falling clock edge

  signal dq_ddr_s  : std_logic_vector(7 downto 0);
  signal dqs_ddr_s : std_logic_vector(0 downto 0);

begin

  sync_clock : process (all) is
  begin
    if (rst_ni = '0' or active_i = '0' or seen_s /= seq_i) then
      index_s <= 0;
      seen_s  <= seq_i;
      h_s     <= x"00";
      l_s     <= x"00";
      valid_s <= '0';
    elsif falling_edge(clk_i) then
      if valid_s = '0' then
        h_s     <= onfi_response_byte(kind_i, 0);
        l_s     <= onfi_response_byte(kind_i, 1);
        index_s <= 2;
        valid_s <= '1';
      else
        h_s     <= onfi_response_byte(kind_i, index_s);
        l_s     <= onfi_response_byte(kind_i, index_s + 1);
        if index_s < 2046 then
          index_s <= index_s + 2;
        end if;
      end if;
    end if;
  end process sync_clock;

  u_dq_ddr : entity work.Onfi_DQ_DDR
    port map (
      datain_h => h_s,
      datain_l => l_s,
      outclock => clk_i,
      aclr     => not rst_ni,
      oe       => oe_i,
      dataout  => dq_ddr_s
    );

  u_dqs_ddr : entity work.Onfi_DQS_DDR
    port map (
      datain_h => "1",
      datain_l => "0",
      outclock => clk_i,
      aclr     => not rst_ni,
      oe       => oe_i,
      dataout  => dqs_ddr_s
    );

  valid_o <= valid_s;
  dq_o    <= dq_ddr_s;
  dqs_o   <= dqs_ddr_s(0);

end architecture rtl;


library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;
  use work.Onfi_Receiver_Pkg.all;
  use work.Command_Display_Pkg.all;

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
  generic (
    ONFI_DQ_SIZE_G : positive := 8
  );
  port (
    dq_io  : inout std_logic_vector(ONFI_DQ_SIZE_G - 1 downto 0); -- Data bus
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
  signal addr_cnt_s     : natural range 0 to 5;   -- number of valid address bytes
  signal feature_addr_s : byte_t;                 -- SET FEATURES feature address
  signal feat_cnt_s     : natural range 0 to 3;   -- SET FEATURES data byte counter

  -- Shared response selection passed to both engines
  signal resp_active_s : std_logic;               -- a read response is selected
  signal resp_kind_s   : onfi_resp_kind_t;        -- data source for the response
  signal resp_len_s    : natural range 0 to 1024; -- response length; 0 = unlimited
  signal resp_seq_s    : std_logic;               -- toggles for every new response

  -- Asynchronous engine outputs
  signal async_data_s  : byte_t;    -- current RE#-clocked read byte
  signal async_valid_s : std_logic; -- async byte is valid

  -- Sync engine outputs and control
  signal sync_mode_s  : std_logic; -- timing mode is NV-DDR
  signal sync_valid_s : std_logic; -- sync DDR pair has been primed
  signal sync_oe_s    : std_logic; -- DQ/DQS DDR output enable
  signal sync_dq_s    : std_logic_vector(7 downto 0);
  signal sync_dqs_s   : std_logic;

  -- Data bus and tri-state control
  signal dq_oe_s : std_logic; -- asynchronous DQ output enable
  signal dq_in_s : byte_t;    -- byte read from DQ

  -- load_o clock-domain crossing
  signal load_toggle_s : std_logic; -- toggles once per decoded command
  signal load_meta_s   : std_logic; -- first synchronizer stage
  signal load_sync_s   : std_logic; -- second synchronizer stage
  signal load_prev_s   : std_logic; -- previous synchronized value for edge detection

  function decode_row(
    cmd      : onfi_command_t;
    addr     : byte_array_t;
    addr_cnt : natural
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
    addr_cnt : natural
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

  function response_kind_for(cmd : onfi_command_t) return onfi_resp_kind_t is
  begin
    case cmd is
      when ONFI_READ_STATUS | ONFI_READ_STATUS_ENHANCED =>
        return ONFI_RESP_STATUS;
      when ONFI_READ_PARAMETER_PAGE =>
        return ONFI_RESP_PARAM;
      when ONFI_READ | ONFI_READ_COPYBACK | ONFI_CHANGE_READ_COLUMN |
           ONFI_READ_CACHE_RANDOM | ONFI_READ_CACHE_SEQUENTIAL | ONFI_READ_ID |
           ONFI_READ_UNIQUE_ID | ONFI_GET_FEATURES =>
        return ONFI_RESP_ZERO;
      when others =>
        return ONFI_RESP_NONE;
    end case;
  end function;

  function response_len_for(cmd : onfi_command_t) return natural is
  begin
    case cmd is
      when ONFI_READ_STATUS | ONFI_READ_STATUS_ENHANCED => return 1;
      when ONFI_READ_ID                               => return 5;
      when ONFI_READ_PARAMETER_PAGE                  => return 768;
      when ONFI_GET_FEATURES                         => return 4;
      when others                                    => return 0;
    end case;
  end function;

begin

  assert ONFI_DQ_SIZE_G = 8
    report "Only the 8-bit ONFI data bus is implemented"
    severity failure;

  dq_in_s <= dq_io(7 downto 0);

  -- No array is implemented, so every operation completes immediately.
  rb_no <= '1';

  dq_oe_s <= async_valid_s and resp_active_s and (not sync_mode_s) and
             (not en_ni) and (not cle_i) and (not ale_i);

  sync_oe_s <= sync_mode_s and sync_valid_s and resp_active_s and
               (not en_ni) and (not cle_i) and (not ale_i);

  dq_io <= sync_dq_s when sync_oe_s = '1' else -- DQ owned by source-synchronous path
           async_data_s when dq_oe_s = '1' else -- DQ owned by RE#-clocked async path
           (others => 'Z');

  dqs_io <= sync_dqs_s when sync_oe_s = '1' else
            'Z';

  u_async_engine : entity work.Onfi_Async_Engine
    port map (
      clk_i    => clk_i,
      rst_ni   => rst_ni,
      active_i => resp_active_s,
      seq_i    => resp_seq_s,
      kind_i   => resp_kind_s,
      len_i    => resp_len_s,
      re_ni    => re_ni,
      data_o   => async_data_s,
      valid_o  => async_valid_s
    );

  u_sync_engine : entity work.Onfi_Sync_Engine
    port map (
      clk_i    => clk_i,
      rst_ni   => rst_ni,
      active_i => resp_active_s,
      seq_i    => resp_seq_s,
      kind_i   => resp_kind_s,
      oe_i     => sync_oe_s,
      valid_o  => sync_valid_s,
      dq_o     => sync_dq_s,
      dqs_o    => sync_dqs_s
    );

  -- Command sequence tracking: collect addresses after the first opcode and
  -- complete on the second opcode (or after the single address cycle).
  cmd_fsm : process (we_ni, rst_ni) is
  begin
    if rst_ni = '0' then
      read_state_s <= READ_IDLE;
    elsif rising_edge(we_ni) then
      case read_state_s is
        when READ_IDLE =>
          if en_ni = '0' and cle_i = '1' then
            if is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
              read_state_s <= READ_ADDR_COLLECT;
            end if;
          end if;

        when READ_ADDR_COLLECT =>
          if en_ni = '0' then
            if cle_i = '1' then
              if is_valid_op_pair(pending_op_s, dq_in_s) then
                read_state_s <= READ_IDLE;
              elsif pending_op_s = x"85" and addr_cnt_s >= 2 then
                if is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
                  read_state_s <= READ_ADDR_COLLECT;
                else
                  read_state_s <= READ_IDLE;
                end if;
              elsif is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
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
          if en_ni = '0' then
            if cle_i = '1' then
              if is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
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

  cmd_clock : process (we_ni, rst_ni) is
    variable next_pending_op_v : byte_t;
    variable next_addr_bytes_v : byte_array_t(0 to 4);
    variable next_addr_cnt_v   : natural range 0 to 5;
    variable final_cmd_v       : onfi_command_t;
    variable final_row_v       : std_logic_vector(15 downto 0);
    variable final_col_v       : std_logic_vector(15 downto 0);
    variable do_load_v         : boolean;
    variable addr_v            : byte_array_t(0 to 4);
    variable next_feature_addr_v : byte_t;
    variable next_feat_cnt_v   : natural range 0 to 3;
    variable next_sync_mode_v  : std_logic;
  begin
    if rst_ni = '0' then
      pending_op_s   <= x"00";
      addr_bytes_s   <= (others => (others => '0'));
      addr_cnt_s     <= 0;
      feature_addr_s <= x"00";
      feat_cnt_s     <= 0;
      cmd_o          <= ONFI_EMPTY;
      row_o          <= (others => '0');
      col_o          <= (others => '0');
      load_toggle_s  <= '0';
      resp_active_s  <= '0';
      resp_kind_s    <= ONFI_RESP_NONE;
      resp_len_s     <= 0;
      resp_seq_s     <= '0';
      sync_mode_s    <= '0';
    elsif rising_edge(we_ni) then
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
          if is_standalone_op(dq_in_s) then
            final_cmd_v     := op_to_command(dq_in_s);
            do_load_v       := true;
            next_addr_cnt_v := 0;
          elsif is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
            next_pending_op_v := dq_in_s;
            next_addr_cnt_v   := 0;
            next_addr_bytes_v := (others => (others => '0'));
          end if;
          next_feat_cnt_v := 0;
        elsif read_state_s = READ_FEATURE then
          if ale_i = '0' then
            if feat_cnt_s = 0 and feature_addr_s = x"01" then
              next_sync_mode_v := dq_in_s(4) or dq_in_s(5);
            end if;
            if feat_cnt_s = 3 then
              next_feat_cnt_v := 0;
            else
              next_feat_cnt_v := feat_cnt_s + 1;
            end if;
          end if;
        elsif read_state_s = READ_ADDR_COLLECT then
          if cle_i = '1' then
            if is_valid_op_pair(pending_op_s, dq_in_s) then
              final_cmd_v     := op_pair_to_command(pending_op_s, dq_in_s);
              final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
              final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
              do_load_v       := true;
              next_addr_cnt_v := 0;
            elsif pending_op_s = x"85" and addr_cnt_s >= 2 then
              final_cmd_v     := ONFI_CHANGE_WRITE_COLUMN;
              final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
              final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
              do_load_v       := true;
              next_addr_cnt_v := 0;
              if is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
                next_pending_op_v := dq_in_s;
                next_addr_bytes_v := (others => (others => '0'));
              end if;
            elsif is_standalone_op(dq_in_s) then
              final_cmd_v     := op_to_command(dq_in_s);
              do_load_v       := true;
              next_addr_cnt_v := 0;
            elsif is_first_cycle_op(dq_in_s) or is_second_cycle_op(dq_in_s) then
              next_pending_op_v := dq_in_s;
              next_addr_cnt_v   := 0;
              next_addr_bytes_v := (others => (others => '0'));
            end if;
          elsif ale_i = '1' then
            if is_second_cycle_op(pending_op_s) then
              addr_v      := (others => (others => '0'));
              addr_v(0)   := dq_in_s;
              final_cmd_v := op_to_command(pending_op_s);
              final_row_v := decode_row(final_cmd_v, addr_v, 1);
              final_col_v := decode_col(final_cmd_v, addr_v, 1);
              do_load_v   := true;
              next_addr_cnt_v := 0;
              next_feature_addr_v := dq_in_s;
              next_feat_cnt_v     := 0;
            elsif addr_cnt_s < 5 then
              addr_v                    := addr_bytes_s;
              addr_v(addr_cnt_s)        := dq_in_s;
              next_addr_bytes_v         := addr_v;
              next_addr_cnt_v           := addr_cnt_s + 1;
            end if;
          else
            if pending_op_s = x"85" and addr_cnt_s >= 2 then
              final_cmd_v     := ONFI_CHANGE_WRITE_COLUMN;
              final_row_v     := decode_row(final_cmd_v, addr_bytes_s, addr_cnt_s);
              final_col_v     := decode_col(final_cmd_v, addr_bytes_s, addr_cnt_s);
              do_load_v       := true;
              next_addr_cnt_v := 0;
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
        cmd_o <= final_cmd_v;
        row_o <= final_row_v;
        col_o <= final_col_v;
        resp_kind_s <= response_kind_for(final_cmd_v);
        resp_len_s <= response_len_for(final_cmd_v);
        resp_active_s <= '0';

        if is_read_command(final_cmd_v) then
          resp_seq_s <= not resp_seq_s;
          resp_active_s <= '1';
        end if;
      end if;

    end if;
  end process cmd_clock;

  -- load_o is a single clk_i pulse. The toggle handshake keeps the slow
  -- asynchronous WE# side out of the framebuffer clock domain.
  load_sync : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      load_meta_s <= '0';
      load_sync_s <= '0';
      load_prev_s <= '0';
      load_o      <= '0';
    elsif rising_edge(clk_i) then
      load_meta_s <= load_toggle_s;
      load_sync_s <= load_meta_s;
      load_prev_s <= load_sync_s;
      load_o      <= load_sync_s xor load_prev_s;
    end if;
  end process load_sync;

end architecture rtl;
