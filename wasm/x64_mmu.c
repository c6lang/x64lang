/* SPDX-License-Identifier: MIT */
/* wasm/x64_mmu.c -- opt-in software MMU for x64lang (X2d).
 *
 * This file is compiled into the lifted module only when the runtime is built
 * with -DX64_SOFT_MMU=1 (scripts/build-wasm.sh --soft-mmu).  The default
 * x64lang build does not reference it; without the macro every guest access
 * keeps the window-based @x64_addr path.
 *
 * -DX64_MMU_OUTLINE (scripts/build-wasm.sh --soft-mmu-outline) records that the
 * IR side was lifted with the inline TLB probe outlined into
 * x64_mmu_read()/x64_mmu_write() calls.  Nothing here changes behaviour under
 * it: the helpers below are the same authority the probe missed into, so the
 * macro only marks the build for a follow-up that may trim the inline fill
 * code.  A soft-MMU runtime without it keeps emitting and filling the probe.
 *
 * Model
 * -----
 *   - 4 KiB pages over a physical arena that grows on demand.
 *   - Every process owns a sparse four-level page table (the x86-64 9/9/9/12
 *     split, 48-bit guest VA) stored in runtime-owned linear memory.
 *   - Guest code never receives a pointer into the guest windows.  The two
 *     IR helpers x64_mmu_read()/x64_mmu_write() resolve (pid, vaddr) through
 *     the TLB and page table and return a pointer into the arena.  A raw guest
 *     address that bypasses the helper is unreachable from lifted code in this
 *     mode: @x64_addr and @x64_store_addr are re-emitted by the lifter to call
 *     these helpers.
 *   - Permission faults are deterministic: the helper calls
 *     __x64_prot_fault() exactly like the X2b software-mprotect path.
 *   - fork() gives the child a private page-table copy; writable pages are
 *     shared read-only with a COW bit.  The first write copies the page,
 *     updates only the writer's PTE, and decrements the old frame's refcount.
 *   - The API (x64_mmu_map/unmap/protect/context_switch/fork/load/store/fetch)
 *     never returns a host pointer to a guest.  Only the internal IR helpers
 *     return arena offsets, and only for the length of one lowered access.
 *
 * The page-table/TLB/COW core is a port of the X2c POC (/tmp/x64-softmmu):
 * same PTE permission bits, same COW rule, same TLB-hit/page-walk split.
 * Differences forced by the x64lang wasm target: linear-memory allocation
 * instead of malloc, a 4-level 48-bit VA split instead of the POC's 2-level
 * 32-bit one, and arena-pointer accessors for the IR instead of value-copy
 * helpers.
 *
 * No capacity limits (X2x)
 * ------------------------
 * Nothing below has a fixed table size.  The arena, the frame table, the page
 * table pool, the process table and the C TLB are all allocated from the
 * module's linear memory and grow with `memory.grow`, so a guest is bounded by
 * the wasm32 address space (4 GiB), not by a number in this file.  Two
 * structures are deliberately still fixed:
 *
 *   - the *inline* fast TLBs (`x64_ftlb_*` 1024 entries and `x64_btlb_*` 64
 *     entries).  The lifted load/store path indexes them directly with a
 *     compile-time mask, so their geometry is a contract with the lifter (see
 *     `X64_MMU_FTLB_SETS`/`X64_MMU_IBTLB_SETS`).  They are level-0 caches, not
 *     the translation cache: every miss is served by the unbounded C TLB, so
 *     a page working set larger than 4 MiB costs an inline block hit, and only
 *     a chunk working set larger than 128 MiB costs a helper call.
 *   - the 64 KiB block summaries, which grow with the page-table pool.
 *
 * Two translation caches sit in front of the page table:
 *
 *   - the inline fast TLB, probed by the lifted load/store path itself with
 *     one tag compare and no call;
 *   - the C TLB (`g_tlb`), consulted by the helpers on an inline miss.  It is
 *     4-way set-associative, per-process generations make a flush one counter
 *     bump, and the set count doubles when evictions show the working set no
 *     longer fits.  Its capacity is therefore unbounded too.
 *
 * Range operations (map/unmap/mprotect over many pages) are driven by a
 * chunked engine: one four-level walk per 2 MiB instead of one per 4 KiB page,
 * plus a 64 KiB block summary per leaf table that lets an idempotent mprotect
 * skip 16 PTEs at a time and lets the presence preflight answer from the
 * summary.  4 KiB is still the granularity of the page table itself, so a
 * partial block just falls back to per-page updates.
 */

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long long u64;
typedef long long i64;
typedef unsigned long x64_usize;

/* Provided by wasm/x64_runtime.c in the same link (the lifted IR also calls
 * these libc-shaped functions, so the module has exactly one definition). */
extern void *memcpy(void *dst, const void *src, x64_usize n);
extern void *memset(void *dst, int c, x64_usize n);

#if defined(__wasm__)
#define X64_MMU_EXPORT(name) __attribute__((export_name(#name)))
#define X64_MMU_ENTRY
#elif defined(__x86_64__)
#define X64_MMU_EXPORT(name)
#define X64_MMU_ENTRY __attribute__((force_align_arg_pointer))
#else
#define X64_MMU_EXPORT(name)
#define X64_MMU_ENTRY
#endif

/* ------------------------------------------------------------------ */
/* Configuration                                                       */
/* ------------------------------------------------------------------ */

/* Inline fast TLB (X2w/X2w4).  These four arrays are read directly by the
 * lifted IR (src/x64/machine.c6, `mmu_fast_ptr`), so the set count and the
 * element type are a contract with the lifter: `MMU_FTLB_SETS`/
 * `MMU_FTLB_MASK` there must equal this number and this number - 1.  A
 * mismatch is a silent wrong pointer, not a compile error, so the two sites
 * are the only place the number appears.
 *
 * 4096 sets (128 KiB for the four arrays, +96 KiB over the original 1024) make
 * the 16 MiB / 4096-page working set fit exactly, which is what removes the
 * per-access 2 MiB block-TLB cost from an 8-16 MiB loop.  The price of a
 * bigger array is a bigger whole-array flush, which is why the tag carries an
 * epoch (X64_MMU_FTLB_EPOCH_SHIFT) instead of being cleared: see
 * ftlb_bump_epoch(). */
#ifndef X64_MMU_FTLB_SETS
#define X64_MMU_FTLB_SETS 4096
#endif
/* Bits 52..63 of an L1 tag hold the flush epoch (`x64_ftlb_etag`).  The guest
 * VA limit is 2^48, so a vpn never reaches bit 52 and the two fields cannot
 * overlap.  The lifter carries the same number as MMU_FTLB_EPOCH_SHIFT. */
#define X64_MMU_FTLB_EPOCH_SHIFT 52
#define X64_MMU_FTLB_EPOCH_MASK  (-1ll << X64_MMU_FTLB_EPOCH_SHIFT)
/* Starting geometry of the C TLB.  Both grow on demand: `g_tlb_sets` doubles
 * when the eviction count shows the working set no longer fits, so these are
 * where the table starts, not a limit. */
#ifndef X64_MMU_TLB_SETS
#define X64_MMU_TLB_SETS 256
#endif
#ifndef X64_MMU_TLB_WAYS
#define X64_MMU_TLB_WAYS 4
#endif
/* Level-2 block TLB: 2 MiB translations, a small 4-way cache.  It is only
 * consulted when the level-1 cache misses, and only holds chunks whose 512
 * PTEs are uniform and map a consecutive frame run. */
#ifndef X64_MMU_BLKTLB_SETS
#define X64_MMU_BLKTLB_SETS 16
#endif
/* Inline level-2 block TLB (W2c).  Another fixed-geometry array pair, but for
 * 2 MiB chunks: the lifted load/store path probes it with one (chunk,pid)
 * compare after the 4 KiB L1 misses, so a working set larger than the 1024
 * L1 entries stays on the inline path instead of calling the C helper.  The
 * geometry is a contract with the lifter (x64.machine.MmuFast) exactly like
 * X64_MMU_FTLB_SETS.  Direct-mapped, 64 sets: 8 MiB (4 chunks) and the
 * two-process fixtures coexist without aliasing. */
#ifndef X64_MMU_IBTLB_SETS
#define X64_MMU_IBTLB_SETS 64
#endif
/* Tables per page-table pool chunk.  Chunks are never moved, so a pointer a
 * walk holds stays valid while the pool grows. */
#ifndef X64_MMU_PT_PER_CHUNK
#define X64_MMU_PT_PER_CHUNK 1024
#endif
/* Highest pid this model accepts.  Not a policy limit: 1M processes would need
 * 2 GiB of page tables, so the bound only stops a bogus pid from making the
 * process table eat the whole address space before the allocation fails. */
#ifndef X64_MMU_PID_MAX
#define X64_MMU_PID_MAX (1u << 20)
#endif
/* Native builds (tests only; the lifted module is wasm32) have no memory.grow,
 * so they carve the same structures out of one static pool. */
#ifndef X64_MMU_NATIVE_POOL
#define X64_MMU_NATIVE_POOL (256u * 1024u * 1024u)
#endif

#define X64_MMU_PAGE_SHIFT 12
#define X64_MMU_PAGE_SIZE  (1u << X64_MMU_PAGE_SHIFT)
#define X64_MMU_PAGE_MASK  (X64_MMU_PAGE_SIZE - 1u)
#define X64_MMU_VA_LIMIT   (1ull << 48)
#define X64_MMU_PT_ENTRIES 512u

/* A leaf page table covers 2 MiB (512 PTEs) and is the unit of one four-level
 * walk; a 64 KiB block (16 PTEs) is the unit of the permission summary. */
#define X64_MMU_CHUNK_PAGES X64_MMU_PT_ENTRIES
#define X64_MMU_CHUNK_SHIFT 21
#define X64_MMU_CHUNK_SIZE  ((u64)X64_MMU_CHUNK_PAGES * X64_MMU_PAGE_SIZE)
#define X64_MMU_CHUNK_MASK  (X64_MMU_CHUNK_SIZE - 1u)
#define X64_MMU_BLK_PAGES   16u  /* 64 KiB / 4 KiB */
#define X64_MMU_BLK_COUNT   (X64_MMU_PT_ENTRIES / X64_MMU_BLK_PAGES) /* 32 */

/* PTE permission bits, modelled on the x86-64 low bits. */
#define X64_PTE_PRESENT (1u << 0)
#define X64_PTE_WRITABLE (1u << 1)
#define X64_PTE_READ    (1u << 2)
#define X64_PTE_EXEC    (1u << 3)
/* Item 4: a *huge* entry.  It lives in the level-1 (PD) slot that would
 * otherwise point at a leaf table and describes a whole 2 MiB chunk:
 * `(pfn_base << 12) | perms | X64_PTE_HUGE`, where the chunk's 512 pages are
 * the 512 consecutive frames pfn_base..pfn_base+511.  It is not a second page
 * size in the page-table model -- the granule stays 4 KiB and `frame_alloc_run`
 * already hands out each mapping as one physically contiguous run -- it is one
 * *entry* for 512 pages, which is what makes map/mprotect/unmap/fork over a
 * large mapping O(chunks) instead of O(pages).  Bit 8 is deliberately outside
 * X64_PTE_PERM_MASK, so an inline L2 block entry derived from a huge chunk is
 * bit-identical to one derived from 512 uniform PTEs. */
#define X64_PTE_HUGE    (1u << 8)
#define X64_MMU_HUGE_PAGES X64_MMU_PT_ENTRIES   /* 512 * 4 KiB = 2 MiB */
#define X64_PTE_COW     (1u << 9)
/* Item 1: this PTE is logically mapped but has no frame yet.  The page is
 * present from bootstrap -- which is what keeps the range engine, the map
 * overlap check and fork exactly as cheap as they were -- and the marker is
 * what mmu_resolve() replaces on the first touch.  Bit 10 is outside
 * X64_PTE_PERM_MASK (527), so it can never leak into an inline entry. */
#define X64_PTE_DEMAND  (1u << 10)
#define X64_PTE_PFN_SHIFT 12
#define X64_PTE_PFN_MASK 0xfffff000u

/* Guest-visible PROT_* bits (the Linux x86-64 numbers). */
#define X64_MMU_PROT_READ  1u
#define X64_MMU_PROT_WRITE 2u
#define X64_MMU_PROT_EXEC  4u
#define X64_MMU_PROT_MASK  7u

/* Access kinds. */
#define X64_MMU_ACCESS_READ  0
#define X64_MMU_ACCESS_WRITE 1
#define X64_MMU_ACCESS_EXEC  2

/* Fault kinds, frozen for the test API and the fault record. */
#define X64_MMU_OK 0
#define X64_MMU_FAULT_UNMAPPED 1
#define X64_MMU_FAULT_PROT 2
#define X64_MMU_FAULT_OOB 3
#define X64_MMU_FAULT_NOMEM 4

/* x64_mmu_map()'s "this range is a demand window" refusal.  Distinct from -1
 * ("could not map it") so the caller can tell a layout conflict -- which no
 * amount of memory would fix -- from a plain allocation failure.  A kind-1/2
 * window's PTEs belong to the bootstrap (dem_seed); mapping over them used to
 * be accepted and then silently undone (or, for a 2 MiB request, turned into a
 * huge chunk that failed the bootstrap and trapped the emitted _start). */
#define X64_MMU_ERR_WINDOW (-2)

/* Range-operation kinds for the chunked engine. */
#define X64_MMU_OP_PROTECT 0
#define X64_MMU_OP_UNMAP 1

/* Resolve against the process selected by x64_mmu_context_switch(). */
#define X64_MMU_CURRENT_PID 0xffffffffu

typedef struct X64MmuFault {
    i64 type;
    u32 pid;
    u64 vaddr;
    u64 size;
    i64 access;
    u64 pte;
} X64MmuFault;

typedef struct X64MmuStats {
    u64 accesses;
    u64 loads;
    u64 stores;
    u64 fetches;
    u64 tlb_hits;
    u64 tlb_misses;
    u64 walks;
    u64 cow_copies;
    u64 prot_faults;
    u64 unmapped_faults;
    u64 oob_faults;
    u64 nomem_faults;
    u64 maps;
    u64 unmaps;
    u64 mprotects;
    u64 forks;
    u64 switches;
    u64 compactions;
    u64 blk_skipped;
    u64 blk_uniform;
    u64 range_ops;
    u64 tlb_grows;
    u64 frame_allocs;
    u64 blk_hits;       /* level-2 2 MiB block hits */
    u64 walk_hits;      /* page-walk cache hits */
    u64 demand_pages;   /* item 1: window pages given a frame on first touch */
    u64 plain_on;       /* item 1: times the plain fast path was published */
    /* Item 4: huge-chunk accounting.  `huge_chunks` counts installed entries,
     * the rest count the operations that were served as one chunk entry
     * instead of 512 PTEs. */
    u64 huge_chunks;
    u64 huge_maps;      /* 2 MiB chunks installed by map() */
    u64 huge_protects;  /* chunk-level mprotect rewrites */
    u64 huge_unmaps;    /* chunk-level unmaps */
    u64 huge_forks;     /* chunks forked without touching a PTE */
    u64 huge_splits;    /* huge -> leaf table demotions */
    u64 huge_skips;     /* idempotent chunk-level mprotect (no write) */
    /* Item 5: sparse permission/dirty bitset accounting. */
    u64 bits_skips;     /* 64 KiB blocks skipped by the bitset preflight */
    u64 bits_fork_skips;/* 64 KiB blocks fork did not have to arm COW in */

} X64MmuStats;

typedef struct X64MmuTlbEntry {
    u64 vpn;
    u32 pfn;
    u32 flags;
    u32 pid;
    /* Generation of the pid when the entry was filled.  A per-pid flush is one
     * bump of g_pid_gen[pid], which retires every entry that pid owns without
     * touching the table. */
    u32 gen;
    u32 stamp;
} X64MmuTlbEntry;

/* Level-2 block translation: one entry covers a 2 MiB chunk (512 pages).  It
 * exists only for a chunk whose PTEs are all present with the same protection
 * and map a consecutive frame run -- which is exactly what map() produces for
 * a large mapping.  `gen` is the pid's block generation: every change to any
 * PTE of the pid (mprotect, unmap, COW, fork) bumps it, so a block entry can
 * never outlive the change it would misdescribe. */
typedef struct X64MmuBlkEntry {
    u64 chunk;      /* 2 MiB aligned guest VA */
    u32 pfn_base;   /* frame index of the chunk's page 0 */
    u32 flags;      /* PTE flags, identical for all 512 pages */
    u32 pid;
    u32 gen;
    u32 stamp;
} X64MmuBlkEntry;

/* Page-walk cache: the leaf table of the last 2 MiB chunk each pid walked.
 * Pool tables are never moved or freed, so this needs no invalidation at all;
 * it only saves the four dependent loads of a walk. */
typedef struct X64MmuWalk {
    u64 chunk;
    u32 leaf_idx;
    u32 valid;
} X64MmuWalk;

/* Item 5: the exact per-leaf permission bitsets.  One bit per 4 KiB page of a
 * leaf table, four views: present, writable (X64_PTE_WRITABLE), COW
 * (X64_PTE_COW) and -- added by the item 1 merge -- demand (X64_PTE_DEMAND),
 * which is what lets item 5's 64-page fork fast paths tell a materialized page
 * from a marker.  They are *exact* mirrors of the 512 PTEs -- every writer of a
 * leaf PTE updates them in the same place -- which is what lets the range
 * engine answer "is every page of this range present" and fork answer "does
 * any page of this 64 KiB block need COW arming" without touching a PTE.
 *
 * The 64 KiB `blk` summary above stays: it answers the *other* question ("are
 * these 16 PTEs all present with exactly one protection"), which the bitsets
 * cannot answer without a fourth (exec/read) view, and it is what an idempotent
 * mprotect skips on.  A wrong bit is a security bug either way, so
 * x64_mmu_bits_agree() walks the tables and compares both views with the PTEs;
 * every mutating operation in tests/mmu_host.mjs is followed by that call. */
#define X64_MMU_BITS_WORDS (X64_MMU_PT_ENTRIES / 64u)   /* 8 words = 512 bits */

typedef struct X64MmuBits {
    u64 present[X64_MMU_BITS_WORDS];
    u64 writable[X64_MMU_BITS_WORDS];
    u64 cow[X64_MMU_BITS_WORDS];
    /* Item 1 x item 5: markers are present PTEs with no frame, so the two fork
     * bulk forms ("nothing present" and "all present, none writable") must not
     * treat a marker word as ordinary pages.  One extra word keeps the test
     * O(1) instead of scanning 64 PTEs. */
    u64 demand[X64_MMU_BITS_WORDS];
} X64MmuBits;


/* ------------------------------------------------------------------ */
/* Linear-memory allocator                                             */
/* ------------------------------------------------------------------ */
/* Append-only bump allocator over the module's own linear memory.  Nothing is
 * ever freed (frames are recycled through the free stack; tables live for the
 * life of the address space), so a bump pointer is the whole allocator.  A
 * wasm page is zero-filled by the engine, which is why freshly allocated
 * frames need no explicit clear. */

#if defined(__wasm__)
extern unsigned char __heap_base;
static u32 g_brk;
static u32 g_brk_hi;    /* highest bump position ever handed out */
static u32 g_mem_end;   /* bytes of linear memory currently available */
#else
static u8 g_native_pool[X64_MMU_NATIVE_POOL] __attribute__((aligned(4096)));
static u32 g_brk;
static u32 g_brk_hi;
static u32 g_mem_end;
#endif

/* Grow linear memory so that `need` bytes are addressable.  Steps of 512 KiB
 * keep the number of memory.grow calls small without over-reserving. */
static int mmu_mem_reserve(u32 need)
{
#if defined(__wasm__)
    u32 pages;
    u32 have;
#endif
    if (need <= g_mem_end)
        return 0;
#if defined(__wasm__)
    have = (u32)__builtin_wasm_memory_size(0) << 16;
    if (need > have) {
        pages = (need - have + 0xffffu) >> 16;
        if (pages < 8u)
            pages = 8u;
        if (__builtin_wasm_memory_grow(0, pages) == (x64_usize)-1)
            return -1;
        have = (u32)__builtin_wasm_memory_size(0) << 16;
        if (have < need)
            return -1;
    }
    g_mem_end = have;
    return 0;
#else
    (void)need;
    return -1;   /* the native test pool cannot grow */
#endif
}

/* First bump position: the linker's __heap_base, i.e. the first byte of linear
 * memory the module's own statics do not use.  Recomputed after a reset, which
 * rewinds the bump pointer but deliberately keeps g_brk_hi so reused space is
 * zeroed before it is handed out again. */
static u32 mmu_brk_init(void)
{
    if (g_brk == 0) {
#if defined(__wasm__)
        g_brk = ((u32)(x64_usize)(void *)&__heap_base + 15u) & ~15u;
#else
        g_brk = (u32)(x64_usize)(void *)g_native_pool;
        g_brk_hi = g_brk;
#endif
    }
    return g_brk;
}

static void *mmu_alloc(u32 bytes)
{
    u32 at;
    if (bytes == 0)
        bytes = 16;
    mmu_brk_init();
    if (bytes > 0xfffffff0u - g_brk)
        return 0;
    bytes = (bytes + 15u) & ~15u;
    if (mmu_mem_reserve(g_brk + bytes) != 0)
        return 0;
    at = g_brk;
    g_brk += bytes;
    if (at < g_brk_hi) {
        /* Space handed out before an x64_mmu_reset(): it is dirty now. */
        u8 *p = (u8 *)(x64_usize)at;
        u32 i;
        for (i = 0; i < bytes; i++)
            p[i] = 0;
    } else {
        g_brk_hi = g_brk;
    }
    return (void *)(x64_usize)at;
}

/* Page-aligned allocation: the inline TLB entry keeps the PTE bits in the low
 * 12 bits of the page address, so every frame address must be 4 KiB aligned. */
static void *mmu_alloc_pages(u32 npages)
{
    u32 aligned;
    mmu_brk_init();
    aligned = (g_brk + X64_MMU_PAGE_MASK) & ~(u32)X64_MMU_PAGE_MASK;
    if (aligned > g_brk)
        g_brk = aligned;   /* the skipped bytes stay unused, not re-handed-out */
    return mmu_alloc(npages * X64_MMU_PAGE_SIZE);
}

/* ------------------------------------------------------------------ */
/* Word-wide zero/copy                                                 */
/* ------------------------------------------------------------------ */
/* The runtime's memcpy/memset are byte loops because their job is the lifted
 * IR's arbitrary-size copies.  A 4 KiB COW page through a byte loop costs more
 * than the page walk that found it, so the MMU's own buffers (arena pages,
 * page tables, TLB arrays -- all 8-byte aligned, all lengths a multiple of 8)
 * use these instead.  A byte tail keeps the helpers correct for the odd size;
 * it is unreachable for the sizes used here. */

static void mmu_zero(void *dst, x64_usize n)
{
    u8 *d = (u8 *)dst;
    x64_usize words = n / 8u;
    x64_usize i;
    u64 *w = (u64 *)dst;
    for (i = 0; i < words; i++)
        w[i] = 0;
    for (i = words * 8u; i < n; i++)
        d[i] = 0;
}

static void mmu_copy(void *dst, const void *src, x64_usize n)
{
    u8 *d = (u8 *)dst;
    const u8 *s = (const u8 *)src;
    x64_usize words = n / 8u;
    x64_usize i;
    u64 *dw = (u64 *)dst;
    const u64 *sw = (const u64 *)src;
    for (i = 0; i < words; i++)
        dw[i] = sw[i];
    for (i = words * 8u; i < n; i++)
        d[i] = s[i];
}

