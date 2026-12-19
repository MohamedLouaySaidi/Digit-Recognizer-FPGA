library ieee;
use ieee.std_logic_1164.all;

entity de1_sram_avalon is
    port (
        clk             : in    std_logic;
        reset_n         : in    std_logic;

        -- Avalon-MM 16-bit slave (256K x 16 = 512 KB)
        avs_address     : in    std_logic_vector(17 downto 0);
        avs_byteenable  : in    std_logic_vector(1 downto 0);
        avs_read        : in    std_logic;
        avs_write       : in    std_logic;
        avs_writedata   : in    std_logic_vector(15 downto 0);
        avs_readdata    : out   std_logic_vector(15 downto 0);
        avs_waitrequest : out   std_logic;

        -- DE1 external async SRAM conduit (IS61LV25616AL, 10 ns)
        sram_addr       : out   std_logic_vector(17 downto 0);
        sram_dq         : inout std_logic_vector(15 downto 0);
        sram_we_n       : out   std_logic;
        sram_oe_n       : out   std_logic;
        sram_ub_n       : out   std_logic;
        sram_lb_n       : out   std_logic;
        sram_ce_n       : out   std_logic
    );
end entity de1_sram_avalon;

architecture rtl of de1_sram_avalon is
    type state_t is (
        ST_IDLE,
        ST_READ_WAIT1,
        ST_READ_WAIT2,
        ST_READ_DONE,
        ST_WRITE_SETUP,
        ST_WRITE_PULSE,
        ST_WRITE_HOLD,
        ST_WRITE_DONE
    );

    signal state     : state_t := ST_IDLE;
    signal addr_reg  : std_logic_vector(17 downto 0) := (others => '0');
    signal wdata_reg : std_logic_vector(15 downto 0) := (others => '0');
    signal rdata_reg : std_logic_vector(15 downto 0) := (others => '0');
    signal we_n_reg  : std_logic := '1';
    signal oe_n_reg  : std_logic := '1';
    signal ub_n_reg  : std_logic := '1';
    signal lb_n_reg  : std_logic := '1';
    signal ce_n_reg  : std_logic := '1';
    signal dq_oe_reg : std_logic := '0';
begin

    process (clk, reset_n)
    begin
        if reset_n = '0' then
            state     <= ST_IDLE;
            addr_reg  <= (others => '0');
            wdata_reg <= (others => '0');
            rdata_reg <= (others => '0');
            we_n_reg  <= '1';
            oe_n_reg  <= '1';
            ub_n_reg  <= '1';
            lb_n_reg  <= '1';
            ce_n_reg  <= '1';
            dq_oe_reg <= '0';
        elsif rising_edge(clk) then
            case state is
                when ST_IDLE =>
                    if avs_read = '1' then
                        addr_reg  <= avs_address;
                        ub_n_reg  <= '0';
                        lb_n_reg  <= '0';
                        ce_n_reg  <= '0';
                        oe_n_reg  <= '0';
                        we_n_reg  <= '1';
                        dq_oe_reg <= '0';
                        state     <= ST_READ_WAIT1;
                    elsif avs_write = '1' then
                        if avs_byteenable = "00" then
                            state <= ST_WRITE_DONE;
                        else
                            addr_reg  <= avs_address;
                            wdata_reg <= avs_writedata;
                            ub_n_reg  <= not avs_byteenable(1);
                            lb_n_reg  <= not avs_byteenable(0);
                            ce_n_reg  <= '0';
                            oe_n_reg  <= '1';
                            we_n_reg  <= '1';
                            dq_oe_reg <= '1';
                            state     <= ST_WRITE_SETUP;
                        end if;
                    end if;

                when ST_READ_WAIT1 =>
                    -- 1st 20 ns wait state for address/OE propagation + SRAM tAA
                    state <= ST_READ_WAIT2;

                when ST_READ_WAIT2 =>
                    -- Sample after 40 ns total access time
                    rdata_reg <= sram_dq;
                    ce_n_reg  <= '1';
                    oe_n_reg  <= '1';
                    ub_n_reg  <= '1';
                    lb_n_reg  <= '1';
                    state     <= ST_READ_DONE;

                when ST_READ_DONE =>
                    state <= ST_IDLE;

                when ST_WRITE_SETUP =>
                    -- Assert WE_N after address, byte enables, and data have settled for 20 ns
                    we_n_reg <= '0';
                    state    <= ST_WRITE_PULSE;

                when ST_WRITE_PULSE =>
                    -- Deassert WE_N after 20 ns low pulse while holding address & data steady
                    we_n_reg <= '1';
                    state    <= ST_WRITE_HOLD;

                when ST_WRITE_HOLD =>
                    -- Hold address & data steady for 20 ns after WE_N rising edge, then release bus
                    ce_n_reg  <= '1';
                    ub_n_reg  <= '1';
                    lb_n_reg  <= '1';
                    dq_oe_reg <= '0';
                    state     <= ST_WRITE_DONE;

                when ST_WRITE_DONE =>
                    state <= ST_IDLE;
            end case;
        end if;
    end process;

    avs_waitrequest <= '0' when (state = ST_READ_DONE or state = ST_WRITE_DONE) else '1';
    avs_readdata    <= rdata_reg;

    sram_addr <= addr_reg;
    sram_dq   <= wdata_reg when dq_oe_reg = '1' else (others => 'Z');
    sram_we_n <= we_n_reg;
    sram_oe_n <= oe_n_reg;
    sram_ub_n <= ub_n_reg;
    sram_lb_n <= lb_n_reg;
    sram_ce_n <= ce_n_reg;

end architecture rtl;
