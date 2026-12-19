library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_nn_accel_avalon is
    generic (
        P           : integer := 4;
        W_BITS      : integer := 8;
        W1_MIF_FILE : string  := "../../python/export/w1_p4_w8.mif";
        W2_MIF_FILE : string  := "../../python/export/w2_w8.mif";
        VEC_FILE    : string  := "../../python/export/golden_vectors_w8.txt"
    );
end entity tb_nn_accel_avalon;

architecture sim of tb_nn_accel_avalon is
    constant C_CLK_PERIOD : time := 20 ns;

    signal clk           : std_logic := '0';
    signal reset_n       : std_logic := '0';
    signal avs_address   : std_logic_vector(5 downto 0) := (others => '0');
    signal avs_write     : std_logic := '0';
    signal avs_read      : std_logic := '0';
    signal avs_writedata : std_logic_vector(31 downto 0) := (others => '0');
    signal avs_readdata  : std_logic_vector(31 downto 0);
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
                assert false report "Invalid hex character" severity failure;
                return "0000";
        end case;
    end function hex_char_to_nibble;

    procedure read_hex32(
        variable L   : inout line;
        variable val : out std_logic_vector(31 downto 0)
    ) is
        variable ch  : character;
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

    dut : entity work.nn_accel_avalon
        generic map (
            P           => P,
            W_BITS      => W_BITS,
            W1_MIF_FILE => W1_MIF_FILE,
            W2_MIF_FILE => W2_MIF_FILE
        )
        port map (
            clk           => clk,
            reset_n       => reset_n,
            avs_address   => avs_address,
            avs_write     => avs_write,
            avs_read      => avs_read,
            avs_writedata => avs_writedata,
            avs_readdata  => avs_readdata
        );

    stim_proc : process
        procedure avalon_write(
            constant c_addr : in integer;
            constant c_data : in std_logic_vector(31 downto 0)
        ) is
        begin
            wait until rising_edge(clk);
            avs_address   <= std_logic_vector(to_unsigned(c_addr, 6));
            avs_writedata <= c_data;
            avs_write     <= '1';
            wait until rising_edge(clk);
            avs_write     <= '0';
        end procedure avalon_write;

        procedure avalon_read(
            constant c_addr : in  integer;
            variable v_data : out std_logic_vector(31 downto 0)
        ) is
        begin
            wait until rising_edge(clk);
            avs_address <= std_logic_vector(to_unsigned(c_addr, 6));
            avs_read    <= '1';
            wait until rising_edge(clk);
            avs_read    <= '0';
            wait for 1 ns;
            v_data := avs_readdata;
        end procedure avalon_read;

        file f_vec          : text;
        variable v_status   : file_open_status;
        variable v_line     : line;
        variable v_first_ch : character;
        variable v_id       : integer;
        variable v_true_lbl : integer;
        variable v_exp_pred : integer;
        variable v_exp_h    : integer;
        variable v_exp_s    : integer;
        variable v_rd       : std_logic_vector(31 downto 0);
        variable v_got_p    : integer;
        variable v_got_w    : integer;
        variable v_got_s1   : integer;
        variable v_got_pred : integer;
        variable v_got_cyc  : integer;
        variable v_exp_cyc  : integer;
        variable v_got_s    : integer;
        variable v_vec_cnt  : integer := 0;
        variable v_err_cnt  : integer := 0;
        variable v_polls    : integer := 0;

        type t_word25_arr is array (0 to 24) of std_logic_vector(31 downto 0);
        type t_int10_arr is array (0 to 9) of integer;
        variable v_words     : t_word25_arr;
        variable v_exp_s_arr : t_int10_arr;
    begin
        reset_n <= '0';
        wait for 5 * C_CLK_PERIOD;
        wait until rising_edge(clk);
        reset_n <= '1';
        wait until rising_edge(clk);

        -- Check CONFIG_INFO (0x0E)
        avalon_read(14, v_rd);
        v_got_p  := to_integer(unsigned(v_rd(7 downto 0)));
        v_got_w  := to_integer(unsigned(v_rd(15 downto 8)));
        v_got_s1 := to_integer(unsigned(v_rd(23 downto 16)));
        assert v_got_p = P and v_got_w = W_BITS
            report "CONFIG_INFO mismatch!"
            severity failure;
        report "CONFIG_INFO OK: P=" & integer'image(v_got_p)
            & " W_BITS=" & integer'image(v_got_w)
            & " S1_SHIFT=" & integer'image(v_got_s1)
            severity note;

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
                read_hex32(v_line, v_words(w));
                avalon_write(16 + w, v_words(w));
            end loop;

            -- Verify image buffer readback on first and last word
            avalon_read(16, v_rd);
            if v_rd /= v_words(0) then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " IMG_BUF[0] readback mismatch" severity error;
            end if;
            avalon_read(40, v_rd);
            if v_rd /= v_words(24) then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " IMG_BUF[24] readback mismatch" severity error;
            end if;

            for j in 0 to 15 loop
                read(v_line, v_exp_h);
            end loop;
            for k in 0 to 9 loop
                read(v_line, v_exp_s);
                v_exp_s_arr(k) := v_exp_s;
            end loop;

            -- Start inference via CTRL[0]
            avalon_write(0, X"00000001");

            -- Poll STATUS[1] (done)
            v_polls := 0;
            loop
                avalon_read(1, v_rd);
                exit when v_rd(1) = '1';
                v_polls := v_polls + 1;
                if v_polls > 25000 then
                    assert false
                        report "TIMEOUT polling STATUS.done on vector " & integer'image(v_id)
                        severity failure;
                end if;
            end loop;

            v_vec_cnt := v_vec_cnt + 1;

            -- Check PRED_CLASS (0x02)
            avalon_read(2, v_rd);
            v_got_pred := to_integer(unsigned(v_rd(3 downto 0)));
            if v_got_pred /= v_exp_pred then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " PRED_CLASS mismatch: got "
                    & integer'image(v_got_pred) & " expected " & integer'image(v_exp_pred)
                    severity error;
            end if;

            -- Check CYCLE_COUNT (0x03)
            avalon_read(3, v_rd);
            v_got_cyc := to_integer(unsigned(v_rd));
            if v_got_cyc /= v_exp_cyc then
                v_err_cnt := v_err_cnt + 1;
                report "Vector " & integer'image(v_id) & " CYCLE_COUNT mismatch: got "
                    & integer'image(v_got_cyc) & " expected " & integer'image(v_exp_cyc)
                    severity error;
            end if;

            -- Check SCORE[0..9] (0x04..0x0D)
            for k in 0 to 9 loop
                avalon_read(4 + k, v_rd);
                v_got_s := to_integer(signed(v_rd));
                if v_got_s /= v_exp_s_arr(k) then
                    v_err_cnt := v_err_cnt + 1;
                    report "Vector " & integer'image(v_id) & " SCORE[" & integer'image(k)
                        & "] mismatch: got " & integer'image(v_got_s)
                        & " expected " & integer'image(v_exp_s_arr(k))
                        severity error;
                end if;
            end loop;
        end loop;

        file_close(f_vec);

        if v_err_cnt = 0 then
            report "PASS Avalon-MM: " & integer'image(v_vec_cnt) & "/" & integer'image(v_vec_cnt)
                & " vectors bit-exact | P=" & integer'image(P)
                & " W_BITS=" & integer'image(W_BITS)
                & " | cycles=" & integer'image(v_exp_cyc)
                severity note;
        else
            assert false
                report "FAIL Avalon-MM: " & integer'image(v_err_cnt) & " mismatches"
                severity failure;
        end if;

        sim_done <= true;
        wait;
    end process stim_proc;

end architecture sim;
