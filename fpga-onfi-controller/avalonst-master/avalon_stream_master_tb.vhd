library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity avalon_stream_master_tb is
end entity avalon_stream_master_tb;

architecture behavior of avalon_stream_master_tb is
    signal clk   : std_logic;
    signal rst_n : std_logic;

    signal hdr_fifo_data   : std_logic_vector(63 downto 0);
    signal hdr_fifo_empty  : std_logic;
    signal hdr_fifo_full   : std_logic;
    signal hdr_fifo_count  : unsigned(10 downto 0);
    signal hdr_fifo_rd_en  : std_logic;

    signal err_fifo_data   : std_logic_vector(63 downto 0);
    signal err_fifo_empty  : std_logic;
    signal err_fifo_full   : std_logic;
    signal err_fifo_count  : unsigned(10 downto 0);
    signal err_fifo_rd_en  : std_logic;

    signal fsm_err_fifo_data   : std_logic_vector(63 downto 0);
    signal fsm_err_fifo_empty  : std_logic;
    signal fsm_err_fifo_full   : std_logic;
    signal fsm_err_fifo_count  : unsigned(10 downto 0);
    signal fsm_err_fifo_rd_en  : std_logic;

    signal data_fifo_data  : std_logic_vector(63 downto 0);
    signal data_fifo_empty : std_logic;
    signal data_fifo_full  : std_logic;
    signal data_fifo_count : unsigned(10 downto 0);
    signal data_fifo_rd_en : std_logic;

    signal st_data   : std_logic_vector(63 downto 0);
    signal st_valid  : std_logic;
    signal st_ready  : std_logic;
    signal st_sop    : std_logic;
    signal st_eop    : std_logic;
    signal st_empty  : std_logic_vector(2 downto 0);
begin
    tester_inst : entity work.avalon_stream_master_tester
        port map (
            clk_o             => clk,
            rst_no           => rst_n,
            hdr_fifo_data_o   => hdr_fifo_data,
            hdr_fifo_empty_o  => hdr_fifo_empty,
            hdr_fifo_full_o   => hdr_fifo_full,
            hdr_fifo_count_o  => hdr_fifo_count,
            hdr_fifo_rd_en_i  => hdr_fifo_rd_en,
            err_fifo_data_o   => err_fifo_data,
            err_fifo_empty_o  => err_fifo_empty,
            err_fifo_full_o   => err_fifo_full,
            err_fifo_count_o  => err_fifo_count,
            err_fifo_rd_en_i  => err_fifo_rd_en,
            fsm_err_fifo_data_o  => fsm_err_fifo_data,
            fsm_err_fifo_empty_o => fsm_err_fifo_empty,
            fsm_err_fifo_full_o  => fsm_err_fifo_full,
            fsm_err_fifo_count_o => fsm_err_fifo_count,
            fsm_err_fifo_rd_en_i => fsm_err_fifo_rd_en,
            data_fifo_data_o  => data_fifo_data,
            data_fifo_empty_o => data_fifo_empty,
            data_fifo_full_o  => data_fifo_full,
            data_fifo_count_o => data_fifo_count,
            data_fifo_rd_en_i => data_fifo_rd_en,
            st_data_i         => st_data,
            st_valid_i        => st_valid,
            st_ready_o        => st_ready,
            st_sop_i          => st_sop,
            st_eop_i          => st_eop,
            st_empty_i        => st_empty
        );

    dut_inst : entity work.avalon_stream_master
        port map (
            clk_i             => clk,
            rst_ni           => rst_n,
            hdr_fifo_data_i   => hdr_fifo_data,
            hdr_fifo_empty_i  => hdr_fifo_empty,
            hdr_fifo_full_i   => hdr_fifo_full,
            hdr_fifo_count_i  => std_logic_vector(hdr_fifo_count),
            hdr_fifo_rd_en_o  => hdr_fifo_rd_en,
            err_fifo_data_i   => err_fifo_data,
            err_fifo_empty_i  => err_fifo_empty,
            err_fifo_full_i   => err_fifo_full,
            err_fifo_count_i  => std_logic_vector(err_fifo_count),
            err_fifo_rd_en_o  => err_fifo_rd_en,
            fsm_err_fifo_data_i   => fsm_err_fifo_data,
            fsm_err_fifo_empty_i  => fsm_err_fifo_empty,
            fsm_err_fifo_full_i   => fsm_err_fifo_full,
            fsm_err_fifo_count_i  => std_logic_vector(fsm_err_fifo_count),
            fsm_err_fifo_rd_en_o  => fsm_err_fifo_rd_en,
            data_fifo_data_i  => data_fifo_data,
            data_fifo_empty_i => data_fifo_empty,
            data_fifo_full_i  => data_fifo_full,
            data_fifo_count_i => std_logic_vector(data_fifo_count),
            data_fifo_rd_en_o => data_fifo_rd_en,
            AvlSTM_Dout_o       => st_data,
            AvlSTM_Valid_o      => st_valid,
            AvlSTM_Ready_i      => st_ready,
            AvlSTM_SOP_o        => st_sop,
            AvlSTM_EOP_o        => st_eop,
            AvlSTM_Empty_o      => st_empty
        );
end architecture behavior;
