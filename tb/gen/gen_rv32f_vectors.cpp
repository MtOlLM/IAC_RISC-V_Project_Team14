// Writes rv32f_vectors.mem for tests/top-rv32f_tb.cpp: one line per word, hex.
//   word 0: number of vectors n
//   then per vector: op, frm, a, b, c, expected result, expected fflags
// The expected values come from the host FPU, with the RISC-V rules applied by hand where hosts
// differ (canonical NaN, fmin/fmax, compares, fclass, float -> int, inf * 0 + qNaN).
// UF is computed here, not taken from the host: RISC-V detects tininess after rounding, Arm before.
// Same output on x86 and Arm.
// build: g++ -O1 -std=c++17 -frounding-math -ffp-contract=off -o gen_rv32f_vectors gen/gen_rv32f_vectors.cpp
// run from tb/: ./gen_rv32f_vectors rv32f_vectors.mem
#include <algorithm>
#include <cfenv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

#pragma STDC FENV_ACCESS ON

enum Op {
    FADD, FSUB, FMUL, FDIV, FSQRT, FMADD, FMSUB, FNMSUB, FNMADD, FMIN, FMAX, FEQ, FLT, FLE, FCLASS,
    FCVT_W_S, FCVT_WU_S, FCVT_S_W, FCVT_S_WU, FSGNJ, FSGNJN, FSGNJX, FMV_X_W, FMV_W_X, N_OPS
};
enum { NX = 1, UF = 2, OF = 4, DZ = 8, NV = 16 };

static float u2f(uint32_t u) { float f; memcpy(&f, &u, 4); return f; }
static uint32_t f2u(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }
static bool is_nan(uint32_t x) { return (x & 0x7FFFFFFF) > 0x7F800000; }
static bool is_snan(uint32_t x) { return is_nan(x) && !(x & 0x00400000); }
static bool is_inf(uint32_t x) { return (x & 0x7FFFFFFF) == 0x7F800000; }
static bool is_zero(uint32_t x) { return (x & 0x7FFFFFFF) == 0; }

static const int MODES[4] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};

static int host_flags()
{
    int e = fetestexcept(FE_ALL_EXCEPT);
    return ((e & FE_INVALID) ? NV : 0) | ((e & FE_DIVBYZERO) ? DZ : 0) | ((e & FE_OVERFLOW) ? OF : 0) |
           ((e & FE_INEXACT) ? NX : 0);
}

// tiny after rounding: redo the op with an input scaled by 2^64, so the result is rounded as a
// normal number, then compare against 2^-126 * 2^64. call with the rounding mode still set.
// add/sub/sqrt/cvt never give an inexact tiny result.
static bool tiny_after_rounding(int op, float x, float y, float z)
{
    const float S = 0x1p64f;
    volatile float r;
    switch (op)
    {
    case FMUL:
        if (fabsf(x) > fabsf(y)) std::swap(x, y);
        r = (x * S) * y;
        break;
    case FDIV:
        r = fabsf(x) < 1.0f ? (x * S) / y : x / (y / S);
        break;
    case FMADD: case FMSUB: case FNMSUB: case FNMADD:
        if (op == FNMSUB || op == FNMADD) x = -x;
        if (op == FMSUB || op == FNMADD) z = -z;
        if (fabsf(x) > fabsf(y)) std::swap(x, y);
        r = fmaf(x * S, y, z * S);
        break;
    default:
        return false;
    }
    return std::isfinite(r) && fabsf(r) < 0x1p-62f;
}

static bool lt_total(uint32_t a, uint32_t b) // a < b, -0 < +0, no NaNs
{
    if ((a ^ b) >> 31)
        return a >> 31;
    return (a >> 31) ? (a & 0x7FFFFFFF) > (b & 0x7FFFFFFF) : (a & 0x7FFFFFFF) < (b & 0x7FFFFFFF);
}

