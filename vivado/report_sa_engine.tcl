#==========================================================================
# report_sa_engine.tcl -- synth + implement + EXACT post-route reports for
#                         the sparse systolic engine (sa_engine).
#   vivado -mode batch -source report_sa_engine.tcl   (or source in GUI)
# Outputs in reports/out_sa_engine/:
#   sa_engine_utilization_impl.rpt, sa_engine_timing_summary_impl.rpt,
#   sa_engine_worst_paths.rpt, sa_engine_fmax.txt
#==========================================================================
set script_dir [file normalize [file dirname [info script]]]
set root       [file normalize "$script_dir/.."]
set outdir     "$script_dir/out_sa_engine"
file mkdir $outdir

set part xc7a200tfbg676-2
set proj_dir "$script_dir/proj_sa_engine"
create_project sa_engine_rpt $proj_dir -part $part -force

add_files -norecurse [list \
    "$root/rtl/systolic/sa_pe.v" \
    "$root/rtl/systolic/sa_array.v" \
    "$root/rtl/systolic/sa_engine.v" ]
add_files -fileset constrs_1 -norecurse "$root/constraints/sa_engine.xdc"
set_property top sa_engine [get_filesets sources_1]
update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 4
wait_on_run synth_1
launch_runs impl_1 -jobs 4
wait_on_run impl_1
open_run impl_1

report_utilization    -file "$outdir/sa_engine_utilization_impl.rpt"
report_timing_summary -file "$outdir/sa_engine_timing_summary_impl.rpt"
# ---- INTERNAL (register-to-register) worst paths -- the meaningful metric
#      for soft IP (chip I/O is intentionally relaxed in the XDC).
report_timing -from [all_registers] -to [all_registers] \
              -max_paths 10 -nworst 10 -delay_type max -sort_by slack \
              -file "$outdir/sa_engine_internal_paths.rpt"

report_timing -max_paths 10 -nworst 10 -delay_type max -sort_by slack \
              -file "$outdir/sa_engine_worst_paths.rpt"

set period [get_property PERIOD [get_clocks clk]]
set wns [get_property SLACK [get_timing_paths -from [all_registers] -to [all_registers] -max_paths 1 -nworst 1 -setup]]
set achieved [expr {$period - $wns}]
set fmax [expr {1000.0 / $achieved}]
set fh [open "$outdir/sa_engine_fmax.txt" w]
puts $fh "============ sa_engine (sparse systolic matmul) ============"
puts $fh "Device           : $part"
puts $fh "Constrained clk  : $period ns  ([format %.2f [expr {1000.0/$period}]] MHz target)"
puts $fh "WNS (setup slack): $wns ns"
puts $fh "Achieved period  : [format %.3f $achieved] ns"
puts $fh "EXACT Fmax (internal reg->reg): [format %.2f $fmax] MHz"
    puts $fh "Note: chip I/O paths are relaxed in the XDC (unpinned soft IP);"
    puts $fh "      this Fmax is the true internal logic limit."
puts $fh "Tip: expect DSP48E1 = 16 for the default 4x4 array in the util report."
puts $fh "==========================================================="
close $fh
puts "# sa_engine: EXACT Fmax = [format %.2f $fmax] MHz (WNS=$wns ns) -> $outdir"
