// Unit test of rtl/fpu/fp32_div.sv (fdiv.s, iterative), through fp32_div_wrap.sv
// (unpack -> div -> pack, as in fpu.sv).
// Each division drives start like an fdiv waiting in E: high until the result is taken.
// It checks the result, the busy/done timing, that the operands are latched, and hold.
// A quotient is not exact in any host type, so the reference works in integers:
// q = (ma << 40) / mb with a sticky remainder, then rounds it to float itself in all 5 modes.
// Flags come from the model, not the host, because Arm hosts (Apple Silicon) detect tininess
// before rounding and RISC-V detects it after (UF = tiny after rounding && inexact).
// Expected NaN results are the canonical NaN 0x7FC00000.
// run from tb/: ./doit.sh tests/fp32_div_wrap_tb.cpp
#include "base_testbench.h"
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

static Result reference(uint32_t a, uint32_t b, int rm)
{
    bool sa = a >> 31, sb = b >> 31, s = sa ^ sb;
    uint32_t ma_ = a & 0x7FFFFFFF, mb_ = b & 0x7FFFFFFF;
    bool nan_a = ma_ > 0x7F800000, nan_b = mb_ > 0x7F800000;
    bool snan = (nan_a && !(a & 0x00400000)) || (nan_b && !(b & 0x00400000));
    bool inf_a = ma_ == 0x7F800000, inf_b = mb_ == 0x7F800000;
    bool zero_a = ma_ == 0, zero_b = mb_ == 0;
    uint32_t sign = s ? 0x80000000u : 0;
    if (nan_a || nan_b)
        return {0x7FC00000u, snan ? NV : 0};
    if ((zero_a && zero_b) || (inf_a && inf_b))
        return {0x7FC00000u, NV};
    if (inf_a)
        return {sign | 0x7F800000u, 0};
    if (zero_b)
        return {sign | 0x7F800000u, DZ}; // finite non-zero / 0
    if (zero_a || inf_b)
        return {sign, 0};

    uint64_t ma, mb;
    int ea, eb;
    split(a, ma, ea);
    split(b, mb, eb);
    uint64_t num = ma << 40;
    return round_pack(s, num / mb, ea - eb - 40, (num % mb) != 0, rm);
}

