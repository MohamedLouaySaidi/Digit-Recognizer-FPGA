# ModelSim-Altera script for Phase 4 VGA 28x28 canvas verification
# Run from d:/ICE/ICE5/S1/CoDesign/Project/sim/vga_avalon:
#   do run_vga.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work
vmap work work

vcom -93 -work work ../../ip/vga_avalon/vga_avalon.vhd
vcom -93 -work work tb_vga_avalon.vhd

vsim -c -L altera_mf work.tb_vga_avalon
run -all
quit -sim
