# Interview sheet: RV32I 5-stage pipeline

Project folder: `06_RV32I_Pipeline/`

## What I built

- A 5-stage RV32I core (IF, ID, EX, MEM, WB) with forwarding, a load-use stall and three branch predictors (static not-taken, 2-bit BHT, gshare), plus a single-cycle reference core with the same ports.
- A verification flow around it: a Python instruction-level model, retire-trace comparison on every program, 4 directed hazard tests, 40 official `riscv-tests` rv32ui programs, a self-checking C benchmark, SVA hazard invariants, and a script that injects six bugs to check the tests can fail.
- Result: 180 program runs match the model, and the benchmark CPI drops from 1.416 (static not-taken) to 1.105 (2-bit BHT).

## Three design decisions

1. **Predict in IF by pre-decoding the fetched word, resolve in EX.** The branch target is PC plus the immediate from the instruction bits, so I need a direction predictor but no BTB. JAL is redirected in IF at zero cost. The price is a longer fetch path (instruction read, decode, add, PC mux), and I have not measured that timing yet. A mispredict costs 2 cycles because IF and ID both hold wrong-path instructions when the branch resolves in EX.
2. **Forward from EX/MEM and MEM/WB, make the register file write-through, and stall only for load-use.** Three forwarding sources cover distances 1, 2 and 3 with no stall. A load's data does not exist until MEM, so the one case forwarding cannot fix is a consumer directly after a load: that costs exactly one bubble. I carry each instruction's "uses rs1/rs2" flags into EX so forwarding does not trigger on register fields an instruction does not read (LUI, for example).
3. **Carry the predictor index down the pipeline.** The counter used at fetch is updated when the branch resolves, so I store the index with the instruction instead of recomputing it from the PC and the history at update time (the global history will have moved on by then). The history itself is updated non-speculatively in EX, which is simple but lags fetch.

## A bug I hit and how I found it

My first single-cycle core reused the register file with its write-through bypass, which the pipeline needs. Verilator's lint flagged a circular combinational path. It was real: for an instruction like `addi x1, x1, 1`, the ALU result fed the write data, which the bypass fed straight back into the read port that feeds the ALU. In simulation that is a combinational loop, not just a lint warning.

The fix was a `BYPASS` parameter on the register file: on for the pipeline, where writes happen a stage later, and off for the single-cycle core, where the read happens before the write at the clock edge. The pipelined core never had the loop because the write comes from the WB stage's registers.

Lesson: lint is worth running before simulating, and a structure that is correct in one microarchitecture can be a loop in another.

## What I would improve

- **Timing.** Run the core through synthesis and STA (Phase 5) to see what the IF pre-decode path actually costs, and consider moving JAL or branch redirect to ID to shorten it.
- **Branch predictor.** My predictor experiment (`docs/gshare_experiment.md`) fixed most of the gshare problem but not all of it: moving the history into the top index bits brings gshare within 0.4 points of the BHT in steady state, but not ahead. Next: benchmarks with real cross-branch correlation, a gselect or hashed index, a tournament predictor, and a BTB.
- **Independent reference.** Run the same programs on Spike, since my Python model shares my reading of the spec.
- **Memory.** A synchronous-read memory (block RAM) would add fetch latency and make load-use a 2-cycle stall, so I'd redo the hazard analysis for that.
- **ISA scope.** M extension, CSRs and traps, and misaligned access (I skipped `ma_data` and `fence_i` from riscv-tests for that reason).

## A second story: why did gshare lose to the BHT?

1. gshare (CPI 1.121) was slightly worse than the 2-bit BHT (1.105) on my benchmark, which looked wrong.
2. First I checked the implementation could win at all. A microbenchmark where one branch repeats the same test as the one before it gave gshare 17.1% mispredicts against the BHT's 33.4% (ideal 16.7%). So it was not a bug.
3. Then I tested the obvious causes one at a time: table size (64 to 4,096 entries gave identical rates), warm-up (16 passes, and a 10x longer test, left the gap in place), and history lag (a speculative history with repair helped the correlated test but not the benchmark).
4. The cause was where the history entered the index. I XOR-ed it into the low PC bits, and the branches in a small loop are only a few words apart, so they collide in the table whatever its size. Shifting the history into the top bits restored about 17% on the correlated test and cut the steady-state gap to the BHT from 2.5 points to 0.4 points.
5. gshare still does not beat the BHT on my benchmark. I think its data-dependent branches carry little cross-branch correlation, but I did not test that.

The lesson: I listed four plausible causes, and the measurements ruled out three of them before I found the real one.

## Questions to be ready for

**Why does a load-use hazard need a stall when forwarding exists?** Forwarding moves a value that already exists. A load's data comes out of memory in MEM, one stage after the consumer would need it in EX, so no wire can deliver it in time. One bubble is the minimum.

**Why is the branch penalty 2 cycles here?** The branch resolves in EX. By then the next two instructions (in IF and ID) are wrong-path and are flushed. Resolving in ID would cut it to 1 cycle at the cost of a longer ID stage and forwarding into the comparator.

**How do you compute CPI?** CPI = 1 + (load-use stalls + 2 × flushes) / instructions, plus a few cycles of fill and drain. On my benchmark, `cycles = 15,112 + 784 + 2 × 402 + 4 = 16,704` for the BHT, matching the simulation exactly.

**Why does the register file need write-through?** An instruction reading a register in ID in the same cycle the producer writes it in WB would otherwise read the old value. Write-through (forwarding inside the register file) handles that distance-3 case with no extra hazard logic.

**How do you know the forwarding is right?** Three independent things: directed tests that target each bypass case, trace comparison against a separate model on 45 programs, and bug injection. Removing either forwarding path, the stall, the flush, the x0 rule or the write-through each makes the tests fail.

**What does SVA add on top of simulation?** It checks control invariants every cycle, even on cycles where a wrong value would not change the program's result, such as "a mispredicted branch always redirects" or "no instruction reaches EX needing a register a load has not fetched". It cannot judge data correctness without a reference, which is why the trace comparison is there too.

**Why does gshare use the global history?** Some branches are decided by the outcome of earlier branches (two tests of the same condition, or nested conditions). A per-PC counter cannot see that; indexing with recent outcomes can.

**What is wrong with gshare in a small loop?** XOR-ing the history into the low PC bits makes branches that sit a few instructions apart collide in the table, which wipes out the correlation. I fixed it by moving the history into the high index bits.

**What is a structural hazard here?** None: instruction and data memory have separate ports and the register file has two read ports and one write port. A shared single-port memory would need a stall.
