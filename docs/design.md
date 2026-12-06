# 设计

## 1. 定位

把 x86-64 机器码当作 LLVM 的一门“源语言”：一门没有文法、没有类型、指令变长、
语义由 CPU 手册定义的源语言。前端 `x64lang` 的职责不是“反编译成好看的 C”，
而是**忠实地把一段二进制变成 LLVM 能继续优化的 IR**，让 LLVM 去承担它最擅长
的部分：目标选择、寄存器分配、指令选择、链接。

因此前端要自己做四件事，一件都不能省：

1. **读**：ELF 结构，全部有界读取，坏输入给结构化错误而不是段错误；
2. **解码**：逐条指令的编码长度与操作数（REX、ModRM/SIB、disp/imm）；
3. **恢复**：基本块与跳转边，客户机寄存器/标志/内存的可观测状态；
4. **翻译**：每条指令 → IR；系统调用 → 运行时调用；走出已知代码 → trap。

## 2. 流水线

```
   ELF 文件
      │  x64.elf       解析头/程序头/节/符号表，建立 image_base/image_size
      ▼
   Elf{segs,secs,syms,entry}
      │  x64.lift      从入口做可达集发现（直接 call 闭包）
      ▼
   可达函数集合
      │  x64.decode    每条指令 → Insn{mnem, dst, src, len, raw}
      ▼
   Insn[]（一个函数内的全部指令）
      │  x64.lower     逐条指令 → IR；x64.machine 提供状态/flags/内存辅助
      ▼
   x64.ir 缓冲（LLVM IR 文本）
      │  clang / wasm-ld（scripts/build-wasm.sh）
      ▼
   可执行文件 / .wasm / .o
```

模块划分刻意让“字节层事实”和“语义”分离：`x64.decode` 不知道寄存器有宽度、
不知道 flags 怎么算；`x64.machine` 不知道 ModRM 怎么编码；`x64.lower` 只知道
“这条指令怎么发射 IR”。解码器的单元测试因此只断言长度和操作数
（`48 8d 35 f4 0f 00 00` 必须是 7 字节、RIP+0xff4），提升器的测试断言 IR 形状
（有 `@_start`、有 `@__x64_syscall` 调用边）。

| 模块 | 职责 | 不做什么 |
| --- | --- | --- |
| `x64.types` | 定宽整数名、GPR 编号、RFLAGS 位 | 不含逻辑 |
| `x64.diag` | 一行诊断：`what at 0x… [bytes]` | 不分配、不抛错 |
| `x64.elf` | ELF64 读取与校验，符号查询 | 不解释指令 |
| `x64.decode` | 指令编码 → `Insn` | 不解释语义 |
| `x64.ir` | IR 文本缓冲、零分配格式化 | 不知道 x86 |
| `x64.machine` | `Lifter`/`Frame`/`Func`，状态/flags/内存 IR 辅助 | 不决定指令语义 |
| `x64.lower` | 每条指令的状态转移（flags 规则调用 machine） | 不碰文件与命令行 |
| `x64.lift` | 可达集发现、leader 分析、模块级发射 | 不碰文件与命令行 |
| `main.c6` | 命令行、错误汇报、写文件 | 不含提升逻辑 |

### 2.1 M1 已实现形态（as built）

M1 的闭环是 **ELF → 解码 → CFG → LLVM IR → clang/wasm-ld**，全部命令都是
真实文件、真实工具链：

- **一个程序 = 一个 LLVM 模块**。从 ELF 入口出发，只解码直接 `call` 闭包里的
  函数；不可达的 `STT_FUNC` 不看、不发射。`@_start` 是唯一导出入口；
- **模块拆分**：`x64.machine`（状态、flags、内存、`x64_addr`/`x64_check_range`
  所需辅助）、`x64.lower`（逐指令语义）、`x64.lift`（可达集、leader、模块）；
  导入图是 `lift -> lower -> machine`，无环；
