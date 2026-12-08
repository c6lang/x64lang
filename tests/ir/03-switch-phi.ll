; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/jumptable
; module 0: jumptable at 0x0000000000400000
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
@x64_image_entry = global i64 4198437, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [10 x i8] c"\6a\75\6d\70\74\61\62\6c\65\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [10 x i8] c"\6a\74\5f\73\77\69\74\63\68\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [8 x i8] c"\6a\74\5f\74\61\69\6c\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr = global [3 x i64] [i64 4198400, i64 4198425, i64 4198437], align 8
@x64_diag_fn_size = global [3 x i64] [i64 25, i64 12, i64 71], align 8
@x64_diag_fn_name = global [3 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [380 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\25\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\d8\21\00\00\00\00\00\00\00\00\00\00\40\00\38\00\05\00\40\00\08\00\07\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\7c\01\00\00\00\00\00\00\7c\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\6c\00\00\00\00\00\00\00\6c\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\10\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\58\01\00\00\00\00\00\00\58\01\40\00\00\00\00\00\58\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\9e\74\50\b7\a4\f3\d8\bb\c3\1c\81\a6\2f\a9\38\72\9d\9b\fc\fd", align 1
@x64_img_0_1 = private unnamed_addr constant [108 x i8] c"\4c\8d\15\f9\0f\00\00\49\63\04\ba\4c\01\d0\ff\e0\90\b8\0b\00\00\00\eb\00\c3\b8\07\00\00\00\90\b8\1f\00\00\00\c3\53\bf\00\00\00\00\e8\d0\ff\ff\ff\48\89\c3\bf\01\00\00\00\e8\c3\ff\ff\ff\48\01\c3\bf\02\00\00\00\e8\b6\ff\ff\ff\48\01\c3\bf\03\00\00\00\e8\a9\ff\ff\ff\48\01\c3\e8\ba\ff\ff\ff\48\8d\3c\03\b8\3c\00\00\00\0f\05\eb\fe", align 1
@x64_img_0_2 = private unnamed_addr constant [16 x i8] c"\11\f0\ff\ff\11\f0\ff\ff\1f\f0\ff\ff\11\f0\ff\ff", align 1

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
  %t3 = icmp ule i64 %width, 108
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 108, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 108, i1 false)
  %t3 = getelementptr [12288 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 16, i1 false)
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
@x64_dispatch_addr = private constant [8 x i64] [
    i64 4198400,
    i64 4198416,
    i64 4198417,
    i64 4198424,
    i64 4198425,
    i64 4198431,
    i64 4198437,
    i64 4198506
], align 8
@x64_dispatch_fn = private constant [8 x ptr] [
    ptr @x64_0000000000401000_jt_switch,
    ptr @x64_0000000000401000_jt_switch,
    ptr @x64_0000000000401000_jt_switch,
    ptr @x64_0000000000401000_jt_switch,
    ptr @x64_0000000000401019_jt_tail,
    ptr @x64_0000000000401019_jt_tail,
    ptr @x64_0000000000401025__start,
    ptr @x64_0000000000401025__start
], align 8
@x64_dispatch_kind = private constant [8 x i8] [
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
  %t3 = phi i64 [ 8, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [8 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [8 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [8 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_jt_switch(ptr %st) {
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
    i64 4198416, label %L4198416
    i64 4198417, label %L4198417
    i64 4198424, label %L4198424
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = add i64 0, 4202496
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  store i64 %t21, ptr %t22
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t24 = load i64, ptr %t23
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t26 = load i64, ptr %t25
  %t27 = mul i64 %t26, 4
  %t28 = add i64 %t24, %t27
  %t29 = call ptr @x64_addr(i64 %t28, i64 4)
  call void @__x64_perm_read(i64 %t28, i64 4)
  %t30 = load volatile i32, ptr %t29, align 1
  %t31 = zext i32 %t30 to i64
  %t32 = trunc i64 %t31 to i32
  %t33 = sext i32 %t32 to i64
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t33, ptr %t34
  %t35 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t36 = load i64, ptr %t35
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t38 = load i64, ptr %t37
  %t39 = add i64 %t36, %t38
  %t40 = icmp ult i64 %t39, %t36
  %t41 = icmp eq i64 %t39, 0
  %t42 = icmp slt i64 %t39, 0
  %t43 = xor i64 %t36, %t39
  %t44 = xor i64 %t38, %t39
  %t45 = and i64 %t43, %t44
  %t46 = icmp slt i64 %t45, 0
  %t47 = trunc i64 %t39 to i8
  %t48 = call i8 @llvm.ctpop.i8(i8 %t47)
  %t49 = and i8 %t48, 1
  %t50 = icmp eq i8 %t49, 0
  %t51 = load i64, ptr %t2
  %t52 = and i64 %t51, -2246
  %t53 = select i1 %t41, i64 64, i64 0
  %t54 = select i1 %t42, i64 128, i64 0
  %t55 = select i1 %t46, i64 2048, i64 0
  %t56 = select i1 %t50, i64 4, i64 0
  %t57 = or i64 %t53, %t54
  %t58 = or i64 %t57, %t55
  %t59 = or i64 %t58, %t56
  %t60 = select i1 %t40, i64 1, i64 0
  %t61 = or i64 %t59, %t60
  %t62 = or i64 %t61, %t52
  store i64 %t62, ptr %t2
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t39, ptr %t63
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t65 = load i64, ptr %t64
  call void @__x64_call(i64 %t65, ptr %st)
  ret void
L4198416:
  store i64 4198416, ptr %t1
  br label %L4198417
L4198417:
  store i64 4198417, ptr %t1
  %t66 = add i64 0, 11
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t68 = and i64 %t66, 4294967295
  store i64 %t68, ptr %t67
  br label %L4198424
L4198424:
  store i64 4198424, ptr %t1
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t70 = load i64, ptr %t69
  %t71 = icmp eq i64 %t70, 0
  br i1 %t71, label %x64flat72, label %x64frame72
x64flat72:
  ret void
x64frame72:
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t74 = load i64, ptr %t73
  %t75 = call ptr @x64_addr(i64 %t74, i64 8)
  call void @__x64_perm_read(i64 %t74, i64 8)
  %t76 = load volatile i64, ptr %t75, align 1
  %t77 = icmp eq i64 %t76, %t70
  %t78 = icmp eq i64 %t70, -1
  %t79 = or i1 %t77, %t78
  br i1 %t79, label %x64ok80, label %x64bad80
x64bad80:
  call void @__x64_trap(i64 4198424, i64 8)
  unreachable
x64ok80:
  %t81 = add i64 %t74, 8
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t81, ptr %t82
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t76, ptr %t83
  ret void
}
define internal void @x64_0000000000401019_jt_tail(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198425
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
  call void @__x64_trap(i64 4198425, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198425, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198425 [
    i64 4198431, label %L4198431
  ]
L4198425:
  store i64 4198425, ptr %t1
  %t21 = add i64 0, 7
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t23 = and i64 %t21, 4294967295
  store i64 %t23, ptr %t22
  br label %L4198431
L4198431:
  store i64 4198431, ptr %t1
  %t24 = add i64 0, 31
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t26 = and i64 %t24, 4294967295
  store i64 %t26, ptr %t25
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t28 = load i64, ptr %t27
  %t29 = icmp eq i64 %t28, 0
  br i1 %t29, label %x64flat30, label %x64frame30
x64flat30:
  ret void
x64frame30:
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t32 = load i64, ptr %t31
  %t33 = call ptr @x64_addr(i64 %t32, i64 8)
  call void @__x64_perm_read(i64 %t32, i64 8)
  %t34 = load volatile i64, ptr %t33, align 1
  %t35 = icmp eq i64 %t34, %t28
  %t36 = icmp eq i64 %t28, -1
  %t37 = or i1 %t35, %t36
  br i1 %t37, label %x64ok38, label %x64bad38
x64bad38:
  call void @__x64_trap(i64 4198436, i64 8)
  unreachable
x64ok38:
  %t39 = add i64 %t32, 8
  %t40 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t39, ptr %t40
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t34, ptr %t41
  ret void
}
define internal void @x64_0000000000401025__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198437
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
  call void @__x64_trap(i64 4198437, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198437, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198437 [
    i64 4198506, label %L4198506
  ]
L4198437:
  store i64 4198437, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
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
  %t29 = add i64 0, 0
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t31 = and i64 %t29, 4294967295
  store i64 %t31, ptr %t30
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t33 = load i64, ptr %t32
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t35 = load i64, ptr %t34
  %t36 = sub i64 %t35, 8
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t36, ptr %t37
  %t38 = add i64 0, 8
  %t39 = call ptr @x64_store_addr(ptr %st, i64 %t36, i64 %t38)
  call void @__x64_perm_write(i64 %t36, i64 %t38)
  %t40 = add i64 0, 4198448
  store volatile i64 %t40, ptr %t39, align 1
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t40, ptr %t41
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t42
  call void @x64_0000000000401000_jt_switch(ptr %st)
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t33, ptr %t43
  %t44 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t45 = load i64, ptr %t44
  %t46 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t45, ptr %t46
  %t47 = add i64 0, 1
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t49 = and i64 %t47, 4294967295
  store i64 %t49, ptr %t48
  %t50 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t51 = load i64, ptr %t50
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t53 = load i64, ptr %t52
  %t54 = sub i64 %t53, 8
  %t55 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t54, ptr %t55
  %t56 = add i64 0, 8
  %t57 = call ptr @x64_store_addr(ptr %st, i64 %t54, i64 %t56)
  call void @__x64_perm_write(i64 %t54, i64 %t56)
  %t58 = add i64 0, 4198461
  store volatile i64 %t58, ptr %t57, align 1
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t58, ptr %t59
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t60
  call void @x64_0000000000401000_jt_switch(ptr %st)
  %t61 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t51, ptr %t61
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t63 = load i64, ptr %t62
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t65 = load i64, ptr %t64
  %t66 = add i64 %t63, %t65
  %t67 = icmp ult i64 %t66, %t63
  %t68 = icmp eq i64 %t66, 0
  %t69 = icmp slt i64 %t66, 0
  %t70 = xor i64 %t63, %t66
  %t71 = xor i64 %t65, %t66
  %t72 = and i64 %t70, %t71
  %t73 = icmp slt i64 %t72, 0
  %t74 = trunc i64 %t66 to i8
  %t75 = call i8 @llvm.ctpop.i8(i8 %t74)
  %t76 = and i8 %t75, 1
  %t77 = icmp eq i8 %t76, 0
  %t78 = load i64, ptr %t2
  %t79 = and i64 %t78, -2246
  %t80 = select i1 %t68, i64 64, i64 0
  %t81 = select i1 %t69, i64 128, i64 0
  %t82 = select i1 %t73, i64 2048, i64 0
  %t83 = select i1 %t77, i64 4, i64 0
  %t84 = or i64 %t80, %t81
  %t85 = or i64 %t84, %t82
  %t86 = or i64 %t85, %t83
  %t87 = select i1 %t67, i64 1, i64 0
  %t88 = or i64 %t86, %t87
  %t89 = or i64 %t88, %t79
  store i64 %t89, ptr %t2
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t66, ptr %t90
  %t91 = add i64 0, 2
  %t92 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t93 = and i64 %t91, 4294967295
  store i64 %t93, ptr %t92
  %t94 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t95 = load i64, ptr %t94
  %t96 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t97 = load i64, ptr %t96
  %t98 = sub i64 %t97, 8
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t98, ptr %t99
  %t100 = add i64 0, 8
  %t101 = call ptr @x64_store_addr(ptr %st, i64 %t98, i64 %t100)
  call void @__x64_perm_write(i64 %t98, i64 %t100)
  %t102 = add i64 0, 4198474
  store volatile i64 %t102, ptr %t101, align 1
  %t103 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t102, ptr %t103
  %t104 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t104
  call void @x64_0000000000401000_jt_switch(ptr %st)
  %t105 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t95, ptr %t105
  %t106 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t107 = load i64, ptr %t106
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t109 = load i64, ptr %t108
  %t110 = add i64 %t107, %t109
  %t111 = icmp ult i64 %t110, %t107
  %t112 = icmp eq i64 %t110, 0
  %t113 = icmp slt i64 %t110, 0
  %t114 = xor i64 %t107, %t110
  %t115 = xor i64 %t109, %t110
  %t116 = and i64 %t114, %t115
  %t117 = icmp slt i64 %t116, 0
  %t118 = trunc i64 %t110 to i8
  %t119 = call i8 @llvm.ctpop.i8(i8 %t118)
  %t120 = and i8 %t119, 1
  %t121 = icmp eq i8 %t120, 0
  %t122 = load i64, ptr %t2
  %t123 = and i64 %t122, -2246
  %t124 = select i1 %t112, i64 64, i64 0
  %t125 = select i1 %t113, i64 128, i64 0
  %t126 = select i1 %t117, i64 2048, i64 0
  %t127 = select i1 %t121, i64 4, i64 0
  %t128 = or i64 %t124, %t125
  %t129 = or i64 %t128, %t126
  %t130 = or i64 %t129, %t127
  %t131 = select i1 %t111, i64 1, i64 0
  %t132 = or i64 %t130, %t131
  %t133 = or i64 %t132, %t123
  store i64 %t133, ptr %t2
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t110, ptr %t134
  %t135 = add i64 0, 3
  %t136 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t137 = and i64 %t135, 4294967295
  store i64 %t137, ptr %t136
  %t138 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t139 = load i64, ptr %t138
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t141 = load i64, ptr %t140
  %t142 = sub i64 %t141, 8
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t142, ptr %t143
  %t144 = add i64 0, 8
  %t145 = call ptr @x64_store_addr(ptr %st, i64 %t142, i64 %t144)
  call void @__x64_perm_write(i64 %t142, i64 %t144)
  %t146 = add i64 0, 4198487
  store volatile i64 %t146, ptr %t145, align 1
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t146, ptr %t147
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t148
  call void @x64_0000000000401000_jt_switch(ptr %st)
  %t149 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t139, ptr %t149
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t151 = load i64, ptr %t150
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t153 = load i64, ptr %t152
  %t154 = add i64 %t151, %t153
  %t155 = icmp ult i64 %t154, %t151
  %t156 = icmp eq i64 %t154, 0
  %t157 = icmp slt i64 %t154, 0
  %t158 = xor i64 %t151, %t154
  %t159 = xor i64 %t153, %t154
  %t160 = and i64 %t158, %t159
  %t161 = icmp slt i64 %t160, 0
  %t162 = trunc i64 %t154 to i8
  %t163 = call i8 @llvm.ctpop.i8(i8 %t162)
  %t164 = and i8 %t163, 1
  %t165 = icmp eq i8 %t164, 0
  %t166 = load i64, ptr %t2
  %t167 = and i64 %t166, -2246
  %t168 = select i1 %t156, i64 64, i64 0
  %t169 = select i1 %t157, i64 128, i64 0
  %t170 = select i1 %t161, i64 2048, i64 0
  %t171 = select i1 %t165, i64 4, i64 0
  %t172 = or i64 %t168, %t169
  %t173 = or i64 %t172, %t170
  %t174 = or i64 %t173, %t171
  %t175 = select i1 %t155, i64 1, i64 0
  %t176 = or i64 %t174, %t175
  %t177 = or i64 %t176, %t167
  store i64 %t177, ptr %t2
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t154, ptr %t178
  %t179 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t180 = load i64, ptr %t179
  %t181 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t182 = load i64, ptr %t181
  %t183 = sub i64 %t182, 8
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t183, ptr %t184
  %t185 = add i64 0, 8
  %t186 = call ptr @x64_store_addr(ptr %st, i64 %t183, i64 %t185)
  call void @__x64_perm_write(i64 %t183, i64 %t185)
  %t187 = add i64 0, 4198495
  store volatile i64 %t187, ptr %t186, align 1
  %t188 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t187, ptr %t188
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198425, ptr %t189
  call void @x64_0000000000401019_jt_tail(ptr %st)
  %t190 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t180, ptr %t190
  %t191 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t192 = load i64, ptr %t191
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t194 = load i64, ptr %t193
  %t195 = add i64 %t192, %t194
  %t196 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t195, ptr %t196
  %t197 = add i64 0, 60
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t199 = and i64 %t197, 4294967295
  store i64 %t199, ptr %t198
  %t200 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t201 = load i64, ptr %t200
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t203 = load i64, ptr %t202
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t205 = load i64, ptr %t204
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t207 = load i64, ptr %t206
  %t208 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t209 = load i64, ptr %t208
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t211 = load i64, ptr %t210
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t213 = load i64, ptr %t212
  %t214 = call i64 @__x64_syscall(ptr %st, i64 %t201, i64 %t203, i64 %t205, i64 %t207, i64 %t209, i64 %t211, i64 %t213)
  %t215 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t214, ptr %t215
  br label %L4198506
L4198506:
  store i64 4198506, ptr %t1
  br label %L4198506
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
  store i64 4198437, ptr %t7
  call void @x64_0000000000401025__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