/* ------------------------------------------------------------------ */
/* Global state                                                        */
/* ------------------------------------------------------------------ */

/* Frame table: one entry per 4 KiB page ever handed out.  A frame index (pfn)
 * is what a PTE stores; the address is a table lookup, which is why the arena
 * no longer has to be one contiguous block and can grow. */
static x64_usize *g_frame_addr;
static u16 *g_frame_ref;
static u32 g_frame_cap;
static u32 g_frame_used;
static u32 *g_free_stk;      /* reusable frame indices */
static u32 g_free_top;
static u32 g_free_cap;

/* Page-table pool: fixed-size chunks of X64_MMU_PT_PER_CHUNK tables, plus the
 * parallel 64 KiB block summaries.  Chunks never move, so a pointer into one
 * survives growth of the chunk list. */
static u32 **g_pt_chunks;
static u8 **g_blk_chunks;
/* Item 5: the exact permission bitsets, one X64MmuBits per pool table. */
static X64MmuBits **g_bits_chunks;
static u32 g_pt_nchunks;
static u32 g_pt_chunk_cap;
static u32 g_pt_used;

/* Process table: per-pid root table index (pool index + 1, 0 = no address
 * space yet), per-pid TLB generation and per-pid level-2 block generation.
 * All grow with the pid. */
static u32 *g_pid_tab;
static u32 *g_pid_gen;
static u32 *g_blk_gen;
static X64MmuWalk *g_walk;
static u32 g_pid_cap;
static u32 g_pid_live;

/* C TLB: g_tlb_sets sets x X64_MMU_TLB_WAYS ways, power-of-two set count. */
static X64MmuTlbEntry *g_tlb;
static u32 g_tlb_sets;
static u32 g_tlb_clock;
static u32 g_tlb_evictions;
static int g_tlb_enabled;

/* Level-2 block TLB: shared by all pids (entries carry the pid). */
static X64MmuBlkEntry *g_btlb;
static u32 g_btlb_sets;
static u32 g_btlb_clock;

static u32 g_current_pid;
static X64MmuStats g_stats;
static X64MmuFault g_fault;
static u8 g_scratch[X64_MMU_PAGE_SIZE];
static int g_bootstrapped;
/* Item 4: install a huge chunk entry for every 2 MiB-aligned whole chunk of a
 * map().  On by default; x64_mmu_set_huge_enabled(0) forces the page-granular
 * engine, which is what the range-engine tests use to keep exercising the
 * 512-PTE path (and what proves the two paths agree). */
static int g_huge_enabled = 1;

/* ------------------------------------------------------------------ */
/* Item 1: demand windows and the plain fast path -- state             */
/* ------------------------------------------------------------------ */
/* Every emitted window is one of three kinds (src/x64/lift.c6):
 *   1 = a module image: RWX, copied from the module's own window global;
 *   2 = zeroed RAM (stack, heap, rt);
 *   3 = the mmap window, whose pages sys_mmap hands out itself.
 *
 * `mmu_bootstrap()` used to map kinds 1 and 2 eagerly, which cost a hello
 * program 3092 frames / 12.66 MB before the guest touched a byte.  It now only
 * records them; the first touch allocates the frame.  Two disciplines, because
 * they serve two different readers:
 *
 *   - the stack, heap and rt windows are per-page demand: the first touch
 *     allocates one zeroed frame and installs its PTE.  The frame is zero
 *     because the arena is fresh linear memory and frame_alloc_run() zeroes
 *     explicitly when it recycles one, so a demand-zero page needs no clear.
 *   - an image (kind 1) materializes its *whole* run on the first touch of any
 *     of its pages.  That is what the plain fast path below needs: one arena
 *     base for the window, `ptr = run + (addr - base)`.  Materializing page by
 *     page would scatter the frames over the arena in touch order.  It is the
 *     same copy the eager bootstrap did, just deferred, and it happens exactly
 *     once (the window's demand bits are what remember that).
 *
 * The runtime half of that is a marker bit: a demand page's PTE is present
 * from bootstrap, carries the window's protection and X64_PTE_DEMAND, and has
 * pfn 0.  mmu_resolve() replaces the marker on the first touch.  Because the
 * page is *present* and *uniformly protected*, nothing else in the MMU has to
 * change: the range engine's preflight, apply and 64 KiB summaries, map's
 * overlap check and fork see exactly what an eager map produced.  An unmap
 * clears the PTE like any other, so a `munmap` of a never-touched window page
 * cannot be undone by the next access -- the page faults, exactly as it does
 * after the eager bootstrap. */
#ifndef X64_MMU_WIN_MAX
/* Same bound mmu_bootstrap() validates the emitted table against. */
#define X64_MMU_WIN_MAX 32
#endif

/* A copy of the emitted window table's geometry, built once at bootstrap.  The
 * emitters' arrays are weak-linked globals and reading one costs a handful of
 * address checks; the demand hook runs on every not-present resolve, so it
 * reads this instead.  Module-wide by construction: every pid's address space
 * is described by the same rows. */
typedef struct X64MmuWinGeo {
    u64 base;   /* data base (the first mapped guest address) */
    u64 data;   /* mapped bytes from base */
    u64 kind;   /* 1 image, 2 zeroed RAM, 3 mmap window */
} X64MmuWinGeo;

static X64MmuWinGeo g_dgeo[X64_MMU_WIN_MAX];
static u64 g_dgeo_n;

/* Item 1: arena base of pid's window-0 (main image) frame run while the whole
 * window is present, uniformly RWX and not COW; 0 means "checked path".  Per
 * pid on purpose -- the page adapter runs one instance per process and x64lang
 * supports several pids, so a global plain flag would let one process's
 * protection decision decide another process's accesses. */
static u64 *g_plain;
/* The published mirror the lifted probe compares against.  It names the
 * *current* pid's run and is refreshed on every context switch and on every
 * change that can reach the plain window, so the probe needs one load and no
 * pid arithmetic. */
u64 x64_mmu_plain_frame;
/* Diagnostic counter the emitted plain block increments; a test asserts the
 * plain path was really taken (and not taken once the flag is off). */
u64 x64_mmu_plain_hits;

/* ------------------------------------------------------------------ */
/* Inline fast TLB (X2w)                                               */
/* ------------------------------------------------------------------ */
/* The lifted IR probes these arrays itself, so they carry external linkage and
 * a fixed shape.  A tag is `x64_ftlb_etag | vpn` (the epoch field in bits
 * 52..63, so a tag is never 0 while entries are live and a vpn 0 page is a
 * real page).  An entry is the absolute linear-memory address of the page
 * with the PTE permission bits in the low 12 bits: the arena is 4 KiB aligned,
 * so those bits are always zero and the IR masks them off with one `and`.
 *
 * Read and write entries live in separate arrays on purpose.  An entry exists
 * only in the array whose access the PTE currently allows, so the inline hit
 * path never tests a permission bit -- it is one tag load, one compare and one
 * entry load.  Every state change that could revoke an entry (mprotect, unmap,
 * fork, COW, context switch, page compaction) invalidates the affected
 * entries here, before the guest can run again; a stale entry is therefore
 * impossible by construction rather than by a per-access recheck.
 *
 * Why the inline arrays are epoch-tagged instead of ASID-tagged
 * -------------------------------------------------------------
 * Tagging an entry with the owning pid is the textbook alternative to a flush,
 * but the tag is compared against a value the *hit path* has to compute, so it
 * needs the current ASID in a register: one extra load plus a shift/add on
 * every guest access -- measured at +0.9 ns/access on the hot fixture, which
 * is why W1/W2 chose a flush there.
 *
 * A flush is not free either once the arrays are 4096 sets wide: clearing the
 * two tag arrays is 64 KiB, i.e. several microseconds per fork/context switch,
 * which is exactly the trade item 2 would otherwise make (8 MiB loop 17.9 ->
 * 9 ns, but +6 us per switch).  So the tag carries an *epoch* instead: the
 * hit path loads one extra 8-byte scalar (`x64_ftlb_etag`, one non-volatile
 * load that CSEs within a basic block) and folds it into the tag compare with
 * the `or` that used to be the `+1`, so the ALU work on the hit path is
 * unchanged and the flush is one store.  An entry written at epoch e compares
 * equal only at epoch e, so pid switch, fork and mprotect retire the whole
 * array in O(1).  The epoch field has exactly X64_MMU_FTLB_SETS values, so
 * every 4096th bump also clears the arrays for real (amortised 16 B per
 * flush) -- without that, an entry written 4096 flushes ago would carry the
 * live epoch again.
 *
 * The arrays are 4096 entries wide and direct-mapped: a 16 MiB working set
 * (4096 pages) fits exactly, so an 8 MiB loop is served from L1 instead of
 * from the 2 MiB block arrays below, and the hit path stays one tag load, one
 * compare and one entry load.  A larger working set misses here and probes the
 * inline 2 MiB block arrays before it ever calls the C TLB. */
u64 x64_ftlb_rtag[X64_MMU_FTLB_SETS] __attribute__((aligned(64)));
u64 x64_ftlb_rent[X64_MMU_FTLB_SETS] __attribute__((aligned(64)));
u64 x64_ftlb_wtag[X64_MMU_FTLB_SETS] __attribute__((aligned(64)));
u64 x64_ftlb_went[X64_MMU_FTLB_SETS] __attribute__((aligned(64)));
/* The epoch field published to the lifted probe.  Statically 1 (never 0) so a
 * zeroed tag is always "empty/stale" even before x64_mmu_init() runs -- a 0
 * here would let vpn 0 compare equal against a never-filled array.  The block-
 * TLB promotion path relies on the same property to tell empty from live. */
u64 x64_ftlb_etag = 1ull << X64_MMU_FTLB_EPOCH_SHIFT;
/* The write arrays carry their own epoch field (item 2's epoch + item 6's
 * "fork only revokes write entries", merged).  Arming COW on every writable
 * leaf changes one PTE bit -- WRITABLE -> COW|!WRITABLE -- so every published
 * *write* entry is revoked while every read entry still names the same frame
 * with the same read permission.  A second epoch retires exactly the write
 * tags in O(1): item 6's half-flush is a memset, which at 4096 sets would be
 * 32 KiB per fork, and item 2's whole-array epoch bump would throw away the
 * read entries item 6 is keeping.  Read and write entries are already in
 * separate arrays, so the extra field costs the write probe one non-volatile
 * load (CSEd within a basic block) and nothing on the read path. */
u64 x64_ftlb_wetag = 1ull << X64_MMU_FTLB_EPOCH_SHIFT;
/* Monotonic flush counters behind x64_ftlb_etag / x64_ftlb_wetag. */
static u64 g_ftlb_epoch;
static u64 g_ftlb_wepoch;
static u64 g_ftlb_fills;
/* When the working set is larger than the inline array every fill evicts a
 * page the guest is about to touch again.  The helpers count inline misses
 * between successful inline hits; past the threshold the arrays stop being
 * refilled, so a big working set pays one helper call per access instead of a
 * helper call plus a useless fill.  Any state change that rewrites the array
 * (flush, mprotect, fork) clears the counter and re-arms refills. */
static u32 g_ftlb_misses;
static int g_ftlb_refill = 1;

/* Inline level-2 block TLB (W2c).  Same contract as the four arrays above,
 * but one entry covers a 2 MiB chunk:
 *
 *   x64_btlb_rtag[64]  read  tag   = chunk | (pid + 1)   (0 means empty)
 *   x64_btlb_rent[64]  read  entry = (pfn_base << 12) | uniform PTE flags
 *   x64_btlb_wtag[64]  write tag
 *   x64_btlb_went[64]  write entry
 *   x64_btlb_gen[64]   generation of g_blk_gen[pid] when the entry was filled
 *
 * `chunk` is the 2 MiB aligned guest VA, so its low 21 bits are zero and the
 * pid fits in them without colliding with the chunk bits.  The set index is
 * (chunk >> 21) + pid, so two processes mapping the same VA land in different
 * sets and can both stay resident.  `x64_mmu_cur_pid`/`x64_mmu_cur_gen`
 * mirror the current pid and its block generation; the hit path compares them
 * against the tag and the per-entry generation, so a pid switch or any PTE
 * change (which bumps g_blk_gen) can never yield a stale hit even before the
 * dead entry is overwritten.
 *
 * x64_mmu_frame_tab carries the address of g_frame_addr (a u32 array on
 * wasm32); the hit path derives the frame index and loads the host address
 * from the current table, so a frame-table realloc does not invalidate the
 * block entries. */
u64 x64_btlb_rtag[X64_MMU_IBTLB_SETS] __attribute__((aligned(64)));
u64 x64_btlb_rent[X64_MMU_IBTLB_SETS] __attribute__((aligned(64)));
u64 x64_btlb_wtag[X64_MMU_IBTLB_SETS] __attribute__((aligned(64)));
u64 x64_btlb_went[X64_MMU_IBTLB_SETS] __attribute__((aligned(64)));
u64 x64_btlb_gen[X64_MMU_IBTLB_SETS] __attribute__((aligned(64)));
u64 x64_mmu_cur_pid;
u64 x64_mmu_cur_gen;
u64 x64_mmu_frame_tab;
/* Diagnostic counters written by the emitted probe (see machine.c6).  The hit
 * counter is the only inline write on the fast path; the miss count falls out
 * of g_stats.tlb_misses because every inline miss calls the helper. */
u64 x64_btlb_ihits;

#define X64_PTE_PERM_MASK (X64_PTE_PRESENT | X64_PTE_WRITABLE | X64_PTE_READ \
                           | X64_PTE_EXEC | X64_PTE_COW)

/* Guest window table emitted by the lifter in --soft-mmu mode.  Each row is
 * (base, span, data, kind, backing):
 *
 *   - base  the first mapped guest address (the data base, not the span base);
 *   - span  a power of two; the window is [base & ~(span-1), +span), so one
 *           `addr & ~(span-1) == base & ~(span-1)` compare covers it;
 *   - data  the mapped byte count from base.  Everything from base + data to
 *           the end of the span is an unmapped guard page *inside* the window,
 *           and so is the slack below base when base is not span-aligned.
 *           This is what turns a one-byte window overrun into a trap.
 *
 * The weak zeroes keep a hand-written module without the table linkable. */
extern u64 x64_mmu_win_count __attribute__((weak));
extern u64 x64_mmu_win_base[] __attribute__((weak));
extern u64 x64_mmu_win_span[] __attribute__((weak));
extern u64 x64_mmu_win_data[] __attribute__((weak));
extern u8 x64_mmu_win_kind[] __attribute__((weak));
extern u8 *x64_mmu_win_ptr[] __attribute__((weak));

/* Fault reporting lives in x64_runtime.c and is shared with the X2b
 * software-mprotect path; both exit 134 with a deterministic diagnostic. */
extern void __x64_prot_fault(i64 addr, i64 width, i64 write);
extern void __x64_bad_addr(i64 addr, i64 width);

/* ------------------------------------------------------------------ */
/* Helpers                                                             */
/* ------------------------------------------------------------------ */

static u32 pte_pfn(u32 pte)
{
    return (pte & X64_PTE_PFN_MASK) >> X64_PTE_PFN_SHIFT;
}

static u32 prot_to_pte(u32 prot)
{
    u32 pte = X64_PTE_PRESENT;
    if (prot & X64_MMU_PROT_READ)
        pte |= X64_PTE_READ;
    if (prot & X64_MMU_PROT_WRITE)
        pte |= X64_PTE_WRITABLE | X64_PTE_READ;
    if (prot & X64_MMU_PROT_EXEC)
        pte |= X64_PTE_EXEC;
    return pte;
}

static u32 pte_to_prot(u32 pte)
{
    u32 prot = 0;
    if (pte & X64_PTE_READ)
        prot |= X64_MMU_PROT_READ;
    if (pte & X64_PTE_WRITABLE)
        prot |= X64_MMU_PROT_WRITE;
    if (pte & X64_PTE_EXEC)
        prot |= X64_MMU_PROT_EXEC;
    return prot;
}

static void mmu_fault_clear(X64MmuFault *f)
{
    if (f != 0) {
        f->type = X64_MMU_OK;
        f->pid = 0;
        f->vaddr = 0;
        f->size = 0;
        f->access = 0;
        f->pte = 0;
    }
}

static int mmu_fault_set(X64MmuFault *f, i64 type, u32 pid, u64 vaddr,
                         u64 size, i64 access, u64 pte)
{
    if (f != 0) {
        f->type = type;
        f->pid = pid;
        f->vaddr = vaddr;
        f->size = size;
        f->access = access;
        f->pte = pte;
    }
    switch (type) {
    case X64_MMU_FAULT_PROT:
        g_stats.prot_faults++;
        break;
    case X64_MMU_FAULT_UNMAPPED:
        g_stats.unmapped_faults++;
        break;
    case X64_MMU_FAULT_OOB:
        g_stats.oob_faults++;
        break;
    case X64_MMU_FAULT_NOMEM:
        g_stats.nomem_faults++;
        break;
    default:
        break;
    }
    return -1;
}

/* ------------------------------------------------------------------ */
/* Page-table pool and block summaries                                 */
/* ------------------------------------------------------------------ */

static u32 *pt_at(u32 idx)
{
    u32 chunk = idx / (u32)X64_MMU_PT_PER_CHUNK;
    if (chunk >= g_pt_nchunks)
        return 0;
    return g_pt_chunks[chunk]
         + (x64_usize)(idx % (u32)X64_MMU_PT_PER_CHUNK) * X64_MMU_PT_ENTRIES;
}

/* The 64 KiB block summaries of pool table `idx`.  Per table, per 64 KiB
 * block: `prot + 1` when all 16 PTEs of the block are present with exactly
 * that protection and no COW armed, 0 when the block is mixed (or unmapped).
 * Purely an accelerator: every writer of a leaf PTE either publishes a
 * whole-block value or clears the byte, and every reader that skips work on a
 * non-zero value would have concluded the same thing from the 16 PTEs. */
static u8 *blk_at(u32 idx)
{
    u32 chunk = idx / (u32)X64_MMU_PT_PER_CHUNK;
    if (chunk >= g_pt_nchunks)
        return 0;
    return g_blk_chunks[chunk]
         + (x64_usize)(idx % (u32)X64_MMU_PT_PER_CHUNK) * X64_MMU_BLK_COUNT;
}

/* The permission bitsets of pool table `idx` (only leaf tables use them). */
static X64MmuBits *bits_at(u32 idx)
{
    u32 chunk = idx / (u32)X64_MMU_PT_PER_CHUNK;
    if (g_bits_chunks == 0 || chunk >= g_pt_nchunks)
        return 0;
    return g_bits_chunks[chunk]
         + (x64_usize)(idx % (u32)X64_MMU_PT_PER_CHUNK);
}

/* Publish PTE `i`'s permission bits in the table's bitsets.  Called from every
 * site that writes a leaf PTE, including the ones that write 16 or 512 at a
 * time (the word-at-a-time helpers below are just the bulk form of this). */
static void bits_apply(X64MmuBits *b, u32 i, u32 pte)
{
    u64 bit = 1ull << (i & 63u);
    u32 w = i >> 6;
    if ((pte & X64_PTE_PRESENT) != 0)
        b->present[w] |= bit;
    else
        b->present[w] &= ~bit;
    if ((pte & X64_PTE_WRITABLE) != 0)
        b->writable[w] |= bit;
    else
        b->writable[w] &= ~bit;
    if ((pte & X64_PTE_COW) != 0)
        b->cow[w] |= bit;
    else
        b->cow[w] &= ~bit;
    if ((pte & X64_PTE_DEMAND) != 0)
        b->demand[w] |= bit;
    else
        b->demand[w] &= ~bit;
}

/* Publish the bitset words of one fully covered 64 KiB block after the apply
 * loop rewrote its 16 PTEs.  This lives outside mmu_range_apply on purpose: the
 * apply loop is the measured 8192-PTE path, and every extra basic block in it
 * costs a surprising amount (the engine's optimizing tier gives up on an
 * oversized function, which is worth ~50 % here).  `uniform` says every PTE of
 * the block ended up with the same permission bits, so one mask covers it. */
static void bits_note_block(X64MmuBits *b, u32 *pt, u32 j, u32 uniform)
{
    u64 mask = 0xffffull << (j & 63u);
    u32 w = j >> 6;
    u32 k;
    b->present[w] |= mask;
    if (uniform != 0) {
        if ((pt[j] & X64_PTE_WRITABLE) != 0)
            b->writable[w] |= mask;
        else
            b->writable[w] &= ~mask;
        if ((pt[j] & X64_PTE_DEMAND) != 0)
            b->demand[w] |= mask;
        else
            b->demand[w] &= ~mask;
        b->cow[w] &= ~mask;
        return;
    }
    for (k = 0; k < (u32)X64_MMU_BLK_PAGES; k++)
        bits_apply(b, j + k, pt[j + k]);
}

/* The unmap form: `last` is 16 for a whole block or 1 for one page. */
static void bits_clear_pages(X64MmuBits *b, u32 j, u32 last)
{
    u64 mask = (last == (u32)X64_MMU_BLK_PAGES)
             ? (0xffffull << (j & 63u)) : (1ull << (j & 63u));
    u32 w = j >> 6;
    b->present[w] &= ~mask;
    b->writable[w] &= ~mask;
    b->cow[w] &= ~mask;
    b->demand[w] &= ~mask;
}

/* Make every bit of a 512-entry table describe one uniform PTE value. */
static void bits_set_all(X64MmuBits *b, u32 pte)
{
    u32 w;
    u64 pres, wr, cw, dm;
    pres = (pte & X64_PTE_PRESENT) != 0 ? ~0ull : 0ull;
    wr = (pte & X64_PTE_WRITABLE) != 0 ? ~0ull : 0ull;
    cw = (pte & X64_PTE_COW) != 0 ? ~0ull : 0ull;
    dm = (pte & X64_PTE_DEMAND) != 0 ? ~0ull : 0ull;
    for (w = 0; w < (u32)X64_MMU_BITS_WORDS; w++) {
        b->present[w] = pres;
        b->writable[w] = wr;
        b->cow[w] = cw;
        b->demand[w] = dm;
    }
}

/* Make sure pool table `idx` exists.  Existing chunks never move, so a caller
 * holding a pointer into one keeps it. */
static int pt_reserve(u32 idx)
{
    while ((u64)g_pt_nchunks * X64_MMU_PT_PER_CHUNK <= (u64)idx) {
        u32 *chunk = (u32 *)mmu_alloc((u32)X64_MMU_PT_PER_CHUNK
                                      * X64_MMU_PT_ENTRIES * sizeof(u32));
        u8 *blk = (u8 *)mmu_alloc((u32)X64_MMU_PT_PER_CHUNK
                                  * X64_MMU_BLK_COUNT);
        X64MmuBits *bits = (X64MmuBits *)mmu_alloc(
            (u32)X64_MMU_PT_PER_CHUNK * (u32)sizeof(X64MmuBits));
        if (chunk == 0 || blk == 0 || bits == 0)
            return -1;
        if (g_pt_nchunks == g_pt_chunk_cap) {
            u32 cap = g_pt_chunk_cap != 0 ? g_pt_chunk_cap * 2u : 8u;
            u32 **nc = (u32 **)mmu_alloc(cap * (u32)sizeof(u32 *));
            u8 **nb = (u8 **)mmu_alloc(cap * (u32)sizeof(u8 *));
            X64MmuBits **nz = (X64MmuBits **)mmu_alloc(
                cap * (u32)sizeof(X64MmuBits *));
            if (nc == 0 || nb == 0 || nz == 0)
                return -1;
            if (g_pt_nchunks != 0) {
                mmu_copy(nc, g_pt_chunks,
                         (x64_usize)g_pt_nchunks * sizeof(u32 *));
                mmu_copy(nb, g_blk_chunks,
                         (x64_usize)g_pt_nchunks * sizeof(u8 *));
                if (g_bits_chunks != 0)
                    mmu_copy(nz, g_bits_chunks,
                             (x64_usize)g_pt_nchunks * sizeof(X64MmuBits *));
            }
            g_pt_chunks = nc;
            g_blk_chunks = nb;
            g_bits_chunks = nz;
            g_pt_chunk_cap = cap;
        }
        g_pt_chunks[g_pt_nchunks] = chunk;
        g_blk_chunks[g_pt_nchunks] = blk;
        g_bits_chunks[g_pt_nchunks] = bits;
        g_pt_nchunks++;
    }
    return 0;
}

