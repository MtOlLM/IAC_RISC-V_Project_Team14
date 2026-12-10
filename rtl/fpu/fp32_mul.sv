module fp32_mul (
    input logic               sign_a,
    input logic signed [ 9:0] exp_a,
    input logic        [23:0] frac_a,
    input logic               zero_a,
    input logic               inf_a,
    input logic               nan_a,
    input logic               snan_a,

    input logic               sign_b,
    input logic signed [ 9:0] exp_b,
    input logic        [23:0] frac_b,
    input logic               zero_b,
    input logic               inf_b,
    input logic               nan_b,
    input logic               snan_b,

    output logic               sign_r,
    output logic signed [ 9:0] exp_r,
    output logic        [25:0] frac_r,
    output logic               zero_r,
    output logic               inf_r,
    output logic               nan_r,
    output logic               nv,

    //full product for the FMA, before rounding
    //same sign_r, exp_r and special flags as above
    output logic        [47:0] frac_p
);
    logic [47:0] prod;  // 1.x * 1.x in [1, 4)
    logic        inf_zero;  // inf * 0, invalid

    always_comb begin
        sign_r = sign_a ^ sign_b;
        prod   = frac_a * frac_b;

        // prod[47] has weight 2, shift right by 1
        // exp = ea + eb - 127(offset), +1 when shifted
        if (prod[47]) begin
            frac_r = {prod[47:23], |prod[22:0]};
            frac_p = prod;
            exp_r  = exp_a + exp_b - 10'sd126;
        end else begin
            frac_r = {prod[46:22], |prod[21:0]};
            frac_p = {prod[46:0], 1'b0};
            exp_r  = exp_a + exp_b - 10'sd127;
        end

        // special cases
        inf_zero = (inf_a && zero_b) || (zero_a && inf_b);
        nan_r    = nan_a || nan_b || inf_zero;
        inf_r    = inf_a || inf_b;
        zero_r   = zero_a || zero_b;
        nv       = snan_a || snan_b || inf_zero;
    end
endmodule
