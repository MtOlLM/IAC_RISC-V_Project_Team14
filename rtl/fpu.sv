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
    output logic [DATA_WIDTH-1:0] out,
    output logic [           4:0] fflags
);
    localparam logic [4:0] FSGNJ  = 5'b00100;
    localparam logic [4:0] FMV_XW = 5'b11100;
    localparam logic [4:0] FMV_WX = 5'b11110;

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
                FMV_XW: if (funct3 == 3'b000) out = a;
                FMV_WX: out = a;
                default: ;
            endcase
        end

    end
endmodule
