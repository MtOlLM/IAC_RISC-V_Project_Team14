module decode_execute_reg #(
    parameter DATA_WIDTH     = 32,
    parameter REG_ADDR_WIDTH = 5,
    parameter RAS_PTR_WIDTH  = 4
) (
    input  logic                      clk,
    input  logic                      rst,
    input  logic                      flushE,        // 1 = flush: bubble
    input  logic                      stallE,        // 1 = hold
    // data
    input  logic [    DATA_WIDTH-1:0] rd1D,
    input  logic [    DATA_WIDTH-1:0] rd2D,
    input  logic [    DATA_WIDTH-1:0] rd3D,
    input  logic [    DATA_WIDTH-1:0] pcD,
    input  logic [    DATA_WIDTH-1:0] pc_plus4D,
    input  logic [    DATA_WIDTH-1:0] immD,
    input  logic [REG_ADDR_WIDTH-1:0] rs1D,
    input  logic [REG_ADDR_WIDTH-1:0] rs2D,
    input  logic [REG_ADDR_WIDTH-1:0] rs3D,
    input  logic [REG_ADDR_WIDTH-1:0] rdD,
    input  logic [               2:0] funct3D,
    input  logic [               4:0] funct5D,
    output logic [    DATA_WIDTH-1:0] rd1E,
    output logic [    DATA_WIDTH-1:0] rd2E,
    output logic [    DATA_WIDTH-1:0] rd3E,
    output logic [    DATA_WIDTH-1:0] pcE,
    output logic [    DATA_WIDTH-1:0] pc_plus4E,
    output logic [    DATA_WIDTH-1:0] immE,
    output logic [REG_ADDR_WIDTH-1:0] rs1E,
    output logic [REG_ADDR_WIDTH-1:0] rs2E,
    output logic [REG_ADDR_WIDTH-1:0] rs3E,
    output logic [REG_ADDR_WIDTH-1:0] rdE,
    output logic [               2:0] funct3E,
    output logic [               4:0] funct5E,
    // control
    input  logic                      reg_writeD,
    input  logic                      branchD,
    input  logic                      jumpD,
    input  logic                      jalrD,
    input  logic                      loadD,
    input  logic                      atomicD,
    input  logic                      is_csrD,
    input  logic                      rs1_srcD,
    input  logic                      rs2_srcD,
    input  logic                      rs3_enD,
    input  logic                      rd_dstD,
    input  logic                      fpu_alu_selD,
    input  logic [               1:0] result_srcD,
    input  logic [               3:0] mem_writeD,
    input  logic [               4:0] ALU_ctrlD,
    input  logic [               2:1] ALU_srcD,
    input  logic [               1:0] fused_opcD,
    output logic                      reg_writeE,
    output logic                      branchE,
    output logic                      jumpE,
    output logic                      jalrE,
    output logic                      loadE,
    output logic                      atomicE,
    output logic                      is_csrE,
    output logic                      rs1_srcE,
    output logic                      rs2_srcE,
    output logic                      rs3_enE,
    output logic                      rd_dstE,
    output logic                      fpu_alu_selE,
    output logic [               1:0] result_srcE,
    output logic [               3:0] mem_writeE,
    output logic [               4:0] ALU_ctrlE,
    output logic [               2:1] ALU_srcE,
    output logic [               1:0] fused_opcE,
    //branch prediction
    input  logic                      pred_takenD,
    input  logic [    DATA_WIDTH-1:0] pred_targetD,
    input  logic [ RAS_PTR_WIDTH-1:0] ras_ptrD,
    output logic                      pred_takenE,
    output logic [    DATA_WIDTH-1:0] pred_targetE,
    output logic [ RAS_PTR_WIDTH-1:0] ras_ptrE,
    //valid
    input  logic                      validD,
    output logic                      validE
);
    always_ff @(posedge clk)
        if (rst || flushE) begin
            rd1E <= '0;
            rd2E <= '0;
            rd3E <= '0;
            pcE <= '0;
            pc_plus4E <= '0;
            immE <= '0;
            rs1E <= '0;
            rs2E <= '0;
            rs3E <= '0;
            rdE <= '0;
            funct3E <= '0;
            funct5E <= '0;
            reg_writeE <= 1'b0;
            branchE <= 1'b0;
            jumpE <= 1'b0;
            jalrE <= 1'b0;
            loadE <= 1'b0;
            atomicE <= 1'b0;
            is_csrE <= 1'b0;
            rs1_srcE <= 1'b0;
            rs2_srcE <= 1'b0;
            rs3_enE <= 1'b0;
            rd_dstE <= 1'b0;
            fpu_alu_selE <= 1'b0;
            result_srcE <= '0;
            mem_writeE <= '0;
            ALU_ctrlE <= '0;
            ALU_srcE <= '0;
            fused_opcE <= '0;
            pred_takenE <= 1'b0;
            pred_targetE <= '0;
            ras_ptrE <= '0;
            validE <= 1'b0;
        end else if (!stallE) begin
            rd1E <= rd1D;
            rd2E <= rd2D;
            rd3E <= rd3D;
            pcE <= pcD;
            pc_plus4E <= pc_plus4D;
            immE <= immD;
            rs1E <= rs1D;
            rs2E <= rs2D;
            rs3E <= rs3D;
            rdE <= rdD;
            funct3E <= funct3D;
            funct5E <= funct5D;
            reg_writeE <= reg_writeD;
            branchE <= branchD;
            jumpE <= jumpD;
            jalrE <= jalrD;
            loadE <= loadD;
            atomicE <= atomicD;
            is_csrE <= is_csrD;
            rs1_srcE <= rs1_srcD;
            rs2_srcE <= rs2_srcD;
            rs3_enE <= rs3_enD;
            rd_dstE <= rd_dstD;
            fpu_alu_selE <= fpu_alu_selD;
            result_srcE <= result_srcD;
            mem_writeE <= mem_writeD;
            ALU_ctrlE <= ALU_ctrlD;
            ALU_srcE <= ALU_srcD;
            fused_opcE <= fused_opcD;
            pred_takenE <= pred_takenD;
            pred_targetE <= pred_targetD;
            ras_ptrE <= ras_ptrD;
            validE <= validD;
        end
endmodule
