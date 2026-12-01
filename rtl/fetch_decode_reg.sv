module fetch_decode_reg #(
    parameter DATA_WIDTH    = 32,
    parameter RAS_PTR_WIDTH = 4
) (
    input  logic                     clk,
    input  logic                     rst,
    //hazards
    input  logic                     stallF,
    input  logic                     flushD,
    //pc+instr
    input  logic [   DATA_WIDTH-1:0] instrF,
    input  logic [   DATA_WIDTH-1:0] pcF,
    input  logic [   DATA_WIDTH-1:0] pc_plus4F,
    output logic [   DATA_WIDTH-1:0] instrD,
    output logic [   DATA_WIDTH-1:0] pcD,
    output logic [   DATA_WIDTH-1:0] pc_plus4D,
    //branch prediction
    input  logic                     pred_takenF,
    input  logic [   DATA_WIDTH-1:0] pred_targetF,
    input  logic [RAS_PTR_WIDTH-1:0] ras_ptrF,
    output logic                     pred_takenD,
    output logic [   DATA_WIDTH-1:0] pred_targetD,
    output logic [RAS_PTR_WIDTH-1:0] ras_ptrD,
    //valid
    output logic                     validD
);
    always_ff @(posedge clk)
        if (rst || flushD) begin
            instrD       <= '0;  // opcode 0 -> control unit defaults -> acts as nop
            pcD          <= '0;
            pc_plus4D    <= '0;
            pred_takenD  <= 1'b0;
            pred_targetD <= '0;
            ras_ptrD     <= '0;
            validD       <= 1'b0;
        end else if (!stallF) begin
            instrD       <= instrF;
            pcD          <= pcF;
            pc_plus4D    <= pc_plus4F;
            pred_takenD  <= pred_takenF;
            pred_targetD <= pred_targetF;
            ras_ptrD     <= ras_ptrF;
            validD       <= 1'b1;  // a real instruction just entered
        end
endmodule
