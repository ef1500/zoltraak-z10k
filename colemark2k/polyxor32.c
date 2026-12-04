/* polyxor32.c is an altered, 32-bit port of PolyXOR128 (github.com/orlp/polyxor)
   by Orson Peters. It is not the original software. The original's licence:

   Copyright (c) 2026 Orson Peters

   This software is provided 'as-is', without any express or implied warranty. In
   no event will the authors be held liable for any damages arising from the use of
   this software.

   Permission is granted to anyone to use this software for any purpose, including
   commercial applications, and to alter it and redistribute it freely, subject to
   the following restrictions:

   1. The origin of this software must not be misrepresented; you must not claim
       that you wrote the original software. If you use this software in a product,
       an acknowledgment in the product documentation would be appreciated but is
       not required.

   2. Altered source versions must be plainly marked as such, and must not be
       misrepresented as being the original software.

   3. This notice may not be removed or altered from any source distribution. */

/* polyxor32: a small 32-bit port of orlp's PolyXOR128
   (github.com/orlp/polyxor, zlib license). Same shape, half the width:
     - input xored with a block key, then each 64-byte block (16 words) is
       squashed by two compress_axu calls: 5 carry-less 32x32 -> 64
       multiplies each (clmul + clmulh), with the GF(4) "times w" twist on
       the c^d term, exactly the reference's pairing (m0,m12) (m2,m14)
       (m8,m4) (m10,m6) and the odd words the same way
     - 4 blocks to a chunk (the reference does 32 x 128 B), the chunk's h0/h1
       go into a polynomial accumulator acc = (acc ^ u) * (h1 ^ y) ^ h0
     - finalize: zero-pad the tail to a block, one more chunk update, then
       (acc ^ u) * (len ^ y), and the reference's two-round avalanche
   differences: GF(2^64) mod x^64 + x^4 + x^3 + x + 1 (not POLYVAL's
   GF(2^128)), 64-bit gf multiply by 3 Karatsuba 32-bit clmul pairs, and
   the avalanche on 32-bit halves. All key material comes from rnd(). */
#include "cm.h"
#define NW 256
#define BLKW 16                   /* 64-byte blocks */
#define CHUNK 4                   /* blocks per chunk */
#define TOTAL 6144

static u32 buf[NW], key[BLKW * CHUNK];
static u64 pu, py, pz, pav;

static inline u64 cl64(u32 a, u32 b) { return ((u64)clmulh(a, b) << 32) | clmul(a, b); }

static u64 gfmul(u64 a, u64 b)
{
    u32 a0 = (u32)a, a1 = (u32)(a >> 32), b0 = (u32)b, b1 = (u32)(b >> 32);
    u64 ll = cl64(a0, b0), hh = cl64(a1, b1), mid = cl64(a0 ^ a1, b0 ^ b1) ^ ll ^ hh;
    u64 lo = ll ^ (mid << 32), hi = hh ^ (mid >> 32);
    /* x^64 = x^4 + x^3 + x + 1: fold hi down twice (the 2nd fold is <= 4 bits) */
    u32 h0 = (u32)hi, h1 = (u32)(hi >> 32);
    u64 t = ((u64)(clmul(h1, 0x1B) ^ clmulh(h0, 0x1B)) << 32) | clmul(h0, 0x1B);
    u32 over = clmulh(h1, 0x1B);
    return lo ^ t ^ clmul(over, 0x1B);
}

static inline u64 gf4w(u64 x)                     /* times w in GF(4), per 16-bit pair */
{
    const u64 lo = 0x0000FFFF0000FFFFull;
    u64 sw = ((x & lo) << 16) | ((x >> 16) & lo);
    return sw ^ (x & ~lo);
}

static void axu(u32 a0, u32 a1, u32 b0, u32 b1, u32 c0, u32 c1, u32 d0, u32 d1, u64 *h0, u64 *h1)
{
    u64 ha = cl64(a0, a1), hb = cl64(b0, b1), hc = cl64(c0, c1), hd = cl64(d0, d1);
    u64 he = cl64(a0 ^ b0 ^ c0 ^ d0, a1 ^ b1 ^ c1 ^ d1);
    *h0 ^= ha ^ hb ^ hc ^ hd;
    *h1 ^= hb ^ gf4w(hc ^ hd) ^ hd ^ he;
}

/* nblk blocks of words starting at w (zero-padded past nw words) */
static u64 chunk(u64 acc, const u32 *w, u32 nw, u32 nblk)
{
    u64 h0 = 0, h1 = 0;
    for (u32 b = 0; b < nblk; b++) {
        u32 m[BLKW];
        for (u32 i = 0; i < BLKW; i++) {
            u32 j = b * BLKW + i;
            m[i] = (j < nw ? w[j] : 0) ^ key[j];
        }
        axu(m[0], m[12], m[2], m[14], m[8], m[4], m[10], m[6], &h0, &h1);
        axu(m[1], m[13], m[3], m[15], m[9], m[5], m[11], m[7], &h0, &h1);
    }
    return gfmul(acc ^ pu, h1 ^ py) ^ h0;
}

static u64 hash(const u32 *w, u32 nw, u32 tweak)
{
    u64 acc = pz;
    u32 i = 0;
    for (; i + BLKW * CHUNK <= nw; i += BLKW * CHUNK) acc = chunk(acc, w + i, BLKW * CHUNK, CHUNK);
    if (i < nw) acc = chunk(acc, w + i, nw - i, (nw - i + BLKW - 1) / BLKW);
    u64 raw = gfmul(acc ^ pu, (u64)(nw * 4) ^ py);
    u32 lo = (u32)raw + tweak, hi = (u32)(raw >> 32);
    lo ^= lo >> 16; lo *= 0x9B1A615Du; hi ^= hi >> 16; hi *= 0x9B1A615Du;
    lo ^= rotl(hi, 16); hi += lo;
    lo ^= lo >> 16; lo *= 0x9B1A615Du; hi ^= hi >> 16; hi *= 0x9B1A615Du;
    return gfmul(((u64)lo << 32) | hi, pav);
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < NW; i++) buf[i] = rnd();
    for (u32 i = 0; i < BLKW * CHUNK; i++) key[i] = rnd();
    pu = (u64)rnd() << 32;
    pu |= rnd();
    py = (u64)rnd() << 32;
    py |= rnd();
    pz = (u64)rnd() << 32;
    pz |= rnd();
    pav = (u64)rnd() << 32;
    pav |= rnd() | 1;
    u32 bytes = 0, x = 0, y = 0, n = 0;
    while (bytes < TOTAL) {
        u32 nw = 1 + (rnd() & 127), off = rnd() & (NW - 1);
        if (off + nw > NW) off = NW - nw;
        u64 h = hash(buf + off, nw, n);
        x = rotl(x, 5) ^ (u32)h;
        y = rotl(y, 3) ^ (u32)(h >> 32);
        bytes += 4 * nw;
        n++;
    }
    u64 e = hash(buf, 0, 0);                       /* the empty message */
    r[0] = x;
    r[1] = y;
    r[2] = (u32)e ^ (u32)(e >> 32);
    r[3] = n;
    return bytes;
}
