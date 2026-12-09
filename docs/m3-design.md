# M3 设计 — 浏览器 / Node 产品化

> 状态：设计定稿，实施前冻结接口。本文是 M3 的工程契约。
> 先定形状与验收，再拆任务。上位文档：`docs/roadmap.md`（M3 范围与验收）、
> `docs/m2-design.md`（M2 契约）、`docs/wasm.md`（运行时与宿主）、
> `docs/coding-style.md`（强制规范）。执行清单进 `TODO.md` 的 M3 段；
> 本文只覆盖 M3，M4 的 ARM64/RISC-V、真实 libc、TLS/线程/信号、解释器
> 都不在范围内。

阅读顺序（给实施者）：§0 定边界 → §1 定 ABI → §2 定进程接口 →
§3/§4 定包与 Worker → §5/§6 定 I/O 与诊断 → §7 定缓存与预算 →
§10 直接按任务卡开工；§8/§11 是验收与兼容。

## 0. 范围、验收与一句话架构

### 0.1 一句话架构

**一个 wasm 模块 + 十个宿主 import + 一个零依赖 ESM 包。**
同一份 DOM-free 核心同时驱动 Node 主线程、Node `worker_threads` 和浏览器
`Worker`；`argv`/`env` 通过客户机初始栈进入 guest；trap 通过结构化记录回到
JS；缓存只认 ELF build-id + 提升选项 + 工具版本。**M3 没有运行时提升、
没有解释器、没有新的指令语义。**

这条一句话有三个必须写清楚的推论：

1. **产品表面在 JS，不在 wasm 里。** wasm 模块仍然只导出 `_start` 和
   memory；M3 追加三个诊断/ABI 导出（§1.2），但不把 Node 的 API 塞进
   客户机 ABI。
2. **Node 与浏览器走同一份核心。** `js/core.mjs` 不 import 任何
   `node:*`、不碰 `process`/`Buffer`/DOM；Node 适配层只在需要默认 stdin、
   默认 worker 工厂、`cacheDir` 时才惰性加载 `node:fs` 等模块。
3. **流式与 Worker 都不改变 guest 语义。** fd 1/2 的字节、退出码、
   trap 状态与 M2 完全一致；Worker 只是换了一个宿主线程，不引入共享内存。

### 0.2 与 M1/M2 的关系

- M1 的四窗口、`@x64_addr`、扁平 `call`/`ret`、trap 家族与
  `PASS: x64lang M1` 全部保留。
- M2 的多模块、重定位、GOT、闭集 `dlopen`、SMC trap 与
  `PASS: x64lang M2` 全部保留；M3 不修改任何 M2 的语义决定。
- M3 只做三件与 guest 有关的新事：
  - `@_start` 里把硬编码的 `rsp` 换成 `call i64 @x64_init_stack()`；
  - 运行时写一份**结构化 trap 记录**，供 JS 错误面板读取；
  - 提升器发射 ABI 版本函数与诊断函数表。
- 其余全是宿主/打包/测试层：npm 包、Worker 协议、流式 sink、
  `--notice`、build-id 缓存、预算与离线测试。
- **M1/M2 的夹具输出不变**：新增的 `x64_init_stack` 在“未请求进程接口”
  时返回 M2 的常量 `x64_stack_base + x64_stack_size`，不写任何字节
  （§2.8 的降级规则）。

### 0.3 验收（roadmap 的 M3 条目，逐条对应）

| roadmap 验收 | M3 的落地方式 | 测试腿 |
| --- | --- | --- |
| npm 包与 ESM API | `package.json` + `js/api.mjs` | §8 L20 |
| `run({ argv, env, stdin })` | 选项在 `createRuntime`，`run()` 无参 | §8 L21 |
| Worker 不阻塞主线程 | `createWorkerRuntime` + 统一协议 | §8 L24 |
| fd 1/2 流式转发、stdin 注入 | 同步 sink + 注入字节 + EOF | §5、L23 |
| 退出码与信号语义 | 低 8 位；无 guest 信号 | §5.5、L26 |
| 错误面板：地址 + 字节 + 符号 | `x64_last_trap` 记录 + 诊断表 | §6、L26 |
| 许可证/来源姿态、`--notice` | 静态文案 + 退出 0 | §6.7、L27 |
| 不做授权绕过 | 文案与范围双重声明 | §6.8 |
| 体积/冷启动预算 | 具体数字 + 离线测量 | §7.8、L29 |
| 按 ELF build-id 的增量缓存 | `--cache-dir` + 两级缓存 | §7、L28 |
| 离线回归，CI 之外可跑 | `tests/run.sh` 单一门禁 | §8 |
| Node LTS + Chromium Worker 同一夹具 | 同一核心 + 本地 HTTP | L24/L25 |
| 末行 `PASS: x64lang M3` | §8.6 | L1–L36 |

### 0.4 明确不做（写进 `docs/semantics.md` 的覆盖表）

- 任意新 `.so` 的运行时 `dlopen`；卸载后重新加载；运行时重提升；
  JIT；解释执行回退；checkpoint/resume 协议（M2 §9.6 只是草案）。
- TLS（`%fs`、`R_X86_64_TLS*`、`TLSDESC`）、线程、信号、`fork`/`exec`、
  `clone`、`/proc`、`io_uring`、socket、文件打开/`stat`。
- 真实 libc userland；M3 的“程序”仍是自包含二进制 + `--lib` 闭集。
- `STT_GNU_IFUNC` 符号查找、版本化符号选择、`DT_REL`、`DT_TEXTREL`；
  这些仍是硬错误。（`DT_SYMBOLIC`/`DF_SYMBOLIC` 自 M2 的 S6j 起改为建模：
  链接期自优先由 `x64.link` 实现，运行期调用者相关的那一半在 IR 链按名字拒绝。
  `DT_RELR` 的 packed bitmap 自 M2 起解码成
  `R_X86_64_RELATIVE` 行，畸形的表仍是硬错误；`R_X86_64_IRELATIVE` 槽也已支持，
  入口前运行客户机 resolver 填槽，见 `docs/semantics.md` §12.7。）
- 完整内核保真：`mmap` 仅匿名私有，`munmap` 仅整段，地址不复用；
  `brk` 只在 4 MiB 堆内；没有 `MAP_FIXED`/文件映射。
- 授权绕过、DRM/许可证检查规避、反调试规避、解密；`--notice` 明确
  拒绝这类用途（§6.8）。
- 浏览器端编译：浏览器不包含提升器/LLVM，只消费已经构建好的 `.wasm`。
- 任意 wasm 文件的通用运行时：M3 的 `.wasm` 必须由
  `scripts/build-wasm.sh` 用匹配版本的 runtime 构建。

### 0.5 与 `docs/design.md` / `docs/wasm.md` 的差异（M3-7 负责同步）

| 旧文档的说法 | M3 的做法 | 理由 |
| --- | --- | --- |
| `run({ argv, env, stdin })` | 选项进 `createRuntime` | Worker 需先拿参数 |
| 六个 import | 十个 import | 初始栈要宿主字符串 |
| Worker 协议四种消息 | 增加 `id`/`error`/`dispose` | 取消与多实例隔离 |
| guest 没有 argv/env | M3 建立 Linux 形状的初始栈 | roadmap 的 M3 条目 |
| 没有错误面板 | 结构化 trap 记录 + JS 面板 | 用户要能定位到指令 |
| 体积/冷启动没有预算 | §7.8 的具体数字 | “能交付”的硬指标 |

`docs/wasm.md` §2 的窗口表、§3 的 syscall 表、§5 的六个 import 在 M3
仍然有效，只是追加四项；M3-7 必须逐条改口径，不能只加一句“见 M3”。

### 0.6 “产品化”在这里的定义

M3 的 “productized” 只指下面六条，多一条都不承诺：

1. **可安装**：`npm pack` 产出一个零依赖 tarball，解包即可
   `import 'x64lang/api'`，不需要构建工具、不需要网络。
2. **可运行**：同一夹具在 Node 主线程、Node Worker、Chromium Worker
   得到相同的 stdout 字节与退出码。
3. **可观察**：fd 1/2 流式可接 sink；stdin 可注入；退出码/trap 状态
   有文档；结果对象同时给出捕获字节。
4. **可诊断**：运行时 trap 带客户机地址、原始指令字节（≤16）、
   函数名；提升期错误带地址、字节、符号；`--notice` 说明来源与限制。
5. **有边界**：argv/env、输出、捕获、栈、模块、函数、重定位都有上限，
   越界一律 fail closed，不静默截断。
6. **可离线验收**：`./tests/run.sh` 不访问网络，末行
   `PASS: x64lang M3`；浏览器腿只连 `127.0.0.1`。

“产品化”不指 SaaS、账号、计量、SLA、云端编译或安全沙箱。M3 的
wasm 运行时**不是**安全边界：它假设输入二进制已经被授权，且客户机
代码本身不可信时由 wasm 引擎提供隔离。

## 1. 运行时 ABI 3

### 1.1 三件新东西

M3 的运行时 ABI 版本号是 **3**（M1 逻辑上 1，M2 逻辑上 2；前两代
没有版本符号）。ABI 3 只增加三件东西：

1. `@x64_init_stack()`：由提升后的 `@_start` 调用，返回初始 `rsp`；
   运行时负责按 Linux 形状写客户机栈（§2）。
2. `@x64_program_abi()` 与 `x64_runtime_abi()`：一对版本探针，
   宿主在 `_start` 之前比较（§1.3）。
3. `x64_last_trap()`：返回一份 144 字节、只读约定的 trap 记录
   （宿主指针，不是客户机地址），加上提升器发射的诊断函数表（§6）。

除此之外，运行时符号、`%x64.state` 布局、窗口表、syscall 编号、
`@x64_addr` 签名、trap 状态码都不变。

### 1.2 精确签名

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
```

`X64_ENTRY_API` 就是现有运行时里的宏：wasm32 为空，native 为
`__attribute__((force_align_arg_pointer))`。三个函数都用
`unsigned long long`/`long long`，不用 `long`（wasm32 的 `long` 是
32 位，`docs/wasm.md` §9 已记录这个坑）。

`@x64_init_stack` **不导出给 JS**，也不属于 guest ABI；它只被
`@_start` 调用。客户机代码若自己声明并调用它，行为未定义。

### 1.3 版本检测

宿主在实例化后、调用 `_start` 前执行：

```js
const programAbi = typeof exports.x64_program_abi === 'function'
    ? Number(exports.x64_program_abi()) : 2;
const runtimeAbi = typeof exports.x64_runtime_abi === 'function'
    ? Number(exports.x64_runtime_abi()) : 2;
