// FP32 int to float test wrapper: cvt_s_w -> pack, wired as in fpu.sv
// only used by tb/tests/fp32_cvt_s_w_wrap_tb.cpp
module fp32_cvt_s_w_wrap (
    input  logic [31:0] x,
    input  logic        is_unsigned,
    input  logic [ 2:0] rm,
    output logic [31:0] result,
    output logic [ 4:0] fflags
);
    //result, ready for the packer
    logic               sign_r;
    logic signed [ 9:0] exp_r;
    logic        [25:0] frac_r;
    logic               zero_r;
    logic               inf_r;
    logic               nan_r;

    fp32_cvt_s_w u_cvt_s_w (
        .x          (x),
        .is_unsigned(is_unsigned),
        .sign_r     (sign_r),
        .exp_r      (exp_r),
        .frac_r     (frac_r),
        .zero_r     (zero_r),
        .inf_r      (inf_r),
        .nan_r      (nan_r)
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
        .fflags (fflags)
    );
endmodule