- **运行时与宿主**在 `wasm/`：`x64_runtime.c` 一份源码编到 wasm32 和 native；
  M1 的 `host-node.mjs`/`host-worker.mjs` 提供同样六个 `env` import（M3 起
  实现移到 `js/`，这两个路径只做兼容 re-export，见 §2.3）；
- **构建**由 `scripts/build-wasm.sh` 完成：`x64lang` 只写 `.ll`，脚本负责
  `clang --target=wasm32` + `wasm-ld`（或 native 参考链接）并写 sha256；
- **错误与诊断**：提升期错误带客户机地址 + 原始字节，`x64lang:` 前缀，退出 1；
  用法错误退出 2；地址越界是运行期 trap（退出 134）；guest trap 退出 132。
  失败不留下半截 `.ll`；
- **测试策略**：`tests/run.sh` 跑夹具的 native 参考、wasm32/Node 真实运行和
  逐字节比较；`tests/insns.sh` 用 `tests/fixtures/insns.c` 做 59 条记录的指令
  语义差分（并覆盖 #DE、`ud2`/`int3` 的 trap 路径）；`tests/wasm_runtime.sh`
  用 mock 模块自测 runtime 和宿主；`tests/host_worker_smoke.mjs` 自测 Worker
  消息协议。所有比较都是真实执行结果，不检查“期望文本”。

### 2.2 M2 已实现形态（as built）

M2 把 §2.1 的“入口 + 直接 call 闭包”扩成**一个程序 = 一个 LLVM 模块**的
多 DSO 程序模型；§7 保留 M0 的目标形态原文，口径差异见 §7.4。要点：

- 输出仍是一个 LLVM 模块：模块窗口、`%x64.state`、`@_start`、dispatcher
  各一份；函数名在单模块时保持 `x64_<addr>_<name>`，多模块时变成
  `x64_m<id>_<addr>_<name>`；
- 提升种子 = 入口 + 每个模块有长度的导出 `STT_FUNC` + init/fini 指向的函数
  + `--lift-all` 的全部有长度 `STT_FUNC`，再按直接 `call` 扩展；
- 直接跨模块 `call` 解析成对定义模块 `define` 的调用；`call *r/m`/`jmp *r/m`
  走 `@__x64_call`；未知目标 trap（reason 4），没有解释器回退；
- 客户机 store 走 `@x64_store_addr`，写可执行字节时 `@__x64_smc` trap；
- `dlopen` 是闭集，失败返回 0 + `dlerror`；模块元数据与导出表由提升器发射。
  细节见 `docs/m2-design.md` 与 `docs/semantics.md` §12。

### 2.3 M3 已实现形态（as built）

M3（`0.4.0-m3`）把“能跑”补成“能交付”，但**没有改任何 guest 语义**：M1 的窗口/trap/
syscall 与 M2 的多模块/重定位/闭集 `dlopen`/SMC 全部保留。冻结契约是
`docs/m3-design.md`；实现分成三块：

- **公开面在 JS，不在 wasm 里**。wasm 仍只导出 `_start` 与 memory，另加
  ABI 3 的三个诊断/版本导出；Node/browser 的 API 不进入客户机 ABI。
  `js/api.mjs` 是公开入口（`createRuntime`、`createWorkerRuntime`、两个
  Worker 工厂、`workerUrl`、三个错误类）；`js/core.mjs` 是 DOM-free/
  Node-free 核心（选项校验、wasm 读取、run 循环、sink/捕获）；
  `js/node-api.mjs` 只在 Node 主线程惰性加载 `node:fs`/worker_threads；
  `js/worker-api.mjs` 与 `js/worker-host.mjs` 是同一协议的两端；
  `js/cache.mjs` 是显式 Node wasm 缓存；`js/errors.mjs` 负责 trap 记录与
  面板。`wasm/host-node.mjs`、`wasm/host-worker.mjs` 保留为只 re-export 的
  兼容 shim。
