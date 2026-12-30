proc require_timing {path} {
    set fd [open $path r]
    set data [read $fd]
    close $fd
    if {![regexp {unconstrained_internal_endpoints[[:space:]]+\(0\)} $data]} {
        error "Could not confirm zero unconstrained internal endpoints in $path"
    }
    set header 0
    set done 0
    foreach line [split $data "\n"] {
        if {[regexp {^\s*WNS\(ns\).*WPWS\(ns\)} $line]} {set header 1; continue}
        if {!$header || ![regexp {^\s*[-+]?[0-9]} $line]} {continue}
        set row [regexp -all -inline {\S+} $line]
        if {[llength $row] != 12} {error "Unrecognized timing report $path"}
        foreach {i what} {0 setup 4 hold 8 pulse} {
            lassign [lrange $row $i [expr {$i+3}]] worst total failed endpoints
            puts "$what slack = $worst ns, $failed failures of $endpoints"
            if {![string is double -strict $worst] || ![string is double -strict $total] ||
                ![string is integer -strict $failed] || ![string is integer -strict $endpoints] ||
                $worst < 0 || $total < 0 || $failed != 0 || $endpoints < 1} {
                error "$what timing failed. Inspect $path"
            }
        }
        set done 1
        break
    }
    if {!$done || [string first "All user specified timing constraints are met." $data]<0} {
        error "No positive timing confirmation in $path"
    }
}
