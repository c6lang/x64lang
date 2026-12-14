# wasm 运行时与宿主层（M1-4 / M1-5 / M2-7 / M3）

> 状态：M1 的 wasm 路径、M2 的 dlopen/SMC runtime 与 M3 的 ABI 3/宿主层都已
> 实现并通过各自的窄测。M3 的总门禁（`PASS: x64lang M3`）已由 M3-A
> （`0fc0105`）接入 `tests/run.sh`，本机末行即 `PASS: x64lang M3`。上位文档：
> `docs/m1-design.md` §2/§5/§6/§7、
> `docs/m2-design.md` §3.6/§6.5/§8/§9、`docs/m3-design.md` §1–§7（M3 的冻结
> 契约）；逐条语义基线：`docs/semantics.md`；编码规范：`docs/coding-style.md`。
> 本文描述 wasm 侧的运行时契约、宿主 ABI、Worker/流式语义、构建方式和已知限制。

## 1. 文件与职责

| 文件 | 职责 |
| --- | --- |
| `wasm/x64_runtime.c` | syscall + dlopen + SMC + ABI 3 runtime（wasm32 与 native 各编一次） |
| `js/core.mjs` | DOM-free/Node-free 核心：选项校验、wasm 读取、run 循环、sink/捕获 |
| `js/api.mjs` | 公开 ESM 入口：`createRuntime`、Worker 表面、错误类 |
| `js/errors.mjs` | `X64Exit`、`X64TrapError`、`X64HostError`、trap 记录读取与面板 |
| `js/node-api.mjs` | 惰性 Node 辅助：`fs` stdin、默认 sink、`cacheDir` |
| `js/worker-api.mjs` | 宿主侧 Worker runtime（主线程/页面，isomorphic） |
| `js/worker-host.mjs` | worker 侧协议入口（isomorphic，导入即安装） |
| `js/cache.mjs` | Node wasm 产物缓存（isomorphic，惰性 `node:*`） |
| `wasm/host-node.mjs` | 兼容 shim：只 re-export `../js/api.mjs` |
| `wasm/host-worker.mjs` | 兼容 shim：只 re-export `../js/worker-host.mjs` |
| `scripts/build-wasm.sh` | 提升 ELF → IR → wasm32 / native；写 sha256；不重建编译器 |
| `tests/run_host.mjs` | 用 Node 宿主跑一个 `.wasm` 并比较 stdout/退出码/诊断 |
| `tests/wasm_runtime.sh` | M1 runtime + Node 宿主自测（mock 模块，不依赖提升器） |
| `tests/m2_runtime.sh` | M2 dlopen/dlsym/dlclose/dlerror + SMC 自测（mock 模块） |
| `tests/host_worker_smoke.mjs` | Worker 宿主自测（假 scope + 极小 wasm） |
| `tests/m3_args.sh` | 初始栈：native / process / legacy / bounds |
| `tests/m3_panel.sh` | trap 记录、诊断表、badop/badcall/smc |
| `tests/m3_api.sh` | ESM import、argv/env/stdin、流式、错误类 |
| `tests/m3_stream.sh` | 捕获/截断、预算、AbortSignal/timeoutMs |
| `tests/m3_worker.sh` | Node Worker 协议、生命周期与取消 |
| `tests/m3_chromium.sh` | 离线静态服务器 + headless Chromium 一致性 |
| `tests/m3_cache.sh` / `m3_wasm_cache.sh` | lift 缓存 / Node wasm 缓存与预算 |
| `tests/m3_notice.sh` / `m3_docs.sh` | `--notice`/`--help`/版本、文档同步 |

`wasm/x64_runtime.c` 不包含任何头文件、不依赖 libc。它只声明提升模块提供的
地址模型、模块元数据、诊断表与布局常量，自己不带任何布局数字。

## 2. 客户机地址空间、模块元数据与外部符号

运行时从提升模块读取以下符号（`docs/m1-design.md` §2、
`docs/m2-design.md` §3.6/§4.5），**只声明、不定义**；M2 用 weak 声明，所以
M1 单模块 IR 仍能链接：

```c
void *x64_addr(long long addr, long long width);   /* guest 地址 → 宿主指针 */
void  x64_check_range(long long addr, long long len);
unsigned long long x64_image_base, x64_image_size;
unsigned long long x64_stack_base, x64_stack_size;
unsigned long long x64_heap_base, x64_heap_size;
unsigned long long x64_mmap_base, x64_mmap_size;
unsigned long long x64_rt_base, x64_rt_size;

/* M2：模块元数据（docs/m2-design.md §3.6） */
unsigned long long x64_mod_count;
const char *x64_mod_names[], *x64_mod_soname[];
unsigned long long x64_mod_base[], x64_mod_size[], x64_mod_preload[];

/* M2：dlsym 导出表，按 (name, module id) 排序（§4.5） */
unsigned long long x64_sym_count;
const char *x64_sym_names[];
unsigned long long x64_sym_addr[], x64_sym_mod[], x64_sym_kind[];

void x64_init_module(unsigned long long mod);      /* 0 -> 1 dlopen */

/* M3（§6.3）：诊断函数表；旧 IR 没有表时 weak 地址为 0，查找返回空 */
unsigned long long x64_diag_fn_count;
const unsigned long long x64_diag_fn_addr[], x64_diag_fn_size[];
const char *x64_diag_fn_name[];
```

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image（模块 0） | `ET_EXEC` 基址或 `0x10000000` | `image_size` ≤ 16 MiB | 主程序 |
| module（id 1..n） | `0x10000000 + id * 0x01000000` | `image_size` ≤ 16 MiB | DSO；模块区整段 `[0x10000000, 0x20000000)`，任何窗口都不得压在上面 |
| stack | `0x7fffff010000` | 8 MiB | guest `rsp` |
| heap | `0x4000000` | 4 MiB | `brk` |
| mmap | `0x5000000` | 16 MiB | 匿名映射 bump 分配（`--backend=direct`、`--c99-target=c6os`） |
| mmap（native C99） | `0x40000000` | 256 MiB | 同一张表，`--backend=c99 --c99-target=native`：窗口是 `.bss` 预留、由内核按需映射，不需要线性内存兜底，见 §4 |
| TLS | `0x20000000` | 1 MiB | 静态 TLS 窗口（§13） |
| rt | `0x6000000` | 64 KiB | `dlerror` 缓冲、trampoline 地址 |

任何 guest 指针进入宿主前都必须先过 `x64_check_range()` 再用 `x64_addr()` 翻译；
越界一律由提升模块调用 `__x64_bad_addr(addr, width)` trap，运行时不静默回绕。
`x64lang` 的输出是**一个 LLVM 模块**：模块窗口 `@x64_mem`/`@x64_mod_<n>`、
`@x64_rt`、`@x64_load_image`、`@x64_apply_relocs`、`@__x64_call` 与全部提升
函数都在同一份 IR 里，运行时只负责复制、重定位和派发。

### 2.1 M2 runtime 服务与 trampoline

M2 不增加宿主 import；下面四个客户机函数与 SMC 诊断都在
`wasm/x64_runtime.c` 内实现：

| 符号 | 签名 | 行为 |
| --- | --- | --- |
| `__x64_dlopen` | `i64 (i64 path, i64 flags)` | 只打开已提升的库；失败 0 + `dlerror` |
| `__x64_dlsym` | `i64 (i64 handle, i64 name_gaddr)` | 查导出表；失败返回 0 + `dlerror` |
| `__x64_dlclose` | `i64 (i64 handle)` | 只减引用计数（NODELETE），返回 0 或 -1 |
| `__x64_dlerror` | `i64 ()` | 有错误返回 guest 字符串地址，否则 0（读后清空） |
| `__x64_smc` | `void (i64 where, i64 addr, i64 width)` | 打印 SMC 诊断后退出 132 |

这些 runtime 符号没有客户机代码：提升器给每个**被引用**的符号发一个
`@__x64_rt_<name>(ptr %st)` trampoline，它在 `%st` 与 C 参数之间搬运，并在
`@__x64_call` 的 `switch` 里占一个 case（地址在 `@x64_rt` 的 trampoline 区
`0x06001000 + 16*i`，只是数值，不映射代码）。直接 `call dlopen@plt` 与
`call *foo@GOTPCREL(%rip)` 因此共用同一份 ABI 编解码代码。模块构造器由
提升器生成的 `@x64_init_module(i64 %mod)` 按 id `switch` 调用；`_start` 里的
`@x64_init_program` 与 runtime 的 0→1 `dlopen` 都走它。

### 2.2 ABI 3：版本探针、初始栈与 trap 记录

M3 的运行时 ABI 版本是 **3**（M1 逻辑上 1、M2 逻辑上 2；前两代没有版本
符号）。ABI 3 只增加三件东西（`docs/m3-design.md` §1）：

1. `@x64_init_stack()`：由提升后的 `@_start` 调用，返回初始 `rsp`；运行时按
   Linux 形状写客户机栈（§2.3）。
2. `@x64_program_abi()` 与 `x64_runtime_abi()`：一对版本探针，宿主在
   `_start` 之前比较（§2.4）。
3. `x64_last_trap()`：返回一份 144 字节 trap 记录（宿主指针，不是客户机
   地址），另有 `x64_last_trap_module()` / `x64_last_trap_offset()` 两个标量，
   以及提升器发射的 `@x64_diag_fn_*` 诊断函数表（§2.5）。

提升器在每个程序的 IR 里发射（单模块与多模块都发射）：

```llvm
; M3 ABI 3: the program half of the version probe.
define i64 @x64_program_abi() {
entry:
  ret i64 3
}

; M3 ABI 3: build the Linux-shaped initial stack, return the new rsp.
declare i64 @x64_init_stack()
```

运行时（`wasm/x64_runtime.c`）定义并导出：

```c
#define X64_ABI_VERSION 3

/* Native builds need the same realignment as the other entry points. */
X64_ENTRY_API unsigned long long x64_init_stack(void);
X64_ENTRY_API long long x64_runtime_abi(void);
X64_ENTRY_API unsigned long long x64_last_trap(void);
X64_ENTRY_API long long x64_last_trap_module(void);
X64_ENTRY_API unsigned long long x64_last_trap_offset(void);
```

`X64_ENTRY_API` 在 wasm32 为空、native 为
`__attribute__((force_align_arg_pointer))`。三个入口都用
`unsigned long long`/`long long`，不用 `long`（wasm32 的 `long` 是 32 位）。
`@x64_init_stack` **不导出给 JS**，也不属于 guest ABI；它只被 `@_start`
调用，客户机代码自己调用它的行为未定义。

### 2.3 Linux 初始栈（argv / env）

`x64_init_stack()` 从四个宿主 import 读 argv/env（§5），按 Linux x86-64 的
初始栈布局写入 `@x64_stack`，返回新的 `rsp`：

