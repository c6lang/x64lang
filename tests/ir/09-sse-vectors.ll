; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/ssecvt2
; module 0: ssecvt2 at 0x0000000000400000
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
@x64_image_entry = global i64 4198625, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [8 x i8] c"\73\73\65\63\76\74\32\00", align 1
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
@x64_diag_name_1 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 2, align 8
@x64_diag_fn_addr = global [2 x i64] [i64 4198400, i64 4198625], align 8
@x64_diag_fn_size = global [2 x i64] [i64 225, i64 368], align 8
@x64_diag_fn_name = global [2 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\e1\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\38\23\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\0a\00\09\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\51\02\00\00\00\00\00\00\51\02\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\10\01\00\00\00\00\00\00\10\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\10\21\00\00\00\00\00\00\10\31\40\00\00\00\00\00\10\31\40\00\00\00\00\00\20\00\00\00\00\00\00\00\50\02\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\a7\f1\1f\4e\f4\ec\be\a2\8a\a5\48\73\ed\55\e9\16\c3\70\2e\a9", align 1
@x64_img_0_1 = private unnamed_addr constant [593 x i8] c"\0f\29\05\39\21\00\00\0f\b6\07\84\c0\74\22\8b\15\44\21\00\00\89\d1\88\81\60\31\40\00\83\c2\01\48\83\c7\01\0f\b6\07\84\c0\75\ea\89\15\28\21\00\00\8b\15\22\21\00\00\89\d0\c6\80\60\31\40\00\3a\83\c2\01\4c\8b\0d\07\21\00\00\b9\40\31\40\00\41\ba\50\31\40\00\eb\02\89\f2\0f\b6\01\41\89\c0\41\c0\e8\04\89\c7\83\e7\0f\45\8d\58\30\41\8d\70\57\41\80\f8\09\41\0f\46\f3\41\89\d0\41\88\b0\60\31\40\00\44\8d\47\30\8d\77\57\40\80\ff\09\41\0f\46\f0\8d\7a\01\40\88\b7\60\31\40\00\8d\72\02\0f\b6\c0\49\01\c1\48\83\c1\01\49\39\ca\75\aa\4c\89\0d\9d\20\00\00\89\f6\c6\86\60\31\40\00\0a\83\c2\03\89\15\93\20\00\00\b8\01\00\00\00\89\d2\be\60\31\40\00\48\89\c7\0f\05\c7\05\78\20\00\00\00\00\00\00\c3\48\83\ec\08\48\83\e4\f0\66\0f\28\05\2f\20\00\00\66\0f\e6\c0\bf\00\20\40\00\e8\01\ff\ff\ff\66\0f\28\05\b9\0f\00\00\66\0f\e6\c0\bf\0d\20\40\00\e8\eb\fe\ff\ff\66\0f\28\05\b3\0f\00\00\66\0f\e6\c0\bf\1a\20\40\00\e8\d5\fe\ff\ff\66\0f\28\05\ad\0f\00\00\66\0f\e6\c0\bf\28\20\40\00\e8\bf\fe\ff\ff\66\0f\28\05\a7\0f\00\00\66\0f\e6\c0\bf\36\20\40\00\e8\a9\fe\ff\ff\66\0f\28\05\c1\1f\00\00\f2\0f\e6\c0\bf\44\20\40\00\e8\93\fe\ff\ff\66\0f\28\05\4b\0f\00\00\f2\0f\e6\c0\bf\50\20\40\00\e8\7d\fe\ff\ff\66\0f\28\05\55\0f\00\00\f2\0f\e6\c0\bf\5c\20\40\00\e8\67\fe\ff\ff\66\0f\28\05\4f\0f\00\00\f2\0f\e6\c0\bf\69\20\40\00\e8\51\fe\ff\ff\66\0f\28\05\49\0f\00\00\f2\0f\e6\c0\bf\76\20\40\00\e8\3b\fe\ff\ff\66\0f\28\05\53\1f\00\00\66\0f\e6\05\4b\1f\00\00\bf\82\20\40\00\e8\21\fe\ff\ff\66\0f\28\05\39\1f\00\00\f2\0f\e6\05\31\1f\00\00\bf\90\20\40\00\e8\07\fe\ff\ff\66\0f\28\05\1f\1f\00\00\f3\0f\e6\c0\bf\9d\20\40\00\e8\f1\fd\ff\ff\66\0f\28\05\09\1f\00\00\f3\0f\e6\05\f9\1e\00\00\bf\a8\20\40\00\e8\d7\fd\ff\ff\66\0f\28\05\ef\1e\00\00\f3\0f\e6\05\d7\1e\00\00\bf\b3\20\40\00\e8\bd\fd\ff\ff\0f\b6\3d\06\1f\00\00\b8\3c\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [272 x i8] c"\63\76\74\74\70\64\32\64\71\5f\33\39\00\63\76\74\74\70\64\32\64\71\5f\32\35\00\63\76\74\74\70\64\32\64\71\5f\62\69\67\00\63\76\74\74\70\64\32\64\71\5f\6e\61\6e\00\63\76\74\74\70\64\32\64\71\5f\6c\69\6d\00\63\76\74\70\64\32\64\71\5f\33\39\00\63\76\74\70\64\32\64\71\5f\32\35\00\63\76\74\70\64\32\64\71\5f\6e\61\6e\00\63\76\74\70\64\32\64\71\5f\6c\69\6d\00\63\76\74\70\64\32\64\71\5f\68\69\00\63\76\74\74\70\64\32\64\71\5f\6d\65\6d\00\63\76\74\70\64\32\64\71\5f\6d\65\6d\00\63\76\74\64\71\32\70\64\5f\72\00\63\76\74\64\71\32\70\64\5f\37\00\63\76\74\64\71\32\70\64\5f\6d\69\6e\00\00\00\00\00\00\00\04\40\00\00\00\00\00\00\0c\40\ea\8c\a0\39\59\3e\29\46\ea\8c\a0\39\59\3e\29\c6\00\00\00\00\00\00\f8\7f\00\00\00\00\00\00\f0\3f\66\66\e6\ff\ff\ff\df\41\33\33\13\00\00\00\e0\c1\9a\99\d9\ff\ff\ff\df\41\00\00\00\00\00\00\f0\3f", align 1
@x64_img_0_3 = private unnamed_addr constant [32 x i8] c"\00\00\00\80\00\00\00\80\07\00\00\00\07\00\00\00\33\33\33\33\33\33\0f\40\33\33\33\33\33\33\0f\c0", align 1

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
  %t3 = icmp ule i64 %width, 593
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 593, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 593, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 272, i1 false)
  %t4 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 12560
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t4, ptr align 1 @x64_img_0_3, i64 32, i1 false)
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
@x64_dispatch_addr = private constant [9 x i64] [
    i64 4198400,
    i64 4198414,
    i64 4198420,
    i64 4198442,
    i64 4198448,
    i64 4198486,
    i64 4198488,
    i64 4198572,
    i64 4198625
], align 8
@x64_dispatch_fn = private constant [9 x ptr] [
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_00000000004010e1__start
], align 8
@x64_dispatch_kind = private constant [9 x i8] [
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
  %t3 = phi i64 [ 9, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [9 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [9 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [9 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
    i64 4198420, label %L4198420
    i64 4198442, label %L4198442
    i64 4198448, label %L4198448
    i64 4198486, label %L4198486
    i64 4198488, label %L4198488
    i64 4198572, label %L4198572
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t22 = load i128, ptr %t21, align 8
  %t23 = add i64 0, 4206912
  %t24 = and i64 %t23, 15
  %t25 = icmp ne i64 %t24, 0
  br i1 %t25, label %x64trap26, label %x64cont26
x64trap26:
  call void @__x64_trap(i64 4198400, i64 6)
  unreachable
x64cont26:
  %t27 = add i64 0, 16
  %t28 = call ptr @x64_store_addr(ptr %st, i64 %t23, i64 %t27)
  call void @__x64_perm_write(i64 %t23, i64 %t27)
  store volatile i128 %t22, ptr %t28, align 1
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t30 = load i64, ptr %t29
  %t31 = call ptr @x64_addr(i64 %t30, i64 1)
  call void @__x64_perm_read(i64 %t30, i64 1)
  %t32 = load volatile i8, ptr %t31, align 1
  %t33 = zext i8 %t32 to i64
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t35 = and i64 %t33, 4294967295
  store i64 %t35, ptr %t34
  %t36 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t37 = load i8, ptr %t36
  %t38 = zext i8 %t37 to i64
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t40 = load i8, ptr %t39
  %t41 = zext i8 %t40 to i64
  %t42 = trunc i64 %t38 to i8
  %t43 = trunc i64 %t41 to i8
  %t44 = and i8 %t42, %t43
  %t45 = icmp eq i8 %t44, 0
  %t46 = icmp slt i8 %t44, 0
  %t47 = icmp eq i1 true, false
  %t48 = icmp eq i1 true, false
  %t49 = call i8 @llvm.ctpop.i8(i8 %t44)
  %t50 = and i8 %t49, 1
  %t51 = icmp eq i8 %t50, 0
  %t52 = load i64, ptr %t2
  %t53 = and i64 %t52, -2246
  %t54 = select i1 %t45, i64 64, i64 0
  %t55 = select i1 %t46, i64 128, i64 0
  %t56 = select i1 %t48, i64 2048, i64 0
  %t57 = select i1 %t51, i64 4, i64 0
  %t58 = or i64 %t54, %t55
  %t59 = or i64 %t58, %t56
  %t60 = or i64 %t59, %t57
  %t61 = select i1 %t47, i64 1, i64 0
  %t62 = or i64 %t60, %t61
  %t63 = or i64 %t62, %t53
  store i64 %t63, ptr %t2
  %t64 = load i64, ptr %t2
  %t65 = and i64 %t64, 64
  %t66 = icmp ne i64 %t65, 0
  br i1 %t66, label %L4198448, label %L4198414
L4198414:
  store i64 4198414, ptr %t1
  %t67 = add i64 0, 4206936
  %t68 = call ptr @x64_addr(i64 %t67, i64 4)
  call void @__x64_perm_read(i64 %t67, i64 4)
  %t69 = load volatile i32, ptr %t68, align 1
  %t70 = zext i32 %t69 to i64
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t72 = and i64 %t70, 4294967295
  store i64 %t72, ptr %t71
  br label %L4198420
L4198420:
  store i64 4198420, ptr %t1
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t74 = load i32, ptr %t73
  %t75 = zext i32 %t74 to i64
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t77 = and i64 %t75, 4294967295
  store i64 %t77, ptr %t76
  %t78 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t79 = load i8, ptr %t78
  %t80 = zext i8 %t79 to i64
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t82 = load i64, ptr %t81
  %t83 = add i64 %t82, 4206944
  %t84 = add i64 0, 1
  %t85 = call ptr @x64_store_addr(ptr %st, i64 %t83, i64 %t84)
  call void @__x64_perm_write(i64 %t83, i64 %t84)
  %t86 = trunc i64 %t80 to i8
  store volatile i8 %t86, ptr %t85, align 1
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t88 = load i32, ptr %t87
  %t89 = zext i32 %t88 to i64
  %t90 = add i64 0, 1
  %t91 = trunc i64 %t89 to i32
  %t92 = trunc i64 %t90 to i32
  %t93 = add i32 %t91, %t92
  %t94 = icmp ult i32 %t93, %t91
  %t95 = icmp eq i32 %t93, 0
  %t96 = icmp slt i32 %t93, 0
  %t97 = xor i32 %t91, %t93
  %t98 = xor i32 %t92, %t93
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
  %t117 = zext i32 %t93 to i64
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t119 = and i64 %t117, 4294967295
  store i64 %t119, ptr %t118
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t121 = load i64, ptr %t120
  %t122 = add i64 0, 1
  %t123 = add i64 %t121, %t122
  %t124 = icmp ult i64 %t123, %t121
  %t125 = icmp eq i64 %t123, 0
  %t126 = icmp slt i64 %t123, 0
  %t127 = xor i64 %t121, %t123
  %t128 = xor i64 %t122, %t123
  %t129 = and i64 %t127, %t128
  %t130 = icmp slt i64 %t129, 0
  %t131 = trunc i64 %t123 to i8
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
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t123, ptr %t147
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t149 = load i64, ptr %t148
  %t150 = call ptr @x64_addr(i64 %t149, i64 1)
  call void @__x64_perm_read(i64 %t149, i64 1)
  %t151 = load volatile i8, ptr %t150, align 1
  %t152 = zext i8 %t151 to i64
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t154 = and i64 %t152, 4294967295
  store i64 %t154, ptr %t153
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t156 = load i8, ptr %t155
  %t157 = zext i8 %t156 to i64
  %t158 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t159 = load i8, ptr %t158
  %t160 = zext i8 %t159 to i64
  %t161 = trunc i64 %t157 to i8
  %t162 = trunc i64 %t160 to i8
  %t163 = and i8 %t161, %t162
  %t164 = icmp eq i8 %t163, 0
  %t165 = icmp slt i8 %t163, 0
  %t166 = icmp eq i1 true, false
  %t167 = icmp eq i1 true, false
  %t168 = call i8 @llvm.ctpop.i8(i8 %t163)
  %t169 = and i8 %t168, 1
  %t170 = icmp eq i8 %t169, 0
  %t171 = load i64, ptr %t2
  %t172 = and i64 %t171, -2246
  %t173 = select i1 %t164, i64 64, i64 0
  %t174 = select i1 %t165, i64 128, i64 0
  %t175 = select i1 %t167, i64 2048, i64 0
  %t176 = select i1 %t170, i64 4, i64 0
  %t177 = or i64 %t173, %t174
  %t178 = or i64 %t177, %t175
  %t179 = or i64 %t178, %t176
  %t180 = select i1 %t166, i64 1, i64 0
  %t181 = or i64 %t179, %t180
  %t182 = or i64 %t181, %t172
  store i64 %t182, ptr %t2
  %t183 = load i64, ptr %t2
  %t184 = and i64 %t183, 64
  %t185 = icmp ne i64 %t184, 0
  %t186 = xor i1 %t185, true
  br i1 %t186, label %L4198420, label %L4198442
L4198442:
  store i64 4198442, ptr %t1
  %t187 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t188 = load i32, ptr %t187
  %t189 = zext i32 %t188 to i64
  %t190 = add i64 0, 4206936
  %t191 = add i64 0, 4
  %t192 = call ptr @x64_store_addr(ptr %st, i64 %t190, i64 %t191)
  call void @__x64_perm_write(i64 %t190, i64 %t191)
  %t193 = trunc i64 %t189 to i32
  store volatile i32 %t193, ptr %t192, align 1
  br label %L4198448
L4198448:
  store i64 4198448, ptr %t1
  %t194 = add i64 0, 4206936
  %t195 = call ptr @x64_addr(i64 %t194, i64 4)
  call void @__x64_perm_read(i64 %t194, i64 4)
  %t196 = load volatile i32, ptr %t195, align 1
  %t197 = zext i32 %t196 to i64
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t199 = and i64 %t197, 4294967295
  store i64 %t199, ptr %t198
  %t200 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t201 = load i32, ptr %t200
  %t202 = zext i32 %t201 to i64
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t204 = and i64 %t202, 4294967295
  store i64 %t204, ptr %t203
  %t205 = add i64 0, 58
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t207 = load i64, ptr %t206
  %t208 = add i64 %t207, 4206944
  %t209 = add i64 0, 1
  %t210 = call ptr @x64_store_addr(ptr %st, i64 %t208, i64 %t209)
  call void @__x64_perm_write(i64 %t208, i64 %t209)
  %t211 = trunc i64 %t205 to i8
  store volatile i8 %t211, ptr %t210, align 1
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t213 = load i32, ptr %t212
  %t214 = zext i32 %t213 to i64
  %t215 = add i64 0, 1
  %t216 = trunc i64 %t214 to i32
  %t217 = trunc i64 %t215 to i32
  %t218 = add i32 %t216, %t217
  %t219 = icmp ult i32 %t218, %t216
  %t220 = icmp eq i32 %t218, 0
  %t221 = icmp slt i32 %t218, 0
  %t222 = xor i32 %t216, %t218
  %t223 = xor i32 %t217, %t218
  %t224 = and i32 %t222, %t223
  %t225 = icmp slt i32 %t224, 0
  %t226 = trunc i32 %t218 to i8
  %t227 = call i8 @llvm.ctpop.i8(i8 %t226)
  %t228 = and i8 %t227, 1
  %t229 = icmp eq i8 %t228, 0
  %t230 = load i64, ptr %t2
  %t231 = and i64 %t230, -2246
  %t232 = select i1 %t220, i64 64, i64 0
  %t233 = select i1 %t221, i64 128, i64 0
  %t234 = select i1 %t225, i64 2048, i64 0
  %t235 = select i1 %t229, i64 4, i64 0
  %t236 = or i64 %t232, %t233
  %t237 = or i64 %t236, %t234
  %t238 = or i64 %t237, %t235
  %t239 = select i1 %t219, i64 1, i64 0
  %t240 = or i64 %t238, %t239
  %t241 = or i64 %t240, %t231
  store i64 %t241, ptr %t2
  %t242 = zext i32 %t218 to i64
  %t243 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t244 = and i64 %t242, 4294967295
  store i64 %t244, ptr %t243
  %t245 = add i64 0, 4206928
  %t246 = call ptr @x64_addr(i64 %t245, i64 8)
  call void @__x64_perm_read(i64 %t245, i64 8)
  %t247 = load volatile i64, ptr %t246, align 1
  %t248 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  store i64 %t247, ptr %t248
  %t249 = add i64 0, 4206912
  %t250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t251 = and i64 %t249, 4294967295
  store i64 %t251, ptr %t250
  %t252 = add i64 0, 4206928
  %t253 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t254 = and i64 %t252, 4294967295
  store i64 %t254, ptr %t253
  br label %L4198488
L4198486:
  store i64 4198486, ptr %t1
  %t255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t256 = load i32, ptr %t255
  %t257 = zext i32 %t256 to i64
  %t258 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t259 = and i64 %t257, 4294967295
  store i64 %t259, ptr %t258
  br label %L4198488
L4198488:
  store i64 4198488, ptr %t1
  %t260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t261 = load i64, ptr %t260
  %t262 = call ptr @x64_addr(i64 %t261, i64 1)
  call void @__x64_perm_read(i64 %t261, i64 1)
  %t263 = load volatile i8, ptr %t262, align 1
  %t264 = zext i8 %t263 to i64
  %t265 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t266 = and i64 %t264, 4294967295
  store i64 %t266, ptr %t265
  %t267 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t268 = load i32, ptr %t267
  %t269 = zext i32 %t268 to i64
  %t270 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t271 = and i64 %t269, 4294967295
  store i64 %t271, ptr %t270
  %t272 = add i64 0, 4
  %t273 = and i64 %t272, 31
  %t274 = icmp ne i64 %t273, 0
  %t275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t276 = load i8, ptr %t275
  %t277 = zext i8 %t276 to i64
  %t278 = trunc i64 %t277 to i8
  %t279 = lshr i64 %t277, %t273
  %t280 = trunc i64 %t279 to i8
  %t281 = sub i64 %t273, 1
  %t282 = and i64 %t281, 63
  %t283 = lshr i64 %t277, %t282
  %t284 = and i64 %t283, 1
  %t285 = icmp ne i64 %t284, 0
  %t286 = icmp slt i8 %t278, 0
  %t287 = icmp eq i64 %t273, 1
  %t288 = and i1 %t287, %t286
  %t289 = icmp eq i8 %t280, 0
  %t290 = icmp slt i8 %t280, 0
  %t291 = call i8 @llvm.ctpop.i8(i8 %t280)
  %t292 = and i8 %t291, 1
  %t293 = icmp eq i8 %t292, 0
  %t294 = load i64, ptr %t2
  %t295 = load i64, ptr %t2
  %t296 = and i64 %t295, -2246
  %t297 = select i1 %t289, i64 64, i64 0
  %t298 = select i1 %t290, i64 128, i64 0
  %t299 = select i1 %t288, i64 2048, i64 0
  %t300 = select i1 %t293, i64 4, i64 0
  %t301 = or i64 %t297, %t298
  %t302 = or i64 %t301, %t299
  %t303 = or i64 %t302, %t300
  %t304 = select i1 %t285, i64 1, i64 0
  %t305 = or i64 %t303, %t304
  %t306 = or i64 %t305, %t296
  store i64 %t306, ptr %t2
  %t307 = load i64, ptr %t2
  %t308 = select i1 %t274, i64 %t307, i64 %t294
  store i64 %t308, ptr %t2
  %t309 = zext i8 %t280 to i64
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t311 = load i64, ptr %t310
  %t312 = and i64 %t309, 255
  %t313 = and i64 %t311, 18446744073709551360
  %t314 = or i64 %t312, %t313
  store i64 %t314, ptr %t310
  %t315 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t316 = load i32, ptr %t315
  %t317 = zext i32 %t316 to i64
  %t318 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t319 = and i64 %t317, 4294967295
  store i64 %t319, ptr %t318
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t321 = load i32, ptr %t320
  %t322 = zext i32 %t321 to i64
  %t323 = add i64 0, 15
  %t324 = trunc i64 %t322 to i32
  %t325 = trunc i64 %t323 to i32
  %t326 = and i32 %t324, %t325
  %t327 = icmp eq i32 %t326, 0
  %t328 = icmp slt i32 %t326, 0
  %t329 = icmp eq i1 true, false
  %t330 = icmp eq i1 true, false
  %t331 = trunc i32 %t326 to i8
  %t332 = call i8 @llvm.ctpop.i8(i8 %t331)
  %t333 = and i8 %t332, 1
  %t334 = icmp eq i8 %t333, 0
  %t335 = load i64, ptr %t2
  %t336 = and i64 %t335, -2246
  %t337 = select i1 %t327, i64 64, i64 0
  %t338 = select i1 %t328, i64 128, i64 0
  %t339 = select i1 %t330, i64 2048, i64 0
  %t340 = select i1 %t334, i64 4, i64 0
  %t341 = or i64 %t337, %t338
  %t342 = or i64 %t341, %t339
  %t343 = or i64 %t342, %t340
  %t344 = select i1 %t329, i64 1, i64 0
  %t345 = or i64 %t343, %t344
  %t346 = or i64 %t345, %t336
  store i64 %t346, ptr %t2
  %t347 = zext i32 %t326 to i64
  %t348 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t349 = and i64 %t347, 4294967295
  store i64 %t349, ptr %t348
  %t350 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t351 = load i64, ptr %t350
  %t352 = add i64 %t351, 48
  %t353 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t354 = and i64 %t352, 4294967295
  store i64 %t354, ptr %t353
  %t355 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t356 = load i64, ptr %t355
  %t357 = add i64 %t356, 87
  %t358 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t359 = and i64 %t357, 4294967295
  store i64 %t359, ptr %t358
  %t360 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t361 = load i8, ptr %t360
  %t362 = zext i8 %t361 to i64
  %t363 = add i64 0, 9
  %t364 = trunc i64 %t362 to i8
  %t365 = trunc i64 %t363 to i8
  %t366 = sub i8 %t364, %t365
  %t367 = icmp ult i8 %t364, %t365
  %t368 = icmp eq i8 %t366, 0
  %t369 = icmp slt i8 %t366, 0
  %t370 = xor i8 %t364, %t365
  %t371 = xor i8 %t364, %t366
  %t372 = and i8 %t370, %t371
  %t373 = icmp slt i8 %t372, 0
  %t374 = call i8 @llvm.ctpop.i8(i8 %t366)
  %t375 = and i8 %t374, 1
  %t376 = icmp eq i8 %t375, 0
  %t377 = load i64, ptr %t2
  %t378 = and i64 %t377, -2246
  %t379 = select i1 %t368, i64 64, i64 0
  %t380 = select i1 %t369, i64 128, i64 0
  %t381 = select i1 %t373, i64 2048, i64 0
  %t382 = select i1 %t376, i64 4, i64 0
  %t383 = or i64 %t379, %t380
  %t384 = or i64 %t383, %t381
  %t385 = or i64 %t384, %t382
  %t386 = select i1 %t367, i64 1, i64 0
  %t387 = or i64 %t385, %t386
  %t388 = or i64 %t387, %t378
  store i64 %t388, ptr %t2
  %t389 = load i64, ptr %t2
  %t390 = and i64 %t389, 64
  %t391 = icmp ne i64 %t390, 0
  %t392 = load i64, ptr %t2
  %t393 = and i64 %t392, 1
  %t394 = icmp ne i64 %t393, 0
  %t395 = or i1 %t394, %t391
  %t396 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t397 = load i64, ptr %t396
  %t398 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t399 = load i32, ptr %t398
  %t400 = zext i32 %t399 to i64
  %t401 = and i64 %t397, 4294967295
  %t402 = and i64 %t400, 4294967295
  %t403 = select i1 %t395, i64 %t402, i64 %t401
  %t404 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t405 = and i64 %t403, 4294967295
  store i64 %t405, ptr %t404
  %t406 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t407 = load i32, ptr %t406
  %t408 = zext i32 %t407 to i64
  %t409 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t410 = and i64 %t408, 4294967295
  store i64 %t410, ptr %t409
  %t411 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t412 = load i8, ptr %t411
  %t413 = zext i8 %t412 to i64
  %t414 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t415 = load i64, ptr %t414
  %t416 = add i64 %t415, 4206944
  %t417 = add i64 0, 1
  %t418 = call ptr @x64_store_addr(ptr %st, i64 %t416, i64 %t417)
  call void @__x64_perm_write(i64 %t416, i64 %t417)
  %t419 = trunc i64 %t413 to i8
  store volatile i8 %t419, ptr %t418, align 1
  %t420 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t421 = load i64, ptr %t420
  %t422 = add i64 %t421, 48
  %t423 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t424 = and i64 %t422, 4294967295
  store i64 %t424, ptr %t423
  %t425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t426 = load i64, ptr %t425
  %t427 = add i64 %t426, 87
  %t428 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t429 = and i64 %t427, 4294967295
  store i64 %t429, ptr %t428
  %t430 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t431 = load i8, ptr %t430
  %t432 = zext i8 %t431 to i64
  %t433 = add i64 0, 9
  %t434 = trunc i64 %t432 to i8
  %t435 = trunc i64 %t433 to i8
  %t436 = sub i8 %t434, %t435
  %t437 = icmp ult i8 %t434, %t435
  %t438 = icmp eq i8 %t436, 0
  %t439 = icmp slt i8 %t436, 0
  %t440 = xor i8 %t434, %t435
  %t441 = xor i8 %t434, %t436
  %t442 = and i8 %t440, %t441
  %t443 = icmp slt i8 %t442, 0
  %t444 = call i8 @llvm.ctpop.i8(i8 %t436)
  %t445 = and i8 %t444, 1
  %t446 = icmp eq i8 %t445, 0
  %t447 = load i64, ptr %t2
  %t448 = and i64 %t447, -2246
  %t449 = select i1 %t438, i64 64, i64 0
  %t450 = select i1 %t439, i64 128, i64 0
  %t451 = select i1 %t443, i64 2048, i64 0
  %t452 = select i1 %t446, i64 4, i64 0
  %t453 = or i64 %t449, %t450
  %t454 = or i64 %t453, %t451
  %t455 = or i64 %t454, %t452
  %t456 = select i1 %t437, i64 1, i64 0
  %t457 = or i64 %t455, %t456
  %t458 = or i64 %t457, %t448
  store i64 %t458, ptr %t2
  %t459 = load i64, ptr %t2
  %t460 = and i64 %t459, 64
  %t461 = icmp ne i64 %t460, 0
  %t462 = load i64, ptr %t2
  %t463 = and i64 %t462, 1
  %t464 = icmp ne i64 %t463, 0
  %t465 = or i1 %t464, %t461
  %t466 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t467 = load i64, ptr %t466
  %t468 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t469 = load i32, ptr %t468
  %t470 = zext i32 %t469 to i64
  %t471 = and i64 %t467, 4294967295
  %t472 = and i64 %t470, 4294967295
  %t473 = select i1 %t465, i64 %t472, i64 %t471
  %t474 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t475 = and i64 %t473, 4294967295
  store i64 %t475, ptr %t474
  %t476 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t477 = load i64, ptr %t476
  %t478 = add i64 %t477, 1
  %t479 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t480 = and i64 %t478, 4294967295
  store i64 %t480, ptr %t479
  %t481 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t482 = load i8, ptr %t481
  %t483 = zext i8 %t482 to i64
  %t484 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t485 = load i64, ptr %t484
  %t486 = add i64 %t485, 4206944
  %t487 = add i64 0, 1
  %t488 = call ptr @x64_store_addr(ptr %st, i64 %t486, i64 %t487)
  call void @__x64_perm_write(i64 %t486, i64 %t487)
  %t489 = trunc i64 %t483 to i8
  store volatile i8 %t489, ptr %t488, align 1
  %t490 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t491 = load i64, ptr %t490
  %t492 = add i64 %t491, 2
  %t493 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t494 = and i64 %t492, 4294967295
  store i64 %t494, ptr %t493
  %t495 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t496 = load i8, ptr %t495
  %t497 = zext i8 %t496 to i64
  %t498 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t499 = and i64 %t497, 4294967295
  store i64 %t499, ptr %t498
  %t500 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t501 = load i64, ptr %t500
  %t502 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t503 = load i64, ptr %t502
  %t504 = add i64 %t501, %t503
  %t505 = icmp ult i64 %t504, %t501
  %t506 = icmp eq i64 %t504, 0
  %t507 = icmp slt i64 %t504, 0
  %t508 = xor i64 %t501, %t504
  %t509 = xor i64 %t503, %t504
  %t510 = and i64 %t508, %t509
  %t511 = icmp slt i64 %t510, 0
  %t512 = trunc i64 %t504 to i8
  %t513 = call i8 @llvm.ctpop.i8(i8 %t512)
  %t514 = and i8 %t513, 1
  %t515 = icmp eq i8 %t514, 0
  %t516 = load i64, ptr %t2
  %t517 = and i64 %t516, -2246
  %t518 = select i1 %t506, i64 64, i64 0
  %t519 = select i1 %t507, i64 128, i64 0
  %t520 = select i1 %t511, i64 2048, i64 0
  %t521 = select i1 %t515, i64 4, i64 0
  %t522 = or i64 %t518, %t519
  %t523 = or i64 %t522, %t520
  %t524 = or i64 %t523, %t521
  %t525 = select i1 %t505, i64 1, i64 0
  %t526 = or i64 %t524, %t525
  %t527 = or i64 %t526, %t517
  store i64 %t527, ptr %t2
  %t528 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  store i64 %t504, ptr %t528
  %t529 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t530 = load i64, ptr %t529
  %t531 = add i64 0, 1
  %t532 = add i64 %t530, %t531
  %t533 = icmp ult i64 %t532, %t530
  %t534 = icmp eq i64 %t532, 0
  %t535 = icmp slt i64 %t532, 0
  %t536 = xor i64 %t530, %t532
  %t537 = xor i64 %t531, %t532
  %t538 = and i64 %t536, %t537
  %t539 = icmp slt i64 %t538, 0
  %t540 = trunc i64 %t532 to i8
  %t541 = call i8 @llvm.ctpop.i8(i8 %t540)
  %t542 = and i8 %t541, 1
  %t543 = icmp eq i8 %t542, 0
  %t544 = load i64, ptr %t2
  %t545 = and i64 %t544, -2246
  %t546 = select i1 %t534, i64 64, i64 0
  %t547 = select i1 %t535, i64 128, i64 0
  %t548 = select i1 %t539, i64 2048, i64 0
  %t549 = select i1 %t543, i64 4, i64 0
  %t550 = or i64 %t546, %t547
  %t551 = or i64 %t550, %t548
  %t552 = or i64 %t551, %t549
  %t553 = select i1 %t533, i64 1, i64 0
  %t554 = or i64 %t552, %t553
  %t555 = or i64 %t554, %t545
  store i64 %t555, ptr %t2
  %t556 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t532, ptr %t556
  %t557 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t558 = load i64, ptr %t557
  %t559 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t560 = load i64, ptr %t559
  %t561 = sub i64 %t558, %t560
  %t562 = icmp ult i64 %t558, %t560
  %t563 = icmp eq i64 %t561, 0
  %t564 = icmp slt i64 %t561, 0
  %t565 = xor i64 %t558, %t560
  %t566 = xor i64 %t558, %t561
  %t567 = and i64 %t565, %t566
  %t568 = icmp slt i64 %t567, 0
  %t569 = trunc i64 %t561 to i8
  %t570 = call i8 @llvm.ctpop.i8(i8 %t569)
  %t571 = and i8 %t570, 1
  %t572 = icmp eq i8 %t571, 0
  %t573 = load i64, ptr %t2
  %t574 = and i64 %t573, -2246
  %t575 = select i1 %t563, i64 64, i64 0
  %t576 = select i1 %t564, i64 128, i64 0
  %t577 = select i1 %t568, i64 2048, i64 0
  %t578 = select i1 %t572, i64 4, i64 0
  %t579 = or i64 %t575, %t576
  %t580 = or i64 %t579, %t577
  %t581 = or i64 %t580, %t578
  %t582 = select i1 %t562, i64 1, i64 0
  %t583 = or i64 %t581, %t582
  %t584 = or i64 %t583, %t574
  store i64 %t584, ptr %t2
  %t585 = load i64, ptr %t2
  %t586 = and i64 %t585, 64
  %t587 = icmp ne i64 %t586, 0
  %t588 = xor i1 %t587, true
  br i1 %t588, label %L4198486, label %L4198572
L4198572:
  store i64 4198572, ptr %t1
  %t589 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t590 = load i64, ptr %t589
  %t591 = add i64 0, 4206928
  %t592 = add i64 0, 8
  %t593 = call ptr @x64_store_addr(ptr %st, i64 %t591, i64 %t592)
  call void @__x64_perm_write(i64 %t591, i64 %t592)
  store volatile i64 %t590, ptr %t593, align 1
  %t594 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t595 = load i32, ptr %t594
  %t596 = zext i32 %t595 to i64
  %t597 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t598 = and i64 %t596, 4294967295
  store i64 %t598, ptr %t597
  %t599 = add i64 0, 10
  %t600 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t601 = load i64, ptr %t600
  %t602 = add i64 %t601, 4206944
  %t603 = add i64 0, 1
  %t604 = call ptr @x64_store_addr(ptr %st, i64 %t602, i64 %t603)
  call void @__x64_perm_write(i64 %t602, i64 %t603)
  %t605 = trunc i64 %t599 to i8
  store volatile i8 %t605, ptr %t604, align 1
  %t606 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t607 = load i32, ptr %t606
  %t608 = zext i32 %t607 to i64
  %t609 = add i64 0, 3
  %t610 = trunc i64 %t608 to i32
  %t611 = trunc i64 %t609 to i32
  %t612 = add i32 %t610, %t611
  %t613 = icmp ult i32 %t612, %t610
  %t614 = icmp eq i32 %t612, 0
  %t615 = icmp slt i32 %t612, 0
  %t616 = xor i32 %t610, %t612
  %t617 = xor i32 %t611, %t612
  %t618 = and i32 %t616, %t617
  %t619 = icmp slt i32 %t618, 0
  %t620 = trunc i32 %t612 to i8
  %t621 = call i8 @llvm.ctpop.i8(i8 %t620)
  %t622 = and i8 %t621, 1
  %t623 = icmp eq i8 %t622, 0
  %t624 = load i64, ptr %t2
  %t625 = and i64 %t624, -2246
  %t626 = select i1 %t614, i64 64, i64 0
  %t627 = select i1 %t615, i64 128, i64 0
  %t628 = select i1 %t619, i64 2048, i64 0
  %t629 = select i1 %t623, i64 4, i64 0
  %t630 = or i64 %t626, %t627
  %t631 = or i64 %t630, %t628
  %t632 = or i64 %t631, %t629
  %t633 = select i1 %t613, i64 1, i64 0
  %t634 = or i64 %t632, %t633
  %t635 = or i64 %t634, %t625
  store i64 %t635, ptr %t2
  %t636 = zext i32 %t612 to i64
  %t637 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t638 = and i64 %t636, 4294967295
  store i64 %t638, ptr %t637
  %t639 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t640 = load i32, ptr %t639
  %t641 = zext i32 %t640 to i64
  %t642 = add i64 0, 4206936
  %t643 = add i64 0, 4
  %t644 = call ptr @x64_store_addr(ptr %st, i64 %t642, i64 %t643)
  call void @__x64_perm_write(i64 %t642, i64 %t643)
  %t645 = trunc i64 %t641 to i32
  store volatile i32 %t645, ptr %t644, align 1
  %t646 = add i64 0, 1
  %t647 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t648 = and i64 %t646, 4294967295
  store i64 %t648, ptr %t647
  %t649 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t650 = load i32, ptr %t649
  %t651 = zext i32 %t650 to i64
  %t652 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t653 = and i64 %t651, 4294967295
  store i64 %t653, ptr %t652
  %t654 = add i64 0, 4206944
  %t655 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t656 = and i64 %t654, 4294967295
  store i64 %t656, ptr %t655
  %t657 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t658 = load i64, ptr %t657
  %t659 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t658, ptr %t659
  %t660 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t661 = load i64, ptr %t660
  %t662 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t663 = load i64, ptr %t662
  %t664 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t665 = load i64, ptr %t664
  %t666 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t667 = load i64, ptr %t666
  %t668 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t669 = load i64, ptr %t668
  %t670 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t671 = load i64, ptr %t670
  %t672 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t673 = load i64, ptr %t672
  %t674 = call i64 @__x64_syscall(ptr %st, i64 %t661, i64 %t663, i64 %t665, i64 %t667, i64 %t669, i64 %t671, i64 %t673)
  %t675 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t674, ptr %t675
  %t676 = add i64 0, 0
  %t677 = add i64 0, 4206936
  %t678 = add i64 0, 4
  %t679 = call ptr @x64_store_addr(ptr %st, i64 %t677, i64 %t678)
  call void @__x64_perm_write(i64 %t677, i64 %t678)
  %t680 = trunc i64 %t676 to i32
  store volatile i32 %t680, ptr %t679, align 1
  %t681 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t682 = load i64, ptr %t681
  %t683 = icmp eq i64 %t682, 0
  br i1 %t683, label %x64flat684, label %x64frame684
x64flat684:
  ret void
x64frame684:
  %t685 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t686 = load i64, ptr %t685
  %t687 = call ptr @x64_addr(i64 %t686, i64 8)
  call void @__x64_perm_read(i64 %t686, i64 8)
  %t688 = load volatile i64, ptr %t687, align 1
  %t689 = icmp eq i64 %t688, %t682
  %t690 = icmp eq i64 %t682, -1
  %t691 = or i1 %t689, %t690
  br i1 %t691, label %x64ok692, label %x64bad692
x64bad692:
  call void @__x64_trap(i64 4198624, i64 8)
  unreachable
x64ok692:
  %t693 = add i64 %t686, 8
  %t694 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t693, ptr %t694
  %t695 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t688, ptr %t695
  ret void
}
define internal void @x64_00000000004010e1__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198625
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
  call void @__x64_trap(i64 4198625, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198625, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198625 [
  ]
L4198625:
  store i64 4198625, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t22 = load i64, ptr %t21
  %t23 = add i64 0, 8
  %t24 = sub i64 %t22, %t23
  %t25 = icmp ult i64 %t22, %t23
  %t26 = icmp eq i64 %t24, 0
  %t27 = icmp slt i64 %t24, 0
  %t28 = xor i64 %t22, %t23
  %t29 = xor i64 %t22, %t24
  %t30 = and i64 %t28, %t29
  %t31 = icmp slt i64 %t30, 0
  %t32 = trunc i64 %t24 to i8
  %t33 = call i8 @llvm.ctpop.i8(i8 %t32)
  %t34 = and i8 %t33, 1
  %t35 = icmp eq i8 %t34, 0
  %t36 = load i64, ptr %t2
  %t37 = and i64 %t36, -2246
  %t38 = select i1 %t26, i64 64, i64 0
  %t39 = select i1 %t27, i64 128, i64 0
  %t40 = select i1 %t31, i64 2048, i64 0
  %t41 = select i1 %t35, i64 4, i64 0
  %t42 = or i64 %t38, %t39
  %t43 = or i64 %t42, %t40
  %t44 = or i64 %t43, %t41
  %t45 = select i1 %t25, i64 1, i64 0
  %t46 = or i64 %t44, %t45
  %t47 = or i64 %t46, %t37
  store i64 %t47, ptr %t2
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t24, ptr %t48
  %t49 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t50 = load i64, ptr %t49
  %t51 = add i64 0, 18446744073709551600
  %t52 = and i64 %t50, %t51
  %t53 = icmp eq i64 %t52, 0
  %t54 = icmp slt i64 %t52, 0
  %t55 = icmp eq i1 true, false
  %t56 = icmp eq i1 true, false
  %t57 = trunc i64 %t52 to i8
  %t58 = call i8 @llvm.ctpop.i8(i8 %t57)
  %t59 = and i8 %t58, 1
  %t60 = icmp eq i8 %t59, 0
  %t61 = load i64, ptr %t2
  %t62 = and i64 %t61, -2246
  %t63 = select i1 %t53, i64 64, i64 0
  %t64 = select i1 %t54, i64 128, i64 0
  %t65 = select i1 %t56, i64 2048, i64 0
  %t66 = select i1 %t60, i64 4, i64 0
  %t67 = or i64 %t63, %t64
  %t68 = or i64 %t67, %t65
  %t69 = or i64 %t68, %t66
  %t70 = select i1 %t55, i64 1, i64 0
  %t71 = or i64 %t69, %t70
  %t72 = or i64 %t71, %t62
  store i64 %t72, ptr %t2
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t52, ptr %t73
  %t74 = add i64 0, 4206880
  %t75 = and i64 %t74, 15
  %t76 = icmp ne i64 %t75, 0
  br i1 %t76, label %x64trap77, label %x64cont77
x64trap77:
  call void @__x64_trap(i64 4198633, i64 6)
  unreachable
x64cont77:
  %t78 = call ptr @x64_addr(i64 %t74, i64 16)
  call void @__x64_perm_read(i64 %t74, i64 16)
  %t79 = load volatile i128, ptr %t78, align 1
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t79, ptr %t80, align 8
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t82 = load i128, ptr %t81, align 8
  %t83 = bitcast i128 %t82 to <2 x double>
  %t84 = extractelement <2 x double> %t83, i32 0
  %t85 = extractelement <2 x double> %t83, i32 1
  %t86 = fptosi double %t84 to i64
  %t87 = fcmp oge double %t84, -9223372036854775808.0
  %t88 = fcmp olt double %t84, 9223372036854775808.0
  %t89 = and i1 %t87, %t88
  %t90 = icmp sge i64 %t86, -2147483648
  %t91 = icmp slt i64 %t86, 2147483648
  %t92 = and i1 %t90, %t91
  %t93 = and i1 %t89, %t92
  %t94 = trunc i64 %t86 to i32
  %t95 = select i1 %t93, i32 %t94, i32 -2147483648
  %t96 = fptosi double %t85 to i64
  %t97 = fcmp oge double %t85, -9223372036854775808.0
  %t98 = fcmp olt double %t85, 9223372036854775808.0
  %t99 = and i1 %t97, %t98
  %t100 = icmp sge i64 %t96, -2147483648
  %t101 = icmp slt i64 %t96, 2147483648
  %t102 = and i1 %t100, %t101
  %t103 = and i1 %t99, %t102
  %t104 = trunc i64 %t96 to i32
  %t105 = select i1 %t103, i32 %t104, i32 -2147483648
  %t106 = insertelement <2 x i32> zeroinitializer, i32 %t95, i32 0
  %t107 = insertelement <2 x i32> %t106, i32 %t105, i32 1
  %t108 = shufflevector <2 x i32> %t107, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t109 = bitcast <4 x i32> %t108 to i128
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t109, ptr %t110, align 8
  %t111 = add i64 0, 4202496
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t113 = and i64 %t111, 4294967295
  store i64 %t113, ptr %t112
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t115 = load i64, ptr %t114
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t117 = load i64, ptr %t116
  %t118 = sub i64 %t117, 8
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t118, ptr %t119
  %t120 = add i64 0, 8
  %t121 = call ptr @x64_store_addr(ptr %st, i64 %t118, i64 %t120)
  call void @__x64_perm_write(i64 %t118, i64 %t120)
  %t122 = add i64 0, 4198655
  store volatile i64 %t122, ptr %t121, align 1
  %t123 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t122, ptr %t123
  %t124 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t124
  call void @x64_0000000000401000_rec(ptr %st)
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t115, ptr %t125
  %t126 = add i64 0, 4202688
  %t127 = and i64 %t126, 15
  %t128 = icmp ne i64 %t127, 0
  br i1 %t128, label %x64trap129, label %x64cont129
x64trap129:
  call void @__x64_trap(i64 4198655, i64 6)
  unreachable
x64cont129:
  %t130 = call ptr @x64_addr(i64 %t126, i64 16)
  call void @__x64_perm_read(i64 %t126, i64 16)
  %t131 = load volatile i128, ptr %t130, align 1
  %t132 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t131, ptr %t132, align 8
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t134 = load i128, ptr %t133, align 8
  %t135 = bitcast i128 %t134 to <2 x double>
  %t136 = extractelement <2 x double> %t135, i32 0
  %t137 = extractelement <2 x double> %t135, i32 1
  %t138 = fptosi double %t136 to i64
  %t139 = fcmp oge double %t136, -9223372036854775808.0
  %t140 = fcmp olt double %t136, 9223372036854775808.0
  %t141 = and i1 %t139, %t140
  %t142 = icmp sge i64 %t138, -2147483648
  %t143 = icmp slt i64 %t138, 2147483648
  %t144 = and i1 %t142, %t143
  %t145 = and i1 %t141, %t144
  %t146 = trunc i64 %t138 to i32
  %t147 = select i1 %t145, i32 %t146, i32 -2147483648
  %t148 = fptosi double %t137 to i64
  %t149 = fcmp oge double %t137, -9223372036854775808.0
  %t150 = fcmp olt double %t137, 9223372036854775808.0
  %t151 = and i1 %t149, %t150
  %t152 = icmp sge i64 %t148, -2147483648
  %t153 = icmp slt i64 %t148, 2147483648
  %t154 = and i1 %t152, %t153
  %t155 = and i1 %t151, %t154
  %t156 = trunc i64 %t148 to i32
  %t157 = select i1 %t155, i32 %t156, i32 -2147483648
  %t158 = insertelement <2 x i32> zeroinitializer, i32 %t147, i32 0
  %t159 = insertelement <2 x i32> %t158, i32 %t157, i32 1
  %t160 = shufflevector <2 x i32> %t159, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t161 = bitcast <4 x i32> %t160 to i128
  %t162 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t161, ptr %t162, align 8
  %t163 = add i64 0, 4202509
  %t164 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t165 = and i64 %t163, 4294967295
  store i64 %t165, ptr %t164
  %t166 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t167 = load i64, ptr %t166
  %t168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t169 = load i64, ptr %t168
  %t170 = sub i64 %t169, 8
  %t171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t170, ptr %t171
  %t172 = add i64 0, 8
  %t173 = call ptr @x64_store_addr(ptr %st, i64 %t170, i64 %t172)
  call void @__x64_perm_write(i64 %t170, i64 %t172)
  %t174 = add i64 0, 4198677
  store volatile i64 %t174, ptr %t173, align 1
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t174, ptr %t175
  %t176 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t176
  call void @x64_0000000000401000_rec(ptr %st)
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t167, ptr %t177
  %t178 = add i64 0, 4202704
  %t179 = and i64 %t178, 15
  %t180 = icmp ne i64 %t179, 0
  br i1 %t180, label %x64trap181, label %x64cont181
x64trap181:
  call void @__x64_trap(i64 4198677, i64 6)
  unreachable
x64cont181:
  %t182 = call ptr @x64_addr(i64 %t178, i64 16)
  call void @__x64_perm_read(i64 %t178, i64 16)
  %t183 = load volatile i128, ptr %t182, align 1
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t183, ptr %t184, align 8
  %t185 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t186 = load i128, ptr %t185, align 8
  %t187 = bitcast i128 %t186 to <2 x double>
  %t188 = extractelement <2 x double> %t187, i32 0
  %t189 = extractelement <2 x double> %t187, i32 1
  %t190 = fptosi double %t188 to i64
  %t191 = fcmp oge double %t188, -9223372036854775808.0
  %t192 = fcmp olt double %t188, 9223372036854775808.0
  %t193 = and i1 %t191, %t192
  %t194 = icmp sge i64 %t190, -2147483648
  %t195 = icmp slt i64 %t190, 2147483648
  %t196 = and i1 %t194, %t195
  %t197 = and i1 %t193, %t196
  %t198 = trunc i64 %t190 to i32
  %t199 = select i1 %t197, i32 %t198, i32 -2147483648
  %t200 = fptosi double %t189 to i64
  %t201 = fcmp oge double %t189, -9223372036854775808.0
  %t202 = fcmp olt double %t189, 9223372036854775808.0
  %t203 = and i1 %t201, %t202
  %t204 = icmp sge i64 %t200, -2147483648
  %t205 = icmp slt i64 %t200, 2147483648
  %t206 = and i1 %t204, %t205
  %t207 = and i1 %t203, %t206
  %t208 = trunc i64 %t200 to i32
  %t209 = select i1 %t207, i32 %t208, i32 -2147483648
  %t210 = insertelement <2 x i32> zeroinitializer, i32 %t199, i32 0
  %t211 = insertelement <2 x i32> %t210, i32 %t209, i32 1
  %t212 = shufflevector <2 x i32> %t211, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t213 = bitcast <4 x i32> %t212 to i128
  %t214 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t213, ptr %t214, align 8
  %t215 = add i64 0, 4202522
  %t216 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t217 = and i64 %t215, 4294967295
  store i64 %t217, ptr %t216
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t219 = load i64, ptr %t218
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t221 = load i64, ptr %t220
  %t222 = sub i64 %t221, 8
  %t223 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t222, ptr %t223
  %t224 = add i64 0, 8
  %t225 = call ptr @x64_store_addr(ptr %st, i64 %t222, i64 %t224)
  call void @__x64_perm_write(i64 %t222, i64 %t224)
  %t226 = add i64 0, 4198699
  store volatile i64 %t226, ptr %t225, align 1
  %t227 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t226, ptr %t227
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t228
  call void @x64_0000000000401000_rec(ptr %st)
  %t229 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t219, ptr %t229
  %t230 = add i64 0, 4202720
  %t231 = and i64 %t230, 15
  %t232 = icmp ne i64 %t231, 0
  br i1 %t232, label %x64trap233, label %x64cont233
x64trap233:
  call void @__x64_trap(i64 4198699, i64 6)
  unreachable
x64cont233:
  %t234 = call ptr @x64_addr(i64 %t230, i64 16)
  call void @__x64_perm_read(i64 %t230, i64 16)
  %t235 = load volatile i128, ptr %t234, align 1
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t235, ptr %t236, align 8
  %t237 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t238 = load i128, ptr %t237, align 8
  %t239 = bitcast i128 %t238 to <2 x double>
  %t240 = extractelement <2 x double> %t239, i32 0
  %t241 = extractelement <2 x double> %t239, i32 1
  %t242 = fptosi double %t240 to i64
  %t243 = fcmp oge double %t240, -9223372036854775808.0
  %t244 = fcmp olt double %t240, 9223372036854775808.0
  %t245 = and i1 %t243, %t244
  %t246 = icmp sge i64 %t242, -2147483648
  %t247 = icmp slt i64 %t242, 2147483648
  %t248 = and i1 %t246, %t247
  %t249 = and i1 %t245, %t248
  %t250 = trunc i64 %t242 to i32
  %t251 = select i1 %t249, i32 %t250, i32 -2147483648
  %t252 = fptosi double %t241 to i64
  %t253 = fcmp oge double %t241, -9223372036854775808.0
  %t254 = fcmp olt double %t241, 9223372036854775808.0
  %t255 = and i1 %t253, %t254
  %t256 = icmp sge i64 %t252, -2147483648
  %t257 = icmp slt i64 %t252, 2147483648
  %t258 = and i1 %t256, %t257
  %t259 = and i1 %t255, %t258
  %t260 = trunc i64 %t252 to i32
  %t261 = select i1 %t259, i32 %t260, i32 -2147483648
  %t262 = insertelement <2 x i32> zeroinitializer, i32 %t251, i32 0
  %t263 = insertelement <2 x i32> %t262, i32 %t261, i32 1
  %t264 = shufflevector <2 x i32> %t263, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t265 = bitcast <4 x i32> %t264 to i128
  %t266 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t265, ptr %t266, align 8
  %t267 = add i64 0, 4202536
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t269 = and i64 %t267, 4294967295
  store i64 %t269, ptr %t268
  %t270 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t271 = load i64, ptr %t270
  %t272 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t273 = load i64, ptr %t272
  %t274 = sub i64 %t273, 8
  %t275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t274, ptr %t275
  %t276 = add i64 0, 8
  %t277 = call ptr @x64_store_addr(ptr %st, i64 %t274, i64 %t276)
  call void @__x64_perm_write(i64 %t274, i64 %t276)
  %t278 = add i64 0, 4198721
  store volatile i64 %t278, ptr %t277, align 1
  %t279 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t278, ptr %t279
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t280
  call void @x64_0000000000401000_rec(ptr %st)
  %t281 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t271, ptr %t281
  %t282 = add i64 0, 4202736
  %t283 = and i64 %t282, 15
  %t284 = icmp ne i64 %t283, 0
  br i1 %t284, label %x64trap285, label %x64cont285
x64trap285:
  call void @__x64_trap(i64 4198721, i64 6)
  unreachable
x64cont285:
  %t286 = call ptr @x64_addr(i64 %t282, i64 16)
  call void @__x64_perm_read(i64 %t282, i64 16)
  %t287 = load volatile i128, ptr %t286, align 1
  %t288 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t287, ptr %t288, align 8
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t290 = load i128, ptr %t289, align 8
  %t291 = bitcast i128 %t290 to <2 x double>
  %t292 = extractelement <2 x double> %t291, i32 0
  %t293 = extractelement <2 x double> %t291, i32 1
  %t294 = fptosi double %t292 to i64
  %t295 = fcmp oge double %t292, -9223372036854775808.0
  %t296 = fcmp olt double %t292, 9223372036854775808.0
  %t297 = and i1 %t295, %t296
  %t298 = icmp sge i64 %t294, -2147483648
  %t299 = icmp slt i64 %t294, 2147483648
  %t300 = and i1 %t298, %t299
  %t301 = and i1 %t297, %t300
  %t302 = trunc i64 %t294 to i32
  %t303 = select i1 %t301, i32 %t302, i32 -2147483648
  %t304 = fptosi double %t293 to i64
  %t305 = fcmp oge double %t293, -9223372036854775808.0
  %t306 = fcmp olt double %t293, 9223372036854775808.0
  %t307 = and i1 %t305, %t306
  %t308 = icmp sge i64 %t304, -2147483648
  %t309 = icmp slt i64 %t304, 2147483648
  %t310 = and i1 %t308, %t309
  %t311 = and i1 %t307, %t310
  %t312 = trunc i64 %t304 to i32
  %t313 = select i1 %t311, i32 %t312, i32 -2147483648
  %t314 = insertelement <2 x i32> zeroinitializer, i32 %t303, i32 0
  %t315 = insertelement <2 x i32> %t314, i32 %t313, i32 1
  %t316 = shufflevector <2 x i32> %t315, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t317 = bitcast <4 x i32> %t316 to i128
  %t318 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t317, ptr %t318, align 8
  %t319 = add i64 0, 4202550
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t321 = and i64 %t319, 4294967295
  store i64 %t321, ptr %t320
  %t322 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t323 = load i64, ptr %t322
  %t324 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t325 = load i64, ptr %t324
  %t326 = sub i64 %t325, 8
  %t327 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t326, ptr %t327
  %t328 = add i64 0, 8
  %t329 = call ptr @x64_store_addr(ptr %st, i64 %t326, i64 %t328)
  call void @__x64_perm_write(i64 %t326, i64 %t328)
  %t330 = add i64 0, 4198743
  store volatile i64 %t330, ptr %t329, align 1
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t330, ptr %t331
  %t332 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t332
  call void @x64_0000000000401000_rec(ptr %st)
  %t333 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t323, ptr %t333
  %t334 = add i64 0, 4206880
  %t335 = and i64 %t334, 15
  %t336 = icmp ne i64 %t335, 0
  br i1 %t336, label %x64trap337, label %x64cont337
x64trap337:
  call void @__x64_trap(i64 4198743, i64 6)
  unreachable
x64cont337:
  %t338 = call ptr @x64_addr(i64 %t334, i64 16)
  call void @__x64_perm_read(i64 %t334, i64 16)
  %t339 = load volatile i128, ptr %t338, align 1
  %t340 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t339, ptr %t340, align 8
  %t341 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t342 = load i128, ptr %t341, align 8
  %t343 = bitcast i128 %t342 to <2 x double>
  %t344 = extractelement <2 x double> %t343, i32 0
  %t345 = extractelement <2 x double> %t343, i32 1
  %t346 = fptosi double %t344 to i64
  %t347 = sitofp i64 %t346 to double
  %t348 = fsub double %t344, %t347
  %t349 = add i64 %t346, 1
  %t350 = sub i64 %t346, 1
  %t351 = fcmp olt double %t348, 0.0
  %t352 = fcmp ogt double %t348, 0.0
  %t353 = select i1 %t351, i64 %t350, i64 %t346
  %t354 = select i1 %t352, i64 %t349, i64 %t346
  %t355 = fcmp ogt double %t348, 0.5
  %t356 = fcmp olt double %t348, -0.5
  %t357 = or i1 %t355, %t356
  %t358 = fcmp oeq double %t348, 0.5
  %t359 = fcmp oeq double %t348, -0.5
  %t360 = or i1 %t358, %t359
  %t361 = and i64 %t346, 1
  %t362 = icmp ne i64 %t361, 0
  %t363 = and i1 %t360, %t362
  %t364 = or i1 %t357, %t363
  %t365 = select i1 %t351, i64 %t350, i64 %t349
  %t366 = select i1 %t364, i64 %t365, i64 %t346
  %t367 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t368 = load i64, ptr %t367
  %t369 = and i64 %t368, 4294967295
  %t370 = and i64 %t369, 24576
  %t371 = icmp eq i64 %t370, 8192
  %t372 = icmp eq i64 %t370, 16384
  %t373 = icmp eq i64 %t370, 0
  %t374 = select i1 %t371, i64 %t353, i64 %t346
  %t375 = select i1 %t372, i64 %t354, i64 %t374
  %t376 = select i1 %t373, i64 %t366, i64 %t375
  %t377 = fcmp oge double %t344, -9223372036854775808.0
  %t378 = fcmp olt double %t344, 9223372036854775808.0
  %t379 = and i1 %t377, %t378
  %t380 = icmp sge i64 %t376, -2147483648
  %t381 = icmp slt i64 %t376, 2147483648
  %t382 = and i1 %t380, %t381
  %t383 = and i1 %t379, %t382
  %t384 = trunc i64 %t376 to i32
  %t385 = select i1 %t383, i32 %t384, i32 -2147483648
  %t386 = fptosi double %t345 to i64
  %t387 = sitofp i64 %t386 to double
  %t388 = fsub double %t345, %t387
  %t389 = add i64 %t386, 1
  %t390 = sub i64 %t386, 1
  %t391 = fcmp olt double %t388, 0.0
  %t392 = fcmp ogt double %t388, 0.0
  %t393 = select i1 %t391, i64 %t390, i64 %t386
  %t394 = select i1 %t392, i64 %t389, i64 %t386
  %t395 = fcmp ogt double %t388, 0.5
  %t396 = fcmp olt double %t388, -0.5
  %t397 = or i1 %t395, %t396
  %t398 = fcmp oeq double %t388, 0.5
  %t399 = fcmp oeq double %t388, -0.5
  %t400 = or i1 %t398, %t399
  %t401 = and i64 %t386, 1
  %t402 = icmp ne i64 %t401, 0
  %t403 = and i1 %t400, %t402
  %t404 = or i1 %t397, %t403
  %t405 = select i1 %t391, i64 %t390, i64 %t389
  %t406 = select i1 %t404, i64 %t405, i64 %t386
  %t407 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t408 = load i64, ptr %t407
  %t409 = and i64 %t408, 4294967295
  %t410 = and i64 %t409, 24576
  %t411 = icmp eq i64 %t410, 8192
  %t412 = icmp eq i64 %t410, 16384
  %t413 = icmp eq i64 %t410, 0
  %t414 = select i1 %t411, i64 %t393, i64 %t386
  %t415 = select i1 %t412, i64 %t394, i64 %t414
  %t416 = select i1 %t413, i64 %t406, i64 %t415
  %t417 = fcmp oge double %t345, -9223372036854775808.0
  %t418 = fcmp olt double %t345, 9223372036854775808.0
  %t419 = and i1 %t417, %t418
  %t420 = icmp sge i64 %t416, -2147483648
  %t421 = icmp slt i64 %t416, 2147483648
  %t422 = and i1 %t420, %t421
  %t423 = and i1 %t419, %t422
  %t424 = trunc i64 %t416 to i32
  %t425 = select i1 %t423, i32 %t424, i32 -2147483648
  %t426 = insertelement <2 x i32> zeroinitializer, i32 %t385, i32 0
  %t427 = insertelement <2 x i32> %t426, i32 %t425, i32 1
  %t428 = shufflevector <2 x i32> %t427, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t429 = bitcast <4 x i32> %t428 to i128
  %t430 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t429, ptr %t430, align 8
  %t431 = add i64 0, 4202564
  %t432 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t433 = and i64 %t431, 4294967295
  store i64 %t433, ptr %t432
  %t434 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t435 = load i64, ptr %t434
  %t436 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t437 = load i64, ptr %t436
  %t438 = sub i64 %t437, 8
  %t439 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t438, ptr %t439
  %t440 = add i64 0, 8
  %t441 = call ptr @x64_store_addr(ptr %st, i64 %t438, i64 %t440)
  call void @__x64_perm_write(i64 %t438, i64 %t440)
  %t442 = add i64 0, 4198765
  store volatile i64 %t442, ptr %t441, align 1
  %t443 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t442, ptr %t443
  %t444 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t444
  call void @x64_0000000000401000_rec(ptr %st)
  %t445 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t435, ptr %t445
  %t446 = add i64 0, 4202688
  %t447 = and i64 %t446, 15
  %t448 = icmp ne i64 %t447, 0
  br i1 %t448, label %x64trap449, label %x64cont449
x64trap449:
  call void @__x64_trap(i64 4198765, i64 6)
  unreachable
x64cont449:
  %t450 = call ptr @x64_addr(i64 %t446, i64 16)
  call void @__x64_perm_read(i64 %t446, i64 16)
  %t451 = load volatile i128, ptr %t450, align 1
  %t452 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t451, ptr %t452, align 8
  %t453 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t454 = load i128, ptr %t453, align 8
  %t455 = bitcast i128 %t454 to <2 x double>
  %t456 = extractelement <2 x double> %t455, i32 0
  %t457 = extractelement <2 x double> %t455, i32 1
  %t458 = fptosi double %t456 to i64
  %t459 = sitofp i64 %t458 to double
  %t460 = fsub double %t456, %t459
  %t461 = add i64 %t458, 1
  %t462 = sub i64 %t458, 1
  %t463 = fcmp olt double %t460, 0.0
  %t464 = fcmp ogt double %t460, 0.0
  %t465 = select i1 %t463, i64 %t462, i64 %t458
  %t466 = select i1 %t464, i64 %t461, i64 %t458
  %t467 = fcmp ogt double %t460, 0.5
  %t468 = fcmp olt double %t460, -0.5
  %t469 = or i1 %t467, %t468
  %t470 = fcmp oeq double %t460, 0.5
  %t471 = fcmp oeq double %t460, -0.5
  %t472 = or i1 %t470, %t471
  %t473 = and i64 %t458, 1
  %t474 = icmp ne i64 %t473, 0
  %t475 = and i1 %t472, %t474
  %t476 = or i1 %t469, %t475
  %t477 = select i1 %t463, i64 %t462, i64 %t461
  %t478 = select i1 %t476, i64 %t477, i64 %t458
  %t479 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t480 = load i64, ptr %t479
  %t481 = and i64 %t480, 4294967295
  %t482 = and i64 %t481, 24576
  %t483 = icmp eq i64 %t482, 8192
  %t484 = icmp eq i64 %t482, 16384
  %t485 = icmp eq i64 %t482, 0
  %t486 = select i1 %t483, i64 %t465, i64 %t458
  %t487 = select i1 %t484, i64 %t466, i64 %t486
  %t488 = select i1 %t485, i64 %t478, i64 %t487
  %t489 = fcmp oge double %t456, -9223372036854775808.0
  %t490 = fcmp olt double %t456, 9223372036854775808.0
  %t491 = and i1 %t489, %t490
  %t492 = icmp sge i64 %t488, -2147483648
  %t493 = icmp slt i64 %t488, 2147483648
  %t494 = and i1 %t492, %t493
  %t495 = and i1 %t491, %t494
  %t496 = trunc i64 %t488 to i32
  %t497 = select i1 %t495, i32 %t496, i32 -2147483648
  %t498 = fptosi double %t457 to i64
  %t499 = sitofp i64 %t498 to double
  %t500 = fsub double %t457, %t499
  %t501 = add i64 %t498, 1
  %t502 = sub i64 %t498, 1
  %t503 = fcmp olt double %t500, 0.0
  %t504 = fcmp ogt double %t500, 0.0
  %t505 = select i1 %t503, i64 %t502, i64 %t498
  %t506 = select i1 %t504, i64 %t501, i64 %t498
  %t507 = fcmp ogt double %t500, 0.5
  %t508 = fcmp olt double %t500, -0.5
  %t509 = or i1 %t507, %t508
  %t510 = fcmp oeq double %t500, 0.5
  %t511 = fcmp oeq double %t500, -0.5
  %t512 = or i1 %t510, %t511
  %t513 = and i64 %t498, 1
  %t514 = icmp ne i64 %t513, 0
  %t515 = and i1 %t512, %t514
  %t516 = or i1 %t509, %t515
  %t517 = select i1 %t503, i64 %t502, i64 %t501
  %t518 = select i1 %t516, i64 %t517, i64 %t498
  %t519 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t520 = load i64, ptr %t519
  %t521 = and i64 %t520, 4294967295
  %t522 = and i64 %t521, 24576
  %t523 = icmp eq i64 %t522, 8192
  %t524 = icmp eq i64 %t522, 16384
  %t525 = icmp eq i64 %t522, 0
  %t526 = select i1 %t523, i64 %t505, i64 %t498
  %t527 = select i1 %t524, i64 %t506, i64 %t526
  %t528 = select i1 %t525, i64 %t518, i64 %t527
  %t529 = fcmp oge double %t457, -9223372036854775808.0
  %t530 = fcmp olt double %t457, 9223372036854775808.0
  %t531 = and i1 %t529, %t530
  %t532 = icmp sge i64 %t528, -2147483648
  %t533 = icmp slt i64 %t528, 2147483648
  %t534 = and i1 %t532, %t533
  %t535 = and i1 %t531, %t534
  %t536 = trunc i64 %t528 to i32
  %t537 = select i1 %t535, i32 %t536, i32 -2147483648
  %t538 = insertelement <2 x i32> zeroinitializer, i32 %t497, i32 0
  %t539 = insertelement <2 x i32> %t538, i32 %t537, i32 1
  %t540 = shufflevector <2 x i32> %t539, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t541 = bitcast <4 x i32> %t540 to i128
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t541, ptr %t542, align 8
  %t543 = add i64 0, 4202576
  %t544 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t545 = and i64 %t543, 4294967295
  store i64 %t545, ptr %t544
  %t546 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t547 = load i64, ptr %t546
  %t548 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t549 = load i64, ptr %t548
  %t550 = sub i64 %t549, 8
  %t551 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t550, ptr %t551
  %t552 = add i64 0, 8
  %t553 = call ptr @x64_store_addr(ptr %st, i64 %t550, i64 %t552)
  call void @__x64_perm_write(i64 %t550, i64 %t552)
  %t554 = add i64 0, 4198787
  store volatile i64 %t554, ptr %t553, align 1
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t554, ptr %t555
  %t556 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t556
  call void @x64_0000000000401000_rec(ptr %st)
  %t557 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t547, ptr %t557
  %t558 = add i64 0, 4202720
  %t559 = and i64 %t558, 15
  %t560 = icmp ne i64 %t559, 0
  br i1 %t560, label %x64trap561, label %x64cont561
x64trap561:
  call void @__x64_trap(i64 4198787, i64 6)
  unreachable
x64cont561:
  %t562 = call ptr @x64_addr(i64 %t558, i64 16)
  call void @__x64_perm_read(i64 %t558, i64 16)
  %t563 = load volatile i128, ptr %t562, align 1
  %t564 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t563, ptr %t564, align 8
  %t565 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t566 = load i128, ptr %t565, align 8
  %t567 = bitcast i128 %t566 to <2 x double>
  %t568 = extractelement <2 x double> %t567, i32 0
  %t569 = extractelement <2 x double> %t567, i32 1
  %t570 = fptosi double %t568 to i64
  %t571 = sitofp i64 %t570 to double
  %t572 = fsub double %t568, %t571
  %t573 = add i64 %t570, 1
  %t574 = sub i64 %t570, 1
  %t575 = fcmp olt double %t572, 0.0
  %t576 = fcmp ogt double %t572, 0.0
  %t577 = select i1 %t575, i64 %t574, i64 %t570
  %t578 = select i1 %t576, i64 %t573, i64 %t570
  %t579 = fcmp ogt double %t572, 0.5
  %t580 = fcmp olt double %t572, -0.5
  %t581 = or i1 %t579, %t580
  %t582 = fcmp oeq double %t572, 0.5
  %t583 = fcmp oeq double %t572, -0.5
  %t584 = or i1 %t582, %t583
  %t585 = and i64 %t570, 1
  %t586 = icmp ne i64 %t585, 0
  %t587 = and i1 %t584, %t586
  %t588 = or i1 %t581, %t587
  %t589 = select i1 %t575, i64 %t574, i64 %t573
  %t590 = select i1 %t588, i64 %t589, i64 %t570
  %t591 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t592 = load i64, ptr %t591
  %t593 = and i64 %t592, 4294967295
  %t594 = and i64 %t593, 24576
  %t595 = icmp eq i64 %t594, 8192
  %t596 = icmp eq i64 %t594, 16384
  %t597 = icmp eq i64 %t594, 0
  %t598 = select i1 %t595, i64 %t577, i64 %t570
  %t599 = select i1 %t596, i64 %t578, i64 %t598
  %t600 = select i1 %t597, i64 %t590, i64 %t599
  %t601 = fcmp oge double %t568, -9223372036854775808.0
  %t602 = fcmp olt double %t568, 9223372036854775808.0
  %t603 = and i1 %t601, %t602
  %t604 = icmp sge i64 %t600, -2147483648
  %t605 = icmp slt i64 %t600, 2147483648
  %t606 = and i1 %t604, %t605
  %t607 = and i1 %t603, %t606
  %t608 = trunc i64 %t600 to i32
  %t609 = select i1 %t607, i32 %t608, i32 -2147483648
  %t610 = fptosi double %t569 to i64
  %t611 = sitofp i64 %t610 to double
  %t612 = fsub double %t569, %t611
  %t613 = add i64 %t610, 1
  %t614 = sub i64 %t610, 1
  %t615 = fcmp olt double %t612, 0.0
  %t616 = fcmp ogt double %t612, 0.0
  %t617 = select i1 %t615, i64 %t614, i64 %t610
  %t618 = select i1 %t616, i64 %t613, i64 %t610
  %t619 = fcmp ogt double %t612, 0.5
  %t620 = fcmp olt double %t612, -0.5
  %t621 = or i1 %t619, %t620
  %t622 = fcmp oeq double %t612, 0.5
  %t623 = fcmp oeq double %t612, -0.5
  %t624 = or i1 %t622, %t623
  %t625 = and i64 %t610, 1
  %t626 = icmp ne i64 %t625, 0
  %t627 = and i1 %t624, %t626
  %t628 = or i1 %t621, %t627
  %t629 = select i1 %t615, i64 %t614, i64 %t613
  %t630 = select i1 %t628, i64 %t629, i64 %t610
  %t631 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t632 = load i64, ptr %t631
  %t633 = and i64 %t632, 4294967295
  %t634 = and i64 %t633, 24576
  %t635 = icmp eq i64 %t634, 8192
  %t636 = icmp eq i64 %t634, 16384
  %t637 = icmp eq i64 %t634, 0
  %t638 = select i1 %t635, i64 %t617, i64 %t610
  %t639 = select i1 %t636, i64 %t618, i64 %t638
  %t640 = select i1 %t637, i64 %t630, i64 %t639
  %t641 = fcmp oge double %t569, -9223372036854775808.0
  %t642 = fcmp olt double %t569, 9223372036854775808.0
  %t643 = and i1 %t641, %t642
  %t644 = icmp sge i64 %t640, -2147483648
  %t645 = icmp slt i64 %t640, 2147483648
  %t646 = and i1 %t644, %t645
  %t647 = and i1 %t643, %t646
  %t648 = trunc i64 %t640 to i32
  %t649 = select i1 %t647, i32 %t648, i32 -2147483648
  %t650 = insertelement <2 x i32> zeroinitializer, i32 %t609, i32 0
  %t651 = insertelement <2 x i32> %t650, i32 %t649, i32 1
  %t652 = shufflevector <2 x i32> %t651, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t653 = bitcast <4 x i32> %t652 to i128
  %t654 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t653, ptr %t654, align 8
  %t655 = add i64 0, 4202588
  %t656 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t657 = and i64 %t655, 4294967295
  store i64 %t657, ptr %t656
  %t658 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t659 = load i64, ptr %t658
  %t660 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t661 = load i64, ptr %t660
  %t662 = sub i64 %t661, 8
  %t663 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t662, ptr %t663
  %t664 = add i64 0, 8
  %t665 = call ptr @x64_store_addr(ptr %st, i64 %t662, i64 %t664)
  call void @__x64_perm_write(i64 %t662, i64 %t664)
  %t666 = add i64 0, 4198809
  store volatile i64 %t666, ptr %t665, align 1
  %t667 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t666, ptr %t667
  %t668 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t668
  call void @x64_0000000000401000_rec(ptr %st)
  %t669 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t659, ptr %t669
  %t670 = add i64 0, 4202736
  %t671 = and i64 %t670, 15
  %t672 = icmp ne i64 %t671, 0
  br i1 %t672, label %x64trap673, label %x64cont673
x64trap673:
  call void @__x64_trap(i64 4198809, i64 6)
  unreachable
x64cont673:
  %t674 = call ptr @x64_addr(i64 %t670, i64 16)
  call void @__x64_perm_read(i64 %t670, i64 16)
  %t675 = load volatile i128, ptr %t674, align 1
  %t676 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t675, ptr %t676, align 8
  %t677 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t678 = load i128, ptr %t677, align 8
  %t679 = bitcast i128 %t678 to <2 x double>
  %t680 = extractelement <2 x double> %t679, i32 0
  %t681 = extractelement <2 x double> %t679, i32 1
  %t682 = fptosi double %t680 to i64
  %t683 = sitofp i64 %t682 to double
  %t684 = fsub double %t680, %t683
  %t685 = add i64 %t682, 1
  %t686 = sub i64 %t682, 1
  %t687 = fcmp olt double %t684, 0.0
  %t688 = fcmp ogt double %t684, 0.0
  %t689 = select i1 %t687, i64 %t686, i64 %t682
  %t690 = select i1 %t688, i64 %t685, i64 %t682
  %t691 = fcmp ogt double %t684, 0.5
  %t692 = fcmp olt double %t684, -0.5
  %t693 = or i1 %t691, %t692
  %t694 = fcmp oeq double %t684, 0.5
  %t695 = fcmp oeq double %t684, -0.5
  %t696 = or i1 %t694, %t695
  %t697 = and i64 %t682, 1
  %t698 = icmp ne i64 %t697, 0
  %t699 = and i1 %t696, %t698
  %t700 = or i1 %t693, %t699
  %t701 = select i1 %t687, i64 %t686, i64 %t685
  %t702 = select i1 %t700, i64 %t701, i64 %t682
  %t703 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t704 = load i64, ptr %t703
  %t705 = and i64 %t704, 4294967295
  %t706 = and i64 %t705, 24576
  %t707 = icmp eq i64 %t706, 8192
  %t708 = icmp eq i64 %t706, 16384
  %t709 = icmp eq i64 %t706, 0
  %t710 = select i1 %t707, i64 %t689, i64 %t682
  %t711 = select i1 %t708, i64 %t690, i64 %t710
  %t712 = select i1 %t709, i64 %t702, i64 %t711
  %t713 = fcmp oge double %t680, -9223372036854775808.0
  %t714 = fcmp olt double %t680, 9223372036854775808.0
  %t715 = and i1 %t713, %t714
  %t716 = icmp sge i64 %t712, -2147483648
  %t717 = icmp slt i64 %t712, 2147483648
  %t718 = and i1 %t716, %t717
  %t719 = and i1 %t715, %t718
  %t720 = trunc i64 %t712 to i32
  %t721 = select i1 %t719, i32 %t720, i32 -2147483648
  %t722 = fptosi double %t681 to i64
  %t723 = sitofp i64 %t722 to double
  %t724 = fsub double %t681, %t723
  %t725 = add i64 %t722, 1
  %t726 = sub i64 %t722, 1
  %t727 = fcmp olt double %t724, 0.0
  %t728 = fcmp ogt double %t724, 0.0
  %t729 = select i1 %t727, i64 %t726, i64 %t722
  %t730 = select i1 %t728, i64 %t725, i64 %t722
  %t731 = fcmp ogt double %t724, 0.5
  %t732 = fcmp olt double %t724, -0.5
  %t733 = or i1 %t731, %t732
  %t734 = fcmp oeq double %t724, 0.5
  %t735 = fcmp oeq double %t724, -0.5
  %t736 = or i1 %t734, %t735
  %t737 = and i64 %t722, 1
  %t738 = icmp ne i64 %t737, 0
  %t739 = and i1 %t736, %t738
  %t740 = or i1 %t733, %t739
  %t741 = select i1 %t727, i64 %t726, i64 %t725
  %t742 = select i1 %t740, i64 %t741, i64 %t722
  %t743 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t744 = load i64, ptr %t743
  %t745 = and i64 %t744, 4294967295
  %t746 = and i64 %t745, 24576
  %t747 = icmp eq i64 %t746, 8192
  %t748 = icmp eq i64 %t746, 16384
  %t749 = icmp eq i64 %t746, 0
  %t750 = select i1 %t747, i64 %t729, i64 %t722
  %t751 = select i1 %t748, i64 %t730, i64 %t750
  %t752 = select i1 %t749, i64 %t742, i64 %t751
  %t753 = fcmp oge double %t681, -9223372036854775808.0
  %t754 = fcmp olt double %t681, 9223372036854775808.0
  %t755 = and i1 %t753, %t754
  %t756 = icmp sge i64 %t752, -2147483648
  %t757 = icmp slt i64 %t752, 2147483648
  %t758 = and i1 %t756, %t757
  %t759 = and i1 %t755, %t758
  %t760 = trunc i64 %t752 to i32
  %t761 = select i1 %t759, i32 %t760, i32 -2147483648
  %t762 = insertelement <2 x i32> zeroinitializer, i32 %t721, i32 0
  %t763 = insertelement <2 x i32> %t762, i32 %t761, i32 1
  %t764 = shufflevector <2 x i32> %t763, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t765 = bitcast <4 x i32> %t764 to i128
  %t766 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t765, ptr %t766, align 8
  %t767 = add i64 0, 4202601
  %t768 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t769 = and i64 %t767, 4294967295
  store i64 %t769, ptr %t768
  %t770 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t771 = load i64, ptr %t770
  %t772 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t773 = load i64, ptr %t772
  %t774 = sub i64 %t773, 8
  %t775 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t774, ptr %t775
  %t776 = add i64 0, 8
  %t777 = call ptr @x64_store_addr(ptr %st, i64 %t774, i64 %t776)
  call void @__x64_perm_write(i64 %t774, i64 %t776)
  %t778 = add i64 0, 4198831
  store volatile i64 %t778, ptr %t777, align 1
  %t779 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t778, ptr %t779
  %t780 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t780
  call void @x64_0000000000401000_rec(ptr %st)
  %t781 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t771, ptr %t781
  %t782 = add i64 0, 4202752
  %t783 = and i64 %t782, 15
  %t784 = icmp ne i64 %t783, 0
  br i1 %t784, label %x64trap785, label %x64cont785
x64trap785:
  call void @__x64_trap(i64 4198831, i64 6)
  unreachable
x64cont785:
  %t786 = call ptr @x64_addr(i64 %t782, i64 16)
  call void @__x64_perm_read(i64 %t782, i64 16)
  %t787 = load volatile i128, ptr %t786, align 1
  %t788 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t787, ptr %t788, align 8
  %t789 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t790 = load i128, ptr %t789, align 8
  %t791 = bitcast i128 %t790 to <2 x double>
  %t792 = extractelement <2 x double> %t791, i32 0
  %t793 = extractelement <2 x double> %t791, i32 1
  %t794 = fptosi double %t792 to i64
  %t795 = sitofp i64 %t794 to double
  %t796 = fsub double %t792, %t795
  %t797 = add i64 %t794, 1
  %t798 = sub i64 %t794, 1
  %t799 = fcmp olt double %t796, 0.0
  %t800 = fcmp ogt double %t796, 0.0
  %t801 = select i1 %t799, i64 %t798, i64 %t794
  %t802 = select i1 %t800, i64 %t797, i64 %t794
  %t803 = fcmp ogt double %t796, 0.5
  %t804 = fcmp olt double %t796, -0.5
  %t805 = or i1 %t803, %t804
  %t806 = fcmp oeq double %t796, 0.5
  %t807 = fcmp oeq double %t796, -0.5
  %t808 = or i1 %t806, %t807
  %t809 = and i64 %t794, 1
  %t810 = icmp ne i64 %t809, 0
  %t811 = and i1 %t808, %t810
  %t812 = or i1 %t805, %t811
  %t813 = select i1 %t799, i64 %t798, i64 %t797
  %t814 = select i1 %t812, i64 %t813, i64 %t794
  %t815 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t816 = load i64, ptr %t815
  %t817 = and i64 %t816, 4294967295
  %t818 = and i64 %t817, 24576
  %t819 = icmp eq i64 %t818, 8192
  %t820 = icmp eq i64 %t818, 16384
  %t821 = icmp eq i64 %t818, 0
  %t822 = select i1 %t819, i64 %t801, i64 %t794
  %t823 = select i1 %t820, i64 %t802, i64 %t822
  %t824 = select i1 %t821, i64 %t814, i64 %t823
  %t825 = fcmp oge double %t792, -9223372036854775808.0
  %t826 = fcmp olt double %t792, 9223372036854775808.0
  %t827 = and i1 %t825, %t826
  %t828 = icmp sge i64 %t824, -2147483648
  %t829 = icmp slt i64 %t824, 2147483648
  %t830 = and i1 %t828, %t829
  %t831 = and i1 %t827, %t830
  %t832 = trunc i64 %t824 to i32
  %t833 = select i1 %t831, i32 %t832, i32 -2147483648
  %t834 = fptosi double %t793 to i64
  %t835 = sitofp i64 %t834 to double
  %t836 = fsub double %t793, %t835
  %t837 = add i64 %t834, 1
  %t838 = sub i64 %t834, 1
  %t839 = fcmp olt double %t836, 0.0
  %t840 = fcmp ogt double %t836, 0.0
  %t841 = select i1 %t839, i64 %t838, i64 %t834
  %t842 = select i1 %t840, i64 %t837, i64 %t834
  %t843 = fcmp ogt double %t836, 0.5
  %t844 = fcmp olt double %t836, -0.5
  %t845 = or i1 %t843, %t844
  %t846 = fcmp oeq double %t836, 0.5
  %t847 = fcmp oeq double %t836, -0.5
  %t848 = or i1 %t846, %t847
  %t849 = and i64 %t834, 1
  %t850 = icmp ne i64 %t849, 0
  %t851 = and i1 %t848, %t850
  %t852 = or i1 %t845, %t851
  %t853 = select i1 %t839, i64 %t838, i64 %t837
  %t854 = select i1 %t852, i64 %t853, i64 %t834
  %t855 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t856 = load i64, ptr %t855
  %t857 = and i64 %t856, 4294967295
  %t858 = and i64 %t857, 24576
  %t859 = icmp eq i64 %t858, 8192
  %t860 = icmp eq i64 %t858, 16384
  %t861 = icmp eq i64 %t858, 0
  %t862 = select i1 %t859, i64 %t841, i64 %t834
  %t863 = select i1 %t860, i64 %t842, i64 %t862
  %t864 = select i1 %t861, i64 %t854, i64 %t863
  %t865 = fcmp oge double %t793, -9223372036854775808.0
  %t866 = fcmp olt double %t793, 9223372036854775808.0
  %t867 = and i1 %t865, %t866
  %t868 = icmp sge i64 %t864, -2147483648
  %t869 = icmp slt i64 %t864, 2147483648
  %t870 = and i1 %t868, %t869
  %t871 = and i1 %t867, %t870
  %t872 = trunc i64 %t864 to i32
  %t873 = select i1 %t871, i32 %t872, i32 -2147483648
  %t874 = insertelement <2 x i32> zeroinitializer, i32 %t833, i32 0
  %t875 = insertelement <2 x i32> %t874, i32 %t873, i32 1
  %t876 = shufflevector <2 x i32> %t875, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t877 = bitcast <4 x i32> %t876 to i128
  %t878 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t877, ptr %t878, align 8
  %t879 = add i64 0, 4202614
  %t880 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t881 = and i64 %t879, 4294967295
  store i64 %t881, ptr %t880
  %t882 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t883 = load i64, ptr %t882
  %t884 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t885 = load i64, ptr %t884
  %t886 = sub i64 %t885, 8
  %t887 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t886, ptr %t887
  %t888 = add i64 0, 8
  %t889 = call ptr @x64_store_addr(ptr %st, i64 %t886, i64 %t888)
  call void @__x64_perm_write(i64 %t886, i64 %t888)
  %t890 = add i64 0, 4198853
  store volatile i64 %t890, ptr %t889, align 1
  %t891 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t890, ptr %t891
  %t892 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t892
  call void @x64_0000000000401000_rec(ptr %st)
  %t893 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t883, ptr %t893
  %t894 = add i64 0, 4206880
  %t895 = and i64 %t894, 15
  %t896 = icmp ne i64 %t895, 0
  br i1 %t896, label %x64trap897, label %x64cont897
x64trap897:
  call void @__x64_trap(i64 4198853, i64 6)
  unreachable
x64cont897:
  %t898 = call ptr @x64_addr(i64 %t894, i64 16)
  call void @__x64_perm_read(i64 %t894, i64 16)
  %t899 = load volatile i128, ptr %t898, align 1
  %t900 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t899, ptr %t900, align 8
  %t901 = add i64 0, 4206880
  %t902 = and i64 %t901, 15
  %t903 = icmp ne i64 %t902, 0
  br i1 %t903, label %x64trap904, label %x64cont904
x64trap904:
  call void @__x64_trap(i64 4198861, i64 6)
  unreachable
x64cont904:
  %t905 = call ptr @x64_addr(i64 %t901, i64 16)
  call void @__x64_perm_read(i64 %t901, i64 16)
  %t906 = load volatile i128, ptr %t905, align 1
  %t907 = bitcast i128 %t906 to <2 x double>
  %t908 = extractelement <2 x double> %t907, i32 0
  %t909 = extractelement <2 x double> %t907, i32 1
  %t910 = fptosi double %t908 to i64
  %t911 = fcmp oge double %t908, -9223372036854775808.0
  %t912 = fcmp olt double %t908, 9223372036854775808.0
  %t913 = and i1 %t911, %t912
  %t914 = icmp sge i64 %t910, -2147483648
  %t915 = icmp slt i64 %t910, 2147483648
  %t916 = and i1 %t914, %t915
  %t917 = and i1 %t913, %t916
  %t918 = trunc i64 %t910 to i32
  %t919 = select i1 %t917, i32 %t918, i32 -2147483648
  %t920 = fptosi double %t909 to i64
  %t921 = fcmp oge double %t909, -9223372036854775808.0
  %t922 = fcmp olt double %t909, 9223372036854775808.0
  %t923 = and i1 %t921, %t922
  %t924 = icmp sge i64 %t920, -2147483648
  %t925 = icmp slt i64 %t920, 2147483648
  %t926 = and i1 %t924, %t925
  %t927 = and i1 %t923, %t926
  %t928 = trunc i64 %t920 to i32
  %t929 = select i1 %t927, i32 %t928, i32 -2147483648
  %t930 = insertelement <2 x i32> zeroinitializer, i32 %t919, i32 0
  %t931 = insertelement <2 x i32> %t930, i32 %t929, i32 1
  %t932 = shufflevector <2 x i32> %t931, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t933 = bitcast <4 x i32> %t932 to i128
  %t934 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t933, ptr %t934, align 8
  %t935 = add i64 0, 4202626
  %t936 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t937 = and i64 %t935, 4294967295
  store i64 %t937, ptr %t936
  %t938 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t939 = load i64, ptr %t938
  %t940 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t941 = load i64, ptr %t940
  %t942 = sub i64 %t941, 8
  %t943 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t942, ptr %t943
  %t944 = add i64 0, 8
  %t945 = call ptr @x64_store_addr(ptr %st, i64 %t942, i64 %t944)
  call void @__x64_perm_write(i64 %t942, i64 %t944)
  %t946 = add i64 0, 4198879
  store volatile i64 %t946, ptr %t945, align 1
  %t947 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t946, ptr %t947
  %t948 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t948
  call void @x64_0000000000401000_rec(ptr %st)
  %t949 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t939, ptr %t949
  %t950 = add i64 0, 4206880
  %t951 = and i64 %t950, 15
  %t952 = icmp ne i64 %t951, 0
  br i1 %t952, label %x64trap953, label %x64cont953
x64trap953:
  call void @__x64_trap(i64 4198879, i64 6)
  unreachable
x64cont953:
  %t954 = call ptr @x64_addr(i64 %t950, i64 16)
  call void @__x64_perm_read(i64 %t950, i64 16)
  %t955 = load volatile i128, ptr %t954, align 1
  %t956 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t955, ptr %t956, align 8
  %t957 = add i64 0, 4206880
  %t958 = and i64 %t957, 15
  %t959 = icmp ne i64 %t958, 0
  br i1 %t959, label %x64trap960, label %x64cont960
x64trap960:
  call void @__x64_trap(i64 4198887, i64 6)
  unreachable
x64cont960:
  %t961 = call ptr @x64_addr(i64 %t957, i64 16)
  call void @__x64_perm_read(i64 %t957, i64 16)
  %t962 = load volatile i128, ptr %t961, align 1
  %t963 = bitcast i128 %t962 to <2 x double>
  %t964 = extractelement <2 x double> %t963, i32 0
  %t965 = extractelement <2 x double> %t963, i32 1
  %t966 = fptosi double %t964 to i64
  %t967 = sitofp i64 %t966 to double
  %t968 = fsub double %t964, %t967
  %t969 = add i64 %t966, 1
  %t970 = sub i64 %t966, 1
  %t971 = fcmp olt double %t968, 0.0
  %t972 = fcmp ogt double %t968, 0.0
  %t973 = select i1 %t971, i64 %t970, i64 %t966
  %t974 = select i1 %t972, i64 %t969, i64 %t966
  %t975 = fcmp ogt double %t968, 0.5
  %t976 = fcmp olt double %t968, -0.5
  %t977 = or i1 %t975, %t976
  %t978 = fcmp oeq double %t968, 0.5
  %t979 = fcmp oeq double %t968, -0.5
  %t980 = or i1 %t978, %t979
  %t981 = and i64 %t966, 1
  %t982 = icmp ne i64 %t981, 0
  %t983 = and i1 %t980, %t982
  %t984 = or i1 %t977, %t983
  %t985 = select i1 %t971, i64 %t970, i64 %t969
  %t986 = select i1 %t984, i64 %t985, i64 %t966
  %t987 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t988 = load i64, ptr %t987
  %t989 = and i64 %t988, 4294967295
  %t990 = and i64 %t989, 24576
  %t991 = icmp eq i64 %t990, 8192
  %t992 = icmp eq i64 %t990, 16384
  %t993 = icmp eq i64 %t990, 0
  %t994 = select i1 %t991, i64 %t973, i64 %t966
  %t995 = select i1 %t992, i64 %t974, i64 %t994
  %t996 = select i1 %t993, i64 %t986, i64 %t995
  %t997 = fcmp oge double %t964, -9223372036854775808.0
  %t998 = fcmp olt double %t964, 9223372036854775808.0
  %t999 = and i1 %t997, %t998
  %t1000 = icmp sge i64 %t996, -2147483648
  %t1001 = icmp slt i64 %t996, 2147483648
  %t1002 = and i1 %t1000, %t1001
  %t1003 = and i1 %t999, %t1002
  %t1004 = trunc i64 %t996 to i32
  %t1005 = select i1 %t1003, i32 %t1004, i32 -2147483648
  %t1006 = fptosi double %t965 to i64
  %t1007 = sitofp i64 %t1006 to double
  %t1008 = fsub double %t965, %t1007
  %t1009 = add i64 %t1006, 1
  %t1010 = sub i64 %t1006, 1
  %t1011 = fcmp olt double %t1008, 0.0
  %t1012 = fcmp ogt double %t1008, 0.0
  %t1013 = select i1 %t1011, i64 %t1010, i64 %t1006
  %t1014 = select i1 %t1012, i64 %t1009, i64 %t1006
  %t1015 = fcmp ogt double %t1008, 0.5
  %t1016 = fcmp olt double %t1008, -0.5
  %t1017 = or i1 %t1015, %t1016
  %t1018 = fcmp oeq double %t1008, 0.5
  %t1019 = fcmp oeq double %t1008, -0.5
  %t1020 = or i1 %t1018, %t1019
  %t1021 = and i64 %t1006, 1
  %t1022 = icmp ne i64 %t1021, 0
  %t1023 = and i1 %t1020, %t1022
  %t1024 = or i1 %t1017, %t1023
  %t1025 = select i1 %t1011, i64 %t1010, i64 %t1009
  %t1026 = select i1 %t1024, i64 %t1025, i64 %t1006
  %t1027 = getelementptr %x64.state, ptr %st, i32 0, i32 10
  %t1028 = load i64, ptr %t1027
  %t1029 = and i64 %t1028, 4294967295
  %t1030 = and i64 %t1029, 24576
  %t1031 = icmp eq i64 %t1030, 8192
  %t1032 = icmp eq i64 %t1030, 16384
  %t1033 = icmp eq i64 %t1030, 0
  %t1034 = select i1 %t1031, i64 %t1013, i64 %t1006
  %t1035 = select i1 %t1032, i64 %t1014, i64 %t1034
  %t1036 = select i1 %t1033, i64 %t1026, i64 %t1035
  %t1037 = fcmp oge double %t965, -9223372036854775808.0
  %t1038 = fcmp olt double %t965, 9223372036854775808.0
  %t1039 = and i1 %t1037, %t1038
  %t1040 = icmp sge i64 %t1036, -2147483648
  %t1041 = icmp slt i64 %t1036, 2147483648
  %t1042 = and i1 %t1040, %t1041
  %t1043 = and i1 %t1039, %t1042
  %t1044 = trunc i64 %t1036 to i32
  %t1045 = select i1 %t1043, i32 %t1044, i32 -2147483648
  %t1046 = insertelement <2 x i32> zeroinitializer, i32 %t1005, i32 0
  %t1047 = insertelement <2 x i32> %t1046, i32 %t1045, i32 1
  %t1048 = shufflevector <2 x i32> %t1047, <2 x i32> zeroinitializer, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  %t1049 = bitcast <4 x i32> %t1048 to i128
  %t1050 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1049, ptr %t1050, align 8
  %t1051 = add i64 0, 4202640
  %t1052 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1053 = and i64 %t1051, 4294967295
  store i64 %t1053, ptr %t1052
  %t1054 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1055 = load i64, ptr %t1054
  %t1056 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1057 = load i64, ptr %t1056
  %t1058 = sub i64 %t1057, 8
  %t1059 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1058, ptr %t1059
  %t1060 = add i64 0, 8
  %t1061 = call ptr @x64_store_addr(ptr %st, i64 %t1058, i64 %t1060)
  call void @__x64_perm_write(i64 %t1058, i64 %t1060)
  %t1062 = add i64 0, 4198905
  store volatile i64 %t1062, ptr %t1061, align 1
  %t1063 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1062, ptr %t1063
  %t1064 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1064
  call void @x64_0000000000401000_rec(ptr %st)
  %t1065 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1055, ptr %t1065
  %t1066 = add i64 0, 4206880
  %t1067 = and i64 %t1066, 15
  %t1068 = icmp ne i64 %t1067, 0
  br i1 %t1068, label %x64trap1069, label %x64cont1069
x64trap1069:
  call void @__x64_trap(i64 4198905, i64 6)
  unreachable
x64cont1069:
  %t1070 = call ptr @x64_addr(i64 %t1066, i64 16)
  call void @__x64_perm_read(i64 %t1066, i64 16)
  %t1071 = load volatile i128, ptr %t1070, align 1
  %t1072 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1071, ptr %t1072, align 8
  %t1074 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t1075 = load i128, ptr %t1074, align 8
  %t1076 = trunc i128 %t1075 to i64  %t1073 = bitcast i64 %t1076 to <2 x i32>  %t1077 = sitofp <2 x i32> %t1073 to <2 x double>
  %t1078 = bitcast <2 x double> %t1077 to i128
  %t1079 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1078, ptr %t1079, align 8
  %t1080 = add i64 0, 4202653
  %t1081 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1082 = and i64 %t1080, 4294967295
  store i64 %t1082, ptr %t1081
  %t1083 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1084 = load i64, ptr %t1083
  %t1085 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1086 = load i64, ptr %t1085
  %t1087 = sub i64 %t1086, 8
  %t1088 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1087, ptr %t1088
  %t1089 = add i64 0, 8
  %t1090 = call ptr @x64_store_addr(ptr %st, i64 %t1087, i64 %t1089)
  call void @__x64_perm_write(i64 %t1087, i64 %t1089)
  %t1091 = add i64 0, 4198927
  store volatile i64 %t1091, ptr %t1090, align 1
  %t1092 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1091, ptr %t1092
  %t1093 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1093
  call void @x64_0000000000401000_rec(ptr %st)
  %t1094 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1084, ptr %t1094
  %t1095 = add i64 0, 4206880
  %t1096 = and i64 %t1095, 15
  %t1097 = icmp ne i64 %t1096, 0
  br i1 %t1097, label %x64trap1098, label %x64cont1098
x64trap1098:
  call void @__x64_trap(i64 4198927, i64 6)
  unreachable
x64cont1098:
  %t1099 = call ptr @x64_addr(i64 %t1095, i64 16)
  call void @__x64_perm_read(i64 %t1095, i64 16)
  %t1100 = load volatile i128, ptr %t1099, align 1
  %t1101 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1100, ptr %t1101, align 8
  %t1103 = add i64 0, 4206872
  %t1104 = call ptr @x64_addr(i64 %t1103, i64 8)
  call void @__x64_perm_read(i64 %t1103, i64 8)
  %t1105 = load volatile i64, ptr %t1104, align 1
  %t1102 = bitcast i64 %t1105 to <2 x i32>  %t1106 = sitofp <2 x i32> %t1102 to <2 x double>
  %t1107 = bitcast <2 x double> %t1106 to i128
  %t1108 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1107, ptr %t1108, align 8
  %t1109 = add i64 0, 4202664
  %t1110 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1111 = and i64 %t1109, 4294967295
  store i64 %t1111, ptr %t1110
  %t1112 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1113 = load i64, ptr %t1112
  %t1114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1115 = load i64, ptr %t1114
  %t1116 = sub i64 %t1115, 8
  %t1117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1116, ptr %t1117
  %t1118 = add i64 0, 8
  %t1119 = call ptr @x64_store_addr(ptr %st, i64 %t1116, i64 %t1118)
  call void @__x64_perm_write(i64 %t1116, i64 %t1118)
  %t1120 = add i64 0, 4198953
  store volatile i64 %t1120, ptr %t1119, align 1
  %t1121 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1120, ptr %t1121
  %t1122 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1122
  call void @x64_0000000000401000_rec(ptr %st)
  %t1123 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1113, ptr %t1123
  %t1124 = add i64 0, 4206880
  %t1125 = and i64 %t1124, 15
  %t1126 = icmp ne i64 %t1125, 0
  br i1 %t1126, label %x64trap1127, label %x64cont1127
x64trap1127:
  call void @__x64_trap(i64 4198953, i64 6)
  unreachable
x64cont1127:
  %t1128 = call ptr @x64_addr(i64 %t1124, i64 16)
  call void @__x64_perm_read(i64 %t1124, i64 16)
  %t1129 = load volatile i128, ptr %t1128, align 1
  %t1130 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1129, ptr %t1130, align 8
  %t1132 = add i64 0, 4206864
  %t1133 = call ptr @x64_addr(i64 %t1132, i64 8)
  call void @__x64_perm_read(i64 %t1132, i64 8)
  %t1134 = load volatile i64, ptr %t1133, align 1
  %t1131 = bitcast i64 %t1134 to <2 x i32>  %t1135 = sitofp <2 x i32> %t1131 to <2 x double>
  %t1136 = bitcast <2 x double> %t1135 to i128
  %t1137 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t1136, ptr %t1137, align 8
  %t1138 = add i64 0, 4202675
  %t1139 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1140 = and i64 %t1138, 4294967295
  store i64 %t1140, ptr %t1139
  %t1141 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1142 = load i64, ptr %t1141
  %t1143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1144 = load i64, ptr %t1143
  %t1145 = sub i64 %t1144, 8
  %t1146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1145, ptr %t1146
  %t1147 = add i64 0, 8
  %t1148 = call ptr @x64_store_addr(ptr %st, i64 %t1145, i64 %t1147)
  call void @__x64_perm_write(i64 %t1145, i64 %t1147)
  %t1149 = add i64 0, 4198979
  store volatile i64 %t1149, ptr %t1148, align 1
  %t1150 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1149, ptr %t1150
  %t1151 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1151
  call void @x64_0000000000401000_rec(ptr %st)
  %t1152 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1142, ptr %t1152
  %t1153 = add i64 0, 4206928
  %t1154 = call ptr @x64_addr(i64 %t1153, i64 1)
  call void @__x64_perm_read(i64 %t1153, i64 1)
  %t1155 = load volatile i8, ptr %t1154, align 1
  %t1156 = zext i8 %t1155 to i64
  %t1157 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1158 = and i64 %t1156, 4294967295
  store i64 %t1158, ptr %t1157
  %t1159 = add i64 0, 60
  %t1160 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1161 = and i64 %t1159, 4294967295
  store i64 %t1161, ptr %t1160
  %t1162 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1163 = load i64, ptr %t1162
  %t1164 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1165 = load i64, ptr %t1164
  %t1166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1167 = load i64, ptr %t1166
  %t1168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1169 = load i64, ptr %t1168
  %t1170 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1171 = load i64, ptr %t1170
  %t1172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1173 = load i64, ptr %t1172
  %t1174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1175 = load i64, ptr %t1174
  %t1176 = call i64 @__x64_syscall(ptr %st, i64 %t1163, i64 %t1165, i64 %t1167, i64 %t1169, i64 %t1171, i64 %t1173, i64 %t1175)
  %t1177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1176, ptr %t1177
  call void @__x64_trap(i64 4198993, i64 1)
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
  store i64 4198625, ptr %t7
  call void @x64_00000000004010e1__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
