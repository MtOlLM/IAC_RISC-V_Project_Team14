//FW: fraction width, 24 for fadd/fsub, 48 for the fused multiply-add (full product)
module fp32_add_sub #(
    parameter int FW = 24
) (
    input logic               sign_a,
    input logic signed [ 9:0] exp_a,
    input logic   [FW-1:0] frac_a,
    input logic               zero_a,
    input logic               inf_a,
    input logic               nan_a,
    input logic               snan_a,

    input logic               sign_b,
    input logic signed [ 9:0] exp_b,
    input logic   [FW-1:0] frac_b,
    input logic               zero_b,
    input logic               inf_b,
    input logic               nan_b,
    input logic               snan_b,

    input logic       sub,
    input logic [2:0] rm,

    output logic               sign_r,
    output logic signed [ 9:0] exp_r,
    output logic        [25:0] frac_r,
    output logic               zero_r,
    output logic               inf_r,
    output logic               nan_r,
    output logic               nv
);
    localparam logic [2:0] RDN = 3'b010;

    //operands ordered by magnitude
    logic               sign_bf;  // sign of b after the subtract flip
    logic               swap;  // swap if a is smaller than b
    logic               sign_x;
    logic signed [ 9:0] exp_x;
    logic        [FW-1:0] frac_x;
    logic               sign_y;
    logic signed [ 9:0] exp_y;
    logic        [FW-1:0] frac_y;
    logic               eff_sub;  // the magnitudes are actually subtracted
    logic               inf_inf;  // inf - inf

    //aligned fractions, FW+3 bits
    //24+2 bits are required by packer for rounding, the rest of the bits only make sticky
    //1 extra bit is needed because:
    //1. exp diff = 0,1,2: all bits fit in 26 bits
    //2. exp diff >= 3: the first bit may become 0
    //                  but the second bit is promised to be 1
    //                  so left shift only by 1
    //                  one extra bit makes sure the 26th bit is correct after shifting
    logic        [FW+2:0] x_ext;
    logic        [FW+2:0] y_ext;
    logic        [FW+2:0] y_sft;
    logic               remain;  // any '1' shifted out of y
    logic        [FW+3:0] sum;
    logic        [FW+2:0] dif;
    logic        [FW+2:0] nrm;

    always_comb begin
        int d;  // exponent difference
        int p;  // index of the leading one in dif
        int lz;  // leading zeros in dif

        sign_bf = sign_b ^ sub;

        //compare the magnitude of a and b
        if (zero_b) swap = 1'b0;
        else if (zero_a) swap = 1'b1;
        else swap = (exp_a < exp_b) || ((exp_a == exp_b) && (frac_a < frac_b));

        //do the swap, so mag(x) > mag(y)
        sign_x   = swap ? sign_bf : sign_a;
        exp_x    = swap ? exp_b : exp_a;
        frac_x   = swap ? frac_b : frac_a;
        sign_y   = swap ? sign_a : sign_bf;
        exp_y    = swap ? exp_a : exp_b;
        frac_y   = swap ? frac_a : frac_b;
        eff_sub  = sign_x ^ sign_y;

        //align y to x, the bits shifted out are ORed into the remain bit
        d        = int'(exp_x) - int'(exp_y);
        x_ext    = {frac_x, 3'b000};
        y_ext    = {frac_y, 3'b000};
        y_sft    = y_ext >> d;
        remain   = ((y_sft << d) != y_ext);
        y_sft[0] = y_sft[0] | remain;

        sum      = {1'b0, x_ext} + {1'b0, y_sft};
        dif      = x_ext - y_sft;

        //first '1' of the difference
        //a shift of more than 1 only happens when d <= 1, then remain is 0 and dif is exact
        p        = -1;
        for (int i = 0; i <= FW + 2; i++) if (dif[i]) p = i;
        lz = FW + 2 - p;

        zero_r = 1'b0;
        sign_r = sign_x;
        nrm    = '0;
        if (!eff_sub) begin
            //if the sum > 2, the bit shifted out goes to remain
            if (sum[FW+3]) begin
                frac_r = {sum[FW+3-:25], |sum[FW-22:0]};
                exp_r  = exp_x + 10'sd1;
            end else begin
                frac_r = {sum[FW+2-:25], |sum[FW-23:0]};
                exp_r  = exp_x;
            end
            //both zero with the same sign: keep the sign
            zero_r = zero_a && zero_b;
        end else if (p < 0) begin
            //exact 0 is +0, -0 only when rounding down
            frac_r = 26'b0;
            exp_r  = 10'b0;
            sign_r = (rm == RDN);
            zero_r = 1'b1;
        end else begin
            //shift the leading one up
            //unchanged if normalised already
            nrm    = dif << lz;
            frac_r = {nrm[FW+2-:25], |nrm[FW-23:0]};
            exp_r  = 10'(exp_x - lz);
        end

        // special cases, the packer checks nan first, then inf, then zero
        inf_inf = inf_a && inf_b && eff_sub;
        nan_r   = nan_a || nan_b || inf_inf;
        inf_r   = inf_a || inf_b;
        if (inf_r) sign_r = inf_a ? sign_a : sign_bf;
        nv = snan_a || snan_b || inf_inf;
    end
endmodule
