module memory_writeback_reg #(
    parameter DATA_WIDTH     = 32,
    parameter REG_ADDR_WIDTH = 5
) (
    input logic clk,
    input logic rst,
    input logic stallW, // 1 = hold

    input logic [    DATA_WIDTH-1:0] ALU_outM,
    input logic [    DATA_WIDTH-1:0] mem_outM,
    input logic [    DATA_WIDTH-1:0] immM,
    input logic [    DATA_WIDTH-1:0] pc_plus4M,
    input logic [REG_ADDR_WIDTH-1:0] rdM,
    input logic                      reg_writeM,
    input logic                      rd_dstM,
    input logic [               1:0] result_srcM,
    input logic                      validM,

    output logic [    DATA_WIDTH-1:0] ALU_outW,
    output logic [    DATA_WIDTH-1:0] mem_outW,
    output logic [    DATA_WIDTH-1:0] immW,
    output logic [    DATA_WIDTH-1:0] pc_plus4W,
    output logic [REG_ADDR_WIDTH-1:0] rdW,
    output logic                      reg_writeW,
    output logic                      rd_dstW,
    output logic [               1:0] result_srcW,
    output logic                      validW
);
    always_ff @(posedge clk)
        if (rst) begin
            ALU_outW <= '0;
            mem_outW <= '0;
            immW <= '0;
            pc_plus4W <= '0;
            rdW <= '0;
            reg_writeW <= 1'b0;
            rd_dstW <= 1'b0;
            result_srcW <= '0;
            validW <= 1'b0;
        end else if (!stallW) begin
            ALU_outW <= ALU_outM;
            mem_outW <= mem_outM;
            immW <= immM;
            pc_plus4W <= pc_plus4M;
            rdW <= rdM;
            reg_writeW <= reg_writeM;
            rd_dstW <= rd_dstM;
            result_srcW <= result_srcM;
            validW <= validM;
        end
endmodule
