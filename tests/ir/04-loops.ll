; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/backedge
; module 0: backedge at 0x0000000000400000
; the emitted module is target independent: LLVM picks the
; host backend (x86-64, wasm32, arm64, ...)

%x64.state = type { [16 x i64], i64, i64, i64, i64,
                            [16 x i128], [8 x i128], i64, i64, i64,
                            i64, i64 }

@x64_mem = global [8192 x i8] zeroinitializer, align 16
@x64_stack = global [8392704 x i8] zeroinitializer, align 16
@x64_heap = global [4194304 x i8] zeroinitializer, align 16
@x64_mmap = global [16777216 x i8] zeroinitializer, align 16
@x64_rt = global [65536 x i8] zeroinitializer, align 16

; guest window layout; the runtime reads these, so neither side
; has to repeat the numbers.
@x64_image_base = global i64 4194304, align 8
@x64_image_size = global i64 8192, align 8
@x64_image_phoff = global i64 64, align 8
@x64_image_phnum = global i64 4, align 8
@x64_image_phentsize = global i64 56, align 8
@x64_image_entry = global i64 4198448, align 8
@x64_boot_rsp = global i64 0, align 8
@x64_stack_base = global i64 140737471643648, align 8
@x64_stack_size = global i64 8388608, align 8
@x64_heap_base = global i64 67108864, align 8
@x64_heap_size = global i64 4194304, align 8
@x64_mmap_base = global i64 83886080, align 8
@x64_mmap_size = global i64 16777216, align 8
@x64_rt_base = global i64 100663296, align 8
@x64_rt_size = global i64 65536, align 8

; module metadata for the runtime (docs/m2-design.md 3.6).
@x64_mod_count = global i64 1, align 8
@x64_mod_name_0 = private unnamed_addr constant [9 x i8] c"\62\61\63\6b\65\64\67\65\00", align 1
@x64_mod_names = global [1 x ptr] [ptr @x64_mod_name_0], align 8
@x64_mod_soname_0 = private unnamed_addr constant [1 x i8] c"\00", align 1
@x64_mod_soname = global [1 x ptr] [ptr @x64_mod_soname_0], align 8
@x64_mod_base = global [1 x i64] [i64 4194304], align 8
@x64_mod_size = global [1 x i64] [i64 8192], align 8
@x64_mod_preload = global [1 x i64] [i64 0], align 8

; exported symbols for dlsym (docs/m2-design.md 4.5).
@x64_sym_count = global i64 0, align 8
@x64_sym_names = global [0 x ptr] zeroinitializer, align 8
@x64_sym_addr = global [0 x i64] zeroinitializer, align 8
@x64_sym_mod = global [0 x i64] zeroinitializer, align 8
@x64_sym_kind = global [0 x i64] zeroinitializer, align 8

; diagnostic function table for the runtime (docs/m3-design.md 6.3).
@x64_diag_name_0 = private unnamed_addr constant [15 x i8] c"\62\61\63\6b\65\64\67\65\5f\65\6e\74\72\79\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [14 x i8] c"\62\61\63\6b\65\64\67\65\5f\63\61\6c\6c\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [19 x i8] c"\62\61\63\6b\65\64\67\65\5f\63\6f\6e\74\61\69\6e\65\72\00", align 1
@x64_diag_name_3 = private unnamed_addr constant [19 x i8] c"\62\61\63\6b\65\64\67\65\5f\63\6f\6e\74\61\69\6e\65\72\00", align 1
@x64_diag_name_4 = private unnamed_addr constant [16 x i8] c"\62\61\63\6b\65\64\67\65\5f\65\6e\74\72\79\41\00", align 1
@x64_diag_name_5 = private unnamed_addr constant [16 x i8] c"\62\61\63\6b\65\64\67\65\5f\65\6e\74\72\79\42\00", align 1
@x64_diag_name_6 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 7, align 8
@x64_diag_fn_addr = global [7 x i64] [i64 4198400, i64 4198407, i64 4198422, i64 4198432, i64 4198440, i64 4198444, i64 4198448], align 8
@x64_diag_fn_size = global [7 x i64] [i64 7, i64 9, i64 18, i64 8, i64 4, i64 4, i64 75], align 8
@x64_diag_fn_name = global [7 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2, ptr @x64_diag_name_3, ptr @x64_diag_name_4, ptr @x64_diag_name_5, ptr @x64_diag_name_6], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [324 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\30\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\b0\12\00\00\00\00\00\00\00\00\00\00\40\00\38\00\04\00\40\00\07\00\06\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\44\01\00\00\00\00\00\00\44\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\7b\00\00\00\00\00\00\00\7b\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\20\01\00\00\00\00\00\00\20\01\40\00\00\00\00\00\20\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\18\3f\22\b1\45\27\23\e9\3a\9f\0d\4c\09\1f\07\5a\a6\fc\d0\44", align 1
@x64_img_0_1 = private unnamed_addr constant [123 x i8] c"\01\f8\ff\cf\7f\fa\c3\bf\05\00\00\00\31\c0\eb\f0\b8\ff\ff\ff\7f\90\83\c2\02\ff\cf\7f\f9\89\d0\c3\83\c0\03\ff\cf\7f\f9\c3\31\d2\eb\ea\31\c0\eb\f0\55\53\48\83\ec\08\e8\cc\ff\ff\ff\89\c5\bf\05\00\00\00\e8\e1\ff\ff\ff\89\c3\bf\04\00\00\00\e8\d9\ff\ff\ff\83\fd\0f\0f\94\c1\83\fb\0a\0f\94\c2\84\d1\74\0a\bf\2a\00\00\00\83\f8\0c\74\05\bf\01\00\00\00\b8\3c\00\00\00\0f\05\eb\fe", align 1

declare i64 @__x64_syscall(ptr, i64, i64, i64, i64, i64, i64, i64)
declare void @__x64_bad_addr(i64, i64)
declare void @__x64_trap(i64, i64)
declare void @__x64_smc(i64, i64, i64)
declare void @__x64_perm_read(i64, i64)
declare void @__x64_perm_write(i64, i64)
declare i64 @__x64_dlopen(i64, i64)
declare i64 @__x64_dlsym(i64, i64)
declare i64 @__x64_dlclose(i64)
declare i64 @__x64_dlerror()
declare i64 @__x64_rdtsc()
declare i64 @x64_init_stack()
declare i8 @llvm.ctpop.i8(i8)
declare i64 @llvm.cttz.i64(i64, i1 immarg)
declare i64 @llvm.ctlz.i64(i64, i1 immarg)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg)

; runtime guest window table: sorted by base, mutable so the
; runtime loader can add a late module with @x64_win_add.
@x64_win_count = global i64 5, align 8
@x64_win_base = global [32 x i64] [i64 4194304, i64 67108864, i64 83886080, i64 100663296, i64 140737471643648, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0], align 8
@x64_win_size = global [32 x i64] [i64 8192, i64 4194304, i64 16777216, i64 65536, i64 8392704, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0], align 8
@x64_win_ptr = global [32 x ptr] [ptr @x64_mem, ptr @x64_heap, ptr @x64_mmap, ptr @x64_rt, ptr @x64_stack, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null], align 8

