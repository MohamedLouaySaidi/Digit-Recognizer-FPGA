library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ps2_mouse is
end entity tb_ps2_mouse;

architecture sim of tb_ps2_mouse is
    constant C_CLK_PERIOD  : time := 20 ns;    -- 50 MHz
    constant C_PS2_HALF_T  : time := 4000 ns;  -- 125 kHz fast sim PS/2 clock (400 cycles/period, well above 8-tap filter)

    signal clk           : std_logic := '0';
    signal reset_n       : std_logic := '0';
    signal avs_address   : std_logic_vector(1 downto 0) := (others => '0');
    signal avs_write     : std_logic := '0';
    signal avs_read      : std_logic := '0';
    signal avs_writedata : std_logic_vector(31 downto 0) := (others => '0');
    signal avs_readdata  : std_logic_vector(31 downto 0);

    signal ps2_clk       : std_logic;
    signal ps2_dat       : std_logic;
    signal dev_clk_oe    : std_logic := '0';
    signal dev_dat_oe    : std_logic := '0';
    signal sim_done      : boolean := false;
begin

    -- Weak pull-ups on open-drain PS/2 bus
    ps2_clk <= '0' when dev_clk_oe = '1' else 'H';
    ps2_dat <= '0' when dev_dat_oe = '1' else 'H';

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

    dut : entity work.ps2_mouse_avalon
        generic map (
            C_STARTUP_CYCLES => 50,
            C_INHIBIT_CYCLES => 100,
            C_TIMEOUT_CYCLES => 50000
        )
        port map (
            clk           => clk,
            reset_n       => reset_n,
            avs_address   => avs_address,
            avs_write     => avs_write,
            avs_read      => avs_read,
            avs_writedata => avs_writedata,
            avs_readdata  => avs_readdata,
            ps2_clk       => ps2_clk,
            ps2_dat       => ps2_dat
        );

    -- Simulated PS/2 mouse device + Avalon-MM host checker
    main_proc : process
        procedure avalon_read(
            constant c_addr : in  integer;
            variable v_data : out std_logic_vector(31 downto 0)
        ) is
        begin
            wait until rising_edge(clk);
            avs_address <= std_logic_vector(to_unsigned(c_addr, 2));
            avs_read    <= '1';
            wait until rising_edge(clk);
            avs_read    <= '0';
            wait for 1 ns;
            v_data := avs_readdata;
        end procedure avalon_read;

        procedure mouse_send_byte(constant c_byte : in std_logic_vector(7 downto 0)) is
            variable v_par : std_logic := '1';
            variable v_bit : std_logic;
        begin
            for i in 0 to 7 loop
                v_par := v_par xor c_byte(i);
            end loop;

            -- 11-bit frame: Start(0), D0..D7, OddParity, Stop(1)
            for b in 0 to 10 loop
                if b = 0 then
                    v_bit := '0';
                elsif b <= 8 then
                    v_bit := c_byte(b - 1);
                elsif b = 9 then
                    v_bit := v_par;
                else
                    v_bit := '1';
                end if;
                dev_dat_oe <= not v_bit;
                wait for C_PS2_HALF_T;
                dev_clk_oe <= '1';
                wait for C_PS2_HALF_T;
                dev_clk_oe <= '0';
            end loop;
            dev_dat_oe <= '0';
            wait for 2 * C_PS2_HALF_T;
        end procedure mouse_send_byte;

        variable v_rx_host : std_logic_vector(8 downto 0);
        variable v_rd      : std_logic_vector(31 downto 0);
        variable v_dx      : integer;
        variable v_dy      : integer;
    begin
        reset_n <= '0';
        wait for 5 * C_CLK_PERIOD;
        wait until rising_edge(clk);
        reset_n <= '1';

        -- Wait for host RTS: ps2_clk pulled low then released while ps2_dat is low
        wait until to_X01(ps2_clk) = '0';
        wait until to_X01(ps2_clk) = '1';
        assert to_X01(ps2_dat) = '0'
            report "Expected host start bit on ps2_dat after clock release"
            severity failure;
        wait for C_PS2_HALF_T;

        -- Clock 9 bits (D0..D7 + parity) + Stop(1) from host
        for b in 0 to 9 loop
            dev_clk_oe <= '1';
            wait for C_PS2_HALF_T;
            dev_clk_oe <= '0';
            wait for C_PS2_HALF_T;
            if b < 9 then
                v_rx_host(b) := to_X01(ps2_dat);
            else
                assert to_X01(ps2_dat) = '1'
                    report "Expected host stop bit = 1"
                    severity failure;
            end if;
        end loop;

        assert v_rx_host(7 downto 0) = X"F4" and v_rx_host(8) = '0'
            report "Expected host TX byte 0xF4 with odd parity 0"
            severity failure;

        -- Mouse drives ACK bit = 0 for pulse 11
        dev_dat_oe <= '1';
        wait for C_PS2_HALF_T;
        dev_clk_oe <= '1';
        wait for C_PS2_HALF_T;
        dev_clk_oe <= '0';
        dev_dat_oe <= '0';
        wait for 2 * C_PS2_HALF_T;

        -- Mouse sends 0xFA ACK byte
        mouse_send_byte(X"FA");

        avalon_read(0, v_rd);
        assert v_rd(1) = '1' and v_rd(5) = '0'
            report "Expected init_done=1 and err_flag=0 after 0xFA"
            severity failure;

        -- Send two 3-byte packets before reading DELTA:
        -- Packet 1: left=1, x_sign=0, y_sign=1, dx=+10 (0x0A), dy=-5 (0xFB)
        mouse_send_byte(X"29");
        mouse_send_byte(X"0A");
        mouse_send_byte(X"FB");

        -- Packet 2: left=1, x_sign=1, y_sign=0, dx=-3 (0xFD), dy=+2 (0x02)
        mouse_send_byte(X"19");
        mouse_send_byte(X"FD");
        mouse_send_byte(X"02");

        -- Check STATUS (pkt_ready=1, init_done=1, left=1)
        avalon_read(0, v_rd);
        assert v_rd(0) = '1' and v_rd(1) = '1' and v_rd(4 downto 2) = "001"
            report "STATUS mismatch after 2 mouse packets"
            severity failure;

        -- Read DELTA -> expect dx = +7, dy = -3
        avalon_read(1, v_rd);
        v_dx := to_integer(signed(v_rd(15 downto 0)));
        v_dy := to_integer(signed(v_rd(31 downto 16)));
        assert v_dx = 7 and v_dy = -3
            report "Accumulated DELTA mismatch: got dx=" & integer'image(v_dx)
                & " dy=" & integer'image(v_dy)
            severity failure;

        -- Verify atomic clear on DELTA read
        avalon_read(0, v_rd);
        assert v_rd(0) = '0'
            report "Expected pkt_ready=0 after reading DELTA"
            severity failure;
        avalon_read(1, v_rd);
        assert v_rd = X"00000000"
            report "Expected DELTA=0 after atomic clear"
            severity failure;

        report "PASS tb_ps2_mouse: 0xF4 init, 0xFA ACK, 2-packet accumulation (+7,-3), and atomic clear verified!"
            severity note;
        sim_done <= true;
        wait;
    end process main_proc;

end architecture sim;