```

判定表：

| program | runtime | 结果 |
| --- | --- | --- |
| 2（无探针） | 2（无探针） | M2 旧产物，允许运行；错误面板降级 |
| 2 | 3 | 允许；新运行时向后兼容旧 IR |
| 3 | 3 | M3 正常路径 |
| 3 | 2 | `X64HostError`，`code='abi'`，要求重建 |
| 其它 | 任意 | `X64HostError`，`code='abi'` |

为什么“runtime 新、program 旧”允许：ABI 3 的运行时对旧 IR 是严格
超集；`x64_init_stack` 不会被旧 IR 调用，诊断表缺失时记录退化为空。
反过来“program 新、runtime 旧”不行：新 IR 会 `declare` 一个旧运行时
没有的函数；在 `--allow-undefined` 下它会变成 `env` import，实例化
直接失败，用户只会看到 `LinkError`。所以宿主先看探针，再给一条
能读懂的错误：

```text
x64lang: this wasm was built for runtime ABI 3, but the host provides 2;
rebuild it with scripts/build-wasm.sh from the same tree as the package
```

宿主 ABI（import 数量）不单独设版本号：ABI 3 的 wasm 固定有十个
import；旧宿主只有六个，`WebAssembly.instantiate` 会抛 `LinkError`，
M3 的 `createRuntime` 捕获后报告 `code='host'` 并提示“需要 M3 宿主”。

### 1.4 兼容矩阵

| 输入 | 运行时 | 宿主 | 结果 |
| --- | --- | --- | --- |
| M1/M2 `.ll` | M2 runtime | M2 host | 原样通过（历史） |
| M1/M2 `.ll` | M3 runtime | M3 host | 通过；`_start` 仍用常量 rsp |
| M1/M2 `.ll` | M3 runtime | M2 host | 通过（旧 IR 只有六个 import） |
| M3 `.ll` | M2 runtime | 任意 | 链接/实例化失败；报告 ABI 不匹配 |
| M3 `.ll` | M3 runtime | M2 host | 实例化失败（缺四个 import） |
| M3 `.wasm` | 不适用 | M3 host | 通过；诊断与进程接口可用 |

**M3 不承诺**“旧 runtime 跑新 IR”。构建脚本始终使用仓库内的
`wasm/x64_runtime.c`；第三方要跑 M3 产物必须使用同版本的包。

## 2. 客户机进程接口：argv / env / 初始栈

### 2.1 为什么用 `x64_init_stack()`

M1/M2 的 `@_start` 直接写常量：

```llvm
%sp = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
store i64 140737480032256, ptr %sp   ; 栈顶 = stack_base + stack_size
```

M3 必须在 `_start` 里、构造器之前，把 `argc/argv/envp/auxv` 放进
客户机栈。三条路：

1. **提升器自己算**：需要知道 argv/env，而提升器是离线工具，不该
   知道运行期参数；排除。
2. **宿主直接写栈**：宿主需要客户机地址翻译和窗口知识，破坏
   “宿主只拿宿主指针”的现有约定；排除。
3. **运行时函数 + 四个宿主 import**：运行时知道窗口，宿主提供字符串
   长度与字节，方向永远是“运行时给宿主一个宿主指针，
   宿主只写内存”；**选它**。

`@_start` 只多一行调用，wasm 与 native 完全同形。M1/M2 的
“降低到常量”路径保留在运行时里，作为未请求进程接口时的降级。

### 2.2 `@_start` 的最终形状

```llvm
define i64 @_start() #0 {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  call void @x64_load_image()
  call void @x64_apply_relocs()
  %sp0 = call i64 @x64_init_stack()
  %sp  = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4
  store i64 %sp0, ptr %sp
  %fl  = getelementptr %x64.state, ptr %st, i32 0, i32 2
  store i64 514, ptr %fl
  call void @x64_init_program()
  call void @x64_0000000000401000__start(ptr %st)
  %rax = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %rv  = load i64, ptr %rax
  call void @x64_fini_program()
  ret i64 %rv
}
```

顺序不能变：`load_image` → `apply_relocs` → `init_stack` → `rflags` →
`init_program` → 入口。构造器可能读 argv/env，所以 `init_stack` 必须
在 `init_program` 之前；`rflags` 也必须在构造器之前写好（M2 §7.3）。

`%x64.state` 的寄存器顺序是 SysV 解码序：
`rax, rcx, rdx, rbx, rsp, rbp, rsi, rdi, r8..r15`，字段 1 是 `rip`，
字段 2 是 `rflags`。`rsp` 的下标固定是 4。

`@_start` 在调用 `@x64_init_program()` 前把 `@x64_init_stack()` 返回的
rsp 同时写进模块全局 `@x64_boot_rsp`，返回后清零；`@x64_init_module`
用它给构造器建立栈帧。构造器的 `call` push 因此落在初始栈块**下方**，
不会覆盖 `argv[0]` 和 auxv；`dlopen` 期间的构造器看到 0，仍沿用原来的
栈顶常量。这是 M3 契约的一部分：初始栈在 `_start` 交给 libc 前必须逐字节
保持 `x64_init_stack()` 写出的内容。

### 2.3 Linux 初始栈布局

`x64_init_stack()` 返回的 `rsp` 指向 `argc`；从低地址到高地址：

```text
rsp + 0x00   u64 argc
rsp + 0x08   u64 argv[0]
...
             u64 argv[argc-1]
             u64 0                  ; argv NULL
             u64 envp[0]
...
             u64 envp[envc-1]
             u64 0                  ; envp NULL
             u64 AT_PHDR (3),    u64 image_base + e_phoff
             u64 AT_PHENT (4),   u64 e_phentsize
             u64 AT_PHNUM (5),   u64 e_phnum
             u64 AT_PAGESZ (6),  u64 4096
             u64 AT_BASE (7),    u64 0   ; static ET_EXEC，无解释器
             u64 AT_ENTRY (9),   u64 e_entry
             u64 AT_CLKTCK (17), u64 100
             u64 AT_SECURE (23), u64 0
             u64 AT_RANDOM (25), u64 0x06002100 ; rt 窗口里 16 个可读字节
             u64 AT_EXECFN (31), u64 argv[0]     ; argv[0] 自身
             u64 AT_NULL (0),    u64 0
             (padding 0..15 字节)
             "argv[argc-1]\0" ... "argv[0]\0"
             "env[envc-1]\0"  ... "env[0]\0"
高地址 -> 栈顶 = x64_stack_base + x64_stack_size
```

精确算法（实现时照抄）：

```text
top  = x64_stack_base + x64_stack_size
p    = top
for i = argc-1 down to 0:
    n = host_arg_len(i)
    p = p - (n + 1)
    copy host_arg(i) to p, then NUL
    arg_addr[i] = p
for i = envc-1 down to 0:
    n = host_env_len(i)
    p = p - (n + 1)
    copy host_env(i) to p, then NUL
    env_addr[i] = p
words = 1 + argc + 1 + envc + 1 + 22
rsp   = align_down(p - words*8, 16)
write argc at rsp
write argv[i] at rsp + 8 + 8*i
write 0 at rsp + 8 + 8*argc
write envp[i] at rsp + 16 + 8*argc + 8*i
write 0 at ... after envp
write the ten auxv value pairs and AT_NULL
assert rsp >= x64_stack_base + 4096
return rsp
```

要点：

- 字符串从高地址往低地址放；`argv[argc-1]` 最高，`argv[0]` 其次，
  然后 `env[envc-1]` 到 `env[0]`。客户机**不应**依赖字符串之间的
  相对顺序，只应依赖指针数组。
- 指针块整体在字符串下方；`rsp` 向下对齐到 16，允许在指针块末尾
  与字符串之间留下 0..15 字节的空洞（内容为 0）。
- 十个 auxv 值对 + `AT_NULL` = 22 个字。`AT_NULL` 是终止符，必须存在，
  永远排在最后。
- `AT_PHDR`/`AT_PHENT`/`AT_PHNUM`/`AT_ENTRY` 不是硬编码：提升器把主镜像的
  `e_phoff`/`e_phentsize`/`e_phnum`/`e_entry` 作为元数据全局变量发出，运行时
  用 `image_base + e_phoff` 得到 `AT_PHDR`。`AT_BASE` 在本模型固定为 0
  （静态 ET_EXEC、无解释器），`AT_EXECFN` 就是 `argv[0]` 的客户机指针。
- `AT_RANDOM`（x86-64 编号 25）的 16 个字节**不在**初始栈里，而在
  rt 窗口的 `RT_BASE + 0x2100`（`0x06002100`，紧跟 256 字节的
  `dlerror` 缓冲）：这样 argv/env/auxv 指针块保持逐字节布局，字节本身
  在进程整个生命周期内可读，也不会和字符串或栈数据重叠。这个用户态模型
  没有熵源，16 个字节是**已文档化的确定值**（重复两遍的
  `0x9e3779b97f4a7c15`），**不是密码学随机数**；glibc 的
  `__libc_start_main` 通过 `_dl_random` 读它来初始化 stack canary 和
  pointer guard，只需要非空、可读、稳定。
- `rsp` 一定 16 字节对齐；`top` 是 `0x7fffff810000`，本身对齐。

### 2.4 逐字节 worked example

取 `argv = ["prog", "alpha", "beta"]`，`env = {"FOO": "bar"}`，
`top = 0x7fffff810000`：

| 内容 | 长度 | 地址 |
| --- | --- | --- |
| `"beta\0"` | 5 | `0x7fffff80fffb` |
| `"alpha\0"` | 6 | `0x7fffff80fff5` |
| `"prog\0"` | 5 | `0x7fffff80fff0` |
| `"FOO=bar\0"` | 8 | `0x7fffff80ffe8` |

`p = 0x7fffff80ffe8`；`words = 1 + 3 + 1 + 1 + 1 + 22 = 29`；
`block = 232 = 0xE8`；`p - block = 0x7fffff80ff00`，已 16 对齐，
所以 `rsp = 0x7fffff80ff00`。栈内容：

```text
0x7fffff80ff00  3                       ; argc
0x7fffff80ff08  0x7fffff80fff0          ; argv[0] "prog"
0x7fffff80ff10  0x7fffff80fff5          ; argv[1] "alpha"
0x7fffff80ff18  0x7fffff80fffb          ; argv[2] "beta"
0x7fffff80ff20  0                       ; argv NULL
0x7fffff80ff28  0x7fffff80ffe8          ; envp[0] "FOO=bar"
0x7fffff80ff30  0                       ; envp NULL
0x7fffff80ff38  3, 0x400040              ; AT_PHDR (image_base + e_phoff)
0x7fffff80ff48  4, 56                    ; AT_PHENT (e_phentsize)
0x7fffff80ff58  5, 10                    ; AT_PHNUM (e_phnum)
0x7fffff80ff68  6, 4096                  ; AT_PAGESZ
0x7fffff80ff78  7, 0                     ; AT_BASE
0x7fffff80ff88  9, 0x401000              ; AT_ENTRY (e_entry)
0x7fffff80ff98  17, 100                  ; AT_CLKTCK
0x7fffff80ffa8  23, 0                    ; AT_SECURE
0x7fffff80ffb8  25, 0x06002100           ; AT_RANDOM（rt 窗口 16 字节）
0x7fffff80ffc8  31, 0x7fffff80fff0        ; AT_EXECFN (argv[0])
0x7fffff80ffd8  0, 0                     ; AT_NULL
0x7fffff80ffe8  "bar\0" 之前的 "FOO=bar\0" ; 字符串区开始
```

`rsp + 0xE8 = 0x7fffff80ffe8`，正好等于字符串区起点。若 `p - block`
不是 16 的倍数，`rsp` 会向下对齐，在指针块末尾与字符串之间留一个
0..15 字节的空洞（本例为 0）；客户机不读空洞。

### 2.5 四个宿主 import

wasm32 构建从 `env` 导入（native 在同一文件里实现同名函数）：

```c
/* -1 = legacy/no process interface; >= 0 = count */
int __x64_host_argc(void);
int __x64_host_envc(void);

/* cap == 0: size query, dst ignored, returns length excluding NUL.
 * cap > 0: copy at most cap bytes (including the NUL slot) to dst,
 *          return length excluding NUL; no NUL is written by the host.
 * return -1: index out of range / no process interface.
 * return -2: cap too small (runtime queried first; this is a host bug). */
