#!/usr/bin/env bash
# Bug-injection check: break the pipeline six different ways and confirm the tests notice.
#   column 1: does the program run + trace comparison against the Python model catch it?
#   column 2: which SVA assertions fire?
# Exits non-zero if any mutant escapes the simulation/trace check.
set -u
cd "$(dirname "$0")/.."
mkdir -p build/mut
CORE_SRC="rtl/rv32i_decode.v rtl/rv32i_alu.v rtl/rv32i_regfile.v rtl/rv32i_lsu.v rtl/bpred.v"
TB_SRC="tb/mem_model.v tb/tb_core.v"
PROGS="sw/prebuilt/hazards/hz_fwd.hex sw/prebuilt/hazards/hz_load.hex sw/prebuilt/hazards/hz_branch.hex sw/prebuilt/hazards/hz_jump.hex sw/prebuilt/bench/bench.hex"
for h in $PROGS; do python3 model/rv32i_ref.py "$h" --trace "build/mut/$(basename $h .hex).model" > /dev/null; done

# name | description | sed expression applied to rtl/rv32i_core_pipe.v
MUTANTS=(
"m1_no_exmem_fwd|EX/MEM forwarding removed|s/wire fwdA_mem = idex_uses_rs1 \& /wire fwdA_mem = 1'b0 \& /; s/wire fwdB_mem = idex_uses_rs2 \& /wire fwdB_mem = 1'b0 \& /"
"m2_no_memwb_fwd|MEM/WB forwarding removed|s/wire fwdA_wb  = idex_uses_rs1 \& /wire fwdA_wb  = 1'b0 \& /; s/wire fwdB_wb  = idex_uses_rs2 \& /wire fwdB_wb  = 1'b0 \& /"
"m3_no_loaduse|load-use stall removed|s/assign stall = ifid_valid/assign stall = 1'b0 \& ifid_valid/"
"m4_no_br_flush|mispredicted branches do not flush|s/assign ex_redirect = idex_valid \& (idex_is_jalr | mispredict);/assign ex_redirect = idex_valid \& idex_is_jalr;/"
"m5_x0_forwarded|x0 allowed as a forwarding source|s/wire fwdA_mem = idex_uses_rs1 \& exmem_valid \& exmem_reg_write \& (exmem_rd != 5'd0) \&/wire fwdA_mem = idex_uses_rs1 \& exmem_valid \& exmem_reg_write \&/"
"m6_no_rf_bypass|register file write-through removed|s/rv32i_regfile u_rf (/rv32i_regfile #(.BYPASS(0)) u_rf (/"
)
VFLAGS="--binary --assert --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Irtl"
escaped=0
printf "%-18s %-40s %-34s %s\n" "mutant" "what is broken" "caught by sim+trace?" "SVA assertions that fired"
for m in "${MUTANTS[@]}"; do
  IFS='|' read -r name desc expr <<< "$m"
  sed "$expr" rtl/rv32i_core_pipe.v > build/mut/$name.v
  if cmp -s rtl/rv32i_core_pipe.v build/mut/$name.v; then echo "$name: mutation did not apply"; escaped=$((escaped+1)); continue; fi
  iverilog -g2005 -Irtl -P tb_core.PRED=0 -o build/mut/$name.vvp $CORE_SRC $TB_SRC build/mut/$name.v 2>/dev/null
  caught=""
  for h in $PROGS; do n=$(basename $h .hex)
    r=$(timeout 60 vvp build/mut/$name.vvp +HEX=$h +TRACE=build/mut/$name.$n.trace +MAXCYC=100000 2>/dev/null | grep -a RESULT | cut -d' ' -f2)
    if [ "$r" != "PASS" ] || ! cmp -s build/mut/$n.model build/mut/$name.$n.trace; then caught="$caught ${n#hz_}"; fi
  done
  rm -rf build/mut/obj_$name
  verilator $VFLAGS --top-module tb_core -Mdir build/mut/obj_$name $CORE_SRC build/mut/$name.v sva/pipe_sva.sv $TB_SRC > build/mut/v_$name.log 2>&1
  fired="(build failed)"
  if [ -x build/mut/obj_$name/Vtb_core ]; then
    fired=$( (for h in hz_load hz_branch hz_fwd; do timeout 60 ./build/mut/obj_$name/Vtb_core +HEX=sw/prebuilt/hazards/$h.hex +MAXCYC=3000; done) 2>&1 \
             | grep -aoE "a_[A-Za-z0-9_]+" | sort -u | tr '\n' ' ')
    [ -z "$fired" ] && fired="-"
  fi
  [ -z "$caught" ] && { caught="NO  <-- escaped"; escaped=$((escaped+1)); } || caught="yes:$caught"
  printf "%-18s %-40s %-34s %s\n" "$name" "$desc" "$caught" "$fired"
done
echo; [ $escaped -eq 0 ] && echo "all mutants caught by simulation + trace comparison" || echo "$escaped mutant(s) escaped"
[ $escaped -eq 0 ]
