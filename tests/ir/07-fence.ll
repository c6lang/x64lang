; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/fences
; module 0: fences at 0x0000000000400000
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
@x64_image_entry = global i64 4198649, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [7 x i8] c"\66\65\6e\63\65\73\00", align 1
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
@x64_diag_name_1 = private unnamed_addr constant [5 x i8] c"\6f\68\65\78\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [5 x i8] c"\6f\72\65\63\00", align 1
@x64_diag_name_3 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 4, align 8
@x64_diag_fn_addr = global [4 x i64] [i64 4198400, i64 4198425, i64 4198475, i64 4198649], align 8
@x64_diag_fn_size = global [4 x i64] [i64 25, i64 50, i64 174, i64 1124], align 8
@x64_diag_fn_name = global [4 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2, ptr @x64_diag_name_3], align 8

; M3 ABI 3: the program half of the version probe.
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\f9\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\38\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\5d\05\00\00\00\00\00\00\5d\05\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\5a\00\00\00\00\00\00\00\5a\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\60\00\00\00\00\00\00\00\60\30\40\00\00\00\00\00\60\30\40\00\00\00\00\00\00\00\00\00\00\00\00\00\20\02\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\63\b9\d1\20\0e\82\0e\89\ae\7b\f7\a4\f2\42\49\95\66\c5\2b\af", align 1
@x64_img_0_1 = private unnamed_addr constant [1373 x i8] c"\8b\05\5e\20\00\00\89\c2\40\88\ba\80\30\40\00\83\c0\01\89\05\4c\20\00\00\c3\55\53\48\89\fd\bb\3c\00\00\00\48\89\e8\89\d9\48\d3\e8\83\e0\0f\8d\50\30\8d\78\57\48\83\f8\09\0f\46\fa\e8\c0\ff\ff\ff\83\eb\04\83\fb\fc\75\db\5b\5d\c3\41\56\41\55\41\54\55\53\48\89\fb\49\89\f6\49\89\d5\49\89\cc\4c\89\c5\0f\b6\3f\40\84\ff\74\15\40\0f\be\ff\e8\8d\ff\ff\ff\48\83\c3\01\0f\b6\3b\40\84\ff\75\eb\bf\3a\00\00\00\e8\77\ff\ff\ff\4c\89\f7\e8\88\ff\ff\ff\bf\20\00\00\00\e8\65\ff\ff\ff\4c\89\ef\e8\76\ff\ff\ff\bf\20\00\00\00\e8\53\ff\ff\ff\4c\89\e7\e8\64\ff\ff\ff\bf\20\00\00\00\e8\41\ff\ff\ff\48\89\ef\e8\52\ff\ff\ff\bf\0a\00\00\00\e8\2f\ff\ff\ff\b8\01\00\00\00\8b\15\88\1f\00\00\be\80\30\40\00\48\89\c7\0f\05\c7\05\74\1f\00\00\00\00\00\00\5b\5d\41\5c\41\5d\41\5e\c3\55\53\b8\44\33\22\11\bb\55\66\77\88\c7\05\51\1f\00\00\ef\cd\ab\89\39\d8\0f\ae\e8\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\2c\1f\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\00\20\40\00\e8\d5\fe\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\d6\1e\00\00\ef\cd\ab\89\39\d8\0f\ae\f0\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\b1\1e\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\07\20\40\00\e8\5a\fe\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\5b\1e\00\00\ef\cd\ab\89\39\d8\0f\ae\f8\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\36\1e\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\0e\20\40\00\e8\df\fd\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\e0\1d\00\00\ef\cd\ab\89\39\d8\0f\ae\e9\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\bb\1d\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\15\20\40\00\e8\64\fd\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\65\1d\00\00\ef\cd\ab\89\39\d8\0f\ae\f1\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\40\1d\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\20\20\40\00\e8\e9\fc\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\ea\1c\00\00\ef\cd\ab\89\39\d8\0f\ae\f9\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\c5\1c\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\2b\20\40\00\e8\6e\fc\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\6f\1c\00\00\ef\cd\ab\89\39\d8\41\0f\ae\e8\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\49\1c\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\36\20\40\00\e8\f2\fb\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\f3\1b\00\00\ef\cd\ab\89\39\d8\41\0f\ae\f0\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\cd\1b\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\42\20\40\00\e8\76\fb\ff\ff\b8\44\33\22\11\bb\55\66\77\88\c7\05\77\1b\00\00\ef\cd\ab\89\39\d8\41\0f\ae\f8\40\0f\90\c5\40\0f\92\c7\41\0f\94\c3\41\0f\98\c2\41\0f\9a\c1\48\89\da\48\89\c6\8b\0d\51\1b\00\00\44\0f\b6\c7\45\01\c0\45\0f\b6\db\41\c1\e3\02\45\09\d8\40\0f\b6\ed\41\09\e8\45\0f\b6\d2\41\c1\e2\03\45\09\d0\45\0f\b6\c9\41\c1\e1\04\45\09\c8\89\c9\41\81\e0\ff\0f\00\00\bf\4e\20\40\00\e8\fa\fa\ff\ff\b8\3c\00\00\00\bf\2a\00\00\00\0f\05", align 1
@x64_img_0_2 = private unnamed_addr constant [90 x i8] c"\6c\66\65\6e\63\65\00\6d\66\65\6e\63\65\00\73\66\65\6e\63\65\00\6c\66\65\6e\63\65\2d\72\6d\31\00\6d\66\65\6e\63\65\2d\72\6d\31\00\73\66\65\6e\63\65\2d\72\6d\31\00\6c\66\65\6e\63\65\2d\72\65\78\62\00\6d\66\65\6e\63\65\2d\72\65\78\62\00\73\66\65\6e\63\65\2d\72\65\78\62\00", align 1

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


; the window lookup @x64_addr and @x64_probe share.

; guest address -> host pointer, or a diagnosed trap.
; binary search of the runtime window table (sorted by base).

; non-trapping window test for runtime out-parameters:
; 1 when the whole [addr, addr+width) lies in one window, else 0.

; per-context FS/GS base, for arch_prctl(ARCH_SET_FS/GS).
; which: 1 = FS (member 3), 2 = GS (member 4).


; validate a whole guest range (syscall buffers) in one call.

; guest store -> host pointer, but an executable-byte write
; traps first: the lifted code for those bytes is already fixed.

; copy every module's PT_LOAD bytes into its guest window.

; apply the data relocations the dynamic loader would have applied.

; fill every R_X86_64_IRELATIVE GOT slot with the value its
; guest resolver returns, before the guest entry runs.

