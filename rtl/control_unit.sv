module control_unit (
    input  logic [  6:0] opcode,
    input  logic [14:12] funct3,
    input  logic         funct7_5,
    input  logic         funct7_4,
    input  logic         funct7_0,
    input  logic [  4:0] funct5,
    output logic         reg_write,
    output logic         branch,
    output logic         jump,        // for jal or jalr
    output logic         jalr,
    output logic         load,
    output logic         atomic,
    output logic [  2:0] imm_src,
    output logic [  4:0] ALU_ctrl,
    output logic [  2:1] ALU_src,     //[1] for op1 and [2] for op2
    output logic [  3:0] mem_write,
    output logic [  1:0] result_src,
    output logic [  1:0] fused_opc,
    output logic         is_csr,
    output logic         rs1_src,
    output logic         rs2_src,
    output logic         rs3_en,
    output logic         rd_dst,
    output logic         fpu_alu_sel
);

    typedef enum logic [2:0] {
        I_IMM,
        S_IMM,
        B_IMM,
        U_IMM,
        J_IMM,
        A_IMM
    } imm_type;

    typedef enum logic {
        FALSE,
        TRUE
    } true_false_type;

    typedef enum logic [1:0] {
        ALU_OUT,
        MEM_OUT,
        IMM,
        INC_PC
    } result_src_type;

    localparam logic [4:0] ADD           = 5'b0_0_000;
    localparam logic [1:0] FMADD         = 2'b00;

    localparam logic [6:0] OPTYPE_A      = 7'b010_1111;
    localparam logic [6:0] OPTYPE_R      = 7'b011_0011;
    localparam logic [6:0] OPTYPE_I      = 7'b001_0011;
    localparam logic [6:0] OPTYPE_S      = 7'b010_0011;
    localparam logic [6:0] OPTYPE_B      = 7'b110_0011;
    localparam logic [6:0] OPTYPE_LUI    = 7'b011_0111;
    localparam logic [6:0] OPTYPE_AUIPC  = 7'b001_0111;
    localparam logic [6:0] OPTYPE_JALR   = 7'b110_0111;
    localparam logic [6:0] OPTYPE_I_L    = 7'b000_0011;  //load instructions
    localparam logic [6:0] OPTYPE_JAL    = 7'b110_1111;
    localparam logic [6:0] OPTYPE_CSR    = 7'b111_0011;

    localparam logic [6:0] OPTYPE_FLW    = 7'b000_0111;
    localparam logic [6:0] OPTYPE_FSW    = 7'b010_0111;
    localparam logic [6:0] OPTYPE_FMADD  = 7'b100_0011;
    localparam logic [6:0] OPTYPE_FMSUB  = 7'b100_0111;
    localparam logic [6:0] OPTYPE_FNMSUB = 7'b100_1011;
    localparam logic [6:0] OPTYPE_FNMADD = 7'b100_1111;
    localparam logic [6:0] OPTYPE_2OP_FP = 7'b101_0011;  //2 oprands fp arithmetic instructions

    //funct5 of fp instr with either rs or rd in integer regfile
    localparam logic [4:0] FP_CVT_W_S    = 5'b11000;     //fcvt.w(u).s: rd
    localparam logic [4:0] FP_CVT_S_W    = 5'b11010;     //fcvt.s.w(u): rs1
    localparam logic [4:0] FP_MV_X_W     = 5'b11100;     //fmv.x.w: rd
    localparam logic [4:0] FP_MV_W_X     = 5'b11110;     //fmv.w.x: rs1
    localparam logic [4:0] FP_CMP        = 5'b10100;     //feq, flt, fle: rd



    always_comb begin
        ALU_ctrl = ADD;
        fused_opc = FMADD;

        reg_write = FALSE;
        imm_src = I_IMM;
        ALU_src = {2{FALSE}};
        mem_write = {4{FALSE}};
        result_src = ALU_OUT;
        branch = FALSE;
        jump = FALSE;
        jalr = FALSE;
        load = FALSE;
        atomic = FALSE;
        is_csr = FALSE;
        rs1_src = FALSE;
        rs2_src = FALSE;
        rs3_en = FALSE;
        rd_dst = FALSE;
        fpu_alu_sel = FALSE;

        case (opcode)
            OPTYPE_A: begin
                atomic     = TRUE;
                reg_write  = TRUE;
                load       = TRUE;
                result_src = MEM_OUT;
                //make ALU_out = rd1
                ALU_src[2] = TRUE;
                imm_src    = A_IMM;  //gives 0 imm
            end
            OPTYPE_R: begin
                reg_write = TRUE;
                if (funct7_4 == 1) begin
                    ALU_ctrl = {funct7_0, funct7_4, funct3};
                end else begin
                    ALU_ctrl = {funct7_0, funct7_5, funct3};
                end
            end
            OPTYPE_I: begin
                reg_write  = TRUE;
                ALU_src[2] = TRUE;
                ALU_ctrl   = {2'b00, funct3};
                // Only right shifts use instruction bit 30.
                if (funct3 == 3'b101) ALU_ctrl[3] = funct7_5;
            end
            OPTYPE_S: begin
                imm_src    = S_IMM;
                ALU_src[2] = TRUE;
                case (funct3[13:12])
                    2'b00:   mem_write = 4'b0001;
                    2'b01:   mem_write = 4'b0011;
                    2'b10:   mem_write = 4'b1111;
                    default: mem_write = 4'b0000;
                endcase
            end
            OPTYPE_B: begin
                imm_src = B_IMM;
                branch  = TRUE;  // taken/not-taken is decided in branch_unit
            end
            OPTYPE_I_L: begin
                reg_write  = TRUE;
                ALU_src[2] = TRUE;
                result_src = MEM_OUT;
                load       = TRUE;
            end
            OPTYPE_AUIPC: begin
                reg_write  = TRUE;
                imm_src    = U_IMM;
                ALU_src[1] = TRUE;
                ALU_src[2] = TRUE;
            end
            OPTYPE_LUI: begin
                reg_write  = TRUE;
                imm_src    = U_IMM;
                result_src = IMM;
            end
            OPTYPE_JALR: begin
                jump       = TRUE;
                reg_write  = TRUE;
                ALU_src[2] = TRUE;
                result_src = INC_PC;
                jalr       = TRUE;
            end
            OPTYPE_JAL: begin
                jump       = TRUE;
                reg_write  = TRUE;
                imm_src    = J_IMM;
                result_src = INC_PC;
                ALU_src[1] = TRUE;
                ALU_src[2] = TRUE;
            end
            OPTYPE_CSR: begin
                if (funct3 != 3'b000) begin
                    is_csr = TRUE;
                    reg_write = TRUE;
                end
            end
            OPTYPE_FLW: begin
                //the cache already treats funct3 = 010 as a word load
                reg_write  = TRUE;
                ALU_src[2] = TRUE;
                result_src = MEM_OUT;
                load       = TRUE;
                rd_dst     = TRUE;
            end
            OPTYPE_FSW: begin
                imm_src    = S_IMM;
                ALU_src[2] = TRUE;
                mem_write  = 4'b1111;
                rs2_src    = TRUE;
            end
            OPTYPE_2OP_FP: begin
                reg_write   = TRUE;
                fpu_alu_sel = TRUE;
                rs1_src     = !(funct5 == FP_CVT_S_W || funct5 == FP_MV_W_X);
                rs2_src     = TRUE;
                rd_dst      = !(funct5 == FP_CMP || funct5 == FP_CVT_W_S || funct5 == FP_MV_X_W);
            end
            OPTYPE_FMADD, OPTYPE_FMSUB, OPTYPE_FNMSUB, OPTYPE_FNMADD: begin
                reg_write   = TRUE;
                fpu_alu_sel = TRUE;
                rs1_src     = TRUE;
                rs2_src     = TRUE;
                rs3_en      = TRUE;
                rd_dst      = TRUE;
                fpu_alu_sel = TRUE;
                fused_opc   = opcode[3:2];
            end
            default: ;
        endcase

    end
endmodule
