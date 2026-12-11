# 06 · RV32I 5-stage pipeline

A 5-stage RV32I core (IF · ID · EX · MEM · WB) with data forwarding, a load-use stall, branch prediction (static, 2-bit BHT, gshare) and a single-cycle reference core with the same ports. Every program runs on all four core configurations and each retire trace is compared line by line with an independent Python model.

**Result: 8 / 8 regression checks pass** (`make test`, about 30 s). That covers 180 program runs (45 programs × 4 core configurations, all matching the model), 3 SVA runs over all 45 programs, and lint. The pipeline's CPI on the C benchmark is **1.105** with the 2-bit BHT versus 1.416 with static not-taken.

## Quick start

```bash
make test          # or: bash scripts/run_all.sh
make mutants       # inject 6 pipeline bugs and check they are caught
make gshare        # predictor experiment (about 10 minutes); see docs/gshare_experiment.md
```

Needs `iverilog` (11+), `verilator` (5.0+) and `python3`. The hex files are prebuilt, so no RISC-V compiler is needed. To rebuild them: `sudo apt install gcc-riscv64-unknown-elf`, then `make sw` (hazard tests and benchmark) and `make rvtests` (needs network).

## Contents

```
06_RV32I_Pipeline/
├── rtl/
│   ├── rv32i_core_pipe.v    5-stage pipeline (PRED = 0 / 1 / 2)
│   ├── rv32i_core_1cyc.v    single-cycle reference core (same ports)
│   ├── rv32i_decode.v  rv32i_alu.v  rv32i_regfile.v  rv32i_lsu.v   shared blocks
│   └── bpred.v              static / 2-bit BHT / gshare predictor
├── tb/                      tb_core.v (runs one program, prints CPI), mem_model.v
├── model/rv32i_ref.py       instruction-level Python reference model
├── sva/pipe_sva.sv          hazard and control assertions (bind)
├── docs/gshare_experiment.md   predictor experiment: why gshare lost to the BHT, and what fixes it
├── sw/
│   ├── hazards/             4 directed hazard tests (assembly)
│   ├── bench/               crt0.S + bench.c (self-checking C benchmark), corr.c / bench_n.c (predictor experiment)
│   ├── env/                 minimal test environment (memory-mapped tohost)
│   └── prebuilt/            hex files: hazards, bench, riscv-tests rv32ui, experiment
└── scripts/                 run_all.sh, mutation.sh, gshare_experiment.py, build_sw.sh, build_rvtests.sh
```

## Architecture

```mermaid
flowchart LR
  IF["IF<br/>PC, imem<br/>predict + pre-decode"] --> ID["ID<br/>decode<br/>regfile read"]
  ID --> EX["EX<br/>ALU, forwarding<br/>branch resolve"]
  EX --> MEM["MEM<br/>dmem load / store"]
  MEM --> WB["WB<br/>regfile write<br/>retire"]
  EX -. "redirect + flush (2 cycles)" .-> IF
  MEM -. "forward" .-> EX
  WB -. "forward" .-> EX
  ID -. "load-use stall" .-> IF
```

- **ISA:** all of RV32I except ECALL, EBREAK and CSR instructions. FENCE is a NOP. No M or C extensions, no traps.
- **Memory:** a 64 KB RAM model with a combinational instruction port and a combinational data read port, so a load's data is available in the MEM stage. Two memory-mapped locations: a store to `0x10000000` ends the run (value 1 = PASS) and a store to `0x10000004` prints a character.
- **Control flow:** branches are predicted in IF by pre-decoding the fetched word (target = PC + immediate, so no BTB is needed) and resolved in EX. JAL is redirected in IF with no penalty. JALR is resolved in EX.

## Hazards and how each is handled