static int pt_alloc_index(u32 *out_idx)
{
    u32 idx = g_pt_used;
    if (pt_reserve(idx) != 0)
        return -1;
    g_pt_used = idx + 1u;
    *out_idx = idx;
    return 0;
}

/* ------------------------------------------------------------------ */
/* Process table                                                       */
/* ------------------------------------------------------------------ */

static int pid_reserve(u32 pid)
{
    u32 cap;
    u32 *tab;
    u32 *gen;
    u32 *bgen;
    X64MmuWalk *walk;
    u64 *plain;
    if (pid < g_pid_cap)
        return 0;
    if (pid >= (u32)X64_MMU_PID_MAX)
        return -1;
    cap = g_pid_cap != 0 ? g_pid_cap : 8u;
    while (cap <= pid) {
        if (cap > (u32)X64_MMU_PID_MAX / 2u) {
            cap = (u32)X64_MMU_PID_MAX;
            break;
        }
        cap *= 2u;
    }
    tab = (u32 *)mmu_alloc(cap * (u32)sizeof(u32));
    gen = (u32 *)mmu_alloc(cap * (u32)sizeof(u32));
    bgen = (u32 *)mmu_alloc(cap * (u32)sizeof(u32));
    walk = (X64MmuWalk *)mmu_alloc(cap * (u32)sizeof(X64MmuWalk));
    /* Item 1: the plain fast-path base per pid.  mmu_alloc() hands out zeroed
     * bytes, so a fresh slot starts on the checked path. */
    plain = (u64 *)mmu_alloc(cap * (u32)sizeof(u64));
    if (tab == 0 || gen == 0 || bgen == 0 || walk == 0 || plain == 0)
        return -1;
    if (g_pid_cap != 0) {
        mmu_copy(tab, g_pid_tab, (x64_usize)g_pid_cap * sizeof(u32));
        mmu_copy(gen, g_pid_gen, (x64_usize)g_pid_cap * sizeof(u32));
        mmu_copy(bgen, g_blk_gen, (x64_usize)g_pid_cap * sizeof(u32));
        mmu_copy(walk, g_walk, (x64_usize)g_pid_cap * sizeof(X64MmuWalk));
        mmu_copy(plain, g_plain, (x64_usize)g_pid_cap * sizeof(u64));
    }
    g_pid_tab = tab;
    g_pid_gen = gen;
    g_blk_gen = bgen;
    g_walk = walk;
    g_plain = plain;
    g_pid_cap = cap;
    return 0;
}

/* Drop the page-walk cache entry of pid.  Needed only when the process's root
 * table is replaced (the cached leaf would otherwise point at a table the new
 * root no longer reaches); a PTE change never invalidates it, because the leaf
 * table itself is unaffected. */
static void walk_inval_pid(u32 pid)
{
    if (pid < g_pid_cap && g_walk != 0)
        g_walk[pid].valid = 0;
}

/* Root table of pid, allocated on demand when `create` is set. */
static u32 *proc_root(u32 pid, int create)
{
    u32 slot;
    u32 idx;
    if (pid >= (u32)X64_MMU_PID_MAX)
        return 0;
    if (pid >= g_pid_cap) {
        if (!create || pid_reserve(pid) != 0)
            return 0;
    }
    slot = g_pid_tab[pid];
    if (slot != 0)
        return pt_at(slot - 1u);
    if (!create)
        return 0;
    if (pt_alloc_index(&idx) != 0)
        return 0;
    g_pid_tab[pid] = idx + 1u;
    g_pid_live++;
    walk_inval_pid(pid);
    return pt_at(idx);
}

/* What the level-1 (PD) slot of one 2 MiB chunk holds. */
#define X64_CHUNK_ABSENT 0   /* no PD entry (or a non-present one) */
#define X64_CHUNK_LEAF   1   /* a leaf table with 512 4 KiB PTEs */
#define X64_CHUNK_HUGE   2   /* one X64_PTE_HUGE entry for all 512 pages */

#define X64_WALK_CREATE 1    /* allocate the missing intermediate tables */
#define X64_WALK_LEAF   2    /* also allocate the leaf table */

/* Classification of the 2 MiB chunk that owns one guest VA. */
typedef struct X64MmuChunk {
    u32 kind;       /* X64_CHUNK_* */
    u32 leaf_idx;   /* kind == LEAF: pool index of the leaf table */
    u32 huge;       /* kind == HUGE: the PD entry (pfn_base | perms | HUGE) */
    u32 *slot;      /* the PD entry itself; 0 when the walk did not reach or
                     * create it (absent without X64_WALK_CREATE) */
} X64MmuChunk;

/* Walk to the level-1 (PD) entry that describes the 2 MiB chunk of `vaddr` and
 * classify it.  `flags` is X64_WALK_CREATE (and optionally X64_WALK_LEAF).
 * Returns 0 and fills *out on success (kind may be ABSENT), -1 when the VA is
 * out of range or an allocation failed.
 *
 * This is the single walker in the file: walk_leaf() and the range engine are
 * both expressed on top of it, so "the chunk is huge" is a property every
 * consumer sees instead of a special case in one of them.  A *leaf* table is
 * published in the page-walk cache as before.  A huge chunk deliberately is
 * not: it costs one 2-load walk to reach (the TLB and the block TLB serve the
 * repeat accesses), and its kind changes under a split, which would invalidate
 * the cache anyway. */
static int chunk_lookup(u32 pid, u64 vaddr, int flags, X64MmuChunk *out)
{
    u32 *table;
    u64 chunk;
    u32 e;
    u32 i;

    out->kind = X64_CHUNK_ABSENT;
    out->leaf_idx = 0;
    out->huge = 0;
    out->slot = 0;
    if (vaddr >= X64_MMU_VA_LIMIT)
        return -1;
    chunk = vaddr & ~(u64)X64_MMU_CHUNK_MASK;
    /* Page-walk cache: the last chunk this pid walked.  A hit skips the two
     * dependent loads of the walk, and no PTE change can invalidate it (pool
     * tables are never moved or freed). */
    if (pid < g_pid_cap && g_walk != 0) {
        X64MmuWalk *w = &g_walk[pid];
        if (w->valid && w->chunk == chunk && pt_at(w->leaf_idx) != 0) {
            g_stats.walk_hits++;
            out->kind = X64_CHUNK_LEAF;
            out->leaf_idx = w->leaf_idx;
            return 0;
        }
    }
    table = proc_root(pid, (flags & X64_WALK_CREATE) != 0);
    if (table == 0)
        return 0;
    /* Two levels of the four-level split (39 and 30); the third index below is
     * the chunk slot itself, which is where a huge entry lives. */
    for (i = 39; i >= 30; i -= 9) {
        u32 idx = (u32)((vaddr >> i) & (X64_MMU_PT_ENTRIES - 1u));
        u32 ne = table[idx];
        if ((ne & X64_PTE_PRESENT) == 0) {
            u32 nidx;
            if ((flags & X64_WALK_CREATE) == 0)
                return 0;
            if (pt_alloc_index(&nidx) != 0)
                return -1;
            /* pt_reserve only appends chunks, so `table` is still valid. */
            table[idx] = ((nidx + 1u) << X64_PTE_PFN_SHIFT) | X64_PTE_PRESENT
                       | X64_PTE_READ | X64_PTE_WRITABLE;
            table = pt_at(nidx);
        } else {
            table = pt_at(pte_pfn(ne) - 1u);
        }
        if (table == 0)
            return -1;
    }
    i = (u32)((vaddr >> X64_MMU_CHUNK_SHIFT) & (X64_MMU_PT_ENTRIES - 1u));
    e = table[i];
    if ((e & X64_PTE_PRESENT) == 0) {
        u32 nidx;
        out->slot = &table[i];   /* the slot an absent chunk would occupy */
        if ((flags & (X64_WALK_CREATE | X64_WALK_LEAF))
            != (X64_WALK_CREATE | X64_WALK_LEAF))
            return 0;
        if (pt_alloc_index(&nidx) != 0)
            return -1;
        table[i] = ((nidx + 1u) << X64_PTE_PFN_SHIFT) | X64_PTE_PRESENT
                 | X64_PTE_READ | X64_PTE_WRITABLE;
        out->kind = X64_CHUNK_LEAF;
        out->leaf_idx = nidx;
        out->slot = &table[i];
    } else if ((e & X64_PTE_HUGE) != 0) {
        out->kind = X64_CHUNK_HUGE;
        out->huge = e;
        out->slot = &table[i];
        return 0;
    } else {
        out->kind = X64_CHUNK_LEAF;
        out->leaf_idx = pte_pfn(e) - 1u;
        out->slot = &table[i];
    }
    if (pid < g_pid_cap && g_walk != 0) {
        g_walk[pid].chunk = chunk;
        g_walk[pid].leaf_idx = out->leaf_idx;
        g_walk[pid].valid = 1;
    }
    return 0;
}

/* Walk to the leaf table that owns `vaddr`.  Returns the table pointer and, in
 * *out_idx, the pool index of that leaf table (only meaningful on success).
 * Returns 0 for an absent chunk *and* for a huge one; a caller that must tell
 * them apart uses chunk_lookup(). */
static u32 *walk_leaf(u32 pid, u64 vaddr, int create, u32 *out_idx)
{
    X64MmuChunk st;
    if (out_idx != 0)
        *out_idx = 0;
    if (chunk_lookup(pid, vaddr,
                     create ? (X64_WALK_CREATE | X64_WALK_LEAF) : 0,
                     &st) != 0)
        return 0;
    if (st.kind != X64_CHUNK_LEAF)
        return 0;
    if (out_idx != 0)
        *out_idx = st.leaf_idx;
    return pt_at(st.leaf_idx);
}

/* Leaf PTE location for one guest VA, or 0.  A page of a huge chunk has no PTE
 * of its own; callers that must handle one use chunk_lookup(). */
static u32 *walk_pte(u32 pid, u64 vaddr, int create)
{
    u32 *table = walk_leaf(pid, vaddr, create, 0);
    if (table == 0)
        return 0;
    return &table[(u32)((vaddr >> X64_MMU_PAGE_SHIFT) & (X64_MMU_PT_ENTRIES - 1u))];
}

/* PTE of one page inside a leaf table that has already been walked. */
static u32 *leaf_pte(u32 leaf_idx, u64 vaddr)
{
    u32 *table = pt_at(leaf_idx);
    if (table == 0)
        return 0;
    return &table[(u32)((vaddr >> X64_MMU_PAGE_SHIFT) & (X64_MMU_PT_ENTRIES - 1u))];
}

/* Forget the summary of the 64 KiB block that contains leaf PTE `i` of pool
 * table `leaf_idx`.  Called by every writer that changes a single PTE: the
 * block is no longer provably uniform, so the next range operation must look
 * at its 16 PTEs. */
static void blk_mixed(u32 leaf_idx, u32 i)
{
    u8 *b = blk_at(leaf_idx);
    if (b != 0)
        b[i / X64_MMU_BLK_PAGES] = 0;
}

/* ---- item 4: huge chunks ------------------------------------------- */

/* Turn a huge chunk entry back into a leaf table: 512 PTEs that describe the
 * same 512 frames with the same flags.  No frame is touched -- a frame's
 * refcount already counts every address space that can reach it -- so this is
 * only the structural half of split-on-write, of a partial mprotect and of a
 * partial unmap; the caller then edits the PTEs it was asked to edit.
 *
 * The new table is *not* published in the page-walk cache and the old entry is
 * replaced in place, so any cached chunk classification (there is none for a
 * huge chunk) and the block generation are handled by walk_inval_pid() plus the
 * caller's btlb_inval_pid(). */
static int chunk_demote(u32 pid, X64MmuChunk *st)
{
    u32 *pt;
    u32 nidx;
    u32 e, pfn_base, flags, prot;
    u32 i;

    if (st->kind != X64_CHUNK_HUGE || st->slot == 0)
        return -1;
    e = st->huge;
    pfn_base = pte_pfn(e);
    flags = e & ~X64_PTE_HUGE;
    if (pfn_base >= g_frame_used
        || (u32)X64_MMU_HUGE_PAGES > g_frame_used - pfn_base)
        return -1;
    if (pt_alloc_index(&nidx) != 0)
        return -1;
    pt = pt_at(nidx);
    if (pt == 0)
        return -1;
    for (i = 0; i < (u32)X64_MMU_HUGE_PAGES; i++)
        pt[i] = flags | ((pfn_base + i) << X64_PTE_PFN_SHIFT);
    *st->slot = ((nidx + 1u) << X64_PTE_PFN_SHIFT) | X64_PTE_PRESENT
              | X64_PTE_READ | X64_PTE_WRITABLE;
    /* The new table is uniform by construction: every PTE has `flags`.  That is
     * exactly what a published 64 KiB summary means, *except* when COW is armed
     * (then the PTE is not "plainly `prot`" and a later idempotent mprotect
     * must not skip it). */
    {
        u8 *b = blk_at(nidx);
        if (b != 0) {
            prot = pte_to_prot(flags);
            for (i = 0; i < (u32)X64_MMU_BLK_COUNT; i++)
                b[i] = (flags & X64_PTE_COW) != 0 ? 0 : (u8)(prot + 1u);
        }
    }
    {
        X64MmuBits *bits = bits_at(nidx);
        if (bits != 0)
            bits_set_all(bits, flags);
    }
    st->kind = X64_CHUNK_LEAF;
    st->leaf_idx = nidx;
    st->huge = 0;
    walk_inval_pid(pid);
    g_stats.huge_splits++;
    return 0;
}

/* ------------------------------------------------------------------ */
/* Frames                                                              */
/* ------------------------------------------------------------------ */

static int frame_reserve(u32 want)
{
    u32 cap;
    x64_usize *addr;
    u16 *ref;
    if (want <= g_frame_cap)
        return 0;
    cap = g_frame_cap != 0 ? g_frame_cap : 256u;
    while (cap < want) {
        if (cap > 0x7fffffffu)
            return -1;
        cap *= 2u;
    }
    addr = (x64_usize *)mmu_alloc(cap * (u32)sizeof(x64_usize));
    ref = (u16 *)mmu_alloc(cap * (u32)sizeof(u16));
    if (addr == 0 || ref == 0)
        return -1;
    if (g_frame_cap != 0) {
        mmu_copy(addr, g_frame_addr,
                 (x64_usize)g_frame_cap * sizeof(x64_usize));
        mmu_copy(ref, g_frame_ref, (x64_usize)g_frame_cap * sizeof(u16));
    }
    g_frame_addr = addr;
    g_frame_ref = ref;
    g_frame_cap = cap;
    /* The inline block TLB reads the frame table through this pointer; keep
     * it current when the table moves. */
    x64_mmu_frame_tab = (u64)(x64_usize)(void *)g_frame_addr;
    return 0;
}

static int free_push(u32 pfn)
{
    if (g_free_top == g_free_cap) {
        u32 cap = g_free_cap != 0 ? g_free_cap * 2u : 256u;
        u32 *stk = (u32 *)mmu_alloc(cap * (u32)sizeof(u32));
        if (stk == 0)
            return -1;
        if (g_free_top != 0)
            mmu_copy(stk, g_free_stk, (x64_usize)g_free_top * sizeof(u32));
        g_free_stk = stk;
        g_free_cap = cap;
    }
    g_free_stk[g_free_top++] = pfn;
    return 0;
}

/* Allocate `n` frames whose addresses are consecutive, and return the index of
 * the first one.  Consecutiveness is what lets one lowered i128/SSE access
 * cross a page boundary without a bounce buffer; a run always comes from one
 * fresh bump allocation, so it is consecutive by construction. */
static int frame_alloc_run(u32 n, u32 *out_base)
{
    u32 i;
    u32 base;
    if (n == 0)
        return -1;
    if (n == 1 && g_free_top > 0) {
        base = g_free_stk[--g_free_top];
        mmu_zero((void *)(x64_usize)g_frame_addr[base], X64_MMU_PAGE_SIZE);
        g_frame_ref[base] = 1;
        g_stats.frame_allocs++;
        *out_base = base;
        return 0;
    }
    if (frame_reserve(g_frame_used + n) != 0)
        return -1;
    {
        u8 *p = (u8 *)mmu_alloc_pages(n);
        if (p == 0)
            return -1;
        base = g_frame_used;
        for (i = 0; i < n; i++) {
            g_frame_addr[base + i] = (x64_usize)(void *)(p + (x64_usize)i
                                                         * X64_MMU_PAGE_SIZE);
            g_frame_ref[base + i] = 1;
        }
        g_frame_used += n;
    }
    g_stats.frame_allocs++;
    *out_base = base;
    return 0;
}

static int frame_alloc_one(void)
{
    u32 base;
    if (frame_alloc_run(1, &base) != 0)
        return -1;
    return (int)base;
}

static void frame_put(u32 pfn)
{
    if (pfn >= g_frame_used || g_frame_ref[pfn] == 0)
        return;
    g_frame_ref[pfn]--;
    if (g_frame_ref[pfn] == 0)
        (void)free_push(pfn);
}

/* Add one to the refcount of each of `n` consecutive frames.  Forking a huge
 * chunk is the one O(pages) loop a large fork still has: the 512 frames of the
 * chunk gain one owner each, and the counts have to stay exact (they are what
 * a COW copy and an unmap decide on).  Four u16 counts are bumped per 8-byte
 * store -- a count below 2^16 cannot carry into its neighbour -- which is what
 * keeps this at ~1 ns/frame instead of ~4. */
#define X64_REF_ONE 0x0001000100010001ull

static int frame_ref_add_run(u32 pfn, u32 n)
{
    u32 i = 0;
    if (pfn >= g_frame_used || n > g_frame_used - pfn)
        return -1;
    while (i < n && (((x64_usize)(void *)&g_frame_ref[pfn + i]) & 7u) != 0) {
        g_frame_ref[pfn + i]++;
        i++;
    }
    {
        u64 *w = (u64 *)(void *)&g_frame_ref[pfn + i];
        u32 words = (n - i) / 4u;
        u32 k;
        for (k = 0; k < words; k++)
            w[k] += X64_REF_ONE;
        i += words * 4u;
    }
    for (; i < n; i++)
        g_frame_ref[pfn + i]++;
    return 0;
}

static u8 *frame_ptr(u32 pfn)
{
    return (u8 *)(x64_usize)g_frame_addr[pfn];
}

/* ------------------------------------------------------------------ */
/* C TLB (4-way, per-process generations, grows on demand)              */
/* ------------------------------------------------------------------ */

static u32 tlb_mask(void)
{
    return g_tlb_sets - 1u;
}

static u32 tlb_set(u32 pid, u64 vpn)
{
    u64 mixed = vpn ^ ((u64)pid * 0x9e3779b97f4a7c15ull);
    return (u32)(mixed & (u64)tlb_mask());
}

static int tlb_permits(u32 flags, int access)
{
    switch (access) {
    case X64_MMU_ACCESS_READ:
        return (flags & X64_PTE_READ) != 0;
    case X64_MMU_ACCESS_WRITE:
        return (flags & X64_PTE_WRITABLE) != 0 && (flags & X64_PTE_COW) == 0;
    case X64_MMU_ACCESS_EXEC:
        return (flags & X64_PTE_EXEC) != 0;
    default:
        return 0;
    }
}

static void tlb_install(X64MmuTlbEntry *tab, u32 sets, u32 pid, u64 vpn,
                        u32 pfn, u32 flags, u32 stamp)
{
    u32 set = (u32)((vpn ^ ((u64)pid * 0x9e3779b97f4a7c15ull))
                    & (u64)(sets - 1u));
    X64MmuTlbEntry *victim = &tab[(x64_usize)set * X64_MMU_TLB_WAYS];
    u32 way;
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuTlbEntry *e = &tab[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags == 0 || e->gen != g_pid_gen[e->pid]) {
            victim = e;
            break;
        }
        if (e->stamp < victim->stamp)
            victim = e;
    }
    victim->vpn = vpn;
    victim->pfn = pfn;
    victim->flags = flags;
    victim->pid = pid;
    victim->gen = g_pid_gen[pid];
    victim->stamp = stamp;
}

/* Double the set count and re-insert every live entry.  Called when the fill
 * path keeps evicting live entries, i.e. when the working set has outgrown the
 * table -- so the table follows the guest instead of imposing a limit. */
static int tlb_grow(void)
{
    u32 old_sets = g_tlb_sets;
    u32 new_sets = old_sets != 0 ? old_sets * 2u : (u32)X64_MMU_TLB_SETS;
    X64MmuTlbEntry *tab;
    u32 i;
    if (new_sets > (1u << 22))   /* 4M sets = 128 MiB of entries: address space */
        return -1;
    tab = (X64MmuTlbEntry *)mmu_alloc(new_sets * (u32)X64_MMU_TLB_WAYS
                                      * (u32)sizeof(X64MmuTlbEntry));
    if (tab == 0)
        return -1;
    if (old_sets != 0) {
        for (i = 0; i < old_sets * (u32)X64_MMU_TLB_WAYS; i++) {
            X64MmuTlbEntry *e = &g_tlb[i];
            if (e->flags == 0 || e->pid >= g_pid_cap)
                continue;
            if (e->gen != g_pid_gen[e->pid])
                continue;   /* stale: retired by a flush */
            tlb_install(tab, new_sets, e->pid, e->vpn, e->pfn, e->flags,
                        e->stamp);
        }
    }
    g_tlb = tab;
    g_tlb_sets = new_sets;
    g_tlb_evictions = 0;
    g_stats.tlb_grows++;
    return 0;
}

static X64MmuTlbEntry *tlb_lookup(u32 pid, u64 vpn)
{
    u32 set;
    u32 way;
    u32 gen;
    if (!g_tlb_enabled || g_tlb_sets == 0 || pid >= g_pid_cap)
        return 0;
    set = tlb_set(pid, vpn);
    gen = g_pid_gen[pid];
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuTlbEntry *e = &g_tlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags != 0 && e->pid == pid && e->gen == gen && e->vpn == vpn)
            return e;
    }
    return 0;
}

static void tlb_fill(u32 pid, u64 vpn, u32 pfn, u32 flags)
{
    u32 set;
    u32 way;
    u32 live = 0;
    if (pid >= g_pid_cap || g_tlb_sets == 0)
        return;
    g_tlb_clock++;
    set = tlb_set(pid, vpn);
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuTlbEntry *e = &g_tlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags == 0 || e->gen != g_pid_gen[e->pid])
            break;
        live++;
    }
    if (live == (u32)X64_MMU_TLB_WAYS) {
        /* Every way holds a live entry for this set: this fill evicts one. */
        g_tlb_evictions++;
        if (g_tlb_evictions > g_tlb_sets * (u32)X64_MMU_TLB_WAYS) {
            if (tlb_grow() != 0)
                g_tlb_evictions = 0;
        }
    }
    tlb_install(g_tlb, g_tlb_sets, pid, vpn, pfn, flags, g_tlb_clock);
}