- **ABI 3 只加三件与 guest 有关的事**：`@_start` 的硬编码 `rsp` 换成
  `call i64 @x64_init_stack()`（Linux 形状的 argv/env 初始栈，没有
  argv/env 时返回 M2 常量且不写字节）；运行时写 144 字节冻结 trap 记录并
  导出 `x64_last_trap`/`x64_last_trap_module`/`x64_last_trap_offset`；提升器
  发射 `@x64_program_abi()`（返回 3）与 `@x64_diag_fn_*` 诊断函数表。宿主在
  `_start` 前比较 `x64_program_abi`/`x64_runtime_abi`，2/2、2/3、3/3 允许，
  3/2 及其它组合是 `X64HostError(code='abi')`。
- **宿主层是流式、可取消、可缓存的两级结构**：`createRuntime` 一次性快照
  argv/env，`run()` 把每次 guest write 变成一次 sink 调用并同时捕获
  （`captureLimit`），`maxOutputBytes` 是硬闸；`signal`/`timeoutMs` 在主线程
  只在 host import 边界检查，Worker 则 `terminate()` 硬终止。Worker 协议
  只有 `run`/`dispose`/`stdout`/`stderr`/`exit`/`error` 六种消息，字节转移、
  无共享内存；Node 与浏览器共用同一份核心与同一组字节结果。
- **缓存与诊断是产品能力，不是语义捷径**：CLI 的 lift 缓存键由 build-id
  （或文件 SHA-256）+ 提升选项 + 工具版本组成，写 manifest 并校验 IR 的
  SHA-256；Node wasm 缓存只在显式 `cacheDir` 下启用；浏览器 Cache API
  **未实现**（进程内 Map 而已）。`--notice` 输出 MIT 来源/限制/不绕过授权
  的声明；`X64TrapError` 把 `where`/`reason`/`bytes`/`symbol`/`module`/
  `offset` 暴露给 JS，同时 stderr 的 M1/M2 稳定行逐字节不变。
- **验收**：M3 的窄测（`tests/m3_*.sh`）覆盖 ABI 3、API、流式、Worker、
  Chromium 一致性、两级缓存和 `--notice`；`tests/run.sh` 的 L20–L36 已接入，
  末行是 `PASS: x64lang M3`（M3-A `0fc0105`；本机 225 ok / 1 skip）。

## 3. 状态模型

客户机的 CPU 状态是一个显式聚合，住在 `@_start` 的 alloca 里：

```llvm
%x64.state = type { [16 x i64], i64, i64, i64, i64,
                    [16 x i128], [8 x i128], i64, i64, i64, i64 }
; gpr[16], rip, rflags, fs_base, gs_base, xmm[16],
; x87 data[8] (80-bit encodings), x87 status / control / tag words,
; MXCSR (32-bit word, reset 0x1f80; docs/semantics.md 2.12.1)
```

- **寄存器**：每次读都是 `getelementptr` + `load`，每次写都是 `store`。
  32 位写入按 x86-64 语义清零高 32 位（`and 0xffffffff` 后整体存 i64）；
  8/16 位写入读改写合并。LLVM 可以把这些 load/store 提到寄存器里，也能在
  调试时被解释器观察——状态是真的，不是“假装”。
- **RIP**：每个基本块入口写一次当前地址，用于诊断与 trap 定位；RIP 相对寻址
  在 `lea`/内存操作数里用静态已知的下一条指令地址计算，不依赖这个字段。
- **RFLAGS**：`add/sub/cmp/test/and/or/xor/inc/dec` 之后显式计算
  CF/PF/ZF/SF/OF 并合并进 rflags（AF 与 DF/IF 继承入口值，子集里没人读它们，
  `lahf`/`pushf` 直接拒绝）。移位、`mul/imul`、`div/idiv` 的 flags 规则见
  `docs/semantics.md` §3；`jcc` 再把位取出来做条件分支。
