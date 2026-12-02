.text
.globl main

# s0: a, s1: b
# s2: address of the current pair
# s3: pairs left

main:
    lw   s3, 0(zero)
    li   s2, 4

loop:
    beq  s3, zero, done
    lw   s0, 0(s2)
    lw   s1, 4(s2)

    # R-type (results 0-9)
    add    a0, s0, s1
    sub    a0, s0, s1
    sll    a0, s0, s1
    slt    a0, s0, s1
    sltu   a0, s0, s1
    xor    a0, s0, s1
    srl    a0, s0, s1
    sra    a0, s0, s1
    or     a0, s0, s1
    and    a0, s0, s1

    # M extension (results 10-17)
    mul    a0, s0, s1
    mulh   a0, s0, s1
    mulhsu a0, s0, s1
    mulhu  a0, s0, s1
    div    a0, s0, s1
    divu   a0, s0, s1
    rem    a0, s0, s1
    remu   a0, s0, s1

    # I-type on a, with fixed immediates (results 18-35)
    addi   a0, s0, 2047
    addi   a0, s0, -2048
    slli   a0, s0, 1
    slli   a0, s0, 31
    slti   a0, s0, -1
    slti   a0, s0, 2047
    sltiu  a0, s0, -1
    sltiu  a0, s0, 1
    xori   a0, s0, -1
    xori   a0, s0, 0x555
    srli   a0, s0, 1
    srli   a0, s0, 31
    srai   a0, s0, 1
    srai   a0, s0, 31
    ori    a0, s0, -2048
    ori    a0, s0, 0x0F0
    andi   a0, s0, -256
    andi   a0, s0, 2047

    addi s2, s2, 8
    addi s3, s3, -1
    j    loop

done:
    j    done
