library ieee;
use ieee.std_logic_1164.all;

entity de1_digit_top is
    port (
        CLOCK_50  : in    std_logic;
        KEY       : in    std_logic_vector(3 downto 0);
        SW        : in    std_logic_vector(9 downto 0);
        LEDR      : out   std_logic_vector(9 downto 0);
        LEDG      : out   std_logic_vector(7 downto 0);
        HEX0      : out   std_logic_vector(6 downto 0);

        SRAM_ADDR : out   std_logic_vector(17 downto 0);
        SRAM_DQ   : inout std_logic_vector(15 downto 0);
        SRAM_WE_N : out   std_logic;
        SRAM_OE_N : out   std_logic;
        SRAM_UB_N : out   std_logic;
        SRAM_LB_N : out   std_logic;
        SRAM_CE_N : out   std_logic;

        VGA_R     : out   std_logic_vector(3 downto 0);
        VGA_G     : out   std_logic_vector(3 downto 0);
        VGA_B     : out   std_logic_vector(3 downto 0);
        VGA_HS    : out   std_logic;
        VGA_VS    : out   std_logic;

        PS2_CLK   : inout std_logic;
        PS2_DAT   : inout std_logic
    );
end entity de1_digit_top;

architecture rtl of de1_digit_top is
    signal pll_areset  : std_logic;
    signal pll_inclk   : std_logic_vector(1 downto 0);
    signal pll_clk_out : std_logic_vector(5 downto 0);
    signal clk_25      : std_logic;

    component altpll is
        generic (
            clk0_divide_by         : natural := 1;
            clk0_duty_cycle        : natural := 50;
            clk0_multiply_by       : natural := 1;
            clk0_phase_shift       : string  := "0";
            compensate_clock       : string  := "CLK0";
            inclk0_input_frequency : natural := 20000;
            intended_device_family : string  := "Cyclone II";
            lpm_type               : string  := "altpll";
            operation_mode         : string  := "NORMAL";
            pll_type               : string  := "AUTO";
            port_areset            : string  := "PORT_USED";
            port_inclk0            : string  := "PORT_USED";
            port_inclk1            : string  := "PORT_UNUSED";
            port_clk0              : string  := "PORT_USED";
            port_clk1              : string  := "PORT_UNUSED";
            port_clk2              : string  := "PORT_UNUSED";
            port_clk3              : string  := "PORT_UNUSED";
            port_clk4              : string  := "PORT_UNUSED";
            port_clk5              : string  := "PORT_UNUSED";
            port_locked            : string  := "PORT_UNUSED";
            width_clock            : natural := 6
        );
        port (
            areset : in  std_logic := '0';
            inclk  : in  std_logic_vector(1 downto 0) := (others => '0');
            clk    : out std_logic_vector(5 downto 0);
            locked : out std_logic
        );
    end component altpll;

    component nios_system is
        port (
            clk_clk         : in    std_logic                     := 'X';
            clk_25_clk      : in    std_logic                     := 'X';
            reset_reset_n   : in    std_logic                     := 'X';
            sram_addr       : out   std_logic_vector(17 downto 0);
            sram_dq         : inout std_logic_vector(15 downto 0) := (others => 'X');
            sram_we_n       : out   std_logic;
            sram_oe_n       : out   std_logic;
            sram_ub_n       : out   std_logic;
            sram_lb_n       : out   std_logic;
            sram_ce_n       : out   std_logic;
            keys_export     : in    std_logic_vector(2 downto 0)  := (others => 'X');
            switches_export : in    std_logic_vector(9 downto 0)  := (others => 'X');
            ledr_export     : out   std_logic_vector(9 downto 0);
            hex0_export     : out   std_logic_vector(6 downto 0);
            pwm_out_export  : out   std_logic;
            vga_hs          : out   std_logic;
            vga_vs          : out   std_logic;
            vga_r           : out   std_logic_vector(3 downto 0);
            vga_g           : out   std_logic_vector(3 downto 0);
            vga_b           : out   std_logic_vector(3 downto 0);
            ps2_clk         : inout std_logic                     := 'X';
            ps2_dat         : inout std_logic                     := 'X'
        );
    end component nios_system;
begin

    pll_areset <= not KEY(0);
    pll_inclk  <= '0' & CLOCK_50;
    clk_25     <= pll_clk_out(0);

    -- Cyclone II PLL: 50 MHz -> 25 MHz VGA pixel clock
    u_pll : component altpll
        generic map (
            clk0_divide_by         => 2,
            clk0_duty_cycle        => 50,
            clk0_multiply_by       => 1,
            clk0_phase_shift       => "0",
            compensate_clock       => "CLK0",
            inclk0_input_frequency => 20000,
            intended_device_family => "Cyclone II",
            lpm_type               => "altpll",
            operation_mode         => "NORMAL",
            pll_type               => "AUTO",
            port_areset            => "PORT_USED",
            port_inclk0            => "PORT_USED",
            port_inclk1            => "PORT_UNUSED",
            port_clk0              => "PORT_USED",
            port_clk1              => "PORT_UNUSED",
            port_clk2              => "PORT_UNUSED",
            port_clk3              => "PORT_UNUSED",
            port_clk4              => "PORT_UNUSED",
            port_clk5              => "PORT_UNUSED",
            port_locked            => "PORT_UNUSED",
            width_clock            => 6
        )
        port map (
            areset => pll_areset,
            inclk  => pll_inclk,
            clk    => pll_clk_out,
            locked => open
        );

    u0 : component nios_system
        port map (
            clk_clk         => CLOCK_50,
            clk_25_clk      => clk_25,
            reset_reset_n   => KEY(0),
            sram_addr       => SRAM_ADDR,
            sram_dq         => SRAM_DQ,
            sram_we_n       => SRAM_WE_N,
            sram_oe_n       => SRAM_OE_N,
            sram_ub_n       => SRAM_UB_N,
            sram_lb_n       => SRAM_LB_N,
            sram_ce_n       => SRAM_CE_N,
            keys_export     => KEY(3 downto 1),
            switches_export => SW,
            ledr_export     => LEDR,
            hex0_export     => HEX0,
            pwm_out_export  => LEDG(0),
            vga_hs          => VGA_HS,
            vga_vs          => VGA_VS,
            vga_r           => VGA_R,
            vga_g           => VGA_G,
            vga_b           => VGA_B,
            ps2_clk         => PS2_CLK,
            ps2_dat         => PS2_DAT
        );

    LEDG(7 downto 1) <= (others => '0');

end architecture rtl;
