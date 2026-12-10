// Unit test of rtl/fpu/fp32_fma.sv (fmadd / fmsub / fnmsub / fnmadd), through fp32_fma_wrap.sv
// (unpack x3 -> mul -> fma -> pack, as in fpu.sv).
// The reference is exact: a*b = ma*mb * 2^(ea+eb) and c = mc * 2^ec are added in 128-bit
// integers (or, when the exponents are too far apart, the smaller term becomes a sticky bit),
// then rounded to float with the same model as the divider test, so the flags follow RISC-V
// (tininess after rounding) on any host.
// Each operation drives start like a fused instruction waiting in E: high until the result is taken.
// run from tb/: ./doit.sh tests/fp32_fma_wrap_tb.cpp
#include "base_testbench.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>

unsigned int ticks = 0;

enum { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
enum { NX = 1, UF = 2, OF = 4, DZ = 8, NV = 16 };
enum { FMADD = 0, FMSUB = 1, FNMSUB = 2, FNMADD = 3 };

struct Result
{
    uint32_t bits;
    int flags;
};

static float u2f(uint32_t u)
{
    float f;
    memcpy(&f, &u, 4);
    return f;
}
static uint32_t f2u(float f)
{
    uint32_t u;
    memcpy(&u, &f, 4);
    return u;
}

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

static bool is_nan(uint32_t x) { return (x & 0x7FFFFFFF) > 0x7F800000; }
static bool is_snan(uint32_t x) { return is_nan(x) && !(x & 0x00400000); }
static bool is_inf(uint32_t x) { return (x & 0x7FFFFFFF) == 0x7F800000; }
static bool is_zero(uint32_t x) { return (x & 0x7FFFFFFF) == 0; }

static Result reference(uint32_t a, uint32_t b, uint32_t c, int opc, int rm)
{
    bool sp = ((a ^ b) >> 31) ^ (opc >> 1); // sign of the (negated) product
    bool sc = (c >> 31) ^ (opc & 1);       // sign of the (negated) addend
    bool snan = is_snan(a) || is_snan(b) || is_snan(c);
    bool inf_zero = (is_inf(a) && is_zero(b)) || (is_zero(a) && is_inf(b));
    if (inf_zero) // invalid even when c is a quiet NaN
        return {0x7FC00000u, NV};
    if (is_nan(a) || is_nan(b) || is_nan(c))
        return {0x7FC00000u, snan ? NV : 0};
    bool p_inf = is_inf(a) || is_inf(b);
    if (p_inf && is_inf(c) && sp != sc)
        return {0x7FC00000u, NV}; // inf - inf
    if (p_inf)
        return {(sp ? 0x80000000u : 0) | 0x7F800000u, 0};
    if (is_inf(c))
        return {(sc ? 0x80000000u : 0) | 0x7F800000u, 0};

    bool p_zero = is_zero(a) || is_zero(b);
    if (p_zero && is_zero(c))
        return {(sp == sc ? sp : rm == RDN) ? 0x80000000u : 0u, 0};
    if (p_zero)
        return {(c & 0x7FFFFFFF) | (sc ? 0x80000000u : 0), 0}; // exact

    // product: m1 * 2^e1, leading one at bit 46 or 47
    uint64_t ma, mb, mc;
    int ea, eb, ec;
    split(a, ma, ea);
    split(b, mb, eb);
    uint64_t m1 = ma * mb;
    int e1 = ea + eb;
    if (is_zero(c))
        return round_pack(sp, m1, e1, false, rm);
    split(c, mc, ec);
    uint64_t m2 = mc << 24; // same scale as the product
    int e2 = ec - 24;

    // order by exponent: (s_hi, m_hi, e_hi) has the larger exponent
    bool s_hi = sp, s_lo = sc;
    uint64_t m_hi = m1, m_lo = m2;
    int e_hi = e1, e_lo = e2;
    if (e2 > e1)
    {
        std::swap(s_hi, s_lo);
        std::swap(m_hi, m_lo);
        std::swap(e_hi, e_lo);
    }
    int gap = e_hi - e_lo;
    if (gap > 70)
    {
        // the small term is below 2^(e_lo + 48) <= 2^(e_hi - 22), far below half an ulp of the big one:
        // big +- (something in (0, 2^(e_hi - 4)))
        uint64_t m = (m_hi << 4) - (s_hi != s_lo ? 1 : 0);
        return round_pack(s_hi, m, e_hi - 4, true, rm);
    }
    __int128 v = (__int128)m_hi << gap;
    if (s_hi)
        v = -v;
    v += s_lo ? -(__int128)m_lo : (__int128)m_lo;
    if (v == 0) // exact cancellation
        return {rm == RDN ? 0x80000000u : 0u, 0};
    bool s = v < 0;
    unsigned __int128 mag = s ? -(unsigned __int128)v : (unsigned __int128)v;
    int e = e_lo, k = 0;
    while ((mag >> k) >= ((unsigned __int128)1 << 62))
        k++;
    bool sticky = k && (mag & (((unsigned __int128)1 << k) - 1));
    return round_pack(s, (uint64_t)(mag >> k), e + k, sticky, rm);
}

class Fp32FmaTestbench : public BaseTestbench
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

