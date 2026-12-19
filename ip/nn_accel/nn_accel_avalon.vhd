library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.nn_params_pkg.all;

entity nn_accel_avalon is
    generic (
        P           : integer := 4;
        W_BITS      : integer := 8;
        W1_MIF_FILE : string  := "python/export/w1_p4_w8.mif";
        W2_MIF_FILE : string  := "python/export/w2_w8.mif"
    );
    port (
        clk           : in  std_logic;
        reset_n       : in  std_logic;
        avs_address   : in  std_logic_vector(5 downto 0);
        avs_write     : in  std_logic;
        avs_read      : in  std_logic;
        avs_writedata : in  std_logic_vector(31 downto 0);
        avs_readdata  : out std_logic_vector(31 downto 0)
    );
end entity nn_accel_avalon;

architecture rtl of nn_accel_avalon is
    type t_img_ram is array (0 to 31) of std_logic_vector(31 downto 0);

    signal img_ram        : t_img_ram := (others => (others => '0'));
    signal avs_img_q      : std_logic_vector(31 downto 0) := (others => '0');
    signal reg_q          : std_logic_vector(31 downto 0) := (others => '0');
    signal rd_was_img     : std_logic := '0';

    signal start_pulse    : std_logic := '0';
    signal soft_rst_pulse : std_logic := '0';

    signal core_img_addr  : std_logic_vector(9 downto 0);
    signal core_img_word  : std_logic_vector(31 downto 0) := (others => '0');
    signal core_bit_sel   : std_logic_vector(4 downto 0) := (others => '0');
    signal core_img_bit   : std_logic;

    signal core_busy      : std_logic;
    signal core_done      : std_logic;
    signal core_pred      : std_logic_vector(3 downto 0);
    signal core_cycles    : std_logic_vector(31 downto 0);
    signal core_score_idx : std_logic_vector(3 downto 0);
    signal core_score_dat : std_logic_vector(23 downto 0);

    signal addr_int       : integer range 0 to 63;
    signal avs_img_idx    : integer range 0 to 31;
begin

    addr_int    <= to_integer(unsigned(avs_address));
    avs_img_idx <= (addr_int - 16) when (addr_int >= 16 and addr_int <= 40) else 0;

    core_score_idx <= std_logic_vector(unsigned(avs_address(3 downto 0)) - 4)
                      when (addr_int >= 4 and addr_int <= 13) else (others => '0');

    -- Port B of image RAM (nn_core read port, 1-cycle synchronous read latency)
    process (clk)
    begin
        if rising_edge(clk) then
            core_img_word <= img_ram(to_integer(unsigned(core_img_addr(9 downto 5))));
            core_bit_sel  <= core_img_addr(4 downto 0);
        end if;
    end process;

    core_img_bit <= core_img_word(to_integer(unsigned(core_bit_sel)));

    u_nn_core : entity work.nn_core
        generic map (
            P           => P,
            W_BITS      => W_BITS,
            W1_MIF_FILE => W1_MIF_FILE,
            W2_MIF_FILE => W2_MIF_FILE
        )
        port map (
            clk           => clk,
            reset_n       => reset_n,
            start         => start_pulse,
            soft_reset    => soft_rst_pulse,
            img_addr      => core_img_addr,
            img_bit       => core_img_bit,
            busy          => core_busy,
            done          => core_done,
            pred_class    => core_pred,
            cycle_count   => core_cycles,
            score_rd_idx  => core_score_idx,
            score_rd_data => core_score_dat,
            h_rd_idx      => (others => '0'),
            h_rd_data     => open
        );

    -- Port A of image RAM (Avalon-MM write + synchronous read)
    process (clk)
    begin
        if rising_edge(clk) then
            if avs_write = '1' and addr_int >= 16 and addr_int <= 40 then
                img_ram(addr_int - 16) <= avs_writedata;
            end if;
            avs_img_q <= img_ram(avs_img_idx);
        end if;
    end process;

    -- Avalon-MM control pulses and readLatency=1 register readback
    process (clk, reset_n)
    begin
        if reset_n = '0' then
            start_pulse    <= '0';
            soft_rst_pulse <= '0';
            rd_was_img     <= '0';
            reg_q          <= (others => '0');
        elsif rising_edge(clk) then
            start_pulse    <= '0';
            soft_rst_pulse <= '0';

            if avs_write = '1' and addr_int = 0 then
                start_pulse    <= avs_writedata(0);
                soft_rst_pulse <= avs_writedata(1);
            end if;

            if addr_int >= 16 and addr_int <= 40 then
                rd_was_img <= '1';
            else
                rd_was_img <= '0';
            end if;

            case addr_int is
                when 0 =>
                    reg_q <= (others => '0');
                when 1 =>
                    reg_q <= (31 downto 2 => '0') & core_done & core_busy;
                when 2 =>
                    reg_q <= (31 downto 4 => '0') & core_pred;
                when 3 =>
                    reg_q <= core_cycles;
                when 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 =>
                    reg_q <= std_logic_vector(resize(signed(core_score_dat), 32));
                when 14 =>
                    reg_q <= X"00"
                           & std_logic_vector(to_unsigned(get_s1_shift(W_BITS), 8))
                           & std_logic_vector(to_unsigned(W_BITS, 8))
                           & std_logic_vector(to_unsigned(P, 8));
                when others =>
                    reg_q <= (others => '0');
            end case;
        end if;
    end process;

    avs_readdata <= avs_img_q when rd_was_img = '1' else reg_q;

end architecture rtl;