; Guest addresses @__x64_call can resume in, sorted and unique, with the
; lifted function that owns each one and that row's kind (0 = lifted, which
; stores the target in %st.rip; 1 = runtime trampoline, which pops instead).
@x64_dispatch_addr = private constant [8 x i64] [
    i64 4198400,
    i64 4198425,
    i64 4198435,
    i64 4198472,
    i64 4198475,
    i64 4198506,
    i64 4198527,
    i64 4198649
], align 8
@x64_dispatch_fn = private constant [8 x ptr] [
    ptr @x64_0000000000401000_oputc,
    ptr @x64_0000000000401019_ohex,
    ptr @x64_0000000000401019_ohex,
    ptr @x64_0000000000401019_ohex,
    ptr @x64_000000000040104b_orec,
    ptr @x64_000000000040104b_orec,
    ptr @x64_000000000040104b_orec,
    ptr @x64_00000000004010f9__start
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

; run one module's constructors: DT_INIT, then init_array.

; run one module's destructors: fini_array reversed, then DT_FINI.

; walk module init order (dependencies first).

; walk module init order backwards over active modules.

; exported entry: load, relocate, construct, run the guest entry,
; destruct, and report rax (where the SysV exit status lives).

attributes #0 = { "stackrealign" }

define internal void @x64_00000000004010f9__start(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198649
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
  call void @__x64_trap(i64 4198649, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198649, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198649 [
  ]
L4198649:
  store i64 4198649, ptr %t1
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
  %t37 = add i64 0, 287454020
  %t38 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t39 = and i64 %t37, 4294967295
  store i64 %t39, ptr %t38
  %t40 = add i64 0, 18446744071704110677
  %t41 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t42 = and i64 %t40, 4294967295
  store i64 %t42, ptr %t41
  %t43 = add i64 0, 18446744071724322287
  %t44 = add i64 0, 4206688
  %t45 = add i64 0, 4
  %t46 = call ptr @x64_store_addr(ptr %st, i64 %t44, i64 %t45)
  call void @__x64_perm_write(i64 %t44, i64 %t45)
  %t47 = trunc i64 %t43 to i32
  store volatile i32 %t47, ptr %t46, align 1
  %t48 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t49 = load i32, ptr %t48
  %t50 = zext i32 %t49 to i64
  %t51 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t52 = load i32, ptr %t51
  %t53 = zext i32 %t52 to i64
  %t54 = trunc i64 %t50 to i32
  %t55 = trunc i64 %t53 to i32
  %t56 = sub i32 %t54, %t55
  %t57 = icmp ult i32 %t54, %t55
  %t58 = icmp eq i32 %t56, 0
  %t59 = icmp slt i32 %t56, 0
  %t60 = xor i32 %t54, %t55
  %t61 = xor i32 %t54, %t56
  %t62 = and i32 %t60, %t61
  %t63 = icmp slt i32 %t62, 0
  %t64 = trunc i32 %t56 to i8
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
  fence seq_cst
  %t80 = load i64, ptr %t2
  %t81 = and i64 %t80, 2048
  %t82 = icmp ne i64 %t81, 0
  %t83 = zext i1 %t82 to i64
  %t84 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t85 = load i64, ptr %t84
  %t86 = and i64 %t83, 255
  %t87 = and i64 %t85, 18446744073709551360
  %t88 = or i64 %t86, %t87
  store i64 %t88, ptr %t84
  %t89 = load i64, ptr %t2
  %t90 = and i64 %t89, 1
  %t91 = icmp ne i64 %t90, 0
  %t92 = zext i1 %t91 to i64
  %t93 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t94 = load i64, ptr %t93
  %t95 = and i64 %t92, 255
  %t96 = and i64 %t94, 18446744073709551360
  %t97 = or i64 %t95, %t96
  store i64 %t97, ptr %t93
  %t98 = load i64, ptr %t2
  %t99 = and i64 %t98, 64
  %t100 = icmp ne i64 %t99, 0
  %t101 = zext i1 %t100 to i64
  %t102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t103 = load i64, ptr %t102
  %t104 = and i64 %t101, 255
  %t105 = and i64 %t103, 18446744073709551360
  %t106 = or i64 %t104, %t105
  store i64 %t106, ptr %t102
  %t107 = load i64, ptr %t2
  %t108 = and i64 %t107, 128
  %t109 = icmp ne i64 %t108, 0
  %t110 = zext i1 %t109 to i64
  %t111 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t112 = load i64, ptr %t111
  %t113 = and i64 %t110, 255
  %t114 = and i64 %t112, 18446744073709551360
  %t115 = or i64 %t113, %t114
  store i64 %t115, ptr %t111
  %t116 = load i64, ptr %t2
  %t117 = and i64 %t116, 4
  %t118 = icmp ne i64 %t117, 0
  %t119 = zext i1 %t118 to i64
  %t120 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t121 = load i64, ptr %t120
  %t122 = and i64 %t119, 255
  %t123 = and i64 %t121, 18446744073709551360
  %t124 = or i64 %t122, %t123
  store i64 %t124, ptr %t120
  %t125 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t126 = load i64, ptr %t125
  %t127 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t126, ptr %t127
  %t128 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t129 = load i64, ptr %t128
  %t130 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t129, ptr %t130
  %t131 = add i64 0, 4206688
  %t132 = call ptr @x64_addr(i64 %t131, i64 4)
  call void @__x64_perm_read(i64 %t131, i64 4)
  %t133 = load volatile i32, ptr %t132, align 1
  %t134 = zext i32 %t133 to i64
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t136 = and i64 %t134, 4294967295
  store i64 %t136, ptr %t135
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t138 = load i8, ptr %t137
  %t139 = zext i8 %t138 to i64
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t141 = and i64 %t139, 4294967295
  store i64 %t141, ptr %t140
  %t142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t143 = load i32, ptr %t142
  %t144 = zext i32 %t143 to i64
  %t145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t146 = load i32, ptr %t145
  %t147 = zext i32 %t146 to i64
  %t148 = trunc i64 %t144 to i32
  %t149 = trunc i64 %t147 to i32
  %t150 = add i32 %t148, %t149
  %t151 = icmp ult i32 %t150, %t148
  %t152 = icmp eq i32 %t150, 0
  %t153 = icmp slt i32 %t150, 0
  %t154 = xor i32 %t148, %t150
  %t155 = xor i32 %t149, %t150
  %t156 = and i32 %t154, %t155
  %t157 = icmp slt i32 %t156, 0
  %t158 = trunc i32 %t150 to i8
  %t159 = call i8 @llvm.ctpop.i8(i8 %t158)
  %t160 = and i8 %t159, 1
  %t161 = icmp eq i8 %t160, 0
  %t162 = load i64, ptr %t2
  %t163 = and i64 %t162, -2246
  %t164 = select i1 %t152, i64 64, i64 0
  %t165 = select i1 %t153, i64 128, i64 0
  %t166 = select i1 %t157, i64 2048, i64 0
  %t167 = select i1 %t161, i64 4, i64 0
  %t168 = or i64 %t164, %t165
  %t169 = or i64 %t168, %t166
  %t170 = or i64 %t169, %t167
  %t171 = select i1 %t151, i64 1, i64 0
  %t172 = or i64 %t170, %t171
  %t173 = or i64 %t172, %t163
  store i64 %t173, ptr %t2
  %t174 = zext i32 %t150 to i64
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t176 = and i64 %t174, 4294967295
  store i64 %t176, ptr %t175
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t178 = load i8, ptr %t177
  %t179 = zext i8 %t178 to i64
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t181 = and i64 %t179, 4294967295
  store i64 %t181, ptr %t180
  %t182 = add i64 0, 2
  %t183 = and i64 %t182, 31
  %t184 = icmp ne i64 %t183, 0
  %t185 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t186 = load i32, ptr %t185
  %t187 = zext i32 %t186 to i64
  %t188 = trunc i64 %t187 to i32
  %t189 = shl i64 %t187, %t183
  %t190 = trunc i64 %t189 to i32
  %t191 = lshr i64 %t189, 32
  %t192 = and i64 %t191, 1
  %t193 = icmp ne i64 %t192, 0
  %t194 = icmp slt i32 %t190, 0
  %t195 = xor i1 %t194, %t193
  %t196 = icmp eq i64 %t183, 1
  %t197 = and i1 %t196, %t195
  %t198 = icmp eq i32 %t190, 0
  %t199 = icmp slt i32 %t190, 0
  %t200 = trunc i32 %t190 to i8
  %t201 = call i8 @llvm.ctpop.i8(i8 %t200)
  %t202 = and i8 %t201, 1
  %t203 = icmp eq i8 %t202, 0
  %t204 = load i64, ptr %t2
  %t205 = load i64, ptr %t2
  %t206 = and i64 %t205, -2246
  %t207 = select i1 %t198, i64 64, i64 0
  %t208 = select i1 %t199, i64 128, i64 0
  %t209 = select i1 %t197, i64 2048, i64 0
  %t210 = select i1 %t203, i64 4, i64 0
  %t211 = or i64 %t207, %t208
  %t212 = or i64 %t211, %t209
  %t213 = or i64 %t212, %t210
  %t214 = select i1 %t193, i64 1, i64 0
  %t215 = or i64 %t213, %t214
  %t216 = or i64 %t215, %t206
  store i64 %t216, ptr %t2
  %t217 = load i64, ptr %t2
  %t218 = select i1 %t184, i64 %t217, i64 %t204
  store i64 %t218, ptr %t2
  %t219 = zext i32 %t190 to i64
  %t220 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t221 = and i64 %t219, 4294967295
  store i64 %t221, ptr %t220
  %t222 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t223 = load i32, ptr %t222
  %t224 = zext i32 %t223 to i64
  %t225 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t226 = load i32, ptr %t225
  %t227 = zext i32 %t226 to i64
  %t228 = trunc i64 %t224 to i32
  %t229 = trunc i64 %t227 to i32
  %t230 = or i32 %t228, %t229
  %t231 = icmp eq i32 %t230, 0
  %t232 = icmp slt i32 %t230, 0
  %t233 = icmp eq i1 true, false
  %t234 = icmp eq i1 true, false
  %t235 = trunc i32 %t230 to i8
  %t236 = call i8 @llvm.ctpop.i8(i8 %t235)
  %t237 = and i8 %t236, 1
  %t238 = icmp eq i8 %t237, 0
  %t239 = load i64, ptr %t2
  %t240 = and i64 %t239, -2246
  %t241 = select i1 %t231, i64 64, i64 0
  %t242 = select i1 %t232, i64 128, i64 0
  %t243 = select i1 %t234, i64 2048, i64 0
  %t244 = select i1 %t238, i64 4, i64 0
  %t245 = or i64 %t241, %t242
  %t246 = or i64 %t245, %t243
  %t247 = or i64 %t246, %t244
  %t248 = select i1 %t233, i64 1, i64 0
  %t249 = or i64 %t247, %t248
  %t250 = or i64 %t249, %t240
  store i64 %t250, ptr %t2
  %t251 = zext i32 %t230 to i64
  %t252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t253 = and i64 %t251, 4294967295
  store i64 %t253, ptr %t252
  %t254 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t255 = load i8, ptr %t254
  %t256 = zext i8 %t255 to i64
  %t257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t258 = and i64 %t256, 4294967295
  store i64 %t258, ptr %t257
  %t259 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t260 = load i32, ptr %t259
  %t261 = zext i32 %t260 to i64
  %t262 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t263 = load i32, ptr %t262
  %t264 = zext i32 %t263 to i64
  %t265 = trunc i64 %t261 to i32
  %t266 = trunc i64 %t264 to i32
  %t267 = or i32 %t265, %t266
  %t268 = icmp eq i32 %t267, 0
  %t269 = icmp slt i32 %t267, 0
  %t270 = icmp eq i1 true, false
  %t271 = icmp eq i1 true, false
  %t272 = trunc i32 %t267 to i8
  %t273 = call i8 @llvm.ctpop.i8(i8 %t272)
  %t274 = and i8 %t273, 1
  %t275 = icmp eq i8 %t274, 0
  %t276 = load i64, ptr %t2
  %t277 = and i64 %t276, -2246
  %t278 = select i1 %t268, i64 64, i64 0
  %t279 = select i1 %t269, i64 128, i64 0
  %t280 = select i1 %t271, i64 2048, i64 0
  %t281 = select i1 %t275, i64 4, i64 0
  %t282 = or i64 %t278, %t279
  %t283 = or i64 %t282, %t280
  %t284 = or i64 %t283, %t281
  %t285 = select i1 %t270, i64 1, i64 0
  %t286 = or i64 %t284, %t285
  %t287 = or i64 %t286, %t277
  store i64 %t287, ptr %t2
  %t288 = zext i32 %t267 to i64
  %t289 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t290 = and i64 %t288, 4294967295
  store i64 %t290, ptr %t289
  %t291 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t292 = load i8, ptr %t291
  %t293 = zext i8 %t292 to i64
  %t294 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t295 = and i64 %t293, 4294967295
  store i64 %t295, ptr %t294
  %t296 = add i64 0, 3
  %t297 = and i64 %t296, 31
  %t298 = icmp ne i64 %t297, 0
  %t299 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t300 = load i32, ptr %t299
  %t301 = zext i32 %t300 to i64
  %t302 = trunc i64 %t301 to i32
  %t303 = shl i64 %t301, %t297
  %t304 = trunc i64 %t303 to i32
  %t305 = lshr i64 %t303, 32
  %t306 = and i64 %t305, 1
  %t307 = icmp ne i64 %t306, 0
  %t308 = icmp slt i32 %t304, 0
  %t309 = xor i1 %t308, %t307
  %t310 = icmp eq i64 %t297, 1
  %t311 = and i1 %t310, %t309
  %t312 = icmp eq i32 %t304, 0
  %t313 = icmp slt i32 %t304, 0
  %t314 = trunc i32 %t304 to i8
  %t315 = call i8 @llvm.ctpop.i8(i8 %t314)
  %t316 = and i8 %t315, 1
  %t317 = icmp eq i8 %t316, 0
  %t318 = load i64, ptr %t2
  %t319 = load i64, ptr %t2
  %t320 = and i64 %t319, -2246
  %t321 = select i1 %t312, i64 64, i64 0
  %t322 = select i1 %t313, i64 128, i64 0
  %t323 = select i1 %t311, i64 2048, i64 0
  %t324 = select i1 %t317, i64 4, i64 0
  %t325 = or i64 %t321, %t322
  %t326 = or i64 %t325, %t323
  %t327 = or i64 %t326, %t324
  %t328 = select i1 %t307, i64 1, i64 0
  %t329 = or i64 %t327, %t328
  %t330 = or i64 %t329, %t320
  store i64 %t330, ptr %t2
  %t331 = load i64, ptr %t2
  %t332 = select i1 %t298, i64 %t331, i64 %t318
  store i64 %t332, ptr %t2
  %t333 = zext i32 %t304 to i64
  %t334 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t335 = and i64 %t333, 4294967295
  store i64 %t335, ptr %t334
  %t336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t337 = load i32, ptr %t336
  %t338 = zext i32 %t337 to i64
  %t339 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t340 = load i32, ptr %t339
  %t341 = zext i32 %t340 to i64
  %t342 = trunc i64 %t338 to i32
  %t343 = trunc i64 %t341 to i32
  %t344 = or i32 %t342, %t343
  %t345 = icmp eq i32 %t344, 0
  %t346 = icmp slt i32 %t344, 0
  %t347 = icmp eq i1 true, false
  %t348 = icmp eq i1 true, false
  %t349 = trunc i32 %t344 to i8
  %t350 = call i8 @llvm.ctpop.i8(i8 %t349)
  %t351 = and i8 %t350, 1
  %t352 = icmp eq i8 %t351, 0
  %t353 = load i64, ptr %t2
  %t354 = and i64 %t353, -2246
  %t355 = select i1 %t345, i64 64, i64 0
  %t356 = select i1 %t346, i64 128, i64 0
  %t357 = select i1 %t348, i64 2048, i64 0
  %t358 = select i1 %t352, i64 4, i64 0
  %t359 = or i64 %t355, %t356
  %t360 = or i64 %t359, %t357
  %t361 = or i64 %t360, %t358
  %t362 = select i1 %t347, i64 1, i64 0
  %t363 = or i64 %t361, %t362
  %t364 = or i64 %t363, %t354
  store i64 %t364, ptr %t2
  %t365 = zext i32 %t344 to i64
  %t366 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t367 = and i64 %t365, 4294967295
  store i64 %t367, ptr %t366
  %t368 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t369 = load i8, ptr %t368
  %t370 = zext i8 %t369 to i64
  %t371 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t372 = and i64 %t370, 4294967295
  store i64 %t372, ptr %t371
  %t373 = add i64 0, 4
  %t374 = and i64 %t373, 31
  %t375 = icmp ne i64 %t374, 0
  %t376 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t377 = load i32, ptr %t376
  %t378 = zext i32 %t377 to i64
  %t379 = trunc i64 %t378 to i32
  %t380 = shl i64 %t378, %t374
  %t381 = trunc i64 %t380 to i32
  %t382 = lshr i64 %t380, 32
  %t383 = and i64 %t382, 1
  %t384 = icmp ne i64 %t383, 0
  %t385 = icmp slt i32 %t381, 0
  %t386 = xor i1 %t385, %t384
  %t387 = icmp eq i64 %t374, 1
  %t388 = and i1 %t387, %t386
  %t389 = icmp eq i32 %t381, 0
  %t390 = icmp slt i32 %t381, 0
  %t391 = trunc i32 %t381 to i8
  %t392 = call i8 @llvm.ctpop.i8(i8 %t391)
  %t393 = and i8 %t392, 1
  %t394 = icmp eq i8 %t393, 0
  %t395 = load i64, ptr %t2
  %t396 = load i64, ptr %t2
  %t397 = and i64 %t396, -2246
  %t398 = select i1 %t389, i64 64, i64 0
  %t399 = select i1 %t390, i64 128, i64 0
  %t400 = select i1 %t388, i64 2048, i64 0
  %t401 = select i1 %t394, i64 4, i64 0
  %t402 = or i64 %t398, %t399
  %t403 = or i64 %t402, %t400
  %t404 = or i64 %t403, %t401
  %t405 = select i1 %t384, i64 1, i64 0
  %t406 = or i64 %t404, %t405
  %t407 = or i64 %t406, %t397
  store i64 %t407, ptr %t2
  %t408 = load i64, ptr %t2
  %t409 = select i1 %t375, i64 %t408, i64 %t395
  store i64 %t409, ptr %t2
  %t410 = zext i32 %t381 to i64
  %t411 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t412 = and i64 %t410, 4294967295
  store i64 %t412, ptr %t411
  %t413 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t414 = load i32, ptr %t413
  %t415 = zext i32 %t414 to i64
  %t416 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t417 = load i32, ptr %t416
  %t418 = zext i32 %t417 to i64
  %t419 = trunc i64 %t415 to i32
  %t420 = trunc i64 %t418 to i32
  %t421 = or i32 %t419, %t420
  %t422 = icmp eq i32 %t421, 0
  %t423 = icmp slt i32 %t421, 0
  %t424 = icmp eq i1 true, false
  %t425 = icmp eq i1 true, false
  %t426 = trunc i32 %t421 to i8
  %t427 = call i8 @llvm.ctpop.i8(i8 %t426)
  %t428 = and i8 %t427, 1
  %t429 = icmp eq i8 %t428, 0
  %t430 = load i64, ptr %t2
  %t431 = and i64 %t430, -2246
  %t432 = select i1 %t422, i64 64, i64 0
  %t433 = select i1 %t423, i64 128, i64 0
  %t434 = select i1 %t425, i64 2048, i64 0
  %t435 = select i1 %t429, i64 4, i64 0
  %t436 = or i64 %t432, %t433
  %t437 = or i64 %t436, %t434
  %t438 = or i64 %t437, %t435
  %t439 = select i1 %t424, i64 1, i64 0
  %t440 = or i64 %t438, %t439
  %t441 = or i64 %t440, %t431
  store i64 %t441, ptr %t2
  %t442 = zext i32 %t421 to i64
  %t443 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t444 = and i64 %t442, 4294967295
  store i64 %t444, ptr %t443
  %t445 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t446 = load i32, ptr %t445
  %t447 = zext i32 %t446 to i64
  %t448 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t449 = and i64 %t447, 4294967295
  store i64 %t449, ptr %t448
  %t450 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t451 = load i32, ptr %t450
  %t452 = zext i32 %t451 to i64
  %t453 = add i64 0, 4095
  %t454 = trunc i64 %t452 to i32
  %t455 = trunc i64 %t453 to i32
  %t456 = and i32 %t454, %t455
  %t457 = icmp eq i32 %t456, 0
  %t458 = icmp slt i32 %t456, 0
  %t459 = icmp eq i1 true, false
  %t460 = icmp eq i1 true, false
  %t461 = trunc i32 %t456 to i8
  %t462 = call i8 @llvm.ctpop.i8(i8 %t461)
  %t463 = and i8 %t462, 1
  %t464 = icmp eq i8 %t463, 0
  %t465 = load i64, ptr %t2
  %t466 = and i64 %t465, -2246
  %t467 = select i1 %t457, i64 64, i64 0
  %t468 = select i1 %t458, i64 128, i64 0
  %t469 = select i1 %t460, i64 2048, i64 0
  %t470 = select i1 %t464, i64 4, i64 0
  %t471 = or i64 %t467, %t468
  %t472 = or i64 %t471, %t469
  %t473 = or i64 %t472, %t470
  %t474 = select i1 %t459, i64 1, i64 0
  %t475 = or i64 %t473, %t474
  %t476 = or i64 %t475, %t466
  store i64 %t476, ptr %t2
  %t477 = zext i32 %t456 to i64
  %t478 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t479 = and i64 %t477, 4294967295
  store i64 %t479, ptr %t478
  %t480 = add i64 0, 4202496
  %t481 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t482 = and i64 %t480, 4294967295
  store i64 %t482, ptr %t481
  %t483 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t484 = load i64, ptr %t483
  %t485 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t486 = load i64, ptr %t485
  %t487 = sub i64 %t486, 8
  %t488 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t487, ptr %t488
  %t489 = add i64 0, 8
  %t490 = call ptr @x64_store_addr(ptr %st, i64 %t487, i64 %t489)
  call void @__x64_perm_write(i64 %t487, i64 %t489)
  %t491 = add i64 0, 4198774
  store volatile i64 %t491, ptr %t490, align 1
  %t492 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t491, ptr %t492
  %t493 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t493
  call void @x64_000000000040104b_orec(ptr %st)
  %t494 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t484, ptr %t494
  %t495 = add i64 0, 287454020
  %t496 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t497 = and i64 %t495, 4294967295
  store i64 %t497, ptr %t496
  %t498 = add i64 0, 18446744071704110677
  %t499 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t500 = and i64 %t498, 4294967295
  store i64 %t500, ptr %t499
  %t501 = add i64 0, 18446744071724322287
  %t502 = add i64 0, 4206688
  %t503 = add i64 0, 4
  %t504 = call ptr @x64_store_addr(ptr %st, i64 %t502, i64 %t503)
  call void @__x64_perm_write(i64 %t502, i64 %t503)
  %t505 = trunc i64 %t501 to i32
  store volatile i32 %t505, ptr %t504, align 1
  %t506 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t507 = load i32, ptr %t506
  %t508 = zext i32 %t507 to i64
  %t509 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t510 = load i32, ptr %t509
  %t511 = zext i32 %t510 to i64
  %t512 = trunc i64 %t508 to i32
  %t513 = trunc i64 %t511 to i32
  %t514 = sub i32 %t512, %t513
  %t515 = icmp ult i32 %t512, %t513
  %t516 = icmp eq i32 %t514, 0
  %t517 = icmp slt i32 %t514, 0
  %t518 = xor i32 %t512, %t513
  %t519 = xor i32 %t512, %t514
  %t520 = and i32 %t518, %t519
  %t521 = icmp slt i32 %t520, 0
  %t522 = trunc i32 %t514 to i8
  %t523 = call i8 @llvm.ctpop.i8(i8 %t522)
  %t524 = and i8 %t523, 1
  %t525 = icmp eq i8 %t524, 0
  %t526 = load i64, ptr %t2
  %t527 = and i64 %t526, -2246
  %t528 = select i1 %t516, i64 64, i64 0
  %t529 = select i1 %t517, i64 128, i64 0
  %t530 = select i1 %t521, i64 2048, i64 0
  %t531 = select i1 %t525, i64 4, i64 0
  %t532 = or i64 %t528, %t529
  %t533 = or i64 %t532, %t530
  %t534 = or i64 %t533, %t531
  %t535 = select i1 %t515, i64 1, i64 0
  %t536 = or i64 %t534, %t535
  %t537 = or i64 %t536, %t527
  store i64 %t537, ptr %t2
  fence seq_cst
  %t538 = load i64, ptr %t2
  %t539 = and i64 %t538, 2048
  %t540 = icmp ne i64 %t539, 0
  %t541 = zext i1 %t540 to i64
  %t542 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t543 = load i64, ptr %t542
  %t544 = and i64 %t541, 255
  %t545 = and i64 %t543, 18446744073709551360
  %t546 = or i64 %t544, %t545
  store i64 %t546, ptr %t542
  %t547 = load i64, ptr %t2
  %t548 = and i64 %t547, 1
  %t549 = icmp ne i64 %t548, 0
  %t550 = zext i1 %t549 to i64
  %t551 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t552 = load i64, ptr %t551
  %t553 = and i64 %t550, 255
  %t554 = and i64 %t552, 18446744073709551360
  %t555 = or i64 %t553, %t554
  store i64 %t555, ptr %t551
  %t556 = load i64, ptr %t2
  %t557 = and i64 %t556, 64
  %t558 = icmp ne i64 %t557, 0
  %t559 = zext i1 %t558 to i64
  %t560 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t561 = load i64, ptr %t560
  %t562 = and i64 %t559, 255
  %t563 = and i64 %t561, 18446744073709551360
  %t564 = or i64 %t562, %t563
  store i64 %t564, ptr %t560
  %t565 = load i64, ptr %t2
  %t566 = and i64 %t565, 128
  %t567 = icmp ne i64 %t566, 0
  %t568 = zext i1 %t567 to i64
  %t569 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t570 = load i64, ptr %t569
  %t571 = and i64 %t568, 255
  %t572 = and i64 %t570, 18446744073709551360
  %t573 = or i64 %t571, %t572
  store i64 %t573, ptr %t569
  %t574 = load i64, ptr %t2
  %t575 = and i64 %t574, 4
  %t576 = icmp ne i64 %t575, 0
  %t577 = zext i1 %t576 to i64
  %t578 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t579 = load i64, ptr %t578
  %t580 = and i64 %t577, 255
  %t581 = and i64 %t579, 18446744073709551360
  %t582 = or i64 %t580, %t581
  store i64 %t582, ptr %t578
  %t583 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t584 = load i64, ptr %t583
  %t585 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t584, ptr %t585
  %t586 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t587 = load i64, ptr %t586
  %t588 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t587, ptr %t588
  %t589 = add i64 0, 4206688
  %t590 = call ptr @x64_addr(i64 %t589, i64 4)
  call void @__x64_perm_read(i64 %t589, i64 4)
  %t591 = load volatile i32, ptr %t590, align 1
  %t592 = zext i32 %t591 to i64
  %t593 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t594 = and i64 %t592, 4294967295
  store i64 %t594, ptr %t593
  %t595 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t596 = load i8, ptr %t595
  %t597 = zext i8 %t596 to i64
  %t598 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t599 = and i64 %t597, 4294967295
  store i64 %t599, ptr %t598
  %t600 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t601 = load i32, ptr %t600
  %t602 = zext i32 %t601 to i64
  %t603 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t604 = load i32, ptr %t603
  %t605 = zext i32 %t604 to i64
  %t606 = trunc i64 %t602 to i32
  %t607 = trunc i64 %t605 to i32
  %t608 = add i32 %t606, %t607
  %t609 = icmp ult i32 %t608, %t606
  %t610 = icmp eq i32 %t608, 0
  %t611 = icmp slt i32 %t608, 0
  %t612 = xor i32 %t606, %t608
  %t613 = xor i32 %t607, %t608
  %t614 = and i32 %t612, %t613
  %t615 = icmp slt i32 %t614, 0
  %t616 = trunc i32 %t608 to i8
  %t617 = call i8 @llvm.ctpop.i8(i8 %t616)
  %t618 = and i8 %t617, 1
  %t619 = icmp eq i8 %t618, 0
  %t620 = load i64, ptr %t2
  %t621 = and i64 %t620, -2246
  %t622 = select i1 %t610, i64 64, i64 0
  %t623 = select i1 %t611, i64 128, i64 0
  %t624 = select i1 %t615, i64 2048, i64 0
  %t625 = select i1 %t619, i64 4, i64 0
  %t626 = or i64 %t622, %t623
  %t627 = or i64 %t626, %t624
  %t628 = or i64 %t627, %t625
  %t629 = select i1 %t609, i64 1, i64 0
  %t630 = or i64 %t628, %t629
  %t631 = or i64 %t630, %t621
  store i64 %t631, ptr %t2
  %t632 = zext i32 %t608 to i64
  %t633 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t634 = and i64 %t632, 4294967295
  store i64 %t634, ptr %t633
  %t635 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t636 = load i8, ptr %t635
  %t637 = zext i8 %t636 to i64
  %t638 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t639 = and i64 %t637, 4294967295
  store i64 %t639, ptr %t638
  %t640 = add i64 0, 2
  %t641 = and i64 %t640, 31
  %t642 = icmp ne i64 %t641, 0
  %t643 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t644 = load i32, ptr %t643
  %t645 = zext i32 %t644 to i64
  %t646 = trunc i64 %t645 to i32
  %t647 = shl i64 %t645, %t641
  %t648 = trunc i64 %t647 to i32
  %t649 = lshr i64 %t647, 32
  %t650 = and i64 %t649, 1
  %t651 = icmp ne i64 %t650, 0
  %t652 = icmp slt i32 %t648, 0
  %t653 = xor i1 %t652, %t651
  %t654 = icmp eq i64 %t641, 1
  %t655 = and i1 %t654, %t653
  %t656 = icmp eq i32 %t648, 0
  %t657 = icmp slt i32 %t648, 0
  %t658 = trunc i32 %t648 to i8
  %t659 = call i8 @llvm.ctpop.i8(i8 %t658)
  %t660 = and i8 %t659, 1
  %t661 = icmp eq i8 %t660, 0
  %t662 = load i64, ptr %t2
  %t663 = load i64, ptr %t2
  %t664 = and i64 %t663, -2246
  %t665 = select i1 %t656, i64 64, i64 0
  %t666 = select i1 %t657, i64 128, i64 0
  %t667 = select i1 %t655, i64 2048, i64 0
  %t668 = select i1 %t661, i64 4, i64 0
  %t669 = or i64 %t665, %t666
  %t670 = or i64 %t669, %t667
  %t671 = or i64 %t670, %t668
  %t672 = select i1 %t651, i64 1, i64 0
  %t673 = or i64 %t671, %t672
  %t674 = or i64 %t673, %t664
  store i64 %t674, ptr %t2
  %t675 = load i64, ptr %t2
  %t676 = select i1 %t642, i64 %t675, i64 %t662
  store i64 %t676, ptr %t2
  %t677 = zext i32 %t648 to i64
  %t678 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t679 = and i64 %t677, 4294967295
  store i64 %t679, ptr %t678
  %t680 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t681 = load i32, ptr %t680
  %t682 = zext i32 %t681 to i64
  %t683 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t684 = load i32, ptr %t683
  %t685 = zext i32 %t684 to i64
  %t686 = trunc i64 %t682 to i32
  %t687 = trunc i64 %t685 to i32
  %t688 = or i32 %t686, %t687
  %t689 = icmp eq i32 %t688, 0
  %t690 = icmp slt i32 %t688, 0
  %t691 = icmp eq i1 true, false
  %t692 = icmp eq i1 true, false
  %t693 = trunc i32 %t688 to i8
  %t694 = call i8 @llvm.ctpop.i8(i8 %t693)
  %t695 = and i8 %t694, 1
  %t696 = icmp eq i8 %t695, 0
  %t697 = load i64, ptr %t2
  %t698 = and i64 %t697, -2246
  %t699 = select i1 %t689, i64 64, i64 0
  %t700 = select i1 %t690, i64 128, i64 0
  %t701 = select i1 %t692, i64 2048, i64 0
  %t702 = select i1 %t696, i64 4, i64 0
  %t703 = or i64 %t699, %t700
  %t704 = or i64 %t703, %t701
  %t705 = or i64 %t704, %t702
  %t706 = select i1 %t691, i64 1, i64 0
  %t707 = or i64 %t705, %t706
  %t708 = or i64 %t707, %t698
  store i64 %t708, ptr %t2
  %t709 = zext i32 %t688 to i64
  %t710 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t711 = and i64 %t709, 4294967295
  store i64 %t711, ptr %t710
  %t712 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t713 = load i8, ptr %t712
  %t714 = zext i8 %t713 to i64
  %t715 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t716 = and i64 %t714, 4294967295
  store i64 %t716, ptr %t715
  %t717 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t718 = load i32, ptr %t717
  %t719 = zext i32 %t718 to i64
  %t720 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t721 = load i32, ptr %t720
  %t722 = zext i32 %t721 to i64
  %t723 = trunc i64 %t719 to i32
  %t724 = trunc i64 %t722 to i32
  %t725 = or i32 %t723, %t724
  %t726 = icmp eq i32 %t725, 0
  %t727 = icmp slt i32 %t725, 0
  %t728 = icmp eq i1 true, false
  %t729 = icmp eq i1 true, false
  %t730 = trunc i32 %t725 to i8
  %t731 = call i8 @llvm.ctpop.i8(i8 %t730)
  %t732 = and i8 %t731, 1
  %t733 = icmp eq i8 %t732, 0
  %t734 = load i64, ptr %t2
  %t735 = and i64 %t734, -2246
  %t736 = select i1 %t726, i64 64, i64 0
  %t737 = select i1 %t727, i64 128, i64 0
  %t738 = select i1 %t729, i64 2048, i64 0
  %t739 = select i1 %t733, i64 4, i64 0
  %t740 = or i64 %t736, %t737
  %t741 = or i64 %t740, %t738
  %t742 = or i64 %t741, %t739
  %t743 = select i1 %t728, i64 1, i64 0
  %t744 = or i64 %t742, %t743
  %t745 = or i64 %t744, %t735
  store i64 %t745, ptr %t2
  %t746 = zext i32 %t725 to i64
  %t747 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t748 = and i64 %t746, 4294967295
  store i64 %t748, ptr %t747
  %t749 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t750 = load i8, ptr %t749
  %t751 = zext i8 %t750 to i64
  %t752 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t753 = and i64 %t751, 4294967295
  store i64 %t753, ptr %t752
  %t754 = add i64 0, 3
  %t755 = and i64 %t754, 31
  %t756 = icmp ne i64 %t755, 0
  %t757 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t758 = load i32, ptr %t757
  %t759 = zext i32 %t758 to i64
  %t760 = trunc i64 %t759 to i32
  %t761 = shl i64 %t759, %t755
  %t762 = trunc i64 %t761 to i32
  %t763 = lshr i64 %t761, 32
  %t764 = and i64 %t763, 1
  %t765 = icmp ne i64 %t764, 0
  %t766 = icmp slt i32 %t762, 0
  %t767 = xor i1 %t766, %t765
  %t768 = icmp eq i64 %t755, 1
  %t769 = and i1 %t768, %t767
  %t770 = icmp eq i32 %t762, 0
  %t771 = icmp slt i32 %t762, 0
  %t772 = trunc i32 %t762 to i8
  %t773 = call i8 @llvm.ctpop.i8(i8 %t772)
  %t774 = and i8 %t773, 1
  %t775 = icmp eq i8 %t774, 0
  %t776 = load i64, ptr %t2
  %t777 = load i64, ptr %t2
  %t778 = and i64 %t777, -2246
  %t779 = select i1 %t770, i64 64, i64 0
  %t780 = select i1 %t771, i64 128, i64 0
  %t781 = select i1 %t769, i64 2048, i64 0
  %t782 = select i1 %t775, i64 4, i64 0
  %t783 = or i64 %t779, %t780
  %t784 = or i64 %t783, %t781
  %t785 = or i64 %t784, %t782
  %t786 = select i1 %t765, i64 1, i64 0
  %t787 = or i64 %t785, %t786
  %t788 = or i64 %t787, %t778
  store i64 %t788, ptr %t2
  %t789 = load i64, ptr %t2
  %t790 = select i1 %t756, i64 %t789, i64 %t776
  store i64 %t790, ptr %t2
  %t791 = zext i32 %t762 to i64
  %t792 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t793 = and i64 %t791, 4294967295
  store i64 %t793, ptr %t792
  %t794 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t795 = load i32, ptr %t794
  %t796 = zext i32 %t795 to i64
  %t797 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t798 = load i32, ptr %t797
  %t799 = zext i32 %t798 to i64
  %t800 = trunc i64 %t796 to i32
  %t801 = trunc i64 %t799 to i32
  %t802 = or i32 %t800, %t801
  %t803 = icmp eq i32 %t802, 0
  %t804 = icmp slt i32 %t802, 0
  %t805 = icmp eq i1 true, false
  %t806 = icmp eq i1 true, false
  %t807 = trunc i32 %t802 to i8
  %t808 = call i8 @llvm.ctpop.i8(i8 %t807)
  %t809 = and i8 %t808, 1
  %t810 = icmp eq i8 %t809, 0
  %t811 = load i64, ptr %t2
  %t812 = and i64 %t811, -2246
  %t813 = select i1 %t803, i64 64, i64 0
  %t814 = select i1 %t804, i64 128, i64 0
  %t815 = select i1 %t806, i64 2048, i64 0
  %t816 = select i1 %t810, i64 4, i64 0
  %t817 = or i64 %t813, %t814
  %t818 = or i64 %t817, %t815
  %t819 = or i64 %t818, %t816
  %t820 = select i1 %t805, i64 1, i64 0
  %t821 = or i64 %t819, %t820
  %t822 = or i64 %t821, %t812
  store i64 %t822, ptr %t2
  %t823 = zext i32 %t802 to i64
  %t824 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t825 = and i64 %t823, 4294967295
  store i64 %t825, ptr %t824
  %t826 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t827 = load i8, ptr %t826
  %t828 = zext i8 %t827 to i64
  %t829 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t830 = and i64 %t828, 4294967295
  store i64 %t830, ptr %t829
  %t831 = add i64 0, 4
  %t832 = and i64 %t831, 31
  %t833 = icmp ne i64 %t832, 0
  %t834 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t835 = load i32, ptr %t834
  %t836 = zext i32 %t835 to i64
  %t837 = trunc i64 %t836 to i32
  %t838 = shl i64 %t836, %t832
  %t839 = trunc i64 %t838 to i32
  %t840 = lshr i64 %t838, 32
  %t841 = and i64 %t840, 1
  %t842 = icmp ne i64 %t841, 0
  %t843 = icmp slt i32 %t839, 0
  %t844 = xor i1 %t843, %t842
  %t845 = icmp eq i64 %t832, 1
  %t846 = and i1 %t845, %t844
  %t847 = icmp eq i32 %t839, 0
  %t848 = icmp slt i32 %t839, 0
  %t849 = trunc i32 %t839 to i8
  %t850 = call i8 @llvm.ctpop.i8(i8 %t849)
  %t851 = and i8 %t850, 1
  %t852 = icmp eq i8 %t851, 0
  %t853 = load i64, ptr %t2
  %t854 = load i64, ptr %t2
  %t855 = and i64 %t854, -2246
  %t856 = select i1 %t847, i64 64, i64 0
  %t857 = select i1 %t848, i64 128, i64 0
  %t858 = select i1 %t846, i64 2048, i64 0
  %t859 = select i1 %t852, i64 4, i64 0
  %t860 = or i64 %t856, %t857
  %t861 = or i64 %t860, %t858
  %t862 = or i64 %t861, %t859
  %t863 = select i1 %t842, i64 1, i64 0
  %t864 = or i64 %t862, %t863
  %t865 = or i64 %t864, %t855
  store i64 %t865, ptr %t2
  %t866 = load i64, ptr %t2
  %t867 = select i1 %t833, i64 %t866, i64 %t853
  store i64 %t867, ptr %t2
  %t868 = zext i32 %t839 to i64
  %t869 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t870 = and i64 %t868, 4294967295
  store i64 %t870, ptr %t869
  %t871 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t872 = load i32, ptr %t871
  %t873 = zext i32 %t872 to i64
  %t874 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t875 = load i32, ptr %t874
  %t876 = zext i32 %t875 to i64
  %t877 = trunc i64 %t873 to i32
  %t878 = trunc i64 %t876 to i32
  %t879 = or i32 %t877, %t878
  %t880 = icmp eq i32 %t879, 0
  %t881 = icmp slt i32 %t879, 0
  %t882 = icmp eq i1 true, false
  %t883 = icmp eq i1 true, false
  %t884 = trunc i32 %t879 to i8
  %t885 = call i8 @llvm.ctpop.i8(i8 %t884)
  %t886 = and i8 %t885, 1
  %t887 = icmp eq i8 %t886, 0
  %t888 = load i64, ptr %t2
  %t889 = and i64 %t888, -2246
  %t890 = select i1 %t880, i64 64, i64 0
  %t891 = select i1 %t881, i64 128, i64 0
  %t892 = select i1 %t883, i64 2048, i64 0
  %t893 = select i1 %t887, i64 4, i64 0
  %t894 = or i64 %t890, %t891
  %t895 = or i64 %t894, %t892
  %t896 = or i64 %t895, %t893
  %t897 = select i1 %t882, i64 1, i64 0
  %t898 = or i64 %t896, %t897
  %t899 = or i64 %t898, %t889
  store i64 %t899, ptr %t2
  %t900 = zext i32 %t879 to i64
  %t901 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t902 = and i64 %t900, 4294967295
  store i64 %t902, ptr %t901
  %t903 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t904 = load i32, ptr %t903
  %t905 = zext i32 %t904 to i64
  %t906 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t907 = and i64 %t905, 4294967295
  store i64 %t907, ptr %t906
  %t908 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t909 = load i32, ptr %t908
  %t910 = zext i32 %t909 to i64
  %t911 = add i64 0, 4095
  %t912 = trunc i64 %t910 to i32
  %t913 = trunc i64 %t911 to i32
  %t914 = and i32 %t912, %t913
  %t915 = icmp eq i32 %t914, 0
  %t916 = icmp slt i32 %t914, 0
  %t917 = icmp eq i1 true, false
  %t918 = icmp eq i1 true, false
  %t919 = trunc i32 %t914 to i8
  %t920 = call i8 @llvm.ctpop.i8(i8 %t919)
  %t921 = and i8 %t920, 1
  %t922 = icmp eq i8 %t921, 0
  %t923 = load i64, ptr %t2
  %t924 = and i64 %t923, -2246
  %t925 = select i1 %t915, i64 64, i64 0
  %t926 = select i1 %t916, i64 128, i64 0
  %t927 = select i1 %t918, i64 2048, i64 0
  %t928 = select i1 %t922, i64 4, i64 0
  %t929 = or i64 %t925, %t926
  %t930 = or i64 %t929, %t927
  %t931 = or i64 %t930, %t928
  %t932 = select i1 %t917, i64 1, i64 0
  %t933 = or i64 %t931, %t932
  %t934 = or i64 %t933, %t924
  store i64 %t934, ptr %t2
  %t935 = zext i32 %t914 to i64
  %t936 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t937 = and i64 %t935, 4294967295
  store i64 %t937, ptr %t936
  %t938 = add i64 0, 4202503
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
  %t949 = add i64 0, 4198897
  store volatile i64 %t949, ptr %t948, align 1
  %t950 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t949, ptr %t950
  %t951 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t951
  call void @x64_000000000040104b_orec(ptr %st)
  %t952 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t942, ptr %t952
  %t953 = add i64 0, 287454020
  %t954 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t955 = and i64 %t953, 4294967295
  store i64 %t955, ptr %t954
  %t956 = add i64 0, 18446744071704110677
  %t957 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t958 = and i64 %t956, 4294967295
  store i64 %t958, ptr %t957
  %t959 = add i64 0, 18446744071724322287
  %t960 = add i64 0, 4206688
  %t961 = add i64 0, 4
  %t962 = call ptr @x64_store_addr(ptr %st, i64 %t960, i64 %t961)
  call void @__x64_perm_write(i64 %t960, i64 %t961)
  %t963 = trunc i64 %t959 to i32
  store volatile i32 %t963, ptr %t962, align 1
  %t964 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t965 = load i32, ptr %t964
  %t966 = zext i32 %t965 to i64
  %t967 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t968 = load i32, ptr %t967
  %t969 = zext i32 %t968 to i64
  %t970 = trunc i64 %t966 to i32
  %t971 = trunc i64 %t969 to i32
  %t972 = sub i32 %t970, %t971
  %t973 = icmp ult i32 %t970, %t971
  %t974 = icmp eq i32 %t972, 0
  %t975 = icmp slt i32 %t972, 0
  %t976 = xor i32 %t970, %t971
  %t977 = xor i32 %t970, %t972
  %t978 = and i32 %t976, %t977
  %t979 = icmp slt i32 %t978, 0
  %t980 = trunc i32 %t972 to i8
  %t981 = call i8 @llvm.ctpop.i8(i8 %t980)
  %t982 = and i8 %t981, 1
  %t983 = icmp eq i8 %t982, 0
  %t984 = load i64, ptr %t2
  %t985 = and i64 %t984, -2246
  %t986 = select i1 %t974, i64 64, i64 0
  %t987 = select i1 %t975, i64 128, i64 0
  %t988 = select i1 %t979, i64 2048, i64 0
  %t989 = select i1 %t983, i64 4, i64 0
  %t990 = or i64 %t986, %t987
  %t991 = or i64 %t990, %t988
  %t992 = or i64 %t991, %t989
  %t993 = select i1 %t973, i64 1, i64 0
  %t994 = or i64 %t992, %t993
  %t995 = or i64 %t994, %t985
  store i64 %t995, ptr %t2
  fence seq_cst
  %t996 = load i64, ptr %t2
  %t997 = and i64 %t996, 2048
  %t998 = icmp ne i64 %t997, 0
  %t999 = zext i1 %t998 to i64
  %t1000 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1001 = load i64, ptr %t1000
  %t1002 = and i64 %t999, 255
  %t1003 = and i64 %t1001, 18446744073709551360
  %t1004 = or i64 %t1002, %t1003
  store i64 %t1004, ptr %t1000
  %t1005 = load i64, ptr %t2
  %t1006 = and i64 %t1005, 1
  %t1007 = icmp ne i64 %t1006, 0
  %t1008 = zext i1 %t1007 to i64
  %t1009 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1010 = load i64, ptr %t1009
  %t1011 = and i64 %t1008, 255
  %t1012 = and i64 %t1010, 18446744073709551360
  %t1013 = or i64 %t1011, %t1012
  store i64 %t1013, ptr %t1009
  %t1014 = load i64, ptr %t2
  %t1015 = and i64 %t1014, 64
  %t1016 = icmp ne i64 %t1015, 0
  %t1017 = zext i1 %t1016 to i64
  %t1018 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1019 = load i64, ptr %t1018
  %t1020 = and i64 %t1017, 255
  %t1021 = and i64 %t1019, 18446744073709551360
  %t1022 = or i64 %t1020, %t1021
  store i64 %t1022, ptr %t1018
  %t1023 = load i64, ptr %t2
  %t1024 = and i64 %t1023, 128
  %t1025 = icmp ne i64 %t1024, 0
  %t1026 = zext i1 %t1025 to i64
  %t1027 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1028 = load i64, ptr %t1027
  %t1029 = and i64 %t1026, 255
  %t1030 = and i64 %t1028, 18446744073709551360
  %t1031 = or i64 %t1029, %t1030
  store i64 %t1031, ptr %t1027
  %t1032 = load i64, ptr %t2
  %t1033 = and i64 %t1032, 4
  %t1034 = icmp ne i64 %t1033, 0
  %t1035 = zext i1 %t1034 to i64
  %t1036 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1037 = load i64, ptr %t1036
  %t1038 = and i64 %t1035, 255
  %t1039 = and i64 %t1037, 18446744073709551360
  %t1040 = or i64 %t1038, %t1039
  store i64 %t1040, ptr %t1036
  %t1041 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1042 = load i64, ptr %t1041
  %t1043 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1042, ptr %t1043
  %t1044 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1045 = load i64, ptr %t1044
  %t1046 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1045, ptr %t1046
  %t1047 = add i64 0, 4206688
  %t1048 = call ptr @x64_addr(i64 %t1047, i64 4)
  call void @__x64_perm_read(i64 %t1047, i64 4)
  %t1049 = load volatile i32, ptr %t1048, align 1
  %t1050 = zext i32 %t1049 to i64
  %t1051 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1052 = and i64 %t1050, 4294967295
  store i64 %t1052, ptr %t1051
  %t1053 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1054 = load i8, ptr %t1053
  %t1055 = zext i8 %t1054 to i64
  %t1056 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1057 = and i64 %t1055, 4294967295
  store i64 %t1057, ptr %t1056
  %t1058 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1059 = load i32, ptr %t1058
  %t1060 = zext i32 %t1059 to i64
  %t1061 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1062 = load i32, ptr %t1061
  %t1063 = zext i32 %t1062 to i64
  %t1064 = trunc i64 %t1060 to i32
  %t1065 = trunc i64 %t1063 to i32
  %t1066 = add i32 %t1064, %t1065
  %t1067 = icmp ult i32 %t1066, %t1064
  %t1068 = icmp eq i32 %t1066, 0
  %t1069 = icmp slt i32 %t1066, 0
  %t1070 = xor i32 %t1064, %t1066
  %t1071 = xor i32 %t1065, %t1066
  %t1072 = and i32 %t1070, %t1071
  %t1073 = icmp slt i32 %t1072, 0
  %t1074 = trunc i32 %t1066 to i8
  %t1075 = call i8 @llvm.ctpop.i8(i8 %t1074)
  %t1076 = and i8 %t1075, 1
  %t1077 = icmp eq i8 %t1076, 0
  %t1078 = load i64, ptr %t2
  %t1079 = and i64 %t1078, -2246
  %t1080 = select i1 %t1068, i64 64, i64 0
  %t1081 = select i1 %t1069, i64 128, i64 0
  %t1082 = select i1 %t1073, i64 2048, i64 0
  %t1083 = select i1 %t1077, i64 4, i64 0
  %t1084 = or i64 %t1080, %t1081
  %t1085 = or i64 %t1084, %t1082
  %t1086 = or i64 %t1085, %t1083
  %t1087 = select i1 %t1067, i64 1, i64 0
  %t1088 = or i64 %t1086, %t1087
  %t1089 = or i64 %t1088, %t1079
  store i64 %t1089, ptr %t2
  %t1090 = zext i32 %t1066 to i64
  %t1091 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1092 = and i64 %t1090, 4294967295
  store i64 %t1092, ptr %t1091
  %t1093 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1094 = load i8, ptr %t1093
  %t1095 = zext i8 %t1094 to i64
  %t1096 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1097 = and i64 %t1095, 4294967295
  store i64 %t1097, ptr %t1096
  %t1098 = add i64 0, 2
  %t1099 = and i64 %t1098, 31
  %t1100 = icmp ne i64 %t1099, 0
  %t1101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1102 = load i32, ptr %t1101
  %t1103 = zext i32 %t1102 to i64
  %t1104 = trunc i64 %t1103 to i32
  %t1105 = shl i64 %t1103, %t1099
  %t1106 = trunc i64 %t1105 to i32
  %t1107 = lshr i64 %t1105, 32
  %t1108 = and i64 %t1107, 1
  %t1109 = icmp ne i64 %t1108, 0
  %t1110 = icmp slt i32 %t1106, 0
  %t1111 = xor i1 %t1110, %t1109
  %t1112 = icmp eq i64 %t1099, 1
  %t1113 = and i1 %t1112, %t1111
  %t1114 = icmp eq i32 %t1106, 0
  %t1115 = icmp slt i32 %t1106, 0
  %t1116 = trunc i32 %t1106 to i8
  %t1117 = call i8 @llvm.ctpop.i8(i8 %t1116)
  %t1118 = and i8 %t1117, 1
  %t1119 = icmp eq i8 %t1118, 0
  %t1120 = load i64, ptr %t2
  %t1121 = load i64, ptr %t2
  %t1122 = and i64 %t1121, -2246
  %t1123 = select i1 %t1114, i64 64, i64 0
  %t1124 = select i1 %t1115, i64 128, i64 0
  %t1125 = select i1 %t1113, i64 2048, i64 0
  %t1126 = select i1 %t1119, i64 4, i64 0
  %t1127 = or i64 %t1123, %t1124
  %t1128 = or i64 %t1127, %t1125
  %t1129 = or i64 %t1128, %t1126
  %t1130 = select i1 %t1109, i64 1, i64 0
  %t1131 = or i64 %t1129, %t1130
  %t1132 = or i64 %t1131, %t1122
  store i64 %t1132, ptr %t2
  %t1133 = load i64, ptr %t2
  %t1134 = select i1 %t1100, i64 %t1133, i64 %t1120
  store i64 %t1134, ptr %t2
  %t1135 = zext i32 %t1106 to i64
  %t1136 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1137 = and i64 %t1135, 4294967295
  store i64 %t1137, ptr %t1136
  %t1138 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1139 = load i32, ptr %t1138
  %t1140 = zext i32 %t1139 to i64
  %t1141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1142 = load i32, ptr %t1141
  %t1143 = zext i32 %t1142 to i64
  %t1144 = trunc i64 %t1140 to i32
  %t1145 = trunc i64 %t1143 to i32
  %t1146 = or i32 %t1144, %t1145
  %t1147 = icmp eq i32 %t1146, 0
  %t1148 = icmp slt i32 %t1146, 0
  %t1149 = icmp eq i1 true, false
  %t1150 = icmp eq i1 true, false
  %t1151 = trunc i32 %t1146 to i8
  %t1152 = call i8 @llvm.ctpop.i8(i8 %t1151)
  %t1153 = and i8 %t1152, 1
  %t1154 = icmp eq i8 %t1153, 0
  %t1155 = load i64, ptr %t2
  %t1156 = and i64 %t1155, -2246
  %t1157 = select i1 %t1147, i64 64, i64 0
  %t1158 = select i1 %t1148, i64 128, i64 0
  %t1159 = select i1 %t1150, i64 2048, i64 0
  %t1160 = select i1 %t1154, i64 4, i64 0
  %t1161 = or i64 %t1157, %t1158
  %t1162 = or i64 %t1161, %t1159
  %t1163 = or i64 %t1162, %t1160
  %t1164 = select i1 %t1149, i64 1, i64 0
  %t1165 = or i64 %t1163, %t1164
  %t1166 = or i64 %t1165, %t1156
  store i64 %t1166, ptr %t2
  %t1167 = zext i32 %t1146 to i64
  %t1168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1169 = and i64 %t1167, 4294967295
  store i64 %t1169, ptr %t1168
  %t1170 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1171 = load i8, ptr %t1170
  %t1172 = zext i8 %t1171 to i64
  %t1173 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1174 = and i64 %t1172, 4294967295
  store i64 %t1174, ptr %t1173
  %t1175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1176 = load i32, ptr %t1175
  %t1177 = zext i32 %t1176 to i64
  %t1178 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1179 = load i32, ptr %t1178
  %t1180 = zext i32 %t1179 to i64
  %t1181 = trunc i64 %t1177 to i32
  %t1182 = trunc i64 %t1180 to i32
  %t1183 = or i32 %t1181, %t1182
  %t1184 = icmp eq i32 %t1183, 0
  %t1185 = icmp slt i32 %t1183, 0
  %t1186 = icmp eq i1 true, false
  %t1187 = icmp eq i1 true, false
  %t1188 = trunc i32 %t1183 to i8
  %t1189 = call i8 @llvm.ctpop.i8(i8 %t1188)
  %t1190 = and i8 %t1189, 1
  %t1191 = icmp eq i8 %t1190, 0
  %t1192 = load i64, ptr %t2
  %t1193 = and i64 %t1192, -2246
  %t1194 = select i1 %t1184, i64 64, i64 0
  %t1195 = select i1 %t1185, i64 128, i64 0
  %t1196 = select i1 %t1187, i64 2048, i64 0
  %t1197 = select i1 %t1191, i64 4, i64 0
  %t1198 = or i64 %t1194, %t1195
  %t1199 = or i64 %t1198, %t1196
  %t1200 = or i64 %t1199, %t1197
  %t1201 = select i1 %t1186, i64 1, i64 0
  %t1202 = or i64 %t1200, %t1201
  %t1203 = or i64 %t1202, %t1193
  store i64 %t1203, ptr %t2
  %t1204 = zext i32 %t1183 to i64
  %t1205 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1206 = and i64 %t1204, 4294967295
  store i64 %t1206, ptr %t1205
  %t1207 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1208 = load i8, ptr %t1207
  %t1209 = zext i8 %t1208 to i64
  %t1210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1211 = and i64 %t1209, 4294967295
  store i64 %t1211, ptr %t1210
  %t1212 = add i64 0, 3
  %t1213 = and i64 %t1212, 31
  %t1214 = icmp ne i64 %t1213, 0
  %t1215 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1216 = load i32, ptr %t1215
  %t1217 = zext i32 %t1216 to i64
  %t1218 = trunc i64 %t1217 to i32
  %t1219 = shl i64 %t1217, %t1213
  %t1220 = trunc i64 %t1219 to i32
  %t1221 = lshr i64 %t1219, 32
  %t1222 = and i64 %t1221, 1
  %t1223 = icmp ne i64 %t1222, 0
  %t1224 = icmp slt i32 %t1220, 0
  %t1225 = xor i1 %t1224, %t1223
  %t1226 = icmp eq i64 %t1213, 1
  %t1227 = and i1 %t1226, %t1225
  %t1228 = icmp eq i32 %t1220, 0
  %t1229 = icmp slt i32 %t1220, 0
  %t1230 = trunc i32 %t1220 to i8
  %t1231 = call i8 @llvm.ctpop.i8(i8 %t1230)
  %t1232 = and i8 %t1231, 1
  %t1233 = icmp eq i8 %t1232, 0
  %t1234 = load i64, ptr %t2
  %t1235 = load i64, ptr %t2
  %t1236 = and i64 %t1235, -2246
  %t1237 = select i1 %t1228, i64 64, i64 0
  %t1238 = select i1 %t1229, i64 128, i64 0
  %t1239 = select i1 %t1227, i64 2048, i64 0
  %t1240 = select i1 %t1233, i64 4, i64 0
  %t1241 = or i64 %t1237, %t1238
  %t1242 = or i64 %t1241, %t1239
  %t1243 = or i64 %t1242, %t1240
  %t1244 = select i1 %t1223, i64 1, i64 0
  %t1245 = or i64 %t1243, %t1244
  %t1246 = or i64 %t1245, %t1236
  store i64 %t1246, ptr %t2
  %t1247 = load i64, ptr %t2
  %t1248 = select i1 %t1214, i64 %t1247, i64 %t1234
  store i64 %t1248, ptr %t2
  %t1249 = zext i32 %t1220 to i64
  %t1250 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1251 = and i64 %t1249, 4294967295
  store i64 %t1251, ptr %t1250
  %t1252 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1253 = load i32, ptr %t1252
  %t1254 = zext i32 %t1253 to i64
  %t1255 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1256 = load i32, ptr %t1255
  %t1257 = zext i32 %t1256 to i64
  %t1258 = trunc i64 %t1254 to i32
  %t1259 = trunc i64 %t1257 to i32
  %t1260 = or i32 %t1258, %t1259
  %t1261 = icmp eq i32 %t1260, 0
  %t1262 = icmp slt i32 %t1260, 0
  %t1263 = icmp eq i1 true, false
  %t1264 = icmp eq i1 true, false
  %t1265 = trunc i32 %t1260 to i8
  %t1266 = call i8 @llvm.ctpop.i8(i8 %t1265)
  %t1267 = and i8 %t1266, 1
  %t1268 = icmp eq i8 %t1267, 0
  %t1269 = load i64, ptr %t2
  %t1270 = and i64 %t1269, -2246
  %t1271 = select i1 %t1261, i64 64, i64 0
  %t1272 = select i1 %t1262, i64 128, i64 0
  %t1273 = select i1 %t1264, i64 2048, i64 0
  %t1274 = select i1 %t1268, i64 4, i64 0
  %t1275 = or i64 %t1271, %t1272
  %t1276 = or i64 %t1275, %t1273
  %t1277 = or i64 %t1276, %t1274
  %t1278 = select i1 %t1263, i64 1, i64 0
  %t1279 = or i64 %t1277, %t1278
  %t1280 = or i64 %t1279, %t1270
  store i64 %t1280, ptr %t2
  %t1281 = zext i32 %t1260 to i64
  %t1282 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1283 = and i64 %t1281, 4294967295
  store i64 %t1283, ptr %t1282
  %t1284 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1285 = load i8, ptr %t1284
  %t1286 = zext i8 %t1285 to i64
  %t1287 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1288 = and i64 %t1286, 4294967295
  store i64 %t1288, ptr %t1287
  %t1289 = add i64 0, 4
  %t1290 = and i64 %t1289, 31
  %t1291 = icmp ne i64 %t1290, 0
  %t1292 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1293 = load i32, ptr %t1292
  %t1294 = zext i32 %t1293 to i64
  %t1295 = trunc i64 %t1294 to i32
  %t1296 = shl i64 %t1294, %t1290
  %t1297 = trunc i64 %t1296 to i32
  %t1298 = lshr i64 %t1296, 32
  %t1299 = and i64 %t1298, 1
  %t1300 = icmp ne i64 %t1299, 0
  %t1301 = icmp slt i32 %t1297, 0
  %t1302 = xor i1 %t1301, %t1300
  %t1303 = icmp eq i64 %t1290, 1
  %t1304 = and i1 %t1303, %t1302
  %t1305 = icmp eq i32 %t1297, 0
  %t1306 = icmp slt i32 %t1297, 0
  %t1307 = trunc i32 %t1297 to i8
  %t1308 = call i8 @llvm.ctpop.i8(i8 %t1307)
  %t1309 = and i8 %t1308, 1
  %t1310 = icmp eq i8 %t1309, 0
  %t1311 = load i64, ptr %t2
  %t1312 = load i64, ptr %t2
  %t1313 = and i64 %t1312, -2246
  %t1314 = select i1 %t1305, i64 64, i64 0
  %t1315 = select i1 %t1306, i64 128, i64 0
  %t1316 = select i1 %t1304, i64 2048, i64 0
  %t1317 = select i1 %t1310, i64 4, i64 0
  %t1318 = or i64 %t1314, %t1315
  %t1319 = or i64 %t1318, %t1316
  %t1320 = or i64 %t1319, %t1317
  %t1321 = select i1 %t1300, i64 1, i64 0
  %t1322 = or i64 %t1320, %t1321
  %t1323 = or i64 %t1322, %t1313
  store i64 %t1323, ptr %t2
  %t1324 = load i64, ptr %t2
  %t1325 = select i1 %t1291, i64 %t1324, i64 %t1311
  store i64 %t1325, ptr %t2
  %t1326 = zext i32 %t1297 to i64
  %t1327 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1328 = and i64 %t1326, 4294967295
  store i64 %t1328, ptr %t1327
  %t1329 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1330 = load i32, ptr %t1329
  %t1331 = zext i32 %t1330 to i64
  %t1332 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1333 = load i32, ptr %t1332
  %t1334 = zext i32 %t1333 to i64
  %t1335 = trunc i64 %t1331 to i32
  %t1336 = trunc i64 %t1334 to i32
  %t1337 = or i32 %t1335, %t1336
  %t1338 = icmp eq i32 %t1337, 0
  %t1339 = icmp slt i32 %t1337, 0
  %t1340 = icmp eq i1 true, false
  %t1341 = icmp eq i1 true, false
  %t1342 = trunc i32 %t1337 to i8
  %t1343 = call i8 @llvm.ctpop.i8(i8 %t1342)
  %t1344 = and i8 %t1343, 1
  %t1345 = icmp eq i8 %t1344, 0
  %t1346 = load i64, ptr %t2
  %t1347 = and i64 %t1346, -2246
  %t1348 = select i1 %t1338, i64 64, i64 0
  %t1349 = select i1 %t1339, i64 128, i64 0
  %t1350 = select i1 %t1341, i64 2048, i64 0
  %t1351 = select i1 %t1345, i64 4, i64 0
  %t1352 = or i64 %t1348, %t1349
  %t1353 = or i64 %t1352, %t1350
  %t1354 = or i64 %t1353, %t1351
  %t1355 = select i1 %t1340, i64 1, i64 0
  %t1356 = or i64 %t1354, %t1355
  %t1357 = or i64 %t1356, %t1347
  store i64 %t1357, ptr %t2
  %t1358 = zext i32 %t1337 to i64
  %t1359 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1360 = and i64 %t1358, 4294967295
  store i64 %t1360, ptr %t1359
  %t1361 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1362 = load i32, ptr %t1361
  %t1363 = zext i32 %t1362 to i64
  %t1364 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1365 = and i64 %t1363, 4294967295
  store i64 %t1365, ptr %t1364
  %t1366 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1367 = load i32, ptr %t1366
  %t1368 = zext i32 %t1367 to i64
  %t1369 = add i64 0, 4095
  %t1370 = trunc i64 %t1368 to i32
  %t1371 = trunc i64 %t1369 to i32
  %t1372 = and i32 %t1370, %t1371
  %t1373 = icmp eq i32 %t1372, 0
  %t1374 = icmp slt i32 %t1372, 0
  %t1375 = icmp eq i1 true, false
  %t1376 = icmp eq i1 true, false
  %t1377 = trunc i32 %t1372 to i8
  %t1378 = call i8 @llvm.ctpop.i8(i8 %t1377)
  %t1379 = and i8 %t1378, 1
  %t1380 = icmp eq i8 %t1379, 0
  %t1381 = load i64, ptr %t2
  %t1382 = and i64 %t1381, -2246
  %t1383 = select i1 %t1373, i64 64, i64 0
  %t1384 = select i1 %t1374, i64 128, i64 0
  %t1385 = select i1 %t1376, i64 2048, i64 0
  %t1386 = select i1 %t1380, i64 4, i64 0
  %t1387 = or i64 %t1383, %t1384
  %t1388 = or i64 %t1387, %t1385
  %t1389 = or i64 %t1388, %t1386
  %t1390 = select i1 %t1375, i64 1, i64 0
  %t1391 = or i64 %t1389, %t1390
  %t1392 = or i64 %t1391, %t1382
  store i64 %t1392, ptr %t2
  %t1393 = zext i32 %t1372 to i64
  %t1394 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1395 = and i64 %t1393, 4294967295
  store i64 %t1395, ptr %t1394
  %t1396 = add i64 0, 4202510
  %t1397 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1398 = and i64 %t1396, 4294967295
  store i64 %t1398, ptr %t1397
  %t1399 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1400 = load i64, ptr %t1399
  %t1401 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1402 = load i64, ptr %t1401
  %t1403 = sub i64 %t1402, 8
  %t1404 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1403, ptr %t1404
  %t1405 = add i64 0, 8
  %t1406 = call ptr @x64_store_addr(ptr %st, i64 %t1403, i64 %t1405)
  call void @__x64_perm_write(i64 %t1403, i64 %t1405)
  %t1407 = add i64 0, 4199020
  store volatile i64 %t1407, ptr %t1406, align 1
  %t1408 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1407, ptr %t1408
  %t1409 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t1409
  call void @x64_000000000040104b_orec(ptr %st)
  %t1410 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1400, ptr %t1410
  %t1411 = add i64 0, 287454020
  %t1412 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1413 = and i64 %t1411, 4294967295
  store i64 %t1413, ptr %t1412
  %t1414 = add i64 0, 18446744071704110677
  %t1415 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1416 = and i64 %t1414, 4294967295
  store i64 %t1416, ptr %t1415
  %t1417 = add i64 0, 18446744071724322287
  %t1418 = add i64 0, 4206688
  %t1419 = add i64 0, 4
  %t1420 = call ptr @x64_store_addr(ptr %st, i64 %t1418, i64 %t1419)
  call void @__x64_perm_write(i64 %t1418, i64 %t1419)
  %t1421 = trunc i64 %t1417 to i32
  store volatile i32 %t1421, ptr %t1420, align 1
  %t1422 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1423 = load i32, ptr %t1422
  %t1424 = zext i32 %t1423 to i64
  %t1425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1426 = load i32, ptr %t1425
  %t1427 = zext i32 %t1426 to i64
  %t1428 = trunc i64 %t1424 to i32
  %t1429 = trunc i64 %t1427 to i32
  %t1430 = sub i32 %t1428, %t1429
  %t1431 = icmp ult i32 %t1428, %t1429
  %t1432 = icmp eq i32 %t1430, 0
  %t1433 = icmp slt i32 %t1430, 0
  %t1434 = xor i32 %t1428, %t1429
  %t1435 = xor i32 %t1428, %t1430
  %t1436 = and i32 %t1434, %t1435
  %t1437 = icmp slt i32 %t1436, 0
  %t1438 = trunc i32 %t1430 to i8
  %t1439 = call i8 @llvm.ctpop.i8(i8 %t1438)
  %t1440 = and i8 %t1439, 1
  %t1441 = icmp eq i8 %t1440, 0
  %t1442 = load i64, ptr %t2
  %t1443 = and i64 %t1442, -2246
  %t1444 = select i1 %t1432, i64 64, i64 0
  %t1445 = select i1 %t1433, i64 128, i64 0
  %t1446 = select i1 %t1437, i64 2048, i64 0
  %t1447 = select i1 %t1441, i64 4, i64 0
  %t1448 = or i64 %t1444, %t1445
  %t1449 = or i64 %t1448, %t1446
  %t1450 = or i64 %t1449, %t1447
  %t1451 = select i1 %t1431, i64 1, i64 0
  %t1452 = or i64 %t1450, %t1451
  %t1453 = or i64 %t1452, %t1443
  store i64 %t1453, ptr %t2
  fence seq_cst
  %t1454 = load i64, ptr %t2
  %t1455 = and i64 %t1454, 2048
  %t1456 = icmp ne i64 %t1455, 0
  %t1457 = zext i1 %t1456 to i64
  %t1458 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1459 = load i64, ptr %t1458
  %t1460 = and i64 %t1457, 255
  %t1461 = and i64 %t1459, 18446744073709551360
  %t1462 = or i64 %t1460, %t1461
  store i64 %t1462, ptr %t1458
  %t1463 = load i64, ptr %t2
  %t1464 = and i64 %t1463, 1
  %t1465 = icmp ne i64 %t1464, 0
  %t1466 = zext i1 %t1465 to i64
  %t1467 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1468 = load i64, ptr %t1467
  %t1469 = and i64 %t1466, 255
  %t1470 = and i64 %t1468, 18446744073709551360
  %t1471 = or i64 %t1469, %t1470
  store i64 %t1471, ptr %t1467
  %t1472 = load i64, ptr %t2
  %t1473 = and i64 %t1472, 64
  %t1474 = icmp ne i64 %t1473, 0
  %t1475 = zext i1 %t1474 to i64
  %t1476 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1477 = load i64, ptr %t1476
  %t1478 = and i64 %t1475, 255
  %t1479 = and i64 %t1477, 18446744073709551360
  %t1480 = or i64 %t1478, %t1479
  store i64 %t1480, ptr %t1476
  %t1481 = load i64, ptr %t2
  %t1482 = and i64 %t1481, 128
  %t1483 = icmp ne i64 %t1482, 0
  %t1484 = zext i1 %t1483 to i64
  %t1485 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1486 = load i64, ptr %t1485
  %t1487 = and i64 %t1484, 255
  %t1488 = and i64 %t1486, 18446744073709551360
  %t1489 = or i64 %t1487, %t1488
  store i64 %t1489, ptr %t1485
  %t1490 = load i64, ptr %t2
  %t1491 = and i64 %t1490, 4
  %t1492 = icmp ne i64 %t1491, 0
  %t1493 = zext i1 %t1492 to i64
  %t1494 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1495 = load i64, ptr %t1494
  %t1496 = and i64 %t1493, 255
  %t1497 = and i64 %t1495, 18446744073709551360
  %t1498 = or i64 %t1496, %t1497
  store i64 %t1498, ptr %t1494
  %t1499 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1500 = load i64, ptr %t1499
  %t1501 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1500, ptr %t1501
  %t1502 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1503 = load i64, ptr %t1502
  %t1504 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1503, ptr %t1504
  %t1505 = add i64 0, 4206688
  %t1506 = call ptr @x64_addr(i64 %t1505, i64 4)
  call void @__x64_perm_read(i64 %t1505, i64 4)
  %t1507 = load volatile i32, ptr %t1506, align 1
  %t1508 = zext i32 %t1507 to i64
  %t1509 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1510 = and i64 %t1508, 4294967295
  store i64 %t1510, ptr %t1509
  %t1511 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1512 = load i8, ptr %t1511
  %t1513 = zext i8 %t1512 to i64
  %t1514 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1515 = and i64 %t1513, 4294967295
  store i64 %t1515, ptr %t1514
  %t1516 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1517 = load i32, ptr %t1516
  %t1518 = zext i32 %t1517 to i64
  %t1519 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1520 = load i32, ptr %t1519
  %t1521 = zext i32 %t1520 to i64
  %t1522 = trunc i64 %t1518 to i32
  %t1523 = trunc i64 %t1521 to i32
  %t1524 = add i32 %t1522, %t1523
  %t1525 = icmp ult i32 %t1524, %t1522
  %t1526 = icmp eq i32 %t1524, 0
  %t1527 = icmp slt i32 %t1524, 0
  %t1528 = xor i32 %t1522, %t1524
  %t1529 = xor i32 %t1523, %t1524
  %t1530 = and i32 %t1528, %t1529
  %t1531 = icmp slt i32 %t1530, 0
  %t1532 = trunc i32 %t1524 to i8
  %t1533 = call i8 @llvm.ctpop.i8(i8 %t1532)
  %t1534 = and i8 %t1533, 1
  %t1535 = icmp eq i8 %t1534, 0
  %t1536 = load i64, ptr %t2
  %t1537 = and i64 %t1536, -2246
  %t1538 = select i1 %t1526, i64 64, i64 0
  %t1539 = select i1 %t1527, i64 128, i64 0
  %t1540 = select i1 %t1531, i64 2048, i64 0
  %t1541 = select i1 %t1535, i64 4, i64 0
  %t1542 = or i64 %t1538, %t1539
  %t1543 = or i64 %t1542, %t1540
  %t1544 = or i64 %t1543, %t1541
  %t1545 = select i1 %t1525, i64 1, i64 0
  %t1546 = or i64 %t1544, %t1545
  %t1547 = or i64 %t1546, %t1537
  store i64 %t1547, ptr %t2
  %t1548 = zext i32 %t1524 to i64
  %t1549 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1550 = and i64 %t1548, 4294967295
  store i64 %t1550, ptr %t1549
  %t1551 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1552 = load i8, ptr %t1551
  %t1553 = zext i8 %t1552 to i64
  %t1554 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1555 = and i64 %t1553, 4294967295
  store i64 %t1555, ptr %t1554
  %t1556 = add i64 0, 2
  %t1557 = and i64 %t1556, 31
  %t1558 = icmp ne i64 %t1557, 0
  %t1559 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1560 = load i32, ptr %t1559
  %t1561 = zext i32 %t1560 to i64
  %t1562 = trunc i64 %t1561 to i32
  %t1563 = shl i64 %t1561, %t1557
  %t1564 = trunc i64 %t1563 to i32
  %t1565 = lshr i64 %t1563, 32
  %t1566 = and i64 %t1565, 1
  %t1567 = icmp ne i64 %t1566, 0
  %t1568 = icmp slt i32 %t1564, 0
  %t1569 = xor i1 %t1568, %t1567
  %t1570 = icmp eq i64 %t1557, 1
  %t1571 = and i1 %t1570, %t1569
  %t1572 = icmp eq i32 %t1564, 0
  %t1573 = icmp slt i32 %t1564, 0
  %t1574 = trunc i32 %t1564 to i8
  %t1575 = call i8 @llvm.ctpop.i8(i8 %t1574)
  %t1576 = and i8 %t1575, 1
  %t1577 = icmp eq i8 %t1576, 0
  %t1578 = load i64, ptr %t2
  %t1579 = load i64, ptr %t2
  %t1580 = and i64 %t1579, -2246
  %t1581 = select i1 %t1572, i64 64, i64 0
  %t1582 = select i1 %t1573, i64 128, i64 0
  %t1583 = select i1 %t1571, i64 2048, i64 0
  %t1584 = select i1 %t1577, i64 4, i64 0
  %t1585 = or i64 %t1581, %t1582
  %t1586 = or i64 %t1585, %t1583
  %t1587 = or i64 %t1586, %t1584
  %t1588 = select i1 %t1567, i64 1, i64 0
  %t1589 = or i64 %t1587, %t1588
  %t1590 = or i64 %t1589, %t1580
  store i64 %t1590, ptr %t2
  %t1591 = load i64, ptr %t2
  %t1592 = select i1 %t1558, i64 %t1591, i64 %t1578
  store i64 %t1592, ptr %t2
  %t1593 = zext i32 %t1564 to i64
  %t1594 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1595 = and i64 %t1593, 4294967295
  store i64 %t1595, ptr %t1594
  %t1596 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1597 = load i32, ptr %t1596
  %t1598 = zext i32 %t1597 to i64
  %t1599 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1600 = load i32, ptr %t1599
  %t1601 = zext i32 %t1600 to i64
  %t1602 = trunc i64 %t1598 to i32
  %t1603 = trunc i64 %t1601 to i32
  %t1604 = or i32 %t1602, %t1603
  %t1605 = icmp eq i32 %t1604, 0
  %t1606 = icmp slt i32 %t1604, 0
  %t1607 = icmp eq i1 true, false
  %t1608 = icmp eq i1 true, false
  %t1609 = trunc i32 %t1604 to i8
  %t1610 = call i8 @llvm.ctpop.i8(i8 %t1609)
  %t1611 = and i8 %t1610, 1
  %t1612 = icmp eq i8 %t1611, 0
  %t1613 = load i64, ptr %t2
  %t1614 = and i64 %t1613, -2246
  %t1615 = select i1 %t1605, i64 64, i64 0
  %t1616 = select i1 %t1606, i64 128, i64 0
  %t1617 = select i1 %t1608, i64 2048, i64 0
  %t1618 = select i1 %t1612, i64 4, i64 0
  %t1619 = or i64 %t1615, %t1616
  %t1620 = or i64 %t1619, %t1617
  %t1621 = or i64 %t1620, %t1618
  %t1622 = select i1 %t1607, i64 1, i64 0
  %t1623 = or i64 %t1621, %t1622
  %t1624 = or i64 %t1623, %t1614
  store i64 %t1624, ptr %t2
  %t1625 = zext i32 %t1604 to i64
  %t1626 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1627 = and i64 %t1625, 4294967295
  store i64 %t1627, ptr %t1626
  %t1628 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1629 = load i8, ptr %t1628
  %t1630 = zext i8 %t1629 to i64
  %t1631 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1632 = and i64 %t1630, 4294967295
  store i64 %t1632, ptr %t1631
  %t1633 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1634 = load i32, ptr %t1633
  %t1635 = zext i32 %t1634 to i64
  %t1636 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1637 = load i32, ptr %t1636
  %t1638 = zext i32 %t1637 to i64
  %t1639 = trunc i64 %t1635 to i32
  %t1640 = trunc i64 %t1638 to i32
  %t1641 = or i32 %t1639, %t1640
  %t1642 = icmp eq i32 %t1641, 0
  %t1643 = icmp slt i32 %t1641, 0
  %t1644 = icmp eq i1 true, false
  %t1645 = icmp eq i1 true, false
  %t1646 = trunc i32 %t1641 to i8
  %t1647 = call i8 @llvm.ctpop.i8(i8 %t1646)
  %t1648 = and i8 %t1647, 1
  %t1649 = icmp eq i8 %t1648, 0
  %t1650 = load i64, ptr %t2
  %t1651 = and i64 %t1650, -2246
  %t1652 = select i1 %t1642, i64 64, i64 0
  %t1653 = select i1 %t1643, i64 128, i64 0
  %t1654 = select i1 %t1645, i64 2048, i64 0
  %t1655 = select i1 %t1649, i64 4, i64 0
  %t1656 = or i64 %t1652, %t1653
  %t1657 = or i64 %t1656, %t1654
  %t1658 = or i64 %t1657, %t1655
  %t1659 = select i1 %t1644, i64 1, i64 0
  %t1660 = or i64 %t1658, %t1659
  %t1661 = or i64 %t1660, %t1651
  store i64 %t1661, ptr %t2
  %t1662 = zext i32 %t1641 to i64
  %t1663 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1664 = and i64 %t1662, 4294967295
  store i64 %t1664, ptr %t1663
  %t1665 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1666 = load i8, ptr %t1665
  %t1667 = zext i8 %t1666 to i64
  %t1668 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1669 = and i64 %t1667, 4294967295
  store i64 %t1669, ptr %t1668
  %t1670 = add i64 0, 3
  %t1671 = and i64 %t1670, 31
  %t1672 = icmp ne i64 %t1671, 0
  %t1673 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1674 = load i32, ptr %t1673
  %t1675 = zext i32 %t1674 to i64
  %t1676 = trunc i64 %t1675 to i32
  %t1677 = shl i64 %t1675, %t1671
  %t1678 = trunc i64 %t1677 to i32
  %t1679 = lshr i64 %t1677, 32
  %t1680 = and i64 %t1679, 1
  %t1681 = icmp ne i64 %t1680, 0
  %t1682 = icmp slt i32 %t1678, 0
  %t1683 = xor i1 %t1682, %t1681
  %t1684 = icmp eq i64 %t1671, 1
  %t1685 = and i1 %t1684, %t1683
  %t1686 = icmp eq i32 %t1678, 0
  %t1687 = icmp slt i32 %t1678, 0
  %t1688 = trunc i32 %t1678 to i8
  %t1689 = call i8 @llvm.ctpop.i8(i8 %t1688)
  %t1690 = and i8 %t1689, 1
  %t1691 = icmp eq i8 %t1690, 0
  %t1692 = load i64, ptr %t2
  %t1693 = load i64, ptr %t2
  %t1694 = and i64 %t1693, -2246
  %t1695 = select i1 %t1686, i64 64, i64 0
  %t1696 = select i1 %t1687, i64 128, i64 0
  %t1697 = select i1 %t1685, i64 2048, i64 0
  %t1698 = select i1 %t1691, i64 4, i64 0
  %t1699 = or i64 %t1695, %t1696
  %t1700 = or i64 %t1699, %t1697
  %t1701 = or i64 %t1700, %t1698
  %t1702 = select i1 %t1681, i64 1, i64 0
  %t1703 = or i64 %t1701, %t1702
  %t1704 = or i64 %t1703, %t1694
  store i64 %t1704, ptr %t2
  %t1705 = load i64, ptr %t2
  %t1706 = select i1 %t1672, i64 %t1705, i64 %t1692
  store i64 %t1706, ptr %t2
  %t1707 = zext i32 %t1678 to i64
  %t1708 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1709 = and i64 %t1707, 4294967295
  store i64 %t1709, ptr %t1708
  %t1710 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1711 = load i32, ptr %t1710
  %t1712 = zext i32 %t1711 to i64
  %t1713 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1714 = load i32, ptr %t1713
  %t1715 = zext i32 %t1714 to i64
  %t1716 = trunc i64 %t1712 to i32
  %t1717 = trunc i64 %t1715 to i32
  %t1718 = or i32 %t1716, %t1717
  %t1719 = icmp eq i32 %t1718, 0
  %t1720 = icmp slt i32 %t1718, 0
  %t1721 = icmp eq i1 true, false
  %t1722 = icmp eq i1 true, false
  %t1723 = trunc i32 %t1718 to i8
  %t1724 = call i8 @llvm.ctpop.i8(i8 %t1723)
  %t1725 = and i8 %t1724, 1
  %t1726 = icmp eq i8 %t1725, 0
  %t1727 = load i64, ptr %t2
  %t1728 = and i64 %t1727, -2246
  %t1729 = select i1 %t1719, i64 64, i64 0
  %t1730 = select i1 %t1720, i64 128, i64 0
  %t1731 = select i1 %t1722, i64 2048, i64 0
  %t1732 = select i1 %t1726, i64 4, i64 0
  %t1733 = or i64 %t1729, %t1730
  %t1734 = or i64 %t1733, %t1731
  %t1735 = or i64 %t1734, %t1732
  %t1736 = select i1 %t1721, i64 1, i64 0
  %t1737 = or i64 %t1735, %t1736
  %t1738 = or i64 %t1737, %t1728
  store i64 %t1738, ptr %t2
  %t1739 = zext i32 %t1718 to i64
  %t1740 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1741 = and i64 %t1739, 4294967295
  store i64 %t1741, ptr %t1740
  %t1742 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1743 = load i8, ptr %t1742
  %t1744 = zext i8 %t1743 to i64
  %t1745 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1746 = and i64 %t1744, 4294967295
  store i64 %t1746, ptr %t1745
  %t1747 = add i64 0, 4
  %t1748 = and i64 %t1747, 31
  %t1749 = icmp ne i64 %t1748, 0
  %t1750 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1751 = load i32, ptr %t1750
  %t1752 = zext i32 %t1751 to i64
  %t1753 = trunc i64 %t1752 to i32
  %t1754 = shl i64 %t1752, %t1748
  %t1755 = trunc i64 %t1754 to i32
  %t1756 = lshr i64 %t1754, 32
  %t1757 = and i64 %t1756, 1
  %t1758 = icmp ne i64 %t1757, 0
  %t1759 = icmp slt i32 %t1755, 0
  %t1760 = xor i1 %t1759, %t1758
  %t1761 = icmp eq i64 %t1748, 1
  %t1762 = and i1 %t1761, %t1760
  %t1763 = icmp eq i32 %t1755, 0
  %t1764 = icmp slt i32 %t1755, 0
  %t1765 = trunc i32 %t1755 to i8
  %t1766 = call i8 @llvm.ctpop.i8(i8 %t1765)
  %t1767 = and i8 %t1766, 1
  %t1768 = icmp eq i8 %t1767, 0
  %t1769 = load i64, ptr %t2
  %t1770 = load i64, ptr %t2
  %t1771 = and i64 %t1770, -2246
  %t1772 = select i1 %t1763, i64 64, i64 0
  %t1773 = select i1 %t1764, i64 128, i64 0
  %t1774 = select i1 %t1762, i64 2048, i64 0
  %t1775 = select i1 %t1768, i64 4, i64 0
  %t1776 = or i64 %t1772, %t1773
  %t1777 = or i64 %t1776, %t1774
  %t1778 = or i64 %t1777, %t1775
  %t1779 = select i1 %t1758, i64 1, i64 0
  %t1780 = or i64 %t1778, %t1779
  %t1781 = or i64 %t1780, %t1771
  store i64 %t1781, ptr %t2
  %t1782 = load i64, ptr %t2
  %t1783 = select i1 %t1749, i64 %t1782, i64 %t1769
  store i64 %t1783, ptr %t2
  %t1784 = zext i32 %t1755 to i64
  %t1785 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1786 = and i64 %t1784, 4294967295
  store i64 %t1786, ptr %t1785
  %t1787 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1788 = load i32, ptr %t1787
  %t1789 = zext i32 %t1788 to i64
  %t1790 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1791 = load i32, ptr %t1790
  %t1792 = zext i32 %t1791 to i64
  %t1793 = trunc i64 %t1789 to i32
  %t1794 = trunc i64 %t1792 to i32
  %t1795 = or i32 %t1793, %t1794
  %t1796 = icmp eq i32 %t1795, 0
  %t1797 = icmp slt i32 %t1795, 0
  %t1798 = icmp eq i1 true, false
  %t1799 = icmp eq i1 true, false
  %t1800 = trunc i32 %t1795 to i8
  %t1801 = call i8 @llvm.ctpop.i8(i8 %t1800)
  %t1802 = and i8 %t1801, 1
  %t1803 = icmp eq i8 %t1802, 0
  %t1804 = load i64, ptr %t2
  %t1805 = and i64 %t1804, -2246
  %t1806 = select i1 %t1796, i64 64, i64 0
  %t1807 = select i1 %t1797, i64 128, i64 0
  %t1808 = select i1 %t1799, i64 2048, i64 0
  %t1809 = select i1 %t1803, i64 4, i64 0
  %t1810 = or i64 %t1806, %t1807
  %t1811 = or i64 %t1810, %t1808
  %t1812 = or i64 %t1811, %t1809
  %t1813 = select i1 %t1798, i64 1, i64 0
  %t1814 = or i64 %t1812, %t1813
  %t1815 = or i64 %t1814, %t1805
  store i64 %t1815, ptr %t2
  %t1816 = zext i32 %t1795 to i64
  %t1817 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1818 = and i64 %t1816, 4294967295
  store i64 %t1818, ptr %t1817
  %t1819 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1820 = load i32, ptr %t1819
  %t1821 = zext i32 %t1820 to i64
  %t1822 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1823 = and i64 %t1821, 4294967295
  store i64 %t1823, ptr %t1822
  %t1824 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1825 = load i32, ptr %t1824
  %t1826 = zext i32 %t1825 to i64
  %t1827 = add i64 0, 4095
  %t1828 = trunc i64 %t1826 to i32
  %t1829 = trunc i64 %t1827 to i32
  %t1830 = and i32 %t1828, %t1829
  %t1831 = icmp eq i32 %t1830, 0
  %t1832 = icmp slt i32 %t1830, 0
  %t1833 = icmp eq i1 true, false
  %t1834 = icmp eq i1 true, false
  %t1835 = trunc i32 %t1830 to i8
  %t1836 = call i8 @llvm.ctpop.i8(i8 %t1835)
  %t1837 = and i8 %t1836, 1
  %t1838 = icmp eq i8 %t1837, 0
  %t1839 = load i64, ptr %t2
  %t1840 = and i64 %t1839, -2246
  %t1841 = select i1 %t1831, i64 64, i64 0
  %t1842 = select i1 %t1832, i64 128, i64 0
  %t1843 = select i1 %t1834, i64 2048, i64 0
  %t1844 = select i1 %t1838, i64 4, i64 0
  %t1845 = or i64 %t1841, %t1842
  %t1846 = or i64 %t1845, %t1843
  %t1847 = or i64 %t1846, %t1844
  %t1848 = select i1 %t1833, i64 1, i64 0
  %t1849 = or i64 %t1847, %t1848
  %t1850 = or i64 %t1849, %t1840
  store i64 %t1850, ptr %t2
  %t1851 = zext i32 %t1830 to i64
  %t1852 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1853 = and i64 %t1851, 4294967295
  store i64 %t1853, ptr %t1852
  %t1854 = add i64 0, 4202517
  %t1855 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1856 = and i64 %t1854, 4294967295
  store i64 %t1856, ptr %t1855
  %t1857 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t1858 = load i64, ptr %t1857
  %t1859 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t1860 = load i64, ptr %t1859
  %t1861 = sub i64 %t1860, 8
  %t1862 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t1861, ptr %t1862
  %t1863 = add i64 0, 8
  %t1864 = call ptr @x64_store_addr(ptr %st, i64 %t1861, i64 %t1863)
  call void @__x64_perm_write(i64 %t1861, i64 %t1863)
  %t1865 = add i64 0, 4199143
  store volatile i64 %t1865, ptr %t1864, align 1
  %t1866 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1865, ptr %t1866
  %t1867 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t1867
  call void @x64_000000000040104b_orec(ptr %st)
  %t1868 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t1858, ptr %t1868
  %t1869 = add i64 0, 287454020
  %t1870 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1871 = and i64 %t1869, 4294967295
  store i64 %t1871, ptr %t1870
  %t1872 = add i64 0, 18446744071704110677
  %t1873 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1874 = and i64 %t1872, 4294967295
  store i64 %t1874, ptr %t1873
  %t1875 = add i64 0, 18446744071724322287
  %t1876 = add i64 0, 4206688
  %t1877 = add i64 0, 4
  %t1878 = call ptr @x64_store_addr(ptr %st, i64 %t1876, i64 %t1877)
  call void @__x64_perm_write(i64 %t1876, i64 %t1877)
  %t1879 = trunc i64 %t1875 to i32
  store volatile i32 %t1879, ptr %t1878, align 1
  %t1880 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1881 = load i32, ptr %t1880
  %t1882 = zext i32 %t1881 to i64
  %t1883 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1884 = load i32, ptr %t1883
  %t1885 = zext i32 %t1884 to i64
  %t1886 = trunc i64 %t1882 to i32
  %t1887 = trunc i64 %t1885 to i32
  %t1888 = sub i32 %t1886, %t1887
  %t1889 = icmp ult i32 %t1886, %t1887
  %t1890 = icmp eq i32 %t1888, 0
  %t1891 = icmp slt i32 %t1888, 0
  %t1892 = xor i32 %t1886, %t1887
  %t1893 = xor i32 %t1886, %t1888
  %t1894 = and i32 %t1892, %t1893
  %t1895 = icmp slt i32 %t1894, 0
  %t1896 = trunc i32 %t1888 to i8
  %t1897 = call i8 @llvm.ctpop.i8(i8 %t1896)
  %t1898 = and i8 %t1897, 1
  %t1899 = icmp eq i8 %t1898, 0
  %t1900 = load i64, ptr %t2
  %t1901 = and i64 %t1900, -2246
  %t1902 = select i1 %t1890, i64 64, i64 0
  %t1903 = select i1 %t1891, i64 128, i64 0
  %t1904 = select i1 %t1895, i64 2048, i64 0
  %t1905 = select i1 %t1899, i64 4, i64 0
  %t1906 = or i64 %t1902, %t1903
  %t1907 = or i64 %t1906, %t1904
  %t1908 = or i64 %t1907, %t1905
  %t1909 = select i1 %t1889, i64 1, i64 0
  %t1910 = or i64 %t1908, %t1909
  %t1911 = or i64 %t1910, %t1901
  store i64 %t1911, ptr %t2
  fence seq_cst
  %t1912 = load i64, ptr %t2
  %t1913 = and i64 %t1912, 2048
  %t1914 = icmp ne i64 %t1913, 0
  %t1915 = zext i1 %t1914 to i64
  %t1916 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t1917 = load i64, ptr %t1916
  %t1918 = and i64 %t1915, 255
  %t1919 = and i64 %t1917, 18446744073709551360
  %t1920 = or i64 %t1918, %t1919
  store i64 %t1920, ptr %t1916
  %t1921 = load i64, ptr %t2
  %t1922 = and i64 %t1921, 1
  %t1923 = icmp ne i64 %t1922, 0
  %t1924 = zext i1 %t1923 to i64
  %t1925 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1926 = load i64, ptr %t1925
  %t1927 = and i64 %t1924, 255
  %t1928 = and i64 %t1926, 18446744073709551360
  %t1929 = or i64 %t1927, %t1928
  store i64 %t1929, ptr %t1925
  %t1930 = load i64, ptr %t2
  %t1931 = and i64 %t1930, 64
  %t1932 = icmp ne i64 %t1931, 0
  %t1933 = zext i1 %t1932 to i64
  %t1934 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t1935 = load i64, ptr %t1934
  %t1936 = and i64 %t1933, 255
  %t1937 = and i64 %t1935, 18446744073709551360
  %t1938 = or i64 %t1936, %t1937
  store i64 %t1938, ptr %t1934
  %t1939 = load i64, ptr %t2
  %t1940 = and i64 %t1939, 128
  %t1941 = icmp ne i64 %t1940, 0
  %t1942 = zext i1 %t1941 to i64
  %t1943 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t1944 = load i64, ptr %t1943
  %t1945 = and i64 %t1942, 255
  %t1946 = and i64 %t1944, 18446744073709551360
  %t1947 = or i64 %t1945, %t1946
  store i64 %t1947, ptr %t1943
  %t1948 = load i64, ptr %t2
  %t1949 = and i64 %t1948, 4
  %t1950 = icmp ne i64 %t1949, 0
  %t1951 = zext i1 %t1950 to i64
  %t1952 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t1953 = load i64, ptr %t1952
  %t1954 = and i64 %t1951, 255
  %t1955 = and i64 %t1953, 18446744073709551360
  %t1956 = or i64 %t1954, %t1955
  store i64 %t1956, ptr %t1952
  %t1957 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t1958 = load i64, ptr %t1957
  %t1959 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t1958, ptr %t1959
  %t1960 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t1961 = load i64, ptr %t1960
  %t1962 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t1961, ptr %t1962
  %t1963 = add i64 0, 4206688
  %t1964 = call ptr @x64_addr(i64 %t1963, i64 4)
  call void @__x64_perm_read(i64 %t1963, i64 4)
  %t1965 = load volatile i32, ptr %t1964, align 1
  %t1966 = zext i32 %t1965 to i64
  %t1967 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t1968 = and i64 %t1966, 4294967295
  store i64 %t1968, ptr %t1967
  %t1969 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t1970 = load i8, ptr %t1969
  %t1971 = zext i8 %t1970 to i64
  %t1972 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1973 = and i64 %t1971, 4294967295
  store i64 %t1973, ptr %t1972
  %t1974 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1975 = load i32, ptr %t1974
  %t1976 = zext i32 %t1975 to i64
  %t1977 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t1978 = load i32, ptr %t1977
  %t1979 = zext i32 %t1978 to i64
  %t1980 = trunc i64 %t1976 to i32
  %t1981 = trunc i64 %t1979 to i32
  %t1982 = add i32 %t1980, %t1981
  %t1983 = icmp ult i32 %t1982, %t1980
  %t1984 = icmp eq i32 %t1982, 0
  %t1985 = icmp slt i32 %t1982, 0
  %t1986 = xor i32 %t1980, %t1982
  %t1987 = xor i32 %t1981, %t1982
  %t1988 = and i32 %t1986, %t1987
  %t1989 = icmp slt i32 %t1988, 0
  %t1990 = trunc i32 %t1982 to i8
  %t1991 = call i8 @llvm.ctpop.i8(i8 %t1990)
  %t1992 = and i8 %t1991, 1
  %t1993 = icmp eq i8 %t1992, 0
  %t1994 = load i64, ptr %t2
  %t1995 = and i64 %t1994, -2246
  %t1996 = select i1 %t1984, i64 64, i64 0
  %t1997 = select i1 %t1985, i64 128, i64 0
  %t1998 = select i1 %t1989, i64 2048, i64 0
  %t1999 = select i1 %t1993, i64 4, i64 0
  %t2000 = or i64 %t1996, %t1997
  %t2001 = or i64 %t2000, %t1998
  %t2002 = or i64 %t2001, %t1999
  %t2003 = select i1 %t1983, i64 1, i64 0
  %t2004 = or i64 %t2002, %t2003
  %t2005 = or i64 %t2004, %t1995
  store i64 %t2005, ptr %t2
  %t2006 = zext i32 %t1982 to i64
  %t2007 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2008 = and i64 %t2006, 4294967295
  store i64 %t2008, ptr %t2007
  %t2009 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2010 = load i8, ptr %t2009
  %t2011 = zext i8 %t2010 to i64
  %t2012 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2013 = and i64 %t2011, 4294967295
  store i64 %t2013, ptr %t2012
  %t2014 = add i64 0, 2
  %t2015 = and i64 %t2014, 31
  %t2016 = icmp ne i64 %t2015, 0
  %t2017 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2018 = load i32, ptr %t2017
  %t2019 = zext i32 %t2018 to i64
  %t2020 = trunc i64 %t2019 to i32
  %t2021 = shl i64 %t2019, %t2015
  %t2022 = trunc i64 %t2021 to i32
  %t2023 = lshr i64 %t2021, 32
  %t2024 = and i64 %t2023, 1
  %t2025 = icmp ne i64 %t2024, 0
  %t2026 = icmp slt i32 %t2022, 0
  %t2027 = xor i1 %t2026, %t2025
  %t2028 = icmp eq i64 %t2015, 1
  %t2029 = and i1 %t2028, %t2027
  %t2030 = icmp eq i32 %t2022, 0
  %t2031 = icmp slt i32 %t2022, 0
  %t2032 = trunc i32 %t2022 to i8
  %t2033 = call i8 @llvm.ctpop.i8(i8 %t2032)
  %t2034 = and i8 %t2033, 1
  %t2035 = icmp eq i8 %t2034, 0
  %t2036 = load i64, ptr %t2
  %t2037 = load i64, ptr %t2
  %t2038 = and i64 %t2037, -2246
  %t2039 = select i1 %t2030, i64 64, i64 0
  %t2040 = select i1 %t2031, i64 128, i64 0
  %t2041 = select i1 %t2029, i64 2048, i64 0
  %t2042 = select i1 %t2035, i64 4, i64 0
  %t2043 = or i64 %t2039, %t2040
  %t2044 = or i64 %t2043, %t2041
  %t2045 = or i64 %t2044, %t2042
  %t2046 = select i1 %t2025, i64 1, i64 0
  %t2047 = or i64 %t2045, %t2046
  %t2048 = or i64 %t2047, %t2038
  store i64 %t2048, ptr %t2
  %t2049 = load i64, ptr %t2
  %t2050 = select i1 %t2016, i64 %t2049, i64 %t2036
  store i64 %t2050, ptr %t2
  %t2051 = zext i32 %t2022 to i64
  %t2052 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2053 = and i64 %t2051, 4294967295
  store i64 %t2053, ptr %t2052
  %t2054 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2055 = load i32, ptr %t2054
  %t2056 = zext i32 %t2055 to i64
  %t2057 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2058 = load i32, ptr %t2057
  %t2059 = zext i32 %t2058 to i64
  %t2060 = trunc i64 %t2056 to i32
  %t2061 = trunc i64 %t2059 to i32
  %t2062 = or i32 %t2060, %t2061
  %t2063 = icmp eq i32 %t2062, 0
  %t2064 = icmp slt i32 %t2062, 0
  %t2065 = icmp eq i1 true, false
  %t2066 = icmp eq i1 true, false
  %t2067 = trunc i32 %t2062 to i8
  %t2068 = call i8 @llvm.ctpop.i8(i8 %t2067)
  %t2069 = and i8 %t2068, 1
  %t2070 = icmp eq i8 %t2069, 0
  %t2071 = load i64, ptr %t2
  %t2072 = and i64 %t2071, -2246
  %t2073 = select i1 %t2063, i64 64, i64 0
  %t2074 = select i1 %t2064, i64 128, i64 0
  %t2075 = select i1 %t2066, i64 2048, i64 0
  %t2076 = select i1 %t2070, i64 4, i64 0
  %t2077 = or i64 %t2073, %t2074
  %t2078 = or i64 %t2077, %t2075
  %t2079 = or i64 %t2078, %t2076
  %t2080 = select i1 %t2065, i64 1, i64 0
  %t2081 = or i64 %t2079, %t2080
  %t2082 = or i64 %t2081, %t2072
  store i64 %t2082, ptr %t2
  %t2083 = zext i32 %t2062 to i64
  %t2084 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2085 = and i64 %t2083, 4294967295
  store i64 %t2085, ptr %t2084
  %t2086 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2087 = load i8, ptr %t2086
  %t2088 = zext i8 %t2087 to i64
  %t2089 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2090 = and i64 %t2088, 4294967295
  store i64 %t2090, ptr %t2089
  %t2091 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2092 = load i32, ptr %t2091
  %t2093 = zext i32 %t2092 to i64
  %t2094 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2095 = load i32, ptr %t2094
  %t2096 = zext i32 %t2095 to i64
  %t2097 = trunc i64 %t2093 to i32
  %t2098 = trunc i64 %t2096 to i32
  %t2099 = or i32 %t2097, %t2098
  %t2100 = icmp eq i32 %t2099, 0
  %t2101 = icmp slt i32 %t2099, 0
  %t2102 = icmp eq i1 true, false
  %t2103 = icmp eq i1 true, false
  %t2104 = trunc i32 %t2099 to i8
  %t2105 = call i8 @llvm.ctpop.i8(i8 %t2104)
  %t2106 = and i8 %t2105, 1
  %t2107 = icmp eq i8 %t2106, 0
  %t2108 = load i64, ptr %t2
  %t2109 = and i64 %t2108, -2246
  %t2110 = select i1 %t2100, i64 64, i64 0
  %t2111 = select i1 %t2101, i64 128, i64 0
  %t2112 = select i1 %t2103, i64 2048, i64 0
  %t2113 = select i1 %t2107, i64 4, i64 0
  %t2114 = or i64 %t2110, %t2111
  %t2115 = or i64 %t2114, %t2112
  %t2116 = or i64 %t2115, %t2113
  %t2117 = select i1 %t2102, i64 1, i64 0
  %t2118 = or i64 %t2116, %t2117
  %t2119 = or i64 %t2118, %t2109
  store i64 %t2119, ptr %t2
  %t2120 = zext i32 %t2099 to i64
  %t2121 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2122 = and i64 %t2120, 4294967295
  store i64 %t2122, ptr %t2121
  %t2123 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2124 = load i8, ptr %t2123
  %t2125 = zext i8 %t2124 to i64
  %t2126 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2127 = and i64 %t2125, 4294967295
  store i64 %t2127, ptr %t2126
  %t2128 = add i64 0, 3
  %t2129 = and i64 %t2128, 31
  %t2130 = icmp ne i64 %t2129, 0
  %t2131 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2132 = load i32, ptr %t2131
  %t2133 = zext i32 %t2132 to i64
  %t2134 = trunc i64 %t2133 to i32
  %t2135 = shl i64 %t2133, %t2129
  %t2136 = trunc i64 %t2135 to i32
  %t2137 = lshr i64 %t2135, 32
  %t2138 = and i64 %t2137, 1
  %t2139 = icmp ne i64 %t2138, 0
  %t2140 = icmp slt i32 %t2136, 0
  %t2141 = xor i1 %t2140, %t2139
  %t2142 = icmp eq i64 %t2129, 1
  %t2143 = and i1 %t2142, %t2141
  %t2144 = icmp eq i32 %t2136, 0
  %t2145 = icmp slt i32 %t2136, 0
  %t2146 = trunc i32 %t2136 to i8
  %t2147 = call i8 @llvm.ctpop.i8(i8 %t2146)
  %t2148 = and i8 %t2147, 1
  %t2149 = icmp eq i8 %t2148, 0
  %t2150 = load i64, ptr %t2
  %t2151 = load i64, ptr %t2
  %t2152 = and i64 %t2151, -2246
  %t2153 = select i1 %t2144, i64 64, i64 0
  %t2154 = select i1 %t2145, i64 128, i64 0
  %t2155 = select i1 %t2143, i64 2048, i64 0
  %t2156 = select i1 %t2149, i64 4, i64 0
  %t2157 = or i64 %t2153, %t2154
  %t2158 = or i64 %t2157, %t2155
  %t2159 = or i64 %t2158, %t2156
  %t2160 = select i1 %t2139, i64 1, i64 0
  %t2161 = or i64 %t2159, %t2160
  %t2162 = or i64 %t2161, %t2152
  store i64 %t2162, ptr %t2
  %t2163 = load i64, ptr %t2
  %t2164 = select i1 %t2130, i64 %t2163, i64 %t2150
  store i64 %t2164, ptr %t2
  %t2165 = zext i32 %t2136 to i64
  %t2166 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2167 = and i64 %t2165, 4294967295
  store i64 %t2167, ptr %t2166
  %t2168 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2169 = load i32, ptr %t2168
  %t2170 = zext i32 %t2169 to i64
  %t2171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2172 = load i32, ptr %t2171
  %t2173 = zext i32 %t2172 to i64
  %t2174 = trunc i64 %t2170 to i32
  %t2175 = trunc i64 %t2173 to i32
  %t2176 = or i32 %t2174, %t2175
  %t2177 = icmp eq i32 %t2176, 0
  %t2178 = icmp slt i32 %t2176, 0
  %t2179 = icmp eq i1 true, false
  %t2180 = icmp eq i1 true, false
  %t2181 = trunc i32 %t2176 to i8
  %t2182 = call i8 @llvm.ctpop.i8(i8 %t2181)
  %t2183 = and i8 %t2182, 1
  %t2184 = icmp eq i8 %t2183, 0
  %t2185 = load i64, ptr %t2
  %t2186 = and i64 %t2185, -2246
  %t2187 = select i1 %t2177, i64 64, i64 0
  %t2188 = select i1 %t2178, i64 128, i64 0
  %t2189 = select i1 %t2180, i64 2048, i64 0
  %t2190 = select i1 %t2184, i64 4, i64 0
  %t2191 = or i64 %t2187, %t2188
  %t2192 = or i64 %t2191, %t2189
  %t2193 = or i64 %t2192, %t2190
  %t2194 = select i1 %t2179, i64 1, i64 0
  %t2195 = or i64 %t2193, %t2194
  %t2196 = or i64 %t2195, %t2186
  store i64 %t2196, ptr %t2
  %t2197 = zext i32 %t2176 to i64
  %t2198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2199 = and i64 %t2197, 4294967295
  store i64 %t2199, ptr %t2198
  %t2200 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2201 = load i8, ptr %t2200
  %t2202 = zext i8 %t2201 to i64
  %t2203 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2204 = and i64 %t2202, 4294967295
  store i64 %t2204, ptr %t2203
  %t2205 = add i64 0, 4
  %t2206 = and i64 %t2205, 31
  %t2207 = icmp ne i64 %t2206, 0
  %t2208 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2209 = load i32, ptr %t2208
  %t2210 = zext i32 %t2209 to i64
  %t2211 = trunc i64 %t2210 to i32
  %t2212 = shl i64 %t2210, %t2206
  %t2213 = trunc i64 %t2212 to i32
  %t2214 = lshr i64 %t2212, 32
  %t2215 = and i64 %t2214, 1
  %t2216 = icmp ne i64 %t2215, 0
  %t2217 = icmp slt i32 %t2213, 0
  %t2218 = xor i1 %t2217, %t2216
  %t2219 = icmp eq i64 %t2206, 1
  %t2220 = and i1 %t2219, %t2218
  %t2221 = icmp eq i32 %t2213, 0
  %t2222 = icmp slt i32 %t2213, 0
  %t2223 = trunc i32 %t2213 to i8
  %t2224 = call i8 @llvm.ctpop.i8(i8 %t2223)
  %t2225 = and i8 %t2224, 1
  %t2226 = icmp eq i8 %t2225, 0
  %t2227 = load i64, ptr %t2
  %t2228 = load i64, ptr %t2
  %t2229 = and i64 %t2228, -2246
  %t2230 = select i1 %t2221, i64 64, i64 0
  %t2231 = select i1 %t2222, i64 128, i64 0
  %t2232 = select i1 %t2220, i64 2048, i64 0
  %t2233 = select i1 %t2226, i64 4, i64 0
  %t2234 = or i64 %t2230, %t2231
  %t2235 = or i64 %t2234, %t2232
  %t2236 = or i64 %t2235, %t2233
  %t2237 = select i1 %t2216, i64 1, i64 0
  %t2238 = or i64 %t2236, %t2237
  %t2239 = or i64 %t2238, %t2229
  store i64 %t2239, ptr %t2
  %t2240 = load i64, ptr %t2
  %t2241 = select i1 %t2207, i64 %t2240, i64 %t2227
  store i64 %t2241, ptr %t2
  %t2242 = zext i32 %t2213 to i64
  %t2243 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2244 = and i64 %t2242, 4294967295
  store i64 %t2244, ptr %t2243
  %t2245 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2246 = load i32, ptr %t2245
  %t2247 = zext i32 %t2246 to i64
  %t2248 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2249 = load i32, ptr %t2248
  %t2250 = zext i32 %t2249 to i64
  %t2251 = trunc i64 %t2247 to i32
  %t2252 = trunc i64 %t2250 to i32
  %t2253 = or i32 %t2251, %t2252
  %t2254 = icmp eq i32 %t2253, 0
  %t2255 = icmp slt i32 %t2253, 0
  %t2256 = icmp eq i1 true, false
  %t2257 = icmp eq i1 true, false
  %t2258 = trunc i32 %t2253 to i8
  %t2259 = call i8 @llvm.ctpop.i8(i8 %t2258)
  %t2260 = and i8 %t2259, 1
  %t2261 = icmp eq i8 %t2260, 0
  %t2262 = load i64, ptr %t2
  %t2263 = and i64 %t2262, -2246
  %t2264 = select i1 %t2254, i64 64, i64 0
  %t2265 = select i1 %t2255, i64 128, i64 0
  %t2266 = select i1 %t2257, i64 2048, i64 0
  %t2267 = select i1 %t2261, i64 4, i64 0
  %t2268 = or i64 %t2264, %t2265
  %t2269 = or i64 %t2268, %t2266
  %t2270 = or i64 %t2269, %t2267
  %t2271 = select i1 %t2256, i64 1, i64 0
  %t2272 = or i64 %t2270, %t2271
  %t2273 = or i64 %t2272, %t2263
  store i64 %t2273, ptr %t2
  %t2274 = zext i32 %t2253 to i64
  %t2275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2276 = and i64 %t2274, 4294967295
  store i64 %t2276, ptr %t2275
  %t2277 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2278 = load i32, ptr %t2277
  %t2279 = zext i32 %t2278 to i64
  %t2280 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2281 = and i64 %t2279, 4294967295
  store i64 %t2281, ptr %t2280
  %t2282 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2283 = load i32, ptr %t2282
  %t2284 = zext i32 %t2283 to i64
  %t2285 = add i64 0, 4095
  %t2286 = trunc i64 %t2284 to i32
  %t2287 = trunc i64 %t2285 to i32
  %t2288 = and i32 %t2286, %t2287
  %t2289 = icmp eq i32 %t2288, 0
  %t2290 = icmp slt i32 %t2288, 0
  %t2291 = icmp eq i1 true, false
  %t2292 = icmp eq i1 true, false
  %t2293 = trunc i32 %t2288 to i8
  %t2294 = call i8 @llvm.ctpop.i8(i8 %t2293)
  %t2295 = and i8 %t2294, 1
  %t2296 = icmp eq i8 %t2295, 0
  %t2297 = load i64, ptr %t2
  %t2298 = and i64 %t2297, -2246
  %t2299 = select i1 %t2289, i64 64, i64 0
  %t2300 = select i1 %t2290, i64 128, i64 0
  %t2301 = select i1 %t2292, i64 2048, i64 0
  %t2302 = select i1 %t2296, i64 4, i64 0
  %t2303 = or i64 %t2299, %t2300
  %t2304 = or i64 %t2303, %t2301
  %t2305 = or i64 %t2304, %t2302
  %t2306 = select i1 %t2291, i64 1, i64 0
  %t2307 = or i64 %t2305, %t2306
  %t2308 = or i64 %t2307, %t2298
  store i64 %t2308, ptr %t2
  %t2309 = zext i32 %t2288 to i64
  %t2310 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2311 = and i64 %t2309, 4294967295
  store i64 %t2311, ptr %t2310
  %t2312 = add i64 0, 4202528
  %t2313 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2314 = and i64 %t2312, 4294967295
  store i64 %t2314, ptr %t2313
  %t2315 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t2316 = load i64, ptr %t2315
  %t2317 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t2318 = load i64, ptr %t2317
  %t2319 = sub i64 %t2318, 8
  %t2320 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t2319, ptr %t2320
  %t2321 = add i64 0, 8
  %t2322 = call ptr @x64_store_addr(ptr %st, i64 %t2319, i64 %t2321)
  call void @__x64_perm_write(i64 %t2319, i64 %t2321)
  %t2323 = add i64 0, 4199266
  store volatile i64 %t2323, ptr %t2322, align 1
  %t2324 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t2323, ptr %t2324
  %t2325 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t2325
  call void @x64_000000000040104b_orec(ptr %st)
  %t2326 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t2316, ptr %t2326
  %t2327 = add i64 0, 287454020
  %t2328 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2329 = and i64 %t2327, 4294967295
  store i64 %t2329, ptr %t2328
  %t2330 = add i64 0, 18446744071704110677
  %t2331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2332 = and i64 %t2330, 4294967295
  store i64 %t2332, ptr %t2331
  %t2333 = add i64 0, 18446744071724322287
  %t2334 = add i64 0, 4206688
  %t2335 = add i64 0, 4
  %t2336 = call ptr @x64_store_addr(ptr %st, i64 %t2334, i64 %t2335)
  call void @__x64_perm_write(i64 %t2334, i64 %t2335)
  %t2337 = trunc i64 %t2333 to i32
  store volatile i32 %t2337, ptr %t2336, align 1
  %t2338 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2339 = load i32, ptr %t2338
  %t2340 = zext i32 %t2339 to i64
  %t2341 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2342 = load i32, ptr %t2341
  %t2343 = zext i32 %t2342 to i64
  %t2344 = trunc i64 %t2340 to i32
  %t2345 = trunc i64 %t2343 to i32
  %t2346 = sub i32 %t2344, %t2345
  %t2347 = icmp ult i32 %t2344, %t2345
  %t2348 = icmp eq i32 %t2346, 0
  %t2349 = icmp slt i32 %t2346, 0
  %t2350 = xor i32 %t2344, %t2345
  %t2351 = xor i32 %t2344, %t2346
  %t2352 = and i32 %t2350, %t2351
  %t2353 = icmp slt i32 %t2352, 0
  %t2354 = trunc i32 %t2346 to i8
  %t2355 = call i8 @llvm.ctpop.i8(i8 %t2354)
  %t2356 = and i8 %t2355, 1
  %t2357 = icmp eq i8 %t2356, 0
  %t2358 = load i64, ptr %t2
  %t2359 = and i64 %t2358, -2246
  %t2360 = select i1 %t2348, i64 64, i64 0
  %t2361 = select i1 %t2349, i64 128, i64 0
  %t2362 = select i1 %t2353, i64 2048, i64 0
  %t2363 = select i1 %t2357, i64 4, i64 0
  %t2364 = or i64 %t2360, %t2361
  %t2365 = or i64 %t2364, %t2362
  %t2366 = or i64 %t2365, %t2363
  %t2367 = select i1 %t2347, i64 1, i64 0
  %t2368 = or i64 %t2366, %t2367
  %t2369 = or i64 %t2368, %t2359
  store i64 %t2369, ptr %t2
  fence seq_cst
  %t2370 = load i64, ptr %t2
  %t2371 = and i64 %t2370, 2048
  %t2372 = icmp ne i64 %t2371, 0
  %t2373 = zext i1 %t2372 to i64
  %t2374 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2375 = load i64, ptr %t2374
  %t2376 = and i64 %t2373, 255
  %t2377 = and i64 %t2375, 18446744073709551360
  %t2378 = or i64 %t2376, %t2377
  store i64 %t2378, ptr %t2374
  %t2379 = load i64, ptr %t2
  %t2380 = and i64 %t2379, 1
  %t2381 = icmp ne i64 %t2380, 0
  %t2382 = zext i1 %t2381 to i64
  %t2383 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2384 = load i64, ptr %t2383
  %t2385 = and i64 %t2382, 255
  %t2386 = and i64 %t2384, 18446744073709551360
  %t2387 = or i64 %t2385, %t2386
  store i64 %t2387, ptr %t2383
  %t2388 = load i64, ptr %t2
  %t2389 = and i64 %t2388, 64
  %t2390 = icmp ne i64 %t2389, 0
  %t2391 = zext i1 %t2390 to i64
  %t2392 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2393 = load i64, ptr %t2392
  %t2394 = and i64 %t2391, 255
  %t2395 = and i64 %t2393, 18446744073709551360
  %t2396 = or i64 %t2394, %t2395
  store i64 %t2396, ptr %t2392
  %t2397 = load i64, ptr %t2
  %t2398 = and i64 %t2397, 128
  %t2399 = icmp ne i64 %t2398, 0
  %t2400 = zext i1 %t2399 to i64
  %t2401 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2402 = load i64, ptr %t2401
  %t2403 = and i64 %t2400, 255
  %t2404 = and i64 %t2402, 18446744073709551360
  %t2405 = or i64 %t2403, %t2404
  store i64 %t2405, ptr %t2401
  %t2406 = load i64, ptr %t2
  %t2407 = and i64 %t2406, 4
  %t2408 = icmp ne i64 %t2407, 0
  %t2409 = zext i1 %t2408 to i64
  %t2410 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2411 = load i64, ptr %t2410
  %t2412 = and i64 %t2409, 255
  %t2413 = and i64 %t2411, 18446744073709551360
  %t2414 = or i64 %t2412, %t2413
  store i64 %t2414, ptr %t2410
  %t2415 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2416 = load i64, ptr %t2415
  %t2417 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t2416, ptr %t2417
  %t2418 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2419 = load i64, ptr %t2418
  %t2420 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t2419, ptr %t2420
  %t2421 = add i64 0, 4206688
  %t2422 = call ptr @x64_addr(i64 %t2421, i64 4)
  call void @__x64_perm_read(i64 %t2421, i64 4)
  %t2423 = load volatile i32, ptr %t2422, align 1
  %t2424 = zext i32 %t2423 to i64
  %t2425 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2426 = and i64 %t2424, 4294967295
  store i64 %t2426, ptr %t2425
  %t2427 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2428 = load i8, ptr %t2427
  %t2429 = zext i8 %t2428 to i64
  %t2430 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2431 = and i64 %t2429, 4294967295
  store i64 %t2431, ptr %t2430
  %t2432 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2433 = load i32, ptr %t2432
  %t2434 = zext i32 %t2433 to i64
  %t2435 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2436 = load i32, ptr %t2435
  %t2437 = zext i32 %t2436 to i64
  %t2438 = trunc i64 %t2434 to i32
  %t2439 = trunc i64 %t2437 to i32
  %t2440 = add i32 %t2438, %t2439
  %t2441 = icmp ult i32 %t2440, %t2438
  %t2442 = icmp eq i32 %t2440, 0
  %t2443 = icmp slt i32 %t2440, 0
  %t2444 = xor i32 %t2438, %t2440
  %t2445 = xor i32 %t2439, %t2440
  %t2446 = and i32 %t2444, %t2445
  %t2447 = icmp slt i32 %t2446, 0
  %t2448 = trunc i32 %t2440 to i8
  %t2449 = call i8 @llvm.ctpop.i8(i8 %t2448)
  %t2450 = and i8 %t2449, 1
  %t2451 = icmp eq i8 %t2450, 0
  %t2452 = load i64, ptr %t2
  %t2453 = and i64 %t2452, -2246
  %t2454 = select i1 %t2442, i64 64, i64 0
  %t2455 = select i1 %t2443, i64 128, i64 0
  %t2456 = select i1 %t2447, i64 2048, i64 0
  %t2457 = select i1 %t2451, i64 4, i64 0
  %t2458 = or i64 %t2454, %t2455
  %t2459 = or i64 %t2458, %t2456
  %t2460 = or i64 %t2459, %t2457
  %t2461 = select i1 %t2441, i64 1, i64 0
  %t2462 = or i64 %t2460, %t2461
  %t2463 = or i64 %t2462, %t2453
  store i64 %t2463, ptr %t2
  %t2464 = zext i32 %t2440 to i64
  %t2465 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2466 = and i64 %t2464, 4294967295
  store i64 %t2466, ptr %t2465
  %t2467 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2468 = load i8, ptr %t2467
  %t2469 = zext i8 %t2468 to i64
  %t2470 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2471 = and i64 %t2469, 4294967295
  store i64 %t2471, ptr %t2470
  %t2472 = add i64 0, 2
  %t2473 = and i64 %t2472, 31
  %t2474 = icmp ne i64 %t2473, 0
  %t2475 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2476 = load i32, ptr %t2475
  %t2477 = zext i32 %t2476 to i64
  %t2478 = trunc i64 %t2477 to i32
  %t2479 = shl i64 %t2477, %t2473
  %t2480 = trunc i64 %t2479 to i32
  %t2481 = lshr i64 %t2479, 32
  %t2482 = and i64 %t2481, 1
  %t2483 = icmp ne i64 %t2482, 0
  %t2484 = icmp slt i32 %t2480, 0
  %t2485 = xor i1 %t2484, %t2483
  %t2486 = icmp eq i64 %t2473, 1
  %t2487 = and i1 %t2486, %t2485
  %t2488 = icmp eq i32 %t2480, 0
  %t2489 = icmp slt i32 %t2480, 0
  %t2490 = trunc i32 %t2480 to i8
  %t2491 = call i8 @llvm.ctpop.i8(i8 %t2490)
  %t2492 = and i8 %t2491, 1
  %t2493 = icmp eq i8 %t2492, 0
  %t2494 = load i64, ptr %t2
  %t2495 = load i64, ptr %t2
  %t2496 = and i64 %t2495, -2246
  %t2497 = select i1 %t2488, i64 64, i64 0
  %t2498 = select i1 %t2489, i64 128, i64 0
  %t2499 = select i1 %t2487, i64 2048, i64 0
  %t2500 = select i1 %t2493, i64 4, i64 0
  %t2501 = or i64 %t2497, %t2498
  %t2502 = or i64 %t2501, %t2499
  %t2503 = or i64 %t2502, %t2500
  %t2504 = select i1 %t2483, i64 1, i64 0
  %t2505 = or i64 %t2503, %t2504
  %t2506 = or i64 %t2505, %t2496
  store i64 %t2506, ptr %t2
  %t2507 = load i64, ptr %t2
  %t2508 = select i1 %t2474, i64 %t2507, i64 %t2494
  store i64 %t2508, ptr %t2
  %t2509 = zext i32 %t2480 to i64
  %t2510 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2511 = and i64 %t2509, 4294967295
  store i64 %t2511, ptr %t2510
  %t2512 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2513 = load i32, ptr %t2512
  %t2514 = zext i32 %t2513 to i64
  %t2515 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2516 = load i32, ptr %t2515
  %t2517 = zext i32 %t2516 to i64
  %t2518 = trunc i64 %t2514 to i32
  %t2519 = trunc i64 %t2517 to i32
  %t2520 = or i32 %t2518, %t2519
  %t2521 = icmp eq i32 %t2520, 0
  %t2522 = icmp slt i32 %t2520, 0
  %t2523 = icmp eq i1 true, false
  %t2524 = icmp eq i1 true, false
  %t2525 = trunc i32 %t2520 to i8
  %t2526 = call i8 @llvm.ctpop.i8(i8 %t2525)
  %t2527 = and i8 %t2526, 1
  %t2528 = icmp eq i8 %t2527, 0
  %t2529 = load i64, ptr %t2
  %t2530 = and i64 %t2529, -2246
  %t2531 = select i1 %t2521, i64 64, i64 0
  %t2532 = select i1 %t2522, i64 128, i64 0
  %t2533 = select i1 %t2524, i64 2048, i64 0
  %t2534 = select i1 %t2528, i64 4, i64 0
  %t2535 = or i64 %t2531, %t2532
  %t2536 = or i64 %t2535, %t2533
  %t2537 = or i64 %t2536, %t2534
  %t2538 = select i1 %t2523, i64 1, i64 0
  %t2539 = or i64 %t2537, %t2538
  %t2540 = or i64 %t2539, %t2530
  store i64 %t2540, ptr %t2
  %t2541 = zext i32 %t2520 to i64
  %t2542 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2543 = and i64 %t2541, 4294967295
  store i64 %t2543, ptr %t2542
  %t2544 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2545 = load i8, ptr %t2544
  %t2546 = zext i8 %t2545 to i64
  %t2547 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2548 = and i64 %t2546, 4294967295
  store i64 %t2548, ptr %t2547
  %t2549 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2550 = load i32, ptr %t2549
  %t2551 = zext i32 %t2550 to i64
  %t2552 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2553 = load i32, ptr %t2552
  %t2554 = zext i32 %t2553 to i64
  %t2555 = trunc i64 %t2551 to i32
  %t2556 = trunc i64 %t2554 to i32
  %t2557 = or i32 %t2555, %t2556
  %t2558 = icmp eq i32 %t2557, 0
  %t2559 = icmp slt i32 %t2557, 0
  %t2560 = icmp eq i1 true, false
  %t2561 = icmp eq i1 true, false
  %t2562 = trunc i32 %t2557 to i8
  %t2563 = call i8 @llvm.ctpop.i8(i8 %t2562)
  %t2564 = and i8 %t2563, 1
  %t2565 = icmp eq i8 %t2564, 0
  %t2566 = load i64, ptr %t2
  %t2567 = and i64 %t2566, -2246
  %t2568 = select i1 %t2558, i64 64, i64 0
  %t2569 = select i1 %t2559, i64 128, i64 0
  %t2570 = select i1 %t2561, i64 2048, i64 0
  %t2571 = select i1 %t2565, i64 4, i64 0
  %t2572 = or i64 %t2568, %t2569
  %t2573 = or i64 %t2572, %t2570
  %t2574 = or i64 %t2573, %t2571
  %t2575 = select i1 %t2560, i64 1, i64 0
  %t2576 = or i64 %t2574, %t2575
  %t2577 = or i64 %t2576, %t2567
  store i64 %t2577, ptr %t2
  %t2578 = zext i32 %t2557 to i64
  %t2579 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2580 = and i64 %t2578, 4294967295
  store i64 %t2580, ptr %t2579
  %t2581 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2582 = load i8, ptr %t2581
  %t2583 = zext i8 %t2582 to i64
  %t2584 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2585 = and i64 %t2583, 4294967295
  store i64 %t2585, ptr %t2584
  %t2586 = add i64 0, 3
  %t2587 = and i64 %t2586, 31
  %t2588 = icmp ne i64 %t2587, 0
  %t2589 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2590 = load i32, ptr %t2589
  %t2591 = zext i32 %t2590 to i64
  %t2592 = trunc i64 %t2591 to i32
  %t2593 = shl i64 %t2591, %t2587
  %t2594 = trunc i64 %t2593 to i32
  %t2595 = lshr i64 %t2593, 32
  %t2596 = and i64 %t2595, 1
  %t2597 = icmp ne i64 %t2596, 0
  %t2598 = icmp slt i32 %t2594, 0
  %t2599 = xor i1 %t2598, %t2597
  %t2600 = icmp eq i64 %t2587, 1
  %t2601 = and i1 %t2600, %t2599
  %t2602 = icmp eq i32 %t2594, 0
  %t2603 = icmp slt i32 %t2594, 0
  %t2604 = trunc i32 %t2594 to i8
  %t2605 = call i8 @llvm.ctpop.i8(i8 %t2604)
  %t2606 = and i8 %t2605, 1
  %t2607 = icmp eq i8 %t2606, 0
  %t2608 = load i64, ptr %t2
  %t2609 = load i64, ptr %t2
  %t2610 = and i64 %t2609, -2246
  %t2611 = select i1 %t2602, i64 64, i64 0
  %t2612 = select i1 %t2603, i64 128, i64 0
  %t2613 = select i1 %t2601, i64 2048, i64 0
  %t2614 = select i1 %t2607, i64 4, i64 0
  %t2615 = or i64 %t2611, %t2612
  %t2616 = or i64 %t2615, %t2613
  %t2617 = or i64 %t2616, %t2614
  %t2618 = select i1 %t2597, i64 1, i64 0
  %t2619 = or i64 %t2617, %t2618
  %t2620 = or i64 %t2619, %t2610
  store i64 %t2620, ptr %t2
  %t2621 = load i64, ptr %t2
  %t2622 = select i1 %t2588, i64 %t2621, i64 %t2608
  store i64 %t2622, ptr %t2
  %t2623 = zext i32 %t2594 to i64
  %t2624 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2625 = and i64 %t2623, 4294967295
  store i64 %t2625, ptr %t2624
  %t2626 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2627 = load i32, ptr %t2626
  %t2628 = zext i32 %t2627 to i64
  %t2629 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2630 = load i32, ptr %t2629
  %t2631 = zext i32 %t2630 to i64
  %t2632 = trunc i64 %t2628 to i32
  %t2633 = trunc i64 %t2631 to i32
  %t2634 = or i32 %t2632, %t2633
  %t2635 = icmp eq i32 %t2634, 0
  %t2636 = icmp slt i32 %t2634, 0
  %t2637 = icmp eq i1 true, false
  %t2638 = icmp eq i1 true, false
  %t2639 = trunc i32 %t2634 to i8
  %t2640 = call i8 @llvm.ctpop.i8(i8 %t2639)
  %t2641 = and i8 %t2640, 1
  %t2642 = icmp eq i8 %t2641, 0
  %t2643 = load i64, ptr %t2
  %t2644 = and i64 %t2643, -2246
  %t2645 = select i1 %t2635, i64 64, i64 0
  %t2646 = select i1 %t2636, i64 128, i64 0
  %t2647 = select i1 %t2638, i64 2048, i64 0
  %t2648 = select i1 %t2642, i64 4, i64 0
  %t2649 = or i64 %t2645, %t2646
  %t2650 = or i64 %t2649, %t2647
  %t2651 = or i64 %t2650, %t2648
  %t2652 = select i1 %t2637, i64 1, i64 0
  %t2653 = or i64 %t2651, %t2652
  %t2654 = or i64 %t2653, %t2644
  store i64 %t2654, ptr %t2
  %t2655 = zext i32 %t2634 to i64
  %t2656 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2657 = and i64 %t2655, 4294967295
  store i64 %t2657, ptr %t2656
  %t2658 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2659 = load i8, ptr %t2658
  %t2660 = zext i8 %t2659 to i64
  %t2661 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2662 = and i64 %t2660, 4294967295
  store i64 %t2662, ptr %t2661
  %t2663 = add i64 0, 4
  %t2664 = and i64 %t2663, 31
  %t2665 = icmp ne i64 %t2664, 0
  %t2666 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2667 = load i32, ptr %t2666
  %t2668 = zext i32 %t2667 to i64
  %t2669 = trunc i64 %t2668 to i32
  %t2670 = shl i64 %t2668, %t2664
  %t2671 = trunc i64 %t2670 to i32
  %t2672 = lshr i64 %t2670, 32
  %t2673 = and i64 %t2672, 1
  %t2674 = icmp ne i64 %t2673, 0
  %t2675 = icmp slt i32 %t2671, 0
  %t2676 = xor i1 %t2675, %t2674
  %t2677 = icmp eq i64 %t2664, 1
  %t2678 = and i1 %t2677, %t2676
  %t2679 = icmp eq i32 %t2671, 0
  %t2680 = icmp slt i32 %t2671, 0
  %t2681 = trunc i32 %t2671 to i8
  %t2682 = call i8 @llvm.ctpop.i8(i8 %t2681)
  %t2683 = and i8 %t2682, 1
  %t2684 = icmp eq i8 %t2683, 0
  %t2685 = load i64, ptr %t2
  %t2686 = load i64, ptr %t2
  %t2687 = and i64 %t2686, -2246
  %t2688 = select i1 %t2679, i64 64, i64 0
  %t2689 = select i1 %t2680, i64 128, i64 0
  %t2690 = select i1 %t2678, i64 2048, i64 0
  %t2691 = select i1 %t2684, i64 4, i64 0
  %t2692 = or i64 %t2688, %t2689
  %t2693 = or i64 %t2692, %t2690
  %t2694 = or i64 %t2693, %t2691
  %t2695 = select i1 %t2674, i64 1, i64 0
  %t2696 = or i64 %t2694, %t2695
  %t2697 = or i64 %t2696, %t2687
  store i64 %t2697, ptr %t2
  %t2698 = load i64, ptr %t2
  %t2699 = select i1 %t2665, i64 %t2698, i64 %t2685
  store i64 %t2699, ptr %t2
  %t2700 = zext i32 %t2671 to i64
  %t2701 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2702 = and i64 %t2700, 4294967295
  store i64 %t2702, ptr %t2701
  %t2703 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2704 = load i32, ptr %t2703
  %t2705 = zext i32 %t2704 to i64
  %t2706 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2707 = load i32, ptr %t2706
  %t2708 = zext i32 %t2707 to i64
  %t2709 = trunc i64 %t2705 to i32
  %t2710 = trunc i64 %t2708 to i32
  %t2711 = or i32 %t2709, %t2710
  %t2712 = icmp eq i32 %t2711, 0
  %t2713 = icmp slt i32 %t2711, 0
  %t2714 = icmp eq i1 true, false
  %t2715 = icmp eq i1 true, false
  %t2716 = trunc i32 %t2711 to i8
  %t2717 = call i8 @llvm.ctpop.i8(i8 %t2716)
  %t2718 = and i8 %t2717, 1
  %t2719 = icmp eq i8 %t2718, 0
  %t2720 = load i64, ptr %t2
  %t2721 = and i64 %t2720, -2246
  %t2722 = select i1 %t2712, i64 64, i64 0
  %t2723 = select i1 %t2713, i64 128, i64 0
  %t2724 = select i1 %t2715, i64 2048, i64 0
  %t2725 = select i1 %t2719, i64 4, i64 0
  %t2726 = or i64 %t2722, %t2723
  %t2727 = or i64 %t2726, %t2724
  %t2728 = or i64 %t2727, %t2725
  %t2729 = select i1 %t2714, i64 1, i64 0
  %t2730 = or i64 %t2728, %t2729
  %t2731 = or i64 %t2730, %t2721
  store i64 %t2731, ptr %t2
  %t2732 = zext i32 %t2711 to i64
  %t2733 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2734 = and i64 %t2732, 4294967295
  store i64 %t2734, ptr %t2733
  %t2735 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2736 = load i32, ptr %t2735
  %t2737 = zext i32 %t2736 to i64
  %t2738 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2739 = and i64 %t2737, 4294967295
  store i64 %t2739, ptr %t2738
  %t2740 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2741 = load i32, ptr %t2740
  %t2742 = zext i32 %t2741 to i64
  %t2743 = add i64 0, 4095
  %t2744 = trunc i64 %t2742 to i32
  %t2745 = trunc i64 %t2743 to i32
  %t2746 = and i32 %t2744, %t2745
  %t2747 = icmp eq i32 %t2746, 0
  %t2748 = icmp slt i32 %t2746, 0
  %t2749 = icmp eq i1 true, false
  %t2750 = icmp eq i1 true, false
  %t2751 = trunc i32 %t2746 to i8
  %t2752 = call i8 @llvm.ctpop.i8(i8 %t2751)
  %t2753 = and i8 %t2752, 1
  %t2754 = icmp eq i8 %t2753, 0
  %t2755 = load i64, ptr %t2
  %t2756 = and i64 %t2755, -2246
  %t2757 = select i1 %t2747, i64 64, i64 0
  %t2758 = select i1 %t2748, i64 128, i64 0
  %t2759 = select i1 %t2750, i64 2048, i64 0
  %t2760 = select i1 %t2754, i64 4, i64 0
  %t2761 = or i64 %t2757, %t2758
  %t2762 = or i64 %t2761, %t2759
  %t2763 = or i64 %t2762, %t2760
  %t2764 = select i1 %t2749, i64 1, i64 0
  %t2765 = or i64 %t2763, %t2764
  %t2766 = or i64 %t2765, %t2756
  store i64 %t2766, ptr %t2
  %t2767 = zext i32 %t2746 to i64
  %t2768 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2769 = and i64 %t2767, 4294967295
  store i64 %t2769, ptr %t2768
  %t2770 = add i64 0, 4202539
  %t2771 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2772 = and i64 %t2770, 4294967295
  store i64 %t2772, ptr %t2771
  %t2773 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t2774 = load i64, ptr %t2773
  %t2775 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t2776 = load i64, ptr %t2775
  %t2777 = sub i64 %t2776, 8
  %t2778 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t2777, ptr %t2778
  %t2779 = add i64 0, 8
  %t2780 = call ptr @x64_store_addr(ptr %st, i64 %t2777, i64 %t2779)
  call void @__x64_perm_write(i64 %t2777, i64 %t2779)
  %t2781 = add i64 0, 4199389
  store volatile i64 %t2781, ptr %t2780, align 1
  %t2782 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t2781, ptr %t2782
  %t2783 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t2783
  call void @x64_000000000040104b_orec(ptr %st)
  %t2784 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t2774, ptr %t2784
  %t2785 = add i64 0, 287454020
  %t2786 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2787 = and i64 %t2785, 4294967295
  store i64 %t2787, ptr %t2786
  %t2788 = add i64 0, 18446744071704110677
  %t2789 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2790 = and i64 %t2788, 4294967295
  store i64 %t2790, ptr %t2789
  %t2791 = add i64 0, 18446744071724322287
  %t2792 = add i64 0, 4206688
  %t2793 = add i64 0, 4
  %t2794 = call ptr @x64_store_addr(ptr %st, i64 %t2792, i64 %t2793)
  call void @__x64_perm_write(i64 %t2792, i64 %t2793)
  %t2795 = trunc i64 %t2791 to i32
  store volatile i32 %t2795, ptr %t2794, align 1
  %t2796 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2797 = load i32, ptr %t2796
  %t2798 = zext i32 %t2797 to i64
  %t2799 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2800 = load i32, ptr %t2799
  %t2801 = zext i32 %t2800 to i64
  %t2802 = trunc i64 %t2798 to i32
  %t2803 = trunc i64 %t2801 to i32
  %t2804 = sub i32 %t2802, %t2803
  %t2805 = icmp ult i32 %t2802, %t2803
  %t2806 = icmp eq i32 %t2804, 0
  %t2807 = icmp slt i32 %t2804, 0
  %t2808 = xor i32 %t2802, %t2803
  %t2809 = xor i32 %t2802, %t2804
  %t2810 = and i32 %t2808, %t2809
  %t2811 = icmp slt i32 %t2810, 0
  %t2812 = trunc i32 %t2804 to i8
  %t2813 = call i8 @llvm.ctpop.i8(i8 %t2812)
  %t2814 = and i8 %t2813, 1
  %t2815 = icmp eq i8 %t2814, 0
  %t2816 = load i64, ptr %t2
  %t2817 = and i64 %t2816, -2246
  %t2818 = select i1 %t2806, i64 64, i64 0
  %t2819 = select i1 %t2807, i64 128, i64 0
  %t2820 = select i1 %t2811, i64 2048, i64 0
  %t2821 = select i1 %t2815, i64 4, i64 0
  %t2822 = or i64 %t2818, %t2819
  %t2823 = or i64 %t2822, %t2820
  %t2824 = or i64 %t2823, %t2821
  %t2825 = select i1 %t2805, i64 1, i64 0
  %t2826 = or i64 %t2824, %t2825
  %t2827 = or i64 %t2826, %t2817
  store i64 %t2827, ptr %t2
  fence seq_cst
  %t2828 = load i64, ptr %t2
  %t2829 = and i64 %t2828, 2048
  %t2830 = icmp ne i64 %t2829, 0
  %t2831 = zext i1 %t2830 to i64
  %t2832 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t2833 = load i64, ptr %t2832
  %t2834 = and i64 %t2831, 255
  %t2835 = and i64 %t2833, 18446744073709551360
  %t2836 = or i64 %t2834, %t2835
  store i64 %t2836, ptr %t2832
  %t2837 = load i64, ptr %t2
  %t2838 = and i64 %t2837, 1
  %t2839 = icmp ne i64 %t2838, 0
  %t2840 = zext i1 %t2839 to i64
  %t2841 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2842 = load i64, ptr %t2841
  %t2843 = and i64 %t2840, 255
  %t2844 = and i64 %t2842, 18446744073709551360
  %t2845 = or i64 %t2843, %t2844
  store i64 %t2845, ptr %t2841
  %t2846 = load i64, ptr %t2
  %t2847 = and i64 %t2846, 64
  %t2848 = icmp ne i64 %t2847, 0
  %t2849 = zext i1 %t2848 to i64
  %t2850 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2851 = load i64, ptr %t2850
  %t2852 = and i64 %t2849, 255
  %t2853 = and i64 %t2851, 18446744073709551360
  %t2854 = or i64 %t2852, %t2853
  store i64 %t2854, ptr %t2850
  %t2855 = load i64, ptr %t2
  %t2856 = and i64 %t2855, 128
  %t2857 = icmp ne i64 %t2856, 0
  %t2858 = zext i1 %t2857 to i64
  %t2859 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t2860 = load i64, ptr %t2859
  %t2861 = and i64 %t2858, 255
  %t2862 = and i64 %t2860, 18446744073709551360
  %t2863 = or i64 %t2861, %t2862
  store i64 %t2863, ptr %t2859
  %t2864 = load i64, ptr %t2
  %t2865 = and i64 %t2864, 4
  %t2866 = icmp ne i64 %t2865, 0
  %t2867 = zext i1 %t2866 to i64
  %t2868 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t2869 = load i64, ptr %t2868
  %t2870 = and i64 %t2867, 255
  %t2871 = and i64 %t2869, 18446744073709551360
  %t2872 = or i64 %t2870, %t2871
  store i64 %t2872, ptr %t2868
  %t2873 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t2874 = load i64, ptr %t2873
  %t2875 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t2874, ptr %t2875
  %t2876 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t2877 = load i64, ptr %t2876
  %t2878 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t2877, ptr %t2878
  %t2879 = add i64 0, 4206688
  %t2880 = call ptr @x64_addr(i64 %t2879, i64 4)
  call void @__x64_perm_read(i64 %t2879, i64 4)
  %t2881 = load volatile i32, ptr %t2880, align 1
  %t2882 = zext i32 %t2881 to i64
  %t2883 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t2884 = and i64 %t2882, 4294967295
  store i64 %t2884, ptr %t2883
  %t2885 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t2886 = load i8, ptr %t2885
  %t2887 = zext i8 %t2886 to i64
  %t2888 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2889 = and i64 %t2887, 4294967295
  store i64 %t2889, ptr %t2888
  %t2890 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2891 = load i32, ptr %t2890
  %t2892 = zext i32 %t2891 to i64
  %t2893 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2894 = load i32, ptr %t2893
  %t2895 = zext i32 %t2894 to i64
  %t2896 = trunc i64 %t2892 to i32
  %t2897 = trunc i64 %t2895 to i32
  %t2898 = add i32 %t2896, %t2897
  %t2899 = icmp ult i32 %t2898, %t2896
  %t2900 = icmp eq i32 %t2898, 0
  %t2901 = icmp slt i32 %t2898, 0
  %t2902 = xor i32 %t2896, %t2898
  %t2903 = xor i32 %t2897, %t2898
  %t2904 = and i32 %t2902, %t2903
  %t2905 = icmp slt i32 %t2904, 0
  %t2906 = trunc i32 %t2898 to i8
  %t2907 = call i8 @llvm.ctpop.i8(i8 %t2906)
  %t2908 = and i8 %t2907, 1
  %t2909 = icmp eq i8 %t2908, 0
  %t2910 = load i64, ptr %t2
  %t2911 = and i64 %t2910, -2246
  %t2912 = select i1 %t2900, i64 64, i64 0
  %t2913 = select i1 %t2901, i64 128, i64 0
  %t2914 = select i1 %t2905, i64 2048, i64 0
  %t2915 = select i1 %t2909, i64 4, i64 0
  %t2916 = or i64 %t2912, %t2913
  %t2917 = or i64 %t2916, %t2914
  %t2918 = or i64 %t2917, %t2915
  %t2919 = select i1 %t2899, i64 1, i64 0
  %t2920 = or i64 %t2918, %t2919
  %t2921 = or i64 %t2920, %t2911
  store i64 %t2921, ptr %t2
  %t2922 = zext i32 %t2898 to i64
  %t2923 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2924 = and i64 %t2922, 4294967295
  store i64 %t2924, ptr %t2923
  %t2925 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2926 = load i8, ptr %t2925
  %t2927 = zext i8 %t2926 to i64
  %t2928 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2929 = and i64 %t2927, 4294967295
  store i64 %t2929, ptr %t2928
  %t2930 = add i64 0, 2
  %t2931 = and i64 %t2930, 31
  %t2932 = icmp ne i64 %t2931, 0
  %t2933 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2934 = load i32, ptr %t2933
  %t2935 = zext i32 %t2934 to i64
  %t2936 = trunc i64 %t2935 to i32
  %t2937 = shl i64 %t2935, %t2931
  %t2938 = trunc i64 %t2937 to i32
  %t2939 = lshr i64 %t2937, 32
  %t2940 = and i64 %t2939, 1
  %t2941 = icmp ne i64 %t2940, 0
  %t2942 = icmp slt i32 %t2938, 0
  %t2943 = xor i1 %t2942, %t2941
  %t2944 = icmp eq i64 %t2931, 1
  %t2945 = and i1 %t2944, %t2943
  %t2946 = icmp eq i32 %t2938, 0
  %t2947 = icmp slt i32 %t2938, 0
  %t2948 = trunc i32 %t2938 to i8
  %t2949 = call i8 @llvm.ctpop.i8(i8 %t2948)
  %t2950 = and i8 %t2949, 1
  %t2951 = icmp eq i8 %t2950, 0
  %t2952 = load i64, ptr %t2
  %t2953 = load i64, ptr %t2
  %t2954 = and i64 %t2953, -2246
  %t2955 = select i1 %t2946, i64 64, i64 0
  %t2956 = select i1 %t2947, i64 128, i64 0
  %t2957 = select i1 %t2945, i64 2048, i64 0
  %t2958 = select i1 %t2951, i64 4, i64 0
  %t2959 = or i64 %t2955, %t2956
  %t2960 = or i64 %t2959, %t2957
  %t2961 = or i64 %t2960, %t2958
  %t2962 = select i1 %t2941, i64 1, i64 0
  %t2963 = or i64 %t2961, %t2962
  %t2964 = or i64 %t2963, %t2954
  store i64 %t2964, ptr %t2
  %t2965 = load i64, ptr %t2
  %t2966 = select i1 %t2932, i64 %t2965, i64 %t2952
  store i64 %t2966, ptr %t2
  %t2967 = zext i32 %t2938 to i64
  %t2968 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2969 = and i64 %t2967, 4294967295
  store i64 %t2969, ptr %t2968
  %t2970 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t2971 = load i32, ptr %t2970
  %t2972 = zext i32 %t2971 to i64
  %t2973 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t2974 = load i32, ptr %t2973
  %t2975 = zext i32 %t2974 to i64
  %t2976 = trunc i64 %t2972 to i32
  %t2977 = trunc i64 %t2975 to i32
  %t2978 = or i32 %t2976, %t2977
  %t2979 = icmp eq i32 %t2978, 0
  %t2980 = icmp slt i32 %t2978, 0
  %t2981 = icmp eq i1 true, false
  %t2982 = icmp eq i1 true, false
  %t2983 = trunc i32 %t2978 to i8
  %t2984 = call i8 @llvm.ctpop.i8(i8 %t2983)
  %t2985 = and i8 %t2984, 1
  %t2986 = icmp eq i8 %t2985, 0
  %t2987 = load i64, ptr %t2
  %t2988 = and i64 %t2987, -2246
  %t2989 = select i1 %t2979, i64 64, i64 0
  %t2990 = select i1 %t2980, i64 128, i64 0
  %t2991 = select i1 %t2982, i64 2048, i64 0
  %t2992 = select i1 %t2986, i64 4, i64 0
  %t2993 = or i64 %t2989, %t2990
  %t2994 = or i64 %t2993, %t2991
  %t2995 = or i64 %t2994, %t2992
  %t2996 = select i1 %t2981, i64 1, i64 0
  %t2997 = or i64 %t2995, %t2996
  %t2998 = or i64 %t2997, %t2988
  store i64 %t2998, ptr %t2
  %t2999 = zext i32 %t2978 to i64
  %t3000 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3001 = and i64 %t2999, 4294967295
  store i64 %t3001, ptr %t3000
  %t3002 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3003 = load i8, ptr %t3002
  %t3004 = zext i8 %t3003 to i64
  %t3005 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3006 = and i64 %t3004, 4294967295
  store i64 %t3006, ptr %t3005
  %t3007 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3008 = load i32, ptr %t3007
  %t3009 = zext i32 %t3008 to i64
  %t3010 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3011 = load i32, ptr %t3010
  %t3012 = zext i32 %t3011 to i64
  %t3013 = trunc i64 %t3009 to i32
  %t3014 = trunc i64 %t3012 to i32
  %t3015 = or i32 %t3013, %t3014
  %t3016 = icmp eq i32 %t3015, 0
  %t3017 = icmp slt i32 %t3015, 0
  %t3018 = icmp eq i1 true, false
  %t3019 = icmp eq i1 true, false
  %t3020 = trunc i32 %t3015 to i8
  %t3021 = call i8 @llvm.ctpop.i8(i8 %t3020)
  %t3022 = and i8 %t3021, 1
  %t3023 = icmp eq i8 %t3022, 0
  %t3024 = load i64, ptr %t2
  %t3025 = and i64 %t3024, -2246
  %t3026 = select i1 %t3016, i64 64, i64 0
  %t3027 = select i1 %t3017, i64 128, i64 0
  %t3028 = select i1 %t3019, i64 2048, i64 0
  %t3029 = select i1 %t3023, i64 4, i64 0
  %t3030 = or i64 %t3026, %t3027
  %t3031 = or i64 %t3030, %t3028
  %t3032 = or i64 %t3031, %t3029
  %t3033 = select i1 %t3018, i64 1, i64 0
  %t3034 = or i64 %t3032, %t3033
  %t3035 = or i64 %t3034, %t3025
  store i64 %t3035, ptr %t2
  %t3036 = zext i32 %t3015 to i64
  %t3037 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3038 = and i64 %t3036, 4294967295
  store i64 %t3038, ptr %t3037
  %t3039 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3040 = load i8, ptr %t3039
  %t3041 = zext i8 %t3040 to i64
  %t3042 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3043 = and i64 %t3041, 4294967295
  store i64 %t3043, ptr %t3042
  %t3044 = add i64 0, 3
  %t3045 = and i64 %t3044, 31
  %t3046 = icmp ne i64 %t3045, 0
  %t3047 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3048 = load i32, ptr %t3047
  %t3049 = zext i32 %t3048 to i64
  %t3050 = trunc i64 %t3049 to i32
  %t3051 = shl i64 %t3049, %t3045
  %t3052 = trunc i64 %t3051 to i32
  %t3053 = lshr i64 %t3051, 32
  %t3054 = and i64 %t3053, 1
  %t3055 = icmp ne i64 %t3054, 0
  %t3056 = icmp slt i32 %t3052, 0
  %t3057 = xor i1 %t3056, %t3055
  %t3058 = icmp eq i64 %t3045, 1
  %t3059 = and i1 %t3058, %t3057
  %t3060 = icmp eq i32 %t3052, 0
  %t3061 = icmp slt i32 %t3052, 0
  %t3062 = trunc i32 %t3052 to i8
  %t3063 = call i8 @llvm.ctpop.i8(i8 %t3062)
  %t3064 = and i8 %t3063, 1
  %t3065 = icmp eq i8 %t3064, 0
  %t3066 = load i64, ptr %t2
  %t3067 = load i64, ptr %t2
  %t3068 = and i64 %t3067, -2246
  %t3069 = select i1 %t3060, i64 64, i64 0
  %t3070 = select i1 %t3061, i64 128, i64 0
  %t3071 = select i1 %t3059, i64 2048, i64 0
  %t3072 = select i1 %t3065, i64 4, i64 0
  %t3073 = or i64 %t3069, %t3070
  %t3074 = or i64 %t3073, %t3071
  %t3075 = or i64 %t3074, %t3072
  %t3076 = select i1 %t3055, i64 1, i64 0
  %t3077 = or i64 %t3075, %t3076
  %t3078 = or i64 %t3077, %t3068
  store i64 %t3078, ptr %t2
  %t3079 = load i64, ptr %t2
  %t3080 = select i1 %t3046, i64 %t3079, i64 %t3066
  store i64 %t3080, ptr %t2
  %t3081 = zext i32 %t3052 to i64
  %t3082 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3083 = and i64 %t3081, 4294967295
  store i64 %t3083, ptr %t3082
  %t3084 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3085 = load i32, ptr %t3084
  %t3086 = zext i32 %t3085 to i64
  %t3087 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3088 = load i32, ptr %t3087
  %t3089 = zext i32 %t3088 to i64
  %t3090 = trunc i64 %t3086 to i32
  %t3091 = trunc i64 %t3089 to i32
  %t3092 = or i32 %t3090, %t3091
  %t3093 = icmp eq i32 %t3092, 0
  %t3094 = icmp slt i32 %t3092, 0
  %t3095 = icmp eq i1 true, false
  %t3096 = icmp eq i1 true, false
  %t3097 = trunc i32 %t3092 to i8
  %t3098 = call i8 @llvm.ctpop.i8(i8 %t3097)
  %t3099 = and i8 %t3098, 1
  %t3100 = icmp eq i8 %t3099, 0
  %t3101 = load i64, ptr %t2
  %t3102 = and i64 %t3101, -2246
  %t3103 = select i1 %t3093, i64 64, i64 0
  %t3104 = select i1 %t3094, i64 128, i64 0
  %t3105 = select i1 %t3096, i64 2048, i64 0
  %t3106 = select i1 %t3100, i64 4, i64 0
  %t3107 = or i64 %t3103, %t3104
  %t3108 = or i64 %t3107, %t3105
  %t3109 = or i64 %t3108, %t3106
  %t3110 = select i1 %t3095, i64 1, i64 0
  %t3111 = or i64 %t3109, %t3110
  %t3112 = or i64 %t3111, %t3102
  store i64 %t3112, ptr %t2
  %t3113 = zext i32 %t3092 to i64
  %t3114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3115 = and i64 %t3113, 4294967295
  store i64 %t3115, ptr %t3114
  %t3116 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3117 = load i8, ptr %t3116
  %t3118 = zext i8 %t3117 to i64
  %t3119 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3120 = and i64 %t3118, 4294967295
  store i64 %t3120, ptr %t3119
  %t3121 = add i64 0, 4
  %t3122 = and i64 %t3121, 31
  %t3123 = icmp ne i64 %t3122, 0
  %t3124 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3125 = load i32, ptr %t3124
  %t3126 = zext i32 %t3125 to i64
  %t3127 = trunc i64 %t3126 to i32
  %t3128 = shl i64 %t3126, %t3122
  %t3129 = trunc i64 %t3128 to i32
  %t3130 = lshr i64 %t3128, 32
  %t3131 = and i64 %t3130, 1
  %t3132 = icmp ne i64 %t3131, 0
  %t3133 = icmp slt i32 %t3129, 0
  %t3134 = xor i1 %t3133, %t3132
  %t3135 = icmp eq i64 %t3122, 1
  %t3136 = and i1 %t3135, %t3134
  %t3137 = icmp eq i32 %t3129, 0
  %t3138 = icmp slt i32 %t3129, 0
  %t3139 = trunc i32 %t3129 to i8
  %t3140 = call i8 @llvm.ctpop.i8(i8 %t3139)
  %t3141 = and i8 %t3140, 1
  %t3142 = icmp eq i8 %t3141, 0
  %t3143 = load i64, ptr %t2
  %t3144 = load i64, ptr %t2
  %t3145 = and i64 %t3144, -2246
  %t3146 = select i1 %t3137, i64 64, i64 0
  %t3147 = select i1 %t3138, i64 128, i64 0
  %t3148 = select i1 %t3136, i64 2048, i64 0
  %t3149 = select i1 %t3142, i64 4, i64 0
  %t3150 = or i64 %t3146, %t3147
  %t3151 = or i64 %t3150, %t3148
  %t3152 = or i64 %t3151, %t3149
  %t3153 = select i1 %t3132, i64 1, i64 0
  %t3154 = or i64 %t3152, %t3153
  %t3155 = or i64 %t3154, %t3145
  store i64 %t3155, ptr %t2
  %t3156 = load i64, ptr %t2
  %t3157 = select i1 %t3123, i64 %t3156, i64 %t3143
  store i64 %t3157, ptr %t2
  %t3158 = zext i32 %t3129 to i64
  %t3159 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3160 = and i64 %t3158, 4294967295
  store i64 %t3160, ptr %t3159
  %t3161 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3162 = load i32, ptr %t3161
  %t3163 = zext i32 %t3162 to i64
  %t3164 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3165 = load i32, ptr %t3164
  %t3166 = zext i32 %t3165 to i64
  %t3167 = trunc i64 %t3163 to i32
  %t3168 = trunc i64 %t3166 to i32
  %t3169 = or i32 %t3167, %t3168
  %t3170 = icmp eq i32 %t3169, 0
  %t3171 = icmp slt i32 %t3169, 0
  %t3172 = icmp eq i1 true, false
  %t3173 = icmp eq i1 true, false
  %t3174 = trunc i32 %t3169 to i8
  %t3175 = call i8 @llvm.ctpop.i8(i8 %t3174)
  %t3176 = and i8 %t3175, 1
  %t3177 = icmp eq i8 %t3176, 0
  %t3178 = load i64, ptr %t2
  %t3179 = and i64 %t3178, -2246
  %t3180 = select i1 %t3170, i64 64, i64 0
  %t3181 = select i1 %t3171, i64 128, i64 0
  %t3182 = select i1 %t3173, i64 2048, i64 0
  %t3183 = select i1 %t3177, i64 4, i64 0
  %t3184 = or i64 %t3180, %t3181
  %t3185 = or i64 %t3184, %t3182
  %t3186 = or i64 %t3185, %t3183
  %t3187 = select i1 %t3172, i64 1, i64 0
  %t3188 = or i64 %t3186, %t3187
  %t3189 = or i64 %t3188, %t3179
  store i64 %t3189, ptr %t2
  %t3190 = zext i32 %t3169 to i64
  %t3191 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3192 = and i64 %t3190, 4294967295
  store i64 %t3192, ptr %t3191
  %t3193 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3194 = load i32, ptr %t3193
  %t3195 = zext i32 %t3194 to i64
  %t3196 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3197 = and i64 %t3195, 4294967295
  store i64 %t3197, ptr %t3196
  %t3198 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3199 = load i32, ptr %t3198
  %t3200 = zext i32 %t3199 to i64
  %t3201 = add i64 0, 4095
  %t3202 = trunc i64 %t3200 to i32
  %t3203 = trunc i64 %t3201 to i32
  %t3204 = and i32 %t3202, %t3203
  %t3205 = icmp eq i32 %t3204, 0
  %t3206 = icmp slt i32 %t3204, 0
  %t3207 = icmp eq i1 true, false
  %t3208 = icmp eq i1 true, false
  %t3209 = trunc i32 %t3204 to i8
  %t3210 = call i8 @llvm.ctpop.i8(i8 %t3209)
  %t3211 = and i8 %t3210, 1
  %t3212 = icmp eq i8 %t3211, 0
  %t3213 = load i64, ptr %t2
  %t3214 = and i64 %t3213, -2246
  %t3215 = select i1 %t3205, i64 64, i64 0
  %t3216 = select i1 %t3206, i64 128, i64 0
  %t3217 = select i1 %t3208, i64 2048, i64 0
  %t3218 = select i1 %t3212, i64 4, i64 0
  %t3219 = or i64 %t3215, %t3216
  %t3220 = or i64 %t3219, %t3217
  %t3221 = or i64 %t3220, %t3218
  %t3222 = select i1 %t3207, i64 1, i64 0
  %t3223 = or i64 %t3221, %t3222
  %t3224 = or i64 %t3223, %t3214
  store i64 %t3224, ptr %t2
  %t3225 = zext i32 %t3204 to i64
  %t3226 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3227 = and i64 %t3225, 4294967295
  store i64 %t3227, ptr %t3226
  %t3228 = add i64 0, 4202550
  %t3229 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3230 = and i64 %t3228, 4294967295
  store i64 %t3230, ptr %t3229
  %t3231 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t3232 = load i64, ptr %t3231
  %t3233 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t3234 = load i64, ptr %t3233
  %t3235 = sub i64 %t3234, 8
  %t3236 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t3235, ptr %t3236
  %t3237 = add i64 0, 8
  %t3238 = call ptr @x64_store_addr(ptr %st, i64 %t3235, i64 %t3237)
  call void @__x64_perm_write(i64 %t3235, i64 %t3237)
  %t3239 = add i64 0, 4199513
  store volatile i64 %t3239, ptr %t3238, align 1
  %t3240 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t3239, ptr %t3240
  %t3241 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t3241
  call void @x64_000000000040104b_orec(ptr %st)
  %t3242 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t3232, ptr %t3242
  %t3243 = add i64 0, 287454020
  %t3244 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3245 = and i64 %t3243, 4294967295
  store i64 %t3245, ptr %t3244
  %t3246 = add i64 0, 18446744071704110677
  %t3247 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3248 = and i64 %t3246, 4294967295
  store i64 %t3248, ptr %t3247
  %t3249 = add i64 0, 18446744071724322287
  %t3250 = add i64 0, 4206688
  %t3251 = add i64 0, 4
  %t3252 = call ptr @x64_store_addr(ptr %st, i64 %t3250, i64 %t3251)
  call void @__x64_perm_write(i64 %t3250, i64 %t3251)
  %t3253 = trunc i64 %t3249 to i32
  store volatile i32 %t3253, ptr %t3252, align 1
  %t3254 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3255 = load i32, ptr %t3254
  %t3256 = zext i32 %t3255 to i64
  %t3257 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3258 = load i32, ptr %t3257
  %t3259 = zext i32 %t3258 to i64
  %t3260 = trunc i64 %t3256 to i32
  %t3261 = trunc i64 %t3259 to i32
  %t3262 = sub i32 %t3260, %t3261
  %t3263 = icmp ult i32 %t3260, %t3261
  %t3264 = icmp eq i32 %t3262, 0
  %t3265 = icmp slt i32 %t3262, 0
  %t3266 = xor i32 %t3260, %t3261
  %t3267 = xor i32 %t3260, %t3262
  %t3268 = and i32 %t3266, %t3267
  %t3269 = icmp slt i32 %t3268, 0
  %t3270 = trunc i32 %t3262 to i8
  %t3271 = call i8 @llvm.ctpop.i8(i8 %t3270)
  %t3272 = and i8 %t3271, 1
  %t3273 = icmp eq i8 %t3272, 0
  %t3274 = load i64, ptr %t2
  %t3275 = and i64 %t3274, -2246
  %t3276 = select i1 %t3264, i64 64, i64 0
  %t3277 = select i1 %t3265, i64 128, i64 0
  %t3278 = select i1 %t3269, i64 2048, i64 0
  %t3279 = select i1 %t3273, i64 4, i64 0
  %t3280 = or i64 %t3276, %t3277
  %t3281 = or i64 %t3280, %t3278
  %t3282 = or i64 %t3281, %t3279
  %t3283 = select i1 %t3263, i64 1, i64 0
  %t3284 = or i64 %t3282, %t3283
  %t3285 = or i64 %t3284, %t3275
  store i64 %t3285, ptr %t2
  fence seq_cst
  %t3286 = load i64, ptr %t2
  %t3287 = and i64 %t3286, 2048
  %t3288 = icmp ne i64 %t3287, 0
  %t3289 = zext i1 %t3288 to i64
  %t3290 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3291 = load i64, ptr %t3290
  %t3292 = and i64 %t3289, 255
  %t3293 = and i64 %t3291, 18446744073709551360
  %t3294 = or i64 %t3292, %t3293
  store i64 %t3294, ptr %t3290
  %t3295 = load i64, ptr %t2
  %t3296 = and i64 %t3295, 1
  %t3297 = icmp ne i64 %t3296, 0
  %t3298 = zext i1 %t3297 to i64
  %t3299 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3300 = load i64, ptr %t3299
  %t3301 = and i64 %t3298, 255
  %t3302 = and i64 %t3300, 18446744073709551360
  %t3303 = or i64 %t3301, %t3302
  store i64 %t3303, ptr %t3299
  %t3304 = load i64, ptr %t2
  %t3305 = and i64 %t3304, 64
  %t3306 = icmp ne i64 %t3305, 0
  %t3307 = zext i1 %t3306 to i64
  %t3308 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3309 = load i64, ptr %t3308
  %t3310 = and i64 %t3307, 255
  %t3311 = and i64 %t3309, 18446744073709551360
  %t3312 = or i64 %t3310, %t3311
  store i64 %t3312, ptr %t3308
  %t3313 = load i64, ptr %t2
  %t3314 = and i64 %t3313, 128
  %t3315 = icmp ne i64 %t3314, 0
  %t3316 = zext i1 %t3315 to i64
  %t3317 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3318 = load i64, ptr %t3317
  %t3319 = and i64 %t3316, 255
  %t3320 = and i64 %t3318, 18446744073709551360
  %t3321 = or i64 %t3319, %t3320
  store i64 %t3321, ptr %t3317
  %t3322 = load i64, ptr %t2
  %t3323 = and i64 %t3322, 4
  %t3324 = icmp ne i64 %t3323, 0
  %t3325 = zext i1 %t3324 to i64
  %t3326 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3327 = load i64, ptr %t3326
  %t3328 = and i64 %t3325, 255
  %t3329 = and i64 %t3327, 18446744073709551360
  %t3330 = or i64 %t3328, %t3329
  store i64 %t3330, ptr %t3326
  %t3331 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3332 = load i64, ptr %t3331
  %t3333 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t3332, ptr %t3333
  %t3334 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3335 = load i64, ptr %t3334
  %t3336 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t3335, ptr %t3336
  %t3337 = add i64 0, 4206688
  %t3338 = call ptr @x64_addr(i64 %t3337, i64 4)
  call void @__x64_perm_read(i64 %t3337, i64 4)
  %t3339 = load volatile i32, ptr %t3338, align 1
  %t3340 = zext i32 %t3339 to i64
  %t3341 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3342 = and i64 %t3340, 4294967295
  store i64 %t3342, ptr %t3341
  %t3343 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3344 = load i8, ptr %t3343
  %t3345 = zext i8 %t3344 to i64
  %t3346 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3347 = and i64 %t3345, 4294967295
  store i64 %t3347, ptr %t3346
  %t3348 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3349 = load i32, ptr %t3348
  %t3350 = zext i32 %t3349 to i64
  %t3351 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3352 = load i32, ptr %t3351
  %t3353 = zext i32 %t3352 to i64
  %t3354 = trunc i64 %t3350 to i32
  %t3355 = trunc i64 %t3353 to i32
  %t3356 = add i32 %t3354, %t3355
  %t3357 = icmp ult i32 %t3356, %t3354
  %t3358 = icmp eq i32 %t3356, 0
  %t3359 = icmp slt i32 %t3356, 0
  %t3360 = xor i32 %t3354, %t3356
  %t3361 = xor i32 %t3355, %t3356
  %t3362 = and i32 %t3360, %t3361
  %t3363 = icmp slt i32 %t3362, 0
  %t3364 = trunc i32 %t3356 to i8
  %t3365 = call i8 @llvm.ctpop.i8(i8 %t3364)
  %t3366 = and i8 %t3365, 1
  %t3367 = icmp eq i8 %t3366, 0
  %t3368 = load i64, ptr %t2
  %t3369 = and i64 %t3368, -2246
  %t3370 = select i1 %t3358, i64 64, i64 0
  %t3371 = select i1 %t3359, i64 128, i64 0
  %t3372 = select i1 %t3363, i64 2048, i64 0
  %t3373 = select i1 %t3367, i64 4, i64 0
  %t3374 = or i64 %t3370, %t3371
  %t3375 = or i64 %t3374, %t3372
  %t3376 = or i64 %t3375, %t3373
  %t3377 = select i1 %t3357, i64 1, i64 0
  %t3378 = or i64 %t3376, %t3377
  %t3379 = or i64 %t3378, %t3369
  store i64 %t3379, ptr %t2
  %t3380 = zext i32 %t3356 to i64
  %t3381 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3382 = and i64 %t3380, 4294967295
  store i64 %t3382, ptr %t3381
  %t3383 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3384 = load i8, ptr %t3383
  %t3385 = zext i8 %t3384 to i64
  %t3386 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3387 = and i64 %t3385, 4294967295
  store i64 %t3387, ptr %t3386
  %t3388 = add i64 0, 2
  %t3389 = and i64 %t3388, 31
  %t3390 = icmp ne i64 %t3389, 0
  %t3391 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3392 = load i32, ptr %t3391
  %t3393 = zext i32 %t3392 to i64
  %t3394 = trunc i64 %t3393 to i32
  %t3395 = shl i64 %t3393, %t3389
  %t3396 = trunc i64 %t3395 to i32
  %t3397 = lshr i64 %t3395, 32
  %t3398 = and i64 %t3397, 1
  %t3399 = icmp ne i64 %t3398, 0
  %t3400 = icmp slt i32 %t3396, 0
  %t3401 = xor i1 %t3400, %t3399
  %t3402 = icmp eq i64 %t3389, 1
  %t3403 = and i1 %t3402, %t3401
  %t3404 = icmp eq i32 %t3396, 0
  %t3405 = icmp slt i32 %t3396, 0
  %t3406 = trunc i32 %t3396 to i8
  %t3407 = call i8 @llvm.ctpop.i8(i8 %t3406)
  %t3408 = and i8 %t3407, 1
  %t3409 = icmp eq i8 %t3408, 0
  %t3410 = load i64, ptr %t2
  %t3411 = load i64, ptr %t2
  %t3412 = and i64 %t3411, -2246
  %t3413 = select i1 %t3404, i64 64, i64 0
  %t3414 = select i1 %t3405, i64 128, i64 0
  %t3415 = select i1 %t3403, i64 2048, i64 0
  %t3416 = select i1 %t3409, i64 4, i64 0
  %t3417 = or i64 %t3413, %t3414
  %t3418 = or i64 %t3417, %t3415
  %t3419 = or i64 %t3418, %t3416
  %t3420 = select i1 %t3399, i64 1, i64 0
  %t3421 = or i64 %t3419, %t3420
  %t3422 = or i64 %t3421, %t3412
  store i64 %t3422, ptr %t2
  %t3423 = load i64, ptr %t2
  %t3424 = select i1 %t3390, i64 %t3423, i64 %t3410
  store i64 %t3424, ptr %t2
  %t3425 = zext i32 %t3396 to i64
  %t3426 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3427 = and i64 %t3425, 4294967295
  store i64 %t3427, ptr %t3426
  %t3428 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3429 = load i32, ptr %t3428
  %t3430 = zext i32 %t3429 to i64
  %t3431 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3432 = load i32, ptr %t3431
  %t3433 = zext i32 %t3432 to i64
  %t3434 = trunc i64 %t3430 to i32
  %t3435 = trunc i64 %t3433 to i32
  %t3436 = or i32 %t3434, %t3435
  %t3437 = icmp eq i32 %t3436, 0
  %t3438 = icmp slt i32 %t3436, 0
  %t3439 = icmp eq i1 true, false
  %t3440 = icmp eq i1 true, false
  %t3441 = trunc i32 %t3436 to i8
  %t3442 = call i8 @llvm.ctpop.i8(i8 %t3441)
  %t3443 = and i8 %t3442, 1
  %t3444 = icmp eq i8 %t3443, 0
  %t3445 = load i64, ptr %t2
  %t3446 = and i64 %t3445, -2246
  %t3447 = select i1 %t3437, i64 64, i64 0
  %t3448 = select i1 %t3438, i64 128, i64 0
  %t3449 = select i1 %t3440, i64 2048, i64 0
  %t3450 = select i1 %t3444, i64 4, i64 0
  %t3451 = or i64 %t3447, %t3448
  %t3452 = or i64 %t3451, %t3449
  %t3453 = or i64 %t3452, %t3450
  %t3454 = select i1 %t3439, i64 1, i64 0
  %t3455 = or i64 %t3453, %t3454
  %t3456 = or i64 %t3455, %t3446
  store i64 %t3456, ptr %t2
  %t3457 = zext i32 %t3436 to i64
  %t3458 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3459 = and i64 %t3457, 4294967295
  store i64 %t3459, ptr %t3458
  %t3460 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3461 = load i8, ptr %t3460
  %t3462 = zext i8 %t3461 to i64
  %t3463 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3464 = and i64 %t3462, 4294967295
  store i64 %t3464, ptr %t3463
  %t3465 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3466 = load i32, ptr %t3465
  %t3467 = zext i32 %t3466 to i64
  %t3468 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3469 = load i32, ptr %t3468
  %t3470 = zext i32 %t3469 to i64
  %t3471 = trunc i64 %t3467 to i32
  %t3472 = trunc i64 %t3470 to i32
  %t3473 = or i32 %t3471, %t3472
  %t3474 = icmp eq i32 %t3473, 0
  %t3475 = icmp slt i32 %t3473, 0
  %t3476 = icmp eq i1 true, false
  %t3477 = icmp eq i1 true, false
  %t3478 = trunc i32 %t3473 to i8
  %t3479 = call i8 @llvm.ctpop.i8(i8 %t3478)
  %t3480 = and i8 %t3479, 1
  %t3481 = icmp eq i8 %t3480, 0
  %t3482 = load i64, ptr %t2
  %t3483 = and i64 %t3482, -2246
  %t3484 = select i1 %t3474, i64 64, i64 0
  %t3485 = select i1 %t3475, i64 128, i64 0
  %t3486 = select i1 %t3477, i64 2048, i64 0
  %t3487 = select i1 %t3481, i64 4, i64 0
  %t3488 = or i64 %t3484, %t3485
  %t3489 = or i64 %t3488, %t3486
  %t3490 = or i64 %t3489, %t3487
  %t3491 = select i1 %t3476, i64 1, i64 0
  %t3492 = or i64 %t3490, %t3491
  %t3493 = or i64 %t3492, %t3483
  store i64 %t3493, ptr %t2
  %t3494 = zext i32 %t3473 to i64
  %t3495 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3496 = and i64 %t3494, 4294967295
  store i64 %t3496, ptr %t3495
  %t3497 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3498 = load i8, ptr %t3497
  %t3499 = zext i8 %t3498 to i64
  %t3500 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3501 = and i64 %t3499, 4294967295
  store i64 %t3501, ptr %t3500
  %t3502 = add i64 0, 3
  %t3503 = and i64 %t3502, 31
  %t3504 = icmp ne i64 %t3503, 0
  %t3505 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3506 = load i32, ptr %t3505
  %t3507 = zext i32 %t3506 to i64
  %t3508 = trunc i64 %t3507 to i32
  %t3509 = shl i64 %t3507, %t3503
  %t3510 = trunc i64 %t3509 to i32
  %t3511 = lshr i64 %t3509, 32
  %t3512 = and i64 %t3511, 1
  %t3513 = icmp ne i64 %t3512, 0
  %t3514 = icmp slt i32 %t3510, 0
  %t3515 = xor i1 %t3514, %t3513
  %t3516 = icmp eq i64 %t3503, 1
  %t3517 = and i1 %t3516, %t3515
  %t3518 = icmp eq i32 %t3510, 0
  %t3519 = icmp slt i32 %t3510, 0
  %t3520 = trunc i32 %t3510 to i8
  %t3521 = call i8 @llvm.ctpop.i8(i8 %t3520)
  %t3522 = and i8 %t3521, 1
  %t3523 = icmp eq i8 %t3522, 0
  %t3524 = load i64, ptr %t2
  %t3525 = load i64, ptr %t2
  %t3526 = and i64 %t3525, -2246
  %t3527 = select i1 %t3518, i64 64, i64 0
  %t3528 = select i1 %t3519, i64 128, i64 0
  %t3529 = select i1 %t3517, i64 2048, i64 0
  %t3530 = select i1 %t3523, i64 4, i64 0
  %t3531 = or i64 %t3527, %t3528
  %t3532 = or i64 %t3531, %t3529
  %t3533 = or i64 %t3532, %t3530
  %t3534 = select i1 %t3513, i64 1, i64 0
  %t3535 = or i64 %t3533, %t3534
  %t3536 = or i64 %t3535, %t3526
  store i64 %t3536, ptr %t2
  %t3537 = load i64, ptr %t2
  %t3538 = select i1 %t3504, i64 %t3537, i64 %t3524
  store i64 %t3538, ptr %t2
  %t3539 = zext i32 %t3510 to i64
  %t3540 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3541 = and i64 %t3539, 4294967295
  store i64 %t3541, ptr %t3540
  %t3542 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3543 = load i32, ptr %t3542
  %t3544 = zext i32 %t3543 to i64
  %t3545 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3546 = load i32, ptr %t3545
  %t3547 = zext i32 %t3546 to i64
  %t3548 = trunc i64 %t3544 to i32
  %t3549 = trunc i64 %t3547 to i32
  %t3550 = or i32 %t3548, %t3549
  %t3551 = icmp eq i32 %t3550, 0
  %t3552 = icmp slt i32 %t3550, 0
  %t3553 = icmp eq i1 true, false
  %t3554 = icmp eq i1 true, false
  %t3555 = trunc i32 %t3550 to i8
  %t3556 = call i8 @llvm.ctpop.i8(i8 %t3555)
  %t3557 = and i8 %t3556, 1
  %t3558 = icmp eq i8 %t3557, 0
  %t3559 = load i64, ptr %t2
  %t3560 = and i64 %t3559, -2246
  %t3561 = select i1 %t3551, i64 64, i64 0
  %t3562 = select i1 %t3552, i64 128, i64 0
  %t3563 = select i1 %t3554, i64 2048, i64 0
  %t3564 = select i1 %t3558, i64 4, i64 0
  %t3565 = or i64 %t3561, %t3562
  %t3566 = or i64 %t3565, %t3563
  %t3567 = or i64 %t3566, %t3564
  %t3568 = select i1 %t3553, i64 1, i64 0
  %t3569 = or i64 %t3567, %t3568
  %t3570 = or i64 %t3569, %t3560
  store i64 %t3570, ptr %t2
  %t3571 = zext i32 %t3550 to i64
  %t3572 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3573 = and i64 %t3571, 4294967295
  store i64 %t3573, ptr %t3572
  %t3574 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3575 = load i8, ptr %t3574
  %t3576 = zext i8 %t3575 to i64
  %t3577 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3578 = and i64 %t3576, 4294967295
  store i64 %t3578, ptr %t3577
  %t3579 = add i64 0, 4
  %t3580 = and i64 %t3579, 31
  %t3581 = icmp ne i64 %t3580, 0
  %t3582 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3583 = load i32, ptr %t3582
  %t3584 = zext i32 %t3583 to i64
  %t3585 = trunc i64 %t3584 to i32
  %t3586 = shl i64 %t3584, %t3580
  %t3587 = trunc i64 %t3586 to i32
  %t3588 = lshr i64 %t3586, 32
  %t3589 = and i64 %t3588, 1
  %t3590 = icmp ne i64 %t3589, 0
  %t3591 = icmp slt i32 %t3587, 0
  %t3592 = xor i1 %t3591, %t3590
  %t3593 = icmp eq i64 %t3580, 1
  %t3594 = and i1 %t3593, %t3592
  %t3595 = icmp eq i32 %t3587, 0
  %t3596 = icmp slt i32 %t3587, 0
  %t3597 = trunc i32 %t3587 to i8
  %t3598 = call i8 @llvm.ctpop.i8(i8 %t3597)
  %t3599 = and i8 %t3598, 1
  %t3600 = icmp eq i8 %t3599, 0
  %t3601 = load i64, ptr %t2
  %t3602 = load i64, ptr %t2
  %t3603 = and i64 %t3602, -2246
  %t3604 = select i1 %t3595, i64 64, i64 0
  %t3605 = select i1 %t3596, i64 128, i64 0
  %t3606 = select i1 %t3594, i64 2048, i64 0
  %t3607 = select i1 %t3600, i64 4, i64 0
  %t3608 = or i64 %t3604, %t3605
  %t3609 = or i64 %t3608, %t3606
  %t3610 = or i64 %t3609, %t3607
  %t3611 = select i1 %t3590, i64 1, i64 0
  %t3612 = or i64 %t3610, %t3611
  %t3613 = or i64 %t3612, %t3603
  store i64 %t3613, ptr %t2
  %t3614 = load i64, ptr %t2
  %t3615 = select i1 %t3581, i64 %t3614, i64 %t3601
  store i64 %t3615, ptr %t2
  %t3616 = zext i32 %t3587 to i64
  %t3617 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3618 = and i64 %t3616, 4294967295
  store i64 %t3618, ptr %t3617
  %t3619 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3620 = load i32, ptr %t3619
  %t3621 = zext i32 %t3620 to i64
  %t3622 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3623 = load i32, ptr %t3622
  %t3624 = zext i32 %t3623 to i64
  %t3625 = trunc i64 %t3621 to i32
  %t3626 = trunc i64 %t3624 to i32
  %t3627 = or i32 %t3625, %t3626
  %t3628 = icmp eq i32 %t3627, 0
  %t3629 = icmp slt i32 %t3627, 0
  %t3630 = icmp eq i1 true, false
  %t3631 = icmp eq i1 true, false
  %t3632 = trunc i32 %t3627 to i8
  %t3633 = call i8 @llvm.ctpop.i8(i8 %t3632)
  %t3634 = and i8 %t3633, 1
  %t3635 = icmp eq i8 %t3634, 0
  %t3636 = load i64, ptr %t2
  %t3637 = and i64 %t3636, -2246
  %t3638 = select i1 %t3628, i64 64, i64 0
  %t3639 = select i1 %t3629, i64 128, i64 0
  %t3640 = select i1 %t3631, i64 2048, i64 0
  %t3641 = select i1 %t3635, i64 4, i64 0
  %t3642 = or i64 %t3638, %t3639
  %t3643 = or i64 %t3642, %t3640
  %t3644 = or i64 %t3643, %t3641
  %t3645 = select i1 %t3630, i64 1, i64 0
  %t3646 = or i64 %t3644, %t3645
  %t3647 = or i64 %t3646, %t3637
  store i64 %t3647, ptr %t2
  %t3648 = zext i32 %t3627 to i64
  %t3649 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3650 = and i64 %t3648, 4294967295
  store i64 %t3650, ptr %t3649
  %t3651 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3652 = load i32, ptr %t3651
  %t3653 = zext i32 %t3652 to i64
  %t3654 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3655 = and i64 %t3653, 4294967295
  store i64 %t3655, ptr %t3654
  %t3656 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3657 = load i32, ptr %t3656
  %t3658 = zext i32 %t3657 to i64
  %t3659 = add i64 0, 4095
  %t3660 = trunc i64 %t3658 to i32
  %t3661 = trunc i64 %t3659 to i32
  %t3662 = and i32 %t3660, %t3661
  %t3663 = icmp eq i32 %t3662, 0
  %t3664 = icmp slt i32 %t3662, 0
  %t3665 = icmp eq i1 true, false
  %t3666 = icmp eq i1 true, false
  %t3667 = trunc i32 %t3662 to i8
  %t3668 = call i8 @llvm.ctpop.i8(i8 %t3667)
  %t3669 = and i8 %t3668, 1
  %t3670 = icmp eq i8 %t3669, 0
  %t3671 = load i64, ptr %t2
  %t3672 = and i64 %t3671, -2246
  %t3673 = select i1 %t3663, i64 64, i64 0
  %t3674 = select i1 %t3664, i64 128, i64 0
  %t3675 = select i1 %t3666, i64 2048, i64 0
  %t3676 = select i1 %t3670, i64 4, i64 0
  %t3677 = or i64 %t3673, %t3674
  %t3678 = or i64 %t3677, %t3675
  %t3679 = or i64 %t3678, %t3676
  %t3680 = select i1 %t3665, i64 1, i64 0
  %t3681 = or i64 %t3679, %t3680
  %t3682 = or i64 %t3681, %t3672
  store i64 %t3682, ptr %t2
  %t3683 = zext i32 %t3662 to i64
  %t3684 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3685 = and i64 %t3683, 4294967295
  store i64 %t3685, ptr %t3684
  %t3686 = add i64 0, 4202562
  %t3687 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3688 = and i64 %t3686, 4294967295
  store i64 %t3688, ptr %t3687
  %t3689 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t3690 = load i64, ptr %t3689
  %t3691 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t3692 = load i64, ptr %t3691
  %t3693 = sub i64 %t3692, 8
  %t3694 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t3693, ptr %t3694
  %t3695 = add i64 0, 8
  %t3696 = call ptr @x64_store_addr(ptr %st, i64 %t3693, i64 %t3695)
  call void @__x64_perm_write(i64 %t3693, i64 %t3695)
  %t3697 = add i64 0, 4199637
  store volatile i64 %t3697, ptr %t3696, align 1
  %t3698 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t3697, ptr %t3698
  %t3699 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t3699
  call void @x64_000000000040104b_orec(ptr %st)
  %t3700 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t3690, ptr %t3700
  %t3701 = add i64 0, 287454020
  %t3702 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3703 = and i64 %t3701, 4294967295
  store i64 %t3703, ptr %t3702
  %t3704 = add i64 0, 18446744071704110677
  %t3705 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3706 = and i64 %t3704, 4294967295
  store i64 %t3706, ptr %t3705
  %t3707 = add i64 0, 18446744071724322287
  %t3708 = add i64 0, 4206688
  %t3709 = add i64 0, 4
  %t3710 = call ptr @x64_store_addr(ptr %st, i64 %t3708, i64 %t3709)
  call void @__x64_perm_write(i64 %t3708, i64 %t3709)
  %t3711 = trunc i64 %t3707 to i32
  store volatile i32 %t3711, ptr %t3710, align 1
  %t3712 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3713 = load i32, ptr %t3712
  %t3714 = zext i32 %t3713 to i64
  %t3715 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3716 = load i32, ptr %t3715
  %t3717 = zext i32 %t3716 to i64
  %t3718 = trunc i64 %t3714 to i32
  %t3719 = trunc i64 %t3717 to i32
  %t3720 = sub i32 %t3718, %t3719
  %t3721 = icmp ult i32 %t3718, %t3719
  %t3722 = icmp eq i32 %t3720, 0
  %t3723 = icmp slt i32 %t3720, 0
  %t3724 = xor i32 %t3718, %t3719
  %t3725 = xor i32 %t3718, %t3720
  %t3726 = and i32 %t3724, %t3725
  %t3727 = icmp slt i32 %t3726, 0
  %t3728 = trunc i32 %t3720 to i8
  %t3729 = call i8 @llvm.ctpop.i8(i8 %t3728)
  %t3730 = and i8 %t3729, 1
  %t3731 = icmp eq i8 %t3730, 0
  %t3732 = load i64, ptr %t2
  %t3733 = and i64 %t3732, -2246
  %t3734 = select i1 %t3722, i64 64, i64 0
  %t3735 = select i1 %t3723, i64 128, i64 0
  %t3736 = select i1 %t3727, i64 2048, i64 0
  %t3737 = select i1 %t3731, i64 4, i64 0
  %t3738 = or i64 %t3734, %t3735
  %t3739 = or i64 %t3738, %t3736
  %t3740 = or i64 %t3739, %t3737
  %t3741 = select i1 %t3721, i64 1, i64 0
  %t3742 = or i64 %t3740, %t3741
  %t3743 = or i64 %t3742, %t3733
  store i64 %t3743, ptr %t2
  fence seq_cst
  %t3744 = load i64, ptr %t2
  %t3745 = and i64 %t3744, 2048
  %t3746 = icmp ne i64 %t3745, 0
  %t3747 = zext i1 %t3746 to i64
  %t3748 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3749 = load i64, ptr %t3748
  %t3750 = and i64 %t3747, 255
  %t3751 = and i64 %t3749, 18446744073709551360
  %t3752 = or i64 %t3750, %t3751
  store i64 %t3752, ptr %t3748
  %t3753 = load i64, ptr %t2
  %t3754 = and i64 %t3753, 1
  %t3755 = icmp ne i64 %t3754, 0
  %t3756 = zext i1 %t3755 to i64
  %t3757 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3758 = load i64, ptr %t3757
  %t3759 = and i64 %t3756, 255
  %t3760 = and i64 %t3758, 18446744073709551360
  %t3761 = or i64 %t3759, %t3760
  store i64 %t3761, ptr %t3757
  %t3762 = load i64, ptr %t2
  %t3763 = and i64 %t3762, 64
  %t3764 = icmp ne i64 %t3763, 0
  %t3765 = zext i1 %t3764 to i64
  %t3766 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3767 = load i64, ptr %t3766
  %t3768 = and i64 %t3765, 255
  %t3769 = and i64 %t3767, 18446744073709551360
  %t3770 = or i64 %t3768, %t3769
  store i64 %t3770, ptr %t3766
  %t3771 = load i64, ptr %t2
  %t3772 = and i64 %t3771, 128
  %t3773 = icmp ne i64 %t3772, 0
  %t3774 = zext i1 %t3773 to i64
  %t3775 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3776 = load i64, ptr %t3775
  %t3777 = and i64 %t3774, 255
  %t3778 = and i64 %t3776, 18446744073709551360
  %t3779 = or i64 %t3777, %t3778
  store i64 %t3779, ptr %t3775
  %t3780 = load i64, ptr %t2
  %t3781 = and i64 %t3780, 4
  %t3782 = icmp ne i64 %t3781, 0
  %t3783 = zext i1 %t3782 to i64
  %t3784 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t3785 = load i64, ptr %t3784
  %t3786 = and i64 %t3783, 255
  %t3787 = and i64 %t3785, 18446744073709551360
  %t3788 = or i64 %t3786, %t3787
  store i64 %t3788, ptr %t3784
  %t3789 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 3
  %t3790 = load i64, ptr %t3789
  %t3791 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t3790, ptr %t3791
  %t3792 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t3793 = load i64, ptr %t3792
  %t3794 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t3793, ptr %t3794
  %t3795 = add i64 0, 4206688
  %t3796 = call ptr @x64_addr(i64 %t3795, i64 4)
  call void @__x64_perm_read(i64 %t3795, i64 4)
  %t3797 = load volatile i32, ptr %t3796, align 1
  %t3798 = zext i32 %t3797 to i64
  %t3799 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t3800 = and i64 %t3798, 4294967295
  store i64 %t3800, ptr %t3799
  %t3801 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t3802 = load i8, ptr %t3801
  %t3803 = zext i8 %t3802 to i64
  %t3804 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3805 = and i64 %t3803, 4294967295
  store i64 %t3805, ptr %t3804
  %t3806 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3807 = load i32, ptr %t3806
  %t3808 = zext i32 %t3807 to i64
  %t3809 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3810 = load i32, ptr %t3809
  %t3811 = zext i32 %t3810 to i64
  %t3812 = trunc i64 %t3808 to i32
  %t3813 = trunc i64 %t3811 to i32
  %t3814 = add i32 %t3812, %t3813
  %t3815 = icmp ult i32 %t3814, %t3812
  %t3816 = icmp eq i32 %t3814, 0
  %t3817 = icmp slt i32 %t3814, 0
  %t3818 = xor i32 %t3812, %t3814
  %t3819 = xor i32 %t3813, %t3814
  %t3820 = and i32 %t3818, %t3819
  %t3821 = icmp slt i32 %t3820, 0
  %t3822 = trunc i32 %t3814 to i8
  %t3823 = call i8 @llvm.ctpop.i8(i8 %t3822)
  %t3824 = and i8 %t3823, 1
  %t3825 = icmp eq i8 %t3824, 0
  %t3826 = load i64, ptr %t2
  %t3827 = and i64 %t3826, -2246
  %t3828 = select i1 %t3816, i64 64, i64 0
  %t3829 = select i1 %t3817, i64 128, i64 0
  %t3830 = select i1 %t3821, i64 2048, i64 0
  %t3831 = select i1 %t3825, i64 4, i64 0
  %t3832 = or i64 %t3828, %t3829
  %t3833 = or i64 %t3832, %t3830
  %t3834 = or i64 %t3833, %t3831
  %t3835 = select i1 %t3815, i64 1, i64 0
  %t3836 = or i64 %t3834, %t3835
  %t3837 = or i64 %t3836, %t3827
  store i64 %t3837, ptr %t2
  %t3838 = zext i32 %t3814 to i64
  %t3839 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3840 = and i64 %t3838, 4294967295
  store i64 %t3840, ptr %t3839
  %t3841 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3842 = load i8, ptr %t3841
  %t3843 = zext i8 %t3842 to i64
  %t3844 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3845 = and i64 %t3843, 4294967295
  store i64 %t3845, ptr %t3844
  %t3846 = add i64 0, 2
  %t3847 = and i64 %t3846, 31
  %t3848 = icmp ne i64 %t3847, 0
  %t3849 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3850 = load i32, ptr %t3849
  %t3851 = zext i32 %t3850 to i64
  %t3852 = trunc i64 %t3851 to i32
  %t3853 = shl i64 %t3851, %t3847
  %t3854 = trunc i64 %t3853 to i32
  %t3855 = lshr i64 %t3853, 32
  %t3856 = and i64 %t3855, 1
  %t3857 = icmp ne i64 %t3856, 0
  %t3858 = icmp slt i32 %t3854, 0
  %t3859 = xor i1 %t3858, %t3857
  %t3860 = icmp eq i64 %t3847, 1
  %t3861 = and i1 %t3860, %t3859
  %t3862 = icmp eq i32 %t3854, 0
  %t3863 = icmp slt i32 %t3854, 0
  %t3864 = trunc i32 %t3854 to i8
  %t3865 = call i8 @llvm.ctpop.i8(i8 %t3864)
  %t3866 = and i8 %t3865, 1
  %t3867 = icmp eq i8 %t3866, 0
  %t3868 = load i64, ptr %t2
  %t3869 = load i64, ptr %t2
  %t3870 = and i64 %t3869, -2246
  %t3871 = select i1 %t3862, i64 64, i64 0
  %t3872 = select i1 %t3863, i64 128, i64 0
  %t3873 = select i1 %t3861, i64 2048, i64 0
  %t3874 = select i1 %t3867, i64 4, i64 0
  %t3875 = or i64 %t3871, %t3872
  %t3876 = or i64 %t3875, %t3873
  %t3877 = or i64 %t3876, %t3874
  %t3878 = select i1 %t3857, i64 1, i64 0
  %t3879 = or i64 %t3877, %t3878
  %t3880 = or i64 %t3879, %t3870
  store i64 %t3880, ptr %t2
  %t3881 = load i64, ptr %t2
  %t3882 = select i1 %t3848, i64 %t3881, i64 %t3868
  store i64 %t3882, ptr %t2
  %t3883 = zext i32 %t3854 to i64
  %t3884 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3885 = and i64 %t3883, 4294967295
  store i64 %t3885, ptr %t3884
  %t3886 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3887 = load i32, ptr %t3886
  %t3888 = zext i32 %t3887 to i64
  %t3889 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 11
  %t3890 = load i32, ptr %t3889
  %t3891 = zext i32 %t3890 to i64
  %t3892 = trunc i64 %t3888 to i32
  %t3893 = trunc i64 %t3891 to i32
  %t3894 = or i32 %t3892, %t3893
  %t3895 = icmp eq i32 %t3894, 0
  %t3896 = icmp slt i32 %t3894, 0
  %t3897 = icmp eq i1 true, false
  %t3898 = icmp eq i1 true, false
  %t3899 = trunc i32 %t3894 to i8
  %t3900 = call i8 @llvm.ctpop.i8(i8 %t3899)
  %t3901 = and i8 %t3900, 1
  %t3902 = icmp eq i8 %t3901, 0
  %t3903 = load i64, ptr %t2
  %t3904 = and i64 %t3903, -2246
  %t3905 = select i1 %t3895, i64 64, i64 0
  %t3906 = select i1 %t3896, i64 128, i64 0
  %t3907 = select i1 %t3898, i64 2048, i64 0
  %t3908 = select i1 %t3902, i64 4, i64 0
  %t3909 = or i64 %t3905, %t3906
  %t3910 = or i64 %t3909, %t3907
  %t3911 = or i64 %t3910, %t3908
  %t3912 = select i1 %t3897, i64 1, i64 0
  %t3913 = or i64 %t3911, %t3912
  %t3914 = or i64 %t3913, %t3904
  store i64 %t3914, ptr %t2
  %t3915 = zext i32 %t3894 to i64
  %t3916 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3917 = and i64 %t3915, 4294967295
  store i64 %t3917, ptr %t3916
  %t3918 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3919 = load i8, ptr %t3918
  %t3920 = zext i8 %t3919 to i64
  %t3921 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3922 = and i64 %t3920, 4294967295
  store i64 %t3922, ptr %t3921
  %t3923 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3924 = load i32, ptr %t3923
  %t3925 = zext i32 %t3924 to i64
  %t3926 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 5
  %t3927 = load i32, ptr %t3926
  %t3928 = zext i32 %t3927 to i64
  %t3929 = trunc i64 %t3925 to i32
  %t3930 = trunc i64 %t3928 to i32
  %t3931 = or i32 %t3929, %t3930
  %t3932 = icmp eq i32 %t3931, 0
  %t3933 = icmp slt i32 %t3931, 0
  %t3934 = icmp eq i1 true, false
  %t3935 = icmp eq i1 true, false
  %t3936 = trunc i32 %t3931 to i8
  %t3937 = call i8 @llvm.ctpop.i8(i8 %t3936)
  %t3938 = and i8 %t3937, 1
  %t3939 = icmp eq i8 %t3938, 0
  %t3940 = load i64, ptr %t2
  %t3941 = and i64 %t3940, -2246
  %t3942 = select i1 %t3932, i64 64, i64 0
  %t3943 = select i1 %t3933, i64 128, i64 0
  %t3944 = select i1 %t3935, i64 2048, i64 0
  %t3945 = select i1 %t3939, i64 4, i64 0
  %t3946 = or i64 %t3942, %t3943
  %t3947 = or i64 %t3946, %t3944
  %t3948 = or i64 %t3947, %t3945
  %t3949 = select i1 %t3934, i64 1, i64 0
  %t3950 = or i64 %t3948, %t3949
  %t3951 = or i64 %t3950, %t3941
  store i64 %t3951, ptr %t2
  %t3952 = zext i32 %t3931 to i64
  %t3953 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t3954 = and i64 %t3952, 4294967295
  store i64 %t3954, ptr %t3953
  %t3955 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3956 = load i8, ptr %t3955
  %t3957 = zext i8 %t3956 to i64
  %t3958 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3959 = and i64 %t3957, 4294967295
  store i64 %t3959, ptr %t3958
  %t3960 = add i64 0, 3
  %t3961 = and i64 %t3960, 31
  %t3962 = icmp ne i64 %t3961, 0
  %t3963 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3964 = load i32, ptr %t3963
  %t3965 = zext i32 %t3964 to i64
  %t3966 = trunc i64 %t3965 to i32
  %t3967 = shl i64 %t3965, %t3961
  %t3968 = trunc i64 %t3967 to i32
  %t3969 = lshr i64 %t3967, 32
  %t3970 = and i64 %t3969, 1
  %t3971 = icmp ne i64 %t3970, 0
  %t3972 = icmp slt i32 %t3968, 0
  %t3973 = xor i1 %t3972, %t3971
  %t3974 = icmp eq i64 %t3961, 1
  %t3975 = and i1 %t3974, %t3973
  %t3976 = icmp eq i32 %t3968, 0
  %t3977 = icmp slt i32 %t3968, 0
  %t3978 = trunc i32 %t3968 to i8
  %t3979 = call i8 @llvm.ctpop.i8(i8 %t3978)
  %t3980 = and i8 %t3979, 1
  %t3981 = icmp eq i8 %t3980, 0
  %t3982 = load i64, ptr %t2
  %t3983 = load i64, ptr %t2
  %t3984 = and i64 %t3983, -2246
  %t3985 = select i1 %t3976, i64 64, i64 0
  %t3986 = select i1 %t3977, i64 128, i64 0
  %t3987 = select i1 %t3975, i64 2048, i64 0
  %t3988 = select i1 %t3981, i64 4, i64 0
  %t3989 = or i64 %t3985, %t3986
  %t3990 = or i64 %t3989, %t3987
  %t3991 = or i64 %t3990, %t3988
  %t3992 = select i1 %t3971, i64 1, i64 0
  %t3993 = or i64 %t3991, %t3992
  %t3994 = or i64 %t3993, %t3984
  store i64 %t3994, ptr %t2
  %t3995 = load i64, ptr %t2
  %t3996 = select i1 %t3962, i64 %t3995, i64 %t3982
  store i64 %t3996, ptr %t2
  %t3997 = zext i32 %t3968 to i64
  %t3998 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t3999 = and i64 %t3997, 4294967295
  store i64 %t3999, ptr %t3998
  %t4000 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4001 = load i32, ptr %t4000
  %t4002 = zext i32 %t4001 to i64
  %t4003 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t4004 = load i32, ptr %t4003
  %t4005 = zext i32 %t4004 to i64
  %t4006 = trunc i64 %t4002 to i32
  %t4007 = trunc i64 %t4005 to i32
  %t4008 = or i32 %t4006, %t4007
  %t4009 = icmp eq i32 %t4008, 0
  %t4010 = icmp slt i32 %t4008, 0
  %t4011 = icmp eq i1 true, false
  %t4012 = icmp eq i1 true, false
  %t4013 = trunc i32 %t4008 to i8
  %t4014 = call i8 @llvm.ctpop.i8(i8 %t4013)
  %t4015 = and i8 %t4014, 1
  %t4016 = icmp eq i8 %t4015, 0
  %t4017 = load i64, ptr %t2
  %t4018 = and i64 %t4017, -2246
  %t4019 = select i1 %t4009, i64 64, i64 0
  %t4020 = select i1 %t4010, i64 128, i64 0
  %t4021 = select i1 %t4012, i64 2048, i64 0
  %t4022 = select i1 %t4016, i64 4, i64 0
  %t4023 = or i64 %t4019, %t4020
  %t4024 = or i64 %t4023, %t4021
  %t4025 = or i64 %t4024, %t4022
  %t4026 = select i1 %t4011, i64 1, i64 0
  %t4027 = or i64 %t4025, %t4026
  %t4028 = or i64 %t4027, %t4018
  store i64 %t4028, ptr %t2
  %t4029 = zext i32 %t4008 to i64
  %t4030 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4031 = and i64 %t4029, 4294967295
  store i64 %t4031, ptr %t4030
  %t4032 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4033 = load i8, ptr %t4032
  %t4034 = zext i8 %t4033 to i64
  %t4035 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4036 = and i64 %t4034, 4294967295
  store i64 %t4036, ptr %t4035
  %t4037 = add i64 0, 4
  %t4038 = and i64 %t4037, 31
  %t4039 = icmp ne i64 %t4038, 0
  %t4040 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4041 = load i32, ptr %t4040
  %t4042 = zext i32 %t4041 to i64
  %t4043 = trunc i64 %t4042 to i32
  %t4044 = shl i64 %t4042, %t4038
  %t4045 = trunc i64 %t4044 to i32
  %t4046 = lshr i64 %t4044, 32
  %t4047 = and i64 %t4046, 1
  %t4048 = icmp ne i64 %t4047, 0
  %t4049 = icmp slt i32 %t4045, 0
  %t4050 = xor i1 %t4049, %t4048
  %t4051 = icmp eq i64 %t4038, 1
  %t4052 = and i1 %t4051, %t4050
  %t4053 = icmp eq i32 %t4045, 0
  %t4054 = icmp slt i32 %t4045, 0
  %t4055 = trunc i32 %t4045 to i8
  %t4056 = call i8 @llvm.ctpop.i8(i8 %t4055)
  %t4057 = and i8 %t4056, 1
  %t4058 = icmp eq i8 %t4057, 0
  %t4059 = load i64, ptr %t2
  %t4060 = load i64, ptr %t2
  %t4061 = and i64 %t4060, -2246
  %t4062 = select i1 %t4053, i64 64, i64 0
  %t4063 = select i1 %t4054, i64 128, i64 0
  %t4064 = select i1 %t4052, i64 2048, i64 0
  %t4065 = select i1 %t4058, i64 4, i64 0
  %t4066 = or i64 %t4062, %t4063
  %t4067 = or i64 %t4066, %t4064
  %t4068 = or i64 %t4067, %t4065
  %t4069 = select i1 %t4048, i64 1, i64 0
  %t4070 = or i64 %t4068, %t4069
  %t4071 = or i64 %t4070, %t4061
  store i64 %t4071, ptr %t2
  %t4072 = load i64, ptr %t2
  %t4073 = select i1 %t4039, i64 %t4072, i64 %t4059
  store i64 %t4073, ptr %t2
  %t4074 = zext i32 %t4045 to i64
  %t4075 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4076 = and i64 %t4074, 4294967295
  store i64 %t4076, ptr %t4075
  %t4077 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4078 = load i32, ptr %t4077
  %t4079 = zext i32 %t4078 to i64
  %t4080 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4081 = load i32, ptr %t4080
  %t4082 = zext i32 %t4081 to i64
  %t4083 = trunc i64 %t4079 to i32
  %t4084 = trunc i64 %t4082 to i32
  %t4085 = or i32 %t4083, %t4084
  %t4086 = icmp eq i32 %t4085, 0
  %t4087 = icmp slt i32 %t4085, 0
  %t4088 = icmp eq i1 true, false
  %t4089 = icmp eq i1 true, false
  %t4090 = trunc i32 %t4085 to i8
  %t4091 = call i8 @llvm.ctpop.i8(i8 %t4090)
  %t4092 = and i8 %t4091, 1
  %t4093 = icmp eq i8 %t4092, 0
  %t4094 = load i64, ptr %t2
  %t4095 = and i64 %t4094, -2246
  %t4096 = select i1 %t4086, i64 64, i64 0
  %t4097 = select i1 %t4087, i64 128, i64 0
  %t4098 = select i1 %t4089, i64 2048, i64 0
  %t4099 = select i1 %t4093, i64 4, i64 0
  %t4100 = or i64 %t4096, %t4097
  %t4101 = or i64 %t4100, %t4098
  %t4102 = or i64 %t4101, %t4099
  %t4103 = select i1 %t4088, i64 1, i64 0
  %t4104 = or i64 %t4102, %t4103
  %t4105 = or i64 %t4104, %t4095
  store i64 %t4105, ptr %t2
  %t4106 = zext i32 %t4085 to i64
  %t4107 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4108 = and i64 %t4106, 4294967295
  store i64 %t4108, ptr %t4107
  %t4109 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t4110 = load i32, ptr %t4109
  %t4111 = zext i32 %t4110 to i64
  %t4112 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t4113 = and i64 %t4111, 4294967295
  store i64 %t4113, ptr %t4112
  %t4114 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4115 = load i32, ptr %t4114
  %t4116 = zext i32 %t4115 to i64
  %t4117 = add i64 0, 4095
  %t4118 = trunc i64 %t4116 to i32
  %t4119 = trunc i64 %t4117 to i32
  %t4120 = and i32 %t4118, %t4119
  %t4121 = icmp eq i32 %t4120, 0
  %t4122 = icmp slt i32 %t4120, 0
  %t4123 = icmp eq i1 true, false
  %t4124 = icmp eq i1 true, false
  %t4125 = trunc i32 %t4120 to i8
  %t4126 = call i8 @llvm.ctpop.i8(i8 %t4125)
  %t4127 = and i8 %t4126, 1
  %t4128 = icmp eq i8 %t4127, 0
  %t4129 = load i64, ptr %t2
  %t4130 = and i64 %t4129, -2246
  %t4131 = select i1 %t4121, i64 64, i64 0
  %t4132 = select i1 %t4122, i64 128, i64 0
  %t4133 = select i1 %t4124, i64 2048, i64 0
  %t4134 = select i1 %t4128, i64 4, i64 0
  %t4135 = or i64 %t4131, %t4132
  %t4136 = or i64 %t4135, %t4133
  %t4137 = or i64 %t4136, %t4134
  %t4138 = select i1 %t4123, i64 1, i64 0
  %t4139 = or i64 %t4137, %t4138
  %t4140 = or i64 %t4139, %t4130
  store i64 %t4140, ptr %t2
  %t4141 = zext i32 %t4120 to i64
  %t4142 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4143 = and i64 %t4141, 4294967295
  store i64 %t4143, ptr %t4142
  %t4144 = add i64 0, 4202574
  %t4145 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t4146 = and i64 %t4144, 4294967295
  store i64 %t4146, ptr %t4145
  %t4147 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t4148 = load i64, ptr %t4147
  %t4149 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t4150 = load i64, ptr %t4149
  %t4151 = sub i64 %t4150, 8
  %t4152 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t4151, ptr %t4152
  %t4153 = add i64 0, 8
  %t4154 = call ptr @x64_store_addr(ptr %st, i64 %t4151, i64 %t4153)
  call void @__x64_perm_write(i64 %t4151, i64 %t4153)
  %t4155 = add i64 0, 4199761
  store volatile i64 %t4155, ptr %t4154, align 1
  %t4156 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t4155, ptr %t4156
  %t4157 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 4198475, ptr %t4157
  call void @x64_000000000040104b_orec(ptr %st)
  %t4158 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  store i64 %t4148, ptr %t4158
  %t4159 = add i64 0, 60
  %t4160 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t4161 = and i64 %t4159, 4294967295
  store i64 %t4161, ptr %t4160
  %t4162 = add i64 0, 42
  %t4163 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t4164 = and i64 %t4162, 4294967295
  store i64 %t4164, ptr %t4163
  %t4165 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t4166 = load i64, ptr %t4165
  %t4167 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t4168 = load i64, ptr %t4167
  %t4169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t4170 = load i64, ptr %t4169
  %t4171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t4172 = load i64, ptr %t4171
  %t4173 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 10
  %t4174 = load i64, ptr %t4173
  %t4175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 8
  %t4176 = load i64, ptr %t4175
  %t4177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 9
  %t4178 = load i64, ptr %t4177
  %t4179 = call i64 @__x64_syscall(ptr %st, i64 %t4166, i64 %t4168, i64 %t4170, i64 %t4172, i64 %t4174, i64 %t4176, i64 %t4178)
  %t4180 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t4179, ptr %t4180
  call void @__x64_trap(i64 4199773, i64 1)
  unreachable
}
declare i64 @x64_program_abi()
declare i64 @x64_win_add(i64 %base, i64 %ptr, i64 %size)
declare ptr @x64_win_find(i64 %addr, i64 %width) noinline
declare ptr @x64_addr(i64 %addr, i64 %width)
declare i64 @x64_probe(i64 %addr, i64 %width)
declare i64 @x64_state_seg_base(ptr %st, i64 %which)
declare void @x64_state_set_seg_base(ptr %st, i64 %which, i64 %base)
declare void @x64_check_range(i64 %addr, i64 %len)
declare ptr @x64_store_addr(ptr %st, i64 %addr, i64 %width)
declare void @x64_load_image()
declare void @x64_apply_relocs()
declare void @x64_apply_ifuncs()
declare void @__x64_call(i64 %target, ptr %st)
declare void @x64_init_module(i64 %mod)
declare void @x64_fini_module(i64 %mod)
declare void @x64_init_program()
declare void @x64_fini_program()
declare void @x64_0000000000401000_oputc(ptr %st)
declare void @x64_0000000000401019_ohex(ptr %st)
declare void @x64_000000000040104b_orec(ptr %st)
declare i64 @_start() #0
declare void @x64_dispatch_addr.()
declare void @x64_win_add.()
