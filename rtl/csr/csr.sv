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
    output logic [DATA_WIDTH-1 : 0] rdata,
    // F ext
    input  logic                    fflags_en,
    input  logic [             4:0] fflags_in,
    output logic [             2:0] frm
);
    logic [DATA_WIDTH-1 : 0] mscratch;
    logic [DATA_WIDTH-1 : 0] mcycle;
    logic [DATA_WIDTH-1 : 0] minstret;
    logic [             4:0] fflags;  // accrued exceptions: they stay set until software clears them

    always_comb begin
        case (addr)
            12'h340: rdata = mscratch;
            12'hB00: rdata = mcycle;
            12'hB02: rdata = minstret;
            12'h001: rdata = {{(DATA_WIDTH - 5) {1'b0}}, fflags};
            12'h002: rdata = {{(DATA_WIDTH - 3) {1'b0}}, frm};
            12'h003: rdata = {{(DATA_WIDTH - 8) {1'b0}}, frm, fflags};
            default: rdata = '0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst == 1) begin
            mscratch <= 0;
            mcycle   <= 0;
            minstret <= 0;
            fflags   <= '0;
            frm      <= '0;
        end else begin
            mcycle <= mcycle + 1;
            if (retire == 1) minstret <= minstret + 1;
            if (fflags_en == 1) fflags <= fflags | fflags_in;  //can only be cleared by software
            if (w_en == 1) begin
                case (addr)
                    12'h340: mscratch <= wdata;
                    12'hB00: mcycle <= wdata;
                    12'hB02: minstret <= wdata;
                    12'h001: fflags <= wdata[4:0];
                    12'h002: frm <= wdata[2:0];
                    12'h003: begin
                        fflags <= wdata[4:0];
                        frm    <= wdata[7:5];
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
