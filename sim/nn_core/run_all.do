# ModelSim-Altera sweep script for Phase 2 (all P in {1,2,4,8} and W_BITS in {8,4})
# Run from d:/ICE/ICE5/S1/CoDesign/Project/sim/nn_core:
#   do run_all.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work
vmap work work

vcom -93 -work work ../../ip/nn_accel/nn_params_pkg.vhd
vcom -93 -work work ../../ip/nn_accel/nn_core.vhd
vcom -93 -work work tb_nn_core.vhd

foreach w {8 4} {
    foreach p {1 2 4 8} {
        echo "=================================================================="
        echo "Running tb_nn_core: P=$p, W_BITS=$w"
        echo "=================================================================="
        vsim -c -L altera_mf \
            -gP=$p \
            -gW_BITS=$w \
            -gW1_MIF_FILE=../../python/export/w1_p${p}_w${w}.mif \
            -gW2_MIF_FILE=../../python/export/w2_w${w}.mif \
            -gVEC_FILE=../../python/export/golden_vectors_w${w}.txt \
            work.tb_nn_core
        run -all
        quit -sim
    }
}

echo "=================================================================="
echo "Phase 2 sweep finished! Check PASS lines above for all 8 configs."
echo "=================================================================="
