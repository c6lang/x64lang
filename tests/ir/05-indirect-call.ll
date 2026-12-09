; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/callind
; module 0: callind at 0x0000000000400000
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
@x64_image_entry = global i64 4198574, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [8 x i8] c"\63\61\6c\6c\69\6e\64\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [6 x i8] c"\66\5f\61\64\64\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [6 x i8] c"\66\5f\6d\75\6c\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [6 x i8] c"\66\5f\78\6f\72\00", align 1
@x64_diag_name_3 = private unnamed_addr constant [6 x i8] c"\66\5f\6e\65\67\00", align 1
@x64_diag_name_4 = private unnamed_addr constant [5 x i8] c"\72\65\63\32\00", align 1
@x64_diag_name_5 = private unnamed_addr constant [4 x i8] c"\72\65\63\00", align 1
@x64_diag_name_6 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 7, align 8
@x64_diag_fn_addr = global [7 x i64] [i64 4198400, i64 4198405, i64 4198410, i64 4198424, i64 4198431, i64 4198465, i64 4198574], align 8
@x64_diag_fn_size = global [7 x i64] [i64 5, i64 5, i64 14, i64 7, i64 34, i64 109, i64 241], align 8
@x64_diag_fn_name = global [7 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2, ptr @x64_diag_name_3, ptr @x64_diag_name_4, ptr @x64_diag_name_5, ptr @x64_diag_name_6], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\ae\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\b0\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\0a\00\09\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\9f\01\00\00\00\00\00\00\9f\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\11\00\00\00\00\00\00\00\11\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\20\20\00\00\00\00\00\00\20\30\40\00\00\00\00\00\20\30\40\00\00\00\00\00\40\00\00\00\00\00\00\00\48\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\61\a6\55\90\bb\14\78\20\c5\e7\b9\36\c8\92\82\ac\81\55\c0\a0", align 1
@x64_img_0_1 = private unnamed_addr constant [415 x i8] c"\48\8d\47\01\c3\48\8d\04\7f\c3\48\b8\a5\a5\a5\a5\a5\a5\a5\a5\48\31\f8\c3\48\89\f8\48\f7\d8\c3\48\89\f0\48\85\ff\74\19\48\83\ec\08\48\8b\05\2e\20\00\00\48\01\fe\48\83\ef\01\ff\d0\48\83\c4\08\c3\c3\48\8d\54\24\c8\48\8d\44\24\d7\48\89\f9\83\e1\0f\0f\b6\89\00\20\40\00\88\08\48\c1\ef\04\48\89\c1\48\83\e8\01\48\39\d1\75\e1\c6\44\24\d8\20\48\8d\44\24\e8\48\83\c2\10\48\89\f1\83\e1\0f\0f\b6\89\00\20\40\00\88\08\48\c1\ee\04\48\83\e8\01\48\39\d0\75\e4\c6\44\24\e9\0a\b8\01\00\00\00\48\8d\74\24\c8\ba\22\00\00\00\48\89\c7\0f\05\c3\41\55\41\54\55\53\48\83\ec\18\49\bc\11\11\11\11\11\11\11\11\bd\00\00\00\00\4d\89\e5\48\89\eb\48\83\c5\01\48\8b\04\dd\40\30\40\00\48\8d\bb\00\10\00\00\ff\d0\48\89\c6\48\89\ef\e8\54\ff\ff\ff\48\8d\7b\10\4c\89\e6\e8\48\ff\ff\ff\4d\01\ec\48\83\fd\04\75\c8\48\c7\44\24\08\0a\10\40\00\48\8b\44\24\08\bf\00\00\00\00\ff\d0\48\89\c6\bf\20\00\00\00\e8\1d\ff\ff\ff\48\8b\05\f5\1e\00\00\bf\07\00\00\00\ff\d0\48\8d\34\00\bf\21\00\00\00\e8\01\ff\ff\ff\be\0f\00\00\00\bf\22\00\00\00\e8\f2\fe\ff\ff\b8\05\10\40\00\bf\09\00\00\00\ff\d0\48\89\c6\bf\23\00\00\00\e8\d9\fe\ff\ff\48\c7\05\ed\1e\00\00\1f\10\40\00\48\8b\05\e6\1e\00\00\be\00\00\00\00\bf\0a\00\00\00\ff\d0\48\89\c6\bf\24\00\00\00\e8\ae\fe\ff\ff\b8\3c\00\00\00\bf\00\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [17 x i8] c"\30\31\32\33\34\35\36\37\38\39\61\62\63\64\65\66\00", align 1
@x64_img_0_3 = private unnamed_addr constant [64 x i8] c"\00\10\40\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\40\00\00\00\00\00\05\10\40\00\00\00\00\00\0a\10\40\00\00\00\00\00\18\10\40\00\00\00\00\00", align 1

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
  %t3 = icmp ule i64 %width, 415
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 415, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 415, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 17, i1 false)
  %t4 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 12320
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t4, ptr align 1 @x64_img_0_3, i64 64, i1 false)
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
@x64_dispatch_addr = private constant [15 x i64] [
    i64 4198400,
    i64 4198405,
    i64 4198410,
    i64 4198424,
    i64 4198431,
    i64 4198439,
    i64 4198464,
    i64 4198465,
    i64 4198475,
    i64 4198506,
    i64 4198520,
    i64 4198548,
    i64 4198574,
    i64 4198602,
    i64 4198658
], align 8
@x64_dispatch_fn = private constant [15 x ptr] [
    ptr @x64_0000000000401000_f_add,
    ptr @x64_0000000000401005_f_mul,
    ptr @x64_000000000040100a_f_xor,
    ptr @x64_0000000000401018_f_neg,
    ptr @x64_000000000040101f_rec2,
    ptr @x64_000000000040101f_rec2,
    ptr @x64_000000000040101f_rec2,
    ptr @x64_0000000000401041_rec,
    ptr @x64_0000000000401041_rec,
    ptr @x64_0000000000401041_rec,
    ptr @x64_0000000000401041_rec,
    ptr @x64_0000000000401041_rec,
    ptr @x64_00000000004010ae__start,
    ptr @x64_00000000004010ae__start,
    ptr @x64_00000000004010ae__start
], align 8
@x64_dispatch_kind = private constant [15 x i8] [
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
  %t3 = phi i64 [ 15, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [15 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [15 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [15 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_f_add(ptr %st) {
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
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t22 = load i64, ptr %t21
  %t23 = add i64 %t22, 1
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t23, ptr %t24
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t26 = load i64, ptr %t25
  %t27 = icmp eq i64 %t26, 0
  br i1 %t27, label %x64flat28, label %x64frame28
x64flat28:
  ret void
x64frame28:
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t30 = load i64, ptr %t29
  %t31 = call ptr @x64_addr(i64 %t30, i64 8)
  call void @__x64_perm_read(i64 %t30, i64 8)
  %t32 = load volatile i64, ptr %t31, align 1
  %t33 = icmp eq i64 %t32, %t26
  %t34 = icmp eq i64 %t26, -1
  %t35 = or i1 %t33, %t34
  br i1 %t35, label %x64ok36, label %x64bad36
x64bad36:
  call void @__x64_trap(i64 4198404, i64 8)
  unreachable
x64ok36:
  %t37 = add i64 %t30, 8
  %t38 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t37, ptr %t38
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t32, ptr %t39
  ret void
}
define internal void @x64_0000000000401005_f_mul(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198405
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
  call void @__x64_trap(i64 4198405, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198405, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198405 [
  ]
L4198405:
  store i64 4198405, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t24 = load i64, ptr %t23
  %t25 = mul i64 %t24, 2
  %t26 = add i64 %t22, %t25
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t26, ptr %t27
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t29 = load i64, ptr %t28
  %t30 = icmp eq i64 %t29, 0
  br i1 %t30, label %x64flat31, label %x64frame31
x64flat31:
  ret void
x64frame31:
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t33 = load i64, ptr %t32
  %t34 = call ptr @x64_addr(i64 %t33, i64 8)
  call void @__x64_perm_read(i64 %t33, i64 8)
  %t35 = load volatile i64, ptr %t34, align 1
  %t36 = icmp eq i64 %t35, %t29
  %t37 = icmp eq i64 %t29, -1
  %t38 = or i1 %t36, %t37
  br i1 %t38, label %x64ok39, label %x64bad39
x64bad39:
  call void @__x64_trap(i64 4198409, i64 8)
  unreachable
x64ok39:
  %t40 = add i64 %t33, 8
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t40, ptr %t41
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t35, ptr %t42
  ret void
}
define internal void @x64_000000000040100a_f_xor(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198410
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
  call void @__x64_trap(i64 4198410, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198410, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198410 [
  ]
L4198410:
  store i64 4198410, ptr %t1
  %t21 = add i64 0, 11936128518282651045
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t21, ptr %t22
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t24 = load i64, ptr %t23
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t26 = load i64, ptr %t25
  %t27 = xor i64 %t24, %t26
  %t28 = icmp eq i64 %t27, 0
  %t29 = icmp slt i64 %t27, 0
  %t30 = icmp eq i1 true, false
  %t31 = icmp eq i1 true, false
  %t32 = trunc i64 %t27 to i8
  %t33 = call i8 @llvm.ctpop.i8(i8 %t32)
  %t34 = and i8 %t33, 1
  %t35 = icmp eq i8 %t34, 0
  %t36 = load i64, ptr %t2
  %t37 = and i64 %t36, -2246
  %t38 = select i1 %t28, i64 64, i64 0
  %t39 = select i1 %t29, i64 128, i64 0
  %t40 = select i1 %t31, i64 2048, i64 0
  %t41 = select i1 %t35, i64 4, i64 0
  %t42 = or i64 %t38, %t39
  %t43 = or i64 %t42, %t40
  %t44 = or i64 %t43, %t41
  %t45 = select i1 %t30, i64 1, i64 0
  %t46 = or i64 %t44, %t45
  %t47 = or i64 %t46, %t37
  store i64 %t47, ptr %t2
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t27, ptr %t48
  %t49 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t50 = load i64, ptr %t49
  %t51 = icmp eq i64 %t50, 0
  br i1 %t51, label %x64flat52, label %x64frame52
x64flat52:
  ret void
x64frame52:
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t54 = load i64, ptr %t53
  %t55 = call ptr @x64_addr(i64 %t54, i64 8)
  call void @__x64_perm_read(i64 %t54, i64 8)
  %t56 = load volatile i64, ptr %t55, align 1
  %t57 = icmp eq i64 %t56, %t50
  %t58 = icmp eq i64 %t50, -1
  %t59 = or i1 %t57, %t58
  br i1 %t59, label %x64ok60, label %x64bad60
x64bad60:
  call void @__x64_trap(i64 4198423, i64 8)
  unreachable
x64ok60:
  %t61 = add i64 %t54, 8
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t61, ptr %t62
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t56, ptr %t63
  ret void
}
define internal void @x64_0000000000401018_f_neg(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198424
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
  call void @__x64_trap(i64 4198424, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198424, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198424 [
  ]
L4198424:
  store i64 4198424, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t22, ptr %t23
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t25 = load i64, ptr %t24
  %t26 = sub i64 0, %t25
  %t27 = icmp eq i64 %t26, 0
  %t28 = icmp slt i64 %t26, 0
  %t29 = icmp ne i64 %t25, 0
  %t30 = add i64 0, 9223372036854775808
  %t31 = icmp eq i64 %t25, %t30
  %t32 = trunc i64 %t26 to i8
  %t33 = call i8 @llvm.ctpop.i8(i8 %t32)
  %t34 = and i8 %t33, 1
  %t35 = icmp eq i8 %t34, 0
  %t36 = load i64, ptr %t2
  %t37 = and i64 %t36, -2246
  %t38 = select i1 %t27, i64 64, i64 0
  %t39 = select i1 %t28, i64 128, i64 0
  %t40 = select i1 %t31, i64 2048, i64 0
  %t41 = select i1 %t35, i64 4, i64 0
  %t42 = or i64 %t38, %t39
  %t43 = or i64 %t42, %t40
  %t44 = or i64 %t43, %t41
  %t45 = select i1 %t29, i64 1, i64 0
  %t46 = or i64 %t44, %t45
  %t47 = or i64 %t46, %t37
  store i64 %t47, ptr %t2
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t26, ptr %t48
  %t49 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t50 = load i64, ptr %t49
  %t51 = icmp eq i64 %t50, 0
  br i1 %t51, label %x64flat52, label %x64frame52
x64flat52:
  ret void
x64frame52:
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t54 = load i64, ptr %t53
  %t55 = call ptr @x64_addr(i64 %t54, i64 8)
  call void @__x64_perm_read(i64 %t54, i64 8)
  %t56 = load volatile i64, ptr %t55, align 1
  %t57 = icmp eq i64 %t56, %t50
  %t58 = icmp eq i64 %t50, -1
  %t59 = or i1 %t57, %t58
  br i1 %t59, label %x64ok60, label %x64bad60
x64bad60:
  call void @__x64_trap(i64 4198430, i64 8)
  unreachable
x64ok60:
  %t61 = add i64 %t54, 8
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t61, ptr %t62
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t56, ptr %t63
  ret void
}
define internal void @x64_000000000040101f_rec2(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198431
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
  call void @__x64_trap(i64 4198431, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198431, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198431 [
    i64 4198439, label %L4198439
    i64 4198464, label %L4198464
  ]
L4198431:
  store i64 4198431, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t22, ptr %t23
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t25 = load i64, ptr %t24
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t27 = load i64, ptr %t26
  %t28 = and i64 %t25, %t27
  %t29 = icmp eq i64 %t28, 0
  %t30 = icmp slt i64 %t28, 0
  %t31 = icmp eq i1 true, false
  %t32 = icmp eq i1 true, false
  %t33 = trunc i64 %t28 to i8
  %t34 = call i8 @llvm.ctpop.i8(i8 %t33)
  %t35 = and i8 %t34, 1
  %t36 = icmp eq i8 %t35, 0
  %t37 = load i64, ptr %t2
  %t38 = and i64 %t37, -2246
  %t39 = select i1 %t29, i64 64, i64 0
  %t40 = select i1 %t30, i64 128, i64 0
  %t41 = select i1 %t32, i64 2048, i64 0
  %t42 = select i1 %t36, i64 4, i64 0
  %t43 = or i64 %t39, %t40
  %t44 = or i64 %t43, %t41
  %t45 = or i64 %t44, %t42
  %t46 = select i1 %t31, i64 1, i64 0
  %t47 = or i64 %t45, %t46
  %t48 = or i64 %t47, %t38
  store i64 %t48, ptr %t2
  %t49 = load i64, ptr %t2
  %t50 = and i64 %t49, 64
  %t51 = icmp ne i64 %t50, 0
  br i1 %t51, label %L4198464, label %L4198439
L4198439:
  store i64 4198439, ptr %t1
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t53 = load i64, ptr %t52
  %t54 = add i64 0, 8
  %t55 = sub i64 %t53, %t54
  %t56 = icmp ult i64 %t53, %t54
  %t57 = icmp eq i64 %t55, 0
  %t58 = icmp slt i64 %t55, 0
  %t59 = xor i64 %t53, %t54
  %t60 = xor i64 %t53, %t55
  %t61 = and i64 %t59, %t60
  %t62 = icmp slt i64 %t61, 0
  %t63 = trunc i64 %t55 to i8
  %t64 = call i8 @llvm.ctpop.i8(i8 %t63)
  %t65 = and i8 %t64, 1
  %t66 = icmp eq i8 %t65, 0
  %t67 = load i64, ptr %t2
  %t68 = and i64 %t67, -2246
  %t69 = select i1 %t57, i64 64, i64 0
  %t70 = select i1 %t58, i64 128, i64 0
  %t71 = select i1 %t62, i64 2048, i64 0
  %t72 = select i1 %t66, i64 4, i64 0
  %t73 = or i64 %t69, %t70
  %t74 = or i64 %t73, %t71
  %t75 = or i64 %t74, %t72
  %t76 = select i1 %t56, i64 1, i64 0
  %t77 = or i64 %t75, %t76
  %t78 = or i64 %t77, %t68
  store i64 %t78, ptr %t2
  %t79 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t55, ptr %t79
  %t80 = add i64 0, 4206688
  %t81 = call ptr @x64_addr(i64 %t80, i64 8)
  call void @__x64_perm_read(i64 %t80, i64 8)
  %t82 = load volatile i64, ptr %t81, align 1
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t82, ptr %t83
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t85 = load i64, ptr %t84
  %t86 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t87 = load i64, ptr %t86
  %t88 = add i64 %t85, %t87
  %t89 = icmp ult i64 %t88, %t85
  %t90 = icmp eq i64 %t88, 0
  %t91 = icmp slt i64 %t88, 0
  %t92 = xor i64 %t85, %t88
  %t93 = xor i64 %t87, %t88
  %t94 = and i64 %t92, %t93
  %t95 = icmp slt i64 %t94, 0
  %t96 = trunc i64 %t88 to i8
  %t97 = call i8 @llvm.ctpop.i8(i8 %t96)
  %t98 = and i8 %t97, 1
  %t99 = icmp eq i8 %t98, 0
  %t100 = load i64, ptr %t2
  %t101 = and i64 %t100, -2246
  %t102 = select i1 %t90, i64 64, i64 0
  %t103 = select i1 %t91, i64 128, i64 0
  %t104 = select i1 %t95, i64 2048, i64 0
  %t105 = select i1 %t99, i64 4, i64 0
  %t106 = or i64 %t102, %t103
  %t107 = or i64 %t106, %t104
  %t108 = or i64 %t107, %t105
  %t109 = select i1 %t89, i64 1, i64 0
  %t110 = or i64 %t108, %t109
  %t111 = or i64 %t110, %t101
  store i64 %t111, ptr %t2
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t88, ptr %t112
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t114 = load i64, ptr %t113
  %t115 = add i64 0, 1
  %t116 = sub i64 %t114, %t115
  %t117 = icmp ult i64 %t114, %t115
  %t118 = icmp eq i64 %t116, 0
  %t119 = icmp slt i64 %t116, 0
  %t120 = xor i64 %t114, %t115
  %t121 = xor i64 %t114, %t116
  %t122 = and i64 %t120, %t121
  %t123 = icmp slt i64 %t122, 0
  %t124 = trunc i64 %t116 to i8
  %t125 = call i8 @llvm.ctpop.i8(i8 %t124)
  %t126 = and i8 %t125, 1
  %t127 = icmp eq i8 %t126, 0
  %t128 = load i64, ptr %t2
  %t129 = and i64 %t128, -2246
  %t130 = select i1 %t118, i64 64, i64 0
  %t131 = select i1 %t119, i64 128, i64 0
  %t132 = select i1 %t123, i64 2048, i64 0
  %t133 = select i1 %t127, i64 4, i64 0
  %t134 = or i64 %t130, %t131
  %t135 = or i64 %t134, %t132
  %t136 = or i64 %t135, %t133
  %t137 = select i1 %t117, i64 1, i64 0
  %t138 = or i64 %t136, %t137
  %t139 = or i64 %t138, %t129
  store i64 %t139, ptr %t2
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t116, ptr %t140
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t142 = load i64, ptr %t141
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t144 = load i64, ptr %t143
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t146 = load i64, ptr %t145
  %t147 = sub i64 %t146, 8
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t147, ptr %t148
  %t149 = add i64 0, 8
  %t150 = call ptr @x64_store_addr(ptr %st, i64 %t147, i64 %t149)
  call void @__x64_perm_write(i64 %t147, i64 %t149)
  %t151 = add i64 0, 4198459
  store volatile i64 %t151, ptr %t150, align 1
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t151, ptr %t152
  call void @__x64_call(i64 %t142, ptr %st)
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t144, ptr %t153
  %t154 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t155 = load i64, ptr %t154
  %t156 = add i64 0, 8
  %t157 = add i64 %t155, %t156
  %t158 = icmp ult i64 %t157, %t155
  %t159 = icmp eq i64 %t157, 0
  %t160 = icmp slt i64 %t157, 0
  %t161 = xor i64 %t155, %t157
  %t162 = xor i64 %t156, %t157
  %t163 = and i64 %t161, %t162
  %t164 = icmp slt i64 %t163, 0
  %t165 = trunc i64 %t157 to i8
  %t166 = call i8 @llvm.ctpop.i8(i8 %t165)
  %t167 = and i8 %t166, 1
  %t168 = icmp eq i8 %t167, 0
  %t169 = load i64, ptr %t2
  %t170 = and i64 %t169, -2246
  %t171 = select i1 %t159, i64 64, i64 0
  %t172 = select i1 %t160, i64 128, i64 0
  %t173 = select i1 %t164, i64 2048, i64 0
  %t174 = select i1 %t168, i64 4, i64 0
  %t175 = or i64 %t171, %t172
  %t176 = or i64 %t175, %t173
  %t177 = or i64 %t176, %t174
  %t178 = select i1 %t158, i64 1, i64 0
  %t179 = or i64 %t177, %t178
  %t180 = or i64 %t179, %t170
  store i64 %t180, ptr %t2
  %t181 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t157, ptr %t181
  %t182 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t183 = load i64, ptr %t182
  %t184 = icmp eq i64 %t183, 0
  br i1 %t184, label %x64flat185, label %x64frame185
x64flat185:
  ret void
x64frame185:
  %t186 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t187 = load i64, ptr %t186
  %t188 = call ptr @x64_addr(i64 %t187, i64 8)
  call void @__x64_perm_read(i64 %t187, i64 8)
  %t189 = load volatile i64, ptr %t188, align 1
  %t190 = icmp eq i64 %t189, %t183
  %t191 = icmp eq i64 %t183, -1
  %t192 = or i1 %t190, %t191
  br i1 %t192, label %x64ok193, label %x64bad193
x64bad193:
  call void @__x64_trap(i64 4198463, i64 8)
  unreachable
x64ok193:
  %t194 = add i64 %t187, 8
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t194, ptr %t195
  %t196 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t189, ptr %t196
  ret void
L4198464:
  store i64 4198464, ptr %t1
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t198 = load i64, ptr %t197
  %t199 = icmp eq i64 %t198, 0
  br i1 %t199, label %x64flat200, label %x64frame200
x64flat200:
  ret void
x64frame200:
  %t201 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t202 = load i64, ptr %t201
  %t203 = call ptr @x64_addr(i64 %t202, i64 8)
  call void @__x64_perm_read(i64 %t202, i64 8)
  %t204 = load volatile i64, ptr %t203, align 1
  %t205 = icmp eq i64 %t204, %t198
  %t206 = icmp eq i64 %t198, -1
  %t207 = or i1 %t205, %t206
  br i1 %t207, label %x64ok208, label %x64bad208
x64bad208:
  call void @__x64_trap(i64 4198464, i64 8)
  unreachable
x64ok208:
  %t209 = add i64 %t202, 8
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t209, ptr %t210
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t204, ptr %t211
  ret void
}
define internal void @x64_0000000000401041_rec(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198465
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
  call void @__x64_trap(i64 4198465, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198465, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198465 [
    i64 4198475, label %L4198475
    i64 4198506, label %L4198506
    i64 4198520, label %L4198520
    i64 4198548, label %L4198548
  ]
L4198465:
  store i64 4198465, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t22 = load i64, ptr %t21
  %t23 = add i64 %t22, -56
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t23, ptr %t24
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t26 = load i64, ptr %t25
  %t27 = add i64 %t26, -41
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t27, ptr %t28
  br label %L4198475
L4198475:
  store i64 4198475, ptr %t1
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t30 = load i64, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t30, ptr %t31
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t33 = load i32, ptr %t32
  %t34 = zext i32 %t33 to i64
  %t35 = add i64 0, 15
  %t36 = trunc i64 %t34 to i32
  %t37 = trunc i64 %t35 to i32
  %t38 = and i32 %t36, %t37
  %t39 = icmp eq i32 %t38, 0
  %t40 = icmp slt i32 %t38, 0
  %t41 = icmp eq i1 true, false
  %t42 = icmp eq i1 true, false
  %t43 = trunc i32 %t38 to i8
  %t44 = call i8 @llvm.ctpop.i8(i8 %t43)
  %t45 = and i8 %t44, 1
  %t46 = icmp eq i8 %t45, 0
  %t47 = load i64, ptr %t2
  %t48 = and i64 %t47, -2246
  %t49 = select i1 %t39, i64 64, i64 0
  %t50 = select i1 %t40, i64 128, i64 0
  %t51 = select i1 %t42, i64 2048, i64 0
  %t52 = select i1 %t46, i64 4, i64 0
  %t53 = or i64 %t49, %t50
  %t54 = or i64 %t53, %t51
  %t55 = or i64 %t54, %t52
  %t56 = select i1 %t41, i64 1, i64 0
  %t57 = or i64 %t55, %t56
  %t58 = or i64 %t57, %t48
  store i64 %t58, ptr %t2
  %t59 = zext i32 %t38 to i64
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t61 = and i64 %t59, 4294967295
  store i64 %t61, ptr %t60
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t63 = load i64, ptr %t62
  %t64 = add i64 %t63, 4202496
  %t65 = call ptr @x64_addr(i64 %t64, i64 1)
  call void @__x64_perm_read(i64 %t64, i64 1)
  %t66 = load volatile i8, ptr %t65, align 1
  %t67 = zext i8 %t66 to i64
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t69 = and i64 %t67, 4294967295
  store i64 %t69, ptr %t68
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t71 = load i8, ptr %t70
  %t72 = zext i8 %t71 to i64
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t74 = load i64, ptr %t73
  %t75 = add i64 0, 1
  %t76 = call ptr @x64_store_addr(ptr %st, i64 %t74, i64 %t75)
  call void @__x64_perm_write(i64 %t74, i64 %t75)
  %t77 = trunc i64 %t72 to i8
  store volatile i8 %t77, ptr %t76, align 1
  %t78 = add i64 0, 4
  %t79 = and i64 %t78, 63
  %t80 = icmp ne i64 %t79, 0
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t82 = load i64, ptr %t81
  %t83 = lshr i64 %t82, %t79
  %t84 = sub i64 %t79, 1
  %t85 = and i64 %t84, 63
  %t86 = lshr i64 %t82, %t85
  %t87 = and i64 %t86, 1
  %t88 = icmp ne i64 %t87, 0
  %t89 = icmp slt i64 %t82, 0
  %t90 = icmp eq i64 %t79, 1
  %t91 = and i1 %t90, %t89
  %t92 = icmp eq i64 %t83, 0
  %t93 = icmp slt i64 %t83, 0
  %t94 = trunc i64 %t83 to i8
  %t95 = call i8 @llvm.ctpop.i8(i8 %t94)
  %t96 = and i8 %t95, 1
  %t97 = icmp eq i8 %t96, 0
  %t98 = load i64, ptr %t2
  %t99 = load i64, ptr %t2
  %t100 = and i64 %t99, -2246
  %t101 = select i1 %t92, i64 64, i64 0
  %t102 = select i1 %t93, i64 128, i64 0
  %t103 = select i1 %t91, i64 2048, i64 0
  %t104 = select i1 %t97, i64 4, i64 0
  %t105 = or i64 %t101, %t102
  %t106 = or i64 %t105, %t103
  %t107 = or i64 %t106, %t104
  %t108 = select i1 %t88, i64 1, i64 0
  %t109 = or i64 %t107, %t108
  %t110 = or i64 %t109, %t100
  store i64 %t110, ptr %t2
  %t111 = load i64, ptr %t2
  %t112 = select i1 %t80, i64 %t111, i64 %t98
  store i64 %t112, ptr %t2
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t83, ptr %t113
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t115 = load i64, ptr %t114
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t115, ptr %t116
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t118 = load i64, ptr %t117
  %t119 = add i64 0, 1
  %t120 = sub i64 %t118, %t119
  %t121 = icmp ult i64 %t118, %t119
  %t122 = icmp eq i64 %t120, 0
  %t123 = icmp slt i64 %t120, 0
  %t124 = xor i64 %t118, %t119
  %t125 = xor i64 %t118, %t120
  %t126 = and i64 %t124, %t125
  %t127 = icmp slt i64 %t126, 0
  %t128 = trunc i64 %t120 to i8
  %t129 = call i8 @llvm.ctpop.i8(i8 %t128)
  %t130 = and i8 %t129, 1
  %t131 = icmp eq i8 %t130, 0
  %t132 = load i64, ptr %t2
  %t133 = and i64 %t132, -2246
  %t134 = select i1 %t122, i64 64, i64 0
  %t135 = select i1 %t123, i64 128, i64 0
  %t136 = select i1 %t127, i64 2048, i64 0
  %t137 = select i1 %t131, i64 4, i64 0
  %t138 = or i64 %t134, %t135
  %t139 = or i64 %t138, %t136
  %t140 = or i64 %t139, %t137
  %t141 = select i1 %t121, i64 1, i64 0
  %t142 = or i64 %t140, %t141
  %t143 = or i64 %t142, %t133
  store i64 %t143, ptr %t2
  %t144 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t120, ptr %t144
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t146 = load i64, ptr %t145
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t148 = load i64, ptr %t147
  %t149 = sub i64 %t146, %t148
  %t150 = icmp ult i64 %t146, %t148
  %t151 = icmp eq i64 %t149, 0
  %t152 = icmp slt i64 %t149, 0
  %t153 = xor i64 %t146, %t148
  %t154 = xor i64 %t146, %t149
  %t155 = and i64 %t153, %t154
  %t156 = icmp slt i64 %t155, 0
  %t157 = trunc i64 %t149 to i8
  %t158 = call i8 @llvm.ctpop.i8(i8 %t157)
  %t159 = and i8 %t158, 1
  %t160 = icmp eq i8 %t159, 0
  %t161 = load i64, ptr %t2
  %t162 = and i64 %t161, -2246
  %t163 = select i1 %t151, i64 64, i64 0
  %t164 = select i1 %t152, i64 128, i64 0
  %t165 = select i1 %t156, i64 2048, i64 0
  %t166 = select i1 %t160, i64 4, i64 0
  %t167 = or i64 %t163, %t164
  %t168 = or i64 %t167, %t165
  %t169 = or i64 %t168, %t166
  %t170 = select i1 %t150, i64 1, i64 0
  %t171 = or i64 %t169, %t170
  %t172 = or i64 %t171, %t162
  store i64 %t172, ptr %t2
  %t173 = load i64, ptr %t2
  %t174 = and i64 %t173, 64
  %t175 = icmp ne i64 %t174, 0
  %t176 = xor i1 %t175, true
  br i1 %t176, label %L4198475, label %L4198506
L4198506:
  store i64 4198506, ptr %t1
  %t177 = add i64 0, 32
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t179 = load i64, ptr %t178
  %t180 = add i64 %t179, -40
  %t181 = add i64 0, 1
  %t182 = call ptr @x64_store_addr(ptr %st, i64 %t180, i64 %t181)
  call void @__x64_perm_write(i64 %t180, i64 %t181)
  %t183 = trunc i64 %t177 to i8
  store volatile i8 %t183, ptr %t182, align 1
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t185 = load i64, ptr %t184
  %t186 = add i64 %t185, -24
  %t187 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t186, ptr %t187
  %t188 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t189 = load i64, ptr %t188
  %t190 = add i64 0, 16
  %t191 = add i64 %t189, %t190
  %t192 = icmp ult i64 %t191, %t189
  %t193 = icmp eq i64 %t191, 0
  %t194 = icmp slt i64 %t191, 0
  %t195 = xor i64 %t189, %t191
  %t196 = xor i64 %t190, %t191
  %t197 = and i64 %t195, %t196
  %t198 = icmp slt i64 %t197, 0
  %t199 = trunc i64 %t191 to i8
  %t200 = call i8 @llvm.ctpop.i8(i8 %t199)
  %t201 = and i8 %t200, 1
  %t202 = icmp eq i8 %t201, 0
  %t203 = load i64, ptr %t2
  %t204 = and i64 %t203, -2246
  %t205 = select i1 %t193, i64 64, i64 0
  %t206 = select i1 %t194, i64 128, i64 0
  %t207 = select i1 %t198, i64 2048, i64 0
  %t208 = select i1 %t202, i64 4, i64 0
  %t209 = or i64 %t205, %t206
  %t210 = or i64 %t209, %t207
  %t211 = or i64 %t210, %t208
  %t212 = select i1 %t192, i64 1, i64 0
  %t213 = or i64 %t211, %t212
  %t214 = or i64 %t213, %t204
  store i64 %t214, ptr %t2
  %t215 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t191, ptr %t215
  br label %L4198520
L4198520:
  store i64 4198520, ptr %t1
  %t216 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t217 = load i64, ptr %t216
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t217, ptr %t218
  %t219 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t220 = load i32, ptr %t219
  %t221 = zext i32 %t220 to i64
  %t222 = add i64 0, 15
  %t223 = trunc i64 %t221 to i32
  %t224 = trunc i64 %t222 to i32
  %t225 = and i32 %t223, %t224
  %t226 = icmp eq i32 %t225, 0
  %t227 = icmp slt i32 %t225, 0
  %t228 = icmp eq i1 true, false
  %t229 = icmp eq i1 true, false
  %t230 = trunc i32 %t225 to i8
  %t231 = call i8 @llvm.ctpop.i8(i8 %t230)
  %t232 = and i8 %t231, 1
  %t233 = icmp eq i8 %t232, 0
  %t234 = load i64, ptr %t2
  %t235 = and i64 %t234, -2246
  %t236 = select i1 %t226, i64 64, i64 0
  %t237 = select i1 %t227, i64 128, i64 0
  %t238 = select i1 %t229, i64 2048, i64 0
  %t239 = select i1 %t233, i64 4, i64 0
  %t240 = or i64 %t236, %t237
  %t241 = or i64 %t240, %t238
  %t242 = or i64 %t241, %t239
  %t243 = select i1 %t228, i64 1, i64 0
  %t244 = or i64 %t242, %t243
  %t245 = or i64 %t244, %t235
  store i64 %t245, ptr %t2
  %t246 = zext i32 %t225 to i64
  %t247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t248 = and i64 %t246, 4294967295
  store i64 %t248, ptr %t247
  %t249 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t250 = load i64, ptr %t249
  %t251 = add i64 %t250, 4202496
  %t252 = call ptr @x64_addr(i64 %t251, i64 1)
  call void @__x64_perm_read(i64 %t251, i64 1)
  %t253 = load volatile i8, ptr %t252, align 1
  %t254 = zext i8 %t253 to i64
  %t255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t256 = and i64 %t254, 4294967295
  store i64 %t256, ptr %t255
  %t257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t258 = load i8, ptr %t257
  %t259 = zext i8 %t258 to i64
  %t260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t261 = load i64, ptr %t260
  %t262 = add i64 0, 1
  %t263 = call ptr @x64_store_addr(ptr %st, i64 %t261, i64 %t262)
  call void @__x64_perm_write(i64 %t261, i64 %t262)
  %t264 = trunc i64 %t259 to i8
  store volatile i8 %t264, ptr %t263, align 1
  %t265 = add i64 0, 4
  %t266 = and i64 %t265, 63
  %t267 = icmp ne i64 %t266, 0
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t269 = load i64, ptr %t268
  %t270 = lshr i64 %t269, %t266
  %t271 = sub i64 %t266, 1
  %t272 = and i64 %t271, 63
  %t273 = lshr i64 %t269, %t272
  %t274 = and i64 %t273, 1
  %t275 = icmp ne i64 %t274, 0
  %t276 = icmp slt i64 %t269, 0
  %t277 = icmp eq i64 %t266, 1
  %t278 = and i1 %t277, %t276
  %t279 = icmp eq i64 %t270, 0
  %t280 = icmp slt i64 %t270, 0
  %t281 = trunc i64 %t270 to i8
  %t282 = call i8 @llvm.ctpop.i8(i8 %t281)
  %t283 = and i8 %t282, 1
  %t284 = icmp eq i8 %t283, 0
  %t285 = load i64, ptr %t2
  %t286 = load i64, ptr %t2
  %t287 = and i64 %t286, -2246
  %t288 = select i1 %t279, i64 64, i64 0
  %t289 = select i1 %t280, i64 128, i64 0
  %t290 = select i1 %t278, i64 2048, i64 0
  %t291 = select i1 %t284, i64 4, i64 0
  %t292 = or i64 %t288, %t289
  %t293 = or i64 %t292, %t290
  %t294 = or i64 %t293, %t291
  %t295 = select i1 %t275, i64 1, i64 0
  %t296 = or i64 %t294, %t295
  %t297 = or i64 %t296, %t287
  store i64 %t297, ptr %t2
  %t298 = load i64, ptr %t2
  %t299 = select i1 %t267, i64 %t298, i64 %t285
  store i64 %t299, ptr %t2
  %t300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t270, ptr %t300
  %t301 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t302 = load i64, ptr %t301
  %t303 = add i64 0, 1
  %t304 = sub i64 %t302, %t303
  %t305 = icmp ult i64 %t302, %t303
  %t306 = icmp eq i64 %t304, 0
  %t307 = icmp slt i64 %t304, 0
  %t308 = xor i64 %t302, %t303
  %t309 = xor i64 %t302, %t304
  %t310 = and i64 %t308, %t309
  %t311 = icmp slt i64 %t310, 0
  %t312 = trunc i64 %t304 to i8
  %t313 = call i8 @llvm.ctpop.i8(i8 %t312)
  %t314 = and i8 %t313, 1
  %t315 = icmp eq i8 %t314, 0
  %t316 = load i64, ptr %t2
  %t317 = and i64 %t316, -2246
  %t318 = select i1 %t306, i64 64, i64 0
  %t319 = select i1 %t307, i64 128, i64 0
  %t320 = select i1 %t311, i64 2048, i64 0
  %t321 = select i1 %t315, i64 4, i64 0
  %t322 = or i64 %t318, %t319
  %t323 = or i64 %t322, %t320
  %t324 = or i64 %t323, %t321
  %t325 = select i1 %t305, i64 1, i64 0
  %t326 = or i64 %t324, %t325
  %t327 = or i64 %t326, %t317
  store i64 %t327, ptr %t2
  %t328 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t304, ptr %t328
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t330 = load i64, ptr %t329
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t332 = load i64, ptr %t331
  %t333 = sub i64 %t330, %t332
  %t334 = icmp ult i64 %t330, %t332
  %t335 = icmp eq i64 %t333, 0
  %t336 = icmp slt i64 %t333, 0
  %t337 = xor i64 %t330, %t332
  %t338 = xor i64 %t330, %t333
  %t339 = and i64 %t337, %t338
  %t340 = icmp slt i64 %t339, 0
  %t341 = trunc i64 %t333 to i8
  %t342 = call i8 @llvm.ctpop.i8(i8 %t341)
  %t343 = and i8 %t342, 1
  %t344 = icmp eq i8 %t343, 0
  %t345 = load i64, ptr %t2
  %t346 = and i64 %t345, -2246
  %t347 = select i1 %t335, i64 64, i64 0
  %t348 = select i1 %t336, i64 128, i64 0
  %t349 = select i1 %t340, i64 2048, i64 0
  %t350 = select i1 %t344, i64 4, i64 0
  %t351 = or i64 %t347, %t348
  %t352 = or i64 %t351, %t349
  %t353 = or i64 %t352, %t350
  %t354 = select i1 %t334, i64 1, i64 0
  %t355 = or i64 %t353, %t354
  %t356 = or i64 %t355, %t346
  store i64 %t356, ptr %t2
  %t357 = load i64, ptr %t2
  %t358 = and i64 %t357, 64
  %t359 = icmp ne i64 %t358, 0
  %t360 = xor i1 %t359, true
  br i1 %t360, label %L4198520, label %L4198548
L4198548:
  store i64 4198548, ptr %t1
  %t361 = add i64 0, 10
  %t362 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t363 = load i64, ptr %t362
  %t364 = add i64 %t363, -23
  %t365 = add i64 0, 1
  %t366 = call ptr @x64_store_addr(ptr %st, i64 %t364, i64 %t365)
  call void @__x64_perm_write(i64 %t364, i64 %t365)
  %t367 = trunc i64 %t361 to i8
  store volatile i8 %t367, ptr %t366, align 1
  %t368 = add i64 0, 1
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t370 = and i64 %t368, 4294967295
  store i64 %t370, ptr %t369
  %t371 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t372 = load i64, ptr %t371
  %t373 = add i64 %t372, -56
  %t374 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t373, ptr %t374
  %t375 = add i64 0, 34
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t377 = and i64 %t375, 4294967295
  store i64 %t377, ptr %t376
  %t378 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t379 = load i64, ptr %t378
  %t380 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t379, ptr %t380
  %t381 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t382 = load i64, ptr %t381
  %t383 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t384 = load i64, ptr %t383
  %t385 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t386 = load i64, ptr %t385
  %t387 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t388 = load i64, ptr %t387
  %t389 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t390 = load i64, ptr %t389
  %t391 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t392 = load i64, ptr %t391
  %t393 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t394 = load i64, ptr %t393
  %t395 = call i64 @__x64_syscall(ptr %st, i64 %t382, i64 %t384, i64 %t386, i64 %t388, i64 %t390, i64 %t392, i64 %t394)
  %t396 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t395, ptr %t396
  %t397 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t398 = load i64, ptr %t397
  %t399 = icmp eq i64 %t398, 0
  br i1 %t399, label %x64flat400, label %x64frame400
x64flat400:
  ret void
x64frame400:
  %t401 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t402 = load i64, ptr %t401
  %t403 = call ptr @x64_addr(i64 %t402, i64 8)
  call void @__x64_perm_read(i64 %t402, i64 8)
  %t404 = load volatile i64, ptr %t403, align 1
  %t405 = icmp eq i64 %t404, %t398
  %t406 = icmp eq i64 %t398, -1
  %t407 = or i1 %t405, %t406
  br i1 %t407, label %x64ok408, label %x64bad408
x64bad408:
  call void @__x64_trap(i64 4198573, i64 8)
  unreachable
x64ok408:
  %t409 = add i64 %t402, 8
  %t410 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t409, ptr %t410
  %t411 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t404, ptr %t411
  ret void
}
define internal void @x64_00000000004010ae__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198574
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
  call void @__x64_trap(i64 4198574, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198574, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198574 [
    i64 4198602, label %L4198602
    i64 4198658, label %L4198658
  ]
L4198574:
  store i64 4198574, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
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
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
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
  %t45 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t46 = load i64, ptr %t45
  %t47 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t48 = load i64, ptr %t47
  %t49 = sub i64 %t48, 8
  %t50 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t49, ptr %t50
  %t51 = add i64 0, 8
  %t52 = call ptr @x64_store_addr(ptr %st, i64 %t49, i64 %t51)
  call void @__x64_perm_write(i64 %t49, i64 %t51)
  store volatile i64 %t46,
 ptr %t52, align 1
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t54 = load i64, ptr %t53
  %t55 = add i64 0, 24
  %t56 = sub i64 %t54, %t55
  %t57 = icmp ult i64 %t54, %t55
  %t58 = icmp eq i64 %t56, 0
  %t59 = icmp slt i64 %t56, 0
  %t60 = xor i64 %t54, %t55
  %t61 = xor i64 %t54, %t56
  %t62 = and i64 %t60, %t61
  %t63 = icmp slt i64 %t62, 0
  %t64 = trunc i64 %t56 to i8
  %t65 = call i8 @llvm.ctpop.i8(i8 %t64)
  %t66 = and i8 %t65, 1
  %t67 = icmp eq i8 %t66, 0
  %t68 = load i64, ptr %t2
  %t69 = and i64 %t68, -2246
  %t70 = select i1 %t58, i64 64, i64 0
  %t71 = select i1 %t59, i64 128, i64 0
  %t72 = select i1 %t63, i64 2048, i64 0
  %t73 = select i1 %t67, i64 4, i64 0
  %t74 = or i64 %t70, %t71
  %t75 = or i64 %t74, %t72
  %t76 = or i64 %t75, %t73
  %t77 = select i1 %t57, i64 1, i64 0
  %t78 = or i64 %t76, %t77
  %t79 = or i64 %t78, %t69
  store i64 %t79, ptr %t2
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t56, ptr %t80
  %t81 = add i64 0, 1229782938247303441
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t81, ptr %t82
  %t83 = add i64 0, 0
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t85 = and i64 %t83, 4294967295
  store i64 %t85, ptr %t84
  %t86 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t87 = load i64, ptr %t86
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  store i64 %t87, ptr %t88
  br label %L4198602
L4198602:
  store i64 4198602, ptr %t1
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t90 = load i64, ptr %t89
  %t91 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t90, ptr %t91
  %t92 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t93 = load i64, ptr %t92
  %t94 = add i64 0, 1
  %t95 = add i64 %t93, %t94
  %t96 = icmp ult i64 %t95, %t93
  %t97 = icmp eq i64 %t95, 0
  %t98 = icmp slt i64 %t95, 0
  %t99 = xor i64 %t93, %t95
  %t100 = xor i64 %t94, %t95
  %t101 = and i64 %t99, %t100
  %t102 = icmp slt i64 %t101, 0
  %t103 = trunc i64 %t95 to i8
  %t104 = call i8 @llvm.ctpop.i8(i8 %t103)
  %t105 = and i8 %t104, 1
  %t106 = icmp eq i8 %t105, 0
  %t107 = load i64, ptr %t2
  %t108 = and i64 %t107, -2246
  %t109 = select i1 %t97, i64 64, i64 0
  %t110 = select i1 %t98, i64 128, i64 0
  %t111 = select i1 %t102, i64 2048, i64 0
  %t112 = select i1 %t106, i64 4, i64 0
  %t113 = or i64 %t109, %t110
  %t114 = or i64 %t113, %t111
  %t115 = or i64 %t114, %t112
  %t116 = select i1 %t96, i64 1, i64 0
  %t117 = or i64 %t115, %t116
  %t118 = or i64 %t117, %t108
  store i64 %t118, ptr %t2
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t95, ptr %t119
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t121 = load i64, ptr %t120
  %t122 = mul i64 %t121, 8
  %t123 = add i64 %t122, 4206656
  %t124 = call ptr @x64_addr(i64 %t123, i64 8)
  call void @__x64_perm_read(i64 %t123, i64 8)
  %t125 = load volatile i64, ptr %t124, align 1
  %t126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t125, ptr %t126
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t128 = load i64, ptr %t127
  %t129 = add i64 %t128, 4096
  %t130 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t129, ptr %t130
  %t131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t132 = load i64, ptr %t131
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t134 = load i64, ptr %t133
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t136 = load i64, ptr %t135
  %t137 = sub i64 %t136, 8
  %t138 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t137, ptr %t138
  %t139 = add i64 0, 8
  %t140 = call ptr @x64_store_addr(ptr %st, i64 %t137, i64 %t139)
  call void @__x64_perm_write(i64 %t137, i64 %t139)
  %t141 = add i64 0, 4198626
  store volatile i64 %t141, ptr %t140, align 1
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t141, ptr %t142
  call void @__x64_call(i64 %t132, ptr %st)
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t134, ptr %t143
  %t144 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t145 = load i64, ptr %t144
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t145, ptr %t146
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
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
  %t158 = add i64 0, 4198637
  store volatile i64 %t158, ptr %t157, align 1
  %t159 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t158, ptr %t159
  %t160 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t160
  call void @x64_0000000000401041_rec(ptr %st)
  %t161 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t151, ptr %t161
  %t162 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t163 = load i64, ptr %t162
  %t164 = add i64 %t163, 16
  %t165 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t164, ptr %t165
  %t166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t167 = load i64, ptr %t166
  %t168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t167, ptr %t168
  %t169 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t170 = load i64, ptr %t169
  %t171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t172 = load i64, ptr %t171
  %t173 = sub i64 %t172, 8
  %t174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t173, ptr %t174
  %t175 = add i64 0, 8
  %t176 = call ptr @x64_store_addr(ptr %st, i64 %t173, i64 %t175)
  call void @__x64_perm_write(i64 %t173, i64 %t175)
  %t177 = add i64 0, 4198649
  store volatile i64 %t177, ptr %t176, align 1
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t177, ptr %t178
  %t179 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t179
  call void @x64_0000000000401041_rec(ptr %st)
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t170, ptr %t180
  %t181 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t182 = load i64, ptr %t181
  %t183 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t184 = load i64, ptr %t183
  %t185 = add i64 %t182, %t184
  %t186 = icmp ult i64 %t185, %t182
  %t187 = icmp eq i64 %t185, 0
  %t188 = icmp slt i64 %t185, 0
  %t189 = xor i64 %t182, %t185
  %t190 = xor i64 %t184, %t185
  %t191 = and i64 %t189, %t190
  %t192 = icmp slt i64 %t191, 0
  %t193 = trunc i64 %t185 to i8
  %t194 = call i8 @llvm.ctpop.i8(i8 %t193)
  %t195 = and i8 %t194, 1
  %t196 = icmp eq i8 %t195, 0
  %t197 = load i64, ptr %t2
  %t198 = and i64 %t197, -2246
  %t199 = select i1 %t187, i64 64, i64 0
  %t200 = select i1 %t188, i64 128, i64 0
  %t201 = select i1 %t192, i64 2048, i64 0
  %t202 = select i1 %t196, i64 4, i64 0
  %t203 = or i64 %t199, %t200
  %t204 = or i64 %t203, %t201
  %t205 = or i64 %t204, %t202
  %t206 = select i1 %t186, i64 1, i64 0
  %t207 = or i64 %t205, %t206
  %t208 = or i64 %t207, %t198
  store i64 %t208, ptr %t2
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t185, ptr %t209
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t211 = load i64, ptr %t210
  %t212 = add i64 0, 4
  %t213 = sub i64 %t211, %t212
  %t214 = icmp ult i64 %t211, %t212
  %t215 = icmp eq i64 %t213, 0
  %t216 = icmp slt i64 %t213, 0
  %t217 = xor i64 %t211, %t212
  %t218 = xor i64 %t211, %t213
  %t219 = and i64 %t217, %t218
  %t220 = icmp slt i64 %t219, 0
  %t221 = trunc i64 %t213 to i8
  %t222 = call i8 @llvm.ctpop.i8(i8 %t221)
  %t223 = and i8 %t222, 1
  %t224 = icmp eq i8 %t223, 0
  %t225 = load i64, ptr %t2
  %t226 = and i64 %t225, -2246
  %t227 = select i1 %t215, i64 64, i64 0
  %t228 = select i1 %t216, i64 128, i64 0
  %t229 = select i1 %t220, i64 2048, i64 0
  %t230 = select i1 %t224, i64 4, i64 0
  %t231 = or i64 %t227, %t228
  %t232 = or i64 %t231, %t229
  %t233 = or i64 %t232, %t230
  %t234 = select i1 %t214, i64 1, i64 0
  %t235 = or i64 %t233, %t234
  %t236 = or i64 %t235, %t226
  store i64 %t236, ptr %t2
  %t237 = load i64, ptr %t2
  %t238 = and i64 %t237, 64
  %t239 = icmp ne i64 %t238, 0
  %t240 = xor i1 %t239, true
  br i1 %t240, label %L4198602, label %L4198658
L4198658:
  store i64 4198658, ptr %t1
  %t241 = add i64 0, 4198410
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t243 = load i64, ptr %t242
  %t244 = add i64 %t243, 8
  %t245 = add i64 0, 8
  %t246 = call ptr @x64_store_addr(ptr %st, i64 %t244, i64 %t245)
  call void @__x64_perm_write(i64 %t244, i64 %t245)
  store volatile i64 %t241, ptr %t246, align 1
  %t247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t248 = load i64, ptr %t247
  %t249 = add i64 %t248, 8
  %t250 = call ptr @x64_addr(i64 %t249, i64 8)
  call void @__x64_perm_read(i64 %t249, i64 8)
  %t251 = load volatile i64, ptr %t250, align 1
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t251, ptr %t252
  %t253 = add i64 0, 0
  %t254 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t255 = and i64 %t253, 4294967295
  store i64 %t255, ptr %t254
  %t256 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t257 = load i64, ptr %t256
  %t258 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t259 = load i64, ptr %t258
  %t260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t261 = load i64, ptr %t260
  %t262 = sub i64 %t261, 8
  %t263 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t262, ptr %t263
  %t264 = add i64 0, 8
  %t265 = call ptr @x64_store_addr(ptr %st, i64 %t262, i64 %t264)
  call void @__x64_perm_write(i64 %t262, i64 %t264)
  %t266 = add i64 0, 4198679
  store volatile i64 %t266, ptr %t265, align 1
  %t267 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t266, ptr %t267
  call void @__x64_call(i64 %t257, ptr %st)
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t259, ptr %t268
  %t269 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t270 = load i64, ptr %t269
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t270, ptr %t271
  %t272 = add i64 0, 32
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t274 = and i64 %t272, 4294967295
  store i64 %t274, ptr %t273
  %t275 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t276 = load i64, ptr %t275
  %t277 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t278 = load i64, ptr %t277
  %t279 = sub i64 %t278, 8
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t279, ptr %t280
  %t281 = add i64 0, 8
  %t282 = call ptr @x64_store_addr(ptr %st, i64 %t279, i64 %t281)
  call void @__x64_perm_write(i64 %t279, i64 %t281)
  %t283 = add i64 0, 4198692
  store volatile i64 %t283, ptr %t282, align 1
  %t284 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t283, ptr %t284
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t285
  call void @x64_0000000000401041_rec(ptr %st)
  %t286 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t276, ptr %t286
  %t287 = add i64 0, 4206624
  %t288 = call ptr @x64_addr(i64 %t287, i64 8)
  call void @__x64_perm_read(i64 %t287, i64 8)
  %t289 = load volatile i64, ptr %t288, align 1
  %t290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t289, ptr %t290
  %t291 = add i64 0, 7
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t293 = and i64 %t291, 4294967295
  store i64 %t293, ptr %t292
  %t294 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t295 = load i64, ptr %t294
  %t296 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t297 = load i64, ptr %t296
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t299 = load i64, ptr %t298
  %t300 = sub i64 %t299, 8
  %t301 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t300, ptr %t301
  %t302 = add i64 0, 8
  %t303 = call ptr @x64_store_addr(ptr %st, i64 %t300, i64 %t302)
  call void @__x64_perm_write(i64 %t300, i64 %t302)
  %t304 = add i64 0, 4198706
  store volatile i64 %t304, ptr %t303, align 1
  %t305 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t304, ptr %t305
  call void @__x64_call(i64 %t295, ptr %st)
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t297, ptr %t306
  %t307 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t308 = load i64, ptr %t307
  %t309 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t310 = load i64, ptr %t309
  %t311 = add i64 %t308, %t310
  %t312 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t311, ptr %t312
  %t313 = add i64 0, 33
  %t314 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t315 = and i64 %t313, 4294967295
  store i64 %t315, ptr %t314
  %t316 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t317 = load i64, ptr %t316
  %t318 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t319 = load i64, ptr %t318
  %t320 = sub i64 %t319, 8
  %t321 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t320, ptr %t321
  %t322 = add i64 0, 8
  %t323 = call ptr @x64_store_addr(ptr %st, i64 %t320, i64 %t322)
  call void @__x64_perm_write(i64 %t320, i64 %t322)
  %t324 = add i64 0, 4198720
  store volatile i64 %t324, ptr %t323, align 1
  %t325 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t324, ptr %t325
  %t326 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t326
  call void @x64_0000000000401041_rec(ptr %st)
  %t327 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t317, ptr %t327
  %t328 = add i64 0, 15
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t330 = and i64 %t328, 4294967295
  store i64 %t330, ptr %t329
  %t331 = add i64 0, 34
  %t332 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t333 = and i64 %t331, 4294967295
  store i64 %t333, ptr %t332
  %t334 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t335 = load i64, ptr %t334
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t337 = load i64, ptr %t336
  %t338 = sub i64 %t337, 8
  %t339 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t338, ptr %t339
  %t340 = add i64 0, 8
  %t341 = call ptr @x64_store_addr(ptr %st, i64 %t338, i64 %t340)
  call void @__x64_perm_write(i64 %t338, i64 %t340)
  %t342 = add i64 0, 4198735
  store volatile i64 %t342, ptr %t341, align 1
  %t343 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t342, ptr %t343
  %t344 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t344
  call void @x64_0000000000401041_rec(ptr %st)
  %t345 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t335, ptr %t345
  %t346 = add i64 0, 4198405
  %t347 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t348 = and i64 %t346, 4294967295
  store i64 %t348, ptr %t347
  %t349 = add i64 0, 9
  %t350 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t351 = and i64 %t349, 4294967295
  store i64 %t351, ptr %t350
  %t352 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t353 = load i64, ptr %t352
  %t354 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t355 = load i64, ptr %t354
  %t356 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t357 = load i64, ptr %t356
  %t358 = sub i64 %t357, 8
  %t359 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t358, ptr %t359
  %t360 = add i64 0, 8
  %t361 = call ptr @x64_store_addr(ptr %st, i64 %t358, i64 %t360)
  call void @__x64_perm_write(i64 %t358, i64 %t360)
  %t362 = add i64 0, 4198747
  store volatile i64 %t362, ptr %t361, align 1
  %t363 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t362, ptr %t363
  call void @__x64_call(i64 %t353, ptr %st)
  %t364 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t355, ptr %t364
  %t365 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t366 = load i64, ptr %t365
  %t367 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t366, ptr %t367
  %t368 = add i64 0, 35
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t370 = and i64 %t368, 4294967295
  store i64 %t370, ptr %t369
  %t371 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t372 = load i64, ptr %t371
  %t373 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t374 = load i64, ptr %t373
  %t375 = sub i64 %t374, 8
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t375, ptr %t376
  %t377 = add i64 0, 8
  %t378 = call ptr @x64_store_addr(ptr %st, i64 %t375, i64 %t377)
  call void @__x64_perm_write(i64 %t375, i64 %t377)
  %t379 = add i64 0, 4198760
  store volatile i64 %t379, ptr %t378, align 1
  %t380 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t379, ptr %t380
  %t381 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t381
  call void @x64_0000000000401041_rec(ptr %st)
  %t382 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t372, ptr %t382
  %t383 = add i64 0, 4198431
  %t384 = add i64 0, 4206688
  %t385 = add i64 0, 8
  %t386 = call ptr @x64_store_addr(ptr %st, i64 %t384, i64 %t385)
  call void @__x64_perm_write(i64 %t384, i64 %t385)
  store volatile i64 %t383, ptr %t386, align 1
  %t387 = add i64 0, 4206688
  %t388 = call ptr @x64_addr(i64 %t387, i64 8)
  call void @__x64_perm_read(i64 %t387, i64 8)
  %t389 = load volatile i64, ptr %t388, align 1
  %t390 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t389, ptr %t390
  %t391 = add i64 0, 0
  %t392 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t393 = and i64 %t391, 4294967295
  store i64 %t393, ptr %t392
  %t394 = add i64 0, 10
  %t395 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t396 = and i64 %t394, 4294967295
  store i64 %t396, ptr %t395
  %t397 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t398 = load i64, ptr %t397
  %t399 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t400 = load i64, ptr %t399
  %t401 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t402 = load i64, ptr %t401
  %t403 = sub i64 %t402, 8
  %t404 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t403, ptr %t404
  %t405 = add i64 0, 8
  %t406 = call ptr @x64_store_addr(ptr %st, i64 %t403, i64 %t405)
  call void @__x64_perm_write(i64 %t403, i64 %t405)
  %t407 = add i64 0, 4198790
  store volatile i64 %t407, ptr %t406, align 1
  %t408 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t407, ptr %t408
  call void @__x64_call(i64 %t398, ptr %st)
  %t409 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t400, ptr %t409
  %t410 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t411 = load i64, ptr %t410
  %t412 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t411, ptr %t412
  %t413 = add i64 0, 36
  %t414 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t415 = and i64 %t413, 4294967295
  store i64 %t415, ptr %t414
  %t416 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t417 = load i64, ptr %t416
  %t418 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t419 = load i64, ptr %t418
  %t420 = sub i64 %t419, 8
  %t421 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t420, ptr %t421
  %t422 = add i64 0, 8
  %t423 = call ptr @x64_store_addr(ptr %st, i64 %t420, i64 %t422)
  call void @__x64_perm_write(i64 %t420, i64 %t422)
  %t424 = add i64 0, 4198803
  store volatile i64 %t424, ptr %t423, align 1
  %t425 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t424, ptr %t425
  %t426 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198465, ptr %t426
  call void @x64_0000000000401041_rec(ptr %st)
  %t427 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t417, ptr %t427
  %t428 = add i64 0, 60
  %t429 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t430 = and i64 %t428, 4294967295
  store i64 %t430, ptr %t429
  %t431 = add i64 0, 0
  %t432 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t433 = and i64 %t431, 4294967295
  store i64 %t433, ptr %t432
  %t434 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t435 = load i64, ptr %t434
  %t436 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t437 = load i64, ptr %t436
  %t438 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t439 = load i64, ptr %t438
  %t440 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t441 = load i64, ptr %t440
  %t442 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t443 = load i64, ptr %t442
  %t444 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t445 = load i64, ptr %t444
  %t446 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t447 = load i64, ptr %t446
  %t448 = call i64 @__x64_syscall(ptr %st, i64 %t435, i64 %t437, i64 %t439, i64 %t441, i64 %t443, i64 %t445, i64 %t447)
  %t449 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t448, ptr %t449
  call void @__x64_trap(i64 4198815, i64 1)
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
  store i64 4198574, ptr %t7
  call void @x64_00000000004010ae__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
