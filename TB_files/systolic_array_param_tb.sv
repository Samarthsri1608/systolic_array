`timescale 1ns/1ps

// Parameterized & downscaled verification harness for systolic_array:
// Exercises N=1 (minimal), N=2 (power-of-2 wrap), N=3 & N=5 (non-power-of-2),
// and narrow DATA_WIDTH=4/5 boundary arithmetic.

module sa_param_runner #(
    parameter int DW = 4,
    parameter int N  = 2
) (
    input  logic clk,
    input  logic start_suite,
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

    logic signed [DW-1:0]   tb_A [N-1:0][N-1:0];
    logic signed [DW-1:0]   tb_W [N-1:0][N-1:0];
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

    task automatic run_case(input string tag);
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
            $display("[FAIL] DW=%0d N=%0d %s: ready=%b busy=%b after load_weights",
                     DW, N, tag, ready, busy);
            $fatal(1, "Param ready failure");
        end

        @(negedge clk);
        load_weights = 1'b0;
        start        = 1'b1;
        @(posedge clk);
        #1;
        if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] DW=%0d N=%0d %s: start handshake failed", DW, N, tag);
            $fatal(1, "Param start failure");
        end

        @(negedge clk);
        start = 1'b0;

        for (cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(posedge clk);
            #1;
            if (cyc < EXP_CYCLES + 1) begin
                if (busy !== 1'b1 || done !== 1'b0) begin
                    $display("[FAIL] DW=%0d N=%0d %s: unexpected done/idle at cyc %0d/%0d",
                             DW, N, tag, cyc, EXP_CYCLES);
                    $fatal(1, "Param timing mismatch");
                end
            end else begin
                if (done !== 1'b1 || busy !== 1'b0 || ready !== 1'b1) begin
                    $display("[FAIL] DW=%0d N=%0d %s: completion flags wrong at cyc %0d",
                             DW, N, tag, cyc);
                    $fatal(1, "Param completion failure");
                end
                for (int i = 0; i < N; i++) begin
                    for (int j = 0; j < N; j++) begin
                        if (C_out[i][j] !== exp_C[i][j]) begin
                            $display("[FAIL] DW=%0d N=%0d %s: C_out[%0d][%0d]=%0d != exp %0d",
                                     DW, N, tag, i, j, C_out[i][j], exp_C[i][j]);
                            $fatal(1, "Param data mismatch");
                        end
                    end
                end
            end
        end

        @(negedge clk);
        @(posedge clk);
        #1;
        if (done !== 1'b0) begin
            $display("[FAIL] DW=%0d N=%0d %s: done not 1-cycle pulse", DW, N, tag);
            $fatal(1, "Param done pulse width failure");
        end
    endtask

    initial begin
        suite_done = 1'b0;
        checks_run = 0;
        seed = 32'h1357_0000 + N * 97 + DW;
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

        // Case 1: Boundary MIN_NEG * MIN_NEG
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = {1'b1, {(DW-1){1'b0}}}; // -2^(DW-1)
                tb_W[i][j] = {1'b1, {(DW-1){1'b0}}};
            end
        end
        run_case("min_x_min");

        // Case 2: MIN_NEG * MAX_POS
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = {1'b1, {(DW-1){1'b0}}};
                tb_W[i][j] = {1'b0, {(DW-1){1'b1}}}; // +2^(DW-1)-1
            end
        end
        run_case("min_x_max");

        // Case 3: Identity weights
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = $signed((i * N + j + 1));
                tb_W[i][j] = (i == j) ? $signed({{(DW-1){1'b0}}, 1'b1}) : '0;
            end
        end
        run_case("identity");

        // Case 4: Random trials
        for (int t = 0; t < 15; t++) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    tb_A[i][j] = $signed($urandom(seed));
                    tb_W[i][j] = $signed($urandom(seed));
                end
            end
            run_case($sformatf("rand_%0d", t));
        end

        suite_done = 1'b1;
    end
endmodule

module systolic_array_param_tb;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic start_suite = 1'b0;
    logic d1, d2, d3, d5;
    int c1, c2, c3, c5;

    sa_param_runner #(.DW(4), .N(1)) r_n1 (.clk(clk), .start_suite(start_suite), .suite_done(d1), .checks_run(c1));
    sa_param_runner #(.DW(4), .N(2)) r_n2 (.clk(clk), .start_suite(start_suite), .suite_done(d2), .checks_run(c2));
    sa_param_runner #(.DW(5), .N(3)) r_n3 (.clk(clk), .start_suite(start_suite), .suite_done(d3), .checks_run(c3));
    sa_param_runner #(.DW(4), .N(5)) r_n5 (.clk(clk), .start_suite(start_suite), .suite_done(d5), .checks_run(c5));

    initial begin
        $dumpfile("systolic_array_param_tb.vcd");
        $dumpvars(0, systolic_array_param_tb);
        #10;
        start_suite = 1'b1;
        wait (d1 && d2 && d3 && d5);
        $display("[PASS] systolic_array_param_tb: N=1(%0d), N=2(%0d), N=3(%0d), N=5(%0d) checks passed",
                 c1, c2, c3, c5);
        $finish;
    end

endmodule
