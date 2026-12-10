module fpu #(
    parameter DATA_WIDTH = 32
) (
    input  logic clk,
    input  logic rst,
    input  logic en,
    input  logic hold,
    output logic busy,

    input  logic [           4:0] funct5,
    input  logic [           2:0] funct3,
    input  logic [           2:0] frm,
    input  logic [           1:0] fused_opc,
    input  logic [DATA_WIDTH-1:0] a,
    input  logic [DATA_WIDTH-1:0] b,
    input  logic [DATA_WIDTH-1:0] c,
    input  logic                  c_en,
    input  logic                  rs2_0,
    output logic [DATA_WIDTH-1:0] out,
    output logic [           4:0] fflags
);
    typedef enum logic [1:0] {
        FMADD,
        FMSUB,
        FNMSUB,
        FNMADD
    } fused_opc_t;

    typedef enum logic [4:0] {
        FADD         = 5'b00000,
        FSUB         = 5'b00001,
        FMUL         = 5'b00010,
        FDIV         = 5'b00011,
        FSQRT        = 5'b01011,
        FSGNJ        = 5'b00100,
        FMIN_MAX     = 5'b00101,
        FCVT_W_S     = 5'b11000,
        FMV_XW_CLASS = 5'b11100,
        F_CMP        = 5'b10100,
        FCVT_S_W     = 5'b11010,
        FMV_WX       = 5'b11110
    } funct5_t;

    localparam logic [31:0] CANONICAL_NAN = 32'h7FC00000;

    logic        [ 2:0] rm;

    //unpacked operands
    logic               sign_a;
    logic signed [ 9:0] exp_a;
    logic        [23:0] frac_a;
    logic               zero_a;
    logic               subnorm_a;
    logic               inf_a;
    logic               nan_a;
    logic               snan_a;

    logic               sign_b;
    logic signed [ 9:0] exp_b;
    logic        [23:0] frac_b;
    logic               zero_b;
    logic               subnorm_b;
    logic               inf_b;
    logic               nan_b;
    logic               snan_b;

    logic               sign_c;
    logic signed [ 9:0] exp_c;
    logic        [23:0] frac_c;
    logic               zero_c;
    logic               subnorm_c;
    logic               inf_c;
    logic               nan_c;
    logic               snan_c;

    //unit results, ready for the packer
    logic               sign_as;
    logic signed [ 9:0] exp_as;
    logic        [25:0] frac_as;
    logic               zero_as;
    logic               inf_as;
    logic               nan_as;

    logic               sign_mul;
    logic signed [ 9:0] exp_mul;
    logic        [25:0] frac_mul;
    logic               zero_mul;
    logic               inf_mul;
    logic               nan_mul;

    logic               sign_div;
    logic signed [ 9:0] exp_div;
    logic        [25:0] frac_div;
    logic               zero_div;
    logic               inf_div;
    logic               nan_div;

    logic               sign_sqrt;
    logic signed [ 9:0] exp_sqrt;
    logic        [25:0] frac_sqrt;
    logic               zero_sqrt;
    logic               inf_sqrt;
    logic               nan_sqrt;

    logic               sign_fma;
    logic signed [ 9:0] exp_fma;
    logic        [25:0] frac_fma;
    logic               zero_fma;
    logic               inf_fma;
    logic               nan_fma;

    logic               sign_cvt;
    logic signed [ 9:0] exp_cvt;
    logic        [25:0] frac_cvt;
    logic               zero_cvt;
    logic               inf_cvt;
    logic               nan_cvt;

    logic        [47:0] frac_p;  // full product, for the fused instructions
    logic               nv_as;
    logic               nv_mul;
    logic               nv_div;
    logic               dz_div;
    logic               nv_sqrt;
    logic               nv_fma;
    logic               busy_div;
    logic               busy_sqrt;
    logic               busy_fma;
    // unused since the pipeline only needs busy
    // and the result will propogate when the busy falls to low
    logic               done_div;
    logic               done_sqrt;
    logic               done_fma;


    //float to int
    logic        [31:0] cvt_w_res;
    logic               nv_cvt_w;
    logic               nx_cvt_w;

    //packer
    logic               sign_pk;
    logic signed [ 9:0] exp_pk;
    logic        [25:0] frac_pk;
    logic               zero_pk;
    logic               inf_pk;
    logic               nan_pk;
    logic        [31:0] pack_res;
    logic        [ 4:0] pack_flags;
    // flags of the unit that feeds the packer
    logic               nv_pk;
    logic               dz_pk;

    //compare, min/max and class
    logic               a_lt_b;  // a < b, -0 < +0 (for min/max)
    logic               both_zero;
    logic               cmp_eq;
    logic               cmp_lt;
    logic               cmp_le;
    logic        [ 9:0] class_a;

    logic               start_div;
    logic               start_sqrt;
    logic               start_fma;

    logic               unused;

    always_comb begin
        rm         = (funct3 == 3'b111) ? frm : funct3;
        start_div  = en && !c_en && (funct5 == FDIV);
        start_sqrt = en && !c_en && (funct5 == FSQRT);
        start_fma  = en && c_en;
        busy       = busy_div || busy_sqrt || busy_fma;
        //unused, just to get rid of the lint warnings
        unused     = done_div || done_sqrt || done_fma || subnorm_b || subnorm_c;

    end


    fp32_unpack u_unpack_a (
        .x         (a),
        .sign      (sign_a),
        .exp       (exp_a),
        .frac      (frac_a),
        .is_zero   (zero_a),
        .is_subnorm(subnorm_a),
        .is_inf    (inf_a),
        .is_nan    (nan_a),
        .is_snan   (snan_a)
    );

    fp32_unpack u_unpack_b (
        .x         (b),
        .sign      (sign_b),
        .exp       (exp_b),
        .frac      (frac_b),
        .is_zero   (zero_b),
        .is_subnorm(subnorm_b),
        .is_inf    (inf_b),
        .is_nan    (nan_b),
        .is_snan   (snan_b)
    );

    fp32_unpack u_unpack_c (
        .x         (c),
        .sign      (sign_c),
        .exp       (exp_c),
        .frac      (frac_c),
        .is_zero   (zero_c),
        .is_subnorm(subnorm_c),
        .is_inf    (inf_c),
        .is_nan    (nan_c),
        .is_snan   (snan_c)
    );

    fp32_add_sub u_add_sub (
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
        .sign_b(sign_b),
        .exp_b (exp_b),
        .frac_b(frac_b),
        .zero_b(zero_b),
        .inf_b (inf_b),
        .nan_b (nan_b),
        .snan_b(snan_b),
        .sub   (funct5[0]),
        .rm    (rm),
        .sign_r(sign_as),
        .exp_r (exp_as),
        .frac_r(frac_as),
        .zero_r(zero_as),
        .inf_r (inf_as),
        .nan_r (nan_as),
        .nv    (nv_as)
    );

    fp32_mul u_mul (
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
        .sign_b(sign_b),
        .exp_b (exp_b),
        .frac_b(frac_b),
        .zero_b(zero_b),
        .inf_b (inf_b),
        .nan_b (nan_b),
        .snan_b(snan_b),
        .sign_r(sign_mul),
        .exp_r (exp_mul),
        .frac_r(frac_mul),
        .zero_r(zero_mul),
        .inf_r (inf_mul),
        .nan_r (nan_mul),
        .nv    (nv_mul),
        .frac_p(frac_p)
    );

    fp32_div u_div (
        .clk   (clk),
        .rst   (rst),
        .start (start_div),
        .hold  (hold),
        .busy  (busy_div),
        .done  (done_div),
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
        .sign_b(sign_b),
        .exp_b (exp_b),
        .frac_b(frac_b),
        .zero_b(zero_b),
        .inf_b (inf_b),
        .nan_b (nan_b),
        .snan_b(snan_b),
        .sign_r(sign_div),
        .exp_r (exp_div),
        .frac_r(frac_div),
        .zero_r(zero_div),
        .inf_r (inf_div),
        .nan_r (nan_div),
        .nv    (nv_div),
        .dz    (dz_div)
    );

    fp32_sqrt u_sqrt (
        .clk   (clk),
        .rst   (rst),
        .start (start_sqrt),
        .hold  (hold),
        .busy  (busy_sqrt),
        .done  (done_sqrt),
        .sign_a(sign_a),
        .exp_a (exp_a),
        .frac_a(frac_a),
        .zero_a(zero_a),
        .inf_a (inf_a),
        .nan_a (nan_a),
        .snan_a(snan_a),
        .sign_r(sign_sqrt),
        .exp_r (exp_sqrt),
        .frac_r(frac_sqrt),
        .zero_r(zero_sqrt),
        .inf_r (inf_sqrt),
        .nan_r (nan_sqrt),
        .nv    (nv_sqrt)
    );

    fp32_fma u_fma (
        .clk      (clk),
        .rst      (rst),
        .start    (start_fma),
        .hold     (hold),
        .fused_opc(fused_opc),
        .rm       (rm),
        .sign_p   (sign_mul),
        .exp_p    (exp_mul),
        .frac_p   (frac_p),
        .zero_p   (zero_mul),
        .inf_p    (inf_mul),
        .nan_p    (nan_mul),
        .nv_p     (nv_mul),
        .sign_c   (sign_c),
        .exp_c    (exp_c),
        .frac_c   (frac_c),
        .zero_c   (zero_c),
        .inf_c    (inf_c),
        .nan_c    (nan_c),
        .snan_c   (snan_c),
        .busy     (busy_fma),
        .done     (done_fma),
        .sign_r   (sign_fma),
        .exp_r    (exp_fma),
        .frac_r   (frac_fma),
        .zero_r   (zero_fma),
        .inf_r    (inf_fma),
        .nan_r    (nan_fma),
        .nv       (nv_fma)
    );

    fp32_cvt_s_w u_cvt_s_w (
        .x          (a),
        .is_unsigned(rs2_0),
        .sign_r     (sign_cvt),
        .exp_r      (exp_cvt),
        .frac_r     (frac_cvt),
        .zero_r     (zero_cvt),
        .inf_r      (inf_cvt),
        .nan_r      (nan_cvt)
    );

    fp32_cvt_w_s u_cvt_w_s (
        .is_unsigned(rs2_0),
        .rm         (rm),
        .sign_a     (sign_a),
        .exp_a      (exp_a),
        .frac_a     (frac_a),
        .zero_a     (zero_a),
        .inf_a      (inf_a),
        .nan_a      (nan_a),
        .result     (cvt_w_res),
        .nv         (nv_cvt_w),
        .nx         (nx_cvt_w)
    );

    //choose the unit that feeds the packer
    always_comb begin
        {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk, dz_pk} = {sign_as, exp_as, frac_as, zero_as, inf_as, nan_as, nv_as, 1'b0};
        if (c_en) {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk} = {sign_fma, exp_fma, frac_fma, zero_fma, inf_fma, nan_fma, nv_fma};
        else
            case (funct5)
                FMUL:     {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk} = {sign_mul, exp_mul, frac_mul, zero_mul, inf_mul, nan_mul, nv_mul};
                FDIV:     {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk, dz_pk} = {sign_div, exp_div, frac_div, zero_div, inf_div, nan_div, nv_div, dz_div};
                FSQRT:    {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk} = {sign_sqrt, exp_sqrt, frac_sqrt, zero_sqrt, inf_sqrt, nan_sqrt, nv_sqrt};
                FCVT_S_W: {sign_pk, exp_pk, frac_pk, zero_pk, inf_pk, nan_pk, nv_pk} = {sign_cvt, exp_cvt, frac_cvt, zero_cvt, inf_cvt, nan_cvt, 1'b0};
                default:  ;  // add, sub
            endcase
    end

    fp32_pack u_pack (
        .sign   (sign_pk),
        .exp    (exp_pk),
        .frac   (frac_pk),
        .rm     (rm),
        .is_zero(zero_pk),
        .is_inf (inf_pk),
        .is_nan (nan_pk),
        .result (pack_res),
        .fflags (pack_flags)
    );

    //compare, min/max and class, on the raw bits
    always_comb begin
        //order by sign, then by magnitude (reversed for negatives), -0 < +0
        if (a[31] != b[31]) a_lt_b = a[31];
        else if (a[31]) a_lt_b = a[30:0] > b[30:0];
        else a_lt_b = a[30:0] < b[30:0];

        //compares: +0 == -0, any NaN gives 0
        both_zero = zero_a && zero_b;
        cmp_eq    = !nan_a && !nan_b && ((a == b) || both_zero);
        cmp_lt    = !nan_a && !nan_b && a_lt_b && !both_zero;
        cmp_le    = cmp_lt || cmp_eq;

        //fclass
        class_a   = 10'b0;
        class_a[0] = sign_a && inf_a;  // -inf
        class_a[1] = sign_a && !inf_a && !nan_a && !zero_a && !subnorm_a;  // negative normal
        class_a[2] = sign_a && subnorm_a;  // negative subnormal
        class_a[3] = sign_a && zero_a;  // -0
        class_a[4] = !sign_a && zero_a;  // +0
        class_a[5] = !sign_a && subnorm_a;  // positive subnormal
        class_a[6] = !sign_a && !inf_a && !nan_a && !zero_a && !subnorm_a;  // positive normal
        class_a[7] = !sign_a && inf_a;  // +inf
        class_a[8] = snan_a;  // signalling NaN
        class_a[9] = nan_a && !snan_a;  // quiet NaN
    end

    //output and flags
    always_comb begin
        out    = '0;
        fflags = '0;
        if (c_en) begin
            out    = pack_res;
            fflags = pack_flags | {nv_pk, 4'b0};
        end else begin
            case (funct5)
                FADD, FSUB, FMUL, FDIV, FSQRT, FCVT_S_W: begin
                    out    = pack_res;
                    fflags = pack_flags | {nv_pk, dz_pk, 3'b0};
                end
                FCVT_W_S: begin
                    out    = cvt_w_res;
                    fflags = {nv_cvt_w, 3'b0, nx_cvt_w};
                end
                FSGNJ:
                case (funct3)
                    3'b000:  out = {b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    3'b001:  out = {~b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    3'b010:  out = {a[DATA_WIDTH-1] ^ b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    default: ;
                endcase
                FMIN_MAX: begin
                    //both NaN: canonical NaN, one NaN: the other operand
                    if (nan_a && nan_b) out = CANONICAL_NAN;
                    else if (nan_a) out = b;
                    else if (nan_b) out = a;
                    else if (funct3 == 3'b000) out = a_lt_b ? a : b;  // fmin
                    else out = a_lt_b ? b : a;  // fmax
                    fflags = {snan_a || snan_b, 4'b0};
                end
                F_CMP: begin
                    case (funct3)
                        3'b010:  out = {31'b0, cmp_eq};  // feq: invalid only for a signalling NaN
                        3'b001:  out = {31'b0, cmp_lt};  // flt: invalid for any NaN
                        3'b000:  out = {31'b0, cmp_le};  // fle: invalid for any NaN
                        default: ;
                    endcase
                    if (funct3 == 3'b010) fflags = {snan_a || snan_b, 4'b0};
                    else fflags = {nan_a || nan_b, 4'b0};
                end
                FMV_XW_CLASS: begin
                    if (funct3 == 3'b000) out = a;  // fmv.x.w
                    else if (funct3 == 3'b001) out = {22'b0, class_a};  // fclass
                end
                FMV_WX: out = a;
                default: ;
            endcase
        end
    end
endmodule
