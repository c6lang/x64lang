; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/movmsk
; module 0: movmsk at 0x0000000000400000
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
@x64_image_entry = global i64 4198579, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [7 x i8] c"\6d\6f\76\6d\73\6b\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [5 x i8] c"\6f\72\65\63\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 2, align 8
@x64_diag_fn_addr = global [2 x i64] [i64 4198400, i64 4198579], align 8
@x64_diag_fn_size = global [2 x i64] [i64 179, i64 573], align 8
@x64_diag_fn_name = global [2 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\b3\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\50\23\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\f0\02\00\00\00\00\00\00\f0\02\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\80\01\00\00\00\00\00\00\80\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\80\01\00\00\00\00\00\00\80\31\40\00\00\00\00\00\80\31\40\00\00\00\00\00\00\00\00\00\00\00\00\00\20\02\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\17\75\13\53\ab\6e\69\92\ee\4c\ea\e0\fa\ce\f9\6b\25\e6\b2\0a", align 1
@x64_img_0_1 = private unnamed_addr constant [752 x i8] c"\49\89\f1\0f\b6\07\84\c0\74\22\8b\15\78\21\00\00\89\d1\88\81\a0\31\40\00\83\c2\01\48\83\c7\01\0f\b6\07\84\c0\75\ea\89\15\5c\21\00\00\8b\35\56\21\00\00\89\f0\c6\80\a0\31\40\00\3a\83\c6\01\48\8b\3d\3b\21\00\00\b9\3c\00\00\00\eb\02\89\d6\4c\89\c8\48\d3\e8\83\e0\0f\44\8d\40\30\8d\50\57\48\83\f8\09\41\0f\46\d0\41\89\f0\41\88\90\a0\31\40\00\8d\56\01\48\01\c7\83\e9\04\83\f9\fc\75\ce\48\89\3d\fb\20\00\00\89\d2\c6\82\a0\31\40\00\0a\83\c6\02\89\35\f1\20\00\00\b8\01\00\00\00\89\f2\be\a0\31\40\00\48\89\c7\0f\05\c7\05\d6\20\00\00\00\00\00\00\c3\48\c7\c0\ff\ff\ff\ff\0f\10\05\5f\10\00\00\0f\50\c0\48\89\c6\bf\00\20\40\00\e8\2f\ff\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\51\10\00\00\0f\50\c0\48\89\c6\bf\0b\20\40\00\e8\11\ff\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\43\10\00\00\0f\50\c0\48\89\c6\bf\15\20\40\00\e8\f3\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\35\10\00\00\0f\50\c0\48\89\c6\bf\1e\20\40\00\e8\d5\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\27\10\00\00\0f\50\c0\48\89\c6\bf\27\20\40\00\e8\b7\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\19\10\00\00\0f\50\c0\48\89\c6\bf\2e\20\40\00\e8\99\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\cb\0f\00\00\48\0f\50\c0\48\89\c6\bf\36\20\40\00\e8\7a\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\dc\0f\00\00\48\0f\50\c0\48\89\c6\bf\40\20\40\00\e8\5b\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\0d\0f\00\00\66\0f\50\c0\48\89\c6\bf\49\20\40\00\e8\3c\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\fe\0e\00\00\66\0f\50\c0\48\89\c6\bf\54\20\40\00\e8\1d\fe\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\ef\0e\00\00\66\0f\50\c0\48\89\c6\bf\5b\20\40\00\e8\fe\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\e0\0e\00\00\66\0f\50\c0\48\89\c6\bf\62\20\40\00\e8\df\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\d1\0e\00\00\66\0f\50\c0\48\89\c6\bf\6b\20\40\00\e8\c0\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\c2\0e\00\00\66\0f\50\c0\48\89\c6\bf\75\20\40\00\e8\a1\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\0f\10\05\83\0e\00\00\66\48\0f\50\c0\48\89\c6\bf\7f\20\40\00\e8\81\fd\ff\ff\49\c7\c0\ff\ff\ff\ff\0f\10\05\b3\0e\00\00\44\0f\50\c0\4c\89\c0\48\89\c6\bf\89\20\40\00\e8\5f\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\44\0f\10\05\90\0e\00\00\41\0f\50\c0\48\89\c6\bf\90\20\40\00\e8\3f\fd\ff\ff\48\c7\c0\ff\ff\ff\ff\44\0f\10\05\20\0e\00\00\66\41\0f\50\c0\48\89\c6\bf\99\20\40\00\e8\1e\fd\ff\ff\0f\b6\3d\97\1e\00\00\b8\3c\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [384 x i8] c"\6d\70\73\2e\7a\65\72\6f\33\32\00\6d\70\73\2e\61\6c\6c\33\32\00\6d\70\73\2e\61\6c\74\35\00\6d\70\73\2e\61\6c\74\41\00\6d\70\73\2e\66\70\00\6d\70\73\2e\6e\61\6e\00\6d\70\73\71\2e\61\6c\74\35\00\6d\70\73\71\2e\6e\61\6e\00\6d\70\64\2e\7a\65\72\6f\33\32\00\6d\70\64\2e\6c\6f\00\6d\70\64\2e\68\69\00\6d\70\64\2e\62\6f\74\68\00\6d\70\64\2e\6e\61\6e\6c\6f\00\6d\70\64\2e\6e\61\6e\68\69\00\6d\70\64\71\2e\62\6f\74\68\00\6d\70\73\2e\72\38\00\6d\70\73\2e\78\6d\6d\38\00\6d\70\64\2e\78\6d\6d\38\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\80\00\00\00\00\00\00\f8\7f\01\00\00\00\00\00\f0\7f\00\00\00\00\00\00\f8\ff\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\00\00\00\80\00\00\00\80\00\00\00\80\00\00\00\80\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\80\00\00\80\bf\00\00\80\3f\00\00\80\ff\00\00\c0\7f\01\00\80\7f\01\00\c0\ff\00\00\00\00\00\00\00\80", align 1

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
  %t3 = icmp ule i64 %width, 752
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 752, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 752, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 384, i1 false)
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
    i64 4198410,
    i64 4198416,
    i64 4198438,
    i64 4198444,
    i64 4198476,
    i64 4198478,
    i64 4198526,
    i64 4198579
], align 8
@x64_dispatch_fn = private constant [9 x ptr] [
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_0000000000401000_orec,
    ptr @x64_00000000004010b3__start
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
define internal void @x64_0000000000401000_orec(ptr %st) {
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
    i64 4198410, label %L4198410
    i64 4198416, label %L4198416
    i64 4198438, label %L4198438
    i64 4198444, label %L4198444
    i64 4198476, label %L4198476
    i64 4198478, label %L4198478
    i64 4198526, label %L4198526
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t22 = load i64, ptr %t21
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  store i64 %t22, ptr %t23
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t25 = load i64, ptr %t24
  %t26 = call ptr @x64_addr(i64 %t25, i64 1)
  call void @__x64_perm_read(i64 %t25, i64 1)
  %t27 = load volatile i8, ptr %t26, align 1
  %t28 = zext i8 %t27 to i64
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t30 = and i64 %t28, 4294967295
  store i64 %t30, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t32 = load i8, ptr %t31
  %t33 = zext i8 %t32 to i64
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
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
  br i1 %t61, label %L4198444, label %L4198410
L4198410:
  store i64 4198410, ptr %t1
  %t62 = add i64 0, 4206984
  %t63 = call ptr @x64_addr(i64 %t62, i64 4)
  call void @__x64_perm_read(i64 %t62, i64 4)
  %t64 = load volatile i32, ptr %t63, align 1
  %t65 = zext i32 %t64 to i64
  %t66 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t67 = and i64 %t65, 4294967295
  store i64 %t67, ptr %t66
  br label %L4198416
L4198416:
  store i64 4198416, ptr %t1
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t69 = load i32, ptr %t68
  %t70 = zext i32 %t69 to i64
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t72 = and i64 %t70, 4294967295
  store i64 %t72, ptr %t71
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t74 = load i8, ptr %t73
  %t75 = zext i8 %t74 to i64
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t77 = load i64, ptr %t76
  %t78 = add i64 %t77, 4207008
  %t79 = add i64 0, 1
  %t80 = call ptr @x64_store_addr(ptr %st, i64 %t78, i64 %t79)
  call void @__x64_perm_write(i64 %t78, i64 %t79)
  %t81 = trunc i64 %t75 to i8
  store volatile i8 %t81, ptr %t80, align 1
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t83 = load i32, ptr %t82
  %t84 = zext i32 %t83 to i64
  %t85 = add i64 0, 1
  %t86 = trunc i64 %t84 to i32
  %t87 = trunc i64 %t85 to i32
  %t88 = add i32 %t86, %t87
  %t89 = icmp ult i32 %t88, %t86
  %t90 = icmp eq i32 %t88, 0
  %t91 = icmp slt i32 %t88, 0
  %t92 = xor i32 %t86, %t88
  %t93 = xor i32 %t87, %t88
  %t94 = and i32 %t92, %t93
  %t95 = icmp slt i32 %t94, 0
  %t96 = trunc i32 %t88 to i8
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
  %t112 = zext i32 %t88 to i64
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t114 = and i64 %t112, 4294967295
  store i64 %t114, ptr %t113
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t116 = load i64, ptr %t115
  %t117 = add i64 0, 1
  %t118 = add i64 %t116, %t117
  %t119 = icmp ult i64 %t118, %t116
  %t120 = icmp eq i64 %t118, 0
  %t121 = icmp slt i64 %t118, 0
  %t122 = xor i64 %t116, %t118
  %t123 = xor i64 %t117, %t118
  %t124 = and i64 %t122, %t123
  %t125 = icmp slt i64 %t124, 0
  %t126 = trunc i64 %t118 to i8
  %t127 = call i8 @llvm.ctpop.i8(i8 %t126)
  %t128 = and i8 %t127, 1
  %t129 = icmp eq i8 %t128, 0
  %t130 = load i64, ptr %t2
  %t131 = and i64 %t130, -2246
  %t132 = select i1 %t120, i64 64, i64 0
  %t133 = select i1 %t121, i64 128, i64 0
  %t134 = select i1 %t125, i64 2048, i64 0
  %t135 = select i1 %t129, i64 4, i64 0
  %t136 = or i64 %t132, %t133
  %t137 = or i64 %t136, %t134
  %t138 = or i64 %t137, %t135
  %t139 = select i1 %t119, i64 1, i64 0
  %t140 = or i64 %t138, %t139
  %t141 = or i64 %t140, %t131
  store i64 %t141, ptr %t2
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t118, ptr %t142
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t144 = load i64, ptr %t143
  %t145 = call ptr @x64_addr(i64 %t144, i64 1)
  call void @__x64_perm_read(i64 %t144, i64 1)
  %t146 = load volatile i8, ptr %t145, align 1
  %t147 = zext i8 %t146 to i64
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t149 = and i64 %t147, 4294967295
  store i64 %t149, ptr %t148
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t151 = load i8, ptr %t150
  %t152 = zext i8 %t151 to i64
  %t153 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t154 = load i8, ptr %t153
  %t155 = zext i8 %t154 to i64
  %t156 = trunc i64 %t152 to i8
  %t157 = trunc i64 %t155 to i8
  %t158 = and i8 %t156, %t157
  %t159 = icmp eq i8 %t158, 0
  %t160 = icmp slt i8 %t158, 0
  %t161 = icmp eq i1 true, false
  %t162 = icmp eq i1 true, false
  %t163 = call i8 @llvm.ctpop.i8(i8 %t158)
  %t164 = and i8 %t163, 1
  %t165 = icmp eq i8 %t164, 0
  %t166 = load i64, ptr %t2
  %t167 = and i64 %t166, -2246
  %t168 = select i1 %t159, i64 64, i64 0
  %t169 = select i1 %t160, i64 128, i64 0
  %t170 = select i1 %t162, i64 2048, i64 0
  %t171 = select i1 %t165, i64 4, i64 0
  %t172 = or i64 %t168, %t169
  %t173 = or i64 %t172, %t170
  %t174 = or i64 %t173, %t171
  %t175 = select i1 %t161, i64 1, i64 0
  %t176 = or i64 %t174, %t175
  %t177 = or i64 %t176, %t167
  store i64 %t177, ptr %t2
  %t178 = load i64, ptr %t2
  %t179 = and i64 %t178, 64
  %t180 = icmp ne i64 %t179, 0
  %t181 = xor i1 %t180, true
  br i1 %t181, label %L4198416, label %L4198438
L4198438:
  store i64 4198438, ptr %t1
  %t182 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t183 = load i32, ptr %t182
  %t184 = zext i32 %t183 to i64
  %t185 = add i64 0, 4206984
  %t186 = add i64 0, 4
  %t187 = call ptr @x64_store_addr(ptr %st, i64 %t185, i64 %t186)
  call void @__x64_perm_write(i64 %t185, i64 %t186)
  %t188 = trunc i64 %t184 to i32
  store volatile i32 %t188, ptr %t187, align 1
  br label %L4198444
L4198444:
  store i64 4198444, ptr %t1
  %t189 = add i64 0, 4206984
  %t190 = call ptr @x64_addr(i64 %t189, i64 4)
  call void @__x64_perm_read(i64 %t189, i64 4)
  %t191 = load volatile i32, ptr %t190, align 1
  %t192 = zext i32 %t191 to i64
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t194 = and i64 %t192, 4294967295
  store i64 %t194, ptr %t193
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t196 = load i32, ptr %t195
  %t197 = zext i32 %t196 to i64
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t199 = and i64 %t197, 4294967295
  store i64 %t199, ptr %t198
  %t200 = add i64 0, 58
  %t201 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t202 = load i64, ptr %t201
  %t203 = add i64 %t202, 4207008
  %t204 = add i64 0, 1
  %t205 = call ptr @x64_store_addr(ptr %st, i64 %t203, i64 %t204)
  call void @__x64_perm_write(i64 %t203, i64 %t204)
  %t206 = trunc i64 %t200 to i8
  store volatile i8 %t206, ptr %t205, align 1
  %t207 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t208 = load i32, ptr %t207
  %t209 = zext i32 %t208 to i64
  %t210 = add i64 0, 1
  %t211 = trunc i64 %t209 to i32
  %t212 = trunc i64 %t210 to i32
  %t213 = add i32 %t211, %t212
  %t214 = icmp ult i32 %t213, %t211
  %t215 = icmp eq i32 %t213, 0
  %t216 = icmp slt i32 %t213, 0
  %t217 = xor i32 %t211, %t213
  %t218 = xor i32 %t212, %t213
  %t219 = and i32 %t217, %t218
  %t220 = icmp slt i32 %t219, 0
  %t221 = trunc i32 %t213 to i8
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
  %t237 = zext i32 %t213 to i64
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t239 = and i64 %t237, 4294967295
  store i64 %t239, ptr %t238
  %t240 = add i64 0, 4206976
  %t241 = call ptr @x64_addr(i64 %t240, i64 8)
  call void @__x64_perm_read(i64 %t240, i64 8)
  %t242 = load volatile i64, ptr %t241, align 1
  %t243 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t242, ptr %t243
  %t244 = add i64 0, 60
  %t245 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t246 = and i64 %t244, 4294967295
  store i64 %t246, ptr %t245
  br label %L4198478
L4198476:
  store i64 4198476, ptr %t1
  %t247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t248 = load i32, ptr %t247
  %t249 = zext i32 %t248 to i64
  %t250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t251 = and i64 %t249, 4294967295
  store i64 %t251, ptr %t250
  br label %L4198478
L4198478:
  store i64 4198478, ptr %t1
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t253 = load i64, ptr %t252
  %t254 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t253, ptr %t254
  %t255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t256 = load i8, ptr %t255
  %t257 = zext i8 %t256 to i64
  %t258 = and i64 %t257, 63
  %t259 = icmp ne i64 %t258, 0
  %t260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t261 = load i64, ptr %t260
  %t262 = lshr i64 %t261, %t258
  %t263 = sub i64 %t258, 1
  %t264 = and i64 %t263, 63
  %t265 = lshr i64 %t261, %t264
  %t266 = and i64 %t265, 1
  %t267 = icmp ne i64 %t266, 0
  %t268 = icmp slt i64 %t261, 0
  %t269 = icmp eq i64 %t258, 1
  %t270 = and i1 %t269, %t268
  %t271 = icmp eq i64 %t262, 0
  %t272 = icmp slt i64 %t262, 0
  %t273 = trunc i64 %t262 to i8
  %t274 = call i8 @llvm.ctpop.i8(i8 %t273)
  %t275 = and i8 %t274, 1
  %t276 = icmp eq i8 %t275, 0
  %t277 = load i64, ptr %t2
  %t278 = load i64, ptr %t2
  %t279 = and i64 %t278, -2246
  %t280 = select i1 %t271, i64 64, i64 0
  %t281 = select i1 %t272, i64 128, i64 0
  %t282 = select i1 %t270, i64 2048, i64 0
  %t283 = select i1 %t276, i64 4, i64 0
  %t284 = or i64 %t280, %t281
  %t285 = or i64 %t284, %t282
  %t286 = or i64 %t285, %t283
  %t287 = select i1 %t267, i64 1, i64 0
  %t288 = or i64 %t286, %t287
  %t289 = or i64 %t288, %t279
  store i64 %t289, ptr %t2
  %t290 = load i64, ptr %t2
  %t291 = select i1 %t259, i64 %t290, i64 %t277
  store i64 %t291, ptr %t2
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t262, ptr %t292
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t294 = load i32, ptr %t293
  %t295 = zext i32 %t294 to i64
  %t296 = add i64 0, 15
  %t297 = trunc i64 %t295 to i32
  %t298 = trunc i64 %t296 to i32
  %t299 = and i32 %t297, %t298
  %t300 = icmp eq i32 %t299, 0
  %t301 = icmp slt i32 %t299, 0
  %t302 = icmp eq i1 true, false
  %t303 = icmp eq i1 true, false
  %t304 = trunc i32 %t299 to i8
  %t305 = call i8 @llvm.ctpop.i8(i8 %t304)
  %t306 = and i8 %t305, 1
  %t307 = icmp eq i8 %t306, 0
  %t308 = load i64, ptr %t2
  %t309 = and i64 %t308, -2246
  %t310 = select i1 %t300, i64 64, i64 0
  %t311 = select i1 %t301, i64 128, i64 0
  %t312 = select i1 %t303, i64 2048, i64 0
  %t313 = select i1 %t307, i64 4, i64 0
  %t314 = or i64 %t310, %t311
  %t315 = or i64 %t314, %t312
  %t316 = or i64 %t315, %t313
  %t317 = select i1 %t302, i64 1, i64 0
  %t318 = or i64 %t316, %t317
  %t319 = or i64 %t318, %t309
  store i64 %t319, ptr %t2
  %t320 = zext i32 %t299 to i64
  %t321 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t322 = and i64 %t320, 4294967295
  store i64 %t322, ptr %t321
  %t323 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t324 = load i64, ptr %t323
  %t325 = add i64 %t324, 48
  %t326 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t327 = and i64 %t325, 4294967295
  store i64 %t327, ptr %t326
  %t328 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t329 = load i64, ptr %t328
  %t330 = add i64 %t329, 87
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t332 = and i64 %t330, 4294967295
  store i64 %t332, ptr %t331
  %t333 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t334 = load i64, ptr %t333
  %t335 = add i64 0, 9
  %t336 = sub i64 %t334, %t335
  %t337 = icmp ult i64 %t334, %t335
  %t338 = icmp eq i64 %t336, 0
  %t339 = icmp slt i64 %t336, 0
  %t340 = xor i64 %t334, %t335
  %t341 = xor i64 %t334, %t336
  %t342 = and i64 %t340, %t341
  %t343 = icmp slt i64 %t342, 0
  %t344 = trunc i64 %t336 to i8
  %t345 = call i8 @llvm.ctpop.i8(i8 %t344)
  %t346 = and i8 %t345, 1
  %t347 = icmp eq i8 %t346, 0
  %t348 = load i64, ptr %t2
  %t349 = and i64 %t348, -2246
  %t350 = select i1 %t338, i64 64, i64 0
  %t351 = select i1 %t339, i64 128, i64 0
  %t352 = select i1 %t343, i64 2048, i64 0
  %t353 = select i1 %t347, i64 4, i64 0
  %t354 = or i64 %t350, %t351
  %t355 = or i64 %t354, %t352
  %t356 = or i64 %t355, %t353
  %t357 = select i1 %t337, i64 1, i64 0
  %t358 = or i64 %t356, %t357
  %t359 = or i64 %t358, %t349
  store i64 %t359, ptr %t2
  %t360 = load i64, ptr %t2
  %t361 = and i64 %t360, 64
  %t362 = icmp ne i64 %t361, 0
  %t363 = load i64, ptr %t2
  %t364 = and i64 %t363, 1
  %t365 = icmp ne i64 %t364, 0
  %t366 = or i1 %t365, %t362
  %t367 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t368 = load i64, ptr %t367
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t370 = load i32, ptr %t369
  %t371 = zext i32 %t370 to i64
  %t372 = and i64 %t368, 4294967295
  %t373 = and i64 %t371, 4294967295
  %t374 = select i1 %t366, i64 %t373, i64 %t372
  %t375 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t376 = and i64 %t374, 4294967295
  store i64 %t376, ptr %t375
  %t377 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t378 = load i32, ptr %t377
  %t379 = zext i32 %t378 to i64
  %t380 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t381 = and i64 %t379, 4294967295
  store i64 %t381, ptr %t380
  %t382 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t383 = load i8, ptr %t382
  %t384 = zext i8 %t383 to i64
  %t385 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t386 = load i64, ptr %t385
  %t387 = add i64 %t386, 4207008
  %t388 = add i64 0, 1
  %t389 = call ptr @x64_store_addr(ptr %st, i64 %t387, i64 %t388)
  call void @__x64_perm_write(i64 %t387, i64 %t388)
  %t390 = trunc i64 %t384 to i8
  store volatile i8 %t390, ptr %t389, align 1
  %t391 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t392 = load i64, ptr %t391
  %t393 = add i64 %t392, 1
  %t394 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t395 = and i64 %t393, 4294967295
  store i64 %t395, ptr %t394
  %t396 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t397 = load i64, ptr %t396
  %t398 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t399 = load i64, ptr %t398
  %t400 = add i64 %t397, %t399
  %t401 = icmp ult i64 %t400, %t397
  %t402 = icmp eq i64 %t400, 0
  %t403 = icmp slt i64 %t400, 0
  %t404 = xor i64 %t397, %t400
  %t405 = xor i64 %t399, %t400
  %t406 = and i64 %t404, %t405
  %t407 = icmp slt i64 %t406, 0
  %t408 = trunc i64 %t400 to i8
  %t409 = call i8 @llvm.ctpop.i8(i8 %t408)
  %t410 = and i8 %t409, 1
  %t411 = icmp eq i8 %t410, 0
  %t412 = load i64, ptr %t2
  %t413 = and i64 %t412, -2246
  %t414 = select i1 %t402, i64 64, i64 0
  %t415 = select i1 %t403, i64 128, i64 0
  %t416 = select i1 %t407, i64 2048, i64 0
  %t417 = select i1 %t411, i64 4, i64 0
  %t418 = or i64 %t414, %t415
  %t419 = or i64 %t418, %t416
  %t420 = or i64 %t419, %t417
  %t421 = select i1 %t401, i64 1, i64 0
  %t422 = or i64 %t420, %t421
  %t423 = or i64 %t422, %t413
  store i64 %t423, ptr %t2
  %t424 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t400, ptr %t424
  %t425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t426 = load i32, ptr %t425
  %t427 = zext i32 %t426 to i64
  %t428 = add i64 0, 4
  %t429 = trunc i64 %t427 to i32
  %t430 = trunc i64 %t428 to i32
  %t431 = sub i32 %t429, %t430
  %t432 = icmp ult i32 %t429, %t430
  %t433 = icmp eq i32 %t431, 0
  %t434 = icmp slt i32 %t431, 0
  %t435 = xor i32 %t429, %t430
  %t436 = xor i32 %t429, %t431
  %t437 = and i32 %t435, %t436
  %t438 = icmp slt i32 %t437, 0
  %t439 = trunc i32 %t431 to i8
  %t440 = call i8 @llvm.ctpop.i8(i8 %t439)
  %t441 = and i8 %t440, 1
  %t442 = icmp eq i8 %t441, 0
  %t443 = load i64, ptr %t2
  %t444 = and i64 %t443, -2246
  %t445 = select i1 %t433, i64 64, i64 0
  %t446 = select i1 %t434, i64 128, i64 0
  %t447 = select i1 %t438, i64 2048, i64 0
  %t448 = select i1 %t442, i64 4, i64 0
  %t449 = or i64 %t445, %t446
  %t450 = or i64 %t449, %t447
  %t451 = or i64 %t450, %t448
  %t452 = select i1 %t432, i64 1, i64 0
  %t453 = or i64 %t451, %t452
  %t454 = or i64 %t453, %t444
  store i64 %t454, ptr %t2
  %t455 = zext i32 %t431 to i64
  %t456 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t457 = and i64 %t455, 4294967295
  store i64 %t457, ptr %t456
  %t458 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t459 = load i32, ptr %t458
  %t460 = zext i32 %t459 to i64
  %t461 = add i64 0, 18446744073709551612
  %t462 = trunc i64 %t460 to i32
  %t463 = trunc i64 %t461 to i32
  %t464 = sub i32 %t462, %t463
  %t465 = icmp ult i32 %t462, %t463
  %t466 = icmp eq i32 %t464, 0
  %t467 = icmp slt i32 %t464, 0
  %t468 = xor i32 %t462, %t463
  %t469 = xor i32 %t462, %t464
  %t470 = and i32 %t468, %t469
  %t471 = icmp slt i32 %t470, 0
  %t472 = trunc i32 %t464 to i8
  %t473 = call i8 @llvm.ctpop.i8(i8 %t472)
  %t474 = and i8 %t473, 1
  %t475 = icmp eq i8 %t474, 0
  %t476 = load i64, ptr %t2
  %t477 = and i64 %t476, -2246
  %t478 = select i1 %t466, i64 64, i64 0
  %t479 = select i1 %t467, i64 128, i64 0
  %t480 = select i1 %t471, i64 2048, i64 0
  %t481 = select i1 %t475, i64 4, i64 0
  %t482 = or i64 %t478, %t479
  %t483 = or i64 %t482, %t480
  %t484 = or i64 %t483, %t481
  %t485 = select i1 %t465, i64 1, i64 0
  %t486 = or i64 %t484, %t485
  %t487 = or i64 %t486, %t477
  store i64 %t487, ptr %t2
  %t488 = load i64, ptr %t2
  %t489 = and i64 %t488, 64
  %t490 = icmp ne i64 %t489, 0
  %t491 = xor i1 %t490, true
  br i1 %t491, label %L4198476, label %L4198526
L4198526:
  store i64 4198526, ptr %t1
  %t492 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t493 = load i64, ptr %t492
  %t494 = add i64 0, 4206976
  %t495 = add i64 0, 8
  %t496 = call ptr @x64_store_addr(ptr %st, i64 %t494, i64 %t495)
  call void @__x64_perm_write(i64 %t494, i64 %t495)
  store volatile i64 %t493, ptr %t496, align 1
  %t497 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t498 = load i32, ptr %t497
  %t499 = zext i32 %t498 to i64
  %t500 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t501 = and i64 %t499, 4294967295
  store i64 %t501, ptr %t500
  %t502 = add i64 0, 10
  %t503 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t504 = load i64, ptr %t503
  %t505 = add i64 %t504, 4207008
  %t506 = add i64 0, 1
  %t507 = call ptr @x64_store_addr(ptr %st, i64 %t505, i64 %t506)
  call void @__x64_perm_write(i64 %t505, i64 %t506)
  %t508 = trunc i64 %t502 to i8
  store volatile i8 %t508, ptr %t507, align 1
  %t509 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t510 = load i32, ptr %t509
  %t511 = zext i32 %t510 to i64
  %t512 = add i64 0, 2
  %t513 = trunc i64 %t511 to i32
  %t514 = trunc i64 %t512 to i32
  %t515 = add i32 %t513, %t514
  %t516 = icmp ult i32 %t515, %t513
  %t517 = icmp eq i32 %t515, 0
  %t518 = icmp slt i32 %t515, 0
  %t519 = xor i32 %t513, %t515
  %t520 = xor i32 %t514, %t515
  %t521 = and i32 %t519, %t520
  %t522 = icmp slt i32 %t521, 0
  %t523 = trunc i32 %t515 to i8
  %t524 = call i8 @llvm.ctpop.i8(i8 %t523)
  %t525 = and i8 %t524, 1
  %t526 = icmp eq i8 %t525, 0
  %t527 = load i64, ptr %t2
  %t528 = and i64 %t527, -2246
  %t529 = select i1 %t517, i64 64, i64 0
  %t530 = select i1 %t518, i64 128, i64 0
  %t531 = select i1 %t522, i64 2048, i64 0
  %t532 = select i1 %t526, i64 4, i64 0
  %t533 = or i64 %t529, %t530
  %t534 = or i64 %t533, %t531
  %t535 = or i64 %t534, %t532
  %t536 = select i1 %t516, i64 1, i64 0
  %t537 = or i64 %t535, %t536
  %t538 = or i64 %t537, %t528
  store i64 %t538, ptr %t2
  %t539 = zext i32 %t515 to i64
  %t540 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t541 = and i64 %t539, 4294967295
  store i64 %t541, ptr %t540
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t543 = load i32, ptr %t542
  %t544 = zext i32 %t543 to i64
  %t545 = add i64 0, 4206984
  %t546 = add i64 0, 4
  %t547 = call ptr @x64_store_addr(ptr %st, i64 %t545, i64 %t546)
  call void @__x64_perm_write(i64 %t545, i64 %t546)
  %t548 = trunc i64 %t544 to i32
  store volatile i32 %t548, ptr %t547, align 1
  %t549 = add i64 0, 1
  %t550 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t551 = and i64 %t549, 4294967295
  store i64 %t551, ptr %t550
  %t552 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t553 = load i32, ptr %t552
  %t554 = zext i32 %t553 to i64
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t556 = and i64 %t554, 4294967295
  store i64 %t556, ptr %t555
  %t557 = add i64 0, 4207008
  %t558 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t559 = and i64 %t557, 4294967295
  store i64 %t559, ptr %t558
  %t560 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t561 = load i64, ptr %t560
  %t562 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t561, ptr %t562
  %t563 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t564 = load i64, ptr %t563
  %t565 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t566 = load i64, ptr %t565
  %t567 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t568 = load i64, ptr %t567
  %t569 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t570 = load i64, ptr %t569
  %t571 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t572 = load i64, ptr %t571
  %t573 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t574 = load i64, ptr %t573
  %t575 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t576 = load i64, ptr %t575
  %t577 = call i64 @__x64_syscall(ptr %st, i64 %t564, i64 %t566, i64 %t568, i64 %t570, i64 %t572, i64 %t574, i64 %t576)
  %t578 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t577, ptr %t578
  %t579 = add i64 0, 0
  %t580 = add i64 0, 4206984
  %t581 = add i64 0, 4
  %t582 = call ptr @x64_store_addr(ptr %st, i64 %t580, i64 %t581)
  call void @__x64_perm_write(i64 %t580, i64 %t581)
  %t583 = trunc i64 %t579 to i32
  store volatile i32 %t583, ptr %t582, align 1
  %t584 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t585 = load i64, ptr %t584
  %t586 = icmp eq i64 %t585, 0
  br i1 %t586, label %x64flat587, label %x64frame587
x64flat587:
  ret void
x64frame587:
  %t588 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t589 = load i64, ptr %t588
  %t590 = call ptr @x64_addr(i64 %t589, i64 8)
  call void @__x64_perm_read(i64 %t589, i64 8)
  %t591 = load volatile i64, ptr %t590, align 1
  %t592 = icmp eq i64 %t591, %t585
  %t593 = icmp eq i64 %t585, -1
  %t594 = or i1 %t592, %t593
  br i1 %t594, label %x64ok595, label %x64bad595
x64bad595:
  call void @__x64_trap(i64 4198578, i64 8)
  unreachable
x64ok595:
  %t596 = add i64 %t589, 8
  %t597 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t596, ptr %t597
  %t598 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t591, ptr %t598
  ret void
}
define internal void @x64_00000000004010b3__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198579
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
  call void @__x64_trap(i64 4198579, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198579, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198579 [
  ]
L4198579:
  store i64 4198579, ptr %t1
  %t21 = add i64 0, 18446744073709551615
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t21, ptr %t22
  %t23 = add i64 0, 4202784
  %t24 = call ptr @x64_addr(i64 %t23, i64 16)
  call void @__x64_perm_read(i64 %t23, i64 16)
  %t25 = load volatile i128, ptr %t24, align 1
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t25, ptr %t26, align 8
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t28 = load i128, ptr %t27, align 8
  %t29 = bitcast i128 %t28 to <4 x i32>
  %t30 = icmp slt <4 x i32> %t29,
 zeroinitializer
  %t31 = bitcast <4 x i1> %t30 to i4
  %t32 = zext i4 %t31 to i64
  %t33 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t34 = and i64 %t32, 4294967295
  store i64 %t34, ptr %t33
  %t35 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t36 = load i64, ptr %t35
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t36, ptr %t37
  %t38 = add i64 0, 4202496
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t40 = and i64 %t38, 4294967295
  store i64 %t40, ptr %t39
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t42 = load i64, ptr %t41
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t44 = load i64, ptr %t43
  %t45 = sub i64 %t44, 8
  %t46 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t45, ptr %t46
  %t47 = add i64 0, 8
  %t48 = call ptr @x64_store_addr(ptr %st, i64 %t45, i64 %t47)
  call void @__x64_perm_write(i64 %t45, i64 %t47)
  %t49 = add i64 0, 4198609
  store volatile i64 %t49, ptr %t48, align 1
  %t50 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t49, ptr %t50
  %t51 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t51
  call void @x64_0000000000401000_orec(ptr %st)
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t42, ptr %t52
  %t53 = add i64 0, 18446744073709551615
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t53, ptr %t54
  %t55 = add i64 0, 4202800
  %t56 = call ptr @x64_addr(i64 %t55, i64 16)
  call void @__x64_perm_read(i64 %t55, i64 16)
  %t57 = load volatile i128, ptr %t56, align 1
  %t58 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t57, ptr %t58, align 8
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t60 = load i128, ptr %t59, align 8
  %t61 = bitcast i128 %t60 to <4 x i32>
  %t62 = icmp slt <4 x i32> %t61,
 zeroinitializer
  %t63 = bitcast <4 x i1> %t62 to i4
  %t64 = zext i4 %t63 to i64
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t66 = and i64 %t64, 4294967295
  store i64 %t66, ptr %t65
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t68 = load i64, ptr %t67
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t68, ptr %t69
  %t70 = add i64 0, 4202507
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t72 = and i64 %t70, 4294967295
  store i64 %t72, ptr %t71
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t74 = load i64, ptr %t73
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t76 = load i64, ptr %t75
  %t77 = sub i64 %t76, 8
  %t78 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t77, ptr %t78
  %t79 = add i64 0, 8
  %t80 = call ptr @x64_store_addr(ptr %st, i64 %t77, i64 %t79)
  call void @__x64_perm_write(i64 %t77, i64 %t79)
  %t81 = add i64 0, 4198639
  store volatile i64 %t81, ptr %t80, align 1
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t81, ptr %t82
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t83
  call void @x64_0000000000401000_orec(ptr %st)
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t74, ptr %t84
  %t85 = add i64 0, 18446744073709551615
  %t86 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t85, ptr %t86
  %t87 = add i64 0, 4202816
  %t88 = call ptr @x64_addr(i64 %t87, i64 16)
  call void @__x64_perm_read(i64 %t87, i64 16)
  %t89 = load volatile i128, ptr %t88, align 1
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t89, ptr %t90, align 8
  %t91 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t92 = load i128, ptr %t91, align 8
  %t93 = bitcast i128 %t92 to <4 x i32>
  %t94 = icmp slt <4 x i32> %t93,
 zeroinitializer
  %t95 = bitcast <4 x i1> %t94 to i4
  %t96 = zext i4 %t95 to i64
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t98 = and i64 %t96, 4294967295
  store i64 %t98, ptr %t97
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t100 = load i64, ptr %t99
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t100, ptr %t101
  %t102 = add i64 0, 4202517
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
  %t113 = add i64 0, 4198669
  store volatile i64 %t113, ptr %t112, align 1
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t113, ptr %t114
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t115
  call void @x64_0000000000401000_orec(ptr %st)
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t106, ptr %t116
  %t117 = add i64 0, 18446744073709551615
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t117, ptr %t118
  %t119 = add i64 0, 4202832
  %t120 = call ptr @x64_addr(i64 %t119, i64 16)
  call void @__x64_perm_read(i64 %t119, i64 16)
  %t121 = load volatile i128, ptr %t120, align 1
  %t122 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t121, ptr %t122, align 8
  %t123 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t124 = load i128, ptr %t123, align 8
  %t125 = bitcast i128 %t124 to <4 x i32>
  %t126 = icmp slt <4 x i32> %t125,
 zeroinitializer
  %t127 = bitcast <4 x i1> %t126 to i4
  %t128 = zext i4 %t127 to i64
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t130 = and i64 %t128, 4294967295
  store i64 %t130, ptr %t129
  %t131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t132 = load i64, ptr %t131
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t132, ptr %t133
  %t134 = add i64 0, 4202526
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t136 = and i64 %t134, 4294967295
  store i64 %t136, ptr %t135
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t138 = load i64, ptr %t137
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t140 = load i64, ptr %t139
  %t141 = sub i64 %t140, 8
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t141, ptr %t142
  %t143 = add i64 0, 8
  %t144 = call ptr @x64_store_addr(ptr %st, i64 %t141, i64 %t143)
  call void @__x64_perm_write(i64 %t141, i64 %t143)
  %t145 = add i64 0, 4198699
  store volatile i64 %t145, ptr %t144, align 1
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t145, ptr %t146
  %t147 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t147
  call void @x64_0000000000401000_orec(ptr %st)
  %t148 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t138, ptr %t148
  %t149 = add i64 0, 18446744073709551615
  %t150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t149, ptr %t150
  %t151 = add i64 0, 4202848
  %t152 = call ptr @x64_addr(i64 %t151, i64 16)
  call void @__x64_perm_read(i64 %t151, i64 16)
  %t153 = load volatile i128, ptr %t152, align 1
  %t154 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t153, ptr %t154, align 8
  %t155 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t156 = load i128, ptr %t155, align 8
  %t157 = bitcast i128 %t156 to <4 x i32>
  %t158 = icmp slt <4 x i32> %t157,
 zeroinitializer
  %t159 = bitcast <4 x i1> %t158 to i4
  %t160 = zext i4 %t159 to i64
  %t161 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t162 = and i64 %t160, 4294967295
  store i64 %t162, ptr %t161
  %t163 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t164 = load i64, ptr %t163
  %t165 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t164, ptr %t165
  %t166 = add i64 0, 4202535
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t168 = and i64 %t166, 4294967295
  store i64 %t168, ptr %t167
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
  %t177 = add i64 0, 4198729
  store volatile i64 %t177, ptr %t176, align 1
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t177, ptr %t178
  %t179 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t179
  call void @x64_0000000000401000_orec(ptr %st)
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t170, ptr %t180
  %t181 = add i64 0, 18446744073709551615
  %t182 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t181, ptr %t182
  %t183 = add i64 0, 4202864
  %t184 = call ptr @x64_addr(i64 %t183, i64 16)
  call void @__x64_perm_read(i64 %t183, i64 16)
  %t185 = load volatile i128, ptr %t184, align 1
  %t186 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t185, ptr %t186, align 8
  %t187 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t188 = load i128, ptr %t187, align 8
  %t189 = bitcast i128 %t188 to <4 x i32>
  %t190 = icmp slt <4 x i32> %t189,
 zeroinitializer
  %t191 = bitcast <4 x i1> %t190 to i4
  %t192 = zext i4 %t191 to i64
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t194 = and i64 %t192, 4294967295
  store i64 %t194, ptr %t193
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t196 = load i64, ptr %t195
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t196, ptr %t197
  %t198 = add i64 0, 4202542
  %t199 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t200 = and i64 %t198, 4294967295
  store i64 %t200, ptr %t199
  %t201 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t202 = load i64, ptr %t201
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t204 = load i64, ptr %t203
  %t205 = sub i64 %t204, 8
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t205, ptr %t206
  %t207 = add i64 0, 8
  %t208 = call ptr @x64_store_addr(ptr %st, i64 %t205, i64 %t207)
  call void @__x64_perm_write(i64 %t205, i64 %t207)
  %t209 = add i64 0, 4198759
  store volatile i64 %t209, ptr %t208, align 1
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t209, ptr %t210
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t211
  call void @x64_0000000000401000_orec(ptr %st)
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t202, ptr %t212
  %t213 = add i64 0, 18446744073709551615
  %t214 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t213, ptr %t214
  %t215 = add i64 0, 4202816
  %t216 = call ptr @x64_addr(i64 %t215, i64 16)
  call void @__x64_perm_read(i64 %t215, i64 16)
  %t217 = load volatile i128, ptr %t216, align 1
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t217, ptr %t218, align 8
  %t219 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t220 = load i128, ptr %t219, align 8
  %t221 = bitcast i128 %t220 to <4 x i32>
  %t222 = icmp slt <4 x i32> %t221,
 zeroinitializer
  %t223 = bitcast <4 x i1> %t222 to i4
  %t224 = zext i4 %t223 to i64
  %t225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t224, ptr %t225
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t227 = load i64, ptr %t226
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t227, ptr %t228
  %t229 = add i64 0, 4202550
  %t230 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t231 = and i64 %t229, 4294967295
  store i64 %t231, ptr %t230
  %t232 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t233 = load i64, ptr %t232
  %t234 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t235 = load i64, ptr %t234
  %t236 = sub i64 %t235, 8
  %t237 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t236, ptr %t237
  %t238 = add i64 0, 8
  %t239 = call ptr @x64_store_addr(ptr %st, i64 %t236, i64 %t238)
  call void @__x64_perm_write(i64 %t236, i64 %t238)
  %t240 = add i64 0, 4198790
  store volatile i64 %t240, ptr %t239, align 1
  %t241 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t240, ptr %t241
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t242
  call void @x64_0000000000401000_orec(ptr %st)
  %t243 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t233, ptr %t243
  %t244 = add i64 0, 18446744073709551615
  %t245 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t244, ptr %t245
  %t246 = add i64 0, 4202864
  %t247 = call ptr @x64_addr(i64 %t246, i64 16)
  call void @__x64_perm_read(i64 %t246, i64 16)
  %t248 = load volatile i128, ptr %t247, align 1
  %t249 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t248, ptr %t249, align 8
  %t250 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t251 = load i128, ptr %t250, align 8
  %t252 = bitcast i128 %t251 to <4 x i32>
  %t253 = icmp slt <4 x i32> %t252,
 zeroinitializer
  %t254 = bitcast <4 x i1> %t253 to i4
  %t255 = zext i4 %t254 to i64
  %t256 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t255, ptr %t256
  %t257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t258 = load i64, ptr %t257
  %t259 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t258, ptr %t259
  %t260 = add i64 0, 4202560
  %t261 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t262 = and i64 %t260, 4294967295
  store i64 %t262, ptr %t261
  %t263 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t264 = load i64, ptr %t263
  %t265 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t266 = load i64, ptr %t265
  %t267 = sub i64 %t266, 8
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t267, ptr %t268
  %t269 = add i64 0, 8
  %t270 = call ptr @x64_store_addr(ptr %st, i64 %t267, i64 %t269)
  call void @__x64_perm_write(i64 %t267, i64 %t269)
  %t271 = add i64 0, 4198821
  store volatile i64 %t271, ptr %t270, align 1
  %t272 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t271, ptr %t272
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t273
  call void @x64_0000000000401000_orec(ptr %st)
  %t274 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t264, ptr %t274
  %t275 = add i64 0, 18446744073709551615
  %t276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t275, ptr %t276
  %t277 = add i64 0, 4202688
  %t278 = call ptr @x64_addr(i64 %t277, i64 16)
  call void @__x64_perm_read(i64 %t277, i64 16)
  %t279 = load volatile i128, ptr %t278, align 1
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t279, ptr %t280, align 8
  %t281 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t282 = load i128, ptr %t281, align 8
  %t283 = bitcast i128 %t282 to <2 x i64>
  %t284 = icmp slt <2 x i64> %t283,
 zeroinitializer
  %t285 = bitcast <2 x i1> %t284 to i2
  %t286 = zext i2 %t285 to i64
  %t287 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t288 = and i64 %t286, 4294967295
  store i64 %t288, ptr %t287
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t290 = load i64, ptr %t289
  %t291 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t290, ptr %t291
  %t292 = add i64 0, 4202569
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t294 = and i64 %t292, 4294967295
  store i64 %t294, ptr %t293
  %t295 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t296 = load i64, ptr %t295
  %t297 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t298 = load i64, ptr %t297
  %t299 = sub i64 %t298, 8
  %t300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t299, ptr %t300
  %t301 = add i64 0, 8
  %t302 = call ptr @x64_store_addr(ptr %st, i64 %t299, i64 %t301)
  call void @__x64_perm_write(i64 %t299, i64 %t301)
  %t303 = add i64 0, 4198852
  store volatile i64 %t303, ptr %t302, align 1
  %t304 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t303, ptr %t304
  %t305 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t305
  call void @x64_0000000000401000_orec(ptr %st)
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t296, ptr %t306
  %t307 = add i64 0, 18446744073709551615
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t307, ptr %t308
  %t309 = add i64 0, 4202704
  %t310 = call ptr @x64_addr(i64 %t309, i64 16)
  call void @__x64_perm_read(i64 %t309, i64 16)
  %t311 = load volatile i128, ptr %t310, align 1
  %t312 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t311, ptr %t312, align 8
  %t313 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t314 = load i128, ptr %t313, align 8
  %t315 = bitcast i128 %t314 to <2 x i64>
  %t316 = icmp slt <2 x i64> %t315,
 zeroinitializer
  %t317 = bitcast <2 x i1> %t316 to i2
  %t318 = zext i2 %t317 to i64
  %t319 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t320 = and i64 %t318, 4294967295
  store i64 %t320, ptr %t319
  %t321 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t322 = load i64, ptr %t321
  %t323 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t322, ptr %t323
  %t324 = add i64 0, 4202580
  %t325 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t326 = and i64 %t324, 4294967295
  store i64 %t326, ptr %t325
  %t327 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t328 = load i64, ptr %t327
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t330 = load i64, ptr %t329
  %t331 = sub i64 %t330, 8
  %t332 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t331, ptr %t332
  %t333 = add i64 0, 8
  %t334 = call ptr @x64_store_addr(ptr %st, i64 %t331, i64 %t333)
  call void @__x64_perm_write(i64 %t331, i64 %t333)
  %t335 = add i64 0, 4198883
  store volatile i64 %t335, ptr %t334, align 1
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t335, ptr %t336
  %t337 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t337
  call void @x64_0000000000401000_orec(ptr %st)
  %t338 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t328, ptr %t338
  %t339 = add i64 0, 18446744073709551615
  %t340 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t339, ptr %t340
  %t341 = add i64 0, 4202720
  %t342 = call ptr @x64_addr(i64 %t341, i64 16)
  call void @__x64_perm_read(i64 %t341, i64 16)
  %t343 = load volatile i128, ptr %t342, align 1
  %t344 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t343, ptr %t344, align 8
  %t345 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t346 = load i128, ptr %t345, align 8
  %t347 = bitcast i128 %t346 to <2 x i64>
  %t348 = icmp slt <2 x i64> %t347,
 zeroinitializer
  %t349 = bitcast <2 x i1> %t348 to i2
  %t350 = zext i2 %t349 to i64
  %t351 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t352 = and i64 %t350, 4294967295
  store i64 %t352, ptr %t351
  %t353 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t354 = load i64, ptr %t353
  %t355 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t354, ptr %t355
  %t356 = add i64 0, 4202587
  %t357 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t358 = and i64 %t356, 4294967295
  store i64 %t358, ptr %t357
  %t359 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t360 = load i64, ptr %t359
  %t361 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t362 = load i64, ptr %t361
  %t363 = sub i64 %t362, 8
  %t364 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t363, ptr %t364
  %t365 = add i64 0, 8
  %t366 = call ptr @x64_store_addr(ptr %st, i64 %t363, i64 %t365)
  call void @__x64_perm_write(i64 %t363, i64 %t365)
  %t367 = add i64 0, 4198914
  store volatile i64 %t367, ptr %t366, align 1
  %t368 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t367, ptr %t368
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t369
  call void @x64_0000000000401000_orec(ptr %st)
  %t370 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t360, ptr %t370
  %t371 = add i64 0, 18446744073709551615
  %t372 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t371, ptr %t372
  %t373 = add i64 0, 4202736
  %t374 = call ptr @x64_addr(i64 %t373, i64 16)
  call void @__x64_perm_read(i64 %t373, i64 16)
  %t375 = load volatile i128, ptr %t374, align 1
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t375, ptr %t376, align 8
  %t377 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t378 = load i128, ptr %t377, align 8
  %t379 = bitcast i128 %t378 to <2 x i64>
  %t380 = icmp slt <2 x i64> %t379,
 zeroinitializer
  %t381 = bitcast <2 x i1> %t380 to i2
  %t382 = zext i2 %t381 to i64
  %t383 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t384 = and i64 %t382, 4294967295
  store i64 %t384, ptr %t383
  %t385 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t386 = load i64, ptr %t385
  %t387 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t386, ptr %t387
  %t388 = add i64 0, 4202594
  %t389 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t390 = and i64 %t388, 4294967295
  store i64 %t390, ptr %t389
  %t391 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t392 = load i64, ptr %t391
  %t393 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t394 = load i64, ptr %t393
  %t395 = sub i64 %t394, 8
  %t396 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t395, ptr %t396
  %t397 = add i64 0, 8
  %t398 = call ptr @x64_store_addr(ptr %st, i64 %t395, i64 %t397)
  call void @__x64_perm_write(i64 %t395, i64 %t397)
  %t399 = add i64 0, 4198945
  store volatile i64 %t399, ptr %t398, align 1
  %t400 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t399, ptr %t400
  %t401 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t401
  call void @x64_0000000000401000_orec(ptr %st)
  %t402 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t392, ptr %t402
  %t403 = add i64 0, 18446744073709551615
  %t404 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t403, ptr %t404
  %t405 = add i64 0, 4202752
  %t406 = call ptr @x64_addr(i64 %t405, i64 16)
  call void @__x64_perm_read(i64 %t405, i64 16)
  %t407 = load volatile i128, ptr %t406, align 1
  %t408 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t407, ptr %t408, align 8
  %t409 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t410 = load i128, ptr %t409, align 8
  %t411 = bitcast i128 %t410 to <2 x i64>
  %t412 = icmp slt <2 x i64> %t411,
 zeroinitializer
  %t413 = bitcast <2 x i1> %t412 to i2
  %t414 = zext i2 %t413 to i64
  %t415 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t416 = and i64 %t414, 4294967295
  store i64 %t416, ptr %t415
  %t417 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t418 = load i64, ptr %t417
  %t419 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t418, ptr %t419
  %t420 = add i64 0, 4202603
  %t421 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t422 = and i64 %t420, 4294967295
  store i64 %t422, ptr %t421
  %t423 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t424 = load i64, ptr %t423
  %t425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t426 = load i64, ptr %t425
  %t427 = sub i64 %t426, 8
  %t428 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t427, ptr %t428
  %t429 = add i64 0, 8
  %t430 = call ptr @x64_store_addr(ptr %st, i64 %t427, i64 %t429)
  call void @__x64_perm_write(i64 %t427, i64 %t429)
  %t431 = add i64 0, 4198976
  store volatile i64 %t431, ptr %t430, align 1
  %t432 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t431, ptr %t432
  %t433 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t433
  call void @x64_0000000000401000_orec(ptr %st)
  %t434 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t424, ptr %t434
  %t435 = add i64 0, 18446744073709551615
  %t436 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t435, ptr %t436
  %t437 = add i64 0, 4202768
  %t438 = call ptr @x64_addr(i64 %t437, i64 16)
  call void @__x64_perm_read(i64 %t437, i64 16)
  %t439 = load volatile i128, ptr %t438, align 1
  %t440 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t439, ptr %t440, align 8
  %t441 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t442 = load i128, ptr %t441, align 8
  %t443 = bitcast i128 %t442 to <2 x i64>
  %t444 = icmp slt <2 x i64> %t443,
 zeroinitializer
  %t445 = bitcast <2 x i1> %t444 to i2
  %t446 = zext i2 %t445 to i64
  %t447 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t448 = and i64 %t446, 4294967295
  store i64 %t448, ptr %t447
  %t449 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t450 = load i64, ptr %t449
  %t451 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t450, ptr %t451
  %t452 = add i64 0, 4202613
  %t453 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t454 = and i64 %t452, 4294967295
  store i64 %t454, ptr %t453
  %t455 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t456 = load i64, ptr %t455
  %t457 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t458 = load i64, ptr %t457
  %t459 = sub i64 %t458, 8
  %t460 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t459, ptr %t460
  %t461 = add i64 0, 8
  %t462 = call ptr @x64_store_addr(ptr %st, i64 %t459, i64 %t461)
  call void @__x64_perm_write(i64 %t459, i64 %t461)
  %t463 = add i64 0, 4199007
  store volatile i64 %t463, ptr %t462, align 1
  %t464 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t463, ptr %t464
  %t465 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t465
  call void @x64_0000000000401000_orec(ptr %st)
  %t466 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t456, ptr %t466
  %t467 = add i64 0, 18446744073709551615
  %t468 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t467, ptr %t468
  %t469 = add i64 0, 4202736
  %t470 = call ptr @x64_addr(i64 %t469, i64 16)
  call void @__x64_perm_read(i64 %t469, i64 16)
  %t471 = load volatile i128, ptr %t470, align 1
  %t472 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t471, ptr %t472, align 8
  %t473 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t474 = load i128, ptr %t473, align 8
  %t475 = bitcast i128 %t474 to <2 x i64>
  %t476 = icmp slt <2 x i64> %t475,
 zeroinitializer
  %t477 = bitcast <2 x i1> %t476 to i2
  %t478 = zext i2 %t477 to i64
  %t479 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t478, ptr %t479
  %t480 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t481 = load i64, ptr %t480
  %t482 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t481, ptr %t482
  %t483 = add i64 0, 4202623
  %t484 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t485 = and i64 %t483, 4294967295
  store i64 %t485, ptr %t484
  %t486 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t487 = load i64, ptr %t486
  %t488 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t489 = load i64, ptr %t488
  %t490 = sub i64 %t489, 8
  %t491 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t490, ptr %t491
  %t492 = add i64 0, 8
  %t493 = call ptr @x64_store_addr(ptr %st, i64 %t490, i64 %t492)
  call void @__x64_perm_write(i64 %t490, i64 %t492)
  %t494 = add i64 0, 4199039
  store volatile i64 %t494, ptr %t493, align 1
  %t495 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t494, ptr %t495
  %t496 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t496
  call void @x64_0000000000401000_orec(ptr %st)
  %t497 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t487, ptr %t497
  %t498 = add i64 0, 18446744073709551615
  %t499 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  store i64 %t498, ptr %t499
  %t500 = add i64 0, 4202816
  %t501 = call ptr @x64_addr(i64 %t500, i64 16)
  call void @__x64_perm_read(i64 %t500, i64 16)
  %t502 = load volatile i128, ptr %t501, align 1
  %t503 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  store i128 %t502, ptr %t503, align 8
  %t504 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 0
  %t505 = load i128, ptr %t504, align 8
  %t506 = bitcast i128 %t505 to <4 x i32>
  %t507 = icmp slt <4 x i32> %t506,
 zeroinitializer
  %t508 = bitcast <4 x i1> %t507 to i4
  %t509 = zext i4 %t508 to i64
  %t510 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t511 = and i64 %t509, 4294967295
  store i64 %t511, ptr %t510
  %t512 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t513 = load i64, ptr %t512
  %t514 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t513, ptr %t514
  %t515 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t516 = load i64, ptr %t515
  %t517 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t516, ptr %t517
  %t518 = add i64 0, 4202633
  %t519 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t520 = and i64 %t518, 4294967295
  store i64 %t520, ptr %t519
  %t521 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t522 = load i64, ptr %t521
  %t523 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t524 = load i64, ptr %t523
  %t525 = sub i64 %t524, 8
  %t526 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t525, ptr %t526
  %t527 = add i64 0, 8
  %t528 = call ptr @x64_store_addr(ptr %st, i64 %t525, i64 %t527)
  call void @__x64_perm_write(i64 %t525, i64 %t527)
  %t529 = add i64 0, 4199073
  store volatile i64 %t529, ptr %t528, align 1
  %t530 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t529, ptr %t530
  %t531 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t531
  call void @x64_0000000000401000_orec(ptr %st)
  %t532 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t522, ptr %t532
  %t533 = add i64 0, 18446744073709551615
  %t534 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t533, ptr %t534
  %t535 = add i64 0, 4202816
  %t536 = call ptr @x64_addr(i64 %t535, i64 16)
  call void @__x64_perm_read(i64 %t535, i64 16)
  %t537 = load volatile i128, ptr %t536, align 1
  %t538 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 8
  store i128 %t537, ptr %t538, align 8
  %t539 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 8
  %t540 = load i128, ptr %t539, align 8
  %t541 = bitcast i128 %t540 to <4 x i32>
  %t542 = icmp slt <4 x i32> %t541,
 zeroinitializer
  %t543 = bitcast <4 x i1> %t542 to i4
  %t544 = zext i4 %t543 to i64
  %t545 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t546 = and i64 %t544, 4294967295
  store i64 %t546, ptr %t545
  %t547 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t548 = load i64, ptr %t547
  %t549 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t548, ptr %t549
  %t550 = add i64 0, 4202640
  %t551 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t552 = and i64 %t550, 4294967295
  store i64 %t552, ptr %t551
  %t553 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t554 = load i64, ptr %t553
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t556 = load i64, ptr %t555
  %t557 = sub i64 %t556, 8
  %t558 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t557, ptr %t558
  %t559 = add i64 0, 8
  %t560 = call ptr @x64_store_addr(ptr %st, i64 %t557, i64 %t559)
  call void @__x64_perm_write(i64 %t557, i64 %t559)
  %t561 = add i64 0, 4199105
  store volatile i64 %t561, ptr %t560, align 1
  %t562 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t561, ptr %t562
  %t563 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t563
  call void @x64_0000000000401000_orec(ptr %st)
  %t564 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t554, ptr %t564
  %t565 = add i64 0, 18446744073709551615
  %t566 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t565, ptr %t566
  %t567 = add i64 0, 4202736
  %t568 = call ptr @x64_addr(i64 %t567, i64 16)
  call void @__x64_perm_read(i64 %t567, i64 16)
  %t569 = load volatile i128, ptr %t568, align 1
  %t570 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 8
  store i128 %t569, ptr %t570, align 8
  %t571 = getelementptr %x64.state, ptr %st, i32 0, i32 5, i64 8
  %t572 = load i128, ptr %t571, align 8
  %t573 = bitcast i128 %t572 to <2 x i64>
  %t574 = icmp slt <2 x i64> %t573,
 zeroinitializer
  %t575 = bitcast <2 x i1> %t574 to i2
  %t576 = zext i2 %t575 to i64
  %t577 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t578 = and i64 %t576, 4294967295
  store i64 %t578, ptr %t577
  %t579 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t580 = load i64, ptr %t579
  %t581 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t580, ptr %t581
  %t582 = add i64 0, 4202649
  %t583 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t584 = and i64 %t582, 4294967295
  store i64 %t584, ptr %t583
  %t585 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t586 = load i64, ptr %t585
  %t587 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t588 = load i64, ptr %t587
  %t589 = sub i64 %t588, 8
  %t590 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t589, ptr %t590
  %t591 = add i64 0, 8
  %t592 = call ptr @x64_store_addr(ptr %st, i64 %t589, i64 %t591)
  call void @__x64_perm_write(i64 %t589, i64 %t591)
  %t593 = add i64 0, 4199138
  store volatile i64 %t593, ptr %t592, align 1
  %t594 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t593, ptr %t594
  %t595 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t595
  call void @x64_0000000000401000_orec(ptr %st)
  %t596 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t586, ptr %t596
  %t597 = add i64 0, 4206976
  %t598 = call ptr @x64_addr(i64 %t597, i64 1)
  call void @__x64_perm_read(i64 %t597, i64 1)
  %t599 = load volatile i8, ptr %t598, align 1
  %t600 = zext i8 %t599 to i64
  %t601 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t602 = and i64 %t600, 4294967295
  store i64 %t602, ptr %t601
  %t603 = add i64 0, 60
  %t604 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t605 = and i64 %t603, 4294967295
  store i64 %t605, ptr %t604
  %t606 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t607 = load i64, ptr %t606
  %t608 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t609 = load i64, ptr %t608
  %t610 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t611 = load i64, ptr %t610
  %t612 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t613 = load i64, ptr %t612
  %t614 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t615 = load i64, ptr %t614
  %t616 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t617 = load i64, ptr %t616
  %t618 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t619 = load i64, ptr %t618
  %t620 = call i64 @__x64_syscall(ptr %st, i64 %t607, i64 %t609, i64 %t611, i64 %t613, i64 %t615, i64 %t617, i64 %t619)
  %t621 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t620, ptr %t621
  call void @__x64_trap(i64 4199152, i64 1)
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
  store i64 4198579, ptr %t7
  call void @x64_00000000004010b3__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
