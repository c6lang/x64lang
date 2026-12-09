; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/x87gap_call_fp
; module 0: x87gap_call_fp at 0x0000000000400000

; --lift-all skipped 2 function(s): the decoder
; does not implement the encodings they use: the CPU-feature SIMD
; forms (VEX/EVEX/AVX, the unimplemented 0f ae/0f c7 members, the
; 0f 38/0f 3a maps) and the x87 forms still refused by name (the
; 287 control spellings, m16int arithmetic, the BCD and environment
; forms). Arithmetic forms the decoder *names* but does not compute are
; lifted and trap at run time instead. None of the skipped functions is
; in this module and a call to one is a reason-4 trap, never guessed
; code.
; skipped gap_unmodelled at 0x0000000000401063 (module 0 x87gap_call_fp): x87 FP (unmodelled) at 0x000000000040106a [db e0 b8 07 00 00 00 c3]
; skipped gap_fpmin at 0x0000000000401072 (module 0 x87gap_call_fp): VEX2/AVX at 0x000000000040108a [c5 f8 58 c1 f2 0f 11 44]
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
@x64_image_entry = global i64 4198555, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [15 x i8] c"\78\38\37\67\61\70\5f\63\61\6c\6c\5f\66\70\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [6 x i8] c"\6f\70\75\74\63\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [5 x i8] c"\6f\64\65\63\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr = global [3 x i64] [i64 4198400, i64 4198425, i64 4198555], align 8
@x64_diag_fn_size = global [3 x i64] [i64 25, i64 74, i64 125], align 8
@x64_diag_fn_name = global [3 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\9b\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\28\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\0a\00\09\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\18\01\00\00\00\00\00\00\18\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\18\00\00\00\00\00\00\00\18\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\18\20\00\00\00\00\00\00\18\30\40\00\00\00\00\00\18\30\40\00\00\00\00\00\08\00\00\00\00\00\00\00\a8\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\5b\6a\c9\b9\0b\ae\ae\5d\62\56\6c\61\f1\c0\fc\d9\5f\00\ff\ca", align 1
@x64_img_0_1 = private unnamed_addr constant [280 x i8] c"\8b\05\1a\20\00\00\89\c2\40\88\ba\40\30\40\00\83\c0\01\89\05\08\20\00\00\c3\53\89\fb\83\ff\09\7f\26\48\63\c3\48\69\c0\67\66\66\66\48\c1\f8\22\89\da\c1\fa\1f\29\d0\8d\04\80\01\c0\29\c3\8d\7b\30\e8\bb\ff\ff\ff\5b\c3\48\63\ff\48\69\ff\67\66\66\66\48\c1\ff\22\89\d8\c1\f8\1f\29\c7\e8\b8\ff\ff\ff\eb\be\48\8d\05\ae\1f\00\00\db\e0\b8\07\00\00\00\c3\f2\0f\11\44\24\e8\f2\0f\11\4c\24\e0\f2\0f\10\44\24\e8\f2\0f\10\4c\24\e0\c5\f8\58\c1\f2\0f\11\44\24\f8\f2\0f\10\44\24\f8\c3\55\53\48\83\ec\08\f2\0f\10\0d\5f\0f\00\00\f2\0f\10\05\5f\0f\00\00\e8\bc\ff\ff\ff\f2\0f\2c\e8\83\c5\03\bb\00\20\40\00\bf\78\00\00\00\40\0f\be\ff\e8\30\ff\ff\ff\48\83\c3\01\0f\b6\3b\40\84\ff\75\eb\89\ef\e8\36\ff\ff\ff\bf\0a\00\00\00\e8\13\ff\ff\ff\b8\01\00\00\00\8b\15\28\1f\00\00\be\40\30\40\00\48\89\c7\0f\05\c7\05\14\1f\00\00\00\00\00\00\b8\3c\00\00\00\bf\2a\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [24 x i8] c"\78\38\37\67\61\70\3a\00\00\00\00\00\00\00\02\40\00\00\00\00\00\00\f8\3f", align 1
@x64_img_0_3 = private unnamed_addr constant [8 x i8] c"\00\00\c0\3f\00\00\10\c0", align 1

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
  %t3 = icmp ule i64 %width, 280
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 280, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 280, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 24, i1 false)
  %t4 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 12312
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
@x64_dispatch_addr = private constant [7 x i64] [
    i64 4198400,
    i64 4198425,
    i64 4198433,
    i64 4198471,
    i64 4198555,
    i64 4198599,
    i64 4198620
], align 8
@x64_dispatch_fn = private constant [7 x ptr] [
    ptr @x64_0000000000401000_oputc,
    ptr @x64_0000000000401019_odec,
    ptr @x64_0000000000401019_odec,
    ptr @x64_0000000000401019_odec,
    ptr @x64_000000000040109b__start,
    ptr @x64_000000000040109b__start,
    ptr @x64_000000000040109b__start
], align 8
@x64_dispatch_kind = private constant [7 x i8] [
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
  %t3 = phi i64 [ 7, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [7 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [7 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [7 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_oputc(ptr %st) {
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
  %t21 = add i64 0, 4206624
  %t22 = call ptr @x64_addr(i64 %t21, i64 4)
  call void @__x64_perm_read(i64 %t21, i64 4)
  %t23 = load volatile i32, ptr %t22, align 1
  %t24 = zext i32 %t23 to i64
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t26 = and i64 %t24, 4294967295
  store i64 %t26, ptr %t25
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t28 = load i32, ptr %t27
  %t29 = zext i32 %t28 to i64
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t31 = and i64 %t29, 4294967295
  store i64 %t31, ptr %t30
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t33 = load i8, ptr %t32
  %t34 = zext i8 %t33 to i64
  %t35 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t36 = load i64, ptr %t35
  %t37 = add i64 %t36, 4206656
  %t38 = add i64 0, 1
  %t39 = call ptr @x64_store_addr(ptr %st, i64 %t37, i64 %t38)
  call void @__x64_perm_write(i64 %t37, i64 %t38)
  %t40 = trunc i64 %t34 to i8
  store volatile i8 %t40, ptr %t39, align 1
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t42 = load i32, ptr %t41
  %t43 = zext i32 %t42 to i64
  %t44 = add i64 0, 1
  %t45 = trunc i64 %t43 to i32
  %t46 = trunc i64 %t44 to i32
  %t47 = add i32 %t45, %t46
  %t48 = icmp ult i32 %t47, %t45
  %t49 = icmp eq i32 %t47, 0
  %t50 = icmp slt i32 %t47, 0
  %t51 = xor i32 %t45, %t47
  %t52 = xor i32 %t46, %t47
  %t53 = and i32 %t51, %t52
  %t54 = icmp slt i32 %t53, 0
  %t55 = trunc i32 %t47 to i8
  %t56 = call i8 @llvm.ctpop.i8(i8 %t55)
  %t57 = and i8 %t56, 1
  %t58 = icmp eq i8 %t57, 0
  %t59 = load i64, ptr %t2
  %t60 = and i64 %t59, -2246
  %t61 = select i1 %t49, i64 64, i64 0
  %t62 = select i1 %t50, i64 128, i64 0
  %t63 = select i1 %t54, i64 2048, i64 0
  %t64 = select i1 %t58, i64 4, i64 0
  %t65 = or i64 %t61, %t62
  %t66 = or i64 %t65, %t63
  %t67 = or i64 %t66, %t64
  %t68 = select i1 %t48, i64 1, i64 0
  %t69 = or i64 %t67, %t68
  %t70 = or i64 %t69, %t60
  store i64 %t70, ptr %t2
  %t71 = zext i32 %t47 to i64
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t73 = and i64 %t71, 4294967295
  store i64 %t73, ptr %t72
  %t74 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t75 = load i32, ptr %t74
  %t76 = zext i32 %t75 to i64
  %t77 = add i64 0, 4206624
  %t78 = add i64 0, 4
  %t79 = call ptr @x64_store_addr(ptr %st, i64 %t77, i64 %t78)
  call void @__x64_perm_write(i64 %t77, i64 %t78)
  %t80 = trunc i64 %t76 to i32
  store volatile i32 %t80, ptr %t79, align 1
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t82 = load i64, ptr %t81
  %t83 = icmp eq i64 %t82, 0
  br i1 %t83, label %x64flat84, label %x64frame84
x64flat84:
  ret void
x64frame84:
  %t85 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t86 = load i64, ptr %t85
  %t87 = call ptr @x64_addr(i64 %t86, i64 8)
  call void @__x64_perm_read(i64 %t86, i64 8)
  %t88 = load volatile i64, ptr %t87, align 1
  %t89 = icmp eq i64 %t88, %t82
  %t90 = icmp eq i64 %t82, -1
  %t91 = or i1 %t89, %t90
  br i1 %t91, label %x64ok92, label %x64bad92
x64bad92:
  call void @__x64_trap(i64 4198424, i64 8)
  unreachable
x64ok92:
  %t93 = add i64 %t86, 8
  %t94 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t93, ptr %t94
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t88, ptr %t95
  ret void
}
define internal void @x64_0000000000401019_odec(ptr %st) {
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
    i64 4198433, label %L4198433
    i64 4198471, label %L4198471
  ]
L4198425:
  store i64 4198425, ptr %t1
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t30 = load i32, ptr %t29
  %t31 = zext i32 %t30 to i64
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t33 = and i64 %t31, 4294967295
  store i64 %t33, ptr %t32
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t35 = load i32, ptr %t34
  %t36 = zext i32 %t35 to i64
  %t37 = add i64 0, 9
  %t38 = trunc i64 %t36 to i32
  %t39 = trunc i64 %t37 to i32
  %t40 = sub i32 %t38, %t39
  %t41 = icmp ult i32 %t38, %t39
  %t42 = icmp eq i32 %t40, 0
  %t43 = icmp slt i32 %t40, 0
  %t44 = xor i32 %t38, %t39
  %t45 = xor i32 %t38, %t40
  %t46 = and i32 %t44, %t45
  %t47 = icmp slt i32 %t46, 0
  %t48 = trunc i32 %t40 to i8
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
  %t64 = load i64, ptr %t2
  %t65 = and i64 %t64, 64
  %t66 = icmp ne i64 %t65, 0
  %t67 = load i64, ptr %t2
  %t68 = and i64 %t67, 128
  %t69 = icmp ne i64 %t68, 0
  %t70 = load i64, ptr %t2
  %t71 = and i64 %t70, 2048
  %t72 = icmp ne i64 %t71, 0
  %t73 = xor i1 %t69, %t72
  %t74 = xor i1 %t73, true
  %t75 = xor i1 %t66, true
  %t76 = and i1 %t74, %t75
  br i1 %t76, label %L4198471, label %L4198433
L4198433:
  store i64 4198433, ptr %t1
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t78 = load i32, ptr %t77
  %t79 = zext i32 %t78 to i64
  %t80 = trunc i64 %t79 to i32
  %t81 = sext i32 %t80 to i64
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t81, ptr %t82
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t84 = load i64, ptr %t83
  %t85 = add i64 0, 1717986919
  %t86 = sext i64 %t84 to i128
  %t87 = sext i64 %t85 to i128
  %t88 = mul i128 %t86, %t87
  %t89 = trunc i128 %t88 to i64
  %t90 = sext i64 %t89 to i128
  %t91 = icmp ne i128 %t88, %t90
  %t92 = icmp eq i64 %t89, 0
  %t93 = icmp slt i64 %t89, 0
  %t94 = trunc i64 %t89 to i8
  %t95 = call i8 @llvm.ctpop.i8(i8 %t94)
  %t96 = and i8 %t95, 1
  %t97 = icmp eq i8 %t96, 0
  %t98 = load i64, ptr %t2
  %t99 = and i64 %t98, -2246
  %t100 = select i1 %t92, i64 64, i64 0
  %t101 = select i1 %t93, i64 128, i64 0
  %t102 = select i1 %t91, i64 2048, i64 0
  %t103 = select i1 %t97, i64 4, i64 0
  %t104 = or i64 %t100, %t101
  %t105 = or i64 %t104, %t102
  %t106 = or i64 %t105, %t103
  %t107 = select i1 %t91, i64 1, i64 0
  %t108 = or i64 %t106, %t107
  %t109 = or i64 %t108, %t99
  store i64 %t109, ptr %t2
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t89, ptr %t110
  %t111 = add i64 0, 34
  %t112 = and i64 %t111, 63
  %t113 = icmp ne i64 %t112, 0
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t115 = load i64, ptr %t114
  %t116 = ashr i64 %t115, %t112
  %t117 = sub i64 %t112, 1
  %t118 = and i64 %t117, 63
  %t119 = lshr i64 %t115, %t118
  %t120 = and i64 %t119, 1
  %t121 = icmp ne i64 %t120, 0
  %t122 = icmp eq i1 true, false
  %t123 = icmp eq i64 %t112, 1
  %t124 = and i1 %t123, %t122
  %t125 = icmp eq i64 %t116, 0
  %t126 = icmp slt i64 %t116, 0
  %t127 = trunc i64 %t116 to i8
  %t128 = call i8 @llvm.ctpop.i8(i8 %t127)
  %t129 = and i8 %t128, 1
  %t130 = icmp eq i8 %t129, 0
  %t131 = load i64, ptr %t2
  %t132 = load i64, ptr %t2
  %t133 = and i64 %t132, -2246
  %t134 = select i1 %t125, i64 64, i64 0
  %t135 = select i1 %t126, i64 128, i64 0
  %t136 = select i1 %t124, i64 2048, i64 0
  %t137 = select i1 %t130, i64 4, i64 0
  %t138 = or i64 %t134, %t135
  %t139 = or i64 %t138, %t136
  %t140 = or i64 %t139, %t137
  %t141 = select i1 %t121, i64 1, i64 0
  %t142 = or i64 %t140, %t141
  %t143 = or i64 %t142, %t133
  store i64 %t143, ptr %t2
  %t144 = load i64, ptr %t2
  %t145 = select i1 %t113, i64 %t144, i64 %t131
  store i64 %t145, ptr %t2
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t116, ptr %t146
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t148 = load i32, ptr %t147
  %t149 = zext i32 %t148 to i64
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t151 = and i64 %t149, 4294967295
  store i64 %t151, ptr %t150
  %t152 = add i64 0, 31
  %t153 = and i64 %t152, 31
  %t154 = icmp ne i64 %t153, 0
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t156 = load i32, ptr %t155
  %t157 = zext i32 %t156 to i64
  %t158 = trunc i64 %t157 to i32
  %t159 = trunc i64 %t157 to i32
  %t160 = sext i32 %t159 to i64
  %t161 = ashr i64 %t160, %t153
  %t162 = trunc i64 %t161 to i32
  %t163 = sub i64 %t153, 1
  %t164 = and i64 %t163, 63
  %t165 = lshr i64 %t160, %t164
  %t166 = and i64 %t165, 1
  %t167 = icmp ne i64 %t166, 0
  %t168 = icmp eq i1 true, false
  %t169 = icmp eq i64 %t153, 1
  %t170 = and i1 %t169, %t168
  %t171 = icmp eq i32 %t162, 0
  %t172 = icmp slt i32 %t162, 0
  %t173 = trunc i32 %t162 to i8
  %t174 = call i8 @llvm.ctpop.i8(i8 %t173)
  %t175 = and i8 %t174, 1
  %t176 = icmp eq i8 %t175, 0
  %t177 = load i64, ptr %t2
  %t178 = load i64, ptr %t2
  %t179 = and i64 %t178, -2246
  %t180 = select i1 %t171, i64 64, i64 0
  %t181 = select i1 %t172, i64 128, i64 0
  %t182 = select i1 %t170, i64 2048, i64 0
  %t183 = select i1 %t176, i64 4, i64 0
  %t184 = or i64 %t180, %t181
  %t185 = or i64 %t184, %t182
  %t186 = or i64 %t185, %t183
  %t187 = select i1 %t167, i64 1, i64 0
  %t188 = or i64 %t186, %t187
  %t189 = or i64 %t188, %t179
  store i64 %t189, ptr %t2
  %t190 = load i64, ptr %t2
  %t191 = select i1 %t154, i64 %t190, i64 %t177
  store i64 %t191, ptr %t2
  %t192 = zext i32 %t162 to i64
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t194 = and i64 %t192, 4294967295
  store i64 %t194, ptr %t193
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t196 = load i32, ptr %t195
  %t197 = zext i32 %t196 to i64
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t199 = load i32, ptr %t198
  %t200 = zext i32 %t199 to i64
  %t201 = trunc i64 %t197 to i32
  %t202 = trunc i64 %t200 to i32
  %t203 = sub i32 %t201, %t202
  %t204 = icmp ult i32 %t201, %t202
  %t205 = icmp eq i32 %t203, 0
  %t206 = icmp slt i32 %t203, 0
  %t207 = xor i32 %t201, %t202
  %t208 = xor i32 %t201, %t203
  %t209 = and i32 %t207, %t208
  %t210 = icmp slt i32 %t209, 0
  %t211 = trunc i32 %t203 to i8
  %t212 = call i8 @llvm.ctpop.i8(i8 %t211)
  %t213 = and i8 %t212, 1
  %t214 = icmp eq i8 %t213, 0
  %t215 = load i64, ptr %t2
  %t216 = and i64 %t215, -2246
  %t217 = select i1 %t205, i64 64, i64 0
  %t218 = select i1 %t206, i64 128, i64 0
  %t219 = select i1 %t210, i64 2048, i64 0
  %t220 = select i1 %t214, i64 4, i64 0
  %t221 = or i64 %t217, %t218
  %t222 = or i64 %t221, %t219
  %t223 = or i64 %t222, %t220
  %t224 = select i1 %t204, i64 1, i64 0
  %t225 = or i64 %t223, %t224
  %t226 = or i64 %t225, %t216
  store i64 %t226, ptr %t2
  %t227 = zext i32 %t203 to i64
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t229 = and i64 %t227, 4294967295
  store i64 %t229, ptr %t228
  %t230 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t231 = load i64, ptr %t230
  %t232 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t233 = load i64, ptr %t232
  %t234 = mul i64 %t233, 4
  %t235 = add i64 %t231, %t234
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t237 = and i64 %t235, 4294967295
  store i64 %t237, ptr %t236
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t239 = load i32, ptr %t238
  %t240 = zext i32 %t239 to i64
  %t241 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t242 = load i32, ptr %t241
  %t243 = zext i32 %t242 to i64
  %t244 = trunc i64 %t240 to i32
  %t245 = trunc i64 %t243 to i32
  %t246 = add i32 %t244, %t245
  %t247 = icmp ult i32 %t246, %t244
  %t248 = icmp eq i32 %t246, 0
  %t249 = icmp slt i32 %t246, 0
  %t250 = xor i32 %t244, %t246
  %t251 = xor i32 %t245, %t246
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
  %t270 = zext i32 %t246 to i64
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t272 = and i64 %t270, 4294967295
  store i64 %t272, ptr %t271
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t274 = load i32, ptr %t273
  %t275 = zext i32 %t274 to i64
  %t276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t277 = load i32, ptr %t276
  %t278 = zext i32 %t277 to i64
  %t279 = trunc i64 %t275 to i32
  %t280 = trunc i64 %t278 to i32
  %t281 = sub i32 %t279, %t280
  %t282 = icmp ult i32 %t279, %t280
  %t283 = icmp eq i32 %t281, 0
  %t284 = icmp slt i32 %t281, 0
  %t285 = xor i32 %t279, %t280
  %t286 = xor i32 %t279, %t281
  %t287 = and i32 %t285, %t286
  %t288 = icmp slt i32 %t287, 0
  %t289 = trunc i32 %t281 to i8
  %t290 = call i8 @llvm.ctpop.i8(i8 %t289)
  %t291 = and i8 %t290, 1
  %t292 = icmp eq i8 %t291, 0
  %t293 = load i64, ptr %t2
  %t294 = and i64 %t293, -2246
  %t295 = select i1 %t283, i64 64, i64 0
  %t296 = select i1 %t284, i64 128, i64 0
  %t297 = select i1 %t288, i64 2048, i64 0
  %t298 = select i1 %t292, i64 4, i64 0
  %t299 = or i64 %t295, %t296
  %t300 = or i64 %t299, %t297
  %t301 = or i64 %t300, %t298
  %t302 = select i1 %t282, i64 1, i64 0
  %t303 = or i64 %t301, %t302
  %t304 = or i64 %t303, %t294
  store i64 %t304, ptr %t2
  %t305 = zext i32 %t281 to i64
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t307 = and i64 %t305, 4294967295
  store i64 %t307, ptr %t306
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t309 = load i64, ptr %t308
  %t310 = add i64 %t309, 48
  %t311 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t312 = and i64 %t310, 4294967295
  store i64 %t312, ptr %t311
  %t313 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t314 = load i64, ptr %t313
  %t315 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t316 = load i64, ptr %t315
  %t317 = sub i64 %t316, 8
  %t318 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t317, ptr %t318
  %t319 = add i64 0, 8
  %t320 = call ptr @x64_store_addr(ptr %st, i64 %t317, i64 %t319)
  call void @__x64_perm_write(i64 %t317, i64 %t319)
  %t321 = add i64 0, 4198469
  store volatile i64 %t321, ptr %t320, align 1
  %t322 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t321, ptr %t322
  %t323 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t323
  call void @x64_0000000000401000_oputc(ptr %st)
  %t324 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t314, ptr %t324
  %t325 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t326 = load i64, ptr %t325
  %t327 = call ptr @x64_addr(i64 %t326, i64 8)
  call void @__x64_perm_read(i64 %t326, i64 8)
  %t328 = load volatile i64,
 ptr %t327, align 1
  %t329 = add i64 %t326, 8
  %t330 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t329, ptr %t330
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t328, ptr %t331
  %t332 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t333 = load i64, ptr %t332
  %t334 = icmp eq i64 %t333, 0
  br i1 %t334, label %x64flat335, label %x64frame335
x64flat335:
  ret void
x64frame335:
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t337 = load i64, ptr %t336
  %t338 = call ptr @x64_addr(i64 %t337, i64 8)
  call void @__x64_perm_read(i64 %t337, i64 8)
  %t339 = load volatile i64, ptr %t338, align 1
  %t340 = icmp eq i64 %t339, %t333
  %t341 = icmp eq i64 %t333, -1
  %t342 = or i1 %t340, %t341
  br i1 %t342, label %x64ok343, label %x64bad343
x64bad343:
  call void @__x64_trap(i64 4198470, i64 8)
  unreachable
x64ok343:
  %t344 = add i64 %t337, 8
  %t345 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t344, ptr %t345
  %t346 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t339, ptr %t346
  ret void
L4198471:
  store i64 4198471, ptr %t1
  %t347 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t348 = load i32, ptr %t347
  %t349 = zext i32 %t348 to i64
  %t350 = trunc i64 %t349 to i32
  %t351 = sext i32 %t350 to i64
  %t352 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t351, ptr %t352
  %t353 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t354 = load i64, ptr %t353
  %t355 = add i64 0, 1717986919
  %t356 = sext i64 %t354 to i128
  %t357 = sext i64 %t355 to i128
  %t358 = mul i128 %t356, %t357
  %t359 = trunc i128 %t358 to i64
  %t360 = sext i64 %t359 to i128
  %t361 = icmp ne i128 %t358, %t360
  %t362 = icmp eq i64 %t359, 0
  %t363 = icmp slt i64 %t359, 0
  %t364 = trunc i64 %t359 to i8
  %t365 = call i8 @llvm.ctpop.i8(i8 %t364)
  %t366 = and i8 %t365, 1
  %t367 = icmp eq i8 %t366, 0
  %t368 = load i64, ptr %t2
  %t369 = and i64 %t368, -2246
  %t370 = select i1 %t362, i64 64, i64 0
  %t371 = select i1 %t363, i64 128, i64 0
  %t372 = select i1 %t361, i64 2048, i64 0
  %t373 = select i1 %t367, i64 4, i64 0
  %t374 = or i64 %t370, %t371
  %t375 = or i64 %t374, %t372
  %t376 = or i64 %t375, %t373
  %t377 = select i1 %t361, i64 1, i64 0
  %t378 = or i64 %t376, %t377
  %t379 = or i64 %t378, %t369
  store i64 %t379, ptr %t2
  %t380 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t359, ptr %t380
  %t381 = add i64 0, 34
  %t382 = and i64 %t381, 63
  %t383 = icmp ne i64 %t382, 0
  %t384 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t385 = load i64, ptr %t384
  %t386 = ashr i64 %t385, %t382
  %t387 = sub i64 %t382, 1
  %t388 = and i64 %t387, 63
  %t389 = lshr i64 %t385, %t388
  %t390 = and i64 %t389, 1
  %t391 = icmp ne i64 %t390, 0
  %t392 = icmp eq i1 true, false
  %t393 = icmp eq i64 %t382, 1
  %t394 = and i1 %t393, %t392
  %t395 = icmp eq i64 %t386, 0
  %t396 = icmp slt i64 %t386, 0
  %t397 = trunc i64 %t386 to i8
  %t398 = call i8 @llvm.ctpop.i8(i8 %t397)
  %t399 = and i8 %t398, 1
  %t400 = icmp eq i8 %t399, 0
  %t401 = load i64, ptr %t2
  %t402 = load i64, ptr %t2
  %t403 = and i64 %t402, -2246
  %t404 = select i1 %t395, i64 64, i64 0
  %t405 = select i1 %t396, i64 128, i64 0
  %t406 = select i1 %t394, i64 2048, i64 0
  %t407 = select i1 %t400, i64 4, i64 0
  %t408 = or i64 %t404, %t405
  %t409 = or i64 %t408, %t406
  %t410 = or i64 %t409, %t407
  %t411 = select i1 %t391, i64 1, i64 0
  %t412 = or i64 %t410, %t411
  %t413 = or i64 %t412, %t403
  store i64 %t413, ptr %t2
  %t414 = load i64, ptr %t2
  %t415 = select i1 %t383, i64 %t414, i64 %t401
  store i64 %t415, ptr %t2
  %t416 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t386, ptr %t416
  %t417 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t418 = load i32, ptr %t417
  %t419 = zext i32 %t418 to i64
  %t420 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t421 = and i64 %t419, 4294967295
  store i64 %t421, ptr %t420
  %t422 = add i64 0, 31
  %t423 = and i64 %t422, 31
  %t424 = icmp ne i64 %t423, 0
  %t425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t426 = load i32, ptr %t425
  %t427 = zext i32 %t426 to i64
  %t428 = trunc i64 %t427 to i32
  %t429 = trunc i64 %t427 to i32
  %t430 = sext i32 %t429 to i64
  %t431 = ashr i64 %t430, %t423
  %t432 = trunc i64 %t431 to i32
  %t433 = sub i64 %t423, 1
  %t434 = and i64 %t433, 63
  %t435 = lshr i64 %t430, %t434
  %t436 = and i64 %t435, 1
  %t437 = icmp ne i64 %t436, 0
  %t438 = icmp eq i1 true, false
  %t439 = icmp eq i64 %t423, 1
  %t440 = and i1 %t439, %t438
  %t441 = icmp eq i32 %t432, 0
  %t442 = icmp slt i32 %t432, 0
  %t443 = trunc i32 %t432 to i8
  %t444 = call i8 @llvm.ctpop.i8(i8 %t443)
  %t445 = and i8 %t444, 1
  %t446 = icmp eq i8 %t445, 0
  %t447 = load i64, ptr %t2
  %t448 = load i64, ptr %t2
  %t449 = and i64 %t448, -2246
  %t450 = select i1 %t441, i64 64, i64 0
  %t451 = select i1 %t442, i64 128, i64 0
  %t452 = select i1 %t440, i64 2048, i64 0
  %t453 = select i1 %t446, i64 4, i64 0
  %t454 = or i64 %t450, %t451
  %t455 = or i64 %t454, %t452
  %t456 = or i64 %t455, %t453
  %t457 = select i1 %t437, i64 1, i64 0
  %t458 = or i64 %t456, %t457
  %t459 = or i64 %t458, %t449
  store i64 %t459, ptr %t2
  %t460 = load i64, ptr %t2
  %t461 = select i1 %t424, i64 %t460, i64 %t447
  store i64 %t461, ptr %t2
  %t462 = zext i32 %t432 to i64
  %t463 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t464 = and i64 %t462, 4294967295
  store i64 %t464, ptr %t463
  %t465 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t466 = load i32, ptr %t465
  %t467 = zext i32 %t466 to i64
  %t468 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t469 = load i32, ptr %t468
  %t470 = zext i32 %t469 to i64
  %t471 = trunc i64 %t467 to i32
  %t472 = trunc i64 %t470 to i32
  %t473 = sub i32 %t471, %t472
  %t474 = icmp ult i32 %t471, %t472
  %t475 = icmp eq i32 %t473, 0
  %t476 = icmp slt i32 %t473, 0
  %t477 = xor i32 %t471, %t472
  %t478 = xor i32 %t471, %t473
  %t479 = and i32 %t477, %t478
  %t480 = icmp slt i32 %t479, 0
  %t481 = trunc i32 %t473 to i8
  %t482 = call i8 @llvm.ctpop.i8(i8 %t481)
  %t483 = and i8 %t482, 1
  %t484 = icmp eq i8 %t483, 0
  %t485 = load i64, ptr %t2
  %t486 = and i64 %t485, -2246
  %t487 = select i1 %t475, i64 64, i64 0
  %t488 = select i1 %t476, i64 128, i64 0
  %t489 = select i1 %t480, i64 2048, i64 0
  %t490 = select i1 %t484, i64 4, i64 0
  %t491 = or i64 %t487, %t488
  %t492 = or i64 %t491, %t489
  %t493 = or i64 %t492, %t490
  %t494 = select i1 %t474, i64 1, i64 0
  %t495 = or i64 %t493, %t494
  %t496 = or i64 %t495, %t486
  store i64 %t496, ptr %t2
  %t497 = zext i32 %t473 to i64
  %t498 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t499 = and i64 %t497, 4294967295
  store i64 %t499, ptr %t498
  %t500 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t501 = load i64, ptr %t500
  %t502 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t503 = load i64, ptr %t502
  %t504 = sub i64 %t503, 8
  %t505 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t504, ptr %t505
  %t506 = add i64 0, 8
  %t507 = call ptr @x64_store_addr(ptr %st, i64 %t504, i64 %t506)
  call void @__x64_perm_write(i64 %t504, i64 %t506)
  %t508 = add i64 0, 4198497
  store volatile i64 %t508, ptr %t507, align 1
  %t509 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t508, ptr %t509
  %t510 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198425, ptr %t510
  call void @x64_0000000000401019_odec(ptr %st)
  %t511 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t501, ptr %t511
  br label %L4198433
}
define internal void @x64_000000000040109b__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198555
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
  call void @__x64_trap(i64 4198555, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198555, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198555 [
    i64 4198599, label %L4198599
    i64 4198620, label %L4198620
  ]
L4198555:
  store i64 4198555, ptr %t1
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
  %t65 = add i64 0, 4202504
  %t66 = call ptr @x64_addr(i64 %t65, i64 8)
  call void @__x64_perm_read(i64 %t65, i64 8)
  %t67 = load volatile i64, ptr %t66, align 1
  %t68 = zext i64 %t67 to i128
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 1
  store i128 %t68, ptr %t69, align 8
  %t70 = add i64 0, 4202512
  %t71 = call ptr @x64_addr(i64 %t70, i64 8)
  call void @__x64_perm_read(i64 %t70, i64 8)
  %t72 = load volatile i64, ptr %t71, align 1
  %t73 = zext i64 %t72 to i128
  %t74 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t73, ptr %t74, align 8
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t76 = load i64, ptr %t75
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t78 = load i64, ptr %t77
  %t79 = sub i64 %t78, 8
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t79, ptr %t80
  %t81 = add i64 0, 8
  %t82 = call ptr @x64_store_addr(ptr %st, i64 %t79, i64 %t81)
  call void @__x64_perm_write(i64 %t79, i64 %t81)
  %t83 = add i64 0, 4198582
  store volatile i64 %t83, ptr %t82, align 1
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t83, ptr %t84
  call void @__x64_call(i64 4198514, ptr %st)
  unreachable
  %t85 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t86 = load i128, ptr %t85, align 8
  %t87 = bitcast i128 %t86 to <2 x double>
  %t88 = extractelement <2 x double> %t87, i32 0
  %t89 = fcmp oge double %t88, -2147483648.0
  %t90 = fcmp olt double %t88, 2147483648.0
  %t91 = and i1 %t89, %t90
  %t92 = fptosi double %t88 to i32
  %t93 = select i1 %t91, i32 %t92, i32 -2147483648
  %t94 = sext i32 %t93 to i64
  %t95 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t96 = and i64 %t94, 4294967295
  store i64 %t96, ptr %t95
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t98 = load i32, ptr %t97
  %t99 = zext i32 %t98 to i64
  %t100 = add i64 0, 3
  %t101 = trunc i64 %t99 to i32
  %t102 = trunc i64 %t100 to i32
  %t103 = add i32 %t101, %t102
  %t104 = icmp ult i32 %t103, %t101
  %t105 = icmp eq i32 %t103, 0
  %t106 = icmp slt i32 %t103, 0
  %t107 = xor i32 %t101, %t103
  %t108 = xor i32 %t102, %t103
  %t109 = and i32 %t107, %t108
  %t110 = icmp slt i32 %t109, 0
  %t111 = trunc i32 %t103 to i8
  %t112 = call i8 @llvm.ctpop.i8(i8 %t111)
  %t113 = and i8 %t112, 1
  %t114 = icmp eq i8 %t113, 0
  %t115 = load i64, ptr %t2
  %t116 = and i64 %t115, -2246
  %t117 = select i1 %t105, i64 64, i64 0
  %t118 = select i1 %t106, i64 128, i64 0
  %t119 = select i1 %t110, i64 2048, i64 0
  %t120 = select i1 %t114, i64 4, i64 0
  %t121 = or i64 %t117, %t118
  %t122 = or i64 %t121, %t119
  %t123 = or i64 %t122, %t120
  %t124 = select i1 %t104, i64 1, i64 0
  %t125 = or i64 %t123, %t124
  %t126 = or i64 %t125, %t116
  store i64 %t126, ptr %t2
  %t127 = zext i32 %t103 to i64
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t129 = and i64 %t127, 4294967295
  store i64 %t129, ptr %t128
  %t130 = add i64 0, 4202496
  %t131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t132 = and i64 %t130, 4294967295
  store i64 %t132, ptr %t131
  %t133 = add i64 0, 120
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t135 = and i64 %t133, 4294967295
  store i64 %t135, ptr %t134
  br label %L4198599
L4198599:
  store i64 4198599, ptr %t1
  %t136 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t137 = load i8, ptr %t136
  %t138 = zext i8 %t137 to i64
  %t139 = trunc i64 %t138 to i8
  %t140 = sext i8 %t139 to i64
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t142 = and i64 %t140, 4294967295
  store i64 %t142, ptr %t141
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
  %t151 = add i64 0, 4198608
  store volatile i64 %t151, ptr %t150, align 1
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t151, ptr %t152
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t153
  call void @x64_0000000000401000_oputc(ptr %st)
  %t154 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t144, ptr %t154
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t156 = load i64, ptr %t155
  %t157 = add i64 0, 1
  %t158 = add i64 %t156, %t157
  %t159 = icmp ult i64 %t158, %t156
  %t160 = icmp eq i64 %t158, 0
  %t161 = icmp slt i64 %t158, 0
  %t162 = xor i64 %t156, %t158
  %t163 = xor i64 %t157, %t158
  %t164 = and i64 %t162, %t163
  %t165 = icmp slt i64 %t164, 0
  %t166 = trunc i64 %t158 to i8
  %t167 = call i8 @llvm.ctpop.i8(i8 %t166)
  %t168 = and i8 %t167, 1
  %t169 = icmp eq i8 %t168, 0
  %t170 = load i64, ptr %t2
  %t171 = and i64 %t170, -2246
  %t172 = select i1 %t160, i64 64, i64 0
  %t173 = select i1 %t161, i64 128, i64 0
  %t174 = select i1 %t165, i64 2048, i64 0
  %t175 = select i1 %t169, i64 4, i64 0
  %t176 = or i64 %t172, %t173
  %t177 = or i64 %t176, %t174
  %t178 = or i64 %t177, %t175
  %t179 = select i1 %t159, i64 1, i64 0
  %t180 = or i64 %t178, %t179
  %t181 = or i64 %t180, %t171
  store i64 %t181, ptr %t2
  %t182 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t158, ptr %t182
  %t183 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t184 = load i64, ptr %t183
  %t185 = call ptr @x64_addr(i64 %t184, i64 1)
  call void @__x64_perm_read(i64 %t184, i64 1)
  %t186 = load volatile i8, ptr %t185, align 1
  %t187 = zext i8 %t186 to i64
  %t188 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t189 = and i64 %t187, 4294967295
  store i64 %t189, ptr %t188
  %t190 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t191 = load i8, ptr %t190
  %t192 = zext i8 %t191 to i64
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t194 = load i8, ptr %t193
  %t195 = zext i8 %t194 to i64
  %t196 = trunc i64 %t192 to i8
  %t197 = trunc i64 %t195 to i8
  %t198 = and i8 %t196, %t197
  %t199 = icmp eq i8 %t198, 0
  %t200 = icmp slt i8 %t198, 0
  %t201 = icmp eq i1 true, false
  %t202 = icmp eq i1 true, false
  %t203 = call i8 @llvm.ctpop.i8(i8 %t198)
  %t204 = and i8 %t203, 1
  %t205 = icmp eq i8 %t204, 0
  %t206 = load i64, ptr %t2
  %t207 = and i64 %t206, -2246
  %t208 = select i1 %t199, i64 64, i64 0
  %t209 = select i1 %t200, i64 128, i64 0
  %t210 = select i1 %t202, i64 2048, i64 0
  %t211 = select i1 %t205, i64 4, i64 0
  %t212 = or i64 %t208, %t209
  %t213 = or i64 %t212, %t210
  %t214 = or i64 %t213, %t211
  %t215 = select i1 %t201, i64 1, i64 0
  %t216 = or i64 %t214, %t215
  %t217 = or i64 %t216, %t207
  store i64 %t217, ptr %t2
  %t218 = load i64, ptr %t2
  %t219 = and i64 %t218, 64
  %t220 = icmp ne i64 %t219, 0
  %t221 = xor i1 %t220, true
  br i1 %t221, label %L4198599, label %L4198620
L4198620:
  store i64 4198620, ptr %t1
  %t222 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t223 = load i32, ptr %t222
  %t224 = zext i32 %t223 to i64
  %t225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t226 = and i64 %t224, 4294967295
  store i64 %t226, ptr %t225
  %t227 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t228 = load i64, ptr %t227
  %t229 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t230 = load i64, ptr %t229
  %t231 = sub i64 %t230, 8
  %t232 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t231, ptr %t232
  %t233 = add i64 0, 8
  %t234 = call ptr @x64_store_addr(ptr %st, i64 %t231, i64 %t233)
  call void @__x64_perm_write(i64 %t231, i64 %t233)
  %t235 = add i64 0, 4198627
  store volatile i64 %t235, ptr %t234, align 1
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t235, ptr %t236
  %t237 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198425, ptr %t237
  call void @x64_0000000000401019_odec(ptr %st)
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t228, ptr %t238
  %t239 = add i64 0, 10
  %t240 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t241 = and i64 %t239, 4294967295
  store i64 %t241, ptr %t240
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t243 = load i64, ptr %t242
  %t244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t245 = load i64, ptr %t244
  %t246 = sub i64 %t245, 8
  %t247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t246, ptr %t247
  %t248 = add i64 0, 8
  %t249 = call ptr @x64_store_addr(ptr %st, i64 %t246, i64 %t248)
  call void @__x64_perm_write(i64 %t246, i64 %t248)
  %t250 = add i64 0, 4198637
  store volatile i64 %t250, ptr %t249, align 1
  %t251 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t250, ptr %t251
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t252
  call void @x64_0000000000401000_oputc(ptr %st)
  %t253 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t243, ptr %t253
  %t254 = add i64 0, 1
  %t255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t256 = and i64 %t254, 4294967295
  store i64 %t256, ptr %t255
  %t257 = add i64 0, 4206624
  %t258 = call ptr @x64_addr(i64 %t257, i64 4)
  call void @__x64_perm_read(i64 %t257, i64 4)
  %t259 = load volatile i32, ptr %t258, align 1
  %t260 = zext i32 %t259 to i64
  %t261 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t262 = and i64 %t260, 4294967295
  store i64 %t262, ptr %t261
  %t263 = add i64 0, 4206656
  %t264 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t265 = and i64 %t263, 4294967295
  store i64 %t265, ptr %t264
  %t266 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t267 = load i64, ptr %t266
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t267, ptr %t268
  %t269 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t270 = load i64, ptr %t269
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t272 = load i64, ptr %t271
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t274 = load i64, ptr %t273
  %t275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t276 = load i64, ptr %t275
  %t277 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t278 = load i64, ptr %t277
  %t279 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t280 = load i64, ptr %t279
  %t281 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t282 = load i64, ptr %t281
  %t283 = call i64 @__x64_syscall(ptr %st, i64 %t270, i64 %t272, i64 %t274, i64 %t276, i64 %t278, i64 %t280, i64 %t282)
  %t284 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t283, ptr %t284
  %t285 = add i64 0, 0
  %t286 = add i64 0, 4206624
  %t287 = add i64 0, 4
  %t288 = call ptr @x64_store_addr(ptr %st, i64 %t286, i64 %t287)
  call void @__x64_perm_write(i64 %t286, i64 %t287)
  %t289 = trunc i64 %t285 to i32
  store volatile i32 %t289, ptr %t288, align 1
  %t290 = add i64 0, 60
  %t291 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t292 = and i64 %t290, 4294967295
  store i64 %t292, ptr %t291
  %t293 = add i64 0, 42
  %t294 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t295 = and i64 %t293, 4294967295
  store i64 %t295, ptr %t294
  %t296 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t297 = load i64, ptr %t296
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t299 = load i64, ptr %t298
  %t300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t301 = load i64, ptr %t300
  %t302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t303 = load i64, ptr %t302
  %t304 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t305 = load i64, ptr %t304
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t307 = load i64, ptr %t306
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t309 = load i64, ptr %t308
  %t310 = call i64 @__x64_syscall(ptr %st, i64 %t297, i64 %t299, i64 %t301, i64 %t303, i64 %t305, i64 %t307, i64 %t309)
  %t311 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t310, ptr %t311
  call void @__x64_trap(i64 4198680, i64 1)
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
  store i64 4198555, ptr %t7
  call void @x64_000000000040109b__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
