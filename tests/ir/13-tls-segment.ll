; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/segpfx
; module 0: segpfx at 0x0000000000400000
; the emitted module is target independent: LLVM picks the
; host backend (x86-64, wasm32, arm64, ...)

%x64.state = type { [16 x i64], i64, i64, i64, i64,
                            [16 x i128], [8 x i128], i64, i64, i64,
                            i64, i64 }

@x64_mem = global [24576 x i8] zeroinitializer, align 16
@x64_stack = global [8392704 x i8] zeroinitializer, align 16
@x64_heap = global [4194304 x i8] zeroinitializer, align 16
@x64_mmap = global [16777216 x i8] zeroinitializer, align 16
@x64_rt = global [65536 x i8] zeroinitializer, align 16

; guest window layout; the runtime reads these, so neither side
; has to repeat the numbers.
@x64_image_base = global i64 4194304, align 8
@x64_image_size = global i64 24576, align 8
@x64_image_phoff = global i64 64, align 8
@x64_image_phnum = global i64 6, align 8
@x64_image_phentsize = global i64 56, align 8
@x64_image_entry = global i64 4198646, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [7 x i8] c"\73\65\67\70\66\78\00", align 1
@x64_mod_names = global [1 x ptr] [ptr @x64_mod_name_0], align 8
@x64_mod_soname_0 = private unnamed_addr constant [1 x i8] c"\00", align 1
@x64_mod_soname = global [1 x ptr] [ptr @x64_mod_soname_0], align 8
@x64_mod_base = global [1 x i64] [i64 4194304], align 8
@x64_mod_size = global [1 x i64] [i64 24576], align 8
@x64_mod_preload = global [1 x i64] [i64 0], align 8

; exported symbols for dlsym (docs/m2-design.md 4.5).
@x64_sym_count = global i64 0, align 8
@x64_sym_names = global [0 x ptr] zeroinitializer, align 8
@x64_sym_addr = global [0 x i64] zeroinitializer, align 8
@x64_sym_mod = global [0 x i64] zeroinitializer, align 8
@x64_sym_kind = global [0 x i64] zeroinitializer, align 8

; diagnostic function table for the runtime (docs/m3-design.md 6.3).
@x64_diag_name_0 = private unnamed_addr constant [6 x i8] c"\66\6c\75\73\68\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [6 x i8] c"\70\75\74\63\5f\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [6 x i8] c"\70\75\74\73\5f\00", align 1
@x64_diag_name_3 = private unnamed_addr constant [7 x i8] c"\70\75\74\68\65\78\00", align 1
@x64_diag_name_4 = private unnamed_addr constant [6 x i8] c"\63\68\65\63\6b\00", align 1
@x64_diag_name_5 = private unnamed_addr constant [15 x i8] c"\6e\6f\74\72\61\63\6b\5f\74\61\72\67\65\74\00", align 1
@x64_diag_name_6 = private unnamed_addr constant [12 x i8] c"\6e\6f\74\72\61\63\6b\5f\6a\6d\70\00", align 1
@x64_diag_name_7 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 8, align 8
@x64_diag_fn_addr = global [8 x i64] [i64 4198400, i64 4198434, i64 4198460, i64 4198495, i64 4198539, i64 4198619, i64 4198637, i64 4198646], align 8
@x64_diag_fn_size = global [8 x i64] [i64 34, i64 26, i64 35, i64 44, i64 80, i64 18, i64 9, i64 1100], align 8
@x64_diag_fn_name = global [8 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2, ptr @x64_diag_name_3, ptr @x64_diag_name_4, ptr @x64_diag_name_5, ptr @x64_diag_name_6, ptr @x64_diag_name_7], align 8

; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\f6\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\f0\23\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\42\05\00\00\00\00\00\00\42\05\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\02\01\00\00\00\00\00\00\02\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\40\01\00\00\00\00\00\00\40\31\40\00\00\00\00\00\40\31\40\00\00\00\00\00\00\00\00\00\00\00\00\00\20\21\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\a4\98\f4\fb\98\29\ff\9d\8f\68\f9\56\94\11\02\2c\72\34\52\f3", align 1
@x64_img_0_1 = private unnamed_addr constant [1346 x i8] c"\b8\01\00\00\00\be\60\32\40\00\48\8b\15\37\22\00\00\48\89\c7\0f\05\48\c7\05\27\22\00\00\00\00\00\00\c3\48\8b\05\1f\22\00\00\48\8d\50\01\48\89\15\14\22\00\00\40\88\b8\60\32\40\00\c3\0f\b6\07\84\c0\74\1b\53\48\8d\5f\01\0f\be\f8\e8\d2\ff\ff\ff\48\83\c3\01\0f\b6\43\ff\84\c0\75\ec\5b\c3\c3\55\53\48\89\fd\bb\3c\00\00\00\48\89\e8\89\d9\48\d3\e8\83\e0\0f\0f\be\b8\00\20\40\00\e8\a2\ff\ff\ff\83\eb\04\83\fb\fc\75\e1\5b\5d\c3\55\53\48\89\f5\48\89\d3\e8\a4\ff\ff\ff\bf\11\20\40\00\e8\9a\ff\ff\ff\48\89\ef\e8\b5\ff\ff\ff\bf\17\20\40\00\e8\88\ff\ff\ff\48\89\df\e8\a3\ff\ff\ff\bf\0a\00\00\00\e8\5c\ff\ff\ff\e8\35\ff\ff\ff\48\39\dd\74\08\48\83\05\68\21\00\00\01\5b\5d\c3\48\b8\ef\be\fe\ca\ce\fa\ed\fe\48\89\05\54\20\00\00\c3\b8\db\10\40\00\3e\ff\e0\c3\41\55\41\54\55\53\b8\9e\00\00\00\bf\02\10\00\00\be\00\32\40\00\ba\00\00\00\00\0f\05\48\85\c0\75\16\b8\9e\00\00\00\bf\01\10\00\00\be\c0\31\40\00\0f\05\48\85\c0\74\23\bf\1e\20\40\00\e8\05\ff\ff\ff\e8\c4\fe\ff\ff\ba\00\00\00\00\b8\3c\00\00\00\bf\01\00\00\00\48\89\d6\0f\05\49\bd\11\11\11\11\11\11\11\11\4c\89\2d\9f\20\00\00\49\bc\22\22\22\22\22\22\22\22\4c\89\25\4e\20\00\00\bd\80\31\40\00\48\bb\33\33\33\33\33\33\33\33\48\89\1d\f8\1f\00\00\48\89\e8\48\8b\00\48\89\da\48\89\c6\bf\91\20\40\00\e8\ed\fe\ff\ff\48\89\e8\2e\48\8b\00\48\89\da\48\89\c6\bf\9d\20\40\00\e8\d6\fe\ff\ff\48\89\e8\36\48\8b\00\48\89\da\48\89\c6\bf\b8\20\40\00\e8\bf\fe\ff\ff\48\89\e8\3e\48\8b\00\48\89\da\48\89\c6\bf\a6\20\40\00\e8\a8\fe\ff\ff\48\89\e8\26\48\8b\00\48\89\da\48\89\c6\bf\af\20\40\00\e8\91\fe\ff\ff\48\89\e8\2e\3e\48\8b\00\48\89\da\48\89\c6\bf\31\20\40\00\e8\79\fe\ff\ff\48\89\e8\2e\2e\48\8b\00\48\89\da\48\89\c6\bf\37\20\40\00\e8\61\fe\ff\ff\48\89\e8\2e\8b\00\ba\33\33\33\33\48\89\c6\bf\41\20\40\00\e8\49\fe\ff\ff\48\89\e8\48\2e\8b\00\ba\33\33\33\33\48\89\c6\bf\3d\20\40\00\e8\30\fe\ff\ff\bb\00\00\00\00\48\89\d8\48\64\8b\00\ba\11\11\11\11\48\89\c6\bf\46\20\40\00\e8\12\fe\ff\ff\48\89\d8\2e\64\48\8b\00\4c\89\ea\48\89\c6\bf\c1\20\40\00\e8\fa\fd\ff\ff\48\89\d8\64\2e\48\8b\00\4c\89\ea\48\89\c6\bf\4f\20\40\00\e8\e2\fd\ff\ff\48\89\d8\3e\65\48\8b\00\4c\89\e2\48\89\c6\bf\55\20\40\00\e8\ca\fd\ff\ff\48\89\d8\65\3e\48\8b\00\4c\89\e2\48\89\c6\bf\85\20\40\00\e8\b2\fd\ff\ff\48\89\d8\26\64\48\8b\00\4c\89\ea\48\89\c6\bf\5b\20\40\00\e8\9a\fd\ff\ff\48\89\d8\36\65\48\8b\00\4c\89\e2\48\89\c6\bf\61\20\40\00\e8\82\fd\ff\ff\48\89\d8\64\65\48\8b\00\4c\89\e2\48\89\c6\bf\79\20\40\00\e8\6a\fd\ff\ff\48\89\d8\65\64\48\8b\00\4c\89\ea\48\89\c6\bf\67\20\40\00\e8\52\fd\ff\ff\48\89\d8\64\65\2e\48\8b\00\4c\89\e2\48\89\c6\bf\6d\20\40\00\e8\39\fd\ff\ff\48\89\d8\2e\64\65\48\8b\00\4c\89\e2\48\89\c6\bf\76\20\40\00\e8\20\fd\ff\ff\48\89\d8\3e\64\65\3e\48\8b\00\4c\89\e2\48\89\c6\bf\7f\20\40\00\e8\06\fd\ff\ff\48\c7\05\f0\1d\00\00\00\00\00\00\48\ba\01\00\00\00\00\00\aa\aa\48\89\e8\48\89\10\48\8b\35\d9\1d\00\00\bf\8b\20\40\00\e8\da\fc\ff\ff\48\ba\02\00\00\00\00\00\aa\aa\48\89\e8\2e\48\89\10\48\8b\35\b7\1d\00\00\bf\97\20\40\00\e8\b8\fc\ff\ff\48\ba\03\00\00\00\00\00\aa\aa\48\89\e8\3e\48\89\10\48\8b\35\95\1d\00\00\bf\a0\20\40\00\e8\96\fc\ff\ff\48\ba\04\00\00\00\00\00\aa\aa\48\89\e8\26\48\89\10\48\8b\35\73\1d\00\00\bf\a9\20\40\00\e8\74\fc\ff\ff\48\ba\05\00\00\00\00\00\aa\aa\48\89\e8\36\48\89\10\48\8b\35\51\1d\00\00\bf\b2\20\40\00\e8\52\fc\ff\ff\48\c7\05\bc\1d\00\00\00\00\00\00\48\ba\06\00\00\00\00\00\aa\aa\48\89\d8\64\2e\48\89\10\48\8b\35\a3\1d\00\00\bf\bb\20\40\00\e8\24\fc\ff\ff\2e\3e\90\66\66\2e\0f\1f\84\00\00\00\00\00\2e\0f\1f\40\00\3e\0f\1f\44\00\00\2e\2e\90\48\be\5a\5a\5a\5a\5a\5a\5a\5a\48\89\f2\bf\c7\20\40\00\e8\f1\fb\ff\ff\e8\3c\fc\ff\ff\48\8b\35\9a\1c\00\00\48\bd\ef\be\fe\ca\ce\fa\ed\fe\48\89\ea\bf\d0\20\40\00\e8\ce\fb\ff\ff\48\c7\05\78\1c\00\00\00\00\00\00\b8\db\10\40\00\3e\ff\d0\48\8b\35\69\1c\00\00\48\89\ea\bf\df\20\40\00\e8\a7\fb\ff\ff\48\c7\05\51\1c\00\00\00\00\00\00\e8\f9\fb\ff\ff\48\8b\35\45\1c\00\00\48\89\ea\bf\ec\20\40\00\e8\83\fb\ff\ff\bf\f8\20\40\00\e8\2a\fb\ff\ff\48\8b\2d\27\1d\00\00\48\89\ef\e8\3e\fb\ff\ff\bf\0a\00\00\00\e8\f7\fa\ff\ff\e8\d0\fa\ff\ff\b8\3c\00\00\00\48\89\ef\48\89\de\48\89\da\0f\05\eb\fe", align 1
@x64_img_0_2 = private unnamed_addr constant [258 x i8] c"\30\31\32\33\34\35\36\37\38\39\61\62\63\64\65\66\00\20\67\6f\74\3d\00\20\77\61\6e\74\3d\00\61\72\63\68\5f\70\72\63\74\6c\20\66\61\69\6c\65\64\0a\00\63\73\5f\64\73\00\63\73\5f\63\73\00\72\65\78\5f\63\73\33\32\00\72\65\78\5f\66\73\33\32\00\66\73\5f\63\73\00\64\73\5f\67\73\00\65\73\5f\66\73\00\73\73\5f\67\73\00\67\73\5f\66\73\00\66\73\5f\67\73\5f\63\73\00\63\73\5f\66\73\5f\67\73\00\64\73\5f\66\73\5f\67\73\5f\64\73\00\73\74\6f\72\65\5f\70\6c\61\69\6e\00\73\74\6f\72\65\5f\63\73\00\73\74\6f\72\65\5f\64\73\00\73\74\6f\72\65\5f\65\73\00\73\74\6f\72\65\5f\73\73\00\73\74\6f\72\65\5f\63\73\5f\66\73\00\6e\6f\70\5f\73\70\61\6e\00\6e\6f\74\72\61\63\6b\5f\64\69\72\65\63\74\00\6e\6f\74\72\61\63\6b\5f\63\61\6c\6c\00\6e\6f\74\72\61\63\6b\5f\6a\6d\70\00\66\61\69\6c\75\72\65\73\3d\00", align 1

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
@x64_win_size = global [32 x i64] [i64 24576, i64 4194304, i64 16777216, i64 65536, i64 8392704, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0, i64 0], align 8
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
  %t3 = icmp ule i64 %width, 1346
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 1346, %width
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
  %t1 = getelementptr [24576 x i8], ptr @x64_mem, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t1, ptr align 1 @x64_img_0_0, i64 436, i1 false)
  %t2 = getelementptr [24576 x i8], ptr @x64_mem, i64 0, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 1346, i1 false)
  %t3 = getelementptr [24576 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 258, i1 false)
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
@x64_dispatch_addr = private constant [21 x i64] [
    i64 4198400,
    i64 4198434,
    i64 4198460,
    i64 4198467,
    i64 4198472,
    i64 4198492,
    i64 4198494,
    i64 4198495,
    i64 4198505,
    i64 4198536,
    i64 4198539,
    i64 4198608,
    i64 4198616,
    i64 4198619,
    i64 4198637,
    i64 4198645,
    i64 4198646,
    i64 4198679,
    i64 4198701,
    i64 4198736,
    i64 4199744
], align 8
@x64_dispatch_fn = private constant [21 x ptr] [
    ptr @x64_0000000000401000_flush,
    ptr @x64_0000000000401022_putc_,
    ptr @x64_000000000040103c_puts_,
    ptr @x64_000000000040103c_puts_,
    ptr @x64_000000000040103c_puts_,
    ptr @x64_000000000040103c_puts_,
    ptr @x64_000000000040103c_puts_,
    ptr @x64_000000000040105f_puthex,
    ptr @x64_000000000040105f_puthex,
    ptr @x64_000000000040105f_puthex,
    ptr @x64_000000000040108b_check,
    ptr @x64_000000000040108b_check,
    ptr @x64_000000000040108b_check,
    ptr @x64_00000000004010db_notrack_target,
    ptr @x64_00000000004010ed_notrack_jmp,
    ptr @x64_00000000004010ed_notrack_jmp,
    ptr @x64_00000000004010f6__start,
    ptr @x64_00000000004010f6__start,
    ptr @x64_00000000004010f6__start,
    ptr @x64_00000000004010f6__start,
    ptr @x64_00000000004010f6__start
], align 8
@x64_dispatch_kind = private constant [21 x i8] [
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
  %t3 = phi i64 [ 21, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [21 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [21 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [21 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define internal void @x64_0000000000401000_flush(ptr %st) {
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
  %t21 = add i64 0, 1
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t23 = and i64 %t21, 4294967295
  store i64 %t23, ptr %t22
  %t24 = add i64 0, 4207200
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t26 = and i64 %t24, 4294967295
  store i64 %t26, ptr %t25
  %t27 = add i64 0, 4207176
  %t28 = call ptr @x64_addr(i64 %t27, i64 8)
  call void @__x64_perm_read(i64 %t27, i64 8)
  %t29 = load volatile i64, ptr %t28, align 1
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t29, ptr %t30
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t32 = load i64, ptr %t31
  %t33 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t32, ptr %t33
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t35 = load i64, ptr %t34
  %t36 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t37 = load i64, ptr %t36
  %t38 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t39 = load i64, ptr %t38
  %t40 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t41 = load i64, ptr %t40
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t43 = load i64, ptr %t42
  %t44 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t45 = load i64, ptr %t44
  %t46 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t47 = load i64, ptr %t46
  %t48 = call i64 @__x64_syscall(ptr %st, i64 %t35, i64 %t37, i64 %t39, i64 %t41, i64 %t43, i64 %t45, i64 %t47)
  %t49 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t48, ptr %t49
  %t50 = add i64 0, 0
  %t51 = add i64 0, 4207176
  %t52 = add i64 0, 8
  %t53 = call ptr @x64_store_addr(ptr %st, i64 %t51, i64 %t52)
  call void @__x64_perm_write(i64 %t51, i64 %t52)
  store volatile i64 %t50, ptr %t53, align 1
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t55 = load i64, ptr %t54
  %t56 = icmp eq i64 %t55, 0
  br i1 %t56, label %x64flat57, label %x64frame57
x64flat57:
  ret void
x64frame57:
  %t58 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t59 = load i64, ptr %t58
  %t60 = call ptr @x64_addr(i64 %t59, i64 8)
  call void @__x64_perm_read(i64 %t59, i64 8)
  %t61 = load volatile i64, ptr %t60, align 1
  %t62 = icmp eq i64 %t61, %t55
  %t63 = icmp eq i64 %t55, -1
  %t64 = or i1 %t62, %t63
  br i1 %t64, label %x64ok65, label %x64bad65
x64bad65:
  call void @__x64_trap(i64 4198433, i64 8)
  unreachable
x64ok65:
  %t66 = add i64 %t59, 8
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t66, ptr %t67
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t61, ptr %t68
  ret void
}
define internal void @x64_0000000000401022_putc_(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198434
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
  call void @__x64_trap(i64 4198434, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198434, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198434 [
  ]
L4198434:
  store i64 4198434, ptr %t1
  %t21 = add i64 0, 4207176
  %t22 = call ptr @x64_addr(i64 %t21, i64 8)
  call void @__x64_perm_read(i64 %t21, i64 8)
  %t23 = load volatile i64, ptr %t22, align 1
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t23, ptr %t24
  %t25 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t26 = load i64, ptr %t25
  %t27 = add i64 %t26, 1
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t27, ptr %t28
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t30 = load i64, ptr %t29
  %t31 = add i64 0, 4207176
  %t32 = add i64 0, 8
  %t33 = call ptr @x64_store_addr(ptr %st, i64 %t31, i64 %t32)
  call void @__x64_perm_write(i64 %t31, i64 %t32)
  store volatile i64 %t30, ptr %t33, align 1
  %t34 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t35 = load i8, ptr %t34
  %t36 = zext i8 %t35 to i64
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t38 = load i64, ptr %t37
  %t39 = add i64 %t38, 4207200
  %t40 = add i64 0, 1
  %t41 = call ptr @x64_store_addr(ptr %st, i64 %t39, i64 %t40)
  call void @__x64_perm_write(i64 %t39, i64 %t40)
  %t42 = trunc i64 %t36 to i8
  store volatile i8 %t42, ptr %t41, align 1
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t44 = load i64, ptr %t43
  %t45 = icmp eq i64 %t44, 0
  br i1 %t45, label %x64flat46, label %x64frame46
x64flat46:
  ret void
x64frame46:
  %t47 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t48 = load i64, ptr %t47
  %t49 = call ptr @x64_addr(i64 %t48, i64 8)
  call void @__x64_perm_read(i64 %t48, i64 8)
  %t50 = load volatile i64, ptr %t49, align 1
  %t51 = icmp eq i64 %t50, %t44
  %t52 = icmp eq i64 %t44, -1
  %t53 = or i1 %t51, %t52
  br i1 %t53, label %x64ok54, label %x64bad54
x64bad54:
  call void @__x64_trap(i64 4198459, i64 8)
  unreachable
x64ok54:
  %t55 = add i64 %t48, 8
  %t56 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t55, ptr %t56
  %t57 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t50, ptr %t57
  ret void
}
define internal void @x64_000000000040103c_puts_(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198460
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
  call void @__x64_trap(i64 4198460, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198460, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198460 [
    i64 4198467, label %L4198467
    i64 4198472, label %L4198472
    i64 4198492, label %L4198492
    i64 4198494, label %L4198494
  ]
L4198460:
  store i64 4198460, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t22 = load i64, ptr %t21
  %t23 = call ptr @x64_addr(i64 %t22, i64 1)
  call void @__x64_perm_read(i64 %t22, i64 1)
  %t24 = load volatile i8, ptr %t23, align 1
  %t25 = zext i8 %t24 to i64
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t27 = and i64 %t25, 4294967295
  store i64 %t27, ptr %t26
  %t28 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t29 = load i8, ptr %t28
  %t30 = zext i8 %t29 to i64
  %t31 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t32 = load i8, ptr %t31
  %t33 = zext i8 %t32 to i64
  %t34 = trunc i64 %t30 to i8
  %t35 = trunc i64 %t33 to i8
  %t36 = and i8 %t34, %t35
  %t37 = icmp eq i8 %t36, 0
  %t38 = icmp slt i8 %t36, 0
  %t39 = icmp eq i1 true, false
  %t40 = icmp eq i1 true, false
  %t41 = call i8 @llvm.ctpop.i8(i8 %t36)
  %t42 = and i8 %t41, 1
  %t43 = icmp eq i8 %t42, 0
  %t44 = load i64, ptr %t2
  %t45 = and i64 %t44, -2246
  %t46 = select i1 %t37, i64 64, i64 0
  %t47 = select i1 %t38, i64 128, i64 0
  %t48 = select i1 %t40, i64 2048, i64 0
  %t49 = select i1 %t43, i64 4, i64 0
  %t50 = or i64 %t46, %t47
  %t51 = or i64 %t50, %t48
  %t52 = or i64 %t51, %t49
  %t53 = select i1 %t39, i64 1, i64 0
  %t54 = or i64 %t52, %t53
  %t55 = or i64 %t54, %t45
  store i64 %t55, ptr %t2
  %t56 = load i64, ptr %t2
  %t57 = and i64 %t56, 64
  %t58 = icmp ne i64 %t57, 0
  br i1 %t58, label %L4198494, label %L4198467
L4198467:
  store i64 4198467, ptr %t1
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t60 = load i64, ptr %t59
  %t61 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t62 = load i64, ptr %t61
  %t63 = sub i64 %t62, 8
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t63, ptr %t64
  %t65 = add i64 0, 8
  %t66 = call ptr @x64_store_addr(ptr %st, i64 %t63, i64 %t65)
  call void @__x64_perm_write(i64 %t63, i64 %t65)
  store volatile i64 %t60,
 ptr %t66, align 1
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t68 = load i64, ptr %t67
  %t69 = add i64 %t68, 1
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t69, ptr %t70
  br label %L4198472
L4198472:
  store i64 4198472, ptr %t1
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t72 = load i8, ptr %t71
  %t73 = zext i8 %t72 to i64
  %t74 = trunc i64 %t73 to i8
  %t75 = sext i8 %t74 to i64
  %t76 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t77 = and i64 %t75, 4294967295
  store i64 %t77, ptr %t76
  %t78 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t79 = load i64, ptr %t78
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t81 = load i64, ptr %t80
  %t82 = sub i64 %t81, 8
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t82, ptr %t83
  %t84 = add i64 0, 8
  %t85 = call ptr @x64_store_addr(ptr %st, i64 %t82, i64 %t84)
  call void @__x64_perm_write(i64 %t82, i64 %t84)
  %t86 = add i64 0, 4198480
  store volatile i64 %t86, ptr %t85, align 1
  %t87 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t86, ptr %t87
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198434, ptr %t88
  call void @x64_0000000000401022_putc_(ptr %st)
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t79, ptr %t89
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t91 = load i64, ptr %t90
  %t92 = add i64 0, 1
  %t93 = add i64 %t91, %t92
  %t94 = icmp ult i64 %t93, %t91
  %t95 = icmp eq i64 %t93, 0
  %t96 = icmp slt i64 %t93, 0
  %t97 = xor i64 %t91, %t93
  %t98 = xor i64 %t92, %t93
  %t99 = and i64 %t97, %t98
  %t100 = icmp slt i64 %t99, 0
  %t101 = trunc i64 %t93 to i8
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
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t93, ptr %t117
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t119 = load i64, ptr %t118
  %t120 = add i64 %t119, -1
  %t121 = call ptr @x64_addr(i64 %t120, i64 1)
  call void @__x64_perm_read(i64 %t120, i64 1)
  %t122 = load volatile i8, ptr %t121, align 1
  %t123 = zext i8 %t122 to i64
  %t124 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t125 = and i64 %t123, 4294967295
  store i64 %t125, ptr %t124
  %t126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t127 = load i8, ptr %t126
  %t128 = zext i8 %t127 to i64
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t130 = load i8, ptr %t129
  %t131 = zext i8 %t130 to i64
  %t132 = trunc i64 %t128 to i8
  %t133 = trunc i64 %t131 to i8
  %t134 = and i8 %t132, %t133
  %t135 = icmp eq i8 %t134, 0
  %t136 = icmp slt i8 %t134, 0
  %t137 = icmp eq i1 true, false
  %t138 = icmp eq i1 true, false
  %t139 = call i8 @llvm.ctpop.i8(i8 %t134)
  %t140 = and i8 %t139, 1
  %t141 = icmp eq i8 %t140, 0
  %t142 = load i64, ptr %t2
  %t143 = and i64 %t142, -2246
  %t144 = select i1 %t135, i64 64, i64 0
  %t145 = select i1 %t136, i64 128, i64 0
  %t146 = select i1 %t138, i64 2048, i64 0
  %t147 = select i1 %t141, i64 4, i64 0
  %t148 = or i64 %t144, %t145
  %t149 = or i64 %t148, %t146
  %t150 = or i64 %t149, %t147
  %t151 = select i1 %t137, i64 1, i64 0
  %t152 = or i64 %t150, %t151
  %t153 = or i64 %t152, %t143
  store i64 %t153, ptr %t2
  %t154 = load i64, ptr %t2
  %t155 = and i64 %t154, 64
  %t156 = icmp ne i64 %t155, 0
  %t157 = xor i1 %t156, true
  br i1 %t157, label %L4198472, label %L4198492
L4198492:
  store i64 4198492, ptr %t1
  %t158 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t159 = load i64, ptr %t158
  %t160 = call ptr @x64_addr(i64 %t159, i64 8)
  call void @__x64_perm_read(i64 %t159, i64 8)
  %t161 = load volatile i64,
 ptr %t160, align 1
  %t162 = add i64 %t159, 8
  %t163 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t162, ptr %t163
  %t164 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t161, ptr %t164
  %t165 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t166 = load i64, ptr %t165
  %t167 = icmp eq i64 %t166, 0
  br i1 %t167, label %x64flat168, label %x64frame168
x64flat168:
  ret void
x64frame168:
  %t169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t170 = load i64, ptr %t169
  %t171 = call ptr @x64_addr(i64 %t170, i64 8)
  call void @__x64_perm_read(i64 %t170, i64 8)
  %t172 = load volatile i64, ptr %t171, align 1
  %t173 = icmp eq i64 %t172, %t166
  %t174 = icmp eq i64 %t166, -1
  %t175 = or i1 %t173, %t174
  br i1 %t175, label %x64ok176, label %x64bad176
x64bad176:
  call void @__x64_trap(i64 4198493, i64 8)
  unreachable
x64ok176:
  %t177 = add i64 %t170, 8
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t177, ptr %t178
  %t179 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t172, ptr %t179
  ret void
L4198494:
  store i64 4198494, ptr %t1
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t181 = load i64, ptr %t180
  %t182 = icmp eq i64 %t181, 0
  br i1 %t182, label %x64flat183, label %x64frame183
x64flat183:
  ret void
x64frame183:
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t185 = load i64, ptr %t184
  %t186 = call ptr @x64_addr(i64 %t185, i64 8)
  call void @__x64_perm_read(i64 %t185, i64 8)
  %t187 = load volatile i64, ptr %t186, align 1
  %t188 = icmp eq i64 %t187, %t181
  %t189 = icmp eq i64 %t181, -1
  %t190 = or i1 %t188, %t189
  br i1 %t190, label %x64ok191, label %x64bad191
x64bad191:
  call void @__x64_trap(i64 4198494, i64 8)
  unreachable
x64ok191:
  %t192 = add i64 %t185, 8
  %t193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t192, ptr %t193
  %t194 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t187, ptr %t194
  ret void
}
define internal void @x64_000000000040105f_puthex(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198495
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
  call void @__x64_trap(i64 4198495, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198495, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198495 [
    i64 4198505, label %L4198505
    i64 4198536, label %L4198536
  ]
L4198495:
  store i64 4198495, ptr %t1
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
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t38 = load i64, ptr %t37
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t38, ptr %t39
  %t40 = add i64 0, 60
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t42 = and i64 %t40, 4294967295
  store i64 %t42, ptr %t41
  br label %L4198505
L4198505:
  store i64 4198505, ptr %t1
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t44 = load i64, ptr %t43
  %t45 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t44, ptr %t45
  %t46 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t47 = load i32, ptr %t46
  %t48 = zext i32 %t47 to i64
  %t49 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t50 = and i64 %t48, 4294967295
  store i64 %t50, ptr %t49
  %t51 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t52 = load i8, ptr %t51
  %t53 = zext i8 %t52 to i64
  %t54 = and i64 %t53, 63
  %t55 = icmp ne i64 %t54, 0
  %t56 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t57 = load i64, ptr %t56
  %t58 = lshr i64 %t57, %t54
  %t59 = sub i64 %t54, 1
  %t60 = and i64 %t59, 63
  %t61 = lshr i64 %t57, %t60
  %t62 = and i64 %t61, 1
  %t63 = icmp ne i64 %t62, 0
  %t64 = icmp slt i64 %t57, 0
  %t65 = icmp eq i64 %t54, 1
  %t66 = and i1 %t65, %t64
  %t67 = icmp eq i64 %t58, 0
  %t68 = icmp slt i64 %t58, 0
  %t69 = trunc i64 %t58 to i8
  %t70 = call i8 @llvm.ctpop.i8(i8 %t69)
  %t71 = and i8 %t70, 1
  %t72 = icmp eq i8 %t71, 0
  %t73 = load i64, ptr %t2
  %t74 = load i64, ptr %t2
  %t75 = and i64 %t74, -2246
  %t76 = select i1 %t67, i64 64, i64 0
  %t77 = select i1 %t68, i64 128, i64 0
  %t78 = select i1 %t66, i64 2048, i64 0
  %t79 = select i1 %t72, i64 4, i64 0
  %t80 = or i64 %t76, %t77
  %t81 = or i64 %t80, %t78
  %t82 = or i64 %t81, %t79
  %t83 = select i1 %t63, i64 1, i64 0
  %t84 = or i64 %t82, %t83
  %t85 = or i64 %t84, %t75
  store i64 %t85, ptr %t2
  %t86 = load i64, ptr %t2
  %t87 = select i1 %t55, i64 %t86, i64 %t73
  store i64 %t87, ptr %t2
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t58, ptr %t88
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t90 = load i32, ptr %t89
  %t91 = zext i32 %t90 to i64
  %t92 = add i64 0, 15
  %t93 = trunc i64 %t91 to i32
  %t94 = trunc i64 %t92 to i32
  %t95 = and i32 %t93, %t94
  %t96 = icmp eq i32 %t95, 0
  %t97 = icmp slt i32 %t95, 0
  %t98 = icmp eq i1 true, false
  %t99 = icmp eq i1 true, false
  %t100 = trunc i32 %t95 to i8
  %t101 = call i8 @llvm.ctpop.i8(i8 %t100)
  %t102 = and i8 %t101, 1
  %t103 = icmp eq i8 %t102, 0
  %t104 = load i64, ptr %t2
  %t105 = and i64 %t104, -2246
  %t106 = select i1 %t96, i64 64, i64 0
  %t107 = select i1 %t97, i64 128, i64 0
  %t108 = select i1 %t99, i64 2048, i64 0
  %t109 = select i1 %t103, i64 4, i64 0
  %t110 = or i64 %t106, %t107
  %t111 = or i64 %t110, %t108
  %t112 = or i64 %t111, %t109
  %t113 = select i1 %t98, i64 1, i64 0
  %t114 = or i64 %t112, %t113
  %t115 = or i64 %t114, %t105
  store i64 %t115, ptr %t2
  %t116 = zext i32 %t95 to i64
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t118 = and i64 %t116, 4294967295
  store i64 %t118, ptr %t117
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t120 = load i64, ptr %t119
  %t121 = add i64 %t120, 4202496
  %t122 = call ptr @x64_addr(i64 %t121, i64 1)
  call void @__x64_perm_read(i64 %t121, i64 1)
  %t123 = load volatile i8, ptr %t122, align 1
  %t124 = zext i8 %t123 to i64
  %t125 = trunc i64 %t124 to i8
  %t126 = sext i8 %t125 to i64
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t128 = and i64 %t126, 4294967295
  store i64 %t128, ptr %t127
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t130 = load i64, ptr %t129
  %t131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t132 = load i64, ptr %t131
  %t133 = sub i64 %t132, 8
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t133, ptr %t134
  %t135 = add i64 0, 8
  %t136 = call ptr @x64_store_addr(ptr %st, i64 %t133, i64 %t135)
  call void @__x64_perm_write(i64 %t133, i64 %t135)
  %t137 = add i64 0, 4198528
  store volatile i64 %t137, ptr %t136, align 1
  %t138 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t137, ptr %t138
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198434, ptr %t139
  call void @x64_0000000000401022_putc_(ptr %st)
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t130, ptr %t140
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t142 = load i32, ptr %t141
  %t143 = zext i32 %t142 to i64
  %t144 = add i64 0, 4
  %t145 = trunc i64 %t143 to i32
  %t146 = trunc i64 %t144 to i32
  %t147 = sub i32 %t145, %t146
  %t148 = icmp ult i32 %t145, %t146
  %t149 = icmp eq i32 %t147, 0
  %t150 = icmp slt i32 %t147, 0
  %t151 = xor i32 %t145, %t146
  %t152 = xor i32 %t145, %t147
  %t153 = and i32 %t151, %t152
  %t154 = icmp slt i32 %t153, 0
  %t155 = trunc i32 %t147 to i8
  %t156 = call i8 @llvm.ctpop.i8(i8 %t155)
  %t157 = and i8 %t156, 1
  %t158 = icmp eq i8 %t157, 0
  %t159 = load i64, ptr %t2
  %t160 = and i64 %t159, -2246
  %t161 = select i1 %t149, i64 64, i64 0
  %t162 = select i1 %t150, i64 128, i64 0
  %t163 = select i1 %t154, i64 2048, i64 0
  %t164 = select i1 %t158, i64 4, i64 0
  %t165 = or i64 %t161, %t162
  %t166 = or i64 %t165, %t163
  %t167 = or i64 %t166, %t164
  %t168 = select i1 %t148, i64 1, i64 0
  %t169 = or i64 %t167, %t168
  %t170 = or i64 %t169, %t160
  store i64 %t170, ptr %t2
  %t171 = zext i32 %t147 to i64
  %t172 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t173 = and i64 %t171, 4294967295
  store i64 %t173, ptr %t172
  %t174 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t175 = load i32, ptr %t174
  %t176 = zext i32 %t175 to i64
  %t177 = add i64 0, 18446744073709551612
  %t178 = trunc i64 %t176 to i32
  %t179 = trunc i64 %t177 to i32
  %t180 = sub i32 %t178, %t179
  %t181 = icmp ult i32 %t178, %t179
  %t182 = icmp eq i32 %t180, 0
  %t183 = icmp slt i32 %t180, 0
  %t184 = xor i32 %t178, %t179
  %t185 = xor i32 %t178, %t180
  %t186 = and i32 %t184, %t185
  %t187 = icmp slt i32 %t186, 0
  %t188 = trunc i32 %t180 to i8
  %t189 = call i8 @llvm.ctpop.i8(i8 %t188)
  %t190 = and i8 %t189, 1
  %t191 = icmp eq i8 %t190, 0
  %t192 = load i64, ptr %t2
  %t193 = and i64 %t192, -2246
  %t194 = select i1 %t182, i64 64, i64 0
  %t195 = select i1 %t183, i64 128, i64 0
  %t196 = select i1 %t187, i64 2048, i64 0
  %t197 = select i1 %t191, i64 4, i64 0
  %t198 = or i64 %t194, %t195
  %t199 = or i64 %t198, %t196
  %t200 = or i64 %t199, %t197
  %t201 = select i1 %t181, i64 1, i64 0
  %t202 = or i64 %t200, %t201
  %t203 = or i64 %t202, %t193
  store i64 %t203, ptr %t2
  %t204 = load i64, ptr %t2
  %t205 = and i64 %t204, 64
  %t206 = icmp ne i64 %t205, 0
  %t207 = xor i1 %t206, true
  br i1 %t207, label %L4198505, label %L4198536
L4198536:
  store i64 4198536, ptr %t1
  %t208 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t209 = load i64, ptr %t208
  %t210 = call ptr @x64_addr(i64 %t209, i64 8)
  call void @__x64_perm_read(i64 %t209, i64 8)
  %t211 = load volatile i64,
 ptr %t210, align 1
  %t212 = add i64 %t209, 8
  %t213 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t212, ptr %t213
  %t214 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t211, ptr %t214
  %t215 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t216 = load i64, ptr %t215
  %t217 = call ptr @x64_addr(i64 %t216, i64 8)
  call void @__x64_perm_read(i64 %t216, i64 8)
  %t218 = load volatile i64,
 ptr %t217, align 1
  %t219 = add i64 %t216, 8
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t219, ptr %t220
  %t221 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t218, ptr %t221
  %t222 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t223 = load i64, ptr %t222
  %t224 = icmp eq i64 %t223, 0
  br i1 %t224, label %x64flat225, label %x64frame225
x64flat225:
  ret void
x64frame225:
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t227 = load i64, ptr %t226
  %t228 = call ptr @x64_addr(i64 %t227, i64 8)
  call void @__x64_perm_read(i64 %t227, i64 8)
  %t229 = load volatile i64, ptr %t228, align 1
  %t230 = icmp eq i64 %t229, %t223
  %t231 = icmp eq i64 %t223, -1
  %t232 = or i1 %t230, %t231
  br i1 %t232, label %x64ok233, label %x64bad233
x64bad233:
  call void @__x64_trap(i64 4198538, i64 8)
  unreachable
x64ok233:
  %t234 = add i64 %t227, 8
  %t235 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t234, ptr %t235
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t229, ptr %t236
  ret void
}
define internal void @x64_000000000040108b_check(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198539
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
  call void @__x64_trap(i64 4198539, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198539, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198539 [
    i64 4198608, label %L4198608
    i64 4198616, label %L4198616
  ]
L4198539:
  store i64 4198539, ptr %t1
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
  %t37 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t38 = load i64, ptr %t37
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t38, ptr %t39
  %t40 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t41 = load i64, ptr %t40
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t41, ptr %t42
  %t43 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t44 = load i64, ptr %t43
  %t45 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t46 = load i64, ptr %t45
  %t47 = sub i64 %t46, 8
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t47, ptr %t48
  %t49 = add i64 0, 8
  %t50 = call ptr @x64_store_addr(ptr %st, i64 %t47, i64 %t49)
  call void @__x64_perm_write(i64 %t47, i64 %t49)
  %t51 = add i64 0, 4198552
  store volatile i64 %t51, ptr %t50, align 1
  %t52 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t51, ptr %t52
  %t53 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198460, ptr %t53
  call void @x64_000000000040103c_puts_(ptr %st)
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t44, ptr %t54
  %t55 = add i64 0, 4202513
  %t56 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t57 = and i64 %t55, 4294967295
  store i64 %t57, ptr %t56
  %t58 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t59 = load i64, ptr %t58
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t61 = load i64, ptr %t60
  %t62 = sub i64 %t61, 8
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t62, ptr %t63
  %t64 = add i64 0, 8
  %t65 = call ptr @x64_store_addr(ptr %st, i64 %t62, i64 %t64)
  call void @__x64_perm_write(i64 %t62, i64 %t64)
  %t66 = add i64 0, 4198562
  store volatile i64 %t66, ptr %t65, align 1
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t66, ptr %t67
  %t68 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198460, ptr %t68
  call void @x64_000000000040103c_puts_(ptr %st)
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t59, ptr %t69
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t71 = load i64, ptr %t70
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t71, ptr %t72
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
  %t81 = add i64 0, 4198570
  store volatile i64 %t81, ptr %t80, align 1
  %t82 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t81, ptr %t82
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198495, ptr %t83
  call void @x64_000000000040105f_puthex(ptr %st)
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t74, ptr %t84
  %t85 = add i64 0, 4202519
  %t86 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t87 = and i64 %t85, 4294967295
  store i64 %t87, ptr %t86
  %t88 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t89 = load i64, ptr %t88
  %t90 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t91 = load i64, ptr %t90
  %t92 = sub i64 %t91, 8
  %t93 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t92, ptr %t93
  %t94 = add i64 0, 8
  %t95 = call ptr @x64_store_addr(ptr %st, i64 %t92, i64 %t94)
  call void @__x64_perm_write(i64 %t92, i64 %t94)
  %t96 = add i64 0, 4198580
  store volatile i64 %t96, ptr %t95, align 1
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t96, ptr %t97
  %t98 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198460, ptr %t98
  call void @x64_000000000040103c_puts_(ptr %st)
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t89, ptr %t99
  %t100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t101 = load i64, ptr %t100
  %t102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t101, ptr %t102
  %t103 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t104 = load i64, ptr %t103
  %t105 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t106 = load i64, ptr %t105
  %t107 = sub i64 %t106, 8
  %t108 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t107, ptr %t108
  %t109 = add i64 0, 8
  %t110 = call ptr @x64_store_addr(ptr %st, i64 %t107, i64 %t109)
  call void @__x64_perm_write(i64 %t107, i64 %t109)
  %t111 = add i64 0, 4198588
  store volatile i64 %t111, ptr %t110, align 1
  %t112 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t111, ptr %t112
  %t113 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198495, ptr %t113
  call void @x64_000000000040105f_puthex(ptr %st)
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t104, ptr %t114
  %t115 = add i64 0, 10
  %t116 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t117 = and i64 %t115, 4294967295
  store i64 %t117, ptr %t116
  %t118 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t119 = load i64, ptr %t118
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t121 = load i64, ptr %t120
  %t122 = sub i64 %t121, 8
  %t123 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t122, ptr %t123
  %t124 = add i64 0, 8
  %t125 = call ptr @x64_store_addr(ptr %st, i64 %t122, i64 %t124)
  call void @__x64_perm_write(i64 %t122, i64 %t124)
  %t126 = add i64 0, 4198598
  store volatile i64 %t126, ptr %t125, align 1
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t126, ptr %t127
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198434, ptr %t128
  call void @x64_0000000000401022_putc_(ptr %st)
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t119, ptr %t129
  %t130 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t131 = load i64, ptr %t130
  %t132 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t133 = load i64, ptr %t132
  %t134 = sub i64 %t133, 8
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t134, ptr %t135
  %t136 = add i64 0, 8
  %t137 = call ptr @x64_store_addr(ptr %st, i64 %t134, i64 %t136)
  call void @__x64_perm_write(i64 %t134, i64 %t136)
  %t138 = add i64 0, 4198603
  store volatile i64 %t138, ptr %t137, align 1
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t138, ptr %t139
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t140
  call void @x64_0000000000401000_flush(ptr %st)
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t131, ptr %t141
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t143 = load i64, ptr %t142
  %t144 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t145 = load i64, ptr %t144
  %t146 = sub i64 %t143, %t145
  %t147 = icmp ult i64 %t143, %t145
  %t148 = icmp eq i64 %t146, 0
  %t149 = icmp slt i64 %t146, 0
  %t150 = xor i64 %t143, %t145
  %t151 = xor i64 %t143, %t146
  %t152 = and i64 %t150, %t151
  %t153 = icmp slt i64 %t152, 0
  %t154 = trunc i64 %t146 to i8
  %t155 = call i8 @llvm.ctpop.i8(i8 %t154)
  %t156 = and i8 %t155, 1
  %t157 = icmp eq i8 %t156, 0
  %t158 = load i64, ptr %t2
  %t159 = and i64 %t158, -2246
  %t160 = select i1 %t148, i64 64, i64 0
  %t161 = select i1 %t149, i64 128, i64 0
  %t162 = select i1 %t153, i64 2048, i64 0
  %t163 = select i1 %t157, i64 4, i64 0
  %t164 = or i64 %t160, %t161
  %t165 = or i64 %t164, %t162
  %t166 = or i64 %t165, %t163
  %t167 = select i1 %t147, i64 1, i64 0
  %t168 = or i64 %t166, %t167
  %t169 = or i64 %t168, %t159
  store i64 %t169, ptr %t2
  %t170 = load i64, ptr %t2
  %t171 = and i64 %t170, 64
  %t172 = icmp ne i64 %t171, 0
  br i1 %t172, label %L4198616, label %L4198608
L4198608:
  store i64 4198608, ptr %t1
  %t173 = add i64 0, 4207168
  %t174 = call ptr @x64_addr(i64 %t173, i64 8)
  call void @__x64_perm_read(i64 %t173, i64 8)
  %t175 = load volatile i64, ptr %t174, align 1
  %t176 = add i64 0, 1
  %t177 = add i64 %t175, %t176
  %t178 = icmp ult i64 %t177, %t175
  %t179 = icmp eq i64 %t177, 0
  %t180 = icmp slt i64 %t177, 0
  %t181 = xor i64 %t175, %t177
  %t182 = xor i64 %t176, %t177
  %t183 = and i64 %t181, %t182
  %t184 = icmp slt i64 %t183, 0
  %t185 = trunc i64 %t177 to i8
  %t186 = call i8 @llvm.ctpop.i8(i8 %t185)
  %t187 = and i8 %t186, 1
  %t188 = icmp eq i8 %t187, 0
  %t189 = load i64, ptr %t2
  %t190 = and i64 %t189, -2246
  %t191 = select i1 %t179, i64 64, i64 0
  %t192 = select i1 %t180, i64 128, i64 0
  %t193 = select i1 %t184, i64 2048, i64 0
  %t194 = select i1 %t188, i64 4, i64 0
  %t195 = or i64 %t191, %t192
  %t196 = or i64 %t195, %t193
  %t197 = or i64 %t196, %t194
  %t198 = select i1 %t178, i64 1, i64 0
  %t199 = or i64 %t197, %t198
  %t200 = or i64 %t199, %t190
  store i64 %t200, ptr %t2
  %t201 = add i64 0, 4207168
  %t202 = add i64 0, 8
  %t203 = call ptr @x64_store_addr(ptr %st, i64 %t201, i64 %t202)
  call void @__x64_perm_write(i64 %t201, i64 %t202)
  store volatile i64 %t177, ptr %t203, align 1
  br label %L4198616
L4198616:
  store i64 4198616, ptr %t1
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t205 = load i64, ptr %t204
  %t206 = call ptr @x64_addr(i64 %t205, i64 8)
  call void @__x64_perm_read(i64 %t205, i64 8)
  %t207 = load volatile i64,
 ptr %t206, align 1
  %t208 = add i64 %t205, 8
  %t209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t208, ptr %t209
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t207, ptr %t210
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t212 = load i64, ptr %t211
  %t213 = call ptr @x64_addr(i64 %t212, i64 8)
  call void @__x64_perm_read(i64 %t212, i64 8)
  %t214 = load volatile i64,
 ptr %t213, align 1
  %t215 = add i64 %t212, 8
  %t216 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t215, ptr %t216
  %t217 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t214, ptr %t217
  %t218 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t219 = load i64, ptr %t218
  %t220 = icmp eq i64 %t219, 0
  br i1 %t220, label %x64flat221, label %x64frame221
x64flat221:
  ret void
x64frame221:
  %t222 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t223 = load i64, ptr %t222
  %t224 = call ptr @x64_addr(i64 %t223, i64 8)
  call void @__x64_perm_read(i64 %t223, i64 8)
  %t225 = load volatile i64, ptr %t224, align 1
  %t226 = icmp eq i64 %t225, %t219
  %t227 = icmp eq i64 %t219, -1
  %t228 = or i1 %t226, %t227
  br i1 %t228, label %x64ok229, label %x64bad229
x64bad229:
  call void @__x64_trap(i64 4198618, i64 8)
  unreachable
x64ok229:
  %t230 = add i64 %t223, 8
  %t231 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t230, ptr %t231
  %t232 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t225, ptr %t232
  ret void
}
define internal void @x64_00000000004010db_notrack_target(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198619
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
  call void @__x64_trap(i64 4198619, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198619, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198619 [
  ]
L4198619:
  store i64 4198619, ptr %t1
  %t21 = add i64 0, 18369614221190020847
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t21, ptr %t22
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t24 = load i64, ptr %t23
  %t25 = add i64 0, 4206912
  %t26 = add i64 0, 8
  %t27 = call ptr @x64_store_addr(ptr %st, i64 %t25, i64 %t26)
  call void @__x64_perm_write(i64 %t25, i64 %t26)
  store volatile i64 %t24, ptr %t27, align 1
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
  call void @__x64_trap(i64 4198636, i64 8)
  unreachable
x64ok39:
  %t40 = add i64 %t33, 8
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t40, ptr %t41
  %t42 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t35, ptr %t42
  ret void
}
define internal void @x64_00000000004010ed_notrack_jmp(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198637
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
  call void @__x64_trap(i64 4198637, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198637, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198637 [
    i64 4198645, label %L4198645
  ]
L4198637:
  store i64 4198637, ptr %t1
  %t21 = add i64 0, 4198619
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t23 = and i64 %t21, 4294967295
  store i64 %t23, ptr %t22
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t25 = load i64, ptr %t24
  call void @__x64_call(i64 %t25, ptr %st)
  ret void
L4198645:
  store i64 4198645, ptr %t1
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t27 = load i64, ptr %t26
  %t28 = icmp eq i64 %t27, 0
  br i1 %t28, label %x64flat29, label %x64frame29
x64flat29:
  ret void
x64frame29:
  %t30 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t31 = load i64, ptr %t30
  %t32 = call ptr @x64_addr(i64 %t31, i64 8)
  call void @__x64_perm_read(i64 %t31, i64 8)
  %t33 = load volatile i64, ptr %t32, align 1
  %t34 = icmp eq i64 %t33, %t27
  %t35 = icmp eq i64 %t27, -1
  %t36 = or i1 %t34, %t35
  br i1 %t36, label %x64ok37, label %x64bad37
x64bad37:
  call void @__x64_trap(i64 4198645, i64 8)
  unreachable
x64ok37:
  %t38 = add i64 %t31, 8
  %t39 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t38, ptr %t39
  %t40 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t33, ptr %t40
  ret void
}
define internal void @x64_00000000004010f6__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198646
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
  call void @__x64_trap(i64 4198646, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198646, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198646 [
    i64 4198679, label %L4198679
    i64 4198701, label %L4198701
    i64 4198736, label %L4198736
    i64 4199744, label %L4199744
  ]
L4198646:
  store i64 4198646, ptr %t1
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
  %t53 = add i64 0, 158
  %t54 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t55 = and i64 %t53, 4294967295
  store i64 %t55, ptr %t54
  %t56 = add i64 0, 4098
  %t57 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t58 = and i64 %t56, 4294967295
  store i64 %t58, ptr %t57
  %t59 = add i64 0, 4207104
  %t60 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t61 = and i64 %t59, 4294967295
  store i64 %t61, ptr %t60
  %t62 = add i64 0, 0
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t64 = and i64 %t62, 4294967295
  store i64 %t64, ptr %t63
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t66 = load i64, ptr %t65
  %t67 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t68 = load i64, ptr %t67
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t70 = load i64, ptr %t69
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t72 = load i64, ptr %t71
  %t73 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t74 = load i64, ptr %t73
  %t75 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t76 = load i64, ptr %t75
  %t77 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t78 = load i64, ptr %t77
  %t79 = call i64 @__x64_syscall(ptr %st, i64 %t66, i64 %t68, i64 %t70, i64 %t72, i64 %t74, i64 %t76, i64 %t78)
  %t80 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t79, ptr %t80
  %t81 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t82 = load i64, ptr %t81
  %t83 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t84 = load i64, ptr %t83
  %t85 = and i64 %t82, %t84
  %t86 = icmp eq i64 %t85, 0
  %t87 = icmp slt i64 %t85, 0
  %t88 = icmp eq i1 true, false
  %t89 = icmp eq i1 true, false
  %t90 = trunc i64 %t85 to i8
  %t91 = call i8 @llvm.ctpop.i8(i8 %t90)
  %t92 = and i8 %t91, 1
  %t93 = icmp eq i8 %t92, 0
  %t94 = load i64, ptr %t2
  %t95 = and i64 %t94, -2246
  %t96 = select i1 %t86, i64 64, i64 0
  %t97 = select i1 %t87, i64 128, i64 0
  %t98 = select i1 %t89, i64 2048, i64 0
  %t99 = select i1 %t93, i64 4, i64 0
  %t100 = or i64 %t96, %t97
  %t101 = or i64 %t100, %t98
  %t102 = or i64 %t101, %t99
  %t103 = select i1 %t88, i64 1, i64 0
  %t104 = or i64 %t102, %t103
  %t105 = or i64 %t104, %t95
  store i64 %t105, ptr %t2
  %t106 = load i64, ptr %t2
  %t107 = and i64 %t106, 64
  %t108 = icmp ne i64 %t107, 0
  %t109 = xor i1 %t108, true
  br i1 %t109, label %L4198701, label %L4198679
L4198679:
  store i64 4198679, ptr %t1
  %t110 = add i64 0, 158
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t112 = and i64 %t110, 4294967295
  store i64 %t112, ptr %t111
  %t113 = add i64 0, 4097
  %t114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t115 = and i64 %t113, 4294967295
  store i64 %t115, ptr %t114
  %t116 = add i64 0, 4207040
  %t117 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t118 = and i64 %t116, 4294967295
  store i64 %t118, ptr %t117
  %t119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t120 = load i64, ptr %t119
  %t121 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t122 = load i64, ptr %t121
  %t123 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t124 = load i64, ptr %t123
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t126 = load i64, ptr %t125
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t128 = load i64, ptr %t127
  %t129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t130 = load i64, ptr %t129
  %t131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t132 = load i64, ptr %t131
  %t133 = call i64 @__x64_syscall(ptr %st, i64 %t120, i64 %t122, i64 %t124, i64 %t126, i64 %t128, i64 %t130, i64 %t132)
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t133, ptr %t134
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t136 = load i64, ptr %t135
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t138 = load i64, ptr %t137
  %t139 = and i64 %t136, %t138
  %t140 = icmp eq i64 %t139, 0
  %t141 = icmp slt i64 %t139, 0
  %t142 = icmp eq i1 true, false
  %t143 = icmp eq i1 true, false
  %t144 = trunc i64 %t139 to i8
  %t145 = call i8 @llvm.ctpop.i8(i8 %t144)
  %t146 = and i8 %t145, 1
  %t147 = icmp eq i8 %t146, 0
  %t148 = load i64, ptr %t2
  %t149 = and i64 %t148, -2246
  %t150 = select i1 %t140, i64 64, i64 0
  %t151 = select i1 %t141, i64 128, i64 0
  %t152 = select i1 %t143, i64 2048, i64 0
  %t153 = select i1 %t147, i64 4, i64 0
  %t154 = or i64 %t150, %t151
  %t155 = or i64 %t154, %t152
  %t156 = or i64 %t155, %t153
  %t157 = select i1 %t142, i64 1, i64 0
  %t158 = or i64 %t156, %t157
  %t159 = or i64 %t158, %t149
  store i64 %t159, ptr %t2
  %t160 = load i64, ptr %t2
  %t161 = and i64 %t160, 64
  %t162 = icmp ne i64 %t161, 0
  br i1 %t162, label %L4198736, label %L4198701
L4198701:
  store i64 4198701, ptr %t1
  %t163 = add i64 0, 4202526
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
  %t174 = add i64 0, 4198711
  store volatile i64 %t174, ptr %t173, align 1
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t174, ptr %t175
  %t176 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198460, ptr %t176
  call void @x64_000000000040103c_puts_(ptr %st)
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t167, ptr %t177
  %t178 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t179 = load i64, ptr %t178
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t181 = load i64, ptr %t180
  %t182 = sub i64 %t181, 8
  %t183 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t182, ptr %t183
  %t184 = add i64 0, 8
  %t185 = call ptr @x64_store_addr(ptr %st, i64 %t182, i64 %t184)
  call void @__x64_perm_write(i64 %t182, i64 %t184)
  %t186 = add i64 0, 4198716
  store volatile i64 %t186, ptr %t185, align 1
  %t187 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t186, ptr %t187
  %t188 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t188
  call void @x64_0000000000401000_flush(ptr %st)
  %t189 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t179, ptr %t189
  %t190 = add i64 0, 0
  %t191 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t192 = and i64 %t190, 4294967295
  store i64 %t192, ptr %t191
  %t193 = add i64 0, 60
  %t194 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t195 = and i64 %t193, 4294967295
  store i64 %t195, ptr %t194
  %t196 = add i64 0, 1
  %t197 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t198 = and i64 %t196, 4294967295
  store i64 %t198, ptr %t197
  %t199 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t200 = load i64, ptr %t199
  %t201 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t200, ptr %t201
  %t202 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t203 = load i64, ptr %t202
  %t204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t205 = load i64, ptr %t204
  %t206 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t207 = load i64, ptr %t206
  %t208 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t209 = load i64, ptr %t208
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t211 = load i64, ptr %t210
  %t212 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t213 = load i64, ptr %t212
  %t214 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t215 = load i64, ptr %t214
  %t216 = call i64 @__x64_syscall(ptr %st, i64 %t203, i64 %t205, i64 %t207, i64 %t209, i64 %t211, i64 %t213, i64 %t215)
  %t217 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t216, ptr %t217
  br label %L4198736
L4198736:
  store i64 4198736, ptr %t1
  %t218 = add i64 0, 1229782938247303441
  %t219 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  store i64 %t218, ptr %t219
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t221 = load i64, ptr %t220
  %t222 = add i64 0, 4207104
  %t223 = add i64 0, 8
  %t224 = call ptr @x64_store_addr(ptr %st, i64 %t222, i64 %t223)
  call void @__x64_perm_write(i64 %t222, i64 %t223)
  store volatile i64 %t221, ptr %t224, align 1
  %t225 = add i64 0, 2459565876494606882
  %t226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  store i64 %t225, ptr %t226
  %t227 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t228 = load i64, ptr %t227
  %t229 = add i64 0, 4207040
  %t230 = add i64 0, 8
  %t231 = call ptr @x64_store_addr(ptr %st, i64 %t229, i64 %t230)
  call void @__x64_perm_write(i64 %t229, i64 %t230)
  store volatile i64 %t228, ptr %t231, align 1
  %t232 = add i64 0, 4206976
  %t233 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t234 = and i64 %t232, 4294967295
  store i64 %t234, ptr %t233
  %t235 = add i64 0, 3689348814741910323
  %t236 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  store i64 %t235, ptr %t236
  %t237 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t238 = load i64, ptr %t237
  %t239 = add i64 0, 4206976
  %t240 = add i64 0, 8
  %t241 = call ptr @x64_store_addr(ptr %st, i64 %t239, i64 %t240)
  call void @__x64_perm_write(i64 %t239, i64 %t240)
  store volatile i64 %t238, ptr %t241, align 1
  %t242 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t243 = load i64, ptr %t242
  %t244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t243, ptr %t244
  %t245 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t246 = load i64, ptr %t245
  %t247 = call ptr @x64_addr(i64 %t246, i64 8)
  call void @__x64_perm_read(i64 %t246, i64 8)
  %t248 = load volatile i64, ptr %t247, align 1
  %t249 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t248, ptr %t249
  %t250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t251 = load i64, ptr %t250
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t251, ptr %t252
  %t253 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t254 = load i64, ptr %t253
  %t255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t254, ptr %t255
  %t256 = add i64 0, 4202641
  %t257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t258 = and i64 %t256, 4294967295
  store i64 %t258, ptr %t257
  %t259 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t260 = load i64, ptr %t259
  %t261 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t262 = load i64, ptr %t261
  %t263 = sub i64 %t262, 8
  %t264 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t263, ptr %t264
  %t265 = add i64 0, 8
  %t266 = call ptr @x64_store_addr(ptr %st, i64 %t263, i64 %t265)
  call void @__x64_perm_write(i64 %t263, i64 %t265)
  %t267 = add i64 0, 4198814
  store volatile i64 %t267, ptr %t266, align 1
  %t268 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t267, ptr %t268
  %t269 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t269
  call void @x64_000000000040108b_check(ptr %st)
  %t270 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t260, ptr %t270
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t272 = load i64, ptr %t271
  %t273 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t272, ptr %t273
  %t274 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t275 = load i64, ptr %t274
  %t276 = call ptr @x64_addr(i64 %t275, i64 8)
  call void @__x64_perm_read(i64 %t275, i64 8)
  %t277 = load volatile i64, ptr %t276, align 1
  %t278 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t277, ptr %t278
  %t279 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t280 = load i64, ptr %t279
  %t281 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t280, ptr %t281
  %t282 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t283 = load i64, ptr %t282
  %t284 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t283, ptr %t284
  %t285 = add i64 0, 4202653
  %t286 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t287 = and i64 %t285, 4294967295
  store i64 %t287, ptr %t286
  %t288 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t289 = load i64, ptr %t288
  %t290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t291 = load i64, ptr %t290
  %t292 = sub i64 %t291, 8
  %t293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t292, ptr %t293
  %t294 = add i64 0, 8
  %t295 = call ptr @x64_store_addr(ptr %st, i64 %t292, i64 %t294)
  call void @__x64_perm_write(i64 %t292, i64 %t294)
  %t296 = add i64 0, 4198837
  store volatile i64 %t296, ptr %t295, align 1
  %t297 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t296, ptr %t297
  %t298 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t298
  call void @x64_000000000040108b_check(ptr %st)
  %t299 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t289, ptr %t299
  %t300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t301 = load i64, ptr %t300
  %t302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t301, ptr %t302
  %t303 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t304 = load i64, ptr %t303
  %t305 = call ptr @x64_addr(i64 %t304, i64 8)
  call void @__x64_perm_read(i64 %t304, i64 8)
  %t306 = load volatile i64, ptr %t305, align 1
  %t307 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t306, ptr %t307
  %t308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t309 = load i64, ptr %t308
  %t310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t309, ptr %t310
  %t311 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t312 = load i64, ptr %t311
  %t313 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t312, ptr %t313
  %t314 = add i64 0, 4202680
  %t315 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t316 = and i64 %t314, 4294967295
  store i64 %t316, ptr %t315
  %t317 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t318 = load i64, ptr %t317
  %t319 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t320 = load i64, ptr %t319
  %t321 = sub i64 %t320, 8
  %t322 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t321, ptr %t322
  %t323 = add i64 0, 8
  %t324 = call ptr @x64_store_addr(ptr %st, i64 %t321, i64 %t323)
  call void @__x64_perm_write(i64 %t321, i64 %t323)
  %t325 = add i64 0, 4198860
  store volatile i64 %t325, ptr %t324, align 1
  %t326 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t325, ptr %t326
  %t327 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t327
  call void @x64_000000000040108b_check(ptr %st)
  %t328 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t318, ptr %t328
  %t329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t330 = load i64, ptr %t329
  %t331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t330, ptr %t331
  %t332 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t333 = load i64, ptr %t332
  %t334 = call ptr @x64_addr(i64 %t333, i64 8)
  call void @__x64_perm_read(i64 %t333, i64 8)
  %t335 = load volatile i64, ptr %t334, align 1
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t335, ptr %t336
  %t337 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t338 = load i64, ptr %t337
  %t339 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t338, ptr %t339
  %t340 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t341 = load i64, ptr %t340
  %t342 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t341, ptr %t342
  %t343 = add i64 0, 4202662
  %t344 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t345 = and i64 %t343, 4294967295
  store i64 %t345, ptr %t344
  %t346 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t347 = load i64, ptr %t346
  %t348 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t349 = load i64, ptr %t348
  %t350 = sub i64 %t349, 8
  %t351 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t350, ptr %t351
  %t352 = add i64 0, 8
  %t353 = call ptr @x64_store_addr(ptr %st, i64 %t350, i64 %t352)
  call void @__x64_perm_write(i64 %t350, i64 %t352)
  %t354 = add i64 0, 4198883
  store volatile i64 %t354, ptr %t353, align 1
  %t355 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t354, ptr %t355
  %t356 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t356
  call void @x64_000000000040108b_check(ptr %st)
  %t357 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t347, ptr %t357
  %t358 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t359 = load i64, ptr %t358
  %t360 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t359, ptr %t360
  %t361 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t362 = load i64, ptr %t361
  %t363 = call ptr @x64_addr(i64 %t362, i64 8)
  call void @__x64_perm_read(i64 %t362, i64 8)
  %t364 = load volatile i64, ptr %t363, align 1
  %t365 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t364, ptr %t365
  %t366 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t367 = load i64, ptr %t366
  %t368 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t367, ptr %t368
  %t369 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t370 = load i64, ptr %t369
  %t371 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t370, ptr %t371
  %t372 = add i64 0, 4202671
  %t373 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t374 = and i64 %t372, 4294967295
  store i64 %t374, ptr %t373
  %t375 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t376 = load i64, ptr %t375
  %t377 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t378 = load i64, ptr %t377
  %t379 = sub i64 %t378, 8
  %t380 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t379, ptr %t380
  %t381 = add i64 0, 8
  %t382 = call ptr @x64_store_addr(ptr %st, i64 %t379, i64 %t381)
  call void @__x64_perm_write(i64 %t379, i64 %t381)
  %t383 = add i64 0, 4198906
  store volatile i64 %t383, ptr %t382, align 1
  %t384 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t383, ptr %t384
  %t385 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t385
  call void @x64_000000000040108b_check(ptr %st)
  %t386 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t376, ptr %t386
  %t387 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t388 = load i64, ptr %t387
  %t389 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t388, ptr %t389
  %t390 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t391 = load i64, ptr %t390
  %t392 = call ptr @x64_addr(i64 %t391, i64 8)
  call void @__x64_perm_read(i64 %t391, i64 8)
  %t393 = load volatile i64, ptr %t392, align 1
  %t394 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t393, ptr %t394
  %t395 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t396 = load i64, ptr %t395
  %t397 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t396, ptr %t397
  %t398 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t399 = load i64, ptr %t398
  %t400 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t399, ptr %t400
  %t401 = add i64 0, 4202545
  %t402 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t403 = and i64 %t401, 4294967295
  store i64 %t403, ptr %t402
  %t404 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t405 = load i64, ptr %t404
  %t406 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t407 = load i64, ptr %t406
  %t408 = sub i64 %t407, 8
  %t409 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t408, ptr %t409
  %t410 = add i64 0, 8
  %t411 = call ptr @x64_store_addr(ptr %st, i64 %t408, i64 %t410)
  call void @__x64_perm_write(i64 %t408, i64 %t410)
  %t412 = add i64 0, 4198930
  store volatile i64 %t412, ptr %t411, align 1
  %t413 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t412, ptr %t413
  %t414 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t414
  call void @x64_000000000040108b_check(ptr %st)
  %t415 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t405, ptr %t415
  %t416 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t417 = load i64, ptr %t416
  %t418 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t417, ptr %t418
  %t419 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t420 = load i64, ptr %t419
  %t421 = call ptr @x64_addr(i64 %t420, i64 8)
  call void @__x64_perm_read(i64 %t420, i64 8)
  %t422 = load volatile i64, ptr %t421, align 1
  %t423 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t422, ptr %t423
  %t424 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t425 = load i64, ptr %t424
  %t426 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t425, ptr %t426
  %t427 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t428 = load i64, ptr %t427
  %t429 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t428, ptr %t429
  %t430 = add i64 0, 4202551
  %t431 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t432 = and i64 %t430, 4294967295
  store i64 %t432, ptr %t431
  %t433 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t434 = load i64, ptr %t433
  %t435 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t436 = load i64, ptr %t435
  %t437 = sub i64 %t436, 8
  %t438 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t437, ptr %t438
  %t439 = add i64 0, 8
  %t440 = call ptr @x64_store_addr(ptr %st, i64 %t437, i64 %t439)
  call void @__x64_perm_write(i64 %t437, i64 %t439)
  %t441 = add i64 0, 4198954
  store volatile i64 %t441, ptr %t440, align 1
  %t442 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t441, ptr %t442
  %t443 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t443
  call void @x64_000000000040108b_check(ptr %st)
  %t444 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t434, ptr %t444
  %t445 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t446 = load i64, ptr %t445
  %t447 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t446, ptr %t447
  %t448 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t449 = load i64, ptr %t448
  %t450 = call ptr @x64_addr(i64 %t449, i64 4)
  call void @__x64_perm_read(i64 %t449, i64 4)
  %t451 = load volatile i32, ptr %t450, align 1
  %t452 = zext i32 %t451 to i64
  %t453 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t454 = and i64 %t452, 4294967295
  store i64 %t454, ptr %t453
  %t455 = add i64 0, 858993459
  %t456 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t457 = and i64 %t455, 4294967295
  store i64 %t457, ptr %t456
  %t458 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t459 = load i64, ptr %t458
  %t460 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t459, ptr %t460
  %t461 = add i64 0, 4202561
  %t462 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t463 = and i64 %t461, 4294967295
  store i64 %t463, ptr %t462
  %t464 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t465 = load i64, ptr %t464
  %t466 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t467 = load i64, ptr %t466
  %t468 = sub i64 %t467, 8
  %t469 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t468, ptr %t469
  %t470 = add i64 0, 8
  %t471 = call ptr @x64_store_addr(ptr %st, i64 %t468, i64 %t470)
  call void @__x64_perm_write(i64 %t468, i64 %t470)
  %t472 = add i64 0, 4198978
  store volatile i64 %t472, ptr %t471, align 1
  %t473 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t472, ptr %t473
  %t474 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t474
  call void @x64_000000000040108b_check(ptr %st)
  %t475 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t465, ptr %t475
  %t476 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t477 = load i64, ptr %t476
  %t478 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t477, ptr %t478
  %t479 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t480 = load i64, ptr %t479
  %t481 = call ptr @x64_addr(i64 %t480, i64 4)
  call void @__x64_perm_read(i64 %t480, i64 4)
  %t482 = load volatile i32, ptr %t481, align 1
  %t483 = zext i32 %t482 to i64
  %t484 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t485 = and i64 %t483, 4294967295
  store i64 %t485, ptr %t484
  %t486 = add i64 0, 858993459
  %t487 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t488 = and i64 %t486, 4294967295
  store i64 %t488, ptr %t487
  %t489 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t490 = load i64, ptr %t489
  %t491 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t490, ptr %t491
  %t492 = add i64 0, 4202557
  %t493 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t494 = and i64 %t492, 4294967295
  store i64 %t494, ptr %t493
  %t495 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t496 = load i64, ptr %t495
  %t497 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t498 = load i64, ptr %t497
  %t499 = sub i64 %t498, 8
  %t500 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t499, ptr %t500
  %t501 = add i64 0, 8
  %t502 = call ptr @x64_store_addr(ptr %st, i64 %t499, i64 %t501)
  call void @__x64_perm_write(i64 %t499, i64 %t501)
  %t503 = add i64 0, 4199003
  store volatile i64 %t503, ptr %t502, align 1
  %t504 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t503, ptr %t504
  %t505 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t505
  call void @x64_000000000040108b_check(ptr %st)
  %t506 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t496, ptr %t506
  %t507 = add i64 0, 0
  %t508 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t509 = and i64 %t507, 4294967295
  store i64 %t509, ptr %t508
  %t510 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t511 = load i64, ptr %t510
  %t512 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t511, ptr %t512
  %t513 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t514 = load i64, ptr %t513
  %t515 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t516 = load i64, ptr %t515
  %t517 = add i64 %t514, %t516
  %t518 = call ptr @x64_addr(i64 %t517, i64 4)
  call void @__x64_perm_read(i64 %t517, i64 4)
  %t519 = load volatile i32, ptr %t518, align 1
  %t520 = zext i32 %t519 to i64
  %t521 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t522 = and i64 %t520, 4294967295
  store i64 %t522, ptr %t521
  %t523 = add i64 0, 286331153
  %t524 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t525 = and i64 %t523, 4294967295
  store i64 %t525, ptr %t524
  %t526 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t527 = load i64, ptr %t526
  %t528 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t527, ptr %t528
  %t529 = add i64 0, 4202566
  %t530 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t531 = and i64 %t529, 4294967295
  store i64 %t531, ptr %t530
  %t532 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t533 = load i64, ptr %t532
  %t534 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t535 = load i64, ptr %t534
  %t536 = sub i64 %t535, 8
  %t537 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t536, ptr %t537
  %t538 = add i64 0, 8
  %t539 = call ptr @x64_store_addr(ptr %st, i64 %t536, i64 %t538)
  call void @__x64_perm_write(i64 %t536, i64 %t538)
  %t540 = add i64 0, 4199033
  store volatile i64 %t540, ptr %t539, align 1
  %t541 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t540, ptr %t541
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t542
  call void @x64_000000000040108b_check(ptr %st)
  %t543 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t533, ptr %t543
  %t544 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t545 = load i64, ptr %t544
  %t546 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t545, ptr %t546
  %t547 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t548 = load i64, ptr %t547
  %t549 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t550 = load i64, ptr %t549
  %t551 = add i64 %t548, %t550
  %t552 = call ptr @x64_addr(i64 %t551, i64 8)
  call void @__x64_perm_read(i64 %t551, i64 8)
  %t553 = load volatile i64, ptr %t552, align 1
  %t554 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t553, ptr %t554
  %t555 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t556 = load i64, ptr %t555
  %t557 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t556, ptr %t557
  %t558 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t559 = load i64, ptr %t558
  %t560 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t559, ptr %t560
  %t561 = add i64 0, 4202689
  %t562 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t563 = and i64 %t561, 4294967295
  store i64 %t563, ptr %t562
  %t564 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t565 = load i64, ptr %t564
  %t566 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t567 = load i64, ptr %t566
  %t568 = sub i64 %t567, 8
  %t569 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t568, ptr %t569
  %t570 = add i64 0, 8
  %t571 = call ptr @x64_store_addr(ptr %st, i64 %t568, i64 %t570)
  call void @__x64_perm_write(i64 %t568, i64 %t570)
  %t572 = add i64 0, 4199057
  store volatile i64 %t572, ptr %t571, align 1
  %t573 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t572, ptr %t573
  %t574 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t574
  call void @x64_000000000040108b_check(ptr %st)
  %t575 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t565, ptr %t575
  %t576 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t577 = load i64, ptr %t576
  %t578 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t577, ptr %t578
  %t579 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t580 = load i64, ptr %t579
  %t581 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t582 = load i64, ptr %t581
  %t583 = add i64 %t580, %t582
  %t584 = call ptr @x64_addr(i64 %t583, i64 8)
  call void @__x64_perm_read(i64 %t583, i64 8)
  %t585 = load volatile i64, ptr %t584, align 1
  %t586 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t585, ptr %t586
  %t587 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t588 = load i64, ptr %t587
  %t589 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t588, ptr %t589
  %t590 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t591 = load i64, ptr %t590
  %t592 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t591, ptr %t592
  %t593 = add i64 0, 4202575
  %t594 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t595 = and i64 %t593, 4294967295
  store i64 %t595, ptr %t594
  %t596 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t597 = load i64, ptr %t596
  %t598 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t599 = load i64, ptr %t598
  %t600 = sub i64 %t599, 8
  %t601 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t600, ptr %t601
  %t602 = add i64 0, 8
  %t603 = call ptr @x64_store_addr(ptr %st, i64 %t600, i64 %t602)
  call void @__x64_perm_write(i64 %t600, i64 %t602)
  %t604 = add i64 0, 4199081
  store volatile i64 %t604, ptr %t603, align 1
  %t605 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t604, ptr %t605
  %t606 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t606
  call void @x64_000000000040108b_check(ptr %st)
  %t607 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t597, ptr %t607
  %t608 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t609 = load i64, ptr %t608
  %t610 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t609, ptr %t610
  %t611 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t612 = load i64, ptr %t611
  %t613 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t614 = load i64, ptr %t613
  %t615 = add i64 %t612, %t614
  %t616 = call ptr @x64_addr(i64 %t615, i64 8)
  call void @__x64_perm_read(i64 %t615, i64 8)
  %t617 = load volatile i64, ptr %t616, align 1
  %t618 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t617, ptr %t618
  %t619 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t620 = load i64, ptr %t619
  %t621 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t620, ptr %t621
  %t622 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t623 = load i64, ptr %t622
  %t624 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t623, ptr %t624
  %t625 = add i64 0, 4202581
  %t626 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t627 = and i64 %t625, 4294967295
  store i64 %t627, ptr %t626
  %t628 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t629 = load i64, ptr %t628
  %t630 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t631 = load i64, ptr %t630
  %t632 = sub i64 %t631, 8
  %t633 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t632, ptr %t633
  %t634 = add i64 0, 8
  %t635 = call ptr @x64_store_addr(ptr %st, i64 %t632, i64 %t634)
  call void @__x64_perm_write(i64 %t632, i64 %t634)
  %t636 = add i64 0, 4199105
  store volatile i64 %t636, ptr %t635, align 1
  %t637 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t636, ptr %t637
  %t638 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t638
  call void @x64_000000000040108b_check(ptr %st)
  %t639 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t629, ptr %t639
  %t640 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t641 = load i64, ptr %t640
  %t642 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t641, ptr %t642
  %t643 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t644 = load i64, ptr %t643
  %t645 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t646 = load i64, ptr %t645
  %t647 = add i64 %t644, %t646
  %t648 = call ptr @x64_addr(i64 %t647, i64 8)
  call void @__x64_perm_read(i64 %t647, i64 8)
  %t649 = load volatile i64, ptr %t648, align 1
  %t650 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t649, ptr %t650
  %t651 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t652 = load i64, ptr %t651
  %t653 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t652, ptr %t653
  %t654 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t655 = load i64, ptr %t654
  %t656 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t655, ptr %t656
  %t657 = add i64 0, 4202629
  %t658 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t659 = and i64 %t657, 4294967295
  store i64 %t659, ptr %t658
  %t660 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t661 = load i64, ptr %t660
  %t662 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t663 = load i64, ptr %t662
  %t664 = sub i64 %t663, 8
  %t665 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t664, ptr %t665
  %t666 = add i64 0, 8
  %t667 = call ptr @x64_store_addr(ptr %st, i64 %t664, i64 %t666)
  call void @__x64_perm_write(i64 %t664, i64 %t666)
  %t668 = add i64 0, 4199129
  store volatile i64 %t668, ptr %t667, align 1
  %t669 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t668, ptr %t669
  %t670 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t670
  call void @x64_000000000040108b_check(ptr %st)
  %t671 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t661, ptr %t671
  %t672 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t673 = load i64, ptr %t672
  %t674 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t673, ptr %t674
  %t675 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t676 = load i64, ptr %t675
  %t677 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t678 = load i64, ptr %t677
  %t679 = add i64 %t676, %t678
  %t680 = call ptr @x64_addr(i64 %t679, i64 8)
  call void @__x64_perm_read(i64 %t679, i64 8)
  %t681 = load volatile i64, ptr %t680, align 1
  %t682 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t681, ptr %t682
  %t683 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t684 = load i64, ptr %t683
  %t685 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t684, ptr %t685
  %t686 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t687 = load i64, ptr %t686
  %t688 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t687, ptr %t688
  %t689 = add i64 0, 4202587
  %t690 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t691 = and i64 %t689, 4294967295
  store i64 %t691, ptr %t690
  %t692 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t693 = load i64, ptr %t692
  %t694 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t695 = load i64, ptr %t694
  %t696 = sub i64 %t695, 8
  %t697 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t696, ptr %t697
  %t698 = add i64 0, 8
  %t699 = call ptr @x64_store_addr(ptr %st, i64 %t696, i64 %t698)
  call void @__x64_perm_write(i64 %t696, i64 %t698)
  %t700 = add i64 0, 4199153
  store volatile i64 %t700, ptr %t699, align 1
  %t701 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t700, ptr %t701
  %t702 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t702
  call void @x64_000000000040108b_check(ptr %st)
  %t703 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t693, ptr %t703
  %t704 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t705 = load i64, ptr %t704
  %t706 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t705, ptr %t706
  %t707 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t708 = load i64, ptr %t707
  %t709 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t710 = load i64, ptr %t709
  %t711 = add i64 %t708, %t710
  %t712 = call ptr @x64_addr(i64 %t711, i64 8)
  call void @__x64_perm_read(i64 %t711, i64 8)
  %t713 = load volatile i64, ptr %t712, align 1
  %t714 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t713, ptr %t714
  %t715 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t716 = load i64, ptr %t715
  %t717 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t716, ptr %t717
  %t718 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t719 = load i64, ptr %t718
  %t720 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t719, ptr %t720
  %t721 = add i64 0, 4202593
  %t722 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t723 = and i64 %t721, 4294967295
  store i64 %t723, ptr %t722
  %t724 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t725 = load i64, ptr %t724
  %t726 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t727 = load i64, ptr %t726
  %t728 = sub i64 %t727, 8
  %t729 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t728, ptr %t729
  %t730 = add i64 0, 8
  %t731 = call ptr @x64_store_addr(ptr %st, i64 %t728, i64 %t730)
  call void @__x64_perm_write(i64 %t728, i64 %t730)
  %t732 = add i64 0, 4199177
  store volatile i64 %t732, ptr %t731, align 1
  %t733 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t732, ptr %t733
  %t734 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t734
  call void @x64_000000000040108b_check(ptr %st)
  %t735 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t725, ptr %t735
  %t736 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t737 = load i64, ptr %t736
  %t738 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t737, ptr %t738
  %t739 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t740 = load i64, ptr %t739
  %t741 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t742 = load i64, ptr %t741
  %t743 = add i64 %t740, %t742
  %t744 = call ptr @x64_addr(i64 %t743, i64 8)
  call void @__x64_perm_read(i64 %t743, i64 8)
  %t745 = load volatile i64, ptr %t744, align 1
  %t746 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t745, ptr %t746
  %t747 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t748 = load i64, ptr %t747
  %t749 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t748, ptr %t749
  %t750 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t751 = load i64, ptr %t750
  %t752 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t751, ptr %t752
  %t753 = add i64 0, 4202617
  %t754 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t755 = and i64 %t753, 4294967295
  store i64 %t755, ptr %t754
  %t756 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t757 = load i64, ptr %t756
  %t758 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t759 = load i64, ptr %t758
  %t760 = sub i64 %t759, 8
  %t761 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t760, ptr %t761
  %t762 = add i64 0, 8
  %t763 = call ptr @x64_store_addr(ptr %st, i64 %t760, i64 %t762)
  call void @__x64_perm_write(i64 %t760, i64 %t762)
  %t764 = add i64 0, 4199201
  store volatile i64 %t764, ptr %t763, align 1
  %t765 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t764, ptr %t765
  %t766 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t766
  call void @x64_000000000040108b_check(ptr %st)
  %t767 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t757, ptr %t767
  %t768 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t769 = load i64, ptr %t768
  %t770 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t769, ptr %t770
  %t771 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t772 = load i64, ptr %t771
  %t773 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t774 = load i64, ptr %t773
  %t775 = add i64 %t772, %t774
  %t776 = call ptr @x64_addr(i64 %t775, i64 8)
  call void @__x64_perm_read(i64 %t775, i64 8)
  %t777 = load volatile i64, ptr %t776, align 1
  %t778 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t777, ptr %t778
  %t779 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 13
  %t780 = load i64, ptr %t779
  %t781 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t780, ptr %t781
  %t782 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t783 = load i64, ptr %t782
  %t784 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t783, ptr %t784
  %t785 = add i64 0, 4202599
  %t786 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t787 = and i64 %t785, 4294967295
  store i64 %t787, ptr %t786
  %t788 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t789 = load i64, ptr %t788
  %t790 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t791 = load i64, ptr %t790
  %t792 = sub i64 %t791, 8
  %t793 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t792, ptr %t793
  %t794 = add i64 0, 8
  %t795 = call ptr @x64_store_addr(ptr %st, i64 %t792, i64 %t794)
  call void @__x64_perm_write(i64 %t792, i64 %t794)
  %t796 = add i64 0, 4199225
  store volatile i64 %t796, ptr %t795, align 1
  %t797 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t796, ptr %t797
  %t798 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t798
  call void @x64_000000000040108b_check(ptr %st)
  %t799 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t789, ptr %t799
  %t800 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t801 = load i64, ptr %t800
  %t802 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t801, ptr %t802
  %t803 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t804 = load i64, ptr %t803
  %t805 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t806 = load i64, ptr %t805
  %t807 = add i64 %t804, %t806
  %t808 = call ptr @x64_addr(i64 %t807, i64 8)
  call void @__x64_perm_read(i64 %t807, i64 8)
  %t809 = load volatile i64, ptr %t808, align 1
  %t810 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t809, ptr %t810
  %t811 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t812 = load i64, ptr %t811
  %t813 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t812, ptr %t813
  %t814 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t815 = load i64, ptr %t814
  %t816 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t815, ptr %t816
  %t817 = add i64 0, 4202605
  %t818 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t819 = and i64 %t817, 4294967295
  store i64 %t819, ptr %t818
  %t820 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t821 = load i64, ptr %t820
  %t822 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t823 = load i64, ptr %t822
  %t824 = sub i64 %t823, 8
  %t825 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t824, ptr %t825
  %t826 = add i64 0, 8
  %t827 = call ptr @x64_store_addr(ptr %st, i64 %t824, i64 %t826)
  call void @__x64_perm_write(i64 %t824, i64 %t826)
  %t828 = add i64 0, 4199250
  store volatile i64 %t828, ptr %t827, align 1
  %t829 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t828, ptr %t829
  %t830 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t830
  call void @x64_000000000040108b_check(ptr %st)
  %t831 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t821, ptr %t831
  %t832 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t833 = load i64, ptr %t832
  %t834 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t833, ptr %t834
  %t835 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t836 = load i64, ptr %t835
  %t837 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t838 = load i64, ptr %t837
  %t839 = add i64 %t836, %t838
  %t840 = call ptr @x64_addr(i64 %t839, i64 8)
  call void @__x64_perm_read(i64 %t839, i64 8)
  %t841 = load volatile i64, ptr %t840, align 1
  %t842 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t841, ptr %t842
  %t843 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t844 = load i64, ptr %t843
  %t845 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t844, ptr %t845
  %t846 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t847 = load i64, ptr %t846
  %t848 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t847, ptr %t848
  %t849 = add i64 0, 4202614
  %t850 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t851 = and i64 %t849, 4294967295
  store i64 %t851, ptr %t850
  %t852 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t853 = load i64, ptr %t852
  %t854 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t855 = load i64, ptr %t854
  %t856 = sub i64 %t855, 8
  %t857 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t856, ptr %t857
  %t858 = add i64 0, 8
  %t859 = call ptr @x64_store_addr(ptr %st, i64 %t856, i64 %t858)
  call void @__x64_perm_write(i64 %t856, i64 %t858)
  %t860 = add i64 0, 4199275
  store volatile i64 %t860, ptr %t859, align 1
  %t861 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t860, ptr %t861
  %t862 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t862
  call void @x64_000000000040108b_check(ptr %st)
  %t863 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t853, ptr %t863
  %t864 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t865 = load i64, ptr %t864
  %t866 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t865, ptr %t866
  %t867 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t868 = load i64, ptr %t867
  %t869 = getelementptr %x64.state, ptr %st, i32 0, i32 4
  %t870 = load i64, ptr %t869
  %t871 = add i64 %t868, %t870
  %t872 = call ptr @x64_addr(i64 %t871, i64 8)
  call void @__x64_perm_read(i64 %t871, i64 8)
  %t873 = load volatile i64, ptr %t872, align 1
  %t874 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t873, ptr %t874
  %t875 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 12
  %t876 = load i64, ptr %t875
  %t877 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t876, ptr %t877
  %t878 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t879 = load i64, ptr %t878
  %t880 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t879, ptr %t880
  %t881 = add i64 0, 4202623
  %t882 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t883 = and i64 %t881, 4294967295
  store i64 %t883, ptr %t882
  %t884 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t885 = load i64, ptr %t884
  %t886 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t887 = load i64, ptr %t886
  %t888 = sub i64 %t887, 8
  %t889 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t888, ptr %t889
  %t890 = add i64 0, 8
  %t891 = call ptr @x64_store_addr(ptr %st, i64 %t888, i64 %t890)
  call void @__x64_perm_write(i64 %t888, i64 %t890)
  %t892 = add i64 0, 4199301
  store volatile i64 %t892, ptr %t891, align 1
  %t893 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t892, ptr %t893
  %t894 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t894
  call void @x64_000000000040108b_check(ptr %st)
  %t895 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t885, ptr %t895
  %t896 = add i64 0, 0
  %t897 = add i64 0, 4206976
  %t898 = add i64 0, 8
  %t899 = call ptr @x64_store_addr(ptr %st, i64 %t897, i64 %t898)
  call void @__x64_perm_write(i64 %t897, i64 %t898)
  store volatile i64 %t896, ptr %t899, align 1
  %t900 = add i64 0, 12297641732488560641
  %t901 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t900, ptr %t901
  %t902 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t903 = load i64, ptr %t902
  %t904 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t903, ptr %t904
  %t905 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t906 = load i64, ptr %t905
  %t907 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t908 = load i64, ptr %t907
  %t909 = add i64 0, 8
  %t910 = call ptr @x64_store_addr(ptr %st, i64 %t908, i64 %t909)
  call void @__x64_perm_write(i64 %t908, i64 %t909)
  store volatile i64 %t906, ptr %t910, align 1
  %t911 = add i64 0, 4206976
  %t912 = call ptr @x64_addr(i64 %t911, i64 8)
  call void @__x64_perm_read(i64 %t911, i64 8)
  %t913 = load volatile i64, ptr %t912, align 1
  %t914 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t913, ptr %t914
  %t915 = add i64 0, 4202635
  %t916 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t917 = and i64 %t915, 4294967295
  store i64 %t917, ptr %t916
  %t918 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t919 = load i64, ptr %t918
  %t920 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t921 = load i64, ptr %t920
  %t922 = sub i64 %t921, 8
  %t923 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t922, ptr %t923
  %t924 = add i64 0, 8
  %t925 = call ptr @x64_store_addr(ptr %st, i64 %t922, i64 %t924)
  call void @__x64_perm_write(i64 %t922, i64 %t924)
  %t926 = add i64 0, 4199345
  store volatile i64 %t926, ptr %t925, align 1
  %t927 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t926, ptr %t927
  %t928 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t928
  call void @x64_000000000040108b_check(ptr %st)
  %t929 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t919, ptr %t929
  %t930 = add i64 0, 12297641732488560642
  %t931 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t930, ptr %t931
  %t932 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t933 = load i64, ptr %t932
  %t934 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t933, ptr %t934
  %t935 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t936 = load i64, ptr %t935
  %t937 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t938 = load i64, ptr %t937
  %t939 = add i64 0, 8
  %t940 = call ptr @x64_store_addr(ptr %st, i64 %t938, i64 %t939)
  call void @__x64_perm_write(i64 %t938, i64 %t939)
  store volatile i64 %t936, ptr %t940, align 1
  %t941 = add i64 0, 4206976
  %t942 = call ptr @x64_addr(i64 %t941, i64 8)
  call void @__x64_perm_read(i64 %t941, i64 8)
  %t943 = load volatile i64, ptr %t942, align 1
  %t944 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t943, ptr %t944
  %t945 = add i64 0, 4202647
  %t946 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t947 = and i64 %t945, 4294967295
  store i64 %t947, ptr %t946
  %t948 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t949 = load i64, ptr %t948
  %t950 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t951 = load i64, ptr %t950
  %t952 = sub i64 %t951, 8
  %t953 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t952, ptr %t953
  %t954 = add i64 0, 8
  %t955 = call ptr @x64_store_addr(ptr %st, i64 %t952, i64 %t954)
  call void @__x64_perm_write(i64 %t952, i64 %t954)
  %t956 = add i64 0, 4199379
  store volatile i64 %t956, ptr %t955, align 1
  %t957 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t956, ptr %t957
  %t958 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t958
  call void @x64_000000000040108b_check(ptr %st)
  %t959 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t949, ptr %t959
  %t960 = add i64 0, 12297641732488560643
  %t961 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t960, ptr %t961
  %t962 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t963 = load i64, ptr %t962
  %t964 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t963, ptr %t964
  %t965 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t966 = load i64, ptr %t965
  %t967 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t968 = load i64, ptr %t967
  %t969 = add i64 0, 8
  %t970 = call ptr @x64_store_addr(ptr %st, i64 %t968, i64 %t969)
  call void @__x64_perm_write(i64 %t968, i64 %t969)
  store volatile i64 %t966, ptr %t970, align 1
  %t971 = add i64 0, 4206976
  %t972 = call ptr @x64_addr(i64 %t971, i64 8)
  call void @__x64_perm_read(i64 %t971, i64 8)
  %t973 = load volatile i64, ptr %t972, align 1
  %t974 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t973, ptr %t974
  %t975 = add i64 0, 4202656
  %t976 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t977 = and i64 %t975, 4294967295
  store i64 %t977, ptr %t976
  %t978 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t979 = load i64, ptr %t978
  %t980 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t981 = load i64, ptr %t980
  %t982 = sub i64 %t981, 8
  %t983 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t982, ptr %t983
  %t984 = add i64 0, 8
  %t985 = call ptr @x64_store_addr(ptr %st, i64 %t982, i64 %t984)
  call void @__x64_perm_write(i64 %t982, i64 %t984)
  %t986 = add i64 0, 4199413
  store volatile i64 %t986, ptr %t985, align 1
  %t987 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t986, ptr %t987
  %t988 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t988
  call void @x64_000000000040108b_check(ptr %st)
  %t989 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t979, ptr %t989
  %t990 = add i64 0, 12297641732488560644
  %t991 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t990, ptr %t991
  %t992 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t993 = load i64, ptr %t992
  %t994 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t993, ptr %t994
  %t995 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t996 = load i64, ptr %t995
  %t997 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t998 = load i64, ptr %t997
  %t999 = add i64 0, 8
  %t1000 = call ptr @x64_store_addr(ptr %st, i64 %t998, i64 %t999)
  call void @__x64_perm_write(i64 %t998, i64 %t999)
  store volatile i64 %t996, ptr %t1000, align 1
  %t1001 = add i64 0, 4206976
  %t1002 = call ptr @x64_addr(i64 %t1001, i64 8)
  call void @__x64_perm_read(i64 %t1001, i64 8)
  %t1003 = load volatile i64, ptr %t1002, align 1
  %t1004 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1003, ptr %t1004
  %t1005 = add i64 0, 4202665
  %t1006 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1007 = and i64 %t1005, 4294967295
  store i64 %t1007, ptr %t1006
  %t1008 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1009 = load i64, ptr %t1008
  %t1010 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1011 = load i64, ptr %t1010
  %t1012 = sub i64 %t1011, 8
  %t1013 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1012, ptr %t1013
  %t1014 = add i64 0, 8
  %t1015 = call ptr @x64_store_addr(ptr %st, i64 %t1012, i64 %t1014)
  call void @__x64_perm_write(i64 %t1012, i64 %t1014)
  %t1016 = add i64 0, 4199447
  store volatile i64 %t1016, ptr %t1015, align 1
  %t1017 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1016, ptr %t1017
  %t1018 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1018
  call void @x64_000000000040108b_check(ptr %st)
  %t1019 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1009, ptr %t1019
  %t1020 = add i64 0, 12297641732488560645
  %t1021 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1020, ptr %t1021
  %t1022 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1023 = load i64, ptr %t1022
  %t1024 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1023, ptr %t1024
  %t1025 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1026 = load i64, ptr %t1025
  %t1027 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1028 = load i64, ptr %t1027
  %t1029 = add i64 0, 8
  %t1030 = call ptr @x64_store_addr(ptr %st, i64 %t1028, i64 %t1029)
  call void @__x64_perm_write(i64 %t1028, i64 %t1029)
  store volatile i64 %t1026, ptr %t1030, align 1
  %t1031 = add i64 0, 4206976
  %t1032 = call ptr @x64_addr(i64 %t1031, i64 8)
  call void @__x64_perm_read(i64 %t1031, i64 8)
  %t1033 = load volatile i64, ptr %t1032, align 1
  %t1034 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1033, ptr %t1034
  %t1035 = add i64 0, 4202674
  %t1036 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1037 = and i64 %t1035, 4294967295
  store i64 %t1037, ptr %t1036
  %t1038 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1039 = load i64, ptr %t1038
  %t1040 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1041 = load i64, ptr %t1040
  %t1042 = sub i64 %t1041, 8
  %t1043 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1042, ptr %t1043
  %t1044 = add i64 0, 8
  %t1045 = call ptr @x64_store_addr(ptr %st, i64 %t1042, i64 %t1044)
  call void @__x64_perm_write(i64 %t1042, i64 %t1044)
  %t1046 = add i64 0, 4199481
  store volatile i64 %t1046, ptr %t1045, align 1
  %t1047 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1046, ptr %t1047
  %t1048 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1048
  call void @x64_000000000040108b_check(ptr %st)
  %t1049 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1039, ptr %t1049
  %t1050 = add i64 0, 0
  %t1051 = add i64 0, 4207104
  %t1052 = add i64 0, 8
  %t1053 = call ptr @x64_store_addr(ptr %st, i64 %t1051, i64 %t1052)
  call void @__x64_perm_write(i64 %t1051, i64 %t1052)
  store volatile i64 %t1050, ptr %t1053, align 1
  %t1054 = add i64 0, 12297641732488560646
  %t1055 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1054, ptr %t1055
  %t1056 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1057 = load i64, ptr %t1056
  %t1058 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1057, ptr %t1058
  %t1059 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1060 = load i64, ptr %t1059
  %t1061 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1062 = load i64, ptr %t1061
  %t1063 = getelementptr %x64.state, ptr %st, i32 0, i32 3
  %t1064 = load i64, ptr %t1063
  %t1065 = add i64 %t1062, %t1064
  %t1066 = add i64 0, 8
  %t1067 = call ptr @x64_store_addr(ptr %st, i64 %t1065, i64 %t1066)
  call void @__x64_perm_write(i64 %t1065, i64 %t1066)
  store volatile i64 %t1060, ptr %t1067, align 1
  %t1068 = add i64 0, 4207104
  %t1069 = call ptr @x64_addr(i64 %t1068, i64 8)
  call void @__x64_perm_read(i64 %t1068, i64 8)
  %t1070 = load volatile i64, ptr %t1069, align 1
  %t1071 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1070, ptr %t1071
  %t1072 = add i64 0, 4202683
  %t1073 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1074 = and i64 %t1072, 4294967295
  store i64 %t1074, ptr %t1073
  %t1075 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1076 = load i64, ptr %t1075
  %t1077 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1078 = load i64, ptr %t1077
  %t1079 = sub i64 %t1078, 8
  %t1080 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1079, ptr %t1080
  %t1081 = add i64 0, 8
  %t1082 = call ptr @x64_store_addr(ptr %st, i64 %t1079, i64 %t1081)
  call void @__x64_perm_write(i64 %t1079, i64 %t1081)
  %t1083 = add i64 0, 4199527
  store volatile i64 %t1083, ptr %t1082, align 1
  %t1084 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1083, ptr %t1084
  %t1085 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1085
  call void @x64_000000000040108b_check(ptr %st)
  %t1086 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1076, ptr %t1086
  %t1087 = add i64 0, 6510615555426900570
  %t1088 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1087, ptr %t1088
  %t1089 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1090 = load i64, ptr %t1089
  %t1091 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1090, ptr %t1091
  %t1092 = add i64 0, 4202695
  %t1093 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1094 = and i64 %t1092, 4294967295
  store i64 %t1094, ptr %t1093
  %t1095 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1096 = load i64, ptr %t1095
  %t1097 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1098 = load i64, ptr %t1097
  %t1099 = sub i64 %t1098, 8
  %t1100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1099, ptr %t1100
  %t1101 = add i64 0, 8
  %t1102 = call ptr @x64_store_addr(ptr %st, i64 %t1099, i64 %t1101)
  call void @__x64_perm_write(i64 %t1099, i64 %t1101)
  %t1103 = add i64 0, 4199578
  store volatile i64 %t1103, ptr %t1102, align 1
  %t1104 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1103, ptr %t1104
  %t1105 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1105
  call void @x64_000000000040108b_check(ptr %st)
  %t1106 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1096, ptr %t1106
  %t1107 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1108 = load i64, ptr %t1107
  %t1109 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1110 = load i64, ptr %t1109
  %t1111 = sub i64 %t1110, 8
  %t1112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1111, ptr %t1112
  %t1113 = add i64 0, 8
  %t1114 = call ptr @x64_store_addr(ptr %st, i64 %t1111, i64 %t1113)
  call void @__x64_perm_write(i64 %t1111, i64 %t1113)
  %t1115 = add i64 0, 4199583
  store volatile i64 %t1115, ptr %t1114, align 1
  %t1116 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1115, ptr %t1116
  %t1117 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198619, ptr %t1117
  call void @x64_00000000004010db_notrack_target(ptr %st)
  %t1118 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1108, ptr %t1118
  %t1119 = add i64 0, 4206912
  %t1120 = call ptr @x64_addr(i64 %t1119, i64 8)
  call void @__x64_perm_read(i64 %t1119, i64 8)
  %t1121 = load volatile i64, ptr %t1120, align 1
  %t1122 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1121, ptr %t1122
  %t1123 = add i64 0, 18369614221190020847
  %t1124 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t1123, ptr %t1124
  %t1125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1126 = load i64, ptr %t1125
  %t1127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1126, ptr %t1127
  %t1128 = add i64 0, 4202704
  %t1129 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1130 = and i64 %t1128, 4294967295
  store i64 %t1130, ptr %t1129
  %t1131 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1132 = load i64, ptr %t1131
  %t1133 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1134 = load i64, ptr %t1133
  %t1135 = sub i64 %t1134, 8
  %t1136 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1135, ptr %t1136
  %t1137 = add i64 0, 8
  %t1138 = call ptr @x64_store_addr(ptr %st, i64 %t1135, i64 %t1137)
  call void @__x64_perm_write(i64 %t1135, i64 %t1137)
  %t1139 = add i64 0, 4199613
  store volatile i64 %t1139, ptr %t1138, align 1
  %t1140 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1139, ptr %t1140
  %t1141 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1141
  call void @x64_000000000040108b_check(ptr %st)
  %t1142 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1132, ptr %t1142
  %t1143 = add i64 0, 0
  %t1144 = add i64 0, 4206912
  %t1145 = add i64 0, 8
  %t1146 = call ptr @x64_store_addr(ptr %st, i64 %t1144, i64 %t1145)
  call void @__x64_perm_write(i64 %t1144, i64 %t1145)
  store volatile i64 %t1143, ptr %t1146, align 1
  %t1147 = add i64 0, 4198619
  %t1148 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1149 = and i64 %t1147, 4294967295
  store i64 %t1149, ptr %t1148
  %t1150 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1151 = load i64, ptr %t1150
  %t1152 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1153 = load i64, ptr %t1152
  %t1154 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1155 = load i64, ptr %t1154
  %t1156 = sub i64 %t1155, 8
  %t1157 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1156, ptr %t1157
  %t1158 = add i64 0, 8
  %t1159 = call ptr @x64_store_addr(ptr %st, i64 %t1156, i64 %t1158)
  call void @__x64_perm_write(i64 %t1156, i64 %t1158)
  %t1160 = add i64 0, 4199632
  store volatile i64 %t1160, ptr %t1159, align 1
  %t1161 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1160, ptr %t1161
  call void @__x64_call(i64 %t1151, ptr %st)
  %t1162 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1153, ptr %t1162
  %t1163 = add i64 0, 4206912
  %t1164 = call ptr @x64_addr(i64 %t1163, i64 8)
  call void @__x64_perm_read(i64 %t1163, i64 8)
  %t1165 = load volatile i64, ptr %t1164, align 1
  %t1166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1165, ptr %t1166
  %t1167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1168 = load i64, ptr %t1167
  %t1169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1168, ptr %t1169
  %t1170 = add i64 0, 4202719
  %t1171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1172 = and i64 %t1170, 4294967295
  store i64 %t1172, ptr %t1171
  %t1173 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1174 = load i64, ptr %t1173
  %t1175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1176 = load i64, ptr %t1175
  %t1177 = sub i64 %t1176, 8
  %t1178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1177, ptr %t1178
  %t1179 = add i64 0, 8
  %t1180 = call ptr @x64_store_addr(ptr %st, i64 %t1177, i64 %t1179)
  call void @__x64_perm_write(i64 %t1177, i64 %t1179)
  %t1181 = add i64 0, 4199652
  store volatile i64 %t1181, ptr %t1180, align 1
  %t1182 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1181, ptr %t1182
  %t1183 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1183
  call void @x64_000000000040108b_check(ptr %st)
  %t1184 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1174, ptr %t1184
  %t1185 = add i64 0, 0
  %t1186 = add i64 0, 4206912
  %t1187 = add i64 0, 8
  %t1188 = call ptr @x64_store_addr(ptr %st, i64 %t1186, i64 %t1187)
  call void @__x64_perm_write(i64 %t1186, i64 %t1187)
  store volatile i64 %t1185, ptr %t1188, align 1
  %t1189 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1190 = load i64, ptr %t1189
  %t1191 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1192 = load i64, ptr %t1191
  %t1193 = sub i64 %t1192, 8
  %t1194 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1193, ptr %t1194
  %t1195 = add i64 0, 8
  %t1196 = call ptr @x64_store_addr(ptr %st, i64 %t1193, i64 %t1195)
  call void @__x64_perm_write(i64 %t1193, i64 %t1195)
  %t1197 = add i64 0, 4199668
  store volatile i64 %t1197, ptr %t1196, align 1
  %t1198 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1197, ptr %t1198
  %t1199 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198637, ptr %t1199
  call void @x64_00000000004010ed_notrack_jmp(ptr %st)
  %t1200 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1190, ptr %t1200
  %t1201 = add i64 0, 4206912
  %t1202 = call ptr @x64_addr(i64 %t1201, i64 8)
  call void @__x64_perm_read(i64 %t1201, i64 8)
  %t1203 = load volatile i64, ptr %t1202, align 1
  %t1204 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1203, ptr %t1204
  %t1205 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1206 = load i64, ptr %t1205
  %t1207 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1206, ptr %t1207
  %t1208 = add i64 0, 4202732
  %t1209 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1210 = and i64 %t1208, 4294967295
  store i64 %t1210, ptr %t1209
  %t1211 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1212 = load i64, ptr %t1211
  %t1213 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1214 = load i64, ptr %t1213
  %t1215 = sub i64 %t1214, 8
  %t1216 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1215, ptr %t1216
  %t1217 = add i64 0, 8
  %t1218 = call ptr @x64_store_addr(ptr %st, i64 %t1215, i64 %t1217)
  call void @__x64_perm_write(i64 %t1215, i64 %t1217)
  %t1219 = add i64 0, 4199688
  store volatile i64 %t1219, ptr %t1218, align 1
  %t1220 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1219, ptr %t1220
  %t1221 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198539, ptr %t1221
  call void @x64_000000000040108b_check(ptr %st)
  %t1222 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1212, ptr %t1222
  %t1223 = add i64 0, 4202744
  %t1224 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1225 = and i64 %t1223, 4294967295
  store i64 %t1225, ptr %t1224
  %t1226 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1227 = load i64, ptr %t1226
  %t1228 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1229 = load i64, ptr %t1228
  %t1230 = sub i64 %t1229, 8
  %t1231 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1230, ptr %t1231
  %t1232 = add i64 0, 8
  %t1233 = call ptr @x64_store_addr(ptr %st, i64 %t1230, i64 %t1232)
  call void @__x64_perm_write(i64 %t1230, i64 %t1232)
  %t1234 = add i64 0, 4199698
  store volatile i64 %t1234, ptr %t1233, align 1
  %t1235 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1234, ptr %t1235
  %t1236 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198460, ptr %t1236
  call void @x64_000000000040103c_puts_(ptr %st)
  %t1237 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1227, ptr %t1237
  %t1238 = add i64 0, 4207168
  %t1239 = call ptr @x64_addr(i64 %t1238, i64 8)
  call void @__x64_perm_read(i64 %t1238, i64 8)
  %t1240 = load volatile i64, ptr %t1239, align 1
  %t1241 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  store i64 %t1240, ptr %t1241
  %t1242 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1243 = load i64, ptr %t1242
  %t1244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t1243, ptr %t1244
  %t1245 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1246 = load i64, ptr %t1245
  %t1247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1248 = load i64, ptr %t1247
  %t1249 = sub i64 %t1248, 8
  %t1250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1249, ptr %t1250
  %t1251 = add i64 0, 8
  %t1252 = call ptr @x64_store_addr(ptr %st, i64 %t1249, i64 %t1251)
  call void @__x64_perm_write(i64 %t1249, i64 %t1251)
  %t1253 = add i64 0, 4199713
  store volatile i64 %t1253, ptr %t1252, align 1
  %t1254 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1253, ptr %t1254
  %t1255 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198495, ptr %t1255
  call void @x64_000000000040105f_puthex(ptr %st)
  %t1256 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1246, ptr %t1256
  %t1257 = add i64 0, 10
  %t1258 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1259 = and i64 %t1257, 4294967295
  store i64 %t1259, ptr %t1258
  %t1260 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1261 = load i64, ptr %t1260
  %t1262 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1263 = load i64, ptr %t1262
  %t1264 = sub i64 %t1263, 8
  %t1265 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1264, ptr %t1265
  %t1266 = add i64 0, 8
  %t1267 = call ptr @x64_store_addr(ptr %st, i64 %t1264, i64 %t1266)
  call void @__x64_perm_write(i64 %t1264, i64 %t1266)
  %t1268 = add i64 0, 4199723
  store volatile i64 %t1268, ptr %t1267, align 1
  %t1269 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1268, ptr %t1269
  %t1270 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198434, ptr %t1270
  call void @x64_0000000000401022_putc_(ptr %st)
  %t1271 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1261, ptr %t1271
  %t1272 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1273 = load i64, ptr %t1272
  %t1274 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1275 = load i64, ptr %t1274
  %t1276 = sub i64 %t1275, 8
  %t1277 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1276, ptr %t1277
  %t1278 = add i64 0, 8
  %t1279 = call ptr @x64_store_addr(ptr %st, i64 %t1276, i64 %t1278)
  call void @__x64_perm_write(i64 %t1276, i64 %t1278)
  %t1280 = add i64 0, 4199728
  store volatile i64 %t1280, ptr %t1279, align 1
  %t1281 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1280, ptr %t1281
  %t1282 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198400, ptr %t1282
  call void @x64_0000000000401000_flush(ptr %st)
  %t1283 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1273, ptr %t1283
  %t1284 = add i64 0, 60
  %t1285 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1286 = and i64 %t1284, 4294967295
  store i64 %t1286, ptr %t1285
  %t1287 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1288 = load i64, ptr %t1287
  %t1289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t1288, ptr %t1289
  %t1290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1291 = load i64, ptr %t1290
  %t1292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1291, ptr %t1292
  %t1293 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1294 = load i64, ptr %t1293
  %t1295 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1294, ptr %t1295
  %t1296 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1297 = load i64, ptr %t1296
  %t1298 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1299 = load i64, ptr %t1298
  %t1300 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t1301 = load i64, ptr %t1300
  %t1302 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t1303 = load i64, ptr %t1302
  %t1304 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1305 = load i64, ptr %t1304
  %t1306 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1307 = load i64, ptr %t1306
  %t1308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1309 = load i64, ptr %t1308
  %t1310 = call i64 @__x64_syscall(ptr %st, i64 %t1297, i64 %t1299, i64 %t1301, i64 %t1303, i64 %t1305, i64 %t1307, i64 %t1309)
  %t1311 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t1310, ptr %t1311
  br label %L4199744
L4199744:
  store i64 4199744, ptr %t1
  br label %L4199744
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
  store i64 4198646, ptr %t7
  call void @x64_00000000004010f6__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}

attributes #0 = { "stackrealign" }
