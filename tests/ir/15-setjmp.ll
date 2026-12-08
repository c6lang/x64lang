; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/ljtab
; module 0: ljtab at 0x0000000000400000
; the emitted module is target independent: LLVM picks the
; host backend (x86-64, wasm32, arm64, ...)

%x64.state = type { [16 x i64], i64, i64, i64, i64,
                            [16 x i128], [8 x i128], i64, i64, i64,
                            i64, i64 }

@x64_mem = global [16384 x i8] zeroinitializer, align 16
@x64_stack = global [8392704 x i8] zeroinitializer, align 16
@x64_heap = global [4194304 x i8] zeroinitializer, align 16
@x64_mmap = global [16777216 x i8] zeroinitializer, align 16
@x64_rt = global [65536 x i8] zeroinitializer, align 16

; guest window layout; the runtime reads these, so neither side
; has to repeat the numbers.
@x64_image_base = global i64 4194304, align 8
@x64_image_size = global i64 16384, align 8
@x64_image_phoff = global i64 64, align 8
@x64_image_phnum = global i64 6, align 8
@x64_image_phentsize = global i64 56, align 8
@x64_image_entry = global i64 4198611, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [6 x i8] c"\6c\6a\74\61\62\00", align 1
@x64_mod_names = global [1 x ptr] [ptr @x64_mod_name_0], align 8
@x64_mod_soname_0 = private unnamed_addr constant [1 x i8] c"\00", align 1
@x64_mod_soname = global [1 x ptr] [ptr @x64_mod_soname_0], align 8
@x64_mod_base = global [1 x i64] [i64 4194304], align 8
@x64_mod_size = global [1 x i64] [i64 16384], align 8
@x64_mod_preload = global [1 x i64] [i64 0], align 8

; exported symbols for dlsym (docs/m2-design.md 4.5).
@x64_sym_count = global i64 0, align 8
@x64_sym_names = global [0 x ptr] zeroinitializer, align 8
@x64_sym_addr = global [0 x i64] zeroinitializer, align 8
@x64_sym_mod = global [0 x i64] zeroinitializer, align 8
@x64_sym_kind = global [0 x i64] zeroinitializer, align 8

