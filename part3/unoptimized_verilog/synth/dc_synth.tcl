# Simple synthesis script to use FreePDK/45nm libraries
file mkdir reports
file mkdir netlist
remove_design -all
define_design_lib FreePDK_45nm -path "FreePDK_45nm"
set_host_options -max_cores 16

#####################
# Config Variables
#####################

#####################
# Path Variables
#####################
set SYN  /cad/synopsys/syn/M-2016.12-SP2/libraries/syn/
set OPENCELL_45 ./lib/

#####################
# Set Design Library
#####################
set link_library [list NangateOpenCellLibrary.db dw_foundation.sldb]
set target_library [list NangateOpenCellLibrary.db]
set synthetic_library [list  dw_foundation.sldb]
set dw_lib     $SYN
set sym_lib    $OPENCELL_45
set target_lib $OPENCELL_45
set search_path [list ./ ../rtl/  $dw_lib $target_lib $sym_lib ../params/ ]

###################
# Read Design
###################
set file_list [list \
    ./defines.sv \
    ../logical/buffer.sv \
    ../logical/controller.sv \
    ../logical/instruction_memory.sv \
    ../logical/processing_element.sv \
    ../logical/pe_mult.sv \
    ../logical/top.sv \
    ./macros/array.sv \
]
analyze -library FreePDK_45nm -format sverilog $file_list
elaborate ${DESIGN_TARGET} -architecture verilog -library FreePDK_45nm
link

# The memories are empty placeholders here, so nothing appears to read the
# output memory. Without this, synthesis removes the PEs that feed it and
# reports an area and power far below the real design.
set_dont_touch [get_cells u_buffer/u_output_mem]


##################################
# Constraints File
##################################
set CLK  "clk"
set RST  "rst_n"

# PRE_PERIOD > 0 runs the first compile at that (shorter) period and then
# re-optimizes incrementally at CLK_PERIOD; see "Final compile at CLK_PERIOD"
# below. The constraints are the same in both passes; only the clock period
# (and the input delays derived from it) differ, and every report and
# results.txt use CLK_PERIOD.
if {![info exists PRE_PERIOD]} { set PRE_PERIOD 0 }
if {$PRE_PERIOD > 0} { set SYN_PERIOD $PRE_PERIOD } else { set SYN_PERIOD $CLK_PERIOD }

create_clock $CLK -period $SYN_PERIOD
set_wire_load_model -name 1K_hvratio_1_4
set_wire_load_mode top
set_max_fanout 4.0 [get_ports "*" -filter {@port_direction != out} ]
set all_inputs_wo_rst_clk [remove_from_collection [remove_from_collection [all_inputs] [get_port $CLK]] [get_port $RST]]
set_input_delay -clock $CLK [ expr $SYN_PERIOD*3/4 ] $all_inputs_wo_rst_clk
set_driving_cell -lib_cell "INV_X1" -pin "ZN" [ get_ports "*" -filter {@port_direction == in} ]
set_input_delay -clock $CLK 0 instruction_count
set_max_area $TARGET_AREA
remove_driving_cell $RST
set_drive 0 $RST
set_dont_touch_network $RST


##########################################
# Synthesize Design (Optimize for Timing)
##########################################
# Register retiming (RETIME=1, default) lets DC move flops to meet timing, but
# moving a flop past a point where its signal fans out duplicates it once per
# branch (Run A: PE registers grew 5.7x). RETIME=0 keeps exactly the flops in
# the RTL, for designs that are already pipelined by hand.
#
# RETIME=2 runs pipeline retiming only on pe_mult, the PEs' feed-forward
# multiplier pipeline. DC aborts pipeline retiming on any design containing a
# feedback loop (the accumulator), so it must be scoped to that module; pe_mult
# is kept as its own block so the scope survives ungrouping. Every flop except
# pe_mult's two middle registers (mpipe*) is dont_retime, so the multiplier is
# split across cycles without touching the accumulator, output, instruction
# or controller registers.
#
# RETIME=3 is RETIME=1 with the PEs' accumulator and output registers marked
# dont_retime. Every run without retiming finished 0.10-0.17 ns over its
# target (even at a relaxed 2.0 ns), while every run with it closed; but
# retiming the accumulator is what duplicated registers in Run A. This keeps
# retiming's final timing fixes everywhere else.
if {![info exists RETIME]} { set RETIME 1 }
if {$RETIME == 3} {
    set_optimize_registers true -design ${DESIGN_TARGET}
    set_dont_retime [get_cells -hierarchical -filter "is_sequential==true && (full_name=~*acc_q_reg* || full_name=~*out_q_reg*)"] true
    set RETIME_FLAG "-retime"
} elseif {$RETIME == 2} {
    set_optimize_registers false -design ${DESIGN_TARGET}
    set_optimize_registers true -design pe_mult
    set_ungroup [get_designs pe_mult] false
    set_dont_retime [get_cells -hierarchical -filter "is_sequential==true"] true
    set_dont_retime [get_cells -hierarchical -filter "is_sequential==true && full_name=~*mpipe*"] false
    set RETIME_FLAG "-retime"
} elseif {$RETIME} {
    set_optimize_registers true -design ${DESIGN_TARGET}
    set RETIME_FLAG "-retime"
} else {
    set_optimize_registers false -design ${DESIGN_TARGET}
    set RETIME_FLAG ""
}

