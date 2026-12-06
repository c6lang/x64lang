# 路线图

首个垂直是 **wasm-linux**：先把“x86_64 Linux 静态二进制 → wasm32 → Node/浏览器
可运行”这条链路做实，再谈动态链接与其它后端。每一阶段都有一个**能跑起来的
验收**，否则不进入下一阶段。不承诺“跑完整 Alpine userland”：那是 M2+M3 之后
的结果，不是某一步的开关。

## M0 — 静态单模块前端（已完成）

范围：ELF64 读取、有界解码、CFG 恢复、显式 CPU 状态与 flags、客户机内存窗口、
系统调用边界、直接调用。一个 ELF = 一个 LLVM 模块，`_start` 是导出入口。
`x64lang <elf> -o <out.ll>` 只产出 IR 文本，不链接、不执行 guest。

验收（`./tests/run.sh`，最后一行 `PASS: x64lang M0`）：

- `hello`：提升 → clang → 运行，打印 `hello from c6 x64 frontend`，退出 0；
- `sumloop`：`call` + 循环 + `cmp/jne`，提升后退出码 55，与原生夹具、
  `qemu-x86_64` 一致；
- `aluops`：8/32/64 位 ALU、`test`/`cmp`、`cdqe`、栈帧，退出码 45 与原生一致；
- 同一份 `.ll` 编到 wasm32，node 实例化运行：`hello` 记录 `writes=1 exit=0`，
  `sumloop` 记录 `exit=55`，`aluops` 记录 `exit=45`——与 x86-64 原生一致；
- `badop`：子集外操作码 → `unsupported opcode at 0x...01000 [06]`，退出码非 0，
  不留半个 `.ll`；
- `opt -passes=verify` 接受生成的 IR；guest 内存访问全部 `volatile`；
- C6 模块测试全过（23 个 `test` 块，`c6c -test` 按 TU 展开 103 次运行，0 失败）。

已知缺口（都写进了 `docs/semantics.md`）：`call`/`ret` 不压客户机返回地址、
`rcx`/`r11` 被 `syscall` 破坏这件事未建模、AF 不更新、间接跳转不支持、只实现
`write`/`exit` 两个系统调用、只覆盖整数子集（无移位/乘除/SSE）。

## M1 — wasm-linux 静态多函数 + syscall runtime（已完成）

范围：把 M0 的 IR 变成**能交付给 Node/浏览器 Worker 的 wasm-linux 产物**。
一个静态 ET_EXEC 里的所有可达函数都提升进同一模块；系统调用不再靠测试 shim，
而是一个真正的最小 Linux 用户态 runtime。

实现（每条都有测试）：

- `define` 覆盖**入口可达的每个直接调用函数**，跨函数直接调用都在同一模块内；
  不可达的带长度 `STT_FUNC` 不解码，所以死代码里的未支持字节不阻塞提升；
- syscall runtime（C + IR 声明）：`read`、`write`、`writev`、`close`、
  `brk`、`mmap`/`munmap`、`clock_gettime`、`getpid`、`exit`、`exit_group`；
  返回值与 `errno` 语义按 Linux x86_64 的约定（失败 `-errno`）；
- 32 位 wasm32 指针与 64 位 guest 地址的窗口化：**image / stack / heap / mmap
  四个窗口**显式映射，越界一律 trap（不允许静默回绕）；
- 宿主接口最小化且显式声明：`fd_write`、`fd_read`、`fd_close`、时钟、
  `getpid`、`exit` 六个 import，Node 与浏览器 Worker 各一份薄适配层；
- `x64lang` 仍是纯 IR 生成器：`wasm/` 下的 runtime + `scripts/build-wasm.sh`
  负责 clang → wasm-ld → `.wasm`；产物可复现（同输入同字节）；
- CLI 增加 `--dump-ir`/`--stats`（函数数、指令数、syscall/trap 计数），版本
  `0.2.0-m1`；错误一律 `x64lang: ...` 前缀 + 退出码非 0。

验收（M1 当时 `./tests/run.sh` 末行 `PASS: x64lang M1`，93 个 ok / 0 个
FAIL；M2 起末行改为 `PASS: x64lang M2`）：

