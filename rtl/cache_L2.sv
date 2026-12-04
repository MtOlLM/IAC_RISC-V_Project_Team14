// L2 has synchronous read and it costs 3 cycles in a hit
// one cycle for snapshot, one for look-up and another for response
// this is somehow intentional because the L2 cache is 8-way and the loop-up is relatively slow
module cache_L2 #(
    parameter ADDR_WIDTH     = 32,
    parameter DATA_WIDTH     = 32,
    parameter BLOCK_SIZE     = 8,      // words per block, >= the biggest L1 blocks so no access across blocks
    parameter L1D_BLOCK_SIZE = 4,
    parameter CAPACITY       = 16384,  // in bytes, 16kB
    parameter WAYS           = 8
) (
    input  logic                                 clk,
    input  logic                                 rst,
    // L1 side (through the controller)
    input  logic                                 l1_req,
    input  logic                                 l1_we,         // 1 = write, 0 = fetch
    input  logic [               ADDR_WIDTH-1:0] l1_addr,
    input  logic [    DATA_WIDTH*BLOCK_SIZE-1:0] l1_data_in,
    input  logic [BLOCK_SIZE/L1D_BLOCK_SIZE-1:0] l1_we_bit,
    output logic [    DATA_WIDTH*BLOCK_SIZE-1:0] l1_data_out,
    output logic                                 l1_ready,
    // main memory
    output logic                                 mem_req,
    output logic                                 mem_we,        // 1 = write, 0 = fetch
    output logic [               ADDR_WIDTH-1:0] mem_addr,
    output logic [    DATA_WIDTH*BLOCK_SIZE-1:0] mem_data_out,
    input  logic [    DATA_WIDTH*BLOCK_SIZE-1:0] mem_data_in,
    input  logic                                 mem_ready
);
    localparam BLOCK_BITS  = DATA_WIDTH * BLOCK_SIZE;
    localparam L1D_BLOCK_BITS  = DATA_WIDTH * L1D_BLOCK_SIZE;
    localparam BLOCK_BYTES = BLOCK_BITS / 8;
    localparam BLOCK_COUNT = CAPACITY / BLOCK_BYTES;
    localparam SETS        = BLOCK_COUNT / WAYS;
    localparam BLOCK_LSB   = $clog2(BLOCK_BYTES);
    localparam SET_WIDTH   = $clog2(SETS);
    localparam TAG_WIDTH   = ADDR_WIDTH - SET_WIDTH - BLOCK_LSB;
    localparam WAY_WIDTH   = $clog2(WAYS);

    typedef enum logic [2:0] {
        IDLE,
        LOOKUP,  // synchronous read
        WRITE,
        FETCH,
        RESPOND
    } state_t;
    state_t                                 state;

    // CACHE, L1 and L2 blocks are the same size so a whole block is one entry
    logic                                   valid             [SETS] [WAYS];
    logic                                   dirty             [SETS] [WAYS];
    logic   [                TAG_WIDTH-1:0] tag               [SETS] [WAYS];
    logic   [               BLOCK_BITS-1:0] data              [SETS] [WAYS]; // easier to write
    logic   [                     WAYS-1:1] plru              [SETS];

    // buffers, store the L1 request
    // not really necessary here cus L1s already hold their outputs and the controller stick one request until l2_ready is sent
    // it's just a safer dicision so L2 takes a snapshot of the input at a request
    logic                                   we_q;
    logic   [               ADDR_WIDTH-1:0] addr_q;
    logic   [               BLOCK_BITS-1:0] data_in_q;
    logic   [BLOCK_SIZE/L1D_BLOCK_SIZE-1:0] we_bit_q;
    logic   [                WAY_WIDTH-1:0] victim_q;

    // LOOKUP, combinational from addr_q
    logic   [                SET_WIDTH-1:0] set_look;
    logic   [                TAG_WIDTH-1:0] tag_look;

    // outcomes
    logic                                   hit;
    logic   [                WAY_WIDTH-1:0] way_hit_index;

    // victim
    logic                                   has_invalid;
    logic   [                WAY_WIDTH-1:0] victim_way;
    logic                                   victim_write_back;

    // tree-PLRU
    logic   [                WAY_WIDTH-1:0] plru_victim_way;
    logic   [                     WAYS-1:1] plru_up;
    int                                     node;

    always_comb begin
        // lookup
        set_look      = addr_q[BLOCK_LSB+:SET_WIDTH];
        tag_look      = addr_q[(ADDR_WIDTH-1)-:TAG_WIDTH];

        // Look up in set
        way_hit_index = '0;
        hit           = 1'b0;
        for (int i = 0; i < WAYS; i++)
        if (valid[set_look][i] && (tag[set_look][i] == tag_look)) begin
            way_hit_index = WAY_WIDTH'(i);
            hit           = 1'b1;
        end

        //tree plru update
        node    = 1;
        plru_up = plru[set_look];
        for (int l = WAY_WIDTH - 1; l >= 0; l--) begin
            plru_up[node] = ~way_hit_index[l];  //opposite direction
            node          = 2 * node + int'(way_hit_index[l]);
        end

        //tree plru victim
        node            = 1;
        plru_victim_way = '0;
        for (int l = WAY_WIDTH - 1; l >= 0; l--) begin
            plru_victim_way[l] = plru[set_look][node];
            node               = 2 * node + int'(plru[set_look][node]);
        end

        // victim: try finding an empty one first, then follow tree plru
        has_invalid = 1'b0;
        victim_way  = plru_victim_way;
        for (int i = WAYS - 1; i >= 0; i--)
        if (!valid[set_look][i]) begin
            victim_way  = WAY_WIDTH'(i);
            has_invalid = 1'b1;
        end
        victim_write_back = !has_invalid && dirty[set_look][victim_way];

        // to L1
        l1_ready = (state == RESPOND);

        // to main memory
        mem_req = (state == WRITE) || (state == FETCH);
        mem_we = (state == WRITE);
        mem_addr     = (state == WRITE) ? {tag[set_look][victim_q], set_look, {BLOCK_LSB{1'b0}}}
                                        : {addr_q[ADDR_WIDTH-1:BLOCK_LSB], {BLOCK_LSB{1'b0}}};
        mem_data_out = data[set_look][victim_q];
    end

    always_ff @(posedge clk)
        if (rst) begin
            state <= IDLE;

            for (int i = 0; i < SETS; i++) begin
                for (int j = 0; j < WAYS; j++) begin
                    valid[i][j] <= 1'b0;
                    dirty[i][j] <= 1'b0;
                end

                plru[i] <= '0;
            end
        end else begin
            case (state)
                IDLE:
                if (l1_req) begin
                    we_q      <= l1_we;
                    addr_q    <= l1_addr;
                    data_in_q <= l1_data_in;
                    we_bit_q  <= l1_we_bit;
                    state     <= LOOKUP;
                end

                LOOKUP:
                if (hit) begin  // hit
                    plru[set_look] <= plru_up;

                    if (we_q) begin  // merge the words the L1 sent
                        for (int p = 0; p < BLOCK_SIZE/L1D_BLOCK_SIZE; p++)
                        if (we_bit_q[p])
                            data[set_look][way_hit_index][L1D_BLOCK_BITS*p+:L1D_BLOCK_BITS] <= data_in_q[L1D_BLOCK_BITS*p+:L1D_BLOCK_BITS];

                        dirty[set_look][way_hit_index] <= 1'b1;
                    end else l1_data_out <= data[set_look][way_hit_index];

                    state <= RESPOND;
                end else begin  // miss
                    victim_q <= victim_way;
                    state    <= victim_write_back ? WRITE : FETCH;
                end

                WRITE:
                if (mem_ready) begin
                    dirty[set_look][victim_q] <= 1'b0;
                    state                     <= FETCH;
                end

                FETCH:
                if (mem_ready) begin
                    data[set_look][victim_q]  <= mem_data_in;
                    valid[set_look][victim_q] <= 1'b1;
                    dirty[set_look][victim_q] <= 1'b0;
                    tag[set_look][victim_q]   <= tag_look;
                    state                     <= LOOKUP;  // look up again, it hits this time
                end

                RESPOND: state <= IDLE;

                default: state <= IDLE;
            endcase
        end

endmodule
