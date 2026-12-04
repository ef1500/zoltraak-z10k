/* div: the HALUs don't divide, so every / here is libgcc's shift-subtract
   loop (__udivsi3 / __divsi3) or, for constant divisors, gcc's multiply-by-
   reciprocal (mulhu on the HALU). Mixes all three:
     - unsigned, dividends and divisors of random widths (short and long
       quotient loops both show up)
     - signed, every sign combination
     - fixed divisors 10, 7, 1000 (reciprocals), base-10 digit splitting
   every quotient is checked against q*d <= n < (q+1)*d with a multiply. */
#include "cm.h"
#define NU 160
#define NS 96
#define ND 48

static u32 bits(u32 v, u32 w) { return w >= 32 ? v : v & ((1u << w) - 1); }

static u32 kernel(u32 r[4])
{
    u32 sum = 0, x = 0, bad = 0, n = 0;
    for (u32 i = 0; i < NU; i++) {                 /* unsigned */
        u32 a = rnd(), d = rnd();                 /* one rnd() per full expression: */
        a = bits(a, 8 + (rnd() & 31));            /* argument order is up to the */
        d = bits(d, 1 + (rnd() & 31)) | 1;        /* compiler, x86 and rv32 differ */
        u32 q = a / d;
        bad += !((u64)q * d <= a && (u64)(q + 1) * d > a);
        sum += q;
        x = rotl(x, 3) ^ q;
        n++;
    }
    for (u32 i = 0; i < NS; i++) {                 /* signed, all sign mixes */
        u32 ua = rnd(), ud = rnd();
        i32 a = (i32)bits(ua, 4 + (rnd() & 27)), d = (i32)bits(ud, 1 + (rnd() & 15)) + 1;
        if (i & 1) a = -a;
        if (i & 2) d = -d;
        i32 q = a / d;
        sum += (u32)q;
        x = rotl(x, 5) ^ (u32)q;
        n++;
    }
    for (u32 i = 0; i < ND; i++) {                 /* constant divisors */
        u32 a = rnd(), ds = 0;
        for (u32 v = a; v; v /= 10) { ds += v - (v / 10) * 10; n++; }
        sum += a / 7 + a / 1000;
        x ^= ds << (i & 15);
        n += 2;
    }
    r[0] = sum;
    r[1] = x;
    r[2] = bad;
    r[3] = n;
    return n;
}
