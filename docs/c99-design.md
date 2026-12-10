# C99 后端设计（`--backend=c99`）

> 状态：**实施中**。目标：让同一个 ELF 走 `lift → LLVM IR → C99 源码 → 宿主 cc`
> 这条链，产物是**标准 C99 源码**，编译后行为与 `--backend=ir` 的 native
> 参考逐字节一致。
>
> 验收命令（本设计的成功定义）：
>
> ```sh
> ./build.sh
> ./tests/c99/run.sh            # 末行 PASS: c99 backend (N ok)
> ./tests/run.sh                # 末行 PASS: x64lang M4（新增 L40+ 腿全绿）
> ```

## 1. 为什么走 IR，而不是在 lifter 里再写一个后端

现有两条代码生成路径：

- `--backend=ir`：`lift → LLVM IR 文本 → clang`（M0–M4 的参考链）；
- `--backend=direct`（默认）：`lift → wasm32 二进制`，**自己的**指令语义、块结构、
  标志状态机、x87/SSE 模型（`src/x64/wasm/`，约 1.9 万行，14 次提交才成为默认）。

C99 后端如果照 direct 的样子再做一遍 x86 语义，就是第三份语义实现、第二份 flags/
x87/SSE 模型，长尾（未支持指令、边界语义、回归）要三倍维护。走 IR 则是：

```text
ELF ──x64.lift──▶ LLVM IR 文本 ──x64.c99──▶ 可读的 C99 源码 ──cc──▶ 原生可执行文件
                        │
                        └── 已有的 verify/差分/参考实现全部复用
```

语义只有一份（lifter），C99 层只做**格式转换**：类型映射、指令映射、控制流映射。
新增一条 guest 指令时，lifter 一改，`--backend=ir`、`--backend=direct`、
`--backend=c99` 同时受益（direct 仍需自己的编码器，但语义答案在 lifter 的 IR 里）。

代价（诚实记录）：C99 后端的输入是 IR 而不是解码器输出，所以它天然依赖
`x64.ir` 的文本格式；IR 里出现新形态（新类型、新 intrinsic）时，C99 层要么支持、
要么**硬错误**（不允许静默降级）。

> **为什么不用现成的 LLVM → C 后端？** 实测本机 LLVM 19：`llc -march=c` 报
> `invalid target 'c'`（LLVM 的 C 后端在 3.x 就被删了），也没有 `llvm-cbe`
> 可执行文件。社区复活的 llvm-cbe 绑定特定 LLVM 大版本，对 `i128`/向量/原子的
> 覆盖不全，输出不可审计，更接管不了本项目的客户机内存与 trap 语义。
> clang 能做的是**编译** C99（我们用 `-std=c99` 编译产物），不是**输出** C99。
> 所以这一层只能自己写：每条 IR 指令一枚模板，可读、可测、可审计。

## 2. 流水线与 CLI

```text
x64lang <elf> --backend=c99 -o app.d/     # 多文件源码树（默认；cc 可并行编译）
x64lang <elf> --backend=c99 -o app.c      # 单文件（小程序/调试用）
x64lang <elf> --backend=c99 -o app.d/ --c99-max-ops 1500 --c99-jobs 16
x64lang <elf> --backend=c99 -o app.d/ --c99-stream --c99-progress
x64lang <elf> --backend=c99 --c99-target=c6os -o app.d/   # c6os 模块树（§6.7）
scripts/c99.sh <elf> <out> [--cc clang] [--jobs N]
              [--c99-max-includes N] [--c99-stream] [--c99-progress]
```

`--backend=c99` 的六个选项（只在 C99 后端下起作用；别的后端像对待
`--c99-max-ops` 一样忽略它们。带数值的三个做正数校验，0/非数/缺参数一律退出 2，
错误文案与 `--c99-max-ops`/`--c99-jobs` 一致；`--c99-target` 只接受 `native`/
`c6os`，其它值退出 2）：

| 选项 | 默认 | 作用 |
| --- | --- | --- |
| `--c99-max-ops N` | 1500 | 一个 code 分片最多几条 IR 指令（§6.2 规则 3） |
| `--c99-jobs N` | 无 | 写进生成的 `Makefile` 的 `-j` 提示（不改变产物） |
| `--c99-max-includes N` | 自动增长：从 64 起，上限 16384 | 一个 **code** TU 最多 include 几个 `x64c_proto_*.h`（§6.2 规则 9）。默认**不是**硬上限：切不动时规划器按 2 的幂涨到当前计划的实际需要（实测 913 → 1024），最多 16384，并往 stderr 打一行 `x64lang: a translation unit needs 913 prototype headers (budget 64): raising --c99-max-includes to 1024 for this run`；超过上限仍是硬错误。显式传 N 则**关闭自动增长**，N 就是硬预算 |
| `--c99-stream` | auto | 两遍流式翻译（§6.4）：峰值内存 = 模块表面 + 一个函数，产物与整模块路径**逐字节相同**。默认 auto：lift 出的 IR 超过 32 MiB（`IR_FILE_MAX`，整模块路径的硬上限）时驱动在翻译前自动选中流式路径，并往 **stderr** 打一行 `x64lang: IR is ... above the 32 MiB whole-module cap: translating incrementally ...`（stdout 不变）；显式传入则任何大小都强制流式。没有"强制整模块"的开关：超过上限时那条路径本来就不能跑 |
| `--c99-progress` | 关 | 每 100 个函数往 **stderr** 打一行进度（函数数/分片数/已写字节）；stdout 永远为空，进度也绝不进生成文件 |
| `--c99-target native\|c6os` | native | 目标宿主。`native` 是 host `cc` + 真实 Linux 进程镜像，产物与引入该选项之前**逐字节相同**；`c6os` 产出自由站立 C，由生成的 Makefile 用 clang 按 TU 编成 c6wasm 模块（入口、syscall 接缝、Makefile 都不同，见 §6.7）。只改"给谁编译"，不改 lift/IR/分片 |

`-o` 以 `.c` 结尾 → 单文件；否则当目录，产出多文件源码树（见 §6.2）。产物树自带
`Makefile`（`make -j` 增量编译），`scripts/c99.sh` 用它或自己开 N 个 `cc -c`。

`scripts/c99.sh` 的编译命令（每个分片一条，最后链接）：

```sh
cc -std=c99 -O2 -fno-strict-aliasing -Wall -Wextra -c x64c_code_0007.c -o x64c_code_0007.o
cc ... -c wasm/x64_runtime.c  src/x64/c99/support/x64c_c99.c
cc *.o -Wl,-e,_start -o app
```

- 运行时复用 `wasm/x64_runtime.c`（它同时按 native 编译，M0 起就在用）：
  客户机内存窗口、12 个 syscall、`-errno`、trap 记录、ABI 3 探针全部不变。
- 客户机 mmap 窗口按目标分档（`src/x64/machine.c6`）：`--c99-target=native` 用
  `MMAP_BASE_NATIVE`/`MMAP_SIZE_NATIVE`（`0x40000000` / 256 MiB），因为窗口就是
  生成的 `@x64_mmap` 数组，`.bss` 预留、内核按需映射；`--c99-target=c6os` 与
  `--backend=direct` 一样要由 wasm32 线性内存逐字节兜底，保持 16 MiB。基址刻意
  避开 `[0x10000000, 0x20000000)`（模块区）：压上去会让所有 `--lib` / `--rtld`
  程序在 `link_assign_bases` 里报 overlap。理由与影响见 `docs/wasm.md` §4：真实
  客户机分配器（按 region `mmap`、trim 时整段 `munmap`）在大 store 上会有几十 MiB
  同时存活的映射。
