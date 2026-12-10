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
    input  logic [REG_ADDR_WIDTH-1:0] rs3D,
    input  logic                      rs1_srcD,
    input  logic                      rs2_srcD,
    input  logic                      rs3_enD,
    input  logic                      validD,
    output logic                      stallD,
    output logic                      flushD,
    //Execution
    input  logic [REG_ADDR_WIDTH-1:0] rs1E,
    input  logic [REG_ADDR_WIDTH-1:0] rs2E,
    input  logic [REG_ADDR_WIDTH-1:0] rs3E,
    input  logic [REG_ADDR_WIDTH-1:0] rdE,
    input  logic                      rs1_srcE,
    input  logic                      rs2_srcE,
    input  logic                      rd_dstE,
    input  logic [               1:0] result_srcE,
    input  logic                      mispredict,
    input  logic                      validE,
    input  logic                      fpu_busy,       // multi-cycle fp instruction in E
    output logic [               1:0] forwardA_selE,
    output logic [               1:0] forwardB_selE,
    output logic [               1:0] forwardC_selE,
    output logic                      flushE,
    output logic                      stallE,
    //Memory
    output logic                      stallM,
    input  logic [REG_ADDR_WIDTH-1:0] rdM,
    input  logic                      rd_dstM,
    input  logic                      reg_writeM,
    input  logic                      validM,
    //Write
    input  logic [REG_ADDR_WIDTH-1:0] rdW,
    input  logic                      rd_dstW,
    input  logic                      validW,
    input  logic                      reg_writeW,
    output logic                      stallW



);
    typedef enum logic [1:0] {
        NO_FORWARD = 2'b00,
        RESULT_W   = 2'b01,
        RESULT_M   = 2'b10
    } forward_type;

    localparam logic [REG_ADDR_WIDTH:0] X0 = '0;

    //encode fp regs and int regs together inside the hazard unit
    //{1'b1, reg_num} for fp and {1'b0, reg_num} for int
    logic [REG_ADDR_WIDTH:0] rs1D_t, rs2D_t, rs3D_t, rs1E_t, rs2E_t, rs3E_t, rdE_t, rdM_t, rdW_t;

    logic fwd_m, fwd_w;
    logic load_e, lw_stall;

    always_comb begin
        freeze = l1i_miss || l1d_miss;

        rs1D_t = {rs1_srcD, rs1D};
        rs2D_t = {rs2_srcD, rs2D};
        rs3D_t = {1'b1, rs3D};
        rs1E_t = {rs1_srcE, rs1E};
        rs2E_t = {rs2_srcE, rs2E};
        rs3E_t = {1'b1, rs3E};
        rdE_t  = {rd_dstE, rdE};
        rdM_t  = {rd_dstM, rdM};
        rdW_t  = {rd_dstW, rdW};

        fwd_m  = validM && reg_writeM && (rdM_t != X0);
        fwd_w  = validW && reg_writeW && (rdW_t != X0);

        //Forwarding
        //Op1
        if (fwd_m && (rdM_t == rs1E_t)) forwardA_selE = RESULT_M;
        else if (fwd_w && (rdW_t == rs1E_t)) forwardA_selE = RESULT_W;
        else forwardA_selE = NO_FORWARD;

        //Op2
        if (fwd_m && (rdM_t == rs2E_t)) forwardB_selE = RESULT_M;
        else if (fwd_w && (rdW_t == rs2E_t)) forwardB_selE = RESULT_W;
        else forwardB_selE = NO_FORWARD;

        //Op3
        //no harm even if rs3_en is low
        if (fwd_m && (rdM_t == rs3E_t)) forwardC_selE = RESULT_M;
        else if (fwd_w && (rdW_t == rs3E_t)) forwardC_selE = RESULT_W;
        else forwardC_selE = NO_FORWARD;

        //load stalls (lw and flw)
        load_e   = validE && (result_srcE == 2'b01) && (rdE_t != X0);
        lw_stall = load_e && validD && ((rdE_t == rs1D_t) || (rdE_t == rs2D_t) || (rs3_enD && rdE_t == rs3D_t));

        // a freeze holds every stage, so it wins over the load stall and the flushes
        // a busy fpu holds F, D and E, top sends a bubble into M
        stallF   = lw_stall || freeze || fpu_busy;
        stallD   = lw_stall || freeze || fpu_busy;
        stallE   = freeze || fpu_busy;
        stallM   = freeze;
        stallW   = freeze;

        //flushes, held low until the freeze ends (mispredict has already ANDed with !flush )
        flushD   = mispredict;
        flushE   = (lw_stall && !freeze) || mispredict;
    end
endmodule
