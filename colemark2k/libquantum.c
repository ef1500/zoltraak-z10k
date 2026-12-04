/* libquantum-like: a quantum register as 64 basis states (8 qubits) with
   Q14 complex amplitudes. 120 random gates: CNOT, Toffoli, X (bit flips
   over every state, the libquantum hot loop) and phase rotations (complex
   fixed-point multiplies). Then a measurement-style hash. */
#include "cm.h"
#define NS 64
#define NQ 8
#define NG 120

static u32 st[NS];
static i32 re[NS], im[NS];
static const i32 cs[8] = {16384, 15137, 11585, 6270, 0, -6270, -11585, -15137};
static const i32 sn[8] = {0, 6270, 11585, 15137, 16384, 15137, 11585, 6270};

static u32 kernel(u32 r[4])
{
    for (u32 i = 0; i < NS; i++) { st[i] = rnd() & ((1u << NQ) - 1); re[i] = 1 << 11; im[i] = 0; }
    u32 flips = 0;
    for (u32 gi = 0; gi < NG; gi++) {
        u32 kind = rnd() & 3, c = rnd() & 7;
        u32 t = (c + 1 + (rnd() & 3)) & 7, c2 = (t + 1 + (rnd() & 1)) & 7;
        u32 cm = 1u << c, tm = 1u << t, c2m = 1u << c2;
        switch (kind) {
        case 0:                                   /* CNOT */
            for (u32 i = 0; i < NS; i++)
                if (st[i] & cm) { st[i] ^= tm; flips++; }
            break;
        case 1:                                   /* Toffoli */
            for (u32 i = 0; i < NS; i++)
                if ((st[i] & cm) && (st[i] & c2m)) { st[i] ^= tm; flips++; }
            break;
        case 2:                                   /* X */
            for (u32 i = 0; i < NS; i++) st[i] ^= tm;
            flips += NS;
            break;
        default: {                                /* phase rotation on |1> of t */
            u32 a = rnd() & 7;
            i32 ca = cs[a], sa = sn[a];
            for (u32 i = 0; i < NS; i++)
                if (st[i] & tm) {
                    i32 r = re[i], m = im[i];
                    re[i] = (r * ca - m * sa) >> 14;
                    im[i] = (r * sa + m * ca) >> 14;
                }
        }
        }
    }
    u32 h = 2166136261u, ones = 0;
    for (u32 i = 0; i < NS; i++) {
        h = (h ^ st[i]) * 16777619u;
        h = (h ^ (u32)re[i]) * 16777619u;
        h = (h ^ (u32)im[i]) * 16777619u;
        for (u32 s = st[i]; s; s &= s - 1) ones++;
    }
    r[0] = h;
    r[1] = flips;
    r[2] = ones;
    r[3] = (u32)re[0] ^ ((u32)im[NS - 1] << 16);
    return NG * NS;
}