- `--backend=c99` 与 `--backend=ir` 共用 lift 与程序模型（多 DSO、reloc、init/fini、
  dispatcher、SMC trap），差别只在最后一个写文件的步骤。
- 选项边界：`--backend=c99` 下 `--dump-ir` 仍可打印 IR；`--soft-mmu` 家族、
  `--program-module`、`--rtld`、`--cache-dir` 在 C99 后端**按名拒绝**（与 direct
  相同的处理方式），不做半实现。

## 3. IR 子集（从基线跑出的 192 个模块实测）

类型：`i1 i8 i16 i32 i64 i128`、`float double`、`ptr`、结构 `{ i64, i1 }`、
聚合 `[N x T]`，向量 `<2 x i64> <4 x i32> <2 x i32> <8 x i16> <16 x i8>`
`<4 x float> <2 x double>` 以及对应的 `<N x i1>` 掩码。**没有** `x86_fp80`
（x87 寄存器用 `i128` 装 80 位，见 `docs/semantics.md` §x87）、没有 `fp128`、
没有 `addrspace`、没有异常边（`invoke`/`landingpad`）、没有 `blockaddress`。

指令（实测出现次数，降序）：

```text
icmp select llvm.ctpop.i8 phi llvm.memcpy.p0.p0.i64 switch
fcmp llvm.cttz.i64 llvm.ctlz.i64 extractelement insertelement fptosi sitofp
fsub atomicrmw shufflevector extractvalue cmpxchg fence fdiv cttz/ctlz i16/i32
fmul fadd llvm.sqrt.{f32,f64,v4f32,v2f64} fptrunc fpext
```

另有 `add sub mul udiv srem urem shl lshr ashr and or xor zext sext trunc
bitcast inttoptr getelementptr load store alloca br ret call`、`unreachable` 与
`undef`/`zeroinitializer`/`poison` 常量。整数谓词：`eq ne slt ult ule ugt uge sge sgt`；
浮点谓词：`oeq ogt olt oge ole olt uno une ugt uge ord`。

**关键结论**：只有 `i128`、`<2 x double>` 家族和 `atomicrmw`/`cmpxchg`/`fence`
需要 C99 之外的手段，其余都是普通整数/指针/浮点运算。

## 4. C99 映射

### 4.1 类型

| IR | C99 |
| --- | --- |
| `i1` | `uint8_t`（值恒 0/1；`zext` 即直接转换） |
| `i8/i16/i32/i64` | `uint8_t/uint16_t/uint32_t/uint64_t` |
| `i128` | `x64c_u128`（`__int128` 可用时 typedef，否则 `{u64 lo, hi}` + 支持函数） |
| `float/double` | `float/double` |
| `ptr` | `uint8_t *`（**不是**类型化指针，IR 里 ptr 是裸地址语义） |
| `<N x iM>` | `x64c_vN_iM`（union/struct of lanes） |
| `<N x float/double>` | `x64c_vN_f32/f64` |
| `<N x i1>` | `uint32_t` 位掩码（lane 0 是 bit 0） |
| `{ i64, i1 }` | `x64c_pair`（`cmpxchg` 的唯一聚合结果） |
| `[N x T]` | 同名 C 数组（只出现在全局/字符串常量） |

指针统一 `uint8_t *` 的好处：`getelementptr` 退化成 `base + offset`（全部字节偏移），
与 IR 语义逐字节对应，不需要 `-fno-strict-aliasing` 之外的别名假设；坏处是可读性略差，
用一次性注释行 `/* %t7 = gep @x64_win_base + 8 */` 补偿（`grep` 可查）。

### 4.2 值与指令

- SSA：每个 `%tN` 一条块内声明 `u64 tN = ...;`（作用域 = 块；`icmp` 结果也声明，
  由 cc 折叠）。**禁止**把 SSA 值提升为函数级变量，否则跨块重名会错、且 `phi` 会退化成
  赋值链——`phi` 一律在源块里 `tN = tPred;`。
- 整数算术一律**无符号**类型（wrap 语义），有符号语义只在比较、`sdiv/srem`、
  `ashr`、`sext`、`sitofp` 上按位显式处理；`ashr` 用
  `(u64)(((i64)a) >> b)` 的显式符号填充实现，不依赖实现定义的右移。
- `select` → `(cond ? a : b)`；`icmp` → `(a < b)` 之类的 C 关系运算；
  `fcmp` 的 `uno/ord/ueq/...` 用 `isnan` + 关系组合展开。
- `zext/sext/trunc/bitcast` → C 强制转换（`ptr <-> i64` 用 `(uint8_t *)(uintptr_t)`）；
  `inttoptr`/`ptrtoint` 同理。
- `getelementptr` → `base + 常量/变量字节偏移`（结构字段偏移由解析器算好）。
- `alloca` → 块级 `uint8_t bufN[Size] __attribute__((aligned(8)))` 的 C99 写法
  （`_Alignas` 不可用，退化为 `union` 对齐包或 8 字节对齐的 `uint64_t` 数组）。
- `llvm.memcpy` → `memcpy`；`ctpop/ctlz/cttz` → 支持层函数（不要求内建，但要
  `__builtin_popcountll` 可用时才用）；`llvm.sqrt` → `sqrtf/sqrt` + `x64c_sqrt_v*`。
- 终端指令 `unreachable` → `x64c_abort_unreachable(`地址`)`（noreturn）。

### 4.3 客户机内存与 trap

IR 里所有客户机访问都已经过 `x64_addr`/`x64_store_addr`/`__x64_bad_addr`/
`__x64_perm_read` 等 helper，这些 helper 本身就在 IR 模块里（由 lifter 发射）。
所以 C99 层**不需要**自己做地址检查，只需要把 `load volatile` / `store volatile`
翻成对 `uint8_t *` 的**显式 `memcpy`**（≤16 字节）或 `volatile` 访问，
避免未对齐 UB：

```c
/* load volatile i64, ptr %p, align 1 */
u64 t7; memcpy(&t7, p, 8);            /* 未对齐安全 */
```

`load/store` 的 `align 1` 在 IR 里表示"不保证对齐"，因此**一律**走 `memcpy`；
`align >= 宽度` 时也用 `memcpy`（cc 会折叠成单条访存）。

### 4.4 标志位与 x87

不需要映射：flags 与 x87 都是 IR 里的显式整数运算（`and`/`or`/`icmp`/`select` 组合），
C99 层照搬即可。`docs/semantics.md` 的语义由 lifter 负责，本后端不重复解释。

### 4.5 原子与 fence

- `atomicrmw {xchg,add,sub,and,or,xor} ... seq_cst` → 支持层函数
  `x64c_a_xchg_u32(ptr, val)` 等；实现优先 `__atomic_*`（gcc/clang 内建，
  `-std=c99` 下可用），否则退化为 `volatile` 读改写并**在文档里标注不是真原子**。
- `cmpxchg` → `x64c_cmpxchg_u32(ptr, cmp, new)` 返回 `x64c_pair{旧值, 成功}`。
- `fence seq_cst` → `__atomic_thread_fence(__ATOMIC_SEQ_CST)`。

### 4.6 中止：`__x64_trap` / `__x64_bad_addr` 是 `noreturn`

IR 里这些调用后面都跟 `unreachable`。C99 层把它们声明为
`_Noreturn`（C11）/`__attribute__((noreturn))`，由 runtime 直接 `exit(...)`；
**不使用** `setjmp/longjmp`：runtime 的这些入口本来就不返回（M1 起如此），
C 后端只需要如实声明，避免 cc 在调用后继续生成代码。

## 5. 全局与入口

