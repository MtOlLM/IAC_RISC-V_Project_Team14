// FP32 float to int test wrapper: unpack -> cvt_w_s, wired as in fpu.sv
// only used by tb/tests/fp32_cvt_w_s_wrap_tb.cpp
module fp32_cvt_w_s_wrap (
    input  logic [31:0] a,
    input  logic        is_unsigned,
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
    logic               nv;
    logic               nx;

    fp32_unpack u_unpack_a (
        .x         (a),
        .sign      (sign_a),
        .exp       (exp_a),
        .frac      (frac_a),
        .is_zero   (zero_a),
        .is_subnorm(),
        .is_inf    (inf_a),
        .is_nan    (nan_a),
        .is_snan   ()
    );

    fp32_cvt_w_s u_cvt_w_s (
        .sign_a     (sign_a),
        .exp_a      (exp_a),
        .frac_a     (frac_a),
        .zero_a     (zero_a),
        .inf_a      (inf_a),
        .nan_a      (nan_a),
        .is_unsigned(is_unsigned),
        .rm         (rm),
        .result     (result),
        .nv         (nv),
        .nx         (nx)
    );

    assign fflags = {nv, 3'b0, nx};
endmodule
