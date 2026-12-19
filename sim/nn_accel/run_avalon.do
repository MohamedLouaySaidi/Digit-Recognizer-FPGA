# ModelSim-Altera script for Phase 3 Avalon-MM wrapper verification
# Run from d:/ICE/ICE5/S1/CoDesign/Project/sim/nn_accel:
#   do run_avalon.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work
vmap work work

vcom -93 -work work ../../ip/nn_accel/nn_params_pkg.vhd
vcom -93 -work work ../../ip/nn_accel/nn_core.vhd
vcom -93 -work work ../../ip/nn_accel/nn_accel_avalon.vhd
vcom -93 -work work tb_nn_accel_avalon.vhd

vsim -c -L altera_mf work.tb_nn_accel_avalon
run -all
quit -sim
