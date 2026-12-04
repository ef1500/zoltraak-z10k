/* perlin3d: 3D gradient noise in Q8, the improved-noise 12 edge gradients,
   permutation from a Fisher-Yates shuffle (rnd % (i+1), libgcc), quintic
   fade and trilinear lerps (7 lerps a sample, all multiplies), over an
   8x8x4 grid, one octave. */
#include "cm.h"
static u32 perm[256];

static inline i32 fade(i32 t)                     /* 6t^5 - 15t^4 + 10t^3, Q8 */
{
    i32 t3 = (((t * t) >> 8) * t) >> 8;
    i32 in = ((t * (t * 6 - 3840)) >> 8) + 2560;
    return (t3 * in) >> 8;
}
static inline i32 lerp(i32 a, i32 b, i32 t) { return a + (((b - a) * t) >> 8); }
static inline i32 grad(u32 h, i32 x, i32 y, i32 z)
{
    h &= 15;
    i32 u = h < 8 ? x : y;
    i32 v = h < 4 ? y : (h == 12 || h == 14 ? x : z);
    return ((h & 1) ? -u : u) + ((h & 2) ? -v : v);
}
static inline u32 P(u32 i) { return perm[i & 255]; }

static i32 noise(i32 x, i32 y, i32 z)             /* Q8 */
{
    u32 xi = (u32)(x >> 8), yi = (u32)(y >> 8), zi = (u32)(z >> 8);
    i32 xf = x & 255, yf = y & 255, zf = z & 255;
    i32 u = fade(xf), v = fade(yf), w = fade(zf);
    u32 a = P(xi) + yi, aa = P(a) + zi, ab = P(a + 1) + zi;
    u32 b = P(xi + 1) + yi, ba = P(b) + zi, bb = P(b + 1) + zi;
    i32 x1 = lerp(grad(P(aa), xf, yf, zf), grad(P(ba), xf - 256, yf, zf), u);
    i32 x2 = lerp(grad(P(ab), xf, yf - 256, zf), grad(P(bb), xf - 256, yf - 256, zf), u);
    i32 y1 = lerp(x1, x2, v);
    x1 = lerp(grad(P(aa + 1), xf, yf, zf - 256), grad(P(ba + 1), xf - 256, yf, zf - 256), u);
    x2 = lerp(grad(P(ab + 1), xf, yf - 256, zf - 256), grad(P(bb + 1), xf - 256, yf - 256, zf - 256), u);
    return lerp(y1, lerp(x1, x2, v), w);
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < 256; i++) perm[i] = i;
    for (u32 i = 255; i > 0; i--) {
        u32 j = rnd() % (i + 1), t = perm[i];
        perm[i] = perm[j];
        perm[j] = t;
    }
    i32 ox = (i32)(rnd() & 4095), oy = (i32)(rnd() & 4095), oz = (i32)(rnd() & 4095);
    i32 sum = 0, mn = 1 << 30, mx = -(1 << 30);
    u32 sq = 0;
    for (i32 gz = 0; gz < 4; gz++)
        for (i32 gy = 0; gy < 8; gy++)
            for (i32 gx = 0; gx < 8; gx++) {
                i32 n = noise(ox + gx * 45, oy + gy * 45, oz + gz * 61);
                sum += n;
                sq += (u32)(n * n);
                if (n < mn) mn = n;
                if (n > mx) mx = n;
            }
    r[0] = (u32)sum;
    r[1] = sq;
    r[2] = (u32)mn;
    r[3] = (u32)mx;
    return 8 * 8 * 4;
}
