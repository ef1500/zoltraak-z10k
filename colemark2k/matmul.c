/* matmul: 12x12 integer matrix multiply, 4 rounds rotating three matrices
   (each round writes the one it doesn't read). Wraps mod 2^32. */
#include "cm.h"
#define N 12
static u32 m[3][N * N];

static void mm(u32 *x, const u32 *y, const u32 *z)
{
    for (u32 i = 0; i < N; i++)
        for (u32 j = 0; j < N; j++) {
            u32 s = 0;
            for (u32 k = 0; k < N; k++) s += y[i * N + k] * z[k * N + j];
            x[i * N + j] = s;
        }
}

static u32 kernel(u32 r[4])
{
    for (u32 a = 0; a < 3; a++)
        for (u32 i = 0; i < N * N; i++) m[a][i] = rnd() & 0xFF;
    for (u32 r = 0; r < 4; r++) {
        u32 x = r % 3;
        mm(m[x], m[(x + 1) % 3], m[(x + 2) % 3]);
    }
    u32 sum = 0, tr = 0, x = 0;
    for (u32 i = 0; i < N * N; i++) { sum += m[0][i] + m[1][i] + m[2][i]; x ^= m[0][i]; }
    for (u32 i = 0; i < N; i++) tr += m[0][i * N + i];
    r[0] = sum;
    r[1] = tr;
    r[2] = x;
    r[3] = m[2][N * N - 1];
    return 4 * N * N * N;
}
