// Unit test of rtl/fpu/fp32_cvt_s_w.sv (fcvt.s.w / fcvt.s.wu), through fp32_cvt_s_w_wrap.sv
// (cvt_s_w -> pack, as in fpu.sv).
// The reference rounds |x| to float itself in all 5 modes (same model as the divider test).
// run from tb/: ./doit.sh tests/fp32_cvt_s_w_wrap_tb.cpp
#include "base_testbench.h"
#include <algorithm>
#include <cstdio>
#include <random>

unsigned int ticks = 0;

enum { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
enum { NX = 1, UF = 2, OF = 4, DZ = 8, NV = 16 };

struct Result
{
    uint32_t bits;
    int flags;
};

// round m * 2^e2 (plus a tiny bit more when sticky) to a multiple of 2^lsb
// returns the integer N with value N * 2^lsb, and whether it was inexact
static uint64_t round_at(uint64_t m, int e2, bool sticky, int lsb, bool sign, int rm, bool &inexact)
{
    int k = lsb - e2; // bits dropped
    uint64_t n;
    bool above, equal;
    if (k <= 0)
    {
        n = m << -k;
        inexact = sticky;
        above = false;
        equal = false; // sticky alone is below half an ulp
    }
    else if (k >= 64)
    {
        n = 0;
        inexact = true;
        above = false;
        equal = false; // m < 2^63 <= half
    }
    else
    {
        n = m >> k;
        uint64_t rem = m & ((1ull << k) - 1), half = 1ull << (k - 1);
        inexact = rem || sticky;
        above = rem > half || (rem == half && sticky);
        equal = rem == half && !sticky;
    }
    bool inc = false;
    switch (rm)
    {
    case RNE: inc = above || (equal && (n & 1)); break;
    case RTZ: inc = false; break;
    case RDN: inc = inexact && sign; break;
    case RUP: inc = inexact && !sign; break;
    case RMM: inc = above || equal; break;
    }
    return n + inc;
}

// round sign * m * 2^e2 (+ sticky) to float, RISC-V flags (m != 0, m < 2^62)
static Result round_pack(bool sign, uint64_t m, int e2, bool sticky, int rm)
{
    uint32_t s = sign ? 0x80000000u : 0;
    int msb = 63 - __builtin_clzll(m);
    int E = msb + e2; // value in [2^E, 2^(E+1))
    bool nx_u;
    uint64_t nu = round_at(m, e2, sticky, E - 23, sign, rm, nx_u); // unbounded exponent
    bool overflow = E >= 128 || (E == 127 && nu == (1u << 24));
    if (overflow)
    {
        bool to_inf = rm == RNE || rm == RMM || (rm == RDN && sign) || (rm == RUP && !sign);
        return {s | (to_inf ? 0x7F800000u : 0x7F7FFFFFu), OF | NX};
    }
    bool tiny = E < -126 && !(E == -127 && nu == (1u << 24));
    int lsb = std::max(E - 23, -149);
    bool nx;
    uint64_t n = round_at(m, e2, sticky, lsb, sign, rm, nx);
    uint32_t bits;
    if (lsb == -149)
        bits = (uint32_t)n; // subnormal; n = 2^23 is the smallest normal, same encoding
    else
    {
        if (n == (1u << 24))
        {
            n >>= 1;
            lsb++;
        }
        bits = ((uint32_t)(lsb + 150) << 23) | ((uint32_t)n - (1u << 23));
    }
    return {s | bits, (nx ? NX : 0) | ((tiny && nx) ? UF : 0)};
}

static Result reference(uint32_t x, bool is_unsigned, int rm)
{
    bool sign = !is_unsigned && (x >> 31);
    uint64_t mag = sign ? (uint64_t)(-(int64_t)(int32_t)x) : x;
    if (mag == 0)
        return {0, 0};
    return round_pack(sign, mag, 0, false, rm);
}

class Fp32CvtSWTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override {}

    Result run(uint32_t x, bool is_unsigned, int rm)
    {
        top->x = x;
        top->is_unsigned = is_unsigned;
        top->rm = rm;
        top->eval();
        return {top->result, top->fflags};
    }

    long bad = 0;
    void check(uint32_t x, bool is_unsigned, int rm)
    {
        Result got = run(x, is_unsigned, rm);
        Result want = reference(x, is_unsigned, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << (is_unsigned ? "wu 0x" : "w 0x") << x << " rm " << rm << ": got 0x"
                          << got.bits << " flags 0x" << got.flags << ", want 0x" << want.bits << " flags 0x"
                          << want.flags;
    }
};

// every power of 2 and its neighbours, where the rounding boundaries are
TEST_F(Fp32CvtSWTestbench, PowersOfTwo)
{
    for (int k = 0; k < 32; k++)
        for (int d = -300; d <= 300; d++)
        {
            uint32_t x = (1u << k) + d;
            for (int u = 0; u < 2; u++)
                for (int rm = 0; rm < 5; rm++)
                {
                    check(x, u, rm);
                    check(-x, u, rm);
                }
        }
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32CvtSWTestbench, SmallValues)
{
    for (int x = -70000; x <= 70000; x++) // exact
        for (int u = 0; u < 2; u++)
            check((uint32_t)x, u, x & 3);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32CvtSWTestbench, RandomValues)
{
    std::mt19937 gen(17);
    for (int k = 0; k < 3000000; k++)
    {
        uint32_t x = gen() >> (gen() % 32); // spread over every magnitude
        if (gen() & 1)
            x = -x;
        check(x, gen() & 1, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32CvtSWTestbench, Examples)
{
    EXPECT_EQ(run(0, false, RNE).bits, 0x00000000u);           // +0
    EXPECT_EQ(run(0x80000000, false, RNE).bits, 0xCF000000u);  // -2^31
    EXPECT_EQ(run(0x80000000, true, RNE).bits, 0x4F000000u);   // 2^31 unsigned
    EXPECT_EQ(run(0xFFFFFFFF, false, RNE).bits, 0xBF800000u);  // -1
    EXPECT_EQ(run(0xFFFFFFFF, true, RNE).bits, 0x4F800000u);   // 2^32 - 1 rounds up to 2^32
    EXPECT_EQ(run(0xFFFFFFFF, true, RNE).flags, NX);
    EXPECT_EQ(run(0xFFFFFFFF, true, RTZ).bits, 0x4F7FFFFFu);   // ... truncated
    EXPECT_EQ(run(16777217, false, RNE).bits, 0x4B800000u);    // 2^24 + 1, tie to even
    EXPECT_EQ(run(16777217, false, RMM).bits, 0x4B800001u);    // ... tie away
}
