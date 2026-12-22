library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity avalon_stream_input is
  generic (
    HDR_FIFO_ADDRESS_WIDTH_G : positive := 4;
    ERR_FIFO_ADDRESS_WIDTH_G : positive := 4
  );
  port (
    sys_clock_i : in std_logic;
    sys_reset_ni : in std_logic;
    avl_st_data_i : in std_logic_vector(63 downto 0);
    avl_st_valid_i : in std_logic;
    avl_st_start_of_packet_i : in std_logic;
    avl_st_end_of_packet_i : in std_logic;
    avl_st_ready_o : out std_logic;
    data_fifo_full_i : in std_logic;
    data_fifo_write_data_o : out std_logic_vector(63 downto 0);
    data_fifo_write_en_o : out std_logic;
    hdr_fifo_wr_usedw_i : in std_logic_vector(HDR_FIFO_ADDRESS_WIDTH_G downto 0);
    hdr_fifo_write_data_o : out std_logic_vector(63 downto 0);
    hdr_fifo_write_en_o : out std_logic;
    err_fifo_wr_usedw_i : in std_logic_vector(ERR_FIFO_ADDRESS_WIDTH_G downto 0);
    err_fifo_write_data_o : out std_logic_vector(63 downto 0);
    err_fifo_write_en_o : out std_logic
  );
end entity avalon_stream_input;

architecture rtl of avalon_stream_input is
  constant FIFO_ADDRESS_WIDTH_C : positive := 9;
  constant HDR_FIFO_PAIR_LIMIT_C : natural := 2 ** HDR_FIFO_ADDRESS_WIDTH_G - 2;
  constant ERR_FIFO_PAIR_LIMIT_C : natural := 2 ** ERR_FIFO_ADDRESS_WIDTH_G - 2;
  type parser_state_t is (
    idle,
    read_headers,
    check_header,
    forward_data,
    skip_data,
    send_header,
    send_error
  );

  constant READ_OPCODE_C : std_logic_vector(7 downto 0) := x"00";
  constant CHANGE_READ_COLUMN_OPCODE_C : std_logic_vector(7 downto 0) := x"05";
  constant ERASE_BLOCK_OPCODE_C : std_logic_vector(7 downto 0) := x"60";
  constant READ_STATUS_OPCODE_C : std_logic_vector(7 downto 0) := x"70";
  constant PAGE_PROGRAM_OPCODE_C : std_logic_vector(7 downto 0) := x"80";
  constant CHANGE_WRITE_COLUMN_OPCODE_C : std_logic_vector(7 downto 0) := x"85";
  constant READ_ID_OPCODE_C : std_logic_vector(7 downto 0) := x"90";
  constant READ_PARAMETER_OPCODE_C : std_logic_vector(7 downto 0) := x"EC";
  constant GET_FEATURES_OPCODE_C : std_logic_vector(7 downto 0) := x"EE";
  constant SET_FEATURES_OPCODE_C : std_logic_vector(7 downto 0) := x"EF";
  constant RESET_OPCODE_C : std_logic_vector(7 downto 0) := x"FF";

  constant NO_ERROR_C : std_logic_vector(7 downto 0) := x"00";
  constant UNKNOWN_OPCODE_C : std_logic_vector(7 downto 0) := x"02";
  constant INVALID_LENGTH_C : std_logic_vector(7 downto 0) := x"03";
  constant INVALID_MASK_C : std_logic_vector(7 downto 0) := x"05";
  constant ERROR_PADDING_C : std_logic_vector(21 downto 0) := (others => '0');

  signal in_packet_r : std_logic;
  signal fifo_full_s : std_logic;
  signal fifo_empty_s : std_logic;

  signal parser_state_r : parser_state_t;
  signal read_pending_r : boolean;
  signal second_word_r : boolean;
  signal pair_write_r : boolean;
  signal word0_r : std_logic_vector(63 downto 0);
  signal word1_r : std_logic_vector(63 downto 0);
  signal remaining_words_r : natural range 0 to 128;
  signal error_code_r : std_logic_vector(7 downto 0);
