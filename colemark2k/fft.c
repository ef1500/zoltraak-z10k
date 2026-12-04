/* fft: 64-point complex radix-2 FFT in Q15 fixed point, decimation in
   time, bit-reversed input order, twiddles from a quarter-wave sine table.
   Each butterfly is a complex multiply (4 muls) with a >>1 per stage so
   nothing overflows. A random multi-tone signal goes forward, the strongest
   bin is found, then the inverse (conjugate trick) takes it back, and the
   round-trip error is summed. 3 signals per run. */
#include "cm.h"
#define N 64
#define LOGN 6

static const i32 qs[17] = {0, 3212, 6393, 9512, 12539, 15446, 18204, 20787, 23170,
                           25329, 27245, 28898, 30273, 31356, 32137, 32609, 32767};
static i32 re[N], im[N], x0[N];
static u32 bfly;

static inline i32 sin64(u32 k)                    /* sin(2 pi k / 64), Q15 */
{
    k &= 63;
    i32 s = k < 32 ? 1 : -1;
    k &= 31;
    return s * qs[k <= 16 ? k : 32 - k];
}

static void fft(i32 dir)                          /* dir +1 forward, -1 inverse */
{
    for (u32 i = 0, j = 0; i < N; i++) {           /* bit reversal */
        if (i < j) {
            i32 t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
        }
        u32 m = N >> 1;
        while (j & m) { j ^= m; m >>= 1; }
        j |= m;
    }
    for (u32 s = 1; s <= LOGN; s++) {
        u32 half = 1u << (s - 1), step = N >> s;
        for (u32 k = 0; k < half; k++) {
            i32 wr = sin64(k * step + 16), wi = -dir * sin64(k * step);
            for (u32 i = k; i < N; i += 2 * half) {
                u32 j = i + half;
                i32 tr = (re[j] * wr - im[j] * wi) >> 15;
                i32 ti = (re[j] * wi + im[j] * wr) >> 15;
                re[j] = (re[i] - tr) >> 1; im[j] = (im[i] - ti) >> 1;
                re[i] = (re[i] + tr) >> 1; im[i] = (im[i] + ti) >> 1;
                bfly++;
            }
        }
    }
}

static u32 kernel(u32 r[4])
{
    bfly = 0;
    u32 err = 0, peaks = 0, h = 0, e = 0;
    for (u32 sig = 0; sig < 3; sig++) {
        u32 f1 = 1 + (rnd() & 15), f2 = 17 + (rnd() & 7), a2 = rnd() & 4095;
        for (u32 n = 0; n < N; n++) {
            x0[n] = (8000 * sin64(f1 * n) >> 15) + ((i32)a2 * sin64(f2 * n) >> 15)
                    + (i32)(rnd() & 511) - 256;
            re[n] = x0[n];
            im[n] = 0;
        }
        fft(1);
        u32 best = 0, bm = 0;
        for (u32 k = 1; k < N / 2; k++) {
            u32 m = (u32)(re[k] * re[k] + im[k] * im[k]);
            if (m > bm) { bm = m; best = k; }
            h = rotl(h, 3) ^ (u32)re[k] ^ ((u32)im[k] << 16);
        }
        peaks = (peaks << 6) | best;
        e += bm;
        for (u32 n = 0; n < N; n++) { re[n] <<= 2; im[n] <<= 2; }   /* x4, so the result is x/16 and no product overflows */
        fft(-1);
        for (u32 n = 0; n < N; n++) {
            i32 d = re[n] - (x0[n] >> 4);
            err += (u32)(d < 0 ? -d : d);
        }
    }
    r[0] = h;
    r[1] = peaks;
    r[2] = err;
    r[3] = e;
    return bfly;
}
