library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package nn_params_pkg is
    constant C_S1_SHIFT_W8 : integer := 3;
    constant C_S1_SHIFT_W4 : integer := 0;

    type t_bias1_arr is array (0 to 15) of signed(15 downto 0);
    type t_bias2_arr is array (0 to 9) of signed(15 downto 0);

    constant C_BIAS1_W8 : t_bias1_arr := (
        to_signed(-66, 16), to_signed(-3, 16), to_signed(51, 16), to_signed(-3, 16),
        to_signed(-3, 16), to_signed(-50, 16), to_signed(32, 16), to_signed(-27, 16),
        to_signed(74, 16), to_signed(-2, 16), to_signed(-20, 16), to_signed(-38, 16),
        to_signed(28, 16), to_signed(38, 16), to_signed(-3, 16), to_signed(45, 16)
    );

    constant C_BIAS2_W8 : t_bias2_arr := (
        to_signed(353, 16), to_signed(468, 16), to_signed(-1059, 16), to_signed(-448, 16),
        to_signed(839, 16), to_signed(123, 16), to_signed(226, 16), to_signed(629, 16),
        to_signed(-800, 16), to_signed(575, 16)
    );

    constant C_BIAS1_W4 : t_bias1_arr := (
        to_signed(-4, 16), to_signed(5, 16), to_signed(5, 16), to_signed(2, 16),
        to_signed(0, 16), to_signed(0, 16), to_signed(0, 16), to_signed(-1, 16),
        to_signed(-4, 16), to_signed(-2, 16), to_signed(-2, 16), to_signed(-4, 16),
        to_signed(-1, 16), to_signed(4, 16), to_signed(-1, 16), to_signed(3, 16)
    );

    constant C_BIAS2_W4 : t_bias2_arr := (
        to_signed(16, 16), to_signed(-7, 16), to_signed(-36, 16), to_signed(-21, 16),
        to_signed(15, 16), to_signed(13, 16), to_signed(16, 16), to_signed(8, 16),
        to_signed(7, 16), to_signed(10, 16)
    );

    function clog2(n : positive) return positive;
    function get_s1_shift(w_bits : integer) return integer;
    function get_bias1(w_bits : integer; idx : integer) return signed;
    function get_bias2(w_bits : integer; idx : integer) return signed;
end package nn_params_pkg;

package body nn_params_pkg is
    function clog2(n : positive) return positive is
        variable v_val : natural := n - 1;
        variable v_res : positive := 1;
    begin
        if n <= 2 then
            return 1;
        end if;
        v_res := 1;
        while v_val > 1 loop
            v_val := v_val / 2;
            v_res := v_res + 1;
        end loop;
        return v_res;
    end function clog2;

    function get_s1_shift(w_bits : integer) return integer is
    begin
        if w_bits = 4 then
            return C_S1_SHIFT_W4;
        else
            return C_S1_SHIFT_W8;
        end if;
    end function get_s1_shift;

    function get_bias1(w_bits : integer; idx : integer) return signed is
    begin
        if w_bits = 4 then
            return C_BIAS1_W4(idx);
        else
            return C_BIAS1_W8(idx);
        end if;
    end function get_bias1;

    function get_bias2(w_bits : integer; idx : integer) return signed is
    begin
        if w_bits = 4 then
            return C_BIAS2_W4(idx);
        else
            return C_BIAS2_W8(idx);
        end if;
    end function get_bias2;
end package body nn_params_pkg;
