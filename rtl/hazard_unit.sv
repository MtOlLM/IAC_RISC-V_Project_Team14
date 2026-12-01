module hazard_unit #(
    parameter REG_ADDR_WIDTH = 5
) (
    // Fetch
    output logic                      stallF,
    // Decode
    input  logic [REG_ADDR_WIDTH-1:0] rs1D,
    input  logic [REG_ADDR_WIDTH-1:0] rs2D,
    input  logic                      validD,
    output logic                      stallD,
    output logic                      flushD,
    //Execution
    input  logic [REG_ADDR_WIDTH-1:0] rs1E,
    input  logic [REG_ADDR_WIDTH-1:0] rs2E,
    input  logic [REG_ADDR_WIDTH-1:0] rdE,
    input  logic [               1:0] result_srcE,
    input  logic                      mispredict,
    input  logic                      validE,
    output logic [               1:0] forwardA_selE,
    output logic [               1:0] forwardB_selE,
    output logic                      flushE,
    //Memory
    input  logic [REG_ADDR_WIDTH-1:0] rdM,
    input  logic                      reg_writeM,
    input  logic                      validM,
    //Write
    input  logic [REG_ADDR_WIDTH-1:0] rdW,
    input  logic                      validW,
    input  logic                      reg_writeW



);
    typedef enum logic [1:0] {
        NO_FORWARD  = 2'b00,
        RESULT_W    = 2'b01,
        RESULT_M = 2'b10
    } forward_type;

    logic fwd_m, fwd_w;
    logic load_e, lw_stall;

    always_comb begin
        fwd_m = validM && reg_writeM && (rdM != 5'b0);
        fwd_w = validW && reg_writeW && (rdW != 5'b0);

        //Forwarding
        //Op1
        if (fwd_m && (rdM == rs1E)) forwardA_selE = RESULT_M;
        else if (fwd_w && (rdW == rs1E)) forwardA_selE = RESULT_W;
        else forwardA_selE = NO_FORWARD;

        //Op2
        if (fwd_m && (rdM == rs2E)) forwardB_selE = RESULT_M;
        else if (fwd_w && (rdW == rs2E)) forwardB_selE = RESULT_W;
        else forwardB_selE = NO_FORWARD;

        //load stalls
        load_e = validE && (result_srcE == 2'b01) && (rdE != 5'b0);
        lw_stall = load_e && validD && ((rdE == rs1D) || (rdE == rs2D));

        stallF  = lw_stall;
        stallD  = lw_stall;

        //flushes
        flushD  = mispredict; //all redirections are always not taken at this point
        flushE  = lw_stall || mispredict;
    end
endmodule
