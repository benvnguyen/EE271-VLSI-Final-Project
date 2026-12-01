
# Number of PEs (must match the equivalence tests)
PE_COUNT ?= 16

# Tools
VG=ivd-gv --pe_count $(PE_COUNT)

# Parameters to Run Synthesis With
CLK_PERIOD=2.000;   # Target Clock Period (ns)
TARGET_AREA=150000; # Target Area (um^2)
DESIGN_TARGET=top;  # Design Name
CLOCK_GATING=0;     # 1 = let DC insert clock gating
RETIME=1;           # 0 = none; 2 = PE multiplier pipeline only; 3 = all but acc/out regs
REG_MERGE=1;        # 0 = keep each PE's copy of registers shared by all PEs
INCREMENTAL=0;      # 1 = up to 2 incremental compiles while slack is negative
PRE_PERIOD=0;       # > 0: first compile at this period, then re-optimize at CLK_PERIOD
BOTTOM_UP=0;        # 1 = compile one PE alone first, then the top level with the PEs fixed
PE_IN_BUDGET=0.4;   # BOTTOM_UP only: share of the cycle reserved for top-level paths into a PE

SET_SYNTH_PARAMS = 	\
			set DESIGN_TARGET  $(DESIGN_TARGET);  \
			set CLK_PERIOD     $(CLK_PERIOD); 	  \
			set TARGET_AREA    $(TARGET_AREA);	  \
			set CLOCK_GATING   $(CLOCK_GATING);	  \
			set RETIME         $(RETIME);		  \
			set REG_MERGE      $(REG_MERGE);	  \
			set INCREMENTAL    $(INCREMENTAL);	  \
			set PRE_PERIOD     $(PRE_PERIOD);	  \
			set BOTTOM_UP      $(BOTTOM_UP);	  \
			set PE_IN_BUDGET   $(PE_IN_BUDGET);


DC_COMMAND_STRING = "$(SET_SYNTH_PARAMS) source -echo -verbose dc_synth.tcl"


synthesize:
	@# Generating defines.sv
	$(VG) --out defines.sv
	dc_shell-t -64bit -x $(DC_COMMAND_STRING) 2>&1 | tee -i compile.log

clean:
	rm -f  *.log
	rm -rf reports
	rm -rf netlist
	rm -f  default.svf
	rm -f  results.txt
	rm -f  defines.sv
	rm -rf FreePDK_45nm
	rm -rf alib-52