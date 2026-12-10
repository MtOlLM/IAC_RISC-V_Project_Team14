//output 32-bit integer, straight to the fpu output without packing
module fp32_cvt_w_s (
    input logic       is_unsigned,  // 1: fcvt.wu.s
    input logic [2:0] rm,

    input logic               sign_a,
    input logic signed [ 9:0] exp_a,
    input logic        [23:0] frac_a,
    input logic               zero_a,
    input logic               inf_a,
    input logic               nan_a,

    output logic [31:0] result,
    output logic        nv,
    output logic        nx
);
    typedef enum logic [2:0] {
        RNE = 3'b000,
        RTZ = 3'b001,
        RDN = 3'b010,
        RUP = 3'b011,
        RMM = 3'b100
    } rm_t;

    logic        [32:0] wide;  // {32 integer bits, first bit after the point}
    logic        [31:0] int_part;
    logic               half;  // first bit after the point
    logic               remain;  // any '1' after it
    logic               inc;
    logic        [32:0] mag;  // rounded |a|
    logic               big;  // |a| >= 2^32 before rounding
    logic               ovf;  // out of range after rounding
    logic signed [ 9:0] e;  // unbiased exponent

    int sft;
    always_comb begin
        e      = exp_a - 10'sd127;

        //a = frac_a * 2^(e - 23), so 2a = {frac_a, 9'b0} >> (31 - e) to get an extra half bit
        //wide keeps the integer bits and the half bit

        //e < -1: |a| < 0.5, only the remain bit is left
        //e >= 32: too big for any 32-bit integer
        sft    = 31 - int'(e);
        wide   = 33'b0;
        remain = 1'b0;
        big    = 1'b0;
        if (e >= 10'sd32) begin
            big = 1'b1;
        end else if (e >= -(10'sd1)) begin
            wide   = {frac_a, 9'b0} >> sft;
            remain = (wide << sft) != {frac_a, 9'b0};
        end else begin
            remain = 1'b1;
        end

        int_part = wide[32:1];
        half     = wide[0];

        case (rm)
            RNE:     inc = half && (remain || int_part[0]);
            RTZ:     inc = 1'b0;
            RDN:     inc = sign_a && (half || remain);
            RUP:     inc = !sign_a && (half || remain);
            RMM:     inc = half;
            default: inc = half && (remain || int_part[0]);
        endcase
        mag = {1'b0, int_part} + {32'b0, inc};

        //range check, after rounding
        if (is_unsigned) ovf = big || (sign_a ? (mag != 33'b0) : mag[32]);
        else ovf = big || (sign_a ? (mag > 33'h080000000) : (mag > 33'h07FFFFFFF));

        //results
        nv = 1'b0;
        nx = 1'b0;
        if (zero_a) begin
            result = 32'b0;
        end else if (nan_a || inf_a || ovf) begin
            //NaN counts as positive inf
            nv = 1'b1;
            if (is_unsigned) result = (sign_a && !nan_a) ? 32'h00000000 : 32'hFFFFFFFF;
            else result = (sign_a && !nan_a) ? 32'h80000000 : 32'h7FFFFFFF;
        end else begin
            nx     = half || remain;
            result = sign_a ? -$signed(mag[31:0]) : mag[31:0];
        end
    end
endmodule
