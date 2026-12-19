library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library altera_mf;
use altera_mf.altera_mf_components.all;

entity vga_avalon is
    port (
        -- 50 MHz Avalon-MM clock and active-low reset
        clk           : in  std_logic;
        reset_n       : in  std_logic;

        -- 25 MHz VGA pixel clock
        pix_clk       : in  std_logic;

        -- Avalon-MM 32-bit slave (readLatency = 1)
        avs_address   : in  std_logic_vector(5 downto 0);
        avs_write     : in  std_logic;
        avs_read      : in  std_logic;
        avs_writedata : in  std_logic_vector(31 downto 0);
        avs_readdata  : out std_logic_vector(31 downto 0);

        -- VGA outputs
        VGA_HS        : out std_logic;
        VGA_VS        : out std_logic;
        VGA_R         : out std_logic_vector(3 downto 0);
        VGA_G         : out std_logic_vector(3 downto 0);
        VGA_B         : out std_logic_vector(3 downto 0)
    );
end entity vga_avalon;

architecture rtl of vga_avalon is
    -- 640x480 @ 60 Hz timing (25 MHz)
    constant H_VISIBLE : integer := 640;
    constant H_FRONT   : integer := 16;
    constant H_SYNC    : integer := 96;
    constant H_BACK    : integer := 48;
    constant H_TOTAL   : integer := 800;

    constant V_VISIBLE : integer := 480;
    constant V_FRONT   : integer := 10;
    constant V_SYNC    : integer := 2;
    constant V_BACK    : integer := 33;
    constant V_TOTAL   : integer := 525;

    -- 28x28 canvas scaled 16x (448x448) centered in 640x480
    constant C_CANVAS_X0 : integer := 96;
    constant C_CANVAS_Y0 : integer := 16;
    constant C_CANVAS_W  : integer := 448;
    constant C_CANVAS_H  : integer := 448;

    -- 50 MHz Avalon registers
    signal reg_r       : std_logic_vector(3 downto 0) := (others => '0');
    signal reg_g       : std_logic_vector(3 downto 0) := (others => '0');
    signal reg_b       : std_logic_vector(3 downto 0) := (others => '0');
    signal reg_mode    : std_logic_vector(1 downto 0) := "11";
    signal reg_cur_x   : std_logic_vector(8 downto 0) := std_logic_vector(to_unsigned(224, 9));
    signal reg_cur_y   : std_logic_vector(8 downto 0) := std_logic_vector(to_unsigned(224, 9));
    signal reg_cur_ctl : std_logic_vector(2 downto 0) := "101"; -- bit0: cursor_en, bit1: erase, bit2: grid_en
    signal avs_reg_q   : std_logic_vector(31 downto 0) := (others => '0');
    signal addr_int    : integer range 0 to 63;

    -- Dual-clock canvas RAM signals
    signal canvas_we    : std_logic;
    signal canvas_waddr : std_logic_vector(4 downto 0);
    signal canvas_raddr : std_logic_vector(4 downto 0);
    signal canvas_row_q : std_logic_vector(31 downto 0);

    -- CDC into pix_clk (2-FF synchronizers)
    signal r_s1, r_s2             : std_logic_vector(3 downto 0) := (others => '0');
    signal g_s1, g_s2             : std_logic_vector(3 downto 0) := (others => '0');
    signal b_s1, b_s2             : std_logic_vector(3 downto 0) := (others => '0');
    signal mode_s1, mode_s2       : std_logic_vector(1 downto 0) := "11";
    signal cur_x_s1, cur_x_s2     : std_logic_vector(8 downto 0) := std_logic_vector(to_unsigned(224, 9));
    signal cur_y_s1, cur_y_s2     : std_logic_vector(8 downto 0) := std_logic_vector(to_unsigned(224, 9));
    signal cur_ctl_s1, cur_ctl_s2 : std_logic_vector(2 downto 0) := "101";

    -- CDC vblank back to clk
    signal vblank_pix             : std_logic := '0';
    signal vblank_s1, vblank_s2   : std_logic := '0';

    -- 25 MHz VGA counters and Stage-0 combinational decode
    signal h_cnt        : integer range 0 to H_TOTAL - 1 := 0;
    signal v_cnt        : integer range 0 to V_TOTAL - 1 := 0;
    signal video_on_c   : std_logic;
    signal hs_c         : std_logic;
    signal vs_c         : std_logic;
    signal in_canvas_c  : std_logic;
    signal in_border_c  : std_logic;
    signal cell_r_c     : integer range 0 to 27;
    signal cell_c_c     : integer range 0 to 27;
    signal sub_x_c      : integer range 0 to 15;
    signal sub_y_c      : integer range 0 to 15;

    -- Stage-1 pipeline aligned with synchronous canvas_row_q
    signal x_d1         : integer range 0 to H_TOTAL - 1 := 0;
    signal y_d1         : integer range 0 to V_TOTAL - 1 := 0;
    signal video_on_d1  : std_logic := '0';
    signal hs_d1        : std_logic := '1';
    signal vs_d1        : std_logic := '1';
    signal in_canvas_d1 : std_logic := '0';
    signal in_border_d1 : std_logic := '0';
    signal cell_c_d1    : integer range 0 to 27 := 0;
    signal sub_x_d1     : integer range 0 to 15 := 0;
    signal sub_y_d1     : integer range 0 to 15 := 0;

    -- Stage-1 combinational pixel color
    signal pix_r        : std_logic_vector(3 downto 0);
    signal pix_g        : std_logic_vector(3 downto 0);
    signal pix_b        : std_logic_vector(3 downto 0);
