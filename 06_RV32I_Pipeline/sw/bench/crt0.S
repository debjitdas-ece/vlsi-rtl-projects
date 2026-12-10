        .section .text.init
        .globl _start
_start:
        la   sp, _stack_top
        call main
        slli a0, a0, 1          # tohost = (main's return value << 1) | 1  ->  0 means PASS (value 1)
        ori  a0, a0, 1
        li   t0, 0x10000000
        sw   a0, 0(t0)
1:      j    1b
