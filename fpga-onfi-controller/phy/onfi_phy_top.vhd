library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

-- Board-facing byte bridge. Internally the PHY still uses four 64-bit FIFOs.
-- Words are transferred least-significant byte first in both directions.
entity onfi_phy_top is
  port (
    clk_50m_i, rst_ni : in std_logic;
    pll_locked_o : out std_logic;

    rx_data_i : in byte_t;
    rx_valid_i, rx_payload_i : in std_logic;
    rx_ready_o : out std_logic;

    tx_req_i, tx_payload_i : in std_logic;
    tx_req_ready_o : out std_logic;
    tx_data_o : out byte_t;
    tx_valid_o : out std_logic;
    tx_ready_i : in std_logic;

    ce_n_o, cle_o, ale_o, we_n_o, re_n_o : out std_logic;
    dq_io : inout byte_t;
    dqs_io : inout std_logic_vector(0 downto 0);
    rb_n_i : in std_logic;
    wp_n_o : out std_logic
  );
end entity;

architecture rtl of onfi_phy_top is
  type tx_state_t is (TX_IDLE, TX_LOAD, TX_BYTES);
  signal tx_state_r : tx_state_t;
  signal core_ready_s, local_reset_n_s : std_logic;
  signal ready_sync_r : std_logic_vector(1 downto 0);

  signal rx_word_r, tx_word_r : std_logic_vector(63 downto 0);
  signal rx_index_r, tx_index_r : natural range 0 to 7;
  signal rx_payload_r, tx_payload_r, rx_pending_r : std_logic;

  signal hdr_in_full_s, payload_in_full_s, hdr_in_wr_s, payload_in_wr_s : std_logic;
  signal hdr_out_empty_s, rdata_empty_s, hdr_out_rd_s, rdata_rd_s : std_logic;
  signal hdr_out_word_s, rdata_word_s : std_logic_vector(63 downto 0);
begin
  local_reset_n_s <= ready_sync_r(1);
  pll_locked_o <= local_reset_n_s;

  rx_ready_o <= local_reset_n_s and not rx_pending_r;
  hdr_in_wr_s <= rx_pending_r and not rx_payload_r and not hdr_in_full_s;
  payload_in_wr_s <= rx_pending_r and rx_payload_r and not payload_in_full_s;

  tx_req_ready_o <= '1' when local_reset_n_s = '1' and tx_state_r = TX_IDLE and
    ((tx_payload_i = '0' and hdr_out_empty_s = '0') or
     (tx_payload_i = '1' and rdata_empty_s = '0')) else '0';
  hdr_out_rd_s <= tx_req_i and tx_req_ready_o and not tx_payload_i;
  rdata_rd_s <= tx_req_i and tx_req_ready_o and tx_payload_i;
  tx_valid_o <= '1' when tx_state_r = TX_BYTES else '0';
  tx_data_o <= tx_word_r(tx_index_r * 8 + 7 downto tx_index_r * 8);

  process (clk_50m_i, rst_ni, core_ready_s)
  begin
    if rst_ni = '0' or core_ready_s = '0' then
      ready_sync_r <= (others => '0');
    elsif rising_edge(clk_50m_i) then
      ready_sync_r <= ready_sync_r(0) & '1';
    end if;
  end process;

  process (clk_50m_i, local_reset_n_s)
  begin
    if local_reset_n_s = '0' then
      rx_word_r <= (others => '0');
      rx_index_r <= 0;
      rx_pending_r <= '0';
      rx_payload_r <= '0';
      tx_state_r <= TX_IDLE;
      tx_word_r <= (others => '0');
      tx_index_r <= 0;
      tx_payload_r <= '0';
    elsif rising_edge(clk_50m_i) then
      if hdr_in_wr_s = '1' or payload_in_wr_s = '1' then
        rx_pending_r <= '0';
      elsif rx_valid_i = '1' and rx_ready_o = '1' then
        rx_word_r(rx_index_r * 8 + 7 downto rx_index_r * 8) <= rx_data_i;
        if rx_index_r = 0 then
          rx_payload_r <= rx_payload_i;
        end if;
        if rx_index_r = 7 then
          rx_pending_r <= '1';
          rx_index_r <= 0;
        else
          rx_index_r <= rx_index_r + 1;
        end if;
      end if;

      case tx_state_r is
        when TX_IDLE =>
          if tx_req_i = '1' and tx_req_ready_o = '1' then
            tx_payload_r <= tx_payload_i;
            tx_state_r <= TX_LOAD;
          end if;
        when TX_LOAD =>
          if tx_payload_r = '1' then
            tx_word_r <= rdata_word_s;
          else
            tx_word_r <= hdr_out_word_s;
          end if;
          tx_index_r <= 0;
          tx_state_r <= TX_BYTES;
        when TX_BYTES =>
          if tx_ready_i = '1' then
            if tx_index_r = 7 then
              tx_state_r <= TX_IDLE;
            else
              tx_index_r <= tx_index_r + 1;
            end if;
          end if;
      end case;
    end if;
  end process;

  phy_inst : entity work.onfi_phy
    port map (
      clk_50m_i => clk_50m_i, clk_fsm_i => clk_50m_i, rst_ni => rst_ni,
      pll_locked_o => core_ready_s,
      hdr_in_wr_data_i => rx_word_r, hdr_in_wr_en_i => hdr_in_wr_s,
      hdr_in_full_o => hdr_in_full_s,
      payload_in_wr_data_i => rx_word_r, payload_in_wr_en_i => payload_in_wr_s,
      payload_in_full_o => payload_in_full_s,
      hdr_out_rd_data_o => hdr_out_word_s, hdr_out_rd_en_i => hdr_out_rd_s,
      hdr_out_empty_o => hdr_out_empty_s,
      rdata_rd_data_o => rdata_word_s, rdata_rd_en_i => rdata_rd_s, rdata_empty_o => rdata_empty_s,
      ce_n_o => ce_n_o, cle_o => cle_o, ale_o => ale_o, we_n_o => we_n_o, re_n_o => re_n_o,
      dq_io => dq_io, dqs_io => dqs_io, rb_n_i => rb_n_i, wp_n_o => wp_n_o
    );
end architecture;
