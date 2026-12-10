module fp32_cvt_s_w (
    input logic [31:0] x,
    input logic        is_unsigned, // 1: fcvt.s.wu

    output logic               sign_r,
    output logic signed [ 9:0] exp_r,
    output logic        [25:0] frac_r,
    output logic               zero_r,
    output logic               inf_r,
    output logic               nan_r
);
    logic [31:0] mag;  // |x|
    logic [31:0] nrm;

    int          p;  // index of the first '1'
    always_comb begin
        sign_r = !is_unsigned && x[31];
        mag    = sign_r ? -$signed(x) : x;  //unsigned always x

        //first '1' of the magnitude
        p      = -1;
        for (int i = 0; i <= 31; i++) if (mag[i]) p = i;

        //shift the leading one up to bit 31
        nrm    = mag << (31 - p);
        frac_r = {nrm[31:7], |nrm[6:0]};
        //packer will take care of 0s
        exp_r  = 10'(127 + p);

        //0 is +0
        zero_r = (p < 0);
        inf_r  = 1'b0;
        nan_r  = 1'b0;
    end
endmodule
