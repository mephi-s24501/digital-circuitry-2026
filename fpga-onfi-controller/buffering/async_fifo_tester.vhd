library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity async_fifo_tester is
  generic (
    DATA_WIDTH_G    : positive := 16;
    ADDRESS_WIDTH_G : positive := 9;
    PROFILE_G       : natural range 0 to 8 := 0
  );
  port (
    wr_clk_o     : out std_logic := '0';
    rd_clk_o     : out std_logic := '0';
    nrst_no      : out std_logic;
    wr_req_o     : out std_logic;
    rd_req_o     : out std_logic;
    write_data_o : out std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    dout_i       : in  std_logic_vector(DATA_WIDTH_G - 1 downto 0);
    wr_full_i    : in  std_logic;
    rd_empty_i   : in  std_logic;
    wr_usedw_i   : in  std_logic_vector(ADDRESS_WIDTH_G downto 0);
    rd_usedw_i   : in  std_logic_vector(ADDRESS_WIDTH_G downto 0)
  );
end entity;

architecture test of async_fifo_tester is
  constant SETTLE_C : time := 100 ps;
  constant DEPTH_C : positive := 2 ** ADDRESS_WIDTH_G;
  constant STREAM_CYCLES_C : positive := 5;
  constant CYCLE_WORDS_C : positive := 2 * DEPTH_C;
  constant STREAM_WORDS_C : positive := STREAM_CYCLES_C * CYCLE_WORDS_C;

  type periods_t is array (0 to 2) of time;
  constant PERIODS_C : periods_t := (20 ns, 8 ns, 2500 ns);
  constant WR_PERIOD_C : time := PERIODS_C(PROFILE_G / 3);
  constant RD_PERIOD_C : time := PERIODS_C(PROFILE_G mod 3);
  subtype word_t is std_logic_vector(DATA_WIDTH_G - 1 downto 0);
  function word(value : natural) return word_t is
  begin
    return std_logic_vector(resize(to_unsigned(value, 31), DATA_WIDTH_G));
  end function;

  function flag(condition : boolean) return std_logic is
  begin
    if condition then
      return '1';
    end if;
    return '0';
  end function;

  function stream_word(index : natural) return word_t is
    variable result_v : word_t := word(index / 2);
  begin
    if index mod 2 = 1 then
      result_v := not result_v;
    end if;
    return result_v;
  end function;

  -- Сценарий передаёт по одной команде каждому драйверу через command/done.
  signal wr_command_s : std_logic := '0';
  signal wr_done_s : std_logic := '0';
  signal rd_command_s : std_logic := '0';
  signal rd_done_s : std_logic := '0';
  signal wr_value_s : word_t := (others => '0');
  signal wr_force_s : std_logic := '0';
  signal rd_force_s : std_logic := '0';
  signal wr_burst_count_s : positive := 1;
  signal rd_burst_count_s : positive := 1;

  signal stream_s : boolean := false;
  signal stream_start_s : natural := 0;
  signal written_s : natural := 0;
  signal read_s : natural := 0;
  signal write_resumes_s : natural := 0;
  signal read_resumes_s : natural := 0;
  signal overlap_s : boolean := false;
  signal overlap_writes_s : natural := 0;
  signal overlap_reads_s : natural := 0;
  signal overlap_active_s : natural := 0;
  signal overlap_interleaved_s : boolean := false;
  signal max_read_run_s : natural := 0;
  signal burst_write_test_s : boolean := false;
  signal burst_write_accepted_s : natural := 0;
  signal read_expected_s : word_t := (others => '0');
  signal read_valid_s : boolean := false;
