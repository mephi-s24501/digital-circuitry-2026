library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity avalon_stream_master_tb is
end entity avalon_stream_master_tb;

architecture behavior of avalon_stream_master_tb is
    signal clk_s   : std_logic;
    signal rst_n_s : std_logic;

    signal hdr_fifo_data_s   : std_logic_vector(63 downto 0);
    signal hdr_fifo_empty_s  : std_logic;
    signal hdr_fifo_full_s   : std_logic;
    signal hdr_fifo_count_s  : unsigned(10 downto 0);
    signal hdr_fifo_rd_en_s  : std_logic;

    signal err_fifo_data_s   : std_logic_vector(63 downto 0);
    signal err_fifo_empty_s  : std_logic;
    signal err_fifo_full_s   : std_logic;
    signal err_fifo_count_s  : unsigned(10 downto 0);
    signal err_fifo_rd_en_s  : std_logic;

    signal fsm_err_fifo_data_s   : std_logic_vector(63 downto 0);
    signal fsm_err_fifo_empty_s  : std_logic;
    signal fsm_err_fifo_full_s   : std_logic;
    signal fsm_err_fifo_count_s  : unsigned(10 downto 0);
    signal fsm_err_fifo_rd_en_s  : std_logic;

    signal data_fifo_data_s  : std_logic_vector(63 downto 0);
    signal data_fifo_empty_s : std_logic;
    signal data_fifo_full_s  : std_logic;
    signal data_fifo_count_s : unsigned(10 downto 0);
    signal data_fifo_rd_en_s : std_logic;

    signal st_data_s   : std_logic_vector(63 downto 0);
    signal st_valid_s  : std_logic;
    signal st_ready_s  : std_logic;
    signal st_sop_s    : std_logic;
    signal st_eop_s    : std_logic;
    signal st_empty_s  : std_logic_vector(2 downto 0);
begin
    tester_inst : entity work.avalon_stream_master_tester
        port map (
            clk_o             => clk_s,
            rst_no           => rst_n_s,
            hdr_fifo_data_o   => hdr_fifo_data_s,
            hdr_fifo_empty_o  => hdr_fifo_empty_s,
            hdr_fifo_full_o   => hdr_fifo_full_s,
            hdr_fifo_count_o  => hdr_fifo_count_s,
            hdr_fifo_rd_en_i  => hdr_fifo_rd_en_s,
            err_fifo_data_o   => err_fifo_data_s,
            err_fifo_empty_o  => err_fifo_empty_s,
            err_fifo_full_o   => err_fifo_full_s,
            err_fifo_count_o  => err_fifo_count_s,
            err_fifo_rd_en_i  => err_fifo_rd_en_s,
            fsm_err_fifo_data_o  => fsm_err_fifo_data_s,
            fsm_err_fifo_empty_o => fsm_err_fifo_empty_s,
            fsm_err_fifo_full_o  => fsm_err_fifo_full_s,
            fsm_err_fifo_count_o => fsm_err_fifo_count_s,
            fsm_err_fifo_rd_en_i => fsm_err_fifo_rd_en_s,
            data_fifo_data_o  => data_fifo_data_s,
            data_fifo_empty_o => data_fifo_empty_s,
            data_fifo_full_o  => data_fifo_full_s,
            data_fifo_count_o => data_fifo_count_s,
            data_fifo_rd_en_i => data_fifo_rd_en_s,
            st_data_i         => st_data_s,
            st_valid_i        => st_valid_s,
            st_ready_o        => st_ready_s,
            st_sop_i          => st_sop_s,
            st_eop_i          => st_eop_s,
            st_empty_i        => st_empty_s
        );

    dut_inst : entity work.avalon_stream_master
        port map (
            clk_i             => clk_s,
            rst_ni           => rst_n_s,
            hdr_fifo_data_i   => hdr_fifo_data_s,
            hdr_fifo_empty_i  => hdr_fifo_empty_s,
            hdr_fifo_full_i   => hdr_fifo_full_s,
            hdr_fifo_count_i  => std_logic_vector(hdr_fifo_count_s),
            hdr_fifo_rd_en_o  => hdr_fifo_rd_en_s,
            err_fifo_data_i   => err_fifo_data_s,
            err_fifo_empty_i  => err_fifo_empty_s,
            err_fifo_full_i   => err_fifo_full_s,
            err_fifo_count_i  => std_logic_vector(err_fifo_count_s),
            err_fifo_rd_en_o  => err_fifo_rd_en_s,
            fsm_err_fifo_data_i   => fsm_err_fifo_data_s,
            fsm_err_fifo_empty_i  => fsm_err_fifo_empty_s,
            fsm_err_fifo_full_i   => fsm_err_fifo_full_s,
            fsm_err_fifo_count_i  => std_logic_vector(fsm_err_fifo_count_s),
            fsm_err_fifo_rd_en_o  => fsm_err_fifo_rd_en_s,
            data_fifo_data_i  => data_fifo_data_s,
            data_fifo_empty_i => data_fifo_empty_s,
            data_fifo_full_i  => data_fifo_full_s,
            data_fifo_count_i => std_logic_vector(data_fifo_count_s),
            data_fifo_rd_en_o => data_fifo_rd_en_s,
            AvlSTM_Dout_o       => st_data_s,
            AvlSTM_Valid_o      => st_valid_s,
            AvlSTM_Ready_i      => st_ready_s,
            AvlSTM_SOP_o        => st_sop_s,
            AvlSTM_EOP_o        => st_eop_s,
            AvlSTM_Empty_o      => st_empty_s
        );
end architecture behavior;
