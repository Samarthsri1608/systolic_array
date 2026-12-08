module systolic_array #(
    parameter int DATA_WIDTH = 8,
    parameter int N = 4,
    parameter int IDX_WIDTH = (N <= 1) ? 1 : $clog2(N)
) (
    input logic clk,
    input logic rst_n,

    input logic load_weights,
    input logic start,

    input logic signed [DATA_WIDTH-1:0] A_in [N-1:0][N-1:0],
    input logic signed [DATA_WIDTH-1:0] weights [N-1:0][N-1:0],
    output logic signed [4*DATA_WIDTH-1:0] C_out [N-1:0][N-1:0],

    output logic ready,
    output logic busy,
    output logic done
);

    typedef enum logic [1:0] {
        IDLE,
        LOAD_ROW,
        FEED,
        DRAIN
    } state_t;

    state_t state;

    logic weight_loaded, load_weights_int;
    logic [IDX_WIDTH-1:0] row_idx, cycle_idx;

    assign ready = (state == IDLE) && weight_loaded;
    assign busy = (state != IDLE);
    assign load_weights_int = load_weights && (state == IDLE);

    // input matrix instantiation

    logic signed [DATA_WIDTH-1:0] A_mem [N-1:0][N-1:0];
    logic signed [DATA_WIDTH-1:0] A_hold [N-1:0];
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    A_mem[i][j] <= '0;
                end
            end
        end else if (start && ready) begin
        for (int i = 0; i < N; i++) begin
            for (int j = 0; j < N; j++) begin
                A_mem[i][j] <= A_in[i][j];
            end
        end
        end
    end 

    // inter-PE connections

    logic signed [DATA_WIDTH-1:0] act_data [N-1:0][N:0];
    logic act_valid [N-1:0][N:0];

    logic signed [4*DATA_WIDTH-1:0] psum_data [N:0][N-1:0];
    logic psum_valid [N:0][N-1:0];

    // instantiate PEs
    generate 
        for (genvar k = 0; k < N; k++) begin : PE_ROW
            assign act_data[k][0] = A_hold[k];
            assign act_valid[k][0] = (state == FEED) && (cycle_idx == k); 

            for (genvar j = 0; j < N; j++) begin : PE_COL
                if (k == 0) begin : TOP_ROW
                    assign psum_data[0][j] = '0;
                    assign psum_valid[0][j] = act_valid[0][j];
                end

                pe #(
                    .DATA_WIDTH(DATA_WIDTH)
                ) pe_inst (
                    .clk(clk),
                    .rst_n(rst_n),

                    .activation_valid_in(act_valid[k][j]),
                    .activation_in(act_data[k][j]),

                    .activation_valid_out(act_valid[k][j+1]),
                    .activation_out(act_data[k][j+1]),

                    .load_weight(load_weights_int),
                    .weight_in(weights[k][j]),

                    .psum_valid_in(psum_valid[k][j]),
                    .psum_in(psum_data[k][j]),

                    .psum_valid_out(psum_valid[k+1][j]),
                    .psum_out(psum_data[k+1][j])
                );
            end
        end
    endgenerate

    // FSM & Controller

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            weight_loaded <= 1'b0;
            row_idx <= '0;
            cycle_idx <= '0;
            done <= 1'b0;

            for (int k = 0; k < N; k++) begin
                A_hold[k] <= '0;
            end
        end
        else begin
            done <= 1'b0;
            if (load_weights_int) begin
                weight_loaded <= 1'b1;
            end
            case(state)
                // IDLE CASE START -----------------
                IDLE: begin
                    if (start && weight_loaded) begin
                        row_idx <= '0;
                        state <= LOAD_ROW;
                    end
                end
                // IDLE CASE END -------------------

                // LOAD ROW CASE START ------------
                LOAD_ROW: begin
                    for (int i = 0; i < N; i++) begin
                        A_hold[i] <= A_mem[row_idx][i];
                    end
                    cycle_idx <= '0;
                    state <= FEED;
                end
                // LOAD ROW CASE END --------------

                // FEED CASE START ----------------
                FEED: begin
                    if (cycle_idx == N-1) begin
                        state <= DRAIN;
                    end else begin
                        cycle_idx <= cycle_idx + 1'b1;
                    end
                end
                // FEED CASE END ------------------

                // DRAIN CASE START --------------
                DRAIN: begin
                    if (psum_valid[N][N-1]) begin
                        if (row_idx == N-1) begin
                            state <= IDLE;
                            done <= 1'b1;
                        end else begin
                            row_idx <= row_idx + 1;
                            state <= LOAD_ROW;
                        end
                    end
                end
                // DRAIN CASE END --------------

                default : state <= IDLE;

            endcase
        end

    end

    // output matric generation

    always_ff @(posedge clk or negedge rst_n) begin
        // to initialise output matrix
        if (!rst_n) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    C_out[i][j] <= '0;
                end
            end
        end
        // to clear previous results
        else if (start && ready) begin
            for (int i = 0; i < N; i++) begin
                for (int j = 0; j < N; j++) begin
                    C_out[i][j] <= '0;
                end
            end
        end
        // to capture valid psums from bottom PE row - in intended case
        else if (state == DRAIN) begin
            for (int j = 0; j < N; j++) begin
                if (psum_valid[N][j]) begin
                    C_out[row_idx][j] <= psum_data[N][j];
                end
            end
        end
    end

    initial begin
        if (N < 1) begin
            $error("N must be atleast 1");
        end
    end
endmodule