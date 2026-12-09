# tests/c99 -- `--backend=c99` sliced-source differential acceptance

This is the end-to-end gate for the C99 backend described in
`docs/c99-design.md` §7.2 and §7.4. The default backend artefact is a
**multi-file source tree** (`<out>.d/`) that any number of `cc` processes can
compile in parallel; single-file output remains available for debugging.

For each fixture the harness does three real runs and compares them
byte-for-byte:

```text
tests/fixtures/<x>.c
  └─ gcc $FIXTURE_FLAGS  ──▶ build/c99/fixtures/<x>       (native reference)
                               └─ run ──▶ ref stdout bytes + exit status

build/c99/fixtures/<x>
  ├─ scripts/c99.sh ──▶ <out>          default slicing   ──▶ stdout + exit
  └─ scripts/c99.sh --max-ops 1 ──▶ <out>.min  minimal slicing ──▶ stdout + exit
                                             │
              cmp (stdout) ──────────────────┴── -eq (exit status)
```

The reference, the default sliced build and the `--max-ops 1` build must all
agree on stdout and exit status; that is the slice-invariance leg of §7.4.
`FIXTURE_FLAGS` is copied verbatim from `tests/run.sh`, so the reference is
built the same way the M1/M2 legs build theirs.

## Running it

```sh
./build.sh                       # build/x64lang must exist; this script does not build it
./tests/c99/run.sh               # core set (15 fixtures), PASS/FAIL last line
./tests/c99/run.sh --all         # every derived fixture, both legs, then --elf
./tests/c99/run.sh --elf         # ELF feature coverage only (see below)
./tests/c99/run.sh --elf --only sse   # one ELF coverage case
./tests/c99/run.sh --only hello  # one fixture, for a local repro
./tests/c99/run.sh --cc gcc      # host compiler for the C99 product (default clang)
./tests/c99/run.sh --keep        # keep every generated .o file
```

Overrides: `GCC=`, `C99_CC=`, `C99_LOCK=`. Missing tools, a missing fixture,
a failed reference build, a failed differential or a failed slice-invariance
comparison are all **FAIL**; there is no skip path. The last line is exactly:

```text
PASS: c99 backend (N ok lines)
FAIL: c99 backend
```

Current state: the translator is not implemented yet, so `scripts/c99.sh`
exits 3 and the harness ends in `FAIL: c99 backend`. That is deliberate: the
gate must be red until the feature exists, never silently skipped. The
native-reference half still runs fully (15 builds + 15 runs = 30 `ok:` lines)
before the first c99 failure. The separate `--elf` mode is independent of this
paragraph: it reports, per case, what the pipeline in *this* checkout does
today (`pipeline` when `scripts/c99.sh` still exits 3).

## `scripts/c99.sh` (the product path under test)

```text
scripts/c99.sh <input.elf> <output> [--cc clang|gcc] [--opt auto|O0|O1|O2]
               [--jobs N] [--single-file] [--max-ops N] [--keep]
               [--link auto|lld|bfd|gold] [--time]
               [--c99-max-includes N] [--c99-stream] [--c99-progress]
```

### 选项一览

| 选项 | 含义 | 默认 |
| --- | --- | --- |
| `--cc <cc>` | 宿主编译器，覆盖 `$CC` | `cc` |
| `--jobs N` | 并行编译任务数 | `nproc`，无 `nproc` 时为 `1` |
| `--opt auto\|O0\|O1\|O2` | 每个分片的优化级别 | `auto`：翻译完成后按生成的 `.c` 总字节数选择，`>= 512 MiB` 用 `-O0`，否则 `-O2` |
| `--link auto\|lld\|bfd\|gold` | 链接器选择 | `auto`（有 `ld.lld` 用 lld，否则默认 `ld`） |
| `--time` | 打印 lift/translate/cc/link/total 五段耗时及分片/并行数 | 不打印 |
| `--single-file` | 生成 `<output>.d/app.c` 单文件而不是分片树 | 分片树 |
| `--keep` | 成功后保留 `.o` 与构建日志 | 不保留 |
| `--c99-max-includes N` | 透传 `--c99-max-includes N` 给翻译器（每个 code 分片的 include 预算） | 不传（沿用翻译器默认值） |
| `--c99-stream` | 透传 `--c99-stream`（流式两遍） | 不传 |
| `--c99-progress` | 透传 `--c99-progress`（进度行） | 不传 |

