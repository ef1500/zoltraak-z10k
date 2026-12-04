/* rem: the other half of no-divide. Real-code uses of %, all variable
   divisors so they all land in libgcc's __umodsi3 / __modsi3:
     - modular exponentiation (square-and-multiply, mod a prime < 2^16 so
       the products fit 32 bits)
     - gcd by Euclid (one % per step, the step count is data dependent)
     - an open hash table with h % size probing, prime table size
     - signed remainders with every sign mix (C rounds toward zero) */
#include "cm.h"
#define HT 61

static u32 table[HT];
static const u32 primes[8] = {65521, 65519, 65497, 65479, 32749, 16381, 8191, 4093};

static u32 n;
static u32 md(u32 a, u32 m) { n++; return a % m; }

static u32 powmod(u32 b, u32 e, u32 m)
{
    u32 acc = 1;
    b = md(b, m);
    while (e) {
        if (e & 1) acc = md(acc * b, m);
        b = md(b * b, m);
        e >>= 1;
    }
    return acc;
}

static u32 gcd(u32 a, u32 b)
{
    while (b) { u32 t = md(a, b); a = b; b = t; }
    return a;
}

static u32 kernel(u32 r[4])
{
    n = 0;
    u32 px = 0, g = 0, probes = 0, sx = 0;
    for (u32 i = 0; i < 12; i++) {
        u32 m = primes[i & 7];
        u32 b = rnd(), v = powmod(b, rnd() & 0xFFFF, m);
        px = rotl(px, 7) ^ v;
        if (i < 8) px += powmod(v, m - 1, m);      /* Fermat: always 1 */
    }
    for (u32 i = 0; i < 40; i++) {
        u32 c = (rnd() & 0x3FF) + 1;
        u32 x = c * (rnd() & 0xFFFF), y = c * (rnd() & 0x3FFF) + c;
        g += gcd(x, y);
    }
    for (u32 i = 0; i < HT; i++) table[i] = 0;
    for (u32 i = 0; i < 48; i++) {
        u32 key = rnd() | 1, h = md(key, HT), step = 1 + md(key, HT - 2);
        while (table[h]) { h = md(h + step, HT); probes++; }
        table[h] = key;
    }
    for (u32 i = 0; i < 64; i++) {
        u32 ua = rnd();
        i32 a = (i32)(ua >> (rnd() & 15)), d = (i32)(rnd() & 0x7FF) + 3;
        if (i & 1) a = -a;
        if (i & 2) d = -d;
        n++;
        sx = rotl(sx, 3) ^ (u32)(a % d);
    }
    u32 th = 0;
    for (u32 i = 0; i < HT; i++) th = rotl(th, 1) ^ table[i];
    r[0] = px;
    r[1] = g;
    r[2] = th ^ probes;
    r[3] = sx;
    return n;
}