begin
  input_fifo : entity work.async_fifo(rtl)
    generic map (
      DATA_WIDTH_G => 64,
      ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
    )
    port map (
      nrst_i => sys_reset_ni,
      wr_clk_i => sys_clock_i,
      rd_clk_i => sys_clock_i,
      wr_req_i => sys_reset_ni and not fifo_full_s and avl_st_valid_i and (in_packet_r or avl_st_start_of_packet_i),
      rd_req_i => std_logic'val(std_logic'pos('0') + boolean'pos(
        sys_reset_ni = '1' and fifo_empty_s = '0' and
        ((parser_state_r = read_headers and (not read_pending_r or not second_word_r)) or
         (parser_state_r = forward_data and remaining_words_r > 0 and
          (not read_pending_r or (data_fifo_full_i = '0' and remaining_words_r > 1))) or
         (parser_state_r = skip_data and remaining_words_r > 0 and
          (not read_pending_r or remaining_words_r > 1)))
      )),
      write_data_i => avl_st_data_i,
      read_data_o => data_fifo_write_data_o,
      wr_full_o => fifo_full_s,
      rd_empty_o => fifo_empty_s,
      wr_usedw_o => open,
      rd_usedw_o => open
    );

  avl_st_ready_o <= sys_reset_ni and not fifo_full_s;

  data_fifo_write_en_o <= '1' when sys_reset_ni = '1' and parser_state_r = forward_data and
                                  read_pending_r and data_fifo_full_i = '0' else '0';

  hdr_fifo_write_data_o <= word1_r when pair_write_r else word0_r;
  hdr_fifo_write_en_o <= '1' when sys_reset_ni = '1' and parser_state_r = send_header and
                                 (unsigned(hdr_fifo_wr_usedw_i) <= HDR_FIFO_PAIR_LIMIT_C or pair_write_r) else '0';

  err_fifo_write_data_o <= word1_r when pair_write_r else ERROR_PADDING_C & error_code_r & word0_r(33 downto 0);
  err_fifo_write_en_o <= '1' when sys_reset_ni = '1' and parser_state_r = send_error and
                                 (unsigned(err_fifo_wr_usedw_i) <= ERR_FIFO_PAIR_LIMIT_C or pair_write_r) else '0';

  parser_state_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      parser_state_r <= idle;
    elsif rising_edge(sys_clock_i) then
      case parser_state_r is
        when idle =>
          if fifo_empty_s = '0' and data_fifo_full_i = '0' and
             unsigned(hdr_fifo_wr_usedw_i) <= HDR_FIFO_PAIR_LIMIT_C and
             unsigned(err_fifo_wr_usedw_i) <= ERR_FIFO_PAIR_LIMIT_C then
            parser_state_r <= read_headers;
          end if;

        when read_headers =>
          if read_pending_r and second_word_r then
            parser_state_r <= check_header;
          end if;

        when check_header =>
          if second_word_r then
            if error_code_r /= NO_ERROR_C then
              parser_state_r <= send_error;
            elsif remaining_words_r = 0 then
              parser_state_r <= send_header;
            elsif ((word1_r(55 downto 48) = x"01" or word1_r(55 downto 48) = x"03" or
                    word1_r(55 downto 48) = x"07" or word1_r(55 downto 48) = x"0F" or
                    word1_r(55 downto 48) = x"1F" or word1_r(55 downto 48) = x"3F" or
                    word1_r(55 downto 48) = x"7F" or word1_r(55 downto 48) = x"FF") and
                   (word1_r(63 downto 56) = x"80" or word1_r(63 downto 56) = x"C0" or
                    word1_r(63 downto 56) = x"E0" or word1_r(63 downto 56) = x"F0" or
                    word1_r(63 downto 56) = x"F8" or word1_r(63 downto 56) = x"FC" or
                    word1_r(63 downto 56) = x"FE" or word1_r(63 downto 56) = x"FF")) then
              parser_state_r <= forward_data;
            else
              parser_state_r <= skip_data;
            end if;
          end if;

        when forward_data =>
          if data_fifo_write_en_o = '1' and remaining_words_r = 1 then
            parser_state_r <= send_header;
          end if;

        when skip_data =>
          if read_pending_r and remaining_words_r = 1 then
            parser_state_r <= send_error;
          end if;

        when send_header | send_error =>
          if pair_write_r then
            parser_state_r <= idle;
          end if;
      end case;
    end if;
  end process parser_state_proc;

  input_packet_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      in_packet_r <= '0';
    elsif rising_edge(sys_clock_i) then
      if (sys_reset_ni and not fifo_full_s and avl_st_valid_i and
          (in_packet_r or avl_st_start_of_packet_i)) = '1' then
        in_packet_r <= not avl_st_end_of_packet_i;
      end if;
    end if;
  end process input_packet_proc;

  fifo_read_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      read_pending_r <= false;
    elsif rising_edge(sys_clock_i) then
      -- Keep the FIFO output pending while the downstream data FIFO is full.
      read_pending_r <= (
        sys_reset_ni = '1' and fifo_empty_s = '0' and
        ((parser_state_r = read_headers and (not read_pending_r or not second_word_r)) or
         (parser_state_r = forward_data and remaining_words_r > 0 and
          (not read_pending_r or (data_fifo_full_i = '0' and remaining_words_r > 1))) or
         (parser_state_r = skip_data and remaining_words_r > 0 and
          (not read_pending_r or remaining_words_r > 1)))
      ) or (read_pending_r and parser_state_r = forward_data and data_fifo_full_i = '1');
    end if;
  end process fifo_read_proc;

  header_capture_proc : process (sys_clock_i) is
  begin
    if rising_edge(sys_clock_i) then
      if sys_reset_ni = '1' and parser_state_r = read_headers and read_pending_r then
        if not second_word_r then
          word0_r <= data_fifo_write_data_o;
        else
          word1_r <= data_fifo_write_data_o;
        end if;
      end if;
    end if;
  end process header_capture_proc;

  header_phase_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      second_word_r <= false;
    elsif rising_edge(sys_clock_i) then
      if (parser_state_r = read_headers and read_pending_r) or parser_state_r = check_header then
        second_word_r <= not second_word_r;
      end if;
    end if;
  end process header_phase_proc;

  header_check_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      remaining_words_r <= 0;
      error_code_r <= NO_ERROR_C;
    elsif rising_edge(sys_clock_i) then
      if parser_state_r = check_header and not second_word_r then
        if word0_r(7 downto 0) = PAGE_PROGRAM_OPCODE_C or
           word0_r(7 downto 0) = CHANGE_WRITE_COLUMN_OPCODE_C or
           word0_r(7 downto 0) = SET_FEATURES_OPCODE_C then
          remaining_words_r <= (to_integer(unsigned(word0_r(33 downto 24))) + 7) / 8;
        else
          remaining_words_r <= 0;
        end if;

        if word0_r(7 downto 0) /= READ_OPCODE_C and
           word0_r(7 downto 0) /= CHANGE_READ_COLUMN_OPCODE_C and
           word0_r(7 downto 0) /= ERASE_BLOCK_OPCODE_C and
           word0_r(7 downto 0) /= READ_STATUS_OPCODE_C and
           word0_r(7 downto 0) /= PAGE_PROGRAM_OPCODE_C and
           word0_r(7 downto 0) /= CHANGE_WRITE_COLUMN_OPCODE_C and
           word0_r(7 downto 0) /= READ_ID_OPCODE_C and
           word0_r(7 downto 0) /= READ_PARAMETER_OPCODE_C and
           word0_r(7 downto 0) /= GET_FEATURES_OPCODE_C and
           word0_r(7 downto 0) /= SET_FEATURES_OPCODE_C and
           word0_r(7 downto 0) /= RESET_OPCODE_C then
          error_code_r <= UNKNOWN_OPCODE_C;
        elsif word0_r(7 downto 0) /= ERASE_BLOCK_OPCODE_C and
              word0_r(7 downto 0) /= READ_STATUS_OPCODE_C and
              word0_r(7 downto 0) /= RESET_OPCODE_C and
              to_integer(unsigned(word0_r(33 downto 24))) = 0 then
          error_code_r <= INVALID_LENGTH_C;
        else
          error_code_r <= NO_ERROR_C;
        end if;
      elsif parser_state_r = check_header and remaining_words_r > 0 and
            not ((word1_r(55 downto 48) = x"01" or word1_r(55 downto 48) = x"03" or
                  word1_r(55 downto 48) = x"07" or word1_r(55 downto 48) = x"0F" or
                  word1_r(55 downto 48) = x"1F" or word1_r(55 downto 48) = x"3F" or
                  word1_r(55 downto 48) = x"7F" or word1_r(55 downto 48) = x"FF") and
                 (word1_r(63 downto 56) = x"80" or word1_r(63 downto 56) = x"C0" or
                  word1_r(63 downto 56) = x"E0" or word1_r(63 downto 56) = x"F0" or
                  word1_r(63 downto 56) = x"F8" or word1_r(63 downto 56) = x"FC" or
                  word1_r(63 downto 56) = x"FE" or word1_r(63 downto 56) = x"FF")) then
        error_code_r <= INVALID_MASK_C;
      elsif data_fifo_write_en_o = '1' or (parser_state_r = skip_data and read_pending_r) then
        remaining_words_r <= remaining_words_r - 1;
      end if;
    end if;
  end process header_check_proc;

  pair_write_proc : process (sys_clock_i, sys_reset_ni) is
  begin
    if sys_reset_ni = '0' then
      pair_write_r <= false;
    elsif rising_edge(sys_clock_i) then
      -- Acceptance of Word0 reserves the following edge for Word1.
      pair_write_r <= not pair_write_r and (hdr_fifo_write_en_o = '1' or err_fifo_write_en_o = '1');
    end if;
  end process pair_write_proc;

end architecture rtl;
