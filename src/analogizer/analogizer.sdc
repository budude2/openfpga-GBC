# Analogizer layer - clock-domain crossing constraints.
# Loaded through analogizer.qip after the APF/core constraints.
#
# core_constraints.sdc of this core already puts clk_74a in its own
# asynchronous clock group, which covers every crossing of the layer. These
# cuts are kept so the layer stays correct if that grouping is ever narrowed.

set ana_sync1 [get_registers -nowarn {*|analogizer_layer:*|analogizer_synch:*|stage_1*}]
set ana_cfg1  [get_registers -nowarn {*|analogizer_layer:*|openFPGA_Pocket_Analogizer:analogizer|analogizer_synch:analogizer_sync|stage_1*}]
set ana_cfgo  [get_registers -nowarn {*|analogizer_layer:*|openFPGA_Pocket_Analogizer:analogizer|analogizer_synch:analogizer_sync|o*}]
set ana_rd    [get_registers -nowarn {*|analogizer_layer:*|openFPGA_Pocket_Analogizer:analogizer|analogizer_bridge_rd_data*}]

puts "Analogizer CDC: wrapper sync=[get_collection_size $ana_sync1] cfg sync=[get_collection_size $ana_cfg1] cfg readback=[get_collection_size $ana_cfgo]->[get_collection_size $ana_rd]"

if {[get_collection_size $ana_sync1] > 0} { set_false_path -to $ana_sync1 }
if {[get_collection_size $ana_cfg1]  > 0} { set_false_path -to $ana_cfg1 }
if {[get_collection_size $ana_cfgo] > 0 && [get_collection_size $ana_rd] > 0} {
    set_false_path -from $ana_cfgo -to $ana_rd
}
