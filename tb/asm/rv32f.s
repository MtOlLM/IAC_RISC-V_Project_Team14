# RV32F end-to-end test, checked by tests/top-rv32f_tb.cpp through every write to a0
# part 1: a chain of dependent fp instructions (forwarding, fdiv/fsqrt/fma stalls, fsw after fdiv)
# part 2: the vector table in RAM (rv32f_vectors.mem, loaded by the testbench):
#         word 0 = n, then per vector: op, frm, a, b, c
#         for each vector a0 = result, then a0 = fflags
# end:    a0 = 0x600D

.text
.globl main

main:
    # ---- part 1 ----
    li       t0, 0x41100000          # 9.0
    fmv.w.x  f1, t0
    li       t0, 0x40800000          # 4.0
    fmv.w.x  f2, t0
    li       t1, 0x10000             # scratch word, above the table
    fdiv.s   f3, f1, f2              # 2.25
    fsw      f3, 0(t1)               # store right after the fdiv
    fsqrt.s  f4, f3                  # 1.5, needs the fdiv result
    fnmsub.s f5, f4, f4, f3          # -(1.5 * 1.5) + 2.25 = +0
    fadd.s   f6, f4, f3              # 3.75
    lw       a0, 0(t1)               # 1: 0x40100000
    fmv.x.w  a0, f4                  # 2: 0x3FC00000
    fmv.x.w  a0, f5                  # 3: 0x00000000
    fmv.x.w  a0, f6                  # 4: 0x40700000
    fcvt.w.s a0, f6                  # 5: 4 (round to nearest)
    frflags  a0                      # 6: 0x01, only the fcvt was inexact
    fdiv.s   f7, f1, f2              # back to back divides: 9 / 4 / 4
    fdiv.s   f8, f7, f2
    fmv.x.w  a0, f8                  # 7: 0x3F100000 (0.5625)

    # ---- part 2 ----
    lw       s3, 0(zero)             # vectors left
    li       s2, 4                   # current vector
    la       s4, table

loop:
    beq      s3, zero, done
    lw       t0, 0(s2)               # op
    lw       t1, 4(s2)               # frm
    fsrm     t1
    flw      fa0, 8(s2)
    flw      fa1, 12(s2)
    flw      fa2, 16(s2)
    lw       a1, 8(s2)               # a as an integer, for fcvt.s.w(u) and fmv.w.x
    csrw     fflags, zero
    slli     t0, t0, 3               # 2 instructions per table entry
    add      t0, t0, s4
    jalr     zero, 0(t0)

table:
    fadd.s    fa3, fa0, fa1
    j         fp_res
    fsub.s    fa3, fa0, fa1
    j         fp_res
    fmul.s    fa3, fa0, fa1
    j         fp_res
    fdiv.s    fa3, fa0, fa1
    j         fp_res
    fsqrt.s   fa3, fa0
    j         fp_res
    fmadd.s   fa3, fa0, fa1, fa2
    j         fp_res
    fmsub.s   fa3, fa0, fa1, fa2
    j         fp_res
    fnmsub.s  fa3, fa0, fa1, fa2
    j         fp_res
    fnmadd.s  fa3, fa0, fa1, fa2
    j         fp_res
    fmin.s    fa3, fa0, fa1
    j         fp_res
    fmax.s    fa3, fa0, fa1
    j         fp_res
    feq.s     a2, fa0, fa1
    j         int_res
    flt.s     a2, fa0, fa1
    j         int_res
    fle.s     a2, fa0, fa1
    j         int_res
    fclass.s  a2, fa0
    j         int_res
    fcvt.w.s  a2, fa0
    j         int_res
    fcvt.wu.s a2, fa0
    j         int_res
    fcvt.s.w  fa3, a1
    j         fp_res
    fcvt.s.wu fa3, a1
    j         fp_res
    fsgnj.s   fa3, fa0, fa1
    j         fp_res
    fsgnjn.s  fa3, fa0, fa1
    j         fp_res
    fsgnjx.s  fa3, fa0, fa1
    j         fp_res
    fmv.x.w   a2, fa0
    j         int_res
    fmv.w.x   fa3, a1
    j         fp_res

fp_res:
    fmv.x.w  a2, fa3
int_res:
    mv       a0, a2                  # result
    frflags  a0                      # flags
    addi     s2, s2, 20
    addi     s3, s3, -1
    j        loop

done:
    li       t0, 0x600D
    mv       a0, t0                  # one write to a0 (li would make two)
end:
    j        end
