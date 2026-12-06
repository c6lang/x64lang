# x64lang 产品定义（v0）

> 目标：**做产品，不是做研究 demo。**
> 本文是产品假设与 MVP 边界，不是已完成的商业计划；数字/客户判断需要后续验证。
> 与 `docs/design.md`/`docs/semantics.md` 冲突时，以可验证的语义和真实客户 PoC 为准。
> 实现进度以 `README.md` 与 `docs/roadmap.md` 为准：M2 已按闭集多 DSO 落地
> （`0.3.0-m2`），M3 的产品表面（ESM 包、ABI 3、Worker、流式、诊断、缓存）
> 已按 `0.4.0-m3` 落地；M3 的总门禁 `PASS: x64lang M3` 已由 M3-A
> （`0fc0105`）接入 `tests/run.sh`。本文 §5 的 M2/M3 条目已改写为 as-built，其余仍是
> 产品假设。

## 1. 一句话

**x64lang 把 x86_64 Linux 二进制变成可重编译的 LLVM IR；首个产品垂直是
wasm-linux：让同一份受控程序在 wasm32 上重新生成，而不是逐条模拟。**

后续目标才包括 ARM64 / RISC-V / x86_64。卖点是**迁移工具链 + 可验证的
正确性**，不是“破解/运行任意闭源软件”。

## 2. 问题与客户

### 2.1 真实痛点

- 只有 x86_64 二进制、源码丢失或不可重建，无法迁到 ARM64 云/边缘。
- 浏览器/插件沙箱需要 wasm，但旧程序只有 x86 ELF。
- 模拟器（QEMU/Box64/FEX/Rosetta）能跑，但性能/启动/可审计性不满足生产。
- 安全审计/供应链要求可读的 IR、可复现构建、明确的未支持指令清单。
- 现有 lifter（McSema/RetDec/Remill）偏研究/反编译，不提供产品化的
  DSO 多模块、运行时 ABI、差分验证、支持与许可流程。

### 2.2 首批目标客户（按优先级）

1. **浏览器/边缘 wasm 沙箱产品**：需要把受控的 x86_64 Linux 工具链/CLI
   跑进 wasm，要求确定性、内存隔离、无 JIT、无 x86 模拟器主循环。
2. **有 x86_64 Linux 自研二进制的 ISV/企业**：源码在但构建链老旧，或部分
   第三方 DSO 只有二进制；先迁 wasm，后续再评估 ARM64。
3. **遗留软件维护/迁移服务商**：按项目交付，愿意为“能验证的迁移”付费。
4. **需要可审计 IR 的安全/合规团队**：不是运行恶意软件，而是分析自有二进制。

### 2.3 第一个垂直：wasm-linux（已决策）

**先做 wasm32-linux，不先做 ARM64。** 目标是让 x64lang 产出的 LLVM IR
经 LLVM wasm32 后端编译后，能在 wasm-linux 运行时（Node/浏览器 Worker）里
执行真实的 x86_64 Linux 程序子集。

首个垂直的边界：

- 输入：客户**有权使用**的 x86_64 Linux ELF/DSO；M1 是静态非 PIE，M2 起是
  一个主程序 + `DT_NEEDED`/`--lib` 给出的闭集 DSO（≤16 模块）。
- 输出：wasm32 模块 + `__x64_syscall`/内存/运行时 shim；M2 起还有模块元数据、
  `dlopen`/`dlsym`/`dlclose`/`dlerror` 与 `__x64_smc` 入口；不是 x86 ELF 解释器。
- 运行环境：Node 主线程、Node `worker_threads` 和浏览器 module Worker。
  M3 **不使用** `SharedArrayBuffer`，所以不要求 COOP/COEP；浏览器腿只连
  `127.0.0.1` 的本地静态服务器，Chromium 110+ 是测试基线。
- 首个可演示对象：自有/开源许可的小型 CLI（hello、coreutils/BusyBox 子集），
  不是“任意闭源软件”；M2 的演示是多 DSO 程序，M3 的演示是同一夹具在
  Node 主线程、Node Worker、Chromium Worker 上 byte-identical。