- `hello`/`sumloop`/`aluops`：同一份 `.ll` 经**真实 runtime**（不是测试 shim）
  在 native 与 wasm32/Node 上运行，stdout 逐字节一致，退出码 0/55/45 一致；
- `multi`：互相调用的多函数夹具 + `write`/`writev`/`write` 三次非 exit
  syscall，stdout 逐字节一致，退出 26；
- `badaddr`：窗口外 store → `x64lang: bad guest address 0x0000000000001000
  width 8`，native 与 wasm32 都是退出 134，不是静默失败；
- `reachable`：不可达函数里的 SSE（`66 0f 6f c0`）不阻塞提升，IR 里没有
  `dead_sse`，活路径退出 7；
- `insns`：新增指令的 native 差分，59 条记录 stdout 逐字节一致、退出码一致；
  `divzero`/`idivovf`（32/64 位）走 reason 2，`ud2`/`int3` 走 reason 3，
  提升后一律退出 132；
- 同一输入两次构建 `.wasm` 的 sha256 相同；`--dump-ir`/`--stats` 行为有测试；
- 仓库只提交构建脚本与参考 sha256，不提交 `.wasm`；
- 测试只使用真实 runtime：M0 的测试专用 runtime 目录与记录式 shim 已删除；
- C6 模块测试（8 文件 `c6c -I src -test src/x64/*.c6`）491 test(s)，0 失败。

已知缺口（与 M1 实现一致，细节见 `docs/semantics.md`）：

- wasm32 指针是 32 位，guest 地址只能落在四个窗口里：映像 ≤ 16 MiB、栈 64 KiB、
  堆 4 MiB、mmap 16 MiB；没有通用 64 位地址空间；
- `call`/`ret` 仍是平坦的（不压/不弹 guest 返回地址）；`rcx`/`r11` 被
  `syscall` 破坏这件事未写回 `%st`；AF 不建模；
- 间接 `call`/`jmp`、跳转表、自修改代码仍是提升期硬错误；没有惰性绑定
  （lazy binding）或增量提升；
- 只有上述 11 个系统调用；没有 open/stat/socket、线程、信号、`fork`/`exec`，
  guest 也拿不到 argv/env；
- 只覆盖整数子集：无 `adc`/`sbb`、通用 16 位（`0x66`）操作数、SSE/x87/AVX/
  MMX、字符串指令或原子；mmap 仅匿名私有、`munmap` 仅整段且地址不复用；
- 没有 TLS、多 DSO、重定位、GOT/PLT、`init_array` 或动态加载器。

## M2 — 多模块与 DSO（已完成）

范围：一个可执行文件 + 它的 `DT_NEEDED` 库，全部在提升期已知；运行期只做
“复制映像、按表应用数据重定位、把间接目标派发到已提升函数”。
**M2 没有运行时提升，也没有解释器回退。**

实现（每条都有测试）：

- 输出是**一个 LLVM 模块**（不是每个 DSO 一个 `.ll`）：`%x64.state`、窗口、
  `@_start`、dispatcher 都只有一份；模块 0 = 主程序，`ET_DYN` 按
  `0x10000000 + id * 0x01000000` 分配（DSO 从 `0x11000000` 起）；
- CLI 增加 `--lib`、`--lib-path`、`--lift-all`；`--stats` 追加
  `modules/relocs/exports/dispatcher`，`--dump-symbols` 每条前缀
  `[<module>]`；`DT_NEEDED` 按 `--lib`/`--lib-path`/`$ORIGIN` 解析，版本
  `0.3.0-m2`；
- 重定位：`64`、`PC32`、`PLT32`、`GLOB_DAT`、`JUMP_SLOT`、`RELATIVE`、`COPY`、
  `32`、`32S`、`PC64`；GOT 槽是真实客户机内存，`.plt` 字节随映像复制但
  **不提升**：`call foo@plt` 直接解析成目标模块 `define` 的调用；
- 间接 `call`/`jmp`（`ff /2`、`ff /4`）→ `@__x64_call` 的分派表
  dispatcher（升序地址表 + 二分查找）；未知目标 = `guest trap ... reason 4`
  （退出 132），**没有解释器回退**；
- 闭集 `dlopen`/`dlsym`/`dlclose`/`dlerror`：只能打开提升期见过的库；失败返回
  0/-1 + `dlerror` 文本；`dlclose` 是 NODELETE（不卸载、不跑 fini）；
