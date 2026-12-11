# Personal Statement: Xichao

**Team 14, ELEC50010 Instruction Architectures and Compilers**
**Project:** pipelined RV32IMAF processor with branch prediction, a two-level cache hierarchy, Zicsr and Zba


## Overview 

My main job on this project was converting our single-cycle RV32I core into a five-stage pipeline. I made two changes to the single-cycle core first (register file timing and moving the branch decision out of the control unit), then designed the four pipeline registers, restructured top.sv into the five stages and wired everything up. Then we built the hazard unit, branch predictor and caches on top of that skeleton.

For verification, I wrote the register file testbench, fixed our build script so it worked well on macOS, and wrote memory_tb.cpp, which tests the whole memory hierarchy directly. I also got the team meeting regularly once we realised nobody knew what anyone else was doing.

| Area | Files | Key commits |
|---|---|---|
| Register-file timing | `rtl/regfiles/regfile.sv` | [`c5107b2`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/c5107b2) |
| Branch unit | `rtl/branch_unit.sv`, `rtl/control_unit.sv`, `rtl/program_counter.sv` | [`fbac12f`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/fbac12f) |
| Pipeline registers | `rtl/pipeline_regs/*.sv` | [`86239a6`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/86239a6), [`886bdb2`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/886bdb2), [`c76f71c`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/c76f71c), [`2b81f6b`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/2b81f6b) |
| Five-stage datapath | `rtl/top.sv` | [`7fa93be`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/7fa93be), [`44d8254`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/44d8254) |
| Unit tests, build script | `tb/tests/regfile_tb.cpp`, `tb/doit.sh` | [`d6a056b`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/d6a056b) |
| Memory hierarchy test | `tb/tests/memory_tb.cpp`, `tb/asm/program.S` | [`bab4122`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/bab4122), [`88b160d`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/88b160d), [`4c034dd`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/4c034dd), [`0519435`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/0519435) |

---

## 2. Contributions and implementation

### 2.1 Preparing the single-cycle core for pipelining

Pipelining a single cycle design tends to go wrong when a register is written in Writeback while a later instruction reads it in Decode, and control decisions that need values which only exist in a later stage. I modified both while the CPU was still single cycle and easy to test.


#### Register file writes on the falling edge ([`c5107b2`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/c5107b2))

Instruction i is in Writeback in the same cycle that instruction i+3 is in Decode. If i+3 reads the register i is writing and the register file writes on the rising edge, Decode latches the old value. The hazard unit would then need a W→D forwarding path on top of M→E and W→E. Instead I write the register file halfway through the cycle:

```systemverilog
always_ff @(negedge clk)                 // was: posedge clk
    if (WE3 && (AD3 != '0)) register_file[AD3] <= WD3;
```


![Figure 1: falling-edge register-file write timing](pics/negedge_timing.png)

*Figure 1: one cycle of the negedge write. W drives WD3, the falling edge writes x5, Decode reads the new value and D/E latches it on the next rising edge.*

#### Branch decision moved out of the control unit ([`fbac12f`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/fbac12f))

In the single cycle core the control unit took the ALU flags and worked out pc_src itself. In a pipeline that breaks, the control unit decodes in D but the flags come out of the ALU in E, so it would need a path running backwards across the D/E register.

So the control unit now only says what kind of instruction it is (branch, jump, jalr), the ALU only produces flags (branch_ctrl = {eq, 0, lt, ltu}), and a new branch_unit in E decides:

```systemverilog
case (funct3)
    3'b000:  taken =  branch_ctrl[3];  // BEQ
    3'b001:  taken = ~branch_ctrl[3];  // BNE
    3'b100:  taken =  branch_ctrl[1];  // BLT
    3'b101:  taken = ~branch_ctrl[1];  // BGE
    3'b110:  taken =  branch_ctrl[0];  // BLTU
    3'b111:  taken = ~branch_ctrl[0];  // BGEU
    default: taken = 1'b0;
endcase
pc_src = jump | (branch & taken);
```