三个 `--c99-*` 透传选项只在显式给出时转发，默认行为与旧版完全一致。若当前
`build/x64lang` 版本较旧、把其中某个选项当作未知选项拒绝，`scripts/c99.sh`
以 `2` 退出并报 `当前 x64lang 还不支持该选项（翻译器版本较旧）`。

- `<output>` is the final native executable; the generated tree is
  `<output>.d/` and is kept.
- `--single-file` asks the translator for `<output>.d/app.c` instead of the
  sliced tree (small guests / C99-layer debugging).
- `--opt auto|O0|O1|O2` is the optimization level of every slice. The default
  `auto` measures the total size of the generated `.c` files after translation:
  `>= 512 MiB` selects `-O0`, anything smaller `-O2`, and the choice is printed
  as `c99: opt auto -> -O0 (generated C is 734 MiB)`. `O0`/`O1`/`O2` force the
  level. The fixed per-slice flags are `-std=c99 -O$OPT -fno-strict-aliasing
  -Wall -Wextra -g0 -fno-lto -c`. A `CFLAGS` inherited from the environment is
  appended after the fixed flags (so a user `-g` survives), and `-fno-lto` is
  repeated last so an inherited `-flto` can never win. The script itself never
  adds `-g`.
- `--jobs N` defaults to `nproc` (1 when `nproc` is absent).
- `--max-ops N` (`--c99-max-ops N` is an alias) is forwarded to the translator
  as `--c99-max-ops N`; `1` is the slice-invariance test.
- `--c99-max-includes N`, `--c99-stream` and `--c99-progress` are forwarded
  verbatim to the translator; without them no option is added. An older
  `build/x64lang` that answers with an unknown/unrecognised-option error makes
  the script exit `2` with `当前 x64lang 还不支持该选项（翻译器版本较旧）`.
- `--link auto|lld|bfd|gold` picks the linker (default `auto`): `auto` uses
  `-fuse-ld=lld` when `ld.lld` is installed and silently falls back to the
  default `ld`; the other values force `-fuse-ld=NAME` and fail with a
  human-readable error when that linker is not in `PATH`. The linker actually
  used is printed before linking (see below).
- `--time` prints the five stage times and the slice/job counts; it changes
  nothing else (without it no timing line appears).
- `--keep` keeps `.o` files and the build log. By default only the `.o` files
  are removed after a successful link; the source tree is always kept. On any
  failure the tree and objects are kept for diagnosis.
- Exit codes: `0` built; `1` input/tool/lift/cc/link failure; `2` usage, or a
  requested `--c99-*` passthrough option that the translator does not know;
  `3` this checkout has no C99 pipeline yet (`--backend=c99` unknown, or the
  support layer missing).

Pipeline:

```sh
build/x64lang <input> --backend=c99 -o <output>.d/        # or .d/app.c
make -C <output>.d> -jN CC=... CFLAGS=...                # slices if make exists
# otherwise, with a human-readable note:
(cd <output>.d> && find . -name '*.c' -print | sort | xargs -P N -n1 cc ... -c)
cc ... -c wasm/x64_runtime.c              -o <output>.d/x64_runtime.o
cc ... -c src/x64/c99/support/x64c_c99.c  -o <output>.d/x64c_c99_support.o
# only when there are more than 500 code slices (two-level link):
cc -r -nostdlib -fno-lto [-fuse-ld=...] -o <output>.d/x64c_group_NNN.o <64 slice .o>
cc <all .o> -nostartfiles -no-pie -fno-lto [-fuse-ld=...] -Wl,-e,_start -o <output>
```