- `DT_INIT`/`init_array` 依赖先行，`DT_FINI`/`fini_array` 反序；
- 自修改代码（SMC）：写已提升的可执行字节 → `x64lang: self-modifying code at
  0x...: write to 0x... width N`，退出 132；**不做运行时重提升**。数据驱动派发
  （改写函数指针/GOT）仍然生效；
- 不支持：TLS、IFUNC、`DT_REL`、`TEXTREL`、线程、信号、`fork`/`exec`、guest
  argv/env。`DT_RELR` 的 packed bitmap 解码成 `R_X86_64_RELATIVE` 行，只有畸形
  的表是类型化错误。

验收（`./tests/run.sh` 末行 `PASS: x64lang M2`，172 个 ok / 0 个 FAIL /
1 个 skip）：

- `main_add --lib libadd.so` 三路（native / lifted-native / wasm32）退出码
  42，跨模块 IR 出现 `call void @x64_m1_..._add(ptr %st)`；`--stats` 含
  `modules/relocs/exports/dispatcher`；
- `indirect`/`smc_ok`/`dlopen` 三路一致；`badcall` 走 reason 4 + 132；
  `smc_trap` 打出 SMC 诊断 + 132，并且**不与 native 比较**（native 会真的执行
  补丁）；
- `main_add` 缺 `--lib` → `DT_NEEDED 'libadd.so'` 硬错误且不留 `.ll`；
  `libundef.so` → 含模块名、符号名、`GLOB_DAT`、偏移；重复 SONAME 硬错误；
  TLS 重定位 → `TLS is not supported in M2`；`DT_RELR` → 提升被接受，`relocs=`
  等于 readelf 的 RELA 行数加 `.relr.dyn` 槽数，畸形表才是类型化错误；
- 同一输入两次 `.wasm` 构建字节相同；
- C6 模块测试 620 test(s)（9 个模块，逐模块 `c6c -test`），0 失败。

与设计稿的偏差（都写在 `docs/semantics.md` §12 与 `docs/m2-design.md`）：

- 不做运行时重提升/JIT/解释器回退；SMC 只诊断并 trap；
- 不做惰性绑定，`JUMP_SLOT` 在装载期写死；不提升 PLT；
- `dlopen` 是闭集，`dlclose` 不卸载；没有 TLS/线程/信号，因此也没有 `errno`。

下一阶段是 M3（产品化），已完成，见下。

## M3 — 浏览器/Node 产品化（已完成，总门禁 `0fc0105`）

范围：从“能跑”到“能交付”。工程表面已按 `0.4.0-m3` 落地；冻结契约是
`docs/m3-design.md`，逐卡提交与测试证据见 `TODO.md` 的 M3 段。

已实现（每条都有 `tests/m3_*.sh` 窄测）：

- **ESM 包表面**：`package.json` 的 `.`/`./api`/`./worker`/`./core` 导出，
  Node >= 20、零运行时依赖、MIT；DOM-free `js/core.mjs` + 公开
  `js/api.mjs`；`wasm/host-node.mjs`/`wasm/host-worker.mjs` 兼容 shim；
- **ABI 3**：`x64_program_abi()`/`x64_runtime_abi()`（都是 3）、
  `x64_init_stack()` 的 Linux 初始栈（argv/env；无参数时保持 M2 常量 `rsp`，
  M1/M2 夹具逐字节不变）、144 字节冻结 trap 记录与 `@x64_diag_fn_*` 诊断表；
- **主线程 API**：`createRuntime({ wasm, argv, env, stdin, stdout, stderr,
  signal, timeoutMs, cacheDir, captureLimit, maxOutputBytes })` →
  `{ run, dispose, argv, env }`；`RunResult` 带捕获字节、`truncated`、
  `cache`、`error`；
- **Worker**：`createWorkerRuntime` + `createNodeWorkerFactory` +
  `createBrowserWorkerFactory` + `workerUrl`；同一消息协议、惰性 worker、
  abort/timeout 硬终止、无共享内存；
- **流式/诊断**：一次 write 一次 sink、异步 sink 按序等待、捕获/截断、
  `maxOutputBytes` 硬闸、`AbortSignal`/`timeoutMs`；`X64TrapError` 面板带
  地址/字节/符号/模块/偏移；`--notice`/`--help`/`--version`；
