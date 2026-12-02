.text
.globl main

// 33 is the value gives roughly 1s delay in Martin's laptop
// M1 Pro MacBook Pro, macOS Golden Gate 27.2.1
.equ DELAY_TIME, 33
.equ MIN_OFF_TIME, 17
.equ SEED, 0x87654321

# a0: output, a1: delay count
# s0: random seed
# t0: lights remaining, t1: light pattern

main: 
    addi a0, zero, 0x0
    li   s0, SEED

mloop:
    addi a1, zero, DELAY_TIME
    jal  ra, delay
    addi t0, zero, 0x8
    addi t1, zero, 0x0

iloop:
    slli t1, t1, 0x1
    ori  t1, t1, 0x1
    addi a0, t1, 0
    addi t0, t0, -1
    beq  t0, zero, all_on

    addi a1, zero, DELAY_TIME
    jal  ra, delay
    jal  zero, iloop

all_on:
    jal  ra, rand
    andi a1, s0, 0x7F   # keep the lower 7 bits, [0,127]
    addi a1, a1, MIN_OFF_TIME  # add a min
    jal  ra, delay
    addi a0, zero, 0x0
    jal  zero, mloop

rand:
    slli a1, s0, 13
    xor  s0, s0, a1
    srli a1, s0, 17
    xor  s0, s0, a1
    slli a1, s0, 5
    xor  s0, s0, a1
    jalr zero, 0(ra)

# delay for a1 countdowns
delay:
    addi    a1, a1, -1
    bne     a1, zero, delay
    jalr    zero, 0(ra)

