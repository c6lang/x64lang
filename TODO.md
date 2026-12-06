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
| M1 wasm-linux 静态多函数 + syscall runtime | **已完成**（`ef3c283`） | `PASS: x64lang M1` |
| M2 多模块 / DSO / 重定位 / 间接控制流 | **已完成**（`745f8ee`、`46df8e8`、`d5a699a`） | `PASS: x64lang M2` |
| M3 浏览器/Node 产品化（npm/API/诊断） | **已完成**（`0.4.0-m3`，M3-A `0fc0105`） | `PASS: x64lang M3` |
| M4 ARM64 / RISC-V 后端 | **已完成**（M4-1/M4-2/M4-3，见下） | `PASS: x64lang M4` |

## M1 — wasm-linux 静态多函数 + syscall runtime

设计与接口：`docs/m1-design.md`。文件所有权见其 §9，禁止两个任务同时改同一文件。

- [x] **M1-0 lift 拆分**（`e9395f9`）：`lift.c6` → `machine.c6`（状态/内存/flags 辅助 +
  `Lifter`/`Frame` 类型）+ `lower.c6`（逐指令语义）+ `lift.c6`（驱动/全局/入口）；
  行为不变：所有夹具 IR 与拆分前逐字节相同，`./tests/run.sh` 仍 PASS。
- [x] **M1-1 解码器扩展**（`13bf607`）：`leave`、`push imm/r/m`、`ret imm16`、`movsx`、
  `xchg`、`bswap`、`neg`/`not`、`imul` 三种形式、`mul`/`div`/`idiv`、
  `cdq`/`cqo`、`shl`/`shr`/`sar`（1/imm8/cl）、`setcc`、`cmovcc`、
  多字节 `nop`、`ud2`/`int3`；每条都有解码单测（长度 + 操作数）。
- [x] **M1-2 地址模型 v2 + 可达集**（`3b02d96`）：四窗口（image/stack/heap/mmap）、
  `x64_addr(addr,width)`、`x64_check_range`、布局常量全局、trap 带宽度；
  只提升入口可达函数；更新 `tests/runtime/*` 保持旧测试绿。
- [ ] **M1-3 新指令 lift**（进行中，lower.c6 + tests/insns.sh）：`lower.c6`
  实现 M1-1 全部语义（flags/移位/乘除/条件传送），新增
  `tests/fixtures/insns.c` native 差分。
- [x] **M1-4 runtime C**（`f573d70`）：`wasm/x64_runtime.c`（wasm32 + native 双编译）：
  `read/write/writev/close/brk/mmap/munmap/clock_gettime/getpid/exit/exit_group`、
  `-errno` 语义、`x64lang:` 诊断、trap reason 1..4。
- [x] **M1-5 宿主 + 构建**（`f573d70`）：`wasm/host-node.mjs`、`wasm/host-worker.mjs`、
  `scripts/build-wasm.sh`（构建两次 sha256 相同）、`docs/wasm.md` 参考 sha256。
- [x] **M1-6 CLI**（`875e4de`）：`--dump-ir`、`--stats`、版本 `0.2.0-m1`、错误前缀；
  更新 `tests/run.sh` 的版本断言。
- [x] **M1-7 夹具 + 测试整合**（`94045da`）：`multi.c`（互调 + 三次 syscall）、`badaddr.c`
  （越界 trap：地址 + 宽度 + 退出 134）、`reachable.c`（不可达的未支持指令
  不阻塞提升）；`tests/run.sh` 用真实 runtime 跑 Node，stdout 逐字节 / 退出码
  与 native 一致；删除 `wasm_shim.c` 记录式假 runtime。
- [x] **M1-8 文档**（`5a81f03`）：README 状态、roadmap M1 勾选、semantics 新指令/
  系统调用/四窗口/trap、design §M1、wasm.md 测试腿与 as-built 偏差。
