# x64lang TODO — 路线图执行清单

> 活跃计划，按轮次更新。验收命令固定为：
>
> ```sh
> ./build.sh
> ./tests/run.sh                 # 末行必须是 PASS: x64lang Mx
> c6c -I src -test src/x64/*.c6  # 与 run.sh 内相同的模块测试
> ```
>
> 纪律：每个任务 = 代码 + 测试 + 文档 + 一次提交；不做“看起来支持”的假实现；
> 未支持项一律带地址 + 字节硬错误。设计见 `docs/m1-design.md`（M1）、
> `docs/design.md`（总体）、`docs/semantics.md`（逐条语义）。

## 总览

| 里程碑 | 状态 | 验收开关 |
| --- | --- | --- |
| M0 静态单模块前端 | **已完成**（提交 `4dd9e6d`） | `PASS: x64lang M0` |
| M1 wasm-linux 静态多函数 + syscall runtime | 进行中 | `PASS: x64lang M1` |
| M2 多模块 / DSO / 重定位 / 间接控制流 | 未开始 | `PASS: x64lang M2` |
| M3 浏览器/Node 产品化（npm/API/诊断） | 未开始 | `PASS: x64lang M3` |
| M4 ARM64 / RISC-V 后端 | 未开始（环境允许时做） | `PASS: x64lang M4` |

## M1 — wasm-linux 静态多函数 + syscall runtime

设计与接口：`docs/m1-design.md`。文件所有权见其 §9，禁止两个任务同时改同一文件。

- [ ] **M1-0 lift 拆分**：`lift.c6` → `machine.c6`（状态/内存/flags 辅助 +
  `Lifter`/`Frame` 类型）+ `lower.c6`（逐指令语义）+ `lift.c6`（驱动/全局/入口）；
  行为不变：所有夹具 IR 与拆分前逐字节相同，`./tests/run.sh` 仍 PASS。
- [ ] **M1-1 解码器扩展**：`leave`、`push imm/r/m`、`ret imm16`、`movsx`、
  `xchg`、`bswap`、`neg`/`not`、`imul` 三种形式、`mul`/`div`/`idiv`、
  `cdq`/`cqo`、`shl`/`shr`/`sar`（1/imm8/cl）、`setcc`、`cmovcc`、
  多字节 `nop`、`ud2`/`int3`；每条都有解码单测（长度 + 操作数）。
- [ ] **M1-2 地址模型 v2 + 可达集**：四窗口（image/stack/heap/mmap）、
  `x64_addr(addr,width)`、`x64_check_range`、布局常量全局、trap 带宽度；
  只提升入口可达函数；更新 `tests/runtime/*` 保持旧测试绿。
- [ ] **M1-3 新指令 lift**：`lower.c6` 实现 M1-1 全部语义（flags/移位/乘除/
  条件传送），新增 `tests/fixtures/insns.c` native 差分。
- [ ] **M1-4 runtime C**：`wasm/x64_runtime.c`（wasm32 + native 双编译）：
  `read/write/writev/close/brk/mmap/munmap/clock_gettime/getpid/exit/exit_group`、
  `-errno` 语义、`x64lang:` 诊断、trap reason 1..4。
- [ ] **M1-5 宿主 + 构建**：`wasm/host-node.mjs`、`wasm/host-worker.mjs`、
  `scripts/build-wasm.sh`（构建两次 sha256 相同）、`docs/wasm.md` 参考 sha256。
- [ ] **M1-6 CLI**：`--dump-ir`、`--stats`、版本 `0.2.0-m1`、错误前缀；
  更新 `tests/run.sh` 的版本断言。
- [ ] **M1-7 夹具 + 测试整合**：`multi.c`（互调 + 三次 syscall）、`badaddr.c`
  （越界 trap：地址 + 宽度 + 退出 134）、`reachable.c`（不可达的未支持指令
  不阻塞提升）；`tests/run.sh` 用真实 runtime 跑 Node，stdout 逐字节 / 退出码
  与 native 一致；删除 `wasm_shim.c` 记录式假 runtime。