- `@x64_mem` 等 5 个窗口、`@x64_image_*`、`@x64_mod_*`、`@x64_sym_*`、
  `@x64_dispatch_*`、`@x64_img_<m>_<k>` 常量：全部按 IR 原样发射成 C 全局对象
  （`uint8_t x64_img_0_1[32] = {0xb8, ...};`，每行 16 字节；分片规则见 §6.2）。
- `@x64_win_ptr` 是 `[32 x ptr]`，C 里是 `uint8_t *x64_win_ptr[32]`；
  `[0 x ptr] zeroinitializer` 退化为 1 元素哑数组（C99 不允许 0 长度数组）。
- `_start` 保持 IR 的签名 `uint64_t _start(void)`；`scripts/c99.sh` 链接时用
  `-Wl,-e,_start`，与 `--native` 参考一致。
- c6os 目标（§6.7）不用上面这条入口：`x64c_native_entry` 是 x86-64 裸汇编，
  c6wasm 模块里没有内核给的进程初始栈。生成的 Makefile 的 wasm-ld 链接
  直接导出 lifted 的 `_start: () -> i64`（`--export=_start`），没有 c6c
  合成 `_start→main` 那一跳；shell 的 `uint64_t main(void) { return _start(); }`
  只为手工 c6c 编译保留、未导出。退出码就是同一个 lifted `_start` 的
  返回值，客户机侧看不到差别。

## 6. 文件布局与所有权

```text
src/x64/c99.c6             唯一编译单元：`module x64.c99;`，#include 下面八份 part
src/x64/c99/ast.c6         LLVM IR 的 AST（类型、值、指令、函数、全局）
src/x64/c99/parse.c6       文本 IR 解析器（lexer + 递归下降，接受 §3 的子集）
src/x64/c99/emit.c6        核心：模块头、全局、函数壳、值/常量打印
src/x64/c99/emit_int.c6    整数 ALU、icmp、select、移位、乘除、转换
src/x64/c99/emit_fp.c6     float/double、fcmp、SSE 向量、fptosi/sitofp、sqrt
src/x64/c99/emit_mem.c6    load/store/gep/alloca/memcpy/全局寻址
src/x64/c99/emit_cf.c6     br/switch/phi/call/ret/unreachable + dispatcher
src/x64/c99/emit_atomic.c6 atomicrmw/cmpxchg/fence
src/x64/c99/support/x64c_c99.h   C99 侧支持层（类型 + inline）
src/x64/c99/support/x64c_c99.c   支持层实现（i128、向量、原子、位运算）
scripts/c99.sh             端到端脚本（lift → C → cc → 可执行）
tests/c99/run.sh           C99 后端验收（差分，见 §7）
tests/ir/*.ll              固定 IR 语料（由基线跑出，随仓库提交）
```

**一个模块，八份 part，不是一个 part 一个模块。** 八份 `c99/*.c6` 都以
`module x64.c99;` 开头，只由 `src/x64/c99.c6` 按依赖顺序 #include
（AST → parser → emitter 核心 → 五个指令组），`src/x64/c99.c6` 是唯一被
`c6c`/`build.sh` 编译的文件：`build.sh` 的 `src/x64/*.c6` glob 只会捡到它，
`src/x64/c99/*.c6` **永远不单独编译**（单独编译一份 part 直接语法错：
`此处要 ';'`）。理由在 §6.6：c6c 的 `import` 只内联**声明**，跨模块调用在链接期
是未定义符号，所以"父文件 #include 自己的 part、全在一个翻译单元里"才是当前
工具链支持的做法；仓库里 `src/x64/lift.c6` 已经是这个模式（它 #include
`src/x64/lift/*.c6`，十四份 part 合成一个编译单元），c99 照抄它。同一个理由也决定
单元测试：`tests/run.sh` 只跑一次 `c6c -I src -test src/x64/c99.c6`（模块名
`c99`），没有 per-file 的 `-test src/x64/c99/*.c6`。

接口（冻结，两个 worker 各自实现同一份契约；所有 part 同属 `module x64.c99;`，
所以下面的"模块名"只是归属注释，不是 c6c 的模块边界）：

```c
/* c99/parse.c6： */
Module!error parse_text(const char *path);        /* 解析一个 .ll 文件 */
Module!error parse_bytes(const u8 *p, u64 n);     /* 内存里的 IR */
void print_module(Module *m, Buf *out);           /* 规范化回写（回环测试用） */

/* c99/emit.c6： */
/* 唯一的对外入口。out_path 以 ".c" 结尾 -> 单文件，否则当目录做多文件（§6.2）。 */
void!error translate(Module *m, const char *out_path, EmitOpts *opt);
```

### 6.1 冻结的核心 emitter 契约（`emit.c6` 实现，`emit_*.c6` 调用）

```c
module x64.c99;              /* 八份 part 同一个模块；AST 类型靠 #include 顺序可见 */

struct EmitOpts {
    u32 max_ops_per_file;     /* 每个函数分片的 IR 指令上限，0 = 默认 1500 */
    u32 max_funcs_per_file;   /* 每个函数分片的函数个数上限，0 = 默认 24 */
    u32 max_data_bytes;       /* 每个数据分片的字节数上限，0 = 默认 65536 */
    u32 jobs;                 /* 只写进 Makefile 的 -j 建议值，0 = 不写 */
    bool single_file;         /* 真：全部写进 out_path 一个 .c */
};

struct Emit {
    x64.ir.Buf *out;    /* 当前分片的输出缓冲（x64.ir 的 Buf） */
    Module *m;          /* 当前模块 */
    Function *fn;       /* 当前函数，模块级输出时为 0 */
    u32 tmp;            /* 下一个 C 临时名序号（t1, t2, ...） */
    u32 indent;         /* 缩进层数，一层 2 空格 */
    u32 line;           /* 正在发射的 IR 行号，硬错误用 */
};

void put_str(Emit *e, const char *s);          /* 追加，不换行 */
void put_u64(Emit *e, u64 v);                  /* 十进制 */
void put_line(Emit *e, const char *s);         /* 缩进 + s + "\n" */
char *c_type(Emit *e, Ty *ty);                 /* C99 类型名，静态环形缓冲 */
char *c_tmp(Emit *e);                          /* 新临时名，静态环形缓冲 */
void put_value(Emit *e, Val *v);               /* 打印一个值，不换行 */
void put_label(Emit *e, u32 block_id);         /* 打印 "Lbb_<id>" */

/* 五个指令组，各自在自己的文件里；返回 0 表示“不是我这组”，1 表示已发射。
 * 任何不支持的形态必须返回硬错误（带 e->line），不允许静默跳过。 */
bool!error emit_int_insn(Emit *e, Insn *in);     /* emit_int.c6 */
bool!error emit_fp_insn(Emit *e, Insn *in);      /* emit_fp.c6 */
bool!error emit_mem_insn(Emit *e, Insn *in);     /* emit_mem.c6 */
bool!error emit_cf_insn(Emit *e, Insn *in);      /* emit_cf.c6 */
bool!error emit_atomic_insn(Emit *e, Insn *in);  /* emit_atomic.c6 */

void!error translate(Module *m, const char *out_path);   /* 唯一对外入口 */
```

`emit.c6` 的 `switch (in->op)` 顺序调用这五个函数，第一个返回 1 的负责发射；
五个都返回 0 就是本设计没有覆盖的操作码 → 硬错误。

### 6.2 输出分片与并行编译

一个大 guest（busybox 级）的 IR 有 10 万+ 行；单文件 C 会让 `cc` 变成一次
不可并行的长任务，且改一行就要全量重编。所以默认产物是**多文件源码树**：

