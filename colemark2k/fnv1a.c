/* fnv1a: FNV-1a 32 over random-length keys (1..64 bytes) cut from a 1 KB
   buffer, one multiply per byte, which is a long dependent mul chain
   through the HALU. Each key's hash goes into a 64-bucket count table
   (the hash-table use), and a full-buffer hash runs at the end.
   bytes are packed 4 per word, unpacked with shifts. */
#include "cm.h"
#define NW 256
#define NB (NW * 4)
#define TOTAL 3072

static u32 buf[NW], bucket[64];

static inline u32 getb(u32 i) { return (buf[i >> 2] >> ((i & 3) * 8)) & 255; }

static u32 fnv(u32 off, u32 len)
{
    u32 h = 2166136261u;
    for (u32 i = 0; i < len; i++) h = (h ^ getb(off + i)) * 16777619u;
    return h;
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < NW; i++) buf[i] = rnd();
    for (u32 i = 0; i < 64; i++) bucket[i] = 0;
    u32 done = 0, keys = 0, x = 0;
    while (done < TOTAL) {
        u32 len = 1 + (rnd() & 63), off = rnd() & (NB - 1);
        if (off + len > NB) off = NB - len;
        u32 h = fnv(off, len);
        bucket[h >> 26]++;
        x = rotl(x, 9) ^ h;
        done += len;
        keys++;
    }
    u32 full = fnv(0, NB), chi = 0;
    for (u32 i = 0; i < 64; i++) chi += bucket[i] * bucket[i];
    r[0] = x;
    r[1] = full;
    r[2] = chi;
    r[3] = keys;
    return done + NB;
}