```text
rsp -> argc (8)
       argv[0..argc-1] (8 each), NULL (8)
       envp[0..envc-1] (8 each), NULL (8)
       AT_PAGESZ=4096 (8,8)
       AT_CLKTCK=100  (8,8)
       AT_SECURE=0    (8,8)
       AT_RANDOM=0x06002100 (8,8)   ; rt 窗口里 16 个可读字节
       AT_NULL=0      (8,8)
       字符串区（argv/env 的 UTF-8 字节 + NUL）
```

- 上限：`argc`/`envc` 各 ≤ 256，单串 ≤ 8192 字节，所有字符串合计
  ≤ 49152 字节；`rsp` 必须 ≥ `x64_stack_base + 4096`。任一超限都 fail closed：
  写一行 `x64lang: argv/env exceed the M3 stack budget`，再写
  `x64lang: argc=... envc=... bytes=... limit=49152`，退出 1，绝不截断。
- **降级规则**：`__x64_host_argc()` 返回 **-1** 表示“这个宿主没有进程
  接口”，`x64_init_stack()` 立刻返回 M2 常量
  `x64_stack_base + x64_stack_size`，不写任何字节。因此
  `createRuntime({ wasm })`（没有 argv/env）与 M1/M2 逐字节一致；显式给
  `argv` 或 `env` 才进入进程模式。`argv` 是数组但为空在 JS 层就拒绝。
- native fallback 没有“未请求”概念，恒为进程模式：argc=1、
  argv[0]="x64lang"、env 为空。
- 初始栈只是内存：M3 不新增 `execve`/`getauxval`/`/proc/self/cmdline`，
  guest 只能自己从 `rsp` 读。

### 2.4 版本检测矩阵

宿主在实例化后、调用 `_start` 前读两个探针；探针缺失按 2 处理：

| program | runtime | 结果 |
| --- | --- | --- |
| 2（无探针） | 2（无探针） | M2 旧产物，允许运行；错误面板降级 |
| 2 | 3 | 允许；新运行时向后兼容旧 IR |
| 3 | 3 | M3 正常路径 |
| 3 | 2 | `X64HostError`，`code='abi'`，要求重建 |
| 其它 | 任意 | `X64HostError`，`code='abi'` |

宿主 ABI（import 数量）不单独设版本号：ABI 3 的 wasm 固定有十个 import；
旧宿主只有六个，`WebAssembly.instantiate` 抛 `LinkError`，`createRuntime`
捕获后报告 `code='link'` 并提示需要 M3 宿主。M3 不承诺“旧 runtime 跑新 IR”。

### 2.5 冻结的 trap 记录与诊断表

`wasm/x64_runtime.c` 里一个静态结构，布局冻结（144 字节）：

```c
#define X64_TRAP_MAGIC   0x3350415254583436ULL  /* "X64TRAP3" LE */
#define X64_TRAP_VERSION 1ULL

struct X64TrapRecord {
    u64 magic;       /*   0 */
    u64 version;     /*   8 */
    u64 kind;        /*  16: 1=trap, 2=bad_addr, 3=smc */
    u64 where;       /*  24: instruction address, or faulting addr */
    u64 addr;        /*  32: smc written addr / bad_addr fault addr */
    u64 value;       /*  40: reason / width */
    u64 nbytes;      /*  48: 0..16 */
    u64 name_len;    /*  56: 0..63 */
    u8  bytes[16];   /*  64 */
    char name[64];   /*  80 */
};                   /* total 144 */
```

| kind | `where` | `addr` | `value` | `bytes` |
| --- | --- | --- | --- | --- |
| 1 trap | trap 地址 | 0 | reason 1..5 | 从 `where` 读 ≤16 |
| 2 bad_addr | fault 地址 | fault 地址 | width | 空（地址可能无效） |
| 3 smc | 发起写的指令 | 被写地址 | width | 从 `where` 读 ≤16 |

记录由 `__x64_trap`/`__x64_bad_addr`/`__x64_smc` 在 `__x64_host_exit` 之前
填好；`x64_init_stack()` 每次运行把 `magic` 清 0，避免上一轮残留。
`x64_last_trap()` 返回**宿主指针**（wasm 线性内存偏移），JS 用 `DataView`
直接读；native 构建返回真实指针，但 JS 不会跑 native。正常退出时 `magic=0`，
JS 忽略记录。字节只在 `where` 落在模块窗口内时读，最多 16 字节、不跨窗口。
符号名先查诊断表，命中填函数名；否则用 `<module>+0x<hex>`，都不命中留空；
名字超过 63 字节按 UTF-8 安全截断。

诊断表由提升器为每个已提升函数发射（模块 id 升序、模块内地址升序）：

```llvm
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr  = global [3 x i64] [i64 4198400, ...], align 8
@x64_diag_fn_size  = global [3 x i64] [i64 42, ...], align 8
@x64_diag_fn_name  = global [3 x ptr] [ptr @x64_diag_name_0, ...]
@x64_diag_name_0   = private unnamed_addr constant [7 x i8] c"badop\00"
```

查找：二分最大的 `addr[i] <= where`；若 `where < addr[i] + size[i]` 命中，
`where == addr[i] + size[i]` 也命中（“掉出函数末尾”的 trap）。表上限
`MAX_FUNCS_TOTAL = 65536`（表按实际提升函数数分配：`addr`/`size` 各 8 字节、
`name` 4 字节 wasm32 指针，再加每条名字字符串；上限时总量在几 MiB 量级，
仍小于 `IMAGE_MAX`）。旧 IR 没有表时 weak 地址为
0，查找返回空，不崩溃。

### 2.6 跨实例派发（共享导入函数表）

一个进程里只有**一个** `WebAssembly.Memory` 和**一个** `WebAssembly.Table`，
由宿主创建；每个模块都 import 它们，谁也不 export 自己的：

| 侧 | 名字 | 说明 |
| --- | --- | --- |
| import | `env.memory` | 全进程唯一的线性内存；所有模块声明同一个 `--initial-memory/--max-memory`，否则宿主的 memory 会 import 失败 |
| import | `env.__indirect_function_table` | 全进程唯一的函数表；`wasm-ld --import-table` 就用这个名字 |
| export | `__x64_call` | `(i64 target, i32 st) -> void`，宿主与 `@__x64_call` 的唯一入口（链接时 `--export-if-defined=__x64_call`，否则它被当作内部符号删掉） |
| export | `x64_dispatch_addr` / `x64_dispatch_fn` / `x64_dispatch_kind` | 本模块的派发行（地址升序、唯一），`fn` 是**表槽号**，`kind` 0=提升函数 1=runtime trampoline |
| export | `x64_rtld_slot_addr` / `x64_rtld_slot_slot` / `x64_rtld_slot_count` | 跨实例映射表（loader 填），见下 |
| export | `x64_module_table_base` / `x64_module_table_count` | 本模块的槽位窗口与行数（也可从 `x64_module_table_addrs/_slots/_kinds` 直接读行） |

**统一签名。** 每个提升函数体都是 `(i32) -> void`，参数是指向 `%st` 的
wasm32 指针（`ptr %st` → i32）；模块模式下它是 `define void @<name>(ptr %st)`，
**不是** `internal`——内部函数会被 wasm-ld 的 DCE 删掉，链接结果里既没有函数
体也没有 elem 段。`call_indirect` 用到的就是这个签名，所以跨模块调用不需要
任何 per-函数 类型信息；签名不同的槽（例如 `int (i32)`）会让 `call_indirect`
trap，而不是悄悄返回错值。

**槽位分配。** `--table-base=<N>` 决定本模块 elem 段的起始槽，槽号 =
`N + 行号`（行号即 `@x64_dispatch_addr` 升序的序号）；`wasm-ld` 把 0 号槽
夹到 1（空指针），所以 0 永远不可调用。窗口由 loader 负责不重叠，粒度是一个
模块的派发行数：`--table-base` 给 `4096 * (module_id + 1)` 这类值即可；同一个
`N` 也传给提升器（`--table-base`），写进 `@x64_module_table_base`，两边一个值、
一处来源。只有地址被取用（进 elem 段）的函数才有槽，所以为函数指针数组加
`__attribute__((used))` 是必要的。

**映射表与装载顺序。** 提升器为每个模块发射

```llvm
@x64_rtld_slot_addr = global [16384 x i64]      ; 客户机地址，严格升序
@x64_rtld_slot_slot = global [16384 x i64]      ; 对应表槽号
@x64_rtld_slot_count = global i64 0             ; 有效行数
```

容量 16384 行（256 KiB，wasm32 上 16 字节一行）。宿主先实例化主模块
（`--rtld`），再实例化被装载的模块；后者实例化完成后，宿主把它的
`x64_dispatch_addr/_fn` 行写进映射表并把 `count` 加一，`dlclose` 就是把对应
行清零（count 减一）。地址发现不需要猜：导出的数据符号在 wasm 里是一个
“值是线性内存偏移”的 global，宿主 `DataView` 读该偏移处的 i64/i32 即可。

**派发。** `@__x64_call` 先走本地二分（`@x64_dispatch_addr`，常量数组，快路
不变）；未命中再在映射表上二分：命中 → 取槽号（i64 截 i32）→
`inttoptr i32 -> ptr` → `store i64 %target, ptr %st.rip` →
`call void %fp(ptr %st)` → `ret void`；两处都未命中仍然是
`@__x64_trap(target, 4)`，reason 4 = `unknown control-flow target`，退出 132。
**表里有函数但映射表没有行，一样是 reason 4**——绑定一个地址的是映射表，不是
表本身。

配方：`scripts/build-wasm.sh --module <dso.so>` / `--rtld <prog>`
（`--table-base`/`--global-base`/`--initial-memory`/`--max-memory` 可调，默认
4096 / 1048576 / 67108864 / 67108864），并把上面全部符号
`--export-if-defined` 出去。证明：`tests/m4_table_dispatch.sh`
（真 `--module` 模块 + 第二个同 import 的模块 + 真 `--rtld` 程序的
27 条断言：装载前 reason 4、装载后取值、`table.get` 非空、签名不匹配 trap）。

### 2.7 分片表派发（`--slice-table-dispatch` 原型）

§2.6 的 `@__x64_call` 路径解决的是“任意跨实例地址”的装载器派发；而
`--program-module --func-range` 分片原型的普通跨片直调原先走 **声明 wasm
import + 宿主 JS forwarding**：每个未提升的函数都成为 import，调用时经过
一层 JS 转发（微基准 `calls` 实测 3.55×、约 +157 ns/次）。本节的 opt-in
原型把这类跨片直调改成**共享 funcref 表上的 `call_indirect`**，稳态不经过
JS import。

**开关与产物。** `scripts/build-wasm.sh --slice-table-dispatch`（透传到
`x64lang --backend=ir`）只在 `--program-module --func-range` 或
`--runtime-core` 下允许；默认关闭，关闭时所有已存在产物逐字节不变（实测
默认 `mono.wasm` sha256 与开启前一致）。开启后每个分片：

