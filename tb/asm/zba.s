.text
.globl main
# Zba test: sh1add, sh2add, sh3add
# rd = rs2 + (rs1 << n)
main:
    addi   a1, zero, 5        # rs1 = 5
    addi   a2, zero, 100      # rs2 = 100
    sh1add t0, a1, a2         # 100 + (5 << 1) = 110   (uses a1/a2 right away: tests forwarding)
    sh2add t1, a1, a2         # 100 + (5 << 2) = 120
    sh3add t2, a1, a2         # 100 + (5 << 3) = 140
    add    a0, t0, t1         # 110 + 120 = 230
    add    a0, a0, t2         # 230 + 140 = 370
    sh2add a0, a1, a0         # 370 + (5 << 2) = 390   (Zba result used straight away)
done:
    bne    a0, zero, done     # loop forever with a0 = 390