int __x64_host_arg(int index, void *dst, int cap);
int __x64_host_env(int index, void *dst, int cap);
```

方向与边界：

- `dst` 是**宿主指针**，指向 wasm 线性内存。运行时先算好客户机栈里的
  目标地址，用 `x64_addr(guest_dst, cap)` 翻译，再把宿主指针交给
  宿主。宿主永远不接收客户机地址。
- 宿主必须用 `cap` 做二次边界检查；越界返回 `-2`，不写。
- `cap == 0` 是唯一的 size query；此时 `dst` 可以是 0。
- 宿主不写 NUL；运行时在 `dst[len]` 写 0。这样宿主不需要知道
  “长度含不含 NUL”，也不会写出缓冲区。
- 返回的字节是 UTF-8；运行时按字节拷贝，不重新编码。

为什么是四个 import 而不是一个“blob + 解析器”：

1. 每个调用都有界，单个字符串的上限在 import 层就能检查；
2. 运行时不需要在 C 里实现 JSON/长度前缀解析；
3. native 与 wasm 的接口完全同形，测试可以复用同一份 mock。

为什么不是“导出 setter”：setter 需要先让宿主拿到一块客户机内存的
宿主指针，再传字符串；这会把地址翻译和生命周期又推回宿主，和现有的
“宿主只拿宿主指针”约定相反。

### 2.6 上限、失败与编码

```c
enum ProcLimits {
    X64_ARGV_MAX       = 256,
    X64_ENVC_MAX       = 256,
    X64_ARG_ONE_MAX    = 8192,    /* bytes including NUL */
    X64_ARG_BYTES_MAX  = 49152,   /* all strings, including NULs */
    X64_PROC_BLOCK_MAX = 4296,    /* (1+256+1+256+1+22) * 8 */
};
```

- 字符串总字节数 ≤ 48 KiB；栈是 64 KiB，指针块最大 4296 字节，
  合计 53448 字节，余量 12088 字节。
- `rsp` 必须 ≥ `x64_stack_base + 4096`；不满足就 fail closed。
- `argc`/`envc` 超过 256、单串超过 8192、总字节超过 49152：运行时
  写一行诊断并 `exit(1)`，**绝不截断**：

  ```text
  x64lang: argv/env exceed the M3 stack budget
  x64lang: argc=257 envc=0 bytes=513 limit=49152
  ```

- 编码是 UTF-8。JS 层在编码前拒绝：
  - 非字符串（数组元素、env 值）；
  - 含 `\u0000` 的 argv 或 env key/value；
  - 未配对的 surrogate（`TextEncoder` 会替换成 U+FFFD，M3 选择拒绝）；
  - env key 为空、含 `=`、超过 255 字节；
  - `argv` 为空数组（进程模式要求至少 `argv[0]`）。
- env 的顺序是 `Object.keys(env)` 的插入序；M3 不排序，这样调用者
  可以复现。env 对象先复制成 null-prototype 对象，避免原型链。
- 运行时对从宿主拿到的字节再做一次 NUL 扫描；发现 NUL 视为 host
  bug，fail closed。
- 所有失败都发生在客户机入口之前：guest 看不到半个栈。

### 2.7 native fallback

native 参考构建（`scripts/build-wasm.sh --native`）在同一份
`wasm/x64_runtime.c` 里实现：

```c
int __x64_host_argc(void) { return 1; }
int __x64_host_envc(void) { return 0; }
int __x64_host_arg(int i, void *dst, int cap) {
    static const char name[] = "x64lang";
    return copy_literal(i, dst, cap, name, 7);
}
int __x64_host_env(int i, void *dst, int cap) {
    (void)i; (void)dst; (void)cap;
    return -1;
}
```

默认（无命令行参数）仍是 **argc=1、argv[0]="x64lang"、env 为空**。默认
x86-64 native 构建的入口是 `x64_native_entry`：它先捕获真实 Linux 初始栈，
再调用被提升的 `@_start`。无参数时输出与上表逐字节一致；有参数时
`argv[1..]` 来自宿主，`argv[0]` 仍固定为 `"x64lang"`，env 为空，因此
`--help` 能沿与参考相同的进程接口进入 `main`。native 总是进程模式，
所以它的 `rsp` 会比 M2 常量低（至少 `1+1+1+0+1+8=12` 个字 + 字符串）。
M2 的夹具没有读初始栈，因此 stdout/退出码不变；M3 的 L36 用
`args` 夹具显式钉住 native 与 wasm 进程模式的输出，并另有一条腿
钉住 legacy 模式仍返回常量。

### 2.8 降级规则（兼容的核心）

`__x64_host_argc()` 返回 **-1** 表示“这个宿主没有进程接口”，
`x64_init_stack()` 立刻返回：

```c
return (i64)(x64_stack_base + x64_stack_size);   /* M2 常量 */
```

不写任何字节，不碰 `@x64_stack`。因此：

- `createRuntime({ wasm })`（没有 `argv`、没有 `env`）→ argc=-1 →
  `rsp` 与 M2 完全一致，M1/M2 夹具逐字节不变。
- `createRuntime({ wasm, argv })` 或 `{ env }` → 进程模式，构建初始栈。
- `createRuntime({ wasm, argv: [], env: {} })` 是**显式进程模式**：
  API 会在 `argv` 是数组但为空时拒绝（§2.6），所以不会出现
  “进程模式但没有 argv[0]”的歧义。
- native 永远是进程模式（argc=1），因为它没有“未请求”的概念；
  这是宿主配置差异，不是 IR 差异。

“没有 argv/env”与“空 argv/env”的区分是 M3 兼容契约的关键：
**默认不改变任何既有输出；显式传参才进入新路径。**

### 2.9 `argv[0]` 的决定

- API 使用 `options.argv` **原样**作为 `argv[0]`，不替换、不合成。
- 默认值是 `"x64lang"`（与 native fallback 一致），只在
  “`argv` 未给、但 `env` 给了”时使用。
- **不从 wasm 文件名推导 argv[0]**：浏览器里没有文件名，`wasm` 可能
  是 `ArrayBuffer`/`Module`，推导会引入不可预测的路径。需要文件名的
  适配层显式传 `argv[0]`。
- Worker 协议同样原样传递；worker 不重写。
- CLI 不暴露进程接口（M3 的 CLI 仍只提升，不运行）；`--notice` 与
  `--version` 不涉及 argv。

### 2.10 与 syscall 的边界

初始栈只是内存；M3 **不新增** `execve`、`getauxval`、`/proc/self/cmdline`
之类的 syscall。客户机只能从 `rsp` 自己读。`read`/`write`/`brk`/`mmap`
等 11 个 syscall 的行为完全不变。env 也不会自动出现在某个 fd 里；
没有 `environ` 全局，除非客户机自己从 `envp` 构造。

## 3. npm 包表面

### 3.1 包名、版本、许可与发布姿态

| 字段 | 值 | 说明 |
| --- | --- | --- |
| `name` | `x64lang` | 本地占位；若 npm 上已被占用，发布前改名 |
| `version` | `0.4.0-m3` | 合法 semver prerelease |
| `type` | `module` | ESM only；不提供 CJS |
| `private` | `true` | 本仓库不发布；只做本地打包验证 |
| `license` | 与 `LICENSE` 一致 | 现状无顶层 LICENSE，M3-4 补齐 |
| `dependencies` | `{}` | 零运行时依赖 |
| `devDependencies` | `{}` | 测试只用 Node 内置模块与 shell |
| `engines.node` | `>=20.0.0` | `node:worker_threads`、`AbortSignal`、`fetch` |
| `sideEffects` | `["./js/worker-host.mjs"]` | 该入口在 Worker 里有安装副作用 |

**发布决定**：M3 不发布到 npm。`private: true` 是刻意的，防止
`npm publish` 误发；打包验证用 `npm pack`，解包后 import。等许可证、
包名、NOTICE 与发布流程都定稿后，再单独做一次“发布”决定；那不是
M3 的验收项。

### 3.2 `package.json`（逐字段）

```json
{
  "name": "x64lang",
  "version": "0.4.0-m3",
  "description": "x86-64 machine code as an LLVM source language (wasm32 runtime)",
  "type": "module",
  "private": true,
  "license": "MIT",
  "engines": { "node": ">=20.0.0" },
  "exports": {
    ".": {
      "types": "./types/index.d.ts",
      "default": "./js/api.mjs"
    },
    "./api": {
      "types": "./types/api.d.ts",
      "default": "./js/api.mjs"
    },
    "./worker": {
      "types": "./types/worker.d.ts",
      "default": "./js/worker-host.mjs"
    },
    "./core": {
      "types": "./types/core.d.ts",
      "default": "./js/core.mjs"
    },
    "./package.json": "./package.json"
  },
  "types": "./types/index.d.ts",
  "files": [
    "js/",
    "types/",
    "wasm/host-node.mjs",
    "wasm/host-worker.mjs",
    "wasm/x64_runtime.c",
    "LICENSE",
    "NOTICE",
    "README.md"
  ],
  "sideEffects": ["./js/worker-host.mjs"]
}
```

`files` 的取舍：只发运行期需要的东西。**不发** `src/`、`tests/`、
`docs/`、`scripts/`、`build/`。`wasm/x64_runtime.c` 发，是为了让
使用方在本地重建 wasm 时拿到匹配的运行时源码；它不参与 import。

### 3.3 文件布局

```text
package.json
LICENSE
NOTICE
README.md
js/api.mjs           public entry: createRuntime, createWorkerRuntime
js/core.mjs          DOM-free/Node-free core (validation, run loop, sinks)
js/errors.mjs        X64Exit, X64TrapError, X64HostError, formatters
js/node-api.mjs      lazy Node helpers: fs stdin, worker factory, cacheDir
js/worker-api.mjs    host-side worker runtime (isomorphic)
js/worker-host.mjs   worker-side entry (isomorphic)
js/cache.mjs         artifact cache helpers (isomorphic, lazy node:*)
types/index.d.ts
types/api.d.ts
types/worker.d.ts
types/core.d.ts
wasm/host-node.mjs   compatibility shim -> ../js/api.mjs
wasm/host-worker.mjs compatibility shim -> ../js/worker-host.mjs
wasm/x64_runtime.c
```

`wasm/host-node.mjs` 与 `wasm/host-worker.mjs` 必须保留，因为
`tests/run_host.mjs`、`tests/host_worker_smoke.mjs` 与 `tests/run.sh`
今天的 M1/M2 腿直接 import 它们。shim 只做 re-export，不改行为：

```js
// wasm/host-node.mjs (M3)
export { createRuntime, X64Exit, X64TrapError, X64HostError } from '../js/api.mjs';
```

### 3.4 `createRuntime` 签名

```ts
export async function createRuntime(
  options: CreateRuntimeOptions,
): Promise<Runtime>;

export interface CreateRuntimeOptions {
  wasm: WasmInput;
  argv?: string[];
  env?: Record<string, string>;
  stdin?: Uint8Array | ArrayBuffer | string | null;
  stdout?: ByteSink | null;
  stderr?: ByteSink | null;
  signal?: AbortSignal;
  cacheDir?: string;          // Node only; browser rejects
  captureLimit?: number;      // per stream, default 8 MiB
  maxOutputBytes?: number;    // stdout+stderr, default 64 MiB
}

export type WasmInput =
  | WebAssembly.Module
  | ArrayBuffer
  | ArrayBufferView
  | { bytes: ArrayBuffer | ArrayBufferView }
  | { path: string }         // Node only
  | { url: string | URL };   // fetch; browser and Node (http/https)

export interface Runtime {
  run(): Promise<RunResult>;
  dispose(): Promise<void>;
  readonly argv: readonly string[];
  readonly env: Readonly<Record<string, string>>;
}
```

`createRuntime` 保持 `async`（今天的实现就是 async，现有调用都
`await`）。`wasm` 缺失或类型不对时返回 rejected Promise，抛
`X64HostError`，不实例化任何东西。

`argv`/`env` 在 `createRuntime` 时做一次快照（浅冻结），之后
调用者修改原对象不影响运行；`runtime.argv`/`runtime.env` 暴露快照，
保持今天 `{ run, argv, env }` 的兼容形状。

### 3.5 `RunResult`

```ts
export interface RunResult {
  readonly exitCode: number;          // 0..255
  readonly stdoutBytes: Uint8Array;   // captured copy, <= captureLimit
  readonly stderrBytes: Uint8Array;
  readonly error?: X64TrapError | X64HostError;
  readonly truncated: { stdout: boolean; stderr: boolean };
  readonly cache: 'off' | 'miss' | 'hit' | 'corrupt';
}
```

- `stdoutBytes`/`stderrBytes` 是 `Uint8Array`，不是 `Buffer`；Node
  调用者要 `Buffer.from()` 自己转。这样 Node 与浏览器同一份类型。
- 即使传了 sink，也捕获；捕获上限由 `captureLimit` 控制。超限时
  停止捕获并置 `truncated.* = true`，**流本身继续**，不报错。
- `cache` 是确定性字段：没有 `cacheDir` 时恒为 `'off'`；有缓存时
  根据本次是否读中/写中/损坏返回。测试用它断言缓存行为。
- `exitCode` 恒为 0..255 的 Number；trap 是 132/134，宿主错误是 1。
- `error` 只在 trap/宿主错误时出现；正常 guest `exit` 没有 `error`。

### 3.6 错误类

```ts
export class X64Exit extends Error {
  readonly name: 'X64Exit';
  readonly code: number;      // low 8 bits
}

export class X64TrapError extends Error {
  readonly name: 'X64TrapError';
  readonly kind: 'trap' | 'bad_addr' | 'smc';
  readonly where: number | null;
  readonly reason: number | null;
  readonly addr: number | null;
  readonly value: number | null;
  readonly bytes: Uint8Array;  // <= 16
  readonly symbol: string | null;
  readonly module: string | null;
  readonly offset: number | null;
  readonly exitCode: number;
  readonly panel: string;      // exact multi-line text, §6.4
}

export class X64HostError extends Error {
  readonly name: 'X64HostError';
  readonly code: X64HostErrorCode;
  readonly cause?: unknown;
}

export type X64HostErrorCode =
  | 'options' | 'wasm' | 'link' | 'host' | 'worker'
  | 'aborted' | 'timeout' | 'budget' | 'cache'
  | 'abi' | 'disposed';
