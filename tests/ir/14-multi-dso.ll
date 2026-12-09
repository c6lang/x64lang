; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/multi
; module 0: multi at 0x0000000000400000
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
@x64_image_entry = global i64 4198496, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [6 x i8] c"\6d\75\6c\74\69\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [12 x i8] c"\62\6f\75\6e\63\65\5f\65\76\65\6e\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [11 x i8] c"\62\6f\75\6e\63\65\5f\6f\64\64\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr = global [3 x i64] [i64 4198400, i64 4198448, i64 4198496], align 8
@x64_diag_fn_size = global [3 x i64] [i64 48, i64 48, i64 187], align 8
@x64_diag_fn_name = global [3 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\60\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\f0\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\1b\01\00\00\00\00\00\00\1b\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\a0\00\00\00\00\00\00\00\a0\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\a0\20\00\00\00\00\00\00\a0\30\40\00\00\00\00\00\a0\30\40\00\00\00\00\00\08\00\00\00\00\00\00\00\08\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\34\1f\f7\75\31\83\7e\be\30\c2\06\a4\04\6c\2b\6b\de\25\9a\e5", align 1
@x64_img_0_1 = private unnamed_addr constant [283 x i8] c"\55\48\89\e5\48\83\ec\10\48\89\7d\f8\48\83\7d\f8\00\7f\07\b8\00\00\00\00\eb\14\48\8b\45\f8\48\83\e8\01\48\89\c7\e8\06\00\00\00\48\83\c0\03\c9\c3\55\48\89\e5\48\83\ec\10\48\89\7d\f8\48\83\7d\f8\00\7f\07\b8\01\00\00\00\eb\14\48\8b\45\f8\48\83\e8\01\48\89\c7\e8\a6\ff\ff\ff\48\83\c0\02\c9\c3\55\48\89\e5\48\83\ec\30\48\8b\05\31\20\00\00\48\89\c7\e8\89\ff\ff\ff\48\89\45\f8\48\c7\45\f0\00\00\00\00\48\c7\45\e8\00\00\00\00\b8\01\00\00\00\bf\01\00\00\00\be\00\20\40\00\ba\06\00\00\00\0f\05\48\89\45\e8\b8\14\00\00\00\bf\01\00\00\00\be\80\20\40\00\ba\02\00\00\00\0f\05\48\89\45\f0\48\83\7d\f8\1e\75\24\48\c7\45\d8\00\00\00\00\b8\01\00\00\00\bf\01\00\00\00\be\30\20\40\00\ba\12\00\00\00\0f\05\48\89\45\d8\eb\22\48\c7\45\e0\00\00\00\00\b8\01\00\00\00\bf\01\00\00\00\be\50\20\40\00\ba\15\00\00\00\0f\05\48\89\45\e0\b8\3c\00\00\00\ba\1a\00\00\00\48\89\d7\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [160 x i8] c"\6d\75\6c\74\69\3a\00\00\20\63\61\6c\6c\2d\63\68\61\69\6e\00\00\00\00\00\20\2b\20\77\72\69\74\65\76\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\20\2b\20\74\68\72\65\65\2d\73\79\73\63\61\6c\6c\73\0a\00\00\00\00\00\00\00\00\00\00\00\00\00\00\20\2b\20\75\6e\65\78\70\65\63\74\65\64\2d\62\6f\75\6e\63\65\0a\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\08\20\40\00\00\00\00\00\0b\00\00\00\00\00\00\00\18\20\40\00\00\00\00\00\09\00\00\00\00\00\00\00", align 1
@x64_img_0_3 = private unnamed_addr constant [8 x i8] c"\0c\00\00\00\00\00\00\00", align 1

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
  %t3 = icmp ule i64 %width, 283
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 283, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 283, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 160, i1 false)
  %t4 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 12448
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t4, ptr align 1 @x64_img_0_3, i64 8, i1 false)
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
@x64_dispatch_addr = private constant [12 x i64] [
    i64 4198400,
    i64 4198419,
    i64 4198426,
    i64 4198446,
    i64 4198448,
    i64 4198467,
    i64 4198474,
    i64 4198494,
    i64 4198496,
    i64 4198598,
    i64 4198634,
    i64 4198668
], align 8
@x64_dispatch_fn = private constant [12 x ptr] [
    ptr @x64_0000000000401000_bounce_even,
    ptr @x64_0000000000401000_bounce_even,
    ptr @x64_0000000000401000_bounce_even,
    ptr @x64_0000000000401000_bounce_even,
    ptr @x64_0000000000401030_bounce_odd,
    ptr @x64_0000000000401030_bounce_odd,
    ptr @x64_0000000000401030_bounce_odd,
    ptr @x64_0000000000401030_bounce_odd,
    ptr @x64_0000000000401060__start,
    ptr @x64_0000000000401060__start,
    ptr @x64_0000000000401060__start,
    ptr @x64_0000000000401060__start
], align 8
@x64_dispatch_kind = private constant [12 x i8] [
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
  %t3 = phi i64 [ 12, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [12 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [12 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [12 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_bounce_even(ptr %st) {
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
    i64 4198419, label %L4198419
    i64 4198426, label %L4198426
    i64 4198446, label %L4198446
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
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t33 = load i64, ptr %t32
  %t34 = add i64 0, 16
  %t35 = sub i64 %t33, %t34
  %t36 = icmp ult i64 %t33, %t34
  %t37 = icmp eq i64 %t35, 0
  %t38 = icmp slt i64 %t35, 0
  %t39 = xor i64 %t33, %t34
  %t40 = xor i64 %t33, %t35
  %t41 = and i64 %t39, %t40
  %t42 = icmp slt i64 %t41, 0
  %t43 = trunc i64 %t35 to i8
  %t44 = call i8 @llvm.ctpop.i8(i8 %t43)
  %t45 = and i8 %t44, 1
  %t46 = icmp eq i8 %t45, 0
  %t47 = load i64, ptr %t2
  %t48 = and i64 %t47, -2246
  %t49 = select i1 %t37, i64 64, i64 0
  %t50 = select i1 %t38, i64 128, i64 0
  %t51 = select i1 %t42, i64 2048, i64 0
  %t52 = select i1 %t46, i64 4, i64 0
  %t53 = or i64 %t49, %t50
  %t54 = or i64 %t53, %t51
  %t55 = or i64 %t54, %t52
  %t56 = select i1 %t36, i64 1, i64 0
  %t57 = or i64 %t55, %t56
  %t58 = or i64 %t57, %t48
  store i64 %t58, ptr %t2
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t35, ptr %t59
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t61 = load i64, ptr %t60
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t63 = load i64, ptr %t62
  %t64 = add i64 %t63, -8
  %t65 = add i64 0, 8
  %t66 = call ptr @x64_store_addr(ptr %st, i64 %t64, i64 %t65)
  call void @__x64_perm_write(i64 %t64, i64 %t65)
  store volatile i64 %t61, ptr %t66, align 1
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t68 = load i64, ptr %t67
  %t69 = add i64 %t68, -8
  %t70 = call ptr @x64_addr(i64 %t69, i64 8)
  call void @__x64_perm_read(i64 %t69, i64 8)
  %t71 = load volatile i64, ptr %t70, align 1
  %t72 = add i64 0, 0
  %t73 = sub i64 %t71, %t72
  %t74 = icmp ult i64 %t71, %t72
  %t75 = icmp eq i64 %t73, 0
  %t76 = icmp slt i64 %t73, 0
  %t77 = xor i64 %t71, %t72
  %t78 = xor i64 %t71, %t73
  %t79 = and i64 %t77, %t78
  %t80 = icmp slt i64 %t79, 0
  %t81 = trunc i64 %t73 to i8
  %t82 = call i8 @llvm.ctpop.i8(i8 %t81)
  %t83 = and i8 %t82, 1
  %t84 = icmp eq i8 %t83, 0
  %t85 = load i64, ptr %t2
  %t86 = and i64 %t85, -2246
  %t87 = select i1 %t75, i64 64, i64 0
  %t88 = select i1 %t76, i64 128, i64 0
  %t89 = select i1 %t80, i64 2048, i64 0
  %t90 = select i1 %t84, i64 4, i64 0
  %t91 = or i64 %t87, %t88
  %t92 = or i64 %t91, %t89
  %t93 = or i64 %t92, %t90
  %t94 = select i1 %t74, i64 1, i64 0
  %t95 = or i64 %t93, %t94
  %t96 = or i64 %t95, %t86
  store i64 %t96, ptr %t2
  %t97 = load i64, ptr %t2
  %t98 = and i64 %t97, 64
  %t99 = icmp ne i64 %t98, 0
  %t100 = load i64, ptr %t2
  %t101 = and i64 %t100, 128
  %t102 = icmp ne i64 %t101, 0
  %t103 = load i64, ptr %t2
  %t104 = and i64 %t103, 2048
  %t105 = icmp ne i64 %t104, 0
  %t106 = xor i1 %t102, %t105
  %t107 = xor i1 %t106, true
  %t108 = xor i1 %t99, true
  %t109 = and i1 %t107, %t108
  br i1 %t109, label %L4198426, label %L4198419
L4198419:
  store i64 4198419, ptr %t1
  %t110 = add i64 0, 0
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t112 = and i64 %t110, 4294967295
  store i64 %t112, ptr %t111
  br label %L4198446
L4198426:
  store i64 4198426, ptr %t1
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t114 = load i64, ptr %t113
  %t115 = add i64 %t114, -8
  %t116 = call ptr @x64_addr(i64 %t115, i64 8)
  call void @__x64_perm_read(i64 %t115, i64 8)
  %t117 = load volatile i64, ptr %t116, align 1
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t117, ptr %t118
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t120 = load i64, ptr %t119
  %t121 = add i64 0, 1
  %t122 = sub i64 %t120, %t121
  %t123 = icmp ult i64 %t120, %t121
  %t124 = icmp eq i64 %t122, 0
  %t125 = icmp slt i64 %t122, 0
  %t126 = xor i64 %t120, %t121
  %t127 = xor i64 %t120, %t122
  %t128 = and i64 %t126, %t127
  %t129 = icmp slt i64 %t128, 0
  %t130 = trunc i64 %t122 to i8
  %t131 = call i8 @llvm.ctpop.i8(i8 %t130)
  %t132 = and i8 %t131, 1
  %t133 = icmp eq i8 %t132, 0
  %t134 = load i64, ptr %t2
  %t135 = and i64 %t134, -2246
  %t136 = select i1 %t124, i64 64, i64 0
  %t137 = select i1 %t125, i64 128, i64 0
  %t138 = select i1 %t129, i64 2048, i64 0
  %t139 = select i1 %t133, i64 4, i64 0
  %t140 = or i64 %t136, %t137
  %t141 = or i64 %t140, %t138
  %t142 = or i64 %t141, %t139
  %t143 = select i1 %t123, i64 1, i64 0
  %t144 = or i64 %t142, %t143
  %t145 = or i64 %t144, %t135
  store i64 %t145, ptr %t2
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t122, ptr %t146
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t148 = load i64, ptr %t147
  %t149 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t148, ptr %t149
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t151 = load i64, ptr %t150
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t153 = load i64, ptr %t152
  %t154 = sub i64 %t153, 8
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t154, ptr %t155
  %t156 = add i64 0, 8
  %t157 = call ptr @x64_store_addr(ptr %st, i64 %t154, i64 %t156)
  call void @__x64_perm_write(i64 %t154, i64 %t156)
  %t158 = add i64 0, 4198442
  store volatile i64 %t158, ptr %t157, align 1
  %t159 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t158, ptr %t159
  %t160 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198448, ptr %t160
  call void @x64_0000000000401030_bounce_odd(ptr %st)
  %t161 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t151, ptr %t161
  %t162 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t163 = load i64, ptr %t162
  %t164 = add i64 0, 3
  %t165 = add i64 %t163, %t164
  %t166 = icmp ult i64 %t165, %t163
  %t167 = icmp eq i64 %t165, 0
  %t168 = icmp slt i64 %t165, 0
  %t169 = xor i64 %t163, %t165
  %t170 = xor i64 %t164, %t165
  %t171 = and i64 %t169, %t170
  %t172 = icmp slt i64 %t171, 0
  %t173 = trunc i64 %t165 to i8
  %t174 = call i8 @llvm.ctpop.i8(i8 %t173)
  %t175 = and i8 %t174, 1
  %t176 = icmp eq i8 %t175, 0
  %t177 = load i64, ptr %t2
  %t178 = and i64 %t177, -2246
  %t179 = select i1 %t167, i64 64, i64 0
  %t180 = select i1 %t168, i64 128, i64 0
  %t181 = select i1 %t172, i64 2048, i64 0
  %t182 = select i1 %t176, i64 4, i64 0
  %t183 = or i64 %t179, %t180
  %t184 = or i64 %t183, %t181
  %t185 = or i64 %t184, %t182
  %t186 = select i1 %t166, i64 1, i64 0
  %t187 = or i64 %t185, %t186
  %t188 = or i64 %t187, %t178
  store i64 %t188, ptr %t2
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t165, ptr %t189
  br label %L4198446
L4198446:
  store i64 4198446, ptr %t1
  %t190 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t191 = load i64, ptr %t190
  %t192 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t191, ptr %t192
  %t193 = call ptr @x64_addr(i64 %t191, i64 8)
  call void @__x64_perm_read(i64 %t191, i64 8)
  %t194 = load volatile i64, ptr %t193, align 1
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t194, ptr %t195
  %t196 = add i64 %t191, 8
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t196, ptr %t197
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t199 = load i64, ptr %t198
  %t200 = icmp eq i64 %t199, 0
  br i1 %t200, label %x64flat201, label %x64frame201
x64flat201:
  ret void
x64frame201:
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t203 = load i64, ptr %t202
  %t204 = call ptr @x64_addr(i64 %t203, i64 8)
  call void @__x64_perm_read(i64 %t203, i64 8)
  %t205 = load volatile i64, ptr %t204, align 1
  %t206 = icmp eq i64 %t205, %t199
  %t207 = icmp eq i64 %t199, -1
  %t208 = or i1 %t206, %t207
  br i1 %t208, label %x64ok209, label %x64bad209
x64bad209:
  call void @__x64_trap(i64 4198447, i64 8)
  unreachable
x64ok209:
  %t210 = add i64 %t203, 8
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t210, ptr %t211
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t205, ptr %t212
  ret void
}
define internal void @x64_0000000000401030_bounce_odd(ptr %st) {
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
    i64 4198467, label %L4198467
    i64 4198474, label %L4198474
    i64 4198494, label %L4198494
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t30 = load i64, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t30, ptr %t31
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t33 = load i64, ptr %t32
  %t34 = add i64 0, 16
  %t35 = sub i64 %t33, %t34
  %t36 = icmp ult i64 %t33, %t34
  %t37 = icmp eq i64 %t35, 0
  %t38 = icmp slt i64 %t35, 0
  %t39 = xor i64 %t33, %t34
  %t40 = xor i64 %t33, %t35
  %t41 = and i64 %t39, %t40
  %t42 = icmp slt i64 %t41, 0
  %t43 = trunc i64 %t35 to i8
  %t44 = call i8 @llvm.ctpop.i8(i8 %t43)
  %t45 = and i8 %t44, 1
  %t46 = icmp eq i8 %t45, 0
  %t47 = load i64, ptr %t2
  %t48 = and i64 %t47, -2246
  %t49 = select i1 %t37, i64 64, i64 0
  %t50 = select i1 %t38, i64 128, i64 0
  %t51 = select i1 %t42, i64 2048, i64 0
  %t52 = select i1 %t46, i64 4, i64 0
  %t53 = or i64 %t49, %t50
  %t54 = or i64 %t53, %t51
  %t55 = or i64 %t54, %t52
  %t56 = select i1 %t36, i64 1, i64 0
  %t57 = or i64 %t55, %t56
  %t58 = or i64 %t57, %t48
  store i64 %t58, ptr %t2
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t35, ptr %t59
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t61 = load i64, ptr %t60
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t63 = load i64, ptr %t62
  %t64 = add i64 %t63, -8
  %t65 = add i64 0, 8
  %t66 = call ptr @x64_store_addr(ptr %st, i64 %t64, i64 %t65)
  call void @__x64_perm_write(i64 %t64, i64 %t65)
  store volatile i64 %t61, ptr %t66, align 1
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t68 = load i64, ptr %t67
  %t69 = add i64 %t68, -8
  %t70 = call ptr @x64_addr(i64 %t69, i64 8)
  call void @__x64_perm_read(i64 %t69, i64 8)
  %t71 = load volatile i64, ptr %t70, align 1
  %t72 = add i64 0, 0
  %t73 = sub i64 %t71, %t72
  %t74 = icmp ult i64 %t71, %t72
  %t75 = icmp eq i64 %t73, 0
  %t76 = icmp slt i64 %t73, 0
  %t77 = xor i64 %t71, %t72
  %t78 = xor i64 %t71, %t73
  %t79 = and i64 %t77, %t78
  %t80 = icmp slt i64 %t79, 0
  %t81 = trunc i64 %t73 to i8
  %t82 = call i8 @llvm.ctpop.i8(i8 %t81)
  %t83 = and i8 %t82, 1
  %t84 = icmp eq i8 %t83, 0
  %t85 = load i64, ptr %t2
  %t86 = and i64 %t85, -2246
  %t87 = select i1 %t75, i64 64, i64 0
  %t88 = select i1 %t76, i64 128, i64 0
  %t89 = select i1 %t80, i64 2048, i64 0
  %t90 = select i1 %t84, i64 4, i64 0
  %t91 = or i64 %t87, %t88
  %t92 = or i64 %t91, %t89
  %t93 = or i64 %t92, %t90
  %t94 = select i1 %t74, i64 1, i64 0
  %t95 = or i64 %t93, %t94
  %t96 = or i64 %t95, %t86
  store i64 %t96, ptr %t2
  %t97 = load i64, ptr %t2
  %t98 = and i64 %t97, 64
  %t99 = icmp ne i64 %t98, 0
  %t100 = load i64, ptr %t2
  %t101 = and i64 %t100, 128
  %t102 = icmp ne i64 %t101, 0
  %t103 = load i64, ptr %t2
  %t104 = and i64 %t103, 2048
  %t105 = icmp ne i64 %t104, 0
  %t106 = xor i1 %t102, %t105
  %t107 = xor i1 %t106, true
  %t108 = xor i1 %t99, true
  %t109 = and i1 %t107, %t108
  br i1 %t109, label %L4198474, label %L4198467
L4198467:
  store i64 4198467, ptr %t1
  %t110 = add i64 0, 1
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t112 = and i64 %t110, 4294967295
  store i64 %t112, ptr %t111
  br label %L4198494
L4198474:
  store i64 4198474, ptr %t1
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t114 = load i64, ptr %t113
  %t115 = add i64 %t114, -8
  %t116 = call ptr @x64_addr(i64 %t115, i64 8)
  call void @__x64_perm_read(i64 %t115, i64 8)
  %t117 = load volatile i64, ptr %t116, align 1
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t117, ptr %t118
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t120 = load i64, ptr %t119
  %t121 = add i64 0, 1
  %t122 = sub i64 %t120, %t121
  %t123 = icmp ult i64 %t120, %t121
  %t124 = icmp eq i64 %t122, 0
  %t125 = icmp slt i64 %t122, 0
  %t126 = xor i64 %t120, %t121
  %t127 = xor i64 %t120, %t122
  %t128 = and i64 %t126, %t127
  %t129 = icmp slt i64 %t128, 0
  %t130 = trunc i64 %t122 to i8
  %t131 = call i8 @llvm.ctpop.i8(i8 %t130)
  %t132 = and i8 %t131, 1
  %t133 = icmp eq i8 %t132, 0
  %t134 = load i64, ptr %t2
  %t135 = and i64 %t134, -2246
  %t136 = select i1 %t124, i64 64, i64 0
  %t137 = select i1 %t125, i64 128, i64 0
  %t138 = select i1 %t129, i64 2048, i64 0
  %t139 = select i1 %t133, i64 4, i64 0
  %t140 = or i64 %t136, %t137
  %t141 = or i64 %t140, %t138
  %t142 = or i64 %t141, %t139
  %t143 = select i1 %t123, i64 1, i64 0
  %t144 = or i64 %t142, %t143
  %t145 = or i64 %t144, %t135
  store i64 %t145, ptr %t2
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t122, ptr %t146
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t148 = load i64, ptr %t147
  %t149 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t148, ptr %t149
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t151 = load i64, ptr %t150
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t153 = load i64, ptr %t152
  %t154 = sub i64 %t153, 8
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t154, ptr %t155
  %t156 = add i64 0, 8
  %t157 = call ptr @x64_store_addr(ptr %st, i64 %t154, i64 %t156)
  call void @__x64_perm_write(i64 %t154, i64 %t156)
  %t158 = add i64 0, 4198490
  store volatile i64 %t158, ptr %t157, align 1
  %t159 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t158, ptr %t159
  %t160 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t160
  call void @x64_0000000000401000_bounce_even(ptr %st)
  %t161 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t151, ptr %t161
  %t162 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t163 = load i64, ptr %t162
  %t164 = add i64 0, 2
  %t165 = add i64 %t163, %t164
  %t166 = icmp ult i64 %t165, %t163
  %t167 = icmp eq i64 %t165, 0
  %t168 = icmp slt i64 %t165, 0
  %t169 = xor i64 %t163, %t165
  %t170 = xor i64 %t164, %t165
  %t171 = and i64 %t169, %t170
  %t172 = icmp slt i64 %t171, 0
  %t173 = trunc i64 %t165 to i8
  %t174 = call i8 @llvm.ctpop.i8(i8 %t173)
  %t175 = and i8 %t174, 1
  %t176 = icmp eq i8 %t175, 0
  %t177 = load i64, ptr %t2
  %t178 = and i64 %t177, -2246
  %t179 = select i1 %t167, i64 64, i64 0
  %t180 = select i1 %t168, i64 128, i64 0
  %t181 = select i1 %t172, i64 2048, i64 0
  %t182 = select i1 %t176, i64 4, i64 0
  %t183 = or i64 %t179, %t180
  %t184 = or i64 %t183, %t181
  %t185 = or i64 %t184, %t182
  %t186 = select i1 %t166, i64 1, i64 0
  %t187 = or i64 %t185, %t186
  %t188 = or i64 %t187, %t178
  store i64 %t188, ptr %t2
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t165, ptr %t189
  br label %L4198494
L4198494:
  store i64 4198494, ptr %t1
  %t190 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t191 = load i64, ptr %t190
  %t192 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t191, ptr %t192
  %t193 = call ptr @x64_addr(i64 %t191, i64 8)
  call void @__x64_perm_read(i64 %t191, i64 8)
  %t194 = load volatile i64, ptr %t193, align 1
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t194, ptr %t195
  %t196 = add i64 %t191, 8
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t196, ptr %t197
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t199 = load i64, ptr %t198
  %t200 = icmp eq i64 %t199, 0
  br i1 %t200, label %x64flat201, label %x64frame201
x64flat201:
  ret void
x64frame201:
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t203 = load i64, ptr %t202
  %t204 = call ptr @x64_addr(i64 %t203, i64 8)
  call void @__x64_perm_read(i64 %t203, i64 8)
  %t205 = load volatile i64, ptr %t204, align 1
  %t206 = icmp eq i64 %t205, %t199
  %t207 = icmp eq i64 %t199, -1
  %t208 = or i1 %t206, %t207
  br i1 %t208, label %x64ok209, label %x64bad209
x64bad209:
  call void @__x64_trap(i64 4198495, i64 8)
  unreachable
x64ok209:
  %t210 = add i64 %t203, 8
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t210, ptr %t211
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t205, ptr %t212
  ret void
}
define internal void @x64_0000000000401060__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198496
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
  call void @__x64_trap(i64 4198496, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198496, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198496 [
    i64 4198598, label %L4198598
    i64 4198634, label %L4198634
    i64 4198668, label %L4198668
  ]
L4198496:
  store i64 4198496, ptr %t1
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
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t33 = load i64, ptr %t32
  %t34 = add i64 0, 48
  %t35 = sub i64 %t33, %t34
  %t36 = icmp ult i64 %t33, %t34
  %t37 = icmp eq i64 %t35, 0
  %t38 = icmp slt i64 %t35, 0
  %t39 = xor i64 %t33, %t34
  %t40 = xor i64 %t33, %t35
  %t41 = and i64 %t39, %t40
  %t42 = icmp slt i64 %t41, 0
  %t43 = trunc i64 %t35 to i8
  %t44 = call i8 @llvm.ctpop.i8(i8 %t43)
  %t45 = and i8 %t44, 1
  %t46 = icmp eq i8 %t45, 0
  %t47 = load i64, ptr %t2
  %t48 = and i64 %t47, -2246
  %t49 = select i1 %t37, i64 64, i64 0
  %t50 = select i1 %t38, i64 128, i64 0
  %t51 = select i1 %t42, i64 2048, i64 0
  %t52 = select i1 %t46, i64 4, i64 0
  %t53 = or i64 %t49, %t50
  %t54 = or i64 %t53, %t51
  %t55 = or i64 %t54, %t52
  %t56 = select i1 %t36, i64 1, i64 0
  %t57 = or i64 %t55, %t56
  %t58 = or i64 %t57, %t48
  store i64 %t58, ptr %t2
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t35, ptr %t59
  %t60 = add i64 0, 4206752
  %t61 = call ptr @x64_addr(i64 %t60, i64 8)
  call void @__x64_perm_read(i64 %t60, i64 8)
  %t62 = load volatile i64, ptr %t61, align 1
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t62, ptr %t63
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t65 = load i64, ptr %t64
  %t66 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t65, ptr %t66
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t68 = load i64, ptr %t67
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t70 = load i64, ptr %t69
  %t71 = sub i64 %t70, 8
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t71, ptr %t72
  %t73 = add i64 0, 8
  %t74 = call ptr @x64_store_addr(ptr %st, i64 %t71, i64 %t73)
  call void @__x64_perm_write(i64 %t71, i64 %t73)
  %t75 = add i64 0, 4198519
  store volatile i64 %t75, ptr %t74, align 1
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t75, ptr %t76
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t77
  call void @x64_0000000000401000_bounce_even(ptr %st)
  %t78 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t68, ptr %t78
  %t79 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t80 = load i64, ptr %t79
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t82 = load i64, ptr %t81
  %t83 = add i64 %t82, -8
  %t84 = add i64 0, 8
  %t85 = call ptr @x64_store_addr(ptr %st, i64 %t83, i64 %t84)
  call void @__x64_perm_write(i64 %t83, i64 %t84)
  store volatile i64 %t80, ptr %t85, align 1
  %t86 = add i64 0, 0
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t88 = load i64, ptr %t87
  %t89 = add i64 %t88, -16
  %t90 = add i64 0, 8
  %t91 = call ptr @x64_store_addr(ptr %st, i64 %t89, i64 %t90)
  call void @__x64_perm_write(i64 %t89, i64 %t90)
  store volatile i64 %t86, ptr %t91, align 1
  %t92 = add i64 0, 0
  %t93 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t94 = load i64, ptr %t93
  %t95 = add i64 %t94, -24
  %t96 = add i64 0, 8
  %t97 = call ptr @x64_store_addr(ptr %st, i64 %t95, i64 %t96)
  call void @__x64_perm_write(i64 %t95, i64 %t96)
  store volatile i64 %t92, ptr %t97, align 1
  %t98 = add i64 0, 1
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t100 = and i64 %t98, 4294967295
  store i64 %t100, ptr %t99
  %t101 = add i64 0, 1
  %t102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t103 = and i64 %t101, 4294967295
  store i64 %t103, ptr %t102
  %t104 = add i64 0, 4202496
  %t105 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t106 = and i64 %t104, 4294967295
  store i64 %t106, ptr %t105
  %t107 = add i64 0, 6
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t109 = and i64 %t107, 4294967295
  store i64 %t109, ptr %t108
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t111 = load i64, ptr %t110
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t113 = load i64, ptr %t112
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t115 = load i64, ptr %t114
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t117 = load i64, ptr %t116
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t119 = load i64, ptr %t118
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t121 = load i64, ptr %t120
  %t122 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t123 = load i64, ptr %t122
  %t124 = call i64 @__x64_syscall(ptr %st, i64 %t111, i64 %t113, i64 %t115, i64 %t117, i64 %t119, i64 %t121, i64 %t123)
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t124, ptr %t125
  %t126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t127 = load i64, ptr %t126
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t129 = load i64, ptr %t128
  %t130 = add i64 %t129, -24
  %t131 = add i64 0, 8
  %t132 = call ptr @x64_store_addr(ptr %st, i64 %t130, i64 %t131)
  call void @__x64_perm_write(i64 %t130, i64 %t131)
  store volatile i64 %t127, ptr %t132, align 1
  %t133 = add i64 0, 20
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t135 = and i64 %t133, 4294967295
  store i64 %t135, ptr %t134
  %t136 = add i64 0, 1
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t138 = and i64 %t136, 4294967295
  store i64 %t138, ptr %t137
  %t139 = add i64 0, 4202624
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t141 = and i64 %t139, 4294967295
  store i64 %t141, ptr %t140
  %t142 = add i64 0, 2
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t144 = and i64 %t142, 4294967295
  store i64 %t144, ptr %t143
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t146 = load i64, ptr %t145
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t148 = load i64, ptr %t147
  %t149 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t150 = load i64, ptr %t149
  %t151 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t152 = load i64, ptr %t151
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t154 = load i64, ptr %t153
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t156 = load i64, ptr %t155
  %t157 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t158 = load i64, ptr %t157
  %t159 = call i64 @__x64_syscall(ptr %st, i64 %t146, i64 %t148, i64 %t150, i64 %t152, i64 %t154, i64 %t156, i64 %t158)
  %t160 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t159, ptr %t160
  %t161 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t162 = load i64, ptr %t161
  %t163 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t164 = load i64, ptr %t163
  %t165 = add i64 %t164, -16
  %t166 = add i64 0, 8
  %t167 = call ptr @x64_store_addr(ptr %st, i64 %t165, i64 %t166)
  call void @__x64_perm_write(i64 %t165, i64 %t166)
  store volatile i64 %t162, ptr %t167, align 1
  %t168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t169 = load i64, ptr %t168
  %t170 = add i64 %t169, -8
  %t171 = call ptr @x64_addr(i64 %t170, i64 8)
  call void @__x64_perm_read(i64 %t170, i64 8)
  %t172 = load volatile i64, ptr %t171, align 1
  %t173 = add i64 0, 30
  %t174 = sub i64 %t172, %t173
  %t175 = icmp ult i64 %t172, %t173
  %t176 = icmp eq i64 %t174, 0
  %t177 = icmp slt i64 %t174, 0
  %t178 = xor i64 %t172, %t173
  %t179 = xor i64 %t172, %t174
  %t180 = and i64 %t178, %t179
  %t181 = icmp slt i64 %t180, 0
  %t182 = trunc i64 %t174 to i8
  %t183 = call i8 @llvm.ctpop.i8(i8 %t182)
  %t184 = and i8 %t183, 1
  %t185 = icmp eq i8 %t184, 0
  %t186 = load i64, ptr %t2
  %t187 = and i64 %t186, -2246
  %t188 = select i1 %t176, i64 64, i64 0
  %t189 = select i1 %t177, i64 128, i64 0
  %t190 = select i1 %t181, i64 2048, i64 0
  %t191 = select i1 %t185, i64 4, i64 0
  %t192 = or i64 %t188, %t189
  %t193 = or i64 %t192, %t190
  %t194 = or i64 %t193, %t191
  %t195 = select i1 %t175, i64 1, i64 0
  %t196 = or i64 %t194, %t195
  %t197 = or i64 %t196, %t187
  store i64 %t197, ptr %t2
  %t198 = load i64, ptr %t2
  %t199 = and i64 %t198, 64
  %t200 = icmp ne i64 %t199, 0
  %t201 = xor i1 %t200, true
  br i1 %t201, label %L4198634, label %L4198598
L4198598:
  store i64 4198598, ptr %t1
  %t202 = add i64 0, 0
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t204 = load i64, ptr %t203
  %t205 = add i64 %t204, -40
  %t206 = add i64 0, 8
  %t207 = call ptr @x64_store_addr(ptr %st, i64 %t205, i64 %t206)
  call void @__x64_perm_write(i64 %t205, i64 %t206)
  store volatile i64 %t202, ptr %t207, align 1
  %t208 = add i64 0, 1
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t210 = and i64 %t208, 4294967295
  store i64 %t210, ptr %t209
  %t211 = add i64 0, 1
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t213 = and i64 %t211, 4294967295
  store i64 %t213, ptr %t212
  %t214 = add i64 0, 4202544
  %t215 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t216 = and i64 %t214, 4294967295
  store i64 %t216, ptr %t215
  %t217 = add i64 0, 18
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t219 = and i64 %t217, 4294967295
  store i64 %t219, ptr %t218
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t221 = load i64, ptr %t220
  %t222 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t223 = load i64, ptr %t222
  %t224 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t225 = load i64, ptr %t224
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t227 = load i64, ptr %t226
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t229 = load i64, ptr %t228
  %t230 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t231 = load i64, ptr %t230
  %t232 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t233 = load i64, ptr %t232
  %t234 = call i64 @__x64_syscall(ptr %st, i64 %t221, i64 %t223, i64 %t225, i64 %t227, i64 %t229, i64 %t231, i64 %t233)
  %t235 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t234, ptr %t235
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t237 = load i64, ptr %t236
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t239 = load i64, ptr %t238
  %t240 = add i64 %t239, -40
  %t241 = add i64 0, 8
  %t242 = call ptr @x64_store_addr(ptr %st, i64 %t240, i64 %t241)
  call void @__x64_perm_write(i64 %t240, i64 %t241)
  store volatile i64 %t237, ptr %t242, align 1
  br label %L4198668
L4198634:
  store i64 4198634, ptr %t1
  %t243 = add i64 0, 0
  %t244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t245 = load i64, ptr %t244
  %t246 = add i64 %t245, -32
  %t247 = add i64 0, 8
  %t248 = call ptr @x64_store_addr(ptr %st, i64 %t246, i64 %t247)
  call void @__x64_perm_write(i64 %t246, i64 %t247)
  store volatile i64 %t243, ptr %t248, align 1
  %t249 = add i64 0, 1
  %t250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t251 = and i64 %t249, 4294967295
  store i64 %t251, ptr %t250
  %t252 = add i64 0, 1
  %t253 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t254 = and i64 %t252, 4294967295
  store i64 %t254, ptr %t253
  %t255 = add i64 0, 4202576
  %t256 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t257 = and i64 %t255, 4294967295
  store i64 %t257, ptr %t256
  %t258 = add i64 0, 21
  %t259 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t260 = and i64 %t258, 4294967295
  store i64 %t260, ptr %t259
  %t261 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t262 = load i64, ptr %t261
  %t263 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t264 = load i64, ptr %t263
  %t265 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t266 = load i64, ptr %t265
  %t267 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t268 = load i64, ptr %t267
  %t269 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t270 = load i64, ptr %t269
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t272 = load i64, ptr %t271
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t274 = load i64, ptr %t273
  %t275 = call i64 @__x64_syscall(ptr %st, i64 %t262, i64 %t264, i64 %t266, i64 %t268, i64 %t270, i64 %t272, i64 %t274)
  %t276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t275, ptr %t276
  %t277 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t278 = load i64, ptr %t277
  %t279 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t280 = load i64, ptr %t279
  %t281 = add i64 %t280, -32
  %t282 = add i64 0, 8
  %t283 = call ptr @x64_store_addr(ptr %st, i64 %t281, i64 %t282)
  call void @__x64_perm_write(i64 %t281, i64 %t282)
  store volatile i64 %t278, ptr %t283, align 1
  br label %L4198668
L4198668:
  store i64 4198668, ptr %t1
  %t284 = add i64 0, 60
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t286 = and i64 %t284, 4294967295
  store i64 %t286, ptr %t285
  %t287 = add i64 0, 26
  %t288 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t289 = and i64 %t287, 4294967295
  store i64 %t289, ptr %t288
  %t290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t291 = load i64, ptr %t290
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t291, ptr %t292
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t294 = load i64, ptr %t293
  %t295 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t296 = load i64, ptr %t295
  %t297 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t298 = load i64, ptr %t297
  %t299 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t300 = load i64, ptr %t299
  %t301 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t302 = load i64, ptr %t301
  %t303 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t304 = load i64, ptr %t303
  %t305 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t306 = load i64, ptr %t305
  %t307 = call i64 @__x64_syscall(ptr %st, i64 %t294, i64 %t296, i64 %t298, i64 %t300, i64 %t302, i64 %t304, i64 %t306)
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t307, ptr %t308
  call void @__x64_trap(i64 4198683, i64 1)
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
  store i64 4198496, ptr %t7
  call void @x64_0000000000401060__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
