#ifndef PASSES
#define PASSES 1
#endif
/* Multi-pass variant for the warm-up experiment.
 * Small branchy benchmark for the RV32I pipeline (no multiply/divide, no libc).
 * Four phases, each self-checked. main() returns 0 when everything is correct.
 */
#define PUTC (*(volatile unsigned int *)0x10000004)

static void putc_(char c) { PUTC = (unsigned int)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }

/* 1. insertion sort of 48 pseudo-random values (data-dependent branches) */
#define N 48
static unsigned int a[N];

static unsigned int lfsr_next(unsigned int x)
{
    unsigned int bit = ((x >> 0) ^ (x >> 2) ^ (x >> 3) ^ (x >> 5)) & 1u;
    return (x >> 1) | (bit << 15);
}

static int phase_sort(unsigned int seed)
{
    unsigned int x = seed, sum_before = 0, sum_after = 0;
    int i, j;
    for (i = 0; i < N; i++) {
        x = lfsr_next(x);
        a[i] = x;
        sum_before += x;
    }
    for (i = 1; i < N; i++) {
        unsigned int key = a[i];
        j = i - 1;
        while (j >= 0 && a[j] > key) {
            a[j + 1] = a[j];
            j--;
        }
        a[j + 1] = key;
    }
    for (i = 0; i < N; i++) {
        sum_after += a[i];
        if (i > 0 && a[i - 1] > a[i]) return 1;
    }
    return sum_before != sum_after;
}

/* 2. checksum: long, predictable loop */
static int phase_checksum(void)
{
    unsigned int c = 0;
    int i;
    for (i = 0; i < 200; i++) {
        c ^= (unsigned int)i;
        c = (c << 3) | (c >> 29);
        c += 0x9E37u;
    }
    return c != 0xB3DBF329u;
}

/* 3. Collatz step counts for 1..40 (irregular, data-dependent branches) */
static int phase_collatz(void)
{
    unsigned int n, total = 0, v;
    for (n = 1; n <= 40; n++) {
        v = n;
        while (v != 1) {
            if (v & 1u) v = (v << 1) + v + 1u;
            else v >>= 1;
            total++;
        }
    }
    return total != 709u;
}

/* 4. sieve of Eratosthenes up to 255: 54 primes */
static unsigned char sieve[256];

static int phase_sieve(void)
{
    int i, j, count = 0;
    for (i = 0; i < 256; i++) sieve[i] = 1;
    sieve[0] = 0;
    sieve[1] = 0;
    for (i = 2; i < 256; i++) {
        if (sieve[i]) {
            count++;
            for (j = i + i; j < 256; j += i) sieve[j] = 0;
        }
    }
    return count != 54;
}

int main(void)
{
    int err = 0, pass;
    for (pass = 0; pass < PASSES; pass++) {
        err += phase_sort(0xACE1u + (unsigned int)pass * 0x101u);   /* new data every pass */
        err += phase_checksum();
        err += phase_collatz();
        err += phase_sieve();
    }
    puts_(err ? "FAIL\n" : "PASS\n");
    return err;
}