- 不再为其他分片的函数体发射 wasm import；唯一保留的跨片 import 是冷路径
  `@__x64_slice_missing(i64 target, ptr st)`（由宿主绑定到按需装载器）；
- 发布稳定槽映射（导出数据符号，值仍是线性内存偏移）：

| 符号 | 类型 | 说明 |
| --- | --- | --- |
| `x64_slice_slot_base` | `constant i64` | 固定为 1（wasm 表 0 号槽保留） |
| `x64_slice_slot_count` | `constant i64` | 全局唯一槽数 = 唯一提升函数数 |
| `x64_slice_slot_addr` | `constant [N x i64]` | 槽 `base+i` 对应的客户机地址，严格升序 |
| `x64_slice_stub` | 函数 `(i32 st) -> void` | 未装载槽的 loader stub |

- 派发表 `@x64_dispatch_fn` 中 `kind=0` 的行从 `ptr @<函数符号>` 改为
  `ptr inttoptr (i32 <slot> to ptr)`，因此链接器不再保留/导入其他分片的
  函数体符号；`kind=1` 的 runtime trampoline 和 PLT alias 仍保持本地符号。

**槽位分配。** 每个分片都从**同一个完整 ELF、同一组提升参数**计算整程序的
已提升函数集合，按（模块号，地址）排序、去重、从 1 开始编号。因此同一函数
在所有分片中的槽号相同，不需要宿主侧地址映射表。重复地址（嵌套入口/别名）
共用一个槽。由 `assign_slice_slots` 在 `lf_mark_range` 之后、派发表构建之前
完成；`--lift-jobs` 多 worker 仍按该稳定顺序编号，`jobs 1/4/8` 产物一致。
（修复了 `--func-range` 下并行工作列表计数把 `ext` 函数算进去的旧问题；
该修复不影响默认产物。）

**调用点。** 开启后所有对 `ext` 函数（本片外函数）的直调——x87 直接调用、
IR 重定位/fixup 调用、条件块落出、init/fini 调用与 `lf_emit_start`——都改为
先 `emit_set_rip` 写入目标地址，再 `inttoptr i32 <slot> to ptr` →
`call_indirect (ptr %st)`。跨片间接调用（函数指针经 `@__x64_call` 或本片
派发表）本来就走共享表；其派发行现在也指向全局槽。统一签名 `(ptr %st) ->
void` 与 §2.6 相同，槽签名不匹配会 trap。

**宿主装载契约。** 宿主从任意一个已实例化的表派发模块（shape A 是 core，
shape B 是入口分片）读取上述三个数据符号与 `x64_slice_stub`：初始化时把
`[base, base+count)` 的每个共享表槽填成 stub，随后每实例化一个分片，就把该
分片导出的 `x64_<16hex>_<name>` 函数体填入对应槽。稳态跨片调用就是一条
`call_indirect`。调用落到尚未装载的槽时进入 `x64_slice_stub`：stub 从
`%st.rip` 取目标地址，调用 `@__x64_slice_missing`；宿主按地址找到所属分片、
实例化它（填表），然后转发这一次调用。之后同一目标不再经过 stub/JS。

**验证。** `tests/split_proto.sh` 在原有 52 条 import-forwarding 断言之后
追加表派发断言（共 89 条）：2 分片 eager/on-demand 与 4 分片（含跨片函数
指针间接调用）均与原生输出逐字节一致；首片 import 中不再有函数体 import，
on-demand 腿只命中一次 stub 且 `forwarded calls into another slice: 0`。
**假设与边界。** 这套原型依赖以下前提，写在这里以免被当作通用装载器：

- 同一程序的所有分片从**同一个完整 ELF**、**同一组提升参数**（包括
  `--lift-jobs` 与 `--func-range` 以外的选项）算出同一份全局槽映射；不同
  ELF、不同提升模式或不同版本 lifter 的分片不能混用同一张表。
- 共享表大小至少为 `base + count`，且宿主在实例化第一个表派发模块时把
  `[base, base+count)` 全部初始化成 `x64_slice_stub`；槽 0 永远保留为
  `null`。原型只用全局槽 `1..N`，没有按模块拆窗口。
- 每个分片必须通过 `--export-file` 导出其范围内全部函数体，宿主才能把真实
  wasm 函数填回槽；未导出的函数会停在 stub 上并报错。
- 该原型不处理卸载/重载分片、并发首次调用或 stub 内递归进入同一未装载槽；
  这些属于后续运行时装载器的工作。

**实测（信息性，Node v24.13.1，同一主机；微基准取 7 次中位数的双点斜率，
busybox 取 5 次中位数；`imp`=原 import+JS 转发，`td`=表派发，`mono`=单体）：**

微基准 `bench`（`calls`/`callptr`/`alu`/`mem`/`memcpy`，2 分片 local 形态，
每分片自带 runtime+skeleton；这是原先 3.55× 的那条腿）：

| 工作负载 | mono ns/op | imp ns/op | imp 相对 mono | td ns/op | td 相对 mono |
| --- | ---: | ---: | ---: | ---: | ---: |
| `calls`（跨片直调） | 65.99 | 235.33 | 3.566× | 66.59 | 1.009× |
| `callptr`（跨片函数指针） | 108.07 | 257.34 | 2.381× | 108.19 | 1.001× |
| `memcpy` | 7820.8 | 7851.8 | 1.004× | 7732.6 | 0.989× |
| `alu` | 0.73 | 0.74 | 1.015× | 0.72 | 0.989× |
| `mem` | 19.65 | 18.33 | 0.933× | 18.72 | 0.953× |

`calls` 每次跨片直调原先比单体多约 169 ns，表分派后与单体相差约 0.6 ns；
7 次重复里 `callptr` 也回到 1.001×（3 次重复的短跑曾出现 1.86× 的抖动，
说明函数指针路径对 V8 tiering 较敏感）。分片总字节数（2 片）：imp 812,615 B，
td 812,186 B。

busybox（4 分片 local 形态；`on`=按需装载，`warm`=执行前已实例化全部分片；
三腿 stdout 均与 mono 相同）：

| 工作负载 | mono ms | imp on / warm | td on / warm | td warm 相对 mono |
| --- | ---: | ---: | ---: | ---: |
| `--list` | 5.04 | 32.09 / 7.05 | 21.35 / 5.85 | 1.161× |
| `sh` 嵌套循环（10k 迭代） | 498.97 | 682.81 / 676.04 | 568.80 / 498.70 | 0.999× |
| `sh` 循环 echo（1k 次） | 162.66 | 233.14 / 208.77 | 175.22 / 162.83 | 1.001× |

按需腿的差值来自首次跨片调用时的模块编译/实例化（约 15–35 ms 一次性），
不是稳态调用成本；稳态下 `td` 与单体差异在测量噪声内，`imp` 的 `sh` 循环
仍有 1.28–1.36× 的 JS 转发开销。busybox 4 片总字节数：imp 5,256,157 B，
td 5,116,077 B（表派发去掉跨片函数体 import stub，元数据与 stub 的开销更小）。
确定性：默认 `mono.wasm` 与开启前同 sha256；`--lift-jobs 1/4/8` 在 busybox
mono（sha `178518c9…`）和一个表派发 busybox 分片（sha `c18bfbd1…`）上三者
逐一相同（89 条 `tests/split_proto.sh` 断言通过）。

## 3. 系统调用

`long long __x64_syscall(void *st, long long nr, long long a1..a6)` 的第一个
参数是本次执行的 `%x64.state`（FS/GS 基址就在里面，运行时没有全局状态），
其余按 Linux x86-64 ABI 返回：成功是结果，失败是 `-errno`。已实现：

| nr | 名称 | 参数 | 行为 |
| --- | --- | --- | --- |
| 0 | `read` | `fd, buf, count` | `count == 0` 返回 0 且不碰指针；否则校验/翻译缓冲区后交给宿主 |
| 1 | `write` | `fd, buf, count` | 同上 |
| 3 | `close` | `fd` | fd 交给宿主；Node/Worker 只维护 0/1/2 的开关状态，重复 close 为 `-EBADF` |
| 9 | `mmap` | `addr, len, prot, flags, fd, off` | 仅 `MAP_PRIVATE|MAP_ANONYMOUS`，见 §4 |
| 10 | `mprotect` | `addr, len, prot` | 软件页权限表：校验参数与范围，更新读/写权限，见 §4 |
| 11 | `munmap` | `addr, len` | 仅整段释放，见 §4 |
| 12 | `brk` | `addr` | 当前 break 从 `x64_heap_base` 起；`brk(0)` 返回当前值；区间外返回旧值 |
| 20 | `writev` | `fd, iov, count` | 每项 16 字节 `{ u64 base, u64 len }`，`count <= 1024`；零长度项跳过 |
| 39 | `getpid` | — | wasm 恒为 1；native 为真实 pid |
| 60 | `exit` | `status` | 调宿主 exit，绝不返回；状态取低 8 位 |
| 158 | `arch_prctl` | `code, addr` | 只支持 `ARCH_SET_FS`/`ARCH_SET_GS`/`ARCH_GET_FS`/`ARCH_GET_GS`；基址存在本 state 里，越界基址 `-EPERM`，GET 指针越界 `-EFAULT`，其它 code `-EINVAL` |
| 228 | `clock_gettime` | `clk, ts` | guest `timespec` 为 16 字节 `{ i64 sec, i64 nsec }`；仅时钟 0/1 |
| 231 | `exit_group` | `status` | 同 `exit` |

其它编号返回 `-ENOSYS`（Linux 对“未实现”的正式回答），不伪造成功。

要点：

- **零长度**：`read`/`write` 的 `count == 0` 直接返回 0，不校验指针（Linux 允许任意
  指针配 0 长度）；`writev` 的零长度项同样不翻译其 `base`。
- **writev 溢出与越界**：`count < 0` 或 `count > 1024` → `-EINVAL`；先校验
  iovec 数组本身，再逐项校验并写出每个缓冲区。后续项越界时前面的字节已经
  写出（与真实 `writev` 的部分写一致）；短写返回已接受的字节数。
- **brk**：只允许 `[heap_base, heap_base + heap_size]`（含尾地址）；越界不是错误，
  按 Linux 返回旧 break。break 由运行时自己记，初始值来自 `x64_heap_base`。
- **mprotect**：`addr` 非 4 KiB 对齐、`len < 0`、`addr + len` 回绕 64 位、
  `prot` 含 `0x03000007`（`PROT_READ|PROT_WRITE|PROT_EXEC|PROT_GROWSDOWN|
  PROT_GROWSUP`）之外的位（含高 32 位非零）→ `-EINVAL`；`len == 0` 返回 0。
  合法调用返回 0，但**不实施保护**：guest 窗口只是宿主缓冲区，运行时没有
  MMU，也不调用宿主 `mprotect(2)`；`PROT_SEM`(0x8) 不接受。Linux 6.12 对
  `addr + len` 回绕的区间可能返回 `-ENOMEM`，本模型按契约返回 `-EINVAL`
  （native 夹具对该条记录使用文档值，测试保留原始内核结果作对照）。