```text
app.d/
  x64c_types.h        所有类型定义（%x64.state 等），很小，人人 include
  x64c_globals.h      extern 全局（窗口/dispatch 表等）；超过 64 KiB 再切 _NNN
  x64c_proto_000.h    第 0 个 code 分片里那些函数的原型（每片一个原型头）
  x64c_proto_001.h    ...
  x64c_data_000.c     数据分片：@x64_mem/@x64_stack/... 窗口、@x64_image_*、
                      @x64_mod_*/@x64_sym_*/@x64_dispatch_*/@x64_img_<m>_<k> 常量
  x64c_data_001.c     ...（每片 <= max_data_bytes 字节，见下）
  x64c_code_000.c     函数分片：一个分片里 <= max_funcs_per_file 个函数、
                      <= max_ops_per_file 条 IR 指令
  x64c_code_001.c     ...
  x64c_main.c         _start、x64_load_image、x64_apply_relocs、x64_apply_ifuncs、
                      __x64_call、x64_init_module/fini_program（IR 里已有的那些）
  Makefile            CC/CFLAGS/分片列表 + 链接规则，`make -j` 增量
```

规则（都是为了编译时间与可并行）：

1. **没有"全量头"**：跨文件引用只走 `x64c_types.h`（类型）+ `x64c_globals.h`
   （extern 全局）+ 被调函数所在分片的 `x64c_proto_NNN.h`。每个 code 文件在发射时
   已经知道它调用了哪些函数（来自自己的 `call` 指令），据此算出需要 include 的
   原型头集合（`call *r/m` 这类间接调用不需要原型）。这样单个 TU 的头解析量
   只和"它调用的分片数"有关，不随 guest 总函数数增长。
2. **原型头与 code 分片一一对应**：第 N 片的原型只在 `x64c_proto_N.h` 里；同片内的
   函数互相调用只 include 自己的头。改一个函数只会让它的分片、它的原型头以及
   **调用它的**分片重编（增量友好）。
3. **分片大小有上界且确定**：按 IR 顺序切，`<= max_ops_per_file` 条指令且
   `<= max_funcs_per_file` 个函数封一片。默认 1500 条/24 个函数——`cc -O2` 每片
   约 0.1–0.3 秒，几百片在 16 核上就是几秒级。
4. **数据分片按字节切**：`@x64_img_*` 字节数组按 `max_data_bytes`（默认 64 KiB）切块，
   块名 `x64_img_<m>_<k>_<chunk>`；一片数据文件里只放常量数组，不放代码
   （常量初始化器是 cc 解析最慢的部分，单独切开才能并行）。
5. **整数常量数组的写法**：16 字节一行 `0xb8, 0x01, ...`（一行 16 个 token），
   不用字符串字面量（长度/转义会把可读性和精确长度搞乱）。
6. **`Makefile` 不含绝对路径、不含时间戳**：同输入两次生成的树逐字节相同；
   `make -j` 的并行度由 `-j` 给，不写死。
7. **单文件模式**（`-o app.c`）走同一套发射器，只是所有分片写进同一个 Buf；
   用于小程序与 C99 层自身调试，不用于大 guest。
8. **确定性**：分片编号只由 IR 顺序决定；并行编译不改变产物（`cc` 之间无共享状态，
   链接顺序按分片编号固定）。
9. **include 预算**：一个 code 文件需要的原型头超过 `--c99-max-includes` 时，规划器先试
   "继续切分片"（§6.4 的切分轮次上限 64 轮）。**没有显式给预算时，默认是自动增长**：
   一旦切不动（一个函数本身跨了超过预算个分片、或 `x64c_main.c` 的运行时 shim 要
   include 的分片太多、或切分轮次到顶），规划器把预算按 2 的幂涨到当前计划里最大的
   实际需要（从 64 起；实测 913 个头 → 1024），往 **stderr** 打一行
   `x64lang: a translation unit needs 913 prototype headers (budget 64): raising
   --c99-max-includes to 1024 for this run`，然后按新预算继续。这一步发生在写第一个
   字节**之前**（`plan_slices`，见 §6.4），所以不会先白跑一遍完整翻译。增长有上限
   16384：实测最大的真实程序 uya-agent（8.4 MB 输入、8674 个函数、5433 个 code 分片）
   需要 4096，16384 是它的 4 倍，也大于 8674 个函数，连"每个函数各占一片"的极端计划都
   放得下；超过上限则保持原来的硬错误并报出函数名。显式 `--c99-max-includes N`
   **关闭自动增长**：N 就是硬预算，切不动即报错。数据分片按同一个（最终有效的）预算
   打包（能拆就拆，省增量重编），但**一个 global 的初始化器不可拆**：
   `@x64_dispatch_*` 天然引用程序里的每个函数，它单独一片、单独一组头，不触发错误
   （这是规则 9 唯一的例外，且只在数据侧）。

编译时间预算（如实记录，不粉饰）：生成 C 的编译时间与 guest 大小成正比，
多文件只把它从"一次长任务"变成"可并行的短任务"。`-O2` → `-O0` 能让单文件快
约 3–5 倍（`scripts/c99.sh --opt -O0`），默认 `-O2`。

### 6.3 链接时间：实测与对策

先给结论：**慢的是编译，不是链接**；链接仍然要按下面四条做，因为它便宜、且能防止
大 guest 上退化。

本机实测（`--time` 的格式就是这些项）：

| 测量 | 数字 |
| --- | --- |
| 最大夹具 IR（2.3 MB）→ `clang -O0 -c` | 1.08 s |
| 同一 IR → `clang -O2 -c` | 4.86 s（**4.5×**） |
| 201 个目标文件（≈2.4 MB C、1 万个函数）静态链接，bfd | 41 ms |
| 同一次链接，`-fuse-ld=lld` | 35 ms |
| 单个 353 KB 目标文件 `ld -r` | 4 ms |
| 200 个 C 文件、16 路并行 `cc -O2 -c` | 0.44 s |

对策（写进 `scripts/c99.sh`）：

1. **不链接 libc 起始文件，但保留 libc/libgcc**：`-nostartfiles -Wl,-e,_start`。
   不可以用 `-nostdlib`：生成代码里的 `memcpy`/`memset`（`load/store` 展开）和
   `__int128` 除法（`__divti3`）要由 libc/libgcc 提供。已实测该组合可链接成功。
2. **有 lld 就用**：`-fuse-ld=lld`（本机 `ld.lld 19`）。它在大目标文件上优势最明显，
   小规模是平手；**有就用、没有就静默退回默认 ld**，并把实际用的链接器打印出来。
3. **不给链接器加负担**：默认 `-g0`、不开 LTO（`-fno-lto`，否则又变成整程序编译）、
   不开 `-ffunction-sections`（段数是链接时间的一阶项）。需要 `--gc-sections` 时显式开，
   但那属于排错选项，不进默认。
4. **目标文件数量有上界**：`max_ops_per_file`/`max_funcs_per_file` 决定片数；
   实测 200 片是 35–41 ms，所以片数在 500 以内不必特殊处理；超过 500 片时
   `scripts/c99.sh` 先做两级链接（每 64 片一次 `ld -r` 合并，实测 4 ms/次），
   再一次性终链，避免链接器符号表合并变成二次方项。
5. **`--time` 打印五段**：`lift`、`translate`、`cc`（并行耗时）、`link`、`total`，
   并打印片数与并行度。文档里记录一次真实大 guest 的数字（与
   `docs/wasm.md` 记录 `--soft-mmu-outline` 成本的做法一致）。

