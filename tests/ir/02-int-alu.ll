; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/aluops
; module 0: aluops at 0x0000000000400000
; the emitted module is target independent: LLVM picks the
; host backend (x86-64, wasm32, arm64, ...)

%x64.state = type { [16 x i64], i64, i64, i64, i64,
                            [16 x i128], [8 x i128], i64, i64, i64,
                            i64, i64 }

@x64_mem = global [12288 x i8] zeroinitializer, align 16
@x64_stack = global [8392704 x i8] zeroinitializer, align 16
@x64_heap = global [4194304 x i8] zeroinitializer, align 16
@x64_mmap = global [16777216 x i8] zeroinitializer, align 16
@x64_rt = global [65536 x i8] zeroinitializer, align 16

; guest window layout; the runtime reads these, so neither side
; has to repeat the numbers.
@x64_image_base = global i64 4194304, align 8
@x64_image_size = global i64 12288, align 8
@x64_image_phoff = global i64 64, align 8
@x64_image_phnum = global i64 5, align 8
@x64_image_phentsize = global i64 56, align 8
@x64_image_entry = global i64 4198400, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [7 x i8] c"\61\6c\75\6f\70\73\00", align 1
@x64_mod_names = global [1 x ptr] [ptr @x64_mod_name_0], align 8
@x64_mod_soname_0 = private unnamed_addr constant [1 x i8] c"\00", align 1
@x64_mod_soname = global [1 x ptr] [ptr @x64_mod_soname_0], align 8
@x64_mod_base = global [1 x i64] [i64 4194304], align 8
@x64_mod_size = global [1 x i64] [i64 12288], align 8
@x64_mod_preload = global [1 x i64] [i64 0], align 8

; exported symbols for dlsym (docs/m2-design.md 4.5).
@x64_sym_count = global i64 0, align 8
@x64_sym_names = global [0 x ptr] zeroinitializer, align 8
@x64_sym_addr = global [0 x i64] zeroinitializer, align 8
@x64_sym_mod = global [0 x i64] zeroinitializer, align 8
@x64_sym_kind = global [0 x i64] zeroinitializer, align 8