- **clock_gettime**：只支持 `CLOCK_REALTIME`(0) 与 `CLOCK_MONOTONIC`(1)，其它时钟
  返回 `-EINVAL`（两个宿主实现一致，避免 native/wasm 差分漂移）。
- **退出码**：运行时就做 `status & 0xff`，与 POSIX `wait(2)` 保留的 8 位一致。

## 4. mmap / munmap 限制

`mmap` 只实现 **私有匿名** 映射，语义范围写死如下（超出即硬失败）：

- `flags` 必须等于 `MAP_PRIVATE | MAP_ANONYMOUS`（`0x22`）：
  - 未带 `MAP_ANONYMOUS` → `-ENODEV`（没有文件/设备后端）；
  - 带 `MAP_SHARED`、`MAP_FIXED` 或其它位 → `-EINVAL`；
- `len <= 0` → `-EINVAL`；`len` 向上取整到 4 KiB；
- `prot` 只接受 `0x7` 以内的位，其它位 → `-EINVAL`；映射的 `prot` 作为该段
  软件页权限的默认值（`PROT_NONE` 的映射不可读/写，`PROT_READ` 的映射不可写）；
- `fd` 必须是 `-1`，`offset` 必须是 0，否则 `-EINVAL`；
- `addr` 仅当作 hint，运行时忽略它：先在空闲表（`munmap` 归还的段，按地址有序、
  相邻合并）里找第一段装得下的，找不到才从 `x64_mmap_base` 起 bump 分配；
- 窗口装不下、或固定表（1024 项）耗尽 → `-ENOMEM`；
- 返回的地址 4 KiB 对齐；窗口初值为 0，复用段的字节在交出前被清零，所以新映射
  **永远是零页**（与 Linux 的匿名映射一致）。

窗口大小按目标分两档（`src/x64/machine.c6`）：`--backend=direct` 和
`--c99-target=c6os` 的窗口要由 wasm32 线性内存逐字节兜底，所以保持 16 MiB
（`MMAP_SIZE`，基址 `0x5000000`）；`--backend=c99 --c99-target=native` 的窗口是
生成代码里的 `@x64_mmap` 数组，`.bss` 预留、内核按需映射，所以用 256 MiB
（`MMAP_SIZE_NATIVE`，基址 `0x40000000`）。这不是「更大的同一个数」：真实客户机
分配器（例如 uya 的 heap：按 region `mmap`、trim 时整段 `munmap`）在大 store 上
会有几十 MiB 的**同时存活**映射，16 MiB 窗口会在 `malloc` 侧报 `ENOMEM`，而进程
其实只用了十几 MiB 物理内存。

native 窗口的基址**不能**选在 `[0x10000000, 0x20000000)`：那是模块区
（`MODULE_BASE` + `MODULE_SLOT * MODULE_MAX`，`x64.link`），压上去会让所有
`--lib` / `--rtld` / DSO 程序在链接期失败
（`module 'libx.so' at 0x11000000 overlaps the mmap window`）。`0x40000000`
在模块区、TLS（`0x20000000`）、rt（`0x6000000`）之上，栈（`0x7fffff010000`）之下，
是全局唯一一块既够大又没人用的洞。`x64_mmap_base`/`x64_mmap_size` 仍然是运行时
读的那两个全局；窗口表由 `x64.lift.lf_win_order` 按 base 排序后再发
（`x64_win_find` 是二分查找，依赖这个序），所以两档走的是同一套
`x64_win_find`/`x64_addr` 路径。

`munmap` 只释放 **整段** 映射：

- `addr` 必须 4 KiB 对齐、`len > 0`；
- 必须命中表中某项的起始地址且 `len` 等于登记长度，否则 `-EINVAL`；
- 释放后地址空间 **回到空闲表复用**（与 Linux 的 `munmap` 一致）：下一次 `mmap`
  优先从这里分配。`used` 是历史最高水位、只增不减，所以 bump 指针不会把已经
  登记在空闲表里的段再发一次。空闲表 64 项，装满后新释放的段不登记（空间保持
  「烧掉」，退化成老的 bump 行为，不会变成新的失败）；
- 释放时同时清除该段的软件页权限表项；之后访问该段按 mmap 窗口的默认
  `PROT_NONE` 处理，读/写触发 protection fault（exit 134）；
- 对已释放或越界的地址调用 `munmap` 返回 `-EINVAL`，不假装成功。

## 4a. 软件页保护（mprotect）

本模型没有 MMU。`mprotect(addr, len, prot)` 更新运行时里一张 4 KiB 页粒度的
软件页权限表，并由 `__x64_perm_read` / `__x64_perm_write` 在每次 guest
load/store 后检查：

- 范围必须完整落在一个 modeled window（module 映像、stack、heap、rt）或一个
  活 mmap 映射内，否则 `-ENOMEM`；参数/对齐/`prot` 位校验同 §3；
- `PROT_NONE` 页的读和写、`PROT_READ` 页的写都会输出
  `x64lang: guest protection fault at 0x... width N` 并退出 134；
- `mprotect(PROT_READ|PROT_WRITE)` 恢复访问，同一指令随后成功；
- `PROT_EXEC` 被接受并记入权限位，但**不约束执行**（见下）；
- 不调用宿主 `mprotect(2)`，不依赖宿主 MMU；开销见 `docs/semantics.md` §6。

`--soft-mmu`（X2d）把这张表换成真正的页表：4 KiB 页、48 位 guest 虚拟地址、
每进程一棵四级页表，权限位与 COW 都由页表判定，`mprotect` 走
`x64_mmu_protect`。两种模式的 guest 可见语义一致（同样的 fault 文本、同样的
exit 134、同样的 `-EFAULT`），差别只在实现。**容量**：软件 MMU 的物理页框表、
页表池、进程表和 TLB 都没有编译期上限，全部按需 `memory.grow`，所以一个 guest
只受 wasm32 地址空间（4 GiB）限制；唯一的固定结构是内联快速 TLB 的 4096 项
（`X64_MMU_FTLB_SETS`，见 §4a.1）。

**窗口表（item 3）**：`--soft-mmu` 模式提升器发出 `@x64_mmu_win_base/_span/
_data/_kind/_ptr` 五行表，`mmu_bootstrap` 只映射 `data` 字节，`sys_mmap` 用
kind 3 那一行的 `data` 作为 bump 上限。每行描述一个窗口
`[base & ~(span-1), +span)`：`span` 是 2 的幂，`data` 是从 `base` 映射的字节数，
且 `span >= round_up(data, 4K) + 4K`——窗口顶部至少一页是**未映射的 guard PTE**，
`base` 未对齐时 `base` 以下的 slack 同样不映射。所以一个
`addr & ~(span-1) == base & ~(span-1)` 比较就能判定「落在哪个窗口」，而越过
`data` 一个字节必然因为 PTE 不存在而 fault，不会落进下一个窗口。

由此得到的布局（image / stack / heap / mmap / rt 五行，TLS 程序再加一行，全部由
`src/x64/machine.c6` 的 `soft_mmu_heap_size` / `soft_mmu_mmap_base` /
`soft_mmu_mmap_size` 决定）：stack 是 16 MiB 窗口（数据是 `STACK_SIZE + 4 KiB`，
`0x7fffff810000` 的栈顶不动，pad 仍在映射区内，只有 `STACK_SIZE + 4096 + 16` 才进
guard）；heap 是 32 MiB 窗口 `[0x04000000, 0x06000000)`，数据 32 MiB − 4 KiB，
guard 页 `0x05FFF000`——它**必须**停在 `RT_BASE`（`0x06000000`）之前一页：`dem_find()`
按 *data* 区间判定窗口、先命中者胜，一个跨过 `RT_BASE` 的 heap 行会把 rt 行整个吞掉
（rt 数据只能靠别名 heap 的 demand 页读到，rt 的 guard 页读成 0 而不是 fault）；
rt 用 128 KiB 窗口映射 64 KiB 数据；mmap 是 `0x80000000` 起的 128 MiB 窗口，让出最后
一页，bump 上限 `x64_mmu_mmap_limit()` = 该行数据 = 128 MiB − 4 KiB，guard 页
`0x87FFF000`。mmap 窗口取 128 MiB 而不是 1 GiB 是为了可测：端到端验证「越界即 trap」
的 fixture（模式 20/21）必须真的把整个窗口映射出来，128 MiB 页框可以接受，1 GiB
不行。各行 data 区间两两不重叠，模块槽 `[0x10000000, 0x20000000)` 落在 heap 与 mmap
之间的空档里。默认（非 soft-MMU）模式的 `@x64_addr` 窗口表一个字节都没动，
`tests/expected/default-artifacts.sha256` 是这条约束的门禁。

另外，`x64_mmu_map()` 会拒绝落在 kind 1/2 窗口 data 区间里的映射（pid 0，返回
`X64_MMU_ERR_WINDOW` = -2）：那些 PTE 属于 bootstrap（`dem_seed`），覆盖它们要么在
下一次 bootstrap 时被换成 demand 标记（页框泄漏、guest 读到 0），要么（整 2 MiB
的请求）装进一个 `dem_seed` 走不进去的 huge chunk，让 `_start` 变成 reason 3 trap。
kind 3 的 mmap 窗口不在此列——它本来就是 `sys_mmap` 的地盘。

### 4a.1 多级 TLB

四级翻译缓存，粒度与代价各不相同：

| 级 | 粒度 | 位置 | 命中代价 | 容量 |
|----|------|------|----------|------|
| L0a | 4 KiB | 提升后的 load/store 内联探测（无函数调用） | 1 次 tag 比较 | 4096 项直接映射（编译期常量，16 MiB 工作集） |
| L0b | 2 MiB | 同一段内联探测，L0a 缺失后 | (chunk,pid,gen) 标签 + 权限位比较 | 64 项直接映射（编译期常量） |
| L1 | 4 KiB | 辅助函数里的 4 路组相联表 | 一次调用 + 1 次散列 + ≤4 次比较 | 按需翻倍，无上限 |
| L2 | 2 MiB | 辅助函数里的块表（只收"整块同权限且页框连续"的块） | 一次调用 + 1 次散列 | 16 组 × 4 路 |
| — | 页表 | 四级遍历 | 4 次相关加载 | — |

L1 在"一次填充就要淘汰一个有效项"累计超过表的容量时把组数翻倍，因此工作集
变大时它跟着变大，而不是变成抖动。L2 让大映射的**首次触碰**不必走页表（32 MiB
映射的 8192 个页首次访问零次页表遍历）。另有一张"页遍历缓存"记住每个进程上次
走过的 2 MiB 叶表，页表项只增不删，所以它永远不需要失效。