/* O(1): every entry the pid owns carries the old generation, so bumping the
 * generation retires all of them without a scan.  The wrap (2^32 flushes of
 * one pid) falls back to retiring every pid. */
static void tlb_flush_pid(u32 pid)
{
    if (pid >= g_pid_cap)
        return;
    g_pid_gen[pid]++;
    if (g_pid_gen[pid] == 0) {
        u32 i;
        for (i = 0; i < g_pid_cap; i++)
            g_pid_gen[i] = 0;
    }
}

static void tlb_flush_all(void)
{
    u32 i;
    for (i = 0; i < g_pid_cap; i++)
        g_pid_gen[i] = 0;
}

/* Narrow companion of tlb_flush_pid: retire the one page whose frame or
 * protection just changed.  The generation trick is the right tool for a range
 * operation, which really does change many pages at once, but a COW copy
 * changes exactly one PTE; retiring the whole pid there made a run of COW
 * writes pay a cold re-walk for every page (the next access to any page of the
 * space found the table empty again).
 *
 * The set is computed exactly as tlb_install does, so this drops the entry that
 * a previous fill of the same page installed.  Displacing it is not enough: the
 * refill at the end of mmu_resolve installs the new translation into the first
 * *free* way, which is a way after the stale one, and tlb_lookup returns the
 * first match -- so a surviving entry would keep serving the shared frame to a
 * read.  Entries for other pages that merely collide in the same set keep their
 * generation and survive the call. */
static void tlb_inval_page(u32 pid, u64 vpn)
{
    u32 set;
    u32 way;
    u32 gen;
    if (!g_tlb_enabled || g_tlb_sets == 0 || pid >= g_pid_cap)
        return;
    set = tlb_set(pid, vpn);
    gen = g_pid_gen[pid];
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuTlbEntry *e = &g_tlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags != 0 && e->pid == pid && e->vpn == vpn && e->gen == gen)
            e->flags = 0;
    }
}

/* ------------------------------------------------------------------ */
/* Inline fast TLB                                                     */
/* ------------------------------------------------------------------ */

/* Publish one resolved page.  Called from mmu_resolve on both the TLB-hit and
 * the page-walk path, so a page the C TLB knows about is always visible to the
 * inline probe too.  Fills are gated on g_tlb_enabled: the test API turns the
 * TLB off to force walks, and the inline probe must stand down with it. */
/* The epoch field of a live L1 tag.  An entry is only readable at the epoch it
 * was written at, so a bump retires the whole array without touching it. */
static u64 ftlb_tag(u64 vpn)
{
    return x64_ftlb_etag | vpn;
}

/* Same, for the write arrays: they carry their own epoch so a fork can retire
 * exactly the write entries (see x64_ftlb_wetag). */
static u64 ftlb_wtag_of(u64 vpn)
{
    return x64_ftlb_wetag | vpn;
}

static void ftlb_fill(u64 vaddr, u32 pfn, u32 flags)
{
    u64 vpn;
    u32 idx;
    u64 ent;
    u64 tag;

    if (!g_tlb_enabled || !g_ftlb_refill || pfn >= g_frame_used)
        return;
    vpn = vaddr >> X64_MMU_PAGE_SHIFT;
    idx = (u32)(vpn & (u64)(X64_MMU_FTLB_SETS - 1));
    ent = (u64)g_frame_addr[pfn] | (u64)(flags & X64_PTE_PERM_MASK);
    tag = ftlb_tag(vpn);
    if ((flags & X64_PTE_READ) != 0) {
        x64_ftlb_rent[idx] = ent;
        x64_ftlb_rtag[idx] = tag;
    }
    if ((flags & X64_PTE_WRITABLE) != 0 && (flags & X64_PTE_COW) == 0) {
        x64_ftlb_went[idx] = ent;
        x64_ftlb_wtag[idx] = ftlb_wtag_of(vpn);
    }
    g_ftlb_fills++;
}

/* Drop one page from both arrays.  A direct-mapped set holds exactly one tag,
 * so the tag compare is the whole test: a different page that happens to share
 * the set is untouched. */
static void ftlb_inval_page(u64 vaddr)
{
    u64 vpn = vaddr >> X64_MMU_PAGE_SHIFT;
    u32 idx = (u32)(vpn & (u64)(X64_MMU_FTLB_SETS - 1));
    u64 want = ftlb_tag(vpn);
    u64 wwant = ftlb_wtag_of(vpn);

    if (x64_ftlb_rtag[idx] == want)
        x64_ftlb_rtag[idx] = 0;
    if (x64_ftlb_wtag[idx] == wwant)
        x64_ftlb_wtag[idx] = 0;
}

static void ftlb_rearm(void)
{
    g_ftlb_misses = 0;
    g_ftlb_refill = 1;
}

/* Retire every read L1 entry in O(1): bump the epoch field the read tag
 * compare carries.  The field has X64_MMU_FTLB_SETS distinct values, so an
 * entry written exactly that many flushes ago would carry the live epoch
 * again -- every wrap clears the tag array for real, which amortises to 8
 * bytes per flush. */
static void ftlb_bump_epoch(void)
{
    g_ftlb_epoch++;
    if ((g_ftlb_epoch & (u64)(X64_MMU_FTLB_SETS - 1)) == 0) {
        /* Everything in this array is stale anyway; keeping the epoch is what
         * makes the zeroed tags "stale" and lets the block-TLB promotion path
         * refill an empty-looking set.  Only the read tags are cleared: the
         * write array has its own epoch and must survive a read wrap. */
        mmu_zero(x64_ftlb_rtag, sizeof(x64_ftlb_rtag));
    }
    x64_ftlb_etag = (g_ftlb_epoch & (u64)(X64_MMU_FTLB_SETS - 1))
                  << X64_MMU_FTLB_EPOCH_SHIFT;
}

/* Same for the write array, which is what a fork needs: arming COW on every
 * writable leaf changes one PTE bit (WRITABLE -> COW|!WRITABLE), so every
 * published *write* entry is revoked while every read entry still names the
 * same frame with the same read permission.  Retiring the write tags alone is
 * O(1) and keeps item 6's read-entry reuse; a wrap clears only this array. */
static void ftlb_bump_wepoch(void)
{
    g_ftlb_wepoch++;
    if ((g_ftlb_wepoch & (u64)(X64_MMU_FTLB_SETS - 1)) == 0)
        mmu_zero(x64_ftlb_wtag, sizeof(x64_ftlb_wtag));
    x64_ftlb_wetag = (g_ftlb_wepoch & (u64)(X64_MMU_FTLB_SETS - 1))
                   << X64_MMU_FTLB_EPOCH_SHIFT;
}

static void ftlb_inval_range(u64 vaddr, u32 npages)
{
    u32 i;
    /* A range that covers a large part of the array is cheaper to retire
     * wholesale than page by page -- and the epoch makes "wholesale" O(1), so
     * a big map/unmap/mprotect no longer pays a 64 KiB clear either.  The
     * superset invalidation is exactly what the old memset did, only cheaper.
     * Both arrays are retired: an mprotect can revoke read and write entries. */
    ftlb_rearm();
    if (npages >= (u32)(X64_MMU_FTLB_SETS / 2)) {
        ftlb_bump_epoch();
        ftlb_bump_wepoch();
        return;
    }
    for (i = 0; i < npages; i++)
        ftlb_inval_page(vaddr + (u64)i * X64_MMU_PAGE_SIZE);
}

/* Both arrays: used when the address space itself changes (context switch,
 * set_tlb_enabled), because then read and write translations are equally
 * stale.  O(1) -- see ftlb_bump_epoch() / ftlb_bump_wepoch().  Only the tag
 * arrays need retiring; the entry arrays are dead weight until the tag that
 * guards them matches again. */
static void ftlb_flush_all(void)
{
    ftlb_rearm();
    ftlb_bump_epoch();
    ftlb_bump_wepoch();
}

/* Fork's version of the same flush: only the write tags.  A read entry that
 * named a frame before the fork still names it with the same read permission,
 * so it stays true and the child's (and the parent's) warm read entries keep
 * working -- which is the item-6 half of this optimization.  The inline
 * *block* arrays are generation-tagged per pid and fork bumps both pids'
 * generations, so they need no clear at all. */
static void ftlb_inval_writes(void)
{
    ftlb_rearm();
    ftlb_bump_wepoch();
}

/* Count an inline miss and, past the threshold, stop refilling: with a working
 * set larger than the array every fill would evict a page that is about to be
 * touched again, so the fill is pure overhead and the C TLB (which has no
 * capacity limit) serves the access anyway.  The threshold is deliberately
 * generous -- a 4096-entry array with a 4096-page loop never reaches it, and
 * the 8 MiB (2048-page) fixture stays far below it. */
static void ftlb_note_miss(void)
{
    if (!g_ftlb_refill)
        return;
    g_ftlb_misses++;
    if (g_ftlb_misses > (u32)X64_MMU_FTLB_SETS * 4u)
        g_ftlb_refill = 0;
}

/* ------------------------------------------------------------------ */
/* COW                                                                 */
/* ------------------------------------------------------------------ */

/* Defined with the level-2 block TLB below; COW changes one page's frame, so
 * the pid's 2 MiB block translations stop being true. */
static void btlb_inval_pid(u32 pid);
static void btlb_inval_chunk(u32 pid, u64 chunk);

/* Make *pte privately writable for pid.  The caller already established that
 * the access is a write and that the page is readable.  `vaddr` is the page's
 * guest address and `leaf_idx` the pool index of the leaf table that owns the
 * PTE (for the block summary); both are needed because the invalidation below
 * is per page, not per pid. */
static int cow_make_writable(u32 pid, u64 vaddr, u32 *pte, u32 leaf_idx)
{
    u32 old_pfn = pte_pfn(*pte);
    int new_pfn;
    /* `pte - pt_at(leaf_idx)` is already an element index (u32 *), not a byte
     * offset -- dividing it by sizeof(u32) a second time names the wrong page
     * (and, through blk_mixed, the wrong 64 KiB block), which the merged tree
     * got away with only because a COW page's block is never uniform anyway. */
    u32 off = (u32)(x64_usize)(pte - pt_at(leaf_idx));
    if (old_pfn >= g_frame_used)
        return -1;
    if (g_frame_ref[old_pfn] == 1) {
        *pte = (*pte & ~X64_PTE_COW) | X64_PTE_WRITABLE;
        /* Item 5: the page is plainly writable now -- both the writable and the
         * COW bitmap change.  (The block summary stays 0: it was already mixed
         * because a COW page is never "exactly prot".) */
        {
            X64MmuBits *bits = bits_at(leaf_idx);
            if (bits != 0)
                bits_apply(bits, off, *pte);
        }
        return 0;
    }
    new_pfn = frame_alloc_one();
    if (new_pfn < 0)
        return -1;
    mmu_copy(frame_ptr((u32)new_pfn), frame_ptr(old_pfn), X64_MMU_PAGE_SIZE);
    frame_put(old_pfn);
    *pte = (*pte & ~(X64_PTE_PFN_MASK | X64_PTE_COW))
         | ((u32)new_pfn << X64_PTE_PFN_SHIFT) | X64_PTE_WRITABLE;
    g_stats.cow_copies++;
    /* The page's protection is unchanged (it was writable-through-COW before
     * and is plainly writable now), but the block it belongs to is no longer
     * provably uniform: this one PTE differs from its neighbours. */
    blk_mixed(leaf_idx, off);
    {
        X64MmuBits *bits = bits_at(leaf_idx);
        if (bits != 0)
            bits_apply(bits, off, *pte);
    }
    /* Invalidate this page and this 2 MiB chunk, not the whole pid.  Every
     * cached translation of the *page* is now wrong (it names the shared
     * frame), and the page's chunk is no longer uniform, so its block
     * translation is wrong too.  Nothing else changed: the sibling pages of the
     * chunk are still COW and still share their frames, and every other chunk
     * of the address space is untouched -- so a run of COW writes over one
     * mapping keeps translating instead of re-walking each page cold. */
    tlb_inval_page(pid, vaddr >> X64_MMU_PAGE_SHIFT);
    /* Belt and braces: the refill at the end of mmu_resolve rewrites the same
     * direct-mapped inline slot for this page, so this is normally a no-op.
     * It is what keeps the page plain-read correct if that refill is skipped
     * (refills disabled by ftlb_note_miss, or a future caller that copies
     * without resolving). */
    ftlb_inval_page(vaddr);
    btlb_inval_chunk(pid, vaddr & ~(u64)X64_MMU_CHUNK_MASK);
    return 0;
}

/* ------------------------------------------------------------------ */
/* Level-2 block TLB (2 MiB translations)                              */
/* ------------------------------------------------------------------ */
/* A 2 MiB chunk of a large mapping has 512 PTEs that differ only in their
 * frame: uniform protection, consecutive frames.  One entry describes the whole
 * chunk, so the first touch of each page in it is one compare instead of a page
 * walk, and a working set far larger than the level-1 cache keeps translating.
 *
 * Correctness rests on two kinds of invalidation.  A change that can span many
 * chunks bumps g_blk_gen[pid] (map, unmap, mprotect, fork), which retires every
 * block entry the pid owns in O(1) -- coarser than necessary and that is the
 * point: a block entry is only ever consulted for a chunk nobody has touched
 * since it was filled.  A change that provably affects one chunk (a COW copy)
 * removes just that chunk's entries, see btlb_inval_chunk. */

static void btlb_init(void)
{
    if (g_btlb != 0)
        return;
    g_btlb_sets = (u32)X64_MMU_BLKTLB_SETS;
    g_btlb = (X64MmuBlkEntry *)mmu_alloc(g_btlb_sets
                                         * (u32)X64_MMU_TLB_WAYS
                                         * (u32)sizeof(X64MmuBlkEntry));
}

static u32 btlb_set(u64 chunk, u32 pid)
{
    u64 mixed = (chunk >> 21) ^ ((u64)pid * 0x9e3779b97f4a7c15ull);
    return (u32)(mixed & (u64)(g_btlb_sets - 1u));
}

static X64MmuBlkEntry *btlb_lookup(u32 pid, u64 chunk)
{
    u32 set;
    u32 way;
    if (g_btlb == 0 || g_btlb_sets == 0 || pid >= g_pid_cap)
        return 0;
    set = btlb_set(chunk, pid);
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuBlkEntry *e = &g_btlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags != 0 && e->pid == pid && e->chunk == chunk
            && e->gen == g_blk_gen[pid])
            return e;
    }
    return 0;
}

/* Publish one uniform 2 MiB chunk to the inline block arrays.  Called from
 * btlb_fill, so every block the C table knows about is also visible to the
 * lifted probe; the generation makes the entry self-retiring, exactly like a
 * C-TLB entry.  A read entry is published when the chunk is readable and a
 * write entry only when it is plainly writable (not COW), which keeps the
 * permission test off the hit path's critical compare. */
static void btlb_inline_fill(u32 pid, u64 chunk, u32 pfn_base, u32 flags)
{
    u64 tag;
    u64 ent;
    u32 idx;
    if (pid >= g_pid_cap)
        return;
    tag = chunk | (u64)(pid + 1u);
    idx = (u32)(((chunk >> X64_MMU_CHUNK_SHIFT) + (u64)pid)
                & (u64)(X64_MMU_IBTLB_SETS - 1u));
    ent = ((u64)pfn_base << X64_PTE_PFN_SHIFT)
        | (u64)(flags & X64_PTE_PERM_MASK);
    /* Rewrite both arrays for this set: a chunk that just changed protection
     * must not leave the other array's old tag behind under the new
     * generation (a stale writable entry for a page that is now read-only
     * would pass the tag+gen compare). */
    if ((flags & X64_PTE_READ) != 0) {
        x64_btlb_rent[idx] = ent;
        x64_btlb_rtag[idx] = tag;
    } else {
        x64_btlb_rtag[idx] = 0;
    }
    if ((flags & X64_PTE_WRITABLE) != 0 && (flags & X64_PTE_COW) == 0) {
        x64_btlb_went[idx] = ent;
        x64_btlb_wtag[idx] = tag;
    } else {
        x64_btlb_wtag[idx] = 0;
    }
    x64_btlb_gen[idx] = (u64)g_blk_gen[pid];
}

/* Drop every inline block entry.  Used by reset; ordinary PTE changes only
 * bump the pid generation, which is what the inline gen compare checks. */
static void btlb_inline_flush(void)
{
    mmu_zero(x64_btlb_rtag, sizeof(x64_btlb_rtag));
    mmu_zero(x64_btlb_wtag, sizeof(x64_btlb_wtag));
}

static void btlb_fill(u32 pid, u64 chunk, u32 pfn_base, u32 flags)
{
    u32 set;
    X64MmuBlkEntry *victim;
    u32 way;
    if (pid >= g_pid_cap)
        return;
    btlb_inline_fill(pid, chunk, pfn_base, flags);
    btlb_init();
    if (g_btlb == 0)
        return;
    g_btlb_clock++;
    set = btlb_set(chunk, pid);
    victim = &g_btlb[(x64_usize)set * X64_MMU_TLB_WAYS];
    for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
        X64MmuBlkEntry *e = &g_btlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
        if (e->flags == 0 || e->gen != g_blk_gen[e->pid]) {
            victim = e;
            break;
        }
        if (e->stamp < victim->stamp)
            victim = e;
    }
    victim->chunk = chunk;
    victim->pfn_base = pfn_base;
    victim->flags = flags;
    victim->pid = pid;
    victim->gen = g_blk_gen[pid];
    victim->stamp = g_btlb_clock;
}

/* Retire every block translation of pid.  Called from the paths that change a
 * PTE (or a frame's writability) behind the block TLB's back.  The generation
 * bump is also what retires the inline entries: their gen word no longer
 * matches x64_mmu_cur_gen, so the next probe misses and the helper refills. */
static void btlb_inval_pid(u32 pid)
{
    if (pid < g_pid_cap) {
        g_blk_gen[pid]++;
        if (pid == g_current_pid)
            x64_mmu_cur_gen = (u64)g_blk_gen[pid];
    }
}

/* Narrow companion of btlb_inval_pid: retire the block translation of one 2 MiB
 * chunk.  A COW copy makes exactly one page of one chunk differ from its
 * neighbours; every other chunk translation the pid owns is still true, and
 * retiring them cost a re-walk of every other chunk on its next touch.
 *
 * This cannot use the generation, which is per pid and all-or-nothing, so the
 * entries are removed by hand: the C table is probed in one set
 * (X64_MMU_TLB_WAYS entries) and the inline arrays are direct-mapped by
 * (chunk, pid), so exactly one slot can hold the entry.  That slot is cleared
 * only when its tag really is this chunk -- otherwise it holds a different
 * chunk that merely collides in the same set, and that one must survive. */
static void btlb_inval_chunk(u32 pid, u64 chunk)
{
    u32 idx;
    u64 tag;
    if (pid >= g_pid_cap)
        return;
    if (g_btlb != 0 && g_btlb_sets != 0) {
        u32 set = btlb_set(chunk, pid);
        u32 way;
        for (way = 0; way < (u32)X64_MMU_TLB_WAYS; way++) {
            X64MmuBlkEntry *e =
                &g_btlb[(x64_usize)set * X64_MMU_TLB_WAYS + way];
            if (e->flags != 0 && e->pid == pid && e->chunk == chunk)
                e->flags = 0;
        }
    }
    tag = chunk | (u64)(pid + 1u);
    idx = (u32)(((chunk >> X64_MMU_CHUNK_SHIFT) + (u64)pid)
                & (u64)(X64_MMU_IBTLB_SETS - 1u));
    if (x64_btlb_rtag[idx] == tag)
        x64_btlb_rtag[idx] = 0;
    if (x64_btlb_wtag[idx] == tag)
        x64_btlb_wtag[idx] = 0;
}

/* After a page walk resolved one page, promote the whole 2 MiB chunk to a
 * block entry when its 512 PTEs are uniform (same protection bits, including
 * COW) and map a consecutive frame run.  This is the helper-fill half of the
 * requirement that the inline L2 miss path fills both levels: map() fills
 * chunks it creates wholesale, and a chunk assembled by many smaller calls is
 * discovered here on its first touched page.  If the chunk is not uniform the
 * check simply declines; the pages stay page-granular. */
static void btlb_try_fill(u32 pid, u64 vaddr, u32 leaf_idx, u32 flags)
{
    u64 chunk = vaddr & ~(u64)X64_MMU_CHUNK_MASK;
    u32 *pt;
    u32 i;
    u32 pfn0;
    if (pid >= g_pid_cap || (flags & X64_PTE_PRESENT) == 0)
        return;
    if (btlb_lookup(pid, chunk) != 0)
        return;   /* already cached; do not re-scan 512 PTEs */
    pt = pt_at(leaf_idx);
    if (pt == 0)
        return;
    pfn0 = pte_pfn(flags);
    for (i = 0; i < X64_MMU_PT_ENTRIES; i++) {
        u32 f = pt[i];
        if ((f & ~X64_PTE_PFN_MASK) != (flags & ~X64_PTE_PFN_MASK))
            return;
        if (pte_pfn(f) != pfn0 + i)
            return;
    }
    btlb_fill(pid, chunk, pfn0, flags);
}

/* ------------------------------------------------------------------ */
/* Item 1: the plain fast path                                         */
/* ------------------------------------------------------------------ */
/* `g_plain[pid]` is the arena address of the pid's window-0 (main image) frame
 * run when every page of that window is present, uniformly RWX, not COW and
 * backed by one consecutive run.  Then a guest load/store anywhere in the
 * window is `run + (addr - base)`: one range compare, no page-table probe (see
 * the plain block in src/x64/machine.c6).
 *
 * Why window 0 is the plain window: the plain path needs one arena base for a
 * whole window ("the window is identity mapped"), which only a window that was
 * materialized as a single run can provide.  The image is the only window whose
 * size the module itself bounds (an ELF's in-memory size) -- the stack is 8 MiB
 * and the heap 4 MiB, and materializing either of those eagerly is exactly the
 * cost item 1 removes.  So the image gets the run (deferred to its first
 * touch), and stack/heap/rt stay page-granular.
 *
 * The flag is *recomputed* from the page table rather than blindly cleared:
 * plain_refresh() walks the window's PTEs and publishes 0 unless the whole
 * invariant holds.  That is strictly stronger than "clear on the first
 * mprotect/munmap/fork/mmap", and it cannot go stale because the only writers
 * of those PTEs are the range engine, COW, fork and compaction, all of which
 * call it -- plain_note() only skips the walk when the change cannot reach the
 * window.  It also means the plain path comes back when the protection is
 * restored, which a one-way clear could never do. */

/* The emitted window table (item 3).  It is module-wide: every pid's address
 * space is described by the same rows.  0 means this module has no table. */
static u64 mmu_win_count(void)
{
    if (&x64_mmu_win_count == 0 || &x64_mmu_win_base == 0
        || &x64_mmu_win_span == 0 || &x64_mmu_win_data == 0
        || &x64_mmu_win_kind == 0)
        return 0;
    if (x64_mmu_win_count > 32)
        return 0;
    return x64_mmu_win_count;
}

/* Window i's geometry.  Any output pointer may be null.  Returns 0, or -1 for
 * an index this module cannot describe. */