; add a guest window: the row's index, or -1 when invalid/full.
define i64 @x64_win_add(i64 %base, i64 %ptr, i64 %size) {
entry:
  %t1 = icmp eq i64 %size, 0
  %t2 = add i64 %base, %size
  %t3 = icmp ult i64 %t2, %base
  %t4 = or i1 %t1, %t3
  br i1 %t4, label %wfail, label %wcap
wcap:
  %t5 = load i64, ptr @x64_win_count, align 8
  %t6 = icmp uge i64 %t5,
 32
  br i1 %t6, label %wfail, label %wfind
wfind:
  %t7 = phi i64 [ 0, %wcap ], [ %t8, %wnext ]
  %t9 = icmp eq i64 %t7, %t5
  br i1 %t9, label %wpos, label %wcmp
wcmp:
  %t10 = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %t7
  %t11 = load i64, ptr %t10, align 8
  %t12 = icmp ugt i64 %t11, %base
  br i1 %t12, label %wpos, label %wnext
wnext:
  %t8 = add i64 %t7, 1
  br label %wfind
wpos:
  %t13 = phi i64 [ %t7, %wfind ],
 [ %t7, %wcmp ]
  br label %wshift
wshift:
  %t14 = phi i64 [ %t5, %wpos ],
 [ %t15, %wmove ]
  %t16 = icmp ule i64 %t14, %t13
  br i1 %t16, label %wstore, label %wmove
wmove:
  %t15 = sub i64 %t14, 1
  %t17 = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %t15
  %t18 = load i64, ptr %t17, align 8
  %t19 = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %t14
  store i64 %t18, ptr %t19, align 8
  %t20 = getelementptr [32 x i64], ptr @x64_win_size, i64 0, i64 %t15
  %t21 = load i64, ptr %t20, align 8
  %t22 = getelementptr [32 x i64], ptr @x64_win_size, i64 0, i64 %t14
  store i64 %t21, ptr %t22, align 8
  %t23 = getelementptr [32 x ptr], ptr @x64_win_ptr, i64 0, i64 %t15
  %t24 = load ptr, ptr %t23, align 8
  %t25 = getelementptr [32 x ptr], ptr @x64_win_ptr, i64 0, i64 %t14
  store ptr %t24, ptr %t25, align 8
  br label %wshift
wstore:
  %t26 = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %t13
  store i64 %base, ptr %t26, align 8
  %t27 = getelementptr [32 x i64], ptr @x64_win_size, i64 0, i64 %t13
  store i64 %size, ptr %t27, align 8
  %t28 = inttoptr i64 %ptr to ptr
  %t29 = getelementptr [32 x ptr], ptr @x64_win_ptr, i64 0, i64 %t13
  store ptr %t28, ptr %t29, align 8
  %t30 = add i64 %t5, 1
  store i64 %t30, ptr @x64_win_count, align 8
  ret i64 %t13
wfail:
  ret i64 -1
}


; the window lookup @x64_addr and @x64_probe share.
define internal ptr @x64_win_find(i64 %addr, i64 %width) noinline {
entry:
  %cnt = load i64, ptr @x64_win_count, align 8
  %any = icmp ne i64 %cnt, 0
  br i1 %any, label %wsearch, label %wmiss
wsearch:
  %lo = phi i64 [ 0, %entry ], [ %lonext, %wstep ]
  %hi = phi i64 [ %cnt, %entry ], [ %hinext, %wstep ]
  %more = icmp ult i64 %lo, %hi
  br i1 %more, label %wstep, label %wcand
wstep:
  %sum = add i64 %lo, %hi
  %mid = lshr i64 %sum, 1
  %mbp = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %mid
  %mbase = load i64, ptr %mbp, align 8
  %le = icmp ule i64 %mbase, %addr
  %mid1 = add i64 %mid, 1
  %lonext = select i1 %le, i64 %mid1, i64 %lo
  %hinext = select i1 %le, i64 %hi, i64 %mid
  br label %wsearch
wcand:
  %none = icmp eq i64 %lo, 0
  br i1 %none, label %wmiss, label %wcheck
wcheck:
  %idx = sub i64 %lo, 1
  %wbp = getelementptr [32 x i64], ptr @x64_win_base, i64 0, i64 %idx
  %wbase = load i64, ptr %wbp, align 8
  %wsp = getelementptr [32 x i64], ptr @x64_win_size, i64 0, i64 %idx
  %wsize = load i64, ptr %wsp, align 8
  %off = sub i64 %addr, %wbase
  %nz = icmp ugt i64 %width, 0
  %wok = icmp ule i64 %width, %wsize
  %both = and i1 %nz, %wok
  %lim = sub i64 %wsize, %width
  %offok = icmp ule i64 %off, %lim
  %valid = and i1 %both, %offok
  br i1 %valid, label %whit, label %wmiss
whit:
  %wpp = getelementptr [32 x ptr], ptr @x64_win_ptr, i64 0, i64 %idx
  %wptr = load ptr, ptr %wpp, align 8
  %host = getelementptr i8, ptr %wptr, i64 %off
  ret ptr %host
wmiss:
  ret ptr null
}

; guest address -> host pointer, or a diagnosed trap.
; binary search of the runtime window table (sorted by base).
define ptr @x64_addr(i64 %addr, i64 %width) {
entry:
  %t31 = call ptr @x64_win_find(i64 %addr, i64 %width)
  %t32 = icmp eq ptr %t31, null
  br i1 %t32, label %wbad, label %wok
wok:
  ret ptr %t31
wbad:
  call void @__x64_bad_addr(i64 %addr, i64 %width)
  unreachable
}

; non-trapping window test for runtime out-parameters:
; 1 when the whole [addr, addr+width) lies in one window, else 0.
define i64 @x64_probe(i64 %addr, i64 %width) {
entry:
  %t1 = call ptr @x64_win_find(i64 %addr, i64 %width)
  %t2 = icmp ne ptr %t1, null
  %t3 = zext i1 %t2 to i64
  ret i64 %t3
}

; per-context FS/GS base, for arch_prctl(ARCH_SET_FS/GS).
; which: 1 = FS (member 3), 2 = GS (member 4).
define i64 @x64_state_seg_base(ptr %st, i64 %which) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t3 = icmp eq i64 %which, 1
  %t4 = select i1 %t3, ptr %t1, ptr %t2
  %t5 = load i64, ptr %t4
  ret i64 %t5
}

define void @x64_state_set_seg_base(ptr %st, i64 %which, i64 %base) {
entry:
  %t6 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t7 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t8 = icmp eq i64 %which, 1
  %t9 = select i1 %t8, ptr %t6, ptr %t7
  store i64 %base, ptr %t9
  ret void
}

; validate a whole guest range (syscall buffers) in one call.
define void @x64_check_range(i64 %addr, i64 %len) {
entry:
  %t1 = icmp eq i64 %len, 0
  br i1 %t1, label %done, label %chk
chk:
  %t2 = call ptr @x64_addr(i64 %addr, i64 %len)
  br label %done
done:
  ret void
}

; guest store -> host pointer, but an executable-byte write
; traps first: the lifted code for those bytes is already fixed.
define ptr @x64_store_addr(ptr %st, i64 %addr, i64 %width) {
entry:
  %t1 = sub i64 %addr, 4198400
  %t2 = icmp ugt i64 %width, 0
  %t3 = icmp ule i64 %width, 123
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 123, %width
  %t6 = icmp ule i64 %t1, %t5
  %t7 = and i1 %t4, %t6
  br i1 %t7, label %smc0, label %via
smc0:
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t9 = load i64, ptr %t8
  call void @__x64_smc(i64 %t9, i64 %addr, i64 %width)
  unreachable
via:
  %t10 = call ptr @x64_addr(i64 %addr, i64 %width)
  ret ptr %t10
}