`-nostartfiles` is required: the generated module defines the real `_start`,
while glibc's `Scrt1.o` (pulled by a plain `cc` link) defines a second one and
asks for a `main`. `-no-pie` matches the `-no-pie` native reference in
`tests/run.sh`; without it the position-dependent slices produce DT_TEXTREL
warnings. `-fno-lto` is explicit at every link step so an inherited `-flto`
cannot silently turn the final link (or a group link) into whole-program LTO.

The runtime and support layer compile in the background while the slices are
being built. Every command is printed with a `+ ` prefix, so a transcript can
be replayed. The successful build ends with the slice census and the linker
line:

```text
c99: linker ld.lld LLD 19.1.7 (...)
c99: N code slices, M data slices
c99.sh: built native executable <output>
```

The generated tree follows `docs/c99-design.md` §6.2:

```text
<output>.d/
  x64c_prefix.h      the only header: types, extern globals, prototypes
  x64c_data_NNN.c    constant arrays
  x64c_code_NNN.c    functions (<= 1500 IR ops / <= 24 functions per slice)
  x64c_main.c        _start, x64_load_image, __x64_call, init/fini
  Makefile           CC/CFLAGS/slices/link, no absolute path, no timestamp
  x64c_group_NNN.o   only with > 500 slices: 64 slice objects merged with ld -r
  <slices>.o         removed after a successful link unless --keep
  .c99/              build logs, kept only with --keep or on failure
  .c99/timed.ll      only with --time: lift output that the translator then reads
```

`.ll` input skips the lift and is handed straight to the translator; `-o`
still names the tree.

## Linker and timing (docs/c99-design.md §6.3)

Measurements below are **本机实测，随环境变化** (reference host: x86-64,
clang 19, GNU ld/lld 19, 44 CPUs). The headline numbers: the largest fixture
IR (2.3 MB) compiles in 1.08 s at `-O0` vs 4.86 s at `-O2` (4.5×), while
linking 201 objects (≈2.4 MB C, 10k functions) takes 35–41 ms (lld 35 ms,
bfd 41 ms). The conclusion in the design is that the
compile stage dominates and linking is cheap, but the script still takes the
cheap precautions so a large guest cannot regress it:

| measurement | number |
| --- | --- |
| largest fixture IR (2.3 MB) → `clang -O0 -c` | 1.08 s |
| same IR → `clang -O2 -c` | 4.86 s (4.5×) |
| 201 objects (≈2.4 MB C, 10k functions) static link, bfd | 41 ms |
| same link with `-fuse-ld=lld` | 35 ms |
| one 353 KB object through `ld -r` | 4 ms |
| 200 C files, `cc -O2 -c` with 16-way parallelism | 0.44 s |

What the script does with those numbers:

1. **Keep libc/libgcc, skip the start files.** `-nostartfiles -Wl,-e,_start`
   (not `-nostdlib`: the generated `memcpy`/`memset` and `__int128` division
   helpers `__divti3` come from libc/libgcc).
2. **Use lld when present.** `--link auto` adds `-fuse-ld=lld` if `ld.lld`
   exists, otherwise it falls back to the default `ld` with no message. The
   line `c99: linker <program> <version>` is printed before linking, where the
   version is the first line of `<program> --version`.
3. **Do not burden the linker.** Default `-g0`, no LTO (`-fno-lto` on every
   compile, group link and final link), no `-ffunction-sections` (section count
   is first-order in link time). `-g` is only present when the caller put it in
   `CFLAGS`.
4. **Bound the object count.** Up to 500 code slices the link is the plain
   single-level link. Above 500, every 64 slice objects are merged once with
   `cc -r -nostdlib` (4 ms each measured) and the final link consumes the
   groups, so symbol-table merging does not become quadratic. The script prints
   `c99: two-level link: N slices -> M groups`; groups are never collapsed
   further than 64.
5. **`--time` reports five stages** in seconds with three decimals:

   ```text
   c99: time lift=0.012 translate=1.345 cc=0.440 link=0.035 total=1.840 (jobs=44; 200 code slices, 3 data slices)
   ```

   `cc` is the wall clock of all parallel slice/runtime/support compiles, `link`
   includes any group links, and `total` is the whole script. With an ELF input
   `--time` first lifts the ELF to `.c99/timed.ll` and then runs the translator
   on that IR, which is the only way to report `lift` and `translate`
   separately; without `--time` the single `--backend=c99 <elf>` call is used.
   A `.ll` input has `lift=0.000`. On a `date` without `%N` the script falls
   back to whole seconds and prints `c99: time precision 1 s (date +%N
   unavailable)`.

