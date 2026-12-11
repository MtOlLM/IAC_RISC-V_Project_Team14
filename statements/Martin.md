# Personal Statement: Martin

**Team 14, ELEC50010 Instruction Architectures and Compilers**
**Project:** pipelined RV32IMAF processor with branch prediction, a two-level cache hierarchy, Zicsr and Zba

---

## 1. Overview of my role

I acted as the integrator for the project. As well as designing several units myself, I merged the team's branches and kept the main design building and passing tests as it grew from a basic single-cycle RV32I core into a five-stage pipelined RV32IMAF_Zba processor.

My main design contributions, in the order I made them:

1. ROM, control unit and sign extension in lab4
1. From lab4 straight to full RV32I, RAM, complete ALU and control unit
1. M extension ALU and control unit
1. The branch prediction unit (BTB, BHT, RAS) and its integration into the pipeline
1. The hazard unit, and the integration of the pipeline with the BPU and the M extension
1. The L1i/L1d/L2 memory hierarchy and the pipeline freeze on a cache miss
1. The single-precision floating-point (F) extension

My main testing contributions:

1. The f1 assembly with peudo random number generator based on Sonia's hard-coded delay version
1. Testbench of displaying sine wave on Vbuddy with full RV32I
1. Testbench for M extension ALU
1. Testbench for branch predictor
1. Testbench for all the arithmetic instructions in RV32IM
1. Testbench for all non-arithmetic instructions in RV32I
1. Testbench for all floating point instructions in F extension
1. The test case generator for RV32IM arithmetic instructions and floating point instructions

Other contributions:

1. Fixing syntax and logic issues in my teammates' modules during the testing and integration
1. Proposing the general direction for the project and assigning tasks to my teammates.
1. Suggesting writing AI usage in the commit message and writing a short script to grep all of them.
1. Giving suggestions to my teammates' design and workflow, though not always good suggestions


Section 4 describes how I used AI tools for each of these. And the design decisions are in the joint statement to avoid repetition.

---


## 2. Contributions by area
 
### 2.1 Single-cycle RV32I core
- Designed the control unit, later restructured with enums and localparams for readability.
- Designed the sign extension unit and later extended to all five immediate formats.
- Completed the ALU with the full set of arithmetic and logical operations.
- Added `jal`/`jalr` support to the program counter and sized ROM and RAM to the memory map.
- Adapted Rupert's memory control unit to use byte write enables.
- Testing: verified the basic `verify.cpp` and the sine-wave program.
 
### 2.2 M extension
- Added multiply, divide and remainder to the ALU, including the RISC-V special cases for division by zero and signed overflow, and extended the control unit.
- Testing: wrote a C++ reference model and a randomised RV32IM ALU testbench.
 
### 2.3 Branch prediction unit
- Designed a set-associative branch target buffer (BTB) that replaces the older way on a conflict.
- Designed a bimodal branch history table (BHT).
- Designed a return address stack (RAS) that supports coroutines.
- Testing: wrote a 15-case BPU testbench covering cold prediction, learning, way replacement, nested calls, coroutines and RAS repair after a wrong-path return. Also wrote unit tests for the misprediction and type units, these two units were integrated into the branch unit.
 
### 2.4 Hazard unit and pipeline integration
- Designed the hazard unit for forwarding, load-use stalls and flushes.
- Replaced the generic pipeline register with four explicit stage registers. I suggested the generic pipeline registers to Xichao and he implemented them. But it ended up being messy so I switched back to his first design with four separate register modules.
- Integrated the BPU into the pipeline:
  - branch resolution moved into the Execute stage
  - a PC recovery path for mispredictions
  - a separate adder for branch target
  - bit 0 of `jalr` targets cleared, as the spec requires
- Made the register file synthesisable by resetting it on the falling edge of clk. This aligned with the timing of a normal regfile write.
 
### 2.5 Verification
- Restructured CPU-level testing into two parts: random tests for arithmetic and directed tests for everything else.
- Random arithmetic: a seeded generator produces random operand pairs plus deliberate edge cases. An assembly program runs every R, M and I-type arithmetic instruction on each pair, and the testbench compares the results with a C++ model.
- Directed tests: a self-checking program for the non-arithmetic RV32I instructions reports pass or fail to the testbench through `a0`.
 