- [x] **M1-9 inc/dec OF 修复**（`a0d7a77`）：按 Intel 规则比较操作数宽度的有符号
  最小值，`insns.c` 新增 `incdec` 差分记录（INT_MAX/INT_MIN 环绕 + `dec 0` 反例），
  同步 semantics §3.1 / m1-design §11.6 与记录数。
- [x] **M1-10 8 位 inc/dec**（`ef3c283`）：解码 `0xFE /0,/1`（r/m8），新增
  `incdec8` 差分记录与解码单测；记录数 58→59，C6 测试 484→491。
- [x] **M1 总验收**（`ef3c283`）：`./tests/run.sh` → `PASS: x64lang M1`
  （93 ok / 0 FAIL，491 test(s) / 0 failure(s)）；`./tests/insns.sh` → PASS
  （59 records，native 与 lifted 逐字节一致）；`./tests/wasm_runtime.sh` →
  PASS；`node tests/host_worker_smoke.mjs` → PASS；工作树干净后提交。

## M2 — 多模块 / DSO（设计已冻结：`docs/m2-design.md`，1584 行，任务卡 §10）

> 范围决策（2026-12-01，先记录再实施）：**自修改代码在 M2 = 写可执行段 → 带
> where/addr/width 的诊断 trap（退出 132）**，数据驱动的动态派发（GOT/函数
> 指针/dlsym 结果）完全支持。原路线图“整模块失效 → 运行时重新提升”需要运行时
> 提升器/快照/恢复协议，AOT 架构下放 M3（设计 §9.6 只记录协议草案）；M2-9 必须
> 同步改 `docs/roadmap.md` 的 M2 验收措辞，不得写成已经支持重提升。
> `dlopen` 是**闭集**：只打开命令行 `--lib` 已给出的库；任意新 `.so` 的运行时
> 加载同样需要运行时提升，M2 明确报错（设计 §8）。

- [x] **M2-D0 设计冻结**（`34628a2`）：`docs/m2-design.md`，§10 任务卡、§11 测试腿。
- [x] **M2-0 解码器 `ff /2`、`ff /4`**（`2ba12ad`）：`M_CALL_IND`/`M_JMP_IND`，
  `Insn.fixup`；`decode.c6` 单测（37 tests，0 failures）。
- [x] **M2-1 ELF 动态段**（`01631ae`）：`PT_DYNAMIC`/`DT_*`、`.dynsym`、
  `.rela.dyn`、`.rela.plt`、SONAME；合成 ET_DYN + 27 个坏输入单测，真实 `.so`
  冒烟通过。
- [x] **M2-2 链接器 `x64.link`**（`8c12da4`）：输入/`DT_NEEDED` 解析、基址分配、
  作用域、重定位值、COPY、`init_array` 顺序；缺失符号带模块+符号+类型+偏移；
  41 个单测。
- [x] **M2-3 lifter 状态与 fixup**（`abc4cd7`、`7b4f952`）：`machine.c6` 的
  `Fixup`（含符号名）、`Func.mod`/`Lifter.mod/nmod/fixups`、`func_ir_name`、
  dispatcher/store 辅助、错误码 13–16。
- [x] **M2-4 多模块驱动 `lift.c6`**（`37b91d8`）：模块窗口/加载器/重定位表/
  `init_array`/dispatcher/单模块退化；`.plt` → JUMP_SLOT 解析让普通 DSO 无需
  `--emit-relocs`；`opt -passes=verify` 接受 main_add 的多模块 IR。
- [x] **M2-5 lower**（`11a484d`）：间接 call/jmp、跨模块 fixup、所有 store 走
  `@x64_store_addr`（SMC 诊断）；`is_term` 含 `M_JMP_IND`；578 单测全绿。
- [x] **M2-6 CLI + 构建**（`57bb97d`）：`--lib`/`--lib-path`/`--lift-all`、
  `0.3.0-m2`、`scripts/build-wasm.sh` 透传；main_add 三路与 dlopen/indirect/
  smc_ok/badcall/smc_trap 端到端全绿。
