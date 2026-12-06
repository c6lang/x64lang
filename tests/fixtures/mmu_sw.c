/* SPDX-License-Identifier: MIT */
/* tests/fixtures/mmu_sw.c -- lifted fixture for the X2d software MMU.
 *
 * One freestanding x86-64 program (no libc, static, non-PIE).  The scenario
 * is either compiled in (MMU_MODE, used by the benchmark baselines) or read
 * from a guest command word at MMU_CMD_VA (used by the functional harness so
 * one wasm instance can run many scenarios and switch address spaces).
 *
 *   0  write 0x1122334455667788 at MMU_TEST_VA, print {old,new}
 *   1  read MMU_TEST_VA, print it
 *   2  read MMU_TEST_VA (expected PROT_NONE trap)
 *   3  write MMU_TEST_VA (expected PROT_NONE trap)
 *   4  write then read MMU_TEST_VA (expected after mprotect RW), print value
 *   5  COW write: print {old,new}
 *   6  hot loop: MMU_BENCH_N reads over 8 pages, print checksum
 *   7  cold loop: MMU_BENCH_N reads over 1024 pages, print checksum
 *   8  mprotect loop: MMU_BENCH_N READ/RW transitions, print "mprotect-done"
 *   9  COW write loop over MMU_PAGES pages, print last value
 *  10  default-window smoke: .data global and stack value
 *  11  write to a PROT_READ page (expected trap)
 *  12  syscall buffers: clock_gettime/read/arch_prctl into MMU_TEST_VA,
 *      print the three returns (-EFAULT when the page is not writable)
 *  13  COW out-parameter: sentinel in .data, clock_gettime into it, print
 *  14  (parent, pre-fork) write the COW sentinel into .data and print it
 *  15  (child, post-fork) clock_gettime into .data and print it
 *  16  (parent, post-fork) print .data, which must still be the sentinel
 *  17  wide loop: write page index into 2048 pages (8 MiB), then
 *      MMU_BENCH_N reads over them, print checksum
 *  18  read page 1 of the test mapping (VA + 4096), print it
 *  19  COW write to page 1: print {old,new}
 *
 * The three software-MMU optimizations each added fixture modes; they are
 * merged here into one numbering with no duplicate case labels: item 3 owns
 * 20-24, item 2 owns 25-26, item 6 owns 27-28.
 *
 *  20  mmap bump accounting: one page more than the whole window -> -ENOMEM,
 *      then the usable window -> the window base, then one more page ->
 *      -ENOMEM (item 3's mmap guard)
 *  21  mmap guard trap: map the usable window, touch its last 8 bytes, print
 *      "last-ok", then read the guard page one byte past it (expected trap)
 *  22  heap window guard: read HEAP_BASE + heap data (expected trap; that is
 *      the last page before RT_BASE)
 *  23  rt window guard: read RT_BASE+RT_SIZE (expected trap)
 *  24  stack pad: read the pad above the initial top (must work, print
 *      "pad-ok"), then read STACK_SIZE+4096+16 past the stack base (expected
 *      trap) -- the LF_STACK_PAD regression pair
 *  25  4096-page loop (16 MiB): write page index into 4096 pages, then
 *      MMU_BENCH_N reads over them, print checksum.  That is exactly the
 *      4096-set L1 capacity, so the loop must run with (almost) no 2 MiB block
 *      hits, which is what the old 1024-set array could not do for 2048 pages.
 *  26  8192-page loop (32 MiB): two pages share every L1 set by construction,
 *      so this is the conflict case -- it pins down that a conflicting working
 *      set stays correct and is served by the block TLB, not by the helper.
 *  27  write page 0 then page 1 (two siblings of one 2 MiB block), print
 *      {old0, old1, new0, new1} -- the second write must still COW
 *  28  write page 0, then read page 0 and page 1, print {page0, page1}
 *
 * Modes 25 and 26 exist only for the 4096-set inline-L1 fixtures and are
 * compiled in with MMU_MODE_EXTRAS (tests/mmu_sw.sh passes it for exactly
 * those two builds).  Every other build omits it, so the default-mode
 * fixtures stay byte-identical -- the default-artifact manifest checks them.
 *
 * The boundary suite (the MMU-state isolation tests) owns 40-43.  They exist
 * only in the MMU_CMD_VA build: the host places a 64-bit address in the second
 * word of the command page (MMU_CMD_VA + 8) and the guest dereferences or maps
 * it.  That is how the suite attacks the MMU's own linear memory from inside
 * the guest -- a real lifted load/store, not a host API call.
 *
 *  40  read the u64 at the host-supplied address, print it
 *  41  read/write/read the u64 at the host-supplied address, print {old,new}
 *  42  guest mmap(4096, RW) with the host-supplied address as the hint; print
 *      the returned VA and the value read back after storing a sentinel
 *  43  guest mprotect(host-supplied address, 4096, RW): print the return value
 *      (an address the guest does not own must not become mapped)
 *
 * The `arg` word is read inside the cases, not at the top of _start, so no
 * existing mode gains a new guest access to the command page.
 */
