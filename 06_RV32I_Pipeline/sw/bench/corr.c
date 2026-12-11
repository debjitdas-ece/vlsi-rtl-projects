/* Correlated-branch microbenchmark for the gshare experiment.
 * Branch 1 depends on a pseudo-random bit; branch 2 tests exactly the same bit again, so its
 * outcome is fully determined by the outcome of branch 1 (and the history register holds it).
 * A per-PC predictor (BHT) cannot beat ~50 % on either; a predictor with global history can
 * get branch 2 almost always right. If gshare never wins here, the implementation is suspect.
 * Volatile accesses keep the compiler from merging or if-converting the two branches. */
#ifndef N
#define N 4000
#endif

static volatile unsigned int sink_a, sink_b, bit;

static unsigned int lfsr_next(unsigned int x)
{
    unsigned int b = ((x >> 0) ^ (x >> 2) ^ (x >> 3) ^ (x >> 5)) & 1u;
    return (x >> 1) | (b << 15);
}

int main(void)
{
    unsigned int x = 0xACE1u, a = 0, b = 0;
    int i;
    for (i = 0; i < N; i++) {
        x = lfsr_next(x);
        bit = x & 1u;
        if (bit) { a++; sink_a = a; }   /* branch 1: unpredictable from the PC alone */
        if (bit) { b++; sink_b = b; }   /* branch 2: same outcome as branch 1 */
    }
    return a != b;
}
