# gshare vs BHT: why did gshare lose, and what fixes it?

The delivered pipeline had a gshare predictor that was slightly *worse* than a plain 2-bit BHT on the C benchmark (CPI 1.121 vs 1.105). This note records the experiment that explains it. Everything here is reproducible with `make gshare` (about 10 minutes on one CPU; results are cached, so an interrupted run resumes).

## Result in one paragraph

The gshare implementation is correct: on a microbenchmark with correlated branches it halves the BHT's mispredicts (33.4% to 17.1%; the ideal is 16.7%). The loss on the benchmark came from *how the history enters the table index*, not from table size, training time or history lag. XOR-ing the history into the low PC bits makes neighbouring branches collide in the table whatever its size. Shifting the history into the top index bits removes the collisions: the correlated test goes back to about 17% for 4 to 8 history bits (at 4,096 entries), and on the benchmark the steady-state gap to the BHT shrinks from 2.5 points (11.8% vs 9.3%) to 0.4 points at best (9.7%). gshare still does not beat the BHT on this benchmark, and the CPI difference between the good gshare configurations and the BHT is under 0.01. The big step is static to dynamic (CPI 1.416 to about 1.10); which dynamic predictor you pick matters far less here.

## What was changed in the RTL

All new options default to the delivered behaviour, so the regression and the CPI table are unchanged.

| Parameter | Meaning | Default |
|---|---|---|
| `HIST` | global-history bits, independent of the table size (folded by XOR when longer than the index) | `IDX` |
| `SPEC` | 1 = history is updated at fetch with the predicted direction and repaired from a per-instruction snapshot when EX redirects the fetch | 0 |
| `HSHIFT` | left shift applied to the history before it is XOR-ed with the PC bits | 0 |

## Programs

| Program | What it is |
|---|---|
| `corr` | 4,000 iterations. Branch 1 tests a pseudo-random bit, branch 2 tests the same bit again, plus the loop branch. Branch 2 is fully determined by the history; branch 1 is unpredictable. Ideal: 2,000 mispredicts out of 12,000 (16.7%) |
| `corr_long` | the same with 40,000 iterations |
| `bench_p1` ... `bench_p16` | the C benchmark repeated 1 to 16 times, with new sort data on each pass |
| `bench` | the delivered single-pass benchmark |

Retire traces for the predictor variants were compared with the Python model (15 variant x program checks, no mismatches): predictors change timing only.

## Findings, in the order the questions were asked

1. **Can this gshare win at all? Yes (table V).** On `corr`, gshare with 2 history bits mispredicts 17.1% against the BHT's 33.4%. So the loss on the benchmark is not an implementation bug.
2. **Longer history is worse, even where correlation exists (table 1).** On `corr` with a non-speculative history and 64 entries, 1 to 3 history bits reach 17% to 18%, but 4 or more bits fall back to 34% to 40%. On the benchmark, every history length is worse than no history.
3. **It is not warm-up (tables 2 and 5).** Over 16 passes gshare improves (13.4% to 11.8%) but so does the BHT (10.2% to 9.3%), and the gap stays. A 10x longer correlated test barely changes the 4 to 8 bit results (23.9% to 23.5%, 21.8% to 21.5%).
4. **It is not table size (table 4).** With a speculative history, 64 to 4,096 entries give identical rates.
5. **The history lag matters only for close-together correlated branches (tables V and 3).** At 6 history bits on `corr`, a non-speculative history gives 34.3% and a speculative one 21.8%, because the branch just before is still in flight when the next is fetched. On the benchmark the speculative history changes the steady-state rate by at most 1.2 points (2.0 points on a single pass at 8 bits), and not always in the same direction.
6. **The cause: collisions in the low index bits (table 6).** The test's branches are a few instructions apart, so their PC bits differ only in the lowest index bits, which is where the history is XOR-ed in. Shifting the history into the top bits fixes `corr` (4,096 entries: 16.9% to 17.1% for 4 to 8 bits, against 20.8% to 23.9% before) and cuts the benchmark's single-pass rate (for example 12.7% to 11.2% with 2 history bits at 64 entries).
7. **What is left (table 7).** Steady-state mispredicts are 9.3% for the BHT and 9.7% to 10.8% for the top-bit gshare variants tested (CPI 1.107 against 1.109 to 1.115).

