// Unit test of rtl/fpu/fp32_mul.sv (fmul.s), through fp32_mul_wrap.sv
// (unpack -> mul -> pack, as in fpu.sv).
// The product of two floats is exact in a double (24 + 24 bits), so the reference rounds that
// double to float itself: the host conversion for RNE/RTZ/RDN/RUP, and nearest-neighbour compare
// for RMM. The flags come from the model, not the host, because Arm hosts (Apple Silicon) detect
// tininess before rounding and RISC-V detects it after:
//   NX: rounded != exact,  OF: |exact rounded with unbounded exponent| >= 2^128,
//   UF: NX and |exact rounded with unbounded exponent| < 2^-126.
// Expected NaN results are the canonical NaN 0x7FC00000.
// run from tb/: ./doit.sh tests/fp32_mul_wrap_tb.cpp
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

// round a double to float in any RISC-V rounding mode
static float round_to_float(double x, int rm)
{
    static const int MODES[4] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};
    if (rm != RMM)
    {
        fesetround(MODES[rm]);
        volatile double vx = x;
        volatile float r = (float)vx;
        fesetround(FE_TONEAREST);
        return r;
    }
    float t = round_to_float(x, RTZ);
    if ((double)t == x)
        return t;
    float away = nextafterf(t, x > 0 ? INFINITY : -INFINITY);
    if (std::isinf(away)) // above FLT_MAX: inf from FLT_MAX + half an ulp
        return fabs(x) >= ldexp(1.0, 128) - ldexp(1.0, 103) ? away : t;
    return fabs((double)away - x) <= fabs(x - (double)t) ? away : t; // ties away from zero
}

static Result reference(uint32_t a, uint32_t b, int rm)
{
    float x = u2f(a), y = u2f(b);
    bool snan = (std::isnan(x) && !(a & 0x00400000)) || (std::isnan(y) && !(b & 0x00400000));
    bool inf_zero = (std::isinf(x) && y == 0) || (x == 0 && std::isinf(y));
    if (std::isnan(x) || std::isnan(y) || inf_zero)
        return {0x7FC00000u, (snan || inf_zero) ? NV : 0};
    if (std::isinf(x) || std::isinf(y) || x == 0 || y == 0)
        return {f2u((float)((double)x * (double)y)), 0}; // signed inf or zero, exact

    double p = (double)x * (double)y; // exact
    float r = round_to_float(p, rm);
    int flags = 0;
    if ((double)r != p)
        flags |= NX;
    // unbounded exponent: scale into the normal range, round there, scale back by comparing
    if (fabs(round_to_float(p * 0x1p-64, rm)) >= 0x1p64)
        flags |= OF | NX;
    if ((flags & NX) && fabs(round_to_float(p * 0x1p64, rm)) < 0x1p-62)
        flags |= UF;
    return {f2u(r), flags};
}

class Fp32MulTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override {}

    Result run(uint32_t a, uint32_t b, int rm)
    {
        top->a = a;
        top->b = b;
        top->rm = rm;
        top->eval();
        return {top->result, top->fflags};
    }

    long bad = 0;
    void check(uint32_t a, uint32_t b, int rm)
    {
        Result got = run(a, b, rm);
        Result want = reference(a, b, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << "0x" << a << " * 0x" << b << " rm " << rm << ": got 0x" << got.bits
                          << " flags 0x" << got.flags << ", want 0x" << want.bits << " flags 0x" << want.flags;
    }
};

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, // +-0, +-inf
    0x7FC00000, 0xFFC00001, 0x7F800001, 0xFFA00000, // quiet and signalling NaNs
    0x00000001, 0x80000001, 0x007FFFFF, 0x807FFFFF, // smallest / largest subnormal
    0x00800000, 0x80800000, 0x00800001, 0x7F7FFFFF, 0xFF7FFFFF, 0x7F7FFFFE, // min normal, max
    0x3F800000, 0xBF800000, 0x3F800001, 0x3F7FFFFF, 0x3FFFFFFF, 0x33800000, 0x5F800000,
    0x1F800000, 0x20000000, 0x40490FDB, 0x3F000000};

TEST_F(Fp32MulTestbench, SpecialValuesEveryPair)
{
    for (uint32_t a : SPECIALS)
        for (uint32_t b : SPECIALS)
            for (int rm = 0; rm < 5; rm++)
                check(a, b, rm);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32MulTestbench, RandomOperands)
{
    std::mt19937 gen(7);
    for (int k = 0; k < 3000000; k++)
    {
        uint32_t a = gen(), b = gen();
        switch (k % 6)
        {
        case 0: break;                                                          // anything
        case 1: a = (a & 0x807FFFFF) | ((100 + gen() % 54) << 23);              // product near the
                b = (b & 0x807FFFFF) | ((uint32_t)((253 - 127 + 127 * 2 - ((a >> 23) & 0xFF)) - gen() % 4) << 23);
                break;                                                          // ... overflow edge
        case 2: a = (a & 0x807FFFFF) | ((1 + gen() % 126) << 23);               // product near the
                b = (b & 0x807FFFFF) | ((uint32_t)(127 - ((a >> 23) & 0xFF) + gen() % 28) << 23);
                break;                                                          // ... subnormal range
        case 3: a &= 0x807FFFFF; break;                                         // subnormal * anything
        case 4: a = (a & 0x807FFFFF) | (127u << 23); b = (b & 0x807FFFFF) | (127u << 23); break; // [1,2) * [1,2)
        default: a = (a & 0xFFFFF000) | 0x800; b &= 0xFFFFFF00; break;          // few bits: exact / ties
        }
        check(a, b, gen() % 5);
    }
    EXPECT_EQ(bad, 0);
}

// the cases the spec spells out
TEST_F(Fp32MulTestbench, SignsAndInvalid)
{
    EXPECT_EQ(run(0x80000000, 0x3F800000, RNE).bits, 0x80000000u); // -0 * 1 = -0
    EXPECT_EQ(run(0xFF800000, 0xBF800000, RNE).bits, 0x7F800000u); // -inf * -1 = +inf
    EXPECT_EQ(run(0x7F800000, 0x80000000, RNE).bits, 0x7FC00000u); // inf * -0 = NaN
    EXPECT_EQ(run(0x7F800000, 0x80000000, RNE).flags, NV);         // ... invalid
    EXPECT_EQ(run(0x7F800001, 0x3F800000, RNE).flags, NV);         // sNaN * 1
    EXPECT_EQ(run(0x7F7FFFFF, 0x40000000, RTZ).bits, 0x7F7FFFFFu); // overflow, RTZ -> max
    EXPECT_EQ(run(0x7F7FFFFF, 0x40000000, RTZ).flags, OF | NX);
    EXPECT_EQ(run(0x00800000, 0x3F000000, RNE).bits, 0x00400000u); // min normal / 2: exact subnormal
    EXPECT_EQ(run(0x00800000, 0x3F000000, RNE).flags, 0);
}