## Fixture list: derived, not copy-pasted

`tests/c99/run.sh` greps the `build_fixture <source> <output> [flags...]` lines
out of `tests/run.sh` (joining backslash continuations) and uses `<output>` as
the fixture name. Today that yields 80 invocations. Adding a fixture to
`tests/run.sh` makes `--all` pick it up with no edit here.

- **core set (default, 15)**: `hello sumloop aluops wide16 cdqo divunits multi
  fsgs callstack jumptable i128 fences x87arith x87int x87cmp`
- **all**: every derived fixture.

The core set is one fixture per semantic area the emitter must get right, and
every name is an actual `build_fixture` output:

| fixture | what it forces the C99 emitter to handle |
| --- | --- |
| `hello` | `write` + `exit`, the smallest end-to-end path |
| `sumloop` | call, loop, flags, exit code 55 |
| `aluops` | wide 8/32/64-bit ALU forms at `-O0` |
| `wide16` | `0x66` 16-bit register forms at `-O0` |
| `cdqo` | `0x98/0x99` sign-extension write widths at `-O0` |
| `divunits` | `div/idiv` every width, divisor ±1, high halves, inexact negatives |
| `multi` | `write`/`writev`, several non-exit syscalls |
| `fsgs` | FS/GS bases, `arch_prctl`, mmap'd TLS block |
| `callstack` | hand-written call/ret stack ABI, indirect and tail calls |
| `jumptable` | relative-32 jump table, exit 95 |
| `i128` | 128-bit integer arithmetic (the hardest C99 type mapping) |
| `fences` | `mfence/lfence/sfence` |
| `x87arith` | x87 arithmetic (`i128`-packed 80-bit values) |
| `x87int` | x87 ↔ integer conversion |
| `x87cmp` | x87 compare plus `fnstsw` |

`insns.c`, `cmpxchg.c` and `atomics.c` exist under `tests/fixtures/` but are
**not** `build_fixture` outputs in `tests/run.sh` (they are driven by
`tests/insns.sh` and `tests/m4_atomics.sh`), so the core/`--all` derivation
rightly does not select them. The `--elf` leg does use them, through its own
table in `tests/c99/run.sh` (`elf_table`), so the ELF-atomic/SSE/string areas
are covered without touching `tests/run.sh`.

`--all` also runs the PIE/oracle/trap fixtures (`addrfunc*`, `ifunc*`,
`vtable`, `badop`, `badaddr`, `reachable`, `mprotect`, ...). They terminate on
the host but some exit non-zero or trap on purpose; the differential still
compares their stdout and exit status, so they are meaningful, just slower.
`--all` then runs the `--elf` leg as well.

## ELF 覆盖模式（`--elf`）

核心集按“每个语义区一个夹具”覆盖**指令/UUT 语义**，`--elf` 覆盖的是另一维度：
**ELF 功能完整性**。同一个夹具只回答一个问题——这份 ELF 用到的 ELF 特性
（PT_TLS、`DT_INIT`/`init_array`、IFUNC 槽、多 DSO、`setjmp` 保存的 rip、
ELF 级的 128 位助手、x87/SSE 的调用约定、原子语义、浮点、字符串例程、函数指针）
能不能经 `scripts/c99.sh` 走到“产物 stdout 与退出码和参考逐字节一致”。

判据与核心集相同：**native 参考的 stdout 字节 + 退出码** vs
`scripts/c99.sh <同一份 ELF>` 产物。参考有三种来源，全部写进表里：

