#==========================================================================
# sa_engine.xdc -- Xilinx 7-series constraints for the sparse systolic engine
#
# Target device : xc7a200tfbg676-2 (Artix-7)
#
# IMPORTANT — this is a SOFT IP BLOCK (no fixed board pinout). Therefore the
# meaningful metric is INTERNAL register-to-register timing, not chip I/O
# timing (which depends on a real device/board you haven't defined). We
# constrain the clock and deliberately RELAX the I/O paths so the timing
# report reflects the true internal critical path. When you instantiate this
# inside a real top-level with real pins, replace the I/O section with proper
# set_input_delay/set_output_delay for your board.
#
# Clock target: the default single-accumulate DSP path. After implementation,
# read the worst INTERNAL path (reg->reg). For higher fmax, enable the DSP
# input/M pipeline registers (see docs/INTERVIEW_GUIDE.md 2.5).
#==========================================================================

# ---- Primary clock (start at 100 MHz; tighten and re-run to find true fmax) ----
create_clock -name clk -period 10.000 -waveform {0.000 5.000} [get_ports clk]

# Async reset -> not timed
set_false_path -from [get_ports rst_n]

# ---- Relax chip I/O: this is unpinned soft IP, so don't time the pads. ----
# (Internal reg->reg paths are still fully timed; that's the number we want.)
set_false_path -to   [all_outputs]
set_input_delay -clock clk 0.000 [all_inputs]
set_false_path -from [get_ports rst_n]
