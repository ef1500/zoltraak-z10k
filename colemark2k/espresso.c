/* espresso-like: two-level logic minimization. Cubes over 7 inputs in
   positional notation (2 bits per variable: 01 = x', 10 = x, 11 = don't
   care), one cube per word. Quine-McCluskey merging of distance-1 cubes to
   find the primes, then single-cube containment and a literal count. */
#include "cm.h"
#define NV 7
#define CAP 160
#define FULLC ((1u << (2 * NV)) - 1)

static u32 cov[CAP], nxt[CAP], used[CAP], prime[CAP];
static u32 nc, nn, np, overflow;

static u32 minterm(u32 m)
{
    u32 c = 0;
    for (u32 k = 0; k < NV; k++) c |= ((m >> k) & 1 ? 2u : 1u) << (2 * k);
    return c;
}

/* differ in exactly one variable, specified both ways */
static inline u32 adjacent(u32 a, u32 b)
{
    u32 x = a ^ b, lo = x & 0x5555u;
    return lo && !(lo & (lo - 1)) && x == (lo | (lo << 1));
}

static void add(u32 *list, u32 *n, u32 c)
{
    for (u32 i = 0; i < *n; i++)
        if (list[i] == c) return;
    if (*n == CAP) { overflow++; return; }
    list[(*n)++] = c;
}

static u32 literals(u32 c)
{
    u32 n = 0;
    for (u32 k = 0; k < NV; k++) n += ((c >> (2 * k)) & 3) != 3;
    return n;
}

static u32 kernel(u32 r[4])
{
    nc = nn = np = overflow = 0;
    for (u32 m = 0; m < (1u << NV); m++) {
        u32 on = ((m & 0x0F) == 0x05) || ((m >> 3) == 0x0A) || ((m & 0x33) == 0x21) || ((rnd() & 7) == 0);
        if (on) add(cov, &nc, minterm(m));
    }
    u32 ons = nc, levels = 0;
    while (nc) {
        nn = 0;
        for (u32 i = 0; i < nc; i++) used[i] = 0;
        for (u32 i = 0; i < nc; i++)
            for (u32 j = i + 1; j < nc; j++)
                if (adjacent(cov[i], cov[j])) {
                    add(nxt, &nn, cov[i] | cov[j]);
                    used[i] = used[j] = 1;
                }
        for (u32 i = 0; i < nc; i++)
            if (!used[i]) add(prime, &np, cov[i]);
        for (u32 i = 0; i < nn; i++) cov[i] = nxt[i];
        nc = nn;
        levels++;
    }
    /* drop primes contained in another prime */
    u32 kept = 0, lits = 0, h = 0;
    for (u32 i = 0; i < np; i++) {
        u32 inside = 0;
        for (u32 j = 0; j < np && !inside; j++)
            if (j != i && prime[i] != prime[j] && (prime[i] & prime[j]) == prime[i]) inside = 1;
        if (!inside) { kept++; lits += literals(prime[i]); h = (h << 3) ^ (h >> 29) ^ prime[i]; }
    }
    r[0] = (ons << 16) | np;
    r[1] = (kept << 16) | lits;
    r[2] = h;
    r[3] = (levels << 16) | overflow;
    return np;
}
