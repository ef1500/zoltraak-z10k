/* qfptrig: Q16.16 fixed-point trig, all by CORDIC (shift-add, no FPU, no
   tables past the arctangents). Five families:
     circular     sin/cos (rotation), atan2 + hypot (vectoring), round trip
     hyperbolic   cosh/sinh/exp (rotation, iterations 4 and 13 repeated),
                  ln by 2*atanh((a-1)/(a+1)) (vectoring), round trip
     spherical    lat/lon -> unit vector, great-circle angle between two
                  points (atan2 of |cross| and dot), and back to lat/lon
     cylindrical  (rho, phi, z) -> (x, y, z) and back
     triangular   the three angles of a random triangle by the law of
                  cosines, written as atan2(4*area, a^2+b^2-c^2) so there's
                  no divide, plus the area (Heron, by isqrt)
   every check word is a sum of round-trip errors or results, so it's exact
   integer math the x86 gold reproduces bit for bit. */
#include "cm.h"
#define ONE 65536
#define PI 205887
#define HPI 102944
#define KC 39797                  /* circular gain^-1, Q16 */
#define KH 79135                  /* hyperbolic gain^-1, Q16 */

static const i32 at[17] = {51472, 30386, 16055, 8150, 4091, 2047, 1024, 512, 256,
                           128, 64, 32, 16, 8, 4, 2, 1};
static const i32 ath[16] = {35999, 16739, 8235, 4101, 2049, 1024, 512, 256, 128,
                            64, 32, 16, 8, 4, 2, 1};
static u32 evals;

static inline i32 qmul(i32 a, i32 b) { return (i32)(((i64)a * b) >> 16); }
static inline i32 iabs(i32 a) { return a < 0 ? -a : a; }

static void rot(i32 t, i32 *c, i32 *s)            /* t in [-pi, pi] */
{
    i32 neg = 0, x = KC, y = 0;
    if (t > HPI) { t -= PI; neg = 1; }
    else if (t < -HPI) { t += PI; neg = 1; }
    for (u32 i = 0; i < 17; i++) {
        i32 dx = y >> i, dy = x >> i;
        if (t >= 0) { x -= dx; y += dy; t -= at[i]; }
        else { x += dx; y -= dy; t += at[i]; }
    }
    *c = neg ? -x : x;
    *s = neg ? -y : y;
    evals++;
}

static i32 vec(i32 x, i32 y, i32 *mag)            /* atan2(y, x), hypot */
{
    i32 t = 0;
    if (x < 0) { t = y >= 0 ? PI : -PI; x = -x; y = -y; }
    for (u32 i = 0; i < 17; i++) {
        i32 dx = y >> i, dy = x >> i;
        if (y >= 0) { x += dx; y -= dy; t += at[i]; }
        else { x -= dx; y += dy; t -= at[i]; }
    }
    if (mag) *mag = qmul(x, KC);
    evals++;
    return t;
}

static void hrot(i32 t, i32 *ch, i32 *sh)         /* |t| <= 1.1 */
{
    i32 x = KH, y = 0;
    for (u32 i = 1; i <= 16; i++)
        for (u32 rep = (i == 4 || i == 13) ? 2 : 1; rep; rep--) {
            i32 dx = y >> i, dy = x >> i;
            if (t >= 0) { x += dx; y += dy; t -= ath[i - 1]; }
            else { x -= dx; y -= dy; t += ath[i - 1]; }
        }
    *ch = x;
    *sh = y;
    evals++;
}

static i32 hln(i32 a)                             /* ln(a), a in ~[0.11, 9] */
{
    i32 x = a + ONE, y = a - ONE, t = 0;
    for (u32 i = 1; i <= 16; i++)
        for (u32 rep = (i == 4 || i == 13) ? 2 : 1; rep; rep--) {
            i32 dx = y >> i, dy = x >> i;
            if (y >= 0) { x -= dx; y -= dy; t += ath[i - 1]; }
            else { x += dx; y += dy; t -= ath[i - 1]; }
        }
    evals++;
    return 2 * t;
}

static u32 isqrt(u32 v)
{
    u32 r = 0, b = 1u << 30;
    while (b > v) b >>= 2;
    while (b) {
        if (v >= r + b) { v -= r + b; r = (r >> 1) + b; }
        else r >>= 1;
        b >>= 2;
    }
    return r;
}