begin

    addr_int <= to_integer(unsigned(avs_address));

    canvas_we <= '1' when (avs_write = '1' and addr_int >= 16 and addr_int <= 43) else '0';
    canvas_waddr <= std_logic_vector(to_unsigned(addr_int - 16, 5))
                    when (addr_int >= 16 and addr_int <= 43) else (others => '0');

    -- Dual-clock M4K RAM: Port A written by 50 MHz Avalon, Port B read by 25 MHz VGA
    u_canvas_ram : altsyncram
        generic map (
            address_aclr_b                     => "NONE",
            address_reg_b                      => "CLOCK1",
            clock_enable_input_a               => "BYPASS",
            clock_enable_input_b               => "BYPASS",
            clock_enable_output_b              => "BYPASS",
            intended_device_family             => "Cyclone II",
            lpm_type                           => "altsyncram",
            numwords_a                         => 32,
            numwords_b                         => 32,
            operation_mode                     => "DUAL_PORT",
            outdata_aclr_b                     => "NONE",
            outdata_reg_b                      => "UNREGISTERED",
            power_up_uninitialized             => "FALSE",
            ram_block_type                     => "M4K",
            read_during_write_mode_mixed_ports => "DONT_CARE",
            widthad_a                          => 5,
            widthad_b                          => 5,
            width_a                            => 32,
            width_b                            => 32,
            width_byteena_a                    => 1
        )
        port map (
            clock0    => clk,
            wren_a    => canvas_we,
            address_a => canvas_waddr,
            data_a    => avs_writedata,
            clock1    => pix_clk,
            address_b => canvas_raddr,
            q_b       => canvas_row_q
        );

    ----------------------------------------------------------------------
    -- 50 MHz Avalon-MM register writes, reads (readLatency = 1), and vblank CDC
    ----------------------------------------------------------------------
    process (clk, reset_n)
    begin
        if reset_n = '0' then
            reg_r       <= (others => '0');
            reg_g       <= (others => '0');
            reg_b       <= (others => '0');
            reg_mode    <= "11";
            reg_cur_x   <= std_logic_vector(to_unsigned(224, 9));
            reg_cur_y   <= std_logic_vector(to_unsigned(224, 9));
            reg_cur_ctl <= "101";
            avs_reg_q   <= (others => '0');
            vblank_s1   <= '0';
            vblank_s2   <= '0';
        elsif rising_edge(clk) then
            vblank_s1 <= vblank_pix;
            vblank_s2 <= vblank_s1;

            if avs_write = '1' then
                case addr_int is
                    when 0 => reg_r       <= avs_writedata(3 downto 0);
                    when 1 => reg_g       <= avs_writedata(3 downto 0);
                    when 2 => reg_b       <= avs_writedata(3 downto 0);
                    when 3 => reg_mode    <= avs_writedata(1 downto 0);
                    when 5 => reg_cur_x   <= avs_writedata(8 downto 0);
                    when 6 => reg_cur_y   <= avs_writedata(8 downto 0);
                    when 7 => reg_cur_ctl <= avs_writedata(2 downto 0);
                    when others => null;
                end case;
            end if;

            case addr_int is
                when 0 => avs_reg_q <= (31 downto 4 => '0') & reg_r;
                when 1 => avs_reg_q <= (31 downto 4 => '0') & reg_g;
                when 2 => avs_reg_q <= (31 downto 4 => '0') & reg_b;
                when 3 => avs_reg_q <= (31 downto 2 => '0') & reg_mode;
                when 4 => avs_reg_q <= (31 downto 1 => '0') & vblank_s2;
                when 5 => avs_reg_q <= (31 downto 9 => '0') & reg_cur_x;
                when 6 => avs_reg_q <= (31 downto 9 => '0') & reg_cur_y;
                when 7 => avs_reg_q <= (31 downto 3 => '0') & reg_cur_ctl;
                when others => avs_reg_q <= (others => '0');
            end case;
        end if;
    end process;

    avs_readdata <= avs_reg_q;

    ----------------------------------------------------------------------
    -- 25 MHz VGA counters and Stage-0 address decode
    ----------------------------------------------------------------------
    process (pix_clk, reset_n)
    begin
        if reset_n = '0' then
            h_cnt      <= 0;
            v_cnt      <= 0;
            r_s1       <= (others => '0'); r_s2 <= (others => '0');
            g_s1       <= (others => '0'); g_s2 <= (others => '0');
            b_s1       <= (others => '0'); b_s2 <= (others => '0');
            mode_s1    <= "11"; mode_s2 <= "11";
            cur_x_s1   <= std_logic_vector(to_unsigned(224, 9));
            cur_x_s2   <= std_logic_vector(to_unsigned(224, 9));
            cur_y_s1   <= std_logic_vector(to_unsigned(224, 9));
            cur_y_s2   <= std_logic_vector(to_unsigned(224, 9));
            cur_ctl_s1 <= "101"; cur_ctl_s2 <= "101";
        elsif rising_edge(pix_clk) then
            r_s1 <= reg_r;       r_s2 <= r_s1;
            g_s1 <= reg_g;       g_s2 <= g_s1;
            b_s1 <= reg_b;       b_s2 <= b_s1;
            mode_s1 <= reg_mode; mode_s2 <= mode_s1;
            cur_x_s1 <= reg_cur_x; cur_x_s2 <= cur_x_s1;
            cur_y_s1 <= reg_cur_y; cur_y_s2 <= cur_y_s1;
            cur_ctl_s1 <= reg_cur_ctl; cur_ctl_s2 <= cur_ctl_s1;

            if h_cnt = H_TOTAL - 1 then
                h_cnt <= 0;
                if v_cnt = V_TOTAL - 1 then
                    v_cnt <= 0;
                else
                    v_cnt <= v_cnt + 1;
                end if;
            else
                h_cnt <= h_cnt + 1;
            end if;
        end if;
    end process;

    vblank_pix <= '1' when v_cnt >= V_VISIBLE else '0';

    video_on_c <= '1' when (h_cnt < H_VISIBLE and v_cnt < V_VISIBLE) else '0';
    hs_c <= '0' when (h_cnt >= H_VISIBLE + H_FRONT and
                      h_cnt <  H_VISIBLE + H_FRONT + H_SYNC) else '1';
    vs_c <= '0' when (v_cnt >= V_VISIBLE + V_FRONT and
                      v_cnt <  V_VISIBLE + V_FRONT + V_SYNC) else '1';

    in_canvas_c <= '1' when (h_cnt >= C_CANVAS_X0 and h_cnt < C_CANVAS_X0 + C_CANVAS_W and
                             v_cnt >= C_CANVAS_Y0 and v_cnt < C_CANVAS_Y0 + C_CANVAS_H) else '0';

    in_border_c <= '1' when (in_canvas_c = '0' and
                             h_cnt >= C_CANVAS_X0 - 2 and h_cnt < C_CANVAS_X0 + C_CANVAS_W + 2 and
                             v_cnt >= C_CANVAS_Y0 - 2 and v_cnt < C_CANVAS_Y0 + C_CANVAS_H + 2) else '0';

    process (h_cnt, v_cnt)
        variable v_rx : integer range 0 to C_CANVAS_W - 1;
        variable v_ry : integer range 0 to C_CANVAS_H - 1;
    begin
        if h_cnt >= C_CANVAS_X0 and h_cnt < C_CANVAS_X0 + C_CANVAS_W and
           v_cnt >= C_CANVAS_Y0 and v_cnt < C_CANVAS_Y0 + C_CANVAS_H then
            v_rx := h_cnt - C_CANVAS_X0;
            v_ry := v_cnt - C_CANVAS_Y0;
            cell_c_c <= v_rx / 16;
            cell_r_c <= v_ry / 16;
            sub_x_c  <= v_rx mod 16;
            sub_y_c  <= v_ry mod 16;
        else
            cell_c_c <= 0;
            cell_r_c <= 0;
            sub_x_c  <= 0;
            sub_y_c  <= 0;
        end if;
    end process;

    canvas_raddr <= std_logic_vector(to_unsigned(cell_r_c, 5));

    -- Stage-1 pipeline + Stage-2 registered VGA outputs
    process (pix_clk, reset_n)
    begin
        if reset_n = '0' then
            x_d1         <= 0;
            y_d1         <= 0;
            video_on_d1  <= '0';
            hs_d1        <= '1';
            vs_d1        <= '1';
            in_canvas_d1 <= '0';
            in_border_d1 <= '0';
            cell_c_d1    <= 0;
            sub_x_d1     <= 0;
            sub_y_d1     <= 0;
            VGA_HS       <= '1';
            VGA_VS       <= '1';
            VGA_R        <= (others => '0');
            VGA_G        <= (others => '0');
            VGA_B        <= (others => '0');
        elsif rising_edge(pix_clk) then
            x_d1         <= h_cnt;
            y_d1         <= v_cnt;
            video_on_d1  <= video_on_c;
            hs_d1        <= hs_c;
            vs_d1        <= vs_c;
            in_canvas_d1 <= in_canvas_c;
            in_border_d1 <= in_border_c;
            cell_c_d1    <= cell_c_c;
            sub_x_d1     <= sub_x_c;
            sub_y_d1     <= sub_y_c;

            VGA_HS <= hs_d1;
            VGA_VS <= vs_d1;
            if video_on_d1 = '1' then
                VGA_R <= pix_r;
                VGA_G <= pix_g;
                VGA_B <= pix_b;
            else
                VGA_R <= (others => '0');
                VGA_G <= (others => '0');
                VGA_B <= (others => '0');
            end if;
        end if;
    end process;

    ----------------------------------------------------------------------
    -- Stage-1 pixel color generation
    ----------------------------------------------------------------------
    process (mode_s2, r_s2, g_s2, b_s2, x_d1, y_d1, in_canvas_d1, in_border_d1,
             cell_c_d1, sub_x_d1, sub_y_d1, canvas_row_q, cur_x_s2, cur_y_s2, cur_ctl_s2)
        variable v_bar : integer;
        variable v_cx  : integer;
        variable v_cy  : integer;
        variable v_on_cursor : boolean;
    begin
        pix_r <= r_s2;
        pix_g <= g_s2;
        pix_b <= b_s2;

        case mode_s2 is
            when "00" =>
                null; -- solid color

            when "01" =>
                v_bar := x_d1 / 80;
                case v_bar is
                    when 0 => pix_r <= "1111"; pix_g <= "0000"; pix_b <= "0000";
                    when 1 => pix_r <= "0000"; pix_g <= "1111"; pix_b <= "0000";
                    when 2 => pix_r <= "0000"; pix_g <= "0000"; pix_b <= "1111";
                    when 3 => pix_r <= "1111"; pix_g <= "1111"; pix_b <= "0000";
                    when 4 => pix_r <= "1111"; pix_g <= "0000"; pix_b <= "1111";
                    when 5 => pix_r <= "0000"; pix_g <= "1111"; pix_b <= "1111";
                    when 6 => pix_r <= "1111"; pix_g <= "1111"; pix_b <= "1111";
                    when others => pix_r <= "0000"; pix_g <= "0000"; pix_b <= "0000";
                end case;

            when "10" =>
                if ((x_d1 / 16) mod 2) /= ((y_d1 / 16) mod 2) then
                    pix_r <= r_s2; pix_g <= g_s2; pix_b <= b_s2;
                else
                    pix_r <= "0000"; pix_g <= "0000"; pix_b <= "0000";
                end if;

            when others =>
                -- Mode "11": 28x28 binary canvas + border + hardware crosshair cursor
                v_cx := C_CANVAS_X0 + to_integer(unsigned(cur_x_s2));
                v_cy := C_CANVAS_Y0 + to_integer(unsigned(cur_y_s2));
                v_on_cursor := (cur_ctl_s2(0) = '1') and (
                    (x_d1 = v_cx and y_d1 >= v_cy - 4 and y_d1 <= v_cy + 4) or
                    (y_d1 = v_cy and x_d1 >= v_cx - 4 and x_d1 <= v_cx + 4)
                );

                if v_on_cursor then
                    if cur_ctl_s2(1) = '1' then
                        -- Amber crosshair when erasing
                        pix_r <= "1111"; pix_g <= "1100"; pix_b <= "0000";
                    else
                        -- Bright red crosshair when drawing
                        pix_r <= "1111"; pix_g <= "0010"; pix_b <= "0010";
                    end if;
                elsif in_canvas_d1 = '1' then
                    if canvas_row_q(cell_c_d1) = '1' then
                        pix_r <= "1111"; pix_g <= "1111"; pix_b <= "1111";
                    elsif cur_ctl_s2(2) = '1' and (sub_x_d1 = 0 or sub_y_d1 = 0) then
                        pix_r <= "0010"; pix_g <= "0010"; pix_b <= "0010";
                    else
                        pix_r <= "0000"; pix_g <= "0000"; pix_b <= "0000";
                    end if;
                elsif in_border_d1 = '1' then
                    pix_r <= "0000"; pix_g <= "1100"; pix_b <= "1111";
                else
                    pix_r <= "0001"; pix_g <= "0001"; pix_b <= "0010";
                end if;
        end case;
    end process;

end architecture rtl;