| `ref` 列 | 参考是什么 | 用在哪 |
| --- | --- | --- |
| `-` | 同一个二进制原生跑 | 绝大多数用例 |
| `<name>` | 另一个夹具的原生跑（`*_oracle`：IFUNC 槽只有那一步在 C 里填） | `ifunc`、`ifunc_ptr` |
| `expected:<p>` | `tests/expected/<p>` 里钉住的退出码（stdout 取同名 `.out`，否则 `empty.out`） | 多 DSO（`main_add`、`dlopen`） |

### 类别 → 夹具 → 验证 ELF 的哪一部分

类别（表里的 `category`，也是 `ok:`/`FAIL:` 行括号里的名字）、夹具、以及
该用例**只**为这一条 ELF 特性而存在的原因：

| 类别 | 夹具 | 验证 ELF 的哪一部分 |
| --- | --- | --- |
| `tls` | `fsgs`、`tls`(新增) | `PT_TLS` 段与 variant-II 静态 TLS 块：`__thread` 访问被链接器折成 TPOFF64 常量（`tp-&var` 是链接期常量，两条腿必须相同），以及 `arch_prctl(ARCH_SET_FS/GS)` 装基址、`%fs:`/`%gs:` 覆盖。`fsgs` 覆盖机制，`tls` 覆盖“镜像里真的有 PT_TLS” |
| `initfini` | `init_array`、`fini_zero` | `.init_array`/`.fini_array` 表项（零长度 `.text` 桩的 `frame_dummy` 形状）与 `DT_INIT`/`DT_FINI`、`_fini` 尺寸为 0 的边界 |
| `ifunc` | `ifunc`、`ifunc_ptr` | `.rela.plt` 里的 `R_X86_64_IRELATIVE`：槽位必须由启动步骤（`@x64_apply_ifuncs`）先解析，直接 `call @plt` 与把 `.plt` 桩当地址存进函数指针两条路径都要走对 |
| `dso` | `main_add`、`dlopen` | `DT_NEEDED`/`DT_RUNPATH`/SONAME、跨模块 `R_X86_64_PLT32` 与 GLOB_DAT、`dlopen`/`dlsym`/`dlclose` 的未定义符号（runtime trampoline） |
| `setjmp` | `setjmp`、`ljmp` | 保存的 rip 不是函数入口而是**块**入口：`setjmp` 的返回点与 `longjmp` 的块级 resume（内部块的 dispatcher 项） |
| `i128` | `i128` | ELF 里 64×64→128 的乘积/除法：C99 侧必须落到 `__int128`（或 `__multi3`/`__divti3`），是最难的整数类型映射 |
| `x87` | `x87arith`、`x87cmp` | x87 寄存器栈（80 位值装在 `i128` 里）与 status word/compare/`fnstsw` |
| `sse` | `sse`、`ssepack` | SSE/SSE2 的 128 位向量：packed 整数、unpack/interleave、packed 位运算与 compare 家族 |
| `atomics` | `atomics`、`cmpxchg` | `LOCK` 前缀的 RMW（`atomicrmw`）、`cmpxchg` 与 `mfence` 的顺序语义 |
| `fp` | `ssefp2`、`cvtround` | packed/scalar 浮点算术、`sqrt`、min/max、`shufps`，以及 cvtt/cvt 到整数与 MXCSR 舍入模式 |
| `strmem` | `strcov` | `movs/stos/lods/cmps/scas` + REP/DF：glibc/musl 的 `memcpy`/`memset`/`strlen`/`memcmp` 形状（C99 产物必须自带这些例程） |
| `funcptr` | `callstack`、`fnpsave`、`jmpind` | 函数指针（abs64/取地址/`.data` 槽/`movq $impl,cell(%rip)`）与间接 `call`/`jmp` 的 dispatcher，含手写 call/ret 栈 ABI。`funcptr` 本身不收：它的 VEX 候选（`op_avx`）能经函数指针表进可达集，默认提升必须硬失败，只有 `--lift-all` 的跳过协议能过，而 `scripts/c99.sh` 没有这个透传；`fnpsave` 是同一类里不带该前置条件的夹具 |