关于 `-std=c99` 的实测边界：`wasm/x64_runtime.c` 在 `-std=c99` 下能编译通过，
但需要 `__int128`（x87 的 80 位载体）与 `_Static_assert`（C11），gcc/clang 把它算作
扩展并只在 `-pedantic` 下警告。所以**统一编译行用 `-std=c99` 且不加 `-pedantic`**；
生成源码与支持层本身仍按 C99 写（支持层在 CI 里另跑一次 `-pedantic -Werror` 自证，
它的 GNU 扩展都在 `#if defined(__GNUC__)` 后面）。

### 6.4 超大输入：流式两遍（以 900 MB IR 为设计点）

真实的上游案例里，uya-agent 这样的 guest 一次提升产出过 **900+ MB LLVM IR**。
按 ~200 B/条指令折算是 **400–500 万条 IR 指令**。这否决了两个"自然"做法：

| 做法 | 为什么不行 |
| --- | --- |
| 单文件 C | 1–2 GB 源码，cc 无法编译、无法增量、无法并行 |
| 整模块 AST 常驻 | `Insn` 一条约几百字节，AST 约 **2–4 GB**，加上 900 MB 原文，16 GB 机器 OOM |

所以 `translate` 必须有**流式模式**（`--c99-stream` 强制开启；默认 auto——IR 超过
整模块上限时驱动自己选它，理由见下）：

```text
第一遍（read_surface）：只读模块表面——typedef、global、declare、每个 define 的签名
                      和行号。产出 x64c_types.h + x64c_globals.h + x64c_proto_*.h
                      + x64c_data_NNN.c + 分片计划。
第二遍（read_function）：逐函数解析 -> 发射到它所属的分片 -> 立即释放该函数 AST。
                       峰值内存 = 模块表面 + 一个函数（~10 MB 量级），与 guest 总大小无关。
```

输入侧也必须是**有界缓冲的行式读取**（默认 1 MiB 读缓冲），绝不
`read` 整个 900 MB 文件到内存、也不 mmap 后长期持有；`parse_text`（整文件）
只保留给小程序与单元测试。

已实现的接口（`tests/ir/stream.sh` 124 条断言覆盖前半，`emit.c6` 侧由
`translate_stream()` 串起来）：

```c
/* c99/parse.c6： */
void!error scan_surface(IrModule *m, const char *path);   /* 第一遍：模块表面 */
Function*!error read_function(IrModule *m, u32 index);    /* 第二遍：按位置读一个 define */
void release_function(IrModule *m, Function *f);          /* 读完立刻还 */
void release_stream(IrModule *m);                         /* 两遍之间/之后收尾 */

/* c99/parse.c6：push 接口，事件与文件式读取完全相同（见下） */
void!error parse_push_begin(IrModule *m, const char *path);
void!error parse_push_feed(IrModule *m, const u8 *p, u64 n);  /* n=0: 只切行 */
bool parse_push_needs_bytes(IrModule *m);   /* 缓冲里没有完整行了，喂字节 */
Function *parse_push_take(IrModule *m);     /* 拿一个刚解析完的 define，没有则 0 */
void parse_push_release(IrModule *m);       /* 发射完立刻还，峰值 = 一个函数体 */
u32 parse_push_index(IrModule *m);
bool parse_push_done(IrModule *m);
void!error parse_push_end(IrModule *m);
void release_push(IrModule *m);

/* c99/emit.c6： */
void!error translate_text(const char *ir, u64 len, const char *ir_path,
                          const char *out_path, EmitOpts *opt, EmitStats *stats);
void!error translate_stream(const char *ir_path, const char *out_path,
                            EmitOpts *opt, EmitStats *stats);
void!error translate_fused(const char *ir, u64 len, const char *ir_path,
                           const char *out_path, EmitOpts *opt, EmitStats *stats);
```

`translate_text()`（整模块 AST）保留给小程序、单元测试和默认路径（IR 不超过
`IR_FILE_MAX`）；`translate_stream()` 是超过上限时自动选中的路径，也是
`--c99-stream` 强制的路径，两者**逐字节相同**（实测见下）。

**为什么默认 auto，以及第二次解析从哪来**：分片计划的每一刀都由"每个函数有多少条
指令"决定，而这个数只有在函数被解析之后才存在；整模块路径一次解析就知道全部，
流式路径则必须在写第一字节之前把每个函数读一遍数指令。为了保持逐字节相同，流式
路径做的是**三遍**：表面 `scan_surface` → 数指令 + 校验（`read_function` 后立刻
`release_function`）→ 发射（再读一遍）。内存仍是"表面 + 一个函数"，代价是解析
时间翻倍（实测 7.1 s → 9.2 s，内存 722 MiB → 65 MiB）。把它对所有输入都变成默认
会让小输入也付这份时间，所以驱动按 IR 大小选择：小输入走整模块，超过 32 MiB
（`IR_FILE_MAX`）只有流式能跑，就自动切过去并在 stderr 说明一次；`--c99-stream`
仍可无条件强制流式（验证两种路径等价性时用）。

**输入侧的边界**：`parse_into()`/`parse_text()`（整文件）有 32 MiB 上限
（`IR_FILE_MAX`，防敌意输入），流式入口没有——所以 >32 MiB 的 IR 只能走流式路径，
驱动在翻译前按同一常量 `IR_FILE_MAX` 自动选择，不靠"先失败再重试"（实测 92 MB
IR：过去整模块路径直接报 `the IR text is larger than 32 MiB`，现在自动改走流式，
产出 633 个文件 / 196 MiB C）。CLI 只有 lift 后的内存缓冲，走流式路径时驱动因此
先把 IR 落到 `$TMPDIR/x64lang-c99-ir.<pid>.ll`，翻译过程中反复重开，返回前删除。
这条 spool 现在是**旧路径**：进程内 lift 得到 IR 文本时走下面的融合路径，文本直接
喂给解析器，`$TMPDIR` 里一个字节都不写（缓存命中/预提升的 `.ll` 仍走 spool +
`translate_stream()`）。

#### 融合的一遍路径（`translate_fused`）

进程内 lift 已经把 IR 文本握在手里，再落盘再读回来只为"流式"是纯亏：写一遍
900 MB、读两遍，还要 `$TMPDIR` 有那份空间。`translate_fused()` 让发射发生在 IR
**生产过程中**——`parse_push_feed()` 把字节推进行式词法器，`parse_push_take()`
交出一个刚完整的 `define`，`emit_function()` 立刻把它写成 C，`parse_push_release()`
还掉 AST，然后才推下一批字节。输入侧因此只有"一行 + 一个函数体"常驻。

两个约束决定了它的形状，都不是本后端的临时凑合：

1. **分片计划必须等到最后一个 `define`**：每一刀都由"每个函数多少条指令"和
   "它调用了谁"决定，而被调用者可能在文件后面才定义；`--c99-max-includes` 的
   预算细化还可能把一片从中间切开。但函数体的 C 文本在此时**已经生成**了。
   所以 body 边生成边追加进输出目录里的一个临时文件
   （`<out>/x64c_bodies.<pid>.tmp`，放生成 C，不是 IR），计划定了以后再按计划
   把它切成 `x64c_code_NNN.c` / `x64c_main.c`。内存 = 一个函数体；磁盘多占一份
   生成 C（收尾删除）。这与两遍路径的取舍正好相反：那边用重复解析换掉这份磁盘。
2. **`attributes #N = { "stackrealign" }` 写在所有 define 之后**，所以一个 body
   在发射时还不知道自己要不要那个前缀。`emit_function()` 因此留一个洞
   （`Emit.prefix_pending`/`prefix_off`，在 body 末尾写一个占位符长度），写盘时
   按属性表决定是填 `X64C_STACKREALIGN ` 还是填空。

