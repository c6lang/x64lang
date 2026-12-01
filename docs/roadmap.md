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

## M1 — wasm-linux 静态多函数 + syscall runtime（当前优先）

范围：把 M0 的 IR 变成**能交付给 Node/浏览器 Worker 的 wasm-linux 产物**。
一个静态 ET_EXEC 里的所有可达函数都提升进同一模块；系统调用不再靠测试 shim，
而是一个真正的最小 Linux 用户态 runtime。

要做：

- `define`/`declare` 覆盖**每个可达函数**（不只是入口路径），跨函数直接调用；
- syscall runtime（C + 少量 IR 声明）：`read`、`write`、`writev`、`close`、
  `brk`、`mmap`/`munmap`（wasm 线性内存内的窗口分配）、`clock_gettime`、
  `getpid`、`exit_group`；返回值与 `errno` 语义按 Linux x86_64 的约定；
- 32 位 wasm32 指针与 64 位 guest 地址的窗口化：映像、栈、堆三段显式映射，
  越界一律 trap（不允许静默回绕）；
- 宿主接口最小化且显式声明：`fd_write`、`fd_read`、`memory`，Node 与浏览器
  Worker 各一份薄适配层；
- `x64lang` 仍是纯 IR 生成器：`wasm/` 下的 runtime + `scripts/build-wasm.sh`
  负责 clang → wasm-ld → `.wasm`；产物可复现（同输入同字节）；
- CLI 增加 `--dump-ir`/`--stats`（函数数、指令数、未支持项计数）便于产品化
  集成；错误一律 `x64lang: ...` 前缀 + 退出码非 0。

验收：

- `tests/run.sh` 里 hello/sumloop/aluops 走**真实 runtime**（不是测试 shim）在
  Node 里运行，标准输出逐字节一致、退出码一致；
- 一个多函数夹具（互相调用 + 三次 syscall）在 runtime 下与原生结果一致；
- 越界地址访问 → 明确 trap 信息（客户机地址 + 访问宽度），不是静默失败；
- 仓库里提交 `.wasm` 的**构建脚本与 sha256**，不提交产物。

## M2 — 多模块与 DSO（静态已知 → 动态加载）

范围：一个可执行文件 + 它的 `DT_NEEDED` 库，先全部静态已知，再支持运行时加载。

要做：

- 跨模块符号解析：`define`/`declare` 映射，同名符号按 ELF 查找序；
- 重定位：`R_X86_64_64`、`PC32`、`PLT32`、`GLOB_DAT`、`JUMP_SLOT`；
- `GOT`/`PLT` 作为客户机数据区的一部分分配，`PLT` stub 提升成“读 GOT → 跳”；
- 多模块共享一份 `%x64.state` 与一份客户机内存布局；`init_array` 依次调用；
- 间接 `call`/`jmp`（`ff /2`、`ff /4`）→ 客户机目标 `switch` dispatcher，
  未知目标进解释器回退；
- 运行时加载 `dlopen`/`dlsym`/`dlclose`，惰性绑定；
- 自修改代码：写可执行页时整模块失效 → 重新提升（不做增量）。

验收：

- `libadd.so`（导出 `add`）+ 一个 `ET_DYN` 主程序调用它，静态链接后提升，
  退出码等于原生；跨模块调用的 IR 里出现对另一个模块 `define` 的直接 `call`；
- 重定位错误（指向不存在符号）是硬错误并给出符号名与地址；
- `dlopen` 后调用被加载库函数、函数指针间接调用、自修改代码三个夹具都通过。

## M3 — 浏览器/Node 产品化

范围：从“能跑”到“能交付”。

要做：

- npm 包 + ESM API：`createRuntime({ wasm })`、`run({ argv, env, stdin })`，
  Worker 里跑不阻塞主线程；
- 输出流式转发（`fd 1/2`）、`stdin` 注入、退出码与信号语义；
- 错误面板：硬错误带客户机地址 + 原始字节 + 符号名，用户能定位到指令；
- 许可证/版权姿态（见 README）：翻译不改变授权，工具提供 `--notice` 输出
  来源与限制；不做“绕过授权/反调试/解密”的任何功能；
- 性能与体积预算：单一 `.wasm` 上限、冷启动时间、增量缓存（按 ELF build-id）；
- 回归矩阵在 CI 之外也能离线跑：`./tests/run.sh` 不依赖网络。

验收：

- 一个 npm 包在 Node LTS 与 Chromium Worker 里都能跑同一夹具，输出一致；
- 错误的 `.wasm`/越界输入给出可读诊断，不吞异常；
- 文档齐全：API、限制、许可证姿态、已知不支持清单。

## M4 — ARM64 及其它后端（后续）

范围：同一份 IR 在 aarch64/riscv64 上语义一致。

要做：

- `--target` 无关性验证：aarch64（qemu-user）、riscv64（qemu-user）比对；
- 大端后端上的字节序（当前依赖宿主小端）；
- 原子与内存序（`lock` 前缀、`xchg`、`mfence`）到 LLVM atomics 的映射；
- 未对齐访问在不同后端上的语义差；
- 每后端 CI 矩阵（编译 + 运行 + 与 native 结果比对）。

验收：

- `hello`、`sumloop` 与 M2 的夹具在 wasm32、aarch64、riscv64 上与 native 完全
  一致；原子夹具在各后端通过。

## 不在路线图上的事

- “一键跑完整 Linux 发行版”：需要内核态、完整 syscall 面、动态链接、信号、
  TLS、`/proc`、`io_uring`……这是 M2+M3 都完成之后才谈的事，本项目不承诺；
- 反编译成可读 C：目标是 LLVM IR，不是源码恢复；
- 精确模拟时序/缓存/分支预测；
- 任何形式的授权绕过。
