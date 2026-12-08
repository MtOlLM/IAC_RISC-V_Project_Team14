#include "testbench.h"
#include <cstdlib>
#include <string>

unsigned int ticks = 0;

static const unsigned MAX_CYCLES = 50000; // the caches add miss penalties
static const uint32_t PASS_VALUE = 255;

// Same order as the tests in zicsr.s
static const char *NAMES[] = {
    "csrw then csrr reads the value back",
    "csrrw returns the old value and stores the new one",
    "csrrs sets bits",
    "csrrc clears bits",
    "immediate forms csrrwi / csrrsi / csrrci",
    "an unimplemented CSR reads 0 and ignores writes",
    "mcycle increases",
    "minstret counts 4 instructions",
    "writing minstret",
    "forwarding into a CSR instruction, csrw then csrr back to back",
    "forwarding out of a CSR instruction",
    "load-use stall feeding a CSR write",
    "a CSR write in a taken branch's shadow is squashed",
    "loop starting with a CSR write",
};
static const uint32_t NUM_TESTS = sizeof(NAMES) / sizeof(NAMES[0]);

class ZicsrTestbench : public Testbench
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

TEST_F(ZicsrTestbench, CsrInstructions)
{
    for (unsigned cycle = 0; cycle < MAX_CYCLES && top->a0 != PASS_VALUE; cycle++)
        runSimulation(1);

    uint32_t a0 = top->a0;
    if (a0 == PASS_VALUE)
        SUCCEED();
    else if (a0 >= 1 && a0 <= NUM_TESTS)
        FAIL() << "zicsr.s stopped in test " << a0 << ": " << NAMES[a0 - 1];
    else
        FAIL() << "zicsr.s did not finish, a0 = " << a0;
}

int main(int argc, char **argv)
{
    system("./compile.sh asm/zicsr.s");
    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