计划之后的全部工作——facts、`plan_slices`/`plan_build`、data 分片、`x64c_types.h`、
`x64c_globals.h`、`x64c_proto_*.h`、umbrella、Makefile——调用的**就是**另外两条
路径的同一批写入函数，所以逐字节相同是结构性的：新路径唯一的新决定是"每个 body
拷到哪个文件"，而那个决定来自同一份计划。

状态（每函数记录、名字池、调用点 id、spool 句柄）是一个**通过指针逐层传下去的
堆对象**，不是文件作用域 `static`：`src/main.c6` 用 `import x64.c99;` 把本模块
文本内联进自己的翻译单元，而 `build.sh` 又单独编译 `src/x64/c99.c6`，所以这里的
`static` 每个 TU 一份，被链接器解析到另一份拷贝的调用会读写**另一个对象**（实测：
`fuse_intern()` 里的计数器和 `translate_fused()` 里读到的地址不同，`0x4569e8`
vs `0x466a30`，于是段错误）。`docs/c99-design.md` §6.6 记的就是 c6c 的这条限制。
每函数记录也用扁平的 `u32`/`u64` 列而不是结构体数组，理由同 `facts_finish()`。

验证（同一输入、同一选项，融合树 vs 两遍树）：

- `tests/c99/fixtures/*` 15 个夹具经 CLI（`--backend=c99` vs `--backend=c99
  --c99-stream`）：树 `diff -r` 相同，单文件 `cmp` 相同，15/15。
- 129 个 `.ll`（`tests/ir/*.ll` 16 个 + `build/*.ll` 113 个）在 5 组预算
  （`1:1:0:64`、`3:1:32:64`、`5:2:64:64`、`2:1:16:64`、`16:4:0:0`）下树与单文件
  全部相同；42.6 MB IR 的树也相同；错误路径逐字相同（`a call to an undeclared
  symbol …` 的行号、include 预算提升消息、`expected 'type'`）。
- `--c99-progress` 仍在 stderr 上按函数推进（分母是"目前见过的函数数"，
  计划完成后不再变化）。
- 内存：`tests/c99/big_guest.sh --sizes 400`（116.3 MiB IR、424 个函数、
  308 万条指令）translate 45.7 s，`ulimit -v 4096` 探针 VmHWM **282 MiB**，
  运行差分 OK；同一 IR 上两遍路径（`translate_stream`，即"今天"）与融合路径的
  translator 峰值分别为 103,236 KB / 105,120 KB（30.5 MB IR）和
  44,176 KB / 44,956 KB（10.2 MB IR），即融合路径高 **1.8%**，两者都远低于
  整模块路径（同一规模 700 MiB 级，见下表）。多出来的部分是"到计划为止必须
  记住的"每个调用点 id，与 guest 总大小同阶但系数极小。
- 副作用检查：整个 15 夹具 + 129 输入的 CLI 运行前后 `ls $TMPDIR` 都是空的，
  输出目录里也没有 `x64c_bodies.*.tmp` 残留。

**实测（本机，`tests/c99/bench/gen_big_guest.py --functions 60`，18.8 MB IR、
83 个函数）**：

| | 峰值 RSS | 时间 | 产物 |
| --- | --- | --- | --- |
| 默认（整模块） | 722.5 MiB | 7.13 s | 8 data + 63 code + 1 main |
| `--c99-stream` | 65.2 MiB | 9.15 s | 同上，`diff -r` 逐字节相同 |

同样的逐字节相同在 `tests/c99/fixtures/*` 全部 15 个夹具上验证过（单文件模式也
相同）。这条等价性断言目前是**手工命令**，没有进 `tests/c99/run.sh`：

```sh
for f in build/c99/fixtures/*; do
  ./build/x64lang --backend=c99 $f -o /tmp/a.d && \
  ./build/x64lang --backend=c99 --c99-stream $f -o /tmp/b.d && \
  diff -r /tmp/a.d /tmp/b.d || echo "DIFF $f"
done
```

分片与优化级规则（大输入）：

1. **分片只由函数边界决定**，一个函数不切开（函数体自己就超过
   `max_ops_per_file` 时允许那一片超限：切函数要改写成 goto 拼合，不值得，也没有
   必要——它仍然是合法的 C）。这样第二遍可以"读完一个函数立刻发射"，不需要回头
   改已写完的文件。超限不打印警告：`--stats` 的 `instructions=` 与分片数已经能
   看出这件事，而且进度/警告都只该出现在 stderr 上。
2. **数据分片在写 code 之前写完**：`@x64_img_*` 等常量数组在模块表面就能全部看到。
3. **默认优化级 `auto`**：IR 文件 < 64 MB → `-O2`；>= 64 MB → `-O0`
   （900 MB 级 `-O2` 是小时级，`-O0` 是分钟级；见 §6.3 实测的 4.5× 差距）。
   `--opt O0|O1|O2` 可覆盖，`--opt auto` 是默认。
4. **进度**：`--c99-progress` 每 100 个函数往 stderr 打一行
   `x64lang: c99: progress 1200/4800 functions, 36 slices, 12345678 bytes`
   （函数数、已写分片文件数、已写字节——最后一行在收尾时补一条），stdout 永远为空；
   `--time` 的时间/切片报告仍走 `scripts/c99.sh`。分片文件**没有**做 `.tmp`+rename：
   规划在任何写文件之前完成（计划失败时一个字节都没有落盘），单文件写入失败由
   `x64.ir.write_file` 自己报错退出，没有"半个分片"可言。
5. **内存上限**：`--c99-max-rss` **未实现**（不接收该选项，按未知选项拒绝）。
   内存有界的证据用 `--c99-stream` 的实测 RSS 给出（上表），需要断言时用
   `ulimit -v` 跑（`tests/c99/big_guest.sh` 的做法）。

### 6.6 c6c 的命名空间限制与我们据此定的约定

c6c 的 `-c` 单文件编译是每个 TU 独立的；但 `build.sh` 的**一次调用编译整个程序**时，
类型标签与函数名共享一个全局名字空间。实测结论：

| 东西 | 跨模块行为 | 我们的约定 |
| --- | --- | --- |
| `struct` 标签 | **全局唯一**。两处同名定义会互相覆盖，报错点常常在很远的使用处（`结构体没有成员 'used'`） | c99 AST 的类型一律带 `Ir` 前缀：`IrModule`、`IrInsn`、`IrTy`… |
| `enum` 与枚举子 | 模块内可见（仓库现有 12 份 `enum Error` 共存就是证据） | 不用改；`!error` 依赖各模块自己的 `Error` |
| `static` 函数 | 纯名（无模块前缀）被发射成 TU 局部符号 `t`，但**同一 `c6c` 调用内重名会互相顶掉**，行为依赖声明顺序 | 每份 c99 part 的 `static` 助手仍带自己的前缀：`ast_`/`parse_`/`emit_`/`cf_`/`int_`/`mem_`/`fp_`/`atomic_`（同一个 TU 里更要注意重名）；`tests/c99/symbols.sh` 在门禁里检查 |
| 公共函数 | 同时发射 `T 名字` 与 `T module__名字` | 跨**模块**调用**必须写模块前缀**（`emit.put_str(...)`），否则在链接期是未定义符号 |

**这正是 c99 后端是一个模块而不是八个模块的原因。** c6c 的 `import` 只内联
**声明**：`import x64.ir;` 会被改写成 `#include "x64/ir.c6"`，拿到的是
prototype，不是实现；而跨模块导出重命名还是 v0，模块 A 调模块 B 定义的
函数时，调用点按 A 的模块前缀发射成 `emit_name(callee)`，链接期就是上表最后
一行的未定义符号。改造前八份 part 各是一个模块，`emit_int_insn` 等五个组入口
和 `translate` 恰好踩在这条限制上。所以现在改成"父文件 #include 自己的八份
part、全在 `module x64.c99;` 一个翻译单元里"：part 之间的调用退化成同模块的
普通调用，裸名字就是正确的，c6c 不需要支持跨模块导出（`tests/c99/symbols.sh`
第 3 项检查据此放宽为"只有声明了别的模块的 part 才要写前缀"）。`src/x64/lift.c6`
是同一个模式（#include `src/x64/lift/*.c6`），也是这次改动的参照。