program_counter.sv got simpler too since it no longer decodes a 2 bit pc_src. Everything that redirects the PC now lives in one module in one stage, which is also where Martin's misprediction check went later.

![Figure 2: branch decision moved out of the control unit](pics/branch_unit.png)

*Figure 2: before and after fbac12f.*

### 2.2 Pipeline registers

I designed the four pipeline registers  ([`86239a6`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/86239a6), [`886bdb2`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/886bdb2) and [`c76f71c`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/c76f71c)).

F/D, D/E, E/M, M/W

Each signal only goes as far as the last stage that uses it, so the ALU controls stop at E and funct3 and mem_write stop at M. I also carried rs1/rs2 into E even though the datapath doesn't need them there, because the hazard unit needs them for forwarding. The stall and flush ports are just the ones L08 needs: a load use stall holds F/D and flushes D/E, and a taken branch flushes both.

All four registers follow similar patterns:

```systemverilog
always_ff @(posedge clk)
    if (rst || clr) begin
        instrD    <= '0;   // opcode 0 -> control unit defaults -> acts as nop
        pcD       <= '0;
        pc_plus4D <= '0;
        validD    <= 1'b0;
    end else if (en) begin
        instrD    <= instrF;
        pcD       <= pcF;
        pc_plus4D <= pc_plus4F;
        validD    <= 1'b1; // a real instruction just entered
    end
```

clr is checked before en, so a flush always wins over a stall.

We later added the branch prediction fields and renamed en/clr to stallD/flushD ([`fa008e5`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/fa008e5), [`111fc49`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/111fc49)).

### 2.3 Converting the datapath to five stages

Step 1 ([`7fa93be`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/7fa93be)) only renamed and reordered. Every signal in top.sv got a stage suffix (instrF, immD, alu_outE...) but each E signal was still driven straight from its D neighbour, so nothing changed functionally. Simulation traces were compared against the previous commit, so any difference would have been a wiring mistake.

Step 2 ([`44d8254`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/44d8254)) swapped those links for the registers:

```systemverilog
branch_unit branch_unit (
    .branch     (branchE & validE),   // a bubble can never redirect the PC
    .jump       (jumpE   & validE),
    .funct3     (funct3E),
    .branch_ctrl(branch_ctrlE),
    .pc_src     (pc_srcE)
);
assign pc_targetE = ((jalrE ? rd1E : pcE) + immE) & ~32'd1;   // one adder for B/JAL/JALR

regfile ... .WE3(reg_writeW & validW) ...   // a bubble can never write a register
```

One adder in E computes every redirect target, with & ~1 clearing the LSB for JALR. The PC and register en/clr were tied off (en = 1, clr = 0) as hooks for the hazard unit, so at this commit the pipeline only worked for hazard free code. 

![Figure 3: five-stage pipeline skeleton](pics/pipeline_skeleton.png)

*Figure 3: the five-stage skeleton, with the four pipeline registers, branch unit, target adder and falling edge write back. The hazard unit was added on top of this later. Chatgpt helped create this*

### 2.4 Unit testbenches and build script

In [`d6a056b`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/d6a056b) I wrote regfile_tb.cpp to test what a register file must do: x0 stays zero, WE3=0 blocks the write, writes only land on the clock edge, the two read ports are independent, a0 mirrors x10, and a random sequence checked against a C++ model. It passes 7/7 on main.

I also fixed tb/doit.sh for mac. It finds Homebrew's GoogleTest, and fix how it cant handle path with space.

### 2.5 Memory hierarchy testbench

Once Martin's hierarchy was in (2 way L1i and L1d, 8 way L2, main memory with 10 cycle latency) the only evidence it worked was that CPU programs still passed. A passing program can still hide a cache bug, so i decided to test it further.

