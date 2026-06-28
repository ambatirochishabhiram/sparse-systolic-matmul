#==========================================================================
# run_sa_engine.tcl -- one-shot Vivado script: create project, simulate,
#                      and synthesize the sparse systolic matmul engine.
#
# USAGE (batch):  vivado -mode batch -source run_sa_engine.tcl
# USAGE (GUI):    open Vivado, then  source run_sa_engine.tcl
#==========================================================================

set script_dir [file normalize [file dirname [info script]]]
set root       [file normalize "$script_dir/.."]

set proj_name sa_engine_proj
set proj_dir  "$root/vivado/proj_sa_engine"
set part      xc7a200tfbg676-2

file mkdir $proj_dir
create_project $proj_name $proj_dir -part $part -force

# ---- RTL sources ----
add_files -norecurse [list \
    "$root/rtl/systolic/sa_pe.v" \
    "$root/rtl/systolic/sa_array.v" \
    "$root/rtl/systolic/sa_engine.v" ]

# ---- Constraints ----
add_files -fileset constrs_1 -norecurse "$root/constraints/sa_engine.xdc"

# ---- Simulation ----
add_files -fileset sim_1 -norecurse "$root/tb/tb_sa_engine.v"

set_property top sa_engine     [get_filesets sources_1]
set_property top tb_sa_engine  [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

set_property -name {xsim.simulate.runtime} -value {7000ns} -objects [get_filesets sim_1]
launch_simulation
run all
puts "==== behavioral simulation finished (see transcript above for PASS/FAIL) ===="

# ---- Synthesis + reports ----
launch_runs synth_1 -jobs 4
wait_on_run synth_1
open_run synth_1 -name synth_1
report_utilization -file "$proj_dir/sa_engine_utilization.rpt"
report_timing_summary -file "$proj_dir/sa_engine_timing.rpt"
puts "==== synthesis finished. Reports in $proj_dir ===="
puts "     sa_engine_utilization.rpt  (area, incl. DSP48E1 count)"
puts "     sa_engine_timing.rpt       (Fmax / WNS @ 200 MHz)"
