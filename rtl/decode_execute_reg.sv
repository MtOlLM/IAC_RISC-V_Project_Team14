module decode_execute_reg #(
    parameter DATA_WIDTH     = 32,
    parameter REG_ADDR_WIDTH = 5
) (
    input  logic                      clk,
    input  logic                      rst,
    input  logic                      flushE,       // 1 = flush: bubble
    // data
    input  logic [    DATA_WIDTH-1:0] rd1D,
    input  logic [    DATA_WIDTH-1:0] rd2D,
    input  logic [    DATA_WIDTH-1:0] pcD,
    input  logic [    DATA_WIDTH-1:0] pc_plus4D,
    input  logic [    DATA_WIDTH-1:0] immD,
    input  logic [REG_ADDR_WIDTH-1:0] rs1D,
    input  logic [REG_ADDR_WIDTH-1:0] rs2D,
    input  logic [REG_ADDR_WIDTH-1:0] rdD,
    input  logic [               2:0] funct3D,
    // control
    input  logic                      reg_writeD,
    input  logic                      branchD,
    input  logic                      jumpD,
    input  logic                      jalrD,
    input  logic [               1:0] result_srcD,
    input  logic [               3:0] mem_writeD,
    input  logic [               3:0] ALU_ctrlD,
    input  logic [               2:1] ALU_srcD,
    input  logic                      validD,
    // data
    output logic [    DATA_WIDTH-1:0] rd1E,
    output logic [    DATA_WIDTH-1:0] rd2E,
    output logic [    DATA_WIDTH-1:0] pcE,
    output logic [    DATA_WIDTH-1:0] pc_plus4E,
    output logic [    DATA_WIDTH-1:0] immE,
    output logic [REG_ADDR_WIDTH-1:0] rs1E,
    output logic [REG_ADDR_WIDTH-1:0] rs2E,
    output logic [REG_ADDR_WIDTH-1:0] rdE,
    output logic [               2:0] funct3E,
    //control
    output logic                      reg_writeE,
    output logic                      branchE,
    output logic                      jumpE,
    output logic                      jalrE,
    output logic [               1:0] result_srcE,
    output logic [               3:0] mem_writeE,
    output logic [               3:0] ALU_ctrlE,
    output logic [               2:1] ALU_srcE,
    output logic                      validE
);
    always_ff @(posedge clk)
        if (rst || flushE) begin
            rd1E <= '0;
            rd2E <= '0;
            pcE <= '0;
            pc_plus4E <= '0;
            immE <= '0;
            rs1E <= '0;
            rs2E <= '0;
            rdE <= '0;
            funct3E <= '0;
            reg_writeE <= 1'b0;
            branchE <= 1'b0;
            jumpE <= 1'b0;
            jalrE <= 1'b0;
            result_srcE <= '0;
            mem_writeE <= '0;
            ALU_ctrlE <= '0;
            ALU_srcE <= '0;
            validE <= 1'b0;
        end else begin
            rd1E <= rd1D;
            rd2E <= rd2D;
            pcE <= pcD;
            pc_plus4E <= pc_plus4D;
            immE <= immD;
            rs1E <= rs1D;
            rs2E <= rs2D;
            rdE <= rdD;
            funct3E <= funct3D;
            reg_writeE <= reg_writeD;
            branchE <= branchD;
            jumpE <= jumpD;
            jalrE <= jalrD;
            result_srcE <= result_srcD;
            mem_writeE <= mem_writeD;
            ALU_ctrlE <= ALU_ctrlD;
            ALU_srcE <= ALU_srcD;
            validE <= validD;
        end
endmodule
