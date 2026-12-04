/* tenmul: tensor multiplies, the shapes ML and physics codes chain up.
     mode-3 product   C[i][j][l] = sum_k A[i][j][k] * B[k][l]   (5x5x5 x 5x5)
     mode-1 product   D[p][j][l] = sum_i M[p][i] * C[i][j][l]   (5x5 x 5x5x5)
     batched matmul   E[b] = F[b] x G[b], 4 batches of 5x5
     contraction      s = sum_ijk A[i][j][k] * D[i][j][k] (a full inner product)
   small signed ints, all multiply-accumulate, wraps mod 2^32. */
#include "cm.h"
#define N 5
#define NB 4

static i32 A[N][N][N], C[N][N][N], D[N][N][N], B[N][N], M[N][N];
static i32 F[NB][N][N], G[NB][N][N], E[NB][N][N];
static u32 macs;

static inline i32 sv(void) { return (i32)(rnd() & 31) - 16; }

static u32 kernel(u32 r[4])
{
    macs = 0;
    for (u32 i = 0; i < N; i++)
        for (u32 j = 0; j < N; j++) {
            B[i][j] = sv();
            M[i][j] = sv();
            for (u32 k = 0; k < N; k++) A[i][j][k] = sv();
            for (u32 b = 0; b < NB; b++) { F[b][i][j] = sv(); G[b][i][j] = sv(); }
        }
    for (u32 i = 0; i < N; i++)                    /* mode-3 */
        for (u32 j = 0; j < N; j++)
            for (u32 l = 0; l < N; l++) {
                i32 s = 0;
                for (u32 k = 0; k < N; k++) s += A[i][j][k] * B[k][l];
                C[i][j][l] = s;
                macs += N;
            }
    for (u32 p = 0; p < N; p++)                    /* mode-1 */
        for (u32 j = 0; j < N; j++)
            for (u32 l = 0; l < N; l++) {
                i32 s = 0;
                for (u32 i = 0; i < N; i++) s += M[p][i] * C[i][j][l];
                D[p][j][l] = s;
                macs += N;
            }
    for (u32 b = 0; b < NB; b++)                   /* batched */
        for (u32 i = 0; i < N; i++)
            for (u32 j = 0; j < N; j++) {
                i32 s = 0;
                for (u32 k = 0; k < N; k++) s += F[b][i][k] * G[b][k][j];
                E[b][i][j] = s;
                macs += N;
            }
    i32 dot = 0;                                   /* full contraction */
    for (u32 i = 0; i < N; i++)
        for (u32 j = 0; j < N; j++)
            for (u32 k = 0; k < N; k++) dot += A[i][j][k] * D[i][j][k];
    macs += N * N * N;
    u32 h = 0, he = 0;
    for (u32 i = 0; i < N; i++)
        for (u32 j = 0; j < N; j++)
            for (u32 k = 0; k < N; k++) h = rotl(h, 3) ^ (u32)D[i][j][k];
    for (u32 b = 0; b < NB; b++)
        for (u32 i = 0; i < N; i++)
            for (u32 j = 0; j < N; j++) he = rotl(he, 5) ^ (u32)E[b][i][j];
    r[0] = h;
    r[1] = he;
    r[2] = (u32)dot;
    r[3] = (u32)C[N - 1][N - 1][N - 1];
    return macs;
}
