# TCL File for DE1 PS/2 Mouse Controller (Quartus II 13.0sp1 / Qsys 13.1)

package require -exact qsys 13.1

#
# module ps2_mouse_avalon
#
set_module_property DESCRIPTION "Full VHDL PS/2 mouse controller with 0xF4 auto-init and 3-byte packet parser"
set_module_property NAME ps2_mouse_avalon
set_module_property VERSION 1.0
set_module_property INTERNAL false
set_module_property OPAQUE_ADDRESS_MAP true
set_module_property GROUP "DE1 Custom Peripherals"
set_module_property AUTHOR ""
set_module_property DISPLAY_NAME "DE1 PS/2 Mouse Controller"
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE true
set_module_property ANALYZE_HDL AUTO
set_module_property REPORT_TO_TALKBACK false
set_module_property ALLOW_GREYBOX_GENERATION false

#
# file sets
#
add_fileset QUARTUS_SYNTH QUARTUS_SYNTH "" ""
set_fileset_property QUARTUS_SYNTH TOP_LEVEL ps2_mouse_avalon
set_fileset_property QUARTUS_SYNTH ENABLE_RELATIVE_INCLUDE_PATHS false
add_fileset_file ps2_mouse_avalon.vhd VHDL PATH ps2_mouse_avalon.vhd TOP_LEVEL_FILE

add_fileset SIM_VHDL SIM_VHDL "" ""
set_fileset_property SIM_VHDL TOP_LEVEL ps2_mouse_avalon
set_fileset_property SIM_VHDL ENABLE_RELATIVE_INCLUDE_PATHS false
add_fileset_file ps2_mouse_avalon.vhd VHDL PATH ps2_mouse_avalon.vhd

#
# parameters
#
add_parameter C_STARTUP_CYCLES INTEGER 500000
set_parameter_property C_STARTUP_CYCLES DEFAULT_VALUE 500000
set_parameter_property C_STARTUP_CYCLES DISPLAY_NAME "Startup Wait Cycles"
set_parameter_property C_STARTUP_CYCLES TYPE INTEGER
set_parameter_property C_STARTUP_CYCLES UNITS None
set_parameter_property C_STARTUP_CYCLES HDL_PARAMETER true

add_parameter C_INHIBIT_CYCLES INTEGER 6000
set_parameter_property C_INHIBIT_CYCLES DEFAULT_VALUE 6000
set_parameter_property C_INHIBIT_CYCLES DISPLAY_NAME "Clock Inhibit Cycles"
set_parameter_property C_INHIBIT_CYCLES TYPE INTEGER
set_parameter_property C_INHIBIT_CYCLES UNITS None
set_parameter_property C_INHIBIT_CYCLES HDL_PARAMETER true

add_parameter C_TIMEOUT_CYCLES INTEGER 2500000
set_parameter_property C_TIMEOUT_CYCLES DEFAULT_VALUE 2500000
set_parameter_property C_TIMEOUT_CYCLES DISPLAY_NAME "Timeout Cycles"
set_parameter_property C_TIMEOUT_CYCLES TYPE INTEGER
set_parameter_property C_TIMEOUT_CYCLES UNITS None
set_parameter_property C_TIMEOUT_CYCLES HDL_PARAMETER true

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

add_interface_port avalon_slave_0 avs_address address Input 2
add_interface_port avalon_slave_0 avs_write write Input 1
add_interface_port avalon_slave_0 avs_read read Input 1
add_interface_port avalon_slave_0 avs_writedata writedata Input 32
add_interface_port avalon_slave_0 avs_readdata readdata Output 32

set_interface_assignment avalon_slave_0 embeddedsw.configuration.isFlash 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isMemoryDevice 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isNonVolatileStorage 0
set_interface_assignment avalon_slave_0 embeddedsw.configuration.isPrintableDevice 0

#
# connection point ps2
#
add_interface ps2 conduit end
set_interface_property ps2 associatedClock clock
set_interface_property ps2 associatedReset ""
set_interface_property ps2 ENABLED true
set_interface_property ps2 EXPORT_OF ""
set_interface_property ps2 PORT_NAME_MAP ""
set_interface_property ps2 SVD_ADDRESS_GROUP ""

add_interface_port ps2 ps2_clk clk Bidir 1
add_interface_port ps2 ps2_dat dat Bidir 1
