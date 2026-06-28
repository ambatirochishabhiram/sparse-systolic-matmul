//==========================================================================
// tb_sa_engine.v -- self-checking testbench for the sparse systolic engine.
//
//  * Generates pseudo-random signed matrices A (ROWS x K) and B (K x COLS)
//    with a controllable fraction of zeros (sparsity).
//  * Loads them into the engine, runs, and compares every C[i][j] against
//    a golden integer matrix-multiply computed in the testbench.
//  * Runs several randomized trials at different sparsity levels.
//  * Reports the engine's non-skipped MAC count vs the true non-zero MAC
//    count to confirm zero-skipping works.
//==========================================================================
`timescale 1ns/1ps

module tb_sa_engine;
    localparam ROWS   = 4;
    localparam COLS   = 4;
    localparam KDEPTH = 4;
    localparam DATA_W = 8;
    localparam ACC_W  = 32;

    localparam IDX_R = (ROWS  >1)? $clog2(ROWS)  :1;
    localparam IDX_C = (COLS  >1)? $clog2(COLS)  :1;
    localparam IDX_K = (KDEPTH>1)? $clog2(KDEPTH):1;

    reg clk=0, rst_n=0;
    always #5 clk=~clk;

    reg                      load_a, load_b, start;
    reg  [IDX_R-1:0]         a_row;
    reg  [IDX_K-1:0]         a_col;
    reg  signed [DATA_W-1:0] a_data;
    reg  [IDX_K-1:0]         b_row;
    reg  [IDX_C-1:0]         b_col;
    reg  signed [DATA_W-1:0] b_data;
    reg  [IDX_R-1:0]         c_row;
    reg  [IDX_C-1:0]         c_col;
    wire signed [ACC_W-1:0]  c_data;
    wire                     busy, done;
    wire [31:0]              mac_count;

    sa_engine #(
        .ROWS(ROWS), .COLS(COLS), .KDEPTH(KDEPTH),
        .DATA_W(DATA_W), .ACC_W(ACC_W)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .load_a(load_a), .a_row(a_row), .a_col(a_col), .a_data(a_data),
        .load_b(load_b), .b_row(b_row), .b_col(b_col), .b_data(b_data),
        .start(start), .busy(busy), .done(done),
        .c_row(c_row), .c_col(c_col), .c_data(c_data),
        .mac_count(mac_count)
    );

    // golden / stimulus storage
    reg signed [DATA_W-1:0] A [0:ROWS-1][0:KDEPTH-1];
    reg signed [DATA_W-1:0] B [0:KDEPTH-1][0:COLS-1];
    reg signed [ACC_W-1:0]  Cgold [0:ROWS-1][0:COLS-1];

    integer i,j,k;
    integer errors;
    integer nz_macs;     // true non-zero MAC count
    integer trial;
    integer seed;

    // generate sparse random matrices; zero_pct in 0..100
    task gen_matrices(input integer zero_pct);
        integer r,c,kk;
        reg [7:0] v;
        begin
            for (r=0;r<ROWS;r=r+1)
              for (kk=0;kk<KDEPTH;kk=kk+1) begin
                if (($random(seed)%100+100)%100 < zero_pct) A[r][kk]=0;
                else begin v=$random(seed); A[r][kk]=$signed(v[5:0]) - 6'sd0; end
              end
            for (kk=0;kk<KDEPTH;kk=kk+1)
              for (c=0;c<COLS;c=c+1) begin
                if (($random(seed)%100+100)%100 < zero_pct) B[kk][c]=0;
                else begin v=$random(seed); B[kk][c]=$signed(v[5:0]); end
              end
        end
    endtask

    task compute_golden;
        integer r,c,kk;
        begin
            nz_macs=0;
            for (r=0;r<ROWS;r=r+1)
              for (c=0;c<COLS;c=c+1) begin
                Cgold[r][c]=0;
                for (kk=0;kk<KDEPTH;kk=kk+1) begin
                    Cgold[r][c]=Cgold[r][c]+A[r][kk]*B[kk][c];
                    if (A[r][kk]!=0 && B[kk][c]!=0) nz_macs=nz_macs+1;
                end
              end
        end
    endtask

    task load_engine;
        integer r,c,kk;
        begin
            // load A
            for (r=0;r<ROWS;r=r+1)
              for (kk=0;kk<KDEPTH;kk=kk+1) begin
                @(negedge clk);
                load_a=1; a_row=r[IDX_R-1:0]; a_col=kk[IDX_K-1:0]; a_data=A[r][kk];
              end
            @(negedge clk); load_a=0;
            // load B
            for (kk=0;kk<KDEPTH;kk=kk+1)
              for (c=0;c<COLS;c=c+1) begin
                @(negedge clk);
                load_b=1; b_row=kk[IDX_K-1:0]; b_col=c[IDX_C-1:0]; b_data=B[kk][c];
              end
            @(negedge clk); load_b=0;
        end
    endtask

    task run_and_check(input integer zero_pct);
        integer r,c;
        reg signed [ACC_W-1:0] got;
        begin
            gen_matrices(zero_pct);
            compute_golden;
            load_engine;
            // start
            @(negedge clk); start=1;
            @(negedge clk); start=0;
            // wait for done
            wait(done==1'b1);
            @(negedge clk);
            // read out all C
            for (r=0;r<ROWS;r=r+1)
              for (c=0;c<COLS;c=c+1) begin
                @(negedge clk);
                c_row=r[IDX_R-1:0]; c_col=c[IDX_C-1:0];
                @(negedge clk);   // 1 cycle registered read latency
                got=c_data;
                if (got !== Cgold[r][c]) begin
                    $display("  MISMATCH C[%0d][%0d] got=%0d exp=%0d",r,c,got,Cgold[r][c]);
                    errors=errors+1;
                end
              end
            $display("  trial sparsity=%0d%%  nz_macs(golden)=%0d  engine_mac_count=%0d  %s",
                     zero_pct, nz_macs, mac_count,
                     (mac_count==nz_macs)?"[zero-skip OK]":"[MAC-COUNT MISMATCH]");
            if (mac_count!=nz_macs) errors=errors+1;
        end
    endtask

    initial begin
        $dumpfile("tb_sa_engine.vcd");
        $dumpvars(0, tb_sa_engine);
        load_a=0; load_b=0; start=0; a_row=0;a_col=0;a_data=0;
        b_row=0;b_col=0;b_data=0;c_row=0;c_col=0;
        errors=0; seed=32'hC0FFEE01;

        rst_n=0; repeat(4) @(negedge clk); rst_n=1;
        @(negedge clk);

        $display("================ SYSTOLIC ENGINE TEST ================");
        $display("Config: %0dx%0d array, K=%0d, DATA_W=%0d, ACC_W=%0d",
                  ROWS,COLS,KDEPTH,DATA_W,ACC_W);

        for (trial=0; trial<6; trial=trial+1) begin
            run_and_check( (trial*15) );   // 0,15,30,45,60,75 % sparsity
        end

        // extreme cases
        run_and_check(0);     // dense
        run_and_check(100);   // all-zero -> C all zero, 0 macs

        $display("======================================================");
        if (errors==0) begin
            $display(" SYSTOLIC ENGINE TEST: *** PASS *** (all trials match)");
        end else begin
            $display(" SYSTOLIC ENGINE TEST: *** FAIL *** errors=%0d", errors);
            $fatal(1);
        end
        $display("======================================================");
        $finish;
    end

    // global timeout
    initial begin
        #2_000_000;
        $display("TIMEOUT");
        $fatal(1);
    end
endmodule
