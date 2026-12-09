module fpu #(
    parameter DATA_WIDTH = 32
) (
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
        FSGNJ        = 5'b00100,  //done
        FMIN_MAX     = 5'b00101,
        FCVT_W_S     = 5'b11000,
        FMV_XW_CLASS = 5'b11100,
        F_CMP        = 5'b10100,
        FCVT_S_W     = 5'b11010,
        FMV_WX       = 5'b11110    //done
    } funct5_t;

    logic [2:0] rm;

    always_comb begin
        rm = (funct3 == 3'b111) ? frm : funct3;

        out = '0;
        fflags = '0;
        if (c_en) begin

        end else begin
            case (funct5)
                FSGNJ:
                case (funct3)
                    3'b000:  out = {b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    3'b001:  out = {~b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    3'b010:  out = {a[DATA_WIDTH-1] ^ b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
                    default: ;
                endcase
                FMV_XW_CLASS: if (funct3 == 3'b000) out = a;
                FMV_WX: out = a;
                default: ;
            endcase
        end

    end
endmodule
