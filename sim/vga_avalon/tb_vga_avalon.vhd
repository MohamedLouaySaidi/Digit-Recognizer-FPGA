library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vga_avalon is
end entity tb_vga_avalon;

architecture sim of tb_vga_avalon is
    constant C_CLK50_PERIOD : time := 20 ns;
    constant C_CLK25_PERIOD : time := 40 ns;

    signal clk           : std_logic := '0';
    signal pix_clk       : std_logic := '0';
    signal reset_n       : std_logic := '0';
    signal avs_address   : std_logic_vector(5 downto 0) := (others => '0');
    signal avs_write     : std_logic := '0';
    signal avs_read      : std_logic := '0';
    signal avs_writedata : std_logic_vector(31 downto 0) := (others => '0');
    signal avs_readdata  : std_logic_vector(31 downto 0);

    signal VGA_HS        : std_logic;
    signal VGA_VS        : std_logic;
    signal VGA_R         : std_logic_vector(3 downto 0);
    signal VGA_G         : std_logic_vector(3 downto 0);
    signal VGA_B         : std_logic_vector(3 downto 0);
    signal sim_done      : boolean := false;
begin

    clk50_gen : process
    begin
        while not sim_done loop
            clk <= '0';
            wait for C_CLK50_PERIOD / 2;
            clk <= '1';
            wait for C_CLK50_PERIOD / 2;
        end loop;
        wait;
    end process clk50_gen;

    clk25_gen : process
    begin
        while not sim_done loop
            pix_clk <= '0';
            wait for C_CLK25_PERIOD / 2;
            pix_clk <= '1';
            wait for C_CLK25_PERIOD / 2;
        end loop;
        wait;
    end process clk25_gen;

    dut : entity work.vga_avalon
        port map (
            clk           => clk,
            reset_n       => reset_n,
            pix_clk       => pix_clk,
            avs_address   => avs_address,
            avs_write     => avs_write,
            avs_read      => avs_read,
            avs_writedata => avs_writedata,
            avs_readdata  => avs_readdata,
            VGA_HS        => VGA_HS,
            VGA_VS        => VGA_VS,
            VGA_R         => VGA_R,
            VGA_G         => VGA_G,
            VGA_B         => VGA_B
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

        variable v_prev_hs    : std_logic := '1';
        variable v_prev_vs    : std_logic := '1';
        variable v_hs_pulses  : integer := 0;
        variable v_vs_pulses  : integer := 0;
        variable v_h          : integer := 0;
        variable v_v          : integer := 0;
        variable v_in_frame1  : boolean := false;
        variable v_chk_border : boolean := false;
        variable v_chk_white  : boolean := false;
        variable v_chk_black  : boolean := false;
        variable v_chk_cursor : boolean := false;
        variable v_chk_blank  : boolean := false;
    begin
        reset_n <= '0';
        wait for 5 * C_CLK50_PERIOD;
        wait until rising_edge(clk);
        reset_n <= '1';

        -- Set canvas mode (3), cursor at (16, 16) = screen (112, 32), cursor + grid enabled
        avalon_write(3, X"00000003");
        avalon_write(5, std_logic_vector(to_unsigned(16, 32)));
        avalon_write(6, std_logic_vector(to_unsigned(16, 32)));
        avalon_write(7, X"00000005");

        -- Clear all 28 canvas rows, then turn on cell (row=0, col=0) and diagonal
        for r in 0 to 27 loop
            if r = 0 then
                avalon_write(16 + r, X"00000001"); -- cell (0,0) = 1, cell (0,1) = 0
            else
                avalon_write(16 + r, std_logic_vector(shift_left(to_unsigned(1, 32), r)));
            end if;
        end loop;

        -- Scan across Frame 0 VSYNC and into Frame 1 visible area
        for cyc in 0 to 860000 loop
            wait until rising_edge(pix_clk);
            wait for 1 ns;

            if v_prev_hs = '1' and VGA_HS = '0' then
                v_hs_pulses := v_hs_pulses + 1;
            end if;
            if v_prev_vs = '1' and VGA_VS = '0' then
                v_vs_pulses := v_vs_pulses + 1;
            end if;

            -- Track exact horizontal/vertical position relative to sync pulses
            if v_prev_hs = '0' and VGA_HS = '1' then
                v_h := 752; -- H_VISIBLE + H_FRONT + H_SYNC
            else
                if v_h = 799 then
                    v_h := 0;
                    if v_v = 524 then
                        v_v := 0;
                    else
                        v_v := v_v + 1;
                    end if;
                else
                    v_h := v_h + 1;
                end if;
            end if;

            if v_prev_vs = '0' and VGA_VS = '1' then
                v_v := 492; -- V_VISIBLE + V_FRONT + V_SYNC
                v_in_frame1 := true;
            end if;

            v_prev_hs := VGA_HS;
            v_prev_vs := VGA_VS;

            if v_in_frame1 and v_v < 480 then
                -- Check cyan border at (94, 16)
                if v_h = 94 and v_v = 16 then
                    assert VGA_R = "0000" and VGA_G = "1100" and VGA_B = "1111"
                        report "Cyan border mismatch at (94, 16)" severity failure;
                    v_chk_border := true;
                end if;

                -- Check white drawn cell (0,0) at (100, 20)
                if v_h = 100 and v_v = 20 then
                    assert VGA_R = "1111" and VGA_G = "1111" and VGA_B = "1111"
                        report "White cell (0,0) mismatch at (100, 20)" severity failure;
                    v_chk_white := true;
                end if;

                -- Check black empty cell (0,1) interior at (120, 20)
                if v_h = 120 and v_v = 20 then
                    assert VGA_R = "0000" and VGA_G = "0000" and VGA_B = "0000"
                        report "Black cell (0,1) mismatch at (120, 20)" severity failure;
                    v_chk_black := true;
                end if;

                -- Check red cursor crosshair at (96+16, 16+16) = (112, 32)
                if v_h = 112 and v_v = 32 then
                    assert VGA_R = "1111" and VGA_G = "0010" and VGA_B = "0010"
                        report "Red cursor mismatch at (112, 32)" severity failure;
                    v_chk_cursor := true;
                end if;

                -- Check blanking region (h=700) outputs zero RGB
                if v_h = 700 and v_v = 20 then
                    assert VGA_R = "0000" and VGA_G = "0000" and VGA_B = "0000"
                        report "Blanking RGB non-zero at (700, 20)" severity failure;
                    v_chk_blank := true;
                end if;
            end if;

            exit when v_chk_border and v_chk_white and v_chk_black and v_chk_cursor and v_chk_blank;
        end loop;

        assert v_hs_pulses > 400 and v_vs_pulses >= 1
            report "Missing VGA sync pulses" severity failure;
        assert v_chk_border and v_chk_white and v_chk_black and v_chk_cursor and v_chk_blank
            report "Did not verify all VGA canvas regions" severity failure;

        report "PASS tb_vga_avalon: border, white cell, black cell, red cursor, sync & blanking verified!"
            severity note;
        sim_done <= true;
        wait;
    end process stim_proc;

end architecture sim;
