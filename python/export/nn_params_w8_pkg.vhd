library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package nn_params_w8_pkg is
    constant C_W_BITS   : integer := 8;
    constant C_S1_SHIFT : integer := 3;

    type t_bias1_arr is array (0 to 15) of signed(15 downto 0);
    type t_bias2_arr is array (0 to 9) of signed(15 downto 0);

    constant C_BIAS1 : t_bias1_arr := (
        to_signed(-66, 16), to_signed(-3, 16), to_signed(51, 16), to_signed(-3, 16), to_signed(-3, 16), to_signed(-50, 16), to_signed(32, 16), to_signed(-27, 16), to_signed(74, 16), to_signed(-2, 16), to_signed(-20, 16), to_signed(-38, 16), to_signed(28, 16), to_signed(38, 16), to_signed(-3, 16), to_signed(45, 16)
    );

    constant C_BIAS2 : t_bias2_arr := (
        to_signed(353, 16), to_signed(468, 16), to_signed(-1059, 16), to_signed(-448, 16), to_signed(839, 16), to_signed(123, 16), to_signed(226, 16), to_signed(629, 16), to_signed(-800, 16), to_signed(575, 16)
    );
end package nn_params_w8_pkg;
