// L1i + L1d -> L1 controller -> L2 -> main memory
// Freeze the whole pipeline while l1i_miss or l1d_miss is high.
module memory #(
    parameter ADDR_WIDTH     = 32,
    parameter DATA_WIDTH     = 32,
    parameter L1I_CAPACITY   = 512,
    parameter L1I_WAYS       = 2,
    parameter L1I_BLOCK_SIZE = 8,                // words per block
    parameter L1D_CAPACITY   = 1024,
    parameter L1D_WAYS       = 2,
    parameter L1D_BLOCK_SIZE = 4,                // words per block
    parameter L2_CAPACITY    = 4096,
    parameter L2_WAYS        = 8,
    parameter L2_BLOCK_SIZE  = 8,                // must be >= both L1 block sizes
    parameter MEM_LATENCY    = 10,               // main memory miss penalty in cycles
    parameter PROGRAM_FILE   = "program.hex",
    parameter DATA_FILE      = "arith_data.mem"
) (
    input  logic                  clk,
    input  logic                  rst,
    // instruction
    input  logic [ADDR_WIDTH-1:0] pc,
    input  logic                  fetch,
    output logic [DATA_WIDTH-1:0] instr,
    output logic                  l1i_miss,
    output logic                  l1i_misaligned,
    // data
    input  logic [           2:0] funct3,
    input  logic [ADDR_WIDTH-1:0] data_addr,
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic                  load,
    input  logic [           3:0] w_en,
    output logic [DATA_WIDTH-1:0] data_out,
    output logic                  l1d_miss,
    output logic                  l1d_misaligned
);
    localparam L1I_BITS = DATA_WIDTH * L1I_BLOCK_SIZE;
    localparam L1D_BITS = DATA_WIDTH * L1D_BLOCK_SIZE;
    localparam L2_BITS  = DATA_WIDTH * L2_BLOCK_SIZE;

    // L1i <-> L1 controller
    logic l1i_req, l1i_ready;
    logic [ADDR_WIDTH-1:0] l1i_addr;
    logic [  L1I_BITS-1:0] l1i_block;
    // L1d <-> L1 controller
    logic l1d_req, l1d_we, l1d_ready;
    logic [ADDR_WIDTH-1:0] l1d_addr;
    logic [L1D_BITS-1:0] l1d_block_out, l1d_block_in;
    // L1 controller <-> L2
    logic l2_req, l2_we, l2_ready;
    logic [ADDR_WIDTH-1:0] l2_addr;
    logic [L2_BITS-1:0] l2_block_in, l2_block_out;
    logic [L2_BLOCK_SIZE/L1D_BLOCK_SIZE-1:0] l2_we_bit;
    // L2 <-> main memory
    logic mem_req, mem_we, mem_ready;
    logic [ADDR_WIDTH-1:0] mem_addr;
    logic [L2_BITS-1:0] mem_block_in, mem_block_out;

    cache_L1i #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .BLOCK_SIZE(L1I_BLOCK_SIZE),
        .CAPACITY  (L1I_CAPACITY),
        .WAYS      (L1I_WAYS)
    ) l1i (
        .clk         (clk),
        .rst         (rst),
        .cpu_addr    (pc),
        .cpu_fetch   (fetch),
        .cpu_data_out(instr),
        .miss        (l1i_miss),
        .misaligned  (l1i_misaligned),
        .l2_req      (l1i_req),
        .l2_addr     (l1i_addr),
        .l2_data_in  (l1i_block),
        .l2_ready    (l1i_ready)
    );

    cache_L1d #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .BLOCK_SIZE(L1D_BLOCK_SIZE),
        .CAPACITY  (L1D_CAPACITY),
        .WAYS      (L1D_WAYS)
    ) l1d (
        .clk         (clk),
        .rst         (rst),
        .funct3      (funct3),
        .cpu_addr    (data_addr),
        .cpu_data_in (data_in),
        .cpu_load    (load),
        .cpu_w_en    (w_en),
        .cpu_data_out(data_out),
        .miss        (l1d_miss),
        .misaligned  (l1d_misaligned),
        .l2_req      (l1d_req),
        .l2_we       (l1d_we),
        .l2_addr     (l1d_addr),
        .l2_data_out (l1d_block_out),
        .l2_data_in  (l1d_block_in),
        .l2_ready    (l1d_ready)
    );

    L1_ctrl #(
        .ADDR_WIDTH    (ADDR_WIDTH),
        .DATA_WIDTH    (DATA_WIDTH),
        .L1D_BLOCK_SIZE(L1D_BLOCK_SIZE),
        .L1I_BLOCK_SIZE(L1I_BLOCK_SIZE),
        .L2_BLOCK_SIZE (L2_BLOCK_SIZE)
    ) l1_ctrl (
        .clk         (clk),
        .rst         (rst),
        .l1d_req     (l1d_req),
        .l1d_we      (l1d_we),
        .l1d_addr    (l1d_addr),
        .l1d_data_in (l1d_block_out),
        .l1d_data_out(l1d_block_in),
        .l1d_ready   (l1d_ready),
        .l1i_req     (l1i_req),
        .l1i_addr    (l1i_addr),
        .l1i_data_out(l1i_block),
        .l1i_ready   (l1i_ready),
        .l2_req      (l2_req),
        .l2_we       (l2_we),
        .l2_addr     (l2_addr),
        .l2_data_out (l2_block_in),
        .l2_we_bit   (l2_we_bit),
        .l2_data_in  (l2_block_out),
        .l2_ready    (l2_ready)
    );

    cache_L2 #(
        .ADDR_WIDTH    (ADDR_WIDTH),
        .DATA_WIDTH    (DATA_WIDTH),
        .BLOCK_SIZE    (L2_BLOCK_SIZE),
        .L1D_BLOCK_SIZE(L1D_BLOCK_SIZE),
        .CAPACITY      (L2_CAPACITY),
        .WAYS          (L2_WAYS)
    ) l2 (
        .clk         (clk),
        .rst         (rst),
        .l1_req      (l2_req),
        .l1_we       (l2_we),
        .l1_addr     (l2_addr),
        .l1_data_in  (l2_block_in),
        .l1_we_bit   (l2_we_bit),
        .l1_data_out (l2_block_out),
        .l1_ready    (l2_ready),
        .mem_req     (mem_req),
        .mem_we      (mem_we),
        .mem_addr    (mem_addr),
        .mem_data_out(mem_block_in),
        .mem_data_in (mem_block_out),
        .mem_ready   (mem_ready)
    );

    main_memory #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .BLOCK_BITS  (L2_BITS),
        .LATENCY     (MEM_LATENCY),
        .PROGRAM_FILE(PROGRAM_FILE),
        .DATA_FILE   (DATA_FILE)
    ) main_mem (
        .clk     (clk),
        .rst     (rst),
        .req     (mem_req),
        .we      (mem_we),
        .addr    (mem_addr),
        .data_in (mem_block_in),
        .data_out(mem_block_out),
        .ready   (mem_ready)
    );

endmodule
