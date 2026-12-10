// FP32 add / sub test wrapper: unpack -> add_sub -> pack, wired as in fpu.sv
// only used by tb/tests/fp32_add_sub_wrap_tb.cpp
module fp32_add_sub_wrap (
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic        sub,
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

    //result, ready for the packer
    logic               sign_r;
    logic signed [ 9:0] exp_r;
    logic        [25:0] frac_r;
    logic               zero_r;
    logic               inf_r;
    logic               nan_r;
    logic               nv;
    logic        [ 4:0] pack_flags;

    /* verilator lint_off PINCONNECTEMPTY */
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
    /* verilator lint_on PINCONNECTEMPTY */

    fp32_add_sub u_add_sub (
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
        .sub   (sub),
        .rm    (rm),
        .sign_r(sign_r),
        .exp_r (exp_r),
        .frac_r(frac_r),
        .zero_r(zero_r),
        .inf_r (inf_r),
        .nan_r (nan_r),
        .nv    (nv)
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
