`timescale 1ns/1ps
//==========================================================================
// sa_pe.v -- Processing Element for an output-stationary systolic array
//            with ZERO-SKIPPING (sparsity-aware gating).
//
//  Dataflow (output-stationary):
//    * Activation 'a' flows left -> right  (registered, passed to a_out)
//    * Weight     'b' flows top  -> bottom (registered, passed to b_out)
//    * Each PE accumulates  acc += a*b  while 'en' (valid) is high.
//
//  ZERO-SKIPPING:
//    * If either operand is zero, the multiplier inputs are gated to 0 and
//      the accumulator is NOT updated (acc holds). This removes switching
//      activity in the multiply path on sparse data. A per-PE 'mac_active'
//      pulse is exposed for profiling effective (non-skipped) MAC use.
//
//  DSP48E1 PACKING NOTE (important for Vivado):
//    The accumulator uses a SYNCHRONOUS clear (clr) and has NO asynchronous
//    reset. The DSP48E1's P (accumulator) register only supports a
//    synchronous reset, so an async reset on 'acc' forces Vivado to pull the
//    multiply+accumulate out into fabric LUTs (this actually happened: 0 DSPs,
//    ~2000 LUTs). With a sync-clear accumulator + the (* use_dsp *) hint,
//    each PE maps cleanly to one DSP48E1. The control/datapath regs
//    (a_out/b_out/mac_active) keep their async reset.
//
//  Parametric widths:  DATA_W (operands, signed)  ACC_W (accumulator).
//==========================================================================
module sa_pe #(
    parameter DATA_W = 8,
    parameter ACC_W  = 32
)(
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  clr,        // SYNCHRONOUS accumulator clear
    input  wire                  en,         // operand valid this cycle
    input  wire signed [DATA_W-1:0] a_in,    // activation from left
    input  wire signed [DATA_W-1:0] b_in,    // weight from top
    output reg  signed [DATA_W-1:0] a_out,   // activation to right
    output reg  signed [DATA_W-1:0] b_out,   // weight to bottom
    output reg  signed [ACC_W-1:0]  acc,     // accumulated partial sum
    output reg                      mac_active // 1 when a real (non-skipped) MAC happened
);
    // zero detection (sparsity)
    wire a_zero = (a_in == {DATA_W{1'b0}});
    wire b_zero = (b_in == {DATA_W{1'b0}});
    wire skip   = a_zero | b_zero;
    wire do_mac = en & ~skip;

    // gated product (zero-skip). (* use_dsp *) hints Vivado to map to DSP48E1.
    wire signed [DATA_W-1:0] a_g = do_mac ? a_in : {DATA_W{1'b0}};
    wire signed [DATA_W-1:0] b_g = do_mac ? b_in : {DATA_W{1'b0}};
    (* use_dsp = "yes" *) wire signed [2*DATA_W-1:0] prod = a_g * b_g;
    wire signed [ACC_W-1:0] prod_ext =
        {{(ACC_W-2*DATA_W){prod[2*DATA_W-1]}}, prod};

    // ---- systolic propagation + activity flag: asynchronous reset ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_out      <= {DATA_W{1'b0}};
            b_out      <= {DATA_W{1'b0}};
            mac_active <= 1'b0;
        end else begin
            a_out      <= a_in;   // always propagate to keep array correct
            b_out      <= b_in;
            mac_active <= do_mac;
        end
    end

    // ---- accumulator: synchronous clear only (no async reset) ----
    // This is what allows the MAC to pack into a DSP48E1 in Vivado.
    initial acc = {ACC_W{1'b0}};   // defined power-up value (sim + FPGA INIT)
    always @(posedge clk) begin
        if (clr)
            acc <= {ACC_W{1'b0}};
        else if (do_mac)
            acc <= acc + prod_ext;
    end
endmodule
