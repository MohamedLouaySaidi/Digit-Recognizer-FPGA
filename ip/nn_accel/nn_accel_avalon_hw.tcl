# TCL File for DE1 NN MLP Accelerator (Quartus II 13.0sp1 / Qsys 13.1)

package require -exact qsys 13.1

#
# module nn_accel_avalon
#
set_module_property DESCRIPTION "Quantized 784-16-10 MLP accelerator with Avalon-MM slave interface"
set_module_property NAME nn_accel_avalon
set_module_property VERSION 1.0
set_module_property INTERNAL false
set_module_property OPAQUE_ADDRESS_MAP true
set_module_property GROUP "DE1 Custom Peripherals"
set_module_property AUTHOR ""
set_module_property DISPLAY_NAME "DE1 NN MLP Accelerator (784-16-10)"
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE true
set_module_property ANALYZE_HDL AUTO
set_module_property REPORT_TO_TALKBACK false
set_module_property ALLOW_GREYBOX_GENERATION false

#
# file sets
#
add_fileset QUARTUS_SYNTH QUARTUS_SYNTH "" ""
set_fileset_property QUARTUS_SYNTH TOP_LEVEL nn_accel_avalon
set_fileset_property QUARTUS_SYNTH ENABLE_RELATIVE_INCLUDE_PATHS false
add_fileset_file nn_params_pkg.vhd VHDL PATH nn_params_pkg.vhd
add_fileset_file nn_core.vhd VHDL PATH nn_core.vhd
add_fileset_file nn_accel_avalon.vhd VHDL PATH nn_accel_avalon.vhd TOP_LEVEL_FILE

add_fileset SIM_VHDL SIM_VHDL "" ""
set_fileset_property SIM_VHDL TOP_LEVEL nn_accel_avalon
set_fileset_property SIM_VHDL ENABLE_RELATIVE_INCLUDE_PATHS false
add_fileset_file nn_params_pkg.vhd VHDL PATH nn_params_pkg.vhd
add_fileset_file nn_core.vhd VHDL PATH nn_core.vhd
add_fileset_file nn_accel_avalon.vhd VHDL PATH nn_accel_avalon.vhd

#
# parameters
#
add_parameter P INTEGER 4
set_parameter_property P DEFAULT_VALUE 4
set_parameter_property P DISPLAY_NAME "Parallelism (P)"
set_parameter_property P TYPE INTEGER
set_parameter_property P UNITS None
set_parameter_property P ALLOWED_RANGES {1 2 4 8}
set_parameter_property P DESCRIPTION "Number of parallel Layer-1 neuron lanes (1, 2, 4, or 8)"
set_parameter_property P HDL_PARAMETER true

add_parameter W_BITS INTEGER 8
set_parameter_property W_BITS DEFAULT_VALUE 8
set_parameter_property W_BITS DISPLAY_NAME "Weight Width (W_BITS)"
set_parameter_property W_BITS TYPE INTEGER
set_parameter_property W_BITS UNITS None
set_parameter_property W_BITS ALLOWED_RANGES {4 8}
set_parameter_property W_BITS DESCRIPTION "Signed weight bit width (8 or 4)"
set_parameter_property W_BITS HDL_PARAMETER true

add_parameter W1_MIF_FILE STRING "python/export/w1_p4_w8.mif"
set_parameter_property W1_MIF_FILE DEFAULT_VALUE "python/export/w1_p4_w8.mif"
set_parameter_property W1_MIF_FILE DISPLAY_NAME "Layer-1 Weight MIF"
set_parameter_property W1_MIF_FILE TYPE STRING
set_parameter_property W1_MIF_FILE UNITS None
set_parameter_property W1_MIF_FILE DESCRIPTION "Path to banked Layer-1 .mif file matching P and W_BITS"
set_parameter_property W1_MIF_FILE HDL_PARAMETER true

add_parameter W2_MIF_FILE STRING "python/export/w2_w8.mif"
set_parameter_property W2_MIF_FILE DEFAULT_VALUE "python/export/w2_w8.mif"
set_parameter_property W2_MIF_FILE DISPLAY_NAME "Layer-2 Weight MIF"
set_parameter_property W2_MIF_FILE TYPE STRING
set_parameter_property W2_MIF_FILE UNITS None
set_parameter_property W2_MIF_FILE DESCRIPTION "Path to Layer-2 .mif file matching W_BITS"
set_parameter_property W2_MIF_FILE HDL_PARAMETER true

#
# connection point clock
#
add_interface clock clock end
set_interface_property clock clockRate 0
set_interface_property clock ENABLED true
set_interface_property clock EXPORT_OF ""
set_interface_property clock PORT_NAME_MAP ""
set_interface_property clock SVD_ADDRESS_GROUP ""

add_interface_port clock clk clk Input 1

#
# connection point reset
#
add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
set_interface_property reset ENABLED true
set_interface_property reset EXPORT_OF ""
set_interface_property reset PORT_NAME_MAP ""
set_interface_property reset SVD_ADDRESS_GROUP ""

add_interface_port reset reset_n reset_n Input 1

#
# connection point avalon_slave_0
#
add_interface avalon_slave_0 avalon end
set_interface_property avalon_slave_0 addressUnits WORDS
set_interface_property avalon_slave_0 associatedClock clock
set_interface_property avalon_slave_0 associatedReset reset
set_interface_property avalon_slave_0 bitsPerSymbol 8
set_interface_property avalon_slave_0 burstOnBurstBoundariesOnly false
set_interface_property avalon_slave_0 burstcountUnits WORDS
set_interface_property avalon_slave_0 explicitAddressSpan 0
set_interface_property avalon_slave_0 holdTime 0
set_interface_property avalon_slave_0 linewrapBursts false
set_interface_property avalon_slave_0 maximumPendingReadTransactions 0
set_interface_property avalon_slave_0 readLatency 1
set_interface_property avalon_slave_0 readWaitTime 0
set_interface_property avalon_slave_0 setupTime 0
set_interface_property avalon_slave_0 timingUnits Cycles
set_interface_property avalon_slave_0 writeWaitTime 0
set_interface_property avalon_slave_0 ENABLED true
set_interface_property avalon_slave_0 EXPORT_OF ""
set_interface_property avalon_slave_0 PORT_NAME_MAP ""
set_interface_property avalon_slave_0 SVD_ADDRESS_GROUP ""

add_interface_port avalon_slave_0 avs_address address Input 6
add_interface_port avalon_slave_0 avs_write write Input 1
add_interface_port avalon_slave_0 avs_read read Input 1
add_interface_port avalon_slave_0 avs_writedata writedata Input 32
add_interface_port avalon_slave_0 avs_readdata readdata Output 32

set_interface_assignment avalon_slave_0 embeddedsw.configuration.isFlash 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isMemoryDevice 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isNonVolatileStorage 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isPrintableDevice 0