So I wrote memory_tb.cpp ([`bab4122`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/bab4122) to [`0519435`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/0519435)) to drive memory.sv directly. That way I choose the exact addresses, I can count how long l1d_miss stays high to tell an L1 hit, L2 hit and main memory access apart, and a failure points at the hierarchy and not the pipeline. The helpers hold the request while a miss is outstanding, like the pipeline does:

```cpp
void waitL1d() {                       // hold the request while the cache refills
    cycles = 0;
    while (top->l1d_miss && cycles < max_cycles) { runSimulation(1); cycles++; }
}
uint32_t load(uint32_t addr, uint8_t funct3) {
    top->data_addr = addr; top->funct3 = funct3; top->load = 1; top->eval();
    waitL1d();
    tmp = top->data_out;               // only valid once the miss has cleared
    runSimulation(1); top->load = 0; top->eval();
    return tmp;
}
```

The six tests:

- StoreThenLoad: round trip, then a second word in the same block, then re reading the first word.
- SubWordStoresAndLoads: builds 0x8001AB44 from sw, sb and sh, then reads it back with lw, lb/lbu and lh/lhu. Bits 7 and 15 are set so sign and zero extension give different answers.
- SecondAccessHits: a cold load must stall, the same load again must hit in L1d.
- DirtyLineSurvivesEviction: below.
- FetchInstruction: fetches seven instructions from 0xBFC00000 through L1i and checks them against program.hex, which also checks byte order.
- MisalignedFlagged: a misaligned lw must raise l1d_misaligned without stalling, an aligned lh must not, and a fetch at PC + 2 must raise l1i_misaligned.

For DirtyLineSurvivesEviction I worked out the cache geometry first. L1d is 1024 bytes, 2 way, 16 byte blocks, so 32 sets and the set index repeats every 0x200. L2 is 4096 bytes, 8 way, 32 byte blocks, so 16 sets, also every 0x200. The test:

1. Load 0x40 then 0x50, different L1d blocks but the same L2 block, so the second load is an L2 hit. Record that stall time.
2. Store 0xCAFEF00D to 0x400, so that line is dirty.
3. Load 0x400 + k * 0x200 for k = 1 to 16. That's more conflicts than L1d's 2 ways plus L2's 8, so the dirty line has to be written back L1d, then L2, then main memory.
4. Reload 0x400. It must return 0xCAFEF00D and take longer than the L2 hit, which proves it came back from main memory.

All six pass on main. Not covered: L1i and L1d missing in the same cycle, and a long randomised test against a C++ model.

![Figure 4: DirtyLineSurvivesEviction trace on main](pics/memory_eviction_trace.png)

*Figure 4: DirtyLineSurvivesEviction on main (2 time units = 1 cycle). The short miss at ≈160 is the 0x50 L2 hit, l2_we at ≈234 is the dirty line going back to L2, mem_we at ≈564 is it going to main memory, and the reload at the end returns cafef00d.*

### 2.6 Team coordination

In the first week we had no agreed division of work and no standing meeting, and by 19 November most of the single cycle core already existed before modules had been allocated. So there was little structure and needed more group communications.

To make communicating easier a team group chat was created on 12 November (Figure 5a). We used it to delegate tasks and arrange meetings.

In the same week I suggested we all meet up so we can discuss through everything and what to do next. After, we roughly all met up around 2x a week.


![Figure 5a: creating the team group chat, 12 Nov|401](pics/group_chat.png)
*Figure 5a: the team group chat I created on 12 Nov.*

![Figure 5b: arranging the first team meeting, 20 Nov|477](pics/meeting_chat.png)

*Figure 5b: the team chat on 20 Nov, setting up the 3:30 session and the weekend one.*

---

## 3. Key design decisions

