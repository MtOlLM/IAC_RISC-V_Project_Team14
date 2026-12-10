// FP32 sqrt test wrapper: unpack -> sqrt -> pack, wired as in fpu.sv
// only used by tb/tests/fp32_sqrt_wrap_tb.cpp
module fp32_sqrt_wrap (
    input  logic        clk,
    input  logic        rst,
    input  logic        start,
    input  logic        hold,
    output logic        busy,
    output logic        done,
    input  logic [31:0] a,
    input  logic [ 2:0] rm,
    output logic [31:0] result,
    output logic [ 4:0] fflags
);
    //unpacked operand
    logic               sign_a;
    logic signed [ 9:0] exp_a;
    logic        [23:0] frac_a;
    logic               zero_a;
    logic               inf_a;
    logic               nan_a;
    logic               snan_a;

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

    fp32_sqrt u_sqrt (
        .clk   (clk),
        .rst   (rst),
        .start (start),
        .hold  (hold),
        .busy  (busy),
        .done  (done),
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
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