### 2.6 Memory hierarchy
- Designed a hierarchy of separate L1 instruction and data caches, a shared L2 and a main memory with configurable latency, so that an L2 miss has a real cost.
- Adapted Rupert's data cache into the L1d, with load sign extension and byte selection moved into the cache, which made the MCU unnecessary.
- Designed the L1 controller, which manages L1 requests for the L2 and gives priority to L1d because it holds the older instruction.
- Chose the cache parameters:
  - both L1 caches 2-way, for faster combinational hits
  - larger blocks in L1i, because instruction fetch has stronger spatial locality
  - capacities scaled to the size of the main memory so cache can not store the whole program without overwriting old blocks.
- Integrated the hierarchy with a global pipeline freeze on any L1 miss. Every pipeline register got a stall input, and the freeze also gates flushes and branch-predictor updates.
- Testing: confirmed that the arithmetic and directed CPU tests still pass, with the testbench ignoring cycles where the pipeline is frozen.
 
### 2.7 Atomic extension integration
- Integrated Sonia's atomic unit into the pipelined, cached CPU: atomic and `funct5` signals carried through the pipeline, and `rs1` passed through the ALU as the address to save a Memory-stage mux.
- Added two AMO instructions that are in the specification but missing from the reference card and Sonia's implementation.
- Added a hold signal so that a cache miss does not clear the reservation, and made misaligned accesses raise a flag instead of halting the CPU.
 
### 2.8 Zicsr and Zba port
- Ported Rupert's Zicsr and Zba work, written before the caches existed, onto the cached pipeline.
- Gated CSR writes and the retire counter with the cache-miss freeze.
 
### 2.9 Single-precision floating point (RV32F)
- Pipeline support:
  - a floating-point register file with a third read port for fused multiply-add
  - control-unit decoding for the F instructions
  - integer/float tagging of register addresses in the hazard unit, so forwarding never mixes `x` and `f` registers
  - a third forwarding path and a load-use stall for `rs3`
- FPU architecture: every arithmetic unit shares one set of unpack modules and one rounding and packing module.
- Wrote the unpack module and the pack module, which handles all five rounding modes, subnormals and exception flags following IEEE 754.
- Wrote the add_sub module and mul module.
- Chose iterative (one bit per cycle) divide and square root, and built FMA on the existing multiplier with a parameterised adder to save area.
- Added a busy signal that stalls the front of the pipeline during multi-cycle operations, so that a multi-cycle FP operation enters the Memory stage only once.
- Added the `fflags`, `frm` and `fcsr` registers to Rupert's CSR framework.
- Units in the final FPU: add/subtract, multiply, divide, square root, integer–float conversions, FMA, compares, min/max and classify.
- Testing: each arithmetic unit is unit-tested through a wrapper against a bit-exact reference model. An RV32F test runs generated test cases on the CPU.
---

## 3. Reflection

The parts of the project I learned most from were the points where subsystems met, not the individual modules. Integrating the BPU exposed two forwarding bugs that had gone unnoticed in the original pipeline. Adding the cache freeze created a combinational loop through the atomic unit, which I only understood by tracing it signal by signal. Each new feature changed what "stall" and "flush" meant elsewhere in the design.

Testing was the other main lesson. The randomised arithmetic test and the directed tests caught errors I would never have found by reading waveforms. For the FPU, a reference model with its own rounding logic was the only practical way to show that results were bit-exact across all rounding modes and special values. The model had to compute rounding and underflow itself, because my Arm machine's floating-point hardware detects underflow before rounding, whereas RISC-V detects it after.

I was glad I had built an fp16 FPU over the summer as my project for learning SystemVerilog. It made me comfortable with floating-point arithmetic and encodings, which is why I could build the whole F extension in a short time, using AI to help with the testbenches. The part I enjoyed most was designing the square-root unit. At first I could not find an off-the-shelf algorithm that suited a hardware implementation, so I worked through the maths and derived an iterative, digit-by-digit algorithm myself. I later discovered that it has existed for a long time, but I still valued the process of exploring the connection between mathematics and digital systems.

If I did the project again, I would set clear deadlines and communicate more proactively with my teammates. I did not want to come across to be too aggresive or pushy at first. But that only dragged the team back, especially when porting the single cycled CPU to the pipelined one. Given more time, I would like to implement deeper pipelining, out-of-order execution and possibly a superscalar design. Our current design has large unpipelined multipliers, and the floating-point divider and square-root unit take more than 20 cycles per result. Out-of-order execution would keep the ALU, memory and FPU busy at the same time instead of stalling behind one long operation, and the number of ALUs, FPUs and load ports could then be scaled to suit the workload. Deeper pipelining would be especially useful for the 32×32 multiplier array. Privilege levels are another missing piece. One of the very first stretch goals was to run xv6 on the CPU; I found a port that only needs RV32IM, but it would require implementing the privileged architecture across several modes. As I was more interested in floating point, I chose to do the F extension instead.

