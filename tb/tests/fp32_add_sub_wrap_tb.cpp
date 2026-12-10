// Unit test of rtl/fpu/fp32_add_sub.sv (fadd.s / fsub.s), through fp32_add_sub_wrap.sv
// (unpack -> add_sub -> pack, as in fpu.sv), against the host FPU.
// RNE/RTZ/RDN/RUP and the flags come from the host. RMM, which C has no mode for, is derived
// from the RNE result: the two differ only on an exact tie, found with an error-free TwoSum.
// Expected NaN results are the canonical NaN 0x7FC00000.
// run from tb/: ./doit.sh tests/fp32_add_sub_wrap_tb.cpp
#include "base_testbench.h"
#include <cfenv>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>

#pragma STDC FENV_ACCESS ON

unsigned int ticks = 0;

enum { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
enum { NX = 1, UF = 2, OF = 4, DZ = 8, NV = 16 };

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

static Result host_add(uint32_t a, uint32_t b, bool sub, int rm)
{
    static const int MODES[4] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};
    fesetround(MODES[rm]);
    feclearexcept(FE_ALL_EXCEPT);
    volatile float x = u2f(a), y = u2f(b);
    volatile float r = sub ? x - y : x + y;
    int e = fetestexcept(FE_ALL_EXCEPT);
    fesetround(FE_TONEAREST);
    uint32_t bits = std::isnan(r) ? 0x7FC00000u : f2u(r);
    return {bits, ((e & FE_INVALID) ? NV : 0) | ((e & FE_OVERFLOW) ? OF : 0) |
                      ((e & FE_UNDERFLOW) ? UF : 0) | ((e & FE_INEXACT) ? NX : 0)};
}

static Result reference(uint32_t a, uint32_t b, bool sub, int rm)
{
    if (rm != RMM)
        return host_add(a, b, sub, rm);
    Result r = host_add(a, b, sub, RNE);
    float x = u2f(a), y = sub ? -u2f(b) : u2f(b), s = u2f(r.bits);
    if (!(r.flags & NX) || !std::isfinite(s))
        return r; // exact, NaN, or overflow (which goes to inf in both modes)
    // TwoSum: x + y = s + err exactly (RNE, no overflow)
    volatile float vs = s, bb = vs - x;
    volatile float err = (x - (vs - bb)) + (y - bb);
    float away = nextafterf(s, s > 0 ? INFINITY : -INFINITY);
    float half = fabsf(away - s) / 2; // half an ulp at s, exact
    bool tie = fabsf(err) == half;
    bool rounded_toward_zero = (err > 0) == (s > 0); // the exact sum is further from zero than s
    if (tie && rounded_toward_zero)
        r.bits = f2u(away); // ties away from zero
    if (std::isinf(u2f(r.bits)))
        r.flags |= OF;
    return r;
}

class Fp32AddSubTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override {}

    Result run(uint32_t a, uint32_t b, bool sub, int rm)
    {
        top->a = a;
        top->b = b;
        top->sub = sub;
        top->rm = rm;
        top->eval();
        return {top->result, top->fflags};
    }

    long bad = 0;
    void check(uint32_t a, uint32_t b, bool sub, int rm)
    {
        Result got = run(a, b, sub, rm);
        Result want = reference(a, b, sub, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << "0x" << a << (sub ? " - 0x" : " + 0x") << b << " rm " << rm
                          << ": got 0x" << got.bits << " flags 0x" << got.flags << ", want 0x" << want.bits
                          << " flags 0x" << want.flags;
    }
};

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, // +-0, +-inf
    0x7FC00000, 0xFFC00001, 0x7F800001, 0xFFA00000, // quiet and signalling NaNs
    0x00000001, 0x80000001, 0x007FFFFF, 0x807FFFFF, // smallest / largest subnormal
    0x00800000, 0x80800000, 0x00800001, 0x7F7FFFFF, 0xFF7FFFFF, 0x7F7FFFFE, // min normal, max
    0x3F800000, 0xBF800000, 0x3F800001, 0x33800000, 0x34000000, 0x4B800000, 0x40490FDB};

TEST_F(Fp32AddSubTestbench, SpecialValuesEveryPair)
{
    for (uint32_t a : SPECIALS)
        for (uint32_t b : SPECIALS)
            for (int sub = 0; sub < 2; sub++)
                for (int rm = 0; rm < 5; rm++)
                    check(a, b, sub, rm);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32AddSubTestbench, RandomOperands)
{
    std::mt19937 gen(11);
    for (int k = 0; k < 3000000; k++)
    {
        uint32_t a = gen(), b;
        switch (k % 6)
        {
        case 0: b = gen(); break;                                               // anything
        case 1: b = (a & 0xFF800000) | (gen() & 0x807FFFFF); break;             // same exponent
        case 2: b = a ^ 0x80000000 ^ (gen() & 0xFF); break;                     // near cancellation
        case 3: b = a + ((gen() % 64) << 23) - (32u << 23); break;              // close exponents
        case 4: a &= 0x80FFFFFF; b = gen() & 0x80FFFFFF; break;                 // subnormal / tiny range
        default: b = (gen() & 0x807FFFFF) | ((gen() % 0x30) << 23); break;      // huge exponent gaps
        }
        check(a, b, gen() & 1, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

// exact-zero sign rules and x + 0, spelled out
TEST_F(Fp32AddSubTestbench, ZeroSigns)
{
    EXPECT_EQ(run(0x3F800000, 0x3F800000, true, RNE).bits, 0x00000000u); // 1 - 1 = +0
    EXPECT_EQ(run(0x3F800000, 0x3F800000, true, RDN).bits, 0x80000000u); // ... -0 when rounding down
    EXPECT_EQ(run(0x80000000, 0x80000000, false, RNE).bits, 0x80000000u); // -0 + -0 = -0
    EXPECT_EQ(run(0x00000000, 0x80000000, false, RUP).bits, 0x00000000u); // +0 + -0 = +0
    EXPECT_EQ(run(0x00000000, 0x80000000, false, RDN).bits, 0x80000000u); // ... -0 when rounding down
    EXPECT_EQ(run(0x00000001, 0x00000000, true, RNE).bits, 0x00000001u); // subnormal - 0, exact
    EXPECT_EQ(run(0x7F800000, 0x7F800000, true, RNE).flags, NV);        // inf - inf
}
