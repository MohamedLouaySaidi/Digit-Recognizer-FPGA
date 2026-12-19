library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ps2_mouse_avalon is
    generic (
        C_STARTUP_CYCLES : integer := 500000;  -- 10 ms @ 50 MHz
        C_INHIBIT_CYCLES : integer := 6000;    -- 120 us @ 50 MHz
        C_TIMEOUT_CYCLES : integer := 2500000  -- 50 ms @ 50 MHz
    );
    port (
        clk           : in    std_logic;
        reset_n       : in    std_logic;

        -- Avalon-MM 32-bit slave (readLatency = 1)
        avs_address   : in    std_logic_vector(1 downto 0);
        avs_write     : in    std_logic;
        avs_read      : in    std_logic;
        avs_writedata : in    std_logic_vector(31 downto 0);
        avs_readdata  : out   std_logic_vector(31 downto 0);

        -- Open-drain PS/2 conduit
        ps2_clk       : inout std_logic;
        ps2_dat       : inout std_logic
    );
end entity ps2_mouse_avalon;

architecture rtl of ps2_mouse_avalon is
    type state_t is (
        ST_STARTUP,
        ST_TX_INHIBIT,
        ST_TX_START_HOLD,
        ST_TX_BITS,
        ST_TX_ACK,
        ST_WAIT_ACK,
        ST_STREAM
    );

    -- 0xF4 (Enable Data Reporting) LSB-first + odd parity '0'
    constant C_F4_FRAME : std_logic_vector(8 downto 0) := "011110100";

    signal state       : state_t := ST_STARTUP;
    signal timer_cnt   : integer range 0 to 4000000 := 0;

    -- Open-drain output enables
    signal ps2_clk_oe  : std_logic := '0';
    signal ps2_dat_oe  : std_logic := '0';

    -- Synchronized and glitch-filtered PS/2 lines
    signal clk_s1, clk_s2 : std_logic := '1';
    signal dat_s1, dat_s2 : std_logic := '1';
    signal clk_hist       : std_logic_vector(7 downto 0) := (others => '1');
    signal dat_hist       : std_logic_vector(7 downto 0) := (others => '1');
    signal clk_filt       : std_logic := '1';
    signal clk_prev       : std_logic := '1';
    signal dat_filt       : std_logic := '1';
    signal clk_fall       : std_logic := '0';

    -- TX / RX bit state
    signal tx_idx      : integer range 0 to 10 := 0;
    signal rx_bit_cnt  : integer range 0 to 10 := 0;
    signal rx_shift    : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_parity   : std_logic := '0';
    signal last_rx     : std_logic_vector(7 downto 0) := (others => '0');

    -- Mouse packet assembly & Avalon registers
    signal pkt_idx     : integer range 0 to 2 := 0;
    signal pkt_b0      : std_logic_vector(7 downto 0) := (others => '0');
    signal pkt_b1      : std_logic_vector(7 downto 0) := (others => '0');
    signal buttons_reg : std_logic_vector(2 downto 0) := (others => '0');
    signal acc_dx      : signed(15 downto 0) := (others => '0');
    signal acc_dy      : signed(15 downto 0) := (others => '0');
    signal pkt_ready   : std_logic := '0';
    signal init_done   : std_logic := '0';
    signal err_flag    : std_logic := '0';

    signal avs_reg_q   : std_logic_vector(31 downto 0) := (others => '0');
