module fpu #(
    parameter DATA_WIDTH = 32
) (
    input  logic [           4:0] funct5,
    input  logic [           2:0] funct3,
    input  logic [           1:0] fused_opc,
    input  logic [DATA_WIDTH-1:0] a,
    input  logic [DATA_WIDTH-1:0] b,
    input  logic [DATA_WIDTH-1:0] c,
    input  logic                  c_en,
    output logic [DATA_WIDTH-1:0] out
);
    localparam logic [4:0] FSGNJ  = 5'b00100;

    always_comb begin
        out = '0;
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
                default: ;
            endcase
        end

    end
endmodule
