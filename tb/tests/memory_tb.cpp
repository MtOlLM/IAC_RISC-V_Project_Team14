/*
 *  tests for the memory, so L1i and L1d going through to L2 and then main memroy.
 *  exits with 0 if everythings fine
 */

#include "testbench.h"
#include <cstdint>
#include <iostream>

unsigned int ticks = 0;

#define PROG_START 0xBFC00000
const int max_cycles = 500;   // might not be enough 

class MemoryTestbench : public Testbench
{
protected:
    void initializeInputs() override
    {
        top->clk = 0;
        top->rst = 0;
        top->pc = PROG_START;
        top->fetch = 0;
        top->funct3 = 0;
        top->data_addr = 0;
        top->data_in = 0;
        top->load = 0;
        top->w_en = 0;
        top->rst = 1;
        runSimulation(1);
        top->rst = 0;
    }

    int cycles = 0;
    uint32_t tmp;

    // some helper functions
    void waitL1d()
    // wait while the cache is fetching
    {
        cycles = 0;
        while (top->l1d_miss && cycles < max_cycles)
        {
            runSimulation(1);
            cycles++;
        }
    }

    void store(uint32_t addr, uint32_t data, uint8_t w_en)
    {
        top->data_addr = addr;
        top->data_in = data;
        top->w_en = w_en;
        top->load = 0;
        top->eval();

        waitL1d();
        runSimulation(1); // write happens on this edge


        top->w_en = 0;
        top->eval();
    }

    uint32_t load(uint32_t addr, uint8_t funct3)
    {
        top->data_addr = addr;
        top->funct3 = funct3;
        top->load = 1;
        top->eval();
        waitL1d();
        tmp = top->data_out; // hit so data_out is already there
        runSimulation(1);
        top->load = 0;
        top->eval();
        return tmp;
    }

    uint32_t fetch(uint32_t pc)
    {
        top->pc = pc;
        top->fetch = 1;
        top->eval();

        cycles = 0;
        while (top->l1i_miss && cycles < max_cycles)
        {
            runSimulation(1);
            cycles++;
        }
        tmp = top->instr;
        runSimulation(1);
        top->fetch = 0;
        top->eval();
        return tmp;
    }
};

TEST_F(MemoryTestbench, StoreThenLoadTest)
{
    // store something and see if we get it back
    store(0x1000, 0xDEADBEEF, 0b1111);
    EXPECT_EQ(load(0x1000, 2), 0xDEADBEEF);

    // next word in the same block
    store(0x1004, 0x12345678, 0b1111);
    EXPECT_EQ(load(0x1004, 2), 0x12345678);
    EXPECT_EQ(load(0x1000, 2), 0xDEADBEEF); // still there
}

TEST_F(MemoryTestbench, SubWordStoresAndLoadsTest)
{
    // sb and sh then check lb/lbu/lh/lhu sign extend properly
    uint32_t addr = 0x300;

    store(addr, 0x11223344, 0b1111);     // sw
    store(addr + 1, 0xFFFFFFAB, 0b0001); // sb, only AB should go in
    store(addr + 2, 0xFFFF8001, 0b0011); // sh
    // now 0x8001AB44

    EXPECT_EQ(load(addr, 2), 0x8001AB44);     // lw
    EXPECT_EQ(load(addr + 1, 0), 0xFFFFFFAB); // lb
    EXPECT_EQ(load(addr + 1, 4), 0x000000AB); // lbu
    EXPECT_EQ(load(addr + 2, 1), 0xFFFF8001); // lh
    EXPECT_EQ(load(addr + 2, 5), 0x00008001); // lhu
}

TEST_F(MemoryTestbench, SecondAccessHitsTest)
{
    // first load should miss, second one shoud hit
    int first = 0, second = 0;

    load(0x100, 2);
    first = cycles; // how long it was stuck waiting
    load(0x100, 2);
    second = cycles;

    EXPECT_GT(first, 0);  // cold, has to go to main memory
    EXPECT_EQ(second, 0); // should be in L1d now
}

TEST_F(MemoryTestbench, DirtyLineSurvivesEvictionTest)
{
    load(0x40, 2);
    load(0x50, 2);
    int l2_hit = cycles;

    store(0x400, 0xCAFEF00D, 0b1111);

    // same set every 0x200, 16 should be enough
    for (int k = 1; k <= 16; k++)
        load(0x400 + k * 0x200, 2);

    EXPECT_EQ(load(0x400, 2), 0xCAFEF00D);
    EXPECT_GT(cycles, l2_hit); // came from main memory
}

TEST_F(MemoryTestbench, FetchInstructionTest)
{
    // fetch from 0xBFC00000 and check against program.hex

    // the whole program.hex, 4 bytes per instruction
    // little endian 
    uint32_t program[7] = {
        0x10000313, // 13 03 00 10
        0x00000513, // 13 05 00 00
        0x00000593, // 93 05 00 00
        0x0005a503, // 03 a5 05 00
        0x00158593, // 93 85 15 00
        0xfe659ce3, // e3 9c 65 fe
        0xfe0318e3  // e3 18 03 fe
    };

    // go through the program one instruction at a time
    for (int i = 0; i < 7; i++)
    {
        uint32_t pc = PROG_START + i * 4; // each instruction is 4 bytes
        uint32_t instr = fetch(pc);

        EXPECT_EQ(instr, program[i]);
    }
}

TEST_F(MemoryTestbench,MisalignedFlaggedTest)
{
    // misaligned lw or fetch shuold set the misaligned flag
    top->data_addr = 0x101;
    top->funct3 = 2; // lw
    top->load = 1;
    top->eval();
    EXPECT_TRUE(top->l1d_misaligned);
    EXPECT_FALSE(top->l1d_miss); // shouldnt stall

    top->data_addr = 0x102;
    top->funct3 = 1; // lh, this one is fine
    top->eval();
    EXPECT_FALSE(top->l1d_misaligned);

    top->load = 0;
    top->pc = PROG_START + 2;
    top->fetch = 1;
    top->eval();
    EXPECT_TRUE(top->l1i_misaligned);
}

int main(int argc, char **argv)
{
    system("./compile.sh asm/program.S");
    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