- 先解决：窗口化客户机地址空间（wasm32 上没有通用 4 GiB）、guest
  内存映射、syscall（write/exit/brk/mmap）、确定性、差分测试；M2 加了
  闭集 `dlopen`，M3 加了 Linux 初始栈（argv/env）与结构化 trap；TLS/线程/
  信号仍未做。
- 验收必须包含：LLVM IR 可编译为 wasm32；在 wasm-linux 宿主真实输出；
  与 native/qemu 的 stdout/exit code 差分；未支持指令硬错误。

**为什么先 wasm-linux**：浏览器/边缘沙箱对“无模拟器、可审计、可移植”的需求
最直接；现有 wasm-linux 宿主和 wasm Alpine 资产可以复用；ARM64 作为第二个
后端，等 wasm 前端/运行时稳定后再做，避免同时背两套 ABI。

**不服务**：没有输入授权的闭源软件分发、破解/绕过授权、DRM/反作弊、恶意软件。

## 3. 产品形态

### 3.1 核心交付

```text
x64lang CLI（目标形态）
  x64lang inspect app            # ELF/DSO/symbols/unsupported 报告
  x64lang lift app -o app.ll     # 确定性 LLVM IR
  x64lang verify app --native    # 差分/覆盖/性能报告
  x64lang build app --target wasm32        # 首个垂直
  x64lang build app --target aarch64|riscv64|x86_64  # 后续
```

> 当前实现（`0.4.0-m3`）是 CLI + ESM 包：CLI 为
> `x64lang <input> -o <out.ll> [--lib <dep.so>]... [--lift-all]
> [--dump-ir|--dump-symbols|--stats] [--cache-dir <dir>|--no-cache]`，另有
> `--notice`/`--version`/`--help`；运行时 API 为 `createRuntime({ wasm,
> argv, env, stdin, stdout, stderr, signal, timeoutMs, cacheDir,
> captureLimit, maxOutputBytes })` 与 `createWorkerRuntime(...)`。
> `inspect`/`verify`/`build` 子命令仍是产品目标，未实现。

产品由五层组成：

| 层 | 内容 | 产品价值 |
|---|---|---|
| Frontend | ELF/DSO 读取、x86_64 解码、CFG/符号/重定位、LLVM IR | 把二进制变可移植源 |
| Semantic contract | 支持的 ISA/ABI/未定义行为清单、硬错误 | 可审计、可报价 |
| Runtime (ABI 3) | syscall/内存/闭集 dlopen/SMC 诊断、初始栈、trap 记录 | 让 IR 真能跑、能诊断 |
| Package/API | `x64lang/api`、DOM-free core、Node/browser Worker、流式/取消 | 让客户能集成 |
| Verifier | 差分测试、覆盖率、性能/内存报告 | 客户敢上线 |

### 3.2 不做的

- 不做“任意 x86_64 一键全自动”；M0-M3 只承诺受控子集。
- 不做官方 Alpine/Windows/macOS 全量兼容的营销话术。
- 不做反调试、解密、绕过 license 的功能。
- 不在没有输入授权的情况下代客户分发翻译后的二进制。

## 4. 差异化（必须用实测支撑，不能只写 PPT）

| 对手/路线 | 优势 | x64lang 的差异 |
|---|---|---|
| QEMU/Box64/FEX/Rosetta | 成熟、动态代码可跑 | AOT IR、可审计；无动态兜底 |
| CheerpX / qemu-wasm | 浏览器可用 | 不自带 x86 模拟器；输出标准 LLVM IR，可脱离浏览器 |
| McSema / Remill | 研究级 lifting | 闭集多 DSO + 运行时；**不复制 AGPL 代码** |
| RetDec | 反编译到 C/IR | 面向重编译而非可读 C；确定性 IR + 差分验证 |
| 手写移植/重写 | 质量最高 | 成本/周期；x64lang 用于“无法重写”的长尾 |

**真正的护城河**：语义覆盖表 + 差分验证语料 + 多 DSO 运行时 + 行业 PoC 经验，
不是“有一个 LLVM 前端”。

## 5. MVP 与产品里程碑

### M0（工程验证，内部）

- 静态、单模块、无 libc 的 hello/sumloop；ELF64 + 有界解码 + LLVM IR。
- 验收：native/wasm 输出一致；未知指令硬错误；`./tests/run.sh` PASS。
- **这不是可售产品**，只证明管线。

