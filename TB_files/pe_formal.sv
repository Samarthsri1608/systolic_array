`include "RTL_files/pe.sv"

module pe_formal #(
    parameter int DATA_WIDTH = 4
) (
    input logic clk,
    input logic rst_n,
    input logic activation_valid_in,
    input logic signed [DATA_WIDTH-1:0] activation_in,
    input logic load_weight,
    input logic signed [DATA_WIDTH-1:0] weight_in,
    input logic psum_valid_in,
    input logic signed [4*DATA_WIDTH-1:0] psum_in
);
    logic activation_valid_out;
    logic signed [DATA_WIDTH-1:0] activation_out;
    logic psum_valid_out;
    logic signed [4*DATA_WIDTH-1:0] psum_out;

    pe #(.DATA_WIDTH(DATA_WIDTH)) dut (
        .clk(clk),
        .rst_n(rst_n),
        .activation_valid_in(activation_valid_in),
        .activation_in(activation_in),
        .activation_valid_out(activation_valid_out),
        .activation_out(activation_out),
        .load_weight(load_weight),
        .weight_in(weight_in),
        .psum_valid_in(psum_valid_in),
        .psum_in(psum_in),
        .psum_valid_out(psum_valid_out),
        .psum_out(psum_out)
    );

    // Independent shadow weight model for formal equivalence
    logic signed [DATA_WIDTH-1:0] shadow_weight;
    logic past_valid;

    initial past_valid = 1'b0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            shadow_weight <= '0;
        end else if (load_weight) begin
            shadow_weight <= weight_in;
        end
    end

    always_comb begin
        if (!past_valid) begin
            assume(!rst_n);
        end else begin
            assume(rst_n);
        end
    end

    always_ff @(posedge clk) begin
        past_valid <= 1'b1;

        if (past_valid && !$past(rst_n)) begin
            assert(activation_valid_out == 1'b0);
            assert(activation_out == '0);
            assert(psum_valid_out == 1'b0);
            assert(psum_out == '0);
            assert(shadow_weight == '0);
        end
        if (past_valid && $past(rst_n) && rst_n) begin
            // Activation valid and forwarding invariants
            assert(activation_valid_out == $past(activation_valid_in));
            if ($past(activation_valid_in)) begin
                assert(activation_out == $past(activation_in));
            end

            // MAC valid and arithmetic invariants
            assert(psum_valid_out == $past(activation_valid_in && psum_valid_in));
            if ($past(activation_valid_in && psum_valid_in)) begin
                assert(psum_out == ($signed($past(psum_in)) + ($signed($past(activation_in)) * $signed($past(shadow_weight)))));
            end
        end
    end

endmodule
