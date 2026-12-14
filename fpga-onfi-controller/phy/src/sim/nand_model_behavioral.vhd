library ieee;
use ieee.std_logic_1164.all;

library work;
use work.Onfi_Pkg.all;

-- Простейшая поведенческая NAND-модель для сценария
-- "async Read Status -> Set Features -> sync Read Status".
--
-- Она не является полной ONFI-моделью. Её можно заменить реальной моделью
-- с тем же pin-level интерфейсом.
entity nand_model_behavioral is
  port (
    clk_logic_i   : in  std_logic;
    clk_onfi_i    : in  std_logic;
    clk_onfi_90_i : in  std_logic;
    rst_ni        : in  std_logic;

    mode_ss_i : in  std_logic;
    cle_i     : in  std_logic;
    ale_i     : in  std_logic;
    we_n_i    : in  std_logic;
    re_n_i    : in  std_logic;
    wr_i      : in  std_logic;

    dq_io  : inout std_logic_vector(7 downto 0);
    dqs_io : inout std_logic_vector(0 downto 0);
    rb_n_o : out   std_logic
  );
end entity;

architecture behavioral of nand_model_behavioral is
  signal status_r : byte_t := x"E0";
  signal async_dq_drive_r   : std_logic := '0';
  signal sync_data_active_r : std_logic := '0';
  signal we_prev_r : std_logic := '1';
  signal re_prev_r : std_logic := '1';
begin

  rb_n_o <= '1';

  -- Async: command latch по WE# rising, data output по RE#.
  async_process : process (clk_logic_i, rst_ni)
  begin
    if rst_ni = '0' then
      we_prev_r <= '1';
      re_prev_r <= '1';
      async_dq_drive_r <= '0';
      status_r <= x"E0";
    elsif rising_edge(clk_logic_i) then
      if mode_ss_i = '0' then
        if we_prev_r = '0' and we_n_i = '1' then
          if cle_i = '1' and ale_i = '0' then
            if dq_io = x"70" then
              status_r <= x"E0";
            end if;
          end if;
        end if;

        if re_prev_r = '1' and re_n_i = '0' then
          async_dq_drive_r <= '1';
        elsif re_prev_r = '0' and re_n_i = '1' then
          async_dq_drive_r <= '0';
        end if;
      else
        async_dq_drive_r <= '0';
      end if;

      we_prev_r <= we_n_i;
      re_prev_r <= re_n_i;
    end if;
  end process;

  -- Sync: command latch и data output.
  sync_process : process (clk_onfi_i, rst_ni)
  begin
    if rst_ni = '0' then
      sync_data_active_r <= '0';
      status_r <= x"E0";
    elsif rising_edge(clk_onfi_i) then
      if mode_ss_i = '1' then
        if wr_i = '1' and cle_i = '1' and ale_i = '0' then
          if dq_io = x"70" then
            status_r <= x"E0";
          end if;
        end if;

        sync_data_active_r <= '0';
        if wr_i = '0' and cle_i = '1' and ale_i = '1' then
          sync_data_active_r <= '1';
        end if;
      else
        sync_data_active_r <= '0';
      end if;
    end if;
  end process;

  -- Выход NAND на шину.
  dq_io <= status_r when async_dq_drive_r = '1' else
           status_r when sync_data_active_r = '1' else
           (others => 'Z');

  dqs_io(0) <= clk_onfi_90_i when sync_data_active_r = '1' else 'Z';

end architecture;