- [x] **M2-7 runtime**（`094108b`）：`dlopen`/`dlsym`/`dlclose`/`dlerror`、
  `__x64_smc`、模块元数据外部声明；`tests/m2_runtime.sh`（29 ok）与 M1 wasm
  runtime 全绿。
- [x] **M2-8 夹具 + `tests/run.sh`**（`1b89180`、`fabcffd`）：十个夹具 + L2–L14
  验收腿，620 单测 / 9 模块，末行 `PASS: x64lang M2`（172 ok、0 FAIL、1 个
  dlopen 原生参考 skip）；`insns.sh`、`m2_runtime.sh` 同步全绿。
- [ ] **M2-9 文档收尾**：semantics/wasm/design/roadmap/TODO/README 与实现一致。
- [x] **M2-A 总验收**（`745f8ee`、`46df8e8`、`d5a699a`）：`./tests/run.sh`
  → `PASS: x64lang M2`（172 ok、0 FAIL、1 个有说明的 skip，620 单测）；
  `./tests/insns.sh` → `PASS: insns differential`（59 记录）；
  `./tests/m2_runtime.sh` → `PASS: m2 runtime`（29 ok）；`git status` 干净。
  两条独立命令各跑两遍，结果一致。

## 结构债（M2 验收后、与 M3 并行；不计入 M2 验收门）

- [ ] **S-1 文件规模拆分**：按 `docs/coding-style.md` §1.3 把超过 2000 行硬上限的
  `src/x64/lift.c6`、`src/x64/link.c6`、`src/x64/elf.c6` 按职责拆成子模块。顺序：
  先拆无状态 helper/常量表，再拆子领域（elf 的动态段读取、link 的符号作用域、
  lift 的发射器）；一次一个模块、一次提交只搬家，拆分前后 `./tests/run.sh` 的
  PASS 行与 `./tests/insns.sh` 的记录数不变。`decode()` 的 541 行分发表最后评估，
  需要单独的行为不变证明。

## M3 — 浏览器/Node 产品化（设计已冻结：`docs/m3-design.md`，任务卡 §10）

> 一句话：一个 wasm 模块 + 十个宿主 import + 零依赖 ESM 包；`argv`/`env` 走
> Linux 形状初始栈，trap 走结构化记录，缓存只认 build-id + 提升选项 + 工具版本。
> M3 不新增指令语义，不做运行时重提升/解释器/TLS/线程/信号/任意 `dlopen`。
> ABI 3 的降级规则是硬契约：没有 `argv`/`env` 时 `x64_init_stack()` 返回 M2 常量，
> M1/M2 夹具逐字节不变。工程表面与总门禁均已完成（M3-A `0fc0105`）。

- [x] **M3-0 SHA-256 与 build-id**（`a80527e`）：`src/hash.c6` 的 SHA-256
  （5 个 test block：NIST 空串/abc/56 字节/1,000,000 a、55–65 边界、分块、
  hex）；`x64.elf` 的 `has_build_id`/`build_id`（15 个 test block，含合法/
  缺失/坏名/坏类型/0 长/65 长/截断/双 note/填充边界）；`tests/m3_hash.sh`
  用空文件、`abc` 与自身源码对 `sha256sum` 交叉验证。
- [x] **M3-1 初始栈 ABI**（`a3586d7`）：`@_start` 调 `@x64_init_stack()`；
  运行时四个 `__x64_host_argc/envc/arg/env` import、Linux 初始栈布局、
  256/8 KiB/48 KiB 上限与 fail-closed、native fallback、legacy 常量；
  `wasm/host-node.mjs` 快照与校验 argv/env；`tests/m3_args.sh` 59 ok
  （native/process/legacy/bounds）。
- [x] **M3-2 trap 记录与诊断表**（`97b692e`）：144 字节记录、
  `x64_last_trap()` + module/offset 标量、`@x64_diag_fn_*` 四张表、
  `X64TrapError`/面板；badop/badcall/smc 三例；`tests/m3_panel.sh`
  100 ok。