### M1（wasm-linux 可演示 alpha）

- 静态多函数、基本 libc 子集、wasm-linux syscall runtime（write/exit/brk/
  mmap 优先），输出 wasm32；native 仅作差分参考，不是产品目标。
- 验收：3 个真实 CLI 工具（自有/开源许可）在 wasm-linux 宿主差分通过；
  `x64lang inspect` 报告覆盖/未支持指令。
- 产品动作：CLI 打包、错误 UX、LICENSE/NOTICE、wasm 性能基线（对比
  qemu-wasm/原生）。

### M2（wasm-linux 可 PoC beta）— 已实现，版本 `0.3.0-m2`

- 已实现：一个程序 = 一个 LLVM 模块；`DT_NEEDED`/`--lib` 闭集多 DSO
  （≤16 模块）；直接跨模块调用 + `@__x64_call` 间接 dispatcher（未知目标
  reason 4）；重定位 `RELATIVE`/`GLOB_DAT`/`JUMP_SLOT`/`64`/`PC32`/`PLT32`/
  `COPY` 等；闭集 `dlopen`/`dlsym`/`dlclose`/`dlerror`；init/fini 顺序；
  `@x64_store_addr` 的 SMC 诊断（trap，不重提升）。
- 明确未实现：TLS/线程/信号、任意 `.so` 热加载/卸载、惰性绑定、PLT 提升、
  JIT/解释器回退、`STT_GNU_IFUNC` 符号查找（`DT_RELR` 的 packed bitmap 会解码成
  `R_X86_64_RELATIVE`；argv/env 由 M3 的初始栈补上，见下）。
- 验收：`./tests/run.sh` 末行 `PASS: x64lang M2`（172 ok / 0 FAIL / 1 skip），
  `tests/m2_runtime.sh` 29 ok，C6 单元测试全绿；三路差分（native/提升
  native/wasm32）42；`smc_trap`/`badcall` 只对诊断与退出码断言。
- 产品动作：私有 beta、支持合同模板、输入授权确认、安全审查。
- ARM64/RISC-V 在此之后作为第二后端，复用同一 IR/语义契约。

### M3（wasm-linux 可交付 v1 的工程表面）— 已实现，版本 `0.4.0-m3`

- 已实现（每条都有窄测）：
  - ABI 3：`x64_program_abi`/`x64_runtime_abi` 探针、Linux 形状初始栈
    （argv/env，无参数时保持 M2 常量 `rsp`）、144 字节冻结 trap 记录 +
    `@x64_diag_fn_*` 诊断表；
  - ESM 包表面：`x64lang/api`、`x64lang/core`、`x64lang/worker`，
    Node >= 20、零运行时依赖、MIT；DOM-free core + 惰性 Node 适配层；
  - `createRuntime`/`createWorkerRuntime`/`createNodeWorkerFactory`/
    `createBrowserWorkerFactory`/`workerUrl`；Node Worker 与浏览器 module
    Worker 共用同一协议，无共享内存；
  - 流式 sink、捕获/截断、`maxOutputBytes`、`AbortSignal`/`timeoutMs`
    （主线程协作式，Worker 硬终止）；
  - `X64TrapError` 面板（地址/字节/符号/模块/偏移）与 `X64HostError.code`；
  - `--notice`、`--version`、`--help`，以及 lift 缓存（build-id/SHA-256 +
    选项 + 版本）与 Node wasm 缓存（显式 `cacheDir`）；
  - 离线窄测：`tests/m3_*.sh`，Chromium 缺失时 skip，存在但 CDP 失败是
    FAIL。
- 总门禁：`tests/run.sh` L20–L38 + 末行 `PASS: x64lang M4`（M3-A
  `0fc0105`、M4-3 `feaea5d`）；本机 227 ok / 1 个有说明的 skip（M1/M2 172、
  M3 53、M4 2），688 个 C6 单元测试 0 失败。
- 仍需完成/不承诺：
  - 浏览器 Cache API 未实现（只有进程内 Map）；Node-worker 冷启动预算
    尚未断言（`tests/budget.mjs` 只对 wasm 体积与主线程冷启动做硬闸）。
  - `S-1` 文件规模拆分未做；大端后端与未对齐原子未验证（M4 已覆盖小端
    aarch64/riscv64）。
  - **不是安全边界**：运行时假设输入已授权，客户机代码的可信度由 wasm
    引擎隔离负责。
