# quartus_sta -t failing_paths.tcl <project>: print negative-slack paths per corner.
project_open [lindex $quartus(args) 0]
create_timing_netlist
read_sdc
foreach_in_collection oc [get_available_operating_conditions] {
    set_operating_conditions $oc
    update_timing_netlist
    foreach type {setup hold recovery removal} {
        foreach_in_collection p [get_timing_paths -$type -npaths 5 -less_than_slack 0] {
            puts "FAILPATH|[get_path_info $p -slack]|[get_operating_conditions_info $oc -display_name] $type [get_node_info -name [get_path_info $p -from]] -> [get_node_info -name [get_path_info $p -to]]"
        }
    }
}
delete_timing_netlist
project_close
