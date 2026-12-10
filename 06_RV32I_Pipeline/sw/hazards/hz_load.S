#include "hz.h"
RVTEST_RV32U
RVTEST_CODE_BEGIN
        la   x1, tdata
        # load-use on rs1 and rs2 of the next instruction
        lw   x5, 0(x1)
        add  x6, x5, x5
        # load, one gap instruction, then use (forward from MEM/WB)
        lw   x7, 4(x1)
        nop
        add  x8, x7, x6
        # load-use on rs1 only
        lw   x9, 8(x1)
        addi x10, x9, 1
        # load-use on rs2 only
        lw   x11, 12(x1)
        add  x12, x6, x11
        # store data produced by a load right before it
        lw   x13, 0(x1)
        sw   x13, 16(x1)
        lw   x14, 16(x1)
        # back-to-back dependent loads (pointer chase)
        la   x15, ptr1
        lw   x15, 0(x15)
        lw   x16, 0(x15)
        lw   x17, 0(x16)
        # a load into x0 must not stall or forward
        lw   x0, 0(x1)
        add  x18, x0, x6
        # sub-word loads: sign and zero extension at every byte offset
        lb   x19, 20(x1)
        lb   x20, 21(x1)
        lbu  x21, 21(x1)
        lh   x22, 22(x1)
        lhu  x23, 22(x1)
        lb   x24, 23(x1)
        # sub-word stores land in the right byte lanes
        li   x25, 0x11223344
        sw   x25, 24(x1)
        li   x26, 0xAA
        sb   x26, 25(x1)
        li   x27, 0xBBCC
        sh   x27, 26(x1)
        lw   x28, 24(x1)
        # store followed immediately by a load of the same word
        li   x29, 77
        sw   x29, 28(x1)
        lw   x30, 28(x1)
        CHK(1,  x6,  0x22)
        CHK(2,  x8,  0x22 + 0x55)
        CHK(3,  x10, 0x78 + 1)
        CHK(4,  x12, 0x22 + 0x9A)
        CHK(5,  x14, 0x11)
        CHK(6,  x17, 0xDEAD)
        CHK(7,  x18, 0x22)
        CHK(8,  x19, 0xFFFFFF80)
        CHK(9,  x20, 0x7F)
        CHK(10, x21, 0x7F)
        CHK(11, x22, 0xFFFFF001)
        CHK(12, x23, 0xF001)
        CHK(13, x24, 0xFFFFFFF0)
        CHK(14, x28, 0xBBCCAA44)
        CHK(15, x30, 77)
        HZ_END
RVTEST_CODE_END
        .data
        .align 4
tdata:  .word 0x11, 0x55, 0x78, 0x9A
        .word 0, 0xF0017F80, 0, 0
ptr1:   .word ptr2
ptr2:   .word val
val:    .word 0xDEAD
