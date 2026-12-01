module program_counter #(
    parameter                        DATA_WIDTH = 32,
    parameter logic [DATA_WIDTH-1:0] RESET_PC   = 32'hBFC0_0000
) (
    input  logic                  clk,
    input  logic                  rst,
    input  logic                  stallF,       // 1 = stall (hold pc)
    input  logic                  pred_taken,   // from bpu, fetch stage
    input  logic [DATA_WIDTH-1:0] pred_target,
    input  logic                  mispredict,
    input  logic [DATA_WIDTH-1:0] recovery_pc,  // correct next pc in case of misprediction
    output logic [DATA_WIDTH-1:0] pc,
    output logic [DATA_WIDTH-1:0] inc_pc
);
    assign inc_pc = pc + 32'd4;  // instruction width is 4 bytes

    always_ff @(posedge clk) begin
        if (rst) pc <= RESET_PC;
        else if (mispredict) pc <= recovery_pc;
        else if (!stallF) pc <= pred_taken ? pred_target : inc_pc;
    end
endmodule