L0a/L0b 的数组是**唯一**的编译期几何参数，由提升器直接下标寻址
（`src/x64/machine.c6` 的 `MmuFast`、`src/x64/lift.c6` 的
`external global [4096 x i64]` / `[64 x i64]` 声明必须与 `wasm/x64_mmu.c` 的
`X64_MMU_FTLB_SETS` / `X64_MMU_IBTLB_SETS` 一致；不一致是静默的错指针）。
L0a 的 4096 个 tag 不是"清空"而是**带 epoch 字段**：tag = `vpn | (epoch &
0xfff) << 52`，命中路径用 `or` 把两者折进同一次比较（替代原来的 `vpn + 1`，
ALU 数不变），所以整表失效是往 `x64_ftlb_etag` 写一个值，O(1)。字段只有 4096
个取值，因此每第 4096 次 bump 真的清一次 tag 数组（摊到每次 8 字节）。读、写两
个数组各有一个 epoch（`x64_ftlb_etag` / `x64_ftlb_wetag`）：`fork` 只是把每个可
写叶子改成 `COW|!WRITABLE` 并 `COW` 掉写权限，所以它只 bump 写 epoch——写条目全
部退休，而读条目仍然指向同一个页框、同一个读权限，因此**跨 fork 继续有效**；
上下文切换/地址空间变化则两个都 bump。一次 COW 复制只换掉一个页框，它不 bump
任何 epoch，而是由 `ftlb_inval_page` + `btlb_inval_chunk` 精确摘掉那一页和那个
2 MiB 块（见下段），不会把同进程别的条目一起作废。

L0b 的标签是 `chunk | (pid + 1)`，集合下标是 `(chunk >> 21) + pid`，条目还带
`g_blk_gen[pid]` 的拷贝；当前 pid/gen 由 `x64_mmu_cur_pid`/`x64_mmu_cur_gen`
镜像给内联代码，所以两个进程映射同一 VA 时不会串命。让旧条目失效有两条路：
**跨多个块的变化**（mprotect、unmap、fork、拍平）把 `g_blk_gen[pid]` 加一，
一次 O(1) 就退休该进程全部块条目；**只影响一个块的变化**（一次 COW 复制只换掉
一个页框，块从此不再均匀）由 `btlb_inval_chunk` 把该块的 C 条目和内联槽位按
`(chunk,pid)` 精确摘掉，不碰 generation——否则同进程别的块条目会跟着失效，
下一次访问它们就要重走页表。块条目只收"512 个
PTE 同权限且页框连续"的 2 MiB 块，由 `btlb_fill` 同时发布给 C 块表和内联数组，
`btlb_try_fill` 在缺页遍历发现一个均匀块时补发。

L0b 命中时如果 L0a 的目标集合为空，会顺手把该页填进 L0a（空集合回填）；这
让 8 页热循环和 bootstrap 的 stack/heap 大页第一次触碰后就回到 1 次 tag 比较，
而工作集本来就超过 1024 页时不会"填一项淘汰一项"地抖动——冲突的页留在 L0b。
工作集超过 4 MiB 不再需要辅助函数调用：8 MiB（4 个块）全部由 L0b 服务；只有
L0b 也缺失（>128 MiB 的短时突发或非均匀块）才走无上限的 L1/L2 辅助路径。

### 4a.2 `PROT_EXEC` 与 `PT_GNU_RELRO` 的诚实边界

- **`PROT_EXEC` 被记录但不强制**。权限位进页表，`x64_mmu_fetch`（API 级取指）
  按它判定，所以 `x64_mmu_fetch` 对一个 `PROT_READ` 页会返回
  `X64_MMU_FAULT_PROT`。但**提升后的 guest 代码没有取指路径**：x86-64 指令在
  构建期被翻译成 Wasm，运行时不存在"从 guest 地址读指令并执行"的步骤，因此
  一个 `PROT_NONE` 页里的字节被当作代码执行时不会触发任何检查。要强制 NX，
  提升器必须在每个基本块入口发出一次 `x64_mmu_check_exec(pc)`（每块一次调用），
  这是可以做的，但会改变提升代码的形状并给每个基本块加一次调用；本阶段选择
  明确记录这个缺口，而不是假装 `PROT_EXEC` 已经生效。
- **`PT_GNU_RELRO` 不适用**。x64lang 只接受**静态、非 PIE** 的 x86-64 ELF
  （`docs/m1-design.md`），没有动态链接器、没有惰性绑定、没有运行期重定位
  阶段，所以"重定位完成后把 `.data.rel.ro` 改成只读"没有对应的时刻可以挂接。
  同一原因下，映像整体按可读可写映射（不按段做 W^X），这与"静态非 PIE"的
  既有契约一致，但和真实内核的段级保护不同；若要按段保护，先要让提升器把
  `PT_LOAD` 的 flags 带进窗口表，再让 `mmu_bootstrap` 按段设权限。
- 这两条都是**已知缺口**，不是"已实现"。guest 可观察到的行为：读/写保护是
  真的（fault + exit 134），执行保护不是。

这些限制是 M1/M2/M3 的显式契约；M3 没有新增 `MAP_FIXED`、文件映射或部分
释放，若后续需要就先改本文与 `docs/m1-design.md`，再改实现。

### 4a.3 懒需求窗口、平坦快路、巨块与权限位图

这一小节记录 X2d 之上的四项优化（item 1、item 4、item 5）与它们的交互；它们的
门禁都在 `tests/mmu_sw.sh` / `tests/mmu_host.mjs`，默认（非 soft-MMU）后端一个
字节都没变（`tests/expected/default-artifacts.sha256`）。

**懒需求窗口（item 1）**。`mmu_bootstrap` 不再分配页框：它给每个窗口页写一个
"present + 窗口权限 + `X64_PTE_DEMAND`（bit 10）+ pfn 0" 的 marker PTE，页框在
首次触碰时由 `mmu_resolve` 分配。kind 1（映像）一次申请**整窗连续 run** 并把
窗口后备字节拷进去（这是下面平坦快路的前提），kind 2（stack/heap/rt）逐页分配
并保留 PTE 已经携带的权限（`mprotect` 过一个未触碰页时，新权限跟着 marker 走，
首次触碰时才生效）。marker 是 present 的，所以范围引擎的预检/套用、`map` 的重叠
检查和 `fork` 的行为与"提前映射"完全一致；`munmap` 对 marker 不调 `frame_put`
（页本来就是空的），之后访问按"未映射"fault，而不是又变回需求零页。bit 10 在
`X64_PTE_PERM_MASK` 之外，因此永远不会漏进内联 TLB 条目。hello 进程的页框数从
3092（12.66 MB）降到 bootstrap 时 0、跑完 3。

**平坦快路（item 1）**。当 pid 的窗口 0（映像）**全页 present、权限恰好是
bootstrap 的 RWX、且页框连续**时，`g_plain[pid]` 发布该 run 的 arena 基址，内联
探测在 L1 缺失之后、L2 之前用 `sub/icmp` 判定 `addr` 落在窗口数据内，直接
`run + (addr - base)`——不查页表、不查 TLB、不调辅助函数。只对编译期宽度的数据
访问发射这个块；运行期宽度（`x64_addr`、取指、系统调用缓冲）仍走检查路径，所以
一个非 `PROT_EXEC` 页永远不能被"抄近路"读到。标志是从页表**重算**的
（`plain_refresh`），`mprotect`/`munmap`/`map`/`fork`/COW/拍平/上下文切换都会
重算：因此它既会在 `mprotect` 之后立刻关闭，也会在权限恢复之后自动回来。代价是
每个 lowered load/store 约 10 条 IR（只加在软 MMU 构建里）。

**巨块（item 4）**。一个 2 MiB 对齐、整块覆盖的 `map` 在 PD 槽里装**一个**
`X64_PTE_HUGE` 条目（`pfn_base << 12 | perms | bit 8`），描述 512 个连续页框：
32 MiB 只要 16 个条目、3 张池表（页粒度要 19 张），`mprotect`/`unmap`/`fork`
都是 O(chunks)。`X64_PTE_HUGE` 在权限掩码之外，所以由它推出的 L0b 条目与由
512 个同权限 PTE 推出的逐位相同，内联探测不需要任何改动。写一个 COW 巨块先把
整块 `chunk_demote` 成叶表，再只复制被写的那**一**页，其余 511 页继续共享；
`frame_ref_add_run` 让 fork 一次给 512 个页框各加一个属主，引用计数仍然精确。

**权限位图（item 5）**。每张叶表带 4×8 个 u64（`present`/`writable`/`cow`/
`demand`，见下段），是 512 个 PTE 的**精确镜像**：每个写 PTE 的地方（map、
demote、COW、范围套用、fork）都在同一处调用 `bits_apply` 更新。于是"这 64 页
全都存在吗"是一次字测试（2 MiB 预检从 512 次 PTE 读降到 8 次字读），fork 能整
字跳过空字、整字拷贝"全存在且不可写"的字。`x64_mmu_bits_agree(pid)` 把两个
视图与 PTE 逐位比对，测试在每个写操作之后调用它——一位错的 present 会让 unmap
放过预检并 `frame_put` 一个它从未映射的页框，所以这条断言是安全性门禁，不是
性能诊断。

**合并后的四条交互**（每一项都有专门的断言，见 `== merge:` 小节）：

1. **marker 与位图的第四个视图**。marker 是 present+writable 但没有页框，如果
   fork 的 64 页字逻辑把它当普通页，就会给页框 0 加引用计数并在没有帧的页上
   arm COW。位图因此多了 `demand` 视图：整字 marker 走一条"整字拷贝、零计数"
   的快路（未触碰窗口的形状，也是每次 fork 的固定成本），部分覆盖的字按**字基址**
   处理（窗口数据从 chunk 内 64 KiB 处开始，所以它的第一个字是 16 个缺失页 +
   48 个 marker）。
2. **marker 与巨块**。巨块只由 `map()` 安装，而窗口页永远是 present marker，所
   以 `map` 会拒绝覆盖窗口（`-ENOMEM`），窗口块永远是叶表（`chunk_kind == 1`），
   永远不会变成巨块条目。
3. **平坦快路与巨块**。别处安装巨块不影响 `g_plain`；反过来窗口块不可能是巨块，
   而 `walk_pte` 对一个巨块返回 0，所以万一真的出现，平坦快路自动保持关闭。
4. **64 KiB 摘要与 marker**。`X64_PTE_DEMAND` 是元数据、不是权限：一个"半
   materialize"的块（部分页有帧、部分还是 marker）仍然只有一种权限，摘要依旧
   有效，比较时屏蔽这一位。

