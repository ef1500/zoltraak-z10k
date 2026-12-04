/* radon: Radon transform (the CT-scan forward projection) of a 16x16
   phantom: a few random filled ellipses and boxes of different densities.
   For each of 16 angles over [0, pi), every pixel lands in the detector
   bin of t = x cos + y sin (Q14 sines, about the image center), 24 bins,
   with the pixel split linearly between the two nearest bins. That's a
   sinogram, 16 x 24. Then one unfiltered back projection, and the checks. */
#include "cm.h"
#define S 16
#define NA 16
#define NBIN 24

static const i32 sn[NA] = {0, 3196, 6270, 9102, 11585, 13623, 15137, 16069,
                           16384, 16069, 15137, 13623, 11585, 9102, 6270, 3196};
static u32 img[S * S];
static i32 sino[NA * NBIN];

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < S * S; i++) img[i] = 0;
    for (u32 i = 0; i < NA * NBIN; i++) sino[i] = 0;
    for (u32 k = 0; k < 4; k++) {                  /* the phantom */
        i32 cx = (i32)(rnd() & 15), cy = (i32)(rnd() & 15);
        i32 rx = 2 + (i32)(rnd() & 3), ry = 2 + (i32)(rnd() & 3), d = 1 + (i32)(rnd() & 63);
        u32 box = rnd() & 1;
        for (i32 y = 0; y < S; y++)
            for (i32 x = 0; x < S; x++) {
                i32 dx = x - cx, dy = y - cy;
                u32 in = box ? (dx * dx <= rx * rx && dy * dy <= ry * ry)
                             : (dx * dx * ry * ry + dy * dy * rx * rx <= rx * rx * ry * ry);
                if (in) img[y * S + x] += (u32)d;
            }
    }
    u32 hits = 0;
    for (u32 a = 0; a < NA; a++) {
        i32 s = sn[a], c = a < 8 ? sn[a + 8] : -sn[a - 8];
        for (i32 y = 0; y < S; y++)
            for (i32 x = 0; x < S; x++) {
                i32 v = (i32)img[y * S + x];
                if (!v) continue;
                /* t in Q8 detector units, centered: pixel centers at x+0.5 */
                i32 t = ((2 * x + 1 - S) * c + (2 * y + 1 - S) * s) >> 7;
                i32 pos = t + (NBIN / 2) * 256 - 128;
                i32 b = pos >> 8, f = pos & 255;
                sino[a * NBIN + b] += v * (256 - f);
                sino[a * NBIN + b + 1] += v * f;
                hits++;
            }
    }
    u32 h = 0, tot = 0, bp = 0, mx = 0;
    for (u32 i = 0; i < NA * NBIN; i++) {
        h = rotl(h, 5) ^ (u32)sino[i];
        tot += (u32)sino[i];
        if ((u32)sino[i] > mx) mx = (u32)sino[i];
    }
    for (i32 y = 0; y < S; y += 3)                 /* back projection, every 3rd pixel */
        for (i32 x = 0; x < S; x += 3) {
            i32 acc = 0;
            for (u32 a = 0; a < NA; a++) {
                i32 s = sn[a], c = a < 8 ? sn[a + 8] : -sn[a - 8];
                i32 t = ((2 * x + 1 - S) * c + (2 * y + 1 - S) * s) >> 7;
                acc += sino[a * NBIN + ((t + (NBIN / 2) * 256 - 128) >> 8)] >> 8;
            }
            bp = rotl(bp, 3) ^ (u32)acc;
        }
    r[0] = h;
    r[1] = tot;
    r[2] = bp;
    r[3] = mx ^ hits;
    return hits;
}
