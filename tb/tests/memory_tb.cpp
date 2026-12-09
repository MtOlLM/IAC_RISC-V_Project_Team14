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
        // top->rst = 1;
        // runSimulation(1);
        // top->rst = 0;
    }

    int cycles = 0;
    uint32_t tmp;
};

TEST_F(MemoryTestbench, StoreThenLoadTest)
{
    // store something and see if we get it back
}

TEST_F(MemoryTestbench, SubWordStoresAndLoadsTest)
{
    // sb and sh then check lb/lbu/lh/lhu sign extend properly
    uint32_t addr = 0x300;
}

TEST_F(MemoryTestbench, SecondAccessHitsTest)
{
    // first load should miss, second one shoud hit
    int first = 0, second = 0;
    // std::cout << "first: " << first << " second: " << second << std::endl;
}

TEST_F(MemoryTestbench, DirtyLineSurvivesEvictionTest)
{
    // store, kick the line out of the cache, then load it again
    // TODO how many loads does it take to evict from L2??
}

TEST_F(MemoryTestbench, FetchInstructionTest)
{
    // fetch from 0xBFC00000 and check against program.hex
}

TEST_F(MemoryTestbench,MisalignedFlaggedTest)
{
    // misaligned lw or fetch shuold set the misaligned flag
}

int main(int argc, char **argv)
{
    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
