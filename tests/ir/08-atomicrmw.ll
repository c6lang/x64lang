; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/xchg
; module 0: xchg at 0x0000000000400000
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
@x64_image_entry = global i64 4198492, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [5 x i8] c"\78\63\68\67\00", align 1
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
@x64_diag_fn_addr = global [2 x i64] [i64 4198400, i64 4198492], align 8
@x64_diag_fn_size = global [2 x i64] [i64 92, i64 803], align 8
@x64_diag_fn_name = global [2 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\5c\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\f8\21\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\7f\03\00\00\00\00\00\00\7f\03\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\11\00\00\00\00\00\00\00\11\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\20\00\00\00\00\00\00\00\20\30\40\00\00\00\00\00\20\30\40\00\00\00\00\00\00\00\00\00\00\00\00\00\30\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\fb\00\97\85\52\25\6c\b1\bd\58\8e\18\ed\dd\b7\a6\48\db\a1\3e", align 1
@x64_img_0_1 = private unnamed_addr constant [895 x i8] c"\4c\8d\44\24\c8\48\8d\44\24\d7\48\89\c2\48\89\f9\83\e1\0f\0f\b6\89\00\20\40\00\88\08\48\89\f1\83\e1\0f\0f\b6\89\00\20\40\00\88\48\11\48\c1\ef\04\48\c1\ee\04\48\83\e8\01\4c\39\c2\75\cd\c6\44\24\d8\20\c6\44\24\e9\0a\b8\01\00\00\00\48\8d\74\24\c8\ba\22\00\00\00\48\89\c7\0f\05\c3\41\55\41\54\55\53\48\83\ec\08\48\bd\22\22\22\22\11\11\11\11\48\bb\44\44\44\44\33\33\33\33\48\89\ee\49\89\dc\44\86\e6\bf\01\00\00\00\e8\73\ff\ff\ff\4c\89\e6\bf\02\00\00\00\e8\66\ff\ff\ff\48\89\ee\49\89\dc\66\44\87\e6\bf\03\00\00\00\e8\52\ff\ff\ff\4c\89\e6\bf\04\00\00\00\e8\45\ff\ff\ff\48\89\ee\49\89\dc\44\87\e6\bf\05\00\00\00\e8\32\ff\ff\ff\4c\89\e6\bf\06\00\00\00\e8\25\ff\ff\ff\48\89\ee\48\87\de\bf\07\00\00\00\e8\15\ff\ff\ff\48\89\de\bf\08\00\00\00\e8\08\ff\ff\ff\c6\05\4f\1f\00\00\5a\48\c7\c6\a5\ff\ff\ff\40\86\35\41\1f\00\00\bf\09\00\00\00\e8\e9\fe\ff\ff\0f\b6\35\30\1f\00\00\bf\0a\00\00\00\e8\d8\fe\ff\ff\66\c7\05\1b\1f\00\00\34\12\48\c7\c6\cb\ed\ff\ff\66\87\35\0d\1f\00\00\bf\0b\00\00\00\e8\b7\fe\ff\ff\0f\b7\35\fc\1e\00\00\bf\0c\00\00\00\e8\a6\fe\ff\ff\c7\05\e4\1e\00\00\78\56\34\12\48\c7\c6\21\43\65\87\87\35\d7\1e\00\00\bf\0d\00\00\00\e8\85\fe\ff\ff\8b\35\c7\1e\00\00\bf\0e\00\00\00\e8\75\fe\ff\ff\48\bb\ef\cd\ab\89\67\45\23\01\48\89\1d\a4\1e\00\00\48\be\10\32\54\76\98\ba\dc\fe\48\87\35\93\1e\00\00\bf\0f\00\00\00\e8\49\fe\ff\ff\48\8b\35\82\1e\00\00\bf\10\00\00\00\e8\38\fe\ff\ff\48\b8\55\55\55\55\55\55\55\55\48\89\05\67\1e\00\00\48\be\aa\aa\aa\aa\aa\aa\aa\aa\f0\48\87\35\55\1e\00\00\bf\11\00\00\00\e8\0b\fe\ff\ff\48\8b\35\44\1e\00\00\bf\12\00\00\00\e8\fa\fd\ff\ff\bd\20\30\40\00\41\bc\00\00\00\00\48\c7\c6\ef\be\ad\de\f0\42\87\74\25\00\bf\13\00\00\00\e8\d8\fd\ff\ff\0f\b6\35\f5\1d\00\00\48\c1\e6\08\0f\b6\05\e6\1d\00\00\48\09\c6\bf\14\00\00\00\e8\b9\fd\ff\ff\48\c7\05\ee\1d\00\00\00\00\00\00\b8\ff\ff\ff\7f\83\c0\01\48\87\1d\df\1d\00\00\0f\92\c0\0f\9a\c1\0f\94\c2\0f\b6\c0\0f\b6\c9\0f\b6\d2\c1\e0\02\d1\e1\09\c8\09\d0\89\c6\bf\15\00\00\00\e8\78\fd\ff\ff\48\89\de\bf\16\00\00\00\e8\6b\fd\ff\ff\48\8b\35\a4\1d\00\00\bf\17\00\00\00\e8\5a\fd\ff\ff\c6\05\76\1d\00\00\0f\c6\05\70\1d\00\00\10\48\c7\c6\f0\ff\ff\ff\40\86\75\03\bf\18\00\00\00\e8\37\fd\ff\ff\0f\b6\35\53\1d\00\00\bf\19\00\00\00\e8\26\fd\ff\ff\48\c7\c6\00\ff\ff\ff\b8\04\00\00\00\40\86\74\05\00\bf\1a\00\00\00\e8\0b\fd\ff\ff\0f\b6\35\28\1d\00\00\bf\1b\00\00\00\e8\fa\fc\ff\ff\bb\34\12\00\00\48\89\d8\41\bd\00\56\00\00\4c\89\e9\86\e5\49\89\cd\48\89\c6\bf\1c\00\00\00\e8\d7\fc\ff\ff\4c\89\ee\bf\1d\00\00\00\e8\ca\fc\ff\ff\48\89\d8\86\e0\48\89\c6\bf\1e\00\00\00\e8\b8\fc\ff\ff\c6\05\d6\1c\00\00\77\b8\00\ab\00\00\86\65\05\48\89\c6\bf\1f\00\00\00\e8\9c\fc\ff\ff\0f\b6\35\ba\1c\00\00\bf\20\00\00\00\e8\8b\fc\ff\ff\b8\3c\00\00\00\4c\89\e7\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [17 x i8] c"\30\31\32\33\34\35\36\37\38\39\61\62\63\64\65\66\00", align 1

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
  %t3 = icmp ule i64 %width, 895
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 895, %width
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
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 895, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 17, i1 false)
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
@x64_dispatch_addr = private constant [4 x i64] [
    i64 4198400,
    i64 4198410,
    i64 4198461,
    i64 4198492
], align 8
@x64_dispatch_fn = private constant [4 x ptr] [
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_0000000000401000_rec,
    ptr @x64_000000000040105c__start
], align 8
@x64_dispatch_kind = private constant [4 x i8] [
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
  %t3 = phi i64 [ 4, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [4 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [4 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [4 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
    i64 4198410, label %L4198410
    i64 4198461, label %L4198461
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t22 = load i64, ptr %t21
  %t23 = add i64 %t22, -56
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  store i64 %t23, ptr %t24
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t26 = load i64, ptr %t25
  %t27 = add i64 %t26, -41
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t27, ptr %t28
  br label %L4198410
L4198410:
  store i64 4198410, ptr %t1
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t30 = load i64, ptr %t29
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t30, ptr %t31
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t33 = load i64, ptr %t32
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t33, ptr %t34
  %t35 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t36 = load i32, ptr %t35
  %t37 = zext i32 %t36 to i64
  %t38 = add i64 0, 15
  %t39 = trunc i64 %t37 to i32
  %t40 = trunc i64 %t38 to i32
  %t41 = and i32 %t39, %t40
  %t42 = icmp eq i32 %t41, 0
  %t43 = icmp slt i32 %t41, 0
  %t44 = icmp eq i1 true, false
  %t45 = icmp eq i1 true, false
  %t46 = trunc i32 %t41 to i8
  %t47 = call i8 @llvm.ctpop.i8(i8 %t46)
  %t48 = and i8 %t47, 1
  %t49 = icmp eq i8 %t48, 0
  %t50 = load i64, ptr %t2
  %t51 = and i64 %t50, -2246
  %t52 = select i1 %t42, i64 64, i64 0
  %t53 = select i1 %t43, i64 128, i64 0
  %t54 = select i1 %t45, i64 2048, i64 0
  %t55 = select i1 %t49, i64 4, i64 0
  %t56 = or i64 %t52, %t53
  %t57 = or i64 %t56, %t54
  %t58 = or i64 %t57, %t55
  %t59 = select i1 %t44, i64 1, i64 0
  %t60 = or i64 %t58, %t59
  %t61 = or i64 %t60, %t51
  store i64 %t61, ptr %t2
  %t62 = zext i32 %t41 to i64
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t64 = and i64 %t62, 4294967295
  store i64 %t64, ptr %t63
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t66 = load i64, ptr %t65
  %t67 = add i64 %t66, 4202496
  %t68 = call ptr @x64_addr(i64 %t67, i64 1)
  call void @__x64_perm_read(i64 %t67, i64 1)
  %t69 = load volatile i8, ptr %t68, align 1
  %t70 = zext i8 %t69 to i64
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t72 = and i64 %t70, 4294967295
  store i64 %t72, ptr %t71
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t74 = load i8, ptr %t73
  %t75 = zext i8 %t74 to i64
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t77 = load i64, ptr %t76
  %t78 = add i64 0, 1
  %t79 = call ptr @x64_store_addr(ptr %st, i64 %t77, i64 %t78)
  call void @__x64_perm_write(i64 %t77, i64 %t78)
  %t80 = trunc i64 %t75 to i8
  store volatile i8 %t80, ptr %t79, align 1
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t82 = load i64, ptr %t81
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t82, ptr %t83
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t85 = load i32, ptr %t84
  %t86 = zext i32 %t85 to i64
  %t87 = add i64 0, 15
  %t88 = trunc i64 %t86 to i32
  %t89 = trunc i64 %t87 to i32
  %t90 = and i32 %t88, %t89
  %t91 = icmp eq i32 %t90, 0
  %t92 = icmp slt i32 %t90, 0
  %t93 = icmp eq i1 true, false
  %t94 = icmp eq i1 true, false
  %t95 = trunc i32 %t90 to i8
  %t96 = call i8 @llvm.ctpop.i8(i8 %t95)
  %t97 = and i8 %t96, 1
  %t98 = icmp eq i8 %t97, 0
  %t99 = load i64, ptr %t2
  %t100 = and i64 %t99, -2246
  %t101 = select i1 %t91, i64 64, i64 0
  %t102 = select i1 %t92, i64 128, i64 0
  %t103 = select i1 %t94, i64 2048, i64 0
  %t104 = select i1 %t98, i64 4, i64 0
  %t105 = or i64 %t101, %t102
  %t106 = or i64 %t105, %t103
  %t107 = or i64 %t106, %t104
  %t108 = select i1 %t93, i64 1, i64 0
  %t109 = or i64 %t107, %t108
  %t110 = or i64 %t109, %t100
  store i64 %t110, ptr %t2
  %t111 = zext i32 %t90 to i64
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t113 = and i64 %t111, 4294967295
  store i64 %t113, ptr %t112
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t115 = load i64, ptr %t114
  %t116 = add i64 %t115, 4202496
  %t117 = call ptr @x64_addr(i64 %t116, i64 1)
  call void @__x64_perm_read(i64 %t116, i64 1)
  %t118 = load volatile i8, ptr %t117, align 1
  %t119 = zext i8 %t118 to i64
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t121 = and i64 %t119, 4294967295
  store i64 %t121, ptr %t120
  %t122 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t123 = load i8, ptr %t122
  %t124 = zext i8 %t123 to i64
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t126 = load i64, ptr %t125
  %t127 = add i64 %t126, 17
  %t128 = add i64 0, 1
  %t129 = call ptr @x64_store_addr(ptr %st, i64 %t127, i64 %t128)
  call void @__x64_perm_write(i64 %t127, i64 %t128)
  %t130 = trunc i64 %t124 to i8
  store volatile i8 %t130, ptr %t129, align 1
  %t131 = add i64 0, 4
  %t132 = and i64 %t131, 63
  %t133 = icmp ne i64 %t132, 0
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t135 = load i64, ptr %t134
  %t136 = lshr i64 %t135, %t132
  %t137 = sub i64 %t132, 1
  %t138 = and i64 %t137, 63
  %t139 = lshr i64 %t135, %t138
  %t140 = and i64 %t139, 1
  %t141 = icmp ne i64 %t140, 0
  %t142 = icmp slt i64 %t135, 0
  %t143 = icmp eq i64 %t132, 1
  %t144 = and i1 %t143, %t142
  %t145 = icmp eq i64 %t136, 0
  %t146 = icmp slt i64 %t136, 0
  %t147 = trunc i64 %t136 to i8
  %t148 = call i8 @llvm.ctpop.i8(i8 %t147)
  %t149 = and i8 %t148, 1
  %t150 = icmp eq i8 %t149, 0
  %t151 = load i64, ptr %t2
  %t152 = load i64, ptr %t2
  %t153 = and i64 %t152, -2246
  %t154 = select i1 %t145, i64 64, i64 0
  %t155 = select i1 %t146, i64 128, i64 0
  %t156 = select i1 %t144, i64 2048, i64 0
  %t157 = select i1 %t150, i64 4, i64 0
  %t158 = or i64 %t154, %t155
  %t159 = or i64 %t158, %t156
  %t160 = or i64 %t159, %t157
  %t161 = select i1 %t141, i64 1, i64 0
  %t162 = or i64 %t160, %t161
  %t163 = or i64 %t162, %t153
  store i64 %t163, ptr %t2
  %t164 = load i64, ptr %t2
  %t165 = select i1 %t133, i64 %t164, i64 %t151
  store i64 %t165, ptr %t2
  %t166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t136, ptr %t166
  %t167 = add i64 0, 4
  %t168 = and i64 %t167, 63
  %t169 = icmp ne i64 %t168, 0
  %t170 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t171 = load i64, ptr %t170
  %t172 = lshr i64 %t171, %t168
  %t173 = sub i64 %t168, 1
  %t174 = and i64 %t173, 63
  %t175 = lshr i64 %t171, %t174
  %t176 = and i64 %t175, 1
  %t177 = icmp ne i64 %t176, 0
  %t178 = icmp slt i64 %t171, 0
  %t179 = icmp eq i64 %t168, 1
  %t180 = and i1 %t179, %t178
  %t181 = icmp eq i64 %t172, 0
  %t182 = icmp slt i64 %t172, 0
  %t183 = trunc i64 %t172 to i8
  %t184 = call i8 @llvm.ctpop.i8(i8 %t183)
  %t185 = and i8 %t184, 1
  %t186 = icmp eq i8 %t185, 0
  %t187 = load i64, ptr %t2
  %t188 = load i64, ptr %t2
  %t189 = and i64 %t188, -2246
  %t190 = select i1 %t181, i64 64, i64 0
  %t191 = select i1 %t182, i64 128, i64 0
  %t192 = select i1 %t180, i64 2048, i64 0
  %t193 = select i1 %t186, i64 4, i64 0
  %t194 = or i64 %t190, %t191
  %t195 = or i64 %t194, %t192
  %t196 = or i64 %t195, %t193
  %t197 = select i1 %t177, i64 1, i64 0
  %t198 = or i64 %t196, %t197
  %t199 = or i64 %t198, %t189
  store i64 %t199, ptr %t2
  %t200 = load i64, ptr %t2
  %t201 = select i1 %t169, i64 %t200, i64 %t187
  store i64 %t201, ptr %t2
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t172, ptr %t202
  %t203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t204 = load i64, ptr %t203
  %t205 = add i64 0, 1
  %t206 = sub i64 %t204, %t205
  %t207 = icmp ult i64 %t204, %t205
  %t208 = icmp eq i64 %t206, 0
  %t209 = icmp slt i64 %t206, 0
  %t210 = xor i64 %t204, %t205
  %t211 = xor i64 %t204, %t206
  %t212 = and i64 %t210, %t211
  %t213 = icmp slt i64 %t212, 0
  %t214 = trunc i64 %t206 to i8
  %t215 = call i8 @llvm.ctpop.i8(i8 %t214)
  %t216 = and i8 %t215, 1
  %t217 = icmp eq i8 %t216, 0
  %t218 = load i64, ptr %t2
  %t219 = and i64 %t218, -2246
  %t220 = select i1 %t208, i64 64, i64 0
  %t221 = select i1 %t209, i64 128, i64 0
  %t222 = select i1 %t213, i64 2048, i64 0
  %t223 = select i1 %t217, i64 4, i64 0
  %t224 = or i64 %t220, %t221
  %t225 = or i64 %t224, %t222
  %t226 = or i64 %t225, %t223
  %t227 = select i1 %t207, i64 1, i64 0
  %t228 = or i64 %t226, %t227
  %t229 = or i64 %t228, %t219
  store i64 %t229, ptr %t2
  %t230 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t206, ptr %t230
  %t231 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t232 = load i64, ptr %t231
  %t233 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t234 = load i64, ptr %t233
  %t235 = sub i64 %t232, %t234
  %t236 = icmp ult i64 %t232, %t234
  %t237 = icmp eq i64 %t235, 0
  %t238 = icmp slt i64 %t235, 0
  %t239 = xor i64 %t232, %t234
  %t240 = xor i64 %t232, %t235
  %t241 = and i64 %t239, %t240
  %t242 = icmp slt i64 %t241, 0
  %t243 = trunc i64 %t235 to i8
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
  %t262 = xor i1 %t261, true
  br i1 %t262, label %L4198410, label %L4198461
L4198461:
  store i64 4198461, ptr %t1
  %t263 = add i64 0, 32
  %t264 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t265 = load i64, ptr %t264
  %t266 = add i64 %t265, -40
  %t267 = add i64 0, 1
  %t268 = call ptr @x64_store_addr(ptr %st, i64 %t266, i64 %t267)
  call void @__x64_perm_write(i64 %t266, i64 %t267)
  %t269 = trunc i64 %t263 to i8
  store volatile i8 %t269, ptr %t268, align 1
  %t270 = add i64 0, 10
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t272 = load i64, ptr %t271
  %t273 = add i64 %t272, -23
  %t274 = add i64 0, 1
  %t275 = call ptr @x64_store_addr(ptr %st, i64 %t273, i64 %t274)
  call void @__x64_perm_write(i64 %t273, i64 %t274)
  %t276 = trunc i64 %t270 to i8
  store volatile i8 %t276, ptr %t275, align 1
  %t277 = add i64 0, 1
  %t278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t279 = and i64 %t277, 4294967295
  store i64 %t279, ptr %t278
  %t280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t281 = load i64, ptr %t280
  %t282 = add i64 %t281, -56
  %t283 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t282, ptr %t283
  %t284 = add i64 0, 34
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t286 = and i64 %t284, 4294967295
  store i64 %t286, ptr %t285
  %t287 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t288 = load i64, ptr %t287
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t288, ptr %t289
  %t290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t291 = load i64, ptr %t290
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t293 = load i64, ptr %t292
  %t294 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t295 = load i64, ptr %t294
  %t296 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t297 = load i64, ptr %t296
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t299 = load i64, ptr %t298
  %t300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t301 = load i64, ptr %t300
  %t302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t303 = load i64, ptr %t302
  %t304 = call i64 @__x64_syscall(ptr %st, i64 %t291, i64 %t293, i64 %t295, i64 %t297, i64 %t299, i64 %t301, i64 %t303)
  %t305 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t304, ptr %t305
  %t306 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t307 = load i64, ptr %t306
  %t308 = icmp eq i64 %t307, 0
  br i1 %t308, label %x64flat309, label %x64frame309
x64flat309:
  ret void
x64frame309:
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t311 = load i64, ptr %t310
  %t312 = call ptr @x64_addr(i64 %t311, i64 8)
  call void @__x64_perm_read(i64 %t311, i64 8)
  %t313 = load volatile i64, ptr %t312, align 1
  %t314 = icmp eq i64 %t313, %t307
  %t315 = icmp eq i64 %t307, -1
  %t316 = or i1 %t314, %t315
  br i1 %t316, label %x64ok317, label %x64bad317
x64bad317:
  call void @__x64_trap(i64 4198491, i64 8)
  unreachable
x64ok317:
  %t318 = add i64 %t311, 8
  %t319 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t318, ptr %t319
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t313, ptr %t320
  ret void
}
define internal void @x64_000000000040105c__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198492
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
  call void @__x64_trap(i64 4198492, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198492, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198492 [
  ]
L4198492:
  store i64 4198492, ptr %t1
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
  %t55 = add i64 0, 8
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
  %t81 = add i64 0, 1229782938533634594
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t81, ptr %t82
  %t83 = add i64 0, 3689348815028241476
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t83, ptr %t84
  %t85 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t86 = load i64, ptr %t85
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t86, ptr %t87
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t89 = load i64, ptr %t88
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t89, ptr %t90
  %t91 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t92 = load i8, ptr %t91
  %t93 = zext i8 %t92 to i64
  %t94 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t95 = load i8, ptr %t94
  %t96 = zext i8 %t95 to i64
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t98 = load i64, ptr %t97
  %t99 = and i64 %t96, 255
  %t100 = and i64 %t98, 18446744073709551360
  %t101 = or i64 %t99, %t100
  store i64 %t101, ptr %t97
  %t102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t103 = load i64, ptr %t102
  %t104 = and i64 %t93, 255
  %t105 = and i64 %t103, 18446744073709551360
  %t106 = or i64 %t104, %t105
  store i64 %t106, ptr %t102
  %t107 = add i64 0, 1
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t109 = and i64 %t107, 4294967295
  store i64 %t109, ptr %t108
  %t110 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t111 = load i64, ptr %t110
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t113 = load i64, ptr %t112
  %t114 = sub i64 %t113, 8
  %t115 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t114, ptr %t115
  %t116 = add i64 0, 8
  %t117 = call ptr @x64_store_addr(ptr %st, i64 %t114, i64 %t116)
  call void @__x64_perm_write(i64 %t114, i64 %t116)
  %t118 = add i64 0, 4198541
  store volatile i64 %t118, ptr %t117, align 1
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t118, ptr %t119
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t120
  call void @x64_0000000000401000_rec(ptr %st)
  %t121 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t111, ptr %t121
  %t122 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t123 = load i64, ptr %t122
  %t124 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t123, ptr %t124
  %t125 = add i64 0, 2
  %t126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t127 = and i64 %t125, 4294967295
  store i64 %t127, ptr %t126
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t129 = load i64, ptr %t128
  %t130 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t131 = load i64, ptr %t130
  %t132 = sub i64 %t131, 8
  %t133 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t132, ptr %t133
  %t134 = add i64 0, 8
  %t135 = call ptr @x64_store_addr(ptr %st, i64 %t132, i64 %t134)
  call void @__x64_perm_write(i64 %t132, i64 %t134)
  %t136 = add i64 0, 4198554
  store volatile i64 %t136, ptr %t135, align 1
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t136, ptr %t137
  %t138 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t138
  call void @x64_0000000000401000_rec(ptr %st)
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t129, ptr %t139
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t141 = load i64, ptr %t140
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t141, ptr %t142
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t144 = load i64, ptr %t143
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t144, ptr %t145
  %t146 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t147 = load i16, ptr %t146
  %t148 = zext i16 %t147 to i64
  %t149 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t150 = load i16, ptr %t149
  %t151 = zext i16 %t150 to i64
  %t152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t153 = load i64, ptr %t152
  %t154 = and i64 %t151, 65535
  %t155 = and i64 %t153, 18446744073709486080
  %t156 = or i64 %t154, %t155
  store i64 %t156, ptr %t152
  %t157 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t158 = load i64, ptr %t157
  %t159 = and i64 %t148, 65535
  %t160 = and i64 %t158, 18446744073709486080
  %t161 = or i64 %t159, %t160
  store i64 %t161, ptr %t157
  %t162 = add i64 0, 3
  %t163 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t164 = and i64 %t162, 4294967295
  store i64 %t164, ptr %t163
  %t165 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t166 = load i64, ptr %t165
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t168 = load i64, ptr %t167
  %t169 = sub i64 %t168, 8
  %t170 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t169, ptr %t170
  %t171 = add i64 0, 8
  %t172 = call ptr @x64_store_addr(ptr %st, i64 %t169, i64 %t171)
  call void @__x64_perm_write(i64 %t169, i64 %t171)
  %t173 = add i64 0, 4198574
  store volatile i64 %t173, ptr %t172, align 1
  %t174 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t173, ptr %t174
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t175
  call void @x64_0000000000401000_rec(ptr %st)
  %t176 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t166, ptr %t176
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t178 = load i64, ptr %t177
  %t179 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t178, ptr %t179
  %t180 = add i64 0, 4
  %t181 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t182 = and i64 %t180, 4294967295
  store i64 %t182, ptr %t181
  %t183 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t184 = load i64, ptr %t183
  %t185 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t186 = load i64, ptr %t185
  %t187 = sub i64 %t186, 8
  %t188 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t187, ptr %t188
  %t189 = add i64 0, 8
  %t190 = call ptr @x64_store_addr(ptr %st, i64 %t187, i64 %t189)
  call void @__x64_perm_write(i64 %t187, i64 %t189)
  %t191 = add i64 0, 4198587
  store volatile i64 %t191, ptr %t190, align 1
  %t192 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t191, ptr %t192
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t193
  call void @x64_0000000000401000_rec(ptr %st)
  %t194 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t184, ptr %t194
  %t195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t196 = load i64, ptr %t195
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t196, ptr %t197
  %t198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t199 = load i64, ptr %t198
  %t200 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t199, ptr %t200
  %t201 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t202 = load i32, ptr %t201
  %t203 = zext i32 %t202 to i64
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t205 = load i32, ptr %t204
  %t206 = zext i32 %t205 to i64
  %t207 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t208 = and i64 %t206, 4294967295
  store i64 %t208, ptr %t207
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t210 = and i64 %t203, 4294967295
  store i64 %t210, ptr %t209
  %t211 = add i64 0, 5
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t213 = and i64 %t211, 4294967295
  store i64 %t213, ptr %t212
  %t214 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t215 = load i64, ptr %t214
  %t216 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t217 = load i64, ptr %t216
  %t218 = sub i64 %t217, 8
  %t219 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t218, ptr %t219
  %t220 = add i64 0, 8
  %t221 = call ptr @x64_store_addr(ptr %st, i64 %t218, i64 %t220)
  call void @__x64_perm_write(i64 %t218, i64 %t220)
  %t222 = add i64 0, 4198606
  store volatile i64 %t222, ptr %t221, align 1
  %t223 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t222, ptr %t223
  %t224 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t224
  call void @x64_0000000000401000_rec(ptr %st)
  %t225 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t215, ptr %t225
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t227 = load i64, ptr %t226
  %t228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t227, ptr %t228
  %t229 = add i64 0, 6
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
  %t240 = add i64 0, 4198619
  store volatile i64 %t240, ptr %t239, align 1
  %t241 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t240, ptr %t241
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t242
  call void @x64_0000000000401000_rec(ptr %st)
  %t243 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t233, ptr %t243
  %t244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t245 = load i64, ptr %t244
  %t246 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t245, ptr %t246
  %t247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t248 = load i64, ptr %t247
  %t249 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t250 = load i64, ptr %t249
  %t251 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t250, ptr %t251
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t248, ptr %t252
  %t253 = add i64 0, 7
  %t254 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t255 = and i64 %t253, 4294967295
  store i64 %t255, ptr %t254
  %t256 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t257 = load i64, ptr %t256
  %t258 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t259 = load i64, ptr %t258
  %t260 = sub i64 %t259, 8
  %t261 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t260, ptr %t261
  %t262 = add i64 0, 8
  %t263 = call ptr @x64_store_addr(ptr %st, i64 %t260, i64 %t262)
  call void @__x64_perm_write(i64 %t260, i64 %t262)
  %t264 = add i64 0, 4198635
  store volatile i64 %t264, ptr %t263, align 1
  %t265 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t264, ptr %t265
  %t266 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t266
  call void @x64_0000000000401000_rec(ptr %st)
  %t267 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t257, ptr %t267
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t269 = load i64, ptr %t268
  %t270 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t269, ptr %t270
  %t271 = add i64 0, 8
  %t272 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t273 = and i64 %t271, 4294967295
  store i64 %t273, ptr %t272
  %t274 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t275 = load i64, ptr %t274
  %t276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t277 = load i64, ptr %t276
  %t278 = sub i64 %t277, 8
  %t279 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t278, ptr %t279
  %t280 = add i64 0, 8
  %t281 = call ptr @x64_store_addr(ptr %st, i64 %t278, i64 %t280)
  call void @__x64_perm_write(i64 %t278, i64 %t280)
  %t282 = add i64 0, 4198648
  store volatile i64 %t282, ptr %t281, align 1
  %t283 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t282, ptr %t283
  %t284 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t284
  call void @x64_0000000000401000_rec(ptr %st)
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t275, ptr %t285
  %t286 = add i64 0, 90
  %t287 = add i64 0, 4206670
  %t288 = add i64 0, 1
  %t289 = call ptr @x64_store_addr(ptr %st, i64 %t287, i64 %t288)
  call void @__x64_perm_write(i64 %t287, i64 %t288)
  %t290 = trunc i64 %t286 to i8
  store volatile i8 %t290, ptr %t289, align 1
  %t291 = add i64 0, 18446744073709551525
  %t292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t291, ptr %t292
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t294 = load i8, ptr %t293
  %t295 = zext i8 %t294 to i64
  %t296 = trunc i64 %t295 to i8
  %t297 = add i64 0, 4206670
  %t298 = add i64 0, 1
  %t299 = call ptr @x64_store_addr(ptr %st, i64 %t297, i64 %t298)
  call void @__x64_perm_write(i64 %t297, i64 %t298)
  %t300 = atomicrmw xchg ptr %t299, i8 %t296 seq_cst
  %t301 = zext i8 %t300 to i64
  %t302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t303 = load i64, ptr %t302
  %t304 = and i64 %t301, 255
  %t305 = and i64 %t303, 18446744073709551360
  %t306 = or i64 %t304, %t305
  store i64 %t306, ptr %t302
  %t307 = add i64 0, 9
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t309 = and i64 %t307, 4294967295
  store i64 %t309, ptr %t308
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t311 = load i64, ptr %t310
  %t312 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t313 = load i64, ptr %t312
  %t314 = sub i64 %t313, 8
  %t315 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t314, ptr %t315
  %t316 = add i64 0, 8
  %t317 = call ptr @x64_store_addr(ptr %st, i64 %t314, i64 %t316)
  call void @__x64_perm_write(i64 %t314, i64 %t316)
  %t318 = add i64 0, 4198679
  store volatile i64 %t318, ptr %t317, align 1
  %t319 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t318, ptr %t319
  %t320 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t320
  call void @x64_0000000000401000_rec(ptr %st)
  %t321 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t311, ptr %t321
  %t322 = add i64 0, 4206670
  %t323 = call ptr @x64_addr(i64 %t322, i64 1)
  call void @__x64_perm_read(i64 %t322, i64 1)
  %t324 = load volatile i8, ptr %t323, align 1
  %t325 = zext i8 %t324 to i64
  %t326 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t327 = and i64 %t325, 4294967295
  store i64 %t327, ptr %t326
  %t328 = add i64 0, 10
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t330 = and i64 %t328, 4294967295
  store i64 %t330, ptr %t329
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t332 = load i64, ptr %t331
  %t333 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t334 = load i64, ptr %t333
  %t335 = sub i64 %t334, 8
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t335, ptr %t336
  %t337 = add i64 0, 8
  %t338 = call ptr @x64_store_addr(ptr %st, i64 %t335, i64 %t337)
  call void @__x64_perm_write(i64 %t335, i64 %t337)
  %t339 = add i64 0, 4198696
  store volatile i64 %t339, ptr %t338, align 1
  %t340 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t339, ptr %t340
  %t341 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t341
  call void @x64_0000000000401000_rec(ptr %st)
  %t342 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t332, ptr %t342
  %t343 = add i64 0, 4660
  %t344 = add i64 0, 4206668
  %t345 = add i64 0, 2
  %t346 = call ptr @x64_store_addr(ptr %st, i64 %t344, i64 %t345)
  call void @__x64_perm_write(i64 %t344, i64 %t345)
  %t347 = trunc i64 %t343 to i16
  store volatile i16 %t347, ptr %t346, align 1
  %t348 = add i64 0, 18446744073709546955
  %t349 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t348, ptr %t349
  %t350 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t351 = load i16, ptr %t350
  %t352 = zext i16 %t351 to i64
  %t353 = trunc i64 %t352 to i16
  %t354 = add i64 0, 4206668
  %t355 = add i64 0, 2
  %t356 = call ptr @x64_store_addr(ptr %st, i64 %t354, i64 %t355)
  call void @__x64_perm_write(i64 %t354, i64 %t355)
  %t357 = atomicrmw xchg ptr %t356, i16 %t353 seq_cst
  %t358 = zext i16 %t357 to i64
  %t359 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t360 = load i64, ptr %t359
  %t361 = and i64 %t358, 65535
  %t362 = and i64 %t360, 18446744073709486080
  %t363 = or i64 %t361, %t362
  store i64 %t363, ptr %t359
  %t364 = add i64 0, 11
  %t365 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t366 = and i64 %t364, 4294967295
  store i64 %t366, ptr %t365
  %t367 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t368 = load i64, ptr %t367
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t370 = load i64, ptr %t369
  %t371 = sub i64 %t370, 8
  %t372 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t371, ptr %t372
  %t373 = add i64 0, 8
  %t374 = call ptr @x64_store_addr(ptr %st, i64 %t371, i64 %t373)
  call void @__x64_perm_write(i64 %t371, i64 %t373)
  %t375 = add i64 0, 4198729
  store volatile i64 %t375, ptr %t374, align 1
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t375, ptr %t376
  %t377 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t377
  call void @x64_0000000000401000_rec(ptr %st)
  %t378 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t368, ptr %t378
  %t379 = add i64 0, 4206668
  %t380 = call ptr @x64_addr(i64 %t379, i64 2)
  call void @__x64_perm_read(i64 %t379, i64 2)
  %t381 = load volatile i16, ptr %t380, align 1
  %t382 = zext i16 %t381 to i64
  %t383 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t384 = and i64 %t382, 4294967295
  store i64 %t384, ptr %t383
  %t385 = add i64 0, 12
  %t386 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t387 = and i64 %t385, 4294967295
  store i64 %t387, ptr %t386
  %t388 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t389 = load i64, ptr %t388
  %t390 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t391 = load i64, ptr %t390
  %t392 = sub i64 %t391, 8
  %t393 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t392, ptr %t393
  %t394 = add i64 0, 8
  %t395 = call ptr @x64_store_addr(ptr %st, i64 %t392, i64 %t394)
  call void @__x64_perm_write(i64 %t392, i64 %t394)
  %t396 = add i64 0, 4198746
  store volatile i64 %t396, ptr %t395, align 1
  %t397 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t396, ptr %t397
  %t398 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t398
  call void @x64_0000000000401000_rec(ptr %st)
  %t399 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t389, ptr %t399
  %t400 = add i64 0, 305419896
  %t401 = add i64 0, 4206664
  %t402 = add i64 0, 4
  %t403 = call ptr @x64_store_addr(ptr %st, i64 %t401, i64 %t402)
  call void @__x64_perm_write(i64 %t401, i64 %t402)
  %t404 = trunc i64 %t400 to i32
  store volatile i32 %t404, ptr %t403, align 1
  %t405 = add i64 0, 18446744071686144801
  %t406 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t405, ptr %t406
  %t407 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t408 = load i32, ptr %t407
  %t409 = zext i32 %t408 to i64
  %t410 = trunc i64 %t409 to i32
  %t411 = add i64 0, 4206664
  %t412 = add i64 0, 4
  %t413 = call ptr @x64_store_addr(ptr %st, i64 %t411, i64 %t412)
  call void @__x64_perm_write(i64 %t411, i64 %t412)
  %t414 = atomicrmw xchg ptr %t413, i32 %t410 seq_cst
  %t415 = zext i32 %t414 to i64
  %t416 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t417 = and i64 %t415, 4294967295
  store i64 %t417, ptr %t416
  %t418 = add i64 0, 13
  %t419 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t420 = and i64 %t418, 4294967295
  store i64 %t420, ptr %t419
  %t421 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t422 = load i64, ptr %t421
  %t423 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t424 = load i64, ptr %t423
  %t425 = sub i64 %t424, 8
  %t426 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t425, ptr %t426
  %t427 = add i64 0, 8
  %t428 = call ptr @x64_store_addr(ptr %st, i64 %t425, i64 %t427)
  call void @__x64_perm_write(i64 %t425, i64 %t427)
  %t429 = add i64 0, 4198779
  store volatile i64 %t429, ptr %t428, align 1
  %t430 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t429, ptr %t430
  %t431 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t431
  call void @x64_0000000000401000_rec(ptr %st)
  %t432 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t422, ptr %t432
  %t433 = add i64 0, 4206664
  %t434 = call ptr @x64_addr(i64 %t433, i64 4)
  call void @__x64_perm_read(i64 %t433, i64 4)
  %t435 = load volatile i32, ptr %t434, align 1
  %t436 = zext i32 %t435 to i64
  %t437 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t438 = and i64 %t436, 4294967295
  store i64 %t438, ptr %t437
  %t439 = add i64 0, 14
  %t440 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t441 = and i64 %t439, 4294967295
  store i64 %t441, ptr %t440
  %t442 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t443 = load i64, ptr %t442
  %t444 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t445 = load i64, ptr %t444
  %t446 = sub i64 %t445, 8
  %t447 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t446, ptr %t447
  %t448 = add i64 0, 8
  %t449 = call ptr @x64_store_addr(ptr %st, i64 %t446, i64 %t448)
  call void @__x64_perm_write(i64 %t446, i64 %t448)
  %t450 = add i64 0, 4198795
  store volatile i64 %t450, ptr %t449, align 1
  %t451 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t450, ptr %t451
  %t452 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t452
  call void @x64_0000000000401000_rec(ptr %st)
  %t453 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t443, ptr %t453
  %t454 = add i64 0, 81985529216486895
  %t455 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t454, ptr %t455
  %t456 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t457 = load i64, ptr %t456
  %t458 = add i64 0, 4206656
  %t459 = add i64 0, 8
  %t460 = call ptr @x64_store_addr(ptr %st, i64 %t458, i64 %t459)
  call void @__x64_perm_write(i64 %t458, i64 %t459)
  store volatile i64 %t457, ptr %t460, align 1
  %t461 = add i64 0, 18364758544493064720
  %t462 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t461, ptr %t462
  %t463 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t464 = load i64, ptr %t463
  %t465 = add i64 0, 4206656
  %t466 = add i64 0, 8
  %t467 = call ptr @x64_store_addr(ptr %st, i64 %t465, i64 %t466)
  call void @__x64_perm_write(i64 %t465, i64 %t466)
  %t468 = atomicrmw xchg ptr %t467, i64 %t464 seq_cst
  %t469 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t468, ptr %t469
  %t470 = add i64 0, 15
  %t471 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t472 = and i64 %t470, 4294967295
  store i64 %t472, ptr %t471
  %t473 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t474 = load i64, ptr %t473
  %t475 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t476 = load i64, ptr %t475
  %t477 = sub i64 %t476, 8
  %t478 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t477, ptr %t478
  %t479 = add i64 0, 8
  %t480 = call ptr @x64_store_addr(ptr %st, i64 %t477, i64 %t479)
  call void @__x64_perm_write(i64 %t477, i64 %t479)
  %t481 = add i64 0, 4198839
  store volatile i64 %t481, ptr %t480, align 1
  %t482 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t481, ptr %t482
  %t483 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t483
  call void @x64_0000000000401000_rec(ptr %st)
  %t484 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t474, ptr %t484
  %t485 = add i64 0, 4206656
  %t486 = call ptr @x64_addr(i64 %t485, i64 8)
  call void @__x64_perm_read(i64 %t485, i64 8)
  %t487 = load volatile i64, ptr %t486, align 1
  %t488 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t487, ptr %t488
  %t489 = add i64 0, 16
  %t490 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t491 = and i64 %t489, 4294967295
  store i64 %t491, ptr %t490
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
  %t500 = add i64 0, 4198856
  store volatile i64 %t500, ptr %t499, align 1
  %t501 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t500, ptr %t501
  %t502 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t502
  call void @x64_0000000000401000_rec(ptr %st)
  %t503 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t493, ptr %t503
  %t504 = add i64 0, 6148914691236517205
  %t505 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t504, ptr %t505
  %t506 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t507 = load i64, ptr %t506
  %t508 = add i64 0, 4206656
  %t509 = add i64 0, 8
  %t510 = call ptr @x64_store_addr(ptr %st, i64 %t508, i64 %t509)
  call void @__x64_perm_write(i64 %t508, i64 %t509)
  store volatile i64 %t507, ptr %t510, align 1
  %t511 = add i64 0, 12297829382473034410
  %t512 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t511, ptr %t512
  %t513 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t514 = load i64, ptr %t513
  %t515 = add i64 0, 4206656
  %t516 = add i64 0, 8
  %t517 = call ptr @x64_store_addr(ptr %st, i64 %t515, i64 %t516)
  call void @__x64_perm_write(i64 %t515, i64 %t516)
  %t518 = atomicrmw xchg ptr %t517, i64 %t514 seq_cst
  %t519 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t518, ptr %t519
  %t520 = add i64 0, 17
  %t521 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t522 = and i64 %t520, 4294967295
  store i64 %t522, ptr %t521
  %t523 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t524 = load i64, ptr %t523
  %t525 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t526 = load i64, ptr %t525
  %t527 = sub i64 %t526, 8
  %t528 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t527, ptr %t528
  %t529 = add i64 0, 8
  %t530 = call ptr @x64_store_addr(ptr %st, i64 %t527, i64 %t529)
  call void @__x64_perm_write(i64 %t527, i64 %t529)
  %t531 = add i64 0, 4198901
  store volatile i64 %t531, ptr %t530, align 1
  %t532 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t531, ptr %t532
  %t533 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t533
  call void @x64_0000000000401000_rec(ptr %st)
  %t534 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t524, ptr %t534
  %t535 = add i64 0, 4206656
  %t536 = call ptr @x64_addr(i64 %t535, i64 8)
  call void @__x64_perm_read(i64 %t535, i64 8)
  %t537 = load volatile i64, ptr %t536, align 1
  %t538 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t537, ptr %t538
  %t539 = add i64 0, 18
  %t540 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t541 = and i64 %t539, 4294967295
  store i64 %t541, ptr %t540
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t543 = load i64, ptr %t542
  %t544 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t545 = load i64, ptr %t544
  %t546 = sub i64 %t545, 8
  %t547 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t546, ptr %t547
  %t548 = add i64 0, 8
  %t549 = call ptr @x64_store_addr(ptr %st, i64 %t546, i64 %t548)
  call void @__x64_perm_write(i64 %t546, i64 %t548)
  %t550 = add i64 0, 4198918
  store volatile i64 %t550, ptr %t549, align 1
  %t551 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t550, ptr %t551
  %t552 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t552
  call void @x64_0000000000401000_rec(ptr %st)
  %t553 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t543, ptr %t553
  %t554 = add i64 0, 4206624
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t556 = and i64 %t554, 4294967295
  store i64 %t556, ptr %t555
  %t557 = add i64 0, 0
  %t558 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t559 = and i64 %t557, 4294967295
  store i64 %t559, ptr %t558
  %t560 = add i64 0, 18446744073150512879
  %t561 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t560, ptr %t561
  %t562 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t563 = load i32, ptr %t562
  %t564 = zext i32 %t563 to i64
  %t565 = trunc i64 %t564 to i32
  %t566 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t567 = load i64, ptr %t566
  %t568 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t569 = load i64, ptr %t568
  %t570 = add i64 %t567, %t569
  %t571 = add i64 0, 4
  %t572 = call ptr @x64_store_addr(ptr %st, i64 %t570, i64 %t571)
  call void @__x64_perm_write(i64 %t570, i64 %t571)
  %t573 = atomicrmw xchg ptr %t572, i32 %t565 seq_cst
  %t574 = zext i32 %t573 to i64
  %t575 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t576 = and i64 %t574, 4294967295
  store i64 %t576, ptr %t575
  %t577 = add i64 0, 19
  %t578 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t579 = and i64 %t577, 4294967295
  store i64 %t579, ptr %t578
  %t580 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t581 = load i64, ptr %t580
  %t582 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t583 = load i64, ptr %t582
  %t584 = sub i64 %t583, 8
  %t585 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t584, ptr %t585
  %t586 = add i64 0, 8
  %t587 = call ptr @x64_store_addr(ptr %st, i64 %t584, i64 %t586)
  call void @__x64_perm_write(i64 %t584, i64 %t586)
  %t588 = add i64 0, 4198952
  store volatile i64 %t588, ptr %t587, align 1
  %t589 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t588, ptr %t589
  %t590 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t590
  call void @x64_0000000000401000_rec(ptr %st)
  %t591 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t581, ptr %t591
  %t592 = add i64 0, 4206628
  %t593 = call ptr @x64_addr(i64 %t592, i64 1)
  call void @__x64_perm_read(i64 %t592, i64 1)
  %t594 = load volatile i8, ptr %t593, align 1
  %t595 = zext i8 %t594 to i64
  %t596 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t597 = and i64 %t595, 4294967295
  store i64 %t597, ptr %t596
  %t598 = add i64 0, 8
  %t599 = and i64 %t598, 63
  %t600 = icmp ne i64 %t599, 0
  %t601 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t602 = load i64, ptr %t601
  %t603 = shl i64 %t602, %t599
  %t605 = sub i64 64, %t599
  %t606 = and i64 %t605, 63
  %t604 = lshr i64 %t602, %t606
  %t607 = and i64 %t604, 1
  %t608 = icmp ne i64 %t607, 0
  %t609 = icmp slt i64 %t603, 0
  %t610 = xor i1 %t609, %t608
  %t611 = icmp eq i64 %t599, 1
  %t612 = and i1 %t611, %t610
  %t613 = icmp eq i64 %t603, 0
  %t614 = icmp slt i64 %t603, 0
  %t615 = trunc i64 %t603 to i8
  %t616 = call i8 @llvm.ctpop.i8(i8 %t615)
  %t617 = and i8 %t616, 1
  %t618 = icmp eq i8 %t617, 0
  %t619 = load i64, ptr %t2
  %t620 = load i64, ptr %t2
  %t621 = and i64 %t620, -2246
  %t622 = select i1 %t613, i64 64, i64 0
  %t623 = select i1 %t614, i64 128, i64 0
  %t624 = select i1 %t612, i64 2048, i64 0
  %t625 = select i1 %t618, i64 4, i64 0
  %t626 = or i64 %t622, %t623
  %t627 = or i64 %t626, %t624
  %t628 = or i64 %t627, %t625
  %t629 = select i1 %t608, i64 1, i64 0
  %t630 = or i64 %t628, %t629
  %t631 = or i64 %t630, %t621
  store i64 %t631, ptr %t2
  %t632 = load i64, ptr %t2
  %t633 = select i1 %t600, i64 %t632, i64 %t619
  store i64 %t633, ptr %t2
  %t634 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t603, ptr %t634
  %t635 = add i64 0, 4206624
  %t636 = call ptr @x64_addr(i64 %t635, i64 1)
  call void @__x64_perm_read(i64 %t635, i64 1)
  %t637 = load volatile i8, ptr %t636, align 1
  %t638 = zext i8 %t637 to i64
  %t639 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t640 = and i64 %t638, 4294967295
  store i64 %t640, ptr %t639
  %t641 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t642 = load i64, ptr %t641
  %t643 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t644 = load i64, ptr %t643
  %t645 = or i64 %t642, %t644
  %t646 = icmp eq i64 %t645, 0
  %t647 = icmp slt i64 %t645, 0
  %t648 = icmp eq i1 true, false
  %t649 = icmp eq i1 true, false
  %t650 = trunc i64 %t645 to i8
  %t651 = call i8 @llvm.ctpop.i8(i8 %t650)
  %t652 = and i8 %t651, 1
  %t653 = icmp eq i8 %t652, 0
  %t654 = load i64, ptr %t2
  %t655 = and i64 %t654, -2246
  %t656 = select i1 %t646, i64 64, i64 0
  %t657 = select i1 %t647, i64 128, i64 0
  %t658 = select i1 %t649, i64 2048, i64 0
  %t659 = select i1 %t653, i64 4, i64 0
  %t660 = or i64 %t656, %t657
  %t661 = or i64 %t660, %t658
  %t662 = or i64 %t661, %t659
  %t663 = select i1 %t648, i64 1, i64 0
  %t664 = or i64 %t662, %t663
  %t665 = or i64 %t664, %t655
  store i64 %t665, ptr %t2
  %t666 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t645, ptr %t666
  %t667 = add i64 0, 20
  %t668 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t669 = and i64 %t667, 4294967295
  store i64 %t669, ptr %t668
  %t670 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t671 = load i64, ptr %t670
  %t672 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t673 = load i64, ptr %t672
  %t674 = sub i64 %t673, 8
  %t675 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t674, ptr %t675
  %t676 = add i64 0, 8
  %t677 = call ptr @x64_store_addr(ptr %st, i64 %t674, i64 %t676)
  call void @__x64_perm_write(i64 %t674, i64 %t676)
  %t678 = add i64 0, 4198983
  store volatile i64 %t678, ptr %t677, align 1
  %t679 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t678, ptr %t679
  %t680 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t680
  call void @x64_0000000000401000_rec(ptr %st)
  %t681 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t671, ptr %t681
  %t682 = add i64 0, 0
  %t683 = add i64 0, 4206656
  %t684 = add i64 0, 8
  %t685 = call ptr @x64_store_addr(ptr %st, i64 %t683, i64 %t684)
  call void @__x64_perm_write(i64 %t683, i64 %t684)
  store volatile i64 %t682, ptr %t685, align 1
  %t686 = add i64 0, 2147483647
  %t687 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t688 = and i64 %t686, 4294967295
  store i64 %t688, ptr %t687
  %t689 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t690 = load i32, ptr %t689
  %t691 = zext i32 %t690 to i64
  %t692 = add i64 0, 1
  %t693 = trunc i64 %t691 to i32
  %t694 = trunc i64 %t692 to i32
  %t695 = add i32 %t693, %t694
  %t696 = icmp ult i32 %t695, %t693
  %t697 = icmp eq i32 %t695, 0
  %t698 = icmp slt i32 %t695, 0
  %t699 = xor i32 %t693, %t695
  %t700 = xor i32 %t694, %t695
  %t701 = and i32 %t699, %t700
  %t702 = icmp slt i32 %t701, 0
  %t703 = trunc i32 %t695 to i8
  %t704 = call i8 @llvm.ctpop.i8(i8 %t703)
  %t705 = and i8 %t704, 1
  %t706 = icmp eq i8 %t705, 0
  %t707 = load i64, ptr %t2
  %t708 = and i64 %t707, -2246
  %t709 = select i1 %t697, i64 64, i64 0
  %t710 = select i1 %t698, i64 128, i64 0
  %t711 = select i1 %t702, i64 2048, i64 0
  %t712 = select i1 %t706, i64 4, i64 0
  %t713 = or i64 %t709, %t710
  %t714 = or i64 %t713, %t711
  %t715 = or i64 %t714, %t712
  %t716 = select i1 %t696, i64 1, i64 0
  %t717 = or i64 %t715, %t716
  %t718 = or i64 %t717, %t708
  store i64 %t718, ptr %t2
  %t719 = zext i32 %t695 to i64
  %t720 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t721 = and i64 %t719, 4294967295
  store i64 %t721, ptr %t720
  %t722 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t723 = load i64, ptr %t722
  %t724 = add i64 0, 4206656
  %t725 = add i64 0, 8
  %t726 = call ptr @x64_store_addr(ptr %st, i64 %t724, i64 %t725)
  call void @__x64_perm_write(i64 %t724, i64 %t725)
  %t727 = atomicrmw xchg ptr %t726, i64 %t723 seq_cst
  %t728 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t727, ptr %t728
  %t729 = load i64, ptr %t2
  %t730 = and i64 %t729, 1
  %t731 = icmp ne i64 %t730, 0
  %t732 = zext i1 %t731 to i64
  %t733 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t734 = load i64, ptr %t733
  %t735 = and i64 %t732, 255
  %t736 = and i64 %t734, 18446744073709551360
  %t737 = or i64 %t735, %t736
  store i64 %t737, ptr %t733
  %t738 = load i64, ptr %t2
  %t739 = and i64 %t738, 4
  %t740 = icmp ne i64 %t739, 0
  %t741 = zext i1 %t740 to i64
  %t742 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t743 = load i64, ptr %t742
  %t744 = and i64 %t741, 255
  %t745 = and i64 %t743, 18446744073709551360
  %t746 = or i64 %t744, %t745
  store i64 %t746, ptr %t742
  %t747 = load i64, ptr %t2
  %t748 = and i64 %t747, 64
  %t749 = icmp ne i64 %t748, 0
  %t750 = zext i1 %t749 to i64
  %t751 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t752 = load i64, ptr %t751
  %t753 = and i64 %t750, 255
  %t754 = and i64 %t752, 18446744073709551360
  %t755 = or i64 %t753, %t754
  store i64 %t755, ptr %t751
  %t756 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t757 = load i8, ptr %t756
  %t758 = zext i8 %t757 to i64
  %t759 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t760 = and i64 %t758, 4294967295
  store i64 %t760, ptr %t759
  %t761 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t762 = load i8, ptr %t761
  %t763 = zext i8 %t762 to i64
  %t764 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t765 = and i64 %t763, 4294967295
  store i64 %t765, ptr %t764
  %t766 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t767 = load i8, ptr %t766
  %t768 = zext i8 %t767 to i64
  %t769 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t770 = and i64 %t768, 4294967295
  store i64 %t770, ptr %t769
  %t771 = add i64 0, 2
  %t772 = and i64 %t771, 31
  %t773 = icmp ne i64 %t772, 0
  %t774 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t775 = load i32, ptr %t774
  %t776 = zext i32 %t775 to i64
  %t777 = trunc i64 %t776 to i32
  %t778 = shl i64 %t776, %t772
  %t779 = trunc i64 %t778 to i32
  %t780 = lshr i64 %t778, 32
  %t781 = and i64 %t780, 1
  %t782 = icmp ne i64 %t781, 0
  %t783 = icmp slt i32 %t779, 0
  %t784 = xor i1 %t783, %t782
  %t785 = icmp eq i64 %t772, 1
  %t786 = and i1 %t785, %t784
  %t787 = icmp eq i32 %t779, 0
  %t788 = icmp slt i32 %t779, 0
  %t789 = trunc i32 %t779 to i8
  %t790 = call i8 @llvm.ctpop.i8(i8 %t789)
  %t791 = and i8 %t790, 1
  %t792 = icmp eq i8 %t791, 0
  %t793 = load i64, ptr %t2
  %t794 = load i64, ptr %t2
  %t795 = and i64 %t794, -2246
  %t796 = select i1 %t787, i64 64, i64 0
  %t797 = select i1 %t788, i64 128, i64 0
  %t798 = select i1 %t786, i64 2048, i64 0
  %t799 = select i1 %t792, i64 4, i64 0
  %t800 = or i64 %t796, %t797
  %t801 = or i64 %t800, %t798
  %t802 = or i64 %t801, %t799
  %t803 = select i1 %t782, i64 1, i64 0
  %t804 = or i64 %t802, %t803
  %t805 = or i64 %t804, %t795
  store i64 %t805, ptr %t2
  %t806 = load i64, ptr %t2
  %t807 = select i1 %t773, i64 %t806, i64 %t793
  store i64 %t807, ptr %t2
  %t808 = zext i32 %t779 to i64
  %t809 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t810 = and i64 %t808, 4294967295
  store i64 %t810, ptr %t809
  %t811 = add i64 0, 1
  %t812 = and i64 %t811, 31
  %t813 = icmp ne i64 %t812, 0
  %t814 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t815 = load i32, ptr %t814
  %t816 = zext i32 %t815 to i64
  %t817 = trunc i64 %t816 to i32
  %t818 = shl i64 %t816, %t812
  %t819 = trunc i64 %t818 to i32
  %t820 = lshr i64 %t818, 32
  %t821 = and i64 %t820, 1
  %t822 = icmp ne i64 %t821, 0
  %t823 = icmp slt i32 %t819, 0
  %t824 = xor i1 %t823, %t822
  %t825 = icmp eq i64 %t812, 1
  %t826 = and i1 %t825, %t824
  %t827 = icmp eq i32 %t819, 0
  %t828 = icmp slt i32 %t819, 0
  %t829 = trunc i32 %t819 to i8
  %t830 = call i8 @llvm.ctpop.i8(i8 %t829)
  %t831 = and i8 %t830, 1
  %t832 = icmp eq i8 %t831, 0
  %t833 = load i64, ptr %t2
  %t834 = load i64, ptr %t2
  %t835 = and i64 %t834, -2246
  %t836 = select i1 %t827, i64 64, i64 0
  %t837 = select i1 %t828, i64 128, i64 0
  %t838 = select i1 %t826, i64 2048, i64 0
  %t839 = select i1 %t832, i64 4, i64 0
  %t840 = or i64 %t836, %t837
  %t841 = or i64 %t840, %t838
  %t842 = or i64 %t841, %t839
  %t843 = select i1 %t822, i64 1, i64 0
  %t844 = or i64 %t842, %t843
  %t845 = or i64 %t844, %t835
  store i64 %t845, ptr %t2
  %t846 = load i64, ptr %t2
  %t847 = select i1 %t813, i64 %t846, i64 %t833
  store i64 %t847, ptr %t2
  %t848 = zext i32 %t819 to i64
  %t849 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t850 = and i64 %t848, 4294967295
  store i64 %t850, ptr %t849
  %t851 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t852 = load i32, ptr %t851
  %t853 = zext i32 %t852 to i64
  %t854 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t855 = load i32, ptr %t854
  %t856 = zext i32 %t855 to i64
  %t857 = trunc i64 %t853 to i32
  %t858 = trunc i64 %t856 to i32
  %t859 = or i32 %t857, %t858
  %t860 = icmp eq i32 %t859, 0
  %t861 = icmp slt i32 %t859, 0
  %t862 = icmp eq i1 true, false
  %t863 = icmp eq i1 true, false
  %t864 = trunc i32 %t859 to i8
  %t865 = call i8 @llvm.ctpop.i8(i8 %t864)
  %t866 = and i8 %t865, 1
  %t867 = icmp eq i8 %t866, 0
  %t868 = load i64, ptr %t2
  %t869 = and i64 %t868, -2246
  %t870 = select i1 %t860, i64 64, i64 0
  %t871 = select i1 %t861, i64 128, i64 0
  %t872 = select i1 %t863, i64 2048, i64 0
  %t873 = select i1 %t867, i64 4, i64 0
  %t874 = or i64 %t870, %t871
  %t875 = or i64 %t874, %t872
  %t876 = or i64 %t875, %t873
  %t877 = select i1 %t862, i64 1, i64 0
  %t878 = or i64 %t876, %t877
  %t879 = or i64 %t878, %t869
  store i64 %t879, ptr %t2
  %t880 = zext i32 %t859 to i64
  %t881 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t882 = and i64 %t880, 4294967295
  store i64 %t882, ptr %t881
  %t883 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t884 = load i32, ptr %t883
  %t885 = zext i32 %t884 to i64
  %t886 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t887 = load i32, ptr %t886
  %t888 = zext i32 %t887 to i64
  %t889 = trunc i64 %t885 to i32
  %t890 = trunc i64 %t888 to i32
  %t891 = or i32 %t889, %t890
  %t892 = icmp eq i32 %t891, 0
  %t893 = icmp slt i32 %t891, 0
  %t894 = icmp eq i1 true, false
  %t895 = icmp eq i1 true, false
  %t896 = trunc i32 %t891 to i8
  %t897 = call i8 @llvm.ctpop.i8(i8 %t896)
  %t898 = and i8 %t897, 1
  %t899 = icmp eq i8 %t898, 0
  %t900 = load i64, ptr %t2
  %t901 = and i64 %t900, -2246
  %t902 = select i1 %t892, i64 64, i64 0
  %t903 = select i1 %t893, i64 128, i64 0
  %t904 = select i1 %t895, i64 2048, i64 0
  %t905 = select i1 %t899, i64 4, i64 0
  %t906 = or i64 %t902, %t903
  %t907 = or i64 %t906, %t904
  %t908 = or i64 %t907, %t905
  %t909 = select i1 %t894, i64 1, i64 0
  %t910 = or i64 %t908, %t909
  %t911 = or i64 %t910, %t901
  store i64 %t911, ptr %t2
  %t912 = zext i32 %t891 to i64
  %t913 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t914 = and i64 %t912, 4294967295
  store i64 %t914, ptr %t913
  %t915 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t916 = load i32, ptr %t915
  %t917 = zext i32 %t916 to i64
  %t918 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t919 = and i64 %t917, 4294967295
  store i64 %t919, ptr %t918
  %t920 = add i64 0, 21
  %t921 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t922 = and i64 %t920, 4294967295
  store i64 %t922, ptr %t921
  %t923 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t924 = load i64, ptr %t923
  %t925 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t926 = load i64, ptr %t925
  %t927 = sub i64 %t926, 8
  %t928 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t927, ptr %t928
  %t929 = add i64 0, 8
  %t930 = call ptr @x64_store_addr(ptr %st, i64 %t927, i64 %t929)
  call void @__x64_perm_write(i64 %t927, i64 %t929)
  %t931 = add i64 0, 4199048
  store volatile i64 %t931, ptr %t930, align 1
  %t932 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t931, ptr %t932
  %t933 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t933
  call void @x64_0000000000401000_rec(ptr %st)
  %t934 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t924, ptr %t934
  %t935 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t936 = load i64, ptr %t935
  %t937 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t936, ptr %t937
  %t938 = add i64 0, 22
  %t939 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t940 = and i64 %t938, 4294967295
  store i64 %t940, ptr %t939
  %t941 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t942 = load i64, ptr %t941
  %t943 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t944 = load i64, ptr %t943
  %t945 = sub i64 %t944, 8
  %t946 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t945, ptr %t946
  %t947 = add i64 0, 8
  %t948 = call ptr @x64_store_addr(ptr %st, i64 %t945, i64 %t947)
  call void @__x64_perm_write(i64 %t945, i64 %t947)
  %t949 = add i64 0, 4199061
  store volatile i64 %t949, ptr %t948, align 1
  %t950 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t949, ptr %t950
  %t951 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t951
  call void @x64_0000000000401000_rec(ptr %st)
  %t952 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t942, ptr %t952
  %t953 = add i64 0, 4206656
  %t954 = call ptr @x64_addr(i64 %t953, i64 8)
  call void @__x64_perm_read(i64 %t953, i64 8)
  %t955 = load volatile i64, ptr %t954, align 1
  %t956 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t955, ptr %t956
  %t957 = add i64 0, 23
  %t958 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t959 = and i64 %t957, 4294967295
  store i64 %t959, ptr %t958
  %t960 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t961 = load i64, ptr %t960
  %t962 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t963 = load i64, ptr %t962
  %t964 = sub i64 %t963, 8
  %t965 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t964, ptr %t965
  %t966 = add i64 0, 8
  %t967 = call ptr @x64_store_addr(ptr %st, i64 %t964, i64 %t966)
  call void @__x64_perm_write(i64 %t964, i64 %t966)
  %t968 = add i64 0, 4199078
  store volatile i64 %t968, ptr %t967, align 1
  %t969 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t968, ptr %t969
  %t970 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t970
  call void @x64_0000000000401000_rec(ptr %st)
  %t971 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t961, ptr %t971
  %t972 = add i64 0, 15
  %t973 = add i64 0, 4206627
  %t974 = add i64 0, 1
  %t975 = call ptr @x64_store_addr(ptr %st, i64 %t973, i64 %t974)
  call void @__x64_perm_write(i64 %t973, i64 %t974)
  %t976 = trunc i64 %t972 to i8
  store volatile i8 %t976, ptr %t975, align 1
  %t977 = add i64 0, 16
  %t978 = add i64 0, 4206628
  %t979 = add i64 0, 1
  %t980 = call ptr @x64_store_addr(ptr %st, i64 %t978, i64 %t979)
  call void @__x64_perm_write(i64 %t978, i64 %t979)
  %t981 = trunc i64 %t977 to i8
  store volatile i8 %t981, ptr %t980, align 1
  %t982 = add i64 0, 18446744073709551600
  %t983 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t982, ptr %t983
  %t984 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t985 = load i8, ptr %t984
  %t986 = zext i8 %t985 to i64
  %t987 = trunc i64 %t986 to i8
  %t988 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t989 = load i64, ptr %t988
  %t990 = add i64 %t989, 3
  %t991 = add i64 0, 1
  %t992 = call ptr @x64_store_addr(ptr %st, i64 %t990, i64 %t991)
  call void @__x64_perm_write(i64 %t990, i64 %t991)
  %t993 = atomicrmw xchg ptr %t992, i8 %t987 seq_cst
  %t994 = zext i8 %t993 to i64
  %t995 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t996 = load i64, ptr %t995
  %t997 = and i64 %t994, 255
  %t998 = and i64 %t996, 18446744073709551360
  %t999 = or i64 %t997, %t998
  store i64 %t999, ptr %t995
  %t1000 = add i64 0, 24
  %t1001 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1002 = and i64 %t1000, 4294967295
  store i64 %t1002, ptr %t1001
  %t1003 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1004 = load i64, ptr %t1003
  %t1005 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1006 = load i64, ptr %t1005
  %t1007 = sub i64 %t1006, 8
  %t1008 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1007, ptr %t1008
  %t1009 = add i64 0, 8
  %t1010 = call ptr @x64_store_addr(ptr %st, i64 %t1007, i64 %t1009)
  call void @__x64_perm_write(i64 %t1007, i64 %t1009)
  %t1011 = add i64 0, 4199113
  store volatile i64 %t1011, ptr %t1010, align 1
  %t1012 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1011, ptr %t1012
  %t1013 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1013
  call void @x64_0000000000401000_rec(ptr %st)
  %t1014 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1004, ptr %t1014
  %t1015 = add i64 0, 4206627
  %t1016 = call ptr @x64_addr(i64 %t1015, i64 1)
  call void @__x64_perm_read(i64 %t1015, i64 1)
  %t1017 = load volatile i8, ptr %t1016, align 1
  %t1018 = zext i8 %t1017 to i64
  %t1019 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1020 = and i64 %t1018, 4294967295
  store i64 %t1020, ptr %t1019
  %t1021 = add i64 0, 25
  %t1022 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1023 = and i64 %t1021, 4294967295
  store i64 %t1023, ptr %t1022
  %t1024 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1025 = load i64, ptr %t1024
  %t1026 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1027 = load i64, ptr %t1026
  %t1028 = sub i64 %t1027, 8
  %t1029 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1028, ptr %t1029
  %t1030 = add i64 0, 8
  %t1031 = call ptr @x64_store_addr(ptr %st, i64 %t1028, i64 %t1030)
  call void @__x64_perm_write(i64 %t1028, i64 %t1030)
  %t1032 = add i64 0, 4199130
  store volatile i64 %t1032, ptr %t1031, align 1
  %t1033 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1032, ptr %t1033
  %t1034 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1034
  call void @x64_0000000000401000_rec(ptr %st)
  %t1035 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1025, ptr %t1035
  %t1036 = add i64 0, 18446744073709551360
  %t1037 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1036, ptr %t1037
  %t1038 = add i64 0, 4
  %t1039 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1040 = and i64 %t1038, 4294967295
  store i64 %t1040, ptr %t1039
  %t1041 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1042 = load i8, ptr %t1041
  %t1043 = zext i8 %t1042 to i64
  %t1044 = trunc i64 %t1043 to i8
  %t1045 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1046 = load i64, ptr %t1045
  %t1047 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1048 = load i64, ptr %t1047
  %t1049 = add i64 %t1046, %t1048
  %t1050 = add i64 0, 1
  %t1051 = call ptr @x64_store_addr(ptr %st, i64 %t1049, i64 %t1050)
  call void @__x64_perm_write(i64 %t1049, i64 %t1050)
  %t1052 = atomicrmw xchg ptr %t1051, i8 %t1044 seq_cst
  %t1053 = zext i8 %t1052 to i64
  %t1054 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1055 = load i64, ptr %t1054
  %t1056 = and i64 %t1053, 255
  %t1057 = and i64 %t1055, 18446744073709551360
  %t1058 = or i64 %t1056, %t1057
  store i64 %t1058, ptr %t1054
  %t1059 = add i64 0, 26
  %t1060 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1061 = and i64 %t1059, 4294967295
  store i64 %t1061, ptr %t1060
  %t1062 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1063 = load i64, ptr %t1062
  %t1064 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1065 = load i64, ptr %t1064
  %t1066 = sub i64 %t1065, 8
  %t1067 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1066, ptr %t1067
  %t1068 = add i64 0, 8
  %t1069 = call ptr @x64_store_addr(ptr %st, i64 %t1066, i64 %t1068)
  call void @__x64_perm_write(i64 %t1066, i64 %t1068)
  %t1070 = add i64 0, 4199157
  store volatile i64 %t1070, ptr %t1069, align 1
  %t1071 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1070, ptr %t1071
  %t1072 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1072
  call void @x64_0000000000401000_rec(ptr %st)
  %t1073 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1063, ptr %t1073
  %t1074 = add i64 0, 4206628
  %t1075 = call ptr @x64_addr(i64 %t1074, i64 1)
  call void @__x64_perm_read(i64 %t1074, i64 1)
  %t1076 = load volatile i8, ptr %t1075, align 1
  %t1077 = zext i8 %t1076 to i64
  %t1078 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1079 = and i64 %t1077, 4294967295
  store i64 %t1079, ptr %t1078
  %t1080 = add i64 0, 27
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
  %t1091 = add i64 0, 4199174
  store volatile i64 %t1091, ptr %t1090, align 1
  %t1092 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1091, ptr %t1092
  %t1093 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1093
  call void @x64_0000000000401000_rec(ptr %st)
  %t1094 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1084, ptr %t1094
  %t1095 = add i64 0, 4660
  %t1096 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1097 = and i64 %t1095, 4294967295
  store i64 %t1097, ptr %t1096
  %t1098 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1099 = load i64, ptr %t1098
  %t1100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1099, ptr %t1100
  %t1101 = add i64 0, 22016
  %t1102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t1103 = and i64 %t1101, 4294967295
  store i64 %t1103, ptr %t1102
  %t1104 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t1105 = load i64, ptr %t1104
  %t1106 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t1105, ptr %t1106
  %t1107 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1108 = load i16, ptr %t1107
  %t1109 = lshr i16 %t1108, 8
  %t1110 = zext i16 %t1109 to i64
  %t1111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1112 = load i16, ptr %t1111
  %t1113 = lshr i16 %t1112, 8
  %t1114 = zext i16 %t1113 to i64
  %t1115 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1116 = load i64, ptr %t1115
  %t1117 = and i64 %t1114, 255
  %t1118 = shl i64 %t1117, 8
  %t1119 = and i64 %t1116, -65281
  %t1120 = or i64 %t1119, %t1118
  store i64 %t1120, ptr %t1115
  %t1121 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1122 = load i64, ptr %t1121
  %t1123 = and i64 %t1110, 255
  %t1124 = shl i64 %t1123, 8
  %t1125 = and i64 %t1122, -65281
  %t1126 = or i64 %t1125, %t1124
  store i64 %t1126, ptr %t1121
  %t1127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1128 = load i64, ptr %t1127
  %t1129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  store i64 %t1128, ptr %t1129
  %t1130 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1131 = load i64, ptr %t1130
  %t1132 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1131, ptr %t1132
  %t1133 = add i64 0, 28
  %t1134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1135 = and i64 %t1133, 4294967295
  store i64 %t1135, ptr %t1134
  %t1136 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1137 = load i64, ptr %t1136
  %t1138 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1139 = load i64, ptr %t1138
  %t1140 = sub i64 %t1139, 8
  %t1141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1140, ptr %t1141
  %t1142 = add i64 0, 8
  %t1143 = call ptr @x64_store_addr(ptr %st, i64 %t1140, i64 %t1142)
  call void @__x64_perm_write(i64 %t1140, i64 %t1142)
  %t1144 = add i64 0, 4199209
  store volatile i64 %t1144, ptr %t1143, align 1
  %t1145 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1144, ptr %t1145
  %t1146 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1146
  call void @x64_0000000000401000_rec(ptr %st)
  %t1147 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1137, ptr %t1147
  %t1148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t1149 = load i64, ptr %t1148
  %t1150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1149, ptr %t1150
  %t1151 = add i64 0, 29
  %t1152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1153 = and i64 %t1151, 4294967295
  store i64 %t1153, ptr %t1152
  %t1154 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1155 = load i64, ptr %t1154
  %t1156 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1157 = load i64, ptr %t1156
  %t1158 = sub i64 %t1157, 8
  %t1159 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1158, ptr %t1159
  %t1160 = add i64 0, 8
  %t1161 = call ptr @x64_store_addr(ptr %st, i64 %t1158, i64 %t1160)
  call void @__x64_perm_write(i64 %t1158, i64 %t1160)
  %t1162 = add i64 0, 4199222
  store volatile i64 %t1162, ptr %t1161, align 1
  %t1163 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1162, ptr %t1163
  %t1164 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1164
  call void @x64_0000000000401000_rec(ptr %st)
  %t1165 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1155, ptr %t1165
  %t1166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1167 = load i64, ptr %t1166
  %t1168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1167, ptr %t1168
  %t1169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1170 = load i8, ptr %t1169
  %t1171 = zext i8 %t1170 to i64
  %t1172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1173 = load i16, ptr %t1172
  %t1174 = lshr i16 %t1173, 8
  %t1175 = zext i16 %t1174 to i64
  %t1176 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1177 = load i64, ptr %t1176
  %t1178 = and i64 %t1175, 255
  %t1179 = and i64 %t1177, 18446744073709551360
  %t1180 = or i64 %t1178, %t1179
  store i64 %t1180, ptr %t1176
  %t1181 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1182 = load i64, ptr %t1181
  %t1183 = and i64 %t1171, 255
  %t1184 = shl i64 %t1183, 8
  %t1185 = and i64 %t1182, -65281
  %t1186 = or i64 %t1185, %t1184
  store i64 %t1186, ptr %t1181
  %t1187 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1188 = load i64, ptr %t1187
  %t1189 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1188, ptr %t1189
  %t1190 = add i64 0, 30
  %t1191 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1192 = and i64 %t1190, 4294967295
  store i64 %t1192, ptr %t1191
  %t1193 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1194 = load i64, ptr %t1193
  %t1195 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1196 = load i64, ptr %t1195
  %t1197 = sub i64 %t1196, 8
  %t1198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1197, ptr %t1198
  %t1199 = add i64 0, 8
  %t1200 = call ptr @x64_store_addr(ptr %st, i64 %t1197, i64 %t1199)
  call void @__x64_perm_write(i64 %t1197, i64 %t1199)
  %t1201 = add i64 0, 4199240
  store volatile i64 %t1201, ptr %t1200, align 1
  %t1202 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1201, ptr %t1202
  %t1203 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1203
  call void @x64_0000000000401000_rec(ptr %st)
  %t1204 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1194, ptr %t1204
  %t1205 = add i64 0, 119
  %t1206 = add i64 0, 4206629
  %t1207 = add i64 0, 1
  %t1208 = call ptr @x64_store_addr(ptr %st, i64 %t1206, i64 %t1207)
  call void @__x64_perm_write(i64 %t1206, i64 %t1207)
  %t1209 = trunc i64 %t1205 to i8
  store volatile i8 %t1209, ptr %t1208, align 1
  %t1210 = add i64 0, 43776
  %t1211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1212 = and i64 %t1210, 4294967295
  store i64 %t1212, ptr %t1211
  %t1213 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1214 = load i16, ptr %t1213
  %t1215 = lshr i16 %t1214, 8
  %t1216 = zext i16 %t1215 to i64
  %t1217 = trunc i64 %t1216 to i8
  %t1218 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1219 = load i64, ptr %t1218
  %t1220 = add i64 %t1219, 5
  %t1221 = add i64 0, 1
  %t1222 = call ptr @x64_store_addr(ptr %st, i64 %t1220, i64 %t1221)
  call void @__x64_perm_write(i64 %t1220, i64 %t1221)
  %t1223 = atomicrmw xchg ptr %t1222, i8 %t1217 seq_cst
  %t1224 = zext i8 %t1223 to i64
  %t1225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1226 = load i64, ptr %t1225
  %t1227 = and i64 %t1224, 255
  %t1228 = shl i64 %t1227, 8
  %t1229 = and i64 %t1226, -65281
  %t1230 = or i64 %t1229, %t1228
  store i64 %t1230, ptr %t1225
  %t1231 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1232 = load i64, ptr %t1231
  %t1233 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1232, ptr %t1233
  %t1234 = add i64 0, 31
  %t1235 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1236 = and i64 %t1234, 4294967295
  store i64 %t1236, ptr %t1235
  %t1237 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1238 = load i64, ptr %t1237
  %t1239 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1240 = load i64, ptr %t1239
  %t1241 = sub i64 %t1240, 8
  %t1242 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1241, ptr %t1242
  %t1243 = add i64 0, 8
  %t1244 = call ptr @x64_store_addr(ptr %st, i64 %t1241, i64 %t1243)
  call void @__x64_perm_write(i64 %t1241, i64 %t1243)
  %t1245 = add i64 0, 4199268
  store volatile i64 %t1245, ptr %t1244, align 1
  %t1246 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1245, ptr %t1246
  %t1247 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1247
  call void @x64_0000000000401000_rec(ptr %st)
  %t1248 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1238, ptr %t1248
  %t1249 = add i64 0, 4206629
  %t1250 = call ptr @x64_addr(i64 %t1249, i64 1)
  call void @__x64_perm_read(i64 %t1249, i64 1)
  %t1251 = load volatile i8, ptr %t1250, align 1
  %t1252 = zext i8 %t1251 to i64
  %t1253 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1254 = and i64 %t1252, 4294967295
  store i64 %t1254, ptr %t1253
  %t1255 = add i64 0, 32
  %t1256 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1257 = and i64 %t1255, 4294967295
  store i64 %t1257, ptr %t1256
  %t1258 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1259 = load i64, ptr %t1258
  %t1260 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1261 = load i64, ptr %t1260
  %t1262 = sub i64 %t1261, 8
  %t1263 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1262, ptr %t1263
  %t1264 = add i64 0, 8
  %t1265 = call ptr @x64_store_addr(ptr %st, i64 %t1262, i64 %t1264)
  call void @__x64_perm_write(i64 %t1262, i64 %t1264)
  %t1266 = add i64 0, 4199285
  store volatile i64 %t1266, ptr %t1265, align 1
  %t1267 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1266, ptr %t1267
  %t1268 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1268
  call void @x64_0000000000401000_rec(ptr %st)
  %t1269 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1259, ptr %t1269
  %t1270 = add i64 0, 60
  %t1271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1272 = and i64 %t1270, 4294967295
  store i64 %t1272, ptr %t1271
  %t1273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t1274 = load i64, ptr %t1273
  %t1275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t1274, ptr %t1275
  %t1276 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1277 = load i64, ptr %t1276
  %t1278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1279 = load i64, ptr %t1278
  %t1280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1281 = load i64, ptr %t1280
  %t1282 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1283 = load i64, ptr %t1282
  %t1284 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1285 = load i64, ptr %t1284
  %t1286 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1287 = load i64, ptr %t1286
  %t1288 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1289 = load i64, ptr %t1288
  %t1290 = call i64 @__x64_syscall(ptr %st, i64 %t1277, i64 %t1279, i64 %t1281, i64 %t1283, i64 %t1285, i64 %t1287, i64 %t1289)
  %t1291 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1290, ptr %t1291
  call void @__x64_trap(i64 4199295, i64 1)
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
  store i64 4198492, ptr %t7
  call void @x64_000000000040105c__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