#define SYS_read 0
#define SYS_write 1
#define SYS_mmap 9
#define SYS_mprotect 10
#define SYS_arch_prctl 158
#define SYS_clock_gettime 228
#define SYS_exit 60
#define ARCH_GET_FS 0x1003

#define MAP_PRIVATE 2
#define MAP_ANONYMOUS 0x20

/* The guest layout the window guard modes address.  These mirror
 * src/x64/machine.c6 (soft_mmu_heap_size / soft_mmu_mmap_base /
 * soft_mmu_mmap_size) and the power-of-two window table the lifter emits in
 * --soft-mmu mode; tests/mmu_host.mjs derives the same numbers from
 * @x64_mmu_win_* and fails first if the layout moves.  All three places move
 * together or the guard modes stop pointing at guard pages. */
#define WIN_HEAP_BASE 0x04000000ULL
#define WIN_HEAP_DATA 0x0001fff000ULL /* 32 MiB - 4 KiB: guard starts here, at
                                       * the last page before RT_BASE */
#define WIN_MMAP_BASE 0x80000000ULL
#define WIN_MMAP_DATA 0x007fff000ULL  /* usable: the 128 MiB window - 4 KiB */
#define WIN_MMAP_TOTAL 0x008000000ULL /* the whole window, guard page included */
#define WIN_RT_BASE 0x06000000ULL
#define WIN_RT_SIZE 0x0000010000ULL
#define WIN_STACK_TOP 0x7fffff810000ULL /* base + STACK_SIZE */

typedef unsigned long long u64;

#ifndef MMU_MODE
#define MMU_MODE 0
#endif
#ifndef MMU_TEST_VA
#define MMU_TEST_VA 0x0000000040000000ULL
#endif
#ifndef MMU_BENCH_N
#define MMU_BENCH_N 1000000
#endif
#ifndef MMU_PAGES
#define MMU_PAGES 64
#endif

#define PROT_READ 1
#define PROT_WRITE 2

static volatile u64 g_data = 0x1122334455667788ULL;
/* Two words a syscall writes into; mode 13/14/15/16 use it for the COW test. */
static u64 g_cow_ts[2] = {0x1111111111111111ULL, 0x2222222222222222ULL};
#define COW_SENTINEL0 0x1111111111111111ULL
#define COW_SENTINEL1 0x2222222222222222ULL

static long syscall3(long nr, long a1, long a2, long a3)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3)
                      : "rcx", "r11", "memory");
    return ret;
}

static long syscall2(long nr, long a1, long a2)
{
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2)
                      : "rcx", "r11", "memory");
    return ret;
}

#ifdef MMU_CMD_VA
/* Only the all-in-one (host-driven) fixture needs a six-argument syscall.
 * Keeping it inside this guard is deliberate: the benchmark baselines compiled
 * from this file must stay byte-identical. */
