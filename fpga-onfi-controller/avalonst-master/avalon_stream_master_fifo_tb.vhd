library ieee;
use ieee.std_logic_1164.all;

-- Интеграционный стенд Avalon-ST Master с реальными асинхронными FIFO
-- из модуля buffering. Каждая очередь собрана на отдельном экземпляре
-- async_fifo; тестер пишет в FIFO по write-стороне, мастер читает их
-- по read-стороне и выдаёт пакеты в Avalon-ST.
entity avalon_stream_master_fifo_tb is
end entity avalon_stream_master_fifo_tb;

architecture behavior of avalon_stream_master_fifo_tb is
    constant FIFO_ADDRESS_WIDTH_C : positive := 4;

    signal clk_s   : std_logic;
    signal rst_n_s : std_logic;

    -- FIFO корректных заголовков.
    signal hdr_fifo_wr_req_s    : std_logic;
    signal hdr_fifo_wr_data_s   : std_logic_vector(63 downto 0);
    signal hdr_fifo_wr_full_s   : std_logic;
    signal hdr_fifo_data_s      : std_logic_vector(63 downto 0);
    signal hdr_fifo_empty_s     : std_logic;
    signal hdr_fifo_count_s     : std_logic_vector(10 downto 0);
    signal hdr_fifo_rd_en_s     : std_logic;
    signal hdr_fifo_rd_usedw_s  : std_logic_vector(FIFO_ADDRESS_WIDTH_C downto 0);

    -- FIFO заголовков ошибок от slave.
    signal err_fifo_wr_req_s    : std_logic;
    signal err_fifo_wr_data_s   : std_logic_vector(63 downto 0);
    signal err_fifo_wr_full_s   : std_logic;
    signal err_fifo_data_s      : std_logic_vector(63 downto 0);
    signal err_fifo_empty_s     : std_logic;
    signal err_fifo_count_s     : std_logic_vector(10 downto 0);
    signal err_fifo_rd_en_s     : std_logic;
    signal err_fifo_rd_usedw_s  : std_logic_vector(FIFO_ADDRESS_WIDTH_C downto 0);

    -- FIFO заголовков ошибок от FSM.
    signal fsm_err_fifo_wr_req_s   : std_logic;
    signal fsm_err_fifo_wr_data_s  : std_logic_vector(63 downto 0);
    signal fsm_err_fifo_wr_full_s  : std_logic;
    signal fsm_err_fifo_data_s     : std_logic_vector(63 downto 0);
    signal fsm_err_fifo_empty_s    : std_logic;
    signal fsm_err_fifo_count_s    : std_logic_vector(10 downto 0);
    signal fsm_err_fifo_rd_en_s    : std_logic;
    signal fsm_err_fifo_rd_usedw_s : std_logic_vector(FIFO_ADDRESS_WIDTH_C downto 0);

    -- FIFO полезных данных.
    signal data_fifo_wr_req_s   : std_logic;
    signal data_fifo_wr_data_s  : std_logic_vector(63 downto 0);
    signal data_fifo_wr_full_s  : std_logic;
    signal data_fifo_data_s     : std_logic_vector(63 downto 0);
    signal data_fifo_empty_s    : std_logic;
    signal data_fifo_count_s    : std_logic_vector(10 downto 0);
    signal data_fifo_rd_en_s    : std_logic;
    signal data_fifo_rd_usedw_s : std_logic_vector(FIFO_ADDRESS_WIDTH_C downto 0);

    -- Avalon-ST выход мастера.
    signal st_data_s  : std_logic_vector(63 downto 0);
    signal st_valid_s : std_logic;
    signal st_ready_s : std_logic;
    signal st_sop_s   : std_logic;
    signal st_eop_s   : std_logic;
