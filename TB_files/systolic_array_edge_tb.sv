`timescale 1ns/1ps

// Edge-case, breaking-condition, and real-input verification for systolic_array.

module sa_overflow_probe #(
    parameter int DW = 2,
    parameter int N  = 32
) (
    input  logic clk,
    input  logic trigger,
    output logic probe_done,
    output logic signed [4*DW-1:0] corner_c00,
    output logic signed [4*DW-1:0] expected_untruncated_sum
);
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

    initial begin
        probe_done = 1'b0;
        corner_c00 = '0;
        expected_untruncated_sum = '0;
        rst_n = 1'b0;
        load_weights = 1'b0;
        start = 1'b0;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = {1'b1, {(DW-1){1'b0}}}; // -2^(DW-1)
                weights[i][j] = {1'b1, {(DW-1){1'b0}}}; // -2^(DW-1)
            end
        end

        wait (trigger === 1'b1);
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        @(negedge clk);
        load_weights = 1'b1;
        @(posedge clk);
        @(negedge clk);
        load_weights = 1'b0;
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;

        wait (done === 1'b1);
        #1;
        corner_c00 = C_out[0][0];
        probe_done = 1'b1;
    end
endmodule

module systolic_array_edge_tb;

    localparam int DW = 8;
    localparam int N  = 4;
    localparam int EXP_CYCLES = N * (2 * N + 1); // 36

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n;
    logic load_weights;
    logic start;
    logic signed [DW-1:0]   A_in    [N-1:0][N-1:0];
    logic signed [DW-1:0]   weights [N-1:0][N-1:0];
    logic signed [4*DW-1:0] C_out   [N-1:0][N-1:0];
    logic ready, busy, done;

    systolic_array #(.DATA_WIDTH(DW), .N(N)) dut (
        .clk(clk), .rst_n(rst_n),
        .load_weights(load_weights), .start(start),
        .A_in(A_in), .weights(weights), .C_out(C_out),
        .ready(ready), .busy(busy), .done(done)
    );

    // Minimal DW=1, N=1 instance to test degenerate 1-bit signed arithmetic
    logic d1_rst_n, d1_lw, d1_start, d1_ready, d1_busy, d1_done;
    logic signed [0:0] d1_A [0:0][0:0];
    logic signed [0:0] d1_W [0:0][0:0];
    logic signed [3:0] d1_C [0:0][0:0];

    systolic_array #(.DATA_WIDTH(1), .N(1)) dut_dw1_n1 (
        .clk(clk), .rst_n(d1_rst_n),
        .load_weights(d1_lw), .start(d1_start),
        .A_in(d1_A), .weights(d1_W), .C_out(d1_C),
        .ready(d1_ready), .busy(d1_busy), .done(d1_done)
    );

    // Overflow boundary probes: DW=2 -> 8-bit signed C_out (max +127)
    // N=31 fits (31 * 4 = +124), N=32 overflows (32 * 4 = +128 -> wraps to -128)
    logic ovf_trig = 1'b0;
    logic ovf31_done, ovf32_done;
    logic signed [7:0] ovf31_c00, ovf32_c00;
    logic signed [7:0] ovf31_unused, ovf32_unused;

    sa_overflow_probe #(.DW(2), .N(31)) probe_n31 (
        .clk(clk), .trigger(ovf_trig), .probe_done(ovf31_done),
        .corner_c00(ovf31_c00), .expected_untruncated_sum(ovf31_unused)
    );
    sa_overflow_probe #(.DW(2), .N(32)) probe_n32 (
        .clk(clk), .trigger(ovf_trig), .probe_done(ovf32_done),
        .corner_c00(ovf32_c00), .expected_untruncated_sum(ovf32_unused)
    );

    logic signed [DW-1:0]   tb_A [N-1:0][N-1:0];
    logic signed [DW-1:0]   tb_W [N-1:0][N-1:0];
    logic signed [4*DW-1:0] exp_C [N-1:0][N-1:0];
    int pass_cnt = 0;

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

    task automatic set_row_A(
        input int r,
        input logic signed [DW-1:0] v0, v1, v2, v3
    );
        tb_A[r][0] = v0; tb_A[r][1] = v1; tb_A[r][2] = v2; tb_A[r][3] = v3;
    endtask

    task automatic set_row_W(
        input int r,
        input logic signed [DW-1:0] v0, v1, v2, v3
    );
        tb_W[r][0] = v0; tb_W[r][1] = v1; tb_W[r][2] = v2; tb_W[r][3] = v3;
    endtask

    task automatic print_matrices();
        $display("  A_in:");
        for (int i = 0; i < N; i++)
            $display("    [ %4d, %4d, %4d, %4d ]", tb_A[i][0], tb_A[i][1], tb_A[i][2], tb_A[i][3]);
        $display("  weights:");
        for (int i = 0; i < N; i++)
            $display("    [ %4d, %4d, %4d, %4d ]", tb_W[i][0], tb_W[i][1], tb_W[i][2], tb_W[i][3]);
        $display("  C_out (DUT observed):");
        for (int i = 0; i < N; i++)
            $display("    [ %8d, %8d, %8d, %8d ]", C_out[i][0], C_out[i][1], C_out[i][2], C_out[i][3]);
        $display("  C_exp (Golden):");
        for (int i = 0; i < N; i++)
            $display("    [ %8d, %8d, %8d, %8d ]", exp_C[i][0], exp_C[i][1], exp_C[i][2], exp_C[i][3]);
    endtask

    task automatic run_and_verify(input logic verbose, input string tag);
        int cyc;
        compute_exp();

        @(negedge clk);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = tb_A[i][j];
                weights[i][j] = tb_W[i][j];
            end
        end
        load_weights = 1'b1;
        start = 1'b0;
        @(posedge clk);
        @(negedge clk);
        load_weights = 1'b0;
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;

        for (cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(posedge clk);
            #1;
            if (cyc == EXP_CYCLES + 1) begin
                if (done !== 1'b1 || busy !== 1'b0 || ready !== 1'b1) begin
                    $display("[FAIL] %s: completion status mismatch done=%b busy=%b ready=%b",
                             tag, done, busy, ready);
                    $fatal(1, "Completion failure");
                end
            end
        end

        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                if (C_out[i][j] !== exp_C[i][j]) begin
                    $display("[FAIL] %s: C_out[%0d][%0d]=%0d != exp %0d",
                             tag, i, j, C_out[i][j], exp_C[i][j]);
                    $fatal(1, "Data mismatch");
                end
            end
        end

        if (verbose) begin
            $display("=== REAL INPUT CASE: %s ===", tag);
            print_matrices();
            $display("  Timing: completed in %0d cycles | done=%b busy=%b ready=%b",
                     EXP_CYCLES, done, busy, ready);
        end
        pass_cnt++;
    endtask

    initial begin
        rst_n = 1'b0;
        load_weights = 1'b0;
        start = 1'b0;
        d1_rst_n = 1'b0; d1_lw = 1'b0; d1_start = 1'b0;
        d1_A[0][0] = 1'b0; d1_W[0][0] = 1'b0;
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++) begin
                A_in[i][j] = '0; weights[i][j] = '0;
                tb_A[i][j] = '0; tb_W[i][j] = '0;
            end

        // ---------------------------------------------------------------------
        // Edge 1: Reset release while start=1 & load_weights=1 held continuously
        // ---------------------------------------------------------------------
        @(posedge clk);
        @(negedge clk);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++) begin
                tb_A[i][j]    = (i == j) ? 8'sd7 : 8'sd0;
                tb_W[i][j]    = (i == j) ? 8'sd3 : 8'sd0;
                A_in[i][j]    = tb_A[i][j];
                weights[i][j] = tb_W[i][j];
            end
        rst_n = 1'b1;
        load_weights = 1'b1;
        start = 1'b1;

        // First posedge: weight_loaded was 0 -> loads weights, ignores start
        @(posedge clk);
        #1;
        if (ready !== 1'b1 || busy !== 1'b0) begin
            $display("[FAIL] Edge1: expected ready=1 busy=0 after first posedge");
            $fatal(1, "Edge1 failure");
        end

        // Second posedge (load_weights=1, start=1 still held): must start now!
        @(posedge clk);
        #1;
        if (busy !== 1'b1 || ready !== 1'b0) begin
            $display("[FAIL] Edge1: expected busy=1 on second posedge");
            $fatal(1, "Edge1 start failure");
        end

        // Hold load_weights=1 & start=1 across ALL 36 busy cycles with poison data!
        for (int cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(negedge clk);
            for (int i = 0; i < N; i++)
                for (int j = 0; j < N; j++) begin
                    A_in[i][j]    = 8'sd99;
                    weights[i][j] = -8'sd99;
                end
            @(posedge clk);
            #1;
            if (cyc == EXP_CYCLES + 1) begin
                if (done !== 1'b1 || C_out[0][0] !== 32'sd21 || C_out[3][3] !== 32'sd21 || C_out[0][1] !== 32'sd0) begin
                    $display("[FAIL] Edge1: held control lines corrupted result C[0][0]=%0d", C_out[0][0]);
                    $fatal(1, "Edge1 result mismatch");
                end
            end
        end
        @(negedge clk);
        load_weights = 1'b0;
        start = 1'b0;
        @(posedge clk);
        pass_cnt++;

        // ---------------------------------------------------------------------
        // Edge 2: Async reset glitch between clock edges (while clk == 0)
        // ---------------------------------------------------------------------
        @(negedge clk);
        load_weights = 1'b1;
        @(posedge clk);
        @(negedge clk);
        load_weights = 1'b0;
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;
        repeat (5) @(posedge clk);
        @(negedge clk); // clk is now 0
        #2;
        rst_n = 1'b0;
        #1; // BEFORE next posedge!
        if (busy !== 1'b0 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] Edge2: async reset pulse while clk=0 did not immediately clear status");
            $fatal(1, "Edge2 async reset failure");
        end
        @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        pass_cnt++;

        // ---------------------------------------------------------------------
        // Edge 3: Multi-cycle load_weights overwrite in IDLE (last value wins)
        // ---------------------------------------------------------------------
        @(negedge clk);
        load_weights = 1'b1;
        for (int step = 1; step <= 5; step++) begin
            for (int i = 0; i < N; i++)
                for (int j = 0; j < N; j++)
                    weights[i][j] = $signed(step * 10);
            @(posedge clk);
            @(negedge clk);
        end
        load_weights = 1'b0;
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = 8'sd1;
                tb_W[i][j] = 8'sd50; // step=5 value
            end
        // Run without reloading weights
        @(negedge clk);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                A_in[i][j] = tb_A[i][j];
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;
        wait (done === 1'b1);
        #1;
        if (C_out[2][2] !== 32'sd200) begin
            $display("[FAIL] Edge3: multi-cycle weight overwrite got %0d expected 200", C_out[2][2]);
            $fatal(1, "Edge3 failure");
        end
        @(posedge clk);
        pass_cnt++;

        // ---------------------------------------------------------------------
        // Edge 4: Corner-only & anti-diagonal isolation tests
        // ---------------------------------------------------------------------
        for (int c = 0; c < 4; c++) begin
            for (int i = 0; i < N; i++)
                for (int j = 0; j < N; j++) begin
                    tb_A[i][j] = 8'sd0;
                    tb_W[i][j] = 8'sd0;
                end
            case (c)
                0: begin tb_A[0][0]     = -8'sd128; tb_W[0][0]     = -8'sd128; end // C[0][0] = +16384
                1: begin tb_A[0][N-1]   = -8'sd128; tb_W[N-1][N-1] =  8'sd127; end // C[0][3] = -16256
                2: begin tb_A[N-1][0]   =  8'sd127; tb_W[0][N-1]   = -8'sd128; end // C[3][3] = -16256
                3: begin tb_A[N-1][N-1] =  8'sd127; tb_W[N-1][0]   =  8'sd127; end // C[3][0] = +16129
            endcase
            run_and_verify(1'b0, $sformatf("corner_isolation_%0d", c));
        end

        // Exact positive/negative cancellation to zero across MAC chain
        set_row_A(0,  8'sd127, -8'sd128,  8'sd127, -8'sd128);
        set_row_A(1, -8'sd128,  8'sd127, -8'sd128,  8'sd127);
        set_row_A(2,  8'sd1,    8'sd1,    8'sd1,    8'sd1);
        set_row_A(3, -8'sd1,    8'sd1,   -8'sd1,    8'sd1);
        set_row_W(0,  8'sd127, -8'sd128,  8'sd1,    8'sd0);
        set_row_W(1,  8'sd127, -8'sd128,  8'sd1,    8'sd0);
        set_row_W(2, -8'sd128,  8'sd127, -8'sd1,    8'sd0);
        set_row_W(3, -8'sd128,  8'sd127, -8'sd1,    8'sd0);
        run_and_verify(1'b0, "signed_cancellation");

        // ---------------------------------------------------------------------
        // Edge 5: Degenerate DATA_WIDTH=1, N=1 (-1 * -1 = +1)
        // ---------------------------------------------------------------------
        @(negedge clk);
        d1_rst_n = 1'b1;
        d1_W[0][0] = 1'sb1; // -1 in 1-bit signed
        d1_A[0][0] = 1'sb1; // -1 in 1-bit signed
        d1_lw = 1'b1;
        @(posedge clk);
        @(negedge clk);
        d1_lw = 1'b0;
        d1_start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        d1_start = 1'b0;
        wait (d1_done === 1'b1);
        #1;
        if (d1_C[0][0] !== 4'sd1) begin
            $display("[FAIL] Edge5 DW=1,N=1: (-1)*(-1) got %0d expected +1", d1_C[0][0]);
            $fatal(1, "DW=1 failure");
        end
        $display("[INFO] DW=1, N=1 check: (-1) * (-1) = %0d (passed)", d1_C[0][0]);
        pass_cnt++;

        // ---------------------------------------------------------------------
        // Edge 6: Accumulation Overflow Boundary Probe (DW=2: C_out is 8-bit signed [-128, 127])
        // ---------------------------------------------------------------------
        ovf_trig = 1'b1;
        wait (ovf31_done && ovf32_done);
        $display("[INFO] Overflow boundary (DW=2, A=W=-2): N=31 -> C_out[0][0]=%0d (exact +124); N=32 -> C_out[0][0]=%0d (8-bit signed wrap of +128)",
                 ovf31_c00, ovf32_c00);
        if (ovf31_c00 !== 8'sd124 || ovf32_c00 !== -8'sd128) begin
            $display("[FAIL] Edge6 overflow boundary unexpected values");
            $fatal(1, "Overflow probe mismatch");
        end
        pass_cnt++;

        // ---------------------------------------------------------------------
        // Section B: Real Inputs Showcase (Weights + Input Matrix -> Output)
        // ---------------------------------------------------------------------
        // Case 1: Feature projection / linear layer
        set_row_A(0,  8'sd12,  -8'sd5,  8'sd20,   8'sd8);
        set_row_A(1, -8'sd30,  8'sd14, -8'sd7,  8'sd11);
        set_row_A(2,   8'sd0,  8'sd45, -8'sd18,  8'sd3);
        set_row_A(3,  8'sd64, -8'sd32,  8'sd16, -8'sd4);

        set_row_W(0,  8'sd2, -8'sd1,  8'sd4,  8'sd0);
        set_row_W(1,  8'sd3,  8'sd5, -8'sd2,  8'sd1);
        set_row_W(2, -8'sd1,  8'sd2,  8'sd3, -8'sd4);
        set_row_W(3,  8'sd4,  8'sd0, -8'sd1,  8'sd2);
        run_and_verify(1'b1, "Linear_Projection_INT8");

        // Case 2: Quantized patch / filter-bank multiply
        set_row_A(0,  8'sd100, 8'sd110,  8'sd120,  8'sd127);
        set_row_A(1, -8'sd128, -8'sd64,   8'sd0,   8'sd64);
        set_row_A(2,   8'sd50, -8'sd50,  8'sd50,  -8'sd50);
        set_row_A(3,   8'sd10,  8'sd20, -8'sd30,  -8'sd40);

        set_row_W(0, 8'sd1,  8'sd1,  8'sd1,  8'sd2);
        set_row_W(1, 8'sd1, -8'sd1,  8'sd1, -8'sd2);
        set_row_W(2, 8'sd1,  8'sd1, -8'sd1,  8'sd0);
        set_row_W(3, 8'sd1, -8'sd1, -8'sd1,  8'sd1);
        run_and_verify(1'b1, "Filter_Bank_INT8");

        $display("[PASS] systolic_array_edge_tb: all %0d edge/overflow/real-input checks passed", pass_cnt);
        $finish;
    end

endmodule