- [x] **M3-3 包表面与核心 API**（`2fac0b8`、`c229025`）：`package.json`、
  `LICENSE`/`NOTICE`、`types/*`、DOM-free `js/core.mjs`、`js/api.mjs`、
  惰性 `js/node-api.mjs`、`wasm/host-node.mjs` shim；`tests/m3_api.sh`
  19 ok / 68 项检查。
- [x] **M3-4 流式、上限与取消**（`2a52ad8`）：一次写入一次 sink、异步
  sink 按序等待、捕获/截断、`maxOutputBytes` 硬闸、`AbortSignal`/`timeoutMs`
  协作取消；`tests/m3_stream.sh` 49 项检查。
- [x] **M3-5a Worker 协议与 Node**（`2184fcd`）：`js/worker-api.mjs`、
  `js/worker-host.mjs`、Node 工厂、协议/错误序列化、生命周期与取消；
  旧 `wasm/host-worker.mjs` 变 shim；`tests/m3_worker.sh` 与
  `tests/worker_parity.mjs` 覆盖主线程/Worker 一致性与硬终止。
- [x] **M3-5b 浏览器/CDP**（`3334618`）：`tests/serve.mjs`、
  `tests/browser-runner.*`、`tests/m3_chromium*`；Chromium 可用时比较
  Chromium Worker 与 Node 的退出码及 stdout/stderr 字节，缺失时 skip。
- [x] **M3-6a CLI `--notice`/版本**（`feee48d`）：`--notice` 精确文案、
  `--help`、`0.4.0-m3`；`tests/m3_notice.sh`。缓存半见 M3-6b。
- [x] **M3-6b lift 缓存**（`68bf86f`）：`--cache-dir`/`--no-cache`、
  build-id/SHA 键、manifest/原子写/损坏处理、stats `cache=`；
  `tests/m3_cache.sh` 61 ok。
- [x] **M3-6c Node wasm 缓存**（`f4454bd`）：`js/cache.mjs`、`cacheDir` 下的
  wasm 条目（`cache='hit|miss|corrupt'`）、显式启用与写入失败只告警；
  `tests/m3_wasm_cache.sh` 的 cache 腿，预算腿见 M3-A 的 `tests/budget.mjs`。
- [x] **M3-7 文档同步**（`dcfcc66`）：README、`docs/wasm.md`（十个 import、ABI 3、
  Worker/流式协议）、`docs/design.md`/`docs/product.md` 的 M3 口径、
  `TODO.md`、`docs/roadmap.md`；新增 `tests/m3_docs.sh`（链接/版本/ABI/
  Worker/禁止过时说法/行宽）。
- [x] **M3-A 门禁与预算**（`0fc0105`）：`tests/run.sh` 接入 L20–L36、末行
  `PASS: x64lang M3`、fixtures/expected、`tests/budget.mjs`、TMPDIR、skip
  计数；本机验收 225 ok / 1 个有说明的 `dlopen` skip（M1/M2 172 ok，
  M3 53 ok / 0 skip），650 个 C6 单元测试 0 失败，L25 真实 Chromium parity。

### M3 剩余 / 限制（不伪造完成）

1. **浏览器 Cache API 未实现**：wasm 缓存只在 Node 且显式 `cacheDir` 时启用；
   浏览器只有进程内 `Map`，字节/`Module` 输入永远 `cache='off'`，也不缓存
   编译后的 `WebAssembly.Module`。
2. **Node-worker 冷启动预算未断言**：`tests/budget.mjs` 对四个 `.wasm` 体积与
   主线程冷启动（1 warmup + 5 次中位数）做硬闸；§7.8 的 Node Worker
   `startup+hello ≤ 500 ms` 仍只是文档预算。
3. **S-1 结构拆分未做（已记录为债，不伪造完成）**：`src/x64/lift.c6`、
   `link.c6`、`elf.c6` 仍超过 `docs/coding-style.md` §1.3 的 2000 行硬上限；
   拆分是行为不变的独立重构，不在 M1–M4 门禁内。它需要新的模块边界与
   `c6c -test` 注册表复核，风险与收益都不应在发布门禁里顺手做；后续按
   “一次一个模块、只搬家、前后 `./tests/run.sh`/`insns.sh` 计数不变”执行。
