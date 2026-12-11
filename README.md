# RISC-V 32IMAF_Zba
**Team 14, ELEC50010 Instruction Architectures and Compilers**
**Project:** pipelined RV32IMAF processor with branch prediction, a two-level cache hierarchy, Zicsr and Zba

#### Team members: Martin, Rupert, Sonia, Xichao

---

This is our joint statement for this group project

### Individual Statements

| Name| CID| Statement|
|-|-|-|
| Martin|02654816| [Martin's Statement](statements/Martin.md)|
| Rupert|02675126| [Rupert's Statement](statements/Rupert_Lam.md)|
| Sonia|02578808| [Sonia's Statement](statements/Sonia.md)|
| Xichao|02578748| [Xichao's Statement](statements/Xichao.md)|

---

# Design and verification

This section documents every RTL module in `rtl/` and every testbench in `tb/tests/`: what each one does, its interface, the design decisions behind it, and how to run the tests.

## Contents

1. [Overview](#overview)
2. [Repository layout](#repository-layout)
3. [Memory map](#memory-map)
4. [Pipeline-wide design decisions](#pipeline-wide-design-decisions)
5. [RTL module reference](#rtl-module-reference)
   - [Top level](#top-level)
   - [Fetch and program counter](#fetch-and-program-counter)
   - [Decode](#decode)
   - [Execute](#execute)
   - [Branch prediction](#branch-prediction)
   - [Memory hierarchy](#memory-hierarchy)
   - [Atomics](#atomics)
   - [Zicsr](#zicsr)
   - [Floating-point unit](#floating-point-unit)
   - [Pipeline registers](#pipeline-registers)
   - [Hazard unit](#hazard-unit)
   - [Small building blocks](#small-building-blocks)
6. [Verification](#verification)
   - [Tools needed](#tools-needed)
   - [How the scripts work](#how-the-scripts-work)
   - [Testbench reference](#testbench-reference)
   - [Generators, programs and data files](#generators-programs-and-data-files)
7. [Team AI Usage Declaration](#team-AI-usage-declaration)

---

## Overview

The CPU is a 5-stage, in-order RV32 pipeline: **F**etch, **D**ecode, **E**xecute, **M**emory, **W**riteback. It implements:

| Extension | What is supported |
|-----------|-------------------|
| RV32I | All computational, load/store, branch and jump instructions. `fence`, `ecall` and `ebreak` decode as no-ops (there are no traps). |
| M | `mul`, `mulh`, `mulhsu`, `mulhu`, `div`, `divu`, `rem`, `remu`, single cycle, with the spec's divide-by-zero and overflow results. |
| A | `lr.w`, `sc.w` and the nine AMOs (`amoswap/add/xor/and/or/min/max/minu/maxu.w`). |
| F | All of RV32F: loads/stores, `fadd/fsub/fmul/fdiv/fsqrt`, the four fused multiply-adds, `fmin/fmax`, `feq/flt/fle`, `fclass`, `fcvt.w(u).s`, `fcvt.s.w(u)`, `fsgnj(n/x)`, `fmv.x.w`, `fmv.w.x`, all five rounding modes and the accrued exception flags. |
| Zicsr | `csrrw/s/c` and their immediate forms, with `mscratch`, `mcycle`, `minstret`, `fflags`, `frm` and `fcsr`. |
| Zba | `sh1add`, `sh2add`, `sh3add`. |

---

## Repository layout

```
rtl/
  top.sv                  whole CPU: pipeline wiring, muxes, all instances
  program_counter.sv      PC register with prediction and recovery
  control_unit.sv         main decoder
  sign_ext.sv             immediate generator
  alu.sv                  alu (wrapper), alu_i (RV32I + Zba), alu_m (M extension)
  branch_unit.sv          branch resolution, misprediction detection, BPU type
  hazard_unit.sv          forwarding, load-use stalls, flushes, cache freeze, FPU busy
  atomic_unit.sv          A extension (LR/SC reservation and AMO arithmetic)
  branch_predictor/       bpu.sv, btb.sv, bht.sv, ras.sv
  csr/                    csr.sv (CSR file), csr_alu.sv (read-modify-write)
  fpu/                    fpu.sv and the fp32_* datapath blocks
  fpu/test_wraps/         unpack -> unit -> pack wrappers, only used by unit tests
  memory/                 memory.sv, cache_L1i.sv, cache_L1d.sv, L1_ctrl.sv, cache_L2.sv, main_memory.sv
  pipeline_regs/          fetch_decode_reg, decode_execute_reg, execute_memory_reg, memory_writeback_reg
  regfiles/               regfile.sv (x0-x31), fp_regfile.sv (f0-f31)
  muxs/                   mux.sv (2:1), mux4.sv (4:1)
tb/
  doit.sh                 builds and runs testbenches with Verilator + GoogleTest
  compile.sh              assembles a .s/.S/.c file into tb/program.hex
  run_atomic.sh           builds and runs the two atomic tests in a temp folder
  tests/                  all testbenches (*.cpp) and the shared headers
  gen/                    host-side generators for random/reference test data
  asm/                    test programs
  pdfs/                   data for the demo programs
  vcds/                   waveforms written by the testbenches
reference_pdfs/           RISC-V unprivileged spec, privileged spec, reference card, IEEE 754
statements/               individual statements
```

---

## Memory map

| Region | Address range | Size | Notes |
|--------|---------------|------|-------|
| Instruction memory | `0xBFC0_0000` to `0xBFC0_0FFF` | 4 KB | Loaded from `program.hex`. Reset PC is `0xBFC0_0000`, which is also the link address used by `compile.sh`. |
| Data memory | `0x0000_0000` to `0x0001_FFFF` | 128 KB | Loaded from `DATA_FILE` (default `arith_data.mem`). Byte addressed, little endian. |

Both regions live in `main_memory.sv` and are reached through the caches, so instruction and data accesses share one backing store and one L2. The branch predictor only stores the low 12 bits of instruction addresses and puts the `0xBFC00` prefix back on.

---

## Pipeline-wide design decisions

These choices affect several modules at once, so they are described here and referenced below.

**Valid bits** Every pipeline register carries a `valid` bit. A flush or stall bubble clears `valid`. Anything with a side effect (register write, memory write, CSR write, predictor update, `minstret`) is ANDed with the stage's `valid`.

**Branches resolve in Execute.** The BPU predicts in Fetch. `branch_unit` computes the real outcome in E and compares it with the prediction carried down the pipe. On a mismatch the PC is redirected to `up_target` and D and E are flushed: a misprediction costs 2 cycles, a correct prediction costs nothing.

**Global freeze on a cache miss.** When L1i or L1d misses, `hazard_unit` raises `freeze`, which stalls every stage (F, D, E, M and W). The freeze has priority over everything else: flushes are held off, and `mispredict`, BPU updates, CSR writes, `minstret` and fflags accumulation are all gated with `!freeze`, so an instruction that sits in a stage for many cycles only takes effect once. This is simpler than per-stage miss handling and is correct because the pipeline is in order.

**Register files write on the falling edge.** Both register files write on `negedge clk`, so a value written in W is readable in D in the same cycle. That removes the need for a W-to-D bypass.

**Forwarding from M and W into E.** Three forwarding muxes (A, B and C for the FMA's third operand) pick between the register value, the M-stage result and the W-stage result, with M taking priority. Loads are never forwarded from M because their data is not ready yet; a 1-cycle load-use stall covers that case (`resultM_mux` input 1 is tied to 0 on purpose).

**Multi-cycle FPU operations stall in E.** `fdiv.s` and `fsqrt.s` iterate (about 27 cycles) and the fused multiply-adds take 2 cycles. While the FPU is `busy`, F, D and E are held and bubbles go into M, so the rest of the pipeline drains normally. Everything else in the FPU is single-cycle.

**Misaligned accesses are flagged, not trapped.** There are no exceptions. A misaligned load/store (or AMO) raises `l1d_misaligned` and the access is dropped; a misaligned PC raises `l1i_misaligned`. Both are top-level outputs so the testbenches can check them.

---

## RTL module

### Top level

#### `top.sv`
Instantiates and wires the whole CPU. Most of the glue logic lives here: the decode-stage field extraction, the integer/FP read muxes, the forwarding muxes, the operand muxes in E, the E-stage result mux (`ALU`, `FPU` or `CSR`, selected by `{is_csr, fpu_alu_sel}`), the M-stage muxes that let the atomic unit take over the L1d write port and the load result, and the writeback result mux.

| Port | Dir | Meaning |
|------|-----|---------|
| `clk`, `rst` | in | Clock, synchronous active-high reset |
| `a0` | out | Contents of `x10`, which every test program uses as its output |
| `l1i_misaligned`, `l1d_misaligned` | out | Misaligned fetch / data access was dropped |
| `atomic_flag` | out | An atomic instruction was invalid or misaligned and did not write |

Main parameters: cache sizes (`L1I_CAPACITY=512`, `L1I_WAYS=2`, `L1I_BLOCK_SIZE=8` words; `L1D_CAPACITY=1024`, `L1D_WAYS=2`, `L1D_BLOCK_SIZE=4`; `L2_CAPACITY=4096`, `L2_WAYS=8`, `L2_BLOCK_SIZE=8`; capacities in bytes), `MEM_LATENCY=10`, predictor sizes (`BTB_SET_WIDTH=6`, `BTB_WAY_WIDTH=1`, `BHT_SET_WIDTH=8`, `RAS_PTR_WIDTH=4`) and the memory image file names `PROGRAM_FILE` and `DATA_FILE`. The `freeze` signal is marked `verilator public_flat_rd` so that testbenches can tell a real writeback from a frozen one.

---

### Fetch and program counter

#### `program_counter.sv`
The PC register and the next-PC choice. Priority is reset, then misprediction recovery, then stall, then prediction:

- `rst`: PC = `RESET_PC` (`0xBFC0_0000`)
- `mispredict`: PC = `recovery_pc` (the correct target from `branch_unit`)
- `!stallF`: PC = `pred_taken ? pred_target : pc + 4`

`inc_pc` (PC + 4) is also passed down the pipe for `jal`/`jalr` link values. Recovery is allowed to override a stall because the instructions behind the branch are being flushed anyway.

---

### Decode

#### `control_unit.sv`
Pure combinational main decoder. Inputs are `opcode`, `funct3`, instruction bits 30, 29 and 25 (`funct7_5`, `funct7_4`, `funct7_0`) and `funct5`. Outputs:

| Signal | Meaning |
|--------|---------|
| `reg_write` | Instruction writes a register |
| `branch`, `jump`, `jalr` | Control-flow type, resolved later in `branch_unit` |
| `load` | Instruction reads L1d (loads, `flw` and atomics) |
| `atomic` | A-extension instruction |
| `imm_src` | Immediate format for `sign_ext` (I, S, B, U, J, or A = zero) |
| `ALU_ctrl[4:0]` | ALU operation |
| `ALU_src[2:1]` | `[1]` selects PC instead of rs1, `[2]` selects the immediate instead of rs2 |
| `mem_write[3:0]` | Byte write enables for stores (`sb`=0001, `sh`=0011, `sw`/`fsw`=1111) |
| `result_src[1:0]` | Writeback source: ALU/FPU/CSR, memory, immediate (`lui`) or PC+4 |
| `is_csr` | Zicsr instruction (SYSTEM opcode with funct3 != 0) |
| `rs1_src`, `rs2_src`, `rd_dst` | 1 = operand/destination is an FP register |
| `rs3_en` | Instruction reads a third FP source (R4 format) |
| `fpu_alu_sel` | Result comes from the FPU |
| `fused_opc[1:0]` | `opcode[3:2]` of the fused instructions: 00 fmadd, 01 fmsub, 10 fnmsub, 11 fnmadd |

Design decisions:
- **`ALU_ctrl` is mostly a concatenation of instruction bits**, so the decoder has almost no per-instruction logic. R-type uses `{funct7[0], funct7[5], funct3}`; when `funct7[4]` is set (only Zba uses it) bit 3 comes from `funct7[4]` instead, which lands `sh1add/sh2add/sh3add` on spare encodings of `alu_i`. `funct7[0]` selects the M unit. I-type uses `{00, funct3}` and only right shifts copy bit 30.

Encodings:

![arithmetic instructions I](statements/pics/arith_I.png)
![SH1ADD](statements/pics/SH1ADD.png)
![SH2ADD](statements/pics/SH2ADD.png)
![SH3ADD](statements/pics/SH3ADD.png)
```SystemVerilog
OPTYPE_R: begin
    reg_write = TRUE;
    if (funct7_4 == 1) begin
        ALU_ctrl = {funct7_0, funct7_4, funct3};
    end else begin
        ALU_ctrl = {funct7_0, funct7_5, funct3};
    end
end
OPTYPE_I: begin
    reg_write  = TRUE;
    ALU_src[2] = TRUE;
    ALU_ctrl   = {2'b00, funct3};
    // Only right shifts use instruction bit 30.
    if (funct3 == 3'b101) ALU_ctrl[3] = funct7_5;
end
```
- `lui` writes the immediate directly (`result_src = IMM`) instead of going through the ALU, and `jal` computes its target in the ALU as PC + imm.
- Atomics set `load` so L1d looks the address up (and handles misses) exactly like a load, set `result_src = MEM_OUT` so the hazard unit treats them like loads for load-use stalls, and use a zero immediate so the ALU passes `rs1` through as the address.
- FP instructions that move data between the files (`fcvt.w.s`, `fcvt.s.w`, `fmv.x.w`, `fmv.w.x`, compares) are recognised by `funct5` and get the right mix of `rs1_src` and `rd_dst`.

---

#### `sign_ext.sv`
Builds the 32-bit immediate from `instr[31:7]` for the I, S, B, U and J formats. B and J immediates get their implicit low zero bit. The extra `A_TYPE` returns 0, which makes the atomic address computation `rs1 + 0`.

---

#### `regfiles/regfile.sv`
32 x 32-bit integer register file, two asynchronous read ports (`RD1`, `RD2`), one write port written on the falling clock edge. Writes to `x0` are ignored. `a0` is a third read port hard-wired to `x10` and brought out of the CPU for testing.


#### `regfiles/fp_regfile.sv`
32 x 32-bit FP register file with three read ports (the third is for `rs3` of the fused instructions) and one falling-edge write port. Unlike `x0`, `f0` is an ordinary register.

---

### Execute

#### `alu.sv` (modules `alu`, `alu_i`, `alu_m`)
Combinational. `alu` is a thin wrapper that runs `alu_i` and `alu_m` in parallel and picks one with `ALUctrl[4]`.

- **`alu_i`**: RV32I operations plus Zba. The encoding is `{funct7[5], funct3}` so it can be read straight from the instruction: `add`, `sll`, `slt`, `sltu`, `xor`, `srl`, `or`, `and`, `sub`, `sra`, and `sh1add`/`sh2add`/`sh3add` on otherwise unused codes. It also outputs `branch_ctrl = {equal, 0, signed less-than, unsigned less-than}`, computed from the operands regardless of the operation, which `branch_unit` uses to decide all six branch conditions. Bit 2 is a spare so the flags line up with the branch `funct3` decode.
- **`alu_m`**: the M extension, indexed by `funct3`. Three 64-bit products (signed x signed, unsigned x unsigned, signed x unsigned) cover all four multiplies. Division follows the spec instead of trapping: divide by zero gives all ones (quotient) or the dividend (remainder), and `-2^31 / -1` gives `-2^31` with remainder 0. 
![RISC-V Instruction Set Manual v2.2 Page 36, Table 6.1 Semantics for division by zero and division overflow](statements/pics/M-ext_sematics.png)
RISC-V Instruction Set Manual v2.2, Page 36, Table 6.1 Semantics for division by zero and division overflow


One (Bad?) design decision worth noting is the implementation for division and remainder:

```SystemVerilog
DIV:     if(zero)          m_out = {DATA_WIDTH{1'b1}};
         else if(overflow) m_out = {1'b1, {(DATA_WIDTH-1){1'b0}}};
         else              m_out = $signed(ALUOp1) / $signed(ALUOp2);
DIVU:    if(zero)          m_out = {DATA_WIDTH{1'b1}};
         else              m_out = ALUOp1 / ALUOp2;
REM:     if(zero)          m_out = ALUOp1;
         else if(overflow) m_out = {DATA_WIDTH{1'b0}};
         else              m_out = $signed(ALUOp1) % $signed( ALUOp2);
REMU:    if(zero)          m_out = ALUOp1;
         else              m_out = ALUOp1 % ALUOp2;
``` 

This is very easy to just implement and fine for simulation as well. However, the combinational divider will be extremely slow on actual hardware because division is an inherently sequential process which leads to a long critical path. This extension was added at an early stage, when Martin hadn't really given it that much thought. An iterative dividers will be more suitable for hardware implementation, similar to those in the FPU. At the architectural level, deep pipelining the multiplier and out-of-order execution can also significantly boost performance, though they require much greater effort.

---

#### `branch_unit.sv`
Resolves branches and jumps in E and drives the predictor update.

- **Taken/target**: for branches, uses `funct3` and the ALU flags; target is `btaE = pcE + immE` computed in `top`. For jumps, always taken, target is the ALU result (with bit 0 cleared for `jalr`, as the spec requires).
- **`mispredict`**: valid instruction whose actual direction differs from the predicted one, or which is taken to a different target than predicted. Gated by `!freeze`. Note that a non-branch instruction that was wrongly predicted taken (for example after a BTB alias) is also caught, because its actual outcome is "not taken".
- **`up_type`**: classifies the instruction for the BTB using the return-address hints from the RISC-V spec (`rd`/`rs1` equal to `x1` or `x5` are link registers): conditional branch, plain jump, call (link in `rd`), return (`jalr` with link in `rs1`), or coroutine swap (`jalr` with different link registers in both).
- **`up_en`**: valid branch or jump, not frozen.

---

### Branch prediction

#### `branch_predictor/bpu.sv`
Combines the BTB (Branch Target Buffer), the BHT (Branch History Table) and the RAS (Return Address Stack) into one fetch-stage prediction.

- A BTB hit decides the type and the direction: conditional branches use the BHT direction; jumps and calls are always taken to the BTB target; returns are always taken to the RAS top; coroutine swaps pop and push at once.
- A BTB miss predicts not taken. **The BTB is only written by taken branches**, so branches that are never taken never occupy an entry and are predicted correctly for free.
- The BHT is only updated by conditional branches.
- Each fetched instruction carries the RAS pointer from its fetch (`ras_ptrF`). On a misprediction the RAS pointer is restored from that checkpoint and the resolving instruction's own push/pop is restored, so wrong-path calls and returns cannot corrupt the stack.
- RAS push/pop only happens when fetch actually advances (`fetch_en = !stallF`), otherwise a stalled call would push repeatedly.
- Only the low `ADDR_WIDTH = 12` bits of addresses are stored; the `0xBFC00` prefix is re-attached to every predicted target, which keeps the tables small. These are all parameters in the top level which can be easily changed for future extension.

#### `branch_predictor/btb.sv`
Branch target buffer, organised like a set-associative cache: `2^SET_WIDTH` sets (64) x `2^WAY_WIDTH` ways (2). Each entry stores valid, tag, target (word address) and type. Lookup is combinational in F and update is in E. If the branch is already present, its entry is updated, otherwise a per-set round-robin pointer chooses the way to overwrite (oldest first).The round-robin pointer works for 2 ways because the pointer always point to the other way when one way is updated. So it is promised that the older(oldest) way is overwritten. The PLRU algorithm in cache implementation can be used to in BTB with ways more than 2.

```SystemVerilog
if (!hit_u && WAYS > 1) idx[set_u] <= idx[set_u] + WAY_BITS'(1);
```

Size choice: About $\frac{1}{5}$ of instructions are branch instructions. Assuming the whole instruction memory is full, that’s 1024 instructions in total. For about 200 branch instructions, a 2-way BTB of 64 entries can cover over half of them.

Martin implemented the BTB using a flat array:
```SystemVerilog
    logic                  valid [SETS*WAYS-1:0];
    logic [ TAG_WIDTH-1:0] tag   [SETS*WAYS-1:0];
    logic [ADDR_WIDTH-1:2] target[SETS*WAYS-1:0];
    logic [           2:0] kind  [SETS*WAYS-1:0];  //type itself is a keyword in SystemVerilog
```
This works but the index is hard to work out. Later in cache implementation, 2D and 3D arrays are used so the code is more readable.

#### `branch_predictor/bht.sv`
Bimodal predictor: 256 two-bit saturating counters indexed by `pc[9:2]`, reset to weakly not taken (`01`). The prediction is the counter's top bit. A taken branch add one to the counter if the counter is not already strongly taken (`11`) and a not-taken branch subtract one if it is not already strongly not taken (`00`).
```SystemVerilog
if (up_taken && (~&counter[idx_u]))
    counter[idx_u] <= counter[idx_u] + 2'b01;
else if (!up_taken && (|counter[idx_u]))
    counter[idx_u] <= counter[idx_u] - 2'b01;
```

Martin initially considered implementing a very complex branch predictor: a tournament stucture with local and global history predictor. However, after doing further research, it is found that the bimodal predictor already has a decent accuracy and fancy predictors only outperform small predictors when the predictor size scales.

![Branch Predictor Comparison](statements/pics/branch_predictor_comparison.png)

Desmet, Veerle & Eeckhout, Lieven & De Bosschere, Koen. (2004). Evaluation of the Gini‐index for Studying Branch Prediction Features. AIP Conference Proceedings. Figure 5 

Complex predictors need a lot of memory and other hardware but the improvement in accuracy is little. The loss of a misprediction in a five-stage pipelining is only 2 cycles and it is not worth it. So we settled on bimodal predictor at the end. Every entry only needs two bits so the momory cost is faily cheap, that's why we chose 256 entries so statistically every branch instrucition is very likely to get an unique entry.

#### `branch_predictor/ras.sv`
16-entry return address stack, implemented as a circular buffer so an overflow silently overwrites the oldest entry instead of breaking. 

`ptr` points at the next free slot. Supports speculative push, pop, and push+pop (which overwrites the top, for coroutines) from F, and a repair port from E that restores the pointer and replays the resolving instruction's operation. Repair has priority over a wrong-path operation in the same cycle.

The call and return convention is from the spec:
![Call and return conventions](statements/pics/call_return_convention.png)

RAS does not need that many entries compared with the other two. The RAS will only overflow and overwrite the oldest value when the chain of nested calls is longer than the size of the stack. We choose a stack pointer of 4 bits which gives 16 entries.

---

### Memory hierarchy

Two separate L1d and L1i caches connect to a unified L2 memory through L1 controller. L2 cache then connects to the main memory. 

All levels talk with a request/ready handshake and move whole blocks. An L1 hit is combinational, any miss freezes the pipeline until the block arrives and the access is replayed to get a hit.

| Level | Default size | Associativity | Block | features |
|-------|-------------|----------------|-------|--------|
| L1i | 512 B | 2-way | 32 B (8 words) | read only, tree-PLRU |
| L1d | 1 KiB | 2-way | 16 B (4 words) | write-back, write-allocate, tree-PLRU |
| L2 | 4 KiB | 8-way | 32 B (8 words) | write-back, write-allocate, tree-PLRU, 3-cycle hit |
| Main memory | 4 KiB + 128 KiB | - | 32 B per request | `MEM_LATENCY` cycles (10) |

Both L1s are 2-way associative to minimise the delay since L1 reads are combinational. L2 is 8-way accociative to minimise the miss rate since L1 fetch is synchronous. The block size of L1i is double the size of L1d, this is intended to demonstrate that instruction memory has stronger spatial locality compared to data memory. L2's block must be at least as large as both L1 blocks so that an L1 block never spans two L2 blocks.

All sizes are parameters of `top`.

#### Pseudo-LRU implementation:

The cache we designed has more than two ways, which makes tracking the least recently used way becomes very complicated. There are True-LRU implementations and one efficient algorithm is based on hash map, which is only applicable to software. The hardware True-LRU needs to encode all possible orders of ways. For n ways, the minimum requirement is $\log_2(n!)$. This grows rapidly with associativity (16 bits for 8 ways) and the decoding combinational logic also adds a lot of delay if the minimum encoding is implemented. Then it becomes a trade-off between delay and memory size. PLRU (Pseudo Least Recently Used) algorithms are more common as they can reach a decent accuracy without adding too much memory.

From the lecture note, one way of implementing a pseudo-LRU is dividing ways into groups of 2 ways and giving each group a U bit (used bit) to indicate the less used way inside the group. Then the new data picks a group randomly and replaces the less used way. This is easy to implement and requires k/2 bits for k ways.

When Martin looked up pseudo-LRU implementation online, an algorithm called [Tree-PLRU](https://en.wikipedia.org/wiki/Pseudo-LRU) showed up very often:

A binary tree is built to find the victim way by traversing down the tree according to the node bit (0 to left, 1 to right). And each leaf node corresponds to a way. When updating the tree, traverse up the tree from the leaf that has a hit to the root and set all the bit it passes to the opposite direction of the path. This algorithm in some sense is built on the lecture algorithm as the layer of nodes above the leaf nodes are essentially U bits.

Instead of choosing the group randomly, this algorithm tends to choose the other half of the ways from the most recently used one. This makes sense since the non-leaf node bits keep track of which half was accessed lately. So it is more likely to select the least recently used group. The extra cost in memory increases from $\frac{n}{2}$ to $n-1$. Both are $\Omicron(n)$ and the improvement in accuracy is worth using a few more bit.

And it’s quite easy to implement. In a binary tree, the path from the root to the leaf can be directly read from each bit of the way number.
```SystemVerilog
//tree plru update
node    = 1;
plru_up = plru[set_look];
for (int l = WAY_WIDTH - 1; l >= 0; l--) begin
    plru_up[node] = ~way_hit_index[l];  //opposite direction
    node          = 2 * node + int'(way_hit_index[l]);
end

//tree plru victim (lookup)
node            = 1;
plru_victim_way = '0;
for (int l = WAY_WIDTH - 1; l >= 0; l--) begin
    plru_victim_way[l] = plru[set_look][node];
    node               = 2 * node + int'(plru[set_look][node]);
end
```
#### Misaligned memory access:

The memory without cache does not care about aligness since it essentially reads four separate bytes from the RAM/ROM. However, when caches are added, this becomes problematic since load/save half/word may access a word or half of a word across the block boundary. Two lookups are needed and possibly two misses will occur. This will add real complexity and make the cache slow.

Standard compilers will automatically align integer and short data structures, meaning typical C programs won’t run into these misaligned accesses anyway. And according to the spec:

![Misaligned memory access](statements/pics/Misaligned_memory.png)

RISC-V Instruction Set Manual v2.2, Page 19

So our implementation only raise the `l1d_misaligned` and/or `l1i_misaligned` flags when the address is misaligned and that memory access is treated as `nop`.

#### `memory/memory.sv`
Wrapper that instantiates L1i, L1d, L1 controller, L2 and main memory and wires them together. The CPU only sees the L1 CPU side ports: instruction fetch (`pc`, `instr`, `l1i_miss`, `l1i_misaligned`) and data access (`funct3`, `data_addr`, `data_in`, `load`, `w_en`, `data_out`, `l1d_miss`, `l1d_misaligned`).

#### `memory/cache_L1i.sv`
Read-only instruction cache. Combinational hit path. a 2-state FSM (`IDLE`, `FETCH`) handles misses by putting the miss address and victim way into buffers and requesting the block from L2. After the fill, the access hits on the next cycle. The victim is the first invalid way, or the tree-PLRU choice if there is no vacancy.

#### `memory/cache_L1d.sv`
Data cache. Design decisions:
- **Load extension lives in the cache.** `funct3` selects `lb/lh/lw/lbu/lhu` and the cache returns the already sign- or zero-extended value, so there is no separate data-memory controller.
```SystemVerilog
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
```
- **Stores are byte-masked.** `cpu_w_en` (from `mem_write`) is shifted by the byte offset, and so is the store data, so `sb` and `sh` only change their own bytes.
- **3-state miss FSM** (`IDLE`, `WRITE`, `FETCH`): a dirty victim is written back to L2 first, then the new block is fetched. The miss address and victim are stored in buffer so the request stays stable while the CPU is frozen.
- The store-alignment logic is deliberately kept outside the main `always_comb`: Verilator treats one `always_comb` block as one node, and having the store data and the load data in the same block created a false combinational loop through the atomic unit.

#### `memory/L1_ctrl.sv`
Controller between the two L1s and the single L2 port.
- **Fixed priority to L1d** when both request in the same cycle, and the winner is **locked until L2 answers** (`wait_res`, `req_q`) so a request can never be switched halfway.
```SystemVerilog
if (wait_res) req_d = req_q;
else req_d = l1d_req;  // L1d dicides
```
- L2 blocks are wider than L1 blocks, so the controller picks the right slice of the L2 block for each L1 (`part_d`, `part_i`). For L1d write-backs it replicates the L1d block across the L2 width and sets one bit of `l2_we_bit` to say which slice is real. `l2_we_bit` can technically be encoded to `l2_wen` which indicate the number of the L1 block inside the L2 block that is being written. But `l2_wen` becomes a 0-bit signal when one L1 and L2 have the same block size. This saves bit when the size of L1 and L2 blocks differ a lot but it is not implemented due to the 0-bit issue.

#### `memory/cache_L2.sv`
Shared, unified, 8-way second-level cache. Unlike the L1s it has a **synchronous lookup**: a request is snapshotted in `IDLE`, looked up in `LOOKUP`, and answered in `RESPOND`, so a hit takes 3 cycles. This is intentional: an 8-way compare is slow, and registering the request keeps that compare off the L1's critical path. On a write hit only the slices marked in `l1_we_bit` are merged and the block is marked dirty. On a miss a dirty victim goes to `WRITE` first, then `FETCH` brings the block from main memory and the FSM goes back to `LOOKUP`, where it now hits (a write miss therefore fetches first and merges afterwards).

#### `memory/main_memory.sv`
Main memory with two byte arrays: the instruction region (`$readmemh(PROGRAM_FILE)`) and the data region (`$readmemh(DATA_FILE)`), chosen by comparing the upper address bits with `INSTR_BASE`. Every request takes `LATENCY` cycles before the one-cycle `ready` pulse; reads are combinational underneath, writes happen on the `ready` cycle. Testbenches can preload data by writing `top->rootp->top__DOT__mem__DOT__main_mem__DOT__data_array` directly.

---

### Atomics

#### `atomic_unit.sv`
Implements the A extension in the M stage, next to L1d. The address comes from the ALU (`rs1 + IMM`, `IMM = '0`), L1d reads the old word as for a load, and the atomic unit computes the new value and drives L1d's write port through two muxes in `top` (`mem_data_in_mux`, `mem_wen_mux`). Because an L1d hit reads combinationally and writes on the clock edge, an AMO is a single-cycle read-modify-write when it hits, and under a miss the whole pipeline is frozen so the atomicity is promised.

- **LR/SC**: `lr.w` sets a reservation on the word address; `sc.w` succeeds (writes, returns 0) only if the reservation is valid for the same word, otherwise returns 1 without writing. Any `sc.w` clears the reservation.
- **AMOs** write `mem op rs2` and return the old memory value. An AMO or ordinary store to the reserved word clears the reservation. Word granularity is enough because L1d never lets a store cross a word boundary.
- **`flag`**: raised for atomic instrucions with an unknown `funct5`, `funct3 != 010`, a misaligned address, or `lr.w` with `rs2 != 0`. A flagged instruction does not write memory or change the reservation.
- `enable` is `validM && !l1i_miss`, not `!freeze`: using `l1d_miss` there would form a combinational loop through the cache. `hold = l1d_miss` keeps the reservation unchanged while L1d is filling.
- `aq`/`rl` bits are ignored: with one in-order excecution flow and a blocking cache, every access is already performed in program order.

---

### Zicsr

#### `csr/csr.sv`
The CSR file, accessed in E. Registers: `mscratch` (0x340), `mcycle` (0xB00), `minstret` (0xB02), `fflags` (0x001), `frm` (0x002) and `fcsr` (0x003, a view of `{frm, fflags}`). The addresses are from the privileged spec 2.1. CSR Address Mapping Conventions.

Reads are combinational and an unimplemented address reads 0 and ignores writes. In our implementation, only FPU actually uses CSRs and other registers are for demonstration and testing. The framework can be reused simply by adding more registers to `csr.sv`.
- `mcycle` counts every clock cycle, including frozen ones.
- `minstret` counts `retire = validW && !freeze`, so a frozen instruction is counted once.
- `fflags` is **accumulated**: each valid FP arithmetic instruction ORs its flags in, and only a CSR write can clear them. `top` raises `fflags_en` only when the FPU result is final (`!fpu_busy`) so a 27-cycle `fdiv` or `fsqrt` contributes once.
- `frm` is exported to the FPU for instructions that use the dynamic rounding mode.

#### `csr/csr_alu.sv`

Computes the CSR write value from the old value: `csrrw` writes the source, `csrrs` ORs it in, `csrrc` clears its bits. As the spec requires, `csrrs/csrrc` with `rs1 = x0` (or a zero immediate) do not write at all. In `top`, `funct3[2]` chooses between `rs1` and the 5-bit zero-extended immediate (As shown in the figure below), and `w_en` is gated with `validE && !freeze`.

![CSR instructions](statements/pics/CSR.png)

---



### Floating-point unit

The FPU sits in E alongside the ALU. Operands arrive through the forwarding muxes (A, B, and C). The datapath is split into small blocks that all share one internal format, so rounding is implemented once for floating point output. This implementation is built based on Martin's personal project of a [fp16-fpu](https://github.com/MtOlLM/FP16-FPU).

**Reference specification** This FPU implementation follows [IEEE 754](https://ieeexplore.ieee.org/document/8766229) (IEEE Standard for Floating-Point Arithmetic).

All F extension instructions are implemented:

![F extension](statements/pics/F_ext.png)

Except for FLW and FSW which are memory load and save for floating point registers, all other instructions are processed within the FPU.

Shared design decisions:

- **Overall dataflow:** All three oprands are unpacked by three `fp32_unpack` modules and passed to different arithmetic units. And the selected result is passed to `fp32_pack` for rounding and denormalisation.
- **Internal format** (between unpack and pack): a `sign` bit, a signed 10-bit **biased** `exp` because exponent can go up to $254-(-22)+127 = 403$ in division so 10 bits are needed for signed `exp`, and a 24-bit `fraction` with the explicit leading one, plus `zero/inf/nan/subnorm/snan` flags. The normalised fraction passed to `fp32_pack` is 26-bit with two extra bits for rounding.
- **Subnormals are normalised at unpack time.** The exponent is allowed to go below 1 (hence 10 signed bits), so no arithmetic unit needs special subnormal route, the packer denormalises at the end if needed.
- **fp rounding happens once, in `fp32_pack`,** for all five modes (RNE, RTZ, RDN, RUP, RMM). The rounding mode is `funct3` (only for instructions need output rounding), or `frm` when `funct3 = 111`.
- **NaN arithmetic results are the canonical NaN `0x7FC00000`**, as RISC-V requires. `fsgnj` and `fmv` are bit operations and may output different NaN.
![canonical_NaN](statements/pics/Canonical_NaN.png)
RISC-V Instruction Set Manual v2.2, Page 48

- **Tininess is detected after rounding**, the RISC-V choice, which sets `UF` correctly at the boundary of the normal range. [IEEE 754](https://ieeexplore.ieee.org/document/8766229) allows either before or after rounding. Arm chooses before rounding and that's why the UF flag is computed separately in the testbench.
![tininess](statements/pics/tininess_RV.png)

- **Iterative divide and square root** (one result bit per cycle) instead of a large combinational array, it is much smaller with a low delay.
- **A "real" fused multiply-add**: the full 48-bit product is added to `c` before any rounding, so there is only one rounding step instead of rounding twice after each step, as the [IEEE 754](https://ieeexplore.ieee.org/document/8766229) requires in Sectionn 5.4.1: 
> fusedMultiplyAdd should be computed as if with unbounded range and precision and rounding only once at the end

#### `fpu/fpu.sv`
Top of the FPU. Decodes `funct5`, `funct3`, `fused_opc` and `c_en`, starts the multi-cycle units, chooses which unit feeds the packer, and implements the operations that need no rounding directly on the raw bits:
- `fsgnj/fsgnjn/fsgnjx`: the result has the exponent and significand of rs1, and the sign bit is the sign bit of rs2(fsgnj), the negation of the sign bit of rs2(fsgnjn) or the XOR of the sign bits of rs1 and rs2(fsgnjx).
```SystemVerilog
FSGNJ:
    case (funct3)
        3'b000:  out = {b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
        3'b001:  out = {~b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
        3'b010:  out = {a[DATA_WIDTH-1] ^ b[DATA_WIDTH-1], a[DATA_WIDTH-2:0]};
        default: ;
    endcase
``` 
- `fmv.x.w`, `fmv.w.x`: move bit pattern without changing between floating point and integer register file.
- `fmin/fmax`: `-0 < +0`; if one input is NaN the other is returned, if both are NaN the canonical NaN), NV for signalling NaN

![MIN_MAX](statements/pics/MIN_MAX_0.png)

And the code shows the priority of the sign bit:

```SystemVerilog
//order by sign, then by magnitude (reversed for negatives), -0 < +0
if (a[31] != b[31]) a_lt_b = a[31];
else if (a[31]) a_lt_b = a[30:0] > b[30:0];
else a_lt_b = a[30:0] < b[30:0];

//......

FMIN_MAX: begin
    //both NaN: canonical NaN, one NaN: the other operand
    if (nan_a && nan_b) out = CANONICAL_NAN;
    else if (nan_a) out = b;
    else if (nan_b) out = a;
    else if (funct3 == 3'b000) out = a_lt_b ? a : b;  // fmin
    else out = a_lt_b ? b : a;  // fmax
    fflags = {snan_a || snan_b, 4'b0};
end
```

- `feq/flt/fle`: `+0 == -0`, any NaN compares false; `feq` signals NV only for sNaN, `flt/fle` set NV for any NaN

It is mentioned in the fmin/fmax section of the RISC-V manual:
> For the purposes of these instructions **only**, the value −0.0 is considered to be less than the value +0.0. 

And the RISC-V spec references the [IEEE 754](https://ieeexplore.ieee.org/document/8766229) standard comparison:

![FCMP_RISC-V](statements/pics/RV_FCMP.png)

In section 5.11 of [IEEE 754](https://ieeexplore.ieee.org/document/8766229), it specifies that the signs shall be ignored when both values are zeros during comparison.

- `fclass` (10-bit class output with exactly one bit set)

![Fclass](statements/pics/Fclass.png)

**Ports**: `en` (valid FP instruction in E), `hold` (pipeline freeze), `busy` (stall request), operands `a/b/c`, `rs2_0` (bit 0 of `rs2`, which selects the unsigned conversions), `out`, `fflags`. `busy` is the OR of the three multi-cycle units' busy signals.

#### `fpu/fp32_unpack.sv`
Splits an IEEE single precision floating point number into the internal format and classifies it: `is_zero`, `is_subnorm`, `is_inf`, `is_nan`, `is_snan`. Subnormals are normalised by finding the leading one and adjusting the exponent.

#### `fpu/fp32_pack.sv`
- Rounds and packs the internal format back into IEEE single and produces `OF`, `UF` and `NX`.
- Handles NaN, infinity and zero first, then overflow before rounding (to infinity or the largest finite number, depending on the rounding mode and sign), then subnormal results (shifting right and folding everything shifted out ORed into the remainder bit), then rounding.
- Tininess detection after rounding as if the exponent is unbounded
The edge case for tininess detection is the normalised greatest subnormal number, so a separate rounding is carried out on the raw 24-bit fraction:
```SystemVerilog
case (rm)
    RNE: begin
        inc = frac_sft[1] && (frac_sft[0] || frac_sft[2]);
        inc_unbound = frac[1] && (frac[0] || frac[2]);
    end
    RTZ: begin
        inc = 1'b0;
        inc_unbound = 1'b0;
    end
    RDN: begin
        inc = sign && inexact;
        inc_unbound = sign && (frac[0] || frac[1]);
    end
    RUP: begin
        inc = !sign && inexact;
        inc_unbound = !sign && (frac[0] || frac[1]);
    end
    RMM: begin
        inc = frac_sft[1];
        inc_unbound = frac[1];
    end
    default: begin  // default is RNE(000) according to the spec
        inc = frac_sft[1] && (frac_sft[0] || frac_sft[2]);
        inc_unbound = frac[1] && (frac[0] || frac[2]);
    end
endcase

mag    = {exp_pre, frac_sft[24:2]} + 31'(inc);

// tininess is detected after rounding, anything not in normalised range is tiny
// the definition of tininess is based on the raw fraction as if the exponent range were unbounded
tiny   = (exp < 0) || (exp == 0 && !((&frac[24:2]) && inc_unbound));
```
All the information about flags and rounding can be found in [IEEE 754](https://ieeexplore.ieee.org/document/8766229) Section 7 and Section 4.3 respectively. There are too many details to mention one by one.

#### `fpu/fp32_add_sub.sv`
`fadd.s` / `fsub.s`. 
- Orders the operands by magnitude, aligns the smaller one with the shifted-out bits ORed into a remainder bit
- Adds or subtracts, and normalises.
- Exact zero results are `+0`, or `-0` in round-down mode. `inf - inf` is NaN with NV.
- The fraction width is a parameter (`FW`): 24 for normal add/sub, 48 when reused by `fp32_fma` for the full-width product.

The comment in the file explains why `FW + 3` bits of alignment are enough for correct rounding:
```SystemVerilog
//aligned fractions, FW+3 bits
//24+2 bits are required by packer for rounding
//1 extra bit is needed because:
//1. exp diff = 0,1,2: all bits fit in 26 bits
//2. exp diff >= 3: the first bit may become 0
//                  but the second bit is promised to be 1
//                  so left shift only by 1
//                  one extra bit makes sure the 26th bit is correct after shifting
```

#### `fpu/fp32_mul.sv`
`fmul.s`
- Combinational 24 x 24 significand multiply
- Exponent sum with the bias removed, and a one-bit normalisation when the result is greater than 2.
- `inf * 0` is NaN with NV set.
- It also outputs the unrounded 48-bit product (`frac_p`) for the FMA.

#### `fpu/fp32_div.sv`
`fdiv.s`. Iterative division
- Divide by shift and subtract. Essentially a long division.
- One quotient bit per cycle, 26 bits (24 significand + 2 more for rounding), plus a start cycle.
- FSM `IDLE -> DIVIDE -> DONE`. Special operands (zero, inf, NaN) skip straight to `DONE`.
- `x/0` is infinity with DZ (only when `x` is finite and non-zero), `0/0` and `inf/inf` are NaN with NV.
- `hold` keeps the result in `DONE` while the pipeline is frozen (L1 miss).

#### `fpu/fp32_sqrt.sv`
`fsqrt.s`. Iterative square root
- One result bit per cycle, 26 bits plus start cycle.
- The exponent is made even first (odd exponents shift the radicand by one bit) so the result exponent is simply half.
- Negative non-zero inputs (including `-inf`) give NaN with NV, and `sqrt(-0) = -0` as [IEEE 754](https://ieeexplore.ieee.org/document/8766229) requires.


The method for taking square root is not that obvious compared to the previous three. Consider taking square root of a binary number N with 2k bits(a leading 0 can be added if it has an odd number of bits):

1. Pair bits of N so N becomes k pairs of binary digits with each pair has a combined value in [0,3]. Essentially change N to quaternary (base 4).
2. Now $\sqrt{N}$ can be written as $\sqrt{N} = \sqrt{\sum\limits^k_{i=1}4^{i-1}P_i }$
3. The most significant j bits of the result is then $\left \lfloor 2^{-k+j} \sqrt{N}\right \rfloor = \left \lfloor 2^{-k+j}\sqrt{\sum\limits^k_{i=1}4^{i-1}P_i }\right \rfloor = \left \lfloor \sqrt{\sum\limits^k_{i=1}4^{i-k+j}P_i }\right \rfloor = \left \lfloor \sqrt{\sum\limits^{k-1}_{i=k-j}4^{i-k+j}P_i+\sum\limits^{k-j-1}_{i=1}4^{i-k+j}P_i }\right \rfloor$ 
4. The second sum: $\sum\limits^{k-j-1}_{i=1}4^{i-k+j}P_i \le 3\sum\limits^{k-j-1}_{i=1}4^{i-k+j} = 3\times \frac{4^{1-k+j}-4\times 4^{-1}}{1-4} = 1-4^{1-k+j}\lt1$. So the most significant j bits of the result only depends on top j $P_ks$.
5. The $(j+1)^{th}$ bit of the result can either be 0 or 1 and if it is 1, $(2R_j+1)^2 \le4N_j+P_{j+1}$, where $R_j$ is the partial result of the top j bits and $N_j$ is the sum of top n $P_i$, otherwise the next bit is 0.
6. Expand the square and write $N_k$ as $(R_j^2 + \text{remainder})$, $4R_j^2+ 2R_j+1\le4R_j^2+4\text{ remainder}+P_{k-j}$.
7. The square terms cancels and the test is then $2R_j+1\le4\text{ remainder}+P_{k-j}$, this is very easy to implement as $2R_j+1$ is left shifting $R_j$ by 1 bit and add one and $\text{ remainder}+P_{k-j}$ is left shifting the remainder by 2 bits and add $P_{k-j}$. Both operations are just concatenation.
8. The new remainder then is $(4\text{ remainder}+P_{k-j}-2R_j-1)$ if the inequality holds or $(4\text{ remainder}+P_{k-j})$ if it doesn't.
9. Repeat this process and the result can be calculated bit by bit.

```SystemVerilog

rem_sft = {rem, rad[51:50]};
try     = {1'b0, r, 2'b01};

//...

ROOT: begin
    //try to subtract 4r + 1
    if (rem_sft >= try) begin
        rem <= 27'(rem_sft - try);
        r   <= {r[24:0], 1'b1};
    end else begin
        rem <= 27'(rem_sft);
        r   <= {r[24:0], 1'b0};
    end
    rad   <= {rad[49:0], 2'b00};
    count <= count - 5'd1;
    if (count == 5'd1) state <= DONE;
end
```


#### `fpu/fp32_fma.sv`
The four fused instructions. 
- It registers the full product from `fp32_mul` and the third operand, then adds them with a 48-bit `fp32_add_sub` in the next cycle, so a fused instruction takes 2 cycles (one stall).
- `fused_opc[1]` negates the product and `fused_opc[0]` negates `c`, which gives `fmadd`, `fmsub`, `fnmsub` and `fnmadd` from one datapath. And fused_opc is just `opcode[3:2]`.
- NV covers `inf * 0`, `inf - inf` and signalling NaN inputs.

#### `fpu/fp32_cvt_s_w.sv`
`fcvt.s.w` / `fcvt.s.wu`.
- Takes the absolute value, finds the leading one and produces the internal format, so the shared packer does the rounding.

#### `fpu/fp32_cvt_w_s.sv`
`fcvt.w.s` / `fcvt.wu.s`.
- Does its own rounding to an integer in all five modes (the packer only rounds to float).
- Out-of-range values, infinities and NaN saturate and set NV, with NaN treated as positive infinity, as the RISC-V spec defines. NX is set only for an in-range inexact result.

The input comes from fp32_unpack as a normalised 24-bit significand frac_a and a biased exponent. With the unbiased exponent e = exp_a − 127, the value is frac_a · 2^(e−23). The unit shifts {frac_a, 9'b0} right by (31 − e) into a 33-bit window w. The top 32 bits are the integer part and the lowest bit is the half bit, the first bit after the binary point. Any bits of frac_a that fall below the window are ORed into the remainder bit. The unit handles two cases without shifting:

- e ≥ 32: the magnitude is at least 2³², which is too large for any 32-bit integer, so `big` is set.
- e < −1: the magnitude is below 0.5, so the integer part and half bit are 0 and only the remainder bit is set.

---

#### `fpu/test_wraps/*_wrap.sv`
`fp32_add_sub_wrap`, `fp32_mul_wrap`, `fp32_div_wrap`, `fp32_sqrt_wrap`, `fp32_fma_wrap`, `fp32_cvt_s_w_wrap`, `fp32_cvt_w_s_wrap`. Each wires `fp32_unpack -> unit -> fp32_pack` exactly as `fpu.sv` does, with plain 32-bit inputs and outputs, so every unit can be tested on IEEE bit patterns in isolation. They are not part of the CPU.

---

### Pipeline registers

All four are plain clocked registers with a synchronous reset, a hold input and (where needed) a flush. They carry data, control signals and the `valid` bit.

#### `pipeline_regs/fetch_decode_reg.sv`
F to D: instruction, PC, PC+4 and the prediction (`pred_taken`, `pred_target`, `ras_ptr`). `flushD` (misprediction) clears the instruction to `0`, which decodes to no control signals, with `valid = 0`. `stallD` holds it.

#### `pipeline_regs/decode_execute_reg.sv`
D to E: the three register operands, PC, PC+4, immediate, register names, `funct3`, `funct5`, every control signal and the prediction. `flushE` (misprediction or load-use bubble) wins over `stallE` (freeze or FPU busy).

#### `pipeline_regs/execute_memory_reg.sv`
E to M: the E result (ALU, FPU or CSR), the forwarded store data (`forwardBE`, so stores see forwarded values), immediate, PC+4, `rd`, `rs2` (the atomic unit checks `rs2 == 0` for `lr.w`), `funct3`, `funct5` and the control signals. `top` feeds `.validE()` with `validE && !fpu_busyE`, which is how to bubble M during multi-cycle FPU operations. Only `stallM`, no flush.

#### `pipeline_regs/memory_writeback_reg.sv`
M to W: ALU result, memory/atomic result, immediate, PC+4, `rd`, `reg_write`, `rd_dst`, `result_src` and `valid`. Only `stallW`, no flush.

---

### Hazard unit

#### `hazard_unit.sv`
Combinational. Produces every stall, flush and forwarding select.

- **`freeze = l1i_miss || l1d_miss`**: stalls the whole pipeline when a cache misses.
- **Tagged register names** for integer and FP registers. Integer and FP registers are both 5-bit indices. Inside the hazard unit each name gets a sixth bit ({is_fp, index}) so that, for example, x3 and f3 are never confused when deciding on forwarding or stalls.
- **Forwarding** (`forwardA/B/C_selE`): forward from M if the M instruction is valid, writes a register, its tagged `rd` is not `x0`, and it matches the tagged source; otherwise from W under the same conditions. `forwardC` is for the FMA's `rs3` and is harmless when `rs3_en` is low because the value is unused.
- **Load-use stall**: when a load (`result_src == MEM_OUT`: `lw`, `flw` and atomics) in E writes a register that the valid instruction in D reads (including `rs3` when `rs3_en`), F and D stall and a bubble is put into E.
- **FPU busy**: F, D and E stall; `top` sends bubbles into M by `valid`.
- **Flushes**: `flushD = mispredict`; `flushE = mispredict || (load-use stall && !freeze)`. `mispredict` is already gated by `!freeze` in `branch_unit`, so no flush happens during a freeze.

---

### Small building blocks

#### `muxs/mux.sv`, `muxs/mux4.sv`
Parameterised 2:1 and 4:1 multiplexers (`DATA_WIDTH`, default 32). Used for every datapath selection in `top` so that the schematic stays readable.

---

## Verification

Testing has two layers. **Unit tests** drive one module directly and compare it with a C++ reference model. **CPU tests** assemble a program, run it on the whole `top`, and check what it writes to `a0`. Arithmetic is tested with random operands against a reference model; everything else (control flow, hazards, memory, CSRs) with directed tests that target one behaviour each.

### Tools needed

- **Verilator**
- **GoogleTest**
- **RISC-V GNU toolchain**
- **g++**
- A **Vbuddy** board on the port named in `tb/vbuddy.cfg`, only for `top-f1_run.cpp` and `top-pdf_tb.cpp`

---

### How the scripts work

**Run everything from `tb/`.** The testbenches use relative paths.

```bash
cd tb
./doit.sh tests/alu-m_tb.cpp                        # one testbench
./doit.sh tests/top-arith_tb.cpp tests/bpu_tb.cpp   # several
SEED=42 PAIRS=4000 ./doit.sh tests/top-arith_tb.cpp # top-arith_tb.cpp reads two environment variables
./run_atomic.sh                                     # the atomic tests
```

**`doit.sh`** works out which RTL module to test from the file name: it strips `_tb.cpp` and then everything from the first `-`. So `alu-m_tb.cpp` tests `alu`, `fp32_div_wrap_tb.cpp` tests `fp32_div_wrap`, and every `top-*_tb.cpp` tests `top`. (`verify.cpp` and `sine_verify.cpp` are special-cased to `top`) It finds that module anywhere under `rtl/`, passes every `rtl/` subfolder to Verilator with `-y`, builds with `-Wall --trace`, links GoogleTest, runs the binary, and prints a pass/fail summary.

Running `./doit.sh` with no arguments runs every `tests/*.cpp`. That includes Vbuddy testbenches and listed below and `vbuddy.cpp` itself, so it is better to name the testbenches you want.

**`compile.sh <file>`** assembles a `.s`/`.S` file (or compiles a `.c` file at `-O0`) for `rv32imaf_zicsr_zba`, links it at `0xBFC00000`, and writes the bytes to `tb/program.hex`, one byte per line, ready for `$readmemh`. It also writes a disassembly `<name>.dis` into `tb/`. CPU testbenches call it themselves before the model is built, so you never need to run it by hand for them.

**`run_atomic.sh`** builds the atomic program and both atomic testbenches in a temporary folder (so the shared `program.hex` is not touched) and prints the folder with the build logs and waveforms.

**Shared headers**:
- `tests/base_testbench.h`: GoogleTest fixture that creates the Verilator context, the model and the VCD file for each test, and calls `initializeInputs()`.
- `tests/testbench.h`: adds `runSimulation(cycles)` (toggles `clk`, evaluates, dumps) and `compile(program)` for clocked designs. Combinational designs use `BaseTestbench` directly because they have no `clk`.

---

### Testbench reference

#### CPU tests (whole `top`)

| Testbench | Program | What it checks | Run |
|-----------|---------|----------------|-----|
| `top-rv32i_non_arith_tb.cpp` | Generated by the testbench itself into `asm/gen_rv32i_non_arith.s` | 29 directed tests of everything in RV32I except arithmetic: `lui`/`auipc`, writes to `x0`, M-to-E and W-to-E forwarding (including into a branch), all six branches taken and not taken with signed/unsigned edge cases and a backward loop, `jal` forward/backward, call/return, `jalr` with offset, odd target and `rd = rs1`, nested calls (RAS), every load/store width at every offset with sign/zero extension and byte masking, load-use stall and store-data forwarding. Each test writes its number to `a0` as it starts, so a failure names the test, and the program ends by writing a pass value. | `./doit.sh tests/top-rv32i_non_arith_tb.cpp` |
| `top-arith_tb.cpp` | `asm/arith.s` + data from `gen/gen_arith_data.cpp`, needs to set `DATA_FILE = "arith_data.mem"` in `top` | Random-operand test of all RV32IM arithmetic instructions. The generator writes `arith_data.mem` (word 0 = number of pairs, then `a, b` pairs, weighted towards edge values such as 0, -1, `INT_MIN`, `INT_MAX` and shift amounts 31/32). The program loops over the pairs and writes 36 results per pair to `a0` (10 R-type, 8 M, 18 I-type with fixed immediates). The testbench watches every real writeback to `a0` (ignoring frozen cycles) and compares with its reference model. `SEED` and `PAIRS` (default 123456 and 1024, max 16383) are read from the environment. | `SEED=1 PAIRS=2000 ./doit.sh tests/top-arith_tb.cpp` |
| `top-rv32f_tb.cpp` | `asm/rv32f.s` + vectors from `gen/gen_rv32f_vectors.cpp`| End-to-end RV32F. Part 1 is a chain of dependent FP instructions with known results, which exercises forwarding, the `fdiv`/`fsqrt`/FMA stalls, an `fsw` right after an `fdiv`, back-to-back `fdiv`, and `fflags`. Part 2: the testbench's `main()` builds and runs the vector generator, which writes `rv32f_vectors.mem` with expected results computed on the host (with the RISC-V rules for NaN, min/max, compares, fclass, conversions and tininess applied by hand, so it gives the same file on x86 and Arm). The testbench copies each vector's operation, rounding mode and operands into data memory; the program executes them and writes result and fflags to `a0`. Covers all 24 RV32F operations under RNE, RTZ, RDN and RUP (RMM is covered by the FP unit tests). Ends with `0x600D`. | `./doit.sh tests/top-rv32f_tb.cpp` |
| `top-zicsr_tb.cpp` | `asm/zicsr.s` | 14 directed CSR tests: read-back, `csrrw/s/c` old/new values, immediate forms, unimplemented CSR, `mcycle` increasing, `minstret` counting exactly 4 instructions, writing `minstret`, forwarding into and out of CSR instructions, load-use stall into a CSR write, a CSR write in a mispredicted branch shadow being squashed, and a loop that starts with a CSR write. Passes when `a0 = 255`; on a failure it names the test from the value of `a0`. | `./doit.sh tests/top-zicsr_tb.cpp` |
| `top-zba_tb.cpp` | `asm/zba.s` | `sh1add`, `sh2add`, `sh3add`, used back to back so forwarding is exercised. Expects `a0 = 390`. | `./doit.sh tests/top-zba_tb.cpp` |
| `top-atomic_cpu_tb.cpp` | `asm/atomic.S` | Every AMO's result and memory update (including min/max signed vs unsigned edge cases), LR/SC success and failure, reservation cleared by stores and AMOs, register corner cases and ordering. `a0 = 1` means pass, `-1` means a check in the program failed. It then runs a misaligned `amoadd.w` and checks that `l1d_misaligned` rises and the CPU keeps running. | `./run_atomic.sh` |
| `top-f1_run.cpp` | `asm/f1_rand.S` | F1 starting-lights demo on Vbuddy. Checks that `a0` goes through the light sequence `1, 3, 7, ..., 255, 0` five times and shows it on the Vbuddy bar. Needs a connected Vbuddy. | `./doit.sh tests/top-f1_run.cpp` |
| `top-pdf_tb.cpp` | `asm/5_pdf.s`, needs to set `DATA_FILE = "pdfs/*.mem"` in `top`| PDF demo: the program builds a histogram of the byte data at `0x10000` and outputs the 256 bins through `a0`, which the testbench plots on Vbuddy (and checks each value is at most 255). Needs a connected Vbuddy. Set `CYCLE = 1` for triangle and `CYCLE = 5` for other two to get appropriate horizontal scaling| `./doit.sh tests/top-pdf_tb.cpp` |
| `verify.cpp` | it compiles four sample tests in asm | Need to manually change the assembly file name to compile and the expected value| `./doit.sh tests/verify.cpp` |

`top-arith_tb.cpp` and `top-pdf_tb.cpp` need to set the `DATA_FILE` parameter in `top` so the correct file is loaded into data memory. Atomic testbenches are run by `./run_atomic.sh` instead of `./doit.sh`,

#### Unit tests

| Testbench | Module | What it checks | Run |
|-----------|--------|----------------|-----|
| `alu-m_tb.cpp` | `alu` | Every operation of `alu_i` and `alu_m` (add, sub, shifts, slt/sltu, logic, all multiplies, div/divu/rem/remu) with fixed edge cases plus 200 random operand pairs per operation (seed 1234) against a C++ model, including divide by zero and overflow; plus the `branch_ctrl` flags. | `./doit.sh tests/alu-m_tb.cpp` |
| `bpu_tb.cpp` | `bpu` | 13 tests of the predictor: cold miss predicts not taken, learning a taken branch, bimodal hysteresis, never-taken branches, jumps always taken, two ways holding conflicting branches, round-robin replacement, updating an existing entry, call/return, nested calls, coroutine prediction and repair, and RAS repair after a wrong-path return. | `./doit.sh tests/bpu_tb.cpp` |
| `atomic_unit_tb.cpp` | `atomic_unit` | AMO results and write data, LR/SC success and failure, stores clearing overlapping reservations, reset and `enable = 0`, invalid requests (bad `funct5`/`funct3`, misaligned, `lr.w` with `rs2 != 0`) never writing, and `hold` keeping the reservation. Also run by `run_atomic.sh`. | `./doit.sh tests/atomic_unit_tb.cpp` |
| `regfile_tb.cpp` | `regfile` | Write then read, `x0` always zero, no write without `WE3`, write only on the clock edge, independent read ports, `a0` mirroring `x10`, and a random sequence against a model. | `./doit.sh tests/regfile_tb.cpp` |
| `sign_ext_tb.cpp` | `sign_ext` | J-type immediates for positive and negative offsets up to the format's limits. | `./doit.sh tests/sign_ext_tb.cpp` |
| `mux_tb.cpp` | `mux` | Both select values. | `./doit.sh tests/mux_tb.cpp` |
|`memory_tb.cpp`|`memory`|Stored words, byte and halfword loads read back correctly, including sign extension. Checks cache hits and misses, write-back on eviction, and instruction fetch from 0xBFC00000.|`./doit.sh tests/memory_tb.cpp`|
| `fp32_pack_tb.cpp` | `fp32_pack` | All five rounding modes on random inputs, including results that underflow to subnormal or overflow, exact values round-tripping, and NaN/inf/zero. RNE/RTZ/RDN/RUP come from the host FPU, RMM from an integer model. | `./doit.sh tests/fp32_pack_tb.cpp` |
| `fp32_add_sub_wrap_tb.cpp` | `fp32_add_sub_wrap` | Every pair from a table of special values, random operands, and zero-sign rules, in all rounding modes, against the host FPU (RMM derived from RNE using an exact TwoSum to find ties). | `./doit.sh tests/fp32_add_sub_wrap_tb.cpp` |
| `fp32_mul_wrap_tb.cpp` | `fp32_mul_wrap` | Special-value pairs, random operands and sign/invalid cases. The exact product fits in a double, which the reference rounds itself; flags come from the model. | `./doit.sh tests/fp32_mul_wrap_tb.cpp` |
| `fp32_div_wrap_tb.cpp` | `fp32_div_wrap` | Special-value pairs, random operands, divide by zero and invalid, plus timing: `busy`/`done` behaviour, operands latched at start, and `hold`. The reference divides in integers with a remain remainder and rounds itself. | `./doit.sh tests/fp32_div_wrap_tb.cpp` |
| `fp32_sqrt_wrap_tb.cpp` | `fp32_sqrt_wrap` | Special values, random operands, negative inputs, and timing. Integer square-root reference. | `./doit.sh tests/fp32_sqrt_wrap_tb.cpp` |
| `fp32_fma_wrap_tb.cpp` | `fp32_fma_wrap` | Every triple from a special-value table, random operands, worked examples and timing, for all four fused operations. The reference adds the exact product and addend in 128-bit integers, then rounds once. | `./doit.sh tests/fp32_fma_wrap_tb.cpp` |
| `fp32_cvt_s_w_wrap_tb.cpp` | `fp32_cvt_s_w_wrap` | Powers of two, small values, random values and examples, signed and unsigned, all rounding modes. | `./doit.sh tests/fp32_cvt_s_w_wrap_tb.cpp` |
| `fp32_cvt_w_s_wrap_tb.cpp` | `fp32_cvt_w_s_wrap` | Floats near the integer range limits, random floats, special values and examples, checking saturation, NV and NX. | `./doit.sh tests/fp32_cvt_w_s_wrap_tb.cpp` |

All the FP unit tests compute flags in their own model rather than reading them from the host, because Arm (Apple Silicon) detect tininess before rounding while RISC-V (and x86) detect it after, so `UF` would otherwise differ between laptops.

### Generators, programs and data files

| File | Purpose |
|------|---------|
| `gen/gen_arith_data.cpp` | Writes `arith_data.mem` for `top-arith_tb.cpp`: `gen_arith_data <out> <seed> <pairs>`. Built and run automatically by the testbench. |
| `gen/gen_rv32f_vectors.cpp` | Writes `rv32f_vectors.mem` for `top-rv32f_tb.cpp` (per vector: op, frm, a, b, c, expected result, expected fflags). Must be built with `-frounding-math -ffp-contract=off`; the testbench does this itself. |
| `asm/arith.s`, `asm/rv32f.s`, `asm/zicsr.s`, `asm/zba.s`, `asm/atomic.S`, `asm/gen_rv32i_non_arith.s` | Programs for the CPU tests above. |
| `asm/f1_rand.S`, `asm/f1_norand.S`, `asm/5_pdf.s`| Demo programs: F1 lights with and without the random delay, PDF histogram |
|`asm/program.S` |used by `memory_tb.cpp` for fetch testing|
| `asm/1_addi_bne.s` ... | Early small programs from the single-cycle stage. |
| `pdfs/*.mem` | Data for the sine and PDF demos. |

### Photos and videos for Vbuddy tests

#### F1:

<video width="640" controls>
  <source src="statements/pics/F1.mp4" type="video/mp4">
</video>

#### PDFs

Gaussian, CYCLE = 5:

![Gaussian](statements/pics/gaussian_CYCLE5.jpeg)

Noisy, CYCLE = 5:

![Noisy](statements/pics/noisy_CYCLE5.jpeg)

Triangle, CYCLE = 1:

![Triangle](statements/pics/triangle_CYCLE1.jpeg)

# Team AI Usage Declaration

This declaration summarizes how generative AI tools (Claude, ChatGPT, Codex, and Google Gemini) were utilized across the RISC-V processor project, categorized by team member and functional area. The AI usage of each commit is declared in the commit message. `update_AI.sh` greps all the use of AI in commit messages and updates `AI_usage.txt`.

---

## Martin

**Tools Used:** Claude

**Testbenches & Verification (RV32I, RV32M, RV32F, ALU, BPU, Sine Wave Generator):**
- Used Claude to write assembly generation C++ file for arithmetic/non-arithmetic instructions. All the testbenches for RV32F floating-point modules (`add_sub`, `pack`, multiplication, iterative division, iterative square root, integer-to-FP32, FP32-to-integer, FMA) are generated by AI due to time constraint. All AI-generated testbenches were manually proofread and adjusted.
- Consulted Claude on C++ testbench techniques, including `intN_t`/`uintN_t` data types, `static_cast<>` mechanics, usual arithmetic conversions, `snprintf`/`printf` formatting, random number generation, reading internal top-level signals, and Verilator flags (`-Wno-fatal` and public signal comments for `freeze`).
- Received test coverage suggestions from Claude for branch predictor testing, special arithmetic edge cases, and atomic reservation hold signals.
- Used Claude to parse compiler/Verilator error messages and generate a `.vcd` waveform naming convention.

**RTL Design, Cache Hierarchy & Memory:**
- Consulted Claude on architectural decisions, including L1d vs. L1i arbitration priority for L2 access, cache-to-main-memory capacity ratios, and simulated L2 miss latency values.
- Used Claude to understand combinational loops, identify a false combinational loop in `cache_L1d.sv`, and resolve it.
- Checked SystemVerilog synthesizability and syntax rules with Claude (for-loops in combinational logic, indexed part-select `[Starting_Bit +/- : No_Bits_selected]`, `enum` syntax, multi-module file rules, and module instantiation shortcuts).
- Received suggestions from Claude on ALU opcode bit-concatenation encoding.

**Specifications, Concepts & Repository Management:**
* Used Claude to locate specific details and clarify definitions within the RISC-V floating-point specifications, and to understand coroutine concepts.
* Used Claude to write script updates for organizing modules into subfolders and learned Git commands to restore a file to a prior commit state.

---

## Xichao

**Pipelining & Datapath Architecture:**
- Used Codex to run Verilator lint checks and compare CPU simulation traces after grouping the single-cycle datapath into pipeline stages (`fetch`, `decode`, `execute`, `memory`, `writeback`).
- Consulted ChatGPT on the feasibility and design direction for generic pipeline registers, researched potential edge cases in branching logic, and reviewed lecture materials on pipelining concepts.
- Used AI to debug decode/execute pipeline register code and run scratch testbenches for reset, stall, and flush behavior (manually reviewed).

**Memory & Cache Verification:**
- Discussed testing strategies for the set-associative cache hierarchy with ChatGPT and used it to clarify the team's existing cache implementation.
- Used AI to debug memory test code and convert `program.hex` bytes into little-endian words.

---

## Rupert

**Assembly & Verification (`csr`, `zba`, `ALU`, `F1`):**
- Used AI to assist in writing assembly code for CSR and Zba verification.
- Used AI to learn how to write GoogleTest (`gtest`) verification suites and convert `.s` assembly files to `.hex` format (`asm2hex`).

**Cache Design & Troubleshooting:**
- Used AI to understand design considerations for data caches, the `$clog2` system function, and task requirements.
- Used AI for general troubleshooting, reading error messages, and checking RTL/verification files for mistakes.

---

## Sonia Long

**Atomic Extension & Control Flow:**
- AI was used during learning concepts, debugging, and learning ways of testing.