begin

    ps2_clk <= '0' when ps2_clk_oe = '1' else 'Z';
    ps2_dat <= '0' when ps2_dat_oe = '1' else 'Z';

    process (clk, reset_n)
        variable v_rx_valid : boolean;
        variable v_rx_byte  : std_logic_vector(7 downto 0);
        variable v_parity   : std_logic;
        variable v_dx9      : signed(8 downto 0);
        variable v_dy9      : signed(8 downto 0);
        variable v_dx16     : signed(15 downto 0);
        variable v_dy16     : signed(15 downto 0);
        variable v_read_delta : boolean;
        variable v_pkt_done : boolean;
        variable v_state_code : std_logic_vector(3 downto 0);
    begin
        if reset_n = '0' then
            state       <= ST_STARTUP;
            timer_cnt   <= 0;
            ps2_clk_oe  <= '0';
            ps2_dat_oe  <= '0';
            clk_s1      <= '1';
            clk_s2      <= '1';
            dat_s1      <= '1';
            dat_s2      <= '1';
            clk_hist    <= (others => '1');
            dat_hist    <= (others => '1');
            clk_filt    <= '1';
            clk_prev    <= '1';
            dat_filt    <= '1';
            clk_fall    <= '0';
            tx_idx      <= 0;
            rx_bit_cnt  <= 0;
            rx_shift    <= (others => '0');
            rx_parity   <= '0';
            last_rx     <= (others => '0');
            pkt_idx     <= 0;
            pkt_b0      <= (others => '0');
            pkt_b1      <= (others => '0');
            buttons_reg <= (others => '0');
            acc_dx      <= (others => '0');
            acc_dy      <= (others => '0');
            pkt_ready   <= '0';
            init_done   <= '0';
            err_flag    <= '0';
            avs_reg_q   <= (others => '0');
        elsif rising_edge(clk) then
            -- 2-FF sync + 8-sample digital filter (to_X01 handles 'H' pull-ups in sim)
            clk_s1 <= to_X01(ps2_clk);
            clk_s2 <= clk_s1;
            dat_s1 <= to_X01(ps2_dat);
            dat_s2 <= dat_s1;

            clk_hist <= clk_hist(6 downto 0) & clk_s2;
            dat_hist <= dat_hist(6 downto 0) & dat_s2;

            clk_prev <= clk_filt;
            if clk_hist = "11111111" then
                clk_filt <= '1';
            elsif clk_hist = "00000000" then
                clk_filt <= '0';
            end if;

            if dat_hist = "11111111" then
                dat_filt <= '1';
            elsif dat_hist = "00000000" then
                dat_filt <= '0';
            end if;

            if clk_prev = '1' and clk_filt = '0' then
                clk_fall <= '1';
            else
                clk_fall <= '0';
            end if;

            v_rx_valid := false;
            v_rx_byte  := (others => '0');
            v_pkt_done := false;
            v_dx16     := (others => '0');
            v_dy16     := (others => '0');

            v_read_delta := (avs_read = '1' and avs_address = "01");

            -- Reusable PS/2 RX byte decoder active in ST_WAIT_ACK and ST_STREAM
            if (state = ST_WAIT_ACK or state = ST_STREAM) and clk_fall = '1' then
                if rx_bit_cnt = 0 then
                    if dat_filt = '0' then
                        rx_bit_cnt <= 1;
                    end if;
                elsif rx_bit_cnt >= 1 and rx_bit_cnt <= 8 then
                    rx_shift   <= dat_filt & rx_shift(7 downto 1);
                    rx_bit_cnt <= rx_bit_cnt + 1;
                elsif rx_bit_cnt = 9 then
                    rx_parity  <= dat_filt;
                    rx_bit_cnt <= 10;
                else
                    v_parity := rx_parity xor rx_shift(7) xor rx_shift(6) xor rx_shift(5)
                                xor rx_shift(4) xor rx_shift(3) xor rx_shift(2)
                                xor rx_shift(1) xor rx_shift(0);
                    if dat_filt = '1' and v_parity = '1' then
                        v_rx_valid := true;
                        v_rx_byte  := rx_shift;
                        last_rx    <= rx_shift;
                    else
                        err_flag <= '1';
                        pkt_idx  <= 0;
                    end if;
                    rx_bit_cnt <= 0;
                end if;
            end if;

            -- Main PS/2 mouse controller FSM
            case state is
                when ST_STARTUP =>
                    ps2_clk_oe <= '0';
                    ps2_dat_oe <= '0';
                    if timer_cnt >= C_STARTUP_CYCLES then
                        timer_cnt  <= 0;
                        ps2_clk_oe <= '1';
                        state      <= ST_TX_INHIBIT;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_TX_INHIBIT =>
                    ps2_clk_oe <= '1';
                    ps2_dat_oe <= '0';
                    if timer_cnt >= C_INHIBIT_CYCLES then
                        timer_cnt  <= 0;
                        ps2_dat_oe <= '1'; -- Start bit '0'
                        state      <= ST_TX_START_HOLD;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_TX_START_HOLD =>
                    ps2_dat_oe <= '1';
                    if timer_cnt >= 20 then
                        timer_cnt  <= 0;
                        ps2_clk_oe <= '0'; -- Release clock so mouse drives clock pulses
                        tx_idx     <= 0;
                        state      <= ST_TX_BITS;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_TX_BITS =>
                    if clk_fall = '1' then
                        timer_cnt <= 0;
                        if tx_idx < 9 then
                            ps2_dat_oe <= not C_F4_FRAME(tx_idx);
                            tx_idx     <= tx_idx + 1;
                        else
                            -- Release data line for Stop bit ('1')
                            ps2_dat_oe <= '0';
                            state      <= ST_TX_ACK;
                        end if;
                    elsif timer_cnt >= C_TIMEOUT_CYCLES then
                        ps2_clk_oe <= '0';
                        ps2_dat_oe <= '0';
                        err_flag   <= '1';
                        init_done  <= '0';
                        timer_cnt  <= 0;
                        rx_bit_cnt <= 0;
                        state      <= ST_STREAM;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_TX_ACK =>
                    if clk_fall = '1' then
                        timer_cnt  <= 0;
                        rx_bit_cnt <= 0;
                        if dat_filt /= '0' then
                            err_flag <= '1';
                        end if;
                        state <= ST_WAIT_ACK;
                    elsif timer_cnt >= C_TIMEOUT_CYCLES then
                        err_flag   <= '1';
                        init_done  <= '0';
                        timer_cnt  <= 0;
                        rx_bit_cnt <= 0;
                        state      <= ST_STREAM;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_WAIT_ACK =>
                    if v_rx_valid then
                        timer_cnt <= 0;
                        if v_rx_byte = X"FA" then
                            init_done <= '1';
                            pkt_idx   <= 0;
                            state     <= ST_STREAM;
                        end if;
                        -- Ignore BAT bytes (0xAA / 0x00) while waiting for 0xFA
                    elsif timer_cnt >= C_TIMEOUT_CYCLES then
                        err_flag   <= '1';
                        init_done  <= '0';
                        timer_cnt  <= 0;
                        pkt_idx    <= 0;
                        state      <= ST_STREAM;
                    else
                        timer_cnt <= timer_cnt + 1;
                    end if;

                when ST_STREAM =>
                    if v_rx_valid then
                        timer_cnt <= 0;
                        if pkt_idx = 0 then
                            if v_rx_byte(3) = '1' then
                                pkt_b0  <= v_rx_byte;
                                pkt_idx <= 1;
                            end if;
                        elsif pkt_idx = 1 then
                            pkt_b1  <= v_rx_byte;
                            pkt_idx <= 2;
                        else
                            v_dx9       := signed(pkt_b0(4) & pkt_b1);
                            v_dy9       := signed(pkt_b0(5) & v_rx_byte);
                            v_dx16      := resize(v_dx9, 16);
                            v_dy16      := resize(v_dy9, 16);
                            buttons_reg <= pkt_b0(2 downto 0);
                            v_pkt_done  := true;
                            pkt_idx     <= 0;
                        end if;
                    elsif pkt_idx /= 0 or rx_bit_cnt /= 0 then
                        if timer_cnt >= C_TIMEOUT_CYCLES then
                            pkt_idx    <= 0;
                            rx_bit_cnt <= 0;
                            timer_cnt  <= 0;
                        else
                            timer_cnt <= timer_cnt + 1;
                        end if;
                    else
                        timer_cnt <= 0;
                    end if;
            end case;

            -- Atomic delta accumulator update + Avalon-MM read-clear
            if v_read_delta and v_pkt_done then
                acc_dx    <= v_dx16;
                acc_dy    <= v_dy16;
                pkt_ready <= '1';
            elsif v_read_delta then
                acc_dx    <= (others => '0');
                acc_dy    <= (others => '0');
                pkt_ready <= '0';
            elsif v_pkt_done then
                acc_dx    <= acc_dx + v_dx16;
                acc_dy    <= acc_dy + v_dy16;
                pkt_ready <= '1';
            end if;

            -- Avalon-MM control writes (0x02 CTRL)
            if avs_write = '1' and avs_address = "10" then
                if avs_writedata(1) = '1' then
                    err_flag <= '0';
                end if;
                if avs_writedata(0) = '1' then
                    init_done  <= '0';
                    err_flag   <= '0';
                    pkt_idx    <= 0;
                    rx_bit_cnt <= 0;
                    acc_dx     <= (others => '0');
                    acc_dy     <= (others => '0');
                    pkt_ready  <= '0';
                    timer_cnt  <= 0;
                    ps2_clk_oe <= '1';
                    ps2_dat_oe <= '0';
                    state      <= ST_TX_INHIBIT;
                end if;
            end if;

            -- Avalon-MM register readback (readLatency = 1)
            case state is
                when ST_STARTUP       => v_state_code := X"0";
                when ST_TX_INHIBIT    => v_state_code := X"1";
                when ST_TX_START_HOLD => v_state_code := X"2";
                when ST_TX_BITS       => v_state_code := X"3";
                when ST_TX_ACK        => v_state_code := X"4";
                when ST_WAIT_ACK      => v_state_code := X"5";
                when ST_STREAM        => v_state_code := X"6";
            end case;

            case avs_address is
                when "00" =>
                    avs_reg_q <= X"000" & v_state_code & last_rx
                                 & "00" & err_flag & buttons_reg & init_done & pkt_ready;
                when "01" =>
                    avs_reg_q <= std_logic_vector(acc_dy) & std_logic_vector(acc_dx);
                when others =>
                    avs_reg_q <= (others => '0');
            end case;
        end if;
    end process;

    avs_readdata <= avs_reg_q;

end architecture rtl;
