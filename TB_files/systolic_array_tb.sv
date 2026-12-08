`timescale 1ns/1ps

module systolic_array_tb;

    localparam int DW = 8;
    localparam int N  = 4;
    localparam int EXP_CYCLES = N * (2 * N + 1); // 36 cycles for N=4

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n;
    logic load_weights;
    logic start;
    logic signed [DW-1:0]   A_in    [N-1:0][N-1:0];
    logic signed [DW-1:0]   weights [N-1:0][N-1:0];
    logic signed [4*DW-1:0] C_out   [N-1:0][N-1:0];
    logic ready;
    logic busy;
    logic done;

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

    // Independent TB scoreboard state (never mirrors internal RTL nets)
    logic signed [DW-1:0]   tb_A      [N-1:0][N-1:0];
    logic signed [DW-1:0]   tb_W      [N-1:0][N-1:0];
    logic signed [DW-1:0]   active_W  [N-1:0][N-1:0];
    logic signed [4*DW-1:0] exp_C     [N-1:0][N-1:0];

    int test_cnt = 0;
    int pass_cnt = 0;
    int unsigned prng_seed;

    task automatic clear_inputs();
        load_weights = 1'b0;
        start = 1'b0;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = '0;
                weights[i][j] = '0;
            end
        end
    endtask

    task automatic compute_expected_C();
        longint acc;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                acc = 0;
                for (int k = 0; k < N; k++) begin
                    acc += longint'($signed(tb_A[i][k])) * longint'($signed(active_W[k][j]));
                end
                exp_C[i][j] = acc[4*DW-1:0];
            end
        end
    endtask

    task automatic check_C_zero(input string tag);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                if (C_out[i][j] !== '0) begin
                    $display("[FAIL] %s: C_out[%0d][%0d]=%0d expected 0 @ %0t",
                             tag, i, j, C_out[i][j], $time);
                    $fatal(1, "C_out not zero");
                end
            end
        end
    endtask

    task automatic check_C_match(input string tag);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                if (C_out[i][j] !== exp_C[i][j]) begin
                    $display("[FAIL] %s: C_out[%0d][%0d]=%0d (0x%08h) != exp %0d (0x%08h) @ %0t",
                             tag, i, j, C_out[i][j], C_out[i][j], exp_C[i][j], exp_C[i][j], $time);
                    $fatal(1, "Matrix multiplication mismatch");
                end
            end
        end
    endtask

    task automatic apply_reset(input int hold_cycles, input string tag);
        @(negedge clk);
        rst_n = 1'b0;
        clear_inputs();
        #2;
        if (ready !== 1'b0 || busy !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s: async reset flags ready=%b busy=%b done=%b", tag, ready, busy, done);
            $fatal(1, "Reset flags failure");
        end
        check_C_zero(tag);
        repeat (hold_cycles) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        #1;
        if (ready !== 1'b0 || busy !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s: post-reset flags ready=%b busy=%b done=%b", tag, ready, busy, done);
            $fatal(1, "Post-reset flags failure");
        end
    endtask

    task automatic load_weights_only(input string tag);
        @(negedge clk);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                weights[i][j]  = tb_W[i][j];
                active_W[i][j] = tb_W[i][j];
            end
        end
        load_weights = 1'b1;
        start = 1'b0;
        @(posedge clk);
        #1;
        if (ready !== 1'b1 || busy !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s: after load_weights ready=%b busy=%b done=%b", tag, ready, busy, done);
            $fatal(1, "Weight load status failure");
        end
        @(negedge clk);
        load_weights = 1'b0;
    endtask

    // Drive a complete matmul, optionally reloading weights on start cycle,
    // optionally perturbing inputs & control signals during busy, and optionally
    // verifying zero-bubble back-to-back start on the done cycle.
    task automatic run_matmul(
        input logic reload_w,
        input logic perturb_midflight,
        input logic back_to_back_next,
        input string tag
    );
        int cyc;
        test_cnt++;

        if (reload_w) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    active_W[i][j] = tb_W[i][j];
                end
            end
        end
        compute_expected_C();

        // Drive inputs before posedge if not already driven by back-to-back prev call
        @(negedge clk);
        if (ready !== 1'b1) begin
            $display("[FAIL] %s: DUT not ready before start (ready=%b busy=%b)", tag, ready, busy);
            $fatal(1, "Not ready before start");
        end
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = tb_A[i][j];
                weights[i][j] = reload_w ? tb_W[i][j] : ~tb_W[i][j];
            end
        end
        load_weights = reload_w;
        start        = 1'b1;

        @(posedge clk);
        #1;
        // Cycle 1 after start posedge: must be in LOAD_ROW, busy=1, ready=0, C_out cleared
        if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s: post-start cycle 1 busy=%b ready=%b done=%b", tag, busy, ready, done);
            $fatal(1, "Post-start handshake failure");
        end
        check_C_zero({tag, "_clear"});

        for (cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(negedge clk);
            if (perturb_midflight) begin
                // Adversarial disturbance: assert load_weights/start with poison data while busy
                load_weights = (cyc[0]);
                start        = (~cyc[0]);
                for (int i = 0; i < N; i++) begin
                    for (int j = 0; j < N; j++) begin
                        A_in[i][j]    = $signed(8'hA5 ^ cyc[7:0]);
                        weights[i][j] = $signed(8'h5A ^ cyc[7:0]);
                    end
                end
            end else begin
                load_weights = 1'b0;
                start        = 1'b0;
            end

            @(posedge clk);
            #1;
            if (cyc < EXP_CYCLES + 1) begin
                if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
                    $display("[FAIL] %s: mid-run cycle %0d busy=%b ready=%b done=%b",
                             tag, cyc, busy, ready, done);
                    $fatal(1, "Mid-run control glitch");
                end
            end else begin
                // Exact completion cycle
                if (done !== 1'b1 || busy !== 1'b0 || ready !== 1'b1) begin
                    $display("[FAIL] %s: completion cycle %0d done=%b busy=%b ready=%b",
                             tag, cyc, done, busy, ready);
                    $fatal(1, "Completion timing/status mismatch");
                end
                check_C_match(tag);
            end
        end

        if (!back_to_back_next) begin
            @(negedge clk);
            load_weights = 1'b0;
            start        = 1'b0;
            @(posedge clk);
            #1;
            if (done !== 1'b0 || busy !== 1'b0 || ready !== 1'b1) begin
                $display("[FAIL] %s: done did not deassert cleanly after 1 cycle (done=%b)", tag, done);
                $fatal(1, "done pulse width > 1");
            end
            check_C_match({tag, "_hold"});
        end

        pass_cnt++;
    endtask

    task automatic set_const_A(input logic signed [DW-1:0] val);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_A[i][j] = val;
    endtask

    task automatic set_const_W(input logic signed [DW-1:0] val);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_W[i][j] = val;
    endtask

    task automatic set_identity_A();
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_A[i][j] = (i == j) ? 8'sd1 : 8'sd0;
    endtask

    task automatic set_identity_W();
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_W[i][j] = (i == j) ? 8'sd1 : 8'sd0;
    endtask

    // Helper for zero-bubble back-to-back: enters at posedge where previous done==1
    task automatic run_back_to_back_pair(input string tag);
        int cyc;
        // First run completes and leaves us at #1 after posedge with done==1
        set_const_W(8'sd3);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_A[i][j] = $signed((i * N + j) - 6);
        load_weights_only({tag, "_lw1"});
        run_matmul(1'b0, 1'b0, 1'b1, {tag, "_first"});

        // Now done==1! Immediately drive start=1 + load_weights=1 on this negedge!
        test_cnt++;
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j]     = $signed(((i + 1) * 7) - (j * 5));
                tb_W[i][j]     = $signed((j - i) * 4 + 1);
                active_W[i][j] = tb_W[i][j];
            end
        end
        compute_expected_C();

        @(negedge clk);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_in[i][j]    = tb_A[i][j];
                weights[i][j] = tb_W[i][j];
            end
        end
        load_weights = 1'b1;
        start        = 1'b1;

        @(posedge clk);
        #1;
        if (busy !== 1'b1 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s_second: zero-bubble start failed busy=%b ready=%b done=%b",
                     tag, busy, ready, done);
            $fatal(1, "Back-to-back start failure");
        end
        check_C_zero({tag, "_second_clear"});

        @(negedge clk);
        load_weights = 1'b0;
        start        = 1'b0;

        for (cyc = 2; cyc <= EXP_CYCLES + 1; cyc++) begin
            @(posedge clk);
            #1;
            if (cyc < EXP_CYCLES + 1) begin
                if (busy !== 1'b1 || done !== 1'b0) begin
                    $display("[FAIL] %s_second: premature done/idle at cyc %0d", tag, cyc);
                    $fatal(1, "Back-to-back mid-run failure");
                end
            end else begin
                if (done !== 1'b1 || busy !== 1'b0 || ready !== 1'b1) begin
                    $display("[FAIL] %s_second: completion flags wrong", tag);
                    $fatal(1, "Back-to-back completion failure");
                end
                check_C_match({tag, "_second"});
            end
        end
        @(negedge clk);
        @(posedge clk);
        #1;
        if (done !== 1'b0) begin
            $display("[FAIL] %s_second: done stuck high", tag);
            $fatal(1, "done stuck high");
        end
        pass_cnt++;
    endtask

    // Mid-transaction async reset test at specific cycle offset
    task automatic test_mid_reset(input int abort_after_cycles, input string tag);
        test_cnt++;
        set_const_W(8'sd11);
        set_const_A(-8'sd9);
        load_weights_only({tag, "_lw"});

        @(negedge clk);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                A_in[i][j] = tb_A[i][j];
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;

        repeat (abort_after_cycles) @(posedge clk);
        #2;
        if (busy !== 1'b1) begin
            $display("[FAIL] %s: expected busy=1 before mid-reset", tag);
            $fatal(1, "Pre-abort busy check failed");
        end

        apply_reset(2, tag);

        // Verify start is ignored immediately after reset until weights are loaded
        @(negedge clk);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                A_in[i][j] = 8'sd15;
        start = 1'b1;
        @(posedge clk);
        #1;
        if (busy !== 1'b0 || ready !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] %s: start accepted after reset without weight load", tag);
            $fatal(1, "weight_loaded not cleared on reset");
        end
        @(negedge clk);
        start = 1'b0;
        pass_cnt++;
    endtask

    initial begin
        $dumpfile("systolic_array_tb.vcd");
        $dumpvars(0, dut);

        prng_seed = 32'h2026_1208;
        rst_n = 1'b0;
        clear_inputs();
        set_const_A('0);
        set_const_W('0);

        // 1. Initial reset check
        apply_reset(3, "init_reset");

        // 2. Start ignored when ready==0 (weights not loaded)
        test_cnt++;
        @(negedge clk);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                A_in[i][j] = 8'sd7;
        start = 1'b1;
        repeat (4) begin
            @(posedge clk);
            #1;
            if (busy !== 1'b0 || ready !== 1'b0 || done !== 1'b0) begin
                $display("[FAIL] pre_weight_start: DUT started without weights");
                $fatal(1, "Started without weights");
            end
            check_C_zero("pre_weight_start");
        end
        @(negedge clk);
        start = 1'b0;
        pass_cnt++;

        // 3. Simultaneous load_weights + start when ready==0: loads weights, ignores start
        test_cnt++;
        @(negedge clk);
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_W[i][j]     = (i == j) ? 8'sd1 : 8'sd0;
                weights[i][j]  = tb_W[i][j];
                active_W[i][j] = tb_W[i][j];
                A_in[i][j]     = 8'sd9;
            end
        end
        load_weights = 1'b1;
        start        = 1'b1;
        @(posedge clk);
        #1;
        if (ready !== 1'b1 || busy !== 1'b0 || done !== 1'b0) begin
            $display("[FAIL] simul_lw_start_unloaded: ready=%b busy=%b done=%b", ready, busy, done);
            $fatal(1, "Simultaneous load_weights + start before ready failed");
        end
        @(negedge clk);
        clear_inputs();
        pass_cnt++;

        // 4. Nominal identity check (reusing loaded identity weights)
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                tb_A[i][j] = $signed((i * 4 + j) - 5);
        run_matmul(1'b0, 1'b0, 1'b0, "identity_weights");

        // 5. Zero matrix checks
        set_const_A(8'sd0);
        set_const_W(8'sd127);
        run_matmul(1'b1, 1'b0, 1'b0, "zero_A");

        set_const_A(-8'sd128);
        set_const_W(8'sd0);
        run_matmul(1'b1, 1'b0, 1'b0, "zero_W");

        // 6. Boundary signed extrema + >16-bit accumulation overflow immunity
        set_const_A(-8'sd128);
        set_const_W(-8'sd128);
        run_matmul(1'b1, 1'b1, 1'b0, "min_neg_x_min_neg_perturb");

        set_const_A(-8'sd128);
        set_const_W(8'sd127);
        run_matmul(1'b1, 1'b1, 1'b0, "min_neg_x_max_pos_perturb");

        // 7. Alternating 0x55 / 0xAA and walking-1s/0s
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                tb_A[i][j] = ((i + j) & 1) ? 8'sh55 : -8'sd86; // 0x55 / 0xAA
                tb_W[i][j] = ((i ^ j) & 1) ? -8'sd86 : 8'sh55;
            end
        end
        run_matmul(1'b1, 1'b0, 1'b0, "alternating_55_AA");

        for (int b = 0; b < 8; b++) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    logic signed [7:0] w1;
                    w1 = 8'sd1 <<< ((b + i + j) % 8);
                    tb_A[i][j] = (i & 1) ? ~w1 : w1;
                    tb_W[i][j] = (j & 1) ? w1 : ~w1;
                end
            end
            run_matmul(1'b1, (b[0]), 1'b0, $sformatf("walking_bit_%0d", b));
        end

        // 8. Back-to-back zero-bubble execution with simultaneous weight reload
        run_back_to_back_pair("b2b_simul_reload");

        // 9. Mid-transaction async resets during LOAD_ROW, FEED, and DRAIN
        test_mid_reset(0, "abort_in_LOAD_ROW");
        test_mid_reset(2, "abort_in_FEED");
        test_mid_reset(N + 2, "abort_in_DRAIN");

        // 10. Randomized 4x4 signed stress (60 runs)
        load_weights_only("pre_rand_lw");
        for (int r = 0; r < 60; r++) begin
            logic do_lw;
            logic do_perturb;
            do_lw = (r % 2 == 0);
            do_perturb = (r % 3 == 0);
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    tb_A[i][j] = $signed($urandom(prng_seed));
                    if (do_lw) tb_W[i][j] = $signed($urandom(prng_seed));
                end
            end
            run_matmul(do_lw, do_perturb, 1'b0, $sformatf("rand_%0d", r));
        end

        $display("[PASS] systolic_array_tb: %0d/%0d test groups passed with 0 errors",
                 pass_cnt, test_cnt);
        $finish;
    end

endmodule
