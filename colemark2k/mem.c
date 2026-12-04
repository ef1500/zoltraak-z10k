// gcc may call these for struct copies; word-only, since the harness
// memories only do 32-bit accesses (callers here are word aligned).
// Kept out of wh_bench.c so string.h's fortify macros don't get in the way.
#include <stddef.h>
#include <stdint.h>
void *memcpy(void *d, const void *s, size_t n)
{
    uint32_t *dw = d; const uint32_t *sw = s;
    for (; n >= 4; n -= 4) *dw++ = *sw++;
    return d;
}
void *memset(void *d, int c, size_t n)
{
    uint32_t *dw = d, v = (uint8_t)c * 0x01010101u;
    for (; n >= 4; n -= 4) *dw++ = v;
    return d;
}