static inline i32 angle(void) { return (i32)(((rnd() & 0xFFFF) * 25736u) >> 12) - PI; }
static inline i32 lat(void) { return (i32)(((rnd() & 0xFFFF) * 12868u) >> 12) - HPI; }

static u32 kernel(u32 r[4])
{
    evals = 0;
    u32 circ = 0, hyp = 0, sph = 0, tri = 0;
    for (u32 k = 0; k < 32; k++) {                 /* circular */
        i32 t = angle(), c, s, m;
        rot(t, &c, &s);
        i32 back = vec(c, s, &m);
        i32 e = back - t;
        if (e > PI) e -= 2 * PI;                  /* +-pi wrap */
        if (e < -PI) e += 2 * PI;
        circ += (u32)iabs(e) + (u32)iabs(m - ONE) + (u32)(c ^ s);
    }
    for (u32 k = 0; k < 32; k++) {                 /* hyperbolic */
        i32 t = (i32)(rnd() & 0x1FFFF) - ONE, ch, sh;
        hrot(t, &ch, &sh);
        i32 one = qmul(ch, ch) - qmul(sh, sh);
        hyp += (u32)iabs(hln(ch + sh) - t) + (u32)iabs(one - ONE) + (u32)ch;
    }
    for (u32 k = 0; k < 12; k++) {                 /* spherical */
        i32 la1 = lat(), lo1 = angle(), la2 = lat(), lo2 = angle();
        i32 c1, s1, c2, s2, cl1, sl1, cl2, sl2;
        rot(la1, &c1, &s1); rot(lo1, &cl1, &sl1);
        rot(la2, &c2, &s2); rot(lo2, &cl2, &sl2);
        i32 x1 = qmul(c1, cl1), y1 = qmul(c1, sl1), z1 = s1;
        i32 x2 = qmul(c2, cl2), y2 = qmul(c2, sl2), z2 = s2;
        i32 dot = qmul(x1, x2) + qmul(y1, y2) + qmul(z1, z2);
        i32 cx = qmul(y1, z2) - qmul(z1, y2), cy = qmul(z1, x2) - qmul(x1, z2);
        i32 cz = qmul(x1, y2) - qmul(y1, x2), cxy, cr;
        vec(cx, cy, &cxy);
        vec(cxy, cz, &cr);
        i32 gc = vec(dot, cr, 0);                  /* great-circle angle */
        i32 h1;
        vec(x1, y1, &h1);
        i32 la1b = vec(h1, z1, 0), lo1b = vec(x1, y1, 0);
        sph += (u32)gc + (u32)iabs(la1b - la1) + (u32)(lo1b ^ lo1);
    }
    for (u32 k = 0; k < 16; k++) {                 /* cylindrical */
        i32 rho = (i32)(rnd() & 0x3FFFF), phi = angle(), c, s, m;
        rot(phi, &c, &s);
        i32 x = qmul(rho, c), y = qmul(rho, s);
        i32 phb = vec(x, y, &m);
        sph += (u32)iabs(m - rho) + (u32)(phb ^ x);
    }
    for (u32 k = 0; k < 16; k++) {                 /* triangular */
        i32 a = 16 + (i32)(rnd() & 63), b = 16 + (i32)(rnd() & 63);   /* 4p^2q^2 fits */
        i32 lo = iabs(a - b) + 1, span = a + b - 1 - lo;
        i32 c = lo + (i32)(rnd() % (u32)span), sum = 0;
        i32 s[3] = {a, b, c};
        u32 area4 = 0;
        for (u32 j = 0; j < 3; j++) {             /* the angle opposite s[j] */
            i32 p = s[(j + 1) % 3], q = s[(j + 2) % 3], o = s[j];
            i32 X = p * p + q * q - o * o;
            area4 = isqrt((u32)(4 * p * p * q * q - X * X));
            sum += vec(X, (i32)area4, 0);
        }
        tri += (u32)iabs(sum - PI) + (area4 << 8) + (u32)c;
    }
    r[0] = circ;
    r[1] = hyp;
    r[2] = sph;
    r[3] = tri;
    return evals;
}
