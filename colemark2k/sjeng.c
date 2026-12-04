/* sjeng-like: alpha-beta negamax game-tree search with move ordering and a
   threat-counting eval, on a 5x4 connect-four board held in 32-bit
   bitboards (5 bits per column, one spare). Plays a short game. */
#include "cm.h"
#define COLS 5
#define ROWS 4
#define HB (ROWS + 1)
#define BOT(c) (1u << ((c) * HB))
#define TOP(c) (1u << ((c) * HB + ROWS - 1))
#define COL(c) (((1u << ROWS) - 1) << ((c) * HB))
#define FULL (COL(0) | COL(1) | COL(2) | COL(3) | COL(4))
#define DEPTH 4
#define PLIES 10

static const u32 order[COLS] = {2, 1, 3, 0, 4};
static u32 nodes;

static inline u32 line4(u32 b, u32 d) { u32 m = b & (b >> d); return m & (m >> (2 * d)); }
static inline u32 won(u32 b)
{
    return line4(b, 1) | line4(b, HB) | line4(b, HB - 1) | line4(b, HB + 1);
}

static u32 popc(u32 x) { u32 n = 0; while (x) { x &= x - 1; n++; } return n; }

/* open threes: three in a row whose next cell along the line is empty */
static i32 threes(u32 b, u32 empty)
{
    static const u32 dirs[4] = {1, HB, HB - 1, HB + 1};
    i32 n = 0;
    for (u32 i = 0; i < 4; i++) {
        u32 d = dirs[i], t = b & (b >> d) & (b >> (2 * d));
        n += (i32)popc(((t << (3 * d)) | (t >> d)) & empty);
    }
    return n;
}

static i32 eval(u32 cur, u32 all)
{
    u32 empty = FULL & ~all;
    return threes(cur, empty) - threes(all ^ cur, empty);
}

static i32 negamax(u32 cur, u32 all, i32 depth, i32 alpha, i32 beta)
{
    nodes++;
    if (all == FULL) return 0;
    if (depth == 0) return eval(cur, all);
    i32 best = -100000;
    for (u32 i = 0; i < COLS; i++) {
        u32 c = order[i];
        if (all & TOP(c)) continue;
        u32 m = (all + BOT(c)) & COL(c);
        if (won(cur | m)) return 1000 + depth;
        i32 v = -negamax(all ^ cur, all | m, depth - 1, -beta, -alpha);
        if (v > best) best = v;
        if (v > alpha) alpha = v;
        if (alpha >= beta) break;
    }
    return best;
}

static u32 kernel(u32 r[4])
{
    u32 cur = 0, all = 0, moves = 0, scores = 0, ply;
    nodes = 0;
    for (u32 k = 0; k < 2; k++) {                  /* 2 random opening plies */
        u32 c = rnd() % COLS, m = (all + BOT(c)) & COL(c), next = all ^ cur;
        all |= m;
        cur = next;
    }
    for (ply = 0; ply < PLIES && all != FULL; ply++) {
        i32 best = -200000, alpha = -200000;
        u32 bm = 0, bc = 0;
        for (u32 i = 0; i < COLS; i++) {
            u32 c = order[i];
            if (all & TOP(c)) continue;
            u32 m = (all + BOT(c)) & COL(c);
            i32 v = won(cur | m) ? 2000 : -negamax(all ^ cur, all | m, DEPTH - 1, -200000, -alpha);
            if (v > best) { best = v; bm = m; bc = c; }
            if (v > alpha) alpha = v;
        }
        moves = moves * 8 + bc;
        scores += (u32)best;
        if (won(cur | bm)) { ply++; break; }
        u32 next = all ^ cur;          /* other side to move */
        all |= bm;
        cur = next;
    }
    r[0] = nodes;
    r[1] = moves;
    r[2] = scores;
    r[3] = (ply << 24) | (all & 0xFFFFFF);
    return nodes;
}