- **缓存/预算**：CLI lift 缓存（build-id 或 SHA-256 + 选项 + 版本）与 Node
  wasm 缓存（显式 `cacheDir`）；`tests/budget.mjs` 对四个 `.wasm` 体积与
  主线程冷启动做硬闸；
- **一致性**：`tests/m3_chromium.sh` 在 Chromium 可用时比较 Chromium Worker
  与 Node 的退出码和 stdout/stderr 字节；工具缺失时 skip，存在但 CDP 失败
  是 FAIL。

验收状态：

- M3 的窄测（`tests/m3_args.sh`、`m3_panel.sh`、`m3_api.sh`、`m3_stream.sh`、
  `m3_worker.sh`、`m3_chromium.sh`、`m3_cache.sh`、`m3_wasm_cache.sh`、
  `m3_notice.sh`、`m3_docs.sh`）离线可跑，均以各自的 `PASS:` 行结束。
- **M3 门禁曾落地**（M3-A，`0fc0105`）：L20–L36 接进 `tests/run.sh` 时末行是
  `PASS: x64lang M3`；当时为 225 ok / 1 个有说明的 `dlopen` skip
  （M1/M2 172 ok，M3 53 ok / 0 skip），650 个 C6 单元测试 0 失败，
  L25 是真实 Chromium parity。
- **M4 门禁已落地**（M4-1 `1c0d21d`、M4-2 `5f9af23`、M4-3 `feaea5d`）：
  `tests/run.sh` 现在跑 L20–L38，末行是 `PASS: x64lang M4`；本机为 227 ok /
  1 个有说明的 `dlopen` skip（M1/M2 172、M3 53、M4 2），688 个 C6 单元测试
  0 失败。L37 `m4_cross.sh`（53 ok）与 L38 `m4_atomics.sh`（24 ok）分别在
  x86-64、qemu-aarch64、qemu-riscv64、wasm32 上做逐字节差分。
- 仍不在门禁内（详见 `TODO.md` 的“剩余 / 限制”）：浏览器 Cache API、
  Node-worker 冷启动预算断言、S-1 文件规模拆分、大端后端与未对齐访存验证。
- 已知限制与 M2 相同并加上 M3 的取舍：没有解释器/JIT/运行时重提升，SMC 是
  trap（132）；`dlopen` 闭集；没有 TLS/`STT_GNU_IFUNC` 符号查找/线程/信号/
  `fork`/`exec`/guest 信号；`call`/`ret` 平坦；`timeoutMs`/AbortSignal 在主线程是
  协作式的，只在 host import 边界检查；没有真实 libc userland。

## M4 — ARM64 / RISC-V（已完成）

范围：同一份 IR 在 aarch64/riscv64 上语义一致。

已完成：

- `--target` 无关性验证：`scripts/build-wasm.sh --native --target
  aarch64-linux-gnu|riscv64-linux-gnu` 用 clang + `ld.lld` 交叉链接，qemu-user
  运行；`tests/m4_cross.sh` 对 `hello`/`sumloop` 与 native/wasm32 逐字节比对
  （M4-1，`1c0d21d`）。
- 原子与内存序：`lock` 前缀（group-1 ALU、inc/dec、xchg）、隐式锁定 `xchg` 与
  `mfence` 映射到 `atomicrmw … seq_cst` / `fence seq_cst`；`tests/m4_atomics.sh`
  在四个后端与 native 逐字节一致（M4-2，`5f9af23`）。
- 每后端编译 + 运行 + 差分矩阵已接进总门禁 L37/L38，末行
  `PASS: x64lang M4`（M4-3，`feaea5d`）。

未验证（记录为限制，不伪造）：

- 大端后端上的字节序（当前只覆盖小端 aarch64/riscv64）；
- 未对齐访存在不同后端上的语义差；原子子集依赖自然对齐。

## 不在路线图上的事

- “一键跑完整 Linux 发行版”：需要内核态、完整 syscall 面、动态链接、信号、
  TLS、`/proc`、`io_uring`……这是 M2+M3 都完成之后才谈的事，本项目不承诺；
- 反编译成可读 C：目标是 LLVM IR，不是源码恢复；
- 精确模拟时序/缓存/分支预测；
- 任何形式的授权绕过。