static void expected(int op, int frm, uint32_t a, uint32_t b, uint32_t c, uint32_t &res, int &flags)
{
    flags = 0;
    float x = u2f(a), y = u2f(b), z = u2f(c);
    fesetround(MODES[frm]);
    feclearexcept(FE_ALL_EXCEPT);
    volatile float r = 0;
    bool fp_result = true;
    switch (op)
    {
    case FADD: r = x + y; break;
    case FSUB: r = x - y; break;
    case FMUL: r = x * y; break;
    case FDIV: r = x / y; break;
    case FSQRT: r = sqrtf(x); break;
    case FMADD: case FMSUB: case FNMSUB: case FNMADD:
    {
        bool inf_zero = (is_inf(a) && is_zero(b)) || (is_zero(a) && is_inf(b));
        if (inf_zero) // invalid even with a quiet NaN c
        {
            fesetround(FE_TONEAREST);
            res = 0x7FC00000;
            flags = NV;
            return;
        }
        float xa = (op == FNMSUB || op == FNMADD) ? -x : x;
        float zc = (op == FMSUB || op == FNMADD) ? -z : z;
        r = fmaf(xa, y, zc);
        break;
    }
    case FMIN: case FMAX:
        fp_result = false;
        if (is_nan(a) && is_nan(b)) res = 0x7FC00000;
        else if (is_nan(a)) res = b;
        else if (is_nan(b)) res = a;
        else res = (op == FMIN) == lt_total(a, b) ? a : b;
        flags = (is_snan(a) || is_snan(b)) ? NV : 0;
        break;
    case FEQ: case FLT: case FLE:
    {
        fp_result = false;
        bool nan = is_nan(a) || is_nan(b);
        bool both_zero = is_zero(a) && is_zero(b);
        bool eq = !nan && (a == b || both_zero);
        bool lt = !nan && !both_zero && lt_total(a, b);
        res = op == FEQ ? eq : op == FLT ? lt : (lt || eq);
        flags = (op == FEQ ? (is_snan(a) || is_snan(b)) : nan) ? NV : 0;
        break;
    }
    case FCLASS:
    {
        fp_result = false;
        bool s = a >> 31;
        uint32_t e = (a >> 23) & 0xFF, m = a & 0x7FFFFF;
        int k;
        if (is_inf(a)) k = s ? 0 : 7;
        else if (is_nan(a)) k = is_snan(a) ? 8 : 9;
        else if (e == 0 && m == 0) k = s ? 3 : 4;
        else if (e == 0) k = s ? 2 : 5;
        else k = s ? 1 : 6;
        res = 1u << k;
        break;
    }
    case FCVT_W_S: case FCVT_WU_S:
    {
        fp_result = false;
        bool u = op == FCVT_WU_S;
        if (is_nan(a))
        {
            res = u ? 0xFFFFFFFF : 0x7FFFFFFF;
            flags = NV;
            break;
        }
        double d = x, rr;
        switch (frm)
        {
        case 0: rr = std::nearbyint(d); break; // the mode set above is round to nearest even
        case 1: rr = std::trunc(d); break;
        case 2: rr = std::floor(d); break;
        default: rr = std::ceil(d); break;
        }
        double lo = u ? 0.0 : -2147483648.0, hi = u ? 4294967295.0 : 2147483647.0;
        if (rr < lo || rr > hi)
        {
            res = u ? (d < 0 ? 0 : 0xFFFFFFFF) : (d < 0 ? 0x80000000 : 0x7FFFFFFF);
            flags = NV;
        }
        else
        {
            res = (uint32_t)(int64_t)rr;
            flags = rr != d ? NX : 0;
        }
        break;
    }
    case FCVT_S_W: r = (float)(int32_t)a; break;
    case FCVT_S_WU: r = (float)a; break;
    case FSGNJ: fp_result = false; res = (a & 0x7FFFFFFF) | (b & 0x80000000); break;
    case FSGNJN: fp_result = false; res = (a & 0x7FFFFFFF) | (~b & 0x80000000); break;
    case FSGNJX: fp_result = false; res = a ^ (b & 0x80000000); break;
    case FMV_X_W: case FMV_W_X: fp_result = false; res = a; break;
    }
    if (fp_result)
    {
        flags = host_flags();
        if ((flags & NX) && tiny_after_rounding(op, x, y, z))
            flags |= UF;
        res = std::isnan(r) ? 0x7FC00000u : f2u(r);
    }
    fesetround(FE_TONEAREST);
}