```

`X64Exit` 的构造器、`code & 0xff`、`message` 与今天完全一致；现有
测试直接 `instanceof X64Exit`，不能改。`X64HostError` 用于所有
“不是 guest 自己退出”的失败；`X64TrapError` 只用于运行时 trap
记录。`X64TrapError` 的 `where`/`addr`/`value` 都是 Number；客户机
地址上限是 0x7fffff810000（< 2^53），转换安全；记录里仍是 u64。

### 3.7 输入校验清单

`createRuntime` 在实例化前按顺序检查；任一失败抛 `X64HostError`
（`code='options'`），消息以 `x64lang: ` 开头：

| 输入 | 规则 |
| --- | --- |
| `wasm` | Module/ArrayBuffer/View/`{bytes}`/`{path}`/`{url}`；否则失败 |
| `argv` | 字符串数组；1..256 项；UTF-8 总字节 ≤ 49152；单串 ≤ 8192 |
| `argv[i]` | well-formed Unicode；无 `\u0000`；允许空串 |
| `env` | plain object；0..256 项；key/value 都是 string |
| `env` key | 非空；无 `=`；无 `\u0000`；UTF-8 ≤ 255 字节 |
| `env` value | well-formed；无 `\u0000`；UTF-8 ≤ 8192 字节 |
| `stdin` | Uint8Array/ArrayBuffer/string/null；≤ 64 MiB |
| `stdout`/`stderr` | function、`{write}` 或 null |
| `cacheDir` | Node：绝对路径字符串；浏览器传了就是 `'options'` 错误 |
| `captureLimit` | 0..64 MiB 的整数；默认 8 MiB |
| `maxOutputBytes` | 1..256 MiB 的整数；默认 64 MiB |
| `signal` | `AbortSignal` 或 undefined |
| `argv`+`env` | 任一显式给出就进入进程模式（§2.8） |

`argv` 是数组但为空 → 失败，消息：

```text
x64lang: argv must contain at least argv[0] (use undefined to keep M2 mode)
```

### 3.8 向后兼容

今天的公开面是：

```js
const rt = await createRuntime({ wasm, stdin, stdout, stderr });
const { exitCode } = await rt.run();
```

M3 全部保留：

- `createRuntime` 仍是 async，仍返回 `{ run, argv, env }`（多了
  `dispose`）；
- `run()` 仍返回至少 `{ exitCode }`（多了捕获/错误/缓存字段）；
- `X64Exit` 仍从 `wasm/host-node.mjs` 导出；
- 默认 stdout/stderr 仍是 `process.stdout`/`process.stderr`
  （Node 适配层注入）；默认 stdin 仍是同步 `fs.readSync(0)`；
- 没有 `argv`/`env` 时 `rsp` 与 M2 完全一致（§2.8）。

唯一可见的差异是 `run()` 结果多了字段、`dispose` 是新增方法、
错误对象更丰富；这不破坏现有的解构用法。

## 4. Worker 设计

### 4.1 一个协议，两种宿主

```text
main thread / page                      worker
createWorkerRuntime()  --run(id=1)-->   createWorkerHost(scope)
   stdout(id=1)       <--chunk--         core.run()
   stderr(id=1)       <--chunk--
   exit(id=1)         <--terminal--      exactly one of exit/error
   error(id=1)        <--terminal--
```

同一个 `js/worker-host.mjs` 在两种宿主里运行：

- **Node**：`node:worker_threads` 的 `parentPort`；模块通过动态
  `import('node:worker_threads')` 取得，不在顶层 import。
- **浏览器**：`self.onmessage` / `self.postMessage`；模块直接可用。

协议本身不依赖 DOM、不依赖 Node，只依赖 `postMessage(message,
transferList)` 与 `onmessage`。`js/worker-api.mjs` 是宿主侧（主线程
或页面）的客户端；`js/worker-host.mjs` 是 worker 侧的服务端。

### 4.2 消息类型与字段

| 方向 | `type` | 字段 | 说明 |
| --- | --- | --- | --- |
| 主→W | `run` | `id`,`wasm`,`argv?`,`env?`,`stdin?` | 恰好一次 |
| 主→W | `dispose` | `id` | 无回复；随后 terminate |
| W→主 | `stdout` | `id`, `data` | `Uint8Array`，transfer |
| W→主 | `stderr` | `id`, `data` | `Uint8Array`，transfer |
| W→主 | `exit` | `id`, `exitCode`, `error?`, `cache` | 正常退出或 guest trap |
| W→主 | `error` | `id`, `exitCode`, `error` | 宿主级失败，终止 |

规则：

- `id` 从 1 开始；一个 `createWorkerRuntime` 只发一个 `run`，所以
  今天恒为 1。协议保留 id 是为了将来多实例/重跑。
- `exit` 与 `error` 是**终止消息**，二者恰好出现一次。`exit` 的
  `error?` 用于 guest trap（`exitCode` 仍是 132/134）；`error` 用于
  worker 自己失败（实例化失败、选项非法、worker 崩溃）。
- `stdout`/`stderr` 的 `data` 是拷贝出 wasm 线性内存的字节，按
  `postMessage` 的 FIFO 顺序到达；同一 fd 内严格有序，跨 fd 不保证
  总序（与主线程两个独立 sink 一致）。
- `wasm` 可以是 `ArrayBuffer`、`Uint8Array` 或 `WebAssembly.Module`；
  `Module` 走结构化克隆，字节走 transfer（§4.3）。
- `argv`/`env`/`stdin` 与主线程 API 的规则完全相同；worker 侧
  再校验一次（防御），失败发 `error`。
- 没有 `SharedArrayBuffer`、没有 `Atomics`、没有共享内存。

### 4.3 传输与拷贝规则

| 数据 | 默认 | 说明 |
| --- | --- | --- |
| `stdout`/`stderr` chunk | transfer | `Uint8Array` 的 buffer 转移；发送方视图失效 |
| `wasm` 字节 | transfer | `ArrayBuffer` 直接转；view 先复制成独立 buffer |
| `wasm` `Module` | clone | 引擎支持结构化克隆 `WebAssembly.Module` |
| `stdin` | copy | 默认复制，避免调用方 buffer 被 detach |
| `stdin` + `transferStdin` | transfer | 显式选择；调用方之后不能再用该 buffer |
| `argv`/`env` | clone | 字符串，结构化克隆 |

每个 `stdout`/`stderr` 消息对应一次宿主 `write` 调用（或 `writev`
的一个非空 iovec），不做合并。这样测试能断言 chunk 边界；代价是
小写入多一次消息，M3 接受。

`postMessage` 的第二个参数是 transfer list：

```js
scope.postMessage({ type: 'stdout', id, data }, [data.buffer]);
```

Node 的 `parentPort.postMessage(message, transferList)` 与浏览器的
`Worker.postMessage(message, transferList)` 同形；适配层只负责把
`scope` 的 `postMessage` 接到正确的对象上。

### 4.4 生命周期与取消

- `createWorkerRuntime` 是 async；默认**惰性**创建 worker：第一次
  `run()` 时调用 `workerFactory`。这样只创建 runtime 不跑代码时
  不付 worker 启动成本。
- `run()` 每个 runtime 只能调用一次；第二次返回
  `X64HostError`（`code='worker'`），消息要求新建 runtime。
- `dispose()` 幂等：若 worker 已建，发 `dispose` 并 `terminate()`；
  若 run 正在进行，终止并把结果解析为 `X64HostError`
  （`code='aborted'`，`exitCode=1`）。
- `signal`（`AbortSignal`）：
  - 在 `run()` 发出前已 abort → 直接返回 `code='aborted'`；
  - 在 run 进行中 abort → `terminate()`；正在跑的同步 wasm 不能
    协作中断，**硬终止**是唯一诚实的取消；
  - 在 run 完成后 abort → 无影响。
- `timeoutMs`（可选，默认 0 = 不超时）：超时后同上硬终止，
  `code='timeout'`。
- Worker 的 `'error'` 事件、以及终端消息之前收到的 `'exit'` 事件，
  都映射成 `X64HostError`（`code='worker'`）；不允许 `run()` 永久
  pending。
- `dispose()` 之后 `run()` 返回 `code='disposed'`。

### 4.5 错误传播与序列化

Worker 侧把错误压成可结构化克隆的对象（完整 JSON 见附录 C）：

```js
{
  name: 'X64TrapError',
  code: 'trap',
  message: 'undefined instruction at 0x... (reason 3)',
  kind: 'trap',
  where: '0x0000000000401000',
  reason: 3,
  addr: null,
  value: null,
  bytes: '0f0b',            // hex，空串表示不可用
  symbol: '_start',
  module: 'badop',
  offset: 0,
  exitCode: 132
}
```

主线程收到后重建 `X64TrapError`（bytes 从 hex 解回 `Uint8Array`，
where/addr/value 从 16 位 hex 解回 Number）。`X64HostError` 同理，
带 `code` 与 `message`；不传 `stack`（worker 的栈对调用方没有意义），
但把原始 `name` 放进 `cause.name`。

规则：

- Worker 里任何未捕获异常都在 `runOne` 的 `try/catch` 里，转成
  `error` 终止消息；不允许异常穿过 worker 边界后变成未处理的
  `'error'` 事件。
- `runOne` 的 `queue` 串行化（现有 `host-worker.mjs` 已有）；新实现
  保留这个性质，且每个 run 用新的 wasm 实例。
- 终端消息之后到达的任何消息忽略，不改变已解析的结果。

### 4.6 Node 适配

```js
// js/api.mjs (Node branch; lazy import, no top-level node:*)
export async function createNodeWorkerFactory() {
  return async () => {
    const { Worker } = await import('node:worker_threads');
    return new Worker(new URL('./worker-host.mjs', import.meta.url));
  };
}
```

`createWorkerRuntime({ workerFactory, ... })` 接受同步或 async 工厂；
默认工厂（Node）用上面的函数，浏览器必须显式传 `workerFactory` 或
`workerUrl`（§4.7）。

Node 侧还要处理：

- `worker.on('message', ...)`、`worker.on('error', ...)`、
  `worker.on('exit', code => ...)`；
- `worker.terminate()` 返回 Promise，`dispose()` 等它结束；
- 不设置 `resourceLimits`；不共享 `MessagePort`；
- 不用 `workerData` 传 wasm（走 `run` 消息，保持一份协议）。

### 4.7 浏览器适配与模块加载约束

```js
export function createBrowserWorkerFactory(url) {
  return () => new Worker(url, { type: 'module' });
}
```

`workerUrl` 从 `js/api.mjs` 导出：

```js
export const workerUrl = new URL('./worker-host.mjs', import.meta.url);
```

浏览器侧的硬约束：

- **module worker 必须同源**；worker 脚本的 MIME 必须是
  `text/javascript`（或等价的 JS MIME）。
- `file://` 下 Chromium 拒绝 module worker（CORS）；M3 的测试一律
  走 `http://127.0.0.1:<port>`。`data:`/Blob worker 对相对 import
  与 fetch 不友好，不采用。
- `WebAssembly.instantiateStreaming` 需要 `application/wasm`；静态
  服务器设置该 MIME；失败时回退 `arrayBuffer()` + `instantiate`。
- `fetch('/build/m3/args.wasm')` 是同源请求；不需要 CORS。
- `http://127.0.0.1` 与 `http://localhost` 是 secure context，
  Cache API 可用；其它 http 源不可用。
- 不用 `SharedArrayBuffer`，因此**不要求** COOP/COEP 头。
- `TextEncoder`/`TextDecoder`/`WebAssembly`/`Worker` 是基线；
  Chromium 110+ 作为测试基线，不承诺更老版本。
- 浏览器不编译 LLVM IR：只消费构建好的 `.wasm`。

### 4.8 离线测试服务器与 Chromium

`tests/serve.mjs` 是一个零依赖静态服务器：

- 绑定 `127.0.0.1`、端口 0（内核分配），启动后打印
  `PORT <n>`；
- 根目录 = 仓库根；拒绝包含 `..` 的路径与绝对路径；
- MIME：`.html`→`text/html`、`.mjs`/`.js`→`text/javascript`、
  `.wasm`→`application/wasm`、`.json`→`application/json`；
- `Cache-Control: no-store`；只读 GET/HEAD；不做目录列表。

`tests/m3_chromium.mjs` 用 CDP 驱动 headless Chromium：

```text
1. 启动 serve.mjs，读 PORT。
2. spawn chromium --headless=new --no-sandbox --disable-gpu
   --remote-debugging-port=0 --user-data-dir=<build>/m3/chrome
   --no-first-run --disable-background-networking --disable-sync
   --disable-component-update --metrics-recording-only
   --host-resolver-rules="MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"
3. 轮询 <user-data-dir>/DevToolsActivePort（50 ms，最多 10 s）。
4. fetch http://127.0.0.1:<port>/json/version 取 webSocketDebuggerUrl。
5. WebSocket（Node 24 全局）连接；Target.createTarget 打开
   http://127.0.0.1:<server>/tests/browser-runner.html。
6. Target.attachToTarget {flatten:true}；
   Runtime.evaluate {expression:"window.m3Result", awaitPromise:true,
   returnByValue:true}。
7. 比较退出码与 stdout/stderr hex。
8. Browser.close；kill 子进程；server.close()。
```

页面 `tests/browser-runner.html` 加载 `tests/browser-runner.mjs`，
后者：

