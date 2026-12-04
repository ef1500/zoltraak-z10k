/* astar-like: A* shortest paths on a 16x12 grid with random walls, binary
   heap open list (lazy deletion), Manhattan heuristic. 10 queries. */
#include "cm.h"
#define W 16
#define H 12
#define N (W * H)
#define CAP (2 * N)
#define INF 0xFFFFu

static u32 wall[N / 32];
static u32 g[N];
static u32 heap[CAP];
static u32 hn, overflow;

static inline u32 is_wall(u32 n) { return (wall[n >> 5] >> (n & 31)) & 1; }
static inline u32 absd(u32 a, u32 b) { return a > b ? a - b : b - a; }
static inline u32 hdist(u32 n, u32 t) { return absd(n & 15, t & 15) + absd(n >> 4, t >> 4); }

static void push(u32 v)
{
    if (hn == CAP) { overflow++; return; }
    u32 i = hn++;
    while (i > 0) {
        u32 p = (i - 1) >> 1;
        if (heap[p] <= v) break;
        heap[i] = heap[p];
        i = p;
    }
    heap[i] = v;
}

static u32 pop(void)
{
    u32 top = heap[0], v = heap[--hn], i = 0;
    for (;;) {
        u32 c = 2 * i + 1;
        if (c >= hn) break;
        if (c + 1 < hn && heap[c + 1] < heap[c]) c++;
        if (v <= heap[c]) break;
        heap[i] = heap[c];
        i = c;
    }
    heap[i] = v;
    return top;
}

static u32 search(u32 s, u32 t, u32 *expanded)
{
    for (u32 i = 0; i < N; i++) g[i] = INF;
    hn = 0;
    g[s] = 0;
    push((hdist(s, t) << 16) | s);
    while (hn) {
        u32 e = pop(), n = e & 0xFFFF, f = e >> 16;
        if (n == t) return g[t];
        if (f > g[n] + hdist(n, t)) continue;          /* stale entry */
        (*expanded)++;
        u32 x = n & 15, y = n >> 4, nb[4], k = 0;
        if (x > 0) nb[k++] = n - 1;
        if (x < W - 1) nb[k++] = n + 1;
        if (y > 0) nb[k++] = n - W;
        if (y < H - 1) nb[k++] = n + W;
        for (u32 j = 0; j < k; j++) {
            u32 m = nb[j];
            if (is_wall(m)) continue;
            u32 ng = g[n] + 1;
            if (ng < g[m]) {
                g[m] = ng;
                push(((ng + hdist(m, t)) << 16) | m);
            }
        }
    }
    return INF;
}

static u32 open_cell(void)
{
    u32 c;
    do c = rnd() & 255; while (c >= N || is_wall(c));
    return c;
}

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < N / 32; i++) wall[i] = 0;
    overflow = 0;
    for (u32 i = 0; i < N; i++)
        if ((rnd() & 3) == 0) wall[i >> 5] |= 1u << (i & 31);
    u32 cost = 0, expanded = 0, hash = 0, unreach = 0;
    for (u32 q = 0; q < 10; q++) {
        u32 s = open_cell(), t = open_cell();
        u32 c = search(s, t, &expanded);
        if (c == INF) unreach++; else cost += c;
        hash = (hash << 5) + hash + c;
    }
    r[0] = cost;
    r[1] = expanded;
    r[2] = hash;
    r[3] = (unreach << 16) | overflow;
    return expanded;
}
