/* factorial: recursion, three kinds of it.
     linear     fact(n) mod p the naive way, fact(n) = n * fact(n-1),
                one stack frame per n (depth 40..55)
     tree       n! as a bignum by binary splitting, prod(lo, hi) =
                prod(lo, mid) * prod(mid+1, hi), each level a schoolbook
                bignum multiply (32x32 -> 64 with mul + mulhu)
     legendre   the power of 2, 3, 5 and 7 in n! by the recursive
                v_p(n!) = n/p + v_p((n/p)!)  (constant divisors, so
                multiply-by-reciprocal)
   n comes from the seed, so the recursion depth changes per instance. */
#include "cm.h"
#define LIMBS 10

static u32 calls;

static u32 fact_mod(u32 n, u32 p)
{
    calls++;
    if (n <= 1) return 1;
    return n * fact_mod(n - 1, p) % p;            /* n < 64, p < 2^20: fits 32 bits */
}

/* r = a * b, a and b have na / nb limbs; returns limbs used */
static u32 bmul(u32 *r, const u32 *a, u32 na, const u32 *b, u32 nb)
{
    for (u32 i = 0; i < na + nb; i++) r[i] = 0;
    for (u32 i = 0; i < na; i++) {
        u32 carry = 0;
        for (u32 j = 0; j < nb; j++) {
            u64 t = (u64)a[i] * b[j] + r[i + j] + carry;
            r[i + j] = (u32)t;
            carry = (u32)(t >> 32);
        }
        r[i + nb] = carry;
    }
    u32 n = na + nb;
    while (n > 1 && !r[n - 1]) n--;
    return n;
}

static u32 prod(u32 *r, u32 lo, u32 hi)
{
    calls++;
    if (lo == hi) { r[0] = lo; return 1; }
    if (hi == lo + 1) {
        u64 t = (u64)lo * hi;
        r[0] = (u32)t; r[1] = (u32)(t >> 32);
        return r[1] ? 2 : 1;
    }
    u32 mid = (lo + hi) / 2, a[LIMBS], b[LIMBS];
    u32 na = prod(a, lo, mid), nb = prod(b, mid + 1, hi);
    return bmul(r, a, na, b, nb);
}

static u32 vp(u32 n, u32 p)
{
    calls++;
    return n < p ? 0 : n / p + vp(n / p, p);
}

static u32 kernel(u32 r[4])
{
    calls = 0;
    u32 lin = 0, tree = 0, leg = 0, limbs = 0;
    for (u32 k = 0; k < 6; k++) {
        u32 n = 40 + (rnd() & 15);
        lin = rotl(lin, 7) ^ fact_mod(n, 65521) ^ (fact_mod(n, 1000003) << 16);
        u32 big[2 * LIMBS];
        u32 nl = prod(big, 1, n);
        limbs += nl;
        for (u32 i = 0; i < nl; i++) tree = rotl(tree, 5) ^ big[i];
        u32 tz = 0;                                /* trailing zero bits = v_2(n!) */
        for (u32 i = 0; i < nl && !big[i]; i++) tz += 32;
        for (u32 i = 0, v = big[tz >> 5]; !(v & 1) && i < 32; i++, v >>= 1) tz++;
        leg += (vp(n, 2) == tz) + vp(n, 3) * 3 + vp(n, 5) * 5 + vp(n, 7) * 7 + vp(n * 1000, 5);
    }
    r[0] = lin;
    r[1] = tree;
    r[2] = leg;
    r[3] = limbs;
    return calls;
}
