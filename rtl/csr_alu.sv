module csr_alu #(
    parameter DATA_WIDTH = 32
) (
    input  logic            [1 : 0] funct3,
    input  logic            [4 : 0] rs1,
    input  logic [DATA_WIDTH-1 : 0] src,
    input  logic [DATA_WIDTH-1 : 0] rdata,
    output logic                    w_en,
    output logic [DATA_WIDTH-1 : 0] wdata
);

    typedef enum logic [1:0] {
        CSRRW = 2'b01,
        CSRRS = 2'b10,
        CSRRC = 2'b11
    } csr_opc;

    always_comb begin
        case (funct3)
            CSRRW: begin
                wdata = src;
                w_en  = 1'b1;
            end
            CSRRS: begin
                wdata = rdata | src;
                w_en = (rs1 != '0);
            end
            CSRRC: begin
                wdata = rdata & ~src;
                w_en = (rs1 != '0);
            end
            default: begin
                wdata = rdata;
                w_en = 1'b0;
            end
        endcase
    end
endmodule
