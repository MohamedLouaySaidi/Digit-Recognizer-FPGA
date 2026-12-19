library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library altera_mf;
use altera_mf.altera_mf_components.all;

use work.nn_params_pkg.all;

entity nn_core is
    generic (
        P           : integer := 4;
        W_BITS      : integer := 8;
        W1_MIF_FILE : string  := "python/export/w1_p4_w8.mif";
        W2_MIF_FILE : string  := "python/export/w2_w8.mif"
    );
    port (
        clk           : in  std_logic;
        reset_n       : in  std_logic;
        start         : in  std_logic;
        soft_reset    : in  std_logic;

        -- 1-cycle synchronous read interface to 784-bit image buffer
        img_addr      : out std_logic_vector(9 downto 0);
        img_bit       : in  std_logic;

        -- Status and results
        busy          : out std_logic;
        done          : out std_logic;
        pred_class    : out std_logic_vector(3 downto 0);
        cycle_count   : out std_logic_vector(31 downto 0);

        -- Readback ports for scores [0..9] and Layer-1 activations [0..15]
        score_rd_idx  : in  std_logic_vector(3 downto 0);
        score_rd_data : out std_logic_vector(23 downto 0);
        h_rd_idx      : in  std_logic_vector(3 downto 0);
        h_rd_data     : out std_logic_vector(7 downto 0)
    );
end entity nn_core;

architecture rtl of nn_core is
    constant C_NUM_PASSES : integer := 16 / P;
    constant C_W1_DEPTH   : integer := C_NUM_PASSES * 784;
    constant C_W1_ADDR_W  : positive := clog2(C_W1_DEPTH);
    constant C_S1_SHIFT   : integer := get_s1_shift(W_BITS);

    type state_t is (
        ST_IDLE,
        ST_L1_INIT,
        ST_L1_RUN,
        ST_L1_FLUSH,
        ST_L2_INIT,
        ST_L2_RUN,
        ST_L2_FLUSH,
        ST_ARGMAX,
        ST_DONE
    );

    type t_acc1_arr  is array (0 to P - 1) of signed(23 downto 0);
    type t_h_arr     is array (0 to 15) of unsigned(7 downto 0);
    type t_score_arr is array (0 to 9) of signed(23 downto 0);

    signal state        : state_t := ST_IDLE;
    signal pass_cnt     : integer range 0 to 15 := 0;
    signal l1_base_addr : integer range 0 to C_W1_DEPTH - 1 := 0;
    signal i_cnt        : integer range 0 to 783 := 0;
    signal k_cnt        : integer range 0 to 9 := 0;
    signal j_cnt        : integer range 0 to 15 := 0;

    signal acc1         : t_acc1_arr := (others => (others => '0'));
    signal h_mem        : t_h_arr := (others => (others => '0'));
    signal h_val_reg    : unsigned(7 downto 0) := (others => '0');
    signal acc2         : signed(23 downto 0) := (others => '0');
    signal scores       : t_score_arr := (others => (others => '0'));

    signal best_score   : signed(23 downto 0) := (others => '0');
    signal best_class   : unsigned(3 downto 0) := (others => '0');
    signal cyc_cnt      : unsigned(31 downto 0) := (others => '0');
    signal done_reg     : std_logic := '0';

    -- Weight ROM signals (VHDL-93 explicit intermediate signals)
    signal w1_addr_slv  : std_logic_vector(C_W1_ADDR_W - 1 downto 0);
    signal w1_q         : std_logic_vector(P * W_BITS - 1 downto 0);
    signal w2_addr_slv  : std_logic_vector(7 downto 0);
    signal w2_q         : std_logic_vector(W_BITS - 1 downto 0);
