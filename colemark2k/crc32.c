/* crc32: the zlib/IEEE CRC-32 (reflected, poly 0xEDB88320) over 1 KB of
   random data, three ways that all have to agree:
     clmul    a word at a time, Barrett reduction with two carry-less
              multiplies: v = crc ^ w, q = v ^ clmul(v, K1),
              crc = clmulr(q, K2). (same as tools/directed/crc32_clmul.s)
     table    the usual byte-at-a-time with a 256-entry table (built here)
     bitwise  8 shifts and xors a byte, on every 8th message only
   messages are random slices of the buffer, word aligned, 4..256 bytes. */
#include "cm.h"
#define NW 256
#define K1 0xF7011640u            /* reflected floor(x^64 / P), shifted left 1 */
#define K2 0xEDB88320u            /* reflected P */

static u32 buf[NW], tab[256];

static u32 crc_clmul(u32 off, u32 n)
{
    u32 c = 0xFFFFFFFFu;
    for (u32 i = 0; i < n; i++) {
        u32 v = c ^ buf[off + i];
        c = clmulr(v ^ clmul(v, K1), K2);
    }
    return ~c;
}

static u32 crc_table(u32 off, u32 n)
{
    u32 c = 0xFFFFFFFFu;
    for (u32 i = 0; i < n; i++) {
        u32 w = buf[off + i];
        for (u32 k = 0; k < 4; k++, w >>= 8) c = tab[(c ^ w) & 255] ^ (c >> 8);
    }
    return ~c;
}

static u32 crc_bits(u32 off, u32 n)
{
    u32 c = 0xFFFFFFFFu;
    for (u32 i = 0; i < n; i++) {
        c ^= buf[off + i];
        for (u32 k = 0; k < 32; k++) c = (c >> 1) ^ (K2 & -(c & 1));
    }
    return ~c;
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < 256; i++) {
        u32 c = i;
        for (u32 k = 0; k < 8; k++) c = (c >> 1) ^ (K2 & -(c & 1));
        tab[i] = c;
    }
    for (u32 i = 0; i < NW; i++) buf[i] = rnd();
    u32 bytes = 0, h = 0, bad = 0, msgs = 0;
    while (bytes < 4096) {
        u32 n = 1 + (rnd() & 63), off = rnd() & (NW - 1);
        if (off + n > NW) off = NW - n;
        u32 a = crc_clmul(off, n), b = crc_table(off, n);
        bad += a != b;
        if ((msgs & 7) == 0) bad += a != crc_bits(off, n);
        h = rotl(h, 7) ^ a;
        bytes += 4 * n;
        msgs++;
    }
    u32 full = crc_clmul(0, NW);
    r[0] = h;
    r[1] = full;
    r[2] = bad;
    r[3] = msgs;
    return bytes + 4 * NW;
}