这三条是 c6c 的现状，不是本后端的自由选择；`tests/c99/symbols.sh` 把它们变成可回归的断言，
而不是靠记性。改动 c6c 之后应重新评估这张表。

### 6.7 c6os 目标（`--c99-target=c6os`）

`--c99-target=c6os` 让同一套 emitter 产出**自由站立 C**，由生成的
`Makefile` 用 clang 按 TU 编译（`--target=wasm32-unknown-unknown
-nostdlib`，`make -j` 并行）再由 wasm-ld 链接成 c6wasm 模块
`<app>.c6wasm`。模块契约见 `docs/c6os-wasm-linux-app.md`：`c6os-wasm-linux-app/1`、
`abi` 必须是运行时的 `X64_ABI_VERSION`、import 只允许 `linux.syscall`。
native 目标在这个环境里一条都不成立：没有 host libc、没有 linker、没有进程初始栈。

**为什么不是 c6 单次调用**（实测，monitor 记录）：`c6.bak` 对整棵树
（5598 个文件）的一次 `c6c --target=wasm32` 调用在第 ~750 个文件附近超
线性烧 CPU（14m40s 后 fd 在 EOF），rejected `__int128`
（`support/x64_runtime.c:1034`）还会让它注定在末尾失败；superc 的
`c6c 0.7.0` 对 124 个文件就超时（>100s），且拒绝 `-c` 配
`--target=wasm32`。clang 19 按 TU 编译已证明可行。c6c 仍可手工编
hello 级小树（shell 的 `__builtin_syscall` 定义留着），但不是生成
Makefile 的路线。

产物差异（lift、IR、分片、slice 规划**完全不变**，只有"给谁编译"这一层不同）：

| 东西 | native（默认） | c6os |
| --- | --- | --- |
| 标准头 | `<stdint.h> <string.h> <stdlib.h> <math.h>` + `x64c_c99.h` | 只有 `x64c_c6os.h`（自带定宽类型和运行时 `memcpy`/`memset` 的声明，再 include 支持层） |
| 入口 | 支持层 `x64c_native_entry`：裸汇编捕获内核初始栈，调 lifted `_start`，再 `exit_group(231)` | wasm-ld 直接导出 lifted 的 `_start: () -> i64` 与 `memory`（`scripts/build-wasm.sh` 的 program 链接旗标），取代 c6c 以控制器合成的 `_start→main→_start` 链；shell 的 `uint64_t main(void) { return _start(); }` 仍在但未导出（死代码）。没有 lifted `_start` 的模块在 `--export=_start` 处响亮失败 |
| syscall 接缝 | `X64_LINUX_ABI` 的 native 路径：runtime 自己实现 `raw_syscall6` | seam 就是 import 本身：runtime 与 `x64c_c6os.h`（`#if defined(__clang__)`）各声明一份同签名的 `__attribute__((import_module("linux"), import_name("syscall")))`，wasm-ld 把重复声明合并成模块唯一的 `linux.syscall`。非 clang（c6c）下 shell 用 `__builtin_syscall` 定义同一个 seam（`#ifndef __clang__` 守卫） |
| 运行时单元 | `wasm/x64_runtime.c` + `x64c_c99.c`，带 `-Dx64_init_stack=x64c_runtime_init_stack` | 同两个文件，带 `-DX64_ABI_PROVIDER=2 -DX64_LINUX_ABI=1 -DX64C_C6OS=1 -DX64C_NO_INT128=1 -DX64C_PROCESS=0` |
| Makefile | `CC`/`make -j`/`-Wl,-e,x64c_native_entry` | `CLANG ?=` 按 TU 编译（`--target=wasm32-unknown-unknown -nostdlib $(C6OS_DEFS) $(C6OS_INC) $(C6OS_CFLAGS) -c`，`-O2 -fno-strict-aliasing`，无 `-Wall`）+ 一条 `$(CLANG) ... -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory -o $@ $(OBJS)`；`objects` 目标只编不链；`APP ?= app.c6wasm`；不加 `--allow-undefined`，未定义符号响亮失败 |

为什么接缝在头文件里声明、shell 只为 c6c 定义：clang 路线下
`__x64_linux_syscall` **就是** import（`import_module("linux")` +
`import_name("syscall")`，与 §6.6 无关——那是 c6c 的限制），声明放在
`x64c_c6os.h` 这一个家，runtime TU 自己也声明同一份，wasm-ld 按
（模块、名字、签名）合并成一条。生成树**不改 `wasm/x64_runtime.c`**。
shell 里 `#ifndef __clang__` 的 `__builtin_syscall` 定义只服务手工 c6c
编译：c6c 不支持 `import_module`，未定义符号在链接期直接是诊断，它按
**名字**自己把内建降成同一个 import。

支持层的 freestanding 化（`src/x64/c99/support/`）：

- `x64c_c6os.h`：两个 wasm32 工具链在 `long` 上分歧——c6c 的是 LP64
  （`sizeof(long) == sizeof(void *) == 8`），clang 的是 ILP32
  （`sizeof(long) == 4`、`long long == 8`）。64 位定宽类型因此拼
  `long long`（两边都是 8 字节；拼 `long` 会在 clang 下让支持层的
  `sizeof(int64_t) == 8` 检查失败）。`intptr_t`/`uintptr_t` 同样拼
  `long long`：生成代码用它在指针与完整的 64 位客户机地址之间转换
  （ptrtoint/inttoptr，§4.2），中间量必须能装下 64 位；宿主指针在
  clang 下仍只有 4 字节（c6c 下 8），转换在指针类型处截断到 32 位
  线性内存偏移。`memcpy`/`memset` 的 `unsigned long` 长度参数
  **逐字不动**：那是 runtime 的 `x64_size` 两边都是各自工具链的
  size_t，不要加宽。
- `X64C_C6OS=1` 把三个引擎默认切到可移植分支：没有 `__int128`（走 `x64c_u128`
  结构体路径）、没有 `__atomic_*`（c6c 的 `__c6_at_*` 运行时不在 `-nostdlib`
  里）、没有 SSE sqrt。三个都仍可用命令行宏显式覆盖。clang 额外由
  Makefile 的 `-DX64C_NO_INT128=1` 钉死可移植 i128：clang 暴露
  `__int128` 时支持层会选原生路径，可能发出此 freestanding 模块没有
  的 `__multi3` 类 libcall——`X64C_C6OS` 本已默认关掉它，命令行的
  钉子是不让将来任何一处选择逻辑把这个意图改回去。
- 生成代码里的 `unreachable` 仍然是 `abort();`（`emit_cf.c6` 只发这一句，
  见 §6.2）：native 绑 libc 的 `abort`，c6os 由 `x64c_c6os.h` 声明、`x64c_c6os.c`
  定义成 `__builtin_trap()`（wasm `unreachable`）。这样 emitter 一个字都不用改，
  **native 产物逐字节不变**；每个调用点前面都是 noreturn 的 `__x64_trap`。
