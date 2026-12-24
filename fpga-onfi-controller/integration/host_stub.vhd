library ieee;
  use ieee.std_logic_1164.all;
  use ieee.std_logic_arith.all;
  use work.Onfi_Pkg.all;

-- Sends two demonstration requests after reset.
entity host_stub is
  port (
    clk_i          : in  std_logic;
    rst_ni         : in  std_logic;

    avlsts_dout_o  : out avlst_word_t;
    avlsts_valid_o : out std_logic;
    avlsts_ready_i : in  std_logic;
    avlsts_sop_o   : out std_logic;
    avlsts_eop_o   : out std_logic;

    avlstm_din_i   : in  avlst_word_t;
    avlstm_valid_i : in  std_logic;
    avlstm_ready_o : out std_logic;
    avlstm_sop_i   : in  std_logic;
    avlstm_eop_i   : in  std_logic
  );
end entity host_stub;

architecture rtl of host_stub is
  type state_t is (SEND_ID_WORD0, SEND_ID_WORD1,
                   SEND_STATUS_WORD0, SEND_STATUS_WORD1, DONE);

  constant READ_ID_HEADER_C : avlst_request_header_t := (
    opcode     => command_to_internal_id(ONFI_READ_ID),
    request_id => x"0001",
    length     => conv_std_logic_vector(2, AVLST_LENGTH_WIDTH_C),
    address    => (others => '0'),
    first_mask => x"FF",
    last_mask  => x"FF"
  );

  constant READ_STATUS_HEADER_C : avlst_request_header_t := (
    opcode     => command_to_internal_id(ONFI_READ_STATUS),
    request_id => x"0002",
    length     => conv_std_logic_vector(1, AVLST_LENGTH_WIDTH_C),
    address    => (others => '0'),
    first_mask => x"FF",
    last_mask  => x"FF"
  );

  constant READ_ID_WORDS_C     : avlst_header_words_t :=
    avlst_encode_request_header(READ_ID_HEADER_C);
  constant READ_STATUS_WORDS_C : avlst_header_words_t :=
    avlst_encode_request_header(READ_STATUS_HEADER_C);

  signal state_r : state_t;
begin
  switch_state : process (clk_i, rst_ni)
  begin
    if rst_ni = '0' then
      state_r <= SEND_ID_WORD0;
    elsif rising_edge(clk_i) then
      case state_r is
        when SEND_ID_WORD0 =>
          if avlsts_ready_i = '1' then
            state_r <= SEND_ID_WORD1;
          end if;

        when SEND_ID_WORD1 =>
          if avlsts_ready_i = '1' then
            state_r <= SEND_STATUS_WORD0;
          end if;

        when SEND_STATUS_WORD0 =>
          if avlsts_ready_i = '1' then
            state_r <= SEND_STATUS_WORD1;
          end if;

        when SEND_STATUS_WORD1 =>
          if avlsts_ready_i = '1' then
            state_r <= DONE;
          end if;

        when DONE =>
          null;
      end case;
    end if;
  end process switch_state;

  assign_signals : process (all)
  begin
    avlsts_dout_o  <= (others => '0');
    avlsts_valid_o <= '0';
    avlsts_sop_o   <= '0';
    avlsts_eop_o   <= '0';
    avlstm_ready_o <= '1';

    if rst_ni = '1' then
      case state_r is
        when SEND_ID_WORD0 =>
          avlsts_dout_o  <= READ_ID_WORDS_C(0);
          avlsts_valid_o <= '1';
          avlsts_sop_o   <= '1';

        when SEND_ID_WORD1 =>
          avlsts_dout_o  <= READ_ID_WORDS_C(1);
          avlsts_valid_o <= '1';
          avlsts_eop_o   <= '1';

        when SEND_STATUS_WORD0 =>
          avlsts_dout_o  <= READ_STATUS_WORDS_C(0);
          avlsts_valid_o <= '1';
          avlsts_sop_o   <= '1';

        when SEND_STATUS_WORD1 =>
          avlsts_dout_o  <= READ_STATUS_WORDS_C(1);
          avlsts_valid_o <= '1';
          avlsts_eop_o   <= '1';

        when DONE =>
          null;
      end case;
    end if;
  end process assign_signals;
end architecture rtl;
