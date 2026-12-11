#!/usr/bin/env python3
"""gshare vs BHT experiment on the RV32I pipeline.  Usage: python3 scripts/gshare_experiment.py

Questions it answers (see docs/gshare_experiment.md for the write-up):
  V  Can this gshare win at all?          (correlated-branch microbenchmark)
  1  Does the history length matter?      (history length swept independently of table size)
  2  Is it warm-up, or steady state?      (benchmark repeated for 1..16 passes)
  3  Does the history lag matter?         (non-speculative vs speculative history with repair)
Also checks that no predictor variant changes a program's retire trace (timing only).
Needs iverilog and python3; the hex files are prebuilt in sw/prebuilt/.
"""
import os, re, subprocess, sys, filecmp, json, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
os.makedirs("build/exp", exist_ok=True)
SRC = ("rtl/rv32i_decode.v rtl/rv32i_alu.v rtl/rv32i_regfile.v rtl/rv32i_lsu.v rtl/bpred.v "
       "tb/mem_model.v tb/tb_core.v rtl/rv32i_core_pipe.v").split()
HEX = {"corr": "sw/prebuilt/experiment/corr.hex", "corrL": "sw/prebuilt/experiment/corr_long.hex", "bench": "sw/prebuilt/bench/bench.hex"}
for n in (1, 2, 4, 8, 16):
    HEX["p%d" % n] = "sw/prebuilt/experiment/bench_p%d.hex" % n

_built = {}
def build(pred, idx, hist, spec, sh=0):
    key = (pred, idx, hist, spec, sh)
    if key not in _built:
        out = "build/exp/p%d_i%d_h%d_s%d_sh%d.vvp" % key
        if not os.path.exists(out):
            subprocess.run(["iverilog", "-g2005", "-Irtl", "-P", "tb_core.PRED=%d" % pred, "-P", "tb_core.IDX=%d" % idx,
                            "-P", "tb_core.HIST=%d" % hist, "-P", "tb_core.SPEC=%d" % spec,
                            "-P", "tb_core.HSHIFT=%d" % sh, "-o", out] + SRC, check=True)
        _built[key] = out
    return _built[key]

CACHE_FILE = "build/exp/cache.json"
_cache = json.load(open(CACHE_FILE)) if os.path.exists(CACHE_FILE) else {}
BUDGET = float(os.environ.get("EXP_BUDGET", "1e9"))      # seconds; lets the run be split into chunks
T0 = time.time()

def run(pred, idx, hist, spec, prog, trace=None, sh=0):
    key = "%d,%d,%d,%d,%s" % (pred, idx, hist, spec, prog) + (",sh%d" % sh if sh else "")
    if trace is None and key in _cache: return _cache[key]
    if time.time() - T0 > BUDGET:
        json.dump(_cache, open(CACHE_FILE, "w")); print("INCOMPLETE: time budget reached, run again to continue"); sys.exit(3)
    x = _run(pred, idx, hist, spec, prog, trace, sh)
    if trace is None:
        _cache[key] = x
        json.dump(_cache, open(CACHE_FILE, "w"))
    return x

def _run(pred, idx, hist, spec, prog, trace=None, sh=0):
    vvp = build(pred, idx, hist, spec, sh)
    cmd = ["vvp", vvp, "+HEX=" + HEX[prog], "+MAXCYC=3000000"]
    if trace: cmd.append("+TRACE=" + trace)
    txt = subprocess.run(cmd, capture_output=True, text=True).stdout
    m = re.search(r"RESULT (\w+) tohost=0x(\w+) cycles=(\d+) instret=(\d+) CPI=\S+ branches=(\d+) mispredicts=(\d+)", txt)
    if not m: raise RuntimeError("no RESULT for %s on %s" % ((pred, idx, hist, spec), prog))
    return dict(ok=(m.group(1) == "PASS"), cycles=int(m.group(3)), instret=int(m.group(4)),
                br=int(m.group(5)), mp=int(m.group(6)))

# every (config, program) this script needs, computed in parallel
IDX = 6
def cfgs():
    c = {("BHT", 1, IDX, IDX, 0)}
    for h in (1, 2, 3, 4, 6, 8, 10, 12):
        for s in (0, 1): c.add(("g", 2, IDX, h, s))
    return c
jobs = []
WARMUP_ROWS = {(1, IDX, 0), (2, 6, 0), (2, 6, 1), (2, 4, 1), (2, 2, 1)}      # rows of table 2 need passes 2 and 4 too
for (_, p, i, h, s) in cfgs():
    progs = ["corr", "bench", "p1", "p8", "p16"]
    if (p, h, s) in WARMUP_ROWS: progs += ["p2", "p4"]
    for prog in progs:
        jobs.append((p, i, h, s, prog))