```js
import { createWorkerRuntime, createBrowserWorkerFactory, workerUrl }
  from '../js/api.mjs';

window.m3Result = (async () => {
  const wasm = await (await fetch('/build/m3/args.wasm')).arrayBuffer();
  const rt = await createWorkerRuntime({
    workerFactory: createBrowserWorkerFactory(workerUrl),
    wasm,
    argv: ['prog', 'alpha', 'beta'],
    env: { FOO: 'bar' },
    stdin: new TextEncoder().encode('ping\n'),
  });
  const r = await rt.run();
  await rt.dispose();
  return {
    exitCode: r.exitCode,
    stdout: hex(r.stdoutBytes),
    stderr: hex(r.stderrBytes),
  };
})();
```

`Runtime.evaluate` 的 `awaitPromise` 等到 `m3Result` resolve；这比
`--dump-dom` 可靠（`--dump-dom` 只等 load 事件，异步 worker 可能
还没结束）。如果 Chromium 不存在，`skip:`；存在但 CDP 失败，`FAIL`
（不把“装了但跑不起来”伪装成 skip）。

### 4.9 无共享内存

M3 明确不使用 `SharedArrayBuffer`：

- 输出走消息，不走共享环；
- stdin 一次性注入，不做双向管道；
- 取消是 `terminate()`，不是共享标志；
- 因此不需要 COOP/COEP，部署简单；代价是每个 chunk 一次拷贝/转移，
  以及无法在运行中协作中断。

这是 M3 的刻意取舍：先把“能跑、能观察、能取消”做对，再做零拷贝。

## 5. 流式 I/O 与进程语义

### 5.1 fd 表

| fd | 读 | 写 | close | 说明 |
| --- | --- | --- | --- | --- |
| 0 | 注入字节或宿主 stdin | -EBADF | 允许 | 每次 `run()` 重置游标 |
| 1 | -EBADF | stdout sink + 捕获 | 允许 | 关掉后写返回 -EBADF |
| 2 | -EBADF | stderr sink + 捕获 | 允许 | 诊断也走这里 |
| 其它 | -EBADF | -EBADF | -EBADF | M3 不新增 fd |

`close(1)` 只关闭 guest 可见性，不关闭宿主流；这是 M2 的既有语义，
M3 不改。重复 close 返回 `-EBADF`。

### 5.2 write/writev 的 chunk 边界

- 一次 `write(2)` → 一次 sink 调用（长度 > 0 时）。
- 一次 `writev(2)` → 每个非空 iovec 一次 sink 调用；零长度 iovec
  跳过，不翻译其 base（Linux 语义）。
- 宿主从线性内存 `slice()` 出字节后再交给 sink；guest 之后覆盖
  缓冲区不会改变已交付的 chunk。
- `writev` 中途失败：已交付的字节不回滚；返回值是已接受字节数或
  `-errno`，与 M2 一致。
- Worker 里同样一条消息对应一次宿主 write 调用，便于测试断言边界。

### 5.3 sink 类型、顺序与背压

```ts
type ByteSink =
  | ((bytes: Uint8Array) => void | Promise<void>)
  | { write(bytes: Uint8Array): void | Promise<void> | boolean };
```

- **同步 sink**：`write` 在导入调用内返回；返回值忽略。
- **异步 sink**：`write` 返回 Promise；核心按顺序收集，`run()` 在
  所有 Promise settle 后才 resolve。每个流内部顺序不变。
- **Node Writable**：Node 适配层识别 `write()` + `on()`/`writable`，
  用 `Buffer.from(bytes)` 写入；`write()` 返回 false 只表示内部缓冲
  满，**不阻塞 guest**。`run()` 不等待 `process.stdout` 的 drain
  （否则会挂住），但等待自定义异步 sink。
- **sink 抛异常/拒绝**：该次 host import 返回 `-EIO` 给 guest；
  同时记录 `X64HostError`（`code='host'`）。guest 可能继续执行，
  结果里 `error` 保留第一个 sink 错误。
- **背压不建模**：guest 的 `write` 总是“全部接受”，字节进入宿主
  队列。真实管道会阻塞；M3 明确不做阻塞，避免同步 wasm 死锁。
  `maxOutputBytes` 是唯一的硬闸（§5.4）。
- **默认 sink**：Node 主线程是 `process.stdout`/`process.stderr`；
  Worker/浏览器默认丢弃（不隐式连到控制台），调用方显式接。
- 同一 fd 内严格按 guest 调用序；stdout 与 stderr 之间没有总序，
  两个流各自有序。

### 5.4 stdin、捕获与输出上限

- `stdin` 接受 `Uint8Array`、`ArrayBuffer`、`string`（UTF-8）或
  `null`；每次 `run()` 从 0 开始。
- `read(fd=0, buf, len)` 返回 `min(len, remaining)`；EOF 返回 0；
  不做异步等待，不阻塞事件循环。
- 没注入 `stdin` 时：Node 主线程同步 `fs.readSync(0)`；Worker/浏览器
  视为 EOF（worker 里没有阻塞式 stdin）。
- 捕获：`stdoutBytes`/`stderrBytes` 各自最多 `captureLimit`
  （默认 8 MiB）。超限只停止捕获，流继续，`truncated` 置位。
- `maxOutputBytes`（默认 64 MiB，stdout+stderr 合计）：超过时宿主
  import 直接抛 `X64HostError`（`code='budget'`），wasm 栈展开，
  `run()` resolve 为 `exitCode=1`、`error.code='budget'`。这是
  防止无限输出的安全阀，不是 guest 语义。
- `stdin` 字节数上限 64 MiB；超过在 `createRuntime` 拒绝。
- 捕获与 sink 是两份数据：sink 拿到全部字节，捕获是截断副本。

### 5.5 退出码、trap 状态与信号

| 来源 | `exitCode` | 说明 |
| --- | --- | --- |
| guest `exit`/`exit_group(n)` | `n & 0xff` | 运行时已做低 8 位 |
| `_start` 正常返回 | `rax & 0xff` | 与 M1/M2 一致 |
| `@__x64_trap` reason 1..5 | 132 | 128 + SIGILL(4) 的约定值 |
| `@__x64_smc` | 132 | 与 trap 同族 |
| `@__x64_bad_addr` | 134 | 128 + SIGABRT(6) 的约定值 |
| wasm `RuntimeError` | 134 | 引擎 trap，非 guest 语义 |
| 宿主/选项/worker 错误 | 1 | `X64HostError` |
| 进程接口超限 | 1 | 运行时诊断后退出（§2.6） |

- **M3 没有 guest 信号**：没有 `rt_sigaction`、`kill`、`tgkill`，
  也没有“把 SIGINT 变成 guest 返回值”。Node 的 `SIGINT`/`SIGTERM`
  按 Node 默认行为终止宿主进程；不会转成 130/143 的 guest 退出码。
- `AbortSignal`/`timeoutMs` 是**宿主取消**，不是信号；结果是
  `X64HostError`（`code='aborted'`/`'timeout'`），不是 128+signal。
- trap 状态 132/134 是约定值，不是真实信号；`docs/wasm.md` 已这样
  记录，M3 不改。
- `X64Exit` 只用于 guest `exit`；trap 也走 `X64Exit` 进入宿主，
  但 `run()` 会把它转换成 `X64TrapError`。

### 5.6 确定性测试契约

- 相同 `.wasm` + 相同 argv/env/stdin + 相同 sink = 相同 stdout 字节、
  相同 stderr 字节、相同 exitCode。
- `stdoutBytes`/`stderrBytes` 不包含时间戳、路径或未初始化字节。
- `cache` 字段是唯一允许随缓存状态变化的字段；测试可以固定
  `cacheDir` 或断言 `'off'`。
- `truncated` 只由捕获上限决定，不由调度决定。
- Worker 与主线程必须 byte-identical（L24）；Chromium 与 Node 也
  必须 byte-identical（L25）。
- 测试不使用 `setTimeout` 做同步；用消息/事件/进程退出。

## 6. 错误面板与 `--notice`

### 6.1 现状与目标

今天的诊断已经带地址与原始字节：

```text
x64lang: build/fixtures/badop: unsupported opcode at
         0x0000000000401000 [06]
```

（实际一行，这里折行。）运行时 trap：

```text
x64lang: guest trap at 0x0000000000401010 reason 2 (divide error)
```

缺口是：**JS 调用方拿不到结构化字段**，也没有函数符号。M3 的目标：

- 运行时把 trap 的 `where`、`reason`、`addr`、`width`、原始字节、
  符号名写进一份固定布局的记录；
- 提升器发射“客户机地址 → 函数名”的诊断表；
- JS 从记录构造 `X64TrapError`，面板显示地址、字节、符号；
- **stderr 的既有行保持不变**，因为 M1/M2 有逐字节比较
  （`tests/expected/badaddr.err`、wasm/native stderr 对比）。

### 6.2 结构化 trap 记录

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

字段语义：

| kind | `where` | `addr` | `value` | `bytes` |
| --- | --- | --- | --- | --- |
| 1 trap | trap 地址 | 0 | reason 1..5 | 从 `where` 读 ≤16 |
| 2 bad_addr | fault 地址 | fault 地址 | width | 空（地址可能无效） |
| 3 smc | 发起写的指令 | 被写地址 | width | 从 `where` 读 ≤16 |

- 记录由 `__x64_trap`/`__x64_bad_addr`/`__x64_smc` 在
  `__x64_host_exit` 之前填好；`x64_init_stack` 每次运行把 `magic`
  清 0，避免上一轮残留。
- `x64_last_trap()` 返回**宿主指针**（wasm 线性内存偏移），不是
  客户机地址；JS 用 `DataView` 直接读。native 构建返回真实指针，
  但 JS 不会跑 native。
- 记录只在 trap 路径有意义；正常退出时 `magic=0`，JS 忽略。
- 字节读取：只在 `where` 落在某个模块窗口内时读，最多 16 字节，
  不跨窗口；不在模块里就 `nbytes=0`。x86-64 单条指令最长 15 字节，
  16 是保守上界。
- 符号名：先查诊断表（§6.3），命中填函数名；否则用模块名 +
  偏移格式化成 `<module>+0x<hex>`；都不命中留空。名字超过 63 字节
  截断（`name_len` 记录实际长度），UTF-8 安全截断到字节边界。
- M3-2 as-built：冻结布局不变。记录没有模块/偏移字段，运行时另导出
  两个只读标量 `x64_last_trap_module()`（模块 id，未命中为 -1）与
  `x64_last_trap_offset()`（`where` 减函数入口，未命中为 0），JS 用
  它们填 `X64TrapError.module`/`offset`；模块名本身取自提升器已有的
  `@x64_mod_names`（`build-wasm.sh` 以 `--export-if-defined` 导出），
  `name` 字段仍是符号名。

### 6.3 诊断函数表

提升器为每个已提升函数发射（模块 id 升序、模块内地址升序）：

```llvm
@x64_diag_fn_count = global i64 3, align 8
@x64_diag_fn_addr  = global [3 x i64] [i64 4198400, ...], align 8
@x64_diag_fn_size  = global [3 x i64] [i64 42, ...], align 8
@x64_diag_fn_name  = global [3 x ptr] [ptr @x64_diag_name_0, ...]
@x64_diag_name_0   = private unnamed_addr constant [7 x i8] c"badop\00"
```

- `addr` 是函数入口的绝对客户机地址；`size` 是 `st_size`。
- 名字优先用 ELF 符号名；没有名字时用 `sub_<16hex addr>`；
  只保留 `[A-Za-z0-9_.$-]`，其它字节替换成 `_`，避免 LLVM 字符串
  转义问题。
- 运行时用弱 extern 声明四张表；M1/M2 旧 IR 没有表时地址为 0，
  查找返回空，不崩溃。
- 查找：二分最大的 `addr[i] <= where`；若
  `where < addr[i] + size[i]` 命中；若 `where == addr[i] + size[i]`
  也命中（“掉出函数末尾”的 trap）。
- 表上限 = `MAX_FUNCS_TOTAL = 65536`；`addr`/`size` 各 8 字节、`name` 是 4 字节
  指针（wasm32），加上每条名字字符串，体积随实际函数数增长而不是按上限预留。

### 6.4 JS 面板格式

`X64TrapError.panel` 是固定格式的多行文本；`message` 是第一行。
示例（reason 3）：

```text
X64TrapError: undefined instruction at 0x0000000000401000 (reason 3)
  bytes  0f 0b
  symbol _start (module badop, offset 0x0)
  exit   132
```

badcall（reason 4，目标不在模块里）：

```text
X64TrapError: unknown control-flow target at 0x00000000deadbeef (reason 4)
  bytes  (unavailable)
  symbol (none)
  exit   132
```