- [ ] **M1-8 文档**：README 状态、roadmap M1 勾选、semantics 新指令/系统调用/
  四窗口/trap、design §M1、本 TODO 更新。
- [ ] **M1 总验收**：`./tests/run.sh` → `PASS: x64lang M1`；`c6c -test` 0 失败；
  `git status` 干净；提交说明含验收输出摘要。

## M2 — 多模块 / DSO（M1 完成后展开）

- [ ] 跨模块符号解析：`define`/`declare`，同名符号按 ELF 查找序。
- [ ] 重定位：`R_X86_64_64`、`PC32`、`PLT32`、`GLOB_DAT`、`JUMP_SLOT`、
  `RELATIVE`；错误带符号名 + 地址。
- [ ] GOT/PLT 作为 guest 数据区分配，PLT stub 提升成“读 GOT → 跳”。
- [ ] 多模块共享一份 `%x64.state` 与一份内存布局；`init_array` 顺序调用。
- [ ] 间接 `call`/`jmp`（`ff /2`、`ff /4`）→ 客户机目标 `switch` dispatcher，
  未知目标硬错误（后续再加解释器回退）。
- [ ] 运行时 `dlopen`/`dlsym`/`dlclose` 接口 + 惰性绑定（宿主回调）。
- [ ] 自修改代码：写可执行页 → 整模块失效重新提升（不做增量）。
- [ ] 夹具：`libadd.so` + `ET_DYN` 主程序静态链接、间接调用、`dlopen`、
  自修改代码；native 差分一致。
- [ ] `PASS: x64lang M2`。

## M3 — 浏览器/Node 产品化（M2 完成后展开）

- [ ] npm 包 + ESM API：`createRuntime({ wasm })`、`run({ argv, env, stdin })`；
  Worker 不阻塞主线程。
- [ ] 输出流式转发（fd 1/2）、stdin 注入、退出码/信号语义。
- [ ] 错误面板：客户机地址 + 原始字节 + 符号名。
- [ ] `--notice` 许可证/来源与限制输出；不做任何授权绕过。
- [ ] 体积/冷启动预算 + 按 ELF build-id 的增量缓存。
- [ ] `./tests/run.sh` 完全离线；Node LTS + Chromium Worker 同一夹具输出一致。
- [ ] 文档：API、限制、许可证姿态、已知不支持清单。
- [ ] `PASS: x64lang M3`。

## M4 — ARM64 / RISC-V（M2 稳定后，环境允许时）

- [ ] `--target` 无关性：aarch64 / riscv64（qemu-user）与 native 比对。
- [ ] 大端后端字节序、未对齐访问语义差异。
- [ ] 原子/内存序（`lock` 前缀、`xchg`、`mfence`）映射到 LLVM atomics。
- [ ] 每后端编译 + 运行 + 差分矩阵。
- [ ] `PASS: x64lang M4`（无交叉工具链时记录为环境阻塞，不伪造）。

## 当前轮次

- 轮次 1：M1-0 / M1-1 / M1-4+M1-5 并行（文件互不重叠）。
- 轮次 2：M1-2 与 M1-3 并行（拆分后文件互不重叠）。
- 轮次 3：M1-6 CLI，随后 M1-7 测试整合。
- 轮次 4：M1-8 文档 + 总验收，提交。
- 之后：M2 任务按同一模式拆分。

## 已知风险（摘要，详见 `docs/m1-design.md` §10）

1. c6c 0.6.7 对聚合返回、复合赋值、f-string 枚举等有已知坑；拆分失败则回滚单文件、
   串行化 M1-2/M1-3。
2. 移位/乘除/flags 语义必须有 native 差分，不能只断言“能编译”。
3. wasm `exit` 靠 JS 异常穿过 wasm 栈，`unreachable` 不得当成正常退出。
4. `.wasm` 字节随 clang/wasm-ld 版本变化：只断言同环境两次构建相同。
5. M1 不承诺 libc/BusyBox 全量；真实程序覆盖矩阵属于 M2。
