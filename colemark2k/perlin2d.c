/* perlin: 2D gradient noise in Q8 fixed point. Permutation table from a
   Fisher-Yates shuffle (rnd % (i+1): libgcc's software divide), quintic
   fade curve and lerps (multiply heavy), 2 octaves over a 14x14 grid. */
#include "cm.h"
static u32 perm[256];

static inline i32 fade(i32 t)                     /* 6t^5 - 15t^4 + 10t^3, Q8 */
{
    i32 t3 = (((t * t) >> 8) * t) >> 8;
    i32 in = ((t * (t * 6 - 3840)) >> 8) + 2560;
    return (t3 * in) >> 8;
}
static inline i32 lerp(i32 a, i32 b, i32 t) { return a + (((b - a) * t) >> 8); }
static inline i32 grad(u32 h, i32 x, i32 y)
{
    switch (h & 3) {
    case 0: return x + y;
    case 1: return -x + y;
    case 2: return x - y;
    default: return -x - y;
    }
}

static i32 noise(i32 x, i32 y)                    /* x, y in Q8 */
{
    u32 xi = (u32)(x >> 8) & 255, yi = (u32)(y >> 8) & 255;
    i32 xf = x & 255, yf = y & 255, u = fade(xf), v = fade(yf);
    u32 pa = perm[xi], pb = perm[(xi + 1) & 255];
    u32 aa = perm[(pa + yi) & 255], ab = perm[(pa + yi + 1) & 255];
    u32 ba = perm[(pb + yi) & 255], bb = perm[(pb + yi + 1) & 255];
    i32 x1 = lerp(grad(aa, xf, yf), grad(ba, xf - 256, yf), u);
    i32 x2 = lerp(grad(ab, xf, yf - 256), grad(bb, xf - 256, yf - 256), u);
    return lerp(x1, x2, v);
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < 256; i++) perm[i] = i;
    for (u32 i = 255; i > 0; i--) {
        u32 j = rnd() % (i + 1), t = perm[i];
        perm[i] = perm[j];
        perm[j] = t;
    }
    i32 ox = (i32)(rnd() & 1023), oy = (i32)(rnd() & 1023);
    i32 sum = 0, mn = 1 << 30, mx = -(1 << 30);
    u32 sq = 0;
    for (i32 gy = 0; gy < 14; gy++)
        for (i32 gx = 0; gx < 14; gx++) {
            i32 x = gx * 37 + ox, y = gy * 37 + oy;
            i32 n = noise(x, y) + (noise(2 * x, 2 * y) >> 1);
            sum += n;
            sq += (u32)(n * n);
            if (n < mn) mn = n;
            if (n > mx) mx = n;
        }
    r[0] = (u32)sum;
    r[1] = sq;
    r[2] = (u32)mn;
    r[3] = (u32)mx;
    return 196;
}