- **SSE 与 x87**：`xmm[16]` 是 i128 槽；`x87` 的 8 个数据寄存器也存 80 位
  编码本身（i128，低 80 位有效），加上状态字/控制字/标记字三个 16 位字。
  x87 的 TOP 在状态字 bit 11–13，标记字按物理寄存器顺序 2 位一组，所以
  “栈”是真的按 TOP 索引的。语义、掩码与已记录的差距见
  `docs/semantics.md` §2.12；`fxst`/`fxrstor` 之类只在本子集实测出现的
  形式才建模，其余按名字拒绝，不做 SSE 近似。
- **内存**：四个全局窗口 `@x64_mem`（ELF 映像，基址 `image_base`）、
  `@x64_stack`（8 MiB，基址 `0x7fffff010000`）、`@x64_heap`（4 MiB，基址
  `0x4000000`）与 `@x64_mmap`（16 MiB，基址 `0x5000000`）。M2 起另有模块
  窗口与 `@x64_rt`（见 `docs/semantics.md` §6）。所有客户机访存都
  经过 `@x64_addr(i64, i64) -> ptr`（地址 + 访问宽度）：窗口依次判定，
  都不命中就 `@__x64_bad_addr` + `unreachable`。系统调用缓冲区另走
  `@x64_check_range(i64, i64)`（`len == 0` 合法）。布局常量以
  `@x64_*_base` 与 `@x64_*_size` 全局发射，运行时读它们而不是重复数字。越界是
  **被诊断的 trap**，不是宿主段错误。
- **初始栈（M3）**：`@_start` 不再把 `rsp` 写死，而是 `call i64
  @x64_init_stack()`。运行时有 argv/env 时按 Linux 形状写 `argc`/`argv`/
  `envp` 与五个固定 auxv 项（含指向 rt 窗口 16 个确定性字节的
  `AT_RANDOM`）并返回对齐后的新 `rsp`；没有 argv/env 时返回
  M2 常量 `x64_stack_base + x64_stack_size` 且不写任何栈字节。M3 的进程
  接口因此是**显式 opt-in**，旧夹具输出逐字节不变。

客户机内存是**外部可变**的（运行时、未来的 `dlopen`/JIT 都可能改它），
所以每一处客户机 load/store 都是 `load volatile`/`store volatile`，这是
`docs/coding-style.md` §7/§10 的硬要求，不是优化提示。两条理由同时成立：

1. `@x64_addr` 是导出函数，它把指向四个窗口的指针交给外部，在 LLVM 看来
   指针逃逸了；
2. `volatile` 保证即使指针没逃逸，优化器也不能把客户机访存合并、重排或删掉。

**别让优化器把“没有副作用”的客户机代码整段折掉**——这是 M0 之前可行性研究
里最硬的一条教训（研究原文未随仓库迁入，结论保留在此）。寄存器之间的纯计算
循环仍然允许被折叠（例如 `sumloop` 的加法链），这没有语义损失：可观测行为
只有系统调用与退出码。`tests/run.sh` 会断言 `aluops.ll` 里同时存在
`load volatile i64` 与 `store volatile i64`。

## 4. CFG 恢复

可达集里的每个函数 = 一个带长度的 `STT_FUNC` 符号区间 `[addr, addr+size)`。
从入口开始只解码直接 `call` 闭包里的函数；不可达的符号不进入这个循环，所以
死代码里的未支持字节不会阻塞提升，可达代码里的未支持字节仍是硬错误。

1. **解码全部指令**，任何一条越过函数末尾都是错误（不猜填充）。
2. **标 leader**：函数首地址；每条 `jcc` 的目标与落空地址；每条 `jmp` 的目标；
   终结指令（`jmp/jcc/ret/ret imm16/ud2/int3`）之后的那条（死代码也必须是
   块起点，否则 LLVM 不允许）。