诊断面：`x64_mmu_stat` 36–44 是巨块与位图计数，45–48 是需求页/平坦快路/发布
次数，49–50 是内联 L1 的组数与 epoch 位移（边界测试用它们按结构定位内联数组，
而不是硬编码编码格式）。

**边界套件**（`== runtime state:` / `== guest mmap:` / `== lifted guest
load/store at a runtime linear address` / `== bootstrap window:`）。MMU 自己的
状态（内联 TLB 数组、页框表、叶页表、scratch 与 fault 记录）就在模块的线性内存
里，而这些线性地址同时也是合法的 64 位 guest VA 数值。套件按**内容**把它们从
线性内存里找出来（tag = `epoch << 52 | vpn`、条目 = `frame | perms`、页框表是
u32 数组、PTE 是 `pfn << 12 | flags`），然后在六个阶段（初始、guest mmap 之后、
guest mprotect 之后、fork 之后、COW 写之后）断言：`translate`/`load`/`store`/
`probe_range` 对这些地址一律失败且 fault 记录里是**guest VA**；`[stateLo, brk)`
里没有一页作为 guest VA 映射；扫描 `[0, brk)` 的所有线性地址，没有恒等映射、
没有一个 guest 帧落在放 MMU 状态的页上；guest 的 `mmap`/`mprotect`/hint 都无法
把状态页别名进来；真实的 lifted load/store 打到这些地址时 trap 成
`x64lang: bad guest address 0x...`；映像窗口是**拷贝**（guest 写它自己的帧，模块
里的窗口后备字节不变）。威胁模型是"敌意 guest、可信宿主"，不覆盖敌意宿主。

## 5. 宿主 ABI（十个 import，ABI 3）

M1 从 `env` 导入六个函数；M2 没有增加任何 import（`dlopen`/`dlsym`/
`dlclose`/`dlerror`、SMC 诊断与模块元数据都在 runtime C 和提升模块内部
完成）；M3 追加四个进程 import。wasm32 构建从 `env` 导入下面**十个**函数
（native 构建在同一文件里用同名 C 函数/内联 `syscall` 实现）：

```c
int  __x64_host_fd_write(int fd, void *ptr, int len);   /* 字节数或 -errno */
int  __x64_host_fd_read(int fd, void *ptr, int len);
int  __x64_host_fd_close(int fd);                        /* 0 或 -errno */
int  __x64_host_clock_gettime(int clk, void *sec, void *nsec);
int  __x64_host_getpid(void);
void __x64_host_exit(int code);                          /* Node 抛 X64Exit */

/* M3：客户机进程接口（docs/m3-design.md §2.5） */
int  __x64_host_argc(void);          /* -1 = legacy/no process interface; >= 0 = count */
int  __x64_host_envc(void);
int  __x64_host_arg(int index, void *dst, int cap);
int  __x64_host_env(int index, void *dst, int cap);
```

约定：

- `ptr`/`dst` 是 **宿主指针**：运行时先用 `x64_addr()` 翻译 guest 地址，宿主
  拿到的指针直接索引导出的线性内存。宿主仍必须用 `len`/`cap` 做二次边界
  检查（两个 JS 适配层都做了，越界返回 `-EFAULT`/`-2`）。
- 两个 JS 适配层里 fd 0/1/2 之外一律 `-EBADF`；native 参考把 fd 直接交给宿主
  `syscall`，因此行为与 JS 沙箱不完全相同。验收只覆盖 0/1/2。
- `close` 只关闭 guest 视角，不关闭 Node 进程流。
- `clock_gettime` 的 `sec`/`nsec` 是两个 8 字节宿主指针，宿主分别写入；
  Node 侧用 `DataView.setBigInt64`，native 侧用 `clock_gettime(2)` 后拷贝。
- `getpid` 在 wasm 恒为 1（沙箱）。
- `__x64_host_exit` 在 Node 里抛 `X64Exit` 穿过 wasm 栈；Worker 里转成
  `{ type: 'exit', exitCode }` 消息，绝不让异常跨 worker 边界。
- argv/env 的 `cap == 0` 是唯一的 size query（`dst` 可为 0，返回不含 NUL 的
  长度）；`cap > 0` 时复制至多 `cap` 字节，宿主**不写 NUL**，由运行时在
  `dst[len]` 写 0。返回 `-1` 表示越界/没有进程接口，`-2` 表示 cap 太小。
  字节是 UTF-8，运行时按字节拷贝，不重新编码；运行时再从宿主拿到的字节里
  做一次 NUL 扫描，发现 NUL 视为 host bug，fail closed。

### 5.1 流式 I/O、捕获、预算与取消

M3 的 fd 表：

| fd | 读 | 写 | close | 说明 |
| --- | --- | --- | --- | --- |
| 0 | 注入字节或宿主 stdin | `-EBADF` | 允许 | 每次 `run()` 重置游标 |
| 1 | `-EBADF` | stdout sink + 捕获 | 允许 | 关掉后写返回 `-EBADF` |
| 2 | `-EBADF` | stderr sink + 捕获 | 允许 | 诊断也走这里 |
| 其它 | `-EBADF` | `-EBADF` | `-EBADF` | M3 不新增 fd |

- 一次 `write(2)` → 一次 sink 调用（长度 > 0 时）；一次 `writev(2)` → 每个
  非空 iovec 一次 sink 调用，零长度项跳过且不翻译 `base`。宿主先从线性内存
  `slice()` 出字节再交给 sink，guest 之后覆盖缓冲区不影响已交付的 chunk。
- sink 可以是函数或 `{ write(bytes) }`。同步 sink 在 import 内返回；异步 sink
  返回 Promise，核心按 guest 调用序收集，`run()` 在所有 Promise settle 后才
  resolve。Node `Writable` 的 `write()` 返回 false 只表示内部缓冲满，
  **不阻塞 guest**（M3 不建模背压）；`maxOutputBytes` 是唯一的硬闸。
- sink 抛异常/拒绝：该次 host import 返回 `-EIO` 给 guest，同时记录
  `X64HostError`（`code='host'`），结果里保留按 guest 调用序的第一个 sink
  错误。已交付的字节不回滚。
- 每个流都捕获：`stdoutBytes`/`stderrBytes` 各自最多 `captureLimit`
  （默认 8 MiB）。超限只停止捕获、流继续，`truncated.stdout/stderr` 置位；
  sink 仍拿到全部字节。捕获与 sink 是两份数据。
- `stdin` 接受 `Uint8Array`/`ArrayBuffer`/字符串/`null`，每次 `run()` 从 0
  开始；`read(fd=0, buf, len)` 返回 `min(len, remaining)`，EOF 返回 0，不做
  异步等待。没注入 stdin 时 Node 主线程同步 `fs.readSync(0)`，Worker/浏览器
  视为 EOF。注入字节上限 64 MiB，在 `createRuntime` 拒绝。
- `maxOutputBytes`（默认 64 MiB，stdout+stderr 合计）是宿主安全阀：会跨过
  上限的那个 chunk 既不捕获也不投递，import 抛 `X64HostError`
  （`code='budget'`），wasm 栈展开，`run()` 以 `exitCode=1` 结束。
- `signal`（AbortSignal）与 `timeoutMs`（1..3600000，省略为不超时）是**宿主
  取消**，不是信号：在 `run()` 前已 abort 直接返回 `code='aborted'`；运行中
  只在下一个 host import 边界检查（fd read/write/close、clock、exit、
  argv/env），所以从不调用 import 的同步 wasm 无法被抢占。主线程的结果是
  `X64HostError`（`code='aborted'`/`'timeout'`，`exitCode=1`）；Worker 侧改成
  `terminate()` 硬终止。

### 5.2 Node 适配层

```js
import { createRuntime } from './js/api.mjs';
// 兼容路径 wasm/host-node.mjs 仍可用，它只 re-export 同一实现。
const runtime = await createRuntime({ wasm, argv, env, stdin, stdout, stderr });
const { exitCode, stdoutBytes, stderrBytes, truncated, cache, error } =
    await runtime.run();
await runtime.dispose();
```

- `wasm`：`WebAssembly.Module`、`ArrayBuffer`/view、`{ bytes }`、`{ path }`
  （Node only）或 `{ url }`（platform `fetch`）。
- `argv`/`env`：在 `createRuntime` 时快照并浅冻结；`runtime.argv`/`runtime.env`
  暴露快照。显式给任一选项进入进程模式，否则保持 M2 常量 `rsp`。
- `stdin`：省略时同步读真实 fd 0；传入字节/字符串时从注入字节读，每次
  `run()` 重置游标。`stdout`/`stderr`：Node `Writable`、函数或 `{ write }`
  字节 sink；省略时用 `process.stdout`/`process.stderr`。
- `run()` 只解析一次；`dispose()` 幂等，之后 `run()` 返回 `code='disposed'`。
- 返回值：`{ exitCode, stdoutBytes, stderrBytes, error?, truncated, cache }`；
  `cache` 是 `'off' | 'miss' | 'hit' | 'corrupt'`。
- 错误路径：guest `exit` → 正常退出码；trap → 132/134 + `X64TrapError`；
  wasm `RuntimeError` → stderr 打 `x64lang: wasm trap: ...` 并返回 134；其它
  宿主失败 → `X64HostError` + 1。绝不静默吞掉。

### 5.3 Worker 适配层与协议

```js
import {
    createWorkerRuntime, createNodeWorkerFactory, createBrowserWorkerFactory,
    workerUrl,
} from './js/api.mjs';
const runtime = await createWorkerRuntime({
    wasm, argv, env, stdin,
    workerFactory: await createNodeWorkerFactory(), // Node 默认工厂
    // 浏览器：workerFactory: createBrowserWorkerFactory(workerUrl)
});
const result = await runtime.run();
await runtime.dispose();
```

`js/worker-host.mjs` 在 worker 入口被导入时会自动安装到 `self`/
`parentPort`；也可以对任意假 scope 显式调用 `createWorkerHost(scope)`。
`wasm/host-worker.mjs` 只是它的兼容 shim。

消息协议（`types/worker.d.ts` 是权威类型）：

```text
主线程/页面 → worker:
  { type: 'run', id: 1, wasm, argv?, env?, stdin?, maxOutputBytes?,
    captureLimit? }
  { type: 'dispose', id: 1 }

worker → 主线程/页面:
  { type: 'stdout', id, data: Uint8Array }
  { type: 'stderr', id, data: Uint8Array }
  { type: 'exit', id, exitCode, error?, cache }
  { type: 'error', id, exitCode, error }
```

传输与拷贝规则：

| 数据 | 默认 | 说明 |
| --- | --- | --- |
| `stdout`/`stderr` chunk | transfer | `Uint8Array` 的 buffer 转移；发送方视图失效 |
| `wasm` 字节 | transfer | `ArrayBuffer` 直接转；view 先复制成独立 buffer |
| `wasm` `Module` | clone | 引擎支持结构化克隆 `WebAssembly.Module` |
| `stdin` | copy | 默认复制，避免调用方 buffer 被 detach |
| `stdin` + `transferStdin` | transfer | 显式选择；运行时仍先快照，调用方 buffer 不受影响 |
| `argv`/`env` | clone | 字符串，结构化克隆 |

