//iterative divider, 1 bit of significand every cycle
//takes 27 cycles per division if not special
module fp32_div (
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
    output logic               dz
);
    typedef enum logic [1:0] {
        IDLE,
        DIVIDE,
        DONE
    } state_t;

    state_t             state;
    logic        [ 4:0] count;

    //buffers
    logic               sign_bf;  // sign of the result
    logic signed [ 9:0] exp_bf;  // exp_a - exp_b
    logic        [23:0] div_bf;  // divisor
    logic               nan_bf;
    logic               inf_bf;
    logic               zero_bf;
    logic               nv_bf;
    logic               dz_bf;

    logic        [24:0] rem;  // remainder after each shift and subtract
    logic        [25:0] quotient;  //1 bit is filled in each cycle
    logic        [24:0] rem_sft;  // next shifted remainder
    logic               special;  // an operand is zero, inf or nan. jump straight to done

    always_comb begin
        special = zero_a || inf_a || nan_a || zero_b || inf_b || nan_b;

        //So rem_sft can be used thoughout DIVIDE
        rem_sft = (count == 5'd26) ? rem : (rem[23:0] << 1);

        sign_r  = sign_bf;

        //quotient[25] high means the quotient >= 1
        //exp = ea - eb + 127 (-1 when < 1)
        //range in [-150, 403], that's why exp is 10-bit
        if (quotient[25]) begin
            frac_r = {quotient[25:1], quotient[0] | (|rem)};
            exp_r  = exp_bf + 10'sd127;
        end else begin
            frac_r = {quotient[24:0], |rem};
            exp_r  = exp_bf + 10'sd126;
        end

        //special case outputs
        nan_r  = nan_bf;
        inf_r  = inf_bf;
        zero_r = zero_bf;
        nv     = nv_bf;
        dz     = dz_bf;

        //state outputs
        busy   = (state == DIVIDE) || ((state == IDLE) && start);
        done   = (state == DONE);
    end


    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            count <= 5'd0;
        end else begin
            case (state)
                IDLE:
                if (start) begin
                    //only quick arithmetics in idle
                    sign_bf  <= sign_a ^ sign_b;
                    exp_bf   <= exp_a - exp_b;
                    div_bf   <= frac_b;
                    // 0/0 and inf/inf are NaN (and invalid), x/0 is inf, x/inf is 0
                    nan_bf   <= nan_a || nan_b || (zero_a && zero_b) || (inf_a && inf_b);
                    inf_bf   <= inf_a || zero_b;
                    zero_bf  <= zero_a || inf_b;
                    nv_bf    <= snan_a || snan_b || (zero_a && zero_b) || (inf_a && inf_b);
                    //DZ flag: signaled only when a is finite and non-zero
                    dz_bf    <= zero_b && !zero_a && !inf_a && !nan_a;
                    rem      <= {1'b0, frac_a};
                    quotient <= 26'b0;
                    count    <= 5'd26; //26 bits to be done
                    state    <= special ? DONE : DIVIDE;
                end

                DIVIDE: begin
                    //try to subtract the divisor
                    //quotient[count-1] also works but needs a decoder
                    if (rem_sft >= {1'b0, div_bf}) begin
                        rem <= rem_sft - {1'b0, div_bf};
                        quotient <= {quotient[24:0], 1'b1};
                    end else begin
                        rem <= rem_sft;
                        quotient <= {quotient[24:0], 1'b0};
                    end
                    count <= count - 5'd1;
                    // non-blocking
                    if (count == 5'd1) state <= DONE;
                end

                DONE: if (!hold) state <= IDLE;

                default: state <= IDLE;
            endcase
        end
    end


endmodule