| Hazard | Mechanism | Cost |
|---|---|---|
| ALU result needed by the next instruction | forward EX/MEM into EX | 0 |
| ALU result needed two instructions later | forward MEM/WB into EX | 0 |
| Result needed three instructions later | register file is write-through (WB to ID in the same cycle) | 0 |
| Load result needed by the next instruction | 1-cycle stall: PC and IF/ID held, bubble into EX | 1 cycle |
| Mispredicted branch | flush IF/ID and ID/EX, redirect PC from EX | 2 cycles |
| JALR | resolved in EX, flush as above | 2 cycles |
| JAL | redirected in IF | 0 |
| x0 as a source | never forwarded and never written | 0 |
| Wrong-path stores | cannot happen: a branch resolves in EX, before younger instructions reach MEM | 0 |

CPI follows directly from the table. On the benchmark, `cycles = instructions + load-use stalls + 2 × flushes + 4` (the 4 is pipeline fill, drain and reset). For the 2-bit BHT that is 15,112 + 784 + 2 × 402 + 4 = 16,704, which is exactly what the simulation reports.

## Branch prediction

| `PRED` | Predictor | Index |
|---|---|---|
| 0 | static not-taken | none |
| 1 | 2-bit saturating counters, 64 entries, start weakly not-taken | PC[7:2] |
| 2 | gshare, 64 entries | PC[7:2] xor 6-bit global history |

The index used at fetch travels down the pipeline and is used again for the update, so the update always hits the same counter. By default the global history is updated when a branch resolves in EX (non-speculative), so it lags fetch by the branches still in flight. Three optional parameters (defaults keep this behaviour): `HIST` sets the history length independently of the table size, `SPEC=1` updates the history at fetch and repairs it on a redirect, and `HSHIFT` moves the history up in the index before the XOR with the PC bits.

### Why gshare lost to the BHT, and what fixes it

With the default settings gshare (CPI 1.121) is slightly worse than the BHT (1.105). The experiment in [`docs/gshare_experiment.md`](docs/gshare_experiment.md) shows it is not a bug: on a correlated-branch microbenchmark gshare halves the BHT's mispredicts (33.4% to 17.1%). Table size, training time and history lag were each tested and ruled out as the cause on the benchmark. The cause was the history being XOR-ed into the low PC bits, where neighbouring branches collide whatever the table size. Shifting the history into the top index bits (`HSHIFT`) restores about 17% on the correlated test and cuts the benchmark's steady-state gap to the BHT from 2.5 points to 0.4 points at best. gshare still does not beat the BHT on this benchmark, and the CPI difference between the good configurations is under 0.01.

## Verification

| Layer | What it does |
|---|---|
| Trace comparison | Every program runs on the single-cycle core and on the pipeline with all 3 predictors. Each retired instruction (PC, instruction word, destination register, value written) is compared with the Python model's trace. Any difference fails the run. |
| Directed hazard tests | `hz_fwd` (forwarding, x0, newest-producer-wins), `hz_load` (load-use, store-to-load, sub-word loads and stores), `hz_branch` (all 6 conditions with signed and unsigned edges, wrong-path side effects, loops, alternating and period-3 patterns), `hz_jump` (JAL/JALR link values, load-use into JALR, call/return). Each also checks its own results and reports PASS through `tohost`. |
| riscv-tests | 40 programs from the official `rv32ui` suite, built against this project's minimal environment. `fence_i` and `ma_data` are skipped (self-modifying code and misaligned access are not supported). |
| C benchmark | Four self-checked phases: insertion sort, checksum, Collatz steps, sieve. The expected values were computed independently in Python. 15,112 instructions, 3,915 branches. |
| SVA | Assertions bound onto the pipeline (list below), run under Verilator over all 45 programs for each predictor. |
| Bug injection | `make mutants` breaks the pipeline six ways and checks each is caught (table below). |

**Assertions (`sva/pipe_sva.sv`):** no instruction reaches EX needing a register that a load in MEM has not fetched (the "no stale register after a load" invariant); a stall freezes the PC and inserts a bubble; a redirect kills both younger instructions and never coincides with a stall; a mispredicted branch always redirects; memory is only written by a valid instruction; forwarding is selected whenever an operand matches an older producer; x0 is never a forwarding source; x0 never appears as a written value; and the register file's write-through works (pipeline variant). Cover properties check that stalls, redirects and both forwarding paths actually occur.

