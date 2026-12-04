/* hmmer-like: Viterbi over a 16-node profile HMM (match / insert / delete
   states, random integer log-odds scores) for 3 random 32-symbol
   sequences. The inner loop is all max() of sums: branchy DP. */
#include "cm.h"
#define M 16
#define L 32
#define NEG (-1000000)

static i32 msc[M + 1][4];
static i32 tmm[M + 1], tmi[M + 1], tmd[M + 1], tim[M + 1], tii[M + 1], tdm[M + 1], tdd[M + 1];
static i32 mp[M + 1], ip[M + 1], dp[M + 1], mc[M + 1], ic[M + 1], dc[M + 1];

static inline i32 sc(void) { return -(i32)(rnd() & 31); }
static inline i32 max2(i32 a, i32 b) { return a > b ? a : b; }

static u32 kernel(u32 r[4])
{
    for (u32 k = 0; k <= M; k++) {
        for (u32 x = 0; x < 4; x++) msc[k][x] = (i32)(rnd() & 15) - 6;
        tmm[k] = sc() / 4; tmi[k] = sc(); tmd[k] = sc(); tim[k] = sc();
        tii[k] = sc() / 2; tdm[k] = sc(); tdd[k] = sc() / 2;
    }
    u32 total = 0, h = 0;
    for (u32 sq = 0; sq < 3; sq++) {
        for (u32 k = 0; k <= M; k++) { mp[k] = NEG; ip[k] = NEG; dp[k] = NEG; }
        mp[0] = 0;
        i32 best = NEG;
        for (u32 i = 1; i <= L; i++) {
            u32 x = rnd() & 3;
            mc[0] = NEG; ic[0] = NEG; dc[0] = NEG;
            for (u32 k = 1; k <= M; k++) {
                i32 m = max2(max2(mp[k - 1] + tmm[k - 1], ip[k - 1] + tim[k - 1]),
                             max2(dp[k - 1] + tdm[k - 1], -20));      /* local begin */
                mc[k] = m + msc[k][x];
                ic[k] = max2(mp[k] + tmi[k], ip[k] + tii[k]);
                dc[k] = max2(mc[k - 1] + tmd[k - 1], dc[k - 1] + tdd[k - 1]);
                if (mc[k] > best) best = mc[k];
            }
            for (u32 k = 0; k <= M; k++) { mp[k] = mc[k]; ip[k] = ic[k]; dp[k] = dc[k]; }
        }
        total += (u32)best;
        for (u32 k = 0; k <= M; k++) h = (h << 7) ^ (h >> 25) ^ (u32)mp[k];
    }
    r[0] = total;
    r[1] = h;
    r[2] = (u32)mp[M];
    r[3] = (u32)dp[M / 2];
    return 3 * L * M;
}
