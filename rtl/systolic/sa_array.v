`timescale 1ns/1ps
//==========================================================================
// sa_array.v -- ROWS x COLS output-stationary systolic array of sa_pe.
//
//  Computes a tile of  C[ROWS][COLS] = A[ROWS][K] * B[K][COLS]
//  by streaming K cycles of skewed operands:
//      * West edge  : a_in[row]  = A[row][k]   (activations, left->right)
//      * North edge : b_in[col]  = B[k][col]   (weights,     top->bottom)
//
//  The caller is responsible for time-skewing the edge inputs so that
//  PE(i,j) sees the correctly aligned A[i][k] and B[k][j]. The sa_engine
//  wrapper does this automatically.
//
//  Each PE keeps its own output-stationary accumulator C[i][j], read out
//  in parallel via the flattened 'acc_flat' bus.
//==========================================================================
module sa_array #(
    parameter ROWS   = 4,
    parameter COLS   = 4,
    parameter DATA_W = 8,
    parameter ACC_W  = 32
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          clr,    // clear all accumulators
    input  wire                          en,     // global compute enable

    // West edge activation inputs (one per row)
    input  wire [ROWS*DATA_W-1:0]        a_west,
    // North edge weight inputs (one per col)
    input  wire [COLS*DATA_W-1:0]        b_north,

    // Flattened accumulator outputs: index = (r*COLS + c)
    output wire [ROWS*COLS*ACC_W-1:0]    acc_flat,
    // Flattened per-PE non-skipped MAC activity (for utilisation profiling)
    output wire [ROWS*COLS-1:0]          mac_active_flat
);
    // Interconnect wires: horizontal (a) and vertical (b)
    // a_h[r][c] feeds PE(r,c); a_h[r][0] = west input
    wire signed [DATA_W-1:0] a_h [0:ROWS-1][0:COLS];
    wire signed [DATA_W-1:0] b_v [0:ROWS][0:COLS-1];

    genvar r, c;
    generate
        // hook up west/north edges
        for (r=0; r<ROWS; r=r+1) begin : WEST
            assign a_h[r][0] = a_west[r*DATA_W +: DATA_W];
        end
        for (c=0; c<COLS; c=c+1) begin : NORTH
            assign b_v[0][c] = b_north[c*DATA_W +: DATA_W];
        end

        for (r=0; r<ROWS; r=r+1) begin : ROW
            for (c=0; c<COLS; c=c+1) begin : COL
                wire signed [ACC_W-1:0] acc_rc;
                wire                    mac_rc;

                sa_pe #(.DATA_W(DATA_W), .ACC_W(ACC_W)) pe (
                    .clk(clk), .rst_n(rst_n),
                    .clr(clr), .en(en),
                    .a_in (a_h[r][c]),
                    .b_in (b_v[r][c]),
                    .a_out(a_h[r][c+1]),
                    .b_out(b_v[r+1][c]),
                    .acc  (acc_rc),
                    .mac_active(mac_rc)
                );

                assign acc_flat[(r*COLS+c)*ACC_W +: ACC_W] = acc_rc;
                assign mac_active_flat[r*COLS+c]           = mac_rc;
            end
        end
    endgenerate
endmodule