static int mmu_win_geo(u64 i, u64 *base, u64 *data, u64 *kind, u8 **ptr)
{
    if (i >= mmu_win_count())
        return -1;
    if (base != 0)
        *base = x64_mmu_win_base[i];
    if (data != 0)
        *data = x64_mmu_win_data[i];
    if (kind != 0)
        *kind = x64_mmu_win_kind[i];
    if (ptr != 0)
        *ptr = x64_mmu_win_ptr[i];
    return 0;
}

/* Publish pid's plain-window base to the mirror the lifted probe reads.  The
 * mirror names the *current* pid, so it is only rewritten when the pid whose
 * state changed is the running one. */
static void plain_publish(u32 pid)
{
    u64 run = 0;
    if (pid < g_pid_cap && g_plain != 0)
        run = g_plain[pid];
    if (pid == g_current_pid)
        x64_mmu_plain_frame = run;
}

/* Recompute pid's plain flag from its page table.  O(pages of the image
 * window), and only on a change that can reach it. */
static void plain_refresh(u32 pid)
{
    u64 base = 0;
    u64 data = 0;
    u64 kind = 0;
    u64 npages;
    u64 run = 0;
    u64 i;
    u32 want;
    u32 pfn0 = 0;

    if (pid >= g_pid_cap || g_plain == 0)
        return;
    if (g_dgeo_n == 0 || g_dgeo[0].kind != 1 || g_dgeo[0].data == 0)
        goto done;
    base = g_dgeo[0].base;
    data = g_dgeo[0].data;
    kind = 1;
    npages = (data + X64_MMU_PAGE_MASK) / X64_MMU_PAGE_SIZE;
    /* Exactly the protection mmu_bootstrap() mapped: present, read, write,
     * execute, no COW and no other bit. */
    want = prot_to_pte(X64_MMU_PROT_READ | X64_MMU_PROT_WRITE
                       | X64_MMU_PROT_EXEC);
    for (i = 0; i < npages; i++) {
        u32 *pte = walk_pte(pid, base + i * X64_MMU_PAGE_SIZE, 0);
        u32 pfn;
        if (pte == 0 || (*pte & ~X64_PTE_PFN_MASK) != want)
            goto done;
        pfn = pte_pfn(*pte);
        if (pfn >= g_frame_used)
            goto done;
        if (i == 0)
            pfn0 = pfn;
        else if (pfn != pfn0 + (u32)i)
            goto done;
    }
    run = (u64)g_frame_addr[pfn0];
done:
    g_plain[pid] = run;
    if (run != 0)
        g_stats.plain_on++;
    plain_publish(pid);
}

/* A PTE change touched [vaddr, vaddr + nbytes).  Only a change that can reach
 * the plain window needs the walk: a mapping in the mmap window or an mprotect
 * on the heap cannot make the image non-uniform. */
static void plain_note(u32 pid, u64 vaddr, u64 nbytes)
{
    u64 base;
    u64 end;
    u64 a1;

    if (nbytes == 0 || pid >= g_pid_cap)
        return;
    if (g_dgeo_n == 0 || g_dgeo[0].kind != 1 || g_dgeo[0].data == 0)
        return;
    base = g_dgeo[0].base;
    end = base + g_dgeo[0].data;
    a1 = vaddr + nbytes;
    if (a1 < vaddr)
        a1 = ~(u64)0;
    if (vaddr < end && a1 > base)
        plain_refresh(pid);
}

/* ------------------------------------------------------------------ */
/* Item 1: demand windows                                              */
/* ------------------------------------------------------------------ */


/* Snapshot the emitted table's geometry once (mmu_bootstrap calls this).  The
 * emitters' arrays are weak-linked globals and each read costs a handful of
 * address checks, while the demand hook runs on every not-present resolve. */
static void dem_geo_build(void)
{
    u64 n = mmu_win_count();
    u64 i;
    if (n > (u64)X64_MMU_WIN_MAX)
        n = (u64)X64_MMU_WIN_MAX;
    for (i = 0; i < n; i++) {
        g_dgeo[i].base = x64_mmu_win_base[i];
        g_dgeo[i].data = x64_mmu_win_data[i];
        g_dgeo[i].kind = x64_mmu_win_kind[i];
    }
    g_dgeo_n = n;
}

/* The demand window that contains vaddr, or -1.  First match wins, in table
 * order, and the test is on the *data* range rather than the power-of-two
 * span: a module placed just below a large boundary widens its span over later
 * windows (NOTES-MERGED 6.3), and matching the span would then hand a stack
 * address the image's run. */
static int dem_find(u64 vaddr, u64 *w_out)
{
    u64 i;
    for (i = 0; i < g_dgeo_n; i++) {
        u64 base = g_dgeo[i].base;
        u64 data = g_dgeo[i].data;
        u64 kind = g_dgeo[i].kind;
        if (kind != 1 && kind != 2)
            continue;
        if (vaddr < base || vaddr - base >= data)
            continue;
        *w_out = i;
        return (int)i;
    }
    return -1;
}

/* Seed pid's window PTEs: present, with the window's bootstrap protection, a
 * set X64_PTE_DEMAND marker and no frame.  mmu_bootstrap() calls this instead
 * of mapping (and copying) 3092 frames, which is what takes a hello process
 * from 3092 frames / 12.66 MB to 0.  Nothing else in this file has to know
 * about demand pages: they are present, uniformly protected and summarised by
 * 64 KiB block exactly like an eager map's pages, so mprotect, munmap, map's
 * overlap check and fork all keep their old cost and their old meaning.
 *
 * Seeding is *additive*: a page that already has a real mapping (present and
 * not a demand marker) keeps it, and a 2 MiB chunk that a host map installed
 * before the bootstrap is demoted to a leaf table first (chunk_demote, the same
 * structural split the COW path uses -- no frame is touched).  Without those
 * two rules a map inside a window either leaked its frames or failed the whole
 * bootstrap, and the emitted _start turned that into a reason-3 trap. */
static int dem_seed(u32 pid)
{
    u64 i;
    for (i = 0; i < g_dgeo_n; i++) {
        u64 base = g_dgeo[i].base;
        u64 data = g_dgeo[i].data;
        u64 kind = g_dgeo[i].kind;
        u64 npages;
        u64 p;
        u32 prot;
        u32 flags;
        if (kind != 1 && kind != 2)
            continue;   /* the mmap window belongs to sys_mmap */
        if (data == 0)
            continue;
        npages = (data + X64_MMU_PAGE_MASK) / X64_MMU_PAGE_SIZE;
        if (npages == 0 || npages > 0x7fffffffu)
            return -1;
        prot = X64_MMU_PROT_READ | X64_MMU_PROT_WRITE
             | (kind == 1 ? X64_MMU_PROT_EXEC : 0u);
        flags = prot_to_pte(prot) | X64_PTE_DEMAND;
        p = 0;
        while (p < npages) {
            u64 va = base + p * X64_MMU_PAGE_SIZE;
            u64 chunk = va & ~(u64)X64_MMU_CHUNK_MASK;
            X64MmuChunk st;
            u32 leaf_idx = 0;
            u32 *pt;
            u32 idx = (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT);
            u32 cnt = (u32)(npages - p);
            u8 *blk;
            X64MmuBits *bits;
            u32 k;
            /* The chunk may already exist -- a host x64_mmu_map() or a
             * sys_mmap can run before the bootstrap -- and a 2 MiB map is one
             * *huge* entry, which walk_leaf() cannot seed pages through.  Ask
             * chunk_lookup() first and demote a huge chunk, so a pre-existing
             * mapping keeps its frames instead of failing the bootstrap. */
            if (chunk_lookup(pid, chunk, X64_WALK_CREATE, &st) != 0)
                return -1;
            if (st.kind == X64_CHUNK_HUGE) {
                if (chunk_demote(pid, &st) != 0)
                    return -1;
            } else if (st.kind != X64_CHUNK_LEAF) {
                if (chunk_lookup(pid, chunk, X64_WALK_CREATE | X64_WALK_LEAF,
                                 &st) != 0
                    || st.kind != X64_CHUNK_LEAF)
                    return -1;
            }
            leaf_idx = st.leaf_idx;
            pt = pt_at(leaf_idx);
            if (pt == 0)
                return -1;
            if (cnt > X64_MMU_PT_ENTRIES - idx)
                cnt = (u32)X64_MMU_PT_ENTRIES - idx;
            /* Every PTE of a fully covered 64 KiB block carries this window's
             * protection, so the block summary is valid exactly as it is after
             * an eager map.  A block the window does not fully cover stays
             * mixed, and so does one that holds a mapping this seed must not
             * overwrite (the per-page loop below clears it again). */
            blk = blk_at(leaf_idx);
            if (blk != 0) {
                for (k = 0; k < cnt;) {
                    u32 j = idx + k;
                    if ((j % X64_MMU_BLK_PAGES) == 0
                        && cnt - k >= X64_MMU_BLK_PAGES) {
                        blk[j / X64_MMU_BLK_PAGES] = (u8)(prot + 1u);
                        k += X64_MMU_BLK_PAGES;
                    } else {
                        blk[j / X64_MMU_BLK_PAGES] = 0;
                        k++;
                    }
                }
            }
            bits = bits_at(leaf_idx);
            for (k = 0; k < cnt; k++) {
                u32 j = idx + k;
                /* Already mapped (present, not a demand marker): that PTE is
                 * the guest's, its frame is live, and replacing it with a
                 * marker would leak the frame and make the guest read zeroes
                 * where it stored.  Leave it alone. */
                if ((pt[j] & X64_PTE_PRESENT) != 0
                    && (pt[j] & X64_PTE_DEMAND) == 0) {
                    if (blk != 0)
                        blk[j / X64_MMU_BLK_PAGES] = 0;
                    continue;
                }
                pt[j] = flags;
                /* Item 5: the bitsets are an exact mirror of the PTEs, so a
                 * seeded marker has to be published there too (present +
                 * writable + demand). */
                if (bits != 0)
                    bits_apply(bits, j, flags);
            }
            p += cnt;
        }
    }
    return 0;
}

/* Give one demand page a frame, keeping the protection the PTE already carries
 * (mprotect may have changed it).  Returns the PTE, or 0. */
static u32 *dem_page(u32 pid, u64 vaddr)
{
    u32 *pte = walk_pte(pid, vaddr, 0);
    int pfn;
    if (pte == 0 || (*pte & X64_PTE_DEMAND) == 0)
        return 0;
    pfn = frame_alloc_one();
    if (pfn < 0)
        return 0;
    *pte = (*pte & ~X64_PTE_DEMAND & ~(u32)X64_PTE_PFN_MASK)
         | ((u32)pfn << X64_PTE_PFN_SHIFT);
    {
        /* Item 5: the page is materialized now -- drop its demand bit and
         * publish the frame in the same place as the PTE. */
        X64MmuChunk st;
        if (chunk_lookup(pid, vaddr, 0, &st) == 0
            && st.kind == X64_CHUNK_LEAF) {
            X64MmuBits *bits = bits_at(st.leaf_idx);
            if (bits != 0)
                bits_apply(bits, (u32)((vaddr >> X64_MMU_PAGE_SHIFT)
                                       & (X64_MMU_PT_ENTRIES - 1u)), *pte);
        }
    }
    g_stats.demand_pages++;
    return pte;
}

/* Materialize a whole kind-1 window: one contiguous run, one copy from the
 * module's window global.  That run is what the plain fast path addresses.
 * The PTEs are already there (seeded), so this only fills in the frames; a
 * failure part-way leaves a half-materialized window, which is still correct
 * (each page resolves on its own, and the run is not consecutive any more, so
 * plain_refresh keeps the plain path off). */
static int dem_run(u32 pid, u64 w)
{
    u64 base;
    u64 data;
    u8 *ptr;
    u32 npages;
    u32 run = 0;
    u64 i;

    if (w >= g_dgeo_n || g_dgeo[w].kind != 1)
        return -1;
    base = g_dgeo[w].base;
    data = g_dgeo[w].data;
    ptr = x64_mmu_win_ptr[w];
    if (data == 0 || ptr == 0)
        return -1;
    npages = (u32)((data + X64_MMU_PAGE_MASK) / X64_MMU_PAGE_SIZE);
    if (npages == 0 || npages > 0x7fffffffu)
        return -1;
    if (frame_alloc_run(npages, &run) != 0)
        return -1;
    for (i = 0; i < (u64)npages; i++) {
        u64 va = base + i * X64_MMU_PAGE_SIZE;
        u64 off = i * X64_MMU_PAGE_SIZE;
        u64 cnt = data > off ? data - off : 0;
        u32 *pte = walk_pte(pid, va, 0);
        if (pte == 0)
            return -1;
        if (cnt > X64_MMU_PAGE_SIZE)
            cnt = X64_MMU_PAGE_SIZE;
        if (cnt != 0)
            mmu_copy(frame_ptr(run + (u32)i), ptr + (x64_usize)off,
                     (x64_usize)cnt);
        *pte = (*pte & ~X64_PTE_DEMAND & ~(u32)X64_PTE_PFN_MASK)
             | ((run + (u32)i) << X64_PTE_PFN_SHIFT);
        {
            /* Item 5: same mirror as dem_page(), one page at a time. */
            u32 li = 0;
            if (walk_leaf(pid, va, 0, &li) != 0) {
                X64MmuBits *bits = bits_at(li);
                if (bits != 0)
                    bits_apply(bits, (u32)((va >> X64_MMU_PAGE_SHIFT)
                                           & (X64_MMU_PT_ENTRIES - 1u)), *pte);
            }
        }
    }
    g_stats.demand_pages += npages;
    plain_refresh(pid);
    return 0;
}

/* The first touch of a demand page: install its frame(s) and return the PTE
 * that now describes it, or 0. */
static u32 *dem_touch(u32 pid, u64 vaddr)
{
    u64 w = 0;
    if (dem_find(vaddr, &w) < 0)
        return 0;
    if (g_dgeo[w].kind == 1) {
        if (dem_run(pid, w) != 0)
            return 0;
        return walk_pte(pid, vaddr, 0);
    }
    return dem_page(pid, vaddr);
}

/* ------------------------------------------------------------------ */
/* Resolution                                                          */
/* ------------------------------------------------------------------ */

/* Resolve one page.  Returns 0 and fills the pfn/flags outputs on success; on
 * failure returns -1 and fills the fault record. */
static int mmu_resolve(u32 pid, u64 vaddr, int access, u32 *out_pfn,
                       u32 *out_flags, X64MmuFault *fault)
{
    u64 vpn = vaddr >> X64_MMU_PAGE_SHIFT;
    X64MmuTlbEntry *hit;
    u32 *pte = 0;
    u32 leaf_idx = 0;
    u32 flags;

    if (pid >= g_pid_cap)
        return mmu_fault_set(fault, X64_MMU_FAULT_UNMAPPED, pid, vaddr, 1,
                             access, 0);
    hit = tlb_lookup(pid, vpn);
    if (hit != 0 && tlb_permits(hit->flags, access)) {
        g_stats.tlb_hits++;
        /* A C-TLB hit still has to reach the inline probe: the fast array is
         * invalidated by every state change above, the C one by pid. */
        ftlb_fill(vaddr, hit->pfn, hit->flags);
        *out_pfn = hit->pfn;
        *out_flags = hit->flags;
        return 0;
    }

    g_stats.tlb_misses++;
    ftlb_note_miss();
    /* Level 2: a 2 MiB block translation.  Only usable when the access the
     * block describes is the access being made; otherwise the walk below is
     * the authority and produces the exact fault record. */
    if (g_btlb != 0) {
        X64MmuBlkEntry *b = btlb_lookup(pid, vaddr & ~(u64)X64_MMU_CHUNK_MASK);
        if (b != 0 && tlb_permits(b->flags, access)) {
            u32 pfn = b->pfn_base
                    + (u32)((vaddr >> X64_MMU_PAGE_SHIFT)
                            & (X64_MMU_PT_ENTRIES - 1u));
            if (pfn < g_frame_used) {
                g_stats.blk_hits++;
                tlb_fill(pid, vpn, pfn, b->flags);
                ftlb_fill(vaddr, pfn, b->flags);
                *out_pfn = pfn;
                *out_flags = b->flags;
                return 0;
            }
        }
    }
    /* Item 4: the chunk may be described by one huge entry instead of a leaf
     * table.  A write to a COW page of a huge chunk demotes the chunk to a leaf
     * table first and then falls through to the ordinary leaf path, which
     * copies exactly one 4 KiB page -- the siblings stay shared and read-only
     * exactly as 512 armed PTEs would have left them. */
    {
        X64MmuChunk st;
        u32 pfn;

        if (chunk_lookup(pid, vaddr, 0, &st) != 0
            || st.kind == X64_CHUNK_ABSENT) {
            g_stats.walks++;
            return mmu_fault_set(fault, X64_MMU_FAULT_UNMAPPED, pid, vaddr, 1,
                                 access, 0);
        }
        g_stats.walks++;
        while (st.kind == X64_CHUNK_HUGE) {
            u32 idx = (u32)((vaddr >> X64_MMU_PAGE_SHIFT)
                            & (X64_MMU_PT_ENTRIES - 1u));
            flags = st.huge & ~X64_PTE_HUGE;
            pfn = pte_pfn(flags) + idx;
            if (pfn >= g_frame_used)
                return mmu_fault_set(fault, X64_MMU_FAULT_UNMAPPED, pid, vaddr,
                                     1, access, st.huge);
            if (access == X64_MMU_ACCESS_WRITE) {
                if ((flags & X64_PTE_READ) == 0)
                    return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr,
                                         1, access, st.huge);
                if ((flags & X64_PTE_COW) != 0) {
                    /* Split on first write: demote the whole chunk, then let
                     * the leaf path copy this one page. */
                    if (chunk_demote(pid, &st) != 0)
                        return mmu_fault_set(fault, X64_MMU_FAULT_NOMEM, pid,
                                             vaddr, 1, access, st.huge);
                    break;
                }
                if ((flags & X64_PTE_WRITABLE) == 0)
                    return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr,
                                         1, access, st.huge);
            } else if (access == X64_MMU_ACCESS_READ) {
                if ((flags & X64_PTE_READ) == 0)
                    return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr,
                                         1, access, st.huge);
            } else if (access == X64_MMU_ACCESS_EXEC) {
                if ((flags & X64_PTE_EXEC) == 0)
                    return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr,
                                         1, access, st.huge);
            } else {
                return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                                     access, st.huge);
            }
            /* One entry, 512 uniform pages: publish the 2 MiB block
             * translation directly (no 512-PTE uniformity scan needed). */
            btlb_fill(pid, vaddr & ~(u64)X64_MMU_CHUNK_MASK, pte_pfn(flags),
                      flags);
            tlb_fill(pid, vpn, pfn, flags);
            ftlb_fill(vaddr, pfn, flags);
            *out_pfn = pfn;
            *out_flags = flags;
            return 0;
        }
        leaf_idx = st.leaf_idx;
        pte = leaf_pte(st.leaf_idx, vaddr);
        if (pte == 0 || (*pte & X64_PTE_PRESENT) == 0)
            return mmu_fault_set(fault, X64_MMU_FAULT_UNMAPPED, pid, vaddr, 1,
                                 access, pte != 0 ? *pte : 0);
        if ((*pte & X64_PTE_DEMAND) != 0) {
            /* Item 1: the page is mapped but has no frame yet -- one frame for
             * stack/heap/rt, the whole run for an image.  A page that is not a
             * demand page faults above, exactly as before, which is what keeps
             * the guard pages and a munmap()ped window page a trap.  A huge
             * chunk never carries the marker: only dem_seed() writes it and it
             * always writes leaf PTEs. */
            pte = dem_touch(pid, vaddr);
            if (pte == 0)
                return mmu_fault_set(fault, X64_MMU_FAULT_NOMEM, pid, vaddr, 1,
                                     access, 0);
        }
        flags = *pte;
    }

    if (access == X64_MMU_ACCESS_WRITE) {
        if ((flags & X64_PTE_READ) == 0)
            return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                                 access, flags);
        if ((flags & X64_PTE_COW) != 0) {
            if (cow_make_writable(pid, vaddr, pte, leaf_idx) != 0)
                return mmu_fault_set(fault, X64_MMU_FAULT_NOMEM, pid, vaddr, 1,
                                     access, *pte);
            /* Item 1: if this was the plain window's page, the window is no
             * longer uniform and no longer one run. */
            plain_note(pid, vaddr, X64_MMU_PAGE_SIZE);
            flags = *pte;
        } else if ((flags & X64_PTE_WRITABLE) == 0) {
            return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                                 access, flags);
        }
    } else if (access == X64_MMU_ACCESS_READ) {
        if ((flags & X64_PTE_READ) == 0)
            return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                                 access, flags);
    } else if (access == X64_MMU_ACCESS_EXEC) {
        if ((flags & X64_PTE_EXEC) == 0)
            return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                                 access, flags);
    } else {
        return mmu_fault_set(fault, X64_MMU_FAULT_PROT, pid, vaddr, 1,
                             access, flags);
    }

    /* A walk that just discovered a uniform chunk publishes the 2 MiB
     * translation, so the next page of the chunk is an inline L2 hit. */
    btlb_try_fill(pid, vaddr, leaf_idx, flags);
    tlb_fill(pid, vpn, pte_pfn(flags), flags);
    ftlb_fill(vaddr, pte_pfn(flags), flags);
    *out_pfn = pte_pfn(flags);
    *out_flags = flags;
    return 0;
}

/* Make the physical frames backing [vaddr, vaddr+size) consecutive so one
 * arena pointer can cover the whole access.  Called only for an access that
 * spans a page boundary; ordinary scalar accesses never get here. */
static u8 *mmu_compact_range(u32 pid, u64 vaddr, u64 size, int access,
                             X64MmuFault *fault)
{
    u64 first = vaddr & ~(u64)X64_MMU_PAGE_MASK;
    u32 npages = (u32)(((vaddr + size - 1) - first) / X64_MMU_PAGE_SIZE) + 1u;
    u32 pfns[64];
    u32 i;
    u32 run = 0;
    int contig = 1;

    if (npages > 64) {
        mmu_fault_set(fault, X64_MMU_FAULT_OOB, pid, vaddr, size, access, 0);
        return 0;
    }
    for (i = 0; i < npages; i++) {
        u32 pfn = 0;
        u32 flags = 0;
        if (mmu_resolve(pid, first + (u64)i * X64_MMU_PAGE_SIZE, access,
                        &pfn, &flags, fault) != 0)
            return 0;
        pfns[i] = pfn;
        if (i != 0 && g_frame_addr[pfn] != g_frame_addr[pfns[i - 1]]
                                       + X64_MMU_PAGE_SIZE)
            contig = 0;
    }
    if (!contig) {
        if (frame_alloc_run(npages, &run) != 0) {
            mmu_fault_set(fault, X64_MMU_FAULT_NOMEM, pid, vaddr, size,
                          access, 0);
            return 0;
        }
        /* Item 4: a page of a huge chunk has no PTE to rewrite, and its frames
         * are already consecutive, so a compaction that has to move pages
         * demotes any huge chunk it covers first.  (Demotion touches no frame,
         * so the copies below stay correct.) */
        for (i = 0; i < npages; i++) {
            X64MmuChunk st;
            if (chunk_lookup(pid, first + (u64)i * X64_MMU_PAGE_SIZE, 0,
                             &st) == 0 && st.kind == X64_CHUNK_HUGE)
                (void)chunk_demote(pid, &st);
        }
        for (i = 0; i < npages; i++) {
            mmu_copy(frame_ptr(run + i), frame_ptr(pfns[i]),
                     X64_MMU_PAGE_SIZE);
            frame_put(pfns[i]);
        }
        for (i = 0; i < npages; i++) {
            u32 *pte = walk_pte(pid, first + (u64)i * X64_MMU_PAGE_SIZE, 0);
            if (pte != 0) {
                u32 flags = *pte;
                *pte = (flags & ~X64_PTE_PFN_MASK)
                     | ((run + i) << X64_PTE_PFN_SHIFT);
            }
        }
        ftlb_inval_range(first, npages);
        tlb_flush_pid(pid);
        /* The pages moved: the pid's 2 MiB block translations describe frames
         * that are no longer backing those pages. */
        btlb_inval_pid(pid);
        g_stats.compactions++;
        /* Item 1: the window-0 run (if this pid had one) was rebuilt too, so
         * the plain base has to be taken from the PTEs again. */
        plain_refresh(pid);
    } else {
        run = pfns[0];
    }
    return frame_ptr(run) + (x64_usize)(vaddr & X64_MMU_PAGE_MASK);
}

