cd [file dirname [file dirname [file normalize [info script]]]]
source board/timing.tcl
proc run_build {mode} {
    if {$mode ni {fast deep}} {error "Expected fast or deep"}
    set out build/$mode
    file mkdir $out
    file delete -force $out/pass.txt $out/lutbook.bit
    set part xc7a100tcsg324-1
    create_project -in_memory -part $part
    read_verilog [list generated/predictor.v rtl/uart.v rtl/replay.v]
    read_xdc board/nexys.xdc
    set extra {}
    if {$mode eq "deep"} {lappend extra -verilog_define DEEP}
    synth_design -part $part -top nexys_top {*}$extra
    if {[llength [get_clocks -quiet sys100]]!=1 || abs([get_property PERIOD [get_clocks sys100]]-10)>0.001} {error "Missing 100 MHz constraint"}
    opt_design
    place_design
    phys_opt_design
    route_design
    report_timing_summary -delay_type min_max -report_unconstrained -file $out/timing.rpt
    report_utilization -file $out/utilization.rpt
    report_utilization -hierarchical -file $out/hierarchy.rpt
    report_drc -file $out/drc.rpt
    report_route_status -file $out/route.rpt
    report_clocks -file $out/clocks.rpt
    write_checkpoint -force $out/routed.dcp
    require_timing $out/timing.rpt
    write_bitstream -force $out/lutbook.bit
    if {![file isfile $out/lutbook.bit] || [file size $out/lutbook.bit]<10000} {error "No valid image"}
    set fd [open $out/pass.txt w]
    puts $fd "LUTBOOK $mode 100 MHz timing checked"
    close $fd
}
if {[catch {run_build [lindex $argv 0]} problem]} {puts stderr $problem; exit 1}
exit 0
