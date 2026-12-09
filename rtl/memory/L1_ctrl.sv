// L1d wins when both ask in the same cycle.
module L1_ctrl #(
    parameter ADDR_WIDTH     = 32,
    parameter DATA_WIDTH     = 32,
    parameter L1D_BLOCK_SIZE = 4,   // words per block
    parameter L1I_BLOCK_SIZE = 8,
    parameter L2_BLOCK_SIZE  = 8
) (
    input  logic                                    clk,
    input  logic                                    rst,
    // L1d
    input  logic                                    l1d_req,
    input  logic                                    l1d_we,
    input  logic [                  ADDR_WIDTH-1:0] l1d_addr,
    input  logic [   DATA_WIDTH*L1D_BLOCK_SIZE-1:0] l1d_data_in,
    output logic [   DATA_WIDTH*L1D_BLOCK_SIZE-1:0] l1d_data_out,
    output logic                                    l1d_ready,
    // L1i, read only
    input  logic                                    l1i_req,
    input  logic [                  ADDR_WIDTH-1:0] l1i_addr,
    output logic [   DATA_WIDTH*L1I_BLOCK_SIZE-1:0] l1i_data_out,
    output logic                                    l1i_ready,
    // L2
    output logic                                    l2_req,
    output logic                                    l2_we,
    output logic [                  ADDR_WIDTH-1:0] l2_addr,
    output logic [    DATA_WIDTH*L2_BLOCK_SIZE-1:0] l2_data_out,
    output logic [L2_BLOCK_SIZE/L1D_BLOCK_SIZE-1:0] l2_we_bit,
    input  logic [    DATA_WIDTH*L2_BLOCK_SIZE-1:0] l2_data_in,
    input  logic                                    l2_ready
);
    localparam L1D_BITS  = DATA_WIDTH * L1D_BLOCK_SIZE;
    localparam L1I_BITS  = DATA_WIDTH * L1I_BLOCK_SIZE;
    localparam L1D_BYTES = L1D_BITS / 8;
    localparam L1I_BYTES = L1I_BITS / 8;
    localparam L1D_PARTS = L2_BLOCK_SIZE / L1D_BLOCK_SIZE;  // No L1d blocks in one L2 block
    localparam L1D_LSB   = $clog2(L1D_BYTES);  // byte offset + block offset bit width
    localparam L1I_LSB   = $clog2(L1I_BYTES);
    localparam L2_LSB    = $clog2(DATA_WIDTH * L2_BLOCK_SIZE / 8);

    logic req_d;  //buffer that stores the source of the request, 1 = d and 0 = i
    logic req_q;
    logic wait_res;  // waiting for the response form L2
    // which part of the L2 block the L1 block is
    // int is used because logic may lead to 0 bit width
    int   part_d;
    int   part_i;

    always_comb begin
        if (wait_res) req_d = req_q;
        else req_d = l1d_req;  // L1d dicides

        //avoid using [L2_LSB-1:L1I/D_LSB] because L2_LSB may be equal to L1D/I_LSB
        part_d      = int'(l1d_addr[L2_LSB-1:0]) / L1D_BYTES;
        part_i      = int'(l1i_addr[L2_LSB-1:0]) / L1I_BYTES;

        l2_req      = req_d ? l1d_req : l1i_req;
        l2_addr     = req_d ? l1d_addr : l1i_addr;

        l2_we       = req_d && l1d_we;  // only L1d writes
        l2_data_out = {L1D_PARTS{l1d_data_in}};
        l2_we_bit         = '0;
        l2_we_bit[part_d] = 1'b1;  // one bit per L1d block in the L2 block

        l1d_data_out = l2_data_in[L1D_BITS*part_d+:L1D_BITS];
        l1i_data_out = l2_data_in[L1I_BITS*part_i+:L1I_BITS];
        l1d_ready   = l2_ready && req_d;
        l1i_ready   = l2_ready && !req_d;
    end

    always_ff @(posedge clk)
        if (rst || l2_ready) wait_res <= 1'b0;
        else if (l2_req) begin
            wait_res <= 1'b1;
            req_q <= req_d;
        end

endmodule
