module top #(
    parameter DATA_WIDTH = 32,
    parameter ADDR_WIDTH = 32,
    parameter REG_ADDR_WIDTH = 5,
    parameter INSTR_ADDR_WIDTH = 12,  //width of bits in address used for instruction memory, including the byte offset
    parameter logic [DATA_WIDTH-INSTR_ADDR_WIDTH-1:0] INSTR_ADDR_PREFIX = {12'hBFC, {(DATA_WIDTH - INSTR_ADDR_WIDTH - 12) {1'b0}}},
    parameter BTB_SET_WIDTH = 6,
    parameter BTB_WAY_WIDTH = 1,
    parameter BHT_SET_WIDTH = 8,
    parameter RAS_PTR_WIDTH = 4,
    parameter L1I_CAPACITY = 512,
    parameter L1I_WAYS = 2,
    parameter L1I_BLOCK_SIZE = 8,  // words per block
    parameter L1D_CAPACITY = 1024,
    parameter L1D_WAYS = 2,
    parameter L1D_BLOCK_SIZE = 4,  // words per block
    parameter L2_CAPACITY = 4096,
    parameter L2_WAYS = 8,
    parameter L2_BLOCK_SIZE = 8,  // must be >= both L1 block sizes
    parameter MEM_LATENCY = 10,  // main memory miss penalty in cycles
    parameter PROGRAM_FILE = "program.hex",
    parameter DATA_FILE = "arith_data.mem"
) (
    input  logic                    clk,
    input  logic                    rst,
    output logic [DATA_WIDTH-1 : 0] a0,
    output logic                    l1i_misaligned,
    output logic                    l1d_misaligned,
    output logic                    atomic_flag
);
    // F, D, E, M and W denote fetch, decode, execute, memory and writeback.
    // A cleared valid bit marks a bubble.

    // Fetch
    logic [DATA_WIDTH-1:0] pcF, pc_plus4F, instrF, pred_targetF;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrF;
    logic pred_takenF, stallF;
    logic l1i_miss;

    // Decode
    logic [DATA_WIDTH-1:0] instrD, pcD, pc_plus4D, rd1D, rd2D, immD, pred_targetD;
    logic validD, reg_writeD, branchD, jumpD, jalrD, loadD, atomicD, is_csrD, stallD, flushD, pred_takenD;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrD;
    logic [              2:0] imm_srcD;
    logic [REG_ADDR_WIDTH-1:0] rs1D, rs2D, rs3D, rdD;
    logic [3:0] mem_writeD;
    logic [4:0] ALU_ctrlD;
    logic [2:1] ALU_srcD;
    logic [1:0] result_srcD;
    logic [2:0] funct3D;
    logic [4:0] funct5D;
    logic [1:0] fused_opcD;
    logic rs1_srcD, rs2_srcD, rs3_enD, rd_dstD, fpu_alu_selD;
    logic [DATA_WIDTH-1:0] x_rd1D, x_rd2D, f_rd1D, f_rd2D, rd3D;

    // Execute
    logic [DATA_WIDTH-1:0] rd1E, rd2E, rd3E, pcE, pc_plus4E, immE, pred_targetE, up_target;
    logic [DATA_WIDTH-1:0] ALU_op1E, ALU_op2E, ALU_outE, forwardAE, forwardBE, forwardCE;
    logic [DATA_WIDTH-1:0] csr_srcE, csr_rdataE, csr_wdataE, resultE;
    logic [REG_ADDR_WIDTH-1:0] rs1E, rs2E, rs3E, rdE;
    logic [RAS_PTR_WIDTH-1:0] ras_ptrE;
    logic [              2:0] funct3E;
    logic [              4:0] funct5E;
    logic validE, reg_writeE, branchE, jumpE, jalrE, loadE, atomicE, is_csrE, flushE, stallE, pred_takenE, mispredict, csr_alu_w_enE;
    logic [3:0] branch_ctrlE, mem_writeE;
    logic [4:0] ALU_ctrlE;
    logic [2:1] ALU_srcE;
    logic [1:0] result_srcE, forwardA_selE, forwardB_selE, forwardC_selE;
    logic up_en, up_taken;
    logic rs1_srcE, rs2_srcE, rs3_enE, rd_dstE, fpu_alu_selE;
    logic [1:0] fused_opcE;
    logic [DATA_WIDTH-1:0] fpu_outE;
    logic fpu_busyE;  // fdiv, fsqrt or fma instruction
    logic [2:0] frmE;
    logic [4:0] fflagsE;
    logic [2:0] up_type;

    // Memory
    logic [DATA_WIDTH-1:0] ALU_outM, forwardBM, immM, pc_plus4M, mem_outM, resultM, mem_inM, mem_mux_outM, atomic_resultM, atomic_wdataM;
    logic [REG_ADDR_WIDTH-1:0] rs2M, rdM;
    logic [2:0] funct3M;
    logic validM, reg_writeM, atomicM, stallM, loadM, rd_dstM;
    logic       l1d_miss;
    logic [4:0] funct5M;
    logic [3:0] mem_writeM, atomic_wenM, mem_wenM;
    logic [1:0] result_srcM;

    // Writeback
    logic [DATA_WIDTH-1:0] ALU_outW, mem_outW, immW, pc_plus4W, resultW;
    logic [REG_ADDR_WIDTH-1:0] rdW;
    logic validW, reg_writeW, stallW, rd_dstW;

    // Caches
    logic       freeze  /*verilator public_flat_rd*/;  // public so the testbenches can read it
    logic [1:0] result_srcW;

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
        funct5D = instrD[31:27];
        rs1D = instrD[19:15];
        rs2D = instrD[24:20];
        rs3D = funct5D;
        rdD = instrD[11:7];
    end

    control_unit control_unit (
        .opcode     (instrD[6:0]),
        .funct3     (funct3D),
        .funct7_5   (instrD[30]),
        .funct7_4   (instrD[29]),
        .funct7_0   (instrD[25]),
        .funct5     (funct5D),
        .reg_write  (reg_writeD),
        .branch     (branchD),
        .jump       (jumpD),
        .jalr       (jalrD),
        .load       (loadD),
        .atomic     (atomicD),
        .imm_src    (imm_srcD),
        .ALU_ctrl   (ALU_ctrlD),
        .ALU_src    (ALU_srcD),
        .mem_write  (mem_writeD),
        .result_src (result_srcD),
        .fused_opc  (fused_opcD),
        .is_csr     (is_csrD),
        .rs1_src    (rs1_srcD),
        .rs2_src    (rs2_srcD),
        .rs3_en     (rs3_enD),
        .rd_dst     (rd_dstD),
        .fpu_alu_sel(fpu_alu_selD)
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
        .WE3(reg_writeW & validW & !rd_dstW),
        .WD3(resultW),
        .RD1(x_rd1D),
        .RD2(x_rd2D),
        .a0 (a0)
    );

    fp_regfile #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) fp_regfile (
        .clk(clk),
        .rst(rst),
        .AD1(rs1D),
        .AD2(rs2D),
        .AD3(rs3D),
        .AD4(rdW),
        .WE4(reg_writeW & validW & rd_dstW),
        .WD4(resultW),
        .RD1(f_rd1D),
        .RD2(f_rd2D),
        .RD3(rd3D)
    );

    mux rd1_mux (
        .in0(x_rd1D),
        .in1(f_rd1D),
        .sel(rs1_srcD),
        .out(rd1D)
    );

    mux rd2_mux (
        .in0(x_rd2D),
        .in1(f_rd2D),
        .sel(rs2_srcD),
        .out(rd2D)
    );

    // Decode/execute registers
    decode_execute_reg #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH),
        .RAS_PTR_WIDTH (RAS_PTR_WIDTH)
    ) decode_execute_reg (
        .clk         (clk),
        .rst         (rst),
        .flushE      (flushE),
        .stallE      (stallE),
        .rd1D        (rd1D),
        .rd2D        (rd2D),
        .rd3D        (rd3D),
        .pcD         (pcD),
        .pc_plus4D   (pc_plus4D),
        .immD        (immD),
        .rs1D        (rs1D),
        .rs2D        (rs2D),
        .rs3D        (rs3D),
        .rdD         (rdD),
        .funct3D     (funct3D),
        .funct5D     (funct5D),
        .rd1E        (rd1E),
        .rd2E        (rd2E),
        .rd3E        (rd3E),
        .pcE         (pcE),
        .pc_plus4E   (pc_plus4E),
        .immE        (immE),
        .rs1E        (rs1E),
        .rs2E        (rs2E),
        .rs3E        (rs3E),
        .rdE         (rdE),
        .funct3E     (funct3E),
        .funct5E     (funct5E),
        .reg_writeD  (reg_writeD),
        .branchD     (branchD),
        .jumpD       (jumpD),
        .jalrD       (jalrD),
        .loadD       (loadD),
        .atomicD     (atomicD),
        .is_csrD     (is_csrD),
        .rs1_srcD    (rs1_srcD),
        .rs2_srcD    (rs2_srcD),
        .rs3_enD     (rs3_enD),
        .rd_dstD     (rd_dstD),
        .fpu_alu_selD(fpu_alu_selD),
        .result_srcD (result_srcD),
        .mem_writeD  (mem_writeD),
        .ALU_ctrlD   (ALU_ctrlD),
        .ALU_srcD    (ALU_srcD),
        .fused_opcD  (fused_opcD),
        .reg_writeE  (reg_writeE),
        .branchE     (branchE),
        .jumpE       (jumpE),
        .jalrE       (jalrE),
        .loadE       (loadE),
        .atomicE     (atomicE),
        .is_csrE     (is_csrE),
        .rs1_srcE    (rs1_srcE),
        .rs2_srcE    (rs2_srcE),
        .rs3_enE     (rs3_enE),
        .rd_dstE     (rd_dstE),
        .fpu_alu_selE(fpu_alu_selE),
        .result_srcE (result_srcE),
        .mem_writeE  (mem_writeE),
        .ALU_ctrlE   (ALU_ctrlE),
        .ALU_srcE    (ALU_srcE),
        .fused_opcE  (fused_opcE),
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

    mux4 #(
        .DATA_WIDTH(DATA_WIDTH)
    ) forwardC_mux (
        .in0(rd3E),
        .in1(resultW),
        .in2(resultM),
        .in3('0),
        .sel(forwardC_selE),
        .out(forwardCE)
    );

    mux #(
        .DATA_WIDTH(DATA_WIDTH)
    ) csr_src_mux (
        .in0(forwardAE),
        .in1({{27{1'b0}}, rs1E}),
        .sel(funct3E[2]),
        .out(csr_srcE)
    );

    mux #(
        .DATA_WIDTH(DATA_WIDTH)
    ) ALU_op1_mux (
        .in0(forwardAE),
        .in1(pcE),
        .sel(ALU_srcE[1]),
        .out(ALU_op1E)
    );

    mux #(
        .DATA_WIDTH(DATA_WIDTH)
    ) ALU_op2_mux (
        .in0(forwardBE),
        .in1(immE),
        .sel(ALU_srcE[2]),
        .out(ALU_op2E)
    );

    csr #(
        .DATA_WIDTH(DATA_WIDTH)
    ) csr (
        .clk      (clk),
        .rst      (rst),
        .w_en     (csr_alu_w_enE && is_csrE && validE && !freeze),
        .retire   (validW && !freeze),
        .wdata    (csr_wdataE),
        .rdata    (csr_rdataE),
        .addr     (immE[11:0]),
        .fflags_en(validE && fpu_alu_selE && !freeze && !fpu_busyE),              // every valid fp arithmetic instruction 
        .fflags_in(fflagsE),
        .frm      (frmE)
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

    fpu #(
        .DATA_WIDTH(DATA_WIDTH)
    ) FPU (
        .clk      (clk),
        .rst      (rst),
        .en       (validE && fpu_alu_selE),
        .hold     (freeze),
        .busy     (fpu_busyE),
        .funct5   (funct5E),
        .funct3   (funct3E),
        .frm      (frmE),
        .fused_opc(fused_opcE),
        .a        (forwardAE),
        .b        (forwardBE),
        .c        (forwardCE),
        .c_en     (rs3_enE),
        .rs2_0    (rs2E[0]),
        .out      (fpu_outE),
        .fflags   (fflagsE)
    );

    alu #(
        .DATA_WIDTH(DATA_WIDTH)
    ) ALU (
        .ALUOp1     (ALU_op1E),
        .ALUOp2     (ALU_op2E),
        .ALUctrl    (ALU_ctrlE),
        .ALUout     (ALU_outE),
        .branch_ctrl(branch_ctrlE)
    );

    mux4 #(
        .DATA_WIDTH(DATA_WIDTH)
    ) resultE_mux4 (
        .in0(ALU_outE),
        .in1(fpu_outE),
        .in2(csr_rdataE),
        .in3('0),
        .sel({is_csrE, fpu_alu_selE}),
        .out(resultE)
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
        .freeze      (freeze),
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
        .stallM     (stallM),
        .ALU_outE   (resultE),
        .forwardBE  (forwardBE),
        .immE       (immE),
        .pc_plus4E  (pc_plus4E),
        .rdE        (rdE),
        .rs2E       (rs2E),
        .funct3E    (funct3E),
        .funct5E    (funct5E),
        .reg_writeE (reg_writeE),
        .rd_dstE    (rd_dstE),
        .loadE      (loadE),
        .atomicE    (atomicE),
        .result_srcE(result_srcE),
        .mem_writeE (mem_writeE),
        .validE     (validE && !fpu_busyE),  // bubble into M while the fpu is busy
        .ALU_outM   (ALU_outM),
        .forwardBM  (forwardBM),
        .immM       (immM),
        .pc_plus4M  (pc_plus4M),
        .rdM        (rdM),
        .rs2M       (rs2M),
        .funct3M    (funct3M),
        .funct5M    (funct5M),
        .reg_writeM (reg_writeM),
        .rd_dstM    (rd_dstM),
        .loadM      (loadM),
        .atomicM    (atomicM),
        .result_srcM(result_srcM),
        .mem_writeM (mem_writeM),
        .validM     (validM)
    );

    // Memory: L1i + L1d -> L2 -> main memory   
    mux #(
        .DATA_WIDTH(DATA_WIDTH)
    ) mem_data_in_mux (
        .in0(forwardBM),
        .in1(atomic_wdataM),
        .sel(atomicM),
        .out(mem_inM)
    );

    mux #(
        .DATA_WIDTH(4)
    ) mem_wen_mux (
        .in0(mem_writeM & {4{validM}}),
        .in1(atomic_wenM),
        .sel(atomicM),
        .out(mem_wenM)
    );


    memory #(
        .ADDR_WIDTH    (ADDR_WIDTH),
        .DATA_WIDTH    (DATA_WIDTH),
        .L1I_CAPACITY  (L1I_CAPACITY),
        .L1I_WAYS      (L1I_WAYS),
        .L1I_BLOCK_SIZE(L1I_BLOCK_SIZE),
        .L1D_CAPACITY  (L1D_CAPACITY),
        .L1D_WAYS      (L1D_WAYS),
        .L1D_BLOCK_SIZE(L1D_BLOCK_SIZE),
        .L2_CAPACITY   (L2_CAPACITY),
        .L2_WAYS       (L2_WAYS),
        .L2_BLOCK_SIZE (L2_BLOCK_SIZE),
        .MEM_LATENCY   (MEM_LATENCY),
        .PROGRAM_FILE  (PROGRAM_FILE),
        .DATA_FILE     (DATA_FILE)
    ) mem (
        .clk           (clk),
        .rst           (rst),
        .pc            (pcF),
        .fetch         (~rst),
        .instr         (instrF),
        .l1i_miss      (l1i_miss),
        .l1i_misaligned(l1i_misaligned),
        .funct3        (funct3M),
        .data_addr     (ALU_outM),
        .data_in       (mem_inM),
        .load          (loadM),
        .w_en          (mem_wenM),
        .data_out      (mem_outM),
        .l1d_miss      (l1d_miss),
        .l1d_misaligned(l1d_misaligned)
    );

    // Memory/writeback registers
    atomic_unit #(
        .ADDR_WIDTH(ADDR_WIDTH)
    ) atomic_unit (
        .clk       (clk),
        .rst       (rst),
        // enable must not depend on l1d_miss: it forms a combinational loop otherwise
        .enable    (validM && !l1i_miss),
        .hold      (l1d_miss),
        .atomic_en (atomicM && validM),
        .funct5    (funct5M),
        .funct3    (funct3M),
        .rs2_zero  (rs2M == 0),
        .addr      (ALU_outM),
        .data_in   (forwardBM),
        .mem_data  (mem_outM),
        .store_en  (mem_writeM & {4{validM}}),
        .result    (atomic_resultM),
        .write_data(atomic_wdataM),
        .write_en  (atomic_wenM),
        .flag      (atomic_flag)
    );

    mux #(
        .DATA_WIDTH(DATA_WIDTH)
    ) atomic_or_L1d_data_out_mux (
        .in0(mem_outM),
        .in1(atomic_resultM),
        .sel(atomicM),
        .out(mem_mux_outM)
    );


    memory_writeback_reg #(
        .DATA_WIDTH    (DATA_WIDTH),
        .REG_ADDR_WIDTH(REG_ADDR_WIDTH)
    ) memory_writeback_reg (
        .clk        (clk),
        .rst        (rst),
        .stallW     (stallW),
        .ALU_outM   (ALU_outM),
        .mem_outM   (mem_mux_outM),
        .immM       (immM),
        .pc_plus4M  (pc_plus4M),
        .rdM        (rdM),
        .reg_writeM (reg_writeM),
        .rd_dstM    (rd_dstM),
        .result_srcM(result_srcM),
        .validM     (validM),
        .ALU_outW   (ALU_outW),
        .mem_outW   (mem_outW),
        .immW       (immW),
        .pc_plus4W  (pc_plus4W),
        .rdW        (rdW),
        .reg_writeW (reg_writeW),
        .rd_dstW    (rd_dstW),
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
        .l1i_miss     (l1i_miss),
        .l1d_miss     (l1d_miss),
        .freeze       (freeze),
        .stallF       (stallF),
        .rs1D         (rs1D),
        .rs2D         (rs2D),
        .rs3D         (rs3D),
        .rs1_srcD     (rs1_srcD),
        .rs2_srcD     (rs2_srcD),
        .rs3_enD      (rs3_enD),
        .validD       (validD),
        .stallD       (stallD),
        .flushD       (flushD),
        .rs1E         (rs1E),
        .rs2E         (rs2E),
        .rs3E         (rs3E),
        .rdE          (rdE),
        .rs1_srcE     (rs1_srcE),
        .rs2_srcE     (rs2_srcE),
        .rd_dstE      (rd_dstE),
        .result_srcE  (result_srcE),
        .mispredict   (mispredict),
        .validE       (validE),
        .fpu_busy     (fpu_busyE),
        .forwardA_selE(forwardA_selE),
        .forwardB_selE(forwardB_selE),
        .forwardC_selE(forwardC_selE),
        .flushE       (flushE),
        .stallE       (stallE),
        .stallM       (stallM),
        .rdM          (rdM),
        .rd_dstM      (rd_dstM),
        .reg_writeM   (reg_writeM),
        .validM       (validM),
        .rdW          (rdW),
        .rd_dstW      (rd_dstW),
        .validW       (validW),
        .reg_writeW   (reg_writeW),
        .stallW       (stallW)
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

endmodule
