// Helpers for the directed hazard tests.
#include "riscv_test.h"

// CHK n, reg, value : test number n passes if reg == value
#define CHK(n, reg, val)       \
        li TESTNUM, n;         \
        li t6, val;            \
        bne reg, t6, fail

#define HZ_END                 \
        RVTEST_PASS;           \
fail:   RVTEST_FAIL