4. **M4 已完成，大端后端未验证**：clang `--target` + `ld.lld` 与
   `qemu-aarch64`/`qemu-riscv64` 已覆盖小端 aarch64/riscv64；本环境没有大端
   交叉后端，大端字节序与未对齐访存的差异只能记录为未验证，不伪造结果。
5. **明确不承诺**：任意新 `.so` 的运行时 `dlopen`、重提升/JIT/解释器、
   TLS/`STT_GNU_IFUNC` 符号查找/`DT_RELR`/线程/信号/`fork`/`exec`/guest 信号、真实 libc
   userland、`musttail`、浏览器端编译；`timeoutMs`/AbortSignal 在主线程是
   协作式的。

## M4 — ARM64 / RISC-V（已完成）

- [x] **M4-1 交叉参考后端**（`1c0d21d`）：`wasm/x64_runtime.c` 按构建架构拆分
  原生 host syscall（x86-64 `syscall`、aarch64 `svc #0`、riscv64 `ecall`，
  generic 编号，其他架构 `#error`）；`scripts/build-wasm.sh --native` 新增
  `--target <triple>`；`tests/m4_cross.sh` 在 x86-64、qemu-aarch64、
  qemu-riscv64 与 wasm32 上对 `hello`/`sumloop` 做逐字节 stdout/status 差分，
  并检查 ELF machine 与两次构建字节相同（53 ok）。
- [x] **M4-2 原子子集**（`5f9af23`）：解码 `0xF0 LOCK`（只允许内存目的地的
  group-1 ALU、inc/dec、xchg）与 `mfence`；`lock` ALU 降成唯一
  `atomicrmw … seq_cst`（保留 CF/OF/ZF/SF/PF 语义，不二次写内存），内存
  `xchg` 降成 `atomicrmw xchg` 并回写旧值，`mfence` 降成 `fence seq_cst`；
  `tests/m4_atomics.sh` 在四个后端上与 native 逐字节一致（24 ok）。
- [x] **M4-3 总门禁**（`feaea5d`）：`tests/run.sh` 新增 L37/L38 并强制要求
  交叉后端证据（缺 qemu/clang 就是失败，不是 skip）；末行改为
  `PASS: x64lang M4`，本机 227 ok / 1 个有说明的 `dlopen` skip
  （M1/M2 172、M3 53、M4 2），688 个 C6 单元测试 0 失败。
- [ ] 大端后端字节序与未对齐访存语义：本环境无大端交叉后端，未验证；
  原子子集依赖自然对齐，属于已记录限制。
- [ ] 解码器仍不实现 VEX/EVEX/AVX 前缀、SSE `0f ae` 的扩展状态/缓存形式
  （fence 行 `0f ae /5../7` 已实现，见轮次 10）、`0f 38`/`0f 3a` 映射与
  `0f c7` 组；`--lift-all` 只能把它们**记成 skipped**
  （IR 头 `; skipped ...`、stderr、`--stats skipped=N`）并排除出模块，调用
  它们仍是 reason 4 trap。uya-agent 的 `--lift-all` 因此跳过 101 个函数
  （IR 558,420,247 B、9,649 个函数、215,738 个 dispatcher case）。这个 IR
  的 wasm32 `-O0` 链接在本机不可行（clang 到 60 GB RSS + 58 GB swap 仍在
  增长，被终止）；同一 IR 的本机 x86-64 `-O0` 链接 5.2 GB 峰值、4 分钟完成，
  运行结果见下一条。

## 当前轮次

- 轮次 1–4：M1 全部分卡与总验收 —— 已完成（历史记录见上）。
- 轮次 5：M2 波次 0–6（解码器、ELF 动态段、链接器、lifter、lower、CLI、
  runtime、夹具/测试、总验收）—— 已完成（`PASS: x64lang M2`）。
