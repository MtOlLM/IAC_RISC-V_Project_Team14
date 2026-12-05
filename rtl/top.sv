module top #(
    parameter DATA_WIDTH = 32,
    parameter REG_ADDR_WIDTH = 5,
    parameter INSTR_ADDR_WIDTH = 12,  //width of bits in address used for instruction memory, including the byte offset
    parameter logic [DATA_WIDTH-INSTR_ADDR_WIDTH-1:0] INSTR_ADDR_PREFIX = {12'hBFC,{(DATA_WIDTH-INSTR_ADDR_WIDTH-12){1'b0}}},
    parameter BTB_SET_WIDTH = 6,
    parameter BTB_WAY_WIDTH = 1,
    parameter BHT_SET_WIDTH = 8,
    parameter RAS_PTR_WIDTH = 4
) (
    input  logic                    clk,
    input  logic                    rst,
    output logic [DATA_WIDTH-1 : 0] a0
);
    // F, D, E, M and W denote fetch, decode, execute, memory and writeback.
    // A cleared valid bit marks a bubble.

    // Fetch
    logic [DATA_WIDTH-1:0] pcF, pc_plus4F, instrF, pred_targetF;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrF;
    logic pred_takenF, stallF;

    // Decode
    logic [DATA_WIDTH-1:0] instrD, pcD, pc_plus4D, rd1D, rd2D, immD, pred_targetD;
    logic validD, reg_writeD, branchD, jumpD, jalrD, is_csrD, stallD, flushD, pred_takenD;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrD;
    logic [              2:0] imm_srcD;
    logic [REG_ADDR_WIDTH-1:0] rs1D, rs2D, rdD;
    logic [3:0] mem_writeD;
    logic [4:0] ALU_ctrlD;
    logic [2:1] ALU_srcD;
    logic [1:0] result_srcD;
    logic [2:0] funct3D;

    // Execute
    logic [DATA_WIDTH-1:0] rd1E, rd2E, pcE, pc_plus4E, immE, pred_targetE, up_target;
    logic [DATA_WIDTH-1:0] ALU_op1E, ALU_op2E, ALU_outE, forwardAE, forwardBE;
    logic [DATA_WIDTH-1:0] csr_srcE, csr_rdataE, csr_wdataE, resultE;
    logic [REG_ADDR_WIDTH-1:0] rs1E, rs2E, rdE;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrE;
    logic [              2:0] funct3E;
    logic validE, reg_writeE, branchE, jumpE, jalrE, is_csrE, flushE, pred_takenE, mispredict, csr_w_enE, csr_alu_w_enE;
    logic [3:0] branch_ctrlE, mem_writeE;
    logic [4:0] ALU_ctrlE;
    logic [2:1] ALU_srcE;
    logic [1:0] result_srcE, forwardA_selE, forwardB_selE;
    logic up_en, up_taken;
    logic [2:0] up_type;

    // Memory
    logic [DATA_WIDTH-1:0] ALU_outM, forwardBM, immM, pc_plus4M, mem_outM, resultM;
    logic [REG_ADDR_WIDTH-1:0] rdM;
    logic [               2:0] funct3M;
    logic validM, reg_writeM;
    logic [3:0] mem_writeM;
    logic [1:0] result_srcM;

    // Writeback
    logic [DATA_WIDTH-1:0] ALU_outW, mem_outW, immW, pc_plus4W, resultW;
    logic [REG_ADDR_WIDTH-1:0] rdW;
    logic validW, reg_writeW;
    logic [1:0] result_srcW;

    assign csr_w_enE = csr_alu_w_enE && validE && is_csrE;

    // Fetch
    program_counter #(
        .DATA_WIDTH(DATA_WIDTH),
        .RESET_PC  (32'hBFC0_0000)
    ) program_counter (
        .clk        (clk),
        .rst        (rst),
        .stallF     (stallF),
        .pred_taken (pred_takenF),
        .pred_target(pred_targetF),
        .mispredict (mispredict),
        .recovery_pc(up_target),
        .pc         (pcF),
        .inc_pc     (pc_plus4F)
    );

    ROM #(
        .ADDR_WIDTH(INSTR_ADDR_WIDTH)
    ) instr_mem (
        .addr(pcF),
        .data(instrF)
    );

    // Fetch/decode registers
    fetch_decode_reg #(
        .DATA_WIDTH   (DATA_WIDTH),
        .RAS_PTR_WIDTH(RAS_PTR_WIDTH)
    ) fetch_decode_reg (
        .clk         (clk),
        .rst         (rst),
        .stallD      (stallD),
        .flushD      (flushD),
        .instrF      (instrF),
        .pcF         (pcF),
        .pc_plus4F   (pc_plus4F),
        .instrD      (instrD),
        .pcD         (pcD),
        .pc_plus4D   (pc_plus4D),
        .pred_takenF (pred_takenF),
        .pred_targetF(pred_targetF),
        .ras_ptrF    (ras_ptrF),
        .pred_takenD (pred_takenD),
        .pred_targetD(pred_targetD),
        .ras_ptrD    (ras_ptrD),
        .validD      (validD)
    );

    // Decode
    always_comb begin
        funct3D = instrD[14:12];
        rs1D = instrD[19:15];
        rs2D = instrD[24:20];
        rdD = instrD[11:7];
    end

    control_unit control_unit (
        .opcode    (instrD[6:0]),
        .funct3    (instrD[14:12]),
        .funct7_5  (instrD[30]),
        .funct7_4  (instrD[29]),
        .funct7_0  (instrD[25]),
        .reg_write (reg_writeD),
        .branch    (branchD),
        .jump      (jumpD),
        .jalr      (jalrD),
        .is_csr   (is_csrD),
        .imm_src   (imm_srcD),
        .ALU_ctrl  (ALU_ctrlD),
        .ALU_src   (ALU_srcD),
        .mem_write (mem_writeD),
        .result_src(result_srcD)
    );

    sign_ext #(
        .OUTPUT_WIDTH(DATA_WIDTH)
    ) sign_ext (
        .imm_src(imm_srcD),
        .in     (instrD[31:7]),
        .out    (immD)
    );

    regfile #(
        .DATA_WIDTH   (DATA_WIDTH),
        .ADDRESS_WIDTH(REG_ADDR_WIDTH)
    ) regfile (
        .AD1(rs1D),
        .AD2(rs2D),
        .AD3(rdW),
        .clk(clk),
        .rst(rst),
        .WE3(reg_writeW & validW),
        .WD3(resultW),
        .RD1(rd1D),
        .RD2(rd2D),
        .a0 (a0)
    );

    // Decode/execute registers
    decode_execute_reg #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH),
        .RAS_PTR_WIDTH (RAS_PTR_WIDTH)
    ) u_decode_execute_reg (
        .clk         (clk),
        .rst         (rst),
        .flushE      (flushE),
        .rd1D        (rd1D),
        .rd2D        (rd2D),
        .pcD         (pcD),
        .pc_plus4D   (pc_plus4D),
        .immD        (immD),
        .rs1D        (rs1D),
        .rs2D        (rs2D),
        .rdD         (rdD),
        .funct3D     (funct3D),
        .rd1E        (rd1E),
        .rd2E        (rd2E),
        .pcE         (pcE),
        .pc_plus4E   (pc_plus4E),
        .immE        (immE),
        .rs1E        (rs1E),
        .rs2E        (rs2E),
        .rdE         (rdE),
        .funct3E     (funct3E),
        .reg_writeD  (reg_writeD),
        .branchD     (branchD),
        .jumpD       (jumpD),
        .jalrD       (jalrD),
        .is_csrD     (is_csrD),
        .result_srcD (result_srcD),
        .mem_writeD  (mem_writeD),
        .ALU_ctrlD   (ALU_ctrlD),
        .ALU_srcD    (ALU_srcD),
        .reg_writeE  (reg_writeE),
        .branchE     (branchE),
        .jumpE       (jumpE),
        .jalrE       (jalrE),
        .is_csrE     (is_csrE),
        .result_srcE (result_srcE),
        .mem_writeE  (mem_writeE),
        .ALU_ctrlE   (ALU_ctrlE),
        .ALU_srcE    (ALU_srcE),
        .pred_takenD (pred_takenD),
        .pred_targetD(pred_targetD),
        .ras_ptrD    (ras_ptrD),
        .pred_takenE (pred_takenE),
        .pred_targetE(pred_targetE),
        .ras_ptrE    (ras_ptrE),
        .validD      (validD),
        .validE      (validE)
    );

    // Execute
    mux4 #(
        .DATA_WIDTH(DATA_WIDTH)
    ) resultM_mux (
        .in0(ALU_outM),
        .in1('0),           //load will never be forwarded as the result is not ready yet
        .in2(immM),
        .in3(pc_plus4M),
        .sel(result_srcM),
        .out(resultM)
    );

    mux4 #(
        .DATA_WIDTH(DATA_WIDTH)
    ) forwardA_mux (
        .in0(rd1E),
        .in1(resultW),
        .in2(resultM),
        .in3('0),
        .sel(forwardA_selE),
        .out(forwardAE)
    );

    mux4 #(
        .DATA_WIDTH(DATA_WIDTH)
    ) forwardB_mux (
        .in0(rd2E),
        .in1(resultW),
        .in2(resultM),
        .in3('0),
        .sel(forwardB_selE),
        .out(forwardBE)
    );

    mux src_mux (
        .in0(forwardAE),
        .in1({{27{1'b0}}, rs1E}),
        .sel(funct3E[2]),
        .out(csr_srcE)
    );

    mux ALU_op1_mux (
        .in0(forwardAE),
        .in1(pcE),
        .sel(ALU_srcE[1]),
        .out(ALU_op1E)
    );

    mux ALU_op2_mux (
        .in0(forwardBE),
        .in1(immE),
        .sel(ALU_srcE[2]),
        .out(ALU_op2E)
    );

    mux resultE_mux (
        .in0(ALU_outE),
        .in1(csr_rdataE),
        .sel(is_csrE),
        .out(resultE)
    );

    alu ALU (
        .ALUOp1     (ALU_op1E),
        .ALUOp2     (ALU_op2E),
        .ALUctrl    (ALU_ctrlE),
        .ALUout     (ALU_outE),
        .branch_ctrl(branch_ctrlE)
    );

    branch_unit #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) u_branch_unit (
        .validE      (validE),
        .branch_ctrlE(branch_ctrlE),
        .funct3E     (funct3E),
        .rs1E        (rs1E),
        .rdE         (rdE),
        .jalrE       (jalrE),
        .jumpE       (jumpE),
        .branchE     (branchE),
        .ALU_outE    (ALU_outE),
        .btaE        (pcE + immE),
        .pred_targetE(pred_targetE),
        .pc_plus4E   (pc_plus4E),
        .pred_takenE (pred_takenE),
        .up_en       (up_en),
        .mispredict  (mispredict),
        .up_taken    (up_taken),
        .up_target   (up_target),
        .up_type     (up_type)
    );

    // Execute/memory registers
    execute_memory_reg #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) execute_memory_reg (
        .clk        (clk),
        .rst        (rst),
        .ALU_outE   (resultE),
        .forwardBE  (forwardBE),
        .immE       (immE),
        .pc_plus4E  (pc_plus4E),
        .rdE        (rdE),
        .funct3E    (funct3E),
        .reg_writeE (reg_writeE),
        .result_srcE(result_srcE),
        .mem_writeE (mem_writeE),
        .validE     (validE),
        .ALU_outM   (ALU_outM),
        .forwardBM  (forwardBM),
        .immM       (immM),
        .pc_plus4M  (pc_plus4M),
        .rdM        (rdM),
        .funct3M    (funct3M),
        .reg_writeM (reg_writeM),
        .result_srcM(result_srcM),
        .mem_writeM (mem_writeM),
        .validM     (validM)
    );

    // Memory
    mcu MCU (
        .clk     (clk),
        .w_en    (mem_writeM & {4{validM}}),
        .funct3  (funct3M),
        .data_in (forwardBM),
        .addr    (ALU_outM),
        .data_out(mem_outM)
    );

    // Memory/writeback registers
    memory_writeback_reg #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) memory_writeback_reg (
        .clk        (clk),
        .rst        (rst),
        .ALU_outM   (ALU_outM),
        .mem_outM   (mem_outM),
        .immM       (immM),
        .pc_plus4M  (pc_plus4M),
        .rdM        (rdM),
        .reg_writeM (reg_writeM),
        .result_srcM(result_srcM),
        .validM     (validM),
        .ALU_outW   (ALU_outW),
        .mem_outW   (mem_outW),
        .immW       (immW),
        .pc_plus4W  (pc_plus4W),
        .rdW        (rdW),
        .reg_writeW (reg_writeW),
        .result_srcW(result_srcW),
        .validW     (validW)
    );

    // Writeback
    mux4 result_mux (
        .in0(ALU_outW),
        .in1(mem_outW),
        .in2(immW),
        .in3(pc_plus4W),
        .sel(result_srcW),
        .out(resultW)
    );

    //Hazard Unit
    hazard_unit #(
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) u_hazard_unit (
        .stallF       (stallF),
        .rs1D         (rs1D),
        .rs2D         (rs2D),
        .validD       (validD),
        .stallD       (stallD),
        .flushD       (flushD),
        .rs1E         (rs1E),
        .rs2E         (rs2E),
        .rdE          (rdE),
        .result_srcE  (result_srcE),
        .mispredict   (mispredict),
        .validE       (validE),
        .forwardA_selE(forwardA_selE),
        .forwardB_selE(forwardB_selE),
        .flushE       (flushE),
        .rdM          (rdM),
        .reg_writeM   (reg_writeM),
        .validM       (validM),
        .rdW          (rdW),
        .validW       (validW),
        .reg_writeW   (reg_writeW)
    );

    //Branch predictor
    bpu #(
        .DATA_WIDTH   (DATA_WIDTH),
        .ADDR_WIDTH   (INSTR_ADDR_WIDTH),
        .ADDR_PREFIX  (INSTR_ADDR_PREFIX),
        .BTB_SET_WIDTH(BTB_SET_WIDTH),
        .BTB_WAY_WIDTH(BTB_WAY_WIDTH),
        .BHT_SET_WIDTH(BHT_SET_WIDTH),
        .RAS_PTR_WIDTH(RAS_PTR_WIDTH)
    ) u_bpu (
        .clk         (clk),
        .rst         (rst),
        .fetch_en    (~stallF),
        .pcF         (pcF),
        .pred_takenF (pred_takenF),
        .pred_targetF(pred_targetF),
        .ras_ptrF    (ras_ptrF),
        .up_en       (up_en),
        .up_pc       (pcE),
        .up_type     (up_type),
        .up_taken    (up_taken),
        .up_target   (up_target),
        .mispredict  (mispredict),
        .up_ras_ptr  (ras_ptrE)
    );

    csr #(
        .DATA_WIDTH(DATA_WIDTH)
    ) csr (
        .clk   (clk),
        .rst   (rst),
        .w_en  (csr_w_enE),
        .retire(validW),
        .wdata (csr_wdataE),
        .rdata (csr_rdataE),
        .addr  (immE[11:0])
    );

    csr_alu #(
        .DATA_WIDTH(DATA_WIDTH)
    ) csr_alu (
        .funct3(funct3E[1:0]),
        .src   (csr_srcE),
        .rs1   (rs1E),
        .w_en  (csr_alu_w_enE),
        .wdata (csr_wdataE),
        .rdata (csr_rdataE)
    );


endmodule