; diagnostic function table for the runtime (docs/m3-design.md 6.3).
@x64_diag_name_0 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 1, align 8
@x64_diag_fn_addr = global [1 x i64] [i64 4198400], align 8
@x64_diag_fn_size = global [1 x i64] [i64 178], align 8
@x64_diag_fn_name = global [1 x ptr] [ptr @x64_diag_name_0], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [380 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\00\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\80\21\00\00\00\00\00\00\00\00\00\00\40\00\38\00\05\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\7c\01\00\00\00\00\00\00\7c\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\b2\00\00\00\00\00\00\00\b2\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\08\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\58\01\00\00\00\00\00\00\58\01\40\00\00\00\00\00\58\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\96\ce\41\0e\5a\14\42\e4\ba\a9\be\64\99\f0\b5\56\c0\b6\3f\be", align 1
@x64_img_0_1 = private unnamed_addr constant [178 x i8] c"\55\48\89\e5\48\c7\45\f8\07\00\00\00\48\83\45\f8\23\48\83\6d\f8\0c\48\83\75\f8\55\48\81\65\f8\ff\00\00\00\48\81\4d\f8\00\01\00\00\48\83\45\f8\01\48\83\6d\f8\01\0f\b6\05\c4\0f\00\00\83\c0\38\88\05\bb\0f\00\00\48\8b\45\f8\88\45\f7\48\8b\45\f8\01\c0\89\45\f0\8b\05\a9\0f\00\00\89\45\ec\0f\b6\45\f7\48\01\45\f8\8b\45\f0\48\01\45\f8\8b\45\ec\48\98\48\01\45\f8\48\8b\45\f8\83\e0\04\48\85\c0\74\05\48\83\45\f8\08\48\81\7d\f8\39\30\00\00\75\08\48\c7\45\f8\01\00\00\00\48\8b\45\f8\48\89\05\64\0f\00\00\b8\3c\00\00\00\48\8b\55\f8\48\89\d7\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [8 x i8] c"\c8\00\00\00\f9\ff\ff\ff", align 1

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
@x64_win_size = global [32 x i64] [i64 12288, i64 4194304, i64 16777216, i64 65536, i64 8392704, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0], align 8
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
  %t3 = icmp ule i64 %width, 178
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 178, %width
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
  %t1 = getelementptr [12288 x i8], ptr @x64_mem, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t1, ptr align 1 @x64_img_0_0, i64 380, i1 false)
  %t2 = getelementptr [12288 x i8], ptr @x64_mem, i64 0, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 178, i1 false)
  %t3 = getelementptr [12288 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 8, i1 false)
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
@x64_dispatch_addr = private constant [5 x i64] [
    i64 4198400,
    i64 4198530,
    i64 4198535,
    i64 4198545,
    i64 4198553
], align 8
@x64_dispatch_fn = private constant [5 x ptr] [
    ptr @x64_0000000000401000__start,
    ptr @x64_0000000000401000__start,
    ptr @x64_0000000000401000__start,
    ptr @x64_0000000000401000__start,
    ptr @x64_0000000000401000__start
], align 8
@x64_dispatch_kind = private constant [5 x i8] [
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
  %t3 = phi i64 [ 5, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [5 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [5 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [5 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000__start(ptr %st) {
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
    i64 4198530, label %L4198530
    i64 4198535, label %L4198535
    i64 4198545, label %L4198545
    i64 4198553, label %L4198553
  ]
L4198400:
  store i64 4198400, ptr %t1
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t30 = load i64, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t30, ptr %t31
  %t32 = add i64 0, 7
  %t33 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t34 = load i64, ptr %t33
  %t35 = add i64 %t34, -8
  %t36 = add i64 0, 8
  %t37 = call ptr @x64_store_addr(ptr %st, i64 %t35, i64 %t36)
  call void @__x64_perm_write(i64 %t35, i64 %t36)
  store volatile i64 %t32, ptr %t37, align 1
  %t38 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t39 = load i64, ptr %t38
  %t40 = add i64 %t39, -8
  %t41 = call ptr @x64_addr(i64 %t40, i64 8)
  call void @__x64_perm_read(i64 %t40, i64 8)
  %t42 = load volatile i64, ptr %t41, align 1
  %t43 = add i64 0, 35
  %t44 = add i64 %t42, %t43
  %t45 = icmp ult i64 %t44, %t42
  %t46 = icmp eq i64 %t44, 0
  %t47 = icmp slt i64 %t44, 0
  %t48 = xor i64 %t42, %t44
  %t49 = xor i64 %t43, %t44
  %t50 = and i64 %t48, %t49
  %t51 = icmp slt i64 %t50, 0
  %t52 = trunc i64 %t44 to i8
  %t53 = call i8 @llvm.ctpop.i8(i8 %t52)
  %t54 = and i8 %t53, 1
  %t55 = icmp eq i8 %t54, 0
  %t56 = load i64, ptr %t2
  %t57 = and i64 %t56, -2246
  %t58 = select i1 %t46, i64 64, i64 0
  %t59 = select i1 %t47, i64 128, i64 0
  %t60 = select i1 %t51, i64 2048, i64 0
  %t61 = select i1 %t55, i64 4, i64 0
  %t62 = or i64 %t58, %t59
  %t63 = or i64 %t62, %t60
  %t64 = or i64 %t63, %t61
  %t65 = select i1 %t45, i64 1, i64 0
  %t66 = or i64 %t64, %t65
  %t67 = or i64 %t66, %t57
  store i64 %t67, ptr %t2
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t69 = load i64, ptr %t68
  %t70 = add i64 %t69, -8
  %t71 = add i64 0, 8
  %t72 = call ptr @x64_store_addr(ptr %st, i64 %t70, i64 %t71)
  call void @__x64_perm_write(i64 %t70, i64 %t71)
  store volatile i64 %t44, ptr %t72, align 1
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t74 = load i64, ptr %t73
  %t75 = add i64 %t74, -8
  %t76 = call ptr @x64_addr(i64 %t75, i64 8)
  call void @__x64_perm_read(i64 %t75, i64 8)
  %t77 = load volatile i64, ptr %t76, align 1
  %t78 = add i64 0, 12
  %t79 = sub i64 %t77, %t78
  %t80 = icmp ult i64 %t77, %t78
  %t81 = icmp eq i64 %t79, 0
  %t82 = icmp slt i64 %t79, 0
  %t83 = xor i64 %t77, %t78
  %t84 = xor i64 %t77, %t79
  %t85 = and i64 %t83, %t84
  %t86 = icmp slt i64 %t85, 0
  %t87 = trunc i64 %t79 to i8
  %t88 = call i8 @llvm.ctpop.i8(i8 %t87)
  %t89 = and i8 %t88, 1
  %t90 = icmp eq i8 %t89, 0
  %t91 = load i64, ptr %t2
  %t92 = and i64 %t91, -2246
  %t93 = select i1 %t81, i64 64, i64 0
  %t94 = select i1 %t82, i64 128, i64 0
  %t95 = select i1 %t86, i64 2048, i64 0
  %t96 = select i1 %t90, i64 4, i64 0
  %t97 = or i64 %t93, %t94
  %t98 = or i64 %t97, %t95
  %t99 = or i64 %t98, %t96
  %t100 = select i1 %t80, i64 1, i64 0
  %t101 = or i64 %t99, %t100
  %t102 = or i64 %t101, %t92
  store i64 %t102, ptr %t2
  %t103 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t104 = load i64, ptr %t103
  %t105 = add i64 %t104, -8
  %t106 = add i64 0, 8
  %t107 = call ptr @x64_store_addr(ptr %st, i64 %t105, i64 %t106)
  call void @__x64_perm_write(i64 %t105, i64 %t106)
  store volatile i64 %t79, ptr %t107, align 1
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t109 = load i64, ptr %t108
  %t110 = add i64 %t109, -8
  %t111 = call ptr @x64_addr(i64 %t110, i64 8)
  call void @__x64_perm_read(i64 %t110, i64 8)
  %t112 = load volatile i64, ptr %t111, align 1
  %t113 = add i64 0, 85
  %t114 = xor i64 %t112, %t113
  %t115 = icmp eq i64 %t114, 0
  %t116 = icmp slt i64 %t114, 0
  %t117 = icmp eq i1 true, false
  %t118 = icmp eq i1 true, false
  %t119 = trunc i64 %t114 to i8
  %t120 = call i8 @llvm.ctpop.i8(i8 %t119)
  %t121 = and i8 %t120, 1
  %t122 = icmp eq i8 %t121, 0
  %t123 = load i64, ptr %t2
  %t124 = and i64 %t123, -2246
  %t125 = select i1 %t115, i64 64, i64 0
  %t126 = select i1 %t116, i64 128, i64 0
  %t127 = select i1 %t118, i64 2048, i64 0
  %t128 = select i1 %t122, i64 4, i64 0
  %t129 = or i64 %t125, %t126
  %t130 = or i64 %t129, %t127
  %t131 = or i64 %t130, %t128
  %t132 = select i1 %t117, i64 1, i64 0
  %t133 = or i64 %t131, %t132
  %t134 = or i64 %t133, %t124
  store i64 %t134, ptr %t2
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t136 = load i64, ptr %t135
  %t137 = add i64 %t136, -8
  %t138 = add i64 0, 8
  %t139 = call ptr @x64_store_addr(ptr %st, i64 %t137, i64 %t138)
  call void @__x64_perm_write(i64 %t137, i64 %t138)
  store volatile i64 %t114, ptr %t139, align 1
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t141 = load i64, ptr %t140
  %t142 = add i64 %t141, -8
  %t143 = call ptr @x64_addr(i64 %t142, i64 8)
  call void @__x64_perm_read(i64 %t142, i64 8)
  %t144 = load volatile i64, ptr %t143, align 1
  %t145 = add i64 0, 255
  %t146 = and i64 %t144, %t145
  %t147 = icmp eq i64 %t146, 0
  %t148 = icmp slt i64 %t146, 0
  %t149 = icmp eq i1 true, false
  %t150 = icmp eq i1 true, false
  %t151 = trunc i64 %t146 to i8
  %t152 = call i8 @llvm.ctpop.i8(i8 %t151)
  %t153 = and i8 %t152, 1
  %t154 = icmp eq i8 %t153, 0
  %t155 = load i64, ptr %t2
  %t156 = and i64 %t155, -2246
  %t157 = select i1 %t147, i64 64, i64 0
  %t158 = select i1 %t148, i64 128, i64 0
  %t159 = select i1 %t150, i64 2048, i64 0
  %t160 = select i1 %t154, i64 4, i64 0
  %t161 = or i64 %t157, %t158
  %t162 = or i64 %t161, %t159
  %t163 = or i64 %t162, %t160
  %t164 = select i1 %t149, i64 1, i64 0
  %t165 = or i64 %t163, %t164
  %t166 = or i64 %t165, %t156
  store i64 %t166, ptr %t2
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t168 = load i64, ptr %t167
  %t169 = add i64 %t168, -8
  %t170 = add i64 0, 8
  %t171 = call ptr @x64_store_addr(ptr %st, i64 %t169, i64 %t170)
  call void @__x64_perm_write(i64 %t169, i64 %t170)
  store volatile i64 %t146, ptr %t171, align 1
  %t172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t173 = load i64, ptr %t172
  %t174 = add i64 %t173, -8
  %t175 = call ptr @x64_addr(i64 %t174, i64 8)
  call void @__x64_perm_read(i64 %t174, i64 8)
  %t176 = load volatile i64, ptr %t175, align 1
  %t177 = add i64 0, 256
  %t178 = or i64 %t176, %t177
  %t179 = icmp eq i64 %t178, 0
  %t180 = icmp slt i64 %t178, 0
  %t181 = icmp eq i1 true, false
  %t182 = icmp eq i1 true, false
  %t183 = trunc i64 %t178 to i8
  %t184 = call i8 @llvm.ctpop.i8(i8 %t183)
  %t185 = and i8 %t184, 1
  %t186 = icmp eq i8 %t185, 0
  %t187 = load i64, ptr %t2
  %t188 = and i64 %t187, -2246
  %t189 = select i1 %t179, i64 64, i64 0
  %t190 = select i1 %t180, i64 128, i64 0
  %t191 = select i1 %t182, i64 2048, i64 0
  %t192 = select i1 %t186, i64 4, i64 0
  %t193 = or i64 %t189, %t190
  %t194 = or i64 %t193, %t191
  %t195 = or i64 %t194, %t192
  %t196 = select i1 %t181, i64 1, i64 0
  %t197 = or i64 %t195, %t196
  %t198 = or i64 %t197, %t188
  store i64 %t198, ptr %t2
  %t199 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t200 = load i64, ptr %t199
  %t201 = add i64 %t200, -8
  %t202 = add i64 0, 8
  %t203 = call ptr @x64_store_addr(ptr %st, i64 %t201, i64 %t202)
  call void @__x64_perm_write(i64 %t201, i64 %t202)
  store volatile i64 %t178, ptr %t203, align 1
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t205 = load i64, ptr %t204
  %t206 = add i64 %t205, -8
  %t207 = call ptr @x64_addr(i64 %t206, i64 8)
  call void @__x64_perm_read(i64 %t206, i64 8)
  %t208 = load volatile i64, ptr %t207, align 1
  %t209 = add i64 0, 1
  %t210 = add i64 %t208, %t209
  %t211 = icmp ult i64 %t210, %t208
  %t212 = icmp eq i64 %t210, 0
  %t213 = icmp slt i64 %t210, 0
  %t214 = xor i64 %t208, %t210
  %t215 = xor i64 %t209, %t210
  %t216 = and i64 %t214, %t215
  %t217 = icmp slt i64 %t216, 0
  %t218 = trunc i64 %t210 to i8
  %t219 = call i8 @llvm.ctpop.i8(i8 %t218)
  %t220 = and i8 %t219, 1
  %t221 = icmp eq i8 %t220, 0
  %t222 = load i64, ptr %t2
  %t223 = and i64 %t222, -2246
  %t224 = select i1 %t212, i64 64, i64 0
  %t225 = select i1 %t213, i64 128, i64 0
  %t226 = select i1 %t217, i64 2048, i64 0
  %t227 = select i1 %t221, i64 4, i64 0
  %t228 = or i64 %t224, %t225
  %t229 = or i64 %t228, %t226
  %t230 = or i64 %t229, %t227
  %t231 = select i1 %t211, i64 1, i64 0
  %t232 = or i64 %t230, %t231
  %t233 = or i64 %t232, %t223
  store i64 %t233, ptr %t2
  %t234 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t235 = load i64, ptr %t234
  %t236 = add i64 %t235, -8
  %t237 = add i64 0, 8
  %t238 = call ptr @x64_store_addr(ptr %st, i64 %t236, i64 %t237)
  call void @__x64_perm_write(i64 %t236, i64 %t237)
  store volatile i64 %t210, ptr %t238, align 1
  %t239 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t240 = load i64, ptr %t239
  %t241 = add i64 %t240, -8
  %t242 = call ptr @x64_addr(i64 %t241, i64 8)
  call void @__x64_perm_read(i64 %t241, i64 8)
  %t243 = load volatile i64, ptr %t242, align 1
  %t244 = add i64 0, 1
  %t245 = sub i64 %t243, %t244
  %t246 = icmp ult i64 %t243, %t244
  %t247 = icmp eq i64 %t245, 0
  %t248 = icmp slt i64 %t245, 0
  %t249 = xor i64 %t243, %t244
  %t250 = xor i64 %t243, %t245
  %t251 = and i64 %t249, %t250
  %t252 = icmp slt i64 %t251, 0
  %t253 = trunc i64 %t245 to i8
  %t254 = call i8 @llvm.ctpop.i8(i8 %t253)
  %t255 = and i8 %t254, 1
  %t256 = icmp eq i8 %t255, 0
  %t257 = load i64, ptr %t2
  %t258 = and i64 %t257, -2246
  %t259 = select i1 %t247, i64 64, i64 0
  %t260 = select i1 %t248, i64 128, i64 0
  %t261 = select i1 %t252, i64 2048, i64 0
  %t262 = select i1 %t256, i64 4, i64 0
  %t263 = or i64 %t259, %t260
  %t264 = or i64 %t263, %t261
  %t265 = or i64 %t264, %t262
  %t266 = select i1 %t246, i64 1, i64 0
  %t267 = or i64 %t265, %t266
  %t268 = or i64 %t267, %t258
  store i64 %t268, ptr %t2
  %t269 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t270 = load i64, ptr %t269
  %t271 = add i64 %t270, -8
  %t272 = add i64 0, 8
  %t273 = call ptr @x64_store_addr(ptr %st, i64 %t271, i64 %t272)
  call void @__x64_perm_write(i64 %t271, i64 %t272)
  store volatile i64 %t245, ptr %t273, align 1
  %t274 = add i64 0, 4202496
  %t275 = call ptr @x64_addr(i64 %t274, i64 1)
  call void @__x64_perm_read(i64 %t274, i64 1)
  %t276 = load volatile i8, ptr %t275, align 1
  %t277 = zext i8 %t276 to i64
  %t278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t279 = and i64 %t277, 4294967295
  store i64 %t279, ptr %t278
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t281 = load i32, ptr %t280
  %t282 = zext i32 %t281 to i64
  %t283 = add i64 0, 56
  %t284 = trunc i64 %t282 to i32
  %t285 = trunc i64 %t283 to i32
  %t286 = add i32 %t284, %t285
  %t287 = icmp ult i32 %t286, %t284
  %t288 = icmp eq i32 %t286, 0
  %t289 = icmp slt i32 %t286, 0
  %t290 = xor i32 %t284, %t286
  %t291 = xor i32 %t285, %t286
  %t292 = and i32 %t290, %t291
  %t293 = icmp slt i32 %t292, 0
  %t294 = trunc i32 %t286 to i8
  %t295 = call i8 @llvm.ctpop.i8(i8 %t294)
  %t296 = and i8 %t295, 1
  %t297 = icmp eq i8 %t296, 0
  %t298 = load i64, ptr %t2
  %t299 = and i64 %t298, -2246
  %t300 = select i1 %t288, i64 64, i64 0
  %t301 = select i1 %t289, i64 128, i64 0
  %t302 = select i1 %t293, i64 2048, i64 0
  %t303 = select i1 %t297, i64 4, i64 0
  %t304 = or i64 %t300, %t301
  %t305 = or i64 %t304, %t302
  %t306 = or i64 %t305, %t303
  %t307 = select i1 %t287, i64 1, i64 0
  %t308 = or i64 %t306, %t307
  %t309 = or i64 %t308, %t299
  store i64 %t309, ptr %t2
  %t310 = zext i32 %t286 to i64
  %t311 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t312 = and i64 %t310, 4294967295
  store i64 %t312, ptr %t311
  %t313 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t314 = load i8, ptr %t313
  %t315 = zext i8 %t314 to i64
  %t316 = add i64 0, 4202496
  %t317 = add i64 0, 1
  %t318 = call ptr @x64_store_addr(ptr %st, i64 %t316, i64 %t317)
  call void @__x64_perm_write(i64 %t316, i64 %t317)
  %t319 = trunc i64 %t315 to i8
  store volatile i8 %t319, ptr %t318, align 1
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t321 = load i64, ptr %t320
  %t322 = add i64 %t321, -8
  %t323 = call ptr @x64_addr(i64 %t322, i64 8)
  call void @__x64_perm_read(i64 %t322, i64 8)
  %t324 = load volatile i64, ptr %t323, align 1
  %t325 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t324, ptr %t325
  %t326 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t327 = load i8, ptr %t326
  %t328 = zext i8 %t327 to i64
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t330 = load i64, ptr %t329
  %t331 = add i64 %t330, -9
  %t332 = add i64 0, 1
  %t333 = call ptr @x64_store_addr(ptr %st, i64 %t331, i64 %t332)
  call void @__x64_perm_write(i64 %t331, i64 %t332)
  %t334 = trunc i64 %t328 to i8
  store volatile i8 %t334, ptr %t333, align 1
  %t335 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t336 = load i64, ptr %t335
  %t337 = add i64 %t336, -8
  %t338 = call ptr @x64_addr(i64 %t337, i64 8)
  call void @__x64_perm_read(i64 %t337, i64 8)
  %t339 = load volatile i64, ptr %t338, align 1
  %t340 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t339, ptr %t340
  %t341 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t342 = load i32, ptr %t341
  %t343 = zext i32 %t342 to i64
  %t344 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t345 = load i32, ptr %t344
  %t346 = zext i32 %t345 to i64
  %t347 = trunc i64 %t343 to i32
  %t348 = trunc i64 %t346 to i32
  %t349 = add i32 %t347, %t348
  %t350 = icmp ult i32 %t349, %t347
  %t351 = icmp eq i32 %t349, 0
  %t352 = icmp slt i32 %t349, 0
  %t353 = xor i32 %t347, %t349
  %t354 = xor i32 %t348, %t349
  %t355 = and i32 %t353, %t354
  %t356 = icmp slt i32 %t355, 0
  %t357 = trunc i32 %t349 to i8
  %t358 = call i8 @llvm.ctpop.i8(i8 %t357)
  %t359 = and i8 %t358, 1
  %t360 = icmp eq i8 %t359, 0
  %t361 = load i64, ptr %t2
  %t362 = and i64 %t361, -2246
  %t363 = select i1 %t351, i64 64, i64 0
  %t364 = select i1 %t352, i64 128, i64 0
  %t365 = select i1 %t356, i64 2048, i64 0
  %t366 = select i1 %t360, i64 4, i64 0
  %t367 = or i64 %t363, %t364
  %t368 = or i64 %t367, %t365
  %t369 = or i64 %t368, %t366
  %t370 = select i1 %t350, i64 1, i64 0
  %t371 = or i64 %t369, %t370
  %t372 = or i64 %t371, %t362
  store i64 %t372, ptr %t2
  %t373 = zext i32 %t349 to i64
  %t374 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t375 = and i64 %t373, 4294967295
  store i64 %t375, ptr %t374
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t377 = load i32, ptr %t376
  %t378 = zext i32 %t377 to i64
  %t379 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t380 = load i64, ptr %t379
  %t381 = add i64 %t380, -16
  %t382 = add i64 0, 4
  %t383 = call ptr @x64_store_addr(ptr %st, i64 %t381, i64 %t382)
  call void @__x64_perm_write(i64 %t381, i64 %t382)
  %t384 = trunc i64 %t378 to i32
  store volatile i32 %t384, ptr %t383, align 1
  %t385 = add i64 0, 4202500
  %t386 = call ptr @x64_addr(i64 %t385, i64 4)
  call void @__x64_perm_read(i64 %t385, i64 4)
  %t387 = load volatile i32, ptr %t386, align 1
  %t388 = zext i32 %t387 to i64
  %t389 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t390 = and i64 %t388, 4294967295
  store i64 %t390, ptr %t389
  %t391 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t392 = load i32, ptr %t391
  %t393 = zext i32 %t392 to i64
  %t394 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t395 = load i64, ptr %t394
  %t396 = add i64 %t395, -20
  %t397 = add i64 0, 4
  %t398 = call ptr @x64_store_addr(ptr %st, i64 %t396, i64 %t397)
  call void @__x64_perm_write(i64 %t396, i64 %t397)
  %t399 = trunc i64 %t393 to i32
  store volatile i32 %t399, ptr %t398, align 1
  %t400 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t401 = load i64, ptr %t400
  %t402 = add i64 %t401, -9
  %t403 = call ptr @x64_addr(i64 %t402, i64 1)
  call void @__x64_perm_read(i64 %t402, i64 1)
  %t404 = load volatile i8, ptr %t403, align 1
  %t405 = zext i8 %t404 to i64
  %t406 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t407 = and i64 %t405, 4294967295
  store i64 %t407, ptr %t406
  %t408 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t409 = load i64, ptr %t408
  %t410 = add i64 %t409, -8
  %t411 = call ptr @x64_addr(i64 %t410, i64 8)
  call void @__x64_perm_read(i64 %t410, i64 8)
  %t412 = load volatile i64, ptr %t411, align 1
  %t413 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t414 = load i64, ptr %t413
  %t415 = add i64 %t412, %t414
  %t416 = icmp ult i64 %t415, %t412
  %t417 = icmp eq i64 %t415, 0
  %t418 = icmp slt i64 %t415, 0
  %t419 = xor i64 %t412, %t415
  %t420 = xor i64 %t414, %t415
  %t421 = and i64 %t419, %t420
  %t422 = icmp slt i64 %t421, 0
  %t423 = trunc i64 %t415 to i8
  %t424 = call i8 @llvm.ctpop.i8(i8 %t423)
  %t425 = and i8 %t424, 1
  %t426 = icmp eq i8 %t425, 0
  %t427 = load i64, ptr %t2
  %t428 = and i64 %t427, -2246
  %t429 = select i1 %t417, i64 64, i64 0
  %t430 = select i1 %t418, i64 128, i64 0
  %t431 = select i1 %t422, i64 2048, i64 0
  %t432 = select i1 %t426, i64 4, i64 0
  %t433 = or i64 %t429, %t430
  %t434 = or i64 %t433, %t431
  %t435 = or i64 %t434, %t432
  %t436 = select i1 %t416, i64 1, i64 0
  %t437 = or i64 %t435, %t436
  %t438 = or i64 %t437, %t428
  store i64 %t438, ptr %t2
  %t439 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t440 = load i64, ptr %t439
  %t441 = add i64 %t440, -8
  %t442 = add i64 0, 8
  %t443 = call ptr @x64_store_addr(ptr %st, i64 %t441, i64 %t442)
  call void @__x64_perm_write(i64 %t441, i64 %t442)
  store volatile i64 %t415, ptr %t443, align 1
  %t444 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t445 = load i64, ptr %t444
  %t446 = add i64 %t445, -16
  %t447 = call ptr @x64_addr(i64 %t446, i64 4)
  call void @__x64_perm_read(i64 %t446, i64 4)
  %t448 = load volatile i32, ptr %t447, align 1
  %t449 = zext i32 %t448 to i64
  %t450 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t451 = and i64 %t449, 4294967295
  store i64 %t451, ptr %t450
  %t452 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t453 = load i64, ptr %t452
  %t454 = add i64 %t453, -8
  %t455 = call ptr @x64_addr(i64 %t454, i64 8)
  call void @__x64_perm_read(i64 %t454, i64 8)
  %t456 = load volatile i64, ptr %t455, align 1
  %t457 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t458 = load i64, ptr %t457
  %t459 = add i64 %t456, %t458
  %t460 = icmp ult i64 %t459, %t456
  %t461 = icmp eq i64 %t459, 0
  %t462 = icmp slt i64 %t459, 0
  %t463 = xor i64 %t456, %t459
  %t464 = xor i64 %t458, %t459
  %t465 = and i64 %t463, %t464
  %t466 = icmp slt i64 %t465, 0
  %t467 = trunc i64 %t459 to i8
  %t468 = call i8 @llvm.ctpop.i8(i8 %t467)
  %t469 = and i8 %t468, 1
  %t470 = icmp eq i8 %t469, 0
  %t471 = load i64, ptr %t2
  %t472 = and i64 %t471, -2246
  %t473 = select i1 %t461, i64 64, i64 0
  %t474 = select i1 %t462, i64 128, i64 0
  %t475 = select i1 %t466, i64 2048, i64 0
  %t476 = select i1 %t470, i64 4, i64 0
  %t477 = or i64 %t473, %t474
  %t478 = or i64 %t477, %t475
  %t479 = or i64 %t478, %t476
  %t480 = select i1 %t460, i64 1, i64 0
  %t481 = or i64 %t479, %t480
  %t482 = or i64 %t481, %t472
  store i64 %t482, ptr %t2
  %t483 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t484 = load i64, ptr %t483
  %t485 = add i64 %t484, -8
  %t486 = add i64 0, 8
  %t487 = call ptr @x64_store_addr(ptr %st, i64 %t485, i64 %t486)
  call void @__x64_perm_write(i64 %t485, i64 %t486)
  store volatile i64 %t459, ptr %t487, align 1
  %t488 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t489 = load i64, ptr %t488
  %t490 = add i64 %t489, -20
  %t491 = call ptr @x64_addr(i64 %t490, i64 4)
  call void @__x64_perm_read(i64 %t490, i64 4)
  %t492 = load volatile i32, ptr %t491, align 1
  %t493 = zext i32 %t492 to i64
  %t494 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t495 = and i64 %t493, 4294967295
  store i64 %t495, ptr %t494
  %t496 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t497 = load i64, ptr %t496
  %t498 = trunc i64 %t497 to i32
  %t499 = sext i32 %t498 to i64
  %t500 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t499, ptr %t500
  %t501 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t502 = load i64, ptr %t501
  %t503 = add i64 %t502, -8
  %t504 = call ptr @x64_addr(i64 %t503, i64 8)
  call void @__x64_perm_read(i64 %t503, i64 8)
  %t505 = load volatile i64, ptr %t504, align 1
  %t506 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t507 = load i64, ptr %t506
  %t508 = add i64 %t505, %t507
  %t509 = icmp ult i64 %t508, %t505
  %t510 = icmp eq i64 %t508, 0
  %t511 = icmp slt i64 %t508, 0
  %t512 = xor i64 %t505, %t508
  %t513 = xor i64 %t507, %t508
  %t514 = and i64 %t512, %t513
  %t515 = icmp slt i64 %t514, 0
  %t516 = trunc i64 %t508 to i8
  %t517 = call i8 @llvm.ctpop.i8(i8 %t516)
  %t518 = and i8 %t517, 1
  %t519 = icmp eq i8 %t518, 0
  %t520 = load i64, ptr %t2
  %t521 = and i64 %t520, -2246
  %t522 = select i1 %t510, i64 64, i64 0
  %t523 = select i1 %t511, i64 128, i64 0
  %t524 = select i1 %t515, i64 2048, i64 0
  %t525 = select i1 %t519, i64 4, i64 0
  %t526 = or i64 %t522, %t523
  %t527 = or i64 %t526, %t524
  %t528 = or i64 %t527, %t525
  %t529 = select i1 %t509, i64 1, i64 0
  %t530 = or i64 %t528, %t529
  %t531 = or i64 %t530, %t521
  store i64 %t531, ptr %t2
  %t532 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t533 = load i64, ptr %t532
  %t534 = add i64 %t533, -8
  %t535 = add i64 0, 8
  %t536 = call ptr @x64_store_addr(ptr %st, i64 %t534, i64 %t535)
  call void @__x64_perm_write(i64 %t534, i64 %t535)
  store volatile i64 %t508, ptr %t536, align 1
  %t537 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t538 = load i64, ptr %t537
  %t539 = add i64 %t538, -8
  %t540 = call ptr @x64_addr(i64 %t539, i64 8)
  call void @__x64_perm_read(i64 %t539, i64 8)
  %t541 = load volatile i64, ptr %t540, align 1
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t541, ptr %t542
  %t543 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t544 = load i32, ptr %t543
  %t545 = zext i32 %t544 to i64
  %t546 = add i64 0, 4
  %t547 = trunc i64 %t545 to i32
  %t548 = trunc i64 %t546 to i32
  %t549 = and i32 %t547, %t548
  %t550 = icmp eq i32 %t549, 0
  %t551 = icmp slt i32 %t549, 0
  %t552 = icmp eq i1 true, false
  %t553 = icmp eq i1 true, false
  %t554 = trunc i32 %t549 to i8
  %t555 = call i8 @llvm.ctpop.i8(i8 %t554)
  %t556 = and i8 %t555, 1
  %t557 = icmp eq i8 %t556, 0
  %t558 = load i64, ptr %t2
  %t559 = and i64 %t558, -2246
  %t560 = select i1 %t550, i64 64, i64 0
  %t561 = select i1 %t551, i64 128, i64 0
  %t562 = select i1 %t553, i64 2048, i64 0
  %t563 = select i1 %t557, i64 4, i64 0
  %t564 = or i64 %t560, %t561
  %t565 = or i64 %t564, %t562
  %t566 = or i64 %t565, %t563
  %t567 = select i1 %t552, i64 1, i64 0
  %t568 = or i64 %t566, %t567
  %t569 = or i64 %t568, %t559
  store i64 %t569, ptr %t2
  %t570 = zext i32 %t549 to i64
  %t571 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t572 = and i64 %t570, 4294967295
  store i64 %t572, ptr %t571
  %t573 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t574 = load i64, ptr %t573
  %t575 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t576 = load i64, ptr %t575
  %t577 = and i64 %t574, %t576
  %t578 = icmp eq i64 %t577, 0
  %t579 = icmp slt i64 %t577, 0
  %t580 = icmp eq i1 true, false
  %t581 = icmp eq i1 true, false
  %t582 = trunc i64 %t577 to i8
  %t583 = call i8 @llvm.ctpop.i8(i8 %t582)
  %t584 = and i8 %t583, 1
  %t585 = icmp eq i8 %t584, 0
  %t586 = load i64, ptr %t2
  %t587 = and i64 %t586, -2246
  %t588 = select i1 %t578, i64 64, i64 0
  %t589 = select i1 %t579, i64 128, i64 0
  %t590 = select i1 %t581, i64 2048, i64 0
  %t591 = select i1 %t585, i64 4, i64 0
  %t592 = or i64 %t588, %t589
  %t593 = or i64 %t592, %t590
  %t594 = or i64 %t593, %t591
  %t595 = select i1 %t580, i64 1, i64 0
  %t596 = or i64 %t594, %t595
  %t597 = or i64 %t596, %t587
  store i64 %t597, ptr %t2
  %t598 = load i64, ptr %t2
  %t599 = and i64 %t598, 64
  %t600 = icmp ne i64 %t599, 0
  br i1 %t600, label %L4198535, label %L4198530
L4198530:
  store i64 4198530, ptr %t1
  %t601 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t602 = load i64, ptr %t601
  %t603 = add i64 %t602, -8
  %t604 = call ptr @x64_addr(i64 %t603, i64 8)
  call void @__x64_perm_read(i64 %t603, i64 8)
  %t605 = load volatile i64, ptr %t604, align 1
  %t606 = add i64 0, 8
  %t607 = add i64 %t605, %t606
  %t608 = icmp ult i64 %t607, %t605
  %t609 = icmp eq i64 %t607, 0
  %t610 = icmp slt i64 %t607, 0
  %t611 = xor i64 %t605, %t607
  %t612 = xor i64 %t606, %t607
  %t613 = and i64 %t611, %t612
  %t614 = icmp slt i64 %t613, 0
  %t615 = trunc i64 %t607 to i8
  %t616 = call i8 @llvm.ctpop.i8(i8 %t615)
  %t617 = and i8 %t616, 1
  %t618 = icmp eq i8 %t617, 0
  %t619 = load i64, ptr %t2
  %t620 = and i64 %t619, -2246
  %t621 = select i1 %t609, i64 64, i64 0
  %t622 = select i1 %t610, i64 128, i64 0
  %t623 = select i1 %t614, i64 2048, i64 0
  %t624 = select i1 %t618, i64 4, i64 0
  %t625 = or i64 %t621, %t622
  %t626 = or i64 %t625, %t623
  %t627 = or i64 %t626, %t624
  %t628 = select i1 %t608, i64 1, i64 0
  %t629 = or i64 %t627, %t628
  %t630 = or i64 %t629, %t620
  store i64 %t630, ptr %t2
  %t631 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t632 = load i64, ptr %t631
  %t633 = add i64 %t632, -8
  %t634 = add i64 0, 8
  %t635 = call ptr @x64_store_addr(ptr %st, i64 %t633, i64 %t634)
  call void @__x64_perm_write(i64 %t633, i64 %t634)
  store volatile i64 %t607, ptr %t635, align 1
  br label %L4198535
L4198535:
  store i64 4198535, ptr %t1
  %t636 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t637 = load i64, ptr %t636
  %t638 = add i64 %t637, -8
  %t639 = call ptr @x64_addr(i64 %t638, i64 8)
  call void @__x64_perm_read(i64 %t638, i64 8)
  %t640 = load volatile i64, ptr %t639, align 1
  %t641 = add i64 0, 12345
  %t642 = sub i64 %t640, %t641
  %t643 = icmp ult i64 %t640, %t641
  %t644 = icmp eq i64 %t642, 0
  %t645 = icmp slt i64 %t642, 0
  %t646 = xor i64 %t640, %t641
  %t647 = xor i64 %t640, %t642
  %t648 = and i64 %t646, %t647
  %t649 = icmp slt i64 %t648, 0
  %t650 = trunc i64 %t642 to i8
  %t651 = call i8 @llvm.ctpop.i8(i8 %t650)
  %t652 = and i8 %t651, 1
  %t653 = icmp eq i8 %t652, 0
  %t654 = load i64, ptr %t2
  %t655 = and i64 %t654, -2246
  %t656 = select i1 %t644, i64 64, i64 0
  %t657 = select i1 %t645, i64 128, i64 0
  %t658 = select i1 %t649, i64 2048, i64 0
  %t659 = select i1 %t653, i64 4, i64 0
  %t660 = or i64 %t656, %t657
  %t661 = or i64 %t660, %t658
  %t662 = or i64 %t661, %t659
  %t663 = select i1 %t643, i64 1, i64 0
  %t664 = or i64 %t662, %t663
  %t665 = or i64 %t664, %t655
  store i64 %t665, ptr %t2
  %t666 = load i64, ptr %t2
  %t667 = and i64 %t666, 64
  %t668 = icmp ne i64 %t667, 0
  %t669 = xor i1 %t668, true
  br i1 %t669, label %L4198553, label %L4198545
L4198545:
  store i64 4198545, ptr %t1
  %t670 = add i64 0, 1
  %t671 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t672 = load i64, ptr %t671
  %t673 = add i64 %t672, -8
  %t674 = add i64 0, 8
  %t675 = call ptr @x64_store_addr(ptr %st, i64 %t673, i64 %t674)
  call void @__x64_perm_write(i64 %t673, i64 %t674)
  store volatile i64 %t670, ptr %t675, align 1
  br label %L4198553
L4198553:
  store i64 4198553, ptr %t1
  %t676 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t677 = load i64, ptr %t676
  %t678 = add i64 %t677, -8
  %t679 = call ptr @x64_addr(i64 %t678, i64 8)
  call void @__x64_perm_read(i64 %t678, i64 8)
  %t680 = load volatile i64, ptr %t679, align 1
  %t681 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t680, ptr %t681
  %t682 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t683 = load i64, ptr %t682
  %t684 = add i64 0, 4202504
  %t685 = add i64 0, 8
  %t686 = call ptr @x64_store_addr(ptr %st, i64 %t684, i64 %t685)
  call void @__x64_perm_write(i64 %t684, i64 %t685)
  store volatile i64 %t683, ptr %t686, align 1
  %t687 = add i64 0, 60
  %t688 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t689 = and i64 %t687, 4294967295
  store i64 %t689, ptr %t688
  %t690 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t691 = load i64, ptr %t690
  %t692 = add i64 %t691, -8
  %t693 = call ptr @x64_addr(i64 %t692, i64 8)
  call void @__x64_perm_read(i64 %t692, i64 8)
  %t694 = load volatile i64, ptr %t693, align 1
  %t695 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t694, ptr %t695
  %t696 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t697 = load i64, ptr %t696
  %t698 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t697, ptr %t698
  %t699 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t700 = load i64, ptr %t699
  %t701 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t702 = load i64, ptr %t701
  %t703 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t704 = load i64, ptr %t703
  %t705 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t706 = load i64, ptr %t705
  %t707 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t708 = load i64, ptr %t707
  %t709 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t710 = load i64, ptr %t709
  %t711 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t712 = load i64, ptr %t711
  %t713 = call i64 @__x64_syscall(ptr %st, i64 %t700, i64 %t702, i64 %t704, i64 %t706, i64 %t708, i64 %t710, i64 %t712)
  %t714 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t713, ptr %t714
  call void @__x64_trap(i64 4198578, i64 1)
  unreachable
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
  store i64 4198400, ptr %t7
  call void @x64_0000000000401000__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
