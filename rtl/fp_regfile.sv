module fp_regfile #(
    parameter DATA_WIDTH     = 32,
              REG_ADDR_WIDTH = 5
) (
    input  logic                      clk,
    input  logic                      rst,
    input  logic [REG_ADDR_WIDTH-1:0] AD1, AD2, AD3, AD4,
    input  logic                      WE4,
    input  logic [    DATA_WIDTH-1:0] WD4,
    output logic [    DATA_WIDTH-1:0] RD1, RD2, RD3
);

    logic [DATA_WIDTH-1:0] reg_file[(2**REG_ADDR_WIDTH)-1:0];

    always_ff @(negedge clk) begin
        if (rst) for (int i = 0; i < (2 ** REG_ADDR_WIDTH); i++) reg_file[i] <= '0;
        else if (WE4) reg_file[AD4] <= WD4;
    end

    always_comb begin
        RD1 = reg_file[AD1];
        RD2 = reg_file[AD2];
        RD3 = reg_file[AD3];
    end
endmodule
