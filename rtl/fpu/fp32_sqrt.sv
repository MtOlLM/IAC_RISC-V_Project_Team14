//iterative square root, one result bit per cycle
module fp32_sqrt (
    input logic clk,
    input logic rst,
    input logic start,
    input logic hold,

    output logic busy,
    output logic done,

    input logic               sign_a,
    input logic signed [ 9:0] exp_a,
    input logic        [23:0] frac_a,
    input logic               zero_a,
    input logic               inf_a,
    input logic               nan_a,
    input logic               snan_a,

    output logic               sign_r,
    output logic signed [ 9:0] exp_r,
    output logic        [25:0] frac_r,
    output logic               zero_r,
    output logic               inf_r,
    output logic               nan_r,
    output logic               nv
);
    typedef enum logic [1:0] {
        IDLE,
        ROOT,
        DONE
    } state_t;

    state_t             state;
    logic        [ 4:0] count;

    //buffers
    logic               sign_bf;  // sign of the result
    logic signed [ 9:0] exp_bf;  // exponent of the result
    logic               nan_bf;
    logic               inf_bf;
    logic               zero_bf;
    logic               nv_bf;

    logic        [51:0] rad;  // radicand, 52 bits gives 26-bit result for rounding
    logic        [26:0] rem;  // remainder after each step
    logic        [25:0] r;  // the result so far
    logic        [28:0] rem_sft;  // remainder with the next 2 bits brought down
    logic        [28:0] try;  // 4 * r + 1
    logic               odd;  // unbiased exponent is odd
    logic signed [ 9:0] exp_e;  // unbiased exponent, made even
    logic               special;  // zero, inf, nan or negative

    assign rem_sft = {rem, rad[51:50]};
    assign try = {1'b0, r, 2'b01};

    always_comb begin
        odd     = !exp_a[0];  // exp_a - 127 is odd when exp_a is even
        exp_e   = exp_a - 10'sd127 - {9'b0, odd};
        special = zero_a || inf_a || nan_a || sign_a;

        //iteration intermediate values
        rem_sft = {rem, rad[51:50]};
        try     = {1'b0, r, 2'b01};

        //result
        sign_r  = sign_bf;
        exp_r   = exp_bf;
        frac_r  = {r[25:1], r[0] | (|rem)};

        //special case outputs
        nan_r   = nan_bf;
        inf_r   = inf_bf;
        zero_r  = zero_bf;
        nv      = nv_bf;

        //state outputs
        busy    = (state == ROOT) || ((state == IDLE) && start);
        done    = (state == DONE);
    end


    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            count <= 5'd0;
        end else begin
            case (state)
                IDLE:
                if (start) begin
                    sign_bf <= sign_a;  // sqrt(-0) = -0 according to IEEE spec
                    exp_bf  <= (exp_e >>> 1) + 10'sd127;
                    //negative non-zero (also -inf) is NaN
                    nan_bf  <= nan_a || (sign_a && !zero_a);
                    inf_bf  <= inf_a;
                    zero_bf <= zero_a;
                    nv_bf   <= snan_a || (sign_a && !zero_a && !nan_a);
                    rad     <= odd ? {frac_a, 28'b0} : {1'b0, frac_a, 27'b0};
                    rem     <= 27'b0;
                    r       <= 26'b0;
                    count   <= 5'd26;
                    state   <= special ? DONE : ROOT;
                end

                ROOT: begin
                    //try to subtract 4r + 1
                    if (rem_sft >= try) begin
                        rem <= 27'(rem_sft - try);
                        r   <= {r[24:0], 1'b1};
                    end else begin
                        rem <= 27'(rem_sft);
                        r   <= {r[24:0], 1'b0};
                    end
                    rad   <= {rad[49:0], 2'b00};
                    count <= count - 5'd1;
                    if (count == 5'd1) state <= DONE;
                end

                DONE: if (!hold) state <= IDLE;

                default: state <= IDLE;
            endcase
        end
    end


endmodule
