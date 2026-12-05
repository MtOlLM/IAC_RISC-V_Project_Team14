// run from tb/: SEED=123 PAIRS=4567 ./doit.sh tests/top-arith_tb.cpp
#include "testbench.h"
#include "Vdut___024root.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

using u32 = uint32_t;
using s32 = int32_t;

static const char *DATA_FILE = "arith_data.mem";
static const int RESULTS_PER_PAIR = 36;
static const int MAX_IDLE_CYCLES = 1000; // cycles allowed between two writes to a0
static const int MAX_REPORTED = 20;      // mismatches printed in full

unsigned int ticks = 0;

static std::vector<u32> load_mem_words(const std::string &path)
{
    std::vector<u32> words;
    std::ifstream f(path);
    std::string line;
    while (std::getline(f, line))
    {
        unsigned b0, b1, b2, b3;
        if (sscanf(line.c_str(), "%x %x %x %x", &b0, &b1, &b2, &b3) == 4)
            words.push_back(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24));
    }
    return words;
}

class ArithTestbench : public Testbench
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

// Same order as arith.s
static const char *OP_NAME[RESULTS_PER_PAIR] = {
    "add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
    "mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu",
    "addi", "addi", "slli", "slli", "slti", "slti", "sltiu", "sltiu", "xori", "xori",
    "srli", "srli", "srai", "srai", "ori", "ori", "andi", "andi"};

// Immediates of the I-type results 18-35, as sign-extended by the CPU
static const s32 I_IMM[18] = {2047, -2048, 1, 31, -1, 2047, -1, 1, -1, 0x555,
                              1, 31, 1, 31, -2048, 0x0F0, -256, 2047};

// Reference model: fills r[0..35] with what arith.s should write to a0 for (a, b).
static void reference(u32 a, u32 b, u32 r[RESULTS_PER_PAIR])
{
    const s32 sa = static_cast<s32>(a);
    const s32 sb = static_cast<s32>(b);
    const u32 sh = b & 31;
    const bool zero = (b == 0);
    const bool overflow = (a == 0x80000000u) && (b == 0xFFFFFFFFu);

    // R-type
    r[0] = a + b;
    r[1] = a - b;
    r[2] = a << sh;
    r[3] = sa < sb;
    r[4] = a < b;
    r[5] = a ^ b;
    r[6] = a >> sh;
    r[7] = static_cast<u32>(sa >> sh);
    r[8] = a | b;
    r[9] = a & b;

    // M extension
    r[10] = static_cast<u32>(int64_t(sa) * int64_t(sb));
    r[11] = static_cast<u32>(uint64_t(int64_t(sa) * int64_t(sb)) >> 32);
    r[12] = static_cast<u32>(uint64_t(int64_t(sa) * int64_t(uint64_t(b))) >> 32);
    r[13] = static_cast<u32>((uint64_t(a) * uint64_t(b)) >> 32);
    r[14] = zero ? 0xFFFFFFFFu : overflow ? 0x80000000u : static_cast<u32>(sa / sb);
    r[15] = zero ? 0xFFFFFFFFu : a / b;
    r[16] = zero ? a : overflow ? 0u : static_cast<u32>(sa % sb);
    r[17] = zero ? a : a % b;

    // I-type: the immediate is sign-extended, shifts use its low 5 bits
    for (int i = 0; i < 18; i++)
    {
        const s32 imm = I_IMM[i];
        const u32 uimm = static_cast<u32>(imm);
        u32 v = 0;
        switch (i / 2)
        {
        case 0: v = a + uimm; break;                              // addi
        case 1: v = a << (uimm & 31); break;                      // slli
        case 2: v = sa < imm; break;                              // slti
        case 3: v = a < uimm; break;                              // sltiu
        case 4: v = a ^ uimm; break;                              // xori
        case 5: v = a >> (uimm & 31); break;                      // srli
        case 6: v = static_cast<u32>(sa >> (uimm & 31)); break;   // srai
        case 7: v = a | uimm; break;                              // ori
        case 8: v = a & uimm; break;                              // andi
        }
        r[18 + i] = v;
    }
}

TEST_F(ArithTestbench, RandomOperands)
{
    const std::vector<u32> words = load_mem_words(DATA_FILE);
    const u32 n = words[0];

    u32 pair = 0;   // pair being checked
    int k = 0;      // result within the pair
    u32 a = 0, b = 0;
    u32 expected[RESULTS_PER_PAIR];
    int idle = 0;       // cycles since the last write to a0
    int mismatches = 0;

    while (pair < n)
    {
        if (k == 0)
        {
            a = words[1 + 2 * pair];
            b = words[2 + 2 * pair];
            reference(a, b, expected);
        }

        runSimulation(1);
        const auto *root = top->rootp;
        // a frozen W stage holds its write
        if (!(root->top__DOT__reg_writeW && root->top__DOT__validW && root->top__DOT__rdW == 10 && !root->top__DOT__freeze))
        {
            if (++idle > MAX_IDLE_CYCLES)
                FAIL() << "no write to a0 for " << MAX_IDLE_CYCLES << " cycles, waiting for pair "
                       << pair << " " << OP_NAME[k] << ": the CPU hung or left the loop";
            continue;
        }
        idle = 0;

        const u32 got = top->a0;
        if (got != expected[k])
        {
            if (mismatches < MAX_REPORTED)
            {
                char buf[200];
                if (k < 18)
                    snprintf(buf, sizeof buf, "pair %u: %s a=0x%08x b=0x%08x expected 0x%08x got 0x%08x",
                             pair, OP_NAME[k], a, b, expected[k], got);
                else
                    snprintf(buf, sizeof buf, "pair %u: %s a=0x%08x imm=%d expected 0x%08x got 0x%08x",
                             pair, OP_NAME[k], a, I_IMM[k - 18], expected[k], got);
                FAIL() << buf;
            }
            mismatches++;
        }

        if (++k == RESULTS_PER_PAIR)
        {
            k = 0;
            pair++;
        }
    }

    printf("checked %u pairs (%u results) in %u cycles, %d mismatches\n",
           n, n * RESULTS_PER_PAIR, ticks, mismatches);
    if (mismatches > MAX_REPORTED)
        FAIL() << (mismatches - MAX_REPORTED) << " more mismatches not shown";
}

int main(int argc, char **argv)
{
    const char *seed = getenv("SEED") ? getenv("SEED") : "123456";
    const char *pairs = getenv("PAIRS") ? getenv("PAIRS") : "1024";
    std::string gen = std::string("g++ -o gen_arith_data gen/gen_arith_data.cpp && ./gen_arith_data ") +
                      DATA_FILE + " " + seed + " " + pairs + " && rm -f gen_arith_data";
    system(gen.c_str());
    system("./compile.sh asm/arith.s");

    testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