for p in (0,):
    for prog in ("corr", "bench"): jobs.append((0, IDX, IDX, 0, prog))
T4_IDX, T4_HIST = (6, 8, 10, 12), (2, 4, 6)
for i in T4_IDX:
    for h in T4_HIST:
        for prog in ("corr", "p1"): jobs.append((2, i, h, 1, prog))
    for prog in ("corr", "p1"): jobs.append((1, i, i, 0, prog))
R = {}
for j in sorted(set(jobs)):
    R[j] = run(*j)
def r(pred, hist, spec, prog, idx=IDX): return R[(pred, idx, hist, spec, prog)]
def pct(x): return "%.1f%%" % (100.0 * x["mp"] / x["br"])
def cpi(x): return "%.3f" % (x["cycles"] / x["instret"])
def steady(pred, hist, spec, lo="p8", hi="p16"):
    a, b = r(pred, hist, spec, lo), r(pred, hist, spec, hi)
    return dict(mp=b["mp"] - a["mp"], br=b["br"] - a["br"], cycles=b["cycles"] - a["cycles"], instret=b["instret"] - a["instret"])
all_ok = all(x["ok"] for x in R.values())

print("## V. Can this gshare win at all?  (correlated-branch microbenchmark, 4000 iterations, 64-entry table)\n")
print("| predictor | mispredicts | mispredict rate | CPI |\n|---|---|---|---|")
print("| static not-taken | %d / %d | %s | %s |" % (r(0, IDX, 0, "corr")["mp"], r(0, IDX, 0, "corr")["br"], pct(r(0, IDX, 0, "corr")), cpi(r(0, IDX, 0, "corr"))))
b = r(1, IDX, 0, "corr"); print("| BHT | %d / %d | %s | %s |" % (b["mp"], b["br"], pct(b), cpi(b)))
for h in (2, 6):
    for s in (0, 1):
        g = r(2, h, s, "corr"); print("| gshare, %d history bits, %s | %d / %d | %s | %s |" % (h, "speculative" if s else "non-speculative", g["mp"], g["br"], pct(g), cpi(g)))

print("\n## 1. History length (64-entry table, non-speculative history)\n")
print("| history bits | benchmark mispredicts | benchmark CPI | correlated-microbenchmark mispredicts |\n|---|---|---|---|")
bb = r(1, IDX, 0, "bench"); bc = r(1, IDX, 0, "corr")
print("| BHT (no history) | %s | %s | %s |" % (pct(bb), cpi(bb), pct(bc)))
for h in (1, 2, 3, 4, 6, 8, 10, 12):
    g, c = r(2, h, 0, "bench"), r(2, h, 0, "corr")
    print("| %d%s | %s | %s | %s |" % (h, " (default)" if h == 6 else "", pct(g), cpi(g), pct(c)))

print("\n## 2. Warm-up: repeat the benchmark (new sort data each pass), 64-entry table\n")
print("Cumulative mispredict rate after N passes, and the steady-state rate over passes 9-16 only.\n")
print("| predictor | 1 pass | 2 | 4 | 8 | 16 | passes 9-16 only | steady-state CPI |\n|---|---|---|---|---|---|---|---|")
def row(label, pred, hist, spec):
    cells = [pct(r(pred, hist, spec, "p%d" % n)) for n in (1, 2, 4, 8, 16)]
    st = steady(pred, hist, spec)
    print("| %s | %s | %s | %s |" % (label, " | ".join(cells), pct(st), "%.3f" % (st["cycles"] / st["instret"])))
row("BHT", 1, IDX, 0)
row("gshare, 6 bits, non-spec", 2, 6, 0)
row("gshare, 6 bits, spec", 2, 6, 1)
row("gshare, 4 bits, spec", 2, 4, 1)
row("gshare, 2 bits, spec", 2, 2, 1)

print("\n## 3. Speculative vs non-speculative history (benchmark, 16 passes, steady state = passes 9-16)\n")
print("| history bits | non-spec: steady mispredicts | spec: steady mispredicts | non-spec: 1-pass | spec: 1-pass |\n|---|---|---|---|---|")
for h in (1, 2, 3, 4, 6, 8, 10, 12):
    print("| %d | %s | %s | %s | %s |" % (h, pct(steady(2, h, 0)), pct(steady(2, h, 1)), pct(r(2, h, 0, "p1")), pct(r(2, h, 1, "p1"))))
sb = steady(1, IDX, 0)
print("\nBHT steady state over the same passes: %s (CPI %.3f)" % (pct(sb), sb["cycles"] / sb["instret"]))

