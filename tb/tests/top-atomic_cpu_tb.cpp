#include "testbench.h"

unsigned int ticks = 0;

class AtomicCpuTestbench : public Testbench
{
protected:
    void initializeInputs() override
    {
        top->clk = 0;
        top->rst = 1;
        runSimulation(2);
        top->rst = 0;
    }
};

TEST_F(AtomicCpuTestbench, AtomicProgram)
{
    // the caches add miss penalties
    const unsigned MAX_CYCLES = 50000;
    
    for (unsigned cycle = 0; cycle < MAX_CYCLES && top->a0 != 1; cycle++)
    {
        runSimulation(1);
        ASSERT_NE(top->a0, 0xffffffffu) << "Assembly check failed";
    }
    ASSERT_EQ(top->a0, 1u) << "Program did not finish";

    // The last atomic is misaligned: it raises l1d_misaligned and execution continues
    bool flagged = false;
    for (unsigned i = 0; i < 200; i++)
    {
        runSimulation(1);
        if (top->l1d_misaligned)
            flagged = true;
        EXPECT_EQ(top->a0, 1u);
    }
    EXPECT_TRUE(flagged) << "Misalignment did not raise l1d_misaligned";
}