/* Arena pointer for one guest access, or 0 with a fault record. */
static u8 *mmu_ptr(u32 pid, u64 vaddr, u64 size, int access, X64MmuFault *fault)
{
    u64 off;
    u32 pfn = 0;
    u32 flags = 0;
    mmu_fault_clear(fault);
    if (size == 0)
        return g_scratch;
    if (vaddr >= X64_MMU_VA_LIMIT || size > X64_MMU_VA_LIMIT - vaddr) {
        mmu_fault_set(fault, X64_MMU_FAULT_OOB, pid, vaddr, size, access, 0);
        return 0;
    }
    off = vaddr & X64_MMU_PAGE_MASK;
    if (off + size <= X64_MMU_PAGE_SIZE) {
        if (mmu_resolve(pid, vaddr, access, &pfn, &flags, fault) != 0)
            return 0;
        return frame_ptr(pfn) + (x64_usize)off;
    }
    return mmu_compact_range(pid, vaddr, size, access, fault);
}

static u32 effective_pid(u32 pid)
{
    return pid == X64_MMU_CURRENT_PID ? g_current_pid : pid;
}

/* ------------------------------------------------------------------ */
/* Chunked range engine                                                */
/* ------------------------------------------------------------------ */
/* map/unmap/mprotect used to walk the four levels once per 4 KiB page, twice
 * (a preflight pass and an apply pass).  The engine below walks once per 2 MiB
 * chunk and works inside the leaf table, and the 64 KiB summary lets both
 * passes skip 16 PTEs at a time when the block is already uniform.  The page
 * table itself stays 4 KiB granular: a request that does not cover a whole
 * block updates the PTEs it does cover and clears the block's summary. */

/* 1 when any page of the range has a present PTE, 0 when the whole range is
 * free.  Used by map's overlap check. */
static int mmu_range_any_present(u32 pid, u64 vaddr, u64 npages)
{
    u64 done = 0;
    /* Item 1 note: a demand page is a present PTE (X64_PTE_DEMAND), so this
     * test already sees it -- no extra check is needed here, and an overlapping
     * map is still rejected. */
    while (done < npages) {
        u64 va = vaddr + done * X64_MMU_PAGE_SIZE;
        u64 chunk = va & ~(u64)X64_MMU_CHUNK_MASK;
        X64MmuChunk st;
        u32 leaf_idx = 0;
        u32 *pt;
        u32 idx, n, i;
        X64MmuBits *bits;
        if (chunk_lookup(pid, va, 0, &st) != 0 || st.kind == X64_CHUNK_ABSENT) {
            /* No leaf table and no huge entry: nothing in this chunk is
             * mapped.  Skip to the next chunk. */
            done += (u64)(X64_MMU_PT_ENTRIES
                          - (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT));
            continue;
        }
        /* One huge entry covers all 512 pages of the chunk, so any page of the
         * requested slice is present. */
        if (st.kind == X64_CHUNK_HUGE)
            return 1;
        leaf_idx = st.leaf_idx;
        pt = pt_at(leaf_idx);
        if (pt == 0) {
            done += (u64)(X64_MMU_PT_ENTRIES
                          - (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT));
            continue;
        }
        idx = (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT);
        n = (u32)(npages - done);
        if (n > X64_MMU_PT_ENTRIES - idx)
            n = X64_MMU_PT_ENTRIES - idx;
        bits = bits_at(leaf_idx);
        /* Item 5: one 64-bit presence word answers for 64 pages, so the 2 MiB
         * overlap preflight is 8 word tests per chunk instead of 512 PTE loads
         * (or 32 summary bytes). */
        for (i = 0; i < n;) {
            u32 j = idx + i;
            if (bits != 0 && (j & 63u) == 0 && n - i >= 64) {
                if (bits->present[j >> 6] != 0)
                    return 1;
                i += 64;
                continue;
            }
            if ((pt[j] & X64_PTE_PRESENT) != 0)
                return 1;
            i++;
        }
        done += n;
    }
    return 0;
}

/* 0 when every page of the range is present, -1 otherwise.  This is the
 * preflight of unmap/mprotect: it must fail before any PTE is written, so the
 * operation stays atomic. */
static int mmu_range_all_present(u32 pid, u64 vaddr, u64 npages)
{
    u64 done = 0;
    while (done < npages) {
        u64 va = vaddr + done * X64_MMU_PAGE_SIZE;
        u64 chunk = va & ~(u64)X64_MMU_CHUNK_MASK;
        X64MmuChunk st;
        u32 leaf_idx = 0;
        u32 *pt;
        u32 idx, n, i;
        X64MmuBits *bits;
        u8 *blk;
        if (chunk_lookup(pid, va, 0, &st) != 0)
            return -1;
        idx = (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT);
        n = (u32)(npages - done);
        if (n > X64_MMU_PT_ENTRIES - idx)
            n = X64_MMU_PT_ENTRIES - idx;
        if (st.kind == X64_CHUNK_ABSENT)
            return -1;
        if (st.kind == X64_CHUNK_HUGE) {
            done += n;      /* one entry, 512 present pages */
            continue;
        }
        leaf_idx = st.leaf_idx;
        pt = pt_at(leaf_idx);
        if (pt == 0)
            return -1;
        bits = bits_at(leaf_idx);
        blk = blk_at(leaf_idx);
        /* Item 5: 8 presence words answer for 512 pages.  The 64 KiB summary
         * below is the fallback for a table without bitsets and the cheap test
         * for a partially covered block. */
        for (i = 0; i < n;) {
            u32 j = idx + i;
            if (bits != 0 && (j & 63u) == 0 && n - i >= 64) {
                g_stats.bits_skips++;
                if (bits->present[j >> 6] != ~0ull)
                    return -1;
                i += 64;
                continue;
            }
            if ((j % X64_MMU_BLK_PAGES) == 0 && n - i >= X64_MMU_BLK_PAGES
                && blk != 0 && blk[j / X64_MMU_BLK_PAGES] != 0) {
                i += X64_MMU_BLK_PAGES;
                continue;
            }
            if ((pt[j] & X64_PTE_PRESENT) == 0)
                return -1;
            i++;
        }
        done += n;
    }
    return 0;
}

/* Rewrite one present leaf PTE to `prot`, keeping the COW rule of the X2d
 * model: a page whose frame is shared becomes writable-through-COW instead of
 * plainly writable.  Returns 1 when the PTE ended up exactly at `prot` (no COW
 * armed), which is what a uniform block summary may claim. */
static u32 pte_apply_prot(u32 *pte, u32 prot)
{
    u32 flags = *pte;
    u32 pfn = pte_pfn(flags);
    u32 out = flags & (X64_PTE_PFN_MASK | X64_PTE_PRESENT | X64_PTE_DEMAND);
    u32 uniform = 1;

    if (prot & X64_MMU_PROT_READ)
        out |= X64_PTE_READ;
    if (prot & X64_MMU_PROT_EXEC)
        out |= X64_PTE_EXEC;
    if (prot & X64_MMU_PROT_WRITE) {
        out |= X64_PTE_READ;
        if ((flags & X64_PTE_DEMAND) != 0) {
            /* Item 1: no frame, so there is nothing to share and no COW to arm.
             * The new protection rides on the marker and applies to the frame
             * that the first touch allocates. */
            out |= X64_PTE_WRITABLE;
        } else if (pfn < g_frame_used && g_frame_ref[pfn] > 1) {
            out |= X64_PTE_COW;   /* shared: keep write through COW */
            uniform = 0;
        } else {
            out |= X64_PTE_WRITABLE;
        }
    }
    *pte = out;
    return uniform;
}

/* Second pass of unmap/mprotect: write the PTEs, publish block summaries, and
 * count what actually changed so an all-skipped call can leave both TLBs
 * alone.  Returns 0, or -1 when a huge chunk had to be demoted and the pool ran
 * out (the range is then partially applied; the caller still invalidates).
 *
 * A whole 2 MiB chunk is one entry, so a range op that covers it is one
 * compare and at most one store, and a range op that only *partly* covers it
 * demotes the chunk to a leaf table first: the entry cannot express two
 * protections over its 512 pages, and demoting is cheaper than refusing. */
static int mmu_range_apply(u32 pid, u64 vaddr, u64 npages, int op, u32 prot,
                           u64 *changed)
{
    u64 done = 0;
    while (done < npages) {
        u64 va = vaddr + done * X64_MMU_PAGE_SIZE;
        u64 chunk = va & ~(u64)X64_MMU_CHUNK_MASK;
        X64MmuChunk st;
        u32 leaf_idx = 0;
        u32 *pt;
        u32 idx, n, i;
        u8 *blk;
        X64MmuBits *bits;
        if (chunk_lookup(pid, va, 0, &st) != 0 || st.kind == X64_CHUNK_ABSENT) {
            done += (u64)(X64_MMU_PT_ENTRIES
                          - (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT));
            continue;
        }
        idx = (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT);
        n = (u32)(npages - done);
        if (n > X64_MMU_PT_ENTRIES - idx)
            n = X64_MMU_PT_ENTRIES - idx;
        if (st.kind == X64_CHUNK_HUGE) {
            if (idx == 0 && n == (u32)X64_MMU_PT_ENTRIES) {
                u32 e = st.huge;
                if (op == X64_MMU_OP_UNMAP) {
                    u32 k;
                    for (k = 0; k < (u32)X64_MMU_HUGE_PAGES; k++)
                        frame_put(pte_pfn(e) + k);
                    *st.slot = 0;
                    g_stats.huge_unmaps++;
                    *changed += X64_MMU_HUGE_PAGES;
                } else {
                    u32 tmp = e & ~X64_PTE_HUGE;
                    u32 nv;
                    (void)pte_apply_prot(&tmp, prot);
                    nv = tmp | X64_PTE_HUGE;
                    if (nv == e) {
                        /* Already exactly `prot`: one entry, nothing to do. */
                        g_stats.huge_skips++;
                    } else {
                        *st.slot = nv;
                        g_stats.huge_protects++;
                        *changed += X64_MMU_HUGE_PAGES;
                    }
                }
                walk_inval_pid(pid);
                done += n;
                continue;
            }
            if (chunk_demote(pid, &st) != 0)
                return -1;
            leaf_idx = st.leaf_idx;
            pt = pt_at(st.leaf_idx);
            if (pt == 0)
                return -1;
            blk = blk_at(st.leaf_idx);
        } else {
            leaf_idx = st.leaf_idx;
            pt = pt_at(leaf_idx);
            if (pt == 0) {
                done += (u64)(X64_MMU_PT_ENTRIES
                              - (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT));
                continue;
            }
            blk = blk_at(leaf_idx);
        }
        bits = bits_at(leaf_idx);
        for (i = 0; i < n;) {
            u32 j = idx + i;
            u32 b = j / X64_MMU_BLK_PAGES;
            u32 full = ((j % X64_MMU_BLK_PAGES) == 0
                        && n - i >= X64_MMU_BLK_PAGES);
            if (op == X64_MMU_OP_PROTECT && full && blk != 0
                && blk[b] == (u8)(prot + 1u)) {
                /* Every PTE of this 64 KiB block already has exactly `prot`:
                 * nothing to write and nothing to invalidate. */
                g_stats.blk_skipped++;
                i += X64_MMU_BLK_PAGES;
                continue;
            }
            if (op == X64_MMU_OP_UNMAP) {
                u32 k, last = full ? X64_MMU_BLK_PAGES : 1u;
                for (k = 0; k < last; k++) {
                    /* Item 1: a demand page has no frame to release. */
                    if ((pt[j + k] & X64_PTE_DEMAND) == 0)
                        frame_put(pte_pfn(pt[j + k]));
                    pt[j + k] = 0;
                }
                if (blk != 0)
                    blk[b] = 0;
                if (bits != 0)
                    bits_clear_pages(bits, j, last);
                (*changed) += last;
                i += last;
                continue;
            }
            if (full) {
                u32 k, uniform = 1;
                for (k = 0; k < X64_MMU_BLK_PAGES; k++)
                    if (pte_apply_prot(&pt[j + k], prot) == 0)
                        uniform = 0;
                if (blk != 0)
                    blk[b] = uniform ? (u8)(prot + 1u) : 0;
                if (uniform)
                    g_stats.blk_uniform++;
                if (bits != 0)
                    bits_note_block(bits, pt, j, uniform);
                (*changed) += X64_MMU_BLK_PAGES;
                i += X64_MMU_BLK_PAGES;
            } else {
                (void)pte_apply_prot(&pt[j], prot);
                if (blk != 0)
                    blk[b] = 0;
                if (bits != 0)
                    bits_apply(bits, j, pt[j]);
                (*changed)++;
                i++;
            }
        }
        done += n;
    }
    return 0;
}

/* unmap/mprotect over [vaddr, vaddr + npages * 4K): preflight, apply, and
 * invalidate only what changed.  Returns 0, or -1 when a page is unmapped (the
 * caller turns that into -ENOMEM / -EINVAL; nothing has been written) or when a
 * demotion could not allocate its leaf table (partially applied). */
static int mmu_range_op(u32 pid, u64 vaddr, u64 npages, int op, u32 prot)
{
    u64 changed = 0;
    /* Item 1 note: demand pages are present PTEs with the window's protection,
     * so both passes below handle them without a special case -- mprotect
     * rewrites the marker's protection and unmap drops the marker, and neither
     * allocates a frame. */
    int rc;

    if (mmu_range_all_present(pid, vaddr, npages) != 0)
        return -1;
    rc = mmu_range_apply(pid, vaddr, npages, op, prot, &changed);
    g_stats.range_ops++;
    /* Item 1: recompute the plain flag when the range can reach window 0 -- an
     * mprotect/unmap of the image is exactly what must retire the plain path,
     * and restoring the bootstrap protection brings it back. */
    plain_note(pid, vaddr, npages * (u64)X64_MMU_PAGE_SIZE);
    if (changed == 0)
        return rc;   /* idempotent: both TLBs still describe the same mapping */
    if (op == X64_MMU_OP_UNMAP)
        g_stats.unmaps += changed;
    else
        g_stats.mprotects += changed;
    /* Any PTE change invalidates the pid's 2 MiB block translations. */
    btlb_inval_pid(pid);
    ftlb_inval_range(vaddr, (u32)npages);
    tlb_flush_pid(pid);
    return rc;
}

/* ------------------------------------------------------------------ */
/* Bootstrap: map the standard x64lang windows for process 0           */
/* ------------------------------------------------------------------ */

static int mmu_map_backed_impl(u32 pid, u64 vaddr, u64 size, u32 prot,
                               const void *backing, u64 backing_len);

/* Item 3: one emitted window must be a power-of-two aligned span that holds
 * its mapped bytes and keeps at least one unmapped guard page at the top.
 * The lifter computes the geometry (src/x64/lift.c6 lf_mmu_win_size); this is
 * the runtime half of the contract, so a table that drifts from the bootstrap
 * rules fails here instead of mapping a window with no guard. */
static int mmu_win_span_ok(u64 base, u64 span, u64 data)
{
    u64 page = X64_MMU_PAGE_SIZE;
    u64 mapped;
    u64 at;

    if (span < page || (span & (span - 1)) != 0)
        return 0;                       /* span must be a power of two */
    if ((base & (page - 1)) != 0 || data == 0)
        return 0;                       /* base is page aligned, data non-empty */
    mapped = (data + page - 1) & ~(page - 1);
    if (mapped < data || base + mapped < base)
        return 0;                       /* page rounding wrapped */
    at = base & ~(span - 1);
    if (at > base || at + span < at)
        return 0;                       /* window base is below base */
    /* The mapped bytes plus one guard page must end at or before the window
     * end: that guard page is the one-byte-past-the-data trap. */
    if (at + span < base + mapped + page)
        return 0;
    return 1;
}

/* The lifter emits the window table in --soft-mmu mode.  Item 1: bootstrap only
 * *records* the windows -- nothing is allocated, zeroed or copied here.  The
 * first touch does that (dem_touch): stack/heap/rt page by page, an image as one
 * contiguous run (which is also what makes the plain fast path possible).  The
 * mmap window stays entirely sys_mmap's.  A hello process therefore starts with
 * 0 frames instead of 3092 / 12.66 MB. */
static int mmu_bootstrap(void)
{
    u64 count;
    u64 i;

    if (g_bootstrapped)
        return 0;
    g_bootstrapped = 1;
    if (&x64_mmu_win_count == 0 || &x64_mmu_win_base == 0
        || &x64_mmu_win_span == 0 || &x64_mmu_win_data == 0
        || &x64_mmu_win_kind == 0 || &x64_mmu_win_ptr == 0)
        return 0;
    count = x64_mmu_win_count;
    if (count > (u64)X64_MMU_WIN_MAX)
        return -1;
    for (i = 0; i < count; i++) {
        u64 base = x64_mmu_win_base[i];
        u64 span = x64_mmu_win_span[i];
        u64 data = x64_mmu_win_data[i];
        u64 kind = x64_mmu_win_kind[i];
        if (mmu_win_span_ok(base, span, data) == 0)
            return -1;
        if (kind == 3)
            continue;   /* the mmap window belongs to sys_mmap */
        if (kind != 1 && kind != 2)
            return -1;
    }
    /* pid_reserve() allocates the per-pid slots (the plain base). */
    if (pid_reserve(0) != 0)
        return -1;
    dem_geo_build();
    if (dem_seed(0) != 0)
        return -1;
    return 0;
}

static int ensure_bootstrap(u32 pid)
{
    if (pid == 0 && !g_bootstrapped) {
        if (mmu_bootstrap() != 0)
            return -1;
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/* Public API                                                          */
/* ------------------------------------------------------------------ */

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_reset) void x64_mmu_reset(void)
{
    /* Rewind the arena.  Everything the MMU owns lives in the bump region, so
     * dropping the pointer is the whole reset.  g_brk_hi is deliberately kept:
     * it is what tells mmu_alloc() that the space it is about to hand out again
     * still holds the previous run's tables and has to be cleared. */
    g_brk = 0;
#if !defined(__wasm__)
    g_brk = (u32)(x64_usize)(void *)g_native_pool;
    g_mem_end = (u32)X64_MMU_NATIVE_POOL;
#endif
    g_frame_addr = 0;
    g_frame_ref = 0;
    g_frame_cap = 0;
    g_frame_used = 0;
    g_free_stk = 0;
    g_free_top = 0;
    g_free_cap = 0;
    g_pt_chunks = 0;
    g_blk_chunks = 0;
    g_bits_chunks = 0;
    g_pt_nchunks = 0;
    g_pt_chunk_cap = 0;
    g_pt_used = 0;
    g_pid_tab = 0;
    g_pid_gen = 0;
    g_blk_gen = 0;
    g_walk = 0;
    /* Item 1: the demand bits and the plain base are per-pid state in the bump
     * region like everything else, so dropping the pointers is the whole reset;
     * the published mirror is re-zeroed so a recycled instance cannot take the
     * plain path before its first bootstrap. */
    g_plain = 0;
    g_dgeo_n = 0;
    x64_mmu_plain_frame = 0;
    x64_mmu_plain_hits = 0;
    g_pid_cap = 0;
    g_pid_live = 0;
    g_tlb = 0;
    g_tlb_sets = 0;
    g_tlb_clock = 0;
    g_tlb_evictions = 0;
    g_btlb = 0;
    g_btlb_sets = 0;
    g_btlb_clock = 0;
    g_current_pid = 0;
    x64_mmu_cur_pid = 0;
    x64_mmu_cur_gen = 0;
    x64_mmu_frame_tab = 0;
    x64_btlb_ihits = 0;
    mmu_zero(&g_stats, sizeof(g_stats));
    mmu_fault_clear(&g_fault);
    g_tlb_enabled = 1;
    g_bootstrapped = 0;
    g_huge_enabled = 1;
    g_ftlb_fills = 0;
    /* Start at epoch 0 and take one bump so the published field is never 0
     * (a zero tag must always read as "empty"), then clear every array: a
     * recycled instance must not inherit tags from the previous life. */
    g_ftlb_epoch = 0;
    x64_ftlb_etag = 0;
    g_ftlb_wepoch = 0;
    x64_ftlb_wetag = 0;
    ftlb_flush_all();
    btlb_inline_flush();
    mmu_zero(x64_ftlb_rtag, sizeof(x64_ftlb_rtag));
    mmu_zero(x64_ftlb_wtag, sizeof(x64_ftlb_wtag));
    mmu_zero(x64_ftlb_rent, sizeof(x64_ftlb_rent));
    mmu_zero(x64_ftlb_went, sizeof(x64_ftlb_went));
    /* The starting geometry of the C TLB is allocated eagerly so the first
     * guest access does not pay for it. */
    (void)tlb_grow();
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_init) void x64_mmu_init(void)
{
    x64_mmu_reset();
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_bootstrap) i64 x64_mmu_bootstrap(void)
{
    return (i64)mmu_bootstrap();
}

/* Item 3: the emitted window table, exposed so the host test asserts the
 * geometry instead of hard-coding it, and so sys_mmap can stop one guard page
 * before the end of the mmap window.  0 windows means this module has no table
 * (an older artifact or a hand-written one): every caller then keeps the
 * previous behaviour.  The reader itself lives next to the item-1 code above. */

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_window_count) i64 x64_mmu_window_count(void)
{
    return (i64)mmu_win_count();
}

/* Item 1: is pid's plain fast path armed?  1 when the whole window-0 run is
 * present, uniformly RWX and consecutive (which is what makes
 * `run + (addr - base)` correct), 0 when the checked page-table path is in
 * charge.  Exposed for the tests: the emitted probe reads the published mirror
 * `x64_mmu_plain_frame`. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_plain_state) i64 x64_mmu_plain_state(u32 pid)
{
    pid = effective_pid(pid);
    if (pid >= g_pid_cap || g_plain == 0 || g_plain[pid] == 0)
        return 0;
    return 1;
}

/* Item 1: the arena base of pid's plain-window run, 0 when the checked path is
 * in charge.  Same value the lifted probe reads for the current pid. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_plain_addr) i64 x64_mmu_plain_addr(u32 pid)
{
    pid = effective_pid(pid);
    if (pid >= g_pid_cap || g_plain == 0)
        return 0;
    return (i64)g_plain[pid];
}

/* out[0] = base, out[1] = span, out[2] = data bytes, out[3] = kind.
 * Returns 0, or -1 for an index outside the table. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_window_get)
i64 x64_mmu_window_get(i64 index, u64 *out)
{
    u64 n = mmu_win_count();
    if (out == 0 || index < 0 || (u64)index >= n)
        return -1;
    out[0] = x64_mmu_win_base[index];
    out[1] = x64_mmu_win_span[index];
    out[2] = x64_mmu_win_data[index];
    out[3] = (u64)x64_mmu_win_kind[index];
    return 0;
}

/* 0 when every window is a power-of-two span with a guard page inside it,
 * otherwise -(1 + index) of the first window that is not (so the host test can
 * name it).  The same rule mmu_bootstrap() enforces before it maps anything. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_window_check) i64 x64_mmu_window_check(void)
{
    u64 n = mmu_win_count();
    u64 i;
    for (i = 0; i < n; i++) {
        if (mmu_win_span_ok(x64_mmu_win_base[i], x64_mmu_win_span[i],
                            x64_mmu_win_data[i]) == 0)
            return -(i64)(i + 1);
    }
    return 0;
}

/* The usable byte count of the kind-3 (mmap) window, or 0 when the module has
 * no window table.  sys_mmap caps its bump allocator with it so the window's
 * top page stays an unmapped guard: an accounting overflow then faults instead
 * of aliasing the runtime window that starts exactly at MMAP_BASE+MMAP_SIZE. */
