`timescale 1ns/1ps

// Scaling verification & benchmarking for 8x8 and 16x16 systolic arrays (DATA_WIDTH = 8).

module sa_scale_runner #(
    parameter int DW = 8,
    parameter int N  = 8
) (
    input  logic clk,
    input  logic start_suite,
    input  logic print_sample,
    output logic suite_done,
    output int   checks_run
);
    localparam int EXP_CYCLES = N * (2 * N + 1);

    logic rst_n;
    logic load_weights;
    logic start;
    logic signed [DW-1:0]   A_in    [N-1:0][N-1:0];
    logic signed [DW-1:0]   weights [N-1:0][N-1:0];
    logic signed [4*DW-1:0] C_out   [N-1:0][N-1:0];
    logic ready, busy, done;

    systolic_array #(
        .DATA_WIDTH(DW),
        .N(N)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .load_weights(load_weights),
        .start(start),
        .A_in(A_in),
        .weights(weights),
        .C_out(C_out),
        .ready(ready),
        .busy(busy),
        .done(done)
    );

    logic signed [DW-1:0]   tb_A  [N-1:0][N-1:0];
    logic signed [DW-1:0]   tb_W  [N-1:0][N-1:0];
    logic signed [4*DW-1:0] exp_C [N-1:0][N-1:0];
    int unsigned seed;

    task automatic compute_exp();
        longint acc;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                acc = 0;
                for (int k = 0; k < N; k++) begin
                    acc += longint'($signed(tb_A[i][k])) * longint'($signed(tb_W[k][j]));
                end
                exp_C[i][j] = acc[4*DW-1:0];
            end
        end
    endtask

    task automatic run_case(input logic show_mat, input string tag);
        int cyc;
        checks_run++;
        compute_exp();

        @(negedge clk);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = tb_A[i][j];
                weights[i][j] = tb_W[i][j];
            end
        end
        load_weights = 1'b1;
        start        = 1'b0;
        @(posedge clk);
        #1;
        if (ready !== 1'b1 || busy !== 1'b0) begin
            $display("[FAIL] %0dx%0d %s: ready=%b busy=%b after load_weights",
                     N, N, tag, ready, busy);
            $fatal(1, "Scale weight load failure");
        end

        @(negedge clk);
        load_weights = 1'b0;
        start        = 1'b1;
        @(posedge clk);
        #1;
        if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %0dx%0d %s: start handshake failed", N, N, tag);
            $fatal(1, "Scale start handshake failure");
        end

        @(negedge clk);
        start = 1'b0;

        for (cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(posedge clk);
            #1;
            if (cyc < EXP_CYCLES + 1) begin
                if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
                    $display("[FAIL] %0dx%0d %s: premature status change at cyc %0d/%0d",
                             N, N, tag, cyc, EXP_CYCLES);
                    $fatal(1, "Scale mid-run failure");
                end
            end else begin
                if (done !== 1'b1 || busy !== 1'b0 || ready !== 1'b1) begin
                    $display("[FAIL] %0dx%0d %s: completion flags mismatch at cyc %0d",
                             N, N, tag, cyc);
                    $fatal(1, "Scale completion failure");
                end
                for (int i = 0; i < N; i++) begin
                    for (int j = 0; j < N; j++) begin
                        if (C_out[i][j] !== exp_C[i][j]) begin
                            $display("[FAIL] %0dx%0d %s: C_out[%0d][%0d]=%0d != exp %0d",
                                     N, N, tag, i, j, C_out[i][j], exp_C[i][j]);
                            $fatal(1, "Scale data mismatch");
                        end
                    end
                end
            end
        end

        if (show_mat) begin
            $display("=== %0dx%0d (%0d PEs) REAL INPUT CASE: %s | Completed in %0d cycles ===",
                     N, N, N * N, tag, EXP_CYCLES);
            $display("  Corner/Diagonal samples: C[0][0]=%0d, C[0][N-1]=%0d, C[N-1][0]=%0d, C[N-1][N-1]=%0d",
                     C_out[0][0], C_out[0][N-1], C_out[N-1][0], C_out[N-1][N-1]);
            if (N == 8) begin
                $display("  Full 8x8 C_out:");
                for (int i = 0; i < N; i++) begin
                    $display("    [%6d, %6d, %6d, %6d, %6d, %6d, %6d, %6d]",
                             C_out[i][0], C_out[i][1], C_out[i][2], C_out[i][3],
                             C_out[i][4], C_out[i][5], C_out[i][6], C_out[i][7]);
                end
            end
        end

        @(negedge clk);
        @(posedge clk);
        #1;
        if (done !== 1'b0) begin
            $display("[FAIL] %0dx%0d %s: done not 1-cycle pulse", N, N, tag);
            $fatal(1, "Scale done pulse failure");
        end
    endtask

    initial begin
        suite_done = 1'b0;
        checks_run = 0;
        seed = 32'h8016_0000 + N;
        rst_n = 1'b0;
        load_weights = 1'b0;
        start = 1'b0;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = '0;
                weights[i][j] = '0;
                tb_A[i][j]    = '0;
                tb_W[i][j]    = '0;
            end
        end

        wait (start_suite === 1'b1);
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // 1. Identity test
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = $signed(((i * N + j) % 120) - 60);
                tb_W[i][j] = (i == j) ? 8'sd1 : 8'sd0;
            end
        end
        run_case(1'b0, "identity");

        // 2. Signed extrema (-128 * -128 across N elements)
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = -8'sd128;
                tb_W[i][j] = -8'sd128;
            end
        end
        run_case(1'b0, "min_neg_extrema");

        // 3. Deterministic structured INT8 workload
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = $signed(((i + 1) * 5) - ((j + 1) * 3));
                tb_W[i][j] = $signed(((i - j) * 2) + ((i == j) ? 7 : -1));
            end
        end
        run_case(print_sample, "structured_int8");

        // 4. Random INT8 stress trials
        for (int t = 0; t < 5; t++) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    tb_A[i][j] = $signed($urandom(seed));
                    tb_W[i][j] = $signed($urandom(seed));
                end
            end
            run_case(1'b0, $sformatf("rand_%0d", t));
        end

        suite_done = 1'b1;
    end
endmodule

module systolic_array_scale_tb;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic start_8 = 1'b0, start_16 = 1'b0;
    logic d8, d16;
    int c8, c16;

    sa_scale_runner #(.DW(8), .N(8))  r8  (.clk(clk), .start_suite(start_8),  .print_sample(1'b1), .suite_done(d8),  .checks_run(c8));
    sa_scale_runner #(.DW(8), .N(16)) r16 (.clk(clk), .start_suite(start_16), .print_sample(1'b1), .suite_done(d16), .checks_run(c16));

    initial begin
        #10;
        start_8 = 1'b1;
        wait (d8 === 1'b1);
        start_16 = 1'b1;
        wait (d16 === 1'b1);
        $display("[PASS] systolic_array_scale_tb: 8x8 (%0d checks, 136 cyc/run) and 16x16 (%0d checks, 528 cyc/run) passed with 0 errors",
                 c8, c16);
        $finish;
    end

endmodule
