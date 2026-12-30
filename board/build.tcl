cd [file dirname [file dirname [file normalize [info script]]]]
source board/timing.tcl
proc run_build {mode} {
    set extra {}
    set mhz 100
    set lanes 4
    set predictor generated/predictor.v
    switch -- $mode {
        fast {set out build/quad}
        deep {set out build/quad_deep; set extra {-verilog_define DEEP}}
        125  {set out build/quad125; set extra {-verilog_define CLOCK125}; set mhz 125}
        six  {set out build/six125; set extra {-verilog_define CLOCK125 -verilog_define SIX}; set mhz 125; set lanes 6}
        eight {
            set out build/eight125
            set extra {-verilog_define CLOCK125 -verilog_define EIGHT}
            set mhz 125
            set lanes 8
            set predictor generated/compact.v
        }
        ten {
            set out build/ten125
            set extra {-verilog_define CLOCK125 -verilog_define TEN}
            set mhz 125
            set lanes 10
            set predictor generated/ten.v
        }
        twelve150 - twelve125 {
            set mhz [string range $mode 6 end]
            set out build/$mode
            set extra [list -verilog_define CLOCK$mhz -verilog_define TWELVE]
            set lanes 12
            set predictor generated/twelve.v
        }
        default {error "Expected fast, deep, 125, six, eight, ten, twelve150 or twelve125"}
    }
    puts "LUTBook $lanes lanes, $mode, $mhz MHz, $out"
    file mkdir $out
    file delete -force $out/pass.txt $out/lutbook.bit
    set part xc7a100tcsg324-1
    create_project -in_memory -part $part
    read_verilog [list $predictor rtl/uart.v rtl/replay.v]
    read_xdc board/nexys.xdc
    synth_design -part $part -top nexys_top {*}$extra
    if {[llength [get_clocks -quiet sys100]]!=1 || abs([get_property PERIOD [get_clocks sys100]]-10)>0.001} {error "Missing 100 MHz constraint"}
    opt_design
    place_design
    phys_opt_design
    route_design
    if {$mhz > 100} {
        set mmcm [get_cells -hier -filter {REF_NAME == MMCME2_BASE || REF_NAME == MMCME2_ADV}]
        if {[llength $mmcm] != 1} {error "Expected one MMCM"}
        set derived [get_clocks -of_objects [get_pins [lindex $mmcm 0]/CLKOUT0]]
        if {[llength $derived] != 1 || abs([get_property PERIOD $derived]-1000.0/$mhz)>0.001} {
            error "$mhz MHz derived clock missing"
        }
    }
    report_methodology -file $out/methodology.rpt
    report_timing_summary -delay_type min_max -report_unconstrained -file $out/timing.rpt
    report_utilization -file $out/utilization.rpt
    report_utilization -hierarchical -file $out/hierarchy.rpt
    report_drc -file $out/drc.rpt
    report_route_status -file $out/route.rpt
    report_clocks -file $out/clocks.rpt
    report_timing -delay_type max -max_paths 20 -file $out/paths.rpt
    write_checkpoint -force $out/routed.dcp
    if {$lanes >= 6} {
        set fd [open $out/methodology.rpt r]
        set methodology [read $fd]
        close $fd
        if {[string first "LUTAR-1" $methodology] >= 0} {
            error "LUTAR-1 still present. Inspect $out/methodology.rpt"
        }
        puts "PASS no LUTAR-1 reported"
    }
    if {$lanes == 12} {
        set fd [open $out/route.rpt r]
        set status [read $fd]
        close $fd
        if {![regexp {nets with routing errors[. ]+:[[:space:]]+0[[:space:]]*:} $status]} {
            error "Could not confirm zero routing errors"
        }
    }
    if {[catch {require_timing $out/timing.rpt} why]} {
        # Only a recognized numerical timing failure permits the lower clock.
        if {$mode eq "twelve150" && [regexp {^(setup|hold|pulse) timing failed} $why]} {
            set fd [open $out/timing_failed.txt w]
            puts $fd $why
            close $fd
        }
        error $why
    }
    write_bitstream -force $out/lutbook.bit
    if {![file isfile $out/lutbook.bit] || [file size $out/lutbook.bit]<10000} {error "No valid image"}
    set fd [open $out/pass.txt w]
    puts $fd "LUTBOOK $lanes lanes $mode $mhz MHz timing checked"
    close $fd
}
if {[catch {run_build [lindex $argv 0]} problem]} {puts stderr $problem; exit 1}
exit 0
