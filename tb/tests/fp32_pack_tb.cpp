// Unit test of rtl/fpu/fp32_pack.sv against a reference model.
// RNE/RTZ/RDN/RUP come from the host FPU; RMM, which C has no mode for, from an integer model.
// UF is worked out here rather than read from the host: RISC-V detects tininess after rounding,
// x86 does too, but Arm (Apple Silicon) detects it before rounding.
// run from tb/: ./doit.sh tests/fp32_pack_tb.cpp
#include "base_testbench.h"
#include <cfenv>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>

#pragma STDC FENV_ACCESS ON

unsigned int ticks = 0;

enum { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
enum { NX = 1, UF = 2, OF = 4 };

struct Result
{
    uint32_t bits;
    int flags;
};

// the value the inputs describe: mant * 2^(exp - 127 - 26)
static long double value(int sign, int exp, uint32_t mant)
{
    long double v = ldexpl(static_cast<long double>(mant), exp - 127 - 26);
    return sign ? -v : v;
}

static Result ref_host(int rm, long double v)
{
    static const int MODES[4] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};
    fesetround(MODES[rm]);
    feclearexcept(FE_ALL_EXCEPT);
    volatile long double in = v;
    volatile float f = static_cast<float>(in);
    int e = fetestexcept(FE_ALL_EXCEPT);
    // tiny after rounding: round to 24 bits with an unbounded exponent (scaled up by 2^64, exactly,
    // so the conversion cannot go subnormal) and see whether the result is still below 2^-126
    volatile long double scaled = ldexpl(v, 64);
    volatile float fs = static_cast<float>(scaled);
    fesetround(FE_TONEAREST);
    bool tiny = fabsl(static_cast<long double>(fs)) < ldexpl(1.0L, -126 + 64);
    bool inexact = e & FE_INEXACT;
    float out = f;
    uint32_t bits;
    memcpy(&bits, &out, 4);
    return {bits, ((e & FE_OVERFLOW) ? OF : 0) | ((tiny && inexact) ? UF : 0) | (inexact ? NX : 0)};
}

// drop the low `drop` bits of m, rounding ties away from zero
static uint64_t round_away(uint64_t m, int drop, bool &inexact)
{
    if (drop >= 63)
    {
        inexact = m != 0;
        return 0;
    }
    uint64_t low = m & ((1ull << drop) - 1);
    inexact = low != 0;
    uint64_t q = m >> drop;
    if (drop > 0 && ((low >> (drop - 1)) & 1))
        q++;
    return q;
}

static Result ref_rmm(int sign, int exp, uint32_t mant)
{
    uint32_t s = static_cast<uint32_t>(sign) << 31;
    if (exp >= 255)
        return {s | 0x7F800000u, OF | NX};
    bool inexact;
    // tininess after rounding: round to 24 bits as if the exponent were unbounded
    uint64_t q = round_away(mant, 3, inexact);
    bool tiny = (exp + static_cast<int>(q >> 24)) < 1;
    if (exp >= 1)
    {
        int e = exp;
        if (q >> 24)
        {
            q >>= 1;
            e++;
        }
        if (e >= 255)
            return {s | 0x7F800000u, OF | NX};
        return {s | (static_cast<uint32_t>(e) << 23) | static_cast<uint32_t>(q & 0x7FFFFF), inexact ? NX : 0};
    }
    // subnormal grid; q = 2^23 encodes the smallest normal number by itself
    q = round_away(mant, 3 + (1 - exp), inexact);
    return {s | static_cast<uint32_t>(q), (inexact ? NX : 0) | ((tiny && inexact) ? UF : 0)};
}

static Result reference(int sign, int exp, uint32_t mant, int rm)
{
    if (exp >= 255 && rm != RMM)
    {
        bool inf = rm == RNE || (rm == RDN && sign) || (rm == RUP && !sign);
        return {(static_cast<uint32_t>(sign) << 31) | (inf ? 0x7F800000u : 0x7F7FFFFFu), OF | NX};
    }
    return rm == RMM ? ref_rmm(sign, exp, mant) : ref_host(rm, value(sign, exp, mant));
}

