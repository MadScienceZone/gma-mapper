#!/usr/bin/env tclsh
# Run with tclsh bin/distance_test.tcl. No Tk display or server required.
source [file join [file dirname [info script]] gmazones.tcl]

# Footprints are {left top width} in squares, elevations are in feet.
proc center {footprint scale} {
	lassign $footprint x y width
	set r [expr {$width/2.0}]
	return [list [expr {($x+$r)*$scale}] [expr {($y+$r)*$scale}] [expr {$r*$scale}]]
}

set passed 0
foreach {description from to z tz expected} {
	{point to 3x3}       {1 5 1} {6 4 3} 0  0  {5 1 5 6 5}
	{vertical arrow}     {5 1 1} {4 6 3} 0  0  {5 5 1 5 6}
	{both ends large}    {1 4 3} {8 4 3} 0  0  {5 3 5 8 5}
	{reversed arrow}     {8 4 3} {1 4 3} 0  0  {5 8 5 3 5}
	{different heights}  {1 5 1} {6 4 3} 0  15 {6 1 5 6 5}
	{oblique arrow}      {1 6 1} {6 4 3} 0  0  {5 1 6 6 5}
	{unique minimum}     {1 1 1} {4 5 1} 0  0  {5 1 1 4 5}
	{coincident centers} {2 2 1} {2 2 1} 10 0  {2 2 2 2 2}
	{collinear tie}      {1 5 1} {6 4 3} 0  200 {40 1 5 6 5}
} {
	foreach scale {13 50 100} {
		set actual [NearestGridPair [center $from $scale] [center $to $scale] $scale $z $tz]
		if {$actual ne $expected} {
			error "$description at scale $scale: expected $expected, got $actual"
		}
		incr passed
	}
}
puts "$passed distance checks passed"
