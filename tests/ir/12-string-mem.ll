; x64lang M2 -- x86-64 machine code lifted to LLVM IR
; program: build/fixtures/strcov
; module 0: strcov at 0x0000000000400000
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
@x64_image_entry = global i64 4198621, align 8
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
@x64_mod_name_0 = private unnamed_addr constant [7 x i8] c"\73\74\72\63\6f\76\00", align 1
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
@x64_diag_name_0 = private unnamed_addr constant [5 x i8] c"\66\6f\6c\64\00", align 1
@x64_diag_name_1 = private unnamed_addr constant [5 x i8] c"\66\69\6c\6c\00", align 1
@x64_diag_name_2 = private unnamed_addr constant [10 x i8] c"\72\65\73\65\74\5f\73\72\63\00", align 1
@x64_diag_name_3 = private unnamed_addr constant [4 x i8] c"\72\65\63\00", align 1
@x64_diag_name_4 = private unnamed_addr constant [7 x i8] c"\5f\73\74\61\72\74\00", align 1
@x64_diag_fn_count = global i64 5, align 8
@x64_diag_fn_addr = global [5 x i64] [i64 4198400, i64 4198452, i64 4198477, i64 4198512, i64 4198621], align 8
@x64_diag_fn_size = global [5 x i64] [i64 52, i64 25, i64 35, i64 109, i64 3146], align 8
@x64_diag_fn_name = global [5 x ptr] [ptr @x64_diag_name_0, ptr @x64_diag_name_1, ptr @x64_diag_name_2, ptr @x64_diag_name_3, ptr @x64_diag_name_4], align 8

