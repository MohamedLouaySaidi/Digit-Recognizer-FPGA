# ModelSim-Altera script for Phase 5 PS/2 mouse controller verification
# Run from d:/ICE/ICE5/S1/CoDesign/Project/sim/ps2_mouse:
#   do run_ps2.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work
vmap work work

vcom -93 -work work ../../ip/ps2_mouse/ps2_mouse_avalon.vhd
vcom -93 -work work tb_ps2_mouse.vhd

vsim -c work.tb_ps2_mouse
run -all
quit -sim