static long syscall6(long nr, long a1, long a2, long a3, long a4, long a5,
                     long a6)
{
    long ret;
    register long r10 __asm__("r10") = a4;
    register long r8 __asm__("r8") = a5;
    register long r9 __asm__("r9") = a6;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(nr), "D"(a1), "S"(a2), "d"(a3),
                        "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}
#endif

static void write_all(const char *p, unsigned long n)
{
    syscall3(SYS_write, 1, (long)p, (long)n);
}

/* One 8-byte guest load/store through a register-indirect form.  The window
 * guard modes address *layout constants*, and gcc folds a constant address
 * into `movabs 0x..., %rax` (48 a1), which this front end does not lift yet;
 * spelling the access as `mov (%reg), %reg` keeps the guest instruction a
 * plain load/store that goes through the MMU probe, which is exactly what the
 * guard modes must exercise. */
static u64 load64(u64 addr)
{
    u64 v;
    __asm__ volatile ("mov (%1), %0" : "=r"(v) : "r"(addr) : "memory");
    return v;
}

static void store64(u64 addr, u64 v)
{
    __asm__ volatile ("mov %1, (%0)" : : "r"(addr), "r"(v) : "memory");
}

/* anonymous private mmap.  The runtime's sys_mmap ignores the hint and models
 * only MAP_PRIVATE|MAP_ANONYMOUS with fd == -1 and offset 0, which is exactly
 * what the guard modes below need. */
static long raw_mmap(unsigned long len, unsigned long prot)
{
    long ret;
    register long r10 __asm__("r10") = (long)(MAP_PRIVATE | MAP_ANONYMOUS);
    register long r8 __asm__("r8") = -1L;
    register long r9 __asm__("r9") = 0;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"((long)SYS_mmap), "D"(0), "S"(len), "d"(prot),
                        "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}

static void puthex(u64 v)
{
    char out[17];
    int i;
    for (i = 15; i >= 0; i--) {
        unsigned d = (unsigned)(v & 0xf);
        out[i] = (char)(d < 10 ? '0' + d : 'a' + (d - 10));
        v >>= 4;
    }
    write_all(out, 16);
}

static void putstr(const char *s)
{
    unsigned long n = 0;
    while (s[n] != 0)
        n++;
    write_all(s, n);
}

static void exit_now(long code)
{
    syscall2(SYS_exit, code, 0);
    __builtin_unreachable();
}

void _start(void)
{
    volatile u64 *p = (volatile u64 *)(u64)MMU_TEST_VA;
    u64 old;
    u64 now;
    u64 sum;
    int i;
#ifdef MMU_CMD_VA
    int mode = *(volatile int *)(u64)MMU_CMD_VA;
#else
    int mode = MMU_MODE;
#endif

    switch (mode) {
    case 0:
        old = *p;
        *p = 0x1122334455667788ULL;
        now = *p;
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all("\n", 1);
        break;
    case 1:
        puthex(*p);
        write_all("\n", 1);
        break;
    case 2:
        old = *p;
        puthex(old);
        write_all("\n", 1);
        break;
    case 3:
        *p = 0xaabbccddeeff0011ULL;
        putstr("write-returned\n");
        break;
    case 4:
        *p = 0x1234567890abcdefULL;
        puthex(*p);
        write_all("\n", 1);
        break;
    case 5:
        old = *p;
        *p = 0xdeadbeefcafebabeULL;
        now = *p;
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all("\n", 1);
        break;
    case 6:
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++)
            sum += p[(i & 7) * 512];
        puthex(sum);
        write_all("\n", 1);
        break;
    case 7:
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++)
            sum += p[(i & 1023) * 512];
        puthex(sum);
        write_all("\n", 1);
        break;
    case 8:
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++) {
            long prot = (i & 1) ? (PROT_READ | PROT_WRITE) : PROT_READ;
            sum += (u64)syscall3(SYS_mprotect, (long)(u64)MMU_TEST_VA, 4096,
                                 prot);
        }
        if (sum != 0)
            putstr("mprotect-fail\n");
        else
            putstr("mprotect-done\n");
        break;
    case 9:
        for (i = 0; i < MMU_PAGES; i++)
            p[(u64)i * 512] = 0x1000000000000000ULL + (u64)i;
        puthex(p[(u64)(MMU_PAGES - 1) * 512]);
        write_all("\n", 1);
        break;
    case 10:
        puthex(g_data);
        write_all(" ", 1);
        g_data = 0x8877665544332211ULL;
        puthex(g_data);
        write_all(" ", 1);
        {
            volatile u64 sv = 0x0123456789abcdefULL;
            puthex(sv);
        }
        write_all("\n", 1);
        break;
    case 11:
        *p = 0x5555555555555555ULL;
        putstr("write-returned\n");
        break;
    case 12:
        /* Every syscall buffer goes through the MMU.  A page the guest cannot
         * write is -EFAULT (-14) for the syscall, not a fatal fault, and the
         * out-parameter is resolved through the write path so a COW page is
         * copied before the host stores into it. */
        old = (u64)syscall2(SYS_clock_gettime, 0, (long)(u64)MMU_TEST_VA);
        now = (u64)syscall3(SYS_read, 0, (long)(u64)MMU_TEST_VA, 8);
        sum = (u64)syscall2(SYS_arch_prctl, ARCH_GET_FS, (long)(u64)MMU_TEST_VA);
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all(" ", 1);
        puthex(sum);
        write_all("\n", 1);
        break;
    case 13:
        g_cow_ts[0] = COW_SENTINEL0;
        g_cow_ts[1] = COW_SENTINEL1;
        puthex(g_cow_ts[0]);
        write_all(" ", 1);
        puthex(g_cow_ts[1]);
        write_all(" ", 1);
        syscall2(SYS_clock_gettime, 0, (long)(u64)g_cow_ts);
        puthex(g_cow_ts[0]);
        write_all(" ", 1);
        puthex(g_cow_ts[1]);
        write_all("\n", 1);
        break;
    case 14:
        g_cow_ts[0] = COW_SENTINEL0;
        g_cow_ts[1] = COW_SENTINEL1;
        puthex(g_cow_ts[0]);
        write_all(" ", 1);
        puthex(g_cow_ts[1]);
        write_all("\n", 1);
        break;
    case 15:
        syscall2(SYS_clock_gettime, 0, (long)(u64)g_cow_ts);
        puthex(g_cow_ts[0]);
        write_all(" ", 1);
        puthex(g_cow_ts[1]);
        write_all("\n", 1);
        break;
    case 16:
        puthex(g_cow_ts[0]);
        write_all(" ", 1);
        puthex(g_cow_ts[1]);
        write_all("\n", 1);
        break;
    case 17:
        /* 8 MiB working set: 2048 pages over the 4096-set inline L1, so every
         * page owns its own set -- after the warm-up pass the loop is
         * L1-resident and the inline 2 MiB block TLB only serves the residual
         * first-touch misses (the counters in tests/mmu_host.mjs check that:
         * block-TLB hits stay under 4096 and the helper is never called).  The
         * loop runs at MMU_TEST_VA, which tests/mmu_sw.sh sets to 0x30000000:
         * outside every emitted window, so the host's map is a plain mapping
         * rather than a demand window's PTE range. */
        for (i = 0; i < 2048; i++)
            p[(u64)i * 512] = (u64)i;
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++)
            sum += p[(i & 2047) * 512];
        puthex(sum);
        write_all("\n", 1);
        break;
    case 18:
        puthex(p[512]);
        write_all("\n", 1);
        break;
    case 19:
        old = p[512];
        p[512] = 0xdeadbeefcafebabeULL;
        now = p[512];
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all("\n", 1);
        break;
    case 20: {
        /* Item 3, mmap bump accounting: the emitted mmap window keeps its top
         * page as an unmapped guard, so the bump allocator can never hand out
         * the page at MMAP_BASE + usable.  The window is 128 MiB (usable
         * 128 MiB - 4 KiB), so the three returns are: one page more than the
         * whole window -> -ENOMEM, the whole usable window -> the window base,
         * and one more page -> -ENOMEM again.  The three returns are the whole
         * contract. */
        long a = raw_mmap(WIN_MMAP_TOTAL, PROT_READ | PROT_WRITE);
        long b = raw_mmap(WIN_MMAP_DATA, PROT_READ | PROT_WRITE);
        long c = raw_mmap(4096, PROT_READ | PROT_WRITE);
        puthex((u64)a);
        write_all(" ", 1);
        puthex((u64)b);
        write_all(" ", 1);
        puthex((u64)c);
        write_all("\n", 1);
        break;
    }
    case 21: {
        /* Item 3, mmap guard: the last mapped byte is usable, one byte past
         * the window's data is a trap. */
        long b = raw_mmap(WIN_MMAP_DATA, PROT_READ | PROT_WRITE);
        store64((u64)b + WIN_MMAP_DATA - 8, 0x7766554433221100ULL);
        puthex(load64((u64)b + WIN_MMAP_DATA - 8));
        write_all(" last-ok\n", 9);
        /* b + usable: the guard page inside the window. */
        old = load64((u64)b + WIN_MMAP_DATA);
        puthex(old);
        write_all("\n", 1);
        break;
    }
    case 22:
        /* Item 3, heap guard: one byte past the heap window's data, i.e. the
         * last page before RT_BASE. */
        old = load64(WIN_HEAP_BASE + WIN_HEAP_DATA);
        puthex(old);
        write_all("\n", 1);
        break;
    case 23:
        /* Item 3, rt guard: one byte past the runtime window's data. */
        old = load64(WIN_RT_BASE + WIN_RT_SIZE);
        puthex(old);
        write_all("\n", 1);
        break;
    case 24: {
        /* Item 3, stack pad: the readable 4 KiB above the initial stack top is
         * inside the mapped part (the LF_STACK_PAD fix), so these two reads
         * must work; STACK_SIZE + 4096 + 16 past the stack base is the first
         * byte of the guard and must trap. */
        old = load64(WIN_STACK_TOP);
        now = load64(WIN_STACK_TOP + 8);
        (void)(old ^ now);
        putstr("pad-ok\n");
        old = load64(WIN_STACK_TOP + 512 * 8 + 16);
        puthex(old);
        write_all("\n", 1);
        break;
    }