print("\n## 4. Table size vs history length (speculative history; cells are mispredict rates: correlated microbenchmark / benchmark, 1 pass)\n")
print("| table entries | BHT (no history) | gshare, 2 history bits | 4 bits | 6 bits |\n|---|---|---|---|---|")
for i in T4_IDX:
    cells = ["%s / %s" % (pct(r(1, i, 0, "corr", i)), pct(r(1, i, 0, "p1", i)))]
    for h in T4_HIST:
        cells.append("%s / %s" % (pct(r(2, h, 1, "corr", i)), pct(r(2, h, 1, "p1", i))))
    print("| %d | %s |" % (1 << i, " | ".join(cells)))

# 5. is the cost of a longer history just training time?  same correlated test, 10x longer (40,000 iterations)
T5_H = (2, 4, 6, 8)
for h in T5_H:
    for s_ in (1,): R[(2, IDX, h, s_, "corrL")] = run(2, IDX, h, s_, "corrL")
R[(1, IDX, IDX, 0, "corrL")] = run(1, IDX, IDX, 0, "corrL")
print("\n## 5. Is a longer history just slower to train?  (correlated microbenchmark, 64 entries, speculative history)\n")
print("| history bits | 4,000 iterations | 40,000 iterations |\n|---|---|---|")
print("| BHT (no history) | %s | %s |" % (pct(r(1, IDX, 0, "corr")), pct(r(1, IDX, 0, "corrL"))))
for h in T5_H:
    a = r(2, h, 1, "corr") if (2, IDX, h, 1, "corr") in R else run(2, IDX, h, 1, "corr")
    print("| %d | %s | %s |" % (h, pct(a), pct(r(2, h, 1, "corrL"))))

# 6/7. Where does the history go in the index?  xor into the low PC bits (shift 0) vs the top index bits
def rr(pred, idx, hist, spec, prog, sh=0): return run(pred, idx, hist, spec, prog, sh=sh)
print("\n## 6. Where the history enters the index (speculative history; correlated microbenchmark / benchmark 1 pass, mispredict rate)\n")
print("History xor-ed into the **low** PC bits (as in the table above), versus shifted into the **top** index bits so it cannot collide with neighbouring branches.\n")
print("| table entries | history bits | low-bit xor | top-bit xor |\n|---|---|---|---|")
for i, hs in ((6, (2, 4, 6)), (8, (2, 4, 6, 8)), (12, (2, 4, 6, 8, 10, 12))):
    for h in hs:
        lo = (rr(2, i, h, 1, "corr"), rr(2, i, h, 1, "p1"))
        hi = (rr(2, i, h, 1, "corr", i - h), rr(2, i, h, 1, "p1", i - h))
        print("| %d | %d | %s / %s | %s / %s |" % (1 << i, h, pct(lo[0]), pct(lo[1]), pct(hi[0]), pct(hi[1])))
print("\n## 7. Steady state on the benchmark with the history in the top bits (passes 9-16)\n")
print("| predictor | mispredicts | CPI |\n|---|---|---|")
def st(label, pred, idx, hist, spec, sh):
    a, b = rr(pred, idx, hist, spec, "p8", sh), rr(pred, idx, hist, spec, "p16", sh)
    d = dict(mp=b["mp"]-a["mp"], br=b["br"]-a["br"], cycles=b["cycles"]-a["cycles"], instret=b["instret"]-a["instret"])
    print("| %s | %s | %.3f |" % (label, pct(d), d["cycles"] / d["instret"]))
st("BHT, 64 entries", 1, 6, 6, 0, 0)
st("gshare, 64 entries, 6 bits, low-bit xor (original)", 2, 6, 6, 0, 0)
for (i, h) in ((8, 2), (8, 4), (12, 2), (12, 4), (12, 8)):
    for sp in (0, 1):
        st("gshare, %d entries, %d bits, top-bit xor, %s history" % (1 << i, h, "speculative" if sp else "non-speculative"), 2, i, h, sp, i - h)

# ---- correctness: predictor variants may change timing, never the retire trace ----
print("\n## Sanity: retire traces identical to the Python model for predictor variants\n")
bad = 0; n = 0
for prog in ("corr", "p1", "p4"):
    model = "build/exp/%s.model" % prog
    subprocess.run(["python3", "model/rv32i_ref.py", HEX[prog], "--trace", model], capture_output=True)
    for (p, h, s) in ((1, IDX, 0), (2, 1, 0), (2, 6, 1), (2, 12, 1), (2, 12, 0)):
        t = "build/exp/%s_%d_%d_%d.trace" % (prog, p, h, s)
        x = run(p, IDX, h if p == 2 else IDX, s, prog, trace=t)
        n += 1
        if not (x["ok"] and filecmp.cmp(model, t, shallow=False)): bad += 1; print("MISMATCH", prog, p, h, s)
print("%d predictor variants x programs checked, %d mismatches; all programs reported PASS: %s" % (n, bad, all_ok))
sys.exit(0 if (bad == 0 and all_ok) else 1)
