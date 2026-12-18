library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;
use work.Onfi_Pkg.all;
use work.onfi_fsm_pkg.all;

-- Верхний уровень задаёт интерфейс и соединяет приём, обмен и публикацию.
-- _i и _o обозначают вход и выход, _ni — вход сброса с активным нулём.
entity onfi_fsm_control is
  generic (
    -- Размеры NAND и пределы ожидания задаются при подключении модуля.
    PAGE_DATA_BYTES_G    : positive := 2048;
    PAGES_PER_BLOCK_G    : positive := 64;
    BLOCKS_PER_LUN_G     : positive := 1024;
    COL_CYCLES_G         : positive range 1 to 2 := 2;
    ROW_CYCLES_G         : positive range 1 to 4 := 3;
    MAX_DATA_BYTES_G     : positive range 768 to 1023 := 1023;
    HDR_OUT_WAIT_CYCLES_G : positive;
    RDATA_WAIT_CYCLES_G  : positive
  );
  port (
    clk_i               : in  std_logic;
    rst_ni              : in  std_logic;

    -- Очереди запросов от Slave.
    req_hdr_data_i      : in  std_logic_vector(63 downto 0);
    req_hdr_empty_i     : in  std_logic;
    req_hdr_rd_en_o     : out std_logic;
    req_wdata_data_i    : in  std_logic_vector(63 downto 0);
    req_wdata_empty_i   : in  std_logic;
    req_wdata_rd_en_o   : out std_logic;

    -- Исходящие команды и входящие результаты PHY.
    hdr_in_data_o       : out std_logic_vector(63 downto 0);
    hdr_in_full_i       : in  std_logic;
    hdr_in_wr_en_o      : out std_logic;
    payload_in_data_o   : out std_logic_vector(63 downto 0);
    payload_in_full_i   : in  std_logic;
    payload_in_wr_en_o  : out std_logic;
    hdr_out_data_i      : in  std_logic_vector(63 downto 0);
    hdr_out_empty_i     : in  std_logic;
    hdr_out_rd_en_o     : out std_logic;
    rdata_data_i        : in  std_logic_vector(63 downto 0);
    rdata_empty_i       : in  std_logic;
    rdata_rd_en_o       : out std_logic;

    -- Очереди ответов для Avalon-ST Master.
    resp_hdr_data_o     : out std_logic_vector(63 downto 0);
    resp_hdr_full_i     : in  std_logic;
    resp_hdr_wr_en_o    : out std_logic;
    resp_rdata_data_o   : out std_logic_vector(63 downto 0);
    resp_rdata_full_i   : in  std_logic;
    resp_rdata_wr_en_o  : out std_logic;
    resp_err_data_o     : out std_logic_vector(63 downto 0);
    resp_err_full_i     : in  std_logic;
    resp_err_wr_en_o    : out std_logic
  );
end entity onfi_fsm_control;