3. **发块**：遇到 leader 就开新块；上一块没有终结符时补一条落到新块的
   `br`。块尾遇到 `jmp` → `br`，`jcc` → `br i1`，`ret`/`ret imm16` →
   `ret void`。
4. 函数末尾没有终结符（例如最后一条是 `syscall`）时，发
   `call @__x64_trap(addr, 1)` + `unreachable`：走出已提升的代码是硬语义错误，
   不是“随便返回”。

跳转目标必须落在本函数内、且正好是某条指令的起始地址，否则报
`branch target is outside this function at 0x… [bytes]`。

## 5. 调用约定映射（已记录的偏差）

`call rel32` → `call void @x64_<addr>_<name>(ptr %st)`；`ret` → `ret void`。客户机
的 `rsp` **不**因为调用而减 8，返回地址也不进客户机栈。理由：M1 仍只有直接
调用，一条 LLVM 调用边足以表达；这样 `ret` 不需要动态 dispatcher。

代价，写清楚：读自己返回地址的代码（栈回溯、`__builtin_return_address`、
把返回地址当数据用的 thunk）在 M1/M2 下不正确。`push/pop` 仍然用真实的
客户机栈，所以 `sumloop` 的 `push %rbx` 与局部变量访问是忠实的。M2 只补了
间接/跨模块 dispatcher（§7.4），**没有**实现“压返回地址”；后者仍未做。
后续里程碑已经补上这个模型：现在 `call`/`ret` 真的压/弹客户机返回地址，
细节见 `docs/semantics.md` §5。

`@_start` 是唯一导出入口（`define i64 @_start() #0`），返回客户机 `rax`，并带
`attributes #0 = { "stackrealign" }`：native 宿主用 `-Wl,-e,_start` 直接进入
一个 C 函数，内核给的 `rsp` 是 16 字节对齐，而 SysV 的调用帧约定是 8 mod 16；
`stackrealign` 让 LLVM 在入口先重整栈。wasm32 没有这个入口约定，属性无害。
宿主读取 `_start` 的返回值时取低 8 位作为退出码。

## 6. 错误模型

- 每个模块自带 `enum Error`，`OK = 0`，其余显式写成从 1 开始的模块内序号；
  c6c 把序号映射进**定义模块专属**的区间（`x64.elf.IO = 77336577`、
  `x64.lift.OOM = 19116033`），所以 1 号成员在不同模块里不冲突——这就是
  “每个模块一个错误码段”，由编译器保证。比较一律用符号
  （`ex.id == (int)x64.elf.TRUNCATED`），绝不写数字字面量。
  `err(id, msg)` 带 id 与一行文本，**文本才是跨模块稳定的契约**。
- 段号是规范的一部分：新模块取下一个空闲段；新错误码**追加在枚举末尾**
  （插在中间会让既有成员的序号平移）。这两条由 `x64.lift` 的测试
  “错误码段跨模块不重叠，且模块内序号连续”守着：它断言
  `x64.elf.TRUNCATED == x64.elf.IO + 1`、`x64.lift.BAD_SYM == x64.lift.OOM + 11`，
  且不同模块的同号成员不相等。
- 与 `docs/coding-style.md` §5.2 的差异（有意为之，记录在 §9）：该节举例说
  “在 `diag.c6` 集中定义”，实际实现是**每模块一个 `enum Error`**；集中的是
  段号约定与上面那条测试，而不是一个全局枚举。理由：c6c 的错误 id 编码
  以**定义模块**为基准，把全部代码塞进一个枚举反而会让多个模块共用一段，
  失去“按模块定位故障”的能力。
- 所有诊断都过 `x64.diag`，格式统一：
  `unsupported opcode at 0x0000000000401000 [06]`、
  `call target is not a lifted function entry at 0x… [e8 …]`。M3 起 badop
  追加 ` in <symbol>`（既有 grep 只匹配地址与字节，不受影响）。