; M3 ABI 3: the program half of the version probe.
@x64_img_0_0 = private unnamed_addr constant [436 x i8] c"\7f\45\4c\46\02\01\01\00\00\00\00\00\00\00\00\00\02\00\3e\00\01\00\00\00\dd\10\40\00\00\00\00\00\40\00\00\00\00\00\00\00\48\22\00\00\00\00\00\00\00\00\00\00\40\00\38\00\06\00\40\00\09\00\08\00\01\00\00\00\04\00\00\00\00\00\00\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\40\00\00\00\00\00\b4\01\00\00\00\00\00\00\b4\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\05\00\00\00\00\10\00\00\00\00\00\00\00\10\40\00\00\00\00\00\00\10\40\00\00\00\00\00\27\0d\00\00\00\00\00\00\27\0d\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\04\00\00\00\00\20\00\00\00\00\00\00\00\20\40\00\00\00\00\00\00\20\40\00\00\00\00\00\11\00\00\00\00\00\00\00\11\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\01\00\00\00\06\00\00\00\20\00\00\00\00\00\00\00\20\30\40\00\00\00\00\00\20\30\40\00\00\00\00\00\00\00\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00\10\00\00\00\00\00\00\04\00\00\00\04\00\00\00\90\01\00\00\00\00\00\00\90\01\40\00\00\00\00\00\90\01\40\00\00\00\00\00\24\00\00\00\00\00\00\00\24\00\00\00\00\00\00\00\04\00\00\00\00\00\00\00\51\e5\74\64\06\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00\00\00\00\00\04\00\00\00\14\00\00\00\03\00\00\00\47\4e\55\00\bd\fd\b6\a8\5d\66\9b\26\32\6e\48\a3\d7\68\b3\cb\f8\32\9e\3d", align 1
@x64_img_0_1 = private unnamed_addr constant [3367 x i8] c"\48\b8\25\23\22\84\e4\9c\f2\cb\85\f6\7e\25\48\89\fa\48\63\f6\48\01\f7\48\89\c1\48\c1\e1\05\48\01\c8\0f\b6\0a\0f\b6\c9\48\01\c8\48\83\c2\01\48\39\fa\75\e4\c3\85\f6\7e\14\48\89\f8\48\63\f6\48\01\f7\88\10\48\83\c0\01\48\39\f8\75\f5\c3\b8\00\00\00\00\8d\14\c5\00\00\00\00\31\c2\83\f2\01\48\63\c8\88\91\e0\30\40\00\83\c0\01\83\f8\40\75\e3\c3\48\8d\54\24\c8\48\8d\44\24\d7\48\89\f9\83\e1\0f\0f\b6\89\00\20\40\00\88\08\48\c1\ef\04\48\89\c1\48\83\e8\01\48\39\d1\75\e1\c6\44\24\d8\20\48\8d\44\24\e8\48\83\c2\10\48\89\f1\83\e1\0f\0f\b6\89\00\20\40\00\88\08\48\c1\ee\04\48\83\e8\01\48\39\d0\75\e4\c6\44\24\e9\0a\b8\01\00\00\00\48\8d\74\24\c8\ba\22\00\00\00\48\89\c7\0f\05\c3\41\54\55\53\e8\67\ff\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\3a\ff\ff\ff\48\8d\35\df\1f\00\00\48\8d\3d\98\1f\00\00\b9\10\00\00\00\fc\f3\a4\48\89\35\09\1f\00\00\48\89\3d\0a\1f\00\00\48\89\0d\0b\1f\00\00\be\14\00\00\00\bf\a0\30\40\00\e8\cc\fe\ff\ff\48\89\c6\bf\01\00\00\00\e8\2f\ff\ff\ff\48\8b\35\d8\1e\00\00\48\81\ee\e0\30\40\00\bf\02\00\00\00\e8\17\ff\ff\ff\48\8b\35\c8\1e\00\00\48\81\ee\a0\30\40\00\bf\03\00\00\00\e8\ff\fe\ff\ff\48\8b\35\b8\1e\00\00\bf\04\00\00\00\e8\ee\fe\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\9e\fe\ff\ff\48\8d\35\43\1f\00\00\48\8d\3d\fc\1e\00\00\48\83\c6\0f\48\83\c7\0f\b9\10\00\00\00\fd\f3\a4\fc\48\89\35\64\1e\00\00\48\89\3d\65\1e\00\00\be\14\00\00\00\bf\a0\30\40\00\e8\2e\fe\ff\ff\48\89\c6\bf\05\00\00\00\e8\91\fe\ff\ff\48\8b\35\3a\1e\00\00\48\81\ee\e0\30\40\00\bf\06\00\00\00\e8\79\fe\ff\ff\48\8b\35\2a\1e\00\00\48\81\ee\a0\30\40\00\bf\07\00\00\00\e8\61\fe\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\11\fe\ff\ff\48\8d\35\b6\1e\00\00\48\8d\3d\6f\1e\00\00\b9\08\00\00\00\f3\a4\48\89\3d\e1\1d\00\00\be\0c\00\00\00\bf\a0\30\40\00\e8\b2\fd\ff\ff\48\89\c6\bf\08\00\00\00\e8\15\fe\ff\ff\48\8b\35\be\1d\00\00\48\81\ee\a0\30\40\00\bf\09\00\00\00\e8\fd\fd\ff\ff\ba\00\00\00\00\be\10\00\00\00\bf\e0\30\40\00\e8\ad\fd\ff\ff\ba\10\00\00\00\be\08\00\00\00\bf\e0\30\40\00\e8\99\fd\ff\ff\c6\05\3e\1e\00\00\20\c6\05\38\1e\00\00\21\c6\05\32\1e\00\00\22\c6\05\2c\1e\00\00\23\c6\05\26\1e\00\00\24\c6\05\20\1e\00\00\25\c6\05\1a\1e\00\00\26\c6\05\14\1e\00\00\27\48\8d\35\06\1e\00\00\48\8d\3d\00\1e\00\00\b9\07\00\00\00\fc\f3\a4\48\89\3d\30\1d\00\00\be\0c\00\00\00\bf\e0\30\40\00\e8\01\fd\ff\ff\48\89\c6\bf\0a\00\00\00\e8\64\fd\ff\ff\48\8b\35\0d\1d\00\00\48\81\ee\e0\30\40\00\bf\0b\00\00\00\e8\4c\fd\ff\ff\c6\05\b5\1d\00\00\20\c6\05\af\1d\00\00\21\c6\05\a9\1d\00\00\22\c6\05\a3\1d\00\00\23\c6\05\9d\1d\00\00\24\c6\05\97\1d\00\00\25\c6\05\91\1d\00\00\26\c6\05\8b\1d\00\00\27\48\8d\35\83\1d\00\00\48\8d\3d\7d\1d\00\00\b9\07\00\00\00\fd\f3\a4\fc\48\89\3d\a6\1c\00\00\be\0c\00\00\00\bf\e0\30\40\00\e8\77\fc\ff\ff\48\89\c6\bf\0c\00\00\00\e8\da\fc\ff\ff\48\8b\35\83\1c\00\00\48\81\ee\e0\30\40\00\bf\0d\00\00\00\e8\c2\fc\ff\ff\e8\9a\fc\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\6d\fc\ff\ff\48\8d\35\12\1d\00\00\48\8d\3d\cb\1c\00\00\b9\03\00\00\00\fc\66\f3\a5\48\89\3d\3b\1c\00\00\be\0a\00\00\00\bf\a0\30\40\00\e8\0c\fc\ff\ff\48\89\c6\bf\0e\00\00\00\e8\6f\fc\ff\ff\48\8b\35\18\1c\00\00\48\81\ee\a0\30\40\00\bf\0f\00\00\00\e8\57\fc\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\07\fc\ff\ff\48\8d\35\ac\1c\00\00\48\8d\3d\65\1c\00\00\b9\02\00\00\00\f3\a5\48\89\3d\d7\1b\00\00\be\0a\00\00\00\bf\a0\30\40\00\e8\a8\fb\ff\ff\48\89\c6\bf\10\00\00\00\e8\0b\fc\ff\ff\48\8b\35\b4\1b\00\00\48\81\ee\a0\30\40\00\bf\11\00\00\00\e8\f3\fb\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\a3\fb\ff\ff\48\8d\35\48\1c\00\00\48\8d\3d\01\1c\00\00\b9\02\00\00\00\f3\48\a5\48\89\3d\72\1b\00\00\be\12\00\00\00\bf\a0\30\40\00\e8\43\fb\ff\ff\48\89\c6\bf\12\00\00\00\e8\a6\fb\ff\ff\48\8b\35\4f\1b\00\00\48\81\ee\a0\30\40\00\bf\13\00\00\00\e8\8e\fb\ff\ff\ba\ee\00\00\00\be\30\00\00\00\bf\a0\30\40\00\e8\3e\fb\ff\ff\48\8d\3d\a3\1b\00\00\b9\08\00\00\00\b8\a5\00\00\00\fc\f3\aa\48\89\3d\0f\1b\00\00\48\89\05\10\1b\00\00\be\0c\00\00\00\bf\a0\30\40\00\e8\d9\fa\ff\ff\48\89\c6\bf\14\00\00\00\e8\3c\fb\ff\ff\48\8b\35\e5\1a\00\00\48\81\ee\a0\30\40\00\bf\15\00\00\00\e8\24\fb\ff\ff\48\8b\35\d5\1a\00\00\bf\16\00\00\00\e8\13\fb\ff\ff\48\8d\3d\3c\1b\00\00\b9\03\00\00\00\b8\ef\be\00\00\66\f3\ab\48\89\3d\a8\1a\00\00\be\0a\00\00\00\bf\a0\30\40\00\e8\79\fa\ff\ff\48\89\c6\bf\17\00\00\00\e8\dc\fa\ff\ff\48\8b\35\85\1a\00\00\48\81\ee\a0\30\40\00\bf\18\00\00\00\e8\c4\fa\ff\ff\48\8d\3d\ed\1a\00\00\b9\02\00\00\00\b8\78\56\34\12\f3\ab\48\89\3d\5a\1a\00\00\be\0a\00\00\00\bf\a0\30\40\00\e8\2b\fa\ff\ff\48\89\c6\bf\19\00\00\00\e8\8e\fa\ff\ff\48\8b\35\37\1a\00\00\48\81\ee\a0\30\40\00\bf\1a\00\00\00\e8\76\fa\ff\ff\48\8d\3d\9f\1a\00\00\b9\02\00\00\00\48\b8\08\07\06\05\04\03\02\01\f3\48\ab\48\89\3d\06\1a\00\00\be\12\00\00\00\bf\a0\30\40\00\e8\d7\f9\ff\ff\48\89\c6\bf\1b\00\00\00\e8\3a\fa\ff\ff\48\8b\35\e3\19\00\00\48\81\ee\a0\30\40\00\bf\1c\00\00\00\e8\22\fa\ff\ff\e8\fa\f9\ff\ff\48\8d\35\86\1a\00\00\b9\04\00\00\00\48\b8\00\00\00\00\00\00\ad\de\fc\f3\ac\48\89\35\ad\19\00\00\48\89\05\ae\19\00\00\48\8b\35\9f\19\00\00\48\81\ee\e0\30\40\00\bf\1d\00\00\00\e8\de\f9\ff\ff\48\8b\35\8f\19\00\00\bf\1e\00\00\00\e8\cd\f9\ff\ff\48\8d\35\36\1a\00\00\b9\02\00\00\00\48\b8\ff\ff\ff\ff\ff\ff\ff\ff\f3\ad\48\89\35\5e\19\00\00\48\89\05\5f\19\00\00\48\8b\35\50\19\00\00\48\81\ee\e0\30\40\00\bf\1f\00\00\00\e8\8f\f9\ff\ff\48\8b\35\40\19\00\00\bf\20\00\00\00\e8\7e\f9\ff\ff\48\8d\35\e7\19\00\00\b9\02\00\00\00\f3\48\ad\48\89\35\18\19\00\00\48\89\05\19\19\00\00\48\8b\35\0a\19\00\00\48\81\ee\e0\30\40\00\bf\21\00\00\00\e8\49\f9\ff\ff\48\8b\35\fa\18\00\00\bf\22\00\00\00\e8\38\f9\ff\ff\ba\11\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\e8\f8\ff\ff\c6\05\50\19\00\00\5a\48\8d\3d\46\19\00\00\b9\08\00\00\00\b8\5a\00\00\00\fc\f2\ae\48\89\0d\b2\18\00\00\48\89\3d\b3\18\00\00\0f\94\c2\0f\95\c3\0f\b6\d2\0f\b6\db\d1\e2\09\da\48\89\15\a4\18\00\00\48\8b\35\8d\18\00\00\bf\23\00\00\00\e8\d3\f8\ff\ff\48\8b\35\84\18\00\00\48\81\ee\a0\30\40\00\bf\24\00\00\00\e8\bb\f8\ff\ff\48\8b\35\74\18\00\00\bf\25\00\00\00\e8\aa\f8\ff\ff\ba\11\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\5a\f8\ff\ff\48\8d\3d\bf\18\00\00\b9\06\00\00\00\b8\99\00\00\00\f2\ae\48\89\0d\2c\18\00\00\48\89\3d\2d\18\00\00\48\8b\35\1e\18\00\00\bf\26\00\00\00\e8\64\f8\ff\ff\48\8b\35\15\18\00\00\48\81\ee\a0\30\40\00\bf\27\00\00\00\e8\4c\f8\ff\ff\ba\11\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\fc\f7\ff\ff\ba\77\00\00\00\be\04\00\00\00\bf\a0\30\40\00\e8\e8\f7\ff\ff\48\8d\3d\4d\18\00\00\b9\08\00\00\00\b8\77\00\00\00\fc\f3\ae\48\89\0d\b9\17\00\00\48\89\3d\ba\17\00\00\48\8b\35\ab\17\00\00\bf\29\00\00\00\e8\f1\f7\ff\ff\48\8b\35\a2\17\00\00\48\81\ee\a0\30\40\00\bf\2a\00\00\00\e8\d9\f7\ff\ff\e8\b1\f7\ff\ff\41\bc\60\30\40\00\bd\00\31\40\00\4c\89\e2\b8\e0\30\40\00\0f\b6\08\88\0a\48\83\c0\01\48\83\c2\01\48\39\c5\75\ee\48\8d\35\18\18\00\00\48\8d\3d\91\17\00\00\b9\08\00\00\00\fc\f3\a6\48\89\0d\42\17\00\00\48\89\35\43\17\00\00\48\89\3d\44\17\00\00\48\8b\35\2d\17\00\00\bf\2b\00\00\00\e8\73\f7\ff\ff\48\8b\35\24\17\00\00\48\81\ee\e0\30\40\00\bf\2c\00\00\00\e8\5b\f7\ff\ff\48\8b\35\14\17\00\00\48\81\ee\60\30\40\00\bf\2d\00\00\00\e8\43\f7\ff\ff\ba\60\30\40\00\b8\e0\30\40\00\0f\b6\08\88\0a\48\83\c0\01\48\83\c2\01\48\39\c5\75\ee\c6\05\12\17\00\00\10\c6\05\8b\17\00\00\20\48\8d\35\82\17\00\00\48\8d\3d\fb\16\00\00\b9\08\00\00\00\f3\a6\48\89\0d\ad\16\00\00\48\89\35\ae\16\00\00\0f\92\c0\0f\94\c3\0f\98\c2\40\0f\90\c6\0f\b6\c0\0f\b6\db\0f\b6\d2\40\0f\b6\f6\d1\e3\09\d8\c1\e2\02\09\d0\c1\e6\03\09\f0\48\89\05\87\16\00\00\48\8b\35\70\16\00\00\bf\2e\00\00\00\e8\b6\f6\ff\ff\48\8b\35\67\16\00\00\48\81\ee\e0\30\40\00\bf\2f\00\00\00\e8\9e\f6\ff\ff\48\8b\35\57\16\00\00\bf\30\00\00\00\e8\8d\f6\ff\ff\e8\65\f6\ff\ff\b8\e0\30\40\00\0f\b6\10\41\88\14\24\48\83\c0\01\49\83\c4\01\48\39\c5\75\ec\c6\05\58\16\00\00\40\c6\05\d1\16\00\00\10\48\8d\35\ca\16\00\00\48\8d\3d\43\16\00\00\b9\01\00\00\00\fc\f3\a6\0f\92\c0\0f\94\c3\0f\98\c2\0f\b6\c0\0f\b6\db\0f\b6\d2\d1\e3\09\d8\c1\e2\02\09\d0\48\89\05\d9\15\00\00\48\8b\35\d2\15\00\00\bf\31\00\00\00\e8\18\f6\ff\ff\48\8d\35\01\16\00\00\48\8d\3d\7a\16\00\00\b9\01\00\00\00\f3\a6\0f\92\c0\0f\94\c3\0f\98\c2\0f\b6\c0\0f\b6\db\0f\b6\d2\d1\e3\09\d8\c1\e2\02\09\d0\48\89\05\91\15\00\00\48\8b\35\8a\15\00\00\bf\32\00\00\00\e8\d0\f5\ff\ff\ba\11\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\80\f5\ff\ff\c6\05\e9\15\00\00\33\48\8d\3d\e7\15\00\00\b9\06\00\00\00\b8\33\00\00\00\fd\f2\ae\fc\48\89\0d\49\15\00\00\48\89\3d\4a\15\00\00\48\8b\35\3b\15\00\00\bf\33\00\00\00\e8\81\f5\ff\ff\48\8b\35\32\15\00\00\48\81\ee\a0\30\40\00\bf\34\00\00\00\e8\69\f5\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\19\f5\ff\ff\48\8d\35\be\15\00\00\48\8d\3d\77\15\00\00\b9\34\12\00\00\fc\a4\48\89\0d\e9\14\00\00\48\89\35\ea\14\00\00\48\89\3d\eb\14\00\00\48\8b\35\d4\14\00\00\bf\35\00\00\00\e8\1a\f5\ff\ff\48\8b\35\cb\14\00\00\48\81\ee\e0\30\40\00\bf\36\00\00\00\e8\02\f5\ff\ff\48\8b\35\bb\14\00\00\48\81\ee\a0\30\40\00\bf\37\00\00\00\e8\ea\f4\ff\ff\be\04\00\00\00\bf\a0\30\40\00\e8\6b\f4\ff\ff\48\89\c6\bf\38\00\00\00\e8\ce\f4\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\7e\f4\ff\ff\48\8d\3d\e3\14\00\00\31\c9\f3\aa\48\89\0d\58\14\00\00\48\89\3d\59\14\00\00\48\8b\35\4a\14\00\00\bf\39\00\00\00\e8\90\f4\ff\ff\48\8b\35\41\14\00\00\48\81\ee\a0\30\40\00\bf\3a\00\00\00\e8\78\f4\ff\ff\be\04\00\00\00\bf\a0\30\40\00\e8\f9\f3\ff\ff\48\89\c6\bf\3b\00\00\00\e8\5c\f4\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\0c\f4\ff\ff\48\8d\3d\71\14\00\00\b9\05\00\00\00\b8\6b\00\00\00\fc\67\f3\aa\48\89\0d\dc\13\00\00\48\89\3d\dd\13\00\00\be\08\00\00\00\bf\a0\30\40\00\e8\a6\f3\ff\ff\48\89\c6\bf\3c\00\00\00\e8\09\f4\ff\ff\48\8b\35\b2\13\00\00\bf\3d\00\00\00\e8\f8\f3\ff\ff\48\8b\35\a9\13\00\00\48\81\ee\a0\30\40\00\bf\3e\00\00\00\e8\e0\f3\ff\ff\e8\b8\f3\ff\ff\ba\ee\00\00\00\be\20\00\00\00\bf\a0\30\40\00\e8\8b\f3\ff\ff\48\8d\35\40\14\00\00\48\8d\3d\f9\13\00\00\b9\03\00\00\00\fd\f3\48\a5\fc\48\89\35\58\13\00\00\48\89\3d\59\13\00\00\be\1a\00\00\00\bf\a0\30\40\00\e8\22\f3\ff\ff\48\89\c6\bf\3f\00\00\00\e8\85\f3\ff\ff\48\8b\35\2e\13\00\00\48\81\ee\e0\30\40\00\bf\40\00\00\00\e8\6d\f3\ff\ff\48\8b\35\1e\13\00\00\48\81\ee\a0\30\40\00\bf\41\00\00\00\e8\55\f3\ff\ff\b8\3c\00\00\00\bf\00\00\00\00\0f\05", align 1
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
@x64_dispatch_addr = private constant [23 x i64] [
    i64 4198400,
    i64 4198414,
    i64 4198423,
    i64 4198451,
    i64 4198452,
    i64 4198456,
    i64 4198465,
    i64 4198476,
    i64 4198477,
    i64 4198482,
    i64 4198511,
    i64 4198512,
    i64 4198522,
    i64 4198553,
    i64 4198567,
    i64 4198595,
    i64 4198621,
    i64 4200623,
    i64 4200641,
    i64 4200759,
    i64 4200777,
    i64 4200941,
    i64 4200961
], align 8
@x64_dispatch_fn = private constant [23 x ptr] [
    ptr @x64_0000000000401000_fold,
    ptr @x64_0000000000401000_fold,
    ptr @x64_0000000000401000_fold,
    ptr @x64_0000000000401000_fold,
    ptr @x64_0000000000401034_fill,
    ptr @x64_0000000000401034_fill,
    ptr @x64_0000000000401034_fill,
    ptr @x64_0000000000401034_fill,
    ptr @x64_000000000040104d_reset_src,
    ptr @x64_000000000040104d_reset_src,
    ptr @x64_000000000040104d_reset_src,
    ptr @x64_0000000000401070_rec,
    ptr @x64_0000000000401070_rec,
    ptr @x64_0000000000401070_rec,
    ptr @x64_0000000000401070_rec,
    ptr @x64_0000000000401070_rec,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start,
    ptr @x64_00000000004010dd__start
], align 8
@x64_dispatch_kind = private constant [23 x i8] [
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

define i64 @x64_program_abi() {
entry:
  ret i64 3
}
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
define i64 @x64_probe(i64 %addr, i64 %width) {
entry:
  %t1 = call ptr @x64_win_find(i64 %addr, i64 %width)
  %t2 = icmp ne ptr %t1, null
  %t3 = zext i1 %t2 to i64
  ret i64 %t3
}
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
define ptr @x64_store_addr(ptr %st, i64 %addr, i64 %width) {
entry:
  %t1 = sub i64 %addr, 4198400
  %t2 = icmp ugt i64 %width, 0
  %t3 = icmp ule i64 %width, 3367
  %t4 = and i1 %t2, %t3
  %t5 = sub i64 3367, %width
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
define void @x64_load_image() {
entry:
  %t1 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t1, ptr align 1 @x64_img_0_0, i64 436, i1 false)
  %t2 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 4096
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t2, ptr align 1 @x64_img_0_1, i64 3367, i1 false)
  %t3 = getelementptr [16384 x i8], ptr @x64_mem, i64 0, i64 8192
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %t3, ptr align 1 @x64_img_0_2, i64 17, i1 false)
  ret void
}
define void @x64_apply_relocs() {
entry:
  br label %copies
copies:
  ret void
}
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
define void @__x64_call(i64 %target, ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  br label %search
search:
  %t2 = phi i64 [ 0, %entry ],
 [ %t12, %cont ]
  %t3 = phi i64 [ 23, %entry ],
 [ %t13, %cont ]
  %t4 = icmp ult i64 %t2, %t3
  br i1 %t4, label %probe, label %unknown
probe:
  %t5 = add i64 %t2, %t3
  %t6 = lshr i64 %t5, 1
  %t7 = getelementptr [23 x i64], ptr @x64_dispatch_addr, i64 0, i64 %t6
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
  %t14 = getelementptr [23 x ptr], ptr @x64_dispatch_fn, i64 0, i64 %t6
  %t15 = getelementptr [23 x i8], ptr @x64_dispatch_kind, i64 0, i64 %t6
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
define void @x64_init_program() {
entry:
  call void @x64_init_module(i64 0)
  ret void
}
define void @x64_fini_program() {
entry:
  call void @x64_fini_module(i64 0)
  ret void
}
define internal void @x64_0000000000401000_fold(ptr %st) {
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
    i64 4198423, label %L4198423
    i64 4198451, label %L4198451
  ]
L4198400:
  store i64 4198400, ptr %t1
  %t21 = add i64 0, 14695981039346656037
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t21, ptr %t22
  %t23 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t24 = load i32, ptr %t23
  %t25 = zext i32 %t24 to i64
  %t26 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t27 = load i32, ptr %t26
  %t28 = zext i32 %t27 to i64
  %t29 = trunc i64 %t25 to i32
  %t30 = trunc i64 %t28 to i32
  %t31 = and i32 %t29, %t30
  %t32 = icmp eq i32 %t31, 0
  %t33 = icmp slt i32 %t31, 0
  %t34 = icmp eq i1 true, false
  %t35 = icmp eq i1 true, false
  %t36 = trunc i32 %t31 to i8
  %t37 = call i8 @llvm.ctpop.i8(i8 %t36)
  %t38 = and i8 %t37, 1
  %t39 = icmp eq i8 %t38, 0
  %t40 = load i64, ptr %t2
  %t41 = and i64 %t40, -2246
  %t42 = select i1 %t32, i64 64, i64 0
  %t43 = select i1 %t33, i64 128, i64 0
  %t44 = select i1 %t35, i64 2048, i64 0
  %t45 = select i1 %t39, i64 4, i64 0
  %t46 = or i64 %t42, %t43
  %t47 = or i64 %t46, %t44
  %t48 = or i64 %t47, %t45
  %t49 = select i1 %t34, i64 1, i64 0
  %t50 = or i64 %t48, %t49
  %t51 = or i64 %t50, %t41
  store i64 %t51, ptr %t2
  %t52 = load i64, ptr %t2
  %t53 = and i64 %t52, 64
  %t54 = icmp ne i64 %t53, 0
  %t55 = load i64, ptr %t2
  %t56 = and i64 %t55, 128
  %t57 = icmp ne i64 %t56, 0
  %t58 = load i64, ptr %t2
  %t59 = and i64 %t58, 2048
  %t60 = icmp ne i64 %t59, 0
  %t61 = xor i1 %t57, %t60
  %t62 = or i1 %t54, %t61
  br i1 %t62, label %L4198451, label %L4198414
L4198414:
  store i64 4198414, ptr %t1
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t64 = load i64, ptr %t63
  %t65 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t64, ptr %t65
  %t66 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t67 = load i32, ptr %t66
  %t68 = zext i32 %t67 to i64
  %t69 = trunc i64 %t68 to i32
  %t70 = sext i32 %t69 to i64
  %t71 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t70, ptr %t71
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t73 = load i64, ptr %t72
  %t74 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t75 = load i64, ptr %t74
  %t76 = add i64 %t73, %t75
  %t77 = icmp ult i64 %t76, %t73
  %t78 = icmp eq i64 %t76, 0
  %t79 = icmp slt i64 %t76, 0
  %t80 = xor i64 %t73, %t76
  %t81 = xor i64 %t75, %t76
  %t82 = and i64 %t80, %t81
  %t83 = icmp slt i64 %t82, 0
  %t84 = trunc i64 %t76 to i8
  %t85 = call i8 @llvm.ctpop.i8(i8 %t84)
  %t86 = and i8 %t85, 1
  %t87 = icmp eq i8 %t86, 0
  %t88 = load i64, ptr %t2
  %t89 = and i64 %t88, -2246
  %t90 = select i1 %t78, i64 64, i64 0
  %t91 = select i1 %t79, i64 128, i64 0
  %t92 = select i1 %t83, i64 2048, i64 0
  %t93 = select i1 %t87, i64 4, i64 0
  %t94 = or i64 %t90, %t91
  %t95 = or i64 %t94, %t92
  %t96 = or i64 %t95, %t93
  %t97 = select i1 %t77, i64 1, i64 0
  %t98 = or i64 %t96, %t97
  %t99 = or i64 %t98, %t89
  store i64 %t99, ptr %t2
  %t100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t76, ptr %t100
  br label %L4198423
L4198423:
  store i64 4198423, ptr %t1
  %t101 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t102 = load i64, ptr %t101
  %t103 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t102, ptr %t103
  %t104 = add i64 0, 5
  %t105 = and i64 %t104, 63
  %t106 = icmp ne i64 %t105, 0
  %t107 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t108 = load i64, ptr %t107
  %t109 = shl i64 %t108, %t105
  %t111 = sub i64 64, %t105
  %t112 = and i64 %t111, 63
  %t110 = lshr i64 %t108, %t112
  %t113 = and i64 %t110, 1
  %t114 = icmp ne i64 %t113, 0
  %t115 = icmp slt i64 %t109, 0
  %t116 = xor i1 %t115, %t114
  %t117 = icmp eq i64 %t105, 1
  %t118 = and i1 %t117, %t116
  %t119 = icmp eq i64 %t109, 0
  %t120 = icmp slt i64 %t109, 0
  %t121 = trunc i64 %t109 to i8
  %t122 = call i8 @llvm.ctpop.i8(i8 %t121)
  %t123 = and i8 %t122, 1
  %t124 = icmp eq i8 %t123, 0
  %t125 = load i64, ptr %t2
  %t126 = load i64, ptr %t2
  %t127 = and i64 %t126, -2246
  %t128 = select i1 %t119, i64 64, i64 0
  %t129 = select i1 %t120, i64 128, i64 0
  %t130 = select i1 %t118, i64 2048, i64 0
  %t131 = select i1 %t124, i64 4, i64 0
  %t132 = or i64 %t128, %t129
  %t133 = or i64 %t132, %t130
  %t134 = or i64 %t133, %t131
  %t135 = select i1 %t114, i64 1, i64 0
  %t136 = or i64 %t134, %t135
  %t137 = or i64 %t136, %t127
  store i64 %t137, ptr %t2
  %t138 = load i64, ptr %t2
  %t139 = select i1 %t106, i64 %t138, i64 %t125
  store i64 %t139, ptr %t2
  %t140 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t109, ptr %t140
  %t141 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t142 = load i64, ptr %t141
  %t143 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t144 = load i64, ptr %t143
  %t145 = add i64 %t142, %t144
  %t146 = icmp ult i64 %t145, %t142
  %t147 = icmp eq i64 %t145, 0
  %t148 = icmp slt i64 %t145, 0
  %t149 = xor i64 %t142, %t145
  %t150 = xor i64 %t144, %t145
  %t151 = and i64 %t149, %t150
  %t152 = icmp slt i64 %t151, 0
  %t153 = trunc i64 %t145 to i8
  %t154 = call i8 @llvm.ctpop.i8(i8 %t153)
  %t155 = and i8 %t154, 1
  %t156 = icmp eq i8 %t155, 0
  %t157 = load i64, ptr %t2
  %t158 = and i64 %t157, -2246
  %t159 = select i1 %t147, i64 64, i64 0
  %t160 = select i1 %t148, i64 128, i64 0
  %t161 = select i1 %t152, i64 2048, i64 0
  %t162 = select i1 %t156, i64 4, i64 0
  %t163 = or i64 %t159, %t160
  %t164 = or i64 %t163, %t161
  %t165 = or i64 %t164, %t162
  %t166 = select i1 %t146, i64 1, i64 0
  %t167 = or i64 %t165, %t166
  %t168 = or i64 %t167, %t158
  store i64 %t168, ptr %t2
  %t169 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t145, ptr %t169
  %t170 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t171 = load i64, ptr %t170
  %t172 = call ptr @x64_addr(i64 %t171, i64 1)
  call void @__x64_perm_read(i64 %t171, i64 1)
  %t173 = load volatile i8, ptr %t172, align 1
  %t174 = zext i8 %t173 to i64
  %t175 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t176 = and i64 %t174, 4294967295
  store i64 %t176, ptr %t175
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t178 = load i8, ptr %t177
  %t179 = zext i8 %t178 to i64
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t181 = and i64 %t179, 4294967295
  store i64 %t181, ptr %t180
  %t182 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t183 = load i64, ptr %t182
  %t184 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t185 = load i64, ptr %t184
  %t186 = add i64 %t183, %t185
  %t187 = icmp ult i64 %t186, %t183
  %t188 = icmp eq i64 %t186, 0
  %t189 = icmp slt i64 %t186, 0
  %t190 = xor i64 %t183, %t186
  %t191 = xor i64 %t185, %t186
  %t192 = and i64 %t190, %t191
  %t193 = icmp slt i64 %t192, 0
  %t194 = trunc i64 %t186 to i8
  %t195 = call i8 @llvm.ctpop.i8(i8 %t194)
  %t196 = and i8 %t195, 1
  %t197 = icmp eq i8 %t196, 0
  %t198 = load i64, ptr %t2
  %t199 = and i64 %t198, -2246
  %t200 = select i1 %t188, i64 64, i64 0
  %t201 = select i1 %t189, i64 128, i64 0
  %t202 = select i1 %t193, i64 2048, i64 0
  %t203 = select i1 %t197, i64 4, i64 0
  %t204 = or i64 %t200, %t201
  %t205 = or i64 %t204, %t202
  %t206 = or i64 %t205, %t203
  %t207 = select i1 %t187, i64 1, i64 0
  %t208 = or i64 %t206, %t207
  %t209 = or i64 %t208, %t199
  store i64 %t209, ptr %t2
  %t210 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t186, ptr %t210
  %t211 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t212 = load i64, ptr %t211
  %t213 = add i64 0, 1
  %t214 = add i64 %t212, %t213
  %t215 = icmp ult i64 %t214, %t212
  %t216 = icmp eq i64 %t214, 0
  %t217 = icmp slt i64 %t214, 0
  %t218 = xor i64 %t212, %t214
  %t219 = xor i64 %t213, %t214
  %t220 = and i64 %t218, %t219
  %t221 = icmp slt i64 %t220, 0
  %t222 = trunc i64 %t214 to i8
  %t223 = call i8 @llvm.ctpop.i8(i8 %t222)
  %t224 = and i8 %t223, 1
  %t225 = icmp eq i8 %t224, 0
  %t226 = load i64, ptr %t2
  %t227 = and i64 %t226, -2246
  %t228 = select i1 %t216, i64 64, i64 0
  %t229 = select i1 %t217, i64 128, i64 0
  %t230 = select i1 %t221, i64 2048, i64 0
  %t231 = select i1 %t225, i64 4, i64 0
  %t232 = or i64 %t228, %t229
  %t233 = or i64 %t232, %t230
  %t234 = or i64 %t233, %t231
  %t235 = select i1 %t215, i64 1, i64 0
  %t236 = or i64 %t234, %t235
  %t237 = or i64 %t236, %t227
  store i64 %t237, ptr %t2
  %t238 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  store i64 %t214, ptr %t238
  %t239 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t240 = load i64, ptr %t239
  %t241 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t242 = load i64, ptr %t241
  %t243 = sub i64 %t240, %t242
  %t244 = icmp ult i64 %t240, %t242
  %t245 = icmp eq i64 %t243, 0
  %t246 = icmp slt i64 %t243, 0
  %t247 = xor i64 %t240, %t242
  %t248 = xor i64 %t240, %t243
  %t249 = and i64 %t247, %t248
  %t250 = icmp slt i64 %t249, 0
  %t251 = trunc i64 %t243 to i8
  %t252 = call i8 @llvm.ctpop.i8(i8 %t251)
  %t253 = and i8 %t252, 1
  %t254 = icmp eq i8 %t253, 0
  %t255 = load i64, ptr %t2
  %t256 = and i64 %t255, -2246
  %t257 = select i1 %t245, i64 64, i64 0
  %t258 = select i1 %t246, i64 128, i64 0
  %t259 = select i1 %t250, i64 2048, i64 0
  %t260 = select i1 %t254, i64 4, i64 0
  %t261 = or i64 %t257, %t258
  %t262 = or i64 %t261, %t259
  %t263 = or i64 %t262, %t260
  %t264 = select i1 %t244, i64 1, i64 0
  %t265 = or i64 %t263, %t264
  %t266 = or i64 %t265, %t256
  store i64 %t266, ptr %t2
  %t267 = load i64, ptr %t2
  %t268 = and i64 %t267, 64
  %t269 = icmp ne i64 %t268, 0
  %t270 = xor i1 %t269, true
  br i1 %t270, label %L4198423, label %L4198451
L4198451:
  store i64 4198451, ptr %t1
  %t271 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t272 = load i64, ptr %t271
  %t273 = icmp eq i64 %t272, 0
  br i1 %t273, label %x64flat274, label %x64frame274
x64flat274:
  ret void
x64frame274:
  %t275 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t276 = load i64, ptr %t275
  %t277 = call ptr @x64_addr(i64 %t276, i64 8)
  call void @__x64_perm_read(i64 %t276, i64 8)
  %t278 = load volatile i64, ptr %t277, align 1
  %t279 = icmp eq i64 %t278, %t272
  %t280 = icmp eq i64 %t272, -1
  %t281 = or i1 %t279, %t280
  br i1 %t281, label %x64ok282, label %x64bad282
x64bad282:
  call void @__x64_trap(i64 4198451, i64 8)
  unreachable
x64ok282:
  %t283 = add i64 %t276, 8
  %t284 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t283, ptr %t284
  %t285 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t278, ptr %t285
  ret void
}
define internal void @x64_0000000000401034_fill(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198452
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
  call void @__x64_trap(i64 4198452, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198452, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198452 [
    i64 4198456, label %L4198456
    i64 4198465, label %L4198465
    i64 4198476, label %L4198476
  ]
L4198452:
  store i64 4198452, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t22 = load i32, ptr %t21
  %t23 = zext i32 %t22 to i64
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t25 = load i32, ptr %t24
  %t26 = zext i32 %t25 to i64
  %t27 = trunc i64 %t23 to i32
  %t28 = trunc i64 %t26 to i32
  %t29 = and i32 %t27, %t28
  %t30 = icmp eq i32 %t29, 0
  %t31 = icmp slt i32 %t29, 0
  %t32 = icmp eq i1 true, false
  %t33 = icmp eq i1 true, false
  %t34 = trunc i32 %t29 to i8
  %t35 = call i8 @llvm.ctpop.i8(i8 %t34)
  %t36 = and i8 %t35, 1
  %t37 = icmp eq i8 %t36, 0
  %t38 = load i64, ptr %t2
  %t39 = and i64 %t38, -2246
  %t40 = select i1 %t30, i64 64, i64 0
  %t41 = select i1 %t31, i64 128, i64 0
  %t42 = select i1 %t33, i64 2048, i64 0
  %t43 = select i1 %t37, i64 4, i64 0
  %t44 = or i64 %t40, %t41
  %t45 = or i64 %t44, %t42
  %t46 = or i64 %t45, %t43
  %t47 = select i1 %t32, i64 1, i64 0
  %t48 = or i64 %t46, %t47
  %t49 = or i64 %t48, %t39
  store i64 %t49, ptr %t2
  %t50 = load i64, ptr %t2
  %t51 = and i64 %t50, 64
  %t52 = icmp ne i64 %t51, 0
  %t53 = load i64, ptr %t2
  %t54 = and i64 %t53, 128
  %t55 = icmp ne i64 %t54, 0
  %t56 = load i64, ptr %t2
  %t57 = and i64 %t56, 2048
  %t58 = icmp ne i64 %t57, 0
  %t59 = xor i1 %t55, %t58
  %t60 = or i1 %t52, %t59
  br i1 %t60, label %L4198476, label %L4198456
L4198456:
  store i64 4198456, ptr %t1
  %t61 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t62 = load i64, ptr %t61
  %t63 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t62, ptr %t63
  %t64 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t65 = load i32, ptr %t64
  %t66 = zext i32 %t65 to i64
  %t67 = trunc i64 %t66 to i32
  %t68 = sext i32 %t67 to i64
  %t69 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  store i64 %t68, ptr %t69
  %t70 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t71 = load i64, ptr %t70
  %t72 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %t73 = load i64, ptr %t72
  %t74 = add i64 %t71, %t73
  %t75 = icmp ult i64 %t74, %t71
  %t76 = icmp eq i64 %t74, 0
  %t77 = icmp slt i64 %t74, 0
  %t78 = xor i64 %t71, %t74
  %t79 = xor i64 %t73, %t74
  %t80 = and i64 %t78, %t79
  %t81 = icmp slt i64 %t80, 0
  %t82 = trunc i64 %t74 to i8
  %t83 = call i8 @llvm.ctpop.i8(i8 %t82)
  %t84 = and i8 %t83, 1
  %t85 = icmp eq i8 %t84, 0
  %t86 = load i64, ptr %t2
  %t87 = and i64 %t86, -2246
  %t88 = select i1 %t76, i64 64, i64 0
  %t89 = select i1 %t77, i64 128, i64 0
  %t90 = select i1 %t81, i64 2048, i64 0
  %t91 = select i1 %t85, i64 4, i64 0
  %t92 = or i64 %t88, %t89
  %t93 = or i64 %t92, %t90
  %t94 = or i64 %t93, %t91
  %t95 = select i1 %t75, i64 1, i64 0
  %t96 = or i64 %t94, %t95
  %t97 = or i64 %t96, %t87
  store i64 %t97, ptr %t2
  %t98 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  store i64 %t74, ptr %t98
  br label %L4198465
L4198465:
  store i64 4198465, ptr %t1
  %t99 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t100 = load i8, ptr %t99
  %t101 = zext i8 %t100 to i64
  %t102 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t103 = load i64, ptr %t102
  %t104 = add i64 0, 1
  %t105 = call ptr @x64_store_addr(ptr %st, i64 %t103, i64 %t104)
  call void @__x64_perm_write(i64 %t103, i64 %t104)
  %t106 = trunc i64 %t101 to i8
  store volatile i8 %t106, ptr %t105, align 1
  %t107 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t108 = load i64, ptr %t107
  %t109 = add i64 0, 1
  %t110 = add i64 %t108, %t109
  %t111 = icmp ult i64 %t110, %t108
  %t112 = icmp eq i64 %t110, 0
  %t113 = icmp slt i64 %t110, 0
  %t114 = xor i64 %t108, %t110
  %t115 = xor i64 %t109, %t110
  %t116 = and i64 %t114, %t115
  %t117 = icmp slt i64 %t116, 0
  %t118 = trunc i64 %t110 to i8
  %t119 = call i8 @llvm.ctpop.i8(i8 %t118)
  %t120 = and i8 %t119, 1
  %t121 = icmp eq i8 %t120, 0
  %t122 = load i64, ptr %t2
  %t123 = and i64 %t122, -2246
  %t124 = select i1 %t112, i64 64, i64 0
  %t125 = select i1 %t113, i64 128, i64 0
  %t126 = select i1 %t117, i64 2048, i64 0
  %t127 = select i1 %t121, i64 4, i64 0
  %t128 = or i64 %t124, %t125
  %t129 = or i64 %t128, %t126
  %t130 = or i64 %t129, %t127
  %t131 = select i1 %t111, i64 1, i64 0
  %t132 = or i64 %t130, %t131
  %t133 = or i64 %t132, %t123
  store i64 %t133, ptr %t2
  %t134 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %t110, ptr %t134
  %t135 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t136 = load i64, ptr %t135
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %t138 = load i64, ptr %t137
  %t139 = sub i64 %t136, %t138
  %t140 = icmp ult i64 %t136, %t138
  %t141 = icmp eq i64 %t139, 0
  %t142 = icmp slt i64 %t139, 0
  %t143 = xor i64 %t136, %t138
  %t144 = xor i64 %t136, %t139
  %t145 = and i64 %t143, %t144
  %t146 = icmp slt i64 %t145, 0
  %t147 = trunc i64 %t139 to i8
  %t148 = call i8 @llvm.ctpop.i8(i8 %t147)
  %t149 = and i8 %t148, 1
  %t150 = icmp eq i8 %t149, 0
  %t151 = load i64, ptr %t2
  %t152 = and i64 %t151, -2246
  %t153 = select i1 %t141, i64 64, i64 0
  %t154 = select i1 %t142, i64 128, i64 0
  %t155 = select i1 %t146, i64 2048, i64 0
  %t156 = select i1 %t150, i64 4, i64 0
  %t157 = or i64 %t153, %t154
  %t158 = or i64 %t157, %t155
  %t159 = or i64 %t158, %t156
  %t160 = select i1 %t140, i64 1, i64 0
  %t161 = or i64 %t159, %t160
  %t162 = or i64 %t161, %t152
  store i64 %t162, ptr %t2
  %t163 = load i64, ptr %t2
  %t164 = and i64 %t163, 64
  %t165 = icmp ne i64 %t164, 0
  %t166 = xor i1 %t165, true
  br i1 %t166, label %L4198465, label %L4198476
L4198476:
  store i64 4198476, ptr %t1
  %t167 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t168 = load i64, ptr %t167
  %t169 = icmp eq i64 %t168, 0
  br i1 %t169, label %x64flat170, label %x64frame170
x64flat170:
  ret void
x64frame170:
  %t171 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t172 = load i64, ptr %t171
  %t173 = call ptr @x64_addr(i64 %t172, i64 8)
  call void @__x64_perm_read(i64 %t172, i64 8)
  %t174 = load volatile i64, ptr %t173, align 1
  %t175 = icmp eq i64 %t174, %t168
  %t176 = icmp eq i64 %t168, -1
  %t177 = or i1 %t175, %t176
  br i1 %t177, label %x64ok178, label %x64bad178
x64bad178:
  call void @__x64_trap(i64 4198476, i64 8)
  unreachable
x64ok178:
  %t179 = add i64 %t172, 8
  %t180 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t179, ptr %t180
  %t181 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t174, ptr %t181
  ret void
}
define internal void @x64_000000000040104d_reset_src(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198477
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
  call void @__x64_trap(i64 4198477, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198477, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198477 [
    i64 4198482, label %L4198482
    i64 4198511, label %L4198511
  ]
L4198477:
  store i64 4198477, ptr %t1
  %t21 = add i64 0, 0
  %t22 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t23 = and i64 %t21, 4294967295
  store i64 %t23, ptr %t22
  br label %L4198482
L4198482:
  store i64 4198482, ptr %t1
  %t24 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t25 = load i64, ptr %t24
  %t26 = mul i64 %t25, 8
  %t27 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t28 = and i64 %t26, 4294967295
  store i64 %t28, ptr %t27
  %t29 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t30 = load i32, ptr %t29
  %t31 = zext i32 %t30 to i64
  %t32 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t33 = load i32, ptr %t32
  %t34 = zext i32 %t33 to i64
  %t35 = trunc i64 %t31 to i32
  %t36 = trunc i64 %t34 to i32
  %t37 = xor i32 %t35, %t36
  %t38 = icmp eq i32 %t37, 0
  %t39 = icmp slt i32 %t37, 0
  %t40 = icmp eq i1 true, false
  %t41 = icmp eq i1 true, false
  %t42 = trunc i32 %t37 to i8
  %t43 = call i8 @llvm.ctpop.i8(i8 %t42)
  %t44 = and i8 %t43, 1
  %t45 = icmp eq i8 %t44, 0
  %t46 = load i64, ptr %t2
  %t47 = and i64 %t46, -2246
  %t48 = select i1 %t38, i64 64, i64 0
  %t49 = select i1 %t39, i64 128, i64 0
  %t50 = select i1 %t41, i64 2048, i64 0
  %t51 = select i1 %t45, i64 4, i64 0
  %t52 = or i64 %t48, %t49
  %t53 = or i64 %t52, %t50
  %t54 = or i64 %t53, %t51
  %t55 = select i1 %t40, i64 1, i64 0
  %t56 = or i64 %t54, %t55
  %t57 = or i64 %t56, %t47
  store i64 %t57, ptr %t2
  %t58 = zext i32 %t37 to i64
  %t59 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t60 = and i64 %t58, 4294967295
  store i64 %t60, ptr %t59
  %t61 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t62 = load i32, ptr %t61
  %t63 = zext i32 %t62 to i64
  %t64 = add i64 0, 1
  %t65 = trunc i64 %t63 to i32
  %t66 = trunc i64 %t64 to i32
  %t67 = xor i32 %t65, %t66
  %t68 = icmp eq i32 %t67, 0
  %t69 = icmp slt i32 %t67, 0
  %t70 = icmp eq i1 true, false
  %t71 = icmp eq i1 true, false
  %t72 = trunc i32 %t67 to i8
  %t73 = call i8 @llvm.ctpop.i8(i8 %t72)
  %t74 = and i8 %t73, 1
  %t75 = icmp eq i8 %t74, 0
  %t76 = load i64, ptr %t2
  %t77 = and i64 %t76, -2246
  %t78 = select i1 %t68, i64 64, i64 0
  %t79 = select i1 %t69, i64 128, i64 0
  %t80 = select i1 %t71, i64 2048, i64 0
  %t81 = select i1 %t75, i64 4, i64 0
  %t82 = or i64 %t78, %t79
  %t83 = or i64 %t82, %t80
  %t84 = or i64 %t83, %t81
  %t85 = select i1 %t70, i64 1, i64 0
  %t86 = or i64 %t84, %t85
  %t87 = or i64 %t86, %t77
  store i64 %t87, ptr %t2
  %t88 = zext i32 %t67 to i64
  %t89 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t90 = and i64 %t88, 4294967295
  store i64 %t90, ptr %t89
  %t91 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t92 = load i32, ptr %t91
  %t93 = zext i32 %t92 to i64
  %t94 = trunc i64 %t93 to i32
  %t95 = sext i32 %t94 to i64
  %t96 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  store i64 %t95, ptr %t96
  %t97 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 2
  %t98 = load i8, ptr %t97
  %t99 = zext i8 %t98 to i64
  %t100 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 1
  %t101 = load i64, ptr %t100
  %t102 = add i64 %t101, 4206816
  %t103 = add i64 0, 1
  %t104 = call ptr @x64_store_addr(ptr %st, i64 %t102, i64 %t103)
  call void @__x64_perm_write(i64 %t102, i64 %t103)
  %t105 = trunc i64 %t99 to i8
  store volatile i8 %t105, ptr %t104, align 1
  %t106 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t107 = load i32, ptr %t106
  %t108 = zext i32 %t107 to i64
  %t109 = add i64 0, 1
  %t110 = trunc i64 %t108 to i32
  %t111 = trunc i64 %t109 to i32
  %t112 = add i32 %t110, %t111
  %t113 = icmp ult i32 %t112, %t110
  %t114 = icmp eq i32 %t112, 0
  %t115 = icmp slt i32 %t112, 0
  %t116 = xor i32 %t110, %t112
  %t117 = xor i32 %t111, %t112
  %t118 = and i32 %t116, %t117
  %t119 = icmp slt i32 %t118, 0
  %t120 = trunc i32 %t112 to i8
  %t121 = call i8 @llvm.ctpop.i8(i8 %t120)
  %t122 = and i8 %t121, 1
  %t123 = icmp eq i8 %t122, 0
  %t124 = load i64, ptr %t2
  %t125 = and i64 %t124, -2246
  %t126 = select i1 %t114, i64 64, i64 0
  %t127 = select i1 %t115, i64 128, i64 0
  %t128 = select i1 %t119, i64 2048, i64 0
  %t129 = select i1 %t123, i64 4, i64 0
  %t130 = or i64 %t126, %t127
  %t131 = or i64 %t130, %t128
  %t132 = or i64 %t131, %t129
  %t133 = select i1 %t113, i64 1, i64 0
  %t134 = or i64 %t132, %t133
  %t135 = or i64 %t134, %t125
  store i64 %t135, ptr %t2
  %t136 = zext i32 %t112 to i64
  %t137 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t138 = and i64 %t136, 4294967295
  store i64 %t138, ptr %t137
  %t139 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t140 = load i32, ptr %t139
  %t141 = zext i32 %t140 to i64
  %t142 = add i64 0, 64
  %t143 = trunc i64 %t141 to i32
  %t144 = trunc i64 %t142 to i32
  %t145 = sub i32 %t143, %t144
  %t146 = icmp ult i32 %t143, %t144
  %t147 = icmp eq i32 %t145, 0
  %t148 = icmp slt i32 %t145, 0
  %t149 = xor i32 %t143, %t144
  %t150 = xor i32 %t143, %t145
  %t151 = and i32 %t149, %t150
  %t152 = icmp slt i32 %t151, 0
  %t153 = trunc i32 %t145 to i8
  %t154 = call i8 @llvm.ctpop.i8(i8 %t153)
  %t155 = and i8 %t154, 1
  %t156 = icmp eq i8 %t155, 0
  %t157 = load i64, ptr %t2
  %t158 = and i64 %t157, -2246
  %t159 = select i1 %t147, i64 64, i64 0
  %t160 = select i1 %t148, i64 128, i64 0
  %t161 = select i1 %t152, i64 2048, i64 0
  %t162 = select i1 %t156, i64 4, i64 0
  %t163 = or i64 %t159, %t160
  %t164 = or i64 %t163, %t161
  %t165 = or i64 %t164, %t162
  %t166 = select i1 %t146, i64 1, i64 0
  %t167 = or i64 %t165, %t166
  %t168 = or i64 %t167, %t158
  store i64 %t168, ptr %t2
  %t169 = load i64, ptr %t2
  %t170 = and i64 %t169, 64
  %t171 = icmp ne i64 %t170, 0
  %t172 = xor i1 %t171, true
  br i1 %t172, label %L4198482, label %L4198511
L4198511:
  store i64 4198511, ptr %t1
  %t173 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t174 = load i64, ptr %t173
  %t175 = icmp eq i64 %t174, 0
  br i1 %t175, label %x64flat176, label %x64frame176
x64flat176:
  ret void
x64frame176:
  %t177 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  %t178 = load i64, ptr %t177
  %t179 = call ptr @x64_addr(i64 %t178, i64 8)
  call void @__x64_perm_read(i64 %t178, i64 8)
  %t180 = load volatile i64, ptr %t179, align 1
  %t181 = icmp eq i64 %t180, %t174
  %t182 = icmp eq i64 %t174, -1
  %t183 = or i1 %t181, %t182
  br i1 %t183, label %x64ok184, label %x64bad184
x64bad184:
  call void @__x64_trap(i64 4198511, i64 8)
  unreachable
x64ok184:
  %t185 = add i64 %t178, 8
  %t186 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t185, ptr %t186
  %t187 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t180, ptr %t187
  ret void
}
define internal void @x64_0000000000401070_rec(ptr %st) {
entry:
  %t1 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %t2 = getelementptr %x64.state, ptr %st, i32 0, i32 2
  %t3 = load i64, ptr %t1
  %t4 = getelementptr %x64.state, ptr %st, i32 0, i32 11
  %t5 = load i64, ptr %t4
  %t6 = icmp ne i64 %t5, 0
  %t7 = icmp eq i64 %t3, 4198512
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
  call void @__x64_trap(i64 4198512, i64 7)
  unreachable
x64ok16:
  %t17 = call ptr @x64_addr(i64 %t11, i64 8)
  call void @__x64_perm_read(i64 %t11, i64 8)
  %t18 = load volatile i64, ptr %t17, align 1
  %t19 = icmp eq i64 %t18, %t5
  br i1 %t19, label %x64ok20, label %x64bad20
x64bad20:
  call void @__x64_trap(i64 4198512, i64 8)
  unreachable
x64ok20:
  br label %x64entryok9
x64entryok9:
  switch i64 %t3, label %L4198512 [
    i64 4198522, label %L4198522
    i64 4198553, label %L4198553
    i64 4198567, label %L4198567
    i64 4198595, label %L4198595
  ]
L4198512:
  store i64 4198512, ptr %t1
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
  br label %L4198522
L4198522:
  store i64 4198522, ptr %t1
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
  br i1 %t176, label %L4198522, label %L4198553
L4198553:
  store i64 4198553, ptr %t1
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
  br label %L4198567
L4198567:
  store i64 4198567, ptr %t1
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
  br i1 %t360, label %L4198567, label %L4198595
L4198595:
  store i64 4198595, ptr %t1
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
  call void @__x64_trap(i64 4198620, i64 8)
  unreachable
x64ok408:
  %t409 = add i64 %t402, 8
  %t410 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %t409, ptr %t410
  %t411 = getelementptr %x64.state, ptr %st, i32 0, i32 1
  store i64 %t404, ptr %t411
  ret void
}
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
  store i64 4198621, ptr %t7
  call void @x64_00000000004010dd__start(ptr %st)
  %t8 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t9 = load i64, ptr %t8
  call void @x64_fini_program()
  ret i64 %t9
}
declare void @x64_00000000004010dd__start(ptr %st)
declare void @x64_dispatch_addr.()
declare void @x64_win_add.()