夹具来源：`derived` 直接从 `tests/run.sh` 的 `build_fixture` 清单继承
（源码与 flags 都继承，所以夹具定义只有一处）；`plain` 是本表自己用
`FIXTURE_FLAGS` 构建的既有夹具（`atomics.c`、`cmpxchg.c`、`sse.c`、
`ssepack.c`、`ssefp2.c`、`cvtround.c`、`strcov.c`，都是 `tests/insns.sh` /
`tests/m4_atomics.sh` 已经在用的）；`m2main` 复刻 `docs/m2-design.md` §11.2
的 PIE 主程序配方并在同目录构建它 `DT_NEEDED` 的 `.so`。

新增夹具只有一个：`tests/fixtures/tls.c`。其余类别在既有夹具里都有对应物，
所以 `--elf` 不复制它们，直接用。

### 报文

每个用例一行，成功与失败都可 grep：

```text
ok: fsgs (tls)
FAIL: fsgs (tls): translate/compile failure (pipeline unavailable, scripts/c99.sh exit 3): c99.sh: ...
```

`FAIL` 行括号后的一行原因**一定**以失败类型开头，这就是“是翻译/编译失败还是
运行结果不符”的判定依据；类型只有六种，末尾的 `elf failure types:` 按它们计数：

| 类型 | 含义 | 判定方式 |
| --- | --- | --- |
| `pipeline` | 本 checkout 没有 C99 流水线 | `scripts/c99.sh` 退出 3（不认识 `--backend=c99` 或支持层缺失） |
| `translate` | 提升/翻译/`cc`/链接失败 | `scripts/c99.sh` 退出 1；原因取自日志里第一条真正的诊断（没有则取脚本自己的 `c99.sh:` 判决行） |
| `usage` | 选项/工具用法错误 | `scripts/c99.sh` 退出 2（例如翻译器版本旧、不认识 `--c99-*`） |
| `build` | 脚本说成功却没有产物 | 退出 0 但 `<out>` 不是可执行文件 |
| `runtime` | 产物跑出来的结果不符 | 退出码不等，或 `cmp` stdout 不同；原因里给 `exit X, want Y` 和第一行 `diff` |
| `reference` | 连参考都没建立 | 夹具没编译出来、`ref` 名字不在推导清单里、`tests/expected` 文件读不出 |

收尾三行（`--elf` 与 `--all` 的 elf 段都有）：

```text
elf coverage: 0 passed, 23 failed (of 23)
elf failures by category:
  tls       : 2 failed (pipeline 2)
  ...
elf failure types: pipeline 23;
```

`--elf` 单独跑时末行是 `PASS: c99 elf coverage (N ok lines)` 或
`FAIL: c99 elf coverage`，有 failed 就 exit 1。所有用例都报 `pipeline` 时说明
整条流水线还没有，不存在“某类夹具的问题”；一旦流水线出现，失败会按类别
分开，`./tests/c99/run.sh --elf --only <name>` 可以单条复现。

### 与默认/`--core`/`--all` 的关系

- 默认与 `--core` **完全不变**：既不选 `--elf` 的用例，也不打印它的任何行；
- `--elf` 是独立模式，只跑这一条腿（`--only <name>` 进一步缩到一个用例）；
- `--all` = 全量派生夹具（差分 + 切片不变性）+ `--elf`，失败都计入同一个
  `NFAIL`，末行仍是 `PASS/FAIL: c99 backend`。

### 边界（当前如实记录）

- 多 DSO 的 c99 腿正解应有一个 `--lib <dso>` 透传，而 `scripts/c99.sh` 现在**没有**
  这个选项。harness 用 grep 检测：一旦脚本支持，同一条用例自动带上，不需要改表；
  现在没有时依赖翻译器从输入所在目录解析 `DT_NEEDED`（`main_add` 与
  `libadd.so` 同目录，因此这条用例能真正通过），解析不了时失败行会显式写上
  `[needs the --lib libadd.so passthrough, ...]`，不把“工具缺口”记成夹具的问题。
- `dlopen` 的原生参考需要宿主 libc 提供 `dlopen`，而 `-nostdlib` 的 M2 夹具
  没有 `DT_NEEDED libc.so.6`，所以本机原生跑会 `symbol lookup error`。这类用例
  改用 `tests/expected/m2/*.exit` 钉住的退出码，并在不一致时打一行
  `note: ... the pinned oracle ... is used instead`（`main_add` 在本机能原生跑
  到 42，就不会有这行）。