- host 指针大小写符号式：guest 布局（`ty_size`，ptr=8）在 ast.c6 里不动，
  但宿主 C 对象里 `[N x ptr]` 的元素是 `sizeof(void *)`——native/c6c
  LP64 是 8、clang ILP32 是 4。GEP 缩放、ptr load/store 的 memcpy
  大小、ptr alloca 的数组界都拼 `sizeof(void *)`（`emit_mem.c6`）；
  命名结构体仍是字节 blob，字段偏移保持数值。写成字面 `8ull` 会让
  clang wasm32 按 8 步进 4 字节指针表（hello 的 `x64_win_ptr` 故障）。
- sqrt：c6c 既没有 `__builtin_sqrt[f]` 也没有 libm，`x64c_c99.c` 在
  `X64C_C6OS` 下用 Newton 迭代算 f64（64 轮），f32 在 double 里算完再窄化。
  **已知限制**：f64 结果 ≤ 1 ulp，不保证与 x86 `sqrtsd` 最后一位相同；f32 因
  单次窄化而正确舍入。M1 的 hello 不执行 sqrt。

M1 的端到端验证（可复跑；`/home/winger/c6os` 是符号链接，harness 的 CLI 判定是
`import.meta.url === pathToFileURL(argv[1])`，必须用 realpath 调用）：

```sh
flock /tmp/c99os-build.lock ./build.sh
gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
    -fno-stack-protector -fcf-protection=none -fno-pic \
    tests/fixtures/hello.c -o build/c6/hello.elf
./build/x64lang --backend=c99 --c99-target=c6os build/c6/hello.elf -o build/c6os/hello.d/
make -C build/c6os/hello.d                 # -> build/c6os/hello.d/app.c6wasm
WASM_LINUX_ABI_GUEST=$PWD/build/c6os/hello.d/app.c6wasm \
  node /home/winger/c6os/tools/wasm-linux-abi/run-x64lang-guest.mjs
```

实测结果（clang 路线）：`guest_imports=linux.syscall:function`（恰一条，
重复的 import 声明已合并）；exports 含 `memory:memory` 与
`_start:function`（runner 只断言这两条的 kind；`__indirect_function_table`
是 c6c 合成 `_start` 时代的产物，clang 链接没有它、runner 也不要求）；
`stdout_text="hello from c6 x64 frontend\n"`（27 字节）；
`guest_exit=0`、`exit_nr=60`（`exit_group`）；末行
`PASS: wasm-linux-abi x64lang-shaped guest`。

M1 的范围与不做的事：不生成 `.c6os/app.json` 清单/icon；不验收 DSO 多模块
（`--module`）、SMC trap、TLS、信号、socket、execve 的语义差分；`scripts/c99.sh`
仍只服务 native 目标（c6os 用生成的 Makefile）。单文件模式（`-o app.c`）在
c6os 下也能用：shell 追加在同一个 TU 末尾，Makefile 同样按 TU 用 clang
编译、wasm-ld 链接它（旗标与树模式一致）。

1. **回环**（parser 自证）：`tests/ir/*.ll` 每个文件 parse → `print_module`
   与输入逐字节相同。语料取自基线跑出的 192 个模块，覆盖整数、SSE、x87、
   原子、字符串、间接调用、TLS、DSO、setjmp/longjmp。
2. **语义差分**（端到端）：对 `tests/run.sh` 的每个夹具：
   `x64lang --backend=ir` 参考产物 vs `x64lang --backend=c99` + `cc` 的可执行文件，
   stdout/stderr/退出码逐字节一致。先接 `hello/sumloop/aluops/insns` 四条，
   再逐步扩到 x87/SSE/atomics/字符串/多 DSO。
3. **C99 干净度**：`cc -std=c99 -pedantic-errors` 编译支持层必须 0 警告；
   生成源码允许 `__attribute__` 与 `__int128`，但必须在文件头用宏
   `X64C_GNU_FALLBACK` 标注（默认可关）。
4. **分片正确性**（§6.2 的自证）：
   - 同输入两次生成的多文件树，每个文件逐字节相同（确定性）；
   - `max_ops_per_file=1` / `max_data_bytes=1` 的**极小块**产物与默认产物运行结果
     逐字节一致（切分不影响语义，跨片引用只走头文件）；
   - `make -j` 与顺序编译产物行为一致；分片数 > 1 的夹具在报告里给出实际片数；
   - **头文件分片**：每个 `x64c_code_*.c` 只 include 它需要的 `x64c_proto_*.h`
     （用 grep 断言没有任何全量原型头），且每片 include 数 <= `--c99-max-includes`；
     把 `x64c_types.h`/`x64c_globals.h`/`x64c_proto_*.h` 的总字节数记录在报告里。
5. **c6os 目标**（§6.7，M1）：`--c99-target=c6os` 的 hello 树经生成的
   Makefile（clang 按 TU 编译 + wasm-ld 链接）编成 `.c6wasm` 后，
   `run-x64lang-guest.mjs` 断言 imports 恰好 `linux.syscall`、exports 含
   `_start`/`memory`、stdout 与 native 产物逐字节
   相同、退出码相同（`exit_group`，nr=60）；native 目标的产物**逐字节不变**
   （`--c99-target` 不传就是旧路径，`emit_cf.c6` 与 `x64c_types.h` 也没有改动）。
6. **总门禁**：新增 `L40 c99 backend: hello/sumloop/aluops/insns 差分`、
   `L41 c99 backend: parser roundtrip (N files)` 与
   `L42 c99 backend: sliced build (max-ops=1) agrees`，末行仍是 `PASS: x64lang M4`。

## 8. 风险与不做的事

- **性能**：C99 产物的目标是"能跑、可读、可审计"，不是竞速；`switch` 派发与
  `memcpy` 化访存会比 LLVM 慢，属于预期。计算跳转（`&&label`）作为可选项，
  默认**不开**（非 C99）。
- **不做**：把 C99 后端做成新语义实现（语义只允许在 lifter 里有一份）；
  在 C99 层做优化（交给 cc）；支持 IR 子集之外的形态（一律硬错误并带 IR 行号）。
- **已知边界**：`x86_fp80` 若将来出现在 IR 里（当前不出现）将硬错误；
  非 `x64lang` 产出的 IR（如 clang 生成的任意 IR）不在支持范围内，解析器只接受
  本 lifter 的文本形态并在文档中声明。

### 已知限制（Known limitations）

- lifter 会跳过 VEX/EVEX（AVX-512）函数并往 stderr 打 `skipped __wmemchr_evex_rtm ...`；
  guest 在运行时真的调用到这些函数就是"没有被 lift"，这是 lifter 的限制，不是 C99 后端。
- 超大源码树的宿主编译会打出数万条警告（生成代码里的未用变量），没有一条致命，
  生成的 `Makefile` 已经压掉了吵的那几类。
- `scripts/c99.sh --time` 拒绝预 lift 的 `.ll` 输入，因为后端只接受 ELF。
- `src/x64/link/synth.c6` 仍然把 `/tmp` 写死用于 DSO 模型合成。
- C99 产物的数据段以 C 数组发射，所以大 guest 的产出可执行文件很大（uya-agent：
  8.4 MB 输入 → 309 MB 输出）。
- c6os 目标（§6.7）是 M1：只证明 hello 类程序"能编成模块、能跑、输出与 native
  逐字节一致"。f64 sqrt 是 Newton 迭代，≤ 1 ulp、不与 `sqrtsd` 保证逐位相同；
  原子指令走可移植回退（单线程，`-nostdlib` 里没有 `__c6_at_*` 运行时）；
  DSO/信号/socket/execve 的语义差分没有对这个目标验收。c6os 的导出面比
  native 小：只有 `_start` + `memory`（没有 `__indirect_function_table`、
  没有 ABI 探针导出），宿主若需要那些符号要另行加 `--export`。