**Negedge write instead of a W→D bypass.** A bypass costs a comparator and a mux per read port and keeps everything on one clock edge. The negedge removes the hazard for free in simulation, and it's still in the final CPU for both register files. What I missed was synthesis: reset was still on the rising edge, so the register file was driven from two different edges. Martin fixed that by moving reset to the negedge too ([`b2531f8`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/b2531f8)).

**Branches resolved in E, not D.** Resolving in D cuts the taken branch penalty from 2 bubbles to 1, but needs a comparator in D and forwarding into D, which adds a stall case L08 doesn't cover. In E the flags already exist. The penalty got reduced later by branch prediction instead.

**A valid bit as well as flushing to zero.** Flushing instr to zero already gives a nop, but a zeroed instruction is hard to spot in a waveform and relies on every future side effect defaulting to zero. With valid, a bubble shows up as valid = 0 and every side effect just gets ANDed with its stage's valid. By the end that covered register writes, stores, CSR writes, the retired instruction counter, FP flags, atomics and branch predictor updates.

**Result mux kept in Writeback.** Selecting the result in E or M would carry one value instead of three, saving about 128 flip flops, and would make forwarding simpler. I kept it in W so I could compare the pipelined CPU against the single cycle one during the conversion. With hindsight I'd move it.

![Figure 6: bubbles marked by the valid bit](pics/valid_bit_trace.png)

*Figure 6: the pipelined CPU on main (2 time units = 1 cycle). The long stallD stretches before ≈110 are cache miss freezes. At ≈126 a load use stall puts a bubble in E (validE drops) which flows to M and W, and at ≈136 a mispredicted bne flushes D and E.*

---

## 4. Mistakes I made

- Nobody agreed the pipeline register interface, or the deadline for it.
-  The generic pipe_reg made top.sv hard to read.
- The hazard ports were sized for single cycle memory.
-  I broke my own testbench and didn't notice. After the negedge change regfile_tb still only evaluated the rising edge and started failing, but martin fixed it.


---

## 5. Reflection and what I would do differently

 This project made me really appreciate how much design goes into CPU before you start writing code. In labs we were just told to implement a certain design but for this project we had to make our own decision and make it in such a way that it would work as intended and every small choice, like where a signal stops or which clock edge to use, ended up affecting what everyone else could do later. Pipelining in particular showed me that a design that just worked isn't the same as a good design that's easy to build on.

I got a lot more comfortable writing in System Verilog and I started thinking about how the hardware actually looks, instead of just getting it to compile, and the importance of keeping things readable (so in the future it's easier for the rest of the team to understand). 

I also started to appreciate the importance of writing good tests. In the past I used to feel like that if a program ran the more or less the CPU worked. But the process of writing test bench is to deliberately testing out cases to see if our system breaks, and how important it is to test everything.

Teamwork is another big one. At the start, our poor communication meant that we failed to get everything going or delegate tasks well. It's important to delegate tasks and agree with each other on our plans for the project, rather than having people work at different paces and then try to catch up and contribute.


Other things I'd do differently:

- Agree interfaces before writing RTL, with a freeze input included from the start.
- Take on a bigger self contained piece of RTL earlier, like the hazard unit or a cache level.

---

## 6. Use of AI 

Declared per commit in the messages and gathered in AI_usage.txt. To summarise:

- used it to go through lecture material with me (eg while working on [`c5107b2`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/c5107b2))
- asking it to check design logic I'd already written for mistakes and to run quick scratch tests before I committed to anything (eg exploring whether things were feasible for [`2b81f6b`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/2b81f6b))
- talking through testing strategy with it and debugging code I'd written myself (eg during [`bab4122`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/bab4122), it also converted the program.hex byte tokens into little endian words for me)
- occasionally the VS Code chat thing for syntax questions
- Codex ran the lint and compared simulation traces for the timing neutral refactor ([`7fa93be`](https://github.com/MtOlLM/IAC_RISC-V_Project_Team14/commit/7fa93be))
- used it to check some of my grammar with this report
- had AI generate figures and diagrams

