# Synthesis + implementation out-of-context untuk systolic_array_top di Kria K26.
#   usage: vivado -mode batch -source syn/run_vivado.tcl [-tclargs <period_ns>]
# Output: syn/out/{utilization,timing,critical_path}_*.rpt
set root   [file normalize [file dirname [info script]]/..]
set out    $root/syn/out
set part   xck26-sfvc784-2LV-c
set period [expr {[llength $argv] > 0 ? [lindex $argv 0] : 4.0}]
file mkdir $out

set rtl {systolic_array_pkg.sv delay.sv delay_var.sv pe.sv systolic_core.sv output_stage.sv systolic_array.sv
         fifo.sv buffer_in.sv buffer_out.sv agu.sv controller.sv reg_file.sv systolic_array_top.sv}
foreach f $rtl { read_verilog -sv $root/$f }

# Clock constraint (OOC: tanpa pin I/O)
set xdc $out/clock.xdc
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk_i\]"
close $fh
read_xdc -mode out_of_context $xdc

synth_design -top systolic_array_top -part $part -mode out_of_context
report_utilization                     -file $out/utilization_synth.rpt
report_utilization -hierarchical       -file $out/utilization_hier_synth.rpt
report_timing_summary                  -file $out/timing_synth.rpt

opt_design
place_design
phys_opt_design
route_design
report_utilization                     -file $out/utilization_impl.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/utilization_hier_impl.rpt
report_timing_summary                  -file $out/timing_impl.rpt
report_timing -max_paths 10 -nworst 1 -sort_by group -input_pins -file $out/critical_path_impl.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set fmax [expr {1000.0 / ($period - $wns)}]
puts "RESULT period=$period ns WNS=$wns ns fmax=[format %.1f $fmax] MHz"
set fh [open $out/summary.txt w]
puts $fh "part=$part period=$period WNS=$wns fmax_MHz=[format %.1f $fmax]"
close $fh