smc：

```text
X64TrapError: self-modifying code at 0x00000000004011a8
  write  0x0000000000401200 width 1
  bytes  c6 05 ...
  symbol _start (module smc_trap, offset 0x1a8)
  exit   132
```

规则：

- 地址固定 16 位小写十六进制，与 `x64.diag.at_addr` 一致。
- 字节小写、空格分隔、最多 16 个；没有时显示 `(unavailable)`。
- 符号没有时显示 `(none)`；有模块但无函数时显示
  `<module>+0x<offset>`。
- `reason` 文本用运行时的同一张表（§6.2 的 reason 1..5）。
- 面板是给人看的；测试断言字段，不比较整段文本的空白。
- `error.bytes` 是 `Uint8Array`；`panel` 从字段生成，保证一致。

### 6.5 提升期诊断：badop

`badop` 是提升期错误，不是运行时 trap。M3 给
`x64.diag.at_insn` 增加一个带符号的变体（或追加参数）：

```text
x64lang: build/fixtures/badop: unsupported opcode at
         0x0000000000401000 [06] in _start
```

（实际一行。）既有测试只 grep
`unsupported opcode at 0x<16hex>`，追加 ` in <symbol>` 不破坏它。
符号来源：解码失败时所在的 `Func->name`；匿名函数用
`sub_<16hex>`。这条与运行时面板共同满足“地址 + 字节 + 符号”。

### 6.6 stderr 稳定行（不得改变）

M1/M2 的测试逐字节比较这些行，M3 必须原样保留：

```text
x64lang: guest trap at 0x<16hex> reason <n> (<text>)
x64lang: bad guest address 0x<16hex> width <n>
x64lang: self-modifying code at 0x<16hex>: write to 0x<16hex> width <n>
```

M3 **不**在 stderr 追加字节/符号行，否则
`tests/run.sh` 的 `cmp` 腿会红。结构化字段只走
`x64_last_trap` 记录与 JS 对象。

### 6.7 `--notice` 的内容与退出行为

`--notice` 打印来源、许可证姿态与限制，然后退出 0；不需要输入文件，
不提升任何东西。它和 `--version`/`--help` 一样是“信息型”选项，
第一个出现的生效，后面的参数仍解析但被忽略。

文案（精确；`<ID>` 来自 `LICENSE`，不硬编码）：

```text
x64lang 0.4.0-m3 -- x86-64 machine code as an LLVM source language

Frontend license: <ID> (see LICENSE).
Translation is not relicensing. The output is another representation of
the input program and remains subject to the input's license. You must
have the right to translate, run and distribute the input.

Limits (M3):
  - static ELF64 inputs with a closed set of DSOs; no TLS, threads,
    signals, fork/exec, arbitrary dlopen, interpreter or JIT
  - self-modifying code is a diagnosed trap; unknown instructions are
    hard errors with the guest address
  - no real libc userland and no kernel fidelity

No authorization bypass: this tool does not defeat DRM, license checks,
anti-debugging or access controls, and must not be used to do so.

The runtime and the lifted output are provided "as is", without warranty.
See NOTICE for third-party notices.
```

- 输出到 stdout，无 `x64lang:` 前缀（它是文案，不是诊断）。
- 退出码 0；stderr 为空。
- `--help` 里加一行：`--notice  print license/limits and exit`。
- `NOTICE` 文件与 `--notice` 的正文保持同步；L27 比较关键行。
- 现状：仓库有 MIT SPDX 头但还没有顶层 `LICENSE`/`NOTICE`；
  M3-4 必须补齐，`package.json` 的 `license` 必须与 `LICENSE` 一致。
  `<ID>` 不能是“猜的”；测试从 `LICENSE` 读。

### 6.8 不做“授权绕过”

`--notice` 的“No authorization bypass”不是装饰：

- 工具没有解密、脱壳、反反调试、许可证检查规避功能；
- 没有“忽略 `--lib` 缺失、直接从内存 dump 推断”的隐藏开关；
- 不提供“让 GPL 输入变成 MIT 输出”的能力；
- 输入授权由使用者负责；输出仍受输入许可证约束。

这条写进 README 与 `docs/product.md` 的 M3-7 同步项；代码里不需要
“检测用户意图”的机制，只需要不提供这类功能。

## 7. 缓存与预算

### 7.1 两级缓存

| 层 | 谁用 | 键 | 内容 |
| --- | --- | --- | --- |
| lift 缓存 | `--cache-dir`、`build-wasm.sh` | build-id+选项+版本 | `.ll` |
| wasm 缓存 | `createRuntime({ cacheDir })` | wasm 字节的 SHA-256 + ABI | `.wasm` 字节 |

lift 缓存是“避免重复提升”；wasm 缓存是“避免重复读取/校验已构建
产物”。两者都不缓存编译后的 `WebAssembly.Module`：Node/V8 没有
稳定的持久化编译缓存 API，浏览器也没有。

**默认关闭**：CLI 只有显式 `--cache-dir`（或
`X64LANG_CACHE_DIR`）才启用；`--no-cache` 优先。默认关闭保证
M1/M2 的确定性测试不受宿主缓存状态影响。

### 7.2 build-id 提取

`x64.elf` 新增（非致命，纯元数据）：

```c
bool has_build_id(Elf *e);
u8[:] build_id(Elf *e);      /* 0..64 字节 */
```

解析规则：

1. 遍历 `PT_NOTE` 段（`p_offset`/`p_filesz`）；
2. 每条 note：`n_namesz`、`n_descsz`、`n_type`，名字与描述各按
   4 字节对齐；
3. `n_type == 3`（`NT_GNU_BUILD_ID`）、`n_namesz == 4`、名字是
   `"GNU\0"`、`1 <= n_descsz <= 64`；
4. 取第一条合法的；多条时取第一条，不合并；
5. 没有合法 note → `has_build_id=false`，缓存键退回
   `sha256:<整个文件>`。

畸形 note **不**让提升失败：缓存是可选优化，输入可执行性不依赖
build-id。`--stats` 在缓存启用时打印 `build_id=<hex>` 或
`build_id=sha256:<hex>`；不启用时不打印，保持 M2 的 stats 行形状。

### 7.3 SHA-256

新增 `src/hash.c6`（无依赖、无错误返回）：

```c
enum HashConst { SHA256_SIZE = 32, SHA256_HEX = 64 };
struct Sha256 { u32 h[8]; u64 len; u8 buf[64]; u32 used; };
void sha256_init(Sha256 *s);
void sha256_update(Sha256 *s, u8[:] data);
void sha256_final(Sha256 *s, u8 out[SHA256_SIZE]);
void sha256_hex(u8 digest[SHA256_SIZE], char out[SHA256_HEX + 1]);
```

- 用于：build-id 缺失时的文件哈希、缓存键、`ir_sha256`、
  wasm 缓存键（Node 侧用 `node:crypto` 的同一算法，跨实现可比）。
- 单测：空串、`"abc"`、55/56/64 字节边界、多块、NIST 向量。
- 只暴露 `u8[:]`，不碰文件 I/O；文件读取由调用方做。

### 7.4 lift 缓存键

规范字符串（换行分隔，UTF-8）：

```text
x64lang-cache-v1
tool=0.4.0-m3
abi=3
main=<kind>:<hex>
lib=<kind>:<hex>        # 每个模块一行，按模块 id 升序
opt=lift_all=<0|1> soft_mmu=<0|1>
```

- `<kind>` 是 `build-id` 或 `sha256`；`<hex>` 是小写十六进制。
- 模块 id 顺序由 `x64.link` 的 BFS 决定（M2 §2.2），所以同一
  `(主程序, --lib, 文件内容)` 永远同一键。
- `--lib-path` 不单独进键：它只影响解析到哪个文件，而解析结果
  已经以每个模块的 build-id 进键。
- 所有改变 IR 的开关都在 `opt=` 行：`--lift-all` 与 `--soft-mmu`。
- 输出路径、`--dump-ir`、`--dump-symbols`、`--stats` 不进键
  （它们不改变 IR）。
- 键 = `sha256(规范字符串)` 的 64 位小写 hex。

### 7.5 lift 缓存条目

```text
<cacheDir>/lift/<key>.ll
<cacheDir>/lift/<key>.manifest
```

manifest 是行式文本（不是 JSON；c6 里不需要解析器）：

```text
x64lang-lift-cache 1
key <64 hex>
tool 0.4.0-m3
abi 3
ir_sha256 <64 hex>
ir_size <decimal>
lift_all <0|1>
soft_mmu <0|1>
input 0 build-id <hex>
input 1 build-id <hex>
stats functions=<n> instructions=<n> syscalls=<n> traps=<n>
stats modules=<n> relocs=<n> exports=<n> dispatcher=<n>
```

- `input <id> <kind> <hex>` 用模块 id，不用模块名（名字可能含空格；
  manifest 不需要名字）。
- `stats` 两行是为了缓存命中时 `--stats` 仍能打印同一组数字。
- 读写：
  1. 读 manifest；缺失/短/键不匹配 → `corrupt`；
  2. 读 `.ll`；大小不等于 `ir_size` 或 SHA 不等于 `ir_sha256`
     → `corrupt`；
  3. 命中 → 把 `.ll` 写到输出路径（或 stdout），打印
     `cache=hit` 与 manifest 里的 stats；
  4. 未命中 → 正常提升，写 `.ll.tmp.<pid>`、`fflush`/`fclose`、
     `rename`；再写 manifest 的 tmp 并 rename；
  5. 写失败：删除 tmp，打印一行警告，继续用内存里的 IR，
     **缓存不能导致构建失败**。
- 损坏处理：删除 `.ll` 与 manifest（best effort），计
  `cache=corrupt`，重新提升。不静默使用半损坏的 IR。
- 目录：`<cacheDir>/lift/` 用 0700 创建；文件名只用 64 hex，
  不接受用户输入拼路径，避免路径穿越。

### 7.6 Node / 浏览器 wasm 缓存

**Node**（`cacheDir` 显式给出时）：

- 输入 `{ path }` 或 `{ url }`：读/下载字节 → 算 SHA-256 →
  `<cacheDir>/wasm/<sha>.wasm` + `<sha>.manifest`；
- manifest 行式：`x64lang-wasm-cache 1`、`sha256`、`size`、`abi`；
- 命中前校验 size + SHA；损坏 → 删除并重新读源，`cache='corrupt'`；
- 输入是 `ArrayBuffer`/`Module` 时没有“源路径”，不落盘，
  `cache='off'`（诚实：不假装缓存了编译产物）。
- `cacheDir` 默认值：`XDG_CACHE_HOME/x64lang`，否则
  `~/.cache/x64lang`；只在显式传 `cacheDir` 时启用，不隐式写用户
  目录。

**浏览器**：

- 输入 `{ url }`：用 Cache API（cache 名 `x64lang-wasm-v1`）；
  response 带 `X-X64lang-Sha256` 头，读出后校验；损坏则 `delete`
  并重新 fetch。
- 输入是字节/Module：只用进程内 `Map<sha256, Module>`（模块级），
  不落盘；`cache` 报 `'off'`。
- Cache API 只在 secure context 可用；不可用时降级为不缓存，
  不报错。

### 7.7 失效与完整性

- 工具版本变 → 键变（所有条目自然失效）。
- ABI 变 → 键变。
- 任一输入 DSO 变 → 该模块 build-id 变 → 键变。
- `--lift-all` 或 `--soft-mmu` 翻转 → 键变。
- 缓存条目 SHA 不匹配 → `corrupt` + 重建。
- 不做 TTL、不做 LRU 清理（M3）；缓存目录由用户管理。
- 缓存目录权限 0700；不跟随 `<key>` 里的符号链接（打开时用
  普通文件；如果发现非普通文件，当 `corrupt`）。
- 恶意缓存写入者与运行者同权限时无法防御；`--no-cache` 是
  不可信环境的选择。browser Cache API 由同源策略保护。

### 7.8 体积与冷启动预算

在本机（M3 冻结时的 x86-64 Linux，Node 24）实测：

| 指标 | 实测 | 预算 |
| --- | --- | --- |
| `hello.wasm` | 2794 B | ≤ 8 KiB |
| `m2/main_add.wasm` | 3154 B | ≤ 16 KiB |
| `m2/dlopen.wasm` | 11078 B | ≤ 32 KiB |
| `multi.wasm` | 9750 B | ≤ 32 KiB |
| npm tarball（`npm pack`） | 待测（M3-4） | ≤ 256 KiB |
| 主线程冷启动（compile+run hello） | 0.57 ms（中位） | ≤ 25 ms |
| Node Worker 启动 + hello | 49 ms | ≤ 500 ms |