- `id` 从 1 开始；一个 `createWorkerRuntime` 只发一个 `run`，所以今天恒为 1。
  `exit` 与 `error` 是**终止消息**，二者恰好出现一次：`exit.error` 用于 guest
  trap（`exitCode` 仍是 132/134），`error` 用于 worker 自身失败（实例化失败、
  选项非法、worker 崩溃）。
- 每个 `stdout`/`stderr` 消息对应一次宿主 write 调用（或 `writev` 的一个非空
  iovec），不做合并；同一 fd 内严格有序，跨 fd 不保证总序。终端消息之后
  到达的消息忽略。
- 工厂是**惰性**的：第一次 `run()` 才创建 worker。`run()` 每个 runtime 只能
  调用一次；`dispose()` 幂等，会发 `dispose` 并 `terminate()`，等 Promise
  结束。运行中 abort/timeout 直接 `terminate()` 并把结果解析成
  `X64HostError`（`code='aborted'`/`'timeout'`）。
- Worker 的 `'error'` 事件、以及终端消息之前收到的 `'exit'` 事件，都映射成
  `X64HostError`（`code='worker'`）；不允许 `run()` 永久 pending。Worker 里
  任何未捕获异常都在 `runOne` 的 `try/catch` 里转成 `error` 终止消息。
- **没有 `SharedArrayBuffer`、没有 `Atomics`、没有共享内存**；输出走消息，
  stdin 一次性注入，取消是 `terminate()`。因此不需要 COOP/COEP。每个 chunk
  多一次拷贝/转移，也无法在运行中协作中断——这是 M3 的刻意取舍。
- 浏览器侧硬约束：module worker 必须同源、MIME 是 `text/javascript`；
  `file://` 下 Chromium 拒绝 module worker，测试一律走 `http://127.0.0.1`；
  `WebAssembly.instantiateStreaming` 需要 `application/wasm`，失败回退
  `arrayBuffer()` + `instantiate`；不编译 LLVM IR，只消费构建好的 `.wasm`。
  Worker 不读文件/不 fetch：`{ path }`/`{ url }` 必须先在调用线程读成字节。

## 6. 诊断与退出码

### 6.1 stderr 稳定行（不得改变）

```text
x64lang: guest trap at 0x<16hex> reason <n> (<text>)
x64lang: bad guest address 0x<16hex> width <n>
x64lang: self-modifying code at 0x<16hex>: write to 0x<16hex> width <n>
```

- `__x64_bad_addr(addr, width)`：地址固定 16 位小写十六进制（`0x` + 16 位），
  再带访问宽度；写 fd 2 后以 134 退出。
- `__x64_trap(where, reason)`：reason 1 = 走出已提升函数末尾，2 = 除零/商溢出，
  3 = 未定义指令，4 = 未知控制流目标，5 = 特权指令；消息里同时有数字和文字，
  退出码 132。M1 只发 1/2/3；M2 的 `@__x64_call` dispatcher 会发 reason 4（没有
  解释器回退，未知间接目标一律 trap）；M5 起 `hlt` 发 reason 5——ring 3 的
  `hlt` 是 `#GP`（Linux 投递 SIGSEGV），所以不复用 reason 3 的 `#UD`，也不是
  `nop`。
- `__x64_smc(where, addr, width)`：客户机写已提升的可执行字节时打印
  `x64lang: self-modifying code at 0x<insn>: write to 0x<addr> width N` 后退出
  132。它**不会**重提升代码或打补丁；数据驱动的派发（改函数指针/GOT）
  仍然生效。上面第三条实际是一行，这里折行只为排版。
- 三条诊断都只写 fd 2；fd 2 也写不出去时仍然以对应状态退出。M3 **不**在
  stderr 追加字节/符号行：结构化字段只走 `x64_last_trap` 记录与 JS 对象，
  否则 M1/M2 的逐字节 `cmp` 腿会红。提升期错误（badop、TLS、畸形的
  `DT_RELR` 表、未定义符号等）由 CLI 打印 `x64lang: ...` 并退出 1，不写 `.ll`。

### 6.2 JS 错误面板

`X64TrapError.panel` 是固定格式的多行文本，`message` 是第一行：

```text
X64TrapError: undefined instruction at 0x0000000000401000 (reason 3)
  bytes  0f 0b
  symbol _start (module badop, offset 0x0)
  exit   132
```

badcall（reason 4）没有字节/符号时显示 `(unavailable)`/`(none)`；smc 多一行
`write  0x<16hex> width N`。地址固定 16 位小写十六进制，字节小写空格分隔
（最多 16 个）；有模块但无函数时显示 `<module>+0x<offset>`。字段：
`kind`、`where`、`reason`、`addr`、`value`、`bytes`、`symbol`、`module`、
`offset`、`exitCode`、`panel`。`X64HostError` 只用于“不是 guest 自己退出”的
失败，`code` 是 §5.2 列出的稳定字符串。

### 6.3 退出码、trap 状态与信号

| 来源 | `exitCode` | 说明 |
| --- | --- | --- |
| guest `exit`/`exit_group(n)` | `n & 0xff` | 运行时已做低 8 位 |
| `_start` 正常返回 | `rax & 0xff` | 与 M1/M2 一致 |
| `@__x64_trap` reason 1..5 | 132 | 128 + SIGILL(4) 的约定值 |
| `@__x64_smc` | 132 | 与 trap 同族 |
| `@__x64_bad_addr` | 134 | 128 + SIGABRT(6) 的约定值 |
| wasm `RuntimeError` | 134 | 引擎 trap，非 guest 语义 |
| 宿主/选项/worker 错误 | 1 | `X64HostError` |
| 进程接口超限 | 1 | 运行时诊断后退出（§2.3） |
| abort / timeout / maxOutputBytes | 1 | 宿主取消/预算，不是信号 |

**M3 没有 guest 信号**：没有 `rt_sigaction`、`kill`、`tgkill`，也没有“把
SIGINT 变成 guest 返回值”。Node 的 `SIGINT`/`SIGTERM` 按 Node 默认行为终止
宿主进程，不会转成 130/143 的 guest 退出码。trap 状态 132/134 是约定值，
不是真实信号。

### 6.4 `--notice` 与 `--help`

`x64lang --notice` 打印来源、MIT 许可证姿态、M3 限制与“no authorization
bypass”声明，然后退出 0；不需要输入文件，不提升任何东西，stderr 为空。
文案是 `docs/m3-design.md` §6.7 的精确文本，`<ID>` 从 `LICENSE` 读取（不
硬编码），并与 `NOTICE` 的 runtime 段同步。`--help` 列出 `--notice`、
`--cache-dir` 和 `--no-cache`；`--version` 打印 `x64lang 0.4.0-m3`。

## 7. 构建

```sh
./build.sh                                             # 只构建 build/x64lang
scripts/build-wasm.sh <input.elf> <output.wasm>        # 提升 + wasm32 链接
scripts/build-wasm.sh <input.elf> <output.wasm> --lib <dep.so>   # M2 程序模型
scripts/build-wasm.sh --native <input.elf> <output>    # 同一 IR + runtime 的 native 参考
scripts/build-wasm.sh <input.ll> <output.wasm>         # 已经是 IR，跳过提升（测试用）
scripts/build-wasm.sh --module <dso.so> <output.wasm>  # 运行时可装载模块（§2.6）
scripts/build-wasm.sh --rtld <program> <output.wasm>   # 整程序，导入 memory/table（§2.6）
```

实际命令（wasm32）：

```sh
build/x64lang <input.elf> -o <output.wasm>.tmp.ll [--lib <dep.so>]...
clang --target=wasm32 -O2 -Wno-override-module -nostdlib \
      -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
      -Wl,--export=x64_runtime_abi -Wl,--export=x64_last_trap \
      -Wl,--export=x64_last_trap_module -Wl,--export=x64_last_trap_offset \
      -Wl,--export-if-defined=x64_program_abi \
      -Wl,--export-if-defined=x64_mod_names \
      -Wl,--allow-undefined <output.wasm>.tmp.ll wasm/x64_runtime.c \
      -o <output.wasm>
sha256sum <output.wasm> > <output.wasm>.sha256
```

- 脚本 **不重建编译器**：`build/x64lang` 不存在时直接报错并提示先跑
  `./build.sh`；
- `CLANG=` 可覆盖 clang；额外参数原样传给 clang；
- 处理 ELF 时临时 `.ll` 放在输出旁边，脚本退出（含信号）时删除；
- 输出旁写 `<output>.sha256`（`sha256sum` 格式），同时打印到 stdout；
- native 模式用 `clang -O2 -Wno-override-module -fno-builtin -nostdlib -static
  -Wl,-e,_start <ir> wasm/x64_runtime.c -o <output>`；
- `memcpy`/`memset` 的 size 类型用 `unsigned long`（native 为 64 位，等价于
  `unsigned long long`；wasm32 的 size_t 是 32 位，LLVM 把 i64 memcpy 内在函数
  降成 libcall 时按 32 位传长度，写死 64 位反而会签名不匹配）。
- `__multi3`：客户机的 `mulq` 在 IR 里是 LLVM `i128` 乘法，wasm32 没有 128 位
  乘法，clang 会把它降成 compiler-rt 的 `__multi3`。链接是 `-nostdlib`，而本机
  clang 只带 x86-64/i386 的 `libclang_rt.builtins`，没有
  `libclang_rt.builtins-wasm32.a` 可供 `-rtlib=compiler-rt` 使用；若放任不管，
  `-Wl,--allow-undefined` 会把它变成 `env` import，实例化直接失败：
  `Import #0 "env" "__multi3": function import requires a callable`。因此
  runtime 自带 compiler-rt `lib/builtins/multi3.c` 的真实算法
  （`wasm/x64_runtime.c`：纯 64 位无符号运算，不伪造、不截断，`__int128` 只出现
  在函数签名里）。这是提升模型唯一会请求的 128 位 libcall：guest 的 128 位除法
  由 `src/x64/lower/m1.c6` 的 i64 循环降级（不发 `udiv i128`），shld/shrd 也由
  i64 移位拼成；`tests/run.sh` 的 i128 夹具在 wasm `-O0` 下验证乘法结果并断言
  import 只有十个宿主服务。

