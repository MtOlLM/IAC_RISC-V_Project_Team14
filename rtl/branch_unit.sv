module branch_unit #(
    parameter DATA_WIDTH     = 32,
    parameter REG_ADDR_WIDTH = 5
) (
    input  logic                      validE,
    input  logic [               3:0] branch_ctrlE,
    input  logic [               2:0] funct3E,
    input  logic [REG_ADDR_WIDTH-1:0] rs1E,
    input  logic [REG_ADDR_WIDTH-1:0] rdE,
    input  logic                      jalrE,
    input  logic                      jumpE,
    input  logic                      branchE,
    input  logic [    DATA_WIDTH-1:0] ALU_outE,
    input  logic [    DATA_WIDTH-1:0] btaE,
    input  logic [    DATA_WIDTH-1:0] pred_targetE,
    input  logic [    DATA_WIDTH-1:0] pc_plus4E,
    input  logic                      pred_takenE,
    input  logic                      freeze,
    output logic                      up_en,
    output logic                      mispredict,
    output logic                      up_taken,
    output logic [    DATA_WIDTH-1:0] up_target,
    output logic [               2:0] up_type
);
    typedef enum logic [2:0] {
        BEQ  = 3'b000,
        BNE  = 3'b001,
        BLT  = 3'b100,
        BGE  = 3'b101,
        BLTU = 3'b110,
        BGEU = 3'b111
    } branch_type;

    typedef enum logic [2:0] {
        BR_COND = 3'b000,
        BR_JUMP = 3'b001,
        BR_CALL = 3'b010,
        BR_RET  = 3'b011,
        BR_CORO = 3'b100
    } redirection_type;

    assign up_en = validE && (jumpE || branchE) && !freeze;

    always_comb begin
        up_taken  = 1'b0;
        up_target = pc_plus4E;

        if (branchE) begin
            case (funct3E)
                BEQ:     up_taken = branch_ctrlE[3];
                BNE:     up_taken = ~branch_ctrlE[3];
                BLT:     up_taken = branch_ctrlE[1];
                BGE:     up_taken = ~branch_ctrlE[1];
                BLTU:    up_taken = branch_ctrlE[0];
                BGEU:    up_taken = ~branch_ctrlE[0];
                default: ;
            endcase
            if (up_taken) up_target = btaE;
        end

        if (jumpE) begin
            up_taken  = 1'b1;
            up_target = jalrE ? (ALU_outE & ~32'h1) : ALU_outE;
        end

        mispredict = validE && ((up_taken != pred_takenE) || (up_taken && up_target != pred_targetE)) && !freeze;
    end

    //up_type
    logic link_rs1, link_rd;

    always_comb begin
        link_rs1 = (rs1E == REG_ADDR_WIDTH'(1)) || (rs1E == REG_ADDR_WIDTH'(5));
        link_rd  = (rdE == REG_ADDR_WIDTH'(1)) || (rdE == REG_ADDR_WIDTH'(5));

        if (branchE) up_type = BR_COND;
        else if (jalrE && link_rs1 && link_rd && rdE != rs1E) up_type = BR_CORO;
        else if (link_rd) up_type = BR_CALL;
        else if (jalrE && link_rs1) up_type = BR_RET;
        else up_type = BR_JUMP;
    end
endmodule