- 轮次 6（M3）：M3-0 `a80527e`、M3-1 `a3586d7`、M3-2 `97b692e`、
  M3-3 `2fac0b8`/`c229025`、M3-4 `2a52ad8`、M3-5a `2184fcd`、
  M3-5b `3334618`、M3-6a `feee48d`、M3-6b `68bf86f`、M3-6c `f4454bd`、
  M3-7 `dcfcc66`、M3-A `0fc0105` —— 已完成（末行 `PASS: x64lang M3`，
  225 ok / 1 个有说明的 skip）。
- 轮次 7（M4）：M4-1 `1c0d21d`、M4-2 `5f9af23`、M4-3 `feaea5d` —— 已完成
  （末行 `PASS: x64lang M4`，227 ok / 1 个有说明的 skip）。
- 轮次 8（M4 后，块级 resume）：`@__x64_call` 的 case 从“函数入口”扩展到每个
  已提升函数的全部基本块 leader；case 先写 `%st.rip` 再调用拥有该块的函数，
  函数合成的 `entry` 用 `switch` 恢复；直接 call、尾调 fixup、init/fini、
  IFUNC resolver 调用点统一写 `%st.rip`。新增 `midind`/`midind_bad` 夹具覆盖
  跳转表与间接调用（native vs lifted 42）以及指令中间目标的 reason-4 trap；
  `backedge` 的 entry 断言改为 switch 形状。uya-agent 的
  `__libc_start_main` 跳转表（`jmp *%rdx`）不再 reason 4。
- 轮次 9（`--lift-all` 的 CPU 特性跳过）：种子函数只因**未实现的 CPU 特性
  编码**解不出来时，记录 (模块, 符号, 地址, 首个未支持字节) 并继续，其它
  错误仍是全程序硬错误；被跳过的函数不进 dispatcher、不计数，调用它是
  reason 4。报告确定（按模块、地址排序，IR 头 + stderr + `--stats
  skipped=N`，cache=hit 同样重现）。顺带修掉 checked 包装的终止
  `jcc`：fall-through 落到下一个已提升入口（中间可执行字节只允许 `nop`）
  时发射 untaken 边的 `@__x64_call` + `ret void`，不再报
  “no fall-through inside this function”。新增 `funcptr`/`funcptr_skip`
  夹具（一个 `lea` 的 SSE2 实现 + 一个 VEX 实现，经函数指针选择）与 §8c2
  测试腿；`badop` 证明非 CPU-feature 的坏字节在 `--lift-all` 下仍硬错误。
  总门禁 402 ok / 1 skip / 0 FAIL，末行 `PASS: x64lang M4`。
- 轮次 10（`0f ae` fence 行）：`0f ae e8/f0/f8`（`lfence`/`mfence`/`sfence`）
  以及整个 mod=3 `/5../7` 行按 `/digit` 解码成三个助记符，r/m 与 REX.B/W/R/X
  被忽略（实测），`0x66` 仍是前缀硬错误；三条都只下降成一条
  `fence seq_cst`，不碰寄存器/flags/内存。`--lift-all` 的 CPU-feature 分类
  按 ModRM 行与 `/digit` 收窄：只有 `/4../7` 访存形式与 `/0../4` 的 mod=3
  形式仍算未实现，fence 行失败是硬错误。新增 `tests/fixtures/fences.c`：
  已知寄存器/flags、fence 前 store、fence 后 reload，9 条记录在 native、
  提升 native 与 wasm32 上逐字节一致（`tests/run.sh` §8m；总门禁 427 ok /
  1 skip，末行 `PASS: x64lang M4`）。uya-agent 的
  `__memmove_sse2_unaligned_erms` 不再被跳过：重提升 `skipped=86`（原 93）。
  该符号在 20:21 的上游重建后地址从 `0x867c80`/`0x867ca0` 移到
  `0x86ab00`/`0x86ab20`；当前 IR 的 5 个入口（`0x86ab00`、`0x86ab03`、
  `0x86ab20`、`0x86ab61`、`0x86ab8d`）都在 dispatcher 里；wasm32 `-O2` 构建成功，
  `--help` 在提升 native 与 wasm32 上同样以 127 退出——`mprotect`（x86-64
  号 10）未实现返回 `-ENOSYS`，glibc `_dl_protect_relro` 打印
  `cannot apply additional memory protection after relocation: Function not implemented`。
  这是下一个阻塞点，本轮不修。
