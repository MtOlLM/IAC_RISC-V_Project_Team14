#include "testbench.h"
#include <cstdlib>

unsigned int ticks = 0;

static const unsigned MAX_CYCLES = 20000;
static const uint32_t EXPECTED_A0 = 390; // 110 + 120 + 140 + (5 << 2)

class ZbaTestbench : public Testbench
{
protected:
    void initializeInputs() override
    {
        top->clk = 1;
        top->rst = 1;
        runSimulation(2);
        top->rst = 0;
    }
};

TEST_F(ZbaTestbench, ShiftAndAdd)
{
    for (unsigned cycle = 0; cycle < MAX_CYCLES && top->a0 != EXPECTED_A0; cycle++)
        runSimulation(1);

    EXPECT_EQ(top->a0, EXPECTED_A0) << "zba.s did not reach a0 = 390";
}

int main(int argc, char **argv)
{
    system("./compile.sh asm/zba.s");
    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
