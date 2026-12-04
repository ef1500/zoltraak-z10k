/* karatsuba: 256x256 -> 512-bit carry-less multiply, recursive Karatsuba
   down to 32x32 leaves done with clmul + clmulh on the HALU (27 leaves
   instead of the schoolbook 64). xor has no carries, so the middle term is
   just (a0^a1)(b0^b1) ^ lo ^ hi. A chain of products feeds each result back
   in, and every 4th one is checked against the schoolbook product. */
#include "cm.h"
#define NW 8
#define NP 32

static void kara(u32 *r, const u32 *a, const u32 *b, u32 n)
{
    if (n == 1) {
        r[0] = clmul(a[0], b[0]);
        r[1] = clmulh(a[0], b[0]);
        return;
    }
    u32 h = n / 2, am[NW / 2], bm[NW / 2], mid[NW];
    kara(r, a, b, h);                              /* lo -> r[0 .. n) */
    kara(r + n, a + h, b + h, h);                  /* hi -> r[n .. 2n) */
    for (u32 i = 0; i < h; i++) { am[i] = a[i] ^ a[i + h]; bm[i] = b[i] ^ b[i + h]; }
    kara(mid, am, bm, h);
    for (u32 i = 0; i < n; i++) mid[i] ^= r[i] ^ r[n + i];
    for (u32 i = 0; i < n; i++) r[h + i] ^= mid[i];
}

static void school(u32 *r, const u32 *a, const u32 *b)
{
    for (u32 i = 0; i < 2 * NW; i++) r[i] = 0;
    for (u32 i = 0; i < NW; i++)
        for (u32 j = 0; j < NW; j++) {
            r[i + j] ^= clmul(a[i], b[j]);
            r[i + j + 1] ^= clmulh(a[i], b[j]);
        }
}

static u32 kernel(u32 r[4])
{
    u32 x[NW], y[NW], p[2 * NW], q[2 * NW], bad = 0, h = 0, pop = 0;
    for (u32 i = 0; i < NW; i++) { x[i] = rnd(); y[i] = rnd(); }
    for (u32 k = 0; k < NP; k++) {
        kara(p, x, y, NW);
        if ((k & 3) == 3) {
            school(q, x, y);
            for (u32 i = 0; i < 2 * NW; i++) bad += p[i] != q[i];
        }
        for (u32 i = 0; i < NW; i++) {             /* fold back in: x = lo ^ hi, y gets a nudge */
            x[i] = p[i] ^ p[NW + i];
            y[i] = rotl(y[i], 1) ^ p[i];
        }
        x[k & 7] |= 1;                             /* never let it go to zero */
        for (u32 i = 0; i < 2 * NW; i++) h = rotl(h, 3) ^ p[i];
        for (u32 v = p[2 * NW - 1]; v; v &= v - 1) pop++;
    }
    r[0] = h;
    r[1] = bad;
    r[2] = pop;
    r[3] = x[0] ^ y[NW - 1];
    return NP;
}