- 轮次 11（`mprotect`）：`wasm/x64_runtime.c` 新增 `X64_NR_MPROTECT`(10) 与
  `sys_mprotect`。只做参数校验，**不调用宿主 `mprotect(2)`**：`addr` 必须 4 KiB
  对齐，`len == 0` 返回 0，`len < 0`/`addr + len` 回绕 64 位/`prot` 含
  `0x03000007`（READ|WRITE|EXEC|GROWSDOWN|GROWSUP）之外的位（含高 32 位非零）
  返回 `-EINVAL`；合法调用返回 0，是文档化的 **no-op**——本模型没有 MMU，保护
  不生效，文档与代码注释都不声称它生效。新增 `tests/fixtures/mprotect.c`：
  mmap RW → store → mprotect(PROT_READ) → load、恢复 RW、`len=0`、非对齐 addr、
  未知 prot 位（0x10 与 0x100000000）、`addr+len` 回绕共 12 条记录；
  `MPROTECT_NATIVE_ORACLE` 只用于 native 参考构建（Linux 6.12 对回绕区间先报
  `-ENOMEM`，模型契约是 `-EINVAL`），原始内核结果也在测试里单独记录，未隐藏
  差异。总门禁 437 ok / 1 skip / 0 FAIL，末行 `PASS: x64lang M4`。
  uya-agent 用新 runtime 重链（`/tmp/uya-agent-mprotect.native`、`-O2` wasm）：
  `mprotect` 阻塞点已通过，两者 `--help` 都退出 132，下一条 trap 是
  `reason 4 at 0x4015c0`（`frame_dummy`，`uya-agent+0x15c0`）。gdb 回溯显示它由
  已提升的 `__libc_start_main` 调用（guest `0x860e08` 的 init_array 循环
  `call *0x0(%r13,%r15,8)`）。根因：uya-agent 是**无 PT_DYNAMIC 的静态
  ET_EXEC**，`lf_resolve_init` 在 `!e->has_dyn` 时直接返回，`.init_array`
  （`__init_array_start`=0xa67470，唯一项 0x4015c0）没有被 seed；
  `frame_dummy` 与它要调的 `__register_frame_info`(0x8cfc40) 都不在 dispatcher。
  这是下一个阻塞点：静态可执行文件的 init/fini array 发现（从节或
  `__init_array_start/__init_array_end` 符号），本轮不修。
- 下一步：静态 ET_EXEC 的 `.init_array`/`.fini_array` 发现与 seed（`frame_dummy`
  /`__register_frame_info`）；S-1 结构拆分；M3/M4 剩余限制见上。

## 已知风险（摘要，详见 `docs/m1-design.md` §10）

1. c6c 0.6.7 对聚合返回、复合赋值、f-string 枚举等有已知坑；拆分失败则回滚单文件、
   串行化 M1-2/M1-3。
2. 移位/乘除/flags 语义必须有 native 差分，不能只断言“能编译”。
3. wasm `exit` 靠 JS 异常穿过 wasm 栈，`unreachable` 不得当成正常退出。
4. `.wasm` 字节随 clang/wasm-ld 版本变化：只断言同环境两次构建相同。
5. M1 不承诺 libc/BusyBox 全量；真实程序覆盖矩阵属于 M2。
6. c6c 0.6.7 的 `-test` 注册表是固定 512 项，`import` 会重放依赖闭包；M1-2 通过
   去掉 `lift.c6` 对 decode/ir 的冗余直接 import 把 lift 测试装回上限内。M1-7
   需要复核 8 文件命令里每个模块的测试都真的执行（`grep '^PASS:'` 数 = 汇总数）。