## All results

### V. Can this gshare win at all?  (correlated-branch microbenchmark, 4000 iterations, 64-entry table)

| predictor | mispredicts | mispredict rate | CPI |
|---|---|---|---|
| static not-taken | 7967 / 12000 | 66.4% | 1.249 |
| BHT | 4004 / 12000 | 33.4% | 1.150 |
| gshare, 2 history bits, non-speculative | 2052 / 12000 | 17.1% | 1.101 |
| gshare, 2 history bits, speculative | 2052 / 12000 | 17.1% | 1.101 |
| gshare, 6 history bits, non-speculative | 4111 / 12000 | 34.3% | 1.153 |
| gshare, 6 history bits, speculative | 2621 / 12000 | 21.8% | 1.115 |

### 1. History length (64-entry table, non-speculative history)

| history bits | benchmark mispredicts | benchmark CPI | correlated-microbenchmark mispredicts |
|---|---|---|---|
| BHT (no history) | 10.2% | 1.105 | 33.4% |
| 1 | 10.4% | 1.106 | 16.7% |
| 2 | 13.1% | 1.120 | 17.1% |
| 3 | 13.2% | 1.120 | 18.2% |
| 4 | 14.0% | 1.125 | 40.5% |
| 6 (default) | 13.4% | 1.121 | 34.3% |
| 8 | 16.6% | 1.138 | 35.8% |
| 10 | 15.4% | 1.132 | 34.2% |
| 12 | 16.7% | 1.139 | 35.1% |

### 2. Warm-up: repeat the benchmark (new sort data each pass), 64-entry table

Cumulative mispredict rate after N passes, and the steady-state rate over passes 9-16 only.

| predictor | 1 pass | 2 | 4 | 8 | 16 | passes 9-16 only | steady-state CPI |
|---|---|---|---|---|---|---|---|
| BHT | 10.2% | 10.2% | 10.0% | 9.8% | 9.6% | 9.3% | 1.107 |
| gshare, 6 bits, non-spec | 13.4% | 13.1% | 12.8% | 12.3% | 12.1% | 11.8% | 1.120 |
| gshare, 6 bits, spec | 13.3% | 13.5% | 13.3% | 12.9% | 12.6% | 12.3% | 1.123 |
| gshare, 4 bits, spec | 13.4% | 13.5% | 13.2% | 12.6% | 12.4% | 12.2% | 1.122 |
| gshare, 2 bits, spec | 12.7% | 11.9% | 11.7% | 11.5% | 11.2% | 11.0% | 1.116 |

### 3. Speculative vs non-speculative history (benchmark, 16 passes, steady state = passes 9-16)

| history bits | non-spec: steady mispredicts | spec: steady mispredicts | non-spec: 1-pass | spec: 1-pass |
|---|---|---|---|---|
| 1 | 9.5% | 9.5% | 10.4% | 10.5% |
| 2 | 11.5% | 11.0% | 13.1% | 12.7% |
| 3 | 12.9% | 12.6% | 13.2% | 13.0% |
| 4 | 12.1% | 12.2% | 14.0% | 13.4% |
| 6 | 11.8% | 12.3% | 13.4% | 13.3% |
| 8 | 14.4% | 13.2% | 16.6% | 14.6% |
| 10 | 14.2% | 13.6% | 15.4% | 14.8% |
| 12 | 14.7% | 14.7% | 16.7% | 16.5% |

BHT steady state over the same passes: 9.3% (CPI 1.107)

### 4. Table size vs history length (speculative history; cells are mispredict rates: correlated microbenchmark / benchmark, 1 pass)

| table entries | BHT (no history) | gshare, 2 history bits | 4 bits | 6 bits |
|---|---|---|---|---|
| 64 | 33.4% / 10.2% | 17.1% / 12.7% | 23.9% / 13.4% | 21.8% / 13.3% |
| 256 | 33.4% / 10.3% | 17.1% / 12.7% | 23.9% / 13.6% | 21.8% / 13.6% |
| 1024 | 33.4% / 10.3% | 17.1% / 12.7% | 23.9% / 13.6% | 21.8% / 13.6% |
| 4096 | 33.4% / 10.3% | 17.1% / 12.7% | 23.9% / 13.6% | 21.8% / 13.6% |

