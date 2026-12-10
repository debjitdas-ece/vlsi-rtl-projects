#!/usr/bin/env python3
"""Instruction-level RV32I reference model.

Runs a program (hex file, one 32-bit word per line) and writes the same retire trace as the RTL
testbench:   <pc> <instr> x<rd> <value>     (rd = 0 and value = 0 when nothing is written)

Memory map matches tb/mem_model.v: 64 KB RAM at 0, tohost store at 0x10000000 ends the run,
putc store at 0x10000004 collects output. FENCE and unsupported opcodes are NOPs.
"""
import argparse
import sys

MASK = 0xFFFFFFFF
MEM_BYTES = 1 << 16
TOHOST = 0x10000000
PUTC = 0x10000004


def sx(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def load_hex(path):
    words, addr = [], 0
    mem = bytearray(MEM_BYTES)
    with open(path) as f:
        for line in f:
            line = line.split("//")[0].strip()
            if not line:
                continue
            if line.startswith("@"):
                addr = int(line[1:], 16)
                continue
            for tok in line.split():
                w = int(tok, 16) & MASK
                if addr * 4 + 4 <= MEM_BYTES:
                    mem[addr * 4:addr * 4 + 4] = w.to_bytes(4, "little")
                addr += 1
    return mem


def run(mem, max_instr, trace):
    x = [0] * 32
    pc = 0
    out = []
    n = 0
    tohost = None

    def rd_word(a):
        a &= ~3
        return int.from_bytes(mem[a:a + 4], "little") if 0 <= a < MEM_BYTES else 0

    def wr_bytes(a, val, size):
        # mirrors the hardware byte-lane logic: halfword/word accesses ignore low address bits
        if a == TOHOST or a == PUTC or not (0 <= a < MEM_BYTES):
            return
        if size == 1:
            mem[a] = val & 0xFF
        elif size == 2:
            b = a & ~1
            mem[b:b + 2] = (val & 0xFFFF).to_bytes(2, "little")
        else:
            b = a & ~3
            mem[b:b + 4] = (val & MASK).to_bytes(4, "little")

    while n < max_instr:
        instr = rd_word(pc) if 0 <= pc < MEM_BYTES else 0
        op = instr & 0x7F
        rd = (instr >> 7) & 31
        f3 = (instr >> 12) & 7
        rs1 = (instr >> 15) & 31
        rs2 = (instr >> 20) & 31
        f7b5 = (instr >> 30) & 1
        a, b = x[rs1], x[rs2]
        imm_i = sx(instr >> 20, 12)
        imm_s = sx(((instr >> 25) << 5) | ((instr >> 7) & 31), 12)
        imm_b = sx(((instr >> 31) << 12) | (((instr >> 7) & 1) << 11) |
                   (((instr >> 25) & 0x3F) << 5) | (((instr >> 8) & 0xF) << 1), 13)
        imm_u = instr & 0xFFFFF000
        imm_j = sx(((instr >> 31) << 20) | (((instr >> 12) & 0xFF) << 12) |
                   (((instr >> 20) & 1) << 11) | (((instr >> 21) & 0x3FF) << 1), 21)
        npc = (pc + 4) & MASK
        wval = None
        halt = False

        def alu(f3, a, b, sub_sra, is_op):
            sh = b & 31
            if f3 == 0:
                return (a - b) & MASK if (is_op and sub_sra) else (a + b) & MASK
            if f3 == 1:
                return (a << sh) & MASK
            if f3 == 2:
                return int(sx(a, 32) < sx(b, 32))
            if f3 == 3:
                return int(a < b)
            if f3 == 4:
                return a ^ b
            if f3 == 5:
                return (sx(a, 32) >> sh) & MASK if sub_sra else a >> sh
            if f3 == 6:
                return a | b
            return a & b

        if op == 0x37:
            wval = imm_u
        elif op == 0x17:
            wval = (pc + imm_u) & MASK
        elif op == 0x6F:
            wval = (pc + 4) & MASK
            npc = (pc + imm_j) & MASK
        elif op == 0x67:
            wval = (pc + 4) & MASK
            npc = (a + imm_i) & MASK & ~1
        elif op == 0x63:
            sa, sb = sx(a, 32), sx(b, 32)
            t = {0: a == b, 1: a != b, 4: sa < sb, 5: sa >= sb, 6: a < b, 7: a >= b}.get(f3, False)
            if t:
                npc = (pc + imm_b) & MASK
        elif op == 0x03:
            addr = (a + imm_i) & MASK
            w = rd_word(addr) if addr < MEM_BYTES else 0
            byte = (w >> (8 * (addr & 3))) & 0xFF
            half = (w >> 16) & 0xFFFF if addr & 2 else w & 0xFFFF
            wval = {0: sx(byte, 8) & MASK, 1: sx(half, 16) & MASK, 2: w,
                    4: byte, 5: half}.get(f3, w)
        elif op == 0x23:
            addr = (a + imm_s) & MASK
            size = {0: 1, 1: 2}.get(f3 & 3, 4)
            if addr == TOHOST:
                tohost = b
                halt = True
            elif addr == PUTC:
                out.append(chr(b & 0xFF))
            else:
                wr_bytes(addr, b, size)
        elif op == 0x13:
            wval = alu(f3, a, imm_i & MASK, f7b5 and f3 == 5, False)
        elif op == 0x33:
            wval = alu(f3, a, b, f7b5, True)
        # else: FENCE / unsupported -> NOP

        if wval is not None and rd != 0:
            x[rd] = wval & MASK
            tr = (rd, wval & MASK)
        else:
            tr = (0, 0)
        trace.write("%08x %08x x%d %08x\n" % (pc, instr, tr[0], tr[1]))
        n += 1
        pc = npc
        if halt:
            break
    return n, tohost, "".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("hex")
    ap.add_argument("--trace", required=True)
    ap.add_argument("--max", type=int, default=5_000_000)
    args = ap.parse_args()
    mem = load_hex(args.hex)
    with open(args.trace, "w") as tr:
        n, tohost, out = run(mem, args.max, tr)
    if out:
        sys.stdout.write(out)
    print("MODEL instret=%d tohost=%s" % (n, "none" if tohost is None else "0x%08x" % tohost))
    return 0 if tohost == 1 else 1


if __name__ == "__main__":
    sys.exit(main())
