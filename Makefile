# Sparse systolic matrix-multiply - simulation
IV=iverilog -g2012
RTL=rtl/systolic/sa_pe.v rtl/systolic/sa_array.v rtl/systolic/sa_engine.v
.PHONY: sim clean
sim:
	$(IV) -o tb_sa_engine.out $(RTL) tb/tb_sa_engine.v
	vvp tb_sa_engine.out
clean:
	rm -f *.out *.vcd
