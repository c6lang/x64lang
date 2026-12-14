/* SPDX-License-Identifier: MIT */
/* tests/fixtures/vexskip.c -- a decodable VEX.256 instruction the direct
 * lowering refuses by name.
 *
 * `vexskip_ymm_load` contains `c5 fe 6f 07` (vmovdqu (%rdi),%ymm0), which
 * x64.decode accepts (M_VEX, vlen=32) and the direct 128-bit lowering refuses.
 * Without --skip-undecodable the default direct lift must fail at that
 * instruction; with --skip-undecodable the body must become a skip row during
 * discovery and the artifact must still be written, naming the VEX.256 reason.
 * The helper is called from _start so it is a reachable root, not dead code.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
 *            -fno-stack-protector -fcf-protection=none -fno-pic
 */
#define SYS_exit 60

__attribute__((noinline))
int vexskip_ymm_load(const void *p)
{
    int ret;
    __asm__ volatile (".byte 0xc5, 0xfe, 0x6f, 0x07"
                      : "=r"(ret)
                      : "D"(p)
                      : "memory");
    return ret;
}

void _start(void)
{
    long ret = 0;
    char buf[32] = {0};
    int v = vexskip_ymm_load(buf);
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"((long)(v & 0))
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
