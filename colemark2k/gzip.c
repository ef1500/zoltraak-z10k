/* gzip-like: LZ77 with hash chains over 256 bytes of repetitive text, then
   decompress and verify, 2 rounds. Bytes are packed 4 per word by hand
   (the core only does 32-bit memory accesses). */
#include "cm.h"
#define NB 256
#define NW (NB / 4)
#define HSIZE 64
#define MAXCHAIN 12
#define MINM 3
#define MAXM 34
#define NIL 0xFFFFu

static u32 in[NW], out[NW];
static u32 head[HSIZE];
static u32 prevp[NB / 2];          /* two 16-bit chain links per word */
static u32 tok[NB];

static inline u32 getb(const u32 *b, u32 i) { return (b[i >> 2] >> ((i & 3) * 8)) & 255; }
static inline void putb(u32 *b, u32 i, u32 v)
{
    u32 s = (i & 3) * 8;
    b[i >> 2] = (b[i >> 2] & ~(255u << s)) | (v << s);
}
static inline u32 getp(u32 i) { return (prevp[i >> 1] >> ((i & 1) * 16)) & 0xFFFF; }
static inline void setp(u32 i, u32 v)
{
    u32 s = (i & 1) * 16;
    prevp[i >> 1] = (prevp[i >> 1] & ~(0xFFFFu << s)) | (v << s);
}
static inline u32 hash3(u32 i)
{
    return ((getb(in, i) << 5) ^ (getb(in, i + 1) << 2) ^ getb(in, i + 2)) & (HSIZE - 1);
}
static void insert(u32 i)
{
    if (i + MINM <= NB) {
        u32 h = hash3(i);
        setp(i, head[h]);
        head[h] = i;
    }
}

static void gen(void)
{
    for (u32 i = 0; i < NB;) {
        if (i > 16 && (rnd() & 3) == 0) {          /* copy a run from earlier */
            u32 src = i - 1 - (rnd() & 15), len = 4 + (rnd() & 7);
            for (u32 k = 0; k < len && i < NB; k++, i++) putb(in, i, getb(in, src + k));
        } else {
            putb(in, i++, 'a' + (rnd() & 7));
        }
    }
}

static u32 compress(u32 *bits)
{
    u32 nt = 0, i = 0;
    for (u32 k = 0; k < HSIZE; k++) head[k] = NIL;
    while (i < NB) {
        u32 best = 0, bdist = 0;
        if (i + MINM <= NB) {
            u32 p = head[hash3(i)], chain = 0;
            while (p != NIL && chain++ < MAXCHAIN) {
                u32 l = 0;
                while (l < MAXM && i + l < NB && getb(in, p + l) == getb(in, i + l)) l++;
                if (l > best) { best = l; bdist = i - p; }
                p = getp(p);
            }
        }
        if (best >= MINM) {
            tok[nt++] = 0x80000000u | (best << 16) | bdist;
            *bits += 1 + 5 + 8;
            for (u32 k = 0; k < best; k++) insert(i++);
        } else {
            tok[nt++] = getb(in, i);
            *bits += 9;
            insert(i++);
        }
    }
    return nt;
}

static void decompress(u32 nt)
{
    u32 o = 0;
    for (u32 t = 0; t < nt; t++) {
        u32 v = tok[t];
        if (v & 0x80000000u) {
            u32 len = (v >> 16) & 0x7FFF, d = v & 0xFFFF;
            for (u32 k = 0; k < len; k++, o++) putb(out, o, getb(out, o - d));
        } else {
            putb(out, o++, v);
        }
    }
}

static u32 kernel(u32 r[4])
{
    u32 toks = 0, bad = 0, a = 1, b = 0, bits = 0;
    for (u32 r = 0; r < 2; r++) {
        gen();
        u32 nt = compress(&bits);
        toks += nt;
        decompress(nt);
        for (u32 i = 0; i < NW; i++) bad += in[i] != out[i];
        for (u32 i = 0; i < NB; i++) { a += getb(in, i); b += a; }
    }
    r[0] = toks;
    r[1] = bad;
    r[2] = (b << 16) ^ a;
    r[3] = bits;
    return 2 * NB;
}