X64_MMU_ENTRY i64 x64_mmu_mmap_limit(void)
{
    u64 n = mmu_win_count();
    u64 i;
    for (i = 0; i < n; i++) {
        if (x64_mmu_win_kind[i] == 3)
            return (i64)x64_mmu_win_data[i];
    }
    return 0;
}

/* True when [vaddr, vaddr + size) touches the *data* range of an emitted
 * kind-1/2 window.  Those PTEs are dem_seed()'s: the bootstrap seeds them as
 * demand markers, materialises a kind-1 image as one run and lets a kind-2 page
 * resolve on first touch.  A host map there is therefore never a mapping of its
 * own -- it is either overwritten by the seed (the frame leaks and the guest
 * reads zeroes) or, for a 2 MiB request, installed as a huge chunk that the
 * seed then has to demote.  Both are silent layout conflicts, so x64_mmu_map()
 * refuses the range for the pid the bootstrap seeds (pid 0).  Kind 3 (the mmap
 * window) is deliberately not here: that window exists so sys_mmap can map into
 * it.
 *
 * The test is on the data range, exactly like dem_find(), and reads the emitted
 * table rather than the bootstrap's copy of it, so it also fires for a map that
 * runs *before* the bootstrap. */
static int mmu_range_hits_win(u64 vaddr, u64 size)
{
    u64 n = mmu_win_count();
    u64 i;
    for (i = 0; i < n; i++) {
        u64 base = x64_mmu_win_base[i];
        u64 data = x64_mmu_win_data[i];
        u64 kind = x64_mmu_win_kind[i];
        if (kind != 1 && kind != 2)
            continue;
        if (data == 0 || base >= X64_MMU_VA_LIMIT)
            continue;
        if (data > X64_MMU_VA_LIMIT - base)
            data = X64_MMU_VA_LIMIT - base;
        if (vaddr + size <= base || vaddr >= base + data)
            continue;
        return 1;
    }
    return 0;
}

static int mmu_map_backed_impl(u32 pid, u64 vaddr, u64 size, u32 prot,
                               const void *backing, u64 backing_len)
{
    u64 rounded;
    u32 run = 0;
    u64 npages;
    u64 done = 0;
    u32 pte_flags;

    if (pid >= (u32)X64_MMU_PID_MAX)
        return -1;
    if ((vaddr & X64_MMU_PAGE_MASK) != 0 || size == 0)
        return -1;
    if (vaddr >= X64_MMU_VA_LIMIT || size > X64_MMU_VA_LIMIT - vaddr)
        return -1;
    if ((prot & ~X64_MMU_PROT_MASK) != 0)
        return -1;
    rounded = (size + X64_MMU_PAGE_MASK) & ~(u64)X64_MMU_PAGE_MASK;
    if (rounded == 0 || rounded > X64_MMU_VA_LIMIT - vaddr)
        return -1;
    npages = rounded / X64_MMU_PAGE_SIZE;
    if (npages > 0x7fffffffull)
        return -1;

    /* A demand window owns its own PTEs (see mmu_range_hits_win): the
     * bootstrap seeds pid 0's, so a map there is either undone by dem_seed()
     * (the frame leaks, the guest reads zeroes) or -- for a whole 2 MiB
     * request -- installed as a huge chunk the seed cannot walk through.  Name
     * that conflict here instead of trapping at the next _start.  Another pid's
     * address space has no seeded windows: it either inherited pid 0's markers
     * (then the range is already present and the overlap check below answers
     * -1) or is unrelated, so its window rows stay mappable -- which is what
     * the item-1 per-pid plain test relies on. */
    if (pid == 0 && mmu_range_hits_win(vaddr, rounded))
        return X64_MMU_ERR_WINDOW;

    /* Reject an overlapping map before allocating anything. */
    if (mmu_range_any_present(pid, vaddr, npages))
        return -1;
    if (frame_alloc_run((u32)npages, &run) != 0)
        return -1;

    pte_flags = prot_to_pte(prot);
    g_stats.range_ops++;
    while (done < npages) {
        u64 va = vaddr + done * X64_MMU_PAGE_SIZE;
        u64 chunk = va & ~(u64)X64_MMU_CHUNK_MASK;
        X64MmuChunk st;
        u32 leaf_idx = 0;
        u32 *pt = 0;
        u32 idx, n, i;
        u8 *blk;
        X64MmuBits *bits;

        idx = (u32)((va - chunk) >> X64_MMU_PAGE_SHIFT);
        n = (u32)(npages - done);
        if (n > X64_MMU_PT_ENTRIES - idx)
            n = X64_MMU_PT_ENTRIES - idx;
        if (chunk_lookup(pid, va, X64_WALK_CREATE, &st) != 0)
            pt = 0;    /* allocation failed: same rollback as an absent table */
        else if (st.kind == X64_CHUNK_LEAF) {
            leaf_idx = st.leaf_idx;
            pt = pt_at(leaf_idx);
        } else if (st.kind == X64_CHUNK_HUGE) {
            /* The preflight saw no present page, so a huge entry here would be
             * an inconsistency; refuse instead of overwriting frames. */
            pt = 0;
        } else if (g_huge_enabled && idx == 0
                   && n == (u32)X64_MMU_PT_ENTRIES && st.slot != 0) {
            /* Item 4: a whole 2 MiB chunk of this request, aligned and (by
             * construction of frame_alloc_run) backed by 512 consecutive
             * frames, is one huge entry: no leaf table at all. */
            *st.slot = pte_flags | X64_PTE_HUGE
                     | ((run + (u32)done) << X64_PTE_PFN_SHIFT);
            walk_inval_pid(pid);
            g_stats.huge_chunks++;
            g_stats.huge_maps++;
            if (backing != 0 && backing_len != 0) {
                u64 off = done * X64_MMU_PAGE_SIZE;
                if (off < backing_len) {
                    u64 cnt = backing_len - off;
                    if (cnt > X64_MMU_CHUNK_SIZE)
                        cnt = X64_MMU_CHUNK_SIZE;
                    mmu_copy(frame_ptr(run + (u32)done),
                             (const u8 *)backing + (x64_usize)off,
                             (x64_usize)cnt);
                }
            }
            /* One entry, 512 uniform pages over consecutive frames: publish the
             * block translation now so the first touch of each page of the
             * chunk is an inline L2 hit. */
            btlb_fill(pid, chunk, run + (u32)done, pte_flags);
            done += n;
            continue;
        } else {
            if (chunk_lookup(pid, va, X64_WALK_CREATE | X64_WALK_LEAF,
                             &st) != 0 || st.kind != X64_CHUNK_LEAF)
                pt = 0;
            else {
                leaf_idx = st.leaf_idx;
                pt = pt_at(leaf_idx);
            }
        }
        if (pt == 0) {
            /* Pool or memory exhausted.  Leave the address space exactly as it
             * was: unmap what this call already installed, then return the
             * frames that never reached a PTE.  (Unmapping needs no
             * allocation, so it cannot fail for the same reason.) */
            u64 k;
            if (done != 0)
                (void)mmu_range_op(pid, vaddr, done, X64_MMU_OP_UNMAP, 0);
            for (k = done; k < npages; k++)
                frame_put(run + (u32)k);
            return -1;
        }
        blk = blk_at(leaf_idx);
        bits = bits_at(leaf_idx);
        for (i = 0; i < n;) {
            u32 j = idx + i;
            u32 b = j / X64_MMU_BLK_PAGES;
            u32 full = ((j % X64_MMU_BLK_PAGES) == 0
                        && n - i >= X64_MMU_BLK_PAGES);
            u32 k, last = full ? X64_MMU_BLK_PAGES : 1u;
            for (k = 0; k < last; k++) {
                u64 page = done + i + k;
                pt[j + k] = pte_flags
                          | ((run + (u32)page) << X64_PTE_PFN_SHIFT);
                if (backing != 0 && backing_len != 0) {
                    u64 off = page * X64_MMU_PAGE_SIZE;
                    if (off < backing_len) {
                        u64 cnt = backing_len - off;
                        if (cnt > X64_MMU_PAGE_SIZE)
                            cnt = X64_MMU_PAGE_SIZE;
                        mmu_copy(frame_ptr(run + (u32)page),
                                 (const u8 *)backing + (x64_usize)off,
                                 (x64_usize)cnt);
                    }
                }
            }
            /* A freshly mapped block is uniform by construction: every frame
             * is private (refcount 1) so nothing carries COW. */
            if (blk != 0)
                blk[b] = full ? (u8)(prot + 1u) : 0;
            if (bits != 0) {
                u64 mask = (last == X64_MMU_BLK_PAGES)
                         ? (0xffffull << (j & 63u)) : (1ull << (j & 63u));
                u32 w = j >> 6;
                bits->present[w] |= mask;
                if ((pte_flags & X64_PTE_WRITABLE) != 0)
                    bits->writable[w] |= mask;
                else
                    bits->writable[w] &= ~mask;
                bits->cow[w] &= ~mask;   /* a fresh mapping is private */
            }
            if (full)
                g_stats.blk_uniform++;
            /* A whole 2 MiB chunk mapped in one call is a single level-2
             * entry: 512 uniform PTEs over consecutive frames. */
            if (i == 0 && idx == 0 && n == (u32)X64_MMU_PT_ENTRIES)
                btlb_fill(pid, chunk, run + (u32)done, pte_flags);
            i += last;
        }
        done += n;
    }
    g_stats.maps += npages;
    ftlb_inval_range(vaddr, (u32)npages);
    tlb_flush_pid(pid);
    /* Item 1: a fresh mapping cannot overlap the plain window (an image page
     * counts as present whether or not it has a frame), so this normally does
     * nothing; it is here so a mapping that *does* reach the window -- a pid
     * that mapped its own image window, or a restored protection -- refreshes
     * the flag instead of relying on the caller. */
    plain_note(pid, vaddr, npages * (u64)X64_MMU_PAGE_SIZE);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_map)
i64 x64_mmu_map(u32 pid, u64 vaddr, u64 size, u32 prot)
{
    return (i64)mmu_map_backed_impl(pid, vaddr, size, prot, 0, 0);
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_map_backed)
i64 x64_mmu_map_backed(u32 pid, u64 vaddr, u64 size, u32 prot,
                       const void *backing, u64 backing_len)
{
    return (i64)mmu_map_backed_impl(pid, vaddr, size, prot, backing,
                                    backing_len);
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_unmap)
i64 x64_mmu_unmap(u32 pid, u64 vaddr, u64 size)
{
    u64 rounded;
    u64 npages;
    if (pid >= (u32)X64_MMU_PID_MAX)
        return -1;
    if ((vaddr & X64_MMU_PAGE_MASK) != 0 || size == 0)
        return -1;
    if (vaddr >= X64_MMU_VA_LIMIT || size > X64_MMU_VA_LIMIT - vaddr)
        return -1;
    rounded = (size + X64_MMU_PAGE_MASK) & ~(u64)X64_MMU_PAGE_MASK;
    npages = rounded / X64_MMU_PAGE_SIZE;
    return (i64)mmu_range_op(pid, vaddr, npages, X64_MMU_OP_UNMAP, 0);
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_protect)
i64 x64_mmu_protect(u32 pid, u64 vaddr, u64 size, u32 prot)
{
    u64 rounded;
    u64 npages;
    if (pid >= (u32)X64_MMU_PID_MAX)
        return -1;
    if ((vaddr & X64_MMU_PAGE_MASK) != 0 || size == 0)
        return -1;
    if (vaddr >= X64_MMU_VA_LIMIT || size > X64_MMU_VA_LIMIT - vaddr)
        return -1;
    if ((prot & ~X64_MMU_PROT_MASK) != 0)
        return -1;
    rounded = (size + X64_MMU_PAGE_MASK) & ~(u64)X64_MMU_PAGE_MASK;
    npages = rounded / X64_MMU_PAGE_SIZE;
    return (i64)mmu_range_op(pid, vaddr, npages, X64_MMU_OP_PROTECT, prot);
}

/* Copy one page-table subtree, updating frame refcounts and arming COW on
 * every writable leaf.  `level` is 3 at the PML4 root and 0 at leaf PTEs; both
 * tables are identified by pool index so a pool growth cannot dangle them. */
static int fork_copy_level(u32 src_idx, u32 dst_idx, int level)
{
    u32 *src = pt_at(src_idx);

    u32 *dst = pt_at(dst_idx);
    u32 i;
    /* Item 5: only the leaf level has permission bitsets. */
    X64MmuBits *sb = level == 0 ? bits_at(src_idx) : 0;
    X64MmuBits *db = level == 0 ? bits_at(dst_idx) : 0;
    if (src == 0 || dst == 0)
        return -1;
    for (i = 0; i < X64_MMU_PT_ENTRIES; i++) {
        u32 e = src[i];
        if ((e & X64_PTE_PRESENT) == 0) {
            /* Item 5: at a word start, one presence-word test skips all 64
             * absent pages instead of walking them one by one. */
            if (level == 0 && sb != 0 && (i & 63u) == 0
                && sb->present[i >> 6] == 0) {
                g_stats.bits_fork_skips += 4u;
                i += 63u;
            }
            continue;
        }
        /* Item 4: a huge chunk is forked as one entry.  Both sides keep the
         * huge entry; every one of its 512 frames gains one owner (the
         * refcounts have to stay exact -- they are what a later COW copy and
         * every unmap decide on), and a writable chunk is armed COW in both
         * tables exactly like a writable leaf.  A chunk that is already COW
         * (a second fork of a shared space) just gains the owner. */
        if (level == 1 && (e & X64_PTE_HUGE) != 0) {
            u32 shared = e;
            u32 pfn_base = pte_pfn(e);
            if ((e & X64_PTE_WRITABLE) != 0)
                shared = (e & ~X64_PTE_WRITABLE) | X64_PTE_COW;
            if (frame_ref_add_run(pfn_base, (u32)X64_MMU_HUGE_PAGES) != 0)
                return -1;
            if (shared != e)
                src[i] = shared;
            dst[i] = shared;
            g_stats.huge_forks++;
            continue;
        }
        if (level > 0) {
            u32 src_child_idx = pte_pfn(e) - 1u;
            u32 dst_child_idx;
            if (pt_at(src_child_idx) == 0)
                return -1;
            if (pt_alloc_index(&dst_child_idx) != 0)
                return -1;
            src = pt_at(src_idx);
            dst = pt_at(dst_idx);
            if (src == 0 || dst == 0)
                return -1;
            dst[i] = ((dst_child_idx + 1u) << X64_PTE_PFN_SHIFT)
                   | X64_PTE_PRESENT | X64_PTE_READ | X64_PTE_WRITABLE;
            if (fork_copy_level(src_child_idx, dst_child_idx, level - 1) != 0)
                return -1;
            if (level == 1) {
                /* Both tables are leaf tables now: the child inherits the
                 * parent's block summaries.  Any block that fork arms COW in
                 * has already been cleared by the leaf case below, in both
                 * tables. */
                u8 *sb = blk_at(src_child_idx);
                u8 *db = blk_at(dst_child_idx);
                if (sb != 0 && db != 0)
                    mmu_copy(db, sb, X64_MMU_BLK_COUNT);
            }
        } else if (sb != 0) {
            /* Item 5: the leaf fork works one 64-page word at a time.  The
             * refcount bumps and the PTE stores stay per page (the count must be
             * exact -- unmap decrements it -- and every PTE differs in its
             * frame), but the bitmap and 64 KiB summary updates are word-wide,
             * which is what takes the per-page bookkeeping out of the loop.
             *
             * The word is taken from its *base*, not from `i`: the loop skips
             * absent pages one by one, so `i` can point into the middle of a
             * word (a window's data starts 64 KiB into the 2 MiB chunk, so its
             * first word has 16 absent pages and 48 markers).  Processing the
             * whole word from `wb` and advancing to `wb + 63` keeps every page
             * on this path -- there is no per-page fallback below to get wrong,
             * and a word is visited exactly once.
             *
             * Four cases per word:
             *   - nothing present: one test and a 256-byte skip;
             *   - a whole word of demand markers (item 1): the 64 PTEs go over
             *     as they are, with no frame to count and no COW to arm -- the
             *     shape an untouched window has, i.e. the fixed cost of every
             *     fork of a fresh process;
             *   - fully present and nothing writable: the 64 PTEs are already
             *     exactly what the child needs, so one 256-byte copy plus the
             *     bumps, with no COW arming;
             *   - otherwise: per-page PTE work, then one word update. */
            {
                u32 wb = i & ~63u;
                u32 w = i >> 6;
                u64 pres = sb->present[w];
                u64 wr = sb->writable[w];
                u64 cw = sb->cow[w];
                u64 dm = sb->demand[w];
                u32 k;
                if (pres == 0) {
                    /* Unreachable from here (src[i] is present), but a word
                     * with nothing present costs one test if it ever is. */
                    g_stats.bits_fork_skips += 4u;   /* four 64 KiB blocks */
                    i = wb + 63u;
                    continue;
                }
                if (dm == ~0ull && pres == ~0ull && wr == ~0ull && cw == 0) {
                    /* Item 1 x item 5: a whole word of demand markers.  There
                     * is no frame to count, nothing to arm and nothing to
                     * copy: the 64 PTEs go over as they are and the four
                     * bitmap words describe them. */
                    mmu_copy(&dst[wb], &src[wb], 64u * sizeof(u32));
                    db->present[w] = pres;
                    db->writable[w] = wr;
                    db->cow[w] = cw;
                    db->demand[w] = dm;
                    g_stats.bits_fork_skips += 4u;
                    i = wb + 63u;
                    continue;
                }
                if (wr == 0 && pres == ~0ull && dm == 0) {
                    mmu_copy(&dst[wb], &src[wb], 64u * sizeof(u32));
                    for (k = 0; k < 64u; k++) {
                        u32 pfn0 = pte_pfn(src[wb + k]);
                        if (pfn0 >= g_frame_used)
                            return -1;
                        g_frame_ref[pfn0]++;
                    }
                    db->present[w] = pres;
                    db->writable[w] = 0;
                    db->cow[w] = cw;
                    db->demand[w] = dm;
                    g_stats.bits_fork_skips += 4u;
                    i = wb + 63u;
                    continue;
                }
                for (k = 0; k < 64u; k++) {
                    u32 j = wb + k;
                    u32 e2 = src[j];
                    u32 pfn0;
                    if ((e2 & X64_PTE_PRESENT) == 0)
                        continue;
                    if ((e2 & X64_PTE_DEMAND) != 0) {
                        /* Item 1: a marker has no frame -- there is no
                         * refcount to raise and no COW to arm, and both
                         * address spaces materialize it independently.  Its
                         * bitmap bits are published with the word below. */
                        dst[j] = e2;
                        continue;
                    }
                    pfn0 = pte_pfn(e2);
                    if (pfn0 >= g_frame_used)
                        return -1;
                    g_frame_ref[pfn0]++;
                    if ((e2 & X64_PTE_WRITABLE) != 0) {
                        u32 sh = (e2 & ~X64_PTE_WRITABLE) | X64_PTE_COW;
                        src[j] = sh;
                        dst[j] = sh;
                    } else {
                        dst[j] = e2;
                    }
                }
                /* Every *materialized* writable page of the word is COW in both
                 * tables now, and the four 64 KiB summaries the word spans stop
                 * being uniform: one store each instead of two per page.  A
                 * marker keeps its writable bit and stays out of the COW set,
                 * which is what `& dm` / `& ~dm` express. */
                db->present[w] = pres;
                db->writable[w] = wr & dm;
                db->cow[w] = (cw | wr) & ~dm;
                db->demand[w] = dm;
                sb->present[w] = pres;
                sb->writable[w] = wr & dm;
                sb->cow[w] = (cw | wr) & ~dm;
                sb->demand[w] = dm;
                if ((wr & ~dm) != 0) {
                    u8 *bs = blk_at(src_idx);
                    u8 *bd = blk_at(dst_idx);
                    if (bs != 0)
                        *(u32 *)(void *)&bs[w * 4u] = 0;
                    if (bd != 0)
                        *(u32 *)(void *)&bd[w * 4u] = 0;
                }
                i = wb + 63u;
                continue;
            }
        } else if ((e & X64_PTE_DEMAND) != 0) {
            /* Item 1: a queued demand page is inherited as a marker.  It has no
             * frame, so there is no refcount to raise and no COW to arm, and
             * both address spaces materialize it independently on first touch.
             * Only a table without bitsets reaches this branch -- the bitset
             * word logic above handles (and publishes) markers itself, one word
             * at a time, which is what keeps a fresh fork from walking 3092
             * marker pages. */
            dst[i] = e;
        } else {
            /* No bitsets (a table that predates them): the original form. */
            u32 pfn = pte_pfn(e);
            if (pfn >= g_frame_used)
                return -1;
            g_frame_ref[pfn]++;
            if ((e & X64_PTE_WRITABLE) != 0) {
                u32 shared = (e & ~X64_PTE_WRITABLE) | X64_PTE_COW;
                src[i] = shared;
                dst[i] = shared;
                blk_mixed(src_idx, i);
                blk_mixed(dst_idx, i);
            } else {
                dst[i] = e;
            }
        }
    }
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_fork)
i64 x64_mmu_fork(u32 parent, u32 child)
{
    u32 child_idx;
    u32 src_idx;
    if (parent >= (u32)X64_MMU_PID_MAX || child >= (u32)X64_MMU_PID_MAX
        || parent == child)
        return -1;
    if (parent >= g_pid_cap || g_pid_tab[parent] == 0)
        return -1;
    if (child >= g_pid_cap && pid_reserve(child) != 0)
        return -1;
    if (g_pid_tab[child] != 0)
        return -1;  /* the target address space must be empty */
    src_idx = g_pid_tab[parent] - 1u;
    if (pt_at(src_idx) == 0)
        return -1;
    /* Item 1: nothing to copy for the demand windows -- a queued page is a
     * marker PTE, and fork_copy_level carries it over like any other leaf. */
    if (pt_alloc_index(&child_idx) != 0)
        return -1;
    g_pid_tab[child] = child_idx + 1u;
    g_pid_live++;
    if (fork_copy_level(src_idx, child_idx, 3) != 0) {
        g_pid_tab[child] = 0;
        g_pid_live--;
        return -1;
    }
    g_stats.forks++;
    /* Both address spaces changed: retire the pid-scoped caches.  The walk
     * cache survives (pool tables are never freed). */
    tlb_flush_pid(parent);
    tlb_flush_pid(child);
    btlb_inval_pid(parent);
    btlb_inval_pid(child);
    /* Every writable leaf of both address spaces just became COW, so no
     * published write entry is true any more.  The read entries still name the
     * same frames with the same read permission, so only the write tags are
     * dropped -- see ftlb_inval_writes.  (The fixed cost of a fork is measured
     * at ~16 us for a one-page space, of which this half-memset is ~3 us; the
     * rest of the 79 us 32 MiB number is the page-table walk.) */
    ftlb_inval_writes();
    /* Item 1: every writable leaf is COW in both address spaces now, so neither
     * pid's plain window is uniform any more.  Recomputing (rather than just
     * clearing) is what makes a stale plain write impossible: a write through
     * the plain path would land in the shared frame. */
    plain_refresh(parent);
    plain_refresh(child);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_context_switch)
