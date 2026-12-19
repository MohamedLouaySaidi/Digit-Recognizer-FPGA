# ModelSim-Altera interactive GUI waveform script (P=4, W_BITS=8)
# Run from d:/ICE/ICE5/S1/CoDesign/Project/sim/nn_core:
#   do run_single_gui.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work
vmap work work

vcom -93 -work work ../../ip/nn_accel/nn_params_pkg.vhd
vcom -93 -work work ../../ip/nn_accel/nn_core.vhd
vcom -93 -work work tb_nn_core.vhd

vsim -L altera_mf \
    -gP=4 \
    -gW_BITS=8 \
    -gW1_MIF_FILE=../../python/export/w1_p4_w8.mif \
    -gW2_MIF_FILE=../../python/export/w2_w8.mif \
    -gVEC_FILE=../../python/export/golden_vectors_w8.txt \
    work.tb_nn_core

add wave -divider "Control"
add wave sim:/tb_nn_core/clk
add wave sim:/tb_nn_core/reset_n
add wave sim:/tb_nn_core/start
add wave sim:/tb_nn_core/busy
add wave sim:/tb_nn_core/done
add wave -radix unsigned sim:/tb_nn_core/pred_class
add wave -radix unsigned sim:/tb_nn_core/cycle_count

add wave -divider "Core Internals"
add wave sim:/tb_nn_core/dut/state
add wave sim:/tb_nn_core/dut/pass_cnt
add wave sim:/tb_nn_core/dut/i_cnt
add wave sim:/tb_nn_core/dut/k_cnt
add wave sim:/tb_nn_core/dut/j_cnt
add wave sim:/tb_nn_core/img_addr
add wave sim:/tb_nn_core/img_bit

run 80 us
wave zoom full