### Bug injection

| Mutant | What is broken | Caught by simulation + trace | SVA that fired |
|---|---|---|---|
| m1 | EX/MEM forwarding removed | yes | `a_fwdA_mem_selected`, `a_fwdB_mem_selected` |
| m2 | MEM/WB forwarding removed | yes | `a_fwdA_wb_selected`, `a_fwdB_wb_selected` |
| m3 | load-use stall removed | yes | `a_no_stale_load_rs1`, `a_no_stale_load_rs2` |
| m4 | mispredicted branches do not flush | yes | `a_mispredict_redirects` |
| m5 | x0 allowed as a forwarding source | yes | `a_no_fwd_from_x0_mem` |
| m6 | register file write-through removed | yes | none (the assertion is disabled when the bypass is parameterised off; the trace comparison catches it) |

## Results

| Check | Result |
|---|---|
| Lint (Verilator `-Wall`), pipeline and single-cycle core | clean |
| Directed hazard tests, 4 programs × 4 cores | 16 / 16, trace identical to model |
| C benchmark, 1 program × 4 cores | 4 / 4, trace identical to model |
| riscv-tests rv32ui, 40 programs × 4 cores | 160 / 160, trace identical to model |
| SVA, 45 programs, one run per predictor | 3 / 3, no assertion failed |
| **Total** | **8 / 8 checks (180 program runs, all matching the model)** |

### CPI on the C benchmark

| Core | Cycles | CPI | Mispredicts / branches | Load-use stalls |
|---|---|---|---|---|
| single-cycle (reference) | 15,113 | 1.000 | n/a | n/a |
| pipeline, static not-taken | 21,412 | 1.416 | 2,755 / 3,915 (70.4 %) | 784 |
| pipeline, 2-bit BHT | 16,704 | 1.105 | 401 / 3,915 (10.2 %) | 784 |
| pipeline, gshare | 16,948 | 1.121 | 523 / 3,915 (13.4 %) | 784 |

CPI is cycles divided by retired instructions (15,112), including pipeline fill and drain.

## Limitations

- **Scope of the ISA.** RV32I only: no M or C extensions, no CSRs, traps or interrupts, and no misaligned access. FENCE is a NOP.
- **Reference model.** The Python model was written for this project and shares its author's reading of the spec. The riscv-tests programs give independent coverage, but they run in a trimmed environment (no CSRs, memory-mapped pass/fail), and Spike has not been used.
- **Memory.** Instruction and data memories are asynchronous-read arrays with no wait states, which is simple to simulate but not a drop-in for synchronous block RAM. The program and data share one array, so self-modifying code is possible but untested.
- **Timing is unmeasured.** Branch prediction pre-decodes the fetched word and adds the immediate in IF, which lengthens the fetch path. No synthesis or STA has been run on the core yet.
- **Predictor.** Direction only (the target comes from the instruction bits). The default gshare has 64 entries, a 6-bit non-speculative history XOR-ed into the low PC bits, and is slightly worse than the BHT on this benchmark (1.121 vs 1.105). The experiment in `docs/gshare_experiment.md` traces that to collisions in the low index bits and narrows the gap, but even the best gshare configuration tried does not beat the BHT here. Why a residual gap remains is not established.
- **One benchmark.** CPI figures come from a single 15 k-instruction program with four phases and should not be read as general performance.
- **Assertions run under Verilator only.** The register-file write-through assertion is disabled when `BYPASS` is 0, which is why mutant m6 shows no SVA hit.
- **Wrong-path fetches beyond the 64 KB RAM return zero** (a NOP) and are flushed before they matter.

## Notes

- riscv-tests are BSD-3-Clause, from <https://github.com/riscv-software-src/riscv-tests>. The prebuilt `rv32ui` hex files were built from them with this project's environment (`sw/env/riscv_test.h`).
- Waveforms: add `$dumpfile("x.vcd"); $dumpvars(0, tb_core);` to `tb/tb_core.v`, run `vvp`, then `gtkwave x.vcd`. VCD files are git-ignored.