static const uint32_t SPECIALS[] = {
    0x00000000, 0x80000000, 0x7F800000, 0xFF800000, 0x7FC00000, 0xFFC00000, 0x7F800001, 0xFFA00000,
    0x00000001, 0x807FFFFF, 0x00800000, 0x7F7FFFFF, 0xFF7FFFFF, 0x3F800000, 0xBF800000, 0x40490FDB,
    0x3EAAAAAB, 0x4F000000, 0xCF000000, 0x4F800000};
static const int N_SPECIALS = sizeof SPECIALS / sizeof SPECIALS[0];

int main(int argc, char **argv)
{
    std::mt19937 gen(2026);
    auto special = [&]() { return SPECIALS[gen() % N_SPECIALS]; };
    auto any = [&]() { return gen() % 4 ? (uint32_t)gen() : special(); };
    auto near1 = [&]() {
        uint32_t m = gen() & 0x807FFFFF;
        return m | ((120 + gen() % 14) << 23);
    };
    struct V { uint32_t op, frm, a, b, c, res, flags; };
    std::vector<V> v;
    for (int op = 0; op < N_OPS; op++)
        for (int k = 0; k < 40; k++)
        {
            uint32_t a = k < 20 ? special() : near1(), b = k % 3 ? near1() : any(), c = any();
            switch (op)
            {
            case FCVT_W_S: case FCVT_WU_S: // around the integer range and small values
                if (k >= 20)
                {
                    a = gen() & 0x807FFFFF;
                    a |= (120 + gen() % 40) << 23;
                }
                break;
            case FCVT_S_W: case FCVT_S_WU: case FMV_W_X:
                a = gen();
                a >>= gen() % 32;
                if (gen() & 1) a = -a;
                break;
            case FSUB: case FMSUB: case FNMADD: // cancellation
                if (k % 4 == 0) b = a ^ (gen() & 3);
                if (k % 4 == 1) c = f2u(u2f(a) * u2f(b)) ^ (gen() & 1);
                break;
            case FMIN: case FMAX: case FEQ: case FLT: case FLE:
                if (k % 5 == 0) b = a;                // equal
                if (k % 5 == 1) b = a ^ 0x80000000;   // other sign, also +0 and -0
                break;
            default: break;
            }
            V e = {(uint32_t)op, (uint32_t)(gen() % 4), a, b, c, 0, 0};
            int f;
            expected(op, e.frm, a, b, c, e.res, f);
            e.flags = f;
            v.push_back(e);
        }
    // a few hand-picked ones
    const V picked[] = {{FMADD, 0, 0x7F800000, 0x00000000, 0x7FC00000, 0, 0},  // inf * 0 + qNaN
                        {FDIV, 0, 0x3F800000, 0x80000000, 0, 0, 0},            // 1 / -0
                        {FSQRT, 0, 0x80000000, 0, 0, 0, 0},                    // sqrt(-0)
                        {FCVT_WU_S, 1, 0xBE99999A, 0, 0, 0, 0}};               // -0.3 -> 0, inexact
    for (V e : picked)
    {
        int f;
        expected(e.op, e.frm, e.a, e.b, e.c, e.res, f);
        e.flags = f;
        v.push_back(e);
    }
    // shuffle, so units run back to back in every order
    // (own Fisher-Yates: std::shuffle differs between libstdc++ and libc++)
    for (size_t i = v.size() - 1; i > 0; i--)
        std::swap(v[i], v[gen() % (i + 1)]);

    FILE *fp = fopen(argc > 1 ? argv[1] : "rv32f_vectors.mem", "w");
    fprintf(fp, "%08x\n", (unsigned)v.size());
    for (auto &e : v)
        fprintf(fp, "%08x %08x %08x %08x %08x %08x %08x\n", e.op, e.frm, e.a, e.b, e.c, e.res, e.flags);
    fclose(fp);
    printf("%zu vectors\n", v.size());
}