begin

    -- Счётчики read-стороны FIFO имеют ширину ADDRESS_WIDTH_G + 1,
    -- а мастер ожидает 11-битное значение. Расширяем нулями старшие биты.
    hdr_fifo_count_s     <= "000000" & hdr_fifo_rd_usedw_s;
    err_fifo_count_s     <= "000000" & err_fifo_rd_usedw_s;
    fsm_err_fifo_count_s <= "000000" & fsm_err_fifo_rd_usedw_s;
    data_fifo_count_s    <= "000000" & data_fifo_rd_usedw_s;

    tester_inst : entity work.avalon_stream_master_fifo_tester
        port map (
            clk_o                     => clk_s,
            rst_no                    => rst_n_s,
            hdr_fifo_wr_req_o         => hdr_fifo_wr_req_s,
            hdr_fifo_wr_data_o        => hdr_fifo_wr_data_s,
            hdr_fifo_wr_full_i        => hdr_fifo_wr_full_s,
            hdr_fifo_rd_en_i          => hdr_fifo_rd_en_s,
            hdr_fifo_rd_empty_i       => hdr_fifo_empty_s,
            err_fifo_wr_req_o         => err_fifo_wr_req_s,
            err_fifo_wr_data_o        => err_fifo_wr_data_s,
            err_fifo_wr_full_i        => err_fifo_wr_full_s,
            err_fifo_rd_en_i          => err_fifo_rd_en_s,
            err_fifo_rd_empty_i       => err_fifo_empty_s,
            fsm_err_fifo_wr_req_o     => fsm_err_fifo_wr_req_s,
            fsm_err_fifo_wr_data_o    => fsm_err_fifo_wr_data_s,
            fsm_err_fifo_wr_full_i    => fsm_err_fifo_wr_full_s,
            fsm_err_fifo_rd_en_i      => fsm_err_fifo_rd_en_s,
            fsm_err_fifo_rd_empty_i   => fsm_err_fifo_empty_s,
            data_fifo_wr_req_o        => data_fifo_wr_req_s,
            data_fifo_wr_data_o       => data_fifo_wr_data_s,
            data_fifo_wr_full_i       => data_fifo_wr_full_s,
            data_fifo_rd_en_i         => data_fifo_rd_en_s,
            data_fifo_rd_empty_i      => data_fifo_empty_s,
            st_data_i                 => st_data_s,
            st_valid_i                => st_valid_s,
            st_ready_o                => st_ready_s,
            st_sop_i                  => st_sop_s,
            st_eop_i                  => st_eop_s
        );

    hdr_fifo_inst : entity work.async_fifo
        generic map (
            DATA_WIDTH_G    => 64,
            ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
        )
        port map (
            nrst_i       => rst_n_s,
            wr_clk_i     => clk_s,
            rd_clk_i     => clk_s,
            wr_req_i     => hdr_fifo_wr_req_s,
            rd_req_i     => hdr_fifo_rd_en_s,
            write_data_i => hdr_fifo_wr_data_s,
            read_data_o  => hdr_fifo_data_s,
            wr_full_o    => hdr_fifo_wr_full_s,
            rd_empty_o   => hdr_fifo_empty_s,
            wr_usedw_o   => open,
            rd_usedw_o   => hdr_fifo_rd_usedw_s
        );

    err_fifo_inst : entity work.async_fifo
        generic map (
            DATA_WIDTH_G    => 64,
            ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
        )
        port map (
            nrst_i       => rst_n_s,
            wr_clk_i     => clk_s,
            rd_clk_i     => clk_s,
            wr_req_i     => err_fifo_wr_req_s,
            rd_req_i     => err_fifo_rd_en_s,
            write_data_i => err_fifo_wr_data_s,
            read_data_o  => err_fifo_data_s,
            wr_full_o    => err_fifo_wr_full_s,
            rd_empty_o   => err_fifo_empty_s,
            wr_usedw_o   => open,
            rd_usedw_o   => err_fifo_rd_usedw_s
        );

    fsm_err_fifo_inst : entity work.async_fifo
        generic map (
            DATA_WIDTH_G    => 64,
            ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
        )
        port map (
            nrst_i       => rst_n_s,
            wr_clk_i     => clk_s,
            rd_clk_i     => clk_s,
            wr_req_i     => fsm_err_fifo_wr_req_s,
            rd_req_i     => fsm_err_fifo_rd_en_s,
            write_data_i => fsm_err_fifo_wr_data_s,
            read_data_o  => fsm_err_fifo_data_s,
            wr_full_o    => fsm_err_fifo_wr_full_s,
            rd_empty_o   => fsm_err_fifo_empty_s,
            wr_usedw_o   => open,
            rd_usedw_o   => fsm_err_fifo_rd_usedw_s
        );

    data_fifo_inst : entity work.async_fifo
        generic map (
            DATA_WIDTH_G    => 64,
            ADDRESS_WIDTH_G => FIFO_ADDRESS_WIDTH_C
        )
        port map (
            nrst_i       => rst_n_s,
            wr_clk_i     => clk_s,
            rd_clk_i     => clk_s,
            wr_req_i     => data_fifo_wr_req_s,
            rd_req_i     => data_fifo_rd_en_s,
            write_data_i => data_fifo_wr_data_s,
            read_data_o  => data_fifo_data_s,
            wr_full_o    => data_fifo_wr_full_s,
            rd_empty_o   => data_fifo_empty_s,
            wr_usedw_o   => open,
            rd_usedw_o   => data_fifo_rd_usedw_s
        );

    dut_inst : entity work.avalon_stream_master
        port map (
            clk_i                 => clk_s,
            rst_ni                => rst_n_s,
            hdr_fifo_data_i       => hdr_fifo_data_s,
            hdr_fifo_empty_i      => hdr_fifo_empty_s,
            hdr_fifo_full_i       => hdr_fifo_wr_full_s,
            hdr_fifo_count_i      => hdr_fifo_count_s,
            hdr_fifo_rd_en_o      => hdr_fifo_rd_en_s,
            err_fifo_data_i       => err_fifo_data_s,
            err_fifo_empty_i      => err_fifo_empty_s,
            err_fifo_full_i       => err_fifo_wr_full_s,
            err_fifo_count_i      => err_fifo_count_s,
            err_fifo_rd_en_o      => err_fifo_rd_en_s,
            fsm_err_fifo_data_i   => fsm_err_fifo_data_s,
            fsm_err_fifo_empty_i  => fsm_err_fifo_empty_s,
            fsm_err_fifo_full_i   => fsm_err_fifo_wr_full_s,
            fsm_err_fifo_count_i  => fsm_err_fifo_count_s,
            fsm_err_fifo_rd_en_o  => fsm_err_fifo_rd_en_s,
            data_fifo_data_i      => data_fifo_data_s,
            data_fifo_empty_i     => data_fifo_empty_s,
            data_fifo_full_i      => data_fifo_wr_full_s,
            data_fifo_count_i     => data_fifo_count_s,
            data_fifo_rd_en_o     => data_fifo_rd_en_s,
            avlstm_dout_o         => st_data_s,
            avlstm_valid_o        => st_valid_s,
            avlstm_ready_i        => st_ready_s,
            avlstm_sop_o          => st_sop_s,
            avlstm_eop_o          => st_eop_s
        );
end architecture behavior;
