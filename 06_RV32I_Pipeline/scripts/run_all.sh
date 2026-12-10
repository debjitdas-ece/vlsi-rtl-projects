#!/usr/bin/env bash
# One-command regression for the RV32I project. Run from anywhere:  bash scripts/run_all.sh
# Needs: iverilog (>= 11), verilator (>= 5.0), python3. No RISC-V compiler needed (prebuilt hex files).
set -u
cd "$(dirname "$0")/.."
mkdir -p build
RES=$(mktemp)
check () { if [ "$1" = ok ]; then echo "  [PASS] $2"; echo P >> "$RES"; else echo "  [FAIL] $2"; echo F >> "$RES"; fi; }

CORE_SRC="rtl/rv32i_decode.v rtl/rv32i_alu.v rtl/rv32i_regfile.v rtl/rv32i_lsu.v rtl/bpred.v"
TB_SRC="tb/mem_model.v tb/tb_core.v"
CONFIGS="1cyc pipe0 pipe1 pipe2"
LABEL_1cyc="single-cycle (reference)"; LABEL_pipe0="pipeline, static not-taken"
LABEL_pipe1="pipeline, 2-bit BHT";     LABEL_pipe2="pipeline, gshare"

echo "== lint (Verilator -Wall) =="
for t in rv32i_core_1cyc rv32i_core_pipe; do
  if verilator --lint-only -Wall -Wno-DECLFILENAME -Irtl --top-module $t $CORE_SRC rtl/$t.v >build/lint_$t.log 2>&1
  then check ok "lint $t"; else check bad "lint $t"; cat build/lint_$t.log; fi
done

echo "== build simulators =="
iverilog -g2005 -Irtl -DCORE_1CYC -o build/sim_1cyc.vvp $CORE_SRC $TB_SRC rtl/rv32i_core_1cyc.v || echo "build failed: 1cyc"
for p in 0 1 2; do
  iverilog -g2005 -Irtl -P tb_core.PRED=$p -o build/sim_pipe$p.vvp $CORE_SRC $TB_SRC rtl/rv32i_core_pipe.v || echo "build failed: pipe$p"
done

# every program x every core: must report PASS and the retire trace must equal the Python model's
run_suite () {   # $1 = suite name, $2... = hex files
  local name=$1; shift
  local total=0 good=0 h n c r
  for h in "$@"; do
    n=$(basename "$h" .hex)
    python3 model/rv32i_ref.py "$h" --trace "build/$n.model.trace" > /dev/null
    for c in $CONFIGS; do
      total=$((total+1))
      r=$(vvp "build/sim_$c.vvp" +HEX="$h" +TRACE="build/$n.$c.trace" +MAXCYC=500000 2>/dev/null | grep -a RESULT | cut -d' ' -f2)
      if [ "$r" = "PASS" ] && cmp -s "build/$n.model.trace" "build/$n.$c.trace"; then good=$((good+1)); else echo "    FAILED: $n on $c ($r)"; fi
    done
  done
  if [ "$good" -eq "$total" ]; then check ok "$name: $good/$total (PASS and trace identical to model)"; else check bad "$name: $good/$total"; fi
}
echo "== directed hazard tests (4 programs x 4 cores) =="
run_suite "hazards" sw/prebuilt/hazards/*.hex
echo "== C benchmark (1 program x 4 cores) =="
run_suite "benchmark" sw/prebuilt/bench/bench.hex
echo "== riscv-tests rv32ui (40 programs x 4 cores) =="
run_suite "rv32ui" sw/prebuilt/rvui/*.hex

echo "== SVA invariants (Verilator --assert), every program, per predictor =="
VFLAGS="--binary --assert --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Irtl"
for p in 0 1 2; do
  rm -rf build/obj_sva$p
  verilator $VFLAGS --top-module tb_core -GPRED=$p -Mdir build/obj_sva$p $CORE_SRC rtl/rv32i_core_pipe.v sva/pipe_sva.sv $TB_SRC >build/v_sva$p.log 2>&1
  if [ ! -x build/obj_sva$p/Vtb_core ]; then check bad "SVA build, PRED=$p"; grep -a "%Error" build/v_sva$p.log | head -3; continue; fi
  bad=0; n=0
  for h in sw/prebuilt/hazards/*.hex sw/prebuilt/bench/bench.hex sw/prebuilt/rvui/*.hex; do
    out=$(timeout 300 ./build/obj_sva$p/Vtb_core +HEX="$h" +MAXCYC=500000 2>&1); n=$((n+1))
    if echo "$out" | grep -aq "RESULT PASS" && ! echo "$out" | grep -aqE "Assertion|%Error"; then :; else bad=$((bad+1)); echo "    SVA problem: $h (PRED=$p)"; fi
  done
  if [ $bad -eq 0 ]; then check ok "SVA PRED=$p: $n programs, no assertion failed"; else check bad "SVA PRED=$p: $bad problems"; fi
done

echo
echo "== CPI on the C benchmark (cycles / retired instructions; includes pipeline fill and drain) =="
printf "  %-28s %6s %9s %11s %10s %12s\n" "core" "CPI" "branches" "mispredicts" "mispred %" "load-use st."
for c in $CONFIGS; do
  line=$(vvp build/sim_$c.vvp +HEX=sw/prebuilt/bench/bench.hex +MAXCYC=500000 2>/dev/null | grep -a RESULT)
  cpi=$(echo "$line" | sed -n 's/.*CPI=\([0-9.]*\).*/\1/p'); br=$(echo "$line" | sed -n 's/.*branches=\([0-9]*\).*/\1/p')
  mp=$(echo "$line" | sed -n 's/.*mispredicts=\([0-9]*\).*/\1/p'); st=$(echo "$line" | sed -n 's/.*load_use_stalls=\([0-9]*\).*/\1/p')
  pct="-"; [ "${br:-0}" -gt 0 ] && [ $c != 1cyc ] && pct=$(python3 -c "print('%.1f' % (100.0*$mp/$br))")
  eval "lab=\$LABEL_$c"
  printf "  %-28s %6s %9s %11s %10s %12s\n" "$lab" "$cpi" "$br" "$mp" "$pct" "$st"
done

pass=$(grep -c P "$RES"); fail=$(grep -c F "$RES"); rm -f "$RES"
echo; echo "SUMMARY: $pass passed, $fail failed"
[ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
