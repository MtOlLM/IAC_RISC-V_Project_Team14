# csr_test.s - Zicsr verification. a0 = test number on failure, 255 on pass.

.macro GAP                      # 3 nops: lets results settle (no forwarding needed)
    nop
    nop
    nop
.endm

.macro SET reg, val             # load a constant, then wait
    li   \reg, \val
    GAP
.endm

.macro EXPECT reg, val          # fail (jump to halt with a0 = test no.) if reg != val
    GAP
    li   t6, \val
    bne  \reg, t6, halt
.endm

    .text
    .globl _start
_start:

# ---------- Part A: datapath, no hazards ----------

# 1: write then read back
    li   a0, 1
    SET  t0, 0x12345678
    csrw mscratch, t0
    GAP
    csrr t1, mscratch
    EXPECT t1, 0x12345678

# 2: csrrw returns the OLD value, stores the new one
    li   a0, 2
    SET  t0, 0xAAAA5555
    csrrw t1, mscratch, t0
    EXPECT t1, 0x12345678
    csrr t3, mscratch
    EXPECT t3, 0xAAAA5555

# 3: csrrs (set bits): 0xAAAA5555 | 0x0F0F0F0F = 0xAFAF5F5F
    li   a0, 3
    SET  t0, 0x0F0F0F0F
    csrrs t1, mscratch, t0
    EXPECT t1, 0xAAAA5555
    csrr t3, mscratch
    EXPECT t3, 0xAFAF5F5F

# 4: csrrc (clear bits): 0xAFAF5F5F & ~0xFF00FF00 = 0x00AF005F
    li   a0, 4
    SET  t0, 0xFF00FF00
    csrrc t1, mscratch, t0
    EXPECT t1, 0xAFAF5F5F
    csrr t3, mscratch
    EXPECT t3, 0x00AF005F

# 5: immediate forms (max immediate is 31)
    li   a0, 5
    csrrwi t1, mscratch, 21         # new = 21
    EXPECT t1, 0x00AF005F
    csrr t3, mscratch
    EXPECT t3, 21
    csrrsi t1, mscratch, 10         # 21 | 10 = 31
    EXPECT t1, 21
    csrr t3, mscratch
    EXPECT t3, 31
    csrrci t1, mscratch, 5          # 31 & ~5 = 26
    EXPECT t1, 31
    csrr t3, mscratch
    EXPECT t3, 26

# 6: unimplemented CSR reads 0 and ignores writes
    li   a0, 6
    csrr t1, 0x7C0
    EXPECT t1, 0
    SET  t0, 0x1234
    csrw 0x7C0, t0
    GAP
    csrr t1, 0x7C0
    EXPECT t1, 0

# 7: mcycle increases
    li   a0, 7
    csrr t1, mcycle
    GAP
    csrr t2, mcycle
    GAP
    sltu t3, t1, t2                 # 1 if t1 < t2
    EXPECT t3, 1

# 8: minstret difference. Reads are 4 instructions apart in straight-line code
    li   a0, 8
    csrr t1, minstret
    GAP
    csrr t2, minstret
    GAP
    sub  t3, t2, t1
    EXPECT t3, 4

# 9: writing a counter works (write beats the increment); allow a small drift
    li   a0, 9
    SET  t0, 1000
    csrw minstret, t0
    GAP
    csrr t1, minstret
    GAP
    sub  t2, t1, t0
    sltiu t3, t2, 10                # 1 if 0 <= diff < 10
    EXPECT t3, 1

# ---------- Part B: pipeline hazards (back-to-back on purpose) ----------

# 10: forwarding INTO a CSR instruction, and csrw immediately followed by csrr
    li   a0, 10
    addi t0, x0, 0x55
    csrw mscratch, t0               # t0 forwarded from M
    csrr t1, mscratch               # reads the value written one cycle earlier
    EXPECT t1, 0x55
    addi t0, x0, 0x2A
    nop
    csrw mscratch, t0               # t0 forwarded from W
    csrr t1, mscratch
    EXPECT t1, 0x2A

# 11: forwarding OUT of a CSR instruction
    li   a0, 11
    SET  t0, 0x100
    csrw mscratch, t0
    GAP
    csrr t1, mscratch
    addi t2, t1, 1                  # t1 forwarded from M
    EXPECT t2, 0x101
    csrr t3, mscratch
    nop
    addi t4, t3, 2                  # t3 forwarded from W
    EXPECT t4, 0x102

# 12: load-use stall feeding a CSR write
    li   a0, 12
    SET  t5, 0x100
    SET  t0, 0x1234ABCD
    sw   t0, 0(t5)
    GAP
    lw   t1, 0(t5)
    csrw mscratch, t1               # must stall one cycle, then write once
    csrr t2, mscratch
    EXPECT t2, 0x1234ABCD

# 13: a CSR write in a taken branch's shadow must NOT happen
    li   a0, 13
    SET  t0, 99
    SET  t1, 7
    csrw mscratch, t1
    GAP
    beq  x0, x0, skip13             # always taken
    csrw mscratch, t0               # shadow: squashed
    csrw mscratch, t0               # shadow: squashed
skip13:
    csrr t2, mscratch
    EXPECT t2, 7

# 14: loop whose first instruction is a CSR write; the last branch may mispredict.
#     mscratch gets t1 = 0,1,2,3 on the four passes, so the final value is 3.
    li   a0, 14
    li   t0, 4
    li   t1, 0
loop14:
    csrw mscratch, t1
    addi t1, t1, 1
    addi t0, t0, -1
    bnez t0, loop14
    csrr t2, mscratch
    EXPECT t2, 3

# ---------- done ----------
    li   a0, 255
halt:
    j    halt