**兼容性**：本 runtime 对应 M1/M2/M3 的两参数地址模型（`x64_addr(i64,i64)`、
`x64_check_range`、8 个布局常量）；M2 追加模块元数据/导出表（weak 声明）、
`__x64_dlopen`/`__x64_dlsym`/`__x64_dlclose`/`__x64_dlerror` 与 `__x64_smc`；
M3 追加 ABI 3 探针、`x64_init_stack`、144 字节 trap 记录与诊断表，宿主 import
从六个变成十个。真实夹具（`hello`/`sumloop`/`aluops`/`multi`/`badaddr`/
`reachable`，以及 M2 的 `main_add`/`indirect`/`dlopen`/`smc_ok`/`smc_trap`/
`badcall`）都由 `tests/run.sh` 经 `scripts/build-wasm.sh` + 本 runtime 在 Node
里运行，不再使用任何记录式假 runtime；`tests/wasm_runtime.sh`、
`tests/m2_runtime.sh`、`tests/m3_*.sh` 各自自带实现对应 ABI 的 mock 模块或
clang 夹具，用于不依赖提升器地自测 runtime 和宿主。M0 的旧版
`x64_addr(i64)`、`__x64_bad_addr(i64)` 接口已不兼容，旧 shim 也已从仓库删除。

## 8. 可复现性

- 不把时间戳、随机数、绝对输出路径写进产物；同一工具链、同一输入（`.ll` 或
  ELF 内容相同、命令行路径相同）两次构建的 `.wasm` **字节相同**；
- `tests/wasm_runtime.sh` 每次构建两次并断言两个 sha256 相同、`cmp` 相同；
  `tests/run.sh` 对 `hello` 和 `multi` 也做同样的双构建字节比较；
- 跨 clang/wasm-ld 版本不承诺字节相同：只承诺同环境可复现。工具链升级后
  下表的参考值需要重新生成（脚本会打印）；
- 仓库不提交 `.wasm`；只提交脚本、测试和本文的参考 sha256。

## 9. 参考 sha256（信息性）

环境：

| 工具 | 版本 |
| --- | --- |
| clang | Deepin clang version 19.1.4（LLVM 19.1.4） |
| wasm-ld | Deepin LLD 19.1.4 |
| node | v24.13.1 |

`tests/wasm_runtime.sh` 用 `scripts/build-wasm.sh` 从 mock IR 构建的
`build/wasm-runtime/mock.wasm`：

```text
sha256  1ae4bbe75cce9780d66cd7dad42c92f1cef41b7f20491b7369656c6d1e4cc494
```

> 说明：mock 模块由测试脚本内嵌的源码即时生成，上面只是记录本次环境的参考值，
> **不是**构建契约的一部分。工具链或 mock 改动后该值会变；真正的验收是测试里
> 的“同输入两次构建 sha256 相同”。产物本身不入库。

## 10. 测试

M1/M2 的 wasm 相关测试与 M3 的窄测全部是真实执行、离线可跑：

```sh
flock /tmp/x64lang-verify.lock ./tests/run.sh           # 末行 PASS: x64lang M3
flock /tmp/x64lang-verify.lock ./tests/insns.sh         # PASS: insns differential
flock /tmp/x64lang-verify.lock ./tests/wasm_runtime.sh  # PASS: wasm runtime M1
flock /tmp/x64lang-verify.lock ./tests/m2_runtime.sh    # PASS: m2 runtime
node tests/host_worker_smoke.mjs                        # PASS: host worker smoke
for t in m3_hash m3_args m3_panel m3_api m3_stream m3_worker \
         m3_chromium m3_cache m3_wasm_cache m3_notice m3_docs; do
    flock /tmp/x64lang-verify.lock "tests/$t.sh" || exit 1
done
```

- `tests/run.sh`：从 `tests/fixtures/*.c` 用 c6c 编出静态 ELF，`build/x64lang`
  提升，`scripts/build-wasm.sh` 链接真实 `wasm/x64_runtime.c`，再由
  `node tests/run_host.mjs` 跑 wasm32；同一夹具的 native 参考由
  `scripts/build-wasm.sh --native` 链接生成。M1 腿覆盖 `hello`/`sumloop`/
  `aluops`/`multi` 的 stdout 与退出码（0/55/45/26）、`badaddr` 的 134 与
  `x64lang: bad guest address 0x0000000000001000 width 8`、`reachable` 的不可达
  SSE 不进 IR。M2 腿覆盖 `main_add`、`indirect`、`smc_ok`、`dlopen`、`badcall`、
  `smc_trap`，缺 `DT_NEEDED`、未定义 `GLOB_DAT`、TLS、重复 SONAME 的负向腿，
  以及 `DT_RELR` 解码与畸形表的负向腿。M3 的 L20–L36 已由 M3-A 接入，末行是 `PASS: x64lang M3`。
- `tests/insns.sh`：`insns.c` 的 59 条记录在 native 与提升后逐字节比较
  stdout/退出码；`divzero`/`divzero32`/`idivovf`/`idivovf32` 对齐 #DE 路径，
  `ud2`/`int3` 对齐未定义指令路径（native 退出状态 136/132/133，提升后 132）。
- `tests/wasm_runtime.sh`：覆盖 write / read（注入 stdin 回显）/ writev（含零长度
  项）/ close（含二次 close 的 `-EBADF`）/ brk / mmap+munmap / clock_gettime /
  getpid / exit / exit_group / `exit(300)` 的低 8 位；`__x64_bad_addr` 与 trap
  reason 1..5；六个 M1 import 名字与类型、双构建 sha256、Node `Writable` 与
  字节 sink 两种宿主；native 与 wasm32 的 stdout/stderr 逐字节一致。
- `tests/m2_runtime.sh`：用带 M2 模块元数据的 mock 模块覆盖 `dlopen`（SONAME/
  basename、重复句柄、`dlopen(NULL)`）、引用计数与 0→1 构造器、未知库/非法
  flags/非法句柄/`RTLD_NEXT` 的精确 `dlerror` 文本、`dlsym` 的句柄与全局作用域
  可见性、`dlclose` 的 NODELETE 语义、SMC 精确诊断与退出 132。
- `tests/host_worker_smoke.mjs`：旧 Worker 消息协议的 stdout/stderr/exit、注入
  stdin、`_start` 正常返回的退出码，以及 wasm trap → 134 + 诊断。
- M3 窄测：`m3_args.sh` 覆盖 native/process/legacy/bounds；`m3_panel.sh` 覆盖
  badop/badcall/smc 与诊断表；`m3_api.sh` 覆盖 ESM/选项/三个输入形态/错误类；
  `m3_stream.sh` 覆盖捕获、异步 sink、预算与取消；`m3_worker.sh` 覆盖 Node
  Worker 协议与硬终止；`m3_chromium.sh` 覆盖静态服务器与 Chromium/Node 一致性
  （Chromium 缺失时 skip，存在但 CDP 失败是 FAIL）；`m3_cache.sh` 覆盖 lift
  缓存的 miss/hit/corrupt/off/warn；`m3_wasm_cache.sh` 覆盖 Node wasm 缓存与
  §7.8 预算；`m3_notice.sh` 覆盖 `--notice`/`--help`/版本；`m3_docs.sh` 覆盖
  文档链接、版本号、十个 import、ABI 3、Worker 名称与禁止的过时说法。
- C6 模块测试按模块逐个 `c6c -test` 执行（`src/x64/` 的 9 个模块加
  `src/hash.c6`），`tests/run.sh` 汇总并核对 PASS 行数，保证没有漏跑
  （c6c 的 512 项注册表会把超出的测试块静默丢掉，所以不能把全部模块塞进
  一个进程）。

## 11. M1/M2/M3 已知限制

- guest 能拿到 argv/env（M3）和 Linux 初始栈；auxv 有
  `AT_PHDR`/`AT_PHENT`/`AT_PHNUM`/`AT_PAGESZ`/`AT_BASE`/`AT_ENTRY`/
  `AT_CLKTCK`/`AT_SECURE`/`AT_RANDOM`/`AT_EXECFN`/`AT_NULL`；
  `AT_RANDOM` 指向 rt 窗口里的 16 个确定性字节（不是密码学随机数）；
  没有 `execve`/`getauxval`/`/proc/self/cmdline`。
- 只有 fd 0/1/2；没有 open/stat/socket 等文件与网络系统调用，未实现编号返回
  `-ENOSYS`。
- 没有线程、信号、`fork`/`exec`，也没有 TLS（提升期硬错误）；`DT_RELR` 的
  packed bitmap 会解码成 `R_X86_64_RELATIVE` 行，畸形的表才是硬错误；
  `R_X86_64_IRELATIVE` 槽在入口前由客户机 resolver 填好，不依赖宿主。Node 的 SIGINT/SIGTERM 不会变成 guest 退出码。
- **自修改代码只诊断，不重提升**：客户机 store 走 `@x64_store_addr`，写
  已提升的可执行字节时调 `@__x64_smc` 并退出 132；没有 JIT、checkpoint/resume
  或解释器回退。未知间接目标是 reason 4 + 132。
- **`dlopen` 是闭集**：只能打开 `DT_NEEDED`/`--lib` 给出的库，任意新 `.so`
  不支持；绑定是立即绑定，没有惰性绑定/PLT 提升；`dlclose` 不卸载、不跑 fini、
  不重置数据（NODELETE）。
- 输出是**一个 LLVM 模块**，不是每个 DSO 一个 `.ll`；wasm32 无通用 64 位地址
  空间，窗口总量约 276 MiB（16 × 16 MiB 模块 + stack/heap/mmap/rt）。
- Node 侧 stdin 用同步 `readSync`，输出不处理背压（写入即视为接受）；
  `maxOutputBytes` 是唯一硬闸。Worker 侧 stdin 必须预注入，不能在运行中追加。
- mmap 窗口是 16 MiB 的固定地址段：`munmap` 归还的段会回到空闲表、后续 `mmap`
  复用（与 Linux 一致，见 §4）；`mprotect` 通过软件页权限表执行读/写保护
  （`PROT_EXEC` 不执行），见 §4a。
- 时区/单调时钟精度取决于宿主（`Date.now` 毫秒、`performance.now` 微秒级）。
- **浏览器 Cache API 未实现**：Node 的 `cacheDir` 是显式、Node-only 的 wasm
  产物缓存；浏览器只有进程内 `Map`，字节/`Module` 输入永远 `cache='off'`。
  也不缓存编译后的 `WebAssembly.Module`（Node/V8 与浏览器都没有稳定的持久化
  编译缓存 API）。
- **Node-worker 冷启动预算未断言**：`tests/budget.mjs` 对四个 `.wasm` 体积与
  主线程冷启动做硬闸；Node Worker 的 500 ms 只是文档预算，尚无测试腿。
- `AbortSignal`/`timeoutMs` 在主线程是**协作式**的，只在 host import 边界
  检查；只有 Worker 会被硬终止。没有 POSIX 信号语义。
- native 参考可在 x86-64、aarch64 与 riscv64 上构建：`--target` 交给 clang +
  `ld.lld`，M4 门禁用 qemu-user 运行并与 x86-64 逐字节比对。只覆盖小端
  Linux；大端后端、未对齐原子与其它宿主未验证。
