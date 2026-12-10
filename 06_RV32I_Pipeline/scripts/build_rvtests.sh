#!/usr/bin/env bash
# Build the official riscv-tests rv32ui suite against this project's minimal environment
# (memory-mapped tohost instead of CSRs/traps) and store the hex files in sw/prebuilt/rvui/.
# Needs: git, riscv64-unknown-elf-gcc, python3, network access to github.com.
# riscv-tests is BSD-3-Clause (https://github.com/riscv-software-src/riscv-tests).
set -euo pipefail
cd "$(dirname "$0")/.."
CC=${RISCV_CC:-riscv64-unknown-elf-gcc}
OBJCOPY=${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}
SRC=build/riscv-tests
if [ ! -d "$SRC/isa/rv32ui" ]; then
  mkdir -p build
  git clone --depth 1 https://github.com/riscv-software-src/riscv-tests.git "$SRC"
fi
FLAGS="-march=rv32i -mabi=ilp32 -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -Wl,--no-warn-rwx-segments -T sw/link.ld"
# fence_i needs self-modifying code + Zifencei; ma_data needs misaligned access support
SKIP="fence_i ma_data"
mkdir -p sw/prebuilt/rvui build/rvui
rm -f sw/prebuilt/rvui/*.hex
for s in "$SRC"/isa/rv32ui/*.S; do
  n=$(basename "$s" .S)
  case " $SKIP " in *" $n "*) continue;; esac
  $CC $FLAGS -Isw/env -I"$SRC/isa/macros/scalar" "$s" -o "build/rvui/$n.elf"
  $OBJCOPY -O binary "build/rvui/$n.elf" "build/rvui/$n.bin"
  python3 scripts/bin2hex.py "build/rvui/$n.bin" "sw/prebuilt/rvui/$n.hex"
done
echo "built $(ls sw/prebuilt/rvui/*.hex | wc -l) rv32ui tests"
