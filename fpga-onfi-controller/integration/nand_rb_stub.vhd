library ieee;
  use ieee.std_logic_1164.all;
  use work.Onfi_Pkg.all;

-- Minimal NAND R/B# responder for board demo without a NAND flash.
entity nand_rb_stub is
  generic (
    BUSY_DELAY_CYCLES_G : positive := 8;
    BUSY_CYCLES_G       : positive := 128
  );
  port (
    clk_i   : in  std_logic;
    rst_ni  : in  std_logic;
    ce_ni   : in  std_logic;
    cle_i   : in  std_logic;
    we_ni   : in  std_logic;
    dq_i    : in  byte_t;
    rb_no   : out std_logic
  );
end entity nand_rb_stub;

architecture rtl of nand_rb_stub is
  type state_t is (IDLE, WAIT_BUSY, BUSY);

  signal state_r   : state_t;
  signal counter_r : natural range 0 to BUSY_DELAY_CYCLES_G + BUSY_CYCLES_G;

  signal we_meta_r       : std_logic;
  signal we_sync_r       : std_logic;
  signal we_prev_r       : std_logic;
  signal ce_meta_r       : std_logic;
  signal ce_sync_r       : std_logic;
  signal cle_meta_r      : std_logic;
  signal cle_sync_r      : std_logic;
  signal dq_meta_r       : byte_t;
  signal dq_sync_r       : byte_t;
  signal reset_command_s : std_logic;
begin
  -- WE# is sampled with CLE, CE# and DQ, all with the same latency.
  sync_inputs : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      we_meta_r  <= '1';
      we_sync_r  <= '1';
      we_prev_r  <= '1';
      ce_meta_r  <= '1';
      ce_sync_r  <= '1';
      cle_meta_r <= '0';
      cle_sync_r <= '0';
      dq_meta_r  <= (others => '0');
      dq_sync_r  <= (others => '0');
    elsif rising_edge(clk_i) then
      we_meta_r  <= we_ni;
      we_sync_r  <= we_meta_r;
      we_prev_r  <= we_sync_r;
      ce_meta_r  <= ce_ni;
      ce_sync_r  <= ce_meta_r;
      cle_meta_r <= cle_i;
      cle_sync_r <= cle_meta_r;
      dq_meta_r  <= dq_i;
      dq_sync_r  <= dq_meta_r;
    end if;
  end process sync_inputs;

  reset_command_s <= '1' when we_prev_r = '0' and we_sync_r = '1' and
                              ce_sync_r = '0' and cle_sync_r = '1' and
                              dq_sync_r = x"FF" else '0';

  switch_state : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= IDLE;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE =>
          if reset_command_s = '1' then
            state_r <= WAIT_BUSY;
          end if;

        when WAIT_BUSY =>
          if counter_r = BUSY_DELAY_CYCLES_G - 1 then
            state_r <= BUSY;
          end if;

        when BUSY =>
          if counter_r = BUSY_CYCLES_G - 1 then
            state_r <= IDLE;
          end if;
      end case;
    end if;
  end process switch_state;

  assign_signals : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      counter_r <= 0;
    elsif rising_edge(clk_i) then
      case state_r is
        when IDLE =>
          counter_r <= 0;

        when WAIT_BUSY =>
          if counter_r = BUSY_DELAY_CYCLES_G - 1 then
            counter_r <= 0;
          else
            counter_r <= counter_r + 1;
          end if;

        when BUSY =>
          if counter_r = BUSY_CYCLES_G - 1 then
            counter_r <= 0;
          else
            counter_r <= counter_r + 1;
          end if;
      end case;
    end if;
  end process assign_signals;

  rb_no <= '0' when state_r = BUSY else '1';
end architecture rtl;