i64 x64_mmu_context_switch(u32 pid)
{
    if (pid >= (u32)X64_MMU_PID_MAX || pid == X64_MMU_CURRENT_PID)
        return -1;
    if (pid >= g_pid_cap && pid_reserve(pid) != 0)
        return -1;
    g_current_pid = pid;
    g_stats.switches++;
    /* The inline 4 KiB arrays are tagged by vpn only (a tag compare with no
     * pid keeps the hit path to one load and one icmp), so the address space
     * change is what makes them stale.  A switch is a handful of calls per
     * run, and the 16 KiB tag clear is far cheaper than a per-access pid
     * compare; see the "Why the inline arrays are flushed, not ASID-tagged"
     * note above.  The inline *block* arrays are ASID-tagged (chunk+pid) and
     * generation-checked, so they survive the switch; update the mirrors the
     * emitted probe compares against. */
    x64_mmu_cur_pid = (u64)pid;
    x64_mmu_cur_gen = (u64)g_blk_gen[pid];
    ftlb_flush_all();
    /* Item 1: the plain mirror names the running pid's window run, so a switch
     * republishes it (0 for a pid that is on the checked path). */
    plain_publish(pid);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_current_pid)
i64 x64_mmu_current_pid(void)
{
    return (i64)g_current_pid;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_translate)
i64 x64_mmu_translate(u32 pid, u64 vaddr, u32 *pfn_out, u32 *prot_out)
{
    X64MmuChunk st;
    u32 *pte;
    pid = effective_pid(pid);
    if (vaddr >= X64_MMU_VA_LIMIT)
        return -1;
    if (chunk_lookup(pid, vaddr, 0, &st) != 0 || st.kind == X64_CHUNK_ABSENT)
        return -1;
    if (st.kind == X64_CHUNK_HUGE) {
        u32 e = st.huge & ~X64_PTE_HUGE;
        u32 idx = (u32)((vaddr >> X64_MMU_PAGE_SHIFT)
                        & (X64_MMU_PT_ENTRIES - 1u));
        u32 pfn = pte_pfn(e) + idx;
        if (pfn >= g_frame_used)
            return -1;
        if (pfn_out != 0)
            *pfn_out = pfn;
        if (prot_out != 0)
            *prot_out = pte_to_prot(e);
        return 0;
    }
    pte = leaf_pte(st.leaf_idx, vaddr);
    /* Item 1: a demand page is mapped but has no frame, so it has no
     * translation to report until the first touch. */
    if (pte == 0 || (*pte & X64_PTE_PRESENT) == 0
        || (*pte & X64_PTE_DEMAND) != 0)
        return -1;
    if (pfn_out != 0)
        *pfn_out = pte_pfn(*pte);
    if (prot_out != 0)
        *prot_out = pte_to_prot(*pte);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_frame_refcount)
i64 x64_mmu_frame_refcount(u32 pfn)
{
    if (pfn >= g_frame_used)
        return -1;
    return (i64)g_frame_ref[pfn];
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_frame_addr)
i64 x64_mmu_frame_addr(u32 pfn)
{
    if (pfn >= g_frame_used)
        return -1;
    return (i64)g_frame_addr[pfn];
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_tlb_lookup)
i64 x64_mmu_tlb_lookup(u32 pid, u64 vaddr, u32 *pfn_out)
{
    X64MmuTlbEntry *e;
    pid = effective_pid(pid);
    e = tlb_lookup(pid, vaddr >> X64_MMU_PAGE_SHIFT);
    if (e == 0)
        return 0;
    if (pfn_out != 0)
        *pfn_out = e->pfn;
    return 1;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_set_tlb_enabled)
void x64_mmu_set_tlb_enabled(i64 enabled)
{
    g_tlb_enabled = enabled != 0;
    tlb_flush_all();
    /* The inline arrays follow the same switch: with the TLB off nothing fills
     * them, so the emitted probe always falls through to the page walk. */
    ftlb_flush_all();
}

/* Item 4: turn huge-chunk mapping on (default) or off.  Only map() consults
 * it; an entry that is already installed stays huge until it is split.  The
 * test API uses it to run the same range operations over the page-granular
 * engine, which is both the pre-item-4 behaviour and the differential check
 * for the huge path. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_set_huge_enabled)
void x64_mmu_set_huge_enabled(i64 enabled)
{
    g_huge_enabled = enabled != 0;
}

/* ---- item 5: bitset / PTE cross-check ------------------------------ */

/* Compare both accelerators of one leaf table with the PTEs they summarize.
 * The bitsets must be *exact*: a wrong present bit would let unmap pass its
 * preflight and frame_put a frame it never mapped, and a wrong writable bit
 * would grant or deny a write.  The 64 KiB summary is allowed to be
 * conservative (0 = "look at the PTEs") but must never claim a block it does
 * not describe.  Returns the number of disagreements. */
static u32 verify_leaf(u32 leaf_idx)
{
    u32 *pt = pt_at(leaf_idx);
    X64MmuBits *bs = bits_at(leaf_idx);
    u8 *blk = blk_at(leaf_idx);
    u32 bad = 0;
    u32 i;

    if (pt == 0)
        return 0;
    for (i = 0; i < (u32)X64_MMU_PT_ENTRIES; i++) {
        u32 e = pt[i];
        if (bs == 0)
            break;
        {
            u64 bit = 1ull << (i & 63u);
            u32 w = i >> 6;
            u32 want_p = (e & X64_PTE_PRESENT) != 0;
            u32 want_w = (e & X64_PTE_WRITABLE) != 0;
            u32 want_c = (e & X64_PTE_COW) != 0;
            u32 want_d = (e & X64_PTE_DEMAND) != 0;
            if (((bs->present[w] & bit) != 0) != (want_p != 0))
                bad++;
            if (((bs->writable[w] & bit) != 0) != (want_w != 0))
                bad++;
            if (((bs->cow[w] & bit) != 0) != (want_c != 0))
                bad++;
            if (((bs->demand[w] & bit) != 0) != (want_d != 0))
                bad++;
        }
    }
    for (i = 0; i < (u32)X64_MMU_BLK_COUNT; i++) {
        u32 k;
        u32 first;
        u32 ok = 1;
        u32 want;
        if (blk == 0 || blk[i] == 0)
            continue;
        first = pt[i * X64_MMU_BLK_PAGES];
        if ((first & X64_PTE_PRESENT) == 0 || (first & X64_PTE_COW) != 0) {
            bad++;
            continue;
        }
        for (k = 1; k < (u32)X64_MMU_BLK_PAGES; k++) {
            u32 e = pt[i * X64_MMU_BLK_PAGES + k];
            /* X64_PTE_DEMAND is item 1 metadata, not a permission: a block
             * that mixes markers with materialized pages still has exactly one
             * protection, which is all the summary claims. */
            if ((e & ~X64_PTE_PFN_MASK & ~(u32)X64_PTE_DEMAND)
                != (first & ~X64_PTE_PFN_MASK & ~(u32)X64_PTE_DEMAND)) {
                ok = 0;
                break;
            }
        }
        want = (u32)pte_to_prot(first) + 1u;
        if (ok == 0 || (u32)blk[i] != want)
            bad++;
    }
    return bad;
}

/* 0 when both accelerator views of every leaf table of `pid` agree with its
 * PTEs, else the number of disagreements.  The tests call this after every
 * mutating operation (map, protect, unmap, fork, COW, split). */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_bits_agree)
i64 x64_mmu_bits_agree(u32 pid)
{
    u32 *root;
    u32 *pdpt;
    u32 *pd;
    u32 a, b, c;
    u32 bad = 0;

    pid = effective_pid(pid);
    if (pid >= g_pid_cap || g_pid_tab[pid] == 0)
        return 0;
    root = pt_at(g_pid_tab[pid] - 1u);
    if (root == 0)
        return 0;
    for (a = 0; a < (u32)X64_MMU_PT_ENTRIES; a++) {
        if ((root[a] & X64_PTE_PRESENT) == 0)
            continue;
        pdpt = pt_at(pte_pfn(root[a]) - 1u);
        if (pdpt == 0) {
            bad++;
            continue;
        }
        for (b = 0; b < (u32)X64_MMU_PT_ENTRIES; b++) {
            if ((pdpt[b] & X64_PTE_PRESENT) == 0)
                continue;
            pd = pt_at(pte_pfn(pdpt[b]) - 1u);
            if (pd == 0) {
                bad++;
                continue;
            }
            for (c = 0; c < (u32)X64_MMU_PT_ENTRIES; c++) {
                u32 e = pd[c];
                if ((e & X64_PTE_PRESENT) == 0 || (e & X64_PTE_HUGE) != 0)
                    continue;
                bad += verify_leaf(pte_pfn(e) - 1u);
            }
        }
    }
    return (i64)bad;
}

/* What the 2 MiB chunk that owns `vaddr` is: 0 absent, 1 a leaf table with 512
 * PTEs, 2 one huge entry.  Test/diagnostic API. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_chunk_kind)
i64 x64_mmu_chunk_kind(u32 pid, u64 vaddr)
{
    X64MmuChunk st;
    pid = effective_pid(pid);
    if (chunk_lookup(pid, vaddr, 0, &st) != 0)
        return -1;
    return (i64)st.kind;
}

/* API-level load/store/fetch: values are copied into caller-owned buffers and
 * no arena pointer is ever returned.  Returns 0 or -1 with the fault record
 * behind x64_mmu_fault_ptr(). */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_load)
i64 x64_mmu_load(u32 pid, u64 vaddr, void *dst, u64 size, i64 access)
{
    u8 *p;
    pid = effective_pid(pid);
    g_stats.accesses++;
    g_stats.loads++;
    if (size != 0 && dst == 0)
        return mmu_fault_set(&g_fault, X64_MMU_FAULT_OOB, pid, vaddr, size,
                             access, 0);
    p = mmu_ptr(pid, vaddr, size, (int)access, &g_fault);
    if (p == 0 && size != 0)
        return -1;
    if (size != 0)
        mmu_copy(dst, p, (x64_usize)size);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_store)
i64 x64_mmu_store(u32 pid, u64 vaddr, const void *src, u64 size, i64 access)
{
    u8 *p;
    pid = effective_pid(pid);
    g_stats.accesses++;
    g_stats.stores++;
    if (size != 0 && src == 0)
        return mmu_fault_set(&g_fault, X64_MMU_FAULT_OOB, pid, vaddr, size,
                             access, 0);
    p = mmu_ptr(pid, vaddr, size, (int)access, &g_fault);
    if (p == 0 && size != 0)
        return -1;
    if (size != 0)
        mmu_copy(p, src, (x64_usize)size);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_fetch)
i64 x64_mmu_fetch(u32 pid, u64 vaddr, void *dst, u64 size)
{
    u8 *p;
    pid = effective_pid(pid);
    g_stats.accesses++;
    g_stats.fetches++;
    if (size != 0 && dst == 0)
        return mmu_fault_set(&g_fault, X64_MMU_FAULT_OOB, pid, vaddr, size,
                             X64_MMU_ACCESS_EXEC, 0);
    p = mmu_ptr(pid, vaddr, size, X64_MMU_ACCESS_EXEC, &g_fault);
    if (p == 0 && size != 0)
        return -1;
    if (size != 0)
        mmu_copy(dst, p, (x64_usize)size);
    return 0;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_peek)
i64 x64_mmu_peek(u32 pid, u64 vaddr, u64 size)
{
    u64 v = 0;
    if (size == 0 || size > 8)
        return 0;
    if (x64_mmu_load(pid, vaddr, &v, size, X64_MMU_ACCESS_READ) != 0)
        return 0;
    return (i64)v;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_poke)
i64 x64_mmu_poke(u32 pid, u64 vaddr, u64 size, u64 value)
{
    if (size == 0 || size > 8)
        return -1;
    return x64_mmu_store(pid, vaddr, &value, size, X64_MMU_ACCESS_WRITE);
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_fault_ptr)
i64 x64_mmu_fault_ptr(void)
{
    return (i64)(x64_usize)(void *)&g_fault;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_scratch_ptr)
i64 x64_mmu_scratch_ptr(void)
{
    return (i64)(x64_usize)(void *)g_scratch;
}

/* X4d: reserve a block of linear memory through the MMU's own bump allocator
 * so process-private host buffers (the Asyncify stacks) can never overlap the
 * frame arena or page tables. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_reserve)
i64 x64_mmu_reserve(i64 bytes)
{
    if (bytes <= 0 || (u64)bytes > 0xfffffff0u)
        return 0;
    return (i64)(x64_usize)mmu_alloc((u32)bytes);
}

/* Bytes of linear memory handed out by the MMU bump allocator. The adapter
 * samples this around a fork to report the exact page-table cost. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_bytes_used)
i64 x64_mmu_bytes_used(void)
{
    mmu_brk_init();
    return (i64)g_brk;
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_stat)
i64 x64_mmu_stat(i64 index)
{
    switch (index) {
    case 0: return (i64)g_stats.accesses;
    case 1: return (i64)g_stats.loads;
    case 2: return (i64)g_stats.stores;
    case 3: return (i64)g_stats.fetches;
    case 4: return (i64)g_stats.tlb_hits;
    case 5: return (i64)g_stats.tlb_misses;
    case 6: return (i64)g_stats.walks;
    case 7: return (i64)g_stats.cow_copies;
    case 8: return (i64)g_stats.prot_faults;
    case 9: return (i64)g_stats.unmapped_faults;
    case 10: return (i64)g_stats.oob_faults;
    case 11: return (i64)g_stats.nomem_faults;
    case 12: return (i64)g_stats.maps;
    case 13: return (i64)g_stats.unmaps;
    case 14: return (i64)g_stats.mprotects;
    case 15: return (i64)g_stats.forks;
    case 16: return (i64)g_stats.switches;
    case 17: return (i64)g_stats.compactions;
    case 18: return (i64)g_ftlb_fills;
    case 19: return (i64)g_stats.blk_skipped;
    case 20: return (i64)g_stats.blk_uniform;
    case 21: return (i64)g_stats.range_ops;
    case 22: return (i64)g_tlb_sets;          /* C TLB sets (grows) */
    case 23: return (i64)g_frame_used;        /* frames handed out */
    case 24: return (i64)g_pid_live;          /* processes with a table */
    case 25: return (i64)g_pt_used;           /* pool tables in use */
    case 26: return (i64)g_stats.tlb_grows;
    case 27: return (i64)g_ftlb_refill;       /* 0: inline refills disabled */
    case 28: return (i64)g_frame_cap;
    case 29: return (i64)g_stats.frame_allocs;
    case 30: return (i64)g_stats.blk_hits;    /* level-2 2 MiB block hits */
    case 31: return (i64)g_stats.walk_hits;   /* page-walk cache hits */
    case 32: return (i64)x64_btlb_ihits;      /* inline L2 block TLB hits */
    case 33: return (i64)g_ftlb_epoch;        /* L1 flush epoch (O(1) flush) */
    case 34: return (i64)(x64_ftlb_etag >> X64_MMU_FTLB_EPOCH_SHIFT);
    case 35: return (i64)(x64_ftlb_wetag >> X64_MMU_FTLB_EPOCH_SHIFT);
    case 36: return (i64)g_stats.huge_chunks;   /* huge entries installed */
    case 37: return (i64)g_stats.huge_maps;     /* chunks mapped as huge */
    case 38: return (i64)g_stats.huge_protects; /* chunk-level mprotects */
    case 39: return (i64)g_stats.huge_unmaps;   /* chunk-level unmaps */
    case 40: return (i64)g_stats.huge_forks;    /* chunks forked as one entry */
    case 41: return (i64)g_stats.huge_splits;   /* huge -> leaf demotions */
    case 42: return (i64)g_stats.huge_skips;    /* idempotent chunk mprotects */
    case 43: return (i64)g_stats.bits_skips;    /* 64-page presence-word tests */
    case 44: return (i64)g_stats.bits_fork_skips; /* 64 KiB blocks fork skipped */
    /* Item 1's diagnostics: 45-48, renumbered past item 4/5's 36-44. */
    case 45: return (i64)x64_mmu_plain_hits;  /* item 1: plain path taken */
    case 46: return (i64)((g_current_pid < g_pid_cap && g_plain != 0)
                          ? (g_plain[g_current_pid] != 0) : 0);
    case 47: return (i64)g_stats.demand_pages;/* item 1: first-touch frames */
    case 48: return (i64)g_stats.plain_on;    /* item 1: plain publications */
    /* Item 2 x boundary suite: the inline L1 geometry, so the ported state
     * identification does not have to hard-code a set count (tests/mmu_host.mjs
     * locates the tag/entry arrays by their stride, which *is* SETS * 8). */
    case 49: return (i64)X64_MMU_FTLB_SETS;
    case 50: return (i64)X64_MMU_FTLB_EPOCH_SHIFT;
    default: return 0;
    }
}

X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_stats_reset)
void x64_mmu_stats_reset(void)
{
    mmu_zero(&g_stats, sizeof(g_stats));
    x64_btlb_ihits = 0;
    /* Item 1: the plain-path counter is a diagnostic like the inline block-TLB
     * one, so it is reset with them. */
    x64_mmu_plain_hits = 0;
}

/* ------------------------------------------------------------------ */
/* IR-facing helpers (called by the emitted @x64_addr family)          */
/* ------------------------------------------------------------------ */

static void mmu_trap(i64 type, u64 vaddr, u64 width, int access)
{
    if (type == X64_MMU_FAULT_PROT)
        __x64_prot_fault((i64)vaddr, (i64)width,
                         access == X64_MMU_ACCESS_WRITE ? 1 : 0);
    else
        __x64_bad_addr((i64)vaddr, (i64)width);
    __builtin_unreachable();
}

/* ptr @x64_addr(i64 %addr, i64 %width): a read-capable arena pointer. */
X64_MMU_ENTRY void *x64_mmu_read(u64 vaddr, u64 width)
{
    u8 *p;
    u32 pid = g_current_pid;
    ensure_bootstrap(pid);
    p = mmu_ptr(pid, vaddr, width, X64_MMU_ACCESS_READ, &g_fault);
    if (p == 0)
        mmu_trap(g_fault.type, vaddr, width, X64_MMU_ACCESS_READ);
    return p;
}

/* ptr @x64_store_addr(ptr %st, i64 %addr, i64 %width): a writable arena
 * pointer; performs COW before the lowered store reaches memory. */
X64_MMU_ENTRY void *x64_mmu_write(u64 vaddr, u64 width)
{
    u8 *p;
    u32 pid = g_current_pid;
    ensure_bootstrap(pid);
    p = mmu_ptr(pid, vaddr, width, X64_MMU_ACCESS_WRITE, &g_fault);
    if (p == 0)
        mmu_trap(g_fault.type, vaddr, width, X64_MMU_ACCESS_WRITE);
    return p;
}

/* i64 @x64_probe(i64 %addr, i64 %width): 1 when every page is mapped and
 * readable, 0 otherwise; never traps. */
X64_MMU_ENTRY i64 x64_mmu_probe(u64 vaddr, u64 width)
{
    u64 done = 0;
    if (width == 0)
        return 1;
    if (vaddr >= X64_MMU_VA_LIMIT || width > X64_MMU_VA_LIMIT - vaddr)
        return 0;
    ensure_bootstrap(g_current_pid);
    while (done < width) {
        u64 va = vaddr + done;
        u64 page_left = X64_MMU_PAGE_SIZE - (va & X64_MMU_PAGE_MASK);
        u64 chunk = page_left < width - done ? page_left : width - done;
        u32 pfn = 0;
        u32 flags = 0;
        X64MmuFault f;
        if (mmu_resolve(g_current_pid, va, X64_MMU_ACCESS_READ, &pfn, &flags,
                        &f) != 0)
            return 0;
        done += chunk;
    }
    return 1;
}

/* The non-trapping range predicate behind the syscall buffer checks: 1 when
 * every page of [vaddr, vaddr + len) allows the access, 0 otherwise.  This is
 * what turns a bad syscall buffer into -EFAULT instead of the deterministic
 * trap a guest load/store raises -- Linux's answer for both an unmapped and a
 * protected user buffer.  `write` is 1 for an out-parameter the host stores
 * into, 0 for a buffer the host reads. */
X64_MMU_ENTRY X64_MMU_EXPORT(x64_mmu_probe_range)
i64 x64_mmu_probe_range(u64 vaddr, u64 len, i64 write)
{
    u64 done = 0;
    int access = write != 0 ? X64_MMU_ACCESS_WRITE : X64_MMU_ACCESS_READ;
    u32 pid = g_current_pid;
    if (len == 0)
        return 1;
    if (vaddr >= X64_MMU_VA_LIMIT || len > X64_MMU_VA_LIMIT - vaddr)
        return 0;
    ensure_bootstrap(pid);
    while (done < len) {
        u64 va = vaddr + done;
        u64 page_left = X64_MMU_PAGE_SIZE - (va & X64_MMU_PAGE_MASK);
        u64 chunk = page_left < len - done ? page_left : len - done;
        u32 pfn = 0;
        u32 flags = 0;
        X64MmuFault f;
        mmu_fault_clear(&f);
        if (mmu_resolve(pid, va, access, &pfn, &flags, &f) != 0)
            return 0;
        done += chunk;
    }
    return 1;
}

static void mmu_check_range_common(u64 vaddr, u64 len, int write)
{
    u64 done = 0;
    u32 pid = g_current_pid;
    ensure_bootstrap(pid);
    if (len == 0)
        return;
    if (vaddr >= X64_MMU_VA_LIMIT || len > X64_MMU_VA_LIMIT - vaddr)
        mmu_trap(X64_MMU_FAULT_OOB, vaddr, len, write);
    while (done < len) {
        u64 va = vaddr + done;
        u64 page_left = X64_MMU_PAGE_SIZE - (va & X64_MMU_PAGE_MASK);
        u64 chunk = page_left < len - done ? page_left : len - done;
        u32 pfn = 0;
        u32 flags = 0;
        X64MmuFault f;
        mmu_fault_clear(&f);
        if (mmu_resolve(pid, va, write ? X64_MMU_ACCESS_WRITE
                                       : X64_MMU_ACCESS_READ,
                        &pfn, &flags, &f) != 0) {
            if (f.type == X64_MMU_FAULT_PROT)
                mmu_trap(X64_MMU_FAULT_PROT, va, chunk, write);
            mmu_trap(f.type, va, chunk, write);
        }
        done += chunk;
    }
}

X64_MMU_ENTRY void x64_mmu_check_read(u64 vaddr, u64 len)
{
    mmu_check_range_common(vaddr, len, 0);
}

X64_MMU_ENTRY void x64_mmu_check_write(u64 vaddr, u64 len)
{
    mmu_check_range_common(vaddr, len, 1);
}
