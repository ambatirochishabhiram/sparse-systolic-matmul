`timescale 1ns/1ps
//==========================================================================
// sa_engine.v -- matrix-multiply engine wrapping the sparse systolic array.
//
//  Computes  C[ROWS][COLS] = A[ROWS][KDEPTH] * B[KDEPTH][COLS]
//  using an output-stationary, zero-skipping systolic array.
//
//  USAGE
//    1) Load operands while idle:
//         - set load_a=1, a_row/a_col index, a_data -> writes A[a_row][a_col]
//         - set load_b=1, b_row/b_col index, b_data -> writes B[b_row][b_col]
//    2) Pulse 'start'. Engine clears accumulators and streams skewed
//       operands into the array. 'busy' is high during compute.
//    3) On 'done', read results from c_data using c_row/c_col select.
//       c_data = C[c_row][c_col]  (registered read).
//
//  TIMING (skewed dataflow)
//    a_west[i] at cycle T = A[i][T-i]      (row i delayed i cycles)
//    b_north[j] at cycle T = B[T-j][j]     (col j delayed j cycles)
//    PE(i,j) then sees matching k = T-i-j at every cycle.
//    Out-of-range edges feed 0; zero-skip guarantees no false accumulate,
//    so a single global 'en' covers the whole streaming window.
//
//  All loops are 'generate'/parametric and fully synthesizable.
//==========================================================================
module sa_engine #(
    parameter ROWS    = 4,
    parameter COLS    = 4,
    parameter KDEPTH  = 4,     // shared inner dimension K
    parameter DATA_W  = 8,
    parameter ACC_W   = 32,
    // derived
    parameter IDX_R   = (ROWS  > 1) ? $clog2(ROWS)   : 1,
    parameter IDX_C   = (COLS  > 1) ? $clog2(COLS)   : 1,
    parameter IDX_K   = (KDEPTH> 1) ? $clog2(KDEPTH) : 1
)(
    input  wire                     clk,
    input  wire                     rst_n,

    // ---- operand load interface ----
    input  wire                     load_a,
    input  wire [IDX_R-1:0]         a_row,
    input  wire [IDX_K-1:0]         a_col,
    input  wire signed [DATA_W-1:0] a_data,

    input  wire                     load_b,
    input  wire [IDX_K-1:0]         b_row,
    input  wire [IDX_C-1:0]         b_col,
    input  wire signed [DATA_W-1:0] b_data,

    // ---- control ----
    input  wire                     start,
    output reg                      busy,
    output reg                      done,

    // ---- result read interface ----
    input  wire [IDX_R-1:0]         c_row,
    input  wire [IDX_C-1:0]         c_col,
    output reg  signed [ACC_W-1:0]  c_data,

    // ---- profiling: total non-skipped MACs this run ----
    output reg  [31:0]              mac_count
);
    //----------------------------------------------------------------------
    // Operand storage  (registers; tool may infer RAM for large sizes)
    //----------------------------------------------------------------------
    reg signed [DATA_W-1:0] Amat [0:ROWS-1][0:KDEPTH-1];
    reg signed [DATA_W-1:0] Bmat [0:KDEPTH-1][0:COLS-1];

    always @(posedge clk) begin
        if (load_a) Amat[a_row][a_col] <= a_data;
        if (load_b) Bmat[b_row][b_col] <= b_data;
    end

    //----------------------------------------------------------------------
    // Streaming control FSM
    //----------------------------------------------------------------------
    localparam S_IDLE = 2'd0,
               S_CLR  = 2'd1,
               S_RUN  = 2'd2,
               S_DONE = 2'd3;
    reg [1:0] state;

    // total streaming cycles: last MAC at T = (K-1)+(ROWS-1)+(COLS-1)
    localparam integer RUN_CYCLES = KDEPTH + ROWS + COLS; // a couple extra for margin
    localparam integer TW = (RUN_CYCLES > 1) ? $clog2(RUN_CYCLES+1) : 1;
    reg [TW-1:0] t;

    reg clr_pe;
    reg en_pe;

    //----------------------------------------------------------------------
    // Skewed edge generation (combinational from current t and buffers)
    //----------------------------------------------------------------------
    reg  [ROWS*DATA_W-1:0] a_west;
    reg  [COLS*DATA_W-1:0] b_north;

    integer i, j;
    integer ka, kb;
    always @* begin
        // Unconditional defaults for every assigned signal AND every scratch
        // variable so this block is purely combinational (no inferred latches
        // in Yosys/Vivado on i/j/ka/kb when state != S_RUN).
        a_west  = {ROWS*DATA_W{1'b0}};
        b_north = {COLS*DATA_W{1'b0}};
        i  = 0;
        j  = 0;
        ka = 0;
        kb = 0;
        if (state == S_RUN) begin
            for (i=0; i<ROWS; i=i+1) begin
                ka = t - i;                       // k index for row i activation
                if (ka >= 0 && ka < KDEPTH)
                    a_west[i*DATA_W +: DATA_W] = Amat[i][ka];
            end
            for (j=0; j<COLS; j=j+1) begin
                kb = t - j;                       // k index for col j weight
                if (kb >= 0 && kb < KDEPTH)
                    b_north[j*DATA_W +: DATA_W] = Bmat[kb][j];
            end
        end
    end

    //----------------------------------------------------------------------
    // Array instance
    //----------------------------------------------------------------------
    wire [ROWS*COLS*ACC_W-1:0] acc_flat;
    wire [ROWS*COLS-1:0]       mac_active_flat;

    sa_array #(
        .ROWS(ROWS), .COLS(COLS), .DATA_W(DATA_W), .ACC_W(ACC_W)
    ) u_array (
        .clk(clk), .rst_n(rst_n),
        .clr(clr_pe), .en(en_pe),
        .a_west(a_west), .b_north(b_north),
        .acc_flat(acc_flat),
        .mac_active_flat(mac_active_flat)
    );

    // popcount of active MACs this cycle
    integer p;
    reg [31:0] pc_this;
    always @* begin
        pc_this = 32'd0;
        for (p=0; p<ROWS*COLS; p=p+1)
            pc_this = pc_this + mac_active_flat[p];
    end

    //----------------------------------------------------------------------
    // FSM
    //----------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            t         <= {TW{1'b0}};
            busy      <= 1'b0;
            done      <= 1'b0;
            clr_pe    <= 1'b0;
            en_pe     <= 1'b0;
            mac_count <= 32'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    done   <= 1'b0;
                    clr_pe <= 1'b0;
                    en_pe  <= 1'b0;
                    busy   <= 1'b0;
                    if (start) begin
                        state     <= S_CLR;
                        busy      <= 1'b1;
                        clr_pe    <= 1'b1;     // clear accumulators next edge
                        mac_count <= 32'd0;
                    end
                end
                S_CLR: begin
                    clr_pe <= 1'b0;
                    en_pe  <= 1'b1;
                    t      <= {TW{1'b0}};
                    state  <= S_RUN;
                end
                S_RUN: begin
                    // accumulate active MAC count
                    mac_count <= mac_count + pc_this;
                    if (t == RUN_CYCLES[TW-1:0]) begin
                        en_pe <= 1'b0;
                        state <= S_DONE;
                    end else begin
                        t <= t + 1'b1;
                    end
                end
                S_DONE: begin
                    busy <= 1'b0;
                    done <= 1'b1;
                    state<= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    //----------------------------------------------------------------------
    // Result read (registered)
    //----------------------------------------------------------------------
    always @(posedge clk) begin
        c_data <= acc_flat[(c_row*COLS + c_col)*ACC_W +: ACC_W];
    end
endmodule