#ifdef MMU_MODE_EXTRAS
    case 25:
        /* Item 2: 16 MiB working set -- 4096 pages, one per inline L1 set (ids
         * 0..4095 share no set, so the sequential walk is conflict-free). */
        for (i = 0; i < 4096; i++)
            p[(u64)i * 512] = (u64)i;
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++)
            sum += p[(i & 4095) * 512];
        puthex(sum);
        write_all("\n", 1);
        break;
    case 26:
        /* Item 2: 32 MiB working set -- 8192 pages, two per L1 set, so every
         * access is an L1 conflict and the 2 MiB block TLB has to serve it. */
        for (i = 0; i < 8192; i++)
            p[(u64)i * 512] = (u64)i;
        sum = 0;
        for (i = 0; i < MMU_BENCH_N; i++)
            sum += p[(i & 8191) * 512];
        puthex(sum);
        write_all("\n", 1);
        break;
#endif
    case 27:
        /* Item 6: two pages of one 2 MiB block, written in one run: the first
         * write takes the COW copy of page 0 (and republishes page 0's inline
         * entries), the second must still COW page 1.  A stale inline entry
         * for page 1 -- or a block entry the copy should have retired -- makes
         * the second write land in the shared frame, which the counters catch
         * as "no copy".  Prints {old0, old1, new0, new1}. */
        old = *p;
        *p = 0xa0a0a0a0a0a0a0a0ULL;
        now = p[512];
        p[512] = 0xb1b1b1b1b1b1b1b1ULL;
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all(" ", 1);
        puthex(*p);
        write_all(" ", 1);
        puthex(p[512]);
        write_all("\n", 1);
        break;
    case 28:
        /* Item 6: write page 0, then read page 0 and page 1 through the inline
         * probe.  Combined with a COW copy done just before it (and an inline
         * L1 eviction, see tests/mmu_host.mjs), this is the value-level check
         * that no cached translation of the copied page survived.  Prints
         * {page0, page1}. */
        *p = 0xdeadbeefcafebabeULL;
        puthex(*p);
        write_all(" ", 1);
        puthex(p[512]);
        write_all("\n", 1);
        break;