class Fp32DivTestbench : public BaseTestbench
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

    // one fdiv in E: start stays high until done; returns the result in the done cycle
    Result run(uint32_t a, uint32_t b, int rm)
    {
        top->a = a;
        top->b = b;
        top->rm = rm;
        top->start = 1;
        top->hold = 0;
        top->eval();
        busy_cycles = 0;
        while (top->busy && busy_cycles < 100)
        {
            busy_cycles++;
            tick();
            top->a = 0x7FC00000; // forwarding may change the operands, the divider latched them
            top->b = 0x00000000;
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
    void check(uint32_t a, uint32_t b, int rm)
    {
        Result got = run(a, b, rm);
        Result want = reference(a, b, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << "0x" << a << " / 0x" << b << " rm " << rm << ": got 0x" << got.bits
                          << " flags 0x" << got.flags << ", want 0x" << want.bits << " flags 0x" << want.flags;
    }
};

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, // +-0, +-inf
    0x7FC00000, 0xFFC00001, 0x7F800001, 0xFFA00000, // quiet and signalling NaNs
    0x00000001, 0x80000001, 0x007FFFFF, 0x807FFFFF, // smallest / largest subnormal
    0x00800000, 0x80800000, 0x00800001, 0x7F7FFFFF, 0xFF7FFFFF, 0x7F7FFFFE, // min normal, max
    0x3F800000, 0xBF800000, 0x3F800001, 0x3F7FFFFF, 0x3FFFFFFF, 0x40400000, 0x40A00000,
    0x33800000, 0x4B000000, 0x1F800000, 0x5F800000, 0x40490FDB, 0x3F000000};

TEST_F(Fp32DivTestbench, SpecialValuesEveryPair)
{
    for (uint32_t a : SPECIALS)
        for (uint32_t b : SPECIALS)
            for (int rm = 0; rm < 5; rm++)
                check(a, b, rm);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32DivTestbench, RandomOperands)
{
    std::mt19937 gen(5);
    for (int k = 0; k < 1000000; k++)
    {
        uint32_t a = gen(), b = gen();
        uint32_t ea = (a >> 23) & 0xFF;
        switch (k % 6)
        {
        case 0: break;                                                             // anything
        case 1: b = (b & 0x807FFFFF) | (((ea + 128 - gen() % 3) & 0xFF) << 23); break; // overflow edge
        case 2: b = (b & 0x807FFFFF) | (((ea + 126 + gen() % 26) & 0xFF) << 23); break; // subnormal range
        case 3: a &= 0x807FFFFF; break;                                            // subnormal / anything
        case 4: b = (b & 0x80000000) | (((ea + gen() % 3) & 0xFF) << 23); break;   // power of 2: exact
        default:                                                                   // small integers: exact
                                                                                   // ... or ties
        {
            float x = (float)(gen() % 4096 + 1), y = (float)(gen() % 64 + 1);
            memcpy(&a, &x, 4);
            memcpy(&b, &y, 4);
            break;
        }
        }
        check(a, b, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

// the cases the spec spells out
TEST_F(Fp32DivTestbench, DivideByZeroAndInvalid)
{
    EXPECT_EQ(run(0x3F800000, 0x80000000, RNE).bits, 0xFF800000u); // 1 / -0 = -inf
    EXPECT_EQ(run(0x3F800000, 0x80000000, RNE).flags, DZ);         // ... divide by zero
    EXPECT_EQ(run(0x7F800000, 0x00000000, RNE).flags, 0);          // inf / 0 = inf, no DZ
    EXPECT_EQ(run(0x00000000, 0x00000000, RNE).flags, NV);         // 0 / 0 invalid, no DZ
    EXPECT_EQ(run(0x7F800000, 0xFF800000, RNE).bits, 0x7FC00000u); // inf / -inf = NaN
    EXPECT_EQ(run(0x7FC00000, 0x00000000, RNE).flags, 0);          // qNaN / 0: no flags
    EXPECT_EQ(run(0x3F800000, 0x7F800000, RNE).bits, 0x00000000u); // 1 / inf = +0
    EXPECT_EQ(run(0x3F800000, 0x40400000, RNE).bits, 0x3EAAAAABu); // 1 / 3
    EXPECT_EQ(run(0x3F800000, 0x40400000, RTZ).bits, 0x3EAAAAAAu); // ... truncated
}

// busy/done handshake
TEST_F(Fp32DivTestbench, Timing)
{
    EXPECT_FALSE(top->busy);
    run(0x3F800000, 0x40400000, RNE);
    EXPECT_EQ(busy_cycles, 27); // start cycle + 26 steps
    run(0x3F800000, 0x00000000, RNE);
    EXPECT_EQ(busy_cycles, 1); // special operand: no steps
    EXPECT_FALSE(top->busy);    // idle again after the instruction left

    // back to back: start never drops between two fdivs
    top->a = 0x40E00000; // 7 / 2
    top->b = 0x40000000;
    top->rm = RNE;
    top->start = 1;
    top->hold = 0;
    top->eval();
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x40600000u);
    top->a = 0x41100000; // 9 / 4, next fdiv enters E on this edge
    top->b = 0x40800000;
    tick();
    EXPECT_TRUE(top->busy); // starts again at once
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x40100000u);

    // hold (cache freeze) keeps the result in the done cycle
    for (int i = 0; i < 5; i++)
    {
        top->hold = 1;
        tick();
        EXPECT_TRUE(top->done);
        EXPECT_FALSE(top->busy);
        EXPECT_EQ(top->result, 0x40100000u);
    }
    top->hold = 0;
    top->start = 0;
    tick();
    EXPECT_FALSE(top->done);
}