“冷启动”定义：`createRuntime({ wasm: bytes, stdout/stderr: sink })`
+ `run()`，包含 `WebAssembly.compile`；先 warmup 1 次，再测 5 次取
中位数。不含 Node 进程启动、不含 npm 安装、不含网络。

预算的判定是**硬闸**：超了就 FAIL，不因为“宿主慢”自动放宽。
宿主差异用 `tests/budget.mjs` 打印实测值，便于定位；只有测试
环境明确不支持时（例如 Chromium 缺失）才 skip，预算本身不 skip。

### 7.9 离线测量方法

`tests/budget.mjs`：

```text
node tests/budget.mjs <repo-root> <build-dir>
```

- 用 `statSync` 读四个 `.wasm` 的大小；
- 用 `createRuntime` + `run` 测 5 次中位数；
- 用 `worker_threads` 测一次启动 + 运行；
- 用 `npm pack --pack-destination <tmp>` 测 tarball 大小；
- 每条打印 `ok:`/`FAIL:`，任一 FAIL 退出 1；
- 不访问网络，不读用户目录，不写除 `<build-dir>/budget/` 以外的
  路径。

## 8. 测试策略

### 8.1 单一门禁

`./tests/run.sh` 仍是唯一验收命令：

- 不访问网络；浏览器腿只连 `127.0.0.1`；
- 结束时打印 `PASS: x64lang M3` 并以 0 退出；任一 FAIL 或非白名单
  skip 都以非 0 退出；
- `skip:` 必须计数并出现在末尾的 `N ok, M skip` 里；
- 现有的 M1 腿 L1–L10、M2 腿 L11–L19 保留，断言不放宽；
- M3 追加 L20–L36；每个 leg 在 `tests/run.sh` 里有编号和注释，
  便于 `grep '^# L2'` 定位；
- 每张任务卡先加自己的窄测；M3-A 把它们接进门禁。

环境变量（都有默认值，CI 之外可跑）：

| 变量 | 默认 | 用途 |
| --- | --- | --- |
| `C6C` | `/media/winger/_dde_data/superc/c6c/build/c6c` | 编译器 |
| `X64LANG_CHROMIUM` | `chromium` / `/usr/bin/chromium` | 浏览器腿 |
| `LOCK` | `/tmp/x64lang-verify.lock` | 串行化 |
| `TMPDIR` | 由 run.sh 设成 `$BUILD/tmp` | 所有临时文件 |

`TMPDIR` 由 run.sh 显式 `mkdir -p` 并导出，避免宿主 `/tmp` 满导致
c6c 短写；新增测试不得硬编码 `/tmp`。

### 8.2 新增测试文件

| 文件 | 内容 |
| --- | --- |
| `tests/m3_hash.sh` | SHA-256 与 build-id 单测 |
| `tests/m3_args.sh` | 初始栈：legacy / native / process |
| `tests/m3_panel.sh` | trap 记录与 `X64TrapError` 字段 |
| `tests/m3_api.sh` | ESM import、argv/env/stdin、流式、错误类 |
| `tests/m3_worker.sh` | Node Worker 与协议/取消 |
| `tests/m3_chromium.sh` | 静态服务器 + headless Chromium |
| `tests/m3_cache.sh` | lift 缓存命中/损坏/build-id |
| `tests/m3_docs.sh` | 文档链接、版本号、`--help` 同步 |
| `tests/budget.mjs` | 体积与冷启动预算 |
| `tests/serve.mjs` | 零依赖静态服务器（§4.8） |
| `tests/browser-runner.html` | 浏览器腿页面 |
| `tests/browser-runner.mjs` | 页面里的 Worker 运行 |
| `tests/fixtures/m3/args.c` | argv/env/stdin 夹具 |
| `tests/fixtures/m3/panel.c` | badop/badcall/smc 夹具 |
| `tests/expected/m3/*` | 期望输出 |

`tests/serve.mjs`、`tests/browser-runner.*` 只由 `m3_chromium.sh`
使用；Chromium 缺失时它们不被加载。

### 8.3 `args` 夹具

`tests/fixtures/m3/args.c` 是静态、无 libc、只走 M1 指令子集的
程序，直接读初始栈：

```c
/* entry: rsp -> argc, argv, envp */
__attribute__((naked, noreturn)) void _start(void) {
    __asm__ volatile(
        "mov %rsp, %rdi\n"
        "call m3_main\n"
        "mov %rax, %rdi\n"
        "mov $60, %eax\n"
        "syscall\n");
}

long m3_main(unsigned long *sp);   /* 返回退出码 */
```

`m3_main` 用 `write(1, ...)` 逐行输出，再 `read(0, ...)` 读一次
stdin，规则：

- 输出 `argc=<n>`、`argv[0..n-1]=<s>`、`env[0..n-1]=<k=v>`；
- 每个字符串按字节写，遇到 NUL 停止；
- 读 stdin 直到 0 或 64 字节；输出 `stdin=<bytes>`，EOF 输出
  `stdin=<eof>`；
- 返回值 0；不调用 libc。

期望输出（`argv=prog alpha beta`、`env FOO=bar`、stdin `ping\n`）：

```text
argc=3
argv[0]=prog
argv[1]=alpha
argv[2]=beta
env[0]=FOO=bar
stdin=ping
```

构建：

```sh
gcc -nostdlib -static -no-pie -O1 -fno-stack-protector \
    -fcf-protection=none -o "$BUILD/m3/args" tests/fixtures/m3/args.c
```

native 运行用 `bash -c 'exec -a prog ./args alpha beta'`，保证
`argv[0]` 是 `prog`；wasm 用 `x64lang` 提升后经 API 运行。
**legacy 模式**（不传 argv/env）另有一条腿：`args` 在 legacy 下
`argc` 读到的仍是 M2 常量 rsp 上的旧内容，M3 不对其做断言，只断言
`rsp` 等于常量且不崩溃（§8.4 L36）。

如果 GCC 的 `-O1` 代码落在 M1 子集之外，允许把 `m3_main` 改成
`.S` 手写；**不允许**放宽提升器或跳过该夹具。

### 8.4 M3 测试腿 L20–L36

| 腿 | 内容 | 判定 |
| --- | --- | --- |
| L20 | `npm pack` 两次，`tar -tzf` 列文件 | 字节相同；无 `src/`/`tests/`/`docs/` |
| L21 | 在临时 `node_modules` 里 `import 'x64lang/api'` | 导出齐全，零依赖 |
| L22 | 主线程 API：argv/env/stdin/sink/捕获 | 输出与期望逐字节相同 |
| L23 | native / legacy / process | native 与 process 同输出 |
| L24 | Node Worker 跑 `args` | 与 L22 byte-identical |
| L25 | Chromium Worker 跑 `args` | 与 L24 byte-identical；缺失才 skip |
| L26 | badop/badcall/smc 的 `X64TrapError` | `where`/`bytes`/`symbol` 精确 |
| L27 | 提升期 badop 带符号 | stderr 含地址、字节、`in <symbol>` |
| L28 | `--notice` / `--help` | 关键行存在；退出 0；stderr 空 |
| L29 | 缓存命中、损坏、build-id 缺失 | `cache=hit/corrupt`；无可计数为 off |
| L30 | 体积 + 冷启动预算 | 全部 ≤ §7.8 数字 |
| L31 | ABI 不匹配 + 旧 IR | 错误可读；旧 IR 仍跑 |
| L32 | 确定性：同一输入跑 3 次 | stdout/stderr/exit 相同 |
| L33 | 负例：argv 为空、NUL、超长、坏 sink | `X64HostError`，无泄漏 |
| L34 | `dispose`/`AbortSignal`/`timeoutMs` | 结果确定；无 pending |
| L35 | package 字段 + LICENSE | private、零依赖、0.4.0-m3 |
| L36 | native 与 legacy 的 rsp 兼容 | legacy == M2 常量；native argc=1 |

L23/L36 的“M2 常量”是 `140737480032256`（`x64_stack_base + x64_stack_size`，即栈顶）。
L36 通过在 `args` 里加一个 `--dump-rsp` 编译分支实现，或在测试里
用 `gdb`/`readelf` 之外的方式？**不引入 gdb**：让 `args.c` 在
`legacy` 下把 `rsp` 十六进制打印到 stdout，测试比对常量。该分支
只读 `%rsp`，不执行 syscall 之外的逻辑，仍在 M1 子集内。

### 8.5 浏览器腿的 skip 规则

- `command -v "$X64LANG_CHROMIUM"` 失败 → `skip:` 并计数；
- 找到可执行文件但 `--version` 失败 → FAIL（装坏不是缺失）；
- CDP 超时、页面异常、结果不匹配 → FAIL；
- 其它 M3 腿不依赖 Chromium，浏览器缺失不影响它们；
- 任何情况下都不 `curl`/`wget` 公网，不加载远程字体/脚本。

### 8.6 末行与计数

`tests/run.sh` 末尾：

```text
PASS: x64lang M3
```

前面一行是 `N ok, M skip`；`M` 只允许来自 Chromium 缺失（L25）和
宿主明确不支持的可选项。M3 完成时，在 Chromium 可用的机器上
`M=0`。

## 9. 失败模式与风险

| 失败 | 触发 | 表现 | 处置 |
| --- | --- | --- | --- |
| argv/env 超限 | 参数过大 | 入口前 exit 1 + 两行诊断 | L33；不截断 |
| 栈预算不足 | 总字节 + 指针块 > 64 KiB | 同上 | 上限在 §2.6 |
| 宿主返回短写 | host bug | `-2` → fail closed | 运行时再断言 |
| 输出无限 | 客户机循环写 | `maxOutputBytes` 触发 | `code='budget'` |
| Worker 崩溃 | OOM/引擎错误 | `error` 事件 → `X64HostError` | `code='worker'` |
| Worker 挂起 | guest 死循环 | 无终端消息 | 默认无超时；测试用 `timeoutMs` |
| ABI 不匹配 | 旧 runtime/新 IR | `code='abi'` | 重建提示 |
| 缓存损坏 | 半写/磁盘错 | `cache='corrupt'`，重建 | 不影响构建 |
| 缓存写失败 | 权限/磁盘满 | 警告 + 继续 | 缓存永不致命 |
| build-id 畸形 | 恶意 ELF | 退回文件 SHA | 不失败 |
| Chromium 缺失 | CI 无浏览器 | L25 skip | 计数，其它腿全跑 |
| 浏览器 MIME 错 | 服务器配置 | module worker 加载失败 | serve.mjs 固定 MIME |
| ESM 解析失败 | `exports` 写错 | import 抛错 | L20/L21 |
| 时区/locale | 测试环境 | 输出差异 | 测试固定 `TZ=UTC`、`LC_ALL=C` |

真实风险按优先级：

1. **GCC 夹具落在指令子集外**：先用 `-O1`/`-O0` 收窄，再改 `.S`；
   不能靠放宽提升器解决。
2. **Chromium CDP 的版本差异**：只用稳定的
   `Target`/`Runtime.evaluate` 子集；失败信息要带 stderr。
3. **Node 版本差异**：`node:worker_threads` 的消息队列与
   `WebSocket` 在 20/22/24 上行为一致；以 24 为验证基线。
4. **缓存把测试变得不确定**：默认关闭；测试显式 `--cache-dir`，
   并在每个用例前清空。
5. **文档与实现漂移**：M3-7 的 `m3_docs.sh` 校验版本号、链接、
   `--help` 行；`docs/wasm.md` 的 import 表以 runtime 为准。

## 10. 任务卡

### 10.1 汇总

| 任务 | 文件所有权 | 依赖 | 验证命令 |
| --- | --- | --- | --- |
| M3-0 | `src/hash.c6`, `src/x64/elf.c6` | 无 | `bash tests/m3_hash.sh` |
| M3-1 | `src/x64/lift.c6`, `wasm/x64_runtime.c` | M3-0 | `bash tests/m3_args.sh` |
| M3-2 | `wasm/x64_runtime.c`, `js/errors.mjs` | M3-1 | `bash tests/m3_panel.sh` |
| M3-3 | `package.json`, `js/*`, `types/*` | M3-1/2 | `bash tests/m3_api.sh` |
| M3-4 | `js/core.mjs`, `js/errors.mjs` | M3-3 | `bash tests/m3_api.sh` |
| M3-5 | `js/worker-*.mjs`, `tests/serve.mjs` | M3-3/4 | `bash tests/m3_worker.sh` |
| M3-6 | `src/main.c6`, `js/cache.mjs` | M3-0/3 | `bash tests/m3_cache.sh` |
| M3-7 | `README.md`, `docs/wasm.md` 等 | 全部 | `bash tests/m3_docs.sh` |
| M3-A | `tests/run.sh`, `tests/fixtures/m3` | 全部 | `./tests/run.sh` |

