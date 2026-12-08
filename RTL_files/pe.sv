// processing element - to be reused in systolic array
// contains whole MAC operation & design

module pe #(
    parameter int DATA_WIDTH = 8
) (
    // clock and reset signals
    input logic clk, 
    input logic rst_n,
    // activation and forwarding signals
    input logic activation_valid_in,
    input logic signed [DATA_WIDTH-1:0] activation_in,
    output logic activation_valid_out,
    output logic signed [DATA_WIDTH-1:0] activation_out,
    // weight loading signals
    input logic load_weight,
    input logic signed [DATA_WIDTH-1:0] weight_in,
    // partial sum signals and forwarding
    input logic psum_valid_in,
    input logic signed [4*DATA_WIDTH-1:0] psum_in,
    output logic psum_valid_out,
    output logic signed [4*DATA_WIDTH-1:0] psum_out
);

    logic signed [DATA_WIDTH-1:0] weight_reg;
    logic signed [2*DATA_WIDTH-1:0] product;
    logic signed [4*DATA_WIDTH-1:0] product_ext;

    assign product = activation_in * weight_reg; // signed INT8 multiplication
    assign product_ext = product; // extend product to 32 bits

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            weight_reg <= '0;
            activation_out <= '0;
            activation_valid_out <= 1'b0;
            psum_out <= '0;
            psum_valid_out <= 1'b0;
        end
        else begin
            activation_valid_out <= 1'b0;
            psum_valid_out <= 1'b0;

            if(load_weight) begin // loading weight
                weight_reg <= weight_in;
            end
                
            if (activation_valid_in) begin // forward activation
                    activation_out <= activation_in;
                    activation_valid_out <= 1'b1;
            end

            if (activation_valid_in && psum_valid_in) begin // MAC
                    psum_out <= psum_in + product_ext;
                    psum_valid_out <= 1'b1;
            end
        end
    end

endmodule