- **M3 的结构化 trap（as built）**：运行时在 `__x64_trap`/`__x64_bad_addr`/
  `__x64_smc` 里填一份 144 字节冻结记录（magic/version/kind/where/addr/
  value/nbytes/name_len/bytes[16]/name[64]），由 `x64_last_trap()` 返回宿主
  指针，另有两个标量 `x64_last_trap_module()`/`x64_last_trap_offset()`；
  提升器发射 `@x64_diag_fn_{count,addr,size,name}` 供运行时查函数名。
  JS 用 `X64TrapError` 暴露 `kind`/`where`/`reason`/`addr`/`value`/`bytes`/
  `symbol`/`module`/`offset`/`exitCode` 与多行 `panel`。stderr 的 M1/M2
  稳定行**不追加**字节/符号，避免既有逐字节比较变红。
- **M3 的宿主错误**：`X64HostError` 覆盖“不是 guest 自己退出”的失败，
  `code` 是 `options/wasm/link/host/worker/aborted/timeout/budget/cache/abi/
  disposed` 之一；`X64Exit` 仍是 guest `exit` 的内部异常。CLI 的 `--notice`
  打印 MIT 来源/限制/不绕过授权的声明并退出 0；`--help` 列出 `--notice`、
  `--cache-dir`、`--no-cache`。
- CLI 的 `--dump-ir` 把成功提升的 IR 打到 stdout；`--stats` 在 stderr 打
  `x64lang: stats functions=N instructions=M syscalls=K traps=T modules=N
  relocs=R exports=E dispatcher=D`。失败不打印 stats，也不写输出文件。
  M3 的缓存启用时追加 `cache=miss|hit|corrupt` 与 `build_id=...`；不用缓存
  时这一行与 M2 逐字节一致。
- 可失败函数**不返回聚合**（见 `docs/coding-style.md` 的 c6c 规避一节），
  用出参 + `T!error`。
- CLI 只在整份提升成功后才写文件：失败的提升不会留下半个 `.ll`。

## 7. 动态库与多模块（M0 目标形态；M2 起以 §7.4 为准）

> 状态：本节保留 M0 时代的目标形态原文；**M2 起**的实际口径见 §7.4。

目标形态：**一个 ELF/DSO = 一个 LLVM 模块**，动态库之间的调用就是模块之间的
调用，由 LLVM 链接器（或我们的模块合并器）拼接。

### 7.1 映射关系

| 目标文件概念 | LLVM 侧 |
| --- | --- |
| 可执行文件 / `libfoo.so` | 一个 `Module`（独立的 `%x64.state` 使用方） |
| 导出的 `STT_FUNC` | `define` + 外部可见（并记录 `st_value`/`st_size`） |
| 导入的 `STT_FUNC`（`UND`） | `declare`，名字带上“来自哪个 DSO”以消歧 |
| 导出数据对象 | `global`（大小取 `st_size`） |
| `.init_array` / `.fini_array` | 模块级初始化函数列表，由 loader 依次调用 |

**M2 起**：第一行改为“一个程序 = 一个 LLVM 模块”（§7.4 第 1 行）；
其余映射关系不变，但导入/导出统一在同一条 IR 里按模块 id 消歧。

### 7.2 需要的新接口

- **符号表 / 符号解析**：`{dso, name, value, size, bind, type}` 的全局视图；
  同名符号按 ELF 的查找顺序（主可执行文件 → 依赖序）解析，`RTLD_LOCAL` 不进
  全局视图。
- **重定位**：`R_X86_64_*` 里 M2 必须先支持 `RELATIVE`、`GLOB_DAT`、
  `JUMP_SLOT`、`64`、`PC32`、`PLT32`。静态链接阶段（M1）可以直接在 IR 里把
  引用改成目标模块的 `define`；**M2 起**也直接解析到定义地址，GOT 只保留
  数据形状（§7.4 第 2 行）。
