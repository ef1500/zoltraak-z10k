/* huffman: Huffman coding end to end on 384 symbols from a skewed 16-letter
   source (per-instance letter weights).
     1. count frequencies
     2. build the tree: merge the two lightest live nodes until one is left
        (linear scans, ties to the lower index, so it's deterministic)
     3. code lengths from parent links, then canonical codes
     4. encode MSB-first into a packed bit stream
     5. decode bit by bit with the canonical first-code / count tables
   and check the decode against the input. */
#include "cm.h"
#define NS 16
#define NSYM 384
#define MAXN (2 * NS)

static u32 msg[NSYM], freq[MAXN], parent[MAXN], live[MAXN], len[NS], code[NS];
static u32 stream[NSYM / 2];
static u32 cnt[NS + 1], first[NS + 1], idx[NS + 1], sorted[NS];

static u32 kernel(u32 r[4])
{
    u32 w[NS], wsum = 0;
    for (u32 s = 0; s < NS; s++) { w[s] = 1 + (rnd() & 63) * (s < 4 ? 8 : 1); wsum += w[s]; }
    for (u32 i = 0; i < NSYM; i++) {               /* pick a letter by weight */
        u32 t = rnd() % wsum, s = 0;
        while (t >= w[s]) t -= w[s++];
        msg[i] = s;
    }
    for (u32 i = 0; i < MAXN; i++) { freq[i] = 0; parent[i] = 0; live[i] = 0; }
    for (u32 i = 0; i < NSYM; i++) freq[msg[i]]++;
    u32 nn = NS, nlive = 0;
    for (u32 s = 0; s < NS; s++) if (freq[s]) { live[s] = 1; nlive++; }
    while (nlive > 1) {
        u32 a = MAXN, b = MAXN;
        for (u32 i = 0; i < nn; i++) {
            if (!live[i]) continue;
            if (a == MAXN || freq[i] < freq[a]) { b = a; a = i; }
            else if (b == MAXN || freq[i] < freq[b]) b = i;
        }
        freq[nn] = freq[a] + freq[b];
        live[a] = live[b] = 0;
        live[nn] = 1;
        parent[a] = parent[b] = nn;
        nn++;
        nlive--;
    }
    u32 root = nn - 1;
    for (u32 i = 0; i <= NS; i++) cnt[i] = 0;
    for (u32 s = 0; s < NS; s++) {
        u32 l = 0;
        if (freq[s]) {
            for (u32 n = s; n != root; n = parent[n]) l++;
            if (!l) l = 1;                         /* a one-letter message */
        }
        len[s] = l;
        cnt[l]++;
    }
    cnt[0] = 0;
    for (u32 l = 1, c = 0, k = 0; l <= NS; l++) {  /* canonical codes */
        first[l] = c;
        idx[l] = k;
        for (u32 s = 0; s < NS; s++)
            if (len[s] == l) { code[s] = c++; sorted[k++] = s; }
        c <<= 1;
    }
    for (u32 i = 0; i < NSYM / 2; i++) stream[i] = 0;
    u32 bit = 0;
    for (u32 i = 0; i < NSYM; i++) {               /* encode */
        u32 s = msg[i];
        for (u32 k = len[s]; k; k--, bit++)
            stream[bit >> 5] |= ((code[s] >> (k - 1)) & 1) << (31 - (bit & 31));
    }
    u32 bad = 0, rd = 0, h = 0;
    for (u32 i = 0; i < NSYM; i++) {               /* decode */
        u32 c = 0, l = 0;
        for (;;) {
            c = (c << 1) | ((stream[rd >> 5] >> (31 - (rd & 31))) & 1);
            rd++;
            l++;
            if (c - first[l] < cnt[l]) break;
        }
        u32 s = sorted[idx[l] + c - first[l]];
        bad += s != msg[i];
        h = rotl(h, 4) ^ s;
    }
    u32 lh = 0;
    for (u32 s = 0; s < NS; s++) lh = (lh << 2) ^ (len[s] * (s + 1));
    r[0] = bit;
    r[1] = lh;
    r[2] = bad | (rd != bit) << 16;
    r[3] = h;
    return 2 * NSYM;
}
