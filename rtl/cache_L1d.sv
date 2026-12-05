module cache_L1d #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter BLOCK_SIZE = 4,     // words per block
    parameter CAPACITY   = 1024,  // in bytes
    parameter WAYS       = 2
) (
    input  logic                             clk,
    input  logic                             rst,
    // CPU
    input  logic [                      2:0] funct3,
    input  logic [           ADDR_WIDTH-1:0] cpu_addr,
    input  logic [           DATA_WIDTH-1:0] cpu_data_in,
    input  logic                             cpu_load,
    input  logic [                      3:0] cpu_w_en,
    output logic [           DATA_WIDTH-1:0] cpu_data_out,
    output logic                             miss,
    output logic                             misaligned,
    // L2
    output logic                             l2_req,
    output logic                             l2_we,         // 1 = write, 0 = fetch
    output logic [           ADDR_WIDTH-1:0] l2_addr,
    output logic [DATA_WIDTH*BLOCK_SIZE-1:0] l2_data_out,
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

    typedef enum logic [2:0] {
        LB  = 3'b000,
        LH  = 3'b001,
        LW  = 3'b010,
        LBU = 3'b100,
        LHU = 3'b101
    } load_t;

    // FSM for misses
    typedef enum logic [1:0] {
        IDLE,
        WRITE,
        FETCH
    } state_t;
    state_t                    state;

    // CACHE
    logic                      valid             [SETS] [WAYS];
    logic                      dirty             [SETS] [WAYS];
    logic   [   TAG_WIDTH-1:0] tag               [SETS] [WAYS];
    logic   [  DATA_WIDTH-1:0] data              [SETS] [WAYS] [BLOCK_SIZE];
    logic   [        WAYS-1:1] plru              [SETS];

    // LOOKUP
    logic                      access;
    logic   [ BYTE_OFFSET-1:0] byte_look;
    logic   [BLOCK_OFFSET-1:0] block_look;
    logic   [   SET_WIDTH-1:0] set_look;
    logic   [   TAG_WIDTH-1:0] tag_look;

    // outcomes
    logic                      hit;
    logic   [   WAY_WIDTH-1:0] way_hit_index;
    logic   [  DATA_WIDTH-1:0] aligned_word;
    logic   [             7:0] byte_out;
    logic   [DATA_WIDTH/2-1:0] half_out;
    logic   [             3:0] aligned_wen;
    logic   [  DATA_WIDTH-1:0] aligned_data_in;

    // victim
    logic                      has_invalid;
    logic   [   WAY_WIDTH-1:0] victim_way;
    logic                      victim_write_back;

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

    // Store alignment is kept out of the always_comb
    // The simulator treats one always_comb as a single node
    // so having cpu_data_in in the same block as cpu_data_out made a false loop with the atomic unit
    assign aligned_wen     = cpu_w_en << cpu_addr[0+:BYTE_OFFSET];
    assign aligned_data_in = cpu_data_in << (8 * cpu_addr[0+:BYTE_OFFSET]);

    always_comb begin
        access     = cpu_load || (|cpu_w_en);

        // lookup
        byte_look  = cpu_addr[0+:BYTE_OFFSET];
        block_look = cpu_addr[BYTE_OFFSET+:BLOCK_OFFSET];
        set_look   = cpu_addr[BYTE_OFFSET+BLOCK_OFFSET+:SET_WIDTH];
        tag_look   = cpu_addr[(ADDR_WIDTH-1)-:TAG_WIDTH];

        // misaligned
        misaligned = 1'b0;
        if (cpu_w_en == 4'b0011 || (cpu_load && (funct3 == LH || funct3 == LHU))) misaligned = byte_look[0];
        else if (cpu_w_en == 4'b1111 || (cpu_load && funct3 == LW)) misaligned = byte_look != '0;
        misaligned    = access && misaligned;

        // Look up in set
        way_hit_index = '0;
        hit           = 1'b0;
        for (int i = 0; i < WAYS; i++)
        if (valid[set_look][i] && (tag[set_look][i] == tag_look)) begin
            way_hit_index = WAY_WIDTH'(i);
            hit           = 1'b1;
        end

        // stall until the access hits
        miss         = access && !misaligned && (state != IDLE || !hit);

        //load, asynchronous when hit
        aligned_word = data[set_look][way_hit_index][block_look];
        byte_out     = aligned_word[(8*byte_look)+:8];
        half_out     = aligned_word[(16*byte_look[1])+:16];

        cpu_data_out = '0;
        if (hit) begin
            case (funct3)
                LB:      cpu_data_out = {{(DATA_WIDTH - 8) {byte_out[7]}}, byte_out};
                LH:      cpu_data_out = {{(DATA_WIDTH - 16) {half_out[15]}}, half_out};
                LW:      cpu_data_out = aligned_word;
                LBU:     cpu_data_out = {{(DATA_WIDTH - 8) {1'b0}}, byte_out};
                LHU:     cpu_data_out = {{(DATA_WIDTH - 16) {1'b0}}, half_out};
                default: cpu_data_out = aligned_word;
            endcase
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

        miss_set = miss_addr_q[BLOCK_LSB+:SET_WIDTH];
        miss_tag = miss_addr_q[(ADDR_WIDTH-1)-:TAG_WIDTH];

        // to L2
        l2_req = (state != IDLE);
        l2_we = (state == WRITE);
        l2_addr  = (state == WRITE) ? {tag[miss_set][victim_q], miss_set, {BLOCK_LSB{1'b0}}}
                                        : {miss_addr_q[ADDR_WIDTH-1:BLOCK_LSB], {BLOCK_LSB{1'b0}}};
        for (int w = 0; w < BLOCK_SIZE; w++) l2_data_out[DATA_WIDTH*w+:DATA_WIDTH] = data[miss_set][victim_q][w];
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
                if (access && !misaligned) begin
                    if (hit) begin  // hit
                        plru[set_look] <= plru_up;

                        if (|cpu_w_en) begin
                            dirty[set_look][way_hit_index] <= 1'b1;

                            for (int i = 0; i < BYTES_PER_WORD; i++)
                            if (aligned_wen[i])
                                data[set_look][way_hit_index][block_look][8*i+:8] <= aligned_data_in[8*i+:8];
                        end
                    end else begin  // miss
                        victim_q    <= victim_way;
                        miss_addr_q <= cpu_addr;
                        state       <= victim_write_back ? WRITE : FETCH;
                    end
                end

                WRITE:
                if (l2_ready) begin
                    dirty[miss_set][victim_q] <= 1'b0;
                    state                     <= FETCH;
                end

                FETCH:
                if (l2_ready) begin
                    for (int w = 0; w < BLOCK_SIZE; w++)
                    data[miss_set][victim_q][w] <= l2_data_in[DATA_WIDTH*w+:DATA_WIDTH];

                    valid[miss_set][victim_q] <= 1'b1;
                    dirty[miss_set][victim_q] <= 1'b0;
                    tag[miss_set][victim_q]   <= miss_tag;
                    state                     <= IDLE;  // the access will hit in the next cycle
                end

                default: state <= IDLE;
            endcase
        end

endmodule
