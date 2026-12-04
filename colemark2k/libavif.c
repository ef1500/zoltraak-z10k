/* libavif: an AVIF-style still image encode + decode of one 16x16 tile.
     RGB -> YUV 4:2:0      BT.601 integer coefficients (multiplies), the
                           RGB made procedurally per pixel so there's no
                           RGB buffer, chroma averaged over 2x2
     intra prediction      per 4x4 block, DC / V / H / Paeth (Paeth is
                           AV1's), best by SAD, from reconstructed neighbors
     transform + quant     4x4 integer DCT (butterflies), multiply-and-
                           shift quantization at a per-instance QP, then
                           dequant + inverse DCT + clamp = reconstruction
   24 blocks (16 Y, 4 U, 4 V). Checks: SSE per plane, nonzero levels, a
   hash of the reconstruction. */
#include "cm.h"
#define S 16
#define C 8

static u32 Y[S * S], U[C * C], V[C * C];
static const i32 MF[6][3] = {{13107, 5243, 8066}, {11916, 4660, 7490}, {10082, 4194, 6554},
                             {9362, 3647, 5825}, {8192, 3355, 5243}, {7282, 2893, 4559}};
static const i32 DQ[6][3] = {{10, 16, 13}, {11, 18, 14}, {13, 20, 16},
                             {14, 23, 18}, {16, 25, 20}, {18, 29, 23}};
static u32 qp, nz;

static inline i32 clamp8(i32 v) { return v < 0 ? 0 : v > 255 ? 255 : v; }
static inline i32 iabs(i32 v) { return v < 0 ? -v : v; }
static inline u32 cls(u32 i, u32 j) { return ((i | j) & 1) == 0 ? 0 : (i & j & 1) ? 1 : 2; }

static void dct4(i32 *b, u32 st)                  /* forward, in place, stride st */
{
    i32 s0 = b[0] + b[3 * st], s1 = b[st] + b[2 * st], d0 = b[0] - b[3 * st], d1 = b[st] - b[2 * st];
    b[0] = s0 + s1; b[2 * st] = s0 - s1; b[st] = 2 * d0 + d1; b[3 * st] = d0 - 2 * d1;
}
static void idct4(i32 *b, u32 st)
{
    i32 e0 = b[0] + b[2 * st], e1 = b[0] - b[2 * st];
    i32 e2 = (b[st] >> 1) - b[3 * st], e3 = b[st] + (b[3 * st] >> 1);
    b[0] = e0 + e3; b[st] = e1 + e2; b[2 * st] = e1 - e2; b[3 * st] = e0 - e3;
}