; copy every module's PT_LOAD bytes into its guest window.
define void @x64_load_image() {
entry:
  %t1 = getelementptr [8192 x i8], ptr @x64_mem, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t1, ptr align 1 @x64_img_0_0, i64 324, i1 false)
  %t2 = getelementptr [8192 x i8], ptr @x64_mem, i64 0, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 123, i1 false)
  ret void
}

; apply the data relocations the dynamic loader would have applied.
define void @x64_apply_relocs() {
entry:
  br label %copies
copies:
  ret void
}

; fill every R_X86_64_IRELATIVE GOT slot with the value its
; guest resolver returns, before the guest entry runs.
define void @x64_apply_ifuncs() {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 8
  store i64 895, ptr %t1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 9
  store i64 65535, ptr %t2
  %t3 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  store i64 8064, ptr %t3
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t5 = load i64, ptr @x64_boot_rsp
  %t6 = icmp ne i64 %t5, 0
  %t7 = select i1 %t6, i64 %t5, i64 140737480032256
  store i64 %t7, ptr %t4
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  store i64 514, ptr %t8
  ret void
}

; Guest addresses @__x64_call can resume in, sorted and unique, with the
; lifted function that owns each one and that row's kind (0 = lifted, which
; stores the target in %st.rip; 1 = runtime trampoline, which pops instead).
@x64_dispatch_addr = private constant [14 x i64] [
    i64 4198400,
    i64 4198406,
    i64 4198407,
    i64 4198422,
    i64 4198429,
    i64 4198432,
    i64 4198439,
    i64 4198440,
    i64 4198444,
    i64 4198448,
    i64 4198499,
    i64 4198509,
    i64 4198514,
    i64 4198521
], align 8
@x64_dispatch_fn = private constant [14 x ptr] [
    ptr @x64_0000000000401000_backedge_entry,
    ptr @x64_0000000000401000_backedge_entry,
    ptr @x64_0000000000401007_backedge_call,
    ptr @x64_0000000000401016_backedge_container,
    ptr @x64_0000000000401016_backedge_container,
    ptr @x64_0000000000401020_backedge_container,
    ptr @x64_0000000000401016_backedge_container,
    ptr @x64_0000000000401028_backedge_entryA,
    ptr @x64_000000000040102c_backedge_entryB,
    ptr @x64_0000000000401030__start,
    ptr @x64_0000000000401030__start,
    ptr @x64_0000000000401030__start,
    ptr @x64_0000000000401030__start,
    ptr @x64_0000000000401030__start
], align 8
@x64_dispatch_kind = private constant [14 x i8] [
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0,
    i8 0
], align 1

