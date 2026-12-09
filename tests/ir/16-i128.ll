; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/i128
; module 0: i128 at 0x0000000000400000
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
@x64_image_entry = global i64 4198462, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [5 x i8] c"\69\31\32\38\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [7 x i8] c"\6f\68\65\78\31\36\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 2, align 8
@x64_diag_fn_addr = global [2 x i64] [i64 4198400, i64 4198462], align 8
@x64_diag_fn_size = global [2 x i64] [i64 62, i64 412], align 8
@x64_diag_fn_name = global [2 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\3e\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\e8\24\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\0a\00\09\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\da\01\00\00\00\00\00\00\da\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\00\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\00\21\00\00\00\00\00\00\00\31\40\00\00\00\00\00\00\31\40\00\00\00\00\00\00\02\00\00\00\00\00\00\20\03\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\74\fc\80\58\ff\f7\ff\4e\ff\4e\a8\69\3e\67\6a\75\e8\33\ae\b2", align 1
@x64_img_0_1 = private unnamed_addr constant [474 x i8] c"\8b\35\fe\22\00\00\b9\3c\00\00\00\48\89\f8\48\d3\e8\83\e0\0f\44\8d\40\30\8d\50\57\83\f8\09\44\89\c0\0f\47\c2\89\f2\88\82\20\33\40\00\83\c6\01\83\e9\04\83\f9\fc\75\d4\89\35\c7\22\00\00\c3\41\56\41\55\41\54\55\53\bd\00\20\40\00\bb\00\00\00\00\41\bc\cd\cc\cc\cc\e9\1b\01\00\00\49\0f\af\d0\48\0f\af\f0\48\8d\0c\32\49\f7\e0\48\01\ca\49\89\c5\49\89\d6\8b\05\8b\22\00\00\89\c2\c6\82\20\33\40\00\63\8d\48\01\89\da\49\0f\af\d4\48\c1\ea\23\8d\72\30\40\88\b1\20\33\40\00\8d\70\02\8d\0c\92\01\c9\89\da\29\ca\83\c2\30\88\96\20\33\40\00\8d\50\03\c6\82\20\33\40\00\20\83\c0\04\89\05\43\22\00\00\4c\89\f7\e8\37\ff\ff\ff\8b\05\35\22\00\00\89\c2\c6\82\20\33\40\00\20\83\c0\01\89\05\23\22\00\00\4c\89\ef\e8\17\ff\ff\ff\4c\3b\6d\00\0f\84\cb\00\00\00\83\05\06\22\00\00\01\8b\05\04\22\00\00\89\c2\c6\82\20\33\40\00\20\8d\50\01\c6\82\20\33\40\00\46\8d\50\02\c6\82\20\33\40\00\41\8d\50\03\c6\82\20\33\40\00\49\8d\50\04\c6\82\20\33\40\00\4c\83\c0\05\89\05\ca\21\00\00\8b\15\c4\21\00\00\89\d0\c6\80\20\33\40\00\0a\83\c2\01\89\15\b2\21\00\00\b8\01\00\00\00\89\d2\be\20\33\40\00\48\89\c7\0f\05\c7\05\97\21\00\00\00\00\00\00\48\83\c5\10\83\fb\10\74\57\89\df\83\c3\01\89\f8\48\c1\e0\05\48\8d\88\00\31\40\00\48\8b\90\08\31\40\00\48\8b\80\00\31\40\00\48\8b\71\18\4c\8b\41\10\83\ff\07\0f\86\b4\fe\ff\ff\49\0f\af\d0\48\0f\af\f0\48\8d\0c\32\49\f7\e0\48\01\ca\e9\af\fe\ff\ff\4c\3b\75\08\0f\85\2b\ff\ff\ff\e9\6d\ff\ff\ff\8b\3d\2d\21\00\00\b8\3c\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [256 x i8] c"\01\00\00\00\00\00\00\00\fe\ff\ff\ff\ff\ff\ff\ff\20\c6\f4\ab\eb\b3\04\de\ad\b4\ee\5b\fc\cf\d6\10\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\01\00\00\00\00\00\00\00\02\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\20\31\42\53\64\75\86\78\68\57\46\35\24\13\02\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\f1\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\20\c6\f4\ab\eb\b3\04\de\0f\63\fa\d5\f5\59\02\ef\00\00\00\00\00\00\00\00\f9\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\a6\04\1c\bf\8f\f9\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00", align 1
@x64_img_0_3 = private unnamed_addr constant [512 x i8] c"\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\10\32\54\76\98\ba\dc\fe\ef\cd\ab\89\67\45\23\01\22\22\22\22\22\22\22\22\11\11\11\11\11\11\11\11\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\03\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ef\cd\ab\89\67\45\23\01\10\32\54\76\98\ba\dc\fe\f0\f0\f0\f0\f0\f0\f0\f0\0f\0f\0f\0f\0f\0f\0f\0f\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\fd\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\05\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\32\54\76\98\ba\dc\fe\10\32\54\76\98\ba\dc\fe\22\22\22\22\22\22\22\22\11\11\11\11\11\11\11\11\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\07\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\cb\e5\c8\f9\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\32\09\01\00\00\00\00\00\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00", align 1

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
  %t3 = icmp ule i64 %width, 474
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 474, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 474, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 256, i1 false)
  %t4 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 12544
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t4, ptr align 1 @x64_img_0_3, i64 512, i1 false)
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
@x64_dispatch_addr = private constant [13 x i64] [
    i64 4198400,
    i64 4198411,
    i64 4198455,
    i64 4198462,
    i64 4198491,
    i64 4198509,
    i64 4198643,
    i64 4198714,
    i64 4198774,
    i64 4198823,
    i64 4198846,
    i64 4198856,
    i64 4198861
], align 8
@x64_dispatch_fn = private constant [13 x ptr] [
    ptr @x64_0000000000401000_ohex16,
    ptr @x64_0000000000401000_ohex16,
    ptr @x64_0000000000401000_ohex16,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start,
    ptr @x64_000000000040103e__start
], align 8
@x64_dispatch_kind = private constant [13 x i8] [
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
  %t3 = phi i64 [ 13, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [13 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [13 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [13 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_ohex16(ptr %st) {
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
    i64 4198411, label %L4198411
    i64 4198455, label %L4198455
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = add i64 0, 4207364
  %t22 = call ptr @x64_addr(i64 %t21, i64 4)
  call void @__x64_perm_read(i64 %t21, i64 4)
  %t23 = load volatile i32, ptr %t22, align 1
  %t24 = zext i32 %t23 to i64
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t26 = and i64 %t24, 4294967295
  store i64 %t26, ptr %t25
  %t27 = add i64 0, 60
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t29 = and i64 %t27, 4294967295
  store i64 %t29, ptr %t28
  br label %L4198411
L4198411:
  store i64 4198411, ptr %t1
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t31 = load i64, ptr %t30
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t31, ptr %t32
  %t33 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t34 = load i8, ptr %t33
  %t35 = zext i8 %t34 to i64
  %t36 = and i64 %t35, 63
  %t37 = icmp ne i64 %t36, 0
  %t38 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t39 = load i64, ptr %t38
  %t40 = lshr i64 %t39, %t36
  %t41 = sub i64 %t36, 1
  %t42 = and i64 %t41, 63
  %t43 = lshr i64 %t39, %t42
  %t44 = and i64 %t43, 1
  %t45 = icmp ne i64 %t44, 0
  %t46 = icmp slt i64 %t39, 0
  %t47 = icmp eq i64 %t36, 1
  %t48 = and i1 %t47, %t46
  %t49 = icmp eq i64 %t40, 0
  %t50 = icmp slt i64 %t40, 0
  %t51 = trunc i64 %t40 to i8
  %t52 = call i8 @llvm.ctpop.i8(i8 %t51)
  %t53 = and i8 %t52, 1
  %t54 = icmp eq i8 %t53, 0
  %t55 = load i64, ptr %t2
  %t56 = load i64, ptr %t2
  %t57 = and i64 %t56, -2246
  %t58 = select i1 %t49, i64 64, i64 0
  %t59 = select i1 %t50, i64 128, i64 0
  %t60 = select i1 %t48, i64 2048, i64 0
  %t61 = select i1 %t54, i64 4, i64 0
  %t62 = or i64 %t58, %t59
  %t63 = or i64 %t62, %t60
  %t64 = or i64 %t63, %t61
  %t65 = select i1 %t45, i64 1, i64 0
  %t66 = or i64 %t64, %t65
  %t67 = or i64 %t66, %t57
  store i64 %t67, ptr %t2
  %t68 = load i64, ptr %t2
  %t69 = select i1 %t37, i64 %t68, i64 %t55
  store i64 %t69, ptr %t2
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t40, ptr %t70
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t72 = load i32, ptr %t71
  %t73 = zext i32 %t72 to i64
  %t74 = add i64 0, 15
  %t75 = trunc i64 %t73 to i32
  %t76 = trunc i64 %t74 to i32
  %t77 = and i32 %t75, %t76
  %t78 = icmp eq i32 %t77, 0
  %t79 = icmp slt i32 %t77, 0
  %t80 = icmp eq i1 true, false
  %t81 = icmp eq i1 true, false
  %t82 = trunc i32 %t77 to i8
  %t83 = call i8 @llvm.ctpop.i8(i8 %t82)
  %t84 = and i8 %t83, 1
  %t85 = icmp eq i8 %t84, 0
  %t86 = load i64, ptr %t2
  %t87 = and i64 %t86, -2246
  %t88 = select i1 %t78, i64 64, i64 0
  %t89 = select i1 %t79, i64 128, i64 0
  %t90 = select i1 %t81, i64 2048, i64 0
  %t91 = select i1 %t85, i64 4, i64 0
  %t92 = or i64 %t88, %t89
  %t93 = or i64 %t92, %t90
  %t94 = or i64 %t93, %t91
  %t95 = select i1 %t80, i64 1, i64 0
  %t96 = or i64 %t94, %t95
  %t97 = or i64 %t96, %t87
  store i64 %t97, ptr %t2
  %t98 = zext i32 %t77 to i64
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t100 = and i64 %t98, 4294967295
  store i64 %t100, ptr %t99
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t102 = load i64, ptr %t101
  %t103 = add i64 %t102, 48
  %t104 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t105 = and i64 %t103, 4294967295
  store i64 %t105, ptr %t104
  %t106 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t107 = load i64, ptr %t106
  %t108 = add i64 %t107, 87
  %t109 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t110 = and i64 %t108, 4294967295
  store i64 %t110, ptr %t109
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t112 = load i32, ptr %t111
  %t113 = zext i32 %t112 to i64
  %t114 = add i64 0, 9
  %t115 = trunc i64 %t113 to i32
  %t116 = trunc i64 %t114 to i32
  %t117 = sub i32 %t115, %t116
  %t118 = icmp ult i32 %t115, %t116
  %t119 = icmp eq i32 %t117, 0
  %t120 = icmp slt i32 %t117, 0
  %t121 = xor i32 %t115, %t116
  %t122 = xor i32 %t115, %t117
  %t123 = and i32 %t121, %t122
  %t124 = icmp slt i32 %t123, 0
  %t125 = trunc i32 %t117 to i8
  %t126 = call i8 @llvm.ctpop.i8(i8 %t125)
  %t127 = and i8 %t126, 1
  %t128 = icmp eq i8 %t127, 0
  %t129 = load i64, ptr %t2
  %t130 = and i64 %t129, -2246
  %t131 = select i1 %t119, i64 64, i64 0
  %t132 = select i1 %t120, i64 128, i64 0
  %t133 = select i1 %t124, i64 2048, i64 0
  %t134 = select i1 %t128, i64 4, i64 0
  %t135 = or i64 %t131, %t132
  %t136 = or i64 %t135, %t133
  %t137 = or i64 %t136, %t134
  %t138 = select i1 %t118, i64 1, i64 0
  %t139 = or i64 %t137, %t138
  %t140 = or i64 %t139, %t130
  store i64 %t140, ptr %t2
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t142 = load i32, ptr %t141
  %t143 = zext i32 %t142 to i64
  %t144 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t145 = and i64 %t143, 4294967295
  store i64 %t145, ptr %t144
  %t146 = load i64, ptr %t2
  %t147 = and i64 %t146, 64
  %t148 = icmp ne i64 %t147, 0
  %t149 = load i64, ptr %t2
  %t150 = and i64 %t149, 1
  %t151 = icmp ne i64 %t150, 0
  %t152 = or i1 %t151, %t148
  %t153 = xor i1 %t152, true
  %t154 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t155 = load i64, ptr %t154
  %t156 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t157 = load i32, ptr %t156
  %t158 = zext i32 %t157 to i64
  %t159 = and i64 %t155, 4294967295
  %t160 = and i64 %t158, 4294967295
  %t161 = select i1 %t153, i64 %t160, i64 %t159
  %t162 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t163 = and i64 %t161, 4294967295
  store i64 %t163, ptr %t162
  %t164 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t165 = load i32, ptr %t164
  %t166 = zext i32 %t165 to i64
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t168 = and i64 %t166, 4294967295
  store i64 %t168, ptr %t167
  %t169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t170 = load i8, ptr %t169
  %t171 = zext i8 %t170 to i64
  %t172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t173 = load i64, ptr %t172
  %t174 = add i64 %t173, 4207392
  %t175 = add i64 0, 1
  %t176 = call ptr @x64_store_addr(ptr %st, i64 %t174, i64 %t175)
  call void @__x64_perm_write(i64 %t174, i64 %t175)
  %t177 = trunc i64 %t171 to i8
  store volatile i8 %t177, ptr %t176, align 1
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t179 = load i32, ptr %t178
  %t180 = zext i32 %t179 to i64
  %t181 = add i64 0, 1
  %t182 = trunc i64 %t180 to i32
  %t183 = trunc i64 %t181 to i32
  %t184 = add i32 %t182, %t183
  %t185 = icmp ult i32 %t184, %t182
  %t186 = icmp eq i32 %t184, 0
  %t187 = icmp slt i32 %t184, 0
  %t188 = xor i32 %t182, %t184
  %t189 = xor i32 %t183, %t184
  %t190 = and i32 %t188, %t189
  %t191 = icmp slt i32 %t190, 0
  %t192 = trunc i32 %t184 to i8
  %t193 = call i8 @llvm.ctpop.i8(i8 %t192)
  %t194 = and i8 %t193, 1
  %t195 = icmp eq i8 %t194, 0
  %t196 = load i64, ptr %t2
  %t197 = and i64 %t196, -2246
  %t198 = select i1 %t186, i64 64, i64 0
  %t199 = select i1 %t187, i64 128, i64 0
  %t200 = select i1 %t191, i64 2048, i64 0
  %t201 = select i1 %t195, i64 4, i64 0
  %t202 = or i64 %t198, %t199
  %t203 = or i64 %t202, %t200
  %t204 = or i64 %t203, %t201
  %t205 = select i1 %t185, i64 1, i64 0
  %t206 = or i64 %t204, %t205
  %t207 = or i64 %t206, %t197
  store i64 %t207, ptr %t2
  %t208 = zext i32 %t184 to i64
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t210 = and i64 %t208, 4294967295
  store i64 %t210, ptr %t209
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t212 = load i32, ptr %t211
  %t213 = zext i32 %t212 to i64
  %t214 = add i64 0, 4
  %t215 = trunc i64 %t213 to i32
  %t216 = trunc i64 %t214 to i32
  %t217 = sub i32 %t215, %t216
  %t218 = icmp ult i32 %t215, %t216
  %t219 = icmp eq i32 %t217, 0
  %t220 = icmp slt i32 %t217, 0
  %t221 = xor i32 %t215, %t216
  %t222 = xor i32 %t215, %t217
  %t223 = and i32 %t221, %t222
  %t224 = icmp slt i32 %t223, 0
  %t225 = trunc i32 %t217 to i8
  %t226 = call i8 @llvm.ctpop.i8(i8 %t225)
  %t227 = and i8 %t226, 1
  %t228 = icmp eq i8 %t227, 0
  %t229 = load i64, ptr %t2
  %t230 = and i64 %t229, -2246
  %t231 = select i1 %t219, i64 64, i64 0
  %t232 = select i1 %t220, i64 128, i64 0
  %t233 = select i1 %t224, i64 2048, i64 0
  %t234 = select i1 %t228, i64 4, i64 0
  %t235 = or i64 %t231, %t232
  %t236 = or i64 %t235, %t233
  %t237 = or i64 %t236, %t234
  %t238 = select i1 %t218, i64 1, i64 0
  %t239 = or i64 %t237, %t238
  %t240 = or i64 %t239, %t230
  store i64 %t240, ptr %t2
  %t241 = zext i32 %t217 to i64
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t243 = and i64 %t241, 4294967295
  store i64 %t243, ptr %t242
  %t244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t245 = load i32, ptr %t244
  %t246 = zext i32 %t245 to i64
  %t247 = add i64 0, 18446744073709551612
  %t248 = trunc i64 %t246 to i32
  %t249 = trunc i64 %t247 to i32
  %t250 = sub i32 %t248, %t249
  %t251 = icmp ult i32 %t248, %t249
  %t252 = icmp eq i32 %t250, 0
  %t253 = icmp slt i32 %t250, 0
  %t254 = xor i32 %t248, %t249
  %t255 = xor i32 %t248, %t250
  %t256 = and i32 %t254, %t255
  %t257 = icmp slt i32 %t256, 0
  %t258 = trunc i32 %t250 to i8
  %t259 = call i8 @llvm.ctpop.i8(i8 %t258)
  %t260 = and i8 %t259, 1
  %t261 = icmp eq i8 %t260, 0
  %t262 = load i64, ptr %t2
  %t263 = and i64 %t262, -2246
  %t264 = select i1 %t252, i64 64, i64 0
  %t265 = select i1 %t253, i64 128, i64 0
  %t266 = select i1 %t257, i64 2048, i64 0
  %t267 = select i1 %t261, i64 4, i64 0
  %t268 = or i64 %t264, %t265
  %t269 = or i64 %t268, %t266
  %t270 = or i64 %t269, %t267
  %t271 = select i1 %t251, i64 1, i64 0
  %t272 = or i64 %t270, %t271
  %t273 = or i64 %t272, %t263
  store i64 %t273, ptr %t2
  %t274 = load i64, ptr %t2
  %t275 = and i64 %t274, 64
  %t276 = icmp ne i64 %t275, 0
  %t277 = xor i1 %t276, true
  br i1 %t277, label %L4198411, label %L4198455
L4198455:
  store i64 4198455, ptr %t1
  %t278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t279 = load i32, ptr %t278
  %t280 = zext i32 %t279 to i64
  %t281 = add i64 0, 4207364
  %t282 = add i64 0, 4
  %t283 = call ptr @x64_store_addr(ptr %st, i64 %t281, i64 %t282)
  call void @__x64_perm_write(i64 %t281, i64 %t282)
  %t284 = trunc i64 %t280 to i32
  store volatile i32 %t284, ptr %t283, align 1
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t286 = load i64, ptr %t285
  %t287 = icmp eq i64 %t286, 0
  br i1 %t287, label %x64flat288, label %x64frame288
x64flat288:
  ret void
x64frame288:
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t290 = load i64, ptr %t289
  %t291 = call ptr @x64_addr(i64 %t290, i64 8)
  call void @__x64_perm_read(i64 %t290, i64 8)
  %t292 = load volatile i64, ptr %t291, align 1
  %t293 = icmp eq i64 %t292, %t286
  %t294 = icmp eq i64 %t286, -1
  %t295 = or i1 %t293, %t294
  br i1 %t295, label %x64ok296, label %x64bad296
x64bad296:
  call void @__x64_trap(i64 4198461, i64 8)
  unreachable
x64ok296:
  %t297 = add i64 %t290, 8
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t297, ptr %t298
  %t299 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t292, ptr %t299
  ret void
}
define internal void @x64_000000000040103e__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198462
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
  call void @__x64_trap(i64 4198462, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198462, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198462 [
    i64 4198491, label %L4198491
    i64 4198509, label %L4198509
    i64 4198643, label %L4198643
    i64 4198714, label %L4198714
    i64 4198774, label %L4198774
    i64 4198823, label %L4198823
    i64 4198846, label %L4198846
    i64 4198856, label %L4198856
    i64 4198861, label %L4198861
  ]
L4198462:
  store i64 4198462, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 14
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
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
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
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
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
  %t45 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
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
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t54 = load i64, ptr %t53
  %t55 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t56 = load i64, ptr %t55
  %t57 = sub i64 %t56, 8
  %t58 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t57, ptr %t58
  %t59 = add i64 0, 8
  %t60 = call ptr @x64_store_addr(ptr %st, i64 %t57, i64 %t59)
  call void @__x64_perm_write(i64 %t57, i64 %t59)
  store volatile i64 %t54,
 ptr %t60, align 1
  %t61 = add i64 0, 4202496
  %t62 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t63 = and i64 %t61, 4294967295
  store i64 %t63, ptr %t62
  %t64 = add i64 0, 0
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t66 = and i64 %t64, 4294967295
  store i64 %t66, ptr %t65
  %t67 = add i64 0, 18446744072850558157
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t69 = and i64 %t67, 4294967295
  store i64 %t69, ptr %t68
  br label %L4198774
L4198491:
  store i64 4198491, ptr %t1
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t71 = load i64, ptr %t70
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t73 = load i64, ptr %t72
  %t74 = sext i64 %t71 to i128
  %t75 = sext i64 %t73 to i128
  %t76 = mul i128 %t74, %t75
  %t77 = trunc i128 %t76 to i64
  %t78 = sext i64 %t77 to i128
  %t79 = icmp ne i128 %t76, %t78
  %t80 = icmp eq i64 %t77, 0
  %t81 = icmp slt i64 %t77, 0
  %t82 = trunc i64 %t77 to i8
  %t83 = call i8 @llvm.ctpop.i8(i8 %t82)
  %t84 = and i8 %t83, 1
  %t85 = icmp eq i8 %t84, 0
  %t86 = load i64, ptr %t2
  %t87 = and i64 %t86, -2246
  %t88 = select i1 %t80, i64 64, i64 0
  %t89 = select i1 %t81, i64 128, i64 0
  %t90 = select i1 %t79, i64 2048, i64 0
  %t91 = select i1 %t85, i64 4, i64 0
  %t92 = or i64 %t88, %t89
  %t93 = or i64 %t92, %t90
  %t94 = or i64 %t93, %t91
  %t95 = select i1 %t79, i64 1, i64 0
  %t96 = or i64 %t94, %t95
  %t97 = or i64 %t96, %t87
  store i64 %t97, ptr %t2
  %t98 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t77, ptr %t98
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t100 = load i64, ptr %t99
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t102 = load i64, ptr %t101
  %t103 = sext i64 %t100 to i128
  %t104 = sext i64 %t102 to i128
  %t105 = mul i128 %t103, %t104
  %t106 = trunc i128 %t105 to i64
  %t107 = sext i64 %t106 to i128
  %t108 = icmp ne i128 %t105, %t107
  %t109 = icmp eq i64 %t106, 0
  %t110 = icmp slt i64 %t106, 0
  %t111 = trunc i64 %t106 to i8
  %t112 = call i8 @llvm.ctpop.i8(i8 %t111)
  %t113 = and i8 %t112, 1
  %t114 = icmp eq i8 %t113, 0
  %t115 = load i64, ptr %t2
  %t116 = and i64 %t115, -2246
  %t117 = select i1 %t109, i64 64, i64 0
  %t118 = select i1 %t110, i64 128, i64 0
  %t119 = select i1 %t108, i64 2048, i64 0
  %t120 = select i1 %t114, i64 4, i64 0
  %t121 = or i64 %t117, %t118
  %t122 = or i64 %t121, %t119
  %t123 = or i64 %t122, %t120
  %t124 = select i1 %t108, i64 1, i64 0
  %t125 = or i64 %t123, %t124
  %t126 = or i64 %t125, %t116
  store i64 %t126, ptr %t2
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t106, ptr %t127
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t129 = load i64, ptr %t128
  %t130 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t131 = load i64, ptr %t130
  %t132 = add i64 %t129, %t131
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t132, ptr %t133
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t135 = load i64, ptr %t134
  %t136 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t137 = load i64, ptr %t136
  %t138 = zext i64 %t135 to i128
  %t139 = zext i64 %t137 to i128
  %t140 = mul i128 %t138, %t139
  %t141 = trunc i128 %t140 to i64
  %t142 = lshr i128 %t140, 64
  %t143 = trunc i128 %t142 to i64
  %t144 = icmp ne i64 %t143, 0
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t141, ptr %t145
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t143, ptr %t146
  %t147 = icmp eq i64 %t141, 0
  %t148 = icmp slt i64 %t141, 0
  %t149 = trunc i64 %t141 to i8
  %t150 = call i8 @llvm.ctpop.i8(i8 %t149)
  %t151 = and i8 %t150, 1
  %t152 = icmp eq i8 %t151, 0
  %t153 = load i64, ptr %t2
  %t154 = and i64 %t153, -2246
  %t155 = select i1 %t147, i64 64, i64 0
  %t156 = select i1 %t148, i64 128, i64 0
  %t157 = select i1 %t144, i64 2048, i64 0
  %t158 = select i1 %t152, i64 4, i64 0
  %t159 = or i64 %t155, %t156
  %t160 = or i64 %t159, %t157
  %t161 = or i64 %t160, %t158
  %t162 = select i1 %t144, i64 1, i64 0
  %t163 = or i64 %t161, %t162
  %t164 = or i64 %t163, %t154
  store i64 %t164, ptr %t2
  %t165 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t166 = load i64, ptr %t165
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t168 = load i64, ptr %t167
  %t169 = add i64 %t166, %t168
  %t170 = icmp ult i64 %t169, %t166
  %t171 = icmp eq i64 %t169, 0
  %t172 = icmp slt i64 %t169, 0
  %t173 = xor i64 %t166, %t169
  %t174 = xor i64 %t168, %t169
  %t175 = and i64 %t173, %t174
  %t176 = icmp slt i64 %t175, 0
  %t177 = trunc i64 %t169 to i8
  %t178 = call i8 @llvm.ctpop.i8(i8 %t177)
  %t179 = and i8 %t178, 1
  %t180 = icmp eq i8 %t179, 0
  %t181 = load i64, ptr %t2
  %t182 = and i64 %t181, -2246
  %t183 = select i1 %t171, i64 64, i64 0
  %t184 = select i1 %t172, i64 128, i64 0
  %t185 = select i1 %t176, i64 2048, i64 0
  %t186 = select i1 %t180, i64 4, i64 0
  %t187 = or i64 %t183, %t184
  %t188 = or i64 %t187, %t185
  %t189 = or i64 %t188, %t186
  %t190 = select i1 %t170, i64 1, i64 0
  %t191 = or i64 %t189, %t190
  %t192 = or i64 %t191, %t182
  store i64 %t192, ptr %t2
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t169, ptr %t193
  br label %L4198509
L4198509:
  store i64 4198509, ptr %t1
  %t194 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t195 = load i64, ptr %t194
  %t196 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  store i64 %t195, ptr %t196
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t198 = load i64, ptr %t197
  %t199 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 14
  store i64 %t198, ptr %t199
  %t200 = add i64 0, 4207364
  %t201 = call ptr @x64_addr(i64 %t200, i64 4)
  call void @__x64_perm_read(i64 %t200, i64 4)
  %t202 = load volatile i32, ptr %t201, align 1
  %t203 = zext i32 %t202 to i64
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t205 = and i64 %t203, 4294967295
  store i64 %t205, ptr %t204
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t207 = load i32, ptr %t206
  %t208 = zext i32 %t207 to i64
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t210 = and i64 %t208, 4294967295
  store i64 %t210, ptr %t209
  %t211 = add i64 0, 99
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t213 = load i64, ptr %t212
  %t214 = add i64 %t213, 4207392
  %t215 = add i64 0, 1
  %t216 = call ptr @x64_store_addr(ptr %st, i64 %t214, i64 %t215)
  call void @__x64_perm_write(i64 %t214, i64 %t215)
  %t217 = trunc i64 %t211 to i8
  store volatile i8 %t217, ptr %t216, align 1
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t219 = load i64, ptr %t218
  %t220 = add i64 %t219, 1
  %t221 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t222 = and i64 %t220, 4294967295
  store i64 %t222, ptr %t221
  %t223 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t224 = load i32, ptr %t223
  %t225 = zext i32 %t224 to i64
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t227 = and i64 %t225, 4294967295
  store i64 %t227, ptr %t226
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t229 = load i64, ptr %t228
  %t230 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t231 = load i64, ptr %t230
  %t232 = sext i64 %t229 to i128
  %t233 = sext i64 %t231 to i128
  %t234 = mul i128 %t232, %t233
  %t235 = trunc i128 %t234 to i64
  %t236 = sext i64 %t235 to i128
  %t237 = icmp ne i128 %t234, %t236
  %t238 = icmp eq i64 %t235, 0
  %t239 = icmp slt i64 %t235, 0
  %t240 = trunc i64 %t235 to i8
  %t241 = call i8 @llvm.ctpop.i8(i8 %t240)
  %t242 = and i8 %t241, 1
  %t243 = icmp eq i8 %t242, 0
  %t244 = load i64, ptr %t2
  %t245 = and i64 %t244, -2246
  %t246 = select i1 %t238, i64 64, i64 0
  %t247 = select i1 %t239, i64 128, i64 0
  %t248 = select i1 %t237, i64 2048, i64 0
  %t249 = select i1 %t243, i64 4, i64 0
  %t250 = or i64 %t246, %t247
  %t251 = or i64 %t250, %t248
  %t252 = or i64 %t251, %t249
  %t253 = select i1 %t237, i64 1, i64 0
  %t254 = or i64 %t252, %t253
  %t255 = or i64 %t254, %t245
  store i64 %t255, ptr %t2
  %t256 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t235, ptr %t256
  %t257 = add i64 0, 35
  %t258 = and i64 %t257, 63
  %t259 = icmp ne i64 %t258, 0
  %t260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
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
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t262, ptr %t292
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t294 = load i64, ptr %t293
  %t295 = add i64 %t294, 48
  %t296 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t297 = and i64 %t295, 4294967295
  store i64 %t297, ptr %t296
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t299 = load i8, ptr %t298
  %t300 = zext i8 %t299 to i64
  %t301 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t302 = load i64, ptr %t301
  %t303 = add i64 %t302, 4207392
  %t304 = add i64 0, 1
  %t305 = call ptr @x64_store_addr(ptr %st, i64 %t303, i64 %t304)
  call void @__x64_perm_write(i64 %t303, i64 %t304)
  %t306 = trunc i64 %t300 to i8
  store volatile i8 %t306, ptr %t305, align 1
  %t307 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t308 = load i64, ptr %t307
  %t309 = add i64 %t308, 2
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t311 = and i64 %t309, 4294967295
  store i64 %t311, ptr %t310
  %t312 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t313 = load i64, ptr %t312
  %t314 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t315 = load i64, ptr %t314
  %t316 = mul i64 %t315, 4
  %t317 = add i64 %t313, %t316
  %t318 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t319 = and i64 %t317, 4294967295
  store i64 %t319, ptr %t318
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t321 = load i32, ptr %t320
  %t322 = zext i32 %t321 to i64
  %t323 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t324 = load i32, ptr %t323
  %t325 = zext i32 %t324 to i64
  %t326 = trunc i64 %t322 to i32
  %t327 = trunc i64 %t325 to i32
  %t328 = add i32 %t326, %t327
  %t329 = icmp ult i32 %t328, %t326
  %t330 = icmp eq i32 %t328, 0
  %t331 = icmp slt i32 %t328, 0
  %t332 = xor i32 %t326, %t328
  %t333 = xor i32 %t327, %t328
  %t334 = and i32 %t332, %t333
  %t335 = icmp slt i32 %t334, 0
  %t336 = trunc i32 %t328 to i8
  %t337 = call i8 @llvm.ctpop.i8(i8 %t336)
  %t338 = and i8 %t337, 1
  %t339 = icmp eq i8 %t338, 0
  %t340 = load i64, ptr %t2
  %t341 = and i64 %t340, -2246
  %t342 = select i1 %t330, i64 64, i64 0
  %t343 = select i1 %t331, i64 128, i64 0
  %t344 = select i1 %t335, i64 2048, i64 0
  %t345 = select i1 %t339, i64 4, i64 0
  %t346 = or i64 %t342, %t343
  %t347 = or i64 %t346, %t344
  %t348 = or i64 %t347, %t345
  %t349 = select i1 %t329, i64 1, i64 0
  %t350 = or i64 %t348, %t349
  %t351 = or i64 %t350, %t341
  store i64 %t351, ptr %t2
  %t352 = zext i32 %t328 to i64
  %t353 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t354 = and i64 %t352, 4294967295
  store i64 %t354, ptr %t353
  %t355 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t356 = load i32, ptr %t355
  %t357 = zext i32 %t356 to i64
  %t358 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t359 = and i64 %t357, 4294967295
  store i64 %t359, ptr %t358
  %t360 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t361 = load i32, ptr %t360
  %t362 = zext i32 %t361 to i64
  %t363 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t364 = load i32, ptr %t363
  %t365 = zext i32 %t364 to i64
  %t366 = trunc i64 %t362 to i32
  %t367 = trunc i64 %t365 to i32
  %t368 = sub i32 %t366, %t367
  %t369 = icmp ult i32 %t366, %t367
  %t370 = icmp eq i32 %t368, 0
  %t371 = icmp slt i32 %t368, 0
  %t372 = xor i32 %t366, %t367
  %t373 = xor i32 %t366, %t368
  %t374 = and i32 %t372, %t373
  %t375 = icmp slt i32 %t374, 0
  %t376 = trunc i32 %t368 to i8
  %t377 = call i8 @llvm.ctpop.i8(i8 %t376)
  %t378 = and i8 %t377, 1
  %t379 = icmp eq i8 %t378, 0
  %t380 = load i64, ptr %t2
  %t381 = and i64 %t380, -2246
  %t382 = select i1 %t370, i64 64, i64 0
  %t383 = select i1 %t371, i64 128, i64 0
  %t384 = select i1 %t375, i64 2048, i64 0
  %t385 = select i1 %t379, i64 4, i64 0
  %t386 = or i64 %t382, %t383
  %t387 = or i64 %t386, %t384
  %t388 = or i64 %t387, %t385
  %t389 = select i1 %t369, i64 1, i64 0
  %t390 = or i64 %t388, %t389
  %t391 = or i64 %t390, %t381
  store i64 %t391, ptr %t2
  %t392 = zext i32 %t368 to i64
  %t393 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t394 = and i64 %t392, 4294967295
  store i64 %t394, ptr %t393
  %t395 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t396 = load i32, ptr %t395
  %t397 = zext i32 %t396 to i64
  %t398 = add i64 0, 48
  %t399 = trunc i64 %t397 to i32
  %t400 = trunc i64 %t398 to i32
  %t401 = add i32 %t399, %t400
  %t402 = icmp ult i32 %t401, %t399
  %t403 = icmp eq i32 %t401, 0
  %t404 = icmp slt i32 %t401, 0
  %t405 = xor i32 %t399, %t401
  %t406 = xor i32 %t400, %t401
  %t407 = and i32 %t405, %t406
  %t408 = icmp slt i32 %t407, 0
  %t409 = trunc i32 %t401 to i8
  %t410 = call i8 @llvm.ctpop.i8(i8 %t409)
  %t411 = and i8 %t410, 1
  %t412 = icmp eq i8 %t411, 0
  %t413 = load i64, ptr %t2
  %t414 = and i64 %t413, -2246
  %t415 = select i1 %t403, i64 64, i64 0
  %t416 = select i1 %t404, i64 128, i64 0
  %t417 = select i1 %t408, i64 2048, i64 0
  %t418 = select i1 %t412, i64 4, i64 0
  %t419 = or i64 %t415, %t416
  %t420 = or i64 %t419, %t417
  %t421 = or i64 %t420, %t418
  %t422 = select i1 %t402, i64 1, i64 0
  %t423 = or i64 %t421, %t422
  %t424 = or i64 %t423, %t414
  store i64 %t424, ptr %t2
  %t425 = zext i32 %t401 to i64
  %t426 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t427 = and i64 %t425, 4294967295
  store i64 %t427, ptr %t426
  %t428 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t429 = load i8, ptr %t428
  %t430 = zext i8 %t429 to i64
  %t431 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t432 = load i64, ptr %t431
  %t433 = add i64 %t432, 4207392
  %t434 = add i64 0, 1
  %t435 = call ptr @x64_store_addr(ptr %st, i64 %t433, i64 %t434)
  call void @__x64_perm_write(i64 %t433, i64 %t434)
  %t436 = trunc i64 %t430 to i8
  store volatile i8 %t436, ptr %t435, align 1
  %t437 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t438 = load i64, ptr %t437
  %t439 = add i64 %t438, 3
  %t440 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t441 = and i64 %t439, 4294967295
  store i64 %t441, ptr %t440
  %t442 = add i64 0, 32
  %t443 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t444 = load i64, ptr %t443
  %t445 = add i64 %t444, 4207392
  %t446 = add i64 0, 1
  %t447 = call ptr @x64_store_addr(ptr %st, i64 %t445, i64 %t446)
  call void @__x64_perm_write(i64 %t445, i64 %t446)
  %t448 = trunc i64 %t442 to i8
  store volatile i8 %t448, ptr %t447, align 1
  %t449 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t450 = load i32, ptr %t449
  %t451 = zext i32 %t450 to i64
  %t452 = add i64 0, 4
  %t453 = trunc i64 %t451 to i32
  %t454 = trunc i64 %t452 to i32
  %t455 = add i32 %t453, %t454
  %t456 = icmp ult i32 %t455, %t453
  %t457 = icmp eq i32 %t455, 0
  %t458 = icmp slt i32 %t455, 0
  %t459 = xor i32 %t453, %t455
  %t460 = xor i32 %t454, %t455
  %t461 = and i32 %t459, %t460
  %t462 = icmp slt i32 %t461, 0
  %t463 = trunc i32 %t455 to i8
  %t464 = call i8 @llvm.ctpop.i8(i8 %t463)
  %t465 = and i8 %t464, 1
  %t466 = icmp eq i8 %t465, 0
  %t467 = load i64, ptr %t2
  %t468 = and i64 %t467, -2246
  %t469 = select i1 %t457, i64 64, i64 0
  %t470 = select i1 %t458, i64 128, i64 0
  %t471 = select i1 %t462, i64 2048, i64 0
  %t472 = select i1 %t466, i64 4, i64 0
  %t473 = or i64 %t469, %t470
  %t474 = or i64 %t473, %t471
  %t475 = or i64 %t474, %t472
  %t476 = select i1 %t456, i64 1, i64 0
  %t477 = or i64 %t475, %t476
  %t478 = or i64 %t477, %t468
  store i64 %t478, ptr %t2
  %t479 = zext i32 %t455 to i64
  %t480 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t481 = and i64 %t479, 4294967295
  store i64 %t481, ptr %t480
  %t482 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t483 = load i32, ptr %t482
  %t484 = zext i32 %t483 to i64
  %t485 = add i64 0, 4207364
  %t486 = add i64 0, 4
  %t487 = call ptr @x64_store_addr(ptr %st, i64 %t485, i64 %t486)
  call void @__x64_perm_write(i64 %t485, i64 %t486)
  %t488 = trunc i64 %t484 to i32
  store volatile i32 %t488, ptr %t487, align 1
  %t489 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 14
  %t490 = load i64, ptr %t489
  %t491 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t490, ptr %t491
  %t492 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t493 = load i64, ptr %t492
  %t494 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t495 = load i64, ptr %t494
  %t496 = sub i64 %t495, 8
  %t497 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t496, ptr %t497
  %t498 = add i64 0, 8
  %t499 = call ptr @x64_store_addr(ptr %st, i64 %t496, i64 %t498)
  call void @__x64_perm_write(i64 %t496, i64 %t498)
  %t500 = add i64 0, 4198601
  store volatile i64 %t500, ptr %t499, align 1
  %t501 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t500, ptr %t501
  %t502 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t502
  call void @x64_0000000000401000_ohex16(ptr %st)
  %t503 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t493, ptr %t503
  %t504 = add i64 0, 4207364
  %t505 = call ptr @x64_addr(i64 %t504, i64 4)
  call void @__x64_perm_read(i64 %t504, i64 4)
  %t506 = load volatile i32, ptr %t505, align 1
  %t507 = zext i32 %t506 to i64
  %t508 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t509 = and i64 %t507, 4294967295
  store i64 %t509, ptr %t508
  %t510 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t511 = load i32, ptr %t510
  %t512 = zext i32 %t511 to i64
  %t513 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t514 = and i64 %t512, 4294967295
  store i64 %t514, ptr %t513
  %t515 = add i64 0, 32
  %t516 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t517 = load i64, ptr %t516
  %t518 = add i64 %t517, 4207392
  %t519 = add i64 0, 1
  %t520 = call ptr @x64_store_addr(ptr %st, i64 %t518, i64 %t519)
  call void @__x64_perm_write(i64 %t518, i64 %t519)
  %t521 = trunc i64 %t515 to i8
  store volatile i8 %t521, ptr %t520, align 1
  %t522 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t523 = load i32, ptr %t522
  %t524 = zext i32 %t523 to i64
  %t525 = add i64 0, 1
  %t526 = trunc i64 %t524 to i32
  %t527 = trunc i64 %t525 to i32
  %t528 = add i32 %t526, %t527
  %t529 = icmp ult i32 %t528, %t526
  %t530 = icmp eq i32 %t528, 0
  %t531 = icmp slt i32 %t528, 0
  %t532 = xor i32 %t526, %t528
  %t533 = xor i32 %t527, %t528
  %t534 = and i32 %t532, %t533
  %t535 = icmp slt i32 %t534, 0
  %t536 = trunc i32 %t528 to i8
  %t537 = call i8 @llvm.ctpop.i8(i8 %t536)
  %t538 = and i8 %t537, 1
  %t539 = icmp eq i8 %t538, 0
  %t540 = load i64, ptr %t2
  %t541 = and i64 %t540, -2246
  %t542 = select i1 %t530, i64 64, i64 0
  %t543 = select i1 %t531, i64 128, i64 0
  %t544 = select i1 %t535, i64 2048, i64 0
  %t545 = select i1 %t539, i64 4, i64 0
  %t546 = or i64 %t542, %t543
  %t547 = or i64 %t546, %t544
  %t548 = or i64 %t547, %t545
  %t549 = select i1 %t529, i64 1, i64 0
  %t550 = or i64 %t548, %t549
  %t551 = or i64 %t550, %t541
  store i64 %t551, ptr %t2
  %t552 = zext i32 %t528 to i64
  %t553 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t554 = and i64 %t552, 4294967295
  store i64 %t554, ptr %t553
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t556 = load i32, ptr %t555
  %t557 = zext i32 %t556 to i64
  %t558 = add i64 0, 4207364
  %t559 = add i64 0, 4
  %t560 = call ptr @x64_store_addr(ptr %st, i64 %t558, i64 %t559)
  call void @__x64_perm_write(i64 %t558, i64 %t559)
  %t561 = trunc i64 %t557 to i32
  store volatile i32 %t561, ptr %t560, align 1
  %t562 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t563 = load i64, ptr %t562
  %t564 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t563, ptr %t564
  %t565 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t566 = load i64, ptr %t565
  %t567 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t568 = load i64, ptr %t567
  %t569 = sub i64 %t568, 8
  %t570 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t569, ptr %t570
  %t571 = add i64 0, 8
  %t572 = call ptr @x64_store_addr(ptr %st, i64 %t569, i64 %t571)
  call void @__x64_perm_write(i64 %t569, i64 %t571)
  %t573 = add i64 0, 4198633
  store volatile i64 %t573, ptr %t572, align 1
  %t574 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t573, ptr %t574
  %t575 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t575
  call void @x64_0000000000401000_ohex16(ptr %st)
  %t576 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t566, ptr %t576
  %t577 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t578 = load i64, ptr %t577
  %t579 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t580 = load i64, ptr %t579
  %t581 = call ptr @x64_addr(i64 %t580, i64 8)
  call void @__x64_perm_read(i64 %t580, i64 8)
  %t582 = load volatile i64, ptr %t581, align 1
  %t583 = sub i64 %t578, %t582
  %t584 = icmp ult i64 %t578, %t582
  %t585 = icmp eq i64 %t583, 0
  %t586 = icmp slt i64 %t583, 0
  %t587 = xor i64 %t578, %t582
  %t588 = xor i64 %t578, %t583
  %t589 = and i64 %t587, %t588
  %t590 = icmp slt i64 %t589, 0
  %t591 = trunc i64 %t583 to i8
  %t592 = call i8 @llvm.ctpop.i8(i8 %t591)
  %t593 = and i8 %t592, 1
  %t594 = icmp eq i8 %t593, 0
  %t595 = load i64, ptr %t2
  %t596 = and i64 %t595, -2246
  %t597 = select i1 %t585, i64 64, i64 0
  %t598 = select i1 %t586, i64 128, i64 0
  %t599 = select i1 %t590, i64 2048, i64 0
  %t600 = select i1 %t594, i64 4, i64 0
  %t601 = or i64 %t597, %t598
  %t602 = or i64 %t601, %t599
  %t603 = or i64 %t602, %t600
  %t604 = select i1 %t584, i64 1, i64 0
  %t605 = or i64 %t603, %t604
  %t606 = or i64 %t605, %t596
  store i64 %t606, ptr %t2
  %t607 = load i64, ptr %t2
  %t608 = and i64 %t607, 64
  %t609 = icmp ne i64 %t608, 0
  br i1 %t609, label %L4198846, label %L4198643
L4198643:
  store i64 4198643, ptr %t1
  %t610 = add i64 0, 4207360
  %t611 = call ptr @x64_addr(i64 %t610, i64 4)
  call void @__x64_perm_read(i64 %t610, i64 4)
  %t612 = load volatile i32, ptr %t611, align 1
  %t613 = zext i32 %t612 to i64
  %t614 = add i64 0, 1
  %t615 = trunc i64 %t613 to i32
  %t616 = trunc i64 %t614 to i32
  %t617 = add i32 %t615, %t616
  %t618 = icmp ult i32 %t617, %t615
  %t619 = icmp eq i32 %t617, 0
  %t620 = icmp slt i32 %t617, 0
  %t621 = xor i32 %t615, %t617
  %t622 = xor i32 %t616, %t617
  %t623 = and i32 %t621, %t622
  %t624 = icmp slt i32 %t623, 0
  %t625 = trunc i32 %t617 to i8
  %t626 = call i8 @llvm.ctpop.i8(i8 %t625)
  %t627 = and i8 %t626, 1
  %t628 = icmp eq i8 %t627, 0
  %t629 = load i64, ptr %t2
  %t630 = and i64 %t629, -2246
  %t631 = select i1 %t619, i64 64, i64 0
  %t632 = select i1 %t620, i64 128, i64 0
  %t633 = select i1 %t624, i64 2048, i64 0
  %t634 = select i1 %t628, i64 4, i64 0
  %t635 = or i64 %t631, %t632
  %t636 = or i64 %t635, %t633
  %t637 = or i64 %t636, %t634
  %t638 = select i1 %t618, i64 1, i64 0
  %t639 = or i64 %t637, %t638
  %t640 = or i64 %t639, %t630
  store i64 %t640, ptr %t2
  %t641 = zext i32 %t617 to i64
  %t642 = add i64 0, 4207360
  %t643 = add i64 0, 4
  %t644 = call ptr @x64_store_addr(ptr %st, i64 %t642, i64 %t643)
  call void @__x64_perm_write(i64 %t642, i64 %t643)
  %t645 = trunc i64 %t641 to i32
  store volatile i32 %t645, ptr %t644, align 1
  %t646 = add i64 0, 4207364
  %t647 = call ptr @x64_addr(i64 %t646, i64 4)
  call void @__x64_perm_read(i64 %t646, i64 4)
  %t648 = load volatile i32, ptr %t647, align 1
  %t649 = zext i32 %t648 to i64
  %t650 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t651 = and i64 %t649, 4294967295
  store i64 %t651, ptr %t650
  %t652 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t653 = load i32, ptr %t652
  %t654 = zext i32 %t653 to i64
  %t655 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t656 = and i64 %t654, 4294967295
  store i64 %t656, ptr %t655
  %t657 = add i64 0, 32
  %t658 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t659 = load i64, ptr %t658
  %t660 = add i64 %t659, 4207392
  %t661 = add i64 0, 1
  %t662 = call ptr @x64_store_addr(ptr %st, i64 %t660, i64 %t661)
  call void @__x64_perm_write(i64 %t660, i64 %t661)
  %t663 = trunc i64 %t657 to i8
  store volatile i8 %t663, ptr %t662, align 1
  %t664 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t665 = load i64, ptr %t664
  %t666 = add i64 %t665, 1
  %t667 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t668 = and i64 %t666, 4294967295
  store i64 %t668, ptr %t667
  %t669 = add i64 0, 70
  %t670 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t671 = load i64, ptr %t670
  %t672 = add i64 %t671, 4207392
  %t673 = add i64 0, 1
  %t674 = call ptr @x64_store_addr(ptr %st, i64 %t672, i64 %t673)
  call void @__x64_perm_write(i64 %t672, i64 %t673)
  %t675 = trunc i64 %t669 to i8
  store volatile i8 %t675, ptr %t674, align 1
  %t676 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t677 = load i64, ptr %t676
  %t678 = add i64 %t677, 2
  %t679 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t680 = and i64 %t678, 4294967295
  store i64 %t680, ptr %t679
  %t681 = add i64 0, 65
  %t682 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t683 = load i64, ptr %t682
  %t684 = add i64 %t683, 4207392
  %t685 = add i64 0, 1
  %t686 = call ptr @x64_store_addr(ptr %st, i64 %t684, i64 %t685)
  call void @__x64_perm_write(i64 %t684, i64 %t685)
  %t687 = trunc i64 %t681 to i8
  store volatile i8 %t687, ptr %t686, align 1
  %t688 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t689 = load i64, ptr %t688
  %t690 = add i64 %t689, 3
  %t691 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t692 = and i64 %t690, 4294967295
  store i64 %t692, ptr %t691
  %t693 = add i64 0, 73
  %t694 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t695 = load i64, ptr %t694
  %t696 = add i64 %t695, 4207392
  %t697 = add i64 0, 1
  %t698 = call ptr @x64_store_addr(ptr %st, i64 %t696, i64 %t697)
  call void @__x64_perm_write(i64 %t696, i64 %t697)
  %t699 = trunc i64 %t693 to i8
  store volatile i8 %t699, ptr %t698, align 1
  %t700 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t701 = load i64, ptr %t700
  %t702 = add i64 %t701, 4
  %t703 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t704 = and i64 %t702, 4294967295
  store i64 %t704, ptr %t703
  %t705 = add i64 0, 76
  %t706 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t707 = load i64, ptr %t706
  %t708 = add i64 %t707, 4207392
  %t709 = add i64 0, 1
  %t710 = call ptr @x64_store_addr(ptr %st, i64 %t708, i64 %t709)
  call void @__x64_perm_write(i64 %t708, i64 %t709)
  %t711 = trunc i64 %t705 to i8
  store volatile i8 %t711, ptr %t710, align 1
  %t712 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t713 = load i32, ptr %t712
  %t714 = zext i32 %t713 to i64
  %t715 = add i64 0, 5
  %t716 = trunc i64 %t714 to i32
  %t717 = trunc i64 %t715 to i32
  %t718 = add i32 %t716, %t717
  %t719 = icmp ult i32 %t718, %t716
  %t720 = icmp eq i32 %t718, 0
  %t721 = icmp slt i32 %t718, 0
  %t722 = xor i32 %t716, %t718
  %t723 = xor i32 %t717, %t718
  %t724 = and i32 %t722, %t723
  %t725 = icmp slt i32 %t724, 0
  %t726 = trunc i32 %t718 to i8
  %t727 = call i8 @llvm.ctpop.i8(i8 %t726)
  %t728 = and i8 %t727, 1
  %t729 = icmp eq i8 %t728, 0
  %t730 = load i64, ptr %t2
  %t731 = and i64 %t730, -2246
  %t732 = select i1 %t720, i64 64, i64 0
  %t733 = select i1 %t721, i64 128, i64 0
  %t734 = select i1 %t725, i64 2048, i64 0
  %t735 = select i1 %t729, i64 4, i64 0
  %t736 = or i64 %t732, %t733
  %t737 = or i64 %t736, %t734
  %t738 = or i64 %t737, %t735
  %t739 = select i1 %t719, i64 1, i64 0
  %t740 = or i64 %t738, %t739
  %t741 = or i64 %t740, %t731
  store i64 %t741, ptr %t2
  %t742 = zext i32 %t718 to i64
  %t743 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t744 = and i64 %t742, 4294967295
  store i64 %t744, ptr %t743
  %t745 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t746 = load i32, ptr %t745
  %t747 = zext i32 %t746 to i64
  %t748 = add i64 0, 4207364
  %t749 = add i64 0, 4
  %t750 = call ptr @x64_store_addr(ptr %st, i64 %t748, i64 %t749)
  call void @__x64_perm_write(i64 %t748, i64 %t749)
  %t751 = trunc i64 %t747 to i32
  store volatile i32 %t751, ptr %t750, align 1
  br label %L4198714
L4198714:
  store i64 4198714, ptr %t1
  %t752 = add i64 0, 4207364
  %t753 = call ptr @x64_addr(i64 %t752, i64 4)
  call void @__x64_perm_read(i64 %t752, i64 4)
  %t754 = load volatile i32, ptr %t753, align 1
  %t755 = zext i32 %t754 to i64
  %t756 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t757 = and i64 %t755, 4294967295
  store i64 %t757, ptr %t756
  %t758 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t759 = load i32, ptr %t758
  %t760 = zext i32 %t759 to i64
  %t761 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t762 = and i64 %t760, 4294967295
  store i64 %t762, ptr %t761
  %t763 = add i64 0, 10
  %t764 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t765 = load i64, ptr %t764
  %t766 = add i64 %t765, 4207392
  %t767 = add i64 0, 1
  %t768 = call ptr @x64_store_addr(ptr %st, i64 %t766, i64 %t767)
  call void @__x64_perm_write(i64 %t766, i64 %t767)
  %t769 = trunc i64 %t763 to i8
  store volatile i8 %t769, ptr %t768, align 1
  %t770 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t771 = load i32, ptr %t770
  %t772 = zext i32 %t771 to i64
  %t773 = add i64 0, 1
  %t774 = trunc i64 %t772 to i32
  %t775 = trunc i64 %t773 to i32
  %t776 = add i32 %t774, %t775
  %t777 = icmp ult i32 %t776, %t774
  %t778 = icmp eq i32 %t776, 0
  %t779 = icmp slt i32 %t776, 0
  %t780 = xor i32 %t774, %t776
  %t781 = xor i32 %t775, %t776
  %t782 = and i32 %t780, %t781
  %t783 = icmp slt i32 %t782, 0
  %t784 = trunc i32 %t776 to i8
  %t785 = call i8 @llvm.ctpop.i8(i8 %t784)
  %t786 = and i8 %t785, 1
  %t787 = icmp eq i8 %t786, 0
  %t788 = load i64, ptr %t2
  %t789 = and i64 %t788, -2246
  %t790 = select i1 %t778, i64 64, i64 0
  %t791 = select i1 %t779, i64 128, i64 0
  %t792 = select i1 %t783, i64 2048, i64 0
  %t793 = select i1 %t787, i64 4, i64 0
  %t794 = or i64 %t790, %t791
  %t795 = or i64 %t794, %t792
  %t796 = or i64 %t795, %t793
  %t797 = select i1 %t777, i64 1, i64 0
  %t798 = or i64 %t796, %t797
  %t799 = or i64 %t798, %t789
  store i64 %t799, ptr %t2
  %t800 = zext i32 %t776 to i64
  %t801 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t802 = and i64 %t800, 4294967295
  store i64 %t802, ptr %t801
  %t803 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t804 = load i32, ptr %t803
  %t805 = zext i32 %t804 to i64
  %t806 = add i64 0, 4207364
  %t807 = add i64 0, 4
  %t808 = call ptr @x64_store_addr(ptr %st, i64 %t806, i64 %t807)
  call void @__x64_perm_write(i64 %t806, i64 %t807)
  %t809 = trunc i64 %t805 to i32
  store volatile i32 %t809, ptr %t808, align 1
  %t810 = add i64 0, 1
  %t811 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t812 = and i64 %t810, 4294967295
  store i64 %t812, ptr %t811
  %t813 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t814 = load i32, ptr %t813
  %t815 = zext i32 %t814 to i64
  %t816 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t817 = and i64 %t815, 4294967295
  store i64 %t817, ptr %t816
  %t818 = add i64 0, 4207392
  %t819 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t820 = and i64 %t818, 4294967295
  store i64 %t820, ptr %t819
  %t821 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t822 = load i64, ptr %t821
  %t823 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t822, ptr %t823
  %t824 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t825 = load i64, ptr %t824
  %t826 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t827 = load i64, ptr %t826
  %t828 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t829 = load i64, ptr %t828
  %t830 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t831 = load i64, ptr %t830
  %t832 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t833 = load i64, ptr %t832
  %t834 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t835 = load i64, ptr %t834
  %t836 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t837 = load i64, ptr %t836
  %t838 = call i64 @__x64_syscall(ptr %st, i64 %t825, i64 %t827, i64 %t829, i64 %t831, i64 %t833, i64 %t835, i64 %t837)
  %t839 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t838, ptr %t839
  %t840 = add i64 0, 0
  %t841 = add i64 0, 4207364
  %t842 = add i64 0, 4
  %t843 = call ptr @x64_store_addr(ptr %st, i64 %t841, i64 %t842)
  call void @__x64_perm_write(i64 %t841, i64 %t842)
  %t844 = trunc i64 %t840 to i32
  store volatile i32 %t844, ptr %t843, align 1
  %t845 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t846 = load i64, ptr %t845
  %t847 = add i64 0, 16
  %t848 = add i64 %t846, %t847
  %t849 = icmp ult i64 %t848, %t846
  %t850 = icmp eq i64 %t848, 0
  %t851 = icmp slt i64 %t848, 0
  %t852 = xor i64 %t846, %t848
  %t853 = xor i64 %t847, %t848
  %t854 = and i64 %t852, %t853
  %t855 = icmp slt i64 %t854, 0
  %t856 = trunc i64 %t848 to i8
  %t857 = call i8 @llvm.ctpop.i8(i8 %t856)
  %t858 = and i8 %t857, 1
  %t859 = icmp eq i8 %t858, 0
  %t860 = load i64, ptr %t2
  %t861 = and i64 %t860, -2246
  %t862 = select i1 %t850, i64 64, i64 0
  %t863 = select i1 %t851, i64 128, i64 0
  %t864 = select i1 %t855, i64 2048, i64 0
  %t865 = select i1 %t859, i64 4, i64 0
  %t866 = or i64 %t862, %t863
  %t867 = or i64 %t866, %t864
  %t868 = or i64 %t867, %t865
  %t869 = select i1 %t849, i64 1, i64 0
  %t870 = or i64 %t868, %t869
  %t871 = or i64 %t870, %t861
  store i64 %t871, ptr %t2
  %t872 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t848, ptr %t872
  %t873 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t874 = load i32, ptr %t873
  %t875 = zext i32 %t874 to i64
  %t876 = add i64 0, 16
  %t877 = trunc i64 %t875 to i32
  %t878 = trunc i64 %t876 to i32
  %t879 = sub i32 %t877, %t878
  %t880 = icmp ult i32 %t877, %t878
  %t881 = icmp eq i32 %t879, 0
  %t882 = icmp slt i32 %t879, 0
  %t883 = xor i32 %t877, %t878
  %t884 = xor i32 %t877, %t879
  %t885 = and i32 %t883, %t884
  %t886 = icmp slt i32 %t885, 0
  %t887 = trunc i32 %t879 to i8
  %t888 = call i8 @llvm.ctpop.i8(i8 %t887)
  %t889 = and i8 %t888, 1
  %t890 = icmp eq i8 %t889, 0
  %t891 = load i64, ptr %t2
  %t892 = and i64 %t891, -2246
  %t893 = select i1 %t881, i64 64, i64 0
  %t894 = select i1 %t882, i64 128, i64 0
  %t895 = select i1 %t886, i64 2048, i64 0
  %t896 = select i1 %t890, i64 4, i64 0
  %t897 = or i64 %t893, %t894
  %t898 = or i64 %t897, %t895
  %t899 = or i64 %t898, %t896
  %t900 = select i1 %t880, i64 1, i64 0
  %t901 = or i64 %t899, %t900
  %t902 = or i64 %t901, %t892
  store i64 %t902, ptr %t2
  %t903 = load i64, ptr %t2
  %t904 = and i64 %t903, 64
  %t905 = icmp ne i64 %t904, 0
  br i1 %t905, label %L4198861, label %L4198774
L4198774:
  store i64 4198774, ptr %t1
  %t906 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t907 = load i32, ptr %t906
  %t908 = zext i32 %t907 to i64
  %t909 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t910 = and i64 %t908, 4294967295
  store i64 %t910, ptr %t909
  %t911 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t912 = load i32, ptr %t911
  %t913 = zext i32 %t912 to i64
  %t914 = add i64 0, 1
  %t915 = trunc i64 %t913 to i32
  %t916 = trunc i64 %t914 to i32
  %t917 = add i32 %t915, %t916
  %t918 = icmp ult i32 %t917, %t915
  %t919 = icmp eq i32 %t917, 0
  %t920 = icmp slt i32 %t917, 0
  %t921 = xor i32 %t915, %t917
  %t922 = xor i32 %t916, %t917
  %t923 = and i32 %t921, %t922
  %t924 = icmp slt i32 %t923, 0
  %t925 = trunc i32 %t917 to i8
  %t926 = call i8 @llvm.ctpop.i8(i8 %t925)
  %t927 = and i8 %t926, 1
  %t928 = icmp eq i8 %t927, 0
  %t929 = load i64, ptr %t2
  %t930 = and i64 %t929, -2246
  %t931 = select i1 %t919, i64 64, i64 0
  %t932 = select i1 %t920, i64 128, i64 0
  %t933 = select i1 %t924, i64 2048, i64 0
  %t934 = select i1 %t928, i64 4, i64 0
  %t935 = or i64 %t931, %t932
  %t936 = or i64 %t935, %t933
  %t937 = or i64 %t936, %t934
  %t938 = select i1 %t918, i64 1, i64 0
  %t939 = or i64 %t937, %t938
  %t940 = or i64 %t939, %t930
  store i64 %t940, ptr %t2
  %t941 = zext i32 %t917 to i64
  %t942 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t943 = and i64 %t941, 4294967295
  store i64 %t943, ptr %t942
  %t944 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t945 = load i32, ptr %t944
  %t946 = zext i32 %t945 to i64
  %t947 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t948 = and i64 %t946, 4294967295
  store i64 %t948, ptr %t947
  %t949 = add i64 0, 5
  %t950 = and i64 %t949, 63
  %t951 = icmp ne i64 %t950, 0
  %t952 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t953 = load i64, ptr %t952
  %t954 = shl i64 %t953, %t950
  %t956 = sub i64 64, %t950
  %t957 = and i64 %t956, 63
  %t955 = lshr i64 %t953, %t957
  %t958 = and i64 %t955, 1
  %t959 = icmp ne i64 %t958, 0
  %t960 = icmp slt i64 %t954, 0
  %t961 = xor i1 %t960, %t959
  %t962 = icmp eq i64 %t950, 1
  %t963 = and i1 %t962, %t961
  %t964 = icmp eq i64 %t954, 0
  %t965 = icmp slt i64 %t954, 0
  %t966 = trunc i64 %t954 to i8
  %t967 = call i8 @llvm.ctpop.i8(i8 %t966)
  %t968 = and i8 %t967, 1
  %t969 = icmp eq i8 %t968, 0
  %t970 = load i64, ptr %t2
  %t971 = load i64, ptr %t2
  %t972 = and i64 %t971, -2246
  %t973 = select i1 %t964, i64 64, i64 0
  %t974 = select i1 %t965, i64 128, i64 0
  %t975 = select i1 %t963, i64 2048, i64 0
  %t976 = select i1 %t969, i64 4, i64 0
  %t977 = or i64 %t973, %t974
  %t978 = or i64 %t977, %t975
  %t979 = or i64 %t978, %t976
  %t980 = select i1 %t959, i64 1, i64 0
  %t981 = or i64 %t979, %t980
  %t982 = or i64 %t981, %t972
  store i64 %t982, ptr %t2
  %t983 = load i64, ptr %t2
  %t984 = select i1 %t951, i64 %t983, i64 %t970
  store i64 %t984, ptr %t2
  %t985 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t954, ptr %t985
  %t986 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t987 = load i64, ptr %t986
  %t988 = add i64 %t987, 4206848
  %t989 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t988, ptr %t989
  %t990 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t991 = load i64, ptr %t990
  %t992 = add i64 %t991, 4206856
  %t993 = call ptr @x64_addr(i64 %t992, i64 8)
  call void @__x64_perm_read(i64 %t992, i64 8)
  %t994 = load volatile i64, ptr %t993, align 1
  %t995 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t994, ptr %t995
  %t996 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t997 = load i64, ptr %t996
  %t998 = add i64 %t997, 4206848
  %t999 = call ptr @x64_addr(i64 %t998, i64 8)
  call void @__x64_perm_read(i64 %t998, i64 8)
  %t1000 = load volatile i64, ptr %t999, align 1
  %t1001 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1000, ptr %t1001
  %t1002 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1003 = load i64, ptr %t1002
  %t1004 = add i64 %t1003, 24
  %t1005 = call ptr @x64_addr(i64 %t1004, i64 8)
  call void @__x64_perm_read(i64 %t1004, i64 8)
  %t1006 = load volatile i64, ptr %t1005, align 1
  %t1007 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1006, ptr %t1007
  %t1008 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1009 = load i64, ptr %t1008
  %t1010 = add i64 %t1009, 16
  %t1011 = call ptr @x64_addr(i64 %t1010, i64 8)
  call void @__x64_perm_read(i64 %t1010, i64 8)
  %t1012 = load volatile i64, ptr %t1011, align 1
  %t1013 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  store i64 %t1012, ptr %t1013
  %t1014 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1015 = load i32, ptr %t1014
  %t1016 = zext i32 %t1015 to i64
  %t1017 = add i64 0, 7
  %t1018 = trunc i64 %t1016 to i32
  %t1019 = trunc i64 %t1017 to i32
  %t1020 = sub i32 %t1018, %t1019
  %t1021 = icmp ult i32 %t1018, %t1019
  %t1022 = icmp eq i32 %t1020, 0
  %t1023 = icmp slt i32 %t1020, 0
  %t1024 = xor i32 %t1018, %t1019
  %t1025 = xor i32 %t1018, %t1020
  %t1026 = and i32 %t1024, %t1025
  %t1027 = icmp slt i32 %t1026, 0
  %t1028 = trunc i32 %t1020 to i8
  %t1029 = call i8 @llvm.ctpop.i8(i8 %t1028)
  %t1030 = and i8 %t1029, 1
  %t1031 = icmp eq i8 %t1030, 0
  %t1032 = load i64, ptr %t2
  %t1033 = and i64 %t1032, -2246
  %t1034 = select i1 %t1022, i64 64, i64 0
  %t1035 = select i1 %t1023, i64 128, i64 0
  %t1036 = select i1 %t1027, i64 2048, i64 0
  %t1037 = select i1 %t1031, i64 4, i64 0
  %t1038 = or i64 %t1034, %t1035
  %t1039 = or i64 %t1038, %t1036
  %t1040 = or i64 %t1039, %t1037
  %t1041 = select i1 %t1021, i64 1, i64 0
  %t1042 = or i64 %t1040, %t1041
  %t1043 = or i64 %t1042, %t1033
  store i64 %t1043, ptr %t2
  %t1044 = load i64, ptr %t2
  %t1045 = and i64 %t1044, 64
  %t1046 = icmp ne i64 %t1045, 0
  %t1047 = load i64, ptr %t2
  %t1048 = and i64 %t1047, 1
  %t1049 = icmp ne i64 %t1048, 0
  %t1050 = or i1 %t1049, %t1046
  br i1 %t1050, label %L4198491, label %L4198823
L4198823:
  store i64 4198823, ptr %t1
  %t1051 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1052 = load i64, ptr %t1051
  %t1053 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1054 = load i64, ptr %t1053
  %t1055 = sext i64 %t1052 to i128
  %t1056 = sext i64 %t1054 to i128
  %t1057 = mul i128 %t1055, %t1056
  %t1058 = trunc i128 %t1057 to i64
  %t1059 = sext i64 %t1058 to i128
  %t1060 = icmp ne i128 %t1057, %t1059
  %t1061 = icmp eq i64 %t1058, 0
  %t1062 = icmp slt i64 %t1058, 0
  %t1063 = trunc i64 %t1058 to i8
  %t1064 = call i8 @llvm.ctpop.i8(i8 %t1063)
  %t1065 = and i8 %t1064, 1
  %t1066 = icmp eq i8 %t1065, 0
  %t1067 = load i64, ptr %t2
  %t1068 = and i64 %t1067, -2246
  %t1069 = select i1 %t1061, i64 64, i64 0
  %t1070 = select i1 %t1062, i64 128, i64 0
  %t1071 = select i1 %t1060, i64 2048, i64 0
  %t1072 = select i1 %t1066, i64 4, i64 0
  %t1073 = or i64 %t1069, %t1070
  %t1074 = or i64 %t1073, %t1071
  %t1075 = or i64 %t1074, %t1072
  %t1076 = select i1 %t1060, i64 1, i64 0
  %t1077 = or i64 %t1075, %t1076
  %t1078 = or i64 %t1077, %t1068
  store i64 %t1078, ptr %t2
  %t1079 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1058, ptr %t1079
  %t1080 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1081 = load i64, ptr %t1080
  %t1082 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1083 = load i64, ptr %t1082
  %t1084 = sext i64 %t1081 to i128
  %t1085 = sext i64 %t1083 to i128
  %t1086 = mul i128 %t1084, %t1085
  %t1087 = trunc i128 %t1086 to i64
  %t1088 = sext i64 %t1087 to i128
  %t1089 = icmp ne i128 %t1086, %t1088
  %t1090 = icmp eq i64 %t1087, 0
  %t1091 = icmp slt i64 %t1087, 0
  %t1092 = trunc i64 %t1087 to i8
  %t1093 = call i8 @llvm.ctpop.i8(i8 %t1092)
  %t1094 = and i8 %t1093, 1
  %t1095 = icmp eq i8 %t1094, 0
  %t1096 = load i64, ptr %t2
  %t1097 = and i64 %t1096, -2246
  %t1098 = select i1 %t1090, i64 64, i64 0
  %t1099 = select i1 %t1091, i64 128, i64 0
  %t1100 = select i1 %t1089, i64 2048, i64 0
  %t1101 = select i1 %t1095, i64 4, i64 0
  %t1102 = or i64 %t1098, %t1099
  %t1103 = or i64 %t1102, %t1100
  %t1104 = or i64 %t1103, %t1101
  %t1105 = select i1 %t1089, i64 1, i64 0
  %t1106 = or i64 %t1104, %t1105
  %t1107 = or i64 %t1106, %t1097
  store i64 %t1107, ptr %t2
  %t1108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1087, ptr %t1108
  %t1109 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1110 = load i64, ptr %t1109
  %t1111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1112 = load i64, ptr %t1111
  %t1113 = add i64 %t1110, %t1112
  %t1114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t1113, ptr %t1114
  %t1115 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1116 = load i64, ptr %t1115
  %t1117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1118 = load i64, ptr %t1117
  %t1119 = zext i64 %t1116 to i128
  %t1120 = zext i64 %t1118 to i128
  %t1121 = mul i128 %t1119, %t1120
  %t1122 = trunc i128 %t1121 to i64
  %t1123 = lshr i128 %t1121, 64
  %t1124 = trunc i128 %t1123 to i64
  %t1125 = icmp ne i64 %t1124, 0
  %t1126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1122, ptr %t1126
  %t1127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1124, ptr %t1127
  %t1128 = icmp eq i64 %t1122, 0
  %t1129 = icmp slt i64 %t1122, 0
  %t1130 = trunc i64 %t1122 to i8
  %t1131 = call i8 @llvm.ctpop.i8(i8 %t1130)
  %t1132 = and i8 %t1131, 1
  %t1133 = icmp eq i8 %t1132, 0
  %t1134 = load i64, ptr %t2
  %t1135 = and i64 %t1134, -2246
  %t1136 = select i1 %t1128, i64 64, i64 0
  %t1137 = select i1 %t1129, i64 128, i64 0
  %t1138 = select i1 %t1125, i64 2048, i64 0
  %t1139 = select i1 %t1133, i64 4, i64 0
  %t1140 = or i64 %t1136, %t1137
  %t1141 = or i64 %t1140, %t1138
  %t1142 = or i64 %t1141, %t1139
  %t1143 = select i1 %t1125, i64 1, i64 0
  %t1144 = or i64 %t1142, %t1143
  %t1145 = or i64 %t1144, %t1135
  store i64 %t1145, ptr %t2
  %t1146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1147 = load i64, ptr %t1146
  %t1148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1149 = load i64, ptr %t1148
  %t1150 = add i64 %t1147, %t1149
  %t1151 = icmp ult i64 %t1150, %t1147
  %t1152 = icmp eq i64 %t1150, 0
  %t1153 = icmp slt i64 %t1150, 0
  %t1154 = xor i64 %t1147, %t1150
  %t1155 = xor i64 %t1149, %t1150
  %t1156 = and i64 %t1154, %t1155
  %t1157 = icmp slt i64 %t1156, 0
  %t1158 = trunc i64 %t1150 to i8
  %t1159 = call i8 @llvm.ctpop.i8(i8 %t1158)
  %t1160 = and i8 %t1159, 1
  %t1161 = icmp eq i8 %t1160, 0
  %t1162 = load i64, ptr %t2
  %t1163 = and i64 %t1162, -2246
  %t1164 = select i1 %t1152, i64 64, i64 0
  %t1165 = select i1 %t1153, i64 128, i64 0
  %t1166 = select i1 %t1157, i64 2048, i64 0
  %t1167 = select i1 %t1161, i64 4, i64 0
  %t1168 = or i64 %t1164, %t1165
  %t1169 = or i64 %t1168, %t1166
  %t1170 = or i64 %t1169, %t1167
  %t1171 = select i1 %t1151, i64 1, i64 0
  %t1172 = or i64 %t1170, %t1171
  %t1173 = or i64 %t1172, %t1163
  store i64 %t1173, ptr %t2
  %t1174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1150, ptr %t1174
  br label %L4198509
L4198846:
  store i64 4198846, ptr %t1
  %t1175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 14
  %t1176 = load i64, ptr %t1175
  %t1177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1178 = load i64, ptr %t1177
  %t1179 = add i64 %t1178, 8
  %t1180 = call ptr @x64_addr(i64 %t1179, i64 8)
  call void @__x64_perm_read(i64 %t1179, i64 8)
  %t1181 = load volatile i64, ptr %t1180, align 1
  %t1182 = sub i64 %t1176, %t1181
  %t1183 = icmp ult i64 %t1176, %t1181
  %t1184 = icmp eq i64 %t1182, 0
  %t1185 = icmp slt i64 %t1182, 0
  %t1186 = xor i64 %t1176, %t1181
  %t1187 = xor i64 %t1176, %t1182
  %t1188 = and i64 %t1186, %t1187
  %t1189 = icmp slt i64 %t1188, 0
  %t1190 = trunc i64 %t1182 to i8
  %t1191 = call i8 @llvm.ctpop.i8(i8 %t1190)
  %t1192 = and i8 %t1191, 1
  %t1193 = icmp eq i8 %t1192, 0
  %t1194 = load i64, ptr %t2
  %t1195 = and i64 %t1194, -2246
  %t1196 = select i1 %t1184, i64 64, i64 0
  %t1197 = select i1 %t1185, i64 128, i64 0
  %t1198 = select i1 %t1189, i64 2048, i64 0
  %t1199 = select i1 %t1193, i64 4, i64 0
  %t1200 = or i64 %t1196, %t1197
  %t1201 = or i64 %t1200, %t1198
  %t1202 = or i64 %t1201, %t1199
  %t1203 = select i1 %t1183, i64 1, i64 0
  %t1204 = or i64 %t1202, %t1203
  %t1205 = or i64 %t1204, %t1195
  store i64 %t1205, ptr %t2
  %t1206 = load i64, ptr %t2
  %t1207 = and i64 %t1206, 64
  %t1208 = icmp ne i64 %t1207, 0
  %t1209 = xor i1 %t1208, true
  br i1 %t1209, label %L4198643, label %L4198856
L4198856:
  store i64 4198856, ptr %t1
  br label %L4198714
L4198861:
  store i64 4198861, ptr %t1
  %t1210 = add i64 0, 4207360
  %t1211 = call ptr @x64_addr(i64 %t1210, i64 4)
  call void @__x64_perm_read(i64 %t1210, i64 4)
  %t1212 = load volatile i32, ptr %t1211, align 1
  %t1213 = zext i32 %t1212 to i64
  %t1214 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1215 = and i64 %t1213, 4294967295
  store i64 %t1215, ptr %t1214
  %t1216 = add i64 0, 60
  %t1217 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1218 = and i64 %t1216, 4294967295
  store i64 %t1218, ptr %t1217
  %t1219 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1220 = load i64, ptr %t1219
  %t1221 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1222 = load i64, ptr %t1221
  %t1223 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1224 = load i64, ptr %t1223
  %t1225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1226 = load i64, ptr %t1225
  %t1227 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1228 = load i64, ptr %t1227
  %t1229 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1230 = load i64, ptr %t1229
  %t1231 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1232 = load i64, ptr %t1231
  %t1233 = call i64 @__x64_syscall(ptr %st, i64 %t1220, i64 %t1222, i64 %t1224, i64 %t1226, i64 %t1228, i64 %t1230, i64 %t1232)
  %t1234 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1233, ptr %t1234
  call void @__x64_trap(i64 4198874, i64 1)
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
  store i64 4198462, ptr %t7
  call void @x64_000000000040103e__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
