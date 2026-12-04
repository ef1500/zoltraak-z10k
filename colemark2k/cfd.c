/* cfd: 2D incompressible flow, stable-fluids style (Stam), Q12 fixed point
   on an 8x8 grid with a 1-cell wall border. Each step:
     force      a jet pushes in from the left wall: per-instance row, strength
                1-3 cells/step and swirl, plus a gust on both every step. It's
                strong enough that backtraces near the inlet leave the grid and
                hit advect's clamps, how often depends on the seed (0-18 times),
                so the branch path varies by instance
     diffuse    velocity, 2 Jacobi sweeps with a = 3/4 (so 1+4a = 4: a shift,
                not a divide)
     project    divergence, 10 Jacobi sweeps for pressure, subtract the
                gradient, so the field comes out (nearly) divergence free
     advect     dye carried back along the velocity (semi-Lagrangian
                backtrace + bilinear interpolation: the multiplies)
     walls      no-slip: normal velocity mirrored, dye copied
   6 steps. Checks: kinetic energy, dye mass, leftover divergence, a hash. */
#include "cm.h"
#define N 8
#define W (N + 2)
#define IX(i, j) ((i) + W * (j))
#define ONE 4096

static i32 u[W * W], v[W * W], p[W * W], dv[W * W], d[W * W], t[W * W];
static u32 cells;

static void walls(i32 *x, i32 kind)               /* 1: u, 2: v, 0: scalar */
{
    for (u32 k = 1; k <= N; k++) {
        x[IX(0, k)] = kind == 1 ? -x[IX(1, k)] : x[IX(1, k)];
        x[IX(N + 1, k)] = kind == 1 ? -x[IX(N, k)] : x[IX(N, k)];
        x[IX(k, 0)] = kind == 2 ? -x[IX(k, 1)] : x[IX(k, 1)];
        x[IX(k, N + 1)] = kind == 2 ? -x[IX(k, N)] : x[IX(k, N)];
    }
    x[IX(0, 0)] = (x[IX(1, 0)] + x[IX(0, 1)]) >> 1;
    x[IX(0, N + 1)] = (x[IX(1, N + 1)] + x[IX(0, N)]) >> 1;
    x[IX(N + 1, 0)] = (x[IX(N, 0)] + x[IX(N + 1, 1)]) >> 1;
    x[IX(N + 1, N + 1)] = (x[IX(N, N + 1)] + x[IX(N + 1, N)]) >> 1;
}

static void diffuse(i32 *x, i32 kind)
{
    for (u32 k = 0; k < W * W; k++) t[k] = x[k];
    for (u32 it = 0; it < 2; it++) {
        for (u32 j = 1; j <= N; j++)
            for (u32 i = 1; i <= N; i++)
                x[IX(i, j)] = (4 * t[IX(i, j)] + 3 * (x[IX(i - 1, j)] + x[IX(i + 1, j)] +
                                                     x[IX(i, j - 1)] + x[IX(i, j + 1)])) >> 4;
        walls(x, kind);
        cells += N * N;
    }
}

static i32 project(void)
{
    i32 res = 0;
    for (u32 j = 1; j <= N; j++)
        for (u32 i = 1; i <= N; i++) {
            dv[IX(i, j)] = -(u[IX(i + 1, j)] - u[IX(i - 1, j)] + v[IX(i, j + 1)] - v[IX(i, j - 1)]) >> 1;
            p[IX(i, j)] = 0;
        }
    walls(dv, 0);
    walls(p, 0);
    for (u32 it = 0; it < 10; it++) {
        for (u32 j = 1; j <= N; j++)
            for (u32 i = 1; i <= N; i++)
                p[IX(i, j)] = (dv[IX(i, j)] + p[IX(i - 1, j)] + p[IX(i + 1, j)] +
                               p[IX(i, j - 1)] + p[IX(i, j + 1)]) >> 2;
        walls(p, 0);
        cells += N * N;
    }
    for (u32 j = 1; j <= N; j++)
        for (u32 i = 1; i <= N; i++) {
            u[IX(i, j)] -= (p[IX(i + 1, j)] - p[IX(i - 1, j)]) >> 1;
            v[IX(i, j)] -= (p[IX(i, j + 1)] - p[IX(i, j - 1)]) >> 1;
        }
    walls(u, 1);
    walls(v, 2);
    for (u32 j = 1; j <= N; j++)
        for (u32 i = 1; i <= N; i++) {
            i32 e = u[IX(i + 1, j)] - u[IX(i - 1, j)] + v[IX(i, j + 1)] - v[IX(i, j - 1)];
            res += e < 0 ? -e : e;
        }
    cells += 3 * N * N;
    return res;
}

static void advect(void)
{
    for (u32 k = 0; k < W * W; k++) t[k] = d[k];
    for (u32 j = 1; j <= N; j++)
        for (u32 i = 1; i <= N; i++) {
            i32 x = (i32)i * ONE - u[IX(i, j)], y = (i32)j * ONE - v[IX(i, j)];
            if (x < ONE / 2) x = ONE / 2;
            if (x > N * ONE + ONE / 2) x = N * ONE + ONE / 2;
            if (y < ONE / 2) y = ONE / 2;
            if (y > N * ONE + ONE / 2) y = N * ONE + ONE / 2;
            i32 i0 = x >> 12, j0 = y >> 12, sx = x & (ONE - 1), sy = y & (ONE - 1);
            i32 a = (t[IX(i0, j0)] * (ONE - sy) + t[IX(i0, j0 + 1)] * sy) >> 12;
            i32 b = (t[IX(i0 + 1, j0)] * (ONE - sy) + t[IX(i0 + 1, j0 + 1)] * sy) >> 12;
            d[IX(i, j)] = (a * (ONE - sx) + b * sx) >> 12;
        }
    walls(d, 0);
    cells += N * N;
}

static u32 kernel(u32 r[4])
{
    cells = 0;
    for (u32 k = 0; k < W * W; k++) { u[k] = 0; v[k] = 0; d[k] = 0; p[k] = 0; }
    u32 row = 2 + (rnd() & 3);
    i32 jet = 4096 + (i32)(rnd() & 8191);
    i32 swirl = (i32)(rnd() & 4095) - 2048;
    i32 divs = 0;
    for (u32 step = 0; step < 6; step++) {
        i32 gj = (i32)(rnd() & 8191) - 4096;       /* the gusts */
        i32 gs = (i32)(rnd() & 8191) - 4096;
        for (u32 k = 0; k < 3; k++) {
            u[IX(1, row + k)] += jet + gj;
            v[IX(1 + k, row + k)] += swirl + gs;
            d[IX(1, row + k)] = 255 * 16;
        }
        diffuse(u, 1);
        diffuse(v, 2);
        divs += project();
        advect();
    }
    u32 ke = 0, mass = 0, h = 0;
    for (u32 j = 1; j <= N; j++)
        for (u32 i = 1; i <= N; i++) {
            i32 a = u[IX(i, j)] >> 4, b = v[IX(i, j)] >> 4;
            ke += (u32)(a * a + b * b);
            mass += (u32)d[IX(i, j)];
            h = rotl(h, 3) ^ (u32)u[IX(i, j)] ^ ((u32)v[IX(i, j)] << 12);
        }
    r[0] = ke;
    r[1] = mass;
    r[2] = (u32)divs;
    r[3] = h;
    return cells;
}