---


## 4. Use of AI

I used Claude throughout the project and recorded its use in the "AI Usage" notes of my commit messages, which `update_AI.sh` collects into `AI_usage.txt`.

The main purposes of using AI were:
- Learning: Explaining unfamiliar concepts, programming syntax and hardware design principles.
- Design assistance: Discussing architectural choices, evaluating approaches and identifying potential logical issues.
- Debugging: Interpreting compiler errors, investigating RTL problems and suggesting fixes.
- Verification: Developing test strategies, identifying corner cases and generating testbenches.
- Code generation: Producing supporting C++, assembly, scripts and testbench code.
- Documentation: Locating and explaining relevant information in technical specifications.

I understood and made all the design decisions and reviewed all AI-generated code. I wrote all the rtls myself and Claude only got involed in debugging and validating my reasoning. I tried to wrote all the testbench myself at the start. But as the instruction set becoming increasingly complex, I spent a lot of time writing C++ and assembly. Due to time constraint, I start letting Claude generate the code when writing the non-arithmetic instruction testbench for RV32I. I provided a series of tests that I thought are necessary. Claude then reviewed the list and added a few more tests. After I confirmed that these tests are worth adding, Claude then generate the code and I proofread them. This workflow continues until the end of the project. So all the floating point testbenches and assemblies are Claude-generated and I only proofread them to make sure all the corner cases matched the spec requirements.

---

Here is a list of all of my AI usage in detail, summarised by Claude from `AI_Usage.txt`, and I made edits based on that:

### A. Code generation
1. Wrote C++ testbenches for floating point modules and RV32F instructions.
1. Generated assembly code for non-arithmetic CPU tests based on my specified testing framework
1. Added additional tests and generated assembly code for CPU verification.
1. Wrote code to parse .mem files into C++ vectors.
1. Suggested code for converting numerical results into hexadecimal strings using std::snprintf().
1. Gemini showed my the C++ code for 32 bit pseudo-random-number generator when I was googling the primitive polynomial for N=32 although I did not ask for it.
8. Wrote modifications to scripts
### B. Debugging and troubleshooting
1. Parsed and explained Verilator compilation and lint error messages.
1. Explained how to access internal signals from a Verilator testbench.
1. Explained why certain signals need to be declared public to prevent Verilator from optimising them away.
1. Identified a false combinational loop in the L1 data cache and suggested a fix.
1. Helped investigate a genuine combinational loop involving the L1 data cache and atomic unit.
1. Suggested maintaining the reservation during a cache miss using a hold signal.
1. Helped debug CPU control-flow and RTL logic.
### C. Design and architectural assistance
1. Discussed arbitration between L1 instruction and data caches when both request access to L2 simultaneously.
1. Suggested cache capacity ratios relative to main memory.
1. Suggested a latency value for the simulated main memory.
1. Discussed the design and testing of a set-associative cache hierarchy.
1. Explained the implementation of the existing cache hierarchy.
1. Suggested an encoding scheme for ALU opcodes to simplify instruction decoding.
1. Discussed potential issues and design considerations for branch prediction.
1. Evaluated the synthesizability of SystemVerilog for loops in combinational logic.
### D. Verification and testing assistance
1. Suggested special input values and corner cases for arithmetic testing.
1. Suggested test cases for the branch predictor.
1. Suggested additional tests for CPU non-arithmetic instructions.
1. Suggested tests involving reservation behaviour during cache stalls.
1. Explained how to test internal CPU signals through the testbench.
1. Helped determine whether an independently developed square-root algorithm was equivalent to an existing method.
### E. Technical explanations and programming guidance
1. Explained SystemVerilog enumeration syntax.
1. Explained SystemVerilog bit-selection syntax, including indexed part-selects.
1. Explained whether multiple modules can be defined in one file and module instantiation rules.
1. Explained C++ integer types such as intN_t and uintN_t.
1. Explained C++ usual arithmetic conversions and their relationship to SystemVerilog arithmetic.
1. Explained the use of static_cast<>.
1. Explained std::snprintf(), printf format specifiers and std::to_string().
1. Explained random number generation in C++.
1. Explained Verilator's -Wno-fatal flag.
1. Explained how to restore a file to its state in a previous Git commit.
1. Explained what a coroutine is and why it is useful.
1. Explained the combinational loops.
1. Explained floating-point specifications and located relevant definitions.