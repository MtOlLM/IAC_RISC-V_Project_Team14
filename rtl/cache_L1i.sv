module cache_L1i #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter BLOCK_SIZE = 8,     // words per block
    parameter CAPACITY   = 4096,  // in bytes
    parameter WAYS       = 2
) (
    input  logic                             clk,
    input  logic                             rst,
    // CPU
    input  logic [           ADDR_WIDTH-1:0] cpu_addr,      // pc
    input  logic                             cpu_fetch,     // 1 when fetching an instruction, not very useful at the moment, its just ~rst
    output logic [           DATA_WIDTH-1:0] cpu_data_out,  // instruction
    output logic                             miss,
    output logic                             misaligned,
    // L2
    output logic                             l2_req,
    output logic [           ADDR_WIDTH-1:0] l2_addr,
    input  logic [DATA_WIDTH*BLOCK_SIZE-1:0] l2_data_in,
    input  logic                             l2_ready       // 1 when L2 finishes the request
);
    localparam BYTES_PER_WORD = DATA_WIDTH / 8;
    localparam BLOCK_BYTES    = BLOCK_SIZE * BYTES_PER_WORD;
    localparam BLOCK_COUNT    = CAPACITY / BLOCK_BYTES;
    localparam SETS           = BLOCK_COUNT / WAYS;
    localparam BYTE_OFFSET    = $clog2(BYTES_PER_WORD);
    localparam BLOCK_OFFSET   = $clog2(BLOCK_SIZE);
    localparam SET_WIDTH      = $clog2(SETS);
    localparam TAG_WIDTH      = ADDR_WIDTH - SET_WIDTH - BLOCK_OFFSET - BYTE_OFFSET;
    localparam BLOCK_LSB      = BYTE_OFFSET + BLOCK_OFFSET;
    localparam WAY_WIDTH      = $clog2(WAYS);

    // FSM for misses, read-only
    typedef enum logic {
        IDLE,
        FETCH
    } state_t;
    state_t                    state;

    // CACHE
    logic                      valid             [SETS] [WAYS];
    logic   [   TAG_WIDTH-1:0] tag               [SETS] [WAYS];
    logic   [  DATA_WIDTH-1:0] data              [SETS] [WAYS] [BLOCK_SIZE];
    logic   [        WAYS-1:1] plru              [SETS];

    // LOOKUP
    logic   [ BYTE_OFFSET-1:0] byte_look;
    logic   [BLOCK_OFFSET-1:0] block_look;
    logic   [   SET_WIDTH-1:0] set_look;
    logic   [   TAG_WIDTH-1:0] tag_look;

    // outcomes
    logic                      hit;
    logic   [   WAY_WIDTH-1:0] way_hit_index;

    // victim
    logic   [   WAY_WIDTH-1:0] victim_way;

    // buffers, store the current cpu-side input
    // a miss may need a few cycles to fetch
    // buffers keep the request steady
    logic   [   WAY_WIDTH-1:0] victim_q;
    logic   [  ADDR_WIDTH-1:0] miss_addr_q;
    //combinational from the addr
    logic   [   SET_WIDTH-1:0] miss_set;
    logic   [   TAG_WIDTH-1:0] miss_tag;

    // tree-PLRU
    logic   [   WAY_WIDTH-1:0] plru_victim_way;
    logic   [        WAYS-1:1] plru_up;
    int                        node;

    always_comb begin
        // lookup
        byte_look  = cpu_addr[0+:BYTE_OFFSET];
        block_look = cpu_addr[BYTE_OFFSET+:BLOCK_OFFSET];
        set_look   = cpu_addr[BYTE_OFFSET+BLOCK_OFFSET+:SET_WIDTH];
        tag_look   = cpu_addr[(ADDR_WIDTH-1)-:TAG_WIDTH];

        // misaligned, instructions are always whole words
        misaligned = cpu_fetch && (byte_look != '0);

        // Look up in set
        way_hit_index = '0;
        hit           = 1'b0;
        for (int i = 0; i < WAYS; i++)
        if (valid[set_look][i] && (tag[set_look][i] == tag_look)) begin
            way_hit_index = WAY_WIDTH'(i);
            hit           = 1'b1;
        end

        // stall until the cpu_fetch hits
        miss         = cpu_fetch && !misaligned && (state != IDLE || !hit);

        //read, asynchronous when hit
        cpu_data_out = '0;
        if (hit) cpu_data_out = data[set_look][way_hit_index][block_look];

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
        victim_way = plru_victim_way;
        for (int i = WAYS - 1; i >= 0; i--)
        if (!valid[set_look][i]) victim_way = WAY_WIDTH'(i);

        miss_set = miss_addr_q[BLOCK_LSB+:SET_WIDTH];
        miss_tag = miss_addr_q[(ADDR_WIDTH-1)-:TAG_WIDTH];

        // to L2
        l2_req   = (state == FETCH);
        l2_addr  = {miss_addr_q[ADDR_WIDTH-1:BLOCK_LSB], {BLOCK_LSB{1'b0}}};
    end

    always_ff @(posedge clk)
        if (rst) begin
            state <= IDLE;

            for (int i = 0; i < SETS; i++) begin
                for (int j = 0; j < WAYS; j++) valid[i][j] <= 1'b0;

                plru[i] <= '0;
            end
        end else begin
            case (state)
                IDLE:
                if (cpu_fetch && !misaligned) begin
                    if (hit) begin  // hit
                        plru[set_look] <= plru_up;
                    end else begin  // miss
                        victim_q    <= victim_way;
                        miss_addr_q <= cpu_addr;
                        state       <= FETCH;
                    end
                end

                FETCH:
                if (l2_ready) begin
                    for (int w = 0; w < BLOCK_SIZE; w++)
                    data[miss_set][victim_q][w] <= l2_data_in[DATA_WIDTH*w+:DATA_WIDTH];

                    valid[miss_set][victim_q] <= 1'b1;
                    tag[miss_set][victim_q]   <= miss_tag;
                    state                     <= IDLE;  // the cpu_fetch will hit in the next cycle
                end

                default: state <= IDLE;
            endcase
        end

endmodule
