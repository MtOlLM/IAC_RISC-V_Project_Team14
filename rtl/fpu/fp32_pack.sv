module fp32_pack (
    input  logic               sign,
    input  logic signed [ 9:0] exp,
    input  logic        [25:0] frac,     //23 bits fraction + 1 leading '1' + 2 bits for roundings (H-half, R-remainder)
    input  logic        [ 2:0] rm,
    input  logic               is_zero,
    input  logic               is_inf,
    input  logic               is_nan,   // any NaN result is packed as the canonical NaN
    output logic        [31:0] result,
    output logic        [ 4:0] fflags
);
    typedef enum logic [2:0] {
        RNE = 3'b000,
        RTZ = 3'b001,
        RDN = 3'b010,
        RUP = 3'b011,
        RMM = 3'b100
    } rm_t;


    localparam logic signed [9:0] EXP_MAX = 10'sd255;  // first biased exponent that overflows

    logic [24:0] frac_sft;  // fraction without the leading '1', after the subnormal shift
    logic [51:0] wide;  // frac followed by the bits shifted out of it (its top bit, 0 for any shift, dropped)
    logic [ 7:0] exp_pre;  // exponent before rounding (0 for a subnormal)
    logic [30:0] mag;  // {exp, frac} after rounding
    logic [ 9:0] sft;  // right shift for subnormal result
    logic inexact, tiny, inc, inc_unbound, ovf_to_inf;

    always_comb begin
        result      = '0;
        fflags      = '0;
        frac_sft    = frac[24:0];
        wide        = '0;
        exp_pre     = '0;
        mag         = '0;
        sft         = '0;
        inexact     = 1'b0;
        tiny        = 1'b0;
        inc         = 1'b0;
        inc_unbound = 1'b0;

        ovf_to_inf  = (rm == RDN && sign) || (rm == RUP && !sign) || rm == RMM || rm == RNE;

        if (is_nan) begin
            result = 32'h7FC0_0000;
        end else if (is_inf) begin
            result = {sign, 8'hFF, 23'h0};
        end else if (is_zero || frac == '0) begin
            result = {sign, 31'h0};
        end else if (exp >= EXP_MAX) begin
            // overflow before rounding
            result = ovf_to_inf ? {sign, 8'hFF, 23'h0} : {sign, 8'hFE, 23'h7F_FFFF};
            fflags = 5'b00101;  // Overflow, Inexact
        end else begin
            if (exp >= 1) begin
                //normalised
                exp_pre = exp[7:0];
            end else begin
                // subnormal
                sft = 9'h001 - exp;
                wide = (sft >= 26) ? {26'h0, frac} : ({frac, 26'h0} >> sft);
                frac_sft = {wide[50:27], |wide[26:0]};  //keep everything shifted out in the R bit
            end

            inexact = frac_sft[1] || frac_sft[0];

            case (rm)
                RNE: begin
                    inc = frac_sft[1] && (frac_sft[0] || frac_sft[2]);
                    inc_unbound = frac[1] && (frac[0] || frac[2]);
                end
                RTZ: begin
                    inc = 1'b0;
                    inc_unbound = 1'b0;
                end
                RDN: begin
                    inc = sign && inexact;
                    inc_unbound = sign && (frac[0] || frac[1]);
                end
                RUP: begin
                    inc = !sign && inexact;
                    inc_unbound = !sign && (frac[0] || frac[1]);
                end
                RMM: begin
                    inc = frac_sft[1];
                    inc_unbound = frac[1];
                end
                default: begin  // default is RNE(000) according to the spec
                    inc = frac_sft[1] && (frac_sft[0] || frac_sft[2]);
                    inc_unbound = frac[1] && (frac[0] || frac[2]);
                end
            endcase

            mag    = {exp_pre, frac_sft[24:2]} + 31'(inc);

            // tininess is detected after rounding, anything not in normalised range is tiny
            // the definition of tininess is based on the raw fraction as if the exponent range were unbounded
            tiny   = (exp < 0) || (exp == 0 && !((&frac[24:2]) && inc_unbound));

            result = {sign, mag};
            if (mag[30:23] == 8'hFF) fflags = 5'b00101;  // overflow, inexact
            else fflags = {3'b000, tiny & inexact, inexact};
        end
    end
endmodule
