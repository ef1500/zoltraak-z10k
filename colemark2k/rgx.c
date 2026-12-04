/* rgx: a backtracking regex matcher (Kernighan & Pike style, grown a bit)
   run over 320 chars of random lines from a small alphabet with some
   planted words. Syntax: literals, . [abc] [a-d] [^ab] * + ? ^ $.
   Every pattern is tried at every start position of every line (^ only at
   the line start), and a hit is counted where it matches. Greedy stars
   backtrack, so it's branchy, recursive, data-dependent control flow.
   chars are one per word (the core only does 32-bit loads), patterns too. */
#include "cm.h"
#define NT 320
#define NL '\n'

static u32 text[NT + 1];
static u32 steps;

static const u32 p0[] = {'a', 'b', 'c', 0};
static const u32 p1[] = {'a', '.', 'c', 0};
static const u32 p2[] = {'a', 'b', '*', 'c', 0};
static const u32 p3[] = {'[', 'a', '-', 'c', ']', '+', 'd', 0};
static const u32 p4[] = {'d', '[', '^', 'a', 'b', ']', '?', 'e', 0};
static const u32 p5[] = {'e', '+', 'f', '+', 'g', 0};
static const u32 p6[] = {'b', '[', 'c', 'd', 'e', ']', '*', 'a', '$', 0};
static const u32 p7[] = {'^', '[', 'a', '-', 'd', ']', '*', 'h', 0};
static const u32 p8[] = {'g', '.', '?', '.', '?', 'h', '$', 0};
static const u32 p9[] = {'c', '[', '^', 'c', ']', '*', 'c', 0};
static const u32 *const pats[10] = {p0, p1, p2, p3, p4, p5, p6, p7, p8, p9};
static const u32 words[4][4] = {{'a', 'b', 'c', 'd'}, {'e', 'e', 'f', 'g'},
                                {'g', 'a', 'h', NL}, {'c', 'b', 'd', 'c'}};

static inline u32 eol(u32 c) { return c == 0 || c == NL; }

static u32 alen(const u32 *re)                    /* length of the atom at re */
{
    if (re[0] != '[') return 1;
    u32 n = 1;
    while (re[n] != ']') n++;
    return n + 1;
}

static u32 amatch(const u32 *re, u32 c)
{
    steps++;
    if (eol(c)) return 0;
    if (re[0] == '.') return 1;
    if (re[0] != '[') return re[0] == c;
    u32 k = 1, neg = 0, hit = 0;
    if (re[1] == '^') { neg = 1; k = 2; }
    for (; re[k] != ']'; k++) {
        if (re[k + 1] == '-' && re[k + 2] != ']') {
            if (c >= re[k] && c <= re[k + 2]) hit = 1;
            k += 2;
        } else if (re[k] == c) hit = 1;
    }
    return hit ^ neg;
}

static u32 here(const u32 *re, const u32 *t);

static u32 star(const u32 *atom, const u32 *rest, const u32 *t, u32 min)
{
    u32 n = 0;
    while (amatch(atom, t[n])) n++;
    for (;;) {                                     /* greedy, then back off */
        if (n >= min && here(rest, t + n)) return 1;
        if (n-- <= min) return 0;
    }
}

static u32 here(const u32 *re, const u32 *t)
{
    if (re[0] == 0) return 1;
    if (re[0] == '$' && re[1] == 0) return eol(t[0]);
    u32 n = alen(re), op = re[n];
    if (op == '*') return star(re, re + n + 1, t, 0);
    if (op == '+') return star(re, re + n + 1, t, 1);
    if (op == '?') return (amatch(re, t[0]) && here(re + n + 1, t + 1)) || here(re + n + 1, t);
    return amatch(re, t[0]) && here(re + n, t + 1);
}

static u32 kernel(u32 r[4])
{
    steps = 0;
    for (u32 i = 0; i < NT;) {
        u32 c = rnd() & 15;
        if (c < 3) {                               /* a planted word */
            const u32 *w = words[rnd() & 3];
            for (u32 k = 0; k < 4 && i < NT; k++) text[i++] = w[k];
        } else if (c == 3) text[i++] = NL;
        else text[i++] = 'a' + (rnd() & 7);
    }
    text[NT] = 0;
    u32 hits = 0, h = 0, pc = 0;
    for (u32 p = 0; p < 10; p++) {
        const u32 *re = pats[p];
        u32 anch = re[0] == '^', nh = 0;
        for (u32 ls = 0; ls < NT; ) {              /* each line */
            u32 le = ls;
            while (!eol(text[le])) le++;
            for (u32 s = ls; s <= le; s++) {
                if (anch ? here(re + 1, text + s) : here(re, text + s)) { nh++; h = rotl(h, 3) ^ s; }
                if (anch) break;
            }
            ls = le + 1;
        }
        hits += nh;
        pc = (pc << 3) ^ nh;
    }
    r[0] = hits;
    r[1] = h;
    r[2] = pc;
    r[3] = steps;
    return steps;
}
