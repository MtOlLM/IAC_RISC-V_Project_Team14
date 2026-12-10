// Unit test of rtl/fpu/fp32_cvt_w_s.sv (fcvt.w.s / fcvt.wu.s), through fp32_cvt_w_s_wrap.sv
// (unpack -> cvt_w_s, as in fpu.sv).
// The reference rounds the float (exact in a double) with trunc/floor/ceil/round/nearbyint,
// then applies the RISC-V range rules: out of range, inf and NaN give NV and saturate
// (NaN counts as positive); NX only when the result is in range and inexact.
// run from tb/: ./doit.sh tests/fp32_cvt_w_s_wrap_tb.cpp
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

static float u2f(uint32_t u)
{
    float f;
    memcpy(&f, &u, 4);
    return f;
}

static Result reference(uint32_t a, bool is_unsigned, int rm)
{
    double x = u2f(a);
    if (std::isnan(x))
        return {is_unsigned ? 0xFFFFFFFFu : 0x7FFFFFFFu, NV};
    double r;
    switch (rm)
    {
    case RNE: r = std::nearbyint(x); break; // default mode is round to nearest even
    case RTZ: r = std::trunc(x); break;
    case RDN: r = std::floor(x); break;
    case RUP: r = std::ceil(x); break;
    default: r = std::round(x); break; // ties away from zero
    }
    double lo = is_unsigned ? 0.0 : -2147483648.0;
    double hi = is_unsigned ? 4294967295.0 : 2147483647.0;
    if (r < lo || r > hi) // also +-inf
    {
        if (is_unsigned)
            return {x < 0 ? 0u : 0xFFFFFFFFu, NV};
        return {x < 0 ? 0x80000000u : 0x7FFFFFFFu, NV};
    }
    uint32_t bits = (uint32_t)(int64_t)r;
    return {bits, r != x ? NX : 0};
}

class Fp32CvtWSTestbench : public BaseTestbench
{
protected:
    void initializeInputs() override {}

    Result run(uint32_t a, bool is_unsigned, int rm)
    {
        top->a = a;
        top->is_unsigned = is_unsigned;
        top->rm = rm;
        top->eval();
        return {top->result, top->fflags};
    }

    long bad = 0;
    void check(uint32_t a, bool is_unsigned, int rm)
    {
        Result got = run(a, is_unsigned, rm);
        Result want = reference(a, is_unsigned, rm);
        if ((got.bits != want.bits || got.flags != want.flags) && bad++ < 10)
            ADD_FAILURE() << std::hex << (is_unsigned ? "wu 0x" : "w 0x") << a << " rm " << rm << ": got 0x"
                          << got.bits << " flags 0x" << got.flags << ", want 0x" << want.bits << " flags 0x"
                          << want.flags;
    }
};

// every 11th float from 2^-3 up to 2^34 (both signs), plus every float near the range limits
TEST_F(Fp32CvtWSTestbench, FloatsNearTheIntegerRange)
{
    std::mt19937 gen(19);
    for (uint32_t m = 0x3E000000; m < 0x50800000; m += 11)
        for (int s = 0; s < 2; s++)
            check(m | (s ? 0x80000000u : 0), gen() & 1, gen() % 5);
    // 2^31 and 2^32, and every float in [0.25, 4) with its low bits around each rounding boundary
    for (uint32_t edge : {0x4F000000u, 0x4F800000u})
        for (uint32_t m = edge - 4096; m < edge + 4096; m++)
            for (int s = 0; s < 2; s++)
                for (int u = 0; u < 2; u++)
                    for (int rm = 0; rm < 5; rm++)
                        check(m | (s ? 0x80000000u : 0), u, rm);
    for (uint32_t m = 0x3E800000; m < 0x40800000; m += 0x1000)
        for (uint32_t d = 0; d < 8; d++)
            for (int s = 0; s < 2; s++)
                for (int rm = 0; rm < 5; rm++)
                {
                    check((m + d) | (s ? 0x80000000u : 0), s, rm);
                    check((m + 0xFFF - d) | (s ? 0x80000000u : 0), !s, rm);
                }
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32CvtWSTestbench, RandomFloats)
{
    std::mt19937 gen(23);
    for (int k = 0; k < 2000000; k++)
        check(gen(), gen() & 1, gen() % 5);
    EXPECT_EQ(bad, 0);
}

TEST_F(Fp32CvtWSTestbench, SpecialValues)
{
    const uint32_t specials[] = {0x00000000, 0x80000000, 0x7F800000, 0xFF800000, 0x7FC00000, 0xFFC00000,
                                 0x7F800001, 0xFFA00000, 0x00000001, 0x80000001, 0x7F7FFFFF, 0xFF7FFFFF};
    for (uint32_t a : specials)
        for (int u = 0; u < 2; u++)
            for (int rm = 0; rm < 5; rm++)
                check(a, u, rm);
    EXPECT_EQ(bad, 0);
}

// the cases the spec spells out
TEST_F(Fp32CvtWSTestbench, Examples)
{
    EXPECT_EQ(run(0x3FC00000, false, RNE).bits, 2u);           // 1.5 -> 2, ties to even
    EXPECT_EQ(run(0x40200000, false, RNE).bits, 2u);           // 2.5 -> 2
    EXPECT_EQ(run(0x40200000, false, RMM).bits, 3u);           // 2.5 -> 3, ties away
    EXPECT_EQ(run(0xC0200000, false, RDN).bits, 0xFFFFFFFDu);  // -2.5 -> -3
    EXPECT_EQ(run(0xCF000000, false, RNE).bits, 0x80000000u);  // -2^31 fits
    EXPECT_EQ(run(0xCF000000, false, RNE).flags, 0);
    EXPECT_EQ(run(0x4F000000, false, RNE).bits, 0x7FFFFFFFu);  // 2^31 does not
    EXPECT_EQ(run(0x4F000000, false, RNE).flags, NV);
    EXPECT_EQ(run(0x7FC00000, false, RNE).bits, 0x7FFFFFFFu);  // NaN -> 2^31 - 1
    EXPECT_EQ(run(0xFFC00000, true, RNE).bits, 0xFFFFFFFFu);   // NaN -> 2^32 - 1, whatever the sign
    EXPECT_EQ(run(0xBE99999A, true, RTZ).bits, 0u);            // -0.3 -> 0 unsigned, only inexact
    EXPECT_EQ(run(0xBE99999A, true, RTZ).flags, NX);
    EXPECT_EQ(run(0xBF800000, true, RNE).bits, 0u);            // -1 unsigned: invalid
    EXPECT_EQ(run(0xBF800000, true, RNE).flags, NV);
    EXPECT_EQ(run(0x4F7FFFFF, true, RNE).bits, 0xFFFFFF00u);   // largest float below 2^32
}
