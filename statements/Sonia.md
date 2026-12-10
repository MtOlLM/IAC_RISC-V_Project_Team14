# Sonia Long 02578808

My main contributions to the RISC-V processor project were the F1 starting-light program and the implementation and testing of the Atomic extension.

# F1 Program

I developed an assembly program that produces a repeating sequence of eight starting lights using the output register a0. I implemented a delay subroutine using JAL and JALR to control the timing of the sequence. Testing the program also helped identify several issues in jump and branch control in the processor.

# Atomic Extension

I implemented the nine atomic instructions according to the reference pdf, including load-reserved (lr.w), store-conditional (sc.w) and seven atomic memory operations. I developed a separate atomic unit to handle arithmetic and logical operations, signed comparisons and reservation tracking. I also modified the existing decoder, memory controller, program counter and top-level module to integrate the extension into the processor.

One of the main challenges was ensuring that atomic memory operations returned the original memory value to the destination register while writing the newly calculated value back to memory. I implemented reservation tracking and invalidation, and also handled invalid and misaligned atomic accesses to prevent unintended register or memory updates.

To verify the implementation, I developed directed C++ unit tests and an assembly-based processor integration test. These covered atomic operations, reservation behaviour and fault handling. All five unit tests and the integration test passed in the last verified test run. I also ran existing processor tests to check that the extension did not interfere with other instructions.

# Reflection

Through this project, I gained a better understanding of processor architecture, instruction decoding, and hardware verification. Especially the hardest part of implementing the atomic extension helped me understand how different units interact with each other and how to test the system.

One area I could improve is my use of Git. I did not commit regularly during the stages of development, and the end I discovered that the changes were committed together, which failed to put version control into use. In future projects, I would maintain a clearer development history and commit changes more frequently.

# AI Declaration

AI was used during learning concepts, debugging, and learning ways of testing.