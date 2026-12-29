# Headless tile placement regression: tclsh bin/test_stamp_zoom.tcl
# Load the production procedure without running the mapper's Tk/network startup.
package require tcltest
namespace import ::tcltest::test ::tcltest::cleanupTests
set f [open [file join [file dirname [info script]] mapper.tcl] r]
set body {}
while {[gets $f line] >= 0} {
    if {$body eq {} && ![string match "proc StartObj *" $line]} { continue }
    append body $line \n
    if {[info complete $body]} { break }
}
close $f
eval $body

# Stub the canvas and unrelated mapper services, capturing the image selected
# by the actual StartObj procedure.
proc modifiedflag args {}
proc new_id {} {return stamp}
proc SnapCoord x {return $x}
proc EndObj args {}
proc bind args {}
proc DEBUG args {}
namespace eval ::gmaproto {
    proc to_enum {type value} {return $value}
    proc new_dict {type args} {return [dict create {*}$args]}
}
proc mockCanvas {method args} {
    global drawn
    switch $method {
        canvasx - canvasy {return [lindex $args 0]}
        create {set drawn [lindex $args [expr {[lsearch -exact $args -image] + 1}]]}
    }
}
proc FindImage {name zoom} {return "$name:[format %.2f $zoom]"}
proc animation_create {w x y id obj args} {set ::drawn $id}

set canvas mockCanvas
set OBJ_MODE tile
set StipplePattern nil
set NoFill true
set DASHSTYLE {}
set OBJ_NEXT_Z 0
set ForceElementsToTop false
set BUTTON_MIDDLE <2>
set animatePlacement false

test stamp-zoom-1.1 {Use the current zoom after selecting a static tile} -body {
    set CurrentStampTile {tree:1.00 tree 1.0}
    set zoom 2.0
    set TILE_SET(tree:1.00) small
    set TILE_SET(tree:2.00) large
    StartObj $canvas 100 80
    list $drawn [dict get $OBJdata(stamp) Image] [dict get $OBJdata(stamp) X]
} -result {large tree 50.0}

test stamp-zoom-1.2 {Use the current zoom for an animated tile} -body {
    set CurrentStampTile {water:1.00 water 1.0}
    set zoom 0.5
    set TILE_ANIMATION(water:1.00,frames) 3
    set TILE_ANIMATION(water:0.50,frames) 3
    StartObj $canvas 100 80
    list $drawn [dict get $OBJdata(stamp) Image]
} -result {water:0.50 water}

test stamp-zoom-1.3 {Unchanged zoom still draws the selected tile} -body {
    set CurrentStampTile {tree:1.00 tree 1.0}
    set zoom 1.0
    StartObj $canvas 100 80
    set drawn
} -result small

cleanupTests
