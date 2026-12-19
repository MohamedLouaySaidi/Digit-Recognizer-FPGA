library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package nn_params_w4_pkg is
    constant C_W_BITS   : integer := 4;
    constant C_S1_SHIFT : integer := 0;

    type t_bias1_arr is array (0 to 15) of signed(15 downto 0);
    type t_bias2_arr is array (0 to 9) of signed(15 downto 0);

    constant C_BIAS1 : t_bias1_arr := (
        to_signed(-4, 16), to_signed(5, 16), to_signed(5, 16), to_signed(2, 16), to_signed(0, 16), to_signed(0, 16), to_signed(0, 16), to_signed(-1, 16), to_signed(-4, 16), to_signed(-2, 16), to_signed(-2, 16), to_signed(-4, 16), to_signed(-1, 16), to_signed(4, 16), to_signed(-1, 16), to_signed(3, 16)
    );

    constant C_BIAS2 : t_bias2_arr := (
        to_signed(16, 16), to_signed(-7, 16), to_signed(-36, 16), to_signed(-21, 16), to_signed(15, 16), to_signed(13, 16), to_signed(16, 16), to_signed(8, 16), to_signed(7, 16), to_signed(10, 16)
    );
end package nn_params_w4_pkg;
