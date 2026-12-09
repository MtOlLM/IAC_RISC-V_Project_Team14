module fp32_unpack (
    input  logic        [31:0] x,
    output logic               sign,
    output logic signed [ 9:0] exp,         // division need more bits
    output logic        [23:0] frac,
    output logic               is_zero,
    output logic               is_subnorm,
    output logic               is_inf,
    output logic               is_nan,
    output logic               is_snan
);

    always_comb begin
        int p;  // index of the first '1'

        sign    = x[31];
        is_nan  = (& x[30:23]) && (| x[22:0]);
        is_snan = is_nan && !x[22];
        is_inf  = (& x[30:23]) && (~| x[22:0]);
        is_zero = (~| x[30:0]);
        is_subnorm = (~|x[30:23]) && !is_zero;


        frac = 24'b0;
        exp  = 10'b0;
        p    = -1;

        //if zero or subnormal
        if (~|x[30:23]) begin
            for (int i = 0; i <= 22; i++) if (x[i]) p = i;
            if (p >= 0) begin
                frac = {1'b0, x[22:0]} << (23 - p);
                exp  = 10'(1 - (23 - p));
            end
        end  //if normal
        else if (~&x[30:23]) begin
            frac = {1'b1, x[22:0]};
            exp  = {2'b00, x[30:23]};
        end
    end
endmodule