#ifdef MMU_CMD_VA
    case 40: {
        /* A real lifted load from the address the host chose.  When that
         * address is the MMU's own linear memory the access must trap, and it
         * must trap with the guest address the host passed, not silently read
         * the runtime's state. */
        u64 a = *(volatile u64 *)(u64)(MMU_CMD_VA + 8);
        old = *(volatile u64 *)(u64)a;
        puthex(old);
        write_all("\n", 1);
        break;
    }
    case 41: {
        u64 a = *(volatile u64 *)(u64)(MMU_CMD_VA + 8);
        old = *(volatile u64 *)(u64)a;
        *(volatile u64 *)(u64)a = 0x5a5a5a5a5a5a5a5aULL;
        now = *(volatile u64 *)(u64)a;
        puthex(old);
        write_all(" ", 1);
        puthex(now);
        write_all("\n", 1);
        break;
    }
    case 42: {
        /* A guest-issued anonymous mapping, with the host-supplied address as
         * the mmap hint.  The host checks the VA's frame against the runtime's
         * own linear ranges, and that a hint inside them is ignored. */
        u64 a = *(volatile u64 *)(u64)(MMU_CMD_VA + 8);
        long r = syscall6(SYS_mmap, (long)a, 4096, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        puthex((u64)r);
        write_all(" ", 1);
        if (r > 0) {
            *(volatile u64 *)(u64)r = 0x0123456789abcdefULL;
            puthex(*(volatile u64 *)(u64)r);
        } else {
            putstr("no-map");
        }
        write_all("\n", 1);
        break;
    }
    case 43: {
        /* A guest mprotect on an address it does not own: it must fail and it
         * must not create a mapping for the address. */
        u64 a = *(volatile u64 *)(u64)(MMU_CMD_VA + 8);
        long r = syscall3(SYS_mprotect, (long)a, 4096, PROT_READ | PROT_WRITE);
        puthex((u64)r);
        write_all("\n", 1);
        break;
    }
#endif
    default:
        putstr("bad-mode\n");
        break;
    }
    exit_now(0);
}