# REG_MERGE=0 keeps every PE's own copy of registers that hold the same value
# in all PEs (the broadcast vector operand, the instruction and decode
# pipelines). DC otherwise merges them into one flop per bit, which then
# drives every PE's multiplier and accumulator logic through a large buffer
# tree inside the cycle; the tree grows with PE_COUNT. Unmerged, the broadcast
# fanout sits on register-to-register paths that have a whole cycle to spare.
if {![info exists REG_MERGE]} { set REG_MERGE 1 }
if {!$REG_MERGE} {
    set compile_enable_register_merging false
}

# compile_ultra needs DC-Expert licenses. If the class pool is full, DC skips
# it and still writes (meaningless, area 0) reports, so wait for them instead.
# With max_cores 16 (set above) the multicore compile takes 2 DC-Expert
# licenses, so reserve both here. Waiting for only one let a run start, then
# fail when compile_ultra asked for the second one and the pool was full
# (SEC-50). 2 is also the most each group may hold.
while {[get_license -quantity 2 DC-Expert] == 0} {
    echo "Waiting for 2 DC-Expert licenses..."
    sh sleep 120
}
echo "DC-Expert licenses acquired"

# POWER SAVING 2 of 2 (clock gating), paired with the PE's per-register write
# enables: power 18.84 -> 15.96 mW, area -13%, FoM 2,528 -> 1,861.
# Optional clock gating (make synthesize CLOCK_GATING=1). Registers that share
# an enable get one integrated clock-gating cell, so the main clock drives a
# few gates instead of every flop, and gated branches only toggle when written.
if {![info exists CLOCK_GATING]} { set CLOCK_GATING 0 }
if {$CLOCK_GATING} {
    set_clock_gating_style -sequential_cell latch -positive_edge_logic {integrated} \
        -control_point before -minimum_bitwidth 4
    set GATE_FLAG "-gate_clock"
} else {
    set GATE_FLAG ""
}

# BOTTOM_UP=1: compile one processing_element by itself first, then keep it
# fixed (dont_touch) while the top-level compile handles the controller,
# buffer and wiring. All PE instances share that one compiled PE. Both
# compiles use the same CLK_PERIOD: the clock is never tightened.
#
# Why: a flat compile of 32 PEs has always landed 0.10-0.27 ns over its target,
# with the worst path inside a PE's multiplier. Compiling one PE alone gives DC
# a much smaller problem for those paths.
#
# The PE's boundary is nearly register to register: its output is the out_q
# register, and every input passes through at most a small mux before a
# register. PE_IN_BUDGET (default 0.4) is the share of the cycle left for the
# top-level paths that reach a PE input (the broadcast buffer tree to all
# PEs); it only shapes the PE compile. The reported timing comes from the
# full design at the top level with the given constraints, so a budget that
# was too generous shows up as a violation there instead of hiding it.
if {![info exists BOTTOM_UP]} { set BOTTOM_UP 0 }
if {![info exists PE_IN_BUDGET]} { set PE_IN_BUDGET 0.4 }
if {$BOTTOM_UP} {
    # The PE has no parameters, so every instance elaborates to this one design.
    set PE_DESIGN processing_element
    echo "Bottom-up: compiling $PE_DESIGN on its own at $CLK_PERIOD ns"
    current_design $PE_DESIGN
    create_clock $CLK -period $CLK_PERIOD
    set_wire_load_model -name 1K_hvratio_1_4
    set_wire_load_mode top
    set pe_inputs [remove_from_collection [remove_from_collection [all_inputs] [get_port $CLK]] [get_port $RST]]
    set_driving_cell -lib_cell "INV_X1" -pin "ZN" $pe_inputs
    set_input_delay -clock $CLK [ expr $CLK_PERIOD*$PE_IN_BUDGET ] $pe_inputs
    set_output_delay -clock $CLK 0 [all_outputs]
    set_drive 0 $RST
    set_dont_touch_network $RST
    eval compile_ultra -timing_high_effort_script $GATE_FLAG
    current_design ${DESIGN_TARGET}
    link
    set_dont_touch [get_cells -hierarchical -filter "ref_name==$PE_DESIGN"]
}