; diagnostic function table for the runtime (docs/m3-design.md 6.3).
@x64_diag_name_0 = private unnamed_addr constant [4 x i8] c"\72\65\63\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [10 x i8] c"\6c\6a\5f\73\74\6f\72\65\64\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr = global [3 x i64] [i64 4198400, i64 4198572, i64 4198611], align 8
@x64_diag_fn_size = global [3 x i64] [i64 172, i64 39, i64 125], align 8
@x64_diag_fn_name = global [3 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\d3\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\18\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\50\01\00\00\00\00\00\00\50\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\58\00\00\00\00\00\00\00\58\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\58\00\00\00\00\00\00\00\58\30\40\00\00\00\00\00\58\30\40\00\00\00\00\00\00\00\00\00\00\00\00\00\08\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\4f\20\42\44\81\d4\18\2f\f7\82\71\e7\31\bf\3b\35\00\e7\16\35", align 1
@x64_img_0_1 = private unnamed_addr constant [336 x i8] c"\48\89\f2\0f\b6\0f\84\c9\0f\84\97\00\00\00\b8\01\00\00\00\88\4c\04\c7\0f\b6\0c\07\83\f8\0e\41\0f\9e\c0\84\c9\40\0f\95\c6\49\89\c1\48\83\c0\01\41\84\f0\75\df\44\89\cf\41\83\f9\0f\7f\23\48\63\cf\48\8d\44\0c\c8\48\8d\4c\0c\c9\be\0f\00\00\00\29\fe\48\01\f1\c6\00\20\48\83\c0\01\48\39\c8\75\f4\c6\44\24\d8\20\48\8d\44\24\e8\48\8d\74\24\d8\48\89\d1\83\e1\0f\0f\b6\89\20\20\40\00\88\08\48\c1\ea\04\48\83\e8\01\48\39\c6\75\e4\c6\44\24\e9\0a\b8\01\00\00\00\48\8d\74\24\c8\ba\22\00\00\00\48\89\c7\0f\05\c3\bf\00\00\00\00\eb\91\48\89\3d\a5\1f\00\00\48\8b\05\9e\1f\00\00\ff\24\c5\40\20\40\00\b8\28\00\00\00\c3\b8\32\00\00\00\c3\b8\3c\00\00\00\c3\41\54\55\53\bf\00\00\00\00\e8\cb\ff\ff\ff\48\89\c5\bf\01\00\00\00\e8\be\ff\ff\ff\48\89\c3\bf\02\00\00\00\e8\b1\ff\ff\ff\49\89\c4\48\89\ee\bf\00\20\40\00\e8\f5\fe\ff\ff\48\89\de\bf\08\20\40\00\e8\e8\fe\ff\ff\4c\89\e6\bf\10\20\40\00\e8\db\fe\ff\ff\48\83\fd\28\0f\94\c2\48\83\fb\32\0f\94\c0\84\c2\74\0b\bf\2e\00\00\00\49\83\fc\3c\74\05\bf\01\00\00\00\b8\3c\00\00\00\0f\05\eb\fe", align 1
@x64_img_0_2 = private unnamed_addr constant [88 x i8] c"\73\74\6f\72\65\64\30\00\73\74\6f\72\65\64\31\00\73\74\6f\72\65\64\32\00\00\00\00\00\00\00\00\00\30\31\32\33\34\35\36\37\38\39\61\62\63\64\65\66\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\c1\10\40\00\00\00\00\00\c7\10\40\00\00\00\00\00\cd\10\40\00\00\00\00\00", align 1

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
@x64_win_size = global [32 x i64] [i64 16384, i64 4194304, i64 16777216, i64 65536, i64 8392704, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0], align 8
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
  %t3 = icmp ule i64 %width, 336
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 336, %width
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
  %t1 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t1, ptr align 1 @x64_img_0_0, i64 436, i1 false)
  %t2 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 336, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 88, i1 false)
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
@x64_dispatch_addr = private constant [19 x i64] [
    i64 4198400,
    i64 4198414,
    i64 4198419,
    i64 4198452,
    i64 4198461,
    i64 4198484,
    i64 4198496,
    i64 4198511,
    i64 4198539,
    i64 4198565,
    i64 4198572,
    i64 4198593,
    i64 4198599,
    i64 4198605,
    i64 4198611,
    i64 4198711,
    i64 4198722,
    i64 4198727,
    i64 4198734
], align 8
@x64_dispatch_fn = private constant [19 x ptr] [
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_00000000004010ac_lj_stored,
    ptr @x64_00000000004010ac_lj_stored,
    ptr @x64_00000000004010ac_lj_stored,
    ptr @x64_00000000004010ac_lj_stored,
    ptr @x64_00000000004010d3__start,
    ptr @x64_00000000004010d3__start,
    ptr @x64_00000000004010d3__start,
    ptr @x64_00000000004010d3__start,
    ptr @x64_00000000004010d3__start
], align 8
@x64_dispatch_kind = private constant [19 x i8] [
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
  %t3 = phi i64 [ 19, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [19 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [19 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [19 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_rec(ptr %st) {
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
    i64 4198414, label %L4198414
    i64 4198419, label %L4198419
    i64 4198452, label %L4198452
    i64 4198461, label %L4198461
    i64 4198484, label %L4198484
    i64 4198496, label %L4198496
    i64 4198511, label %L4198511
    i64 4198539, label %L4198539
    i64 4198565, label %L4198565
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t22, ptr %t23
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t25 = load i64, ptr %t24
  %t26 = call ptr @x64_addr(i64 %t25, i64 1)
  call void @__x64_perm_read(i64 %t25, i64 1)
  %t27 = load volatile i8, ptr %t26, align 1
  %t28 = zext i8 %t27 to i64
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t30 = and i64 %t28, 4294967295
  store i64 %t30, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t32 = load i8, ptr %t31
  %t33 = zext i8 %t32 to i64
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t35 = load i8, ptr %t34
  %t36 = zext i8 %t35 to i64
  %t37 = trunc i64 %t33 to i8
  %t38 = trunc i64 %t36 to i8
  %t39 = and i8 %t37, %t38
  %t40 = icmp eq i8 %t39, 0
  %t41 = icmp slt i8 %t39, 0
  %t42 = icmp eq i1 true, false
  %t43 = icmp eq i1 true, false
  %t44 = call i8 @llvm.ctpop.i8(i8 %t39)
  %t45 = and i8 %t44, 1
  %t46 = icmp eq i8 %t45, 0
  %t47 = load i64, ptr %t2
  %t48 = and i64 %t47, -2246
  %t49 = select i1 %t40, i64 64, i64 0
  %t50 = select i1 %t41, i64 128, i64 0
  %t51 = select i1 %t43, i64 2048, i64 0
  %t52 = select i1 %t46, i64 4, i64 0
  %t53 = or i64 %t49, %t50
  %t54 = or i64 %t53, %t51
  %t55 = or i64 %t54, %t52
  %t56 = select i1 %t42, i64 1, i64 0
  %t57 = or i64 %t55, %t56
  %t58 = or i64 %t57, %t48
  store i64 %t58, ptr %t2
  %t59 = load i64, ptr %t2
  %t60 = and i64 %t59, 64
  %t61 = icmp ne i64 %t60, 0
  br i1 %t61, label %L4198565, label %L4198414
L4198414:
  store i64 4198414, ptr %t1
  %t62 = add i64 0, 1
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t64 = and i64 %t62, 4294967295
  store i64 %t64, ptr %t63
  br label %L4198419
L4198419:
  store i64 4198419, ptr %t1
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t66 = load i8, ptr %t65
  %t67 = zext i8 %t66 to i64
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t69 = load i64, ptr %t68
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t71 = load i64, ptr %t70
  %t72 = add i64 %t69, %t71
  %t73 = add i64 %t72, -57
  %t74 = add i64 0, 1
  %t75 = call ptr @x64_store_addr(ptr %st, i64 %t73, i64 %t74)
  call void @__x64_perm_write(i64 %t73, i64 %t74)
  %t76 = trunc i64 %t67 to i8
  store volatile i8 %t76, ptr %t75, align 1
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t78 = load i64, ptr %t77
  %t79 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t80 = load i64, ptr %t79
  %t81 = add i64 %t78, %t80
  %t82 = call ptr @x64_addr(i64 %t81, i64 1)
  call void @__x64_perm_read(i64 %t81, i64 1)
  %t83 = load volatile i8, ptr %t82, align 1
  %t84 = zext i8 %t83 to i64
  %t85 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t86 = and i64 %t84, 4294967295
  store i64 %t86, ptr %t85
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t88 = load i32, ptr %t87
  %t89 = zext i32 %t88 to i64
  %t90 = add i64 0, 14
  %t91 = trunc i64 %t89 to i32
  %t92 = trunc i64 %t90 to i32
  %t93 = sub i32 %t91, %t92
  %t94 = icmp ult i32 %t91, %t92
  %t95 = icmp eq i32 %t93, 0
  %t96 = icmp slt i32 %t93, 0
  %t97 = xor i32 %t91, %t92
  %t98 = xor i32 %t91, %t93
  %t99 = and i32 %t97, %t98
  %t100 = icmp slt i32 %t99, 0
  %t101 = trunc i32 %t93 to i8
  %t102 = call i8 @llvm.ctpop.i8(i8 %t101)
  %t103 = and i8 %t102, 1
  %t104 = icmp eq i8 %t103, 0
  %t105 = load i64, ptr %t2
  %t106 = and i64 %t105, -2246
  %t107 = select i1 %t95, i64 64, i64 0
  %t108 = select i1 %t96, i64 128, i64 0
  %t109 = select i1 %t100, i64 2048, i64 0
  %t110 = select i1 %t104, i64 4, i64 0
  %t111 = or i64 %t107, %t108
  %t112 = or i64 %t111, %t109
  %t113 = or i64 %t112, %t110
  %t114 = select i1 %t94, i64 1, i64 0
  %t115 = or i64 %t113, %t114
  %t116 = or i64 %t115, %t106
  store i64 %t116, ptr %t2
  %t117 = load i64, ptr %t2
  %t118 = and i64 %t117, 64
  %t119 = icmp ne i64 %t118, 0
  %t120 = load i64, ptr %t2
  %t121 = and i64 %t120, 128
  %t122 = icmp ne i64 %t121, 0
  %t123 = load i64, ptr %t2
  %t124 = and i64 %t123, 2048
  %t125 = icmp ne i64 %t124, 0
  %t126 = xor i1 %t122, %t125
  %t127 = or i1 %t119, %t126
  %t128 = zext i1 %t127 to i64
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t130 = load i64, ptr %t129
  %t131 = and i64 %t128, 255
  %t132 = and i64 %t130, 18446744073709551360
  %t133 = or i64 %t131, %t132
  store i64 %t133, ptr %t129
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t135 = load i8, ptr %t134
  %t136 = zext i8 %t135 to i64
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t138 = load i8, ptr %t137
  %t139 = zext i8 %t138 to i64
  %t140 = trunc i64 %t136 to i8
  %t141 = trunc i64 %t139 to i8
  %t142 = and i8 %t140, %t141
  %t143 = icmp eq i8 %t142, 0
  %t144 = icmp slt i8 %t142, 0
  %t145 = icmp eq i1 true, false
  %t146 = icmp eq i1 true, false
  %t147 = call i8 @llvm.ctpop.i8(i8 %t142)
  %t148 = and i8 %t147, 1
  %t149 = icmp eq i8 %t148, 0
  %t150 = load i64, ptr %t2
  %t151 = and i64 %t150, -2246
  %t152 = select i1 %t143, i64 64, i64 0
  %t153 = select i1 %t144, i64 128, i64 0
  %t154 = select i1 %t146, i64 2048, i64 0
  %t155 = select i1 %t149, i64 4, i64 0
  %t156 = or i64 %t152, %t153
  %t157 = or i64 %t156, %t154
  %t158 = or i64 %t157, %t155
  %t159 = select i1 %t145, i64 1, i64 0
  %t160 = or i64 %t158, %t159
  %t161 = or i64 %t160, %t151
  store i64 %t161, ptr %t2
  %t162 = load i64, ptr %t2
  %t163 = and i64 %t162, 64
  %t164 = icmp ne i64 %t163, 0
  %t165 = xor i1 %t164, true
  %t166 = zext i1 %t165 to i64
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t168 = load i64, ptr %t167
  %t169 = and i64 %t166, 255
  %t170 = and i64 %t168, 18446744073709551360
  %t171 = or i64 %t169, %t170
  store i64 %t171, ptr %t167
  %t172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t173 = load i64, ptr %t172
  %t174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  store i64 %t173, ptr %t174
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t176 = load i64, ptr %t175
  %t177 = add i64 0, 1
  %t178 = add i64 %t176, %t177
  %t179 = icmp ult i64 %t178, %t176
  %t180 = icmp eq i64 %t178, 0
  %t181 = icmp slt i64 %t178, 0
  %t182 = xor i64 %t176, %t178
  %t183 = xor i64 %t177, %t178
  %t184 = and i64 %t182, %t183
  %t185 = icmp slt i64 %t184, 0
  %t186 = trunc i64 %t178 to i8
  %t187 = call i8 @llvm.ctpop.i8(i8 %t186)
  %t188 = and i8 %t187, 1
  %t189 = icmp eq i8 %t188, 0
  %t190 = load i64, ptr %t2
  %t191 = and i64 %t190, -2246
  %t192 = select i1 %t180, i64 64, i64 0
  %t193 = select i1 %t181, i64 128, i64 0
  %t194 = select i1 %t185, i64 2048, i64 0
  %t195 = select i1 %t189, i64 4, i64 0
  %t196 = or i64 %t192, %t193
  %t197 = or i64 %t196, %t194
  %t198 = or i64 %t197, %t195
  %t199 = select i1 %t179, i64 1, i64 0
  %t200 = or i64 %t198, %t199
  %t201 = or i64 %t200, %t191
  store i64 %t201, ptr %t2
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t178, ptr %t202
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t204 = load i8, ptr %t203
  %t205 = zext i8 %t204 to i64
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t207 = load i8, ptr %t206
  %t208 = zext i8 %t207 to i64
  %t209 = trunc i64 %t205 to i8
  %t210 = trunc i64 %t208 to i8
  %t211 = and i8 %t209, %t210
  %t212 = icmp eq i8 %t211, 0
  %t213 = icmp slt i8 %t211, 0
  %t214 = icmp eq i1 true, false
  %t215 = icmp eq i1 true, false
  %t216 = call i8 @llvm.ctpop.i8(i8 %t211)
  %t217 = and i8 %t216, 1
  %t218 = icmp eq i8 %t217, 0
  %t219 = load i64, ptr %t2
  %t220 = and i64 %t219, -2246
  %t221 = select i1 %t212, i64 64, i64 0
  %t222 = select i1 %t213, i64 128, i64 0
  %t223 = select i1 %t215, i64 2048, i64 0
  %t224 = select i1 %t218, i64 4, i64 0
  %t225 = or i64 %t221, %t222
  %t226 = or i64 %t225, %t223
  %t227 = or i64 %t226, %t224
  %t228 = select i1 %t214, i64 1, i64 0
  %t229 = or i64 %t227, %t228
  %t230 = or i64 %t229, %t220
  store i64 %t230, ptr %t2
  %t231 = load i64, ptr %t2
  %t232 = and i64 %t231, 64
  %t233 = icmp ne i64 %t232, 0
  %t234 = xor i1 %t233, true
  br i1 %t234, label %L4198419, label %L4198452
L4198452:
  store i64 4198452, ptr %t1
  %t235 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t236 = load i32, ptr %t235
  %t237 = zext i32 %t236 to i64
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t239 = and i64 %t237, 4294967295
  store i64 %t239, ptr %t238
  %t240 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t241 = load i32, ptr %t240
  %t242 = zext i32 %t241 to i64
  %t243 = add i64 0, 15
  %t244 = trunc i64 %t242 to i32
  %t245 = trunc i64 %t243 to i32
  %t246 = sub i32 %t244, %t245
  %t247 = icmp ult i32 %t244, %t245
  %t248 = icmp eq i32 %t246, 0
  %t249 = icmp slt i32 %t246, 0
  %t250 = xor i32 %t244, %t245
  %t251 = xor i32 %t244, %t246
  %t252 = and i32 %t250, %t251
  %t253 = icmp slt i32 %t252, 0
  %t254 = trunc i32 %t246 to i8
  %t255 = call i8 @llvm.ctpop.i8(i8 %t254)
  %t256 = and i8 %t255, 1
  %t257 = icmp eq i8 %t256, 0
  %t258 = load i64, ptr %t2
  %t259 = and i64 %t258, -2246
  %t260 = select i1 %t248, i64 64, i64 0
  %t261 = select i1 %t249, i64 128, i64 0
  %t262 = select i1 %t253, i64 2048, i64 0
  %t263 = select i1 %t257, i64 4, i64 0
  %t264 = or i64 %t260, %t261
  %t265 = or i64 %t264, %t262
  %t266 = or i64 %t265, %t263
  %t267 = select i1 %t247, i64 1, i64 0
  %t268 = or i64 %t266, %t267
  %t269 = or i64 %t268, %t259
  store i64 %t269, ptr %t2
  %t270 = load i64, ptr %t2
  %t271 = and i64 %t270, 64
  %t272 = icmp ne i64 %t271, 0
  %t273 = load i64, ptr %t2
  %t274 = and i64 %t273, 128
  %t275 = icmp ne i64 %t274, 0
  %t276 = load i64, ptr %t2
  %t277 = and i64 %t276, 2048
  %t278 = icmp ne i64 %t277, 0
  %t279 = xor i1 %t275, %t278
  %t280 = xor i1 %t279, true
  %t281 = xor i1 %t272, true
  %t282 = and i1 %t280, %t281
  br i1 %t282, label %L4198496, label %L4198461
L4198461:
  store i64 4198461, ptr %t1
  %t283 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t284 = load i32, ptr %t283
  %t285 = zext i32 %t284 to i64
  %t286 = trunc i64 %t285 to i32
  %t287 = sext i32 %t286 to i64
  %t288 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t287, ptr %t288
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t290 = load i64, ptr %t289
  %t291 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t292 = load i64, ptr %t291
  %t293 = add i64 %t290, %t292
  %t294 = add i64 %t293, -56
  %t295 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t294, ptr %t295
  %t296 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t297 = load i64, ptr %t296
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t299 = load i64, ptr %t298
  %t300 = add i64 %t297, %t299
  %t301 = add i64 %t300, -55
  %t302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t301, ptr %t302
  %t303 = add i64 0, 15
  %t304 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t305 = and i64 %t303, 4294967295
  store i64 %t305, ptr %t304
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t307 = load i32, ptr %t306
  %t308 = zext i32 %t307 to i64
  %t309 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t310 = load i32, ptr %t309
  %t311 = zext i32 %t310 to i64
  %t312 = trunc i64 %t308 to i32
  %t313 = trunc i64 %t311 to i32
  %t314 = sub i32 %t312, %t313
  %t315 = icmp ult i32 %t312, %t313
  %t316 = icmp eq i32 %t314, 0
  %t317 = icmp slt i32 %t314, 0
  %t318 = xor i32 %t312, %t313
  %t319 = xor i32 %t312, %t314
  %t320 = and i32 %t318, %t319
  %t321 = icmp slt i32 %t320, 0
  %t322 = trunc i32 %t314 to i8
  %t323 = call i8 @llvm.ctpop.i8(i8 %t322)
  %t324 = and i8 %t323, 1
  %t325 = icmp eq i8 %t324, 0
  %t326 = load i64, ptr %t2
  %t327 = and i64 %t326, -2246
  %t328 = select i1 %t316, i64 64, i64 0
  %t329 = select i1 %t317, i64 128, i64 0
  %t330 = select i1 %t321, i64 2048, i64 0
  %t331 = select i1 %t325, i64 4, i64 0
  %t332 = or i64 %t328, %t329
  %t333 = or i64 %t332, %t330
  %t334 = or i64 %t333, %t331
  %t335 = select i1 %t315, i64 1, i64 0
  %t336 = or i64 %t334, %t335
  %t337 = or i64 %t336, %t327
  store i64 %t337, ptr %t2
  %t338 = zext i32 %t314 to i64
  %t339 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t340 = and i64 %t338, 4294967295
  store i64 %t340, ptr %t339
  %t341 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t342 = load i64, ptr %t341
  %t343 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t344 = load i64, ptr %t343
  %t345 = add i64 %t342, %t344
  %t346 = icmp ult i64 %t345, %t342
  %t347 = icmp eq i64 %t345, 0
  %t348 = icmp slt i64 %t345, 0
  %t349 = xor i64 %t342, %t345
  %t350 = xor i64 %t344, %t345
  %t351 = and i64 %t349, %t350
  %t352 = icmp slt i64 %t351, 0
  %t353 = trunc i64 %t345 to i8
  %t354 = call i8 @llvm.ctpop.i8(i8 %t353)
  %t355 = and i8 %t354, 1
  %t356 = icmp eq i8 %t355, 0
  %t357 = load i64, ptr %t2
  %t358 = and i64 %t357, -2246
  %t359 = select i1 %t347, i64 64, i64 0
  %t360 = select i1 %t348, i64 128, i64 0
  %t361 = select i1 %t352, i64 2048, i64 0
  %t362 = select i1 %t356, i64 4, i64 0
  %t363 = or i64 %t359, %t360
  %t364 = or i64 %t363, %t361
  %t365 = or i64 %t364, %t362
  %t366 = select i1 %t346, i64 1, i64 0
  %t367 = or i64 %t365, %t366
  %t368 = or i64 %t367, %t358
  store i64 %t368, ptr %t2
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t345, ptr %t369
  br label %L4198484
L4198484:
  store i64 4198484, ptr %t1
  %t370 = add i64 0, 32
  %t371 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t372 = load i64, ptr %t371
  %t373 = add i64 0, 1
  %t374 = call ptr @x64_store_addr(ptr %st, i64 %t372, i64 %t373)
  call void @__x64_perm_write(i64 %t372, i64 %t373)
  %t375 = trunc i64 %t370 to i8
  store volatile i8 %t375, ptr %t374, align 1
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t377 = load i64, ptr %t376
  %t378 = add i64 0, 1
  %t379 = add i64 %t377, %t378
  %t380 = icmp ult i64 %t379, %t377
  %t381 = icmp eq i64 %t379, 0
  %t382 = icmp slt i64 %t379, 0
  %t383 = xor i64 %t377, %t379
  %t384 = xor i64 %t378, %t379
  %t385 = and i64 %t383, %t384
  %t386 = icmp slt i64 %t385, 0
  %t387 = trunc i64 %t379 to i8
  %t388 = call i8 @llvm.ctpop.i8(i8 %t387)
  %t389 = and i8 %t388, 1
  %t390 = icmp eq i8 %t389, 0
  %t391 = load i64, ptr %t2
  %t392 = and i64 %t391, -2246
  %t393 = select i1 %t381, i64 64, i64 0
  %t394 = select i1 %t382, i64 128, i64 0
  %t395 = select i1 %t386, i64 2048, i64 0
  %t396 = select i1 %t390, i64 4, i64 0
  %t397 = or i64 %t393, %t394
  %t398 = or i64 %t397, %t395
  %t399 = or i64 %t398, %t396
  %t400 = select i1 %t380, i64 1, i64 0
  %t401 = or i64 %t399, %t400
  %t402 = or i64 %t401, %t392
  store i64 %t402, ptr %t2
  %t403 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t379, ptr %t403
  %t404 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t405 = load i64, ptr %t404
  %t406 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t407 = load i64, ptr %t406
  %t408 = sub i64 %t405, %t407
  %t409 = icmp ult i64 %t405, %t407
  %t410 = icmp eq i64 %t408, 0
  %t411 = icmp slt i64 %t408, 0
  %t412 = xor i64 %t405, %t407
  %t413 = xor i64 %t405, %t408
  %t414 = and i64 %t412, %t413
  %t415 = icmp slt i64 %t414, 0
  %t416 = trunc i64 %t408 to i8
  %t417 = call i8 @llvm.ctpop.i8(i8 %t416)
  %t418 = and i8 %t417, 1
  %t419 = icmp eq i8 %t418, 0
  %t420 = load i64, ptr %t2
  %t421 = and i64 %t420, -2246
  %t422 = select i1 %t410, i64 64, i64 0
  %t423 = select i1 %t411, i64 128, i64 0
  %t424 = select i1 %t415, i64 2048, i64 0
  %t425 = select i1 %t419, i64 4, i64 0
  %t426 = or i64 %t422, %t423
  %t427 = or i64 %t426, %t424
  %t428 = or i64 %t427, %t425
  %t429 = select i1 %t409, i64 1, i64 0
  %t430 = or i64 %t428, %t429
  %t431 = or i64 %t430, %t421
  store i64 %t431, ptr %t2
  %t432 = load i64, ptr %t2
  %t433 = and i64 %t432, 64
  %t434 = icmp ne i64 %t433, 0
  %t435 = xor i1 %t434, true
  br i1 %t435, label %L4198484, label %L4198496
L4198496:
  store i64 4198496, ptr %t1
  %t436 = add i64 0, 32
  %t437 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t438 = load i64, ptr %t437
  %t439 = add i64 %t438, -40
  %t440 = add i64 0, 1
  %t441 = call ptr @x64_store_addr(ptr %st, i64 %t439, i64 %t440)
  call void @__x64_perm_write(i64 %t439, i64 %t440)
  %t442 = trunc i64 %t436 to i8
  store volatile i8 %t442, ptr %t441, align 1
  %t443 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t444 = load i64, ptr %t443
  %t445 = add i64 %t444, -24
  %t446 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t445, ptr %t446
  %t447 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t448 = load i64, ptr %t447
  %t449 = add i64 %t448, -40
  %t450 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t449, ptr %t450
  br label %L4198511
L4198511:
  store i64 4198511, ptr %t1
  %t451 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t452 = load i64, ptr %t451
  %t453 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t452, ptr %t453
  %t454 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t455 = load i32, ptr %t454
  %t456 = zext i32 %t455 to i64
  %t457 = add i64 0, 15
  %t458 = trunc i64 %t456 to i32
  %t459 = trunc i64 %t457 to i32
  %t460 = and i32 %t458, %t459
  %t461 = icmp eq i32 %t460, 0
  %t462 = icmp slt i32 %t460, 0
  %t463 = icmp eq i1 true, false
  %t464 = icmp eq i1 true, false
  %t465 = trunc i32 %t460 to i8
  %t466 = call i8 @llvm.ctpop.i8(i8 %t465)
  %t467 = and i8 %t466, 1
  %t468 = icmp eq i8 %t467, 0
  %t469 = load i64, ptr %t2
  %t470 = and i64 %t469, -2246
  %t471 = select i1 %t461, i64 64, i64 0
  %t472 = select i1 %t462, i64 128, i64 0
  %t473 = select i1 %t464, i64 2048, i64 0
  %t474 = select i1 %t468, i64 4, i64 0
  %t475 = or i64 %t471, %t472
  %t476 = or i64 %t475, %t473
  %t477 = or i64 %t476, %t474
  %t478 = select i1 %t463, i64 1, i64 0
  %t479 = or i64 %t477, %t478
  %t480 = or i64 %t479, %t470
  store i64 %t480, ptr %t2
  %t481 = zext i32 %t460 to i64
  %t482 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t483 = and i64 %t481, 4294967295
  store i64 %t483, ptr %t482
  %t484 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t485 = load i64, ptr %t484
  %t486 = add i64 %t485, 4202528
  %t487 = call ptr @x64_addr(i64 %t486, i64 1)
  call void @__x64_perm_read(i64 %t486, i64 1)
  %t488 = load volatile i8, ptr %t487, align 1
  %t489 = zext i8 %t488 to i64
  %t490 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t491 = and i64 %t489, 4294967295
  store i64 %t491, ptr %t490
  %t492 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t493 = load i8, ptr %t492
  %t494 = zext i8 %t493 to i64
  %t495 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t496 = load i64, ptr %t495
  %t497 = add i64 0, 1
  %t498 = call ptr @x64_store_addr(ptr %st, i64 %t496, i64 %t497)
  call void @__x64_perm_write(i64 %t496, i64 %t497)
  %t499 = trunc i64 %t494 to i8
  store volatile i8 %t499, ptr %t498, align 1
  %t500 = add i64 0, 4
  %t501 = and i64 %t500, 63
  %t502 = icmp ne i64 %t501, 0
  %t503 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t504 = load i64, ptr %t503
  %t505 = lshr i64 %t504, %t501
  %t506 = sub i64 %t501, 1
  %t507 = and i64 %t506, 63
  %t508 = lshr i64 %t504, %t507
  %t509 = and i64 %t508, 1
  %t510 = icmp ne i64 %t509, 0
  %t511 = icmp slt i64 %t504, 0
  %t512 = icmp eq i64 %t501, 1
  %t513 = and i1 %t512, %t511
  %t514 = icmp eq i64 %t505, 0
  %t515 = icmp slt i64 %t505, 0
  %t516 = trunc i64 %t505 to i8
  %t517 = call i8 @llvm.ctpop.i8(i8 %t516)
  %t518 = and i8 %t517, 1
  %t519 = icmp eq i8 %t518, 0
  %t520 = load i64, ptr %t2
  %t521 = load i64, ptr %t2
  %t522 = and i64 %t521, -2246
  %t523 = select i1 %t514, i64 64, i64 0
  %t524 = select i1 %t515, i64 128, i64 0
  %t525 = select i1 %t513, i64 2048, i64 0
  %t526 = select i1 %t519, i64 4, i64 0
  %t527 = or i64 %t523, %t524
  %t528 = or i64 %t527, %t525
  %t529 = or i64 %t528, %t526
  %t530 = select i1 %t510, i64 1, i64 0
  %t531 = or i64 %t529, %t530
  %t532 = or i64 %t531, %t522
  store i64 %t532, ptr %t2
  %t533 = load i64, ptr %t2
  %t534 = select i1 %t502, i64 %t533, i64 %t520
  store i64 %t534, ptr %t2
  %t535 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t505, ptr %t535
  %t536 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t537 = load i64, ptr %t536
  %t538 = add i64 0, 1
  %t539 = sub i64 %t537, %t538
  %t540 = icmp ult i64 %t537, %t538
  %t541 = icmp eq i64 %t539, 0
  %t542 = icmp slt i64 %t539, 0
  %t543 = xor i64 %t537, %t538
  %t544 = xor i64 %t537, %t539
  %t545 = and i64 %t543, %t544
  %t546 = icmp slt i64 %t545, 0
  %t547 = trunc i64 %t539 to i8
  %t548 = call i8 @llvm.ctpop.i8(i8 %t547)
  %t549 = and i8 %t548, 1
  %t550 = icmp eq i8 %t549, 0
  %t551 = load i64, ptr %t2
  %t552 = and i64 %t551, -2246
  %t553 = select i1 %t541, i64 64, i64 0
  %t554 = select i1 %t542, i64 128, i64 0
  %t555 = select i1 %t546, i64 2048, i64 0
  %t556 = select i1 %t550, i64 4, i64 0
  %t557 = or i64 %t553, %t554
  %t558 = or i64 %t557, %t555
  %t559 = or i64 %t558, %t556
  %t560 = select i1 %t540, i64 1, i64 0
  %t561 = or i64 %t559, %t560
  %t562 = or i64 %t561, %t552
  store i64 %t562, ptr %t2
  %t563 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t539, ptr %t563
  %t564 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t565 = load i64, ptr %t564
  %t566 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t567 = load i64, ptr %t566
  %t568 = sub i64 %t565, %t567
  %t569 = icmp ult i64 %t565, %t567
  %t570 = icmp eq i64 %t568, 0
  %t571 = icmp slt i64 %t568, 0
  %t572 = xor i64 %t565, %t567
  %t573 = xor i64 %t565, %t568
  %t574 = and i64 %t572, %t573
  %t575 = icmp slt i64 %t574, 0
  %t576 = trunc i64 %t568 to i8
  %t577 = call i8 @llvm.ctpop.i8(i8 %t576)
  %t578 = and i8 %t577, 1
  %t579 = icmp eq i8 %t578, 0
  %t580 = load i64, ptr %t2
  %t581 = and i64 %t580, -2246
  %t582 = select i1 %t570, i64 64, i64 0
  %t583 = select i1 %t571, i64 128, i64 0
  %t584 = select i1 %t575, i64 2048, i64 0
  %t585 = select i1 %t579, i64 4, i64 0
  %t586 = or i64 %t582, %t583
  %t587 = or i64 %t586, %t584
  %t588 = or i64 %t587, %t585
  %t589 = select i1 %t569, i64 1, i64 0
  %t590 = or i64 %t588, %t589
  %t591 = or i64 %t590, %t581
  store i64 %t591, ptr %t2
  %t592 = load i64, ptr %t2
  %t593 = and i64 %t592, 64
  %t594 = icmp ne i64 %t593, 0
  %t595 = xor i1 %t594, true
  br i1 %t595, label %L4198511, label %L4198539
L4198539:
  store i64 4198539, ptr %t1
  %t596 = add i64 0, 10
  %t597 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t598 = load i64, ptr %t597
  %t599 = add i64 %t598, -23
  %t600 = add i64 0, 1
  %t601 = call ptr @x64_store_addr(ptr %st, i64 %t599, i64 %t600)
  call void @__x64_perm_write(i64 %t599, i64 %t600)
  %t602 = trunc i64 %t596 to i8
  store volatile i8 %t602, ptr %t601, align 1
  %t603 = add i64 0, 1
  %t604 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t605 = and i64 %t603, 4294967295
  store i64 %t605, ptr %t604
  %t606 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t607 = load i64, ptr %t606
  %t608 = add i64 %t607, -56
  %t609 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t608, ptr %t609
  %t610 = add i64 0, 34
  %t611 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t612 = and i64 %t610, 4294967295
  store i64 %t612, ptr %t611
  %t613 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t614 = load i64, ptr %t613
  %t615 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t614, ptr %t615
  %t616 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t617 = load i64, ptr %t616
  %t618 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t619 = load i64, ptr %t618
  %t620 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t621 = load i64, ptr %t620
  %t622 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t623 = load i64, ptr %t622
  %t624 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t625 = load i64, ptr %t624
  %t626 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t627 = load i64, ptr %t626
  %t628 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t629 = load i64, ptr %t628
  %t630 = call i64 @__x64_syscall(ptr %st, i64 %t617, i64 %t619, i64 %t621, i64 %t623, i64 %t625, i64 %t627, i64 %t629)
  %t631 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t630, ptr %t631
  %t632 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t633 = load i64, ptr %t632
  %t634 = icmp eq i64 %t633, 0
  br i1 %t634, label %x64flat635, label %x64frame635
x64flat635:
  ret void
x64frame635:
  %t636 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t637 = load i64, ptr %t636
  %t638 = call ptr @x64_addr(i64 %t637, i64 8)
  call void @__x64_perm_read(i64 %t637, i64 8)
  %t639 = load volatile i64, ptr %t638, align 1
  %t640 = icmp eq i64 %t639, %t633
  %t641 = icmp eq i64 %t633, -1
  %t642 = or i1 %t640, %t641
  br i1 %t642, label %x64ok643, label %x64bad643
x64bad643:
  call void @__x64_trap(i64 4198564, i64 8)
  unreachable
x64ok643:
  %t644 = add i64 %t637, 8
  %t645 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t644, ptr %t645
  %t646 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t639, ptr %t646
  ret void
L4198565:
  store i64 4198565, ptr %t1
  %t647 = add i64 0, 0
  %t648 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t649 = and i64 %t647, 4294967295
  store i64 %t649, ptr %t648
  br label %L4198461
}
define internal void @x64_00000000004010ac_lj_stored(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198572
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
  call void @__x64_trap(i64 4198572, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198572, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198572 [
    i64 4198593, label %L4198593
    i64 4198599, label %L4198599
    i64 4198605, label %L4198605
  ]
L4198572:
  store i64 4198572, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t22 = load i64, ptr %t21
  %t23 = add i64 0, 4206680
  %t24 = add i64 0, 8
  %t25 = call ptr @x64_store_addr(ptr %st, i64 %t23, i64 %t24)
  call void @__x64_perm_write(i64 %t23, i64 %t24)
  store volatile i64 %t22, ptr %t25, align 1
  %t26 = add i64 0, 4206680
  %t27 = call ptr @x64_addr(i64 %t26, i64 8)
  call void @__x64_perm_read(i64 %t26, i64 8)
  %t28 = load volatile i64, ptr %t27, align 1
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t28, ptr %t29
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t31 = load i64, ptr %t30
  %t32 = mul i64 %t31, 8
  %t33 = add i64 %t32, 4202560
  %t34 = call ptr @x64_addr(i64 %t33, i64 8)
  call void @__x64_perm_read(i64 %t33, i64 8)
  %t35 = load volatile i64, ptr %t34, align 1
  call void @__x64_call(i64 %t35, ptr %st)
  ret void
L4198593:
  store i64 4198593, ptr %t1
  %t36 = add i64 0, 40
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t38 = and i64 %t36, 4294967295
  store i64 %t38, ptr %t37
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t40 = load i64, ptr %t39
  %t41 = icmp eq i64 %t40, 0
  br i1 %t41, label %x64flat42, label %x64frame42
x64flat42:
  ret void
x64frame42:
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t44 = load i64, ptr %t43
  %t45 = call ptr @x64_addr(i64 %t44, i64 8)
  call void @__x64_perm_read(i64 %t44, i64 8)
  %t46 = load volatile i64, ptr %t45, align 1
  %t47 = icmp eq i64 %t46, %t40
  %t48 = icmp eq i64 %t40, -1
  %t49 = or i1 %t47, %t48
  br i1 %t49, label %x64ok50, label %x64bad50
x64bad50:
  call void @__x64_trap(i64 4198598, i64 8)
  unreachable
x64ok50:
  %t51 = add i64 %t44, 8
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t51, ptr %t52
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t46, ptr %t53
  ret void
L4198599:
  store i64 4198599, ptr %t1
  %t54 = add i64 0, 50
  %t55 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t56 = and i64 %t54, 4294967295
  store i64 %t56, ptr %t55
  %t57 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t58 = load i64, ptr %t57
  %t59 = icmp eq i64 %t58, 0
  br i1 %t59, label %x64flat60, label %x64frame60
x64flat60:
  ret void
x64frame60:
  %t61 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t62 = load i64, ptr %t61
  %t63 = call ptr @x64_addr(i64 %t62, i64 8)
  call void @__x64_perm_read(i64 %t62, i64 8)
  %t64 = load volatile i64, ptr %t63, align 1
  %t65 = icmp eq i64 %t64, %t58
  %t66 = icmp eq i64 %t58, -1
  %t67 = or i1 %t65, %t66
  br i1 %t67, label %x64ok68, label %x64bad68
x64bad68:
  call void @__x64_trap(i64 4198604, i64 8)
  unreachable
x64ok68:
  %t69 = add i64 %t62, 8
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t69, ptr %t70
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t64, ptr %t71
  ret void
L4198605:
  store i64 4198605, ptr %t1
  %t72 = add i64 0, 60
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t74 = and i64 %t72, 4294967295
  store i64 %t74, ptr %t73
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t76 = load i64, ptr %t75
  %t77 = icmp eq i64 %t76, 0
  br i1 %t77, label %x64flat78, label %x64frame78
x64flat78:
  ret void
x64frame78:
  %t79 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t80 = load i64, ptr %t79
  %t81 = call ptr @x64_addr(i64 %t80, i64 8)
  call void @__x64_perm_read(i64 %t80, i64 8)
  %t82 = load volatile i64, ptr %t81, align 1
  %t83 = icmp eq i64 %t82, %t76
  %t84 = icmp eq i64 %t76, -1
  %t85 = or i1 %t83, %t84
  br i1 %t85, label %x64ok86, label %x64bad86
x64bad86:
  call void @__x64_trap(i64 4198610, i64 8)
  unreachable
x64ok86:
  %t87 = add i64 %t80, 8
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t87, ptr %t88
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t82, ptr %t89
  ret void
}
define internal void @x64_00000000004010d3__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198611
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
  call void @__x64_trap(i64 4198611, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198611, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198611 [
    i64 4198711, label %L4198711
    i64 4198722, label %L4198722
    i64 4198727, label %L4198727
    i64 4198734, label %L4198734
  ]
L4198611:
  store i64 4198611, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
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
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t38 = load i64, ptr %t37
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t40 = load i64, ptr %t39
  %t41 = sub i64 %t40, 8
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t41, ptr %t42
  %t43 = add i64 0, 8
  %t44 = call ptr @x64_store_addr(ptr %st, i64 %t41, i64 %t43)
  call void @__x64_perm_write(i64 %t41, i64 %t43)
  store volatile i64 %t38,
 ptr %t44, align 1
  %t45 = add i64 0, 0
  %t46 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t47 = and i64 %t45, 4294967295
  store i64 %t47, ptr %t46
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t49 = load i64, ptr %t48
  %t50 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t51 = load i64, ptr %t50
  %t52 = sub i64 %t51, 8
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t52, ptr %t53
  %t54 = add i64 0, 8
  %t55 = call ptr @x64_store_addr(ptr %st, i64 %t52, i64 %t54)
  call void @__x64_perm_write(i64 %t52, i64 %t54)
  %t56 = add i64 0, 4198625
  store volatile i64 %t56, ptr %t55, align 1
  %t57 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t56, ptr %t57
  %t58 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198572, ptr %t58
  call void @x64_00000000004010ac_lj_stored(ptr %st)
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t49, ptr %t59
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t61 = load i64, ptr %t60
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t61, ptr %t62
  %t63 = add i64 0, 1
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t65 = and i64 %t63, 4294967295
  store i64 %t65, ptr %t64
  %t66 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t67 = load i64, ptr %t66
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t69 = load i64, ptr %t68
  %t70 = sub i64 %t69, 8
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t70, ptr %t71
  %t72 = add i64 0, 8
  %t73 = call ptr @x64_store_addr(ptr %st, i64 %t70, i64 %t72)
  call void @__x64_perm_write(i64 %t70, i64 %t72)
  %t74 = add i64 0, 4198638
  store volatile i64 %t74, ptr %t73, align 1
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t74, ptr %t75
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198572, ptr %t76
  call void @x64_00000000004010ac_lj_stored(ptr %st)
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t67, ptr %t77
  %t78 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t79 = load i64, ptr %t78
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t79, ptr %t80
  %t81 = add i64 0, 2
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t83 = and i64 %t81, 4294967295
  store i64 %t83, ptr %t82
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t85 = load i64, ptr %t84
  %t86 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t87 = load i64, ptr %t86
  %t88 = sub i64 %t87, 8
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t88, ptr %t89
  %t90 = add i64 0, 8
  %t91 = call ptr @x64_store_addr(ptr %st, i64 %t88, i64 %t90)
  call void @__x64_perm_write(i64 %t88, i64 %t90)
  %t92 = add i64 0, 4198651
  store volatile i64 %t92, ptr %t91, align 1
  %t93 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t92, ptr %t93
  %t94 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198572, ptr %t94
  call void @x64_00000000004010ac_lj_stored(ptr %st)
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t85, ptr %t95
  %t96 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t97 = load i64, ptr %t96
  %t98 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t97, ptr %t98
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t100 = load i64, ptr %t99
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t100, ptr %t101
  %t102 = add i64 0, 4202496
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
  %t113 = add i64 0, 4198667
  store volatile i64 %t113, ptr %t112, align 1
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t113, ptr %t114
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t115
  call void @x64_0000000000401000_rec(ptr %st)
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t106, ptr %t116
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t118 = load i64, ptr %t117
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t118, ptr %t119
  %t120 = add i64 0, 4202504
  %t121 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t122 = and i64 %t120, 4294967295
  store i64 %t122, ptr %t121
  %t123 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t124 = load i64, ptr %t123
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t126 = load i64, ptr %t125
  %t127 = sub i64 %t126, 8
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t127, ptr %t128
  %t129 = add i64 0, 8
  %t130 = call ptr @x64_store_addr(ptr %st, i64 %t127, i64 %t129)
  call void @__x64_perm_write(i64 %t127, i64 %t129)
  %t131 = add i64 0, 4198680
  store volatile i64 %t131, ptr %t130, align 1
  %t132 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t131, ptr %t132
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t133
  call void @x64_0000000000401000_rec(ptr %st)
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t124, ptr %t134
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t136 = load i64, ptr %t135
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t136, ptr %t137
  %t138 = add i64 0, 4202512
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t140 = and i64 %t138, 4294967295
  store i64 %t140, ptr %t139
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t142 = load i64, ptr %t141
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t144 = load i64, ptr %t143
  %t145 = sub i64 %t144, 8
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t145, ptr %t146
  %t147 = add i64 0, 8
  %t148 = call ptr @x64_store_addr(ptr %st, i64 %t145, i64 %t147)
  call void @__x64_perm_write(i64 %t145, i64 %t147)
  %t149 = add i64 0, 4198693
  store volatile i64 %t149, ptr %t148, align 1
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t149, ptr %t150
  %t151 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t151
  call void @x64_0000000000401000_rec(ptr %st)
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t142, ptr %t152
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t154 = load i64, ptr %t153
  %t155 = add i64 0, 40
  %t156 = sub i64 %t154, %t155
  %t157 = icmp ult i64 %t154, %t155
  %t158 = icmp eq i64 %t156, 0
  %t159 = icmp slt i64 %t156, 0
  %t160 = xor i64 %t154, %t155
  %t161 = xor i64 %t154, %t156
  %t162 = and i64 %t160, %t161
  %t163 = icmp slt i64 %t162, 0
  %t164 = trunc i64 %t156 to i8
  %t165 = call i8 @llvm.ctpop.i8(i8 %t164)
  %t166 = and i8 %t165, 1
  %t167 = icmp eq i8 %t166, 0
  %t168 = load i64, ptr %t2
  %t169 = and i64 %t168, -2246
  %t170 = select i1 %t158, i64 64, i64 0
  %t171 = select i1 %t159, i64 128, i64 0
  %t172 = select i1 %t163, i64 2048, i64 0
  %t173 = select i1 %t167, i64 4, i64 0
  %t174 = or i64 %t170, %t171
  %t175 = or i64 %t174, %t172
  %t176 = or i64 %t175, %t173
  %t177 = select i1 %t157, i64 1, i64 0
  %t178 = or i64 %t176, %t177
  %t179 = or i64 %t178, %t169
  store i64 %t179, ptr %t2
  %t180 = load i64, ptr %t2
  %t181 = and i64 %t180, 64
  %t182 = icmp ne i64 %t181, 0
  %t183 = zext i1 %t182 to i64
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t185 = load i64, ptr %t184
  %t186 = and i64 %t183, 255
  %t187 = and i64 %t185, 18446744073709551360
  %t188 = or i64 %t186, %t187
  store i64 %t188, ptr %t184
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t190 = load i64, ptr %t189
  %t191 = add i64 0, 50
  %t192 = sub i64 %t190, %t191
  %t193 = icmp ult i64 %t190, %t191
  %t194 = icmp eq i64 %t192, 0
  %t195 = icmp slt i64 %t192, 0
  %t196 = xor i64 %t190, %t191
  %t197 = xor i64 %t190, %t192
  %t198 = and i64 %t196, %t197
  %t199 = icmp slt i64 %t198, 0
  %t200 = trunc i64 %t192 to i8
  %t201 = call i8 @llvm.ctpop.i8(i8 %t200)
  %t202 = and i8 %t201, 1
  %t203 = icmp eq i8 %t202, 0
  %t204 = load i64, ptr %t2
  %t205 = and i64 %t204, -2246
  %t206 = select i1 %t194, i64 64, i64 0
  %t207 = select i1 %t195, i64 128, i64 0
  %t208 = select i1 %t199, i64 2048, i64 0
  %t209 = select i1 %t203, i64 4, i64 0
  %t210 = or i64 %t206, %t207
  %t211 = or i64 %t210, %t208
  %t212 = or i64 %t211, %t209
  %t213 = select i1 %t193, i64 1, i64 0
  %t214 = or i64 %t212, %t213
  %t215 = or i64 %t214, %t205
  store i64 %t215, ptr %t2
  %t216 = load i64, ptr %t2
  %t217 = and i64 %t216, 64
  %t218 = icmp ne i64 %t217, 0
  %t219 = zext i1 %t218 to i64
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t221 = load i64, ptr %t220
  %t222 = and i64 %t219, 255
  %t223 = and i64 %t221, 18446744073709551360
  %t224 = or i64 %t222, %t223
  store i64 %t224, ptr %t220
  %t225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t226 = load i8, ptr %t225
  %t227 = zext i8 %t226 to i64
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t229 = load i8, ptr %t228
  %t230 = zext i8 %t229 to i64
  %t231 = trunc i64 %t227 to i8
  %t232 = trunc i64 %t230 to i8
  %t233 = and i8 %t231, %t232
  %t234 = icmp eq i8 %t233, 0
  %t235 = icmp slt i8 %t233, 0
  %t236 = icmp eq i1 true, false
  %t237 = icmp eq i1 true, false
  %t238 = call i8 @llvm.ctpop.i8(i8 %t233)
  %t239 = and i8 %t238, 1
  %t240 = icmp eq i8 %t239, 0
  %t241 = load i64, ptr %t2
  %t242 = and i64 %t241, -2246
  %t243 = select i1 %t234, i64 64, i64 0
  %t244 = select i1 %t235, i64 128, i64 0
  %t245 = select i1 %t237, i64 2048, i64 0
  %t246 = select i1 %t240, i64 4, i64 0
  %t247 = or i64 %t243, %t244
  %t248 = or i64 %t247, %t245
  %t249 = or i64 %t248, %t246
  %t250 = select i1 %t236, i64 1, i64 0
  %t251 = or i64 %t249, %t250
  %t252 = or i64 %t251, %t242
  store i64 %t252, ptr %t2
  %t253 = load i64, ptr %t2
  %t254 = and i64 %t253, 64
  %t255 = icmp ne i64 %t254, 0
  br i1 %t255, label %L4198722, label %L4198711
L4198711:
  store i64 4198711, ptr %t1
  %t256 = add i64 0, 46
  %t257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t258 = and i64 %t256, 4294967295
  store i64 %t258, ptr %t257
  %t259 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t260 = load i64, ptr %t259
  %t261 = add i64 0, 60
  %t262 = sub i64 %t260, %t261
  %t263 = icmp ult i64 %t260, %t261
  %t264 = icmp eq i64 %t262, 0
  %t265 = icmp slt i64 %t262, 0
  %t266 = xor i64 %t260, %t261
  %t267 = xor i64 %t260, %t262
  %t268 = and i64 %t266, %t267
  %t269 = icmp slt i64 %t268, 0
  %t270 = trunc i64 %t262 to i8
  %t271 = call i8 @llvm.ctpop.i8(i8 %t270)
  %t272 = and i8 %t271, 1
  %t273 = icmp eq i8 %t272, 0
  %t274 = load i64, ptr %t2
  %t275 = and i64 %t274, -2246
  %t276 = select i1 %t264, i64 64, i64 0
  %t277 = select i1 %t265, i64 128, i64 0
  %t278 = select i1 %t269, i64 2048, i64 0
  %t279 = select i1 %t273, i64 4, i64 0
  %t280 = or i64 %t276, %t277
  %t281 = or i64 %t280, %t278
  %t282 = or i64 %t281, %t279
  %t283 = select i1 %t263, i64 1, i64 0
  %t284 = or i64 %t282, %t283
  %t285 = or i64 %t284, %t275
  store i64 %t285, ptr %t2
  %t286 = load i64, ptr %t2
  %t287 = and i64 %t286, 64
  %t288 = icmp ne i64 %t287, 0
  br i1 %t288, label %L4198727, label %L4198722
L4198722:
  store i64 4198722, ptr %t1
  %t289 = add i64 0, 1
  %t290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t291 = and i64 %t289, 4294967295
  store i64 %t291, ptr %t290
  br label %L4198727
L4198727:
  store i64 4198727, ptr %t1
  %t292 = add i64 0, 60
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t294 = and i64 %t292, 4294967295
  store i64 %t294, ptr %t293
  %t295 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t296 = load i64, ptr %t295
  %t297 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t298 = load i64, ptr %t297
  %t299 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t300 = load i64, ptr %t299
  %t301 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t302 = load i64, ptr %t301
  %t303 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t304 = load i64, ptr %t303
  %t305 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t306 = load i64, ptr %t305
  %t307 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t308 = load i64, ptr %t307
  %t309 = call i64 @__x64_syscall(ptr %st, i64 %t296, i64 %t298, i64 %t300, i64 %t302, i64 %t304, i64 %t306, i64 %t308)
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t309, ptr %t310
  br label %L4198734
L4198734:
  store i64 4198734, ptr %t1
  br label %L4198734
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
  store i64 4198611, ptr %t7
  call void @x64_00000000004010d3__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
