/* SPDX-License-Identifier: MIT */
/* tests/fixtures/pltvex.c -- a shared-library caller that tail-jumps through
 * its own PLT stub to an exported VEX.256 function. With --skip-undecodable
 * the target is skipped, so the stub names an explained hole (PLT kind 0 into
 * a skipped body) and the tail jump must trap reason 4 instead of refusing.
 * build: gcc -shared -fPIC -O1 -nostdlib -o libpltvex.so pltvex.c */
__attribute__((noinline))
int pltvex_target(const void *p)
{
    int ret;
    __asm__ volatile (".byte 0xc5, 0xfe, 0x6f, 0x07"
                      : "=r"(ret)
                      : "D"(p)
                      : "memory");
    return ret;
}

__attribute__((noinline, noreturn))
void pltvex_caller(const void *p)
{
    __asm__ volatile ("jmp pltvex_target@PLT" ::: "memory");
    __builtin_unreachable();
}
