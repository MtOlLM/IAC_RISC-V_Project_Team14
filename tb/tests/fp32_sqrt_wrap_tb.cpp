// Unit test of rtl/fpu/fp32_sqrt.sv (fsqrt.s, iterative), through fp32_sqrt_wrap.sv
// (unpack -> sqrt -> pack, as in fpu.sv).
// The reference works in integers: x = m * 2^e with e even, q = isqrt(m << 28) with a sticky
// remainder, then rounds it to float itself in all 5 modes (same model as the divider test).
// Each square root drives start like an fsqrt waiting in E: high until the result is taken.
// Expected NaN results are the canonical NaN 0x7FC00000.
// run from tb/: ./doit.sh tests/fp32_sqrt_wrap_tb.cpp
#include "base_testbench.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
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

// significand and exponent of a finite non-zero float, significand in [2^23, 2^24)
static void split(uint32_t x, uint64_t &m, int &e)
{
    uint32_t ex = (x >> 23) & 0xFF;
    m = x & 0x7FFFFF;
    e = ex ? (int)ex - 150 : -149;
    if (ex)
        m |= 1u << 23;
    while (m < (1u << 23))
    {
        m <<= 1;
        e--;
    }
}

static uint64_t isqrt(uint64_t r)
{
    uint64_t q = (uint64_t)sqrtl((long double)r);
    while (q * q > r)
        q--;
    while ((q + 1) * (q + 1) <= r)
        q++;
    return q;
}

static Result reference(uint32_t a, int rm)
{
    bool sign = a >> 31;
    uint32_t mag = a & 0x7FFFFFFF;
    bool nan = mag > 0x7F800000, snan = nan && !(a & 0x00400000);
    if (nan)
        return {0x7FC00000u, snan ? NV : 0};
    if (mag == 0)
        return {a, 0}; // sqrt(+-0) = +-0
    if (sign)
        return {0x7FC00000u, NV}; // negative, also -inf
    if (mag == 0x7F800000)
        return {a, 0};

    uint64_t m;
    int e;
    split(a, m, e);
    if (e & 1)
    {
        m <<= 1;
        e--;
    }
    uint64_t r = m << 28, q = isqrt(r);
    return round_pack(false, q, (e - 28) / 2, q * q != r, rm);
}

class Fp32SqrtTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override {}

    void tick()
    {
        top->clk = 0;
        top->eval();
        top->clk = 1;
        top->eval();
        ticks++;
    }

    void SetUp() override
    {
        BaseTestbench::SetUp();
        top->rst = 1;
        tick();
        top->rst = 0;
        tick();
    }

    int busy_cycles = 0; // cycles busy was high in the last run

    // one fsqrt in E: start stays high until done; returns the result in the done cycle
    Result run(uint32_t a, int rm)
    {
        top->a = a;
        top->rm = rm;
        top->start = 1;
        top->hold = 0;
        top->eval();
        busy_cycles = 0;
        while (top->busy && busy_cycles < 100)
        {
            busy_cycles++;
            tick();
            top->a = 0xFFA00000; // forwarding may change the operand, the unit latched it
            top->eval();
        }
        Result r = {top->result, top->fflags};
        EXPECT_TRUE(top->done);
        tick(); // the instruction leaves E
        top->start = 0;
        top->eval();
        return r;
    }

    long bad = 0;
    void check(uint32_t a, int rm)
    {
        Result got = run(a, rm);
        Result want = reference(a, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << "sqrt 0x" << a << " rm " << rm << ": got 0x" << got.bits << " flags 0x"
                          << got.flags << ", want 0x" << want.bits << " flags 0x" << want.flags;
    }
};

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, // +-0, +-inf
    0x7FC00000, 0xFFC00001, 0x7F800001, 0xFFA00000, // quiet and signalling NaNs
    0x00000001, 0x80000001, 0x00000002, 0x007FFFFF, 0x807FFFFF, // subnormals
    0x00800000, 0x80800000, 0x00800001, 0x7F7FFFFF, 0xFF7FFFFF, // min normal, max
    0x3F800000, 0xBF800000, 0x40000000, 0x40800000, 0x41100000, 0x3E800000, // 1, 2, 4, 9, 0.25
    0x3F800001, 0x3F7FFFFF, 0x407FFFFF, 0x40490FDB};

