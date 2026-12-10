//takes two cycles to finish so the delay is similar to other fp instructions
module fp32_fma (
    input logic clk,
    input logic rst,
    input logic start,
    input logic hold,

    input logic [1:0] fused_opc,
    input logic [2:0] rm,

    //product, from fp32_mul
    input logic               sign_p,
    input logic signed [ 9:0] exp_p,
    input logic        [47:0] frac_p,
    input logic               zero_p,
    input logic               inf_p,
    input logic               nan_p,
    input logic               nv_p,

    //oprand c
    input logic               sign_c,
    input logic signed [ 9:0] exp_c,
    input logic        [23:0] frac_c,
    input logic               zero_c,
    input logic               inf_c,
    input logic               nan_c,
    input logic               snan_c,

    output logic busy,
    output logic done,

    output logic               sign_r,
    output logic signed [ 9:0] exp_r,
    output logic        [25:0] frac_r,
    output logic               zero_r,
    output logic               inf_r,
    output logic               nan_r,
    output logic               nv
);
    typedef enum logic {
        IDLE,
        DONE
    } state_t;

    state_t             state;

    //buffer
    logic               sign_p_bf;
    logic signed [ 9:0] exp_p_bf;
    logic        [47:0] frac_p_bf;
    logic               zero_p_bf;
    logic               inf_p_bf;
    logic               nan_p_bf;
    logic               sign_c_bf;
    logic signed [ 9:0] exp_c_bf;
    logic        [23:0] frac_c_bf;
    logic               zero_c_bf;
    logic               inf_c_bf;
    logic               nan_c_bf;
    logic               nv_bf;  // nv of the product, or c is a sig NaN
    logic               sub_bf;  // subtract c
    logic        [ 2:0] rm_bf;

    logic               nv_add;  // inf - inf

    assign busy = (state == IDLE) && start;
    assign done = (state == DONE);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
        end else begin
            case (state)
                IDLE:
                if (start) begin
                    sign_p_bf <= sign_p ^ fused_opc[1];  // negate the product
                    exp_p_bf  <= exp_p;
                    frac_p_bf <= frac_p;
                    zero_p_bf <= zero_p;
                    inf_p_bf  <= inf_p && !nan_p;  // NaN has a higher priority
                    nan_p_bf  <= nan_p;
                    sign_c_bf <= sign_c;
                    exp_c_bf  <= exp_c;
                    frac_c_bf <= frac_c;
                    zero_c_bf <= zero_c;
                    inf_c_bf  <= inf_c;
                    nan_c_bf  <= nan_c;
                    nv_bf     <= nv_p || snan_c;
                    sub_bf    <= fused_opc[0];  // negate c
                    rm_bf     <= rm;
                    state     <= DONE;
                end

                DONE: if (!hold) state <= IDLE;

                default: state <= IDLE;
            endcase
        end
    end

    fp32_add_sub #(
        .FW(48)
    ) u_add_sub (
        .sign_a(sign_p_bf),
        .exp_a (exp_p_bf),
        .frac_a(frac_p_bf),
        .zero_a(zero_p_bf),
        .inf_a (inf_p_bf),
        .nan_a (nan_p_bf),
        .snan_a(1'b0),
        .sign_b(sign_c_bf),
        .exp_b (exp_c_bf),
        .frac_b({frac_c_bf, 24'b0}),
        .zero_b(zero_c_bf),
        .inf_b (inf_c_bf),
        .nan_b (nan_c_bf),
        .snan_b(1'b0),
        .sub   (sub_bf),
        .rm    (rm_bf),
        .sign_r(sign_r),
        .exp_r (exp_r),
        .frac_r(frac_r),
        .zero_r(zero_r),
        .inf_r (inf_r),
        .nan_r (nan_r),
        .nv    (nv_add)
    );

    assign nv = nv_bf || nv_add;
endmodule