### 5. Is a longer history just slower to train?  (correlated microbenchmark, 64 entries, speculative history)

| history bits | 4,000 iterations | 40,000 iterations |
|---|---|---|
| BHT (no history) | 33.4% | 33.3% |
| 2 | 17.1% | 16.7% |
| 4 | 23.9% | 23.5% |
| 6 | 21.8% | 21.5% |
| 8 | 22.2% | 22.0% |

### 6. Where the history enters the index (speculative history; correlated microbenchmark / benchmark 1 pass, mispredict rate)

History xor-ed into the **low** PC bits (as in the table above), versus shifted into the **top** index bits so it cannot collide with neighbouring branches.

| table entries | history bits | low-bit xor | top-bit xor |
|---|---|---|---|
| 64 | 2 | 17.1% / 12.7% | 17.1% / 11.2% |
| 64 | 4 | 23.9% / 13.4% | 18.3% / 12.4% |
| 64 | 6 | 21.8% / 13.3% | 21.8% / 13.3% |
| 256 | 2 | 17.1% / 12.7% | 17.1% / 11.1% |
| 256 | 4 | 23.9% / 13.6% | 17.1% / 12.4% |
| 256 | 6 | 21.8% / 13.6% | 17.3% / 13.1% |
| 256 | 8 | 20.8% / 14.2% | 20.8% / 14.2% |
| 4096 | 2 | 17.1% / 12.7% | 17.1% / 11.1% |
| 4096 | 4 | 23.9% / 13.6% | 17.1% / 12.3% |
| 4096 | 6 | 21.8% / 13.6% | 17.0% / 13.1% |
| 4096 | 8 | 20.8% / 14.2% | 16.9% / 14.8% |
| 4096 | 10 | 19.0% / 16.3% | 17.3% / 16.0% |
| 4096 | 12 | 18.5% / 17.1% | 18.5% / 17.1% |

### 7. Steady state on the benchmark with the history in the top bits (passes 9-16)

| predictor | mispredicts | CPI |
|---|---|---|
| BHT, 64 entries | 9.3% | 1.107 |
| gshare, 64 entries, 6 bits, low-bit xor (original) | 11.8% | 1.120 |
| gshare, 256 entries, 2 bits, top-bit xor, non-speculative history | 9.7% | 1.109 |
| gshare, 256 entries, 2 bits, top-bit xor, speculative history | 9.8% | 1.110 |
| gshare, 256 entries, 4 bits, top-bit xor, non-speculative history | 10.8% | 1.115 |
| gshare, 256 entries, 4 bits, top-bit xor, speculative history | 10.5% | 1.113 |
| gshare, 4096 entries, 2 bits, top-bit xor, non-speculative history | 9.7% | 1.109 |
| gshare, 4096 entries, 2 bits, top-bit xor, speculative history | 9.8% | 1.110 |
| gshare, 4096 entries, 4 bits, top-bit xor, non-speculative history | 10.5% | 1.113 |
| gshare, 4096 entries, 4 bits, top-bit xor, speculative history | 10.2% | 1.112 |
| gshare, 4096 entries, 8 bits, top-bit xor, non-speculative history | 10.0% | 1.111 |
| gshare, 4096 entries, 8 bits, top-bit xor, speculative history | 9.8% | 1.110 |

### Sanity: retire traces identical to the Python model for predictor variants

15 predictor variants x programs checked, 0 mismatches; all programs reported PASS: True

## What this does and does not show

- **One benchmark and one synthetic test.** The benchmark is a single program with four phases. The results say nothing general about gshare.
- **Why a residual gap remains is not established.** A plausible explanation is that the benchmark's data-dependent branches (sort comparisons, Collatz parity, sieve) carry little correlation with other branches, so history adds contexts to train without adding information. I have not tested that.
- **Index functions.** Only XOR with the low bits and XOR with the top bits were tried. Concatenating history and PC bits (gselect) and hashing the PC were not.
- **Counters and sizes.** 2-bit counters starting at weakly not-taken, and one table organisation. Larger histories were folded by XOR.
- **Timing.** All CPI figures are cycle counts. Nothing here says what each predictor costs in clock speed.