- **GOT / PLT**：作为客户机数据区的一部分分配（GOT 槽里放客户机地址）。
  **M2 起**：不再提升 `PLT` stub，`PLT32`/`PC32` 直接解析成对定义的调用；
  dispatcher 只服务 `call *r/m`/`jmp *r/m`，未知目标一律 trap（reason 4），
  没有解释器回退（§7.4 第 2、3 行）。
- **动态加载器**：`dlopen`/`dlsym`/`dlclose` 是**运行时**行为，静态提升无法
  预知。**M2 起**：`dlopen` 是闭集（只打开提升期见过的库），接口是
  `i64 @__x64_dlopen(i64 path, i64 flags)`；失败返回 0，错误走 `dlerror`
  （§7.4 第 4 行）。
- **TLS**：`R_X86_64_TLSGD/TLSIE/TPOFF*` 与 `%fs` 段寻址。**M2 未实现**：TLS
  重定位是提升期硬错误（`TLS is not supported in M2`）；客户机 TCB 仍是后续
  工作，本文不承诺其排期。
- **`init_array`**：模块加载后按序调用。**M2 起**由 `@x64_init_module(id)` 的
  `switch` 承担，启动期 `@x64_init_program` 与 `dlopen` 的 0→1 共用它。
- **`dlopen` / JIT / 自修改代码**：这三者都要求“运行中产生新代码”。
  M2 的选择是**硬失败**：改可执行字节 → `@__x64_smc` 诊断 + 退出 132；
  未知间接目标 → reason 4 trap。解释器/JIT 不在 M2，也不在本文的 M2
  契约里（§7.4 第 3 行）。

### 7.3 为什么当时不先做（历史）

多模块会引入重定位与符号解析；先有 M0/M1 的“单模块、静态、直接调用”闭环，
才能保证后面每一步都有可运行的验收，而不是先搭一个大而空的多模块框架。
M2 已按 §7.4 落地，这段保留为当时的排序理由。

### 7.4 M2 起：与本节目标形态的差异（`docs/m2-design.md` §0.5）

| design.md 的说法 | M2 起 | 理由 |
| --- | --- | --- |
| 一个 DSO = 一个 LLVM 模块 | 一个程序 = 一个 LLVM 模块 | 状态/窗口/入口一份 |
| PLT 桩提升成读 GOT 跳转 | 不提升 PLT；`call foo@plt` 直接调用定义 | 见 §6.2 |
| 未知间接目标 | 一律 trap（reason 4） | 无解释器，回退会伪造语义 |
| `__x64_dlopen` 失败返负 errno | 返回 0 + `dlerror` | 无 TLS，无 per-thread errno |
| （未规定提升范围） | 入口+有长度导出FUNC+init/fini+`--lift-all`+可达 | §4.6 |

GOT 的**数据形状**仍然保留（§7.2 的那半句成立），只是 PLT 的**代码形状**
不保留。§7.1 的“一个 DSO 一个 LLVM 模块”自 M2 起被 §7.4 替代。

## 8. C6 用法要点

- 一个 `.c6` 文件 = 一个 `module`，模块名 = 相对 `src/` 的路径（`x64/elf.c6`
  → `module x64.elf;`）；`import x64.elf;` 只共享声明，代码仍需逐个文件编译。
- 失败路径用 `T!error` + `return err(id, msg)`，调用方 `try` 或
  `catch ex { … }`（catch 块必须以 `return`/`err`/`goto` 结束）。
- 清理用 `defer` / `errdefer`：`x64.elf.parse_into` 用
  `errdefer release(e)` 保证失败路径不泄漏输入缓冲。
- 字节视图是 `u8[:]` 切片，遍历用 `foreach`（**必须带大括号**）。
- 状态查询用元组返回 `(bool, u64)`，不用出参；但**可失败的函数不返回聚合**，
  见下一条。
- 生成 IR 的行用零分配 `f".."` 插值拼装，片段来自 `x64.ir.ref_*`（内部是
  16 槽环，同一行里多个片段互不覆盖）。

