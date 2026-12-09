module execute_memory_reg #(
    parameter DATA_WIDTH     = 32,
    parameter REG_ADDR_WIDTH = 5
) (
    input logic clk,
    input logic rst,
    input logic stallM, // 1 = hold

    input logic [    DATA_WIDTH-1:0] ALU_outE,
    input logic [    DATA_WIDTH-1:0] forwardBE,
    input logic [    DATA_WIDTH-1:0] immE,
    input logic [    DATA_WIDTH-1:0] pc_plus4E,
    input logic [REG_ADDR_WIDTH-1:0] rdE,
    input logic [REG_ADDR_WIDTH-1:0] rs2E,
    input logic [               2:0] funct3E,
    input logic [               4:0] funct5E,
    input logic                      reg_writeE,
    input logic                      rd_dstE,
    input logic                      loadE,
    input logic                      atomicE,
    input logic [               1:0] result_srcE,
    input logic [               3:0] mem_writeE,
    input logic                      validE,

    output logic [    DATA_WIDTH-1:0] ALU_outM,
    output logic [    DATA_WIDTH-1:0] forwardBM,
    output logic [    DATA_WIDTH-1:0] immM,
    output logic [    DATA_WIDTH-1:0] pc_plus4M,
    output logic [REG_ADDR_WIDTH-1:0] rdM,
    output logic [REG_ADDR_WIDTH-1:0] rs2M,
    output logic [               2:0] funct3M,
    output logic [               4:0] funct5M,
    output logic                      reg_writeM,
    output logic                      rd_dstM,
    output logic                      loadM,
    output logic                      atomicM,
    output logic [               1:0] result_srcM,
    output logic [               3:0] mem_writeM,
    output logic                      validM
);
    always_ff @(posedge clk)
        if (rst) begin
            ALU_outM <= '0;
            forwardBM <= '0;
            immM <= '0;
            pc_plus4M <= '0;
            rdM <= '0;
            rs2M <= '0;
            funct3M <= '0;
            funct5M <= '0;
            reg_writeM <= 1'b0;
            rd_dstM <= 1'b0;
            loadM <= 1'b0;
            atomicM <= 1'b0;
            result_srcM <= '0;
            mem_writeM <= '0;
            validM <= 1'b0;
        end else if (!stallM) begin
            ALU_outM <= ALU_outE;
            forwardBM <= forwardBE;
            immM <= immE;
            pc_plus4M <= pc_plus4E;
            rdM <= rdE;
            rs2M <= rs2E;
            funct3M <= funct3E;
            funct5M <= funct5E;
            reg_writeM <= reg_writeE;
            rd_dstM <= rd_dstE;
            loadM <= loadE;
            atomicM <= atomicE;
            result_srcM <= result_srcE;
            mem_writeM <= mem_writeE;
            validM <= validE;
        end
endmodule
