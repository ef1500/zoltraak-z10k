/* colemark2k: shared bits.
   Every bench is one kernel() that makes its own input from rnd(), does
   the work, leaves 4 check words in r[] and returns how many workload
   units it finished. main() is in here, so every bench runs the same way.

   the io block sits at the very start of dmem (0x4000, see cm.ld):
     io[0..3]  check words (folded over the reps)
     io[4]     seed   <- the host patches this per instance
     io[5]     reps   <- 1 for a speed instance, more for a throughput one
     io[6]     units finished, summed over the reps
   so one binary serves every instance, and only two data words change.

   rules for the cpu2 core: 4 KB code, 4 KB data (stack too), 32-bit
   loads/stores only (no char/short arrays, pack bytes into words by hand),
   no divide instruction (gcc calls libgcc for / and %, which is the point
   of the div and rem benches), and no long (it's 64 bits on the x86 gold).
   Built with -DHOST it's a normal x86 program: ./host_x SEED REPS prints
   io[0..3] and io[6], and that's the golden answer. */
#ifndef CM_H
#define CM_H
#include <stdint.h>
typedef uint32_t u32;
typedef int32_t i32;
typedef uint64_t u64;
typedef int64_t i64;

__attribute__((section(".result"), used)) volatile u32 io[8] = {0, 0, 0, 0, 1, 1, 0, 0};

/* xorshift32: shifts and xors only, so it doesn't add multiplies */
static u32 rs;
static inline u32 rnd(void)
{
    rs ^= rs << 13;
    rs ^= rs >> 17;
    rs ^= rs << 5;
    return rs;
}
static inline u32 rotl(u32 x, u32 k) { return (x << k) | (x >> ((32 - k) & 31)); }

/* Zbc. the core and Spike run the real instructions, the x86 gold gets
   the bit loops, and so does BOOM (-DNO_ZBC), which has no Zbc. */
#if defined(HOST) || defined(NO_ZBC)
static inline u32 clmul(u32 a, u32 b)
{
    u32 r = 0;
    for (u32 i = 0; i < 32; i++) if ((b >> i) & 1) r ^= a << i;
    return r;
}
static inline u32 clmulh(u32 a, u32 b)
{
    u32 r = 0;
    for (u32 i = 1; i < 32; i++) if ((b >> i) & 1) r ^= a >> (32 - i);
    return r;
}
static inline u32 clmulr(u32 a, u32 b)
{
    u32 r = 0;
    for (u32 i = 0; i < 32; i++) if ((b >> i) & 1) r ^= a >> (31 - i);
    return r;
}
#else
static inline u32 clmul(u32 a, u32 b) { u32 r; __asm__("clmul %0,%1,%2" : "=r"(r) : "r"(a), "r"(b)); return r; }
static inline u32 clmulh(u32 a, u32 b) { u32 r; __asm__("clmulh %0,%1,%2" : "=r"(r) : "r"(a), "r"(b)); return r; }
static inline u32 clmulr(u32 a, u32 b) { u32 r; __asm__("clmulr %0,%1,%2" : "=r"(r) : "r"(a), "r"(b)); return r; }
#endif

static u32 kernel(u32 r[4]);

static void cm_main(void)
{
    u32 seed = io[4], reps = io[5], units = 0, acc[4] = {0, 0, 0, 0};
    for (u32 k = 0; k < reps; k++) {
        u32 r[4] = {0, 0, 0, 0};
        rs = (seed + k * 0x9E3779B9u) ^ 0x92D68CA2u;
        if (!rs) rs = 1;
        for (u32 i = 0; i < 4; i++) rnd();
        units += kernel(r);
        for (u32 i = 0; i < 4; i++) acc[i] = rotl(acc[i], 5) ^ r[i];
    }
    for (u32 i = 0; i < 4; i++) io[i] = acc[i];
    io[6] = units;
}

#ifdef HOST
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv)
{
    if (argc > 1) io[4] = (u32)strtoul(argv[1], 0, 0);
    if (argc > 2) io[5] = (u32)strtoul(argv[2], 0, 0);
    cm_main();
    for (int i = 0; i < 4; i++) printf("%08x\n", io[i]);
    printf("%08x\n", io[6]);
    return 0;
}
#else
int main(void)
{
    cm_main();
    return 0;
}
#endif
#endif