### 8.1 对 c6c 0.6.7 的规避

1. **可失败函数不要返回结构体**。`T v = try f();` 在 `f` 走错误路径时，c6c
   先把返回值当指针复制（`rep movsb` 从空指针读），直接段错误。所以
   `x64.elf.parse_into`/`load` 都是“填出参 + `T!error`”，而不是
   `Elf!error load(...)`。同理，`Instruction` 用 `Insn *out`。
2. **无符号类型不要用 `x /= 10`**。c6c 会把复合赋值编译成**有符号**除法
   （`0xffffffffffffffff /= 10` 得 0），写成 `x = x / 10` 就正确；
   `x % 10` 没有问题。`x64.ir` 的十进制格式化因此用显式赋值。
3. **`catch` 体必须以 `return`/`err`/`goto` 结尾**（`void` 函数也一样）。
   `x64.elf` 的空文件/目录测试因此在重建后的 c6c 下改成 catch 体内显式
   `goto`/`return`，否则编译直接报错。
4. **`-test` 的注册表固定为 512 项**，而 `import` 会文本重放依赖闭包的测试
   块。`x64.lift` 因此不再直接 import `decode`/`ir`（经 `machine`/`lower` 间接
   内联）；M2 起测试改为逐模块调用 `c6c -test`，避免
   一个进程超过 512 项被静默截断。完整命令与计数见 `tests/run.sh` 与
   `docs/m1-design.md` §11。

以上都写进了 `docs/coding-style.md`（§15 的“c6c 0.6.7 已知问题”），
避免后来人再踩。

## 9. 与本仓库规范的对应关系

`docs/coding-style.md` 是强制规范；本实现的自查结果：

| 规范条目 | 落地方式 |
| --- | --- |
| §1.1 一个文件一个模块、模块名=路径 | 9 个 `module x64.*` 文件加 `module hash` |
| §1.2 文件头 SPDX + 路径 | 每个 `.c6` 前两行固定为 SPDX 与 `src/… — 用途` |
| §3 行宽 ≤ 100 | `awk 'length > 100'` 在 `src/` 下为 0 行 |
| §4 显式宽度整数 | `u8/u16/u32/u64/i64/bool`，地址/偏移一律 `u64` |
| §5 `T!error` / `err` / `try` / `catch` | 库函数全部可失败即返回 `T!error`；CLI 统一 `x64lang: …` |
| §5.2 错误码号段 | 每模块 `enum Error`（段号由 c6c 编码），见 §6 与上面那条测试 |
| §6 `defer`/`errdefer` | `load`/`parse_into`/`lift` 的缓冲与表都登记清理；循环内无 defer |
| §7 切片与 guest 内存 | `parse_into` 收 `u8[:]`；段/节字节用 `u8[:]` 视图；访存 `volatile` |
| §8 结构体优先、不用泛型 | 命名结构体/2 元组；无泛型/`interface` |
| §9 注释解释语义 | 每条 flags/零扩展规则都注明出处与边界 |
| §10 IR 确定性、显式状态、flags | `%x64.state`、ZF/SF/CF/OF/PF 显式；符号顺序 = 地址顺序 |
| §10 函数命名 `x64_<addr>_<name>` | 单模块 `x64_<addr>_<name>` / 多模块 `x64_m<id>_*` |
| §11 每个模块至少一个测试 | `x64.*` 的 9 个模块加 `hash`，逐模块 `c6c -test` |
| §12 只读输入、限制规模 | `FILE_MAX`/`PHDR_MAX`/`SHDR_MAX`/`SYM_MAX` 等上限全部显式 |

M1 设计时留下的偏差只剩错误码不集中在一个枚举里（§6 已解释）；`call`/`ret`
的客户机返回地址模型已在后续里程碑补上（§5 末注，详见 `docs/semantics.md` §5）。