“文件所有权”是排他写权限：卡片进行中，别人不改这些文件；跨卡
需要的改动在卡里加一行“依赖方接口”，由对应卡的 owner 合并。

### 10.2 各卡

**M3-0 — SHA-256 与 build-id**

- 目标：`src/hash.c6` 的四个函数；`x64.elf` 的
  `has_build_id`/`build_id`；单测覆盖空串、`abc`、边界、NIST 向量、
  畸形 note。
- 不做：缓存键、CLI 参数（M3-6）。
- 验收：`bash tests/m3_hash.sh`；`--stats` 不回归。
- 风险：`u64` 在 wasm32 是 64 位，`size_t` 是 32 位，别混用。

**M3-1 — 初始栈 ABI**

- 目标：`@_start` 调用 `x64_init_stack`；运行时四个 import、
  布局、上限、降级；`createRuntime` 的 argv/env 快照与校验；
  `wasm/host-node.mjs` 传递参数。
- 不做：Worker（M3-5）、trap 面板（M3-2）。
- 验收：`bash tests/m3_args.sh`，含 native/process/legacy 三条。
- 风险：GCC 夹具；先 `-O1`，必要时 `.S`。

**M3-2 — trap 记录与诊断表**

- 目标：144 字节记录、`x64_last_trap`、
  `@x64_diag_fn_*`、`X64TrapError`/面板、badop 追加符号。
- 不做：Worker 序列化（M3-5）。
- 验收：`bash tests/m3_panel.sh`；badop/badcall/smc 三例。
- 风险：符号名转义；截断必须 UTF-8 安全。

**M3-3 — 包表面与核心 API**

- 目标：`package.json`、`js/core.mjs`、`js/api.mjs`、
  `js/node-api.mjs`、`types/*`、`LICENSE`、`NOTICE`、兼容 shim；
  `createRuntime`/`run`/`dispose`/错误类。
- 不做：流式细节（M3-4）、Worker（M3-5）。
- 验收：`bash tests/m3_api.sh` 的 import/选项/默认路径部分。
- 风险：`private:true` 下 `npm pack` 仍可用；`files` 漏文件。

**M3-4 — 流式、上限与取消**

- 目标：sink 类型、捕获/截断、`maxOutputBytes`、
  `AbortSignal`/`timeoutMs`、结果字段。
- 不做：Worker 取消（M3-5 复用）。
- 验收：`bash tests/m3_api.sh` 的流式/负例部分。
- 风险：异步 sink 的 settle 顺序；Node Writable 的 false。

**M3-5 — Worker**

- 目标：协议、`js/worker-api.mjs`、`js/worker-host.mjs`、Node
  工厂、浏览器工厂、`tests/serve.mjs`、CDP 脚本。
- 不做：共享内存、协作取消。
- 验收：`bash tests/m3_worker.sh`；Chromium 可用时
  `bash tests/m3_chromium.sh`。
- 风险：模块 worker 的 MIME/CORS；CDP 超时。

**M3-6 — CLI 与缓存**

- 目标：`--cache-dir`/`--no-cache`/`--notice`、stats 追加、
  lift 缓存、Node wasm 缓存。
- 不做：浏览器 Cache API 的 CLI（只做库内）。
- 验收：`bash tests/m3_cache.sh`；`--notice` 退出 0。
- 风险：manifest 解析越界；缓存写失败不能致命。

**M3-7 — 文档同步**

- 目标：README、`docs/wasm.md`（十个 import、ABI 3、新协议）、
  `docs/design.md` 与 `docs/product.md` 的 M3 口径、`TODO.md`
  勾选、`docs/roadmap.md` 状态。
- 不做：改本设计；本设计只由 ABI 变更驱动。
- 验收：`bash tests/m3_docs.sh`（链接存在、版本号一致、
  `--help` 有 `--notice`）。
- 风险：与并行 worker 的文档改动冲突；只改自己所有权内的段落。

**M3-A — 门禁与预算**

- 目标：`tests/run.sh` 接 L20–L36、`PASS: x64lang M3`、
  fixtures/expected、`tests/budget.mjs`、TMPDIR、skip 计数。
- 不做：放宽既有 L1–L19。
- 验收：`./tests/run.sh` 末行 `PASS: x64lang M3`。
- 风险：Chromium 环境；预算数字随宿主抖动。

### 10.3 里程碑出口清单

- [ ] `./tests/run.sh` 末行 `PASS: x64lang M3`，Chromium 可用时
      `M=0`。
- [ ] `npm pack` 解包后 `import 'x64lang/api'` 成功，零依赖。
- [ ] Node 主线程、Node Worker、Chromium Worker 的 `args` 输出
      逐字节相同。
- [ ] badop/badcall/smc 的 `where`/`bytes`/`symbol` 全非空且正确。
- [ ] legacy 模式 `rsp == 140737480032256`，M1/M2 夹具输出不变。
- [ ] 缓存命中/损坏/缺失三态有测试；缓存写失败不影响构建。
- [ ] 体积/冷启动全部 ≤ §7.8 预算。
- [ ] `--notice`/`--help`/`--version` 一致；LICENSE/NOTICE 存在。
- [ ] `docs/wasm.md` 的 import 表 = runtime 的十个；README 的
      API 示例可复制运行。

## 11. 兼容性契约

### 11.1 保证

1. **M1/M2 的 `.ll` 仍可被 M3 运行时执行**：新运行时的旧路径
   只要求原有六个 import；`x64_init_stack` 未被旧 IR 调用。
2. **M1/M2 的 CLI 仍可用**：位置参数、`--lib`、`--lib-path`、
   `--lift-all`、`--dump-ir`、`--dump-symbols`、`--stats`、
   `--help`、`--version` 的既有行为不变；`--notice` 是新增。
3. **既有夹具输出不变**：M3 打开进程接口之前，`rsp` 常量、初始
   `rflags`、窗口、syscall、stderr 行都不变；L23/L36 钉住。
4. **旧 JS 调用仍可用**：`createRuntime` async、`run()` 返回
   `exitCode`、`X64Exit` 导出、默认 sink/stdin 行为不变。
5. **web 兼容 shim 仍在**：`wasm/host-node.mjs`、
   `wasm/host-worker.mjs` 继续导出旧名字。

### 11.2 允许的变化

- `run()` 结果**增加**字段；解构旧字段不受影响。
- `Runtime` 增加 `dispose`；不调用也能跑。
- `package.json` 出现；仓库根多 `LICENSE`/`NOTICE`。
- `--stats` 行**追加** `cache=`/`build_id=`；旧字段位置不变。
- `--help` 增加一行；`--version` 变为 `0.4.0-m3`。
- `badop` 的 stderr 追加 ` in <symbol>`；地址/字节前缀不变。
- IR 末尾多出 `@x64_program_abi`、`@x64_diag_fn_*`；旧消费者
  忽略未知符号即可。

### 11.3 版本策略

- `0.4.0-m3`：本设计冻结。
- 之后的 ABI 4 必须在 `docs/` 新增设计，不改本文；运行时
  `X64_ABI_VERSION` 与 `@x64_program_abi` 同步递增。
- **不承诺**“M3 的 `.wasm` 能被 M2 的 runtime 执行”（§1.3）。
- 包的 semver：prerelease 期间可以破坏；`0.4.0` 正式版之后，
  破坏 `createRuntime`/`run` 必须升 minor。

## 12. 风险与未决问题

| 问题 | 现状 | M3 的决定 |
| --- | --- | --- |
| npm 包名 `x64lang` 是否被占 | 未查（离线） | 本地占位；发布前再定 |
| 许可证选哪个 | 有 MIT 头，无 LICENSE | M3-4 定；notice 读 LICENSE |
| 浏览器 Cache API 的配额 | 未测 | 命中失败/配额错 → 不缓存，不报错 |
| Worker 模块的 Node 20 行为 | 未测 | 以 24 为基线；20 只要求 `type:module` |
| `wasm/host-*.mjs` 何时移除 | 兼容期 | M4 再评估，M3 保留 |
| 诊断表体积 | 512 函数上限 | < 32 KiB；超限在提升期报错 |
| `maxOutputBytes` 默认 64 MiB | 拍定 | 可按宿主调；测试显式设小值 |
| `--notice` 的 `<ID>` | 依赖 LICENSE | L35 校验一致；无 LICENSE 则 FAIL |
| 浏览器最小版本 | Chromium 110+ | 不做 polyfill |
| 缓存并发写 | 未处理 | 原子 rename；并发写同一键允许后者覆盖 |

真正未决的只有两个，其余是实施细节：

1. **包名**：M3 不发布，`x64lang` 只是占位；若发布前被占，改名
   只影响 `package.json` 与文档，不影响 API。
2. **许可证**：M3-4 必须落地 `LICENSE`；在那之前，`--notice` 的
   `<ID>` 不能硬编码。M3 的验收以“LICENSE 存在且与
   package.json/notice 一致”为准，不规定具体许可证。

## 附录 A：ABI 3 符号表

提升器发射（每个程序）：

| 符号 | 类型 | 说明 |
| --- | --- | --- |
| `@x64_program_abi` | 函数，返回 i64 | 常量 3 |
| `@x64_diag_fn_count` | global i64 | 函数数 |
| `@x64_diag_fn_addr` | global [n x i64] | 绝对地址 |
| `@x64_diag_fn_size` | global [n x i64] | 字节大小 |
| `@x64_diag_fn_name` | global [n x ptr] | NUL 结尾名字 |

运行时定义/导出：

| 符号 | 类型 | 说明 |
| --- | --- | --- |
| `x64_init_stack` | `u64 (void)` | 返回新 rsp |
| `x64_runtime_abi` | `i64 (void)` | 常量 3 |
| `x64_last_trap` | `u64 (void)` | 宿主指针，144 字节 |
| `_start` | `i64 (void)` | 既有 |
| memory | 线性内存 | 既有 |

wasm import（`env`，ABI 3 共十个）：

| # | 符号 | 签名 | 来源 |
| --- | --- | --- | --- |
| 1 | `__x64_host_fd_write` | `i32(i32,i32,i32)` | M1 |
| 2 | `__x64_host_fd_read` | `i32(i32,i32,i32)` | M1 |
| 3 | `__x64_host_fd_close` | `i32(i32,i32)` | M1 |
| 4 | `__x64_host_clock_gettime` | `i32(i32,i32,i32)` | M1 |
| 5 | `__x64_host_getpid` | `i32()` | M1 |
| 6 | `__x64_host_exit` | `void(i32)` | M1 |
| 7 | `__x64_host_argc` | `i32()` | M3 |
| 8 | `__x64_host_envc` | `i32()` | M3 |
| 9 | `__x64_host_arg` | `i32(i32,i32,i32)` | M3 |
| 10 | `__x64_host_env` | `i32(i32,i32,i32)` | M3 |

## 附录 B：初始栈常数

| 名称 | 值 |
| --- | --- |
| `x64_stack_base` | `0x7fffff010000` |
| `x64_stack_size` | `0x800000`（8 MiB） |
| 栈顶 | `0x7fffff810000` |
| legacy rsp | `0x7fffff810000`（`140737480032256`） |
| `X64_ARGV_MAX` | 256 |
| `X64_ENVC_MAX` | 256 |
| `X64_ARG_ONE_MAX` | 8192 字节 |
| `X64_ARG_BYTES_MAX` | 49152 字节 |
| `X64_PROC_BLOCK_MAX` | 4296 字节 |
| 指针块字数（max） | `1+256+1+256+1+22 = 537` |
| auxv 对 | 11（完整列表见 §2.3） |
| `AT_RANDOM` 值 | `0x06002100`（rt 窗口，16 字节；确定性，非密码学随机） |
| 对齐 | 16 字节 |

## 附录 C：Worker 错误 JSON

```json
{
  "name": "X64TrapError",
  "kind": "trap",
  "message": "undefined instruction at 0x0000000000401000 (reason 3)",
  "where": "0x0000000000401000",
  "reason": 3,
  "addr": null,
  "value": null,
  "bytes": "0f0b",
  "symbol": "_start",
  "module": "badop",
  "offset": 0,
  "exitCode": 132
}
```

```json
{
  "name": "X64HostError",
  "code": "worker",
  "message": "worker exited before sending a terminal message",
  "exitCode": 1
}
```

`bytes` 为空串表示不可用；`where`/`addr`/`value` 为 null 表示
不适用。主线程不信任这些字段：`bytes` 最多 16 字节，`where`
超过 2^53 或非 16 位 hex 时置 null，`symbol` 超过 64 字节截断。
