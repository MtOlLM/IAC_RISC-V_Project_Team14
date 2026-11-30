module fetch_decode_reg #(
    parameter DATA_WIDTH = 32
) (
    input  logic                  clk,
    input  logic                  rst,

    input  logic                  stallF,
    input  logic                  flushD,
    input  logic [DATA_WIDTH-1:0] instrF,
    input  logic [DATA_WIDTH-1:0] pcF,
    input  logic [DATA_WIDTH-1:0] pc_plus4F,
    
    output logic [DATA_WIDTH-1:0] instrD,
    output logic [DATA_WIDTH-1:0] pcD,
    output logic [DATA_WIDTH-1:0] pc_plus4D,
    output logic                  validD
);
    always_ff @(posedge clk)
        if (rst || flushD) begin
            instrD    <= '0;  // opcode 0 -> control unit defaults -> acts as nop
            pcD       <= '0;
            pc_plus4D <= '0;
            validD    <= 1'b0;
        end else if (!stallF) begin
            instrD    <= instrF;
            pcD       <= pcF;
            pc_plus4D <= pc_plus4F;
            validD    <= 1'b1;  // a real instruction just entered
        end
endmodule
