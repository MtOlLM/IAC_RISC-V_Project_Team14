module hazard_unit #(
    parameter REG_ADDR_WIDTH = 5
) (
    // whole pipeline freezes while an L1 cache misses
    input  logic                      l1i_miss,
    input  logic                      l1d_miss,
    output logic                      freeze,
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
    output logic                      stallE,
    //Memory
    output logic                      stallM,
    input  logic [REG_ADDR_WIDTH-1:0] rdM,
    input  logic                      reg_writeM,
    input  logic                      validM,
    //Write
    input  logic [REG_ADDR_WIDTH-1:0] rdW,
    input  logic                      validW,
    input  logic                      reg_writeW,
    output logic                      stallW



);
    typedef enum logic [1:0] {
        NO_FORWARD = 2'b00,
        RESULT_W   = 2'b01,
        RESULT_M   = 2'b10
    } forward_type;

    logic fwd_m, fwd_w;
    logic load_e, lw_stall;

    always_comb begin
        freeze = l1i_miss || l1d_miss;

        fwd_m  = validM && reg_writeM && (rdM != 5'b0);
        fwd_w  = validW && reg_writeW && (rdW != 5'b0);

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
        load_e   = validE && (result_srcE == 2'b01) && (rdE != 5'b0);
        lw_stall = load_e && validD && ((rdE == rs1D) || (rdE == rs2D));

        // a freeze holds every stage, so it wins over the load stall and the flushes
        stallF   = lw_stall || freeze;
        stallD   = lw_stall || freeze;
        stallE   = freeze;
        stallM   = freeze;
        stallW   = freeze;

        //flushes, held low until the freeze ends (mispredict has already ANDed with !flush )
        flushD   = mispredict;
        flushE   = (lw_stall && !freeze) || mispredict;
    end
endmodule