; guest indirect branch -> the lifted function, block-level entry or
; runtime trampoline at that address, found by a binary search over
; @x64_dispatch_addr. A hit stores the target in %st.rip -- which is where
; the guest call would leave it -- and calls the owning function, which
; reads it in its entry block and resumes at the matching guest label; a
; runtime trampoline has no guest body, so its row pops the frame instead.
; Anything else is a reason-4 trap.
define void @__x64_call(i64 %target, ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  br label %search
search:
  %t2 = phi i64 [ 0, %entry ],
 [ %t12, %cont ]
  %t3 = phi i64 [ 14, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [14 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
  %t8 = load i64, ptr %t7, align 8
  %t9 = icmp eq i64 %t8, %target
  %t10 = icmp ult i64 %t8, %target
  br i1 %t9, label %found, label %cont
cont:
  %t11 = add i64 %t6, 1
  %t12 = select i1 %t10,
 i64 %t11, i64 %t2
  %t13 = select i1 %t10,
 i64 %t3, i64 %t6
  br label %search
found:
  %t14 = getelementptr [14 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [14 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
  %t16 = load volatile i8, ptr %t15, align 1
  %t17 = icmp eq i8 %t16, 0
  br i1 %t17, label %lifted,
 label %trampoline
lifted:
  store i64 %target, ptr %t1
  %t18 = load volatile ptr, ptr %t14
  call void %t18(ptr %st)
  ret void
trampoline:
  %t19 = load volatile ptr, ptr %t14
  call void %t19(ptr %st)
  %t20 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t21 = load i64, ptr %t20
  %t22 = call ptr @x64_addr(i64 %t21, i64 8)
  call void @__x64_perm_read(i64 %t21, i64 8)
  %t23 = load volatile i64, ptr %t22, align 1
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t25 = load i64, ptr %t24
  %t26 = icmp eq i64 %t23, %t25
  %t27 = icmp eq i64 %t25, -1
  %t28 = or i1 %t26, %t27
  br i1 %t28, label %x64ok29, label %x64bad29
x64bad29:
  call void @__x64_trap(i64 %t8, i64 8)
  unreachable
x64ok29:
  %t30 = add i64 %t21, 8
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t30, ptr %t31
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t23, ptr %t32
  ret void
unknown:
  call void @__x64_trap(i64 %target, i64 4)
  unreachable
}

; run one module's constructors: DT_INIT, then init_array.
define void @x64_init_module(i64 %mod) {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 8
  store i64 895, ptr %t1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 9
  store i64 65535, ptr %t2
  %t3 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  store i64 8064, ptr %t3
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t5 = load i64, ptr @x64_boot_rsp
  %t6 = icmp ne i64 %t5, 0
  %t7 = select i1 %t6, i64 %t5, i64 140737480032256
  store i64 %t7, ptr %t4
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  store i64 514, ptr %t8
  br label %done
done:
  ret void
}

; run one module's destructors: fini_array reversed, then DT_FINI.
define void @x64_fini_module(i64 %mod) {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 8
  store i64 895, ptr %t1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 9
  store i64 65535, ptr %t2
  %t3 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  store i64 8064, ptr %t3
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t5 = load i64, ptr @x64_boot_rsp
  %t6 = icmp ne i64 %t5, 0
  %t7 = select i1 %t6, i64 %t5, i64 140737480032256
  store i64 %t7, ptr %t4
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  store i64 514, ptr %t8
  br label %done
done:
  ret void
}

; walk module init order (dependencies first).
define void @x64_init_program() {
entry:
  call void @x64_init_module(i64 0)
  ret void
}

; walk module init order backwards over active modules.
define void @x64_fini_program() {
entry:
  call void @x64_fini_module(i64 0)
  ret void
}
define internal void @x64_0000000000401000_backedge_entry(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198400
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198400, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198400, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198400 [
    i64 4198406, label %L4198406
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t25 = load i32, ptr %t24
  %t26 = zext i32 %t25 to i64
  %t27 = trunc i64 %t23 to i32
  %t28 = trunc i64 %t26 to i32
  %t29 = add i32 %t27, %t28
  %t30 = icmp ult i32 %t29, %t27
  %t31 = icmp eq i32 %t29, 0
  %t32 = icmp slt i32 %t29, 0
  %t33 = xor i32 %t27, %t29
  %t34 = xor i32 %t28, %t29
  %t35 = and i32 %t33, %t34
  %t36 = icmp slt i32 %t35, 0
  %t37 = trunc i32 %t29 to i8
  %t38 = call i8 @llvm.ctpop.i8(i8 %t37)
  %t39 = and i8 %t38, 1
  %t40 = icmp eq i8 %t39, 0
  %t41 = load i64, ptr %t2
  %t42 = and i64 %t41, -2246
  %t43 = select i1 %t31, i64 64, i64 0
  %t44 = select i1 %t32, i64 128, i64 0
  %t45 = select i1 %t36, i64 2048, i64 0
  %t46 = select i1 %t40, i64 4, i64 0
  %t47 = or i64 %t43, %t44
  %t48 = or i64 %t47, %t45
  %t49 = or i64 %t48, %t46
  %t50 = select i1 %t30, i64 1, i64 0
  %t51 = or i64 %t49, %t50
  %t52 = or i64 %t51, %t42
  store i64 %t52, ptr %t2
  %t53 = zext i32 %t29 to i64
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t55 = and i64 %t53, 4294967295
  store i64 %t55, ptr %t54
  %t56 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t57 = load i32, ptr %t56
  %t58 = zext i32 %t57 to i64
  %t59 = trunc i64 %t58 to i32
  %t60 = sub i32 %t59, 1
  %t61 = icmp eq i32 %t60, 0
  %t62 = icmp slt i32 %t60, 0
  %t63 = add i64 0, 2147483648
  %t64 = trunc i64 %t63 to i32
  %t65 = icmp eq i32 %t59, %t64
  %t66 = icmp eq i1 true, false
  %t67 = trunc i32 %t60 to i8
  %t68 = call i8 @llvm.ctpop.i8(i8 %t67)
  %t69 = and i8 %t68, 1
  %t70 = icmp eq i8 %t69, 0
  %t71 = load i64, ptr %t2
  %t72 = and i64 %t71, -2245
  %t73 = select i1 %t61, i64 64, i64 0
  %t74 = select i1 %t62, i64 128, i64 0
  %t75 = select i1 %t65, i64 2048, i64 0
  %t76 = select i1 %t70, i64 4, i64 0
  %t77 = or i64 %t73, %t74
  %t78 = or i64 %t77, %t75
  %t79 = or i64 %t78, %t76
  %t80 = or i64 %t79, %t72
  store i64 %t80, ptr %t2
  %t81 = zext i32 %t60 to i64
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t83 = and i64 %t81, 4294967295
  store i64 %t83, ptr %t82
  %t84 = load i64, ptr %t2
  %t85 = and i64 %t84, 64
  %t86 = icmp ne i64 %t85, 0
  %t87 = load i64, ptr %t2
  %t88 = and i64 %t87, 128
  %t89 = icmp ne i64 %t88, 0
  %t90 = load i64, ptr %t2
  %t91 = and i64 %t90, 2048
  %t92 = icmp ne i64 %t91, 0
  %t93 = xor i1 %t89, %t92
  %t94 = xor i1 %t93, true
  %t95 = xor i1 %t86, true
  %t96 = and i1 %t94, %t95
  br i1 %t96, label %L4198400, label %L4198406
L4198406:
  store i64 4198406, ptr %t1
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t98 = load i64, ptr %t97
  %t99 = icmp eq i64 %t98, 0
  br i1 %t99, label %x64flat100, label %x64frame100
x64flat100:
  ret void
x64frame100:
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t102 = load i64, ptr %t101
  %t103 = call ptr @x64_addr(i64 %t102, i64 8)
  call void @__x64_perm_read(i64 %t102, i64 8)
  %t104 = load volatile i64, ptr %t103, align 1
  %t105 = icmp eq i64 %t104, %t98
  %t106 = icmp eq i64 %t98, -1
  %t107 = or i1 %t105, %t106
  br i1 %t107, label %x64ok108, label %x64bad108
x64bad108:
  call void @__x64_trap(i64 4198406, i64 8)
  unreachable
x64ok108:
  %t109 = add i64 %t102, 8
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t109, ptr %t110
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t104, ptr %t111
  ret void
}
define internal void @x64_0000000000401007_backedge_call(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198407
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198407, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198407, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198407 [
  ]
L4198407:
  store i64 4198407, ptr %t1
  %t21 = add i64 0, 5
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t23 = and i64 %t21, 4294967295
  store i64 %t23, ptr %t22
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t25 = load i32, ptr %t24
  %t26 = zext i32 %t25 to i64
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t28 = load i32, ptr %t27
  %t29 = zext i32 %t28 to i64
  %t30 = trunc i64 %t26 to i32
  %t31 = trunc i64 %t29 to i32
  %t32 = xor i32 %t30, %t31
  %t33 = icmp eq i32 %t32, 0
  %t34 = icmp slt i32 %t32, 0
  %t35 = icmp eq i1 true, false
  %t36 = icmp eq i1 true, false
  %t37 = trunc i32 %t32 to i8
  %t38 = call i8 @llvm.ctpop.i8(i8 %t37)
  %t39 = and i8 %t38, 1
  %t40 = icmp eq i8 %t39, 0
  %t41 = load i64, ptr %t2
  %t42 = and i64 %t41, -2246
  %t43 = select i1 %t33, i64 64, i64 0
  %t44 = select i1 %t34, i64 128, i64 0
  %t45 = select i1 %t36, i64 2048, i64 0
  %t46 = select i1 %t40, i64 4, i64 0
  %t47 = or i64 %t43, %t44
  %t48 = or i64 %t47, %t45
  %t49 = or i64 %t48, %t46
  %t50 = select i1 %t35, i64 1, i64 0
  %t51 = or i64 %t49, %t50
  %t52 = or i64 %t51, %t42
  store i64 %t52, ptr %t2
  %t53 = zext i32 %t32 to i64
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t55 = and i64 %t53, 4294967295
  store i64 %t55, ptr %t54
  %t56 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t56
  call void @x64_0000000000401000_backedge_entry(ptr %st)
  ret void
}
define internal void @x64_0000000000401016_backedge_container(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198422
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198422, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198422, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198422 [
    i64 4198429, label %L4198429
    i64 4198432, label %L4198432
    i64 4198439, label %L4198439
  ]
L4198422:
  store i64 4198422, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = add i64 0, 2
  %t25 = trunc i64 %t23 to i32
  %t26 = trunc i64 %t24 to i32
  %t27 = add i32 %t25, %t26
  %t28 = icmp ult i32 %t27, %t25
  %t29 = icmp eq i32 %t27, 0
  %t30 = icmp slt i32 %t27, 0
  %t31 = xor i32 %t25, %t27
  %t32 = xor i32 %t26, %t27
  %t33 = and i32 %t31, %t32
  %t34 = icmp slt i32 %t33, 0
  %t35 = trunc i32 %t27 to i8
  %t36 = call i8 @llvm.ctpop.i8(i8 %t35)
  %t37 = and i8 %t36, 1
  %t38 = icmp eq i8 %t37, 0
  %t39 = load i64, ptr %t2
  %t40 = and i64 %t39, -2246
  %t41 = select i1 %t29, i64 64, i64 0
  %t42 = select i1 %t30, i64 128, i64 0
  %t43 = select i1 %t34, i64 2048, i64 0
  %t44 = select i1 %t38, i64 4, i64 0
  %t45 = or i64 %t41, %t42
  %t46 = or i64 %t45, %t43
  %t47 = or i64 %t46, %t44
  %t48 = select i1 %t28, i64 1, i64 0
  %t49 = or i64 %t47, %t48
  %t50 = or i64 %t49, %t40
  store i64 %t50, ptr %t2
  %t51 = zext i32 %t27 to i64
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t53 = and i64 %t51, 4294967295
  store i64 %t53, ptr %t52
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t55 = load i32, ptr %t54
  %t56 = zext i32 %t55 to i64
  %t57 = trunc i64 %t56 to i32
  %t58 = sub i32 %t57, 1
  %t59 = icmp eq i32 %t58, 0
  %t60 = icmp slt i32 %t58, 0
  %t61 = add i64 0, 2147483648
  %t62 = trunc i64 %t61 to i32
  %t63 = icmp eq i32 %t57, %t62
  %t64 = icmp eq i1 true, false
  %t65 = trunc i32 %t58 to i8
  %t66 = call i8 @llvm.ctpop.i8(i8 %t65)
  %t67 = and i8 %t66, 1
  %t68 = icmp eq i8 %t67, 0
  %t69 = load i64, ptr %t2
  %t70 = and i64 %t69, -2245
  %t71 = select i1 %t59, i64 64, i64 0
  %t72 = select i1 %t60, i64 128, i64 0
  %t73 = select i1 %t63, i64 2048, i64 0
  %t74 = select i1 %t68, i64 4, i64 0
  %t75 = or i64 %t71, %t72
  %t76 = or i64 %t75, %t73
  %t77 = or i64 %t76, %t74
  %t78 = or i64 %t77, %t70
  store i64 %t78, ptr %t2
  %t79 = zext i32 %t58 to i64
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t81 = and i64 %t79, 4294967295
  store i64 %t81, ptr %t80
  %t82 = load i64, ptr %t2
  %t83 = and i64 %t82, 64
  %t84 = icmp ne i64 %t83, 0
  %t85 = load i64, ptr %t2
  %t86 = and i64 %t85, 128
  %t87 = icmp ne i64 %t86, 0
  %t88 = load i64, ptr %t2
  %t89 = and i64 %t88, 2048
  %t90 = icmp ne i64 %t89, 0
  %t91 = xor i1 %t87, %t90
  %t92 = xor i1 %t91, true
  %t93 = xor i1 %t84, true
  %t94 = and i1 %t92, %t93
  br i1 %t94, label %L4198422, label %L4198429
L4198429:
  store i64 4198429, ptr %t1
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t96 = load i32, ptr %t95
  %t97 = zext i32 %t96 to i64
  %t98 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t99 = and i64 %t97, 4294967295
  store i64 %t99, ptr %t98
  %t100 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t101 = load i64, ptr %t100
  %t102 = icmp eq i64 %t101, 0
  br i1 %t102, label %x64flat103, label %x64frame103
x64flat103:
  ret void
x64frame103:
  %t104 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t105 = load i64, ptr %t104
  %t106 = call ptr @x64_addr(i64 %t105, i64 8)
  call void @__x64_perm_read(i64 %t105, i64 8)
  %t107 = load volatile i64, ptr %t106, align 1
  %t108 = icmp eq i64 %t107, %t101
  %t109 = icmp eq i64 %t101, -1
  %t110 = or i1 %t108, %t109
  br i1 %t110, label %x64ok111, label %x64bad111
x64bad111:
  call void @__x64_trap(i64 4198431, i64 8)
  unreachable
x64ok111:
  %t112 = add i64 %t105, 8
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t112, ptr %t113
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t107, ptr %t114
  ret void
L4198432:
  store i64 4198432, ptr %t1
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t116 = load i32, ptr %t115
  %t117 = zext i32 %t116 to i64
  %t118 = add i64 0, 3
  %t119 = trunc i64 %t117 to i32
  %t120 = trunc i64 %t118 to i32
  %t121 = add i32 %t119, %t120
  %t122 = icmp ult i32 %t121, %t119
  %t123 = icmp eq i32 %t121, 0
  %t124 = icmp slt i32 %t121, 0
  %t125 = xor i32 %t119, %t121
  %t126 = xor i32 %t120, %t121
  %t127 = and i32 %t125, %t126
  %t128 = icmp slt i32 %t127, 0
  %t129 = trunc i32 %t121 to i8
  %t130 = call i8 @llvm.ctpop.i8(i8 %t129)
  %t131 = and i8 %t130, 1
  %t132 = icmp eq i8 %t131, 0
  %t133 = load i64, ptr %t2
  %t134 = and i64 %t133, -2246
  %t135 = select i1 %t123, i64 64, i64 0
  %t136 = select i1 %t124, i64 128, i64 0
  %t137 = select i1 %t128, i64 2048, i64 0
  %t138 = select i1 %t132, i64 4, i64 0
  %t139 = or i64 %t135, %t136
  %t140 = or i64 %t139, %t137
  %t141 = or i64 %t140, %t138
  %t142 = select i1 %t122, i64 1, i64 0
  %t143 = or i64 %t141, %t142
  %t144 = or i64 %t143, %t134
  store i64 %t144, ptr %t2
  %t145 = zext i32 %t121 to i64
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t147 = and i64 %t145, 4294967295
  store i64 %t147, ptr %t146
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t149 = load i32, ptr %t148
  %t150 = zext i32 %t149 to i64
  %t151 = trunc i64 %t150 to i32
  %t152 = sub i32 %t151, 1
  %t153 = icmp eq i32 %t152, 0
  %t154 = icmp slt i32 %t152, 0
  %t155 = add i64 0, 2147483648
  %t156 = trunc i64 %t155 to i32
  %t157 = icmp eq i32 %t151, %t156
  %t158 = icmp eq i1 true, false
  %t159 = trunc i32 %t152 to i8
  %t160 = call i8 @llvm.ctpop.i8(i8 %t159)
  %t161 = and i8 %t160, 1
  %t162 = icmp eq i8 %t161, 0
  %t163 = load i64, ptr %t2
  %t164 = and i64 %t163, -2245
  %t165 = select i1 %t153, i64 64, i64 0
  %t166 = select i1 %t154, i64 128, i64 0
  %t167 = select i1 %t157, i64 2048, i64 0
  %t168 = select i1 %t162, i64 4, i64 0
  %t169 = or i64 %t165, %t166
  %t170 = or i64 %t169, %t167
  %t171 = or i64 %t170, %t168
  %t172 = or i64 %t171, %t164
  store i64 %t172, ptr %t2
  %t173 = zext i32 %t152 to i64
  %t174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t175 = and i64 %t173, 4294967295
  store i64 %t175, ptr %t174
  %t176 = load i64, ptr %t2
  %t177 = and i64 %t176, 64
  %t178 = icmp ne i64 %t177, 0
  %t179 = load i64, ptr %t2
  %t180 = and i64 %t179, 128
  %t181 = icmp ne i64 %t180, 0
  %t182 = load i64, ptr %t2
  %t183 = and i64 %t182, 2048
  %t184 = icmp ne i64 %t183, 0
  %t185 = xor i1 %t181, %t184
  %t186 = xor i1 %t185, true
  %t187 = xor i1 %t178, true
  %t188 = and i1 %t186, %t187
  br i1 %t188, label %L4198432, label %L4198439
L4198439:
  store i64 4198439, ptr %t1
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t190 = load i64, ptr %t189
  %t191 = icmp eq i64 %t190, 0
  br i1 %t191, label %x64flat192, label %x64frame192
x64flat192:
  ret void
x64frame192:
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t194 = load i64, ptr %t193
  %t195 = call ptr @x64_addr(i64 %t194, i64 8)
  call void @__x64_perm_read(i64 %t194, i64 8)
  %t196 = load volatile i64, ptr %t195, align 1
  %t197 = icmp eq i64 %t196, %t190
  %t198 = icmp eq i64 %t190, -1
  %t199 = or i1 %t197, %t198
  br i1 %t199, label %x64ok200, label %x64bad200
x64bad200:
  call void @__x64_trap(i64 4198439, i64 8)
  unreachable
x64ok200:
  %t201 = add i64 %t194, 8
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t201, ptr %t202
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t196, ptr %t203
  ret void
}
define internal void @x64_0000000000401020_backedge_container(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198432
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198432, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198432, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198432 [
    i64 4198439, label %L4198439
  ]
L4198432:
  store i64 4198432, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = add i64 0, 3
  %t25 = trunc i64 %t23 to i32
  %t26 = trunc i64 %t24 to i32
  %t27 = add i32 %t25, %t26
  %t28 = icmp ult i32 %t27, %t25
  %t29 = icmp eq i32 %t27, 0
  %t30 = icmp slt i32 %t27, 0
  %t31 = xor i32 %t25, %t27
  %t32 = xor i32 %t26, %t27
  %t33 = and i32 %t31, %t32
  %t34 = icmp slt i32 %t33, 0
  %t35 = trunc i32 %t27 to i8
  %t36 = call i8 @llvm.ctpop.i8(i8 %t35)
  %t37 = and i8 %t36, 1
  %t38 = icmp eq i8 %t37, 0
  %t39 = load i64, ptr %t2
  %t40 = and i64 %t39, -2246
  %t41 = select i1 %t29, i64 64, i64 0
  %t42 = select i1 %t30, i64 128, i64 0
  %t43 = select i1 %t34, i64 2048, i64 0
  %t44 = select i1 %t38, i64 4, i64 0
  %t45 = or i64 %t41, %t42
  %t46 = or i64 %t45, %t43
  %t47 = or i64 %t46, %t44
  %t48 = select i1 %t28, i64 1, i64 0
  %t49 = or i64 %t47, %t48
  %t50 = or i64 %t49, %t40
  store i64 %t50, ptr %t2
  %t51 = zext i32 %t27 to i64
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t53 = and i64 %t51, 4294967295
  store i64 %t53, ptr %t52
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t55 = load i32, ptr %t54
  %t56 = zext i32 %t55 to i64
  %t57 = trunc i64 %t56 to i32
  %t58 = sub i32 %t57, 1
  %t59 = icmp eq i32 %t58, 0
  %t60 = icmp slt i32 %t58, 0
  %t61 = add i64 0, 2147483648
  %t62 = trunc i64 %t61 to i32
  %t63 = icmp eq i32 %t57, %t62
  %t64 = icmp eq i1 true, false
  %t65 = trunc i32 %t58 to i8
  %t66 = call i8 @llvm.ctpop.i8(i8 %t65)
  %t67 = and i8 %t66, 1
  %t68 = icmp eq i8 %t67, 0
  %t69 = load i64, ptr %t2
  %t70 = and i64 %t69, -2245
  %t71 = select i1 %t59, i64 64, i64 0
  %t72 = select i1 %t60, i64 128, i64 0
  %t73 = select i1 %t63, i64 2048, i64 0
  %t74 = select i1 %t68, i64 4, i64 0
  %t75 = or i64 %t71, %t72
  %t76 = or i64 %t75, %t73
  %t77 = or i64 %t76, %t74
  %t78 = or i64 %t77, %t70
  store i64 %t78, ptr %t2
  %t79 = zext i32 %t58 to i64
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t81 = and i64 %t79, 4294967295
  store i64 %t81, ptr %t80
  %t82 = load i64, ptr %t2
  %t83 = and i64 %t82, 64
  %t84 = icmp ne i64 %t83, 0
  %t85 = load i64, ptr %t2
  %t86 = and i64 %t85, 128
  %t87 = icmp ne i64 %t86, 0
  %t88 = load i64, ptr %t2
  %t89 = and i64 %t88, 2048
  %t90 = icmp ne i64 %t89, 0
  %t91 = xor i1 %t87, %t90
  %t92 = xor i1 %t91, true
  %t93 = xor i1 %t84, true
  %t94 = and i1 %t92, %t93
  br i1 %t94, label %L4198432, label %L4198439
L4198439:
  store i64 4198439, ptr %t1
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t96 = load i64, ptr %t95
  %t97 = icmp eq i64 %t96, 0
  br i1 %t97, label %x64flat98, label %x64frame98
x64flat98:
  ret void
x64frame98:
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t100 = load i64, ptr %t99
  %t101 = call ptr @x64_addr(i64 %t100, i64 8)
  call void @__x64_perm_read(i64 %t100, i64 8)
  %t102 = load volatile i64, ptr %t101, align 1
  %t103 = icmp eq i64 %t102, %t96
  %t104 = icmp eq i64 %t96, -1
  %t105 = or i1 %t103, %t104
  br i1 %t105, label %x64ok106, label %x64bad106
x64bad106:
  call void @__x64_trap(i64 4198439, i64 8)
  unreachable
x64ok106:
  %t107 = add i64 %t100, 8
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t107, ptr %t108
  %t109 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t102, ptr %t109
  ret void
}
define internal void @x64_0000000000401028_backedge_entryA(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198440
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198440, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198440, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198440 [
  ]
L4198440:
  store i64 4198440, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t25 = load i32, ptr %t24
  %t26 = zext i32 %t25 to i64
  %t27 = trunc i64 %t23 to i32
  %t28 = trunc i64 %t26 to i32
  %t29 = xor i32 %t27, %t28
  %t30 = icmp eq i32 %t29, 0
  %t31 = icmp slt i32 %t29, 0
  %t32 = icmp eq i1 true, false
  %t33 = icmp eq i1 true, false
  %t34 = trunc i32 %t29 to i8
  %t35 = call i8 @llvm.ctpop.i8(i8 %t34)
  %t36 = and i8 %t35, 1
  %t37 = icmp eq i8 %t36, 0
  %t38 = load i64, ptr %t2
  %t39 = and i64 %t38, -2246
  %t40 = select i1 %t30, i64 64, i64 0
  %t41 = select i1 %t31, i64 128, i64 0
  %t42 = select i1 %t33, i64 2048, i64 0
  %t43 = select i1 %t37, i64 4, i64 0
  %t44 = or i64 %t40, %t41
  %t45 = or i64 %t44, %t42
  %t46 = or i64 %t45, %t43
  %t47 = select i1 %t32, i64 1, i64 0
  %t48 = or i64 %t46, %t47
  %t49 = or i64 %t48, %t39
  store i64 %t49, ptr %t2
  %t50 = zext i32 %t29 to i64
  %t51 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t52 = and i64 %t50, 4294967295
  store i64 %t52, ptr %t51
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198422, ptr %t53
  call void @x64_0000000000401016_backedge_container(ptr %st)
  ret void
}
define internal void @x64_000000000040102c_backedge_entryB(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198444
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198444, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198444, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198444 [
  ]
L4198444:
  store i64 4198444, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t25 = load i32, ptr %t24
  %t26 = zext i32 %t25 to i64
  %t27 = trunc i64 %t23 to i32
  %t28 = trunc i64 %t26 to i32
  %t29 = xor i32 %t27, %t28
  %t30 = icmp eq i32 %t29, 0
  %t31 = icmp slt i32 %t29, 0
  %t32 = icmp eq i1 true, false
  %t33 = icmp eq i1 true, false
  %t34 = trunc i32 %t29 to i8
  %t35 = call i8 @llvm.ctpop.i8(i8 %t34)
  %t36 = and i8 %t35, 1
  %t37 = icmp eq i8 %t36, 0
  %t38 = load i64, ptr %t2
  %t39 = and i64 %t38, -2246
  %t40 = select i1 %t30, i64 64, i64 0
  %t41 = select i1 %t31, i64 128, i64 0
  %t42 = select i1 %t33, i64 2048, i64 0
  %t43 = select i1 %t37, i64 4, i64 0
  %t44 = or i64 %t40, %t41
  %t45 = or i64 %t44, %t42
  %t46 = or i64 %t45, %t43
  %t47 = select i1 %t32, i64 1, i64 0
  %t48 = or i64 %t46, %t47
  %t49 = or i64 %t48, %t39
  store i64 %t49, ptr %t2
  %t50 = zext i32 %t29 to i64
  %t51 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t52 = and i64 %t50, 4294967295
  store i64 %t52, ptr %t51
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198432, ptr %t53
  call void @x64_0000000000401020_backedge_container(ptr %st)
  ret void
}
define internal void @x64_0000000000401030__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198448
  %t8 = and i1 %t6, %t7
  br i1 %t8, label %x64entrycheck9, label %x64entryok9
x64entrycheck9:
  %t10 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t11 = load i64, ptr %t10
  %t12 = and i64 %t11, 15
  %t13 = icmp eq i64 %t12, 8
  %t14 = icmp eq i64 %t12, 0
  %t15 = or i1 %t13, %t14
  br i1 %t15, label %x64ok16, label %x64bad16
x64bad16:
  call void @__x64_trap(i64 4198448, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198448, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198448 [
    i64 4198499, label %L4198499
    i64 4198509, label %L4198509
    i64 4198514, label %L4198514
    i64 4198521, label %L4198521
  ]
L4198448:
  store i64 4198448, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t24 = load i64, ptr %t23
  %t25 = sub i64 %t24, 8
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t25, ptr %t26
  %t27 = add i64 0, 8
  %t28 = call ptr @x64_store_addr(ptr %st, i64 %t25, i64 %t27)
  call void @__x64_perm_write(i64 %t25, i64 %t27)
  store volatile i64 %t22,
 ptr %t28, align 1
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t30 = load i64, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t32 = load i64, ptr %t31
  %t33 = sub i64 %t32, 8
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t33, ptr %t34
  %t35 = add i64 0, 8
  %t36 = call ptr @x64_store_addr(ptr %st, i64 %t33, i64 %t35)
  call void @__x64_perm_write(i64 %t33, i64 %t35)
  store volatile i64 %t30,
 ptr %t36, align 1
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t38 = load i64, ptr %t37
  %t39 = add i64 0, 8
  %t40 = sub i64 %t38, %t39
  %t41 = icmp ult i64 %t38, %t39
  %t42 = icmp eq i64 %t40, 0
  %t43 = icmp slt i64 %t40, 0
  %t44 = xor i64 %t38, %t39
  %t45 = xor i64 %t38, %t40
  %t46 = and i64 %t44, %t45
  %t47 = icmp slt i64 %t46, 0
  %t48 = trunc i64 %t40 to i8
  %t49 = call i8 @llvm.ctpop.i8(i8 %t48)
  %t50 = and i8 %t49, 1
  %t51 = icmp eq i8 %t50, 0
  %t52 = load i64, ptr %t2
  %t53 = and i64 %t52, -2246
  %t54 = select i1 %t42, i64 64, i64 0
  %t55 = select i1 %t43, i64 128, i64 0
  %t56 = select i1 %t47, i64 2048, i64 0
  %t57 = select i1 %t51, i64 4, i64 0
  %t58 = or i64 %t54, %t55
  %t59 = or i64 %t58, %t56
  %t60 = or i64 %t59, %t57
  %t61 = select i1 %t41, i64 1, i64 0
  %t62 = or i64 %t60, %t61
  %t63 = or i64 %t62, %t53
  store i64 %t63, ptr %t2
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t40, ptr %t64
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t66 = load i64, ptr %t65
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t68 = load i64, ptr %t67
  %t69 = sub i64 %t68, 8
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t69, ptr %t70
  %t71 = add i64 0, 8
  %t72 = call ptr @x64_store_addr(ptr %st, i64 %t69, i64 %t71)
  call void @__x64_perm_write(i64 %t69, i64 %t71)
  %t73 = add i64 0, 4198459
  store volatile i64 %t73, ptr %t72, align 1
  %t74 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t73, ptr %t74
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198407, ptr %t75
  call void @x64_0000000000401007_backedge_call(ptr %st)
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t66, ptr %t76
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t78 = load i32, ptr %t77
  %t79 = zext i32 %t78 to i64
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t81 = and i64 %t79, 4294967295
  store i64 %t81, ptr %t80
  %t82 = add i64 0, 5
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t84 = and i64 %t82, 4294967295
  store i64 %t84, ptr %t83
  %t85 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t86 = load i64, ptr %t85
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t88 = load i64, ptr %t87
  %t89 = sub i64 %t88, 8
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t89, ptr %t90
  %t91 = add i64 0, 8
  %t92 = call ptr @x64_store_addr(ptr %st, i64 %t89, i64 %t91)
  call void @__x64_perm_write(i64 %t89, i64 %t91)
  %t93 = add i64 0, 4198471
  store volatile i64 %t93, ptr %t92, align 1
  %t94 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t93, ptr %t94
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198440, ptr %t95
  call void @x64_0000000000401028_backedge_entryA(ptr %st)
  %t96 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t86, ptr %t96
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t98 = load i32, ptr %t97
  %t99 = zext i32 %t98 to i64
  %t100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t101 = and i64 %t99, 4294967295
  store i64 %t101, ptr %t100
  %t102 = add i64 0, 4
  %t103 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t104 = and i64 %t102, 4294967295
  store i64 %t104, ptr %t103
  %t105 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t106 = load i64, ptr %t105
  %t107 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t108 = load i64, ptr %t107
  %t109 = sub i64 %t108, 8
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t109, ptr %t110
  %t111 = add i64 0, 8
  %t112 = call ptr @x64_store_addr(ptr %st, i64 %t109, i64 %t111)
  call void @__x64_perm_write(i64 %t109, i64 %t111)
  %t113 = add i64 0, 4198483
  store volatile i64 %t113, ptr %t112, align 1
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t113, ptr %t114
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198444, ptr %t115
  call void @x64_000000000040102c_backedge_entryB(ptr %st)
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t106, ptr %t116
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t118 = load i32, ptr %t117
  %t119 = zext i32 %t118 to i64
  %t120 = add i64 0, 15
  %t121 = trunc i64 %t119 to i32
  %t122 = trunc i64 %t120 to i32
  %t123 = sub i32 %t121, %t122
  %t124 = icmp ult i32 %t121, %t122
  %t125 = icmp eq i32 %t123, 0
  %t126 = icmp slt i32 %t123, 0
  %t127 = xor i32 %t121, %t122
  %t128 = xor i32 %t121, %t123
  %t129 = and i32 %t127, %t128
  %t130 = icmp slt i32 %t129, 0
  %t131 = trunc i32 %t123 to i8
  %t132 = call i8 @llvm.ctpop.i8(i8 %t131)
  %t133 = and i8 %t132, 1
  %t134 = icmp eq i8 %t133, 0
  %t135 = load i64, ptr %t2
  %t136 = and i64 %t135, -2246
  %t137 = select i1 %t125, i64 64, i64 0
  %t138 = select i1 %t126, i64 128, i64 0
  %t139 = select i1 %t130, i64 2048, i64 0
  %t140 = select i1 %t134, i64 4, i64 0
  %t141 = or i64 %t137, %t138
  %t142 = or i64 %t141, %t139
  %t143 = or i64 %t142, %t140
  %t144 = select i1 %t124, i64 1, i64 0
  %t145 = or i64 %t143, %t144
  %t146 = or i64 %t145, %t136
  store i64 %t146, ptr %t2
  %t147 = load i64, ptr %t2
  %t148 = and i64 %t147, 64
  %t149 = icmp ne i64 %t148, 0
  %t150 = zext i1 %t149 to i64
  %t151 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t152 = load i64, ptr %t151
  %t153 = and i64 %t150, 255
  %t154 = and i64 %t152, 18446744073709551360
  %t155 = or i64 %t153, %t154
  store i64 %t155, ptr %t151
  %t156 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t157 = load i32, ptr %t156
  %t158 = zext i32 %t157 to i64
  %t159 = add i64 0, 10
  %t160 = trunc i64 %t158 to i32
  %t161 = trunc i64 %t159 to i32
  %t162 = sub i32 %t160, %t161
  %t163 = icmp ult i32 %t160, %t161
  %t164 = icmp eq i32 %t162, 0
  %t165 = icmp slt i32 %t162, 0
  %t166 = xor i32 %t160, %t161
  %t167 = xor i32 %t160, %t162
  %t168 = and i32 %t166, %t167
  %t169 = icmp slt i32 %t168, 0
  %t170 = trunc i32 %t162 to i8
  %t171 = call i8 @llvm.ctpop.i8(i8 %t170)
  %t172 = and i8 %t171, 1
  %t173 = icmp eq i8 %t172, 0
  %t174 = load i64, ptr %t2
  %t175 = and i64 %t174, -2246
  %t176 = select i1 %t164, i64 64, i64 0
  %t177 = select i1 %t165, i64 128, i64 0
  %t178 = select i1 %t169, i64 2048, i64 0
  %t179 = select i1 %t173, i64 4, i64 0
  %t180 = or i64 %t176, %t177
  %t181 = or i64 %t180, %t178
  %t182 = or i64 %t181, %t179
  %t183 = select i1 %t163, i64 1, i64 0
  %t184 = or i64 %t182, %t183
  %t185 = or i64 %t184, %t175
  store i64 %t185, ptr %t2
  %t186 = load i64, ptr %t2
  %t187 = and i64 %t186, 64
  %t188 = icmp ne i64 %t187, 0
  %t189 = zext i1 %t188 to i64
  %t190 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t191 = load i64, ptr %t190
  %t192 = and i64 %t189, 255
  %t193 = and i64 %t191, 18446744073709551360
  %t194 = or i64 %t192, %t193
  store i64 %t194, ptr %t190
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t196 = load i8, ptr %t195
  %t197 = zext i8 %t196 to i64
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t199 = load i8, ptr %t198
  %t200 = zext i8 %t199 to i64
  %t201 = trunc i64 %t197 to i8
  %t202 = trunc i64 %t200 to i8
  %t203 = and i8 %t201, %t202
  %t204 = icmp eq i8 %t203, 0
  %t205 = icmp slt i8 %t203, 0
  %t206 = icmp eq i1 true, false
  %t207 = icmp eq i1 true, false
  %t208 = call i8 @llvm.ctpop.i8(i8 %t203)
  %t209 = and i8 %t208, 1
  %t210 = icmp eq i8 %t209, 0
  %t211 = load i64, ptr %t2
  %t212 = and i64 %t211, -2246
  %t213 = select i1 %t204, i64 64, i64 0
  %t214 = select i1 %t205, i64 128, i64 0
  %t215 = select i1 %t207, i64 2048, i64 0
  %t216 = select i1 %t210, i64 4, i64 0
  %t217 = or i64 %t213, %t214
  %t218 = or i64 %t217, %t215
  %t219 = or i64 %t218, %t216
  %t220 = select i1 %t206, i64 1, i64 0
  %t221 = or i64 %t219, %t220
  %t222 = or i64 %t221, %t212
  store i64 %t222, ptr %t2
  %t223 = load i64, ptr %t2
  %t224 = and i64 %t223, 64
  %t225 = icmp ne i64 %t224, 0
  br i1 %t225, label %L4198509, label %L4198499
L4198499:
  store i64 4198499, ptr %t1
  %t226 = add i64 0, 42
  %t227 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t228 = and i64 %t226, 4294967295
  store i64 %t228, ptr %t227
  %t229 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t230 = load i32, ptr %t229
  %t231 = zext i32 %t230 to i64
  %t232 = add i64 0, 12
  %t233 = trunc i64 %t231 to i32
  %t234 = trunc i64 %t232 to i32
  %t235 = sub i32 %t233, %t234
  %t236 = icmp ult i32 %t233, %t234
  %t237 = icmp eq i32 %t235, 0
  %t238 = icmp slt i32 %t235, 0
  %t239 = xor i32 %t233, %t234
  %t240 = xor i32 %t233, %t235
  %t241 = and i32 %t239, %t240
  %t242 = icmp slt i32 %t241, 0
  %t243 = trunc i32 %t235 to i8
  %t244 = call i8 @llvm.ctpop.i8(i8 %t243)
  %t245 = and i8 %t244, 1
  %t246 = icmp eq i8 %t245, 0
  %t247 = load i64, ptr %t2
  %t248 = and i64 %t247, -2246
  %t249 = select i1 %t237, i64 64, i64 0
  %t250 = select i1 %t238, i64 128, i64 0
  %t251 = select i1 %t242, i64 2048, i64 0
  %t252 = select i1 %t246, i64 4, i64 0
  %t253 = or i64 %t249, %t250
  %t254 = or i64 %t253, %t251
  %t255 = or i64 %t254, %t252
  %t256 = select i1 %t236, i64 1, i64 0
  %t257 = or i64 %t255, %t256
  %t258 = or i64 %t257, %t248
  store i64 %t258, ptr %t2
  %t259 = load i64, ptr %t2
  %t260 = and i64 %t259, 64
  %t261 = icmp ne i64 %t260, 0
  br i1 %t261, label %L4198514, label %L4198509
L4198509:
  store i64 4198509, ptr %t1
  %t262 = add i64 0, 1
  %t263 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t264 = and i64 %t262, 4294967295
  store i64 %t264, ptr %t263
  br label %L4198514
L4198514:
  store i64 4198514, ptr %t1
  %t265 = add i64 0, 60
  %t266 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t267 = and i64 %t265, 4294967295
  store i64 %t267, ptr %t266
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t269 = load i64, ptr %t268
  %t270 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t271 = load i64, ptr %t270
  %t272 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t273 = load i64, ptr %t272
  %t274 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t275 = load i64, ptr %t274
  %t276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t277 = load i64, ptr %t276
  %t278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t279 = load i64, ptr %t278
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t281 = load i64, ptr %t280
  %t282 = call i64 @__x64_syscall(ptr %st, i64 %t269, i64 %t271, i64 %t273, i64 %t275, i64 %t277, i64 %t279, i64 %t281)
  %t283 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t282, ptr %t283
  br label %L4198521
L4198521:
  store i64 4198521, ptr %t1
  br label %L4198521
}

; exported entry: load, relocate, construct, run the guest entry,
; destruct, and report rax (where the SysV exit status lives).
define i64 @_start() #0 {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  call void @x64_load_image()
  call void @x64_apply_relocs()
  call void @x64_apply_ifuncs()
  %t1 = call i64 @x64_init_stack()
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1, ptr %t2
  store i64 %t1, ptr @x64_boot_rsp
  %t3 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  store i64 514, ptr %t3
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 8
  store i64 895, ptr %t4
  %t5 = getelementptr %x64.state, ptr %st, i32 0, i32 9
  store i64 65535, ptr %t5
  %t6 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  store i64 8064, ptr %t6
  call void @x64_init_program()
  store i64 0, ptr @x64_boot_rsp
  store i64 %t1, ptr %t2
  %t7 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198448, ptr %t7
  call void @x64_0000000000401030__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