begin

  wr_clk_o <= not wr_clk_o after WR_PERIOD_C / 2;
  rd_clk_o <= not rd_clk_o after RD_PERIOD_C / 2;

  monitor_write_timing : process(wr_req_o, write_data_o)
  begin
    if now > 0 ns and nrst_no = '1' then
      assert wr_clk_o = '1' and wr_clk_o'last_event = 0 ns
        report "Write outputs changed outside rising write edge" severity failure;
    end if;
  end process monitor_write_timing;
  monitor_read_timing : process(rd_req_o)
  begin
    if now > 0 ns and nrst_no = '1' then
      assert rd_clk_o = '1' and rd_clk_o'last_event = 0 ns
        report "Read request changed outside rising read edge" severity failure;
    end if;
  end process monitor_read_timing;


  -- Драйверы изменяют входы FIFO на нарастающих фронтах своих тактов.
  producer : process(wr_clk_o, nrst_no)
    variable remaining_v : natural := 0;
    variable stream_index_v : natural := 0;
  begin
    if nrst_no = '0' then
      wr_req_o <= '0';
      write_data_o <= (others => '0');
      wr_done_s <= '0';
      remaining_v := 0;
    elsif rising_edge(wr_clk_o) then
      if wr_req_o = '1' then
        if wr_full_i = '0' or wr_force_s = '1' then
          if remaining_v > 1 then
            remaining_v := remaining_v - 1;
            if stream_s then
              stream_index_v := stream_index_v + 1;
              write_data_o <= stream_word(stream_index_v);
            else
              write_data_o <= std_logic_vector(unsigned(write_data_o) + 1);
            end if;
          else
            remaining_v := 0;
            wr_req_o <= '0';
            wr_done_s <= wr_command_s;
          end if;
        end if;
      elsif wr_command_s /= wr_done_s then
        wr_req_o <= '1';
        if stream_s then
          stream_index_v := stream_start_s;
          write_data_o <= stream_word(stream_index_v);
        else
          write_data_o <= wr_value_s;
        end if;
        remaining_v := wr_burst_count_s;
      end if;
    end if;
  end process producer;
  consumer : process(rd_clk_o, nrst_no)
    variable remaining_v : natural := 0;
  begin
    if nrst_no = '0' then
      rd_req_o <= '0';
      rd_done_s <= '0';
      remaining_v := 0;
    elsif rising_edge(rd_clk_o) then
      if rd_req_o = '1' then
        if rd_empty_i = '0' or rd_force_s = '1' then
          if remaining_v > 1 then
            remaining_v := remaining_v - 1;
          else
            remaining_v := 0;
            rd_req_o <= '0';
            rd_done_s <= rd_command_s;
          end if;
        end if;
      elsif rd_command_s /= rd_done_s then
        rd_req_o <= '1';
        remaining_v := rd_burst_count_s;
      end if;
    end if;
  end process consumer;

  -- Одна эталонная очередь для обоих тактов. На совпавших фронтах сначала
  -- проверяем чтение старого слова, затем добавляем новое.
  scoreboard : process(wr_clk_o, rd_clk_o, nrst_no)
    type queue_t is array (0 to DEPTH_C - 1) of word_t;
    variable queue_v : queue_t;
    variable head_v : natural range 0 to DEPTH_C - 1 := 0;
    variable tail_v : natural range 0 to DEPTH_C - 1 := 0;
    variable count_v : natural range 0 to DEPTH_C := 0;
    variable ones_v : word_t := (others => '0');
    variable zeros_v : word_t := (others => '0');
  begin
    if nrst_no = '0' then
      head_v := 0;
      tail_v := 0;
      count_v := 0;
      written_s <= 0;
      read_s <= 0;
      ones_v := (others => '0');
      zeros_v := (others => '0');
      read_expected_s <= (others => '0');
      read_valid_s <= false;
    else
      if rising_edge(rd_clk_o) and rd_req_o = '1' and rd_empty_i = '0' then
        assert count_v > 0 report "Scoreboard: accepted read from empty queue" severity failure;
        read_expected_s <= queue_v(head_v);
        read_valid_s <= true;
        if overlap_s then
          assert queue_v(head_v) = word(overlap_reads_s + 1)
            report "Overlap read sequence mismatch" severity failure;
        end if;
        if stream_s then
          assert read_s < STREAM_WORDS_C and queue_v(head_v) = stream_word(read_s)
            report "Stream: dropped, duplicated or reordered word" severity failure;
          ones_v := ones_v or queue_v(head_v);
          zeros_v := zeros_v or not queue_v(head_v);
          if read_s + 1 = STREAM_WORDS_C then
            assert (ones_v and zeros_v) = word_t'(others => '1')
              report "Stream: not all data bits toggled" severity failure;
          end if;
        end if;
        read_s <= read_s + 1;
        head_v := (head_v + 1) mod DEPTH_C;
        count_v := count_v - 1;
      end if;
      if rising_edge(wr_clk_o) and wr_req_o = '1' and wr_full_i = '0' then
        assert count_v < DEPTH_C report "Scoreboard: accepted write to full queue" severity failure;
        if stream_s then
          assert written_s < STREAM_WORDS_C and write_data_o = stream_word(written_s)
            report "Stream: wrong write sequence" severity failure;
        end if;
        written_s <= written_s + 1;
        queue_v(tail_v) := write_data_o;
        tail_v := (tail_v + 1) mod DEPTH_C;
        count_v := count_v + 1;
      end if;
    end if;
  end process scoreboard;

  -- Проверяем после обновления регистра: значение остаётся валидным и при empty.
  -- До первого принятого чтения после сброса выход должен сохранять ноль.
  check_read_data : process
  begin
    wait until rising_edge(rd_clk_o);
    wait for SETTLE_C / 2;
    if nrst_no = '1' then
      if read_valid_s then
        assert dout_i = read_expected_s
          report "Scoreboard: registered read data mismatch or output did not hold" severity failure;
      else
        assert dout_i = word_t'(others => '0')
          report "Read output changed before first accepted read" severity failure;
      end if;
    end if;
  end process check_read_data;

  overlap_check : process(wr_clk_o, rd_clk_o, wr_req_o, rd_req_o)
    variable writes_v : natural := 0;
    variable reads_v : natural := 0;
    variable active_v : natural := 0;
    variable write_started_v : boolean := false;
    variable read_started_v : boolean := false;
  begin
    if overlap_s then
      if wr_req_o = '1' then
        write_started_v := true;
      end if;
      if rd_req_o = '1' and not read_started_v then
        assert write_started_v and wr_req_o = '1' and wr_req_o'last_event > 0 ns
          report "Overlap reader started before active write burst" severity failure;
        read_started_v := true;
      end if;
      if rising_edge(wr_clk_o) and write_started_v and writes_v < DEPTH_C then
        assert wr_req_o = '1' report "Overlap write burst interrupted" severity failure;
      end if;
      if rising_edge(rd_clk_o) and read_started_v and reads_v < DEPTH_C then
        assert rd_req_o = '1' report "Overlap read burst interrupted" severity failure;
      end if;
      if rising_edge(rd_clk_o) and rd_req_o = '1' and rd_empty_i = '0' then
        reads_v := reads_v + 1;
        assert reads_v <= DEPTH_C
          report "Overlap read sequence mismatch" severity failure;
        if reads_v = DEPTH_C then
          assert wr_req_o = '0' report "Overlap read finished before write burst" severity failure;
        end if;
        if wr_req_o = '1' then
          active_v := active_v + 1;
        end if;
      end if;
      if rising_edge(wr_clk_o) and wr_req_o = '1' and wr_full_i = '0' then
        writes_v := writes_v + 1;
        assert writes_v <= DEPTH_C and write_data_o = word(writes_v)
          report "Overlap write sequence mismatch" severity failure;
        if rd_req_o = '1' then
          active_v := active_v + 1;
        end if;
        if reads_v > 0 and reads_v < DEPTH_C then
          overlap_interleaved_s <= true;
        end if;
      end if;
      overlap_writes_s <= writes_v;
      overlap_reads_s <= reads_v;
      overlap_active_s <= active_v;
    end if;
  end process overlap_check;

  count_consecutive_reads : process(rd_clk_o, nrst_no)
    variable run_v : natural := 0;
  begin
    if nrst_no = '0' then
      run_v := 0;
      max_read_run_s <= 0;
    elsif rising_edge(rd_clk_o) then
      if rd_req_o = '1' and rd_empty_i = '0' then
        run_v := run_v + 1;
        if run_v > max_read_run_s then
          max_read_run_s <= run_v;
        end if;
      else
        run_v := 0;
      end if;
    end if;
  end process count_consecutive_reads;

  check_burst_write : process(wr_clk_o, nrst_no)
    variable accepted_v : natural := 0;
  begin
    if nrst_no = '0' then
      accepted_v := 0;
      burst_write_accepted_s <= 0;
    elsif rising_edge(wr_clk_o) and burst_write_test_s then
      if accepted_v > 0 and accepted_v < DEPTH_C then
        assert wr_req_o = '1' and wr_full_i = '0'
          report "Burst write interrupted before full" severity failure;
      end if;
      if wr_req_o = '1' and wr_full_i = '0' then
        accepted_v := accepted_v + 1;
        assert accepted_v <= DEPTH_C and write_data_o = word(accepted_v)
          report "Burst write sequence mismatch" severity failure;
        burst_write_accepted_s <= accepted_v;
      end if;
    end if;
  end process check_burst_write;


  check_writer : process(wr_clk_o, nrst_no)
    variable r1_v : natural := 0;
    variable r2_v : natural := 0;
    variable expected_v : natural := 0;
    variable ready_v : boolean := false;
    variable blocked_v : boolean := false;
    variable held_v : word_t;
  begin
    if nrst_no = '0' then
      r1_v := 0;
      r2_v := 0;
      expected_v := 0;
      ready_v := false;
      blocked_v := false;
      write_resumes_s <= 0;
    elsif rising_edge(wr_clk_o) then
      assert unsigned(wr_usedw_i) = expected_v and
             wr_full_i = flag(not ready_v or expected_v = DEPTH_C)
        report "Incorrect wr_usedw/full, expected count " & integer'image(expected_v) severity failure;
      if blocked_v then
        assert wr_req_o = '1' and write_data_o = held_v
          report "Stream: write request or data changed during stall" severity failure;
        if wr_full_i = '0' then
          write_resumes_s <= write_resumes_s + 1;
        end if;
      end if;
      blocked_v := stream_s and wr_req_o = '1' and wr_full_i = '1';
      held_v := write_data_o;
      ready_v := true;
      expected_v := written_s - r2_v;
      if wr_req_o = '1' and wr_full_i = '0' then
        expected_v := expected_v + 1;
      end if;
      r2_v := r1_v;
      r1_v := read_s;
    end if;
  end process check_writer;

  check_reader : process(rd_clk_o, nrst_no)
    variable w1_v : natural := 0;
    variable w2_v : natural := 0;
    variable expected_v : natural := 0;
    variable blocked_v : boolean := false;
  begin
    if nrst_no = '0' then
      w1_v := 0;
      w2_v := 0;
      expected_v := 0;
      blocked_v := false;
      read_resumes_s <= 0;
    elsif rising_edge(rd_clk_o) then
      assert unsigned(rd_usedw_i) = expected_v and
             rd_empty_i = flag(expected_v = 0)
        report "Incorrect rd_usedw/empty, expected count " & integer'image(expected_v) severity failure;
      if blocked_v then
        assert rd_req_o = '1' report "Stream: read request withdrawn during stall" severity failure;
        if rd_empty_i = '0' then
          read_resumes_s <= read_resumes_s + 1;
        end if;
      end if;
      blocked_v := stream_s and rd_req_o = '1' and rd_empty_i = '1';
      expected_v := w2_v - read_s;
      if rd_req_o = '1' and rd_empty_i = '0' then
        expected_v := expected_v - 1;
      end if;
      w2_v := w1_v;
      w1_v := written_s;
    end if;
  end process check_reader;


  stimulus : process
    -- Вспомогательные операции не изменяют входы FIFO напрямую: они передают
    -- команды драйверам записи и чтения и ожидают их подтверждения.
    procedure wait_wr_clk(periods : natural) is
    begin
      for i in 1 to periods loop
        wait until rising_edge(wr_clk_o);
      end loop;
    end procedure;
    procedure wait_rd_clk(periods : natural) is
    begin
      for i in 1 to periods loop
        wait until rising_edge(rd_clk_o);
      end loop;
    end procedure;
    procedure start_write(value : natural; forced : boolean := false; count : positive := 1) is
    begin
      wr_value_s <= word(value);
      stream_start_s <= value;
      wr_burst_count_s <= count;
      if forced then
        wr_force_s <= '1';
      else
        wr_force_s <= '0';
      end if;
      wr_command_s <= not wr_command_s;
    end procedure;
    procedure finish_write is
    begin
      -- Дождаться обновления сигнала команды в следующем delta-цикле.
      wait for 0 ns;
      if wr_done_s /= wr_command_s then
        wait until wr_done_s = wr_command_s;
      end if;
      wait for SETTLE_C;
    end procedure;
    procedure write_word(value : natural; forced : boolean := false) is
    begin
      start_write(value, forced);
      finish_write;
    end procedure;
    procedure start_read(forced : boolean := false; count : positive := 1) is
    begin
      if forced then
        rd_force_s <= '1';
      else
        rd_force_s <= '0';
      end if;
      rd_burst_count_s <= count;
      rd_command_s <= not rd_command_s;
    end procedure;
    procedure finish_read is
    begin
      wait for 0 ns;
      if rd_done_s /= rd_command_s then
        wait until rd_done_s = rd_command_s;
      end if;
      wait for SETTLE_C;
    end procedure;
    procedure read_word(expected : natural) is
    begin
      assert rd_empty_i = '0' report "Read requested before data available" severity failure;
      start_read;
      finish_read;
      assert dout_i = word(expected)
        report "Incorrect registered word, expected " & integer'image(expected) severity failure;
    end procedure;
    procedure reset_fifo is
    begin
      nrst_no <= '0';
      wr_command_s <= '0';
      rd_command_s <= '0';
      wait for SETTLE_C;
      assert wr_full_i = '1' and rd_empty_i = '1' and
             unsigned(wr_usedw_i) = 0 and unsigned(rd_usedw_i) = 0 and dout_i = word(0)
        report "Reset failed to clear the FIFO interface" severity failure;
      nrst_no <= '1';
      wait_wr_clk(1);
      wait for SETTLE_C;
      assert wr_full_i = '0' and unsigned(wr_usedw_i) = 0
        report "Writer did not become ready after reset" severity failure;
    end procedure;


    procedure test_single_word is
    begin
      reset_fifo;

      write_word(1);
      for i in 1 to 2 loop
        wait_rd_clk(1);
        wait for SETTLE_C;
        assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
          report "Word visible before both synchronizer stages" severity failure;
      end loop;
      wait_rd_clk(1);
      wait for SETTLE_C;
      assert rd_empty_i = '0' and unsigned(rd_usedw_i) = 1 and dout_i = word(0)
        report "First word availability or idle output incorrect" severity failure;
      wait_rd_clk(1);
      wait for SETTLE_C;
      assert dout_i = word(0) and unsigned(rd_usedw_i) = 1
        report "Output changed while reader was idle" severity failure;
      read_word(1);
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "Single read did not drain FIFO" severity failure;
      wait_wr_clk(3);
      wait for SETTLE_C;
      assert unsigned(wr_usedw_i) = 0 report "Writer did not see single read" severity failure;
      report "PASS single write and read";

      -- Сохраняем отдельную проверку замены слова при перекрытии запросов.
      write_word(1);
      wait_rd_clk(3);
      wait for SETTLE_C;
      assert rd_empty_i = '0' and dout_i = word(1)
        report "Missing word before concurrent requests" severity failure;
      start_write(2);
      start_read;
      finish_write;
      finish_read;
      wait_rd_clk(3);
      wait for SETTLE_C;
      assert rd_empty_i = '0' and unsigned(rd_usedw_i) = 1 and dout_i = word(1)
        report "Concurrent requests lost replacement word" severity failure;
      read_word(2);
      wait_wr_clk(3);
      wait for SETTLE_C;
      assert wr_full_i = '0' and unsigned(wr_usedw_i) = 0
        report "Writer did not observe the read" severity failure;
      report "PASS registered read, pause and concurrent requests";
    end procedure test_single_word;

    procedure test_burst is
    begin
      -- Пакетная запись: от 1 до DEPTH_C без пропусков между фронтами.
      wait_wr_clk(3);
      wait for SETTLE_C;
      burst_write_test_s <= true;
      start_write(1, false, DEPTH_C);
      finish_write;
      assert burst_write_accepted_s = DEPTH_C and wr_full_i = '1' and unsigned(wr_usedw_i) = DEPTH_C
        report "Burst write did not fill FIFO" severity failure;
      burst_write_test_s <= false;
      report "PASS burst write 1.." & integer'image(DEPTH_C) & " (consecutive)";
      wait_rd_clk(3);
      wait for SETTLE_C;
      start_read(false, DEPTH_C);
      finish_read;
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "FIFO was not empty after burst write and read" severity failure;
      report "PASS burst read 1.." & integer'image(DEPTH_C);
    end procedure test_burst;

    procedure test_overlap is
    begin
      -- Запись начинается первой; чтение стартует, пока пакет ещё записывается.
      wait_wr_clk(3);
      wait for SETTLE_C;
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "Overlap must start with an empty FIFO" severity failure;
      -- Выбираем фазу, чтобы и медленный читатель выставил запрос во время записи.
      wait_rd_clk(1);
      if RD_PERIOD_C > 2 * WR_PERIOD_C then
        -- Для короткого пакета запускаем запись незадолго до фронта чтения.
        wait for RD_PERIOD_C - 2 * WR_PERIOD_C;
      else
        wait for RD_PERIOD_C / 2;
      end if;
      overlap_s <= true;
      start_write(1, false, DEPTH_C);
      wait until wr_req_o = '1';
      start_read(false, DEPTH_C);
      finish_write;
      finish_read;
      wait for SETTLE_C;
      assert overlap_writes_s = DEPTH_C and overlap_reads_s = DEPTH_C and overlap_active_s > 0
        report "Missing full-depth overlapping sequence" severity failure;
      overlap_s <= false;
      assert rd_empty_i = '1' report "Overlap sequence did not drain" severity failure;
      report "PASS overlapping write/read requests 1.." & integer'image(DEPTH_C) &
        ", transfers while both requests active=" & integer'image(overlap_active_s) &
        ", accepted transfers interleaved=" & boolean'image(overlap_interleaved_s);
    end procedure test_overlap;

    procedure test_full is
    begin
      -- Проверка полного заполнения и защиты после сценария перекрытия.
      wait_wr_clk(3);
      wait for SETTLE_C;
      assert unsigned(wr_usedw_i) = 0 report "Writer did not see overlap drain" severity failure;
      for i in 1 to DEPTH_C loop
        assert wr_full_i = '0' report "Full asserted early" severity failure;
        write_word(i);
        assert unsigned(wr_usedw_i) = i report "Incorrect write count" severity failure;
      end loop;
      assert wr_full_i = '1' report "Missing full flag" severity failure;
      write_word(0, true);
      assert wr_full_i = '1' and unsigned(wr_usedw_i) = DEPTH_C
        report "Write while full changed FIFO" severity failure;
      wait_rd_clk(3);
      wait for SETTLE_C;
      assert unsigned(rd_usedw_i) = DEPTH_C report "Reader did not see full FIFO" severity failure;
      -- Обычный запрос записи удерживается, пока очередь полна.
      start_write(DEPTH_C + 1);
      wait_wr_clk(2);
      wait for SETTLE_C;
      assert wr_req_o = '1' and write_data_o = word(DEPTH_C + 1) and wr_done_s /= wr_command_s
        report "Producer did not hold stalled write" severity failure;
      read_word(1);
      finish_write;
      for i in 2 to DEPTH_C loop
        read_word(i);
      end loop;
      wait_rd_clk(3);
      wait for SETTLE_C;
      read_word(DEPTH_C + 1);
      assert rd_empty_i = '1' report "Missing empty flag after last word" severity failure;
      start_read(true);
      finish_read;
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0 and dout_i = word(DEPTH_C + 1)
        report "Read while empty changed FIFO" severity failure;

      -- Держим запрос чтения активным, чтобы читать по слову на каждом фронте.
      wait_wr_clk(3);
      wait for SETTLE_C;
      for i in 1 to DEPTH_C loop
        write_word(i);
      end loop;
      wait_rd_clk(3);
      wait for SETTLE_C;
      start_read(false, DEPTH_C);
      finish_read;
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "FIFO was not empty after consecutive reads" severity failure;
      assert max_read_run_s >= DEPTH_C
        report "No full-depth run of consecutive reads" severity failure;
      report "PASS full/empty protection, wrap and consecutive read";
    end procedure test_full;

    procedure test_reset is
    begin
      -- Обычный запрос чтения удерживается, пока очередь пуста.
      start_read;
      wait_rd_clk(2);
      wait for SETTLE_C;
      assert rd_req_o = '1' and rd_done_s /= rd_command_s report "Consumer did not hold stalled read" severity failure;
      wait_wr_clk(3);
      wait for SETTLE_C;
      write_word(3);
      finish_read;
      wait_wr_clk(3);
      wait for SETTLE_C;
      write_word(3);
      wait_rd_clk(3);
      wait for SETTLE_C;
      assert rd_empty_i = '0' and dout_i = word(3) report "Missing word before reset" severity failure;
      reset_fifo;
      write_word(2);
      wait_rd_clk(3);
      wait for SETTLE_C;
      read_word(2);
      assert rd_empty_i = '1' and unsigned(rd_usedw_i) = 0
        report "Stale word survived reset" severity failure;
      report "PASS stalled read and reset of nonempty FIFO with restart";
    end procedure test_reset;

    procedure test_stream is
      variable target_v : natural;
      variable request_v : natural;
      variable wr_resumes_v : natural;
      variable rd_resumes_v : natural;
    begin
      reset_fifo;
      stream_s <= true;
      for cycle in 1 to STREAM_CYCLES_C loop
        target_v := cycle * CYCLE_WORDS_C;
        start_write(target_v - CYCLE_WORDS_C, false, CYCLE_WORDS_C);
        if cycle > 1 then
          finish_read;
          assert read_resumes_s > rd_resumes_v and read_s = target_v - CYCLE_WORDS_C + 1
            report "Stream: read did not resume after empty" severity failure;
        end if;
        if written_s - read_s < DEPTH_C then
          wait until written_s - read_s = DEPTH_C;
        end if;
        wait_wr_clk(2);
        wait for SETTLE_C;
        assert wr_full_i = '1' and wr_req_o = '1' and rd_req_o = '0' and
               unsigned(wr_usedw_i) = DEPTH_C and wr_done_s /= wr_command_s
          report "Stream: expected a stalled write to a full FIFO" severity failure;
        wr_resumes_v := write_resumes_s;
        request_v := target_v - read_s;
        if cycle < STREAM_CYCLES_C then
          request_v := request_v + 1;
        end if;
        start_read(false, request_v);
        finish_write;
        assert write_resumes_s > wr_resumes_v and written_s = target_v
          report "Stream: write did not resume after full" severity failure;

        if cycle < STREAM_CYCLES_C then
          if read_s < target_v then
            wait until read_s = target_v;
          end if;
          wait_rd_clk(2);
          wait for SETTLE_C;
          assert rd_empty_i = '1' and rd_req_o = '1' and wr_req_o = '0' and
                 unsigned(rd_usedw_i) = 0 and rd_done_s /= rd_command_s
            report "Stream: expected a stalled read from an empty FIFO" severity failure;
          rd_resumes_v := read_resumes_s;
        else
          finish_read;
        end if;
      end loop;

      wait_wr_clk(3);
      wait_rd_clk(3);
      wait for SETTLE_C;
      assert written_s = STREAM_WORDS_C and read_s = written_s and
             wr_req_o = '0' and rd_req_o = '0' and wr_full_i = '0' and rd_empty_i = '1' and
             unsigned(wr_usedw_i) = 0 and unsigned(rd_usedw_i) = 0
        report "Stream: transfer count or final FIFO state incorrect" severity failure;
      stream_s <= false;
      report "PASS stream words=" & integer'image(read_s) &
        " depth=" & integer'image(DEPTH_C) & " width=" & integer'image(DATA_WIDTH_G) &
        " write_resumes=" & integer'image(write_resumes_s) &
        " read_resumes=" & integer'image(read_resumes_s);
    end procedure test_stream;

  begin
    assert DATA_WIDTH_G > ADDRESS_WIDTH_G
      report "Data width must represent values through FIFO depth plus one" severity failure;
    nrst_no <= '0';


    -- Четыре основных сценария и дополнительная проверка сброса.
    test_single_word;
    test_burst;
    test_overlap;
    test_full;
    test_reset;
    if DATA_WIDTH_G >= 31 then
      test_stream;
    elsif 2 ** DATA_WIDTH_G >= STREAM_WORDS_C then
      test_stream;
    else
      report "SKIP stream: data width cannot represent enough distinct words";
    end if;

    assert overlap_writes_s = DEPTH_C and overlap_reads_s = DEPTH_C and overlap_active_s > 0
      report "Missing full-depth overlapping sequence" severity failure;
    report "PASS FIFO wr_period=" & time'image(WR_PERIOD_C) & " rd_period=" & time'image(RD_PERIOD_C);
    std.env.stop;
    wait;
  end process stimulus;
end architecture;