- `stdout` + 退出码，不比 stderr（理由与核心集相同：诊断里带地址/路径）。

## Artifacts

Everything lives under `build/c99/` and is recreated on every run:

```text
build/c99/all.tsv            derived fixture records
build/c99/selected.tsv       the subset this run selected
build/c99/fixtures/<x>       native reference executables
build/c99/artifacts/<x>      c99 executable, default slicing
build/c99/artifacts/<x>.d/   its C99 source tree
build/c99/artifacts/<x>.min  c99 executable, --max-ops 1
build/c99/artifacts/<x>.min.d/
build/c99/<x>.ref.out/.err   reference stdout/stderr
build/c99/<x>.ref.rc         reference exit status
build/c99/<x>.c99.out/.err   default-slicing stdout/stderr
build/c99/<x>.min.out/.err   minimal-slicing stdout/stderr
build/c99/logs/<x>.gcc.log   reference build log
build/c99/logs/<x>.c99.log   scripts/c99.sh transcript (default slicing)
build/c99/logs/<x>.c99-min.log
build/c99/elf/table.tsv      the --elf case table (category|name|recipe|...)
build/c99/elf/selected.tsv   the --elf subset this run selected
build/c99/elf/results.tsv    <category>|<name>|ok/fail|<failure type>
build/c99/elf/fixtures/<x>   --elf native references (and the m2 *.so)
build/c99/elf/artifacts/<x>  --elf c99 executable
build/c99/elf/logs/<x>.c99.log / <x>.gcc.log
build/c99/elf/<x>.ref.native.out/.err   the reference run
build/c99/elf/<x>.c99.out/.err          the c99 product run
```

## Known limitations

- **stdout and exit status only.** stderr is recorded for debugging but not
  compared: `__x64_trap`/`__x64_bad_addr` diagnostics carry addresses/paths
  that legitimately differ between a native reference and a lifted run.
- **Core/`--all` fixtures are single-module.** The derivation reads
  `build_fixture`; the M2 DSO/dlopen legs (`--lib`, `--lib-path`) are built by
  other sections of `tests/run.sh` and are not part of the core gate. The
  `--elf` leg carries its own `dso` cases (`main_add`, `dlopen`) and passes
  `--lib` only when `scripts/c99.sh` has that passthrough, so those cases
  report the missing passthrough instead of pretending the ELF is fine.
- **Minimal slicing is deliberately expensive.** `--max-ops 1` can emit
  thousands of one-instruction slices per fixture; `make -j`/`xargs -P`
  amortises that, but `--all --max-ops`-style runs are not cheap. Iterate with
  `--only <fixture>`.
- **`--all` has no per-fixture timeout.** It runs every derived fixture natively
  before comparing, and the negative fixtures are built on purpose to be
  *refused by the lifter*, not executed: `init_bad` spins forever natively on
  this host. That is pre-existing behaviour of the native-reference loop (not
  of `--elf`, whose 23 cases all terminate). Use `--core`, `--elf` or
  `--only <fixture>` while iterating.
- **`--time` does an extra IR round-trip** (`--backend=ir` then
  `--backend=c99` on the `.ll`) so `lift` and `translate` can be reported
  separately; it is a diagnostic mode, not the default pipeline.
- **Determinism is the fixture's job.** `cpuid`, `rdtsc` and `xgetbv` style
  fixtures are not in the core set: a native run may observe the host's real
  CPU while the lifted model observes `tests/expected/*.out`'s model.
- **Lock file is separate** (`/tmp/x64lang-c99.lock`, override with
  `C99_LOCK=`). It must not be `tests/run.sh`'s `$LOCK`: that script exports
  `LOCK`, and a child flocking the inherited file would deadlock.
- This script does not run `tests/run.sh`; when the translator lands the
  integrator wires it in as `L40`/`L42` and keeps `PASS: x64lang M4` as the
  overall last line.