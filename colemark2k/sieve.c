/* sieve: segmented sieve of Eratosthenes. Small primes below 1024 first
   (odd-only bitset), then an 8192-wide window starting at a random base
   below ~1M, odd-only bitset again. The first odd multiple of each prime in
   the window needs a % (libgcc), the marking is all shifts and ors. Then a
   counting pass: primes, their sum, twin pairs, the last one. */
#include "cm.h"
#define SMALL 1024
#define WIN 8192

static u32 sm[SMALL / 64];          /* bit k = 2k+1 is composite */
static u32 seg[WIN / 64];           /* bit k = base+2k+1 is composite */
static u32 sp[SMALL / 4], nsp;

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < SMALL / 64; i++) sm[i] = 0;
    for (u32 i = 0; i < WIN / 64; i++) seg[i] = 0;
    nsp = 0;
    for (u32 i = 3; i < SMALL; i += 2) {
        u32 k = i >> 1;
        if ((sm[k >> 5] >> (k & 31)) & 1) continue;
        sp[nsp++] = i;
        for (u32 j = i * i; j < SMALL; j += 2 * i) sm[(j >> 1) >> 5] |= 1u << ((j >> 1) & 31);
    }
    u32 base = (rnd() & 0x7FFFE) + SMALL;          /* even, and base+WIN < 1024^2 */
    for (u32 p = 0; p < nsp; p++) {
        u32 q = sp[p], m = q * q;
        if (m < base) {
            m = base + q - base % q;               /* first multiple above base */
            if (!(m & 1)) m += q;                  /* odd multiples only */
        }
        for (; m < base + WIN; m += 2 * q) {
            u32 k = (m - base) >> 1;
            seg[k >> 5] |= 1u << (k & 31);
        }
    }
    u32 count = 0, sum = 0, twins = 0, last = 0;
    for (u32 k = 0; k < WIN / 2; k++)
        if (!((seg[k >> 5] >> (k & 31)) & 1)) {
            u32 v = base + 2 * k + 1;
            count++;
            sum += v;
            if (last == v - 2) twins++;
            last = v;
        }
    r[0] = count;
    r[1] = sum;
    r[2] = twins;
    r[3] = last ^ base;
    return WIN + SMALL;
}
