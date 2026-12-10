#include "hz.h"
RVTEST_RV32U
RVTEST_CODE_BEGIN
        li   x5, 10
        li   x6, 3
        # EX/MEM -> EX (distance 1)
        add  x7, x5, x6
        add  x8, x7, x6
        # MEM/WB -> EX (distance 2)
        add  x9, x5, x6
        nop
        add  x10, x9, x6
        # register file write-through (distance 3)
        add  x11, x5, x6
        nop
        nop
        add  x12, x11, x6
        # one operand from each stage
        add  x13, x5, x6
        sub  x14, x5, x6
        add  x15, x13, x14
        # same producer on both operands
        add  x16, x15, x15
        # dependent chain
        addi x17, x0, 1
        addi x17, x17, 1
        addi x17, x17, 1
        addi x17, x17, 1
        # x0 is never forwarded
        addi x0, x5, 5
        add  x18, x0, x6
        # the newest producer wins
        addi x19, x0, 1
        addi x19, x0, 2
        add  x20, x19, x0
        # shifts, compares and logic through the bypass
        slli x21, x5, 2
        srli x22, x21, 1
        sub  x23, x6, x5
        srai x24, x23, 1
        slt  x25, x23, x0
        sltu x26, x23, x0
        xor  x27, x5, x6
        and  x28, x27, x5
        or   x29, x28, x6
        # LUI/AUIPC results forwarded
        lui  x30, 0x12345
        addi x30, x30, 0x678
        CHK(1,  x7,  13)
        CHK(2,  x8,  16)
        CHK(3,  x10, 16)
        CHK(4,  x12, 16)
        CHK(5,  x15, 20)
        CHK(6,  x16, 40)
        CHK(7,  x17, 4)
        CHK(8,  x18, 3)
        CHK(9,  x20, 2)
        CHK(10, x22, 20)
        CHK(11, x24, -4)
        CHK(12, x25, 1)
        CHK(13, x26, 0)
        CHK(14, x29, 11)
        CHK(15, x30, 0x12345678)
        HZ_END
RVTEST_CODE_END
