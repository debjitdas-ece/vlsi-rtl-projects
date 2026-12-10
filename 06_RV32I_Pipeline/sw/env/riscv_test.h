// Minimal bare-metal environment: replaces riscv-tests' env/p (which needs CSRs and traps).
// Pass: store 1 to tohost.  Fail: store (TESTNUM<<1)|1 to tohost.
#ifndef _RV32I_PIPE_ENV_H
#define _RV32I_PIPE_ENV_H

#define RVTEST_RV32U .macro init; .endm
#define RVTEST_RV64U .macro init; .endm
#define RVTEST_RV32M .macro init; .endm
#define RVTEST_RV64M .macro init; .endm

#define TESTNUM gp

#define RVTEST_CODE_BEGIN                \
        .section .text.init;             \
        .align 2;                        \
        .globl _start;                   \
_start:

#define RVTEST_CODE_END                  \
        1: j 1b

#define RVTEST_PASS                      \
        li t0, 0x10000000;               \
        li t1, 1;                        \
        sw t1, 0(t0);                    \
        1: j 1b

#define RVTEST_FAIL                      \
        li t0, 0x10000000;               \
        sll t1, TESTNUM, 1;              \
        or  t1, t1, 1;                   \
        sw t1, 0(t0);                    \
        1: j 1b

#define EXTRA_DATA
#define RVTEST_DATA_BEGIN  EXTRA_DATA .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END    .align 4; .global end_signature; end_signature:

#endif
