# RISC-V 32IMAF
**Team 14, ELEC50010 Instruction Architectures and Compilers**
**Project:** pipelined RV32IMAF processor with branch prediction, a two-level cache hierarchy, Zicsr and Zba

#### Team members: Martin, Rupert, Sonia, Xichao

---

This is our joint statement for this group project

### Individual Statements

| Name   | CID      | Statement                                  |
|--------|----------|--------------------------------------------|
| Martin | 02654816 | [Martin's Statement](statements/Martin.md) |
| Rupert | 02675126 | [Rupert's Statement](statements/Rupert.md) |
| Sonia  |          | [Sonia's Statement](statements/Sonia.md)   |
| Xichao |          | [Xichao's Statement](statements/Xichao.md) |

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
   - [Tools you need](#tools-you-need)
   - [How the scripts work](#how-the-scripts-work)
   - [Testbench reference](#testbench-reference)
   - [Generators, programs and data files](#generators-programs-and-data-files)
   - [Adding a new test](#adding-a-new-test)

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
  asm2hex.sh              converts every .s in a folder to .hex (old single-cycle flow)
  tests/                  all testbenches (*.cpp) and the shared headers
  gen/                    host-side generators for random/reference test data
  asm/                    test programs
  pdfs/, sine.mem         data for the demo programs
  vcds/                   waveforms written by the testbenches
reference_pdfs/           RISC-V spec, privileged spec, reference card, IEEE 754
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

**Valid bits** Every pipeline register carries a `valid` bit. A flush or stall bubble clears `valid`. Anything with a side effect (register write, memory write, CSR write, predictor update, `minstret`) is ANDed with the stage's `valid`, so a bubble can never change architectural state even if its other fields hold stale values.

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

Complex predictors need a lot of memory and other hardware but the improvement in accuracy is little. The loss of a misprediction in a five-stage pipelining is only 2-3 cycles and it is not worth it. So we settled on bimodal predictor at the end. Every entry only needs two bits so the momory cost is faily cheap, that's why we chose 256 entries so statistically every branch instrucition is very likely to get an unique entry.

#### `branch_predictor/ras.sv`
16-entry return address stack, implemented as a circular buffer so an overflow silently overwrites the oldest entry instead of breaking. 

`ptr` points at the next free slot. Supports speculative push, pop, and push+pop (which overwrites the top, for coroutines) from F, and a repair port from E that restores the pointer and replays the resolving instruction's operation. Repair has priority over a wrong-path operation in the same cycle.

The call and return convention is from the spec:
![Call and return conventions](statements/pics/call_return_convention.png)

RAS does not need that many entries compared with the other two. The RAS will only overflow and overwrite the oldest value when the chain of nested calls is longer than the size of the stack. We choose a stack pointer of 4 bits which gives 16 entries.

---
