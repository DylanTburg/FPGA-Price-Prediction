# Read-only analysis of the existing 12-lane checkpoint. No implementation steps.
proc analyze {checkpoint folder} {
    open_checkpoint $checkpoint
    set regs [get_cells -quiet -hierarchical -filter {REF_NAME =~ FD* && NAME =~ */dut/*}]
    set lanes [dict create]
    foreach reg $regs {
        if {[regexp {^(.*?/dut)/} [get_property NAME $reg] -> lane]} {
            dict incr lanes $lane
        }
    }
    if {[dict size $lanes] != 12} {error "Expected 12 predictor register groups. Found [dict size $lanes]"}
    set clock [get_clocks -quiet raw_clk]
    if {[llength $clock]!=1 || abs([get_property PERIOD $clock]-6.666667)>0.003} {
        error "Expected 150 MHz raw_clk"
    }
    set fp [open $folder/predictor.txt w]
    puts $fp "Internal predictor register-to-register paths only. Top-level timing still governs."
    dict for {lane count} $lanes {puts $fp "$lane $count sequential cells"}
    foreach type {max min} {
        set worst [get_timing_paths -from $regs -to $regs -delay_type $type -max_paths 1]
        if {[llength $worst]!=1} {error "Missing $type predictor path"}
        set slack [get_property SLACK $worst]
        if {![string is double -strict $slack]} {error "Unconstrained $type path"}
        puts $fp "$type slack $slack ns"
        puts "Predictor internal $type slack $slack ns"
        report_timing -from $regs -to $regs -delay_type $type -max_paths 20 -file $folder/predictor_$type.rpt
    }
    close $fp
    report_timing_summary -delay_type min_max -file $folder/design.rpt
    report_route_status -file $folder/route.rpt
    report_power -file $folder/power_estimate.rpt
}
if {[catch {analyze {*}$argv} why]} {puts stderr $why; exit 1}
exit 0