- 产品动作（未完成）：真实客户 PoC、支持/SLA、定价与许可证选择。
- 第二垂直（ARM64）必须等 wasm v1 的语义/验证/支持流程跑通后再启动。

## 6. 商业模式（候选，未定）

1. **Open-core**：CLI/IR 前端开源（如 Apache-2.0/MIT），企业版含 DSO 运行时、
   验证云服务、支持/SLA。
2. **迁移服务**：按项目收费；工具内部使用，交付客户自有二进制/IR。
3. **OEM/SDK**：把 frontend/runtime 嵌入客户的构建/沙箱产品。
4. **验证订阅**：持续回归/覆盖/性能报告。

定价必须绑定“节省的迁移成本/性能/合规价值”，不能按“翻译了多少条指令”卖。

## 7. 许可与法律（产品硬约束）

- 翻译不改变版权；输出是输入软件的另一种表示，仍受原许可证约束。
- 客户必须证明其有权翻译/分发输入二进制；我们在合同/CLI 中明确。
- GPL/LGPL/AGPL 输入：衍生/分发义务由客户承担；我们不提供“洗许可证”。
- 不复制 McSema（AGPL-3.0）代码；只参考公开语义/文档，保留出处。
- 本项目代码的许可证已是 MIT（`LICENSE`/`NOTICE` 随包分发）；第三方 NOTICE
  必须完整；商业分发前做法律审查。
- 专利（ISA/翻译技术）、出口管制、DMCA 反规避需单独评估。

## 8. 成功指标

| 指标 | M1（wasm-linux） | M2（wasm-linux） | M3（产品表面） | 产品意义 |
|---|---|---|---|---|
| 指令/函数覆盖 | 受控 fixture 100% | 受控多 DSO 程序 | 同一受控子集 + 闭集 DSO | 可报价的边界 |
| 未知指令 | 硬错误 100% | 硬错误 + 报告 | 硬错误 + `in <symbol>` | 不静默错译 |
| wasm 差分通过 | 3/3 CLI | 1 个客户程序（待验证） | Node/Worker/Chromium 同字节 | 正确性证据 |
| 性能 | 记录 wasm 基线 | 对比 qemu-wasm/原生 | 体积/冷启动硬预算 | 是否值得迁 wasm |
| 首次 PoC 周期 | — | ≤2 周 | 包/API 已就绪，待客户 | 销售可行性 |
| 客户签收 | — | 1 个 | 待真实客户 | 产品验证 |

## 9. 关键风险

1. **正确性**：动态代码/dlopen/自修改/信号/TLS 是长尾；M2 已把 SMC 与未知
   间接目标做成硬错误，M3 把它们变成可读的 `X64TrapError`；其余尚未支持，
   不做假回退。
2. **覆盖成本**：x86_64 指令/ABI 面巨大；按客户 PoC 驱动，不做全量。
3. **性能**：AOT 不一定赢好 JIT；用实测决定目标场景。
4. **法律**：输入授权/许可证/专利；没有律师意见不签大单。
5. **竞争**：大厂/开源替代多；差异化必须在验证/支持/垂直场景。
6. **期望管理**：M0 不是产品；M3 的“产品化”只指可安装/可运行/可观察/可
   诊断/有边界/可离线验收，不等于 SaaS 或安全沙箱。

## 10. 已决策与待决策

已决策：

- **首个垂直：wasm-linux**（wasm32 + Node/浏览器 Worker）；ARM64/RISC-V 后置。
- 产品名/仓库名：**x64lang**；本地仓库 `/media/winger/_dde_data/x64lang`。

仍需决策：

- 首个客户/输入：自有程序？开源程序？第三方 DSO？
- 许可证：**MIT 已定**（`LICENSE`）；是否另做双许可/闭源企业版仍待定。
- 交付：CLI 本地 / 私有云 / OEM SDK？
- 是否把 wasm-linux 运行时作为独立开源组件，还是产品内嵌？

在这些决策前，工程继续按 M3 之后推进；不把结果包装成已可售产品。
