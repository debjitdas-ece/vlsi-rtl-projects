#!/usr/bin/env bash
# Rebuild the prebuilt hex files for the hazard tests and the C benchmark.
# Needs: riscv64-unknown-elf-gcc (sudo apt install gcc-riscv64-unknown-elf) and python3.
set -euo pipefail
cd "$(dirname "$0")/.."
CC=${RISCV_CC:-riscv64-unknown-elf-gcc}
OBJCOPY=${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}
FLAGS="-march=rv32i -mabi=ilp32 -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -ffreestanding -fno-builtin -Wl,--no-warn-rwx-segments -T sw/link.ld"
mkdir -p build sw/prebuilt/hazards sw/prebuilt/bench

to_hex () {   # $1 = elf, $2 = hex
  $OBJCOPY -O binary "$1" "${1%.elf}.bin"
  python3 scripts/bin2hex.py "${1%.elf}.bin" "$2"
}

for s in sw/hazards/*.S; do
  n=$(basename "$s" .S)
  $CC $FLAGS -Isw/env "$s" -o "build/$n.elf"
  to_hex "build/$n.elf" "sw/prebuilt/hazards/$n.hex"
  echo "built hazards/$n"
done

$CC $FLAGS -O2 sw/bench/crt0.S sw/bench/bench.c -o build/bench.elf
to_hex build/bench.elf sw/prebuilt/bench/bench.hex
riscv64-unknown-elf-objdump -d build/bench.elf > build/bench.dis
echo "built bench"
