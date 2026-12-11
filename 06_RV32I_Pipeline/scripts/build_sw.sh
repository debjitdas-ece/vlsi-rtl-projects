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

# programs for the predictor experiment (docs/gshare_experiment.md)
mkdir -p sw/prebuilt/experiment
build_exp () {   # $1 = source, $2 = name, $3... = extra compiler flags
  src=$1; name=$2; shift 2
  $CC $FLAGS -O2 "$@" sw/bench/crt0.S "$src" -o "build/$name.elf"
  to_hex "build/$name.elf" "sw/prebuilt/experiment/$name.hex"
}
build_exp sw/bench/corr.c corr
build_exp sw/bench/corr.c corr_long -DN=40000
for n in 1 2 4 8 16; do build_exp sw/bench/bench_n.c bench_p$n -DPASSES=$n; done
echo "built experiment programs"