eval compile_ultra $RETIME_FLAG -timing_high_effort_script $GATE_FLAG

# Final compile at CLK_PERIOD (only when PRE_PERIOD > 0).
# A compile at a period close to what the design can reach has, in every run
# so far, finished 0.10-0.17 ns over it (Run J at 1.25 ns ended at 1.42 ns,
# while the same RTL reached 1.20 ns when asked for 1.10 ns): the
# architectures DC picks for a looser target turn out slower than it
# estimated. Compiling first at a shorter period makes it pick the fast ones;
# the incremental compile then re-optimizes the netlist (recovering area and
# power where there is slack) under the real constraints at CLK_PERIOD.
if {$PRE_PERIOD > 0} {
    create_clock $CLK -period $CLK_PERIOD
    set_input_delay -clock $CLK [ expr $CLK_PERIOD*3/4 ] $all_inputs_wo_rst_clk
    set_input_delay -clock $CLK 0 instruction_count
    echo "Re-optimizing at CLK_PERIOD = $CLK_PERIOD (first compile was at $PRE_PERIOD)"
    compile_ultra -incremental
}

# INCREMENTAL=1: up to two more incremental compiles at CLK_PERIOD while the
# worst slack is negative and still improving.
proc worst_slack {} {
    set s 0
    catch { set s [get_attribute [get_timing_paths -max_paths 1] slack] }
    if {$s == ""} { set s 0 }
    return $s
}
if {![info exists INCREMENTAL]} { set INCREMENTAL 0 }
if {$INCREMENTAL} {
    # With BOTTOM_UP the PEs are still dont_touch, so these passes could not
    # fix a path inside a PE (where a small miss is most likely). Release them
    # so DC can fix paths anywhere; the clock and constraints stay the same.
    if {$BOTTOM_UP && [worst_slack] < 0} {
        set_dont_touch [get_cells -hierarchical -filter "ref_name==$PE_DESIGN"] false
    }
    for {set pass 1} {$pass <= 2} {incr pass} {
        set wns [worst_slack]
        echo "Worst slack before incremental pass $pass: $wns"
        if {$wns >= 0} { break }
        compile_ultra -incremental
        if {[worst_slack] <= $wns + 0.005} {
            echo "Incremental pass $pass did not improve the worst slack; stopping"
            break
        }
    }
    echo "Worst slack after incremental passes: [worst_slack]"
}


##########################
# Generate Reports 
##########################
redirect "reports/design_report" { report_design }
check_design
redirect "reports/design_check" {check_design }
report_area 
redirect "reports/area_report" { report_area }
report_area -hierarchy
redirect "reports/area_report_hier" { report_area -hierarchy }
report_power
redirect "reports/power_report" { report_power -analysis_effort hi }
report_timing
redirect "reports/timing_report_maxsm" { report_timing -significant_digits 4 }
report_qor
redirect "reports/qor_report" { report_qor }
check_error
redirect "reports/error_checking_report" { check_error }
redirect "reports/clock_gating_report" { report_clock_gating }

###################################
# Save the Design DataBase
###################################
write -format verilog -hierarchy -output "netlist/top.mapped.v"

#Concise Results in a singular file
echo $CLK_PERIOD >> results.txt
sh cat reports/error_checking_report >> results.txt
sh grep -i slack reports/timing_report_maxsm >> results.txt
sh cat reports/power_report | grep Total >> results.txt
sh cat reports/power_report | grep Cell | grep Leakage >> results.txt
sh cat reports/area_report | grep Total | grep cell >> results.txt

exit 





