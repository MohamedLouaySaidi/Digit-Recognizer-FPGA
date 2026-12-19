library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_nn_core is
    generic (
        P           : integer := 4;
        W_BITS      : integer := 8;
        W1_MIF_FILE : string  := "../../python/export/w1_p4_w8.mif";
        W2_MIF_FILE : string  := "../../python/export/w2_w8.mif";
        VEC_FILE    : string  := "../../python/export/golden_vectors_w8.txt"
    );
end entity tb_nn_core;

architecture sim of tb_nn_core is
    constant C_CLK_PERIOD : time := 20 ns; -- 50 MHz

    signal clk           : std_logic := '0';
    signal reset_n       : std_logic := '0';
    signal start         : std_logic := '0';
    signal soft_reset    : std_logic := '0';

    signal img_addr      : std_logic_vector(9 downto 0);
    signal img_bit       : std_logic := '0';

    signal busy          : std_logic;
    signal done          : std_logic;
    signal pred_class    : std_logic_vector(3 downto 0);
    signal cycle_count   : std_logic_vector(31 downto 0);

    signal score_rd_idx  : std_logic_vector(3 downto 0) := (others => '0');
    signal score_rd_data : std_logic_vector(23 downto 0);
    signal h_rd_idx      : std_logic_vector(3 downto 0) := (others => '0');
    signal h_rd_data     : std_logic_vector(7 downto 0);

    signal tb_img        : std_logic_vector(783 downto 0) := (others => '0');
    signal sim_done      : boolean := false;

    function hex_char_to_nibble(c : character) return std_logic_vector is
    begin
        case c is
            when '0' => return "0000";
            when '1' => return "0001";
            when '2' => return "0010";
            when '3' => return "0011";
            when '4' => return "0100";
            when '5' => return "0101";
            when '6' => return "0110";
            when '7' => return "0111";
            when '8' => return "1000";
            when '9' => return "1001";
            when 'A' | 'a' => return "1010";
            when 'B' | 'b' => return "1011";
            when 'C' | 'c' => return "1100";
            when 'D' | 'd' => return "1101";
            when 'E' | 'e' => return "1110";
            when 'F' | 'f' => return "1111";
            when others =>
                assert false report "Invalid hex character in golden vector file" severity failure;
                return "0000";
        end case;
    end function hex_char_to_nibble;

    procedure read_hex32(
        variable L   : inout line;
        variable val : out std_logic_vector(31 downto 0)
    ) is
        variable ch : character;
        variable res : std_logic_vector(31 downto 0) := (others => '0');
    begin
        loop
            read(L, ch);
            exit when (ch /= ' ' and ch /= HT);
        end loop;
        res(31 downto 28) := hex_char_to_nibble(ch);
        for nib in 6 downto 0 loop
            read(L, ch);
            res(nib * 4 + 3 downto nib * 4) := hex_char_to_nibble(ch);
        end loop;
        val := res;
    end procedure read_hex32;

begin

    -- 50 MHz clock generator
    clk_gen : process
    begin
        while not sim_done loop
            clk <= '0';
            wait for C_CLK_PERIOD / 2;
            clk <= '1';
            wait for C_CLK_PERIOD / 2;
        end loop;
        wait;
    end process clk_gen;

    -- Synchronous 1-cycle image buffer (matches M4K / Avalon slave read latency)
    img_mem_proc : process (clk)
        variable v_addr : integer;
    begin
        if rising_edge(clk) then
            v_addr := to_integer(unsigned(img_addr));
            if v_addr < 784 then
                img_bit <= tb_img(v_addr);
            else
                img_bit <= '0';
            end if;
        end if;
    end process img_mem_proc;

    dut : entity work.nn_core
        generic map (
            P           => P,
            W_BITS      => W_BITS,
            W1_MIF_FILE => W1_MIF_FILE,
            W2_MIF_FILE => W2_MIF_FILE
        )
        port map (
            clk           => clk,
            reset_n       => reset_n,
            start         => start,
            soft_reset    => soft_reset,
            img_addr      => img_addr,
            img_bit       => img_bit,
            busy          => busy,
            done          => done,
            pred_class    => pred_class,
            cycle_count   => cycle_count,
            score_rd_idx  => score_rd_idx,
            score_rd_data => score_rd_data,
            h_rd_idx      => h_rd_idx,
            h_rd_data     => h_rd_data
        );

    stim_proc : process
        file f_vec          : text;
        variable v_status   : file_open_status;
        variable v_line     : line;
        variable v_id       : integer;
        variable v_true_lbl : integer;
        variable v_exp_pred : integer;
        variable v_word     : std_logic_vector(31 downto 0);
        variable v_exp_h    : integer;
        variable v_exp_s    : integer;
        variable v_got_pred : integer;
        variable v_got_h    : integer;
        variable v_got_s    : integer;
        variable v_got_cyc  : integer;
        variable v_exp_cyc  : integer;
        variable v_vec_cnt  : integer := 0;
        variable v_err_cnt  : integer := 0;
        variable v_wait_cyc : integer := 0;
        variable v_idx      : integer;

        type t_int16_arr is array (0 to 15) of integer;
        type t_int10_arr is array (0 to 9) of integer;
        variable v_exp_h_arr : t_int16_arr;
        variable v_exp_s_arr : t_int10_arr;
        variable v_first_ch  : character;
    begin
        reset_n    <= '0';
        start      <= '0';
        soft_reset <= '0';
        wait for 5 * C_CLK_PERIOD;
        wait until rising_edge(clk);
        reset_n <= '1';
        wait until rising_edge(clk);

        v_exp_cyc := (16 / P) * 785 + 170 + 9;

        file_open(v_status, f_vec, VEC_FILE, read_mode);
        assert v_status = open_ok
            report "Failed to open golden vector file: " & VEC_FILE
            severity failure;

        while not endfile(f_vec) loop
            readline(f_vec, v_line);
            if v_line'length = 0 then
                next;
            end if;
            v_first_ch := v_line(v_line'left);
            if v_first_ch = '#' then
                next;
            end if;

            read(v_line, v_id);
            read(v_line, v_true_lbl);
            read(v_line, v_exp_pred);

            for w in 0 to 24 loop
                read_hex32(v_line, v_word);
                for b in 0 to 31 loop
                    v_idx := w * 32 + b;
                    if v_idx < 784 then
                        tb_img(v_idx) <= v_word(b);
                    end if;
                end loop;
            end loop;

            for j in 0 to 15 loop
                read(v_line, v_exp_h);
                v_exp_h_arr(j) := v_exp_h;
            end loop;

            for k in 0 to 9 loop
                read(v_line, v_exp_s);
                v_exp_s_arr(k) := v_exp_s;
            end loop;

            -- Pulse start for 1 cycle and wait 1 ns so done drops before polling
            wait until rising_edge(clk);
            start <= '1';
            wait until rising_edge(clk);
            start <= '0';
            wait for 1 ns;

            -- Wait for completion with watchdog
            v_wait_cyc := 0;
            while done /= '1' loop
                wait until rising_edge(clk);
                v_wait_cyc := v_wait_cyc + 1;
                if v_wait_cyc > 50000 then
                    assert false
                        report "TIMEOUT waiting for done on vector " & integer'image(v_id)
                        severity failure;
                end if;
            end loop;

            v_vec_cnt := v_vec_cnt + 1;

            -- Verify cycle count
            v_got_cyc := to_integer(unsigned(cycle_count));
            if v_got_cyc /= v_exp_cyc then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " cycle_count mismatch: got "
                    & integer'image(v_got_cyc) & " expected " & integer'image(v_exp_cyc)
                    severity error;
            end if;

            -- Verify predicted class
            v_got_pred := to_integer(unsigned(pred_class));
            if v_got_pred /= v_exp_pred then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " pred_class mismatch: got "
                    & integer'image(v_got_pred) & " expected " & integer'image(v_exp_pred)
                    severity error;
            end if;

            -- Verify all 16 Layer-1 activations h[0..15]
            for j in 0 to 15 loop
                h_rd_idx <= std_logic_vector(to_unsigned(j, 4));
                wait for 1 ns;
                v_got_h := to_integer(unsigned(h_rd_data));
                if v_got_h /= v_exp_h_arr(j) then
                    v_err_cnt := v_err_cnt + 1;
                    report "Vector " & integer'image(v_id) & " h[" & integer'image(j)
                        & "] mismatch: got " & integer'image(v_got_h)
                        & " expected " & integer'image(v_exp_h_arr(j))
                        severity error;
                end if;
            end loop;

            -- Verify all 10 Layer-2 scores[0..9]
            for k in 0 to 9 loop
                score_rd_idx <= std_logic_vector(to_unsigned(k, 4));
                wait for 1 ns;
                v_got_s := to_integer(signed(score_rd_data));
                if v_got_s /= v_exp_s_arr(k) then
                    v_err_cnt := v_err_cnt + 1;
                    report "Vector " & integer'image(v_id) & " score[" & integer'image(k)
                        & "] mismatch: got " & integer'image(v_got_s)
                        & " expected " & integer'image(v_exp_s_arr(k))
                        severity error;
                end if;
            end loop;
        end loop;

        file_close(f_vec);

        if v_err_cnt = 0 then
            report "PASS: P=" & integer'image(P)
                & " W_BITS=" & integer'image(W_BITS)
                & " | " & integer'image(v_vec_cnt) & "/" & integer'image(v_vec_cnt)
                & " vectors bit-exact | cycles=" & integer'image(v_exp_cyc)
                severity note;
        else
            assert false
                report "FAIL: P=" & integer'image(P)
                    & " W_BITS=" & integer'image(W_BITS)
                    & " had " & integer'image(v_err_cnt) & " mismatches across "
                    & integer'image(v_vec_cnt) & " vectors"
                severity failure;
        end if;

        sim_done <= true;
        wait;
    end process stim_proc;

end architecture sim;