TEST_F(Fp32SqrtTestbench, SpecialValues)
{
    for (uint32_t a : SPECIALS)
        for (int rm = 0; rm < 5; rm++)
            check(a, rm);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32SqrtTestbench, RandomOperands)
{
    std::mt19937 gen(13);
    for (int k = 0; k < 1000000; k++)
    {
        uint32_t a = gen() & 0x7FFFFFFF;
        switch (k % 4)
        {
        case 0: break;                                         // any positive
        case 1: a &= 0x007FFFFF; break;                        // subnormal
        case 2: a = (a & 0x007FFFFF) | ((126 + gen() % 4) << 23); break; // around 1, both parities
        default:                                               // perfect squares: exact
        {
            float s = (float)(gen() % 4096 + 1);
            s = s * s * ldexpf(1.0f, (int)(gen() % 64) - 32);
            memcpy(&a, &s, 4);
            break;
        }
        }
        check(a, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

// the cases the spec spells out
TEST_F(Fp32SqrtTestbench, SignsAndInvalid)
{
    EXPECT_EQ(run(0x80000000, RNE).bits, 0x80000000u); // sqrt(-0) = -0
    EXPECT_EQ(run(0x80000000, RNE).flags, 0);
    EXPECT_EQ(run(0xBF800000, RNE).bits, 0x7FC00000u); // sqrt(-1) = NaN
    EXPECT_EQ(run(0xBF800000, RNE).flags, NV);         // ... invalid
    EXPECT_EQ(run(0xFF800000, RNE).flags, NV);         // sqrt(-inf) invalid
    EXPECT_EQ(run(0xFFC00000, RNE).flags, 0);          // negative qNaN: no flags
    EXPECT_EQ(run(0x7F800000, RNE).bits, 0x7F800000u); // sqrt(inf) = inf
    EXPECT_EQ(run(0x41100000, RNE).bits, 0x40400000u); // sqrt(9) = 3, exact
    EXPECT_EQ(run(0x41100000, RNE).flags, 0);
    EXPECT_EQ(run(0x40000000, RNE).bits, 0x3FB504F3u); // sqrt(2)
    EXPECT_EQ(run(0x40000000, RUP).bits, 0x3FB504F4u); // ... rounded up
}

// busy/done handshake
TEST_F(Fp32SqrtTestbench, Timing)
{
    EXPECT_FALSE(top->busy);
    run(0x40000000, RNE);
    EXPECT_EQ(busy_cycles, 27); // start cycle + 26 steps
    run(0xBF800000, RNE);
    EXPECT_EQ(busy_cycles, 1); // special operand: no steps
    EXPECT_FALSE(top->busy);

    // back to back: start never drops between two fsqrts
    top->a = 0x41800000; // sqrt(16) = 4
    top->rm = RNE;
    top->start = 1;
    top->hold = 0;
    top->eval();
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x40800000u);
    top->a = 0x42C80000; // sqrt(100) = 10, next fsqrt enters E on this edge
    tick();
    EXPECT_TRUE(top->busy);
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x41200000u);

    // hold (cache freeze) keeps the result in the done cycle
    for (int i = 0; i < 5; i++)
    {
        top->hold = 1;
        tick();
        EXPECT_TRUE(top->done);
        EXPECT_FALSE(top->busy);
        EXPECT_EQ(top->result, 0x41200000u);
    }
    top->hold = 0;
    top->start = 0;
    tick();
    EXPECT_FALSE(top->done);
}
