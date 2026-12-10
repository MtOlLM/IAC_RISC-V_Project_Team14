// End-to-end RV32F test: runs asm/rv32f.s on the whole CPU and checks every write to a0.
// Part 1 of the program is a chain of dependent fp instructions with known results.
// Part 2 runs every vector of rv32f_vectors.mem (main() builds and runs gen/gen_rv32f_vectors.cpp
// first): the testbench copies the inputs into RAM, the program writes result and fflags
// of each vector to a0.
// run from tb/: ./doit.sh tests/top-rv32f_tb.cpp
#include "testbench.h"
#include "Vdut___024root.h"
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>

using u32 = uint32_t;

static const char *VECTOR_FILE = "rv32f_vectors.mem";
static const int MAX_IDLE_CYCLES = 2000; // cycles allowed between two writes to a0
static const int MAX_REPORTED = 20;

static const char *OP_NAME[] = {"fadd.s", "fsub.s", "fmul.s", "fdiv.s", "fsqrt.s", "fmadd.s", "fmsub.s",
                                "fnmsub.s", "fnmadd.s", "fmin.s", "fmax.s", "feq.s", "flt.s", "fle.s",
                                "fclass.s", "fcvt.w.s", "fcvt.wu.s", "fcvt.s.w", "fcvt.s.wu", "fsgnj.s",
                                "fsgnjn.s", "fsgnjx.s", "fmv.x.w", "fmv.w.x"};

// part 1, in program order
static const u32 CHAIN[] = {0x40100000, 0x3FC00000, 0x00000000, 0x40700000, 4, 0x01, 0x3F100000};
static const char *CHAIN_NAME[] = {"fsw right after fdiv", "fsqrt of the fdiv result", "fnmsub = +0",
                                   "fadd", "fcvt.w.s", "fflags after the chain", "fdiv back to back"};

unsigned int ticks = 0;

struct Vector
{
    u32 op, frm, a, b, c, res, flags;
};

class Rv32fTestbench : public Testbench
{
protected:
    void initializeInputs() override
    {
        top->clk = 1;
        top->rst = 1;
        runSimulation(2);
        top->rst = 0;
    }

    // next value written to a0, or false if the CPU stopped writing it
    bool next_a0(u32 &value)
    {
        for (int idle = 0; idle < MAX_IDLE_CYCLES; idle++)
        {
            runSimulation(1);
            const auto *root = top->rootp;
            // integer register a0, a frozen W stage holds its write
            if (root->top__DOT__reg_writeW && root->top__DOT__validW && root->top__DOT__rdW == 10 &&
                !root->top__DOT__rd_dstW && !root->top__DOT__freeze)
            {
                value = top->a0;
                return true;
            }
        }
        return false;
    }
};

TEST_F(Rv32fTestbench, Program)
{
    // load the vectors
    std::vector<Vector> vec;
    std::ifstream f(VECTOR_FILE);
    u32 n = 0;
    f >> std::hex >> n;
    for (u32 i = 0; i < n; i++)
    {
        Vector v;
        f >> std::hex >> v.op >> v.frm >> v.a >> v.b >> v.c >> v.res >> v.flags;
        vec.push_back(v);
    }
    ASSERT_EQ(vec.size(), n) << "could not read " << VECTOR_FILE;

    // copy the inputs into RAM: n, then op, frm, a, b, c per vector
    auto *ram = top->rootp->top__DOT__mem__DOT__main_mem__DOT__data_array.m_storage;
    auto put = [&](u32 addr, u32 w) {
        for (int k = 0; k < 4; k++)
            ram[addr + k] = (w >> (8 * k)) & 0xFF;
    };
    put(0, n);
    for (u32 i = 0; i < n; i++)
    {
        const Vector &v = vec[i];
        u32 base = 4 + 20 * i;
        put(base, v.op);
        put(base + 4, v.frm);
        put(base + 8, v.a);
        put(base + 12, v.b);
        put(base + 16, v.c);
    }

    int mismatches = 0;
    auto check = [&](u32 got, u32 want, const std::string &what) {
        if (got != want && mismatches++ < MAX_REPORTED)
        {
            char buf[64];
            snprintf(buf, sizeof buf, ": expected 0x%08x got 0x%08x", want, got);
            ADD_FAILURE() << what << buf;
        }
    };

    u32 got;
    for (int i = 0; i < 7; i++)
    {
        ASSERT_TRUE(next_a0(got)) << "CPU stopped in part 1, before: " << CHAIN_NAME[i];
        check(got, CHAIN[i], std::string("part 1, ") + CHAIN_NAME[i]);
    }

    for (u32 i = 0; i < n; i++)
    {
        const Vector &v = vec[i];
        char what[128];
        snprintf(what, sizeof what, "vector %u: %s a=0x%08x b=0x%08x c=0x%08x frm=%u", i, OP_NAME[v.op], v.a, v.b,
                 v.c, v.frm);
        ASSERT_TRUE(next_a0(got)) << "CPU stopped at " << what;
        check(got, v.res, std::string(what) + " result");
        ASSERT_TRUE(next_a0(got)) << "CPU stopped at " << what;
        check(got, v.flags, std::string(what) + " fflags");
    }

    ASSERT_TRUE(next_a0(got)) << "CPU stopped before the end";
    EXPECT_EQ(got, 0x600Du);
    printf("checked %u vectors in %u cycles, %d mismatches\n", n, ticks, mismatches);
    if (mismatches > MAX_REPORTED)
        FAIL() << (mismatches - MAX_REPORTED) << " more mismatches not shown";
}

int main(int argc, char **argv)
{
    std::string gen = std::string("g++ -O1 -std=c++17 -frounding-math -ffp-contract=off "
                                  "-o gen_rv32f_vectors gen/gen_rv32f_vectors.cpp && ./gen_rv32f_vectors ") +
                      VECTOR_FILE + " && rm -f gen_rv32f_vectors";
    system(gen.c_str());
    system("./compile.sh asm/rv32f.s");
    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
