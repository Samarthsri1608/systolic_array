`timescale 1ns/1ps

module pe_tb;

    // -------------------------------------------------------------------------
    // Instance 1: Default width (DATA_WIDTH = 8)
    // -------------------------------------------------------------------------
    localparam int DW8 = 8;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n;
    logic act_v_in, act_v_out;
    logic signed [DW8-1:0] act_in, act_out;
    logic load_w;
    logic signed [DW8-1:0] w_in;
    logic psum_v_in, psum_v_out;
    logic signed [4*DW8-1:0] psum_in, psum_out;

    pe #(.DATA_WIDTH(DW8)) dut8 (
        .clk(clk),
        .rst_n(rst_n),
        .activation_valid_in(act_v_in),
        .activation_in(act_in),
        .activation_valid_out(act_v_out),
        .activation_out(act_out),
        .load_weight(load_w),
        .weight_in(w_in),
        .psum_valid_in(psum_v_in),
        .psum_in(psum_in),
        .psum_valid_out(psum_v_out),
        .psum_out(psum_out)
    );

    // -------------------------------------------------------------------------
    // Instance 2: Downscaled width (DATA_WIDTH = 4) for exhaustive boundary check
    // -------------------------------------------------------------------------
    localparam int DW4 = 4;

    logic d4_rst_n;
    logic d4_act_v_in, d4_act_v_out;
    logic signed [DW4-1:0] d4_act_in, d4_act_out;
    logic d4_load_w;
    logic signed [DW4-1:0] d4_w_in;
    logic d4_psum_v_in, d4_psum_v_out;
    logic signed [4*DW4-1:0] d4_psum_in, d4_psum_out;

    pe #(.DATA_WIDTH(DW4)) dut4 (
        .clk(clk),
        .rst_n(d4_rst_n),
        .activation_valid_in(d4_act_v_in),
        .activation_in(d4_act_in),
        .activation_valid_out(d4_act_v_out),
        .activation_out(d4_act_out),
        .load_weight(d4_load_w),
        .weight_in(d4_w_in),
        .psum_valid_in(d4_psum_v_in),
        .psum_in(d4_psum_in),
        .psum_valid_out(d4_psum_v_out),
        .psum_out(d4_psum_out)
    );

    int err_cnt = 0;
    int test_cnt = 0;

    // Independent reference state for DW8
    logic signed [DW8-1:0] ref8_w;
    logic signed [DW8-1:0] ref8_act;
    logic signed [4*DW8-1:0] ref8_psum;

    task automatic check_dw8(
        input logic exp_act_v,
        input logic signed [DW8-1:0] exp_act,
        input logic exp_psum_v,
        input logic signed [4*DW8-1:0] exp_psum,
        input string label
    );
        test_cnt++;
        if (act_v_out !== exp_act_v || psum_v_out !== exp_psum_v) begin
            $display("[FAIL] %s: valid mismatch act_v_out=%b (exp %b) psum_v_out=%b (exp %b) @ %0t",
                     label, act_v_out, exp_act_v, psum_v_out, exp_psum_v, $time);
            err_cnt++;
            $fatal(1, "PE valid mismatch");
        end
        if (exp_act_v && (act_out !== exp_act)) begin
            $display("[FAIL] %s: act_out=%0d (exp %0d) @ %0t", label, act_out, exp_act, $time);
            err_cnt++;
            $fatal(1, "PE activation_out mismatch");
        end
        if (exp_psum_v && (psum_out !== exp_psum)) begin
            $display("[FAIL] %s: psum_out=%0d (exp %0d) @ %0t", label, psum_out, exp_psum, $time);
            err_cnt++;
            $fatal(1, "PE psum_out mismatch");
        end
    endtask

    task automatic step_dw8(
        input logic lw,
        input logic signed [DW8-1:0] w,
        input logic av,
        input logic signed [DW8-1:0] a,
        input logic pv,
        input logic signed [4*DW8-1:0] p,
        input string label
    );
        logic signed [DW8-1:0] w_used;
        logic signed [4*DW8-1:0] exp_p;
        logic exp_av, exp_pv;

        w_used = ref8_w;
        exp_av = av;
        exp_pv = av && pv;
        exp_p  = p + ($signed(a) * $signed(w_used));

        @(negedge clk);
        load_w    = lw;
        w_in      = w;
        act_v_in  = av;
        act_in    = a;
        psum_v_in = pv;
        psum_in   = p;

        @(posedge clk);
        #1;
        if (lw) ref8_w = w;
        if (av) ref8_act = a;
        if (exp_pv) ref8_psum = exp_p;
        check_dw8(exp_av, a, exp_pv, exp_p, label);
    endtask

    // Exhaustive check helper for DW4
    task automatic step_dw4(
        input logic lw,
        input logic signed [DW4-1:0] w,
        input logic av,
        input logic signed [DW4-1:0] a,
        input logic pv,
        input logic signed [4*DW4-1:0] p,
        inout logic signed [DW4-1:0] ref_w,
        input string label
    );
        logic signed [4*DW4-1:0] exp_p;
        exp_p = p + ($signed(a) * $signed(ref_w));
        @(negedge clk);
        d4_load_w    = lw;
        d4_w_in      = w;
        d4_act_v_in  = av;
        d4_act_in    = a;
        d4_psum_v_in = pv;
        d4_psum_in   = p;
        @(posedge clk);
        #1;
        if (lw) ref_w = w;
        test_cnt++;
        if (d4_act_v_out !== av || d4_psum_v_out !== (av && pv)) begin
            $display("[FAIL] DW4 %s: valid mismatch", label);
            $fatal(1, "DW4 valid mismatch");
        end
        if (av && d4_act_out !== a) begin
            $display("[FAIL] DW4 %s: act_out=%0d exp=%0d", label, d4_act_out, a);
            $fatal(1, "DW4 act mismatch");
        end
        if ((av && pv) && d4_psum_out !== exp_p) begin
            $display("[FAIL] DW4 %s: psum_out=%0d exp=%0d", label, d4_psum_out, exp_p);
            $fatal(1, "DW4 psum mismatch");
        end
    endtask

    initial begin
        $dumpfile("pe_tb.vcd");
        $dumpvars(0, dut8);

        // Initialize all signals
        rst_n = 1'b0;
        act_v_in = 1'b0; act_in = '0;
        load_w = 1'b0; w_in = '0;
        psum_v_in = 1'b0; psum_in = '0;
        ref8_w = '0; ref8_act = '0; ref8_psum = '0;

        d4_rst_n = 1'b0;
        d4_act_v_in = 1'b0; d4_act_in = '0;
        d4_load_w = 1'b0; d4_w_in = '0;
        d4_psum_v_in = 1'b0; d4_psum_in = '0;

        // Test 1: Async reset clears all outputs immediately
        #3;
        test_cnt++;
        if (act_v_out !== 1'b0 || act_out !== '0 || psum_v_out !== 1'b0 || psum_out !== '0) begin
            $display("[FAIL] Async reset did not clear DW8 outputs");
            $fatal(1, "Reset check failed");
        end
        if (d4_act_v_out !== 1'b0 || d4_act_out !== '0 || d4_psum_v_out !== 1'b0 || d4_psum_out !== '0) begin
            $display("[FAIL] Async reset did not clear DW4 outputs");
            $fatal(1, "DW4 reset check failed");
        end

        @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        d4_rst_n = 1'b1;

        // Test 2: Nominal load weight + MAC + valid combinations
        step_dw8(1'b1, 8'sd5,   1'b0, 8'sd0,    1'b0, 32'sd0,   "load_w_only");
        step_dw8(1'b0, 8'sd99,  1'b1, 8'sd3,    1'b1, 32'sd10,  "mac_pos");
        // psum_valid_in=0 should forward activation but NOT assert psum_valid_out
        step_dw8(1'b0, 8'sd0,   1'b1, -8'sd4,   1'b0, 32'sd77,  "act_only_no_psum_valid");
        // activation_valid_in=0 with psum_valid_in=1 must NOT assert either valid_out
        step_dw8(1'b0, 8'sd0,   1'b0, 8'sd11,   1'b1, 32'sd55,  "psum_only_no_act_valid");

        // Test 3: Simultaneous load_weight and MAC (must use OLD weight on same posedge)
        step_dw8(1'b1, -8'sd7,  1'b1, 8'sd6,    1'b1, 32'sd100, "simul_load_and_mac");
        step_dw8(1'b0, 8'sd0,   1'b1, -8'sd8,   1'b1, -8'sd10,  "post_simul_new_weight");

        // Test 4: Boundary INT8 inputs (-128, 127, 0x55, 0xAA, walking-1s/0s)
        step_dw8(1'b1, -8'sd128, 1'b0, 8'sd0, 1'b0, 32'sd0, "load_min_neg");
        step_dw8(1'b0, 8'sd0, 1'b1, -8'sd128, 1'b1, 32'sh7FFF_BFFF, "min_x_min_max_psum");
        step_dw8(1'b0, 8'sd0, 1'b1, 8'sd127,  1'b1, -32'sd1, "max_pos_x_min_neg");
        step_dw8(1'b1, 8'sh55, 1'b1, -8'sd86, 1'b1, 32'sh5555_AAAA, "0x55_0xAA_pattern");
        step_dw8(1'b0, 8'sd0,  1'b1, 8'sh55,  1'b1, -32'sh5555_5555, "use_0x55_weight");

        // Walking 1s and 0s across activation & weight
        for (int b = 0; b < 8; b++) begin
            logic signed [7:0] w1, w0;
            w1 = 8'sd1 <<< b;
            w0 = ~w1;
            step_dw8(1'b1, w1, 1'b1, w0, 1'b1, 32'sd0, "walk1_load");
            step_dw8(1'b0, 8'sd0, 1'b1, w1, 1'b1, (32'sd1 <<< (b*3)), "walk1_use");
        end

        // Test 5: Mid-operation async reset check
        @(negedge clk);
        act_v_in = 1'b1; act_in = 8'sd42;
        psum_v_in = 1'b1; psum_in = 32'sd1234;
        @(posedge clk);
        #1;
        rst_n = 1'b0;
        #2;
        test_cnt++;
        if (act_v_out !== 1'b0 || act_out !== '0 || psum_v_out !== 1'b0 || psum_out !== '0) begin
            $display("[FAIL] Mid-op async reset failed to zero outputs");
            $fatal(1, "Mid-op async reset failure");
        end
        @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        ref8_w = '0;
        // Verify weight_reg was cleared by reset
        step_dw8(1'b0, 8'sd0, 1'b1, 8'sd50, 1'b1, 32'sd7, "post_reset_weight_is_zero");

        // Test 6: Randomized stress on DW8 for toggle coverage
        begin
            int unsigned seed;
            seed = 32'hCAFE_BEEF;
            for (int t = 0; t < 300; t++) begin
                logic lw, av, pv;
                logic signed [7:0] w, a;
                logic signed [31:0] p;
                lw = $urandom(seed) & 1'b1;
                av = ($urandom(seed) % 4) != 0;
                pv = ($urandom(seed) % 4) != 0;
                w  = $signed($urandom(seed));
                a  = $signed($urandom(seed));
                p  = $signed($urandom(seed));
                step_dw8(lw, w, av, a, pv, p, "rand_dw8");
            end
        end

        // Test 7: Downscaled DW4 exhaustive signed combinations (-8..7)
        begin
            logic signed [DW4-1:0] ref4_w;
            ref4_w = '0;
            for (int wi = -8; wi <= 7; wi++) begin
                step_dw4(1'b1, wi[3:0], 1'b0, 4'sd0, 1'b0, 16'sd0, ref4_w, "dw4_load");
                for (int ai = -8; ai <= 7; ai++) begin
                    step_dw4(1'b0, 4'sd0, 1'b1, ai[3:0], 1'b1, (ai * 17), ref4_w, "dw4_mac");
                end
            end
        end

        $display("[PASS] pe_tb completed %0d checks with %0d errors", test_cnt, err_cnt);
        $finish;
    end

endmodule