architecture rtl of onfi_fsm_control is
  -- Геометрия NAND и размеры буферов в 64-битных словах.
  constant PAGE_SHIFT_C     : natural := clog2(PAGE_DATA_BYTES_G);
  constant LUN_PAGES_C      : unsigned(63 downto 0) :=
    conv_unsigned(PAGES_PER_BLOCK_G, 32) * conv_unsigned(BLOCKS_PER_LUN_G, 32);
  constant DATA_WORDS_C     : positive := words(MAX_DATA_BYTES_G);
  -- array — массив слов: один буфер нагрузки и два банка результатов чтения.
  type write_buffer_t is array (0 to DATA_WORDS_C - 1) of word_t;
  type result_buffers_t is array (0 to 2 * DATA_WORDS_C - 1) of word_t;
  signal write_buffer_r : write_buffer_t;
  signal result_buffers_r : result_buffers_t;

  -- Сигналы передачи подготовленного запроса от intake к exchange.
  signal request_valid_s : std_logic;
  signal request_ready_s : std_logic;
  signal startup_done_s : std_logic;
  signal request_s : request_t;
  signal header_s : word_t;
  signal payload_words_s : std_logic_vector(counter_width(words(MAX_DATA_BYTES_G +
      COL_CYCLES_G + ROW_CYCLES_G)) - 1 downto 0);
  signal buffered_words_s : std_logic_vector(counter_width(words(MAX_DATA_BYTES_G)) - 1 downto 0);
  signal carry_s : word_t;
  signal payload_start_s : std_logic;
  signal payload_done_s : std_logic;
  -- Порты записи и чтения внутреннего буфера нагрузки для PHY.
  signal payload_wr_en_s : std_logic;
  signal payload_wr_addr_s : std_logic_vector(counter_width(words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
  signal payload_wr_data_s : word_t;
  signal payload_rd_addr_s : std_logic_vector(counter_width(words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
  signal payload_rd_data_s : word_t;
  -- Сигналы результата от exchange к publish и доступ к буферам результата.
  signal result_valid_s : std_logic;
  signal result_ready_s : std_logic;
  signal result_request_s : request_t;
  signal expected_bytes_s : std_logic_vector(counter_width(MAX_DATA_BYTES_G) - 1 downto 0);
  signal error_code_s : byte_t;
  signal nand_status_s : byte_t;
  signal status_phase_s : std_logic;
  signal result_bank_s : std_logic;
  signal result_wr_en_s : std_logic;
  signal result_wr_addr_s : std_logic_vector(counter_width(2 * words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
  signal result_wr_data_s : word_t;
  signal result_rd_addr_s : std_logic_vector(counter_width(2 * words(MAX_DATA_BYTES_G) - 1) - 1 downto 0);
  signal result_rd_data_s : word_t;
begin
  -- assert останавливает симуляцию при недопустимой геометрии или ширине адреса.
  assert conv_unsigned(PAGE_DATA_BYTES_G, 64) = shl(conv_unsigned(1, 64), conv_unsigned(PAGE_SHIFT_C, 8)) and
         conv_unsigned(PAGES_PER_BLOCK_G, 64) = shl(conv_unsigned(1, 64), conv_unsigned(clog2(PAGES_PER_BLOCK_G), 8))
    report "Page size and pages per block must be powers of two" severity failure;
  assert PAGE_SHIFT_C <= 8 * COL_CYCLES_G
    report "Column does not fit the configured address cycles" severity failure;
  assert LUN_PAGES_C <= shl(conv_unsigned(1, 64), conv_unsigned(8 * ROW_CYCLES_G, 8)) and
         LUN_PAGES_C <= shl(conv_unsigned(1, 64), conv_unsigned(48 - PAGE_SHIFT_C, 8))
    report "LUN geometry exceeds the row or linear address range" severity failure;

  -- Этап передаёт работу на фронте, когда valid и ready одновременно равны единице.
  -- generic map передаёт параметры экземпляру, port map соединяет его порты.
  -- В записи «порт => сигнал» имя слева принадлежит подключаемому блоку.
  u_intake : entity work.onfi_intake
    generic map (
      PAGE_DATA_BYTES_G => PAGE_DATA_BYTES_G,
      PAGES_PER_BLOCK_G => PAGES_PER_BLOCK_G,
      BLOCKS_PER_LUN_G => BLOCKS_PER_LUN_G,
      COL_CYCLES_G => COL_CYCLES_G,
      ROW_CYCLES_G => ROW_CYCLES_G,
      MAX_DATA_BYTES_G => MAX_DATA_BYTES_G
    )
    port map (
      clk_i => clk_i,
      rst_ni => rst_ni,
      req_hdr_data_i => req_hdr_data_i,
      req_hdr_empty_i => req_hdr_empty_i,
      req_hdr_rd_en_o => req_hdr_rd_en_o,
      req_wdata_data_i => req_wdata_data_i,
      req_wdata_empty_i => req_wdata_empty_i,
      req_wdata_rd_en_o => req_wdata_rd_en_o,
      request_valid_o => request_valid_s,
      request_ready_i => request_ready_s,
      startup_done_i => startup_done_s,
      request_o => request_s,
      header_o => header_s,
      payload_words_o => payload_words_s,
      buffered_words_o => buffered_words_s,
      carry_o => carry_s,
      payload_start_i => payload_start_s,
      payload_done_i => payload_done_s,
      payload_wr_en_o => payload_wr_en_s,
      payload_wr_addr_o => payload_wr_addr_s,
      payload_wr_data_o => payload_wr_data_s
    );

  -- Exchange использует те же внутренние сигналы для связи с intake и publish.
  u_exchange : entity work.onfi_exchange
    generic map (
      COL_CYCLES_G => COL_CYCLES_G,
      ROW_CYCLES_G => ROW_CYCLES_G,
      MAX_DATA_BYTES_G => MAX_DATA_BYTES_G,
      HDR_OUT_WAIT_CYCLES_G => HDR_OUT_WAIT_CYCLES_G,
      RDATA_WAIT_CYCLES_G => RDATA_WAIT_CYCLES_G
    )
    port map (
      clk_i => clk_i,
      rst_ni => rst_ni,
      hdr_in_data_o => hdr_in_data_o,
      hdr_in_full_i => hdr_in_full_i,
      hdr_in_wr_en_o => hdr_in_wr_en_o,
      payload_in_data_o => payload_in_data_o,
      payload_in_full_i => payload_in_full_i,
      payload_in_wr_en_o => payload_in_wr_en_o,
      hdr_out_data_i => hdr_out_data_i,
      hdr_out_empty_i => hdr_out_empty_i,
      hdr_out_rd_en_o => hdr_out_rd_en_o,
      rdata_data_i => rdata_data_i,
      rdata_empty_i => rdata_empty_i,
      rdata_rd_en_o => rdata_rd_en_o,
      request_valid_i => request_valid_s,
      request_ready_o => request_ready_s,
      startup_done_o => startup_done_s,
      request_i => request_s,
      header_i => header_s,
      payload_words_i => payload_words_s,
      buffered_words_i => buffered_words_s,
      carry_i => carry_s,
      payload_start_o => payload_start_s,
      payload_done_o => payload_done_s,
      payload_rd_addr_o => payload_rd_addr_s,
      payload_rd_data_i => payload_rd_data_s,
      result_valid_o => result_valid_s,
      result_ready_i => result_ready_s,
      result_request_o => result_request_s,
      expected_bytes_o => expected_bytes_s,
      error_code_o => error_code_s,
      nand_status_o => nand_status_s,
      status_phase_o => status_phase_s,
      result_bank_o => result_bank_s,
      result_wr_en_o => result_wr_en_s,
      result_wr_addr_o => result_wr_addr_s,
      result_wr_data_o => result_wr_data_s
    );

  -- Publish принимает результат обмена и выдаёт его в FIFO для Master.
  u_publish : entity work.onfi_publish
    generic map (
      MAX_DATA_BYTES_G => MAX_DATA_BYTES_G
    )
    port map (
      clk_i => clk_i,
      rst_ni => rst_ni,
      resp_hdr_data_o => resp_hdr_data_o,
      resp_hdr_full_i => resp_hdr_full_i,
      resp_hdr_wr_en_o => resp_hdr_wr_en_o,
      resp_rdata_data_o => resp_rdata_data_o,
      resp_rdata_full_i => resp_rdata_full_i,
      resp_rdata_wr_en_o => resp_rdata_wr_en_o,
      resp_err_data_o => resp_err_data_o,
      resp_err_full_i => resp_err_full_i,
      resp_err_wr_en_o => resp_err_wr_en_o,
      result_valid_i => result_valid_s,
      result_ready_o => result_ready_s,
      result_request_i => result_request_s,
      expected_bytes_i => expected_bytes_s,
      error_code_i => error_code_s,
      nand_status_i => nand_status_s,
      status_phase_i => status_phase_s,
      result_bank_i => result_bank_s,
      result_rd_addr_o => result_rd_addr_s,
      result_rd_data_i => result_rd_data_s
    );

  -- В RAM не нужен сброс: доступ разрешается только для подготовленных слов.
  -- Банк предыдущего результата читается параллельно с записью следующего.
  -- Чтение и разрешённая запись выполняются на нарастающем фронте clk_i.
  buffers : process (clk_i) is
  begin
    if rising_edge(clk_i) then
      if payload_wr_en_s = '1' then
        write_buffer_r(conv_integer(payload_wr_addr_s)) <= payload_wr_data_s;
      end if;
      payload_rd_data_s <= write_buffer_r(conv_integer(payload_rd_addr_s));

      if result_wr_en_s = '1' then
        result_buffers_r(conv_integer(result_wr_addr_s)) <= result_wr_data_s;
      end if;
      result_rd_data_s <= result_buffers_r(conv_integer(result_rd_addr_s));
    end if;
  end process buffers;
end architecture rtl;