class Fp32PackTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override
    {
        top->is_zero = 0;
        top->is_inf = 0;
        top->is_nan = 0;
    }

    Result pack(int sign, int exp, uint32_t mant, int rm)
    {
        top->sign = sign;
        top->exp = exp & 0x3FF; // EXP_W = 10, two's complement
        top->frac = (mant >> 1) | (mant & 1); // Martin's 26-bit {sig, G, R|S}
        top->rm = rm;
        top->eval();
        return {top->result, top->fflags};
    }
};

// Every mode and sign, every exponent from deep underflow to overflow, random and edge mantissas
TEST_F(Fp32PackTestbench, AllRoundingModesAgainstReference)
{
    static const uint32_t EDGES[] = {0x4000000, 0x7FFFFFF, 0x7FFFFF8, 0x7FFFFFC, 0x7FFFFF4, 0x4000004,
                                     0x400000C, 0x4000002, 0x4000001, 0x5555555, 0x6AAAAAA};
    std::mt19937_64 gen(7);
    long bad = 0;
    for (int rm = 0; rm < 5; rm++)
        for (int sign = 0; sign < 2; sign++)
            for (int exp = -40; exp <= 260; exp++)
                for (int k = 0; k < 600 + 11; k++)
                {
                    uint32_t mant;
                    if (k < 11)
                        mant = EDGES[k];
                    else
                    {
                        mant = 0x4000000 | (gen() & 0x3FFFFFF);
                        if (k & 1)
                            mant = (mant & ~7u) | (gen() % 8); // every guard/round/sticky pattern
                        if (k % 5 == 0)
                            mant |= 0x3FFFFF8; // all-ones fraction: rounding carries
                    }
                    Result got = pack(sign, exp, mant, rm);
                    Result want = reference(sign, exp, mant, rm);
                    if (got.bits != want.bits || got.flags != want.flags)
                    {
                        if (bad++ < 10)
                            ADD_FAILURE() << "sign " << sign << " exp " << exp << std::hex << " mant 0x" << mant
                                          << " rm " << rm << ": got 0x" << got.bits << " flags " << got.flags
                                          << ", want 0x" << want.bits << " flags " << want.flags;
                    }
                }
    EXPECT_EQ(bad, 0);
}

// Any exactly representable value comes back unchanged with no flags (what fp32_unpack produces)
TEST_F(Fp32PackTestbench, ExactValuesRoundTrip)
{
    std::mt19937 gen(3);
    long bad = 0;
    for (long k = 0; k < 4000000; k++)
    {
        uint32_t x = (k < (1 << 22)) ? static_cast<uint32_t>(k) * 2 + (k & 1) : gen(); // many subnormals too
        uint32_t e = (x >> 23) & 0xFF, f = x & 0x7FFFFF;
        if (e == 255 || (e == 0 && f == 0))
            continue;
        int exp = static_cast<int>(e);
        uint32_t frac = f | 0x800000;
        if (e == 0) // normalise a subnormal the same way fp32_unpack does
        {
            int p = 31 - __builtin_clz(f);
            frac = f << (23 - p);
            exp = p - 22;
        }
        Result got = pack(x >> 31, exp, frac << 3, gen() % 5);
        if (got.bits != x || got.flags != 0)
            if (bad++ < 10)
                ADD_FAILURE() << std::hex << "0x" << x << " came back as 0x" << got.bits << " flags " << got.flags;
    }
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32PackTestbench, SpecialValues)
{
    top->frac = 0x2AAAAAA; // ignored for the specials
    top->exp = 100;
    top->rm = RNE;
    top->sign = 1;
    top->is_nan = 1;
    top->eval();
    EXPECT_EQ(top->result, 0x7FC00000u); // canonical NaN, sign dropped
    top->is_nan = 0;
    top->is_inf = 1;
    top->eval();
    EXPECT_EQ(top->result, 0xFF800000u);
    top->is_inf = 0;
    top->is_zero = 1;
    top->eval();
    EXPECT_EQ(top->result, 0x80000000u);
    EXPECT_EQ(top->fflags, 0);
}