    // one fused instruction in E: start stays high until done; returns the result in the done cycle
    Result run(uint32_t a, uint32_t b, uint32_t c, int opc, int rm)
    {
        top->a = a;
        top->b = b;
        top->c = c;
        top->fused_opc = opc;
        top->rm = rm;
        top->start = 1;
        top->hold = 0;
        top->eval();
        busy_cycles = 0;
        while (top->busy && busy_cycles < 10)
        {
            busy_cycles++;
            tick();
            top->a = 0x7FC00000; // forwarding may change the operands, the unit latched them
            top->b = 0x00000000;
            top->c = 0xFF800000;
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
    void check(uint32_t a, uint32_t b, uint32_t c, int opc, int rm)
    {
        Result got = run(a, b, c, opc, rm);
        Result want = reference(a, b, c, opc, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << "opc " << opc << " 0x" << a << " * 0x" << b << " + 0x" << c << " rm "
                          << rm << ": got 0x" << got.bits << " flags 0x" << got.flags << ", want 0x" << want.bits
                          << " flags 0x" << want.flags;
    }
};

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, // +-0, +-inf
    0x7FC00000, 0x7F800001, 0xFFA00000,             // quiet and signalling NaNs
    0x00000001, 0x807FFFFF, 0x00800000, 0x80800001, // subnormals, min normal
    0x7F7FFFFF, 0xFF7FFFFE, 0x3F800000, 0xBF800000, // max, +-1
    0x3F800001, 0x3FFFFFFF, 0x33800000, 0x1F800000, 0x5F800000};

TEST_F(Fp32FmaTestbench, SpecialValuesEveryTriple)
{
    std::mt19937 gen(29);
    for (uint32_t a : SPECIALS)
        for (uint32_t b : SPECIALS)
            for (uint32_t c : SPECIALS)
                for (int opc = 0; opc < 4; opc++)
                    check(a, b, c, opc, gen() % 5);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32FmaTestbench, RandomOperands)
{
    std::mt19937 gen(31);
    auto with_exp = [&](uint32_t x, int e) { return (x & 0x807FFFFF) | ((uint32_t)std::clamp(e, 0, 254) << 23); };
    for (int k = 0; k < 1500000; k++)
    {
        uint32_t a = gen(), b = gen(), c = gen();
        int ea = (a >> 23) & 0xFF, eb = (b >> 23) & 0xFF;
        int ep = ea + eb - 127; // exponent of the product, roughly
        switch (k % 8)
        {
        case 0: break; // anything
        case 1: // exact cancellation: a*b fits in a float, c = -(a*b), or one ulp off
        {
            a = with_exp(a & 0xFFFFF000, 100 + gen() % 54);
            b = with_exp(b & 0xFFFFF000, 100 + gen() % 54);
            float p = u2f(a) * u2f(b);
            c = f2u(-p) + (gen() % 3) - 1;
            break;
        }
        case 2: // heavy cancellation: c is -(a*b) rounded, give or take a few ulps
        {
            a = with_exp(a, 100 + gen() % 54);
            b = with_exp(b, 100 + gen() % 54);
            float p = u2f(a) * u2f(b);
            c = (f2u(-p) + (gen() % 9) - 4) ^ ((gen() % 4 == 0) ? 0x80000000u : 0);
            break;
        }
        case 3: // short products sliding under a bigger c, the sticky is the only bit below
                // the half bit: a and b have 1-4 significant bits, c a few
            a = with_exp(a & 0x80700000, 100 + gen() % 54);
            b = with_exp(b & 0x80700000, 100 + gen() % 54);
            c = with_exp(c & 0x807F0000, ep + 2 + (int)(gen() % 40));
            break;
        case 4: c = with_exp(c, ep - 20 - (int)(gen() % 60)); break;     // c tiny, into sticky
        case 5: c = with_exp(c, ep + 20 + (int)(gen() % 60)); break;     // c huge, product into sticky
        case 6:                                                          // subnormal results
            a = with_exp(a, 30 + gen() % 40);
            b = with_exp(b, 127 - 30 - (int)(gen() % 30) - ((a >> 23) & 0xFF) + 30);
            c = (gen() % 2) ? (c & 0x807FFFFF) : with_exp(c, gen() % 3);
            break;
        default: // product near overflow
            a = with_exp(a, 190 + gen() % 64);
            b = with_exp(b, 127 + 254 - ((a >> 23) & 0xFF) - (int)(gen() % 3));
            break;
        }
        if (is_nan(a) || is_nan(b) || is_nan(c)) // keep the random cases finite
            continue;
        check(a, b, c, gen() % 4, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

// the cases the spec spells out
TEST_F(Fp32FmaTestbench, Examples)
{
    EXPECT_EQ(run(0x7F800000, 0x00000000, 0x7FC00000, FMADD, RNE).flags, NV); // inf * 0 + qNaN: invalid
    EXPECT_EQ(run(0x7F800000, 0x3F800000, 0xFF800000, FMADD, RNE).flags, NV); // inf - inf
    EXPECT_EQ(run(0x7F800000, 0x3F800000, 0xFF800000, FMSUB, RNE).bits, 0x7F800000u); // inf - (-inf)
    EXPECT_EQ(run(0x3F800000, 0x3F800000, 0x3F800000, FNMADD, RNE).bits, 0xC0000000u); // -(1*1) - 1 = -2
    EXPECT_EQ(run(0x3F800000, 0x3F800000, 0x3F800000, FNMSUB, RNE).bits, 0x00000000u); // -(1*1) + 1 = +0
    EXPECT_EQ(run(0x3F800000, 0x3F800000, 0x3F800000, FNMSUB, RDN).bits, 0x80000000u); // ... -0 rounding down
    EXPECT_EQ(run(0x00000000, 0x3F800000, 0x80000000, FMADD, RNE).bits, 0x00000000u);  // +0 + -0 = +0
    EXPECT_EQ(run(0x80000000, 0x3F800000, 0x80000000, FMADD, RNE).bits, 0x80000000u);  // -0 + -0 = -0
    // single rounding: (1 + 2^-23)^2 - 1 = 2^-22 + 2^-46 exactly, a tie between 2^-22 and the next float;
    // a rounded product (1 + 2^-22) would have lost the 2^-46
    EXPECT_EQ(run(0x3F800001, 0x3F800001, 0xBF800000, FMADD, RNE).bits, 0x34800000u); // tie to even
    EXPECT_EQ(run(0x3F800001, 0x3F800001, 0xBF800000, FMADD, RMM).bits, 0x34800001u); // tie away
    EXPECT_EQ(run(0x3F800001, 0x3F800001, 0xBF800000, FMADD, RMM).flags, NX);
    EXPECT_EQ(run(0x7F800000, 0x7FC00000, 0xFF800000, FMADD, RNE).flags, 0);          // inf * qNaN - inf: no NV
}

// busy/done handshake
TEST_F(Fp32FmaTestbench, Timing)
{
    EXPECT_FALSE(top->busy);
    run(0x40000000, 0x40400000, 0x3F800000, FMADD, RNE);
    EXPECT_EQ(busy_cycles, 1); // product latched in the start cycle

    // back to back: start never drops
    top->a = 0x40000000; // 2 * 3 + 1 = 7
    top->b = 0x40400000;
    top->c = 0x3F800000;
    top->fused_opc = FMADD;
    top->rm = RNE;
    top->start = 1;
    top->hold = 0;
    top->eval();
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x40E00000u);
    top->fused_opc = FMSUB; // 2 * 3 - 1 = 5, next one enters E on this edge
    tick();
    EXPECT_TRUE(top->busy);
    while (top->busy)
        tick();
    EXPECT_EQ(top->result, 0x40A00000u);

    // hold (cache freeze) keeps the result in the done cycle
    for (int i = 0; i < 5; i++)
    {
        top->hold = 1;
        tick();
        EXPECT_TRUE(top->done);
        EXPECT_FALSE(top->busy);
        EXPECT_EQ(top->result, 0x40A00000u);
    }
    top->hold = 0;
    top->start = 0;
    tick();
    EXPECT_FALSE(top->done);
}
