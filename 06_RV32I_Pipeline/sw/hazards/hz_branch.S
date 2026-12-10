#include "hz.h"
// Branch conditions, forwarding into branch operands, load-use into a branch,
// wrong-path side effects, and loops that exercise the predictors.
        .macro TAKEN n, op, a, b
        li   TESTNUM, \n
        li   x5, \a
        li   x6, \b
        \op  x5, x6, 1f
        j    fail
1:
        .endm
        .macro NOTTAKEN n, op, a, b
        li   TESTNUM, \n
        li   x5, \a
        li   x6, \b
        \op  x5, x6, fail
        .endm

RVTEST_RV32U
RVTEST_CODE_BEGIN
        la   x1, tdata
        # every condition, taken and not taken, with signed/unsigned edge cases
        TAKEN    1, beq,  7, 7
        NOTTAKEN 2, beq,  7, 8
        TAKEN    3, bne,  7, 8
        NOTTAKEN 4, bne,  7, 7
        TAKEN    5, blt,  -1, 1
        NOTTAKEN 6, blt,  1, -1
        NOTTAKEN 7, blt,  3, 3
        TAKEN    8, bge,  3, 3
        NOTTAKEN 9, bge,  -1, 1
        TAKEN    10, bge, 1, -1
        TAKEN    11, bltu, 1, -1
        NOTTAKEN 12, bltu, -1, 1
        TAKEN    13, bgeu, -1, 1
        NOTTAKEN 14, bgeu, 1, -1
        TAKEN    15, bgeu, 5, 5

        # load-use into a branch operand
        li   TESTNUM, 16
        li   x8, 3
        lw   x7, 0(x1)
        beq  x7, x8, 1f
        j    fail
1:
        # operands produced by the two instructions right before the branch
        li   TESTNUM, 17
        addi x5, x0, 9
        addi x6, x0, 9
        bne  x5, x6, fail

        # wrong-path store must not happen (static not-taken fetches it)
        li   TESTNUM, 18
        li   x6, 1
        beq  x0, x0, 2f
        sw   x6, 4(x1)
        sw   x6, 4(x1)
2:      lw   x9, 4(x1)

        # JAL on the wrong path must not write its link register
        li   TESTNUM, 19
        li   x10, 0
        beq  x0, x0, 3f
        jal  x10, fail
        nop
3:

        # counted loop (predictable): sum 0..19 = 190
        li   x11, 0
        li   x12, 0
        li   x13, 20
4:      add  x12, x12, x11
        addi x11, x11, 1
        blt  x11, x13, 4b

        # alternating taken / not-taken: count the odd numbers below 40 = 20
        li   x14, 0
        li   x15, 0
5:      andi x16, x14, 1
        beqz x16, 6f
        addi x15, x15, 1
6:      addi x14, x14, 1
        li   x17, 40
        blt  x14, x17, 5b

        # pattern T T N repeating (period 3) over 30 iterations: 10 "N" cases
        li   x18, 0
        li   x19, 0
        li   x20, 0
7:      li   x21, 3
        addi x20, x20, 1
        blt  x20, x21, 8f
        li   x20, 0
        addi x19, x19, 1
8:      addi x18, x18, 1
        li   x22, 30
        blt  x18, x22, 7b

        # nested loops: 6 x 7 = 42 inner iterations
        li   x23, 0
        li   x24, 0
9:      li   x25, 0
10:     addi x23, x23, 1
        addi x25, x25, 1
        li   x26, 7
        blt  x25, x26, 10b
        addi x24, x24, 1
        li   x27, 6
        blt  x24, x27, 9b

        # back-to-back taken branches
        li   x28, 0
        beq  x0, x0, 11f
        addi x28, x28, 100
11:     beq  x0, x0, 12f
        addi x28, x28, 100
12:     beq  x0, x0, 13f
        addi x28, x28, 100
13:     addi x28, x28, 1

        CHK(20, x9,  0)
        CHK(21, x10, 0)
        CHK(22, x12, 190)
        CHK(23, x15, 20)
        CHK(24, x19, 10)
        CHK(25, x23, 42)
        CHK(26, x28, 1)
        HZ_END
RVTEST_CODE_END
        .data
        .align 4
tdata:  .word 3, 0, 0, 0
