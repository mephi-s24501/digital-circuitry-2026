library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

entity onfi_publish is
  generic (
    MAX_DATA_BYTES_G     : positive range 768 to 1023 := 1023
  );
  port (
    clk_i               : in  std_logic;
    rst_ni              : in  std_logic;
    -- Очереди ответов для Avalon-ST Master.
    resp_hdr_data_o     : out std_logic_vector(63 downto 0);
    resp_hdr_full_i     : in  std_logic;
    resp_hdr_wr_en_o    : out std_logic;
    resp_rdata_data_o   : out std_logic_vector(63 downto 0);
    resp_rdata_full_i   : in  std_logic;
    resp_rdata_wr_en_o  : out std_logic;
    resp_err_data_o     : out std_logic_vector(63 downto 0);
    resp_err_full_i     : in  std_logic;
    resp_err_wr_en_o    : out std_logic;
    result_valid_i      : in  std_logic;
    result_ready_o      : out std_logic;
    result_request_i    : in  request_t;
    expected_bytes_i    : in  std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
    error_code_i        : in  byte_t;
    nand_status_i       : in  byte_t;
    status_phase_i      : in  std_logic;
    result_bank_i       : in  std_logic_vector(counter_width(1) - 1 downto 0);
    result_rd_addr_o    : out  std_logic_vector(counter_width(2 * words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
    result_rd_data_i    : in  word_t
  );
end entity onfi_publish;

architecture rtl of onfi_publish is
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  type publish_state_t is (wait_result, write_data, write_word_0, write_word_1);
  signal response_header_s : word_t;
  signal write_header_s : std_logic;
  signal response_length_s : std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
  signal publish_state_r : publish_state_t;
  signal publish_state_nr : publish_state_t;
  signal publish_bank_r : std_logic_vector(counter_width(1) - 1 downto 0);
  signal publish_bank_nr : std_logic_vector(counter_width(1) - 1 downto 0);
  signal publish_words_r : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal publish_words_nr : std_logic_vector(counter_width(DATA_WORDS_C) - 1 downto 0);
  signal publish_index_r : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal publish_index_nr : std_logic_vector(counter_width(DATA_WORDS_C - 1) - 1 downto 0);
  signal publish_error_r : std_logic;
  signal publish_error_nr : std_logic;
  signal response_word_0_r : word_t;
  signal response_word_0_nr : word_t;
  signal response_word_1_r : word_t;
  signal response_word_1_nr : word_t;
begin
  result_ready_o <= '1' when publish_state_r = wait_result else '0';
  write_header_s <= '1' when rst_ni = '1' and (publish_state_r = write_word_0 or
                                             publish_state_r = write_word_1) else '0';
  response_header_s <= response_word_1_r when publish_state_r = write_word_1 else response_word_0_r;
  resp_hdr_data_o <= response_header_s;
  resp_err_data_o <= response_header_s;
  resp_hdr_wr_en_o <= write_header_s and not publish_error_r and not resp_hdr_full_i;
  resp_err_wr_en_o <= write_header_s and publish_error_r and not resp_err_full_i;
  resp_rdata_wr_en_o <= '1' when rst_ni = '1' and publish_state_r = write_data and
                                 resp_rdata_full_i = '0' else '0';
  resp_rdata_data_o <= result_rd_data_i;

  response_length_s <= expected_bytes_i when error_code_i = SUCCESS_C and status_phase_i = '0'
    else (others => '0');

  registers : process (clk_i, rst_ni) is
  begin
    if rst_ni = '0' then
      publish_state_r <= wait_result;
      publish_bank_r <= conv_std_logic_vector(0, publish_bank_r'length);
      publish_words_r <= conv_std_logic_vector(0, publish_words_r'length);
      publish_index_r <= conv_std_logic_vector(0, publish_index_r'length);
      publish_error_r <= '0';
      response_word_0_r <= (others => '0');
      response_word_1_r <= (others => '0');
    elsif rising_edge(clk_i) then
      publish_state_r <= publish_state_nr;
      publish_bank_r <= publish_bank_nr;
      publish_words_r <= publish_words_nr;
      publish_index_r <= publish_index_nr;
      publish_error_r <= publish_error_nr;
      response_word_0_r <= response_word_0_nr;
      response_word_1_r <= response_word_1_nr;
    end if;
  end process registers;

  actions : process (all) is
  begin
    publish_state_nr <= publish_state_r;
    publish_bank_nr <= publish_bank_r;
    publish_words_nr <= publish_words_r;
    publish_index_nr <= publish_index_r;
    publish_error_nr <= publish_error_r;
    response_word_0_nr <= response_word_0_r;
    response_word_1_nr <= response_word_1_r;

    -- Предвыборка первого слова из банка, который передаёт автомат обмена.
    result_rd_addr_o <= conv_std_logic_vector(iv(publish_bank_r) * DATA_WORDS_C, result_rd_addr_o'length);
    if publish_state_r = wait_result then
      result_rd_addr_o <= conv_std_logic_vector(iv(result_bank_i) * DATA_WORDS_C, result_rd_addr_o'length);
    elsif publish_state_r = write_data then
      result_rd_addr_o <= conv_std_logic_vector(iv(publish_bank_r) * DATA_WORDS_C + iv(publish_index_r),
        result_rd_addr_o'length);
      if resp_rdata_wr_en_o = '1' and iv(publish_index_r) + 1 < iv(publish_words_r) then
        result_rd_addr_o <= conv_std_logic_vector(iv(publish_bank_r) * DATA_WORDS_C + iv(publish_index_r) + 1,
          result_rd_addr_o'length);
      end if;
    end if;

    case publish_state_r is
      when wait_result =>
        if result_valid_i = '1' then
          response_word_0_nr <= (63 downto 42 => '0') & error_code_i &
                               std_logic_vector(conv_unsigned(iv(response_length_s), 10)) &
                               result_request_i.id & result_request_i.opcode;
          publish_error_nr <= '0';
          if error_code_i /= SUCCESS_C then
            publish_error_nr <= '1';
            response_word_1_nr <= x"00000000FFFF" & nand_status_i & x"03";
          else
            response_word_1_nr <= x"00000000FFFF" & nand_status_i & x"00";
          end if;
          publish_bank_nr <= result_bank_i;
          publish_words_nr <= conv_std_logic_vector(words(iv(response_length_s)), publish_words_nr'length);
          publish_index_nr <= conv_std_logic_vector(0, publish_index_nr'length);
          if iv(response_length_s) = 0 then
            publish_state_nr <= write_word_0;
          else
            publish_state_nr <= write_data;
          end if;
        end if;

      -- Сначала весь RESP_RDATA, затем оба слова RESP_HDR.
      when write_data =>
        if resp_rdata_wr_en_o = '1' then
          if iv(publish_index_r) + 1 = iv(publish_words_r) then
            publish_state_nr <= write_word_0;
          else
            publish_index_nr <= conv_std_logic_vector(iv(publish_index_r) + 1, publish_index_nr'length);
          end if;
        end if;

      when write_word_0 =>
        if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
          publish_state_nr <= write_word_1;
        end if;

      when write_word_1 =>
        if resp_hdr_wr_en_o = '1' or resp_err_wr_en_o = '1' then
          publish_state_nr <= wait_result;
        end if;
    end case;
  end process actions;
end architecture rtl;