/* code the 4x4 block at (bx, by) of plane p (w wide); returns its SSE */
static u32 block(u32 *p, u32 w, u32 bx, u32 by)
{
    i32 top[4], left[4], tl, org[16], best[16], res[16];
    for (u32 k = 0; k < 4; k++) {
        top[k] = by ? (i32)p[(by - 1) * w + bx + k] : 127;
        left[k] = bx ? (i32)p[(by + k) * w + bx - 1] : 129;
    }
    tl = bx && by ? (i32)p[(by - 1) * w + bx - 1] : 128;
    for (u32 i = 0; i < 16; i++) org[i] = (i32)p[(by + i / 4) * w + bx + i % 4];
    u32 bsad = 0xFFFFFFFFu;
    for (u32 m = 0; m < 4; m++) {
        i32 pr[16], dc = 4;
        for (u32 k = 0; k < 4; k++) dc += top[k] + left[k];
        u32 sad = 0;
        for (u32 i = 0; i < 4; i++)
            for (u32 j = 0; j < 4; j++) {
                i32 v;
                if (m == 0) v = dc >> 3;
                else if (m == 1) v = top[j];
                else if (m == 2) v = left[i];
                else {                             /* Paeth */
                    i32 base = top[j] + left[i] - tl;
                    i32 pl = iabs(base - left[i]), pt = iabs(base - top[j]), ptl = iabs(base - tl);
                    v = pl <= pt && pl <= ptl ? left[i] : pt <= ptl ? top[j] : tl;
                }
                pr[i * 4 + j] = v;
                sad += (u32)iabs(org[i * 4 + j] - v);
            }
        if (sad < bsad) { bsad = sad; for (u32 i = 0; i < 16; i++) best[i] = pr[i]; }
    }
    for (u32 i = 0; i < 16; i++) res[i] = org[i] - best[i];
    for (u32 i = 0; i < 4; i++) dct4(res + 4 * i, 1);
    for (u32 j = 0; j < 4; j++) dct4(res + j, 4);
    u32 q6 = qp / 6, qr = qp % 6, qbits = 15 + q6;
    i32 f = (1 << qbits) / 3;
    for (u32 i = 0; i < 4; i++)
        for (u32 j = 0; j < 4; j++) {
            i32 c = res[i * 4 + j], k = cls(i, j);
            i32 lv = (iabs(c) * MF[qr][k] + f) >> qbits;
            if (lv) nz++;
            res[i * 4 + j] = (c < 0 ? -lv : lv) * DQ[qr][k] << q6;
        }
    for (u32 i = 0; i < 4; i++) idct4(res + 4 * i, 1);
    for (u32 j = 0; j < 4; j++) idct4(res + j, 4);
    u32 sse = 0;
    for (u32 i = 0; i < 16; i++) {
        i32 v = clamp8(best[i] + ((res[i] + 32) >> 6)), d = v - org[i];
        sse += (u32)(d * d);
        p[(by + i / 4) * w + bx + i % 4] = (u32)v;
    }
    return sse;
}

static u32 kernel(u32 r[4])
{
    nz = 0;
    qp = 18 + (rnd() & 15);
    i32 ax = (i32)(rnd() & 15), ay = (i32)(rnd() & 15), bx = (i32)(rnd() & 7), by = (i32)(rnd() & 7);
    i32 cr = (i32)(rnd() & 255), cg = (i32)(rnd() & 255), cb = (i32)(rnd() & 255);
    for (u32 i = 0; i < C * C; i++) { U[i] = 0; V[i] = 0; }
    for (i32 y = 0; y < S; y++)
        for (i32 x = 0; x < S; x++) {
            i32 R = clamp8(cr + ax * x - by * y + (i32)(rnd() & 15));
            i32 G = clamp8(cg + ay * y - bx * x + ((x ^ y) & 8) * 4);
            i32 B = clamp8(cb + ((x * y) >> 2) - ax * 2 + (i32)(rnd() & 7));
            Y[y * S + x] = (u32)(((66 * R + 129 * G + 25 * B + 128) >> 8) + 16);
            U[(y / 2) * C + x / 2] += (u32)(((-38 * R - 74 * G + 112 * B + 128) >> 8) + 128);
            V[(y / 2) * C + x / 2] += (u32)(((112 * R - 94 * G - 18 * B + 128) >> 8) + 128);
        }
    for (u32 i = 0; i < C * C; i++) { U[i] = (U[i] + 2) >> 2; V[i] = (V[i] + 2) >> 2; }
    u32 sy = 0, sc = 0;
    for (u32 by4 = 0; by4 < S; by4 += 4)
        for (u32 bx4 = 0; bx4 < S; bx4 += 4) sy += block(Y, S, bx4, by4);
    for (u32 by4 = 0; by4 < C; by4 += 4)
        for (u32 bx4 = 0; bx4 < C; bx4 += 4) sc += block(U, C, bx4, by4) + block(V, C, bx4, by4);
    u32 h = 0;
    for (u32 i = 0; i < S * S; i++) h = rotl(h, 3) ^ Y[i];
    for (u32 i = 0; i < C * C; i++) h = rotl(h, 5) ^ U[i] ^ (V[i] << 8);
    r[0] = sy;
    r[1] = sc;
    r[2] = nz | (qp << 24);
    r[3] = h;
    return S * S + 2 * C * C;
}