begin

    -- synthesis translate_off
    assert (P = 1 or P = 2 or P = 4 or P = 8)
        report "nn_core generic P must be 1, 2, 4, or 8"
        severity failure;
    assert (W_BITS = 8 or W_BITS = 4)
        report "nn_core generic W_BITS must be 8 or 4"
        severity failure;
    -- synthesis translate_on

    -- Combinational ROM and image buffer addresses
    img_addr    <= std_logic_vector(to_unsigned(i_cnt, 10));
    w1_addr_slv <= std_logic_vector(to_unsigned(l1_base_addr + i_cnt, C_W1_ADDR_W));
    w2_addr_slv <= std_logic_vector(to_unsigned(k_cnt, 4)) & std_logic_vector(to_unsigned(j_cnt, 4));

    u_w1_rom : altsyncram
        generic map (
            address_aclr_a         => "NONE",
            clock_enable_input_a   => "BYPASS",
            clock_enable_output_a  => "BYPASS",
            init_file              => W1_MIF_FILE,
            intended_device_family => "Cyclone II",
            lpm_hint               => "ENABLE_RUNTIME_MOD=NO",
            lpm_type               => "altsyncram",
            numwords_a             => C_W1_DEPTH,
            operation_mode         => "ROM",
            outdata_aclr_a         => "NONE",
            outdata_reg_a          => "UNREGISTERED",
            ram_block_type         => "M4K",
            widthad_a              => C_W1_ADDR_W,
            width_a                => P * W_BITS,
            width_byteena_a        => 1
        )
        port map (
            address_a => w1_addr_slv,
            clock0    => clk,
            q_a       => w1_q
        );

    u_w2_rom : altsyncram
        generic map (
            address_aclr_a         => "NONE",
            clock_enable_input_a   => "BYPASS",
            clock_enable_output_a  => "BYPASS",
            init_file              => W2_MIF_FILE,
            intended_device_family => "Cyclone II",
            lpm_hint               => "ENABLE_RUNTIME_MOD=NO",
            lpm_type               => "altsyncram",
            numwords_a             => 160,
            operation_mode         => "ROM",
            outdata_aclr_a         => "NONE",
            outdata_reg_a          => "UNREGISTERED",
            ram_block_type         => "M4K",
            widthad_a              => 8,
            width_a                => W_BITS,
            width_byteena_a        => 1
        )
        port map (
            address_a => w2_addr_slv,
            clock0    => clk,
            q_a       => w2_q
        );

    process (clk, reset_n)
        variable v_w1_lane : signed(W_BITS - 1 downto 0);
        variable v_acc1    : signed(23 downto 0);
        variable v_shifted : unsigned(23 downto 0);
        variable v_h_s9    : signed(8 downto 0);
        variable v_w2_s9   : signed(8 downto 0);
        variable v_prod    : signed(17 downto 0);
        variable v_acc2    : signed(23 downto 0);
    begin
        if reset_n = '0' then
            state        <= ST_IDLE;
            pass_cnt     <= 0;
            l1_base_addr <= 0;
            i_cnt        <= 0;
            k_cnt        <= 0;
            j_cnt        <= 0;
            acc1         <= (others => (others => '0'));
            h_mem        <= (others => (others => '0'));
            h_val_reg    <= (others => '0');
            acc2         <= (others => '0');
            scores       <= (others => (others => '0'));
            best_score   <= (others => '0');
            best_class   <= (others => '0');
            cyc_cnt      <= (others => '0');
            done_reg     <= '0';
        elsif rising_edge(clk) then
            if soft_reset = '1' then
                state        <= ST_IDLE;
                pass_cnt     <= 0;
                l1_base_addr <= 0;
                i_cnt        <= 0;
                k_cnt        <= 0;
                j_cnt        <= 0;
                cyc_cnt      <= (others => '0');
                done_reg     <= '0';
            else
                if state /= ST_IDLE and state /= ST_DONE then
                    cyc_cnt <= cyc_cnt + 1;
                end if;

                case state is
                    when ST_IDLE =>
                        if start = '1' then
                            done_reg     <= '0';
                            cyc_cnt      <= (others => '0');
                            pass_cnt     <= 0;
                            l1_base_addr <= 0;
                            i_cnt        <= 0;
                            state        <= ST_L1_INIT;
                        end if;

                    when ST_L1_INIT =>
                        for lane in 0 to P - 1 loop
                            acc1(lane) <= resize(get_bias1(W_BITS, pass_cnt * P + lane), 24);
                        end loop;
                        i_cnt <= 1;
                        state <= ST_L1_RUN;

                    when ST_L1_RUN =>
                        if img_bit = '1' then
                            for lane in 0 to P - 1 loop
                                v_w1_lane := signed(w1_q((lane + 1) * W_BITS - 1 downto lane * W_BITS));
                                acc1(lane) <= acc1(lane) + resize(v_w1_lane, 24);
                            end loop;
                        end if;
                        if i_cnt = 783 then
                            state <= ST_L1_FLUSH;
                        else
                            i_cnt <= i_cnt + 1;
                        end if;

                    when ST_L1_FLUSH =>
                        for lane in 0 to P - 1 loop
                            v_acc1 := acc1(lane);
                            if img_bit = '1' then
                                v_w1_lane := signed(w1_q((lane + 1) * W_BITS - 1 downto lane * W_BITS));
                                v_acc1    := v_acc1 + resize(v_w1_lane, 24);
                            end if;
                            if v_acc1 <= 0 then
                                h_mem(pass_cnt * P + lane) <= (others => '0');
                            else
                                v_shifted := shift_right(unsigned(v_acc1), C_S1_SHIFT);
                                if v_shifted > to_unsigned(255, 24) then
                                    h_mem(pass_cnt * P + lane) <= to_unsigned(255, 8);
                                else
                                    h_mem(pass_cnt * P + lane) <= v_shifted(7 downto 0);
                                end if;
                            end if;
                        end loop;

                        if pass_cnt = C_NUM_PASSES - 1 then
                            k_cnt <= 0;
                            j_cnt <= 0;
                            state <= ST_L2_INIT;
                        else
                            pass_cnt     <= pass_cnt + 1;
                            l1_base_addr <= l1_base_addr + 784;
                            i_cnt        <= 0;
                            state        <= ST_L1_INIT;
                        end if;

                    when ST_L2_INIT =>
                        h_val_reg <= h_mem(0);
                        acc2      <= resize(get_bias2(W_BITS, k_cnt), 24);
                        j_cnt     <= 1;
                        state     <= ST_L2_RUN;

                    when ST_L2_RUN =>
                        v_h_s9    := signed('0' & std_logic_vector(h_val_reg));
                        v_w2_s9   := resize(signed(w2_q), 9);
                        v_prod    := v_h_s9 * v_w2_s9;
                        acc2      <= acc2 + resize(v_prod, 24);
                        h_val_reg <= h_mem(j_cnt);

                        if j_cnt = 15 then
                            state <= ST_L2_FLUSH;
                        else
                            j_cnt <= j_cnt + 1;
                        end if;

                    when ST_L2_FLUSH =>
                        v_h_s9        := signed('0' & std_logic_vector(h_val_reg));
                        v_w2_s9       := resize(signed(w2_q), 9);
                        v_prod        := v_h_s9 * v_w2_s9;
                        v_acc2        := acc2 + resize(v_prod, 24);
                        scores(k_cnt) <= v_acc2;

                        if k_cnt = 9 then
                            k_cnt      <= 1;
                            best_class <= (others => '0');
                            best_score <= scores(0);
                            state      <= ST_ARGMAX;
                        else
                            k_cnt <= k_cnt + 1;
                            j_cnt <= 0;
                            state <= ST_L2_INIT;
                        end if;

                    when ST_ARGMAX =>
                        if scores(k_cnt) > best_score then
                            best_score <= scores(k_cnt);
                            best_class <= to_unsigned(k_cnt, 4);
                        end if;

                        if k_cnt = 9 then
                            done_reg <= '1';
                            state    <= ST_DONE;
                        else
                            k_cnt <= k_cnt + 1;
                        end if;

                    when ST_DONE =>
                        if start = '1' then
                            done_reg     <= '0';
                            cyc_cnt      <= (others => '0');
                            pass_cnt     <= 0;
                            l1_base_addr <= 0;
                            i_cnt        <= 0;
                            state        <= ST_L1_INIT;
                        end if;
                end case;
            end if;
        end if;
    end process;

    busy        <= '0' when (state = ST_IDLE or state = ST_DONE) else '1';
    done        <= done_reg;
    pred_class  <= std_logic_vector(best_class);
    cycle_count <= std_logic_vector(cyc_cnt);

    score_rd_data <= std_logic_vector(scores(to_integer(unsigned(score_rd_idx))))
                     when unsigned(score_rd_idx) < 10 else (others => '0');
    h_rd_data     <= std_logic_vector(h_mem(to_integer(unsigned(h_rd_idx))));

end architecture rtl;
