module csr #(
    parameter ADDR_WIDTH = 12,
    parameter DATA_WIDTH = 32
) (
    input  logic                    rst,
    input  logic                    clk,
    input  logic                    w_en,
    input  logic                    retire,
    input  logic [DATA_WIDTH-1 : 0] wdata,
    input  logic [ADDR_WIDTH-1 : 0] addr,
    output logic [DATA_WIDTH-1 : 0] rdata
);
    logic [DATA_WIDTH-1 : 0] mscratch;
    logic [DATA_WIDTH-1 : 0] mcycle;
    logic [DATA_WIDTH-1 : 0] minstret;

    always_comb begin
        case (addr)
            12'h340: rdata = mscratch;
            12'hB00: rdata = mcycle;
            12'hB02: rdata = minstret;
            default: rdata = '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst == 1) begin
            mscratch <= 0;
            mcycle <= 0;
            minstret <= 0;
        end else begin
            mcycle <= mcycle + 1;
            if (retire == 1) minstret <= minstret + 1;
            if (w_en == 1) begin
                case (addr)
                    12'h340: mscratch <= wdata;
                    12'hB00: mcycle <= wdata;
                    12'hB02: minstret <= wdata;
                    default: ;
                endcase
            end
        end
    end

endmodule
