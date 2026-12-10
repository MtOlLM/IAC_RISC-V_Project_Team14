// FP32 fused multiply-add test wrapper: unpack x3 -> mul -> fma -> pack, wired as in fpu.sv
// only used by tb/tests/fp32_fma_wrap_tb.cpp
module fp32_fma_wrap (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,
    input  logic        hold,
    output logic        busy,
    output logic        done,
    input  logic [ 1:0] fused_opc,
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic [31:0] c,
    input  logic [ 2:0] rm,
    output logic [31:0] result,
    output logic [ 4:0] fflags
);
    //unpacked operands
    logic               sign_a;
    logic signed [ 9:0] exp_a;
    logic        [23:0] frac_a;
    logic               zero_a;
    logic               inf_a;
    logic               nan_a;
    logic               snan_a;

    logic               sign_b;
    logic signed [ 9:0] exp_b;
    logic        [23:0] frac_b;
    logic               zero_b;
    logic               inf_b;
    logic               nan_b;
    logic               snan_b;

    logic               sign_c;
    logic signed [ 9:0] exp_c;
    logic        [23:0] frac_c;
    logic               zero_c;
    logic               inf_c;
    logic               nan_c;
    logic               snan_c;

    //product
    logic               sign_p;
    logic signed [ 9:0] exp_p;
    logic        [47:0] frac_p;
    logic               zero_p;
    logic               inf_p;
    logic               nan_p;
    logic               nv_p;

    //result
    logic               sign_r;
    logic signed [ 9:0] exp_r;
    logic        [25:0] frac_r;
    logic               zero_r;
    logic               inf_r;
    logic               nan_r;
    logic               nv;
    logic        [ 4:0] pack_flags;

    fp32_unpack u_unpack_a (
        .x         (a),
        .sign      (sign_a),
        .exp       (exp_a),
        .frac      (frac_a),
        .is_zero   (zero_a),
        .is_subnorm(),
        .is_inf    (inf_a),
        .is_nan    (nan_a),
        .is_snan   (snan_a)
    );

    fp32_unpack u_unpack_b (
        .x         (b),
        .sign      (sign_b),
        .exp       (exp_b),
        .frac      (frac_b),
        .is_zero   (zero_b),
        .is_subnorm(),
        .is_inf    (inf_b),
        .is_nan    (nan_b),
        .is_snan   (snan_b)
    );

    fp32_unpack u_unpack_c (
        .x         (c),
        .sign      (sign_c),
        .exp       (exp_c),
        .frac      (frac_c),
        .is_zero   (zero_c),
        .is_subnorm(),
        .is_inf    (inf_c),
        .is_nan    (nan_c),
        .is_snan   (snan_c)
    );

    fp32_mul u_mul (
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
        .sign_b(sign_b),
        .exp_b (exp_b),
        .frac_b(frac_b),
        .zero_b(zero_b),
        .inf_b (inf_b),
        .nan_b (nan_b),
        .snan_b(snan_b),
        .sign_r(sign_p),
        .exp_r (exp_p),
        .frac_r(),        // rounded product, only for fmul
        .zero_r(zero_p),
        .inf_r (inf_p),
        .nan_r (nan_p),
        .nv    (nv_p),
        .frac_p(frac_p)
    );

    fp32_fma u_fma (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .hold     (hold),
        .fused_opc(fused_opc),
        .rm       (rm),
        .sign_p   (sign_p),
        .exp_p    (exp_p),
        .frac_p   (frac_p),
        .zero_p   (zero_p),
        .inf_p    (inf_p),
        .nan_p    (nan_p),
        .nv_p     (nv_p),
        .sign_c   (sign_c),
        .exp_c    (exp_c),
        .frac_c   (frac_c),
        .zero_c   (zero_c),
        .inf_c    (inf_c),
        .nan_c    (nan_c),
        .snan_c   (snan_c),
        .busy     (busy),
        .done     (done),
        .sign_r   (sign_r),
        .exp_r    (exp_r),
        .frac_r   (frac_r),
        .zero_r   (zero_r),
        .inf_r    (inf_r),
        .nan_r    (nan_r),
        .nv       (nv)
    );

    fp32_pack u_pack (
        .sign   (sign_r),
        .exp    (exp_r),
        .frac   (frac_r),
        .rm     (rm),
        .is_zero(zero_r),
        .is_inf (inf_r),
        .is_nan (nan_r),
        .result (result),
        .fflags (pack_flags)
    );

    assign fflags = pack_flags | {nv, 4'b0};
endmodule
