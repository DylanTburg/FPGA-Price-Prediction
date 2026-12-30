cd [file dirname [file dirname [file normalize [info script]]]]
source board/timing.tcl
# Keep loop-based checks in Tcl. Vivado 2022.1 disallows foreach in XDC.
proc check_net_pins {} {
    set mapping {
      CLK100MHZ E3 CPU_RESETN C12 LED[0] H17 LED[1] K15 LED[2] J13
      ETH_REFCLK D5 ETH_RSTN B3 ETH_CRSDV D9 ETH_RXERR C10
      ETH_RXD[0] C11 ETH_RXD[1] D10 ETH_TXEN B9 ETH_TXD[0] A10 ETH_TXD[1] A8
    }
    foreach {name pin} $mapping {
        set port [get_ports -quiet $name]
        if {[llength $port]!=1 || [get_property PACKAGE_PIN $port] ne $pin ||
            [get_property IOSTANDARD $port] ne "LVCMOS33"} {
            error "Wrong or missing Ethernet image pin constraint on $name (expected $pin LVCMOS33)"
        }
    }
    puts "PASS 14 fixed Nexys A7 pins and I/O standards"
}

# Verify each interface signal has both analyses and the intended edge relationship.
proc check_rmii {} {
    foreach {dir ports setup hold} {
        -from {ETH_CRSDV ETH_RXERR ETH_RXD[0] ETH_RXD[1]} 22.0 2.0
        -to {ETH_TXEN ETH_TXD[0] ETH_TXD[1]} 10.0 -10.0
    } {
        foreach name $ports {
            foreach delay {max min} expected [list $setup $hold] {
                set path [get_timing_paths -quiet $dir [get_ports $name] -delay_type $delay -max_paths 1]
                if {[llength $path]!=1} {error "Missing RMII $delay timing path on $name"}
                set req [get_property REQUIREMENT $path]
                set margin [get_property SLACK $path]
                puts "$name $delay edge requirement $req ns slack $margin ns"
                if {![string is double -strict $req] || abs($req-$expected)>0.01 ||
                    ![string is double -strict $margin] || $margin<0} {
                    error "Check $delay timing at $name. Expected $expected ns, requirement $req ns, slack $margin ns"
                }
            }
        }
    }
}

proc run_build {mode} {
    if {$mode ni {150 125 100 ethernet}} { error "Expected 150, 125, 100 MHz or ethernet" }
    set mhz $mode
    set out build/path/fpga$mode
    if {$mode eq "ethernet"} {
        set mhz 50
        set out build/path/ethernet
    }
    file mkdir $out
    file delete -force $out/pass.txt $out/packet.bit
    set part xc7a100tcsg324-1
    set extra {}
    if {$mhz>100} {lappend extra -verilog_define CLOCK$mode}
    create_project -in_memory -part $part
    if {$mode eq "ethernet"} {
        read_verilog [list build/path/forest.v path/engine.v path/net/mac.v path/net/top.v]
        read_xdc path/net/nexys.xdc
        synth_design -part $part -top net_top -include_dirs [list [file normalize build/path]]
    } else {
        read_verilog [list build/path/forest.v rtl/uart.v path/engine.v path/replay.v]
        read_xdc board/nexys.xdc
        synth_design -part $part -top packet_top -include_dirs [list [file normalize build/path]] {*}$extra
    }
    if {[llength [get_clocks -quiet sys100]]!=1 || abs([get_property PERIOD [get_clocks sys100]]-10)>0.001} {error "Missing 100 MHz constraint"}
    if {$mode eq "ethernet"} {check_net_pins}
    opt_design
    place_design
    phys_opt_design -directive Explore
    route_design
    # Only spend extra routing effort when a constrained register path misses setup.
    set worst [get_timing_paths -quiet -delay_type max -max_paths 1]
    if {[llength $worst] && [get_property SLACK $worst] < 0} {
        phys_opt_design -directive Explore
    }
    if {$mhz != 100} {
        set mmcm [get_cells -hier -filter {REF_NAME == MMCME2_BASE || REF_NAME == MMCME2_ADV}]
        if {[llength $mmcm] != 1} {error "Expected one MMCM"}
        set derived [get_clocks -of_objects [get_pins [lindex $mmcm 0]/CLKOUT0] -filter {NAME != rmii_ref}]
        if {[llength $derived] != 1 || abs([get_property PERIOD $derived]-1000.0/$mhz)>0.001} {
            error "$mhz MHz derived clock missing"
        }
    }
    if {$mode eq "ethernet"} {
        if {[llength [get_clocks -quiet rmii_ref]]!=1 || abs([get_property PERIOD [get_clocks rmii_ref]]-20)>0.001} {error "Missing 50 MHz RMII clock"}
        report_timing -delay_type min_max -from [get_ports {ETH_CRSDV ETH_RXERR ETH_RXD[*]}] -max_paths 8 -file $out/rx.rpt
        report_timing -delay_type min_max -to [get_ports {ETH_TXEN ETH_TXD[*]}] -max_paths 6 -file $out/tx.rpt
    }
    report_methodology -file $out/methodology.rpt
    report_timing_summary -delay_type min_max -report_unconstrained -file $out/timing.rpt
    report_utilization -file $out/utilization.rpt
    report_utilization -hierarchical -file $out/hierarchy.rpt
    report_drc -file $out/drc.rpt
    report_route_status -file $out/route.rpt
    report_clocks -file $out/clocks.rpt
    report_timing -delay_type max -max_paths 20 -file $out/paths.rpt
    report_power -file $out/power.rpt
    write_checkpoint -force $out/routed.dcp
    set fd [open $out/methodology.rpt r]
    set methodology [read $fd]
    close $fd
    if {[string first "LUTAR-1" $methodology] >= 0} {
        error "LUTAR-1 still present. Inspect $out/methodology.rpt"
    }
    puts "PASS no LUTAR-1 reported"
    set fd [open $out/route.rpt r]
    set status [read $fd]
    close $fd
    if {![regexp {nets with routing errors[. ]+:[[:space:]]+0[[:space:]]*:} $status]} {
        error "Could not confirm zero routing errors"
    }
    if {[catch {require_timing $out/timing.rpt} why]} {
        # Only a recognized numerical timing failure permits the lower clock.
        if {$mhz>100 && [regexp {^(setup|hold|pulse) timing failed} $why]} {
            set fd [open $out/timing_failed.txt w]
            puts $fd $why
            close $fd
        }
        error $why
    }
    if {$mode eq "ethernet"} {check_net_pins; check_rmii}
    write_bitstream -force $out/packet.bit
    if {![file isfile $out/packet.bit] || [file size $out/packet.bit]<10000} {error "No valid image"}
    set fd [open $out/pass.txt w]
    puts $fd "LUTBOOK quote path $mhz MHz timing checked"
    close $fd
}
if {[catch {run_build [lindex $argv 0]} problem]} {puts stderr $problem; exit 1}
exit 0
