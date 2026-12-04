module main_memory #(
    parameter              ADDR_WIDTH       = 32,
    parameter              BLOCK_BITS       = 256,
    parameter              DATA_ADDR_WIDTH  = 17,               // data at 0x0000_0000 to 0x0001_FFFF
    parameter              INSTR_ADDR_WIDTH = 12,               // program at 0xBFC0_0000 to 0xBFC0_0FFF
    parameter logic [31:0] INSTR_BASE       = 32'hBFC0_0000,
    parameter              LATENCY          = 10,               // cycles per request, at least 1
    parameter              PROGRAM_FILE     = "program.hex",
    parameter              DATA_FILE        = "arith_data.mem"
) (
    input  logic                  clk,
    input  logic                  rst,
    input  logic                  req,
    input  logic                  we,        // 1 = write, 0 = fetch
    input  logic [ADDR_WIDTH-1:0] addr,
    input  logic [BLOCK_BITS-1:0] data_in,
    output logic [BLOCK_BITS-1:0] data_out,
    output logic                  ready      // 1 when the request is done
);
    localparam BLOCK_BYTES = BLOCK_BITS / 8;
    localparam COUNT_WIDTH = $clog2(LATENCY + 1);

    logic [7:0] data_array [ 2**DATA_ADDR_WIDTH];
    logic [7:0] instr_array[2**INSTR_ADDR_WIDTH];

    initial begin
        $readmemh(PROGRAM_FILE, instr_array);
        $readmemh(DATA_FILE, data_array);
    end

    logic                        is_instr;
    logic [ DATA_ADDR_WIDTH-1:0] data_low;
    logic [INSTR_ADDR_WIDTH-1:0] instr_low;
    logic [     COUNT_WIDTH-1:0] count;

    always_comb begin
        is_instr  = addr[ADDR_WIDTH-1:INSTR_ADDR_WIDTH] == INSTR_BASE[ADDR_WIDTH-1:INSTR_ADDR_WIDTH];
        data_low  = addr[DATA_ADDR_WIDTH-1:0];
        instr_low = addr[INSTR_ADDR_WIDTH-1:0];

        //the read is combinational but only ready after a latency
        ready     = req && (count == COUNT_WIDTH'(LATENCY - 1));

        for (int b = 0; b < BLOCK_BYTES; b++)
        data_out[8*b+:8] = is_instr ? instr_array[instr_low+INSTR_ADDR_WIDTH'(b)]
                                    : data_array[data_low+DATA_ADDR_WIDTH'(b)];
    end

    always_ff @(posedge clk) begin
        if (rst || !req || ready) count <= '0;
        else count <= count + 1'b1;

        if (req && we && ready)
            for (int b = 0; b < BLOCK_BYTES; b++)
            if (is_instr) instr_array[instr_low+INSTR_ADDR_WIDTH'(b)] <= data_in[8*b+:8];
            else data_array[data_low+DATA_ADDR_WIDTH'(b)] <= data_in[8*b+:8];
    end

endmodule
