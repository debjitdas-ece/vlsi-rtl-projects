#include "hz.h"
// JAL / JALR: link values, forwarding into JALR, load-use into JALR, call/return.
RVTEST_RV32U
RVTEST_CODE_BEGIN
        la   x1, tdata

        # JAL writes the address of the next instruction
        li   TESTNUM, 1
        jal  x5, Lt1
Lr1:    j    fail
Lt1:    la   x6, Lr1
        bne  x5, x6, fail

        # link register used by the very next instruction (forwarded from the JAL)
        li   TESTNUM, 2
        jal  x7, Lt2
Lr2:    j    fail
Lt2:    addi x8, x7, 0
        la   x9, Lr2
        bne  x8, x9, fail

        # JALR target produced by the instruction right before it
        li   TESTNUM, 3
        la   x10, Lt3
        jalr x0, 0(x10)
        j    fail
Lt3:

        # JALR target loaded just before it (load-use stall)
        li   TESTNUM, 4
        lw   x11, 0(x1)
        jalr x0, 0(x11)
        j    fail
Lt4:

        # JALR clears bit 0 of the target
        li   TESTNUM, 5
        la   x12, Lt5
        addi x12, x12, 1
        jalr x0, 0(x12)
        j    fail
Lt5:

        # JALR with an immediate offset
        li   TESTNUM, 6
        la   x13, Lt6
        addi x13, x13, -8
        jalr x0, 8(x13)
        j    fail
Lt6:

        # rd == rs1
        li   TESTNUM, 7
        la   x14, Lt7
        jalr x14, 0(x14)
        j    fail
Lt7:    la   x15, Lt7
        addi x15, x15, -4
        bne  x14, x15, fail

        # jump to the next instruction
        jal  x0, Lt8
Lt8:

        # call / return, nested
        li   x10, 0
        jal  ra, F1
        addi x10, x10, 1000
        j    Ldone
F1:     addi x10, x10, 1
        mv   x9, ra
        jal  ra, F2
        mv   ra, x9
        ret
F2:     addi x10, x10, 10
        ret
Ldone:
        # AUIPC and LUI results used right away
        auipc x16, 0
        la    x17, Ldone
        sub   x18, x16, x17
        lui   x19, 1
        add   x20, x19, x19

        CHK(8,  x10, 1011)
        CHK(9,  x18, 0)
        CHK(10, x20, 0x2000)
        HZ_END
RVTEST_CODE_END
        .data
        .align 4
tdata:  .word Lt4
