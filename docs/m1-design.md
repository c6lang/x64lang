# M1 设计 — wasm-linux 静态多函数 + syscall runtime

> 状态：实施中。本文是 M1 的工程契约：先定接口与验收，再拆任务。
> 上位文档：`docs/roadmap.md`（M1 范围）、`docs/semantics.md`（语义基线）、
> `docs/coding-style.md`（强制规范）。执行清单见仓库根 `TODO.md`。

## 1. 目标与验收

M1 把 M0 的“能提升”变成“能交付给 Node / 浏览器 Worker 的 wasm-linux 产物”：

1. 一个静态 ET_EXEC 里**从入口可达**的所有直接调用函数都进入同一 LLVM 模块；
2. 系统调用由真正的 runtime 实现（不再是测试 shim）：`read`、`write`、`writev`、
   `close`、`brk`、`mmap`、`munmap`、`clock_gettime`、`getpid`、`exit`、`exit_group`；
3. guest 地址空间显式映射为 image / stack / heap / mmap 四个窗口，越界访问是带
   **客户机地址 + 访问宽度**的诊断 trap；
4. wasm 宿主接口最小化（`fd_write`、`fd_read`、`fd_close`、时钟、`getpid`、`exit`），
   Node 与浏览器 Worker 各一份薄适配层；
5. `x64lang` 仍是纯 IR 生成器，`scripts/build-wasm.sh` 负责 clang → wasm-ld；
   同输入同字节（构建两次 sha256 相同），仓库只提交脚本和参考 sha256，不提交产物；
6. CLI 增加 `--dump-ir`、`--stats`；版本 `0.2.0-m1`；所有错误 `x64lang:` 前缀 + 非零退出。

M1 验收（`./tests/run.sh` 末行 `PASS: x64lang M1`）：

- `hello`/`sumloop`/`aluops`：同一份 `.ll` 经真实 runtime 在 Node 里运行，
  stdout 逐字节一致、退出码一致（不再使用 `wasm_shim.c` 记录式假 runtime）；
- `multi`：互相调用 + 三次系统调用的多函数夹具，native / wasm 结果一致；
- `badaddr`：窗口外读 → 明确的 trap 信息（地址 + 宽度），退出码 134；
- `reachable`：不可达函数里的未支持指令不阻塞提升（证明按可达集提升）；
- `insns`：新增指令子集的 native 差分（退出码 / 输出逐字节一致）；
- 构建两次 `.wasm` 的 sha256 相同；`--dump-ir` / `--stats` 行为有测试；
- C6 模块测试（`c6c -I src -test src/x64/*.c6`）0 失败。

## 2. guest 地址空间（四窗口）

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image | ELF `image_base`（`ET_EXEC` 通常 `0x400000`） | `image_size`（≤ 8 MiB） | `PT_LOAD` 映像，只由 `x64_load_image()` 写入 |
| stack | `0x7fffffe00000` | 64 KiB | guest `rsp` 初值 = 基址 + 大小 |
| heap | `0x0000000004000000` | 4 MiB | `brk` |
| mmap | `0x0000000005000000` | 16 MiB | `mmap` 匿名映射 bump 分配 |

四个窗口都是模块内全局：`@x64_mem`、`@x64_stack`、`@x64_heap`、`@x64_mmap`。
提升器同时发射布局常量（`global i64`），供 runtime C 读取，避免两边写死不一致：

```llvm
@x64_image_base = global i64 <image_base>
@x64_image_size = global i64 <image_size>
@x64_stack_base = global i64 140737479966720
@x64_stack_size = global i64 65536
@x64_heap_base  = global i64 67108864
@x64_heap_size  = global i64 4194304
@x64_mmap_base  = global i64 83886080
@x64_mmap_size  = global i64 16777216
```

地址翻译导出两个函数，越界一律 trap，绝不静默回绕：

```llvm
; 单次访存：width = 1/2/4/8（也接受 16 给运行时内部用）
define ptr @x64_addr(i64 %addr, i64 %width)
; 区间检查：缓冲区（syscall 参数）用；len 可以是 0
define void @x64_check_range(i64 %addr, i64 %len)
```

`x64_addr` 的判定对每个窗口都是 `addr >= base && width <= size && addr - base <= size - width`
（无符号比较，先做减法再比较，避免 `addr + width` 溢出）。

trap 接口带宽度：

```llvm
declare void @__x64_bad_addr(i64 addr, i64 width)
declare void @__x64_trap(i64 where, i64 reason)
```

`reason`：1 = 走出已提升函数末尾，2 = `div`/`idiv` 除零或商溢出，
3 = `ud2`/`int3` 等未定义指令，4 = 未知控制流目标。

## 3. 提升范围：按可达集

`x64.lift` 从 ELF 入口出发，只解码/发射**可达函数**：

1. 入口必须是带长度的 `STT_FUNC` 起点；
2. 函数内每条直接 `call rel32` 的目标必须是一个带长度 `STT_FUNC` 的起点，否则
   带地址 + 字节硬错误；目标入队；
3. 函数内直接 `jmp`/`jcc` 仍必须落在本函数内（跨函数 tail-call 是 M2 的 dispatcher）；
4. 不可达的函数符号不解码、不发射——这是“能提升部分真实二进制”的关键，
   但**可达范围内**的未支持指令仍是硬错误。

可达集按地址升序发射，保证 IR 确定性。`--lift-all` 不是 M1 的接口（M2 再议）。

## 4. 指令子集扩展（M1 新增）

语义仍以 `docs/semantics.md` 为准，本文只列出 M1 必须落地的清单。所有新增指令
必须有解码单测 + native 差分夹具；不支持的形式（如 `0x66` 通用 16 位操作数、
`adc/sbb`、间接 `call/jmp`、SSE）继续硬错误。

- 栈/帧：`leave`；`push imm8/imm32`；`push r/m64`；`ret imm16`；
- 传送：`movsx r, r/m8/16`；`xchg r/m, r`（含 `xchg rax, r`）；`bswap r32/64`；
- 算术：`neg`、`not`；`imul r, r/m`（`0f af`）、`imul r, r/m, imm8/32`（`6b`/`69`）、
  单操作数 `mul`/`imul`/`div`/`idiv`（`f7 /4..7`）；`cdq`/`cqo`（`99`）；
- 移位：`shl`/`shr`/`sar` 的 `1`/`imm8`/`cl` 形式（`d0/d1/d2/d3/c0/c1`），
  计数掩码、`count == 0` 不改 flags、CF/OF 逐条按 Intel 手册；
- 条件：`setcc r/m8`（`0f 90..9f`）、`cmovcc r, r/m`（`0f 40..4f`），
  复用同一套 flags 读取（`jcc_cond` 的 IR 形状抽成共享函数）；
- 其它：多字节 `nop`（`0f 1f /0`、`66 0f 1f /0`、`66 90`）；
  `ud2`（`0f 0b`）/`int3`（`cc`）→ 带地址 trap。

`0x66` 只在这些 `nop` 形式里接受；通用 16 位操作数形式留到 M2，保持硬错误。

## 5. syscall runtime

一个共享的 C 文件 `wasm/x64_runtime.c`，同时编译到 **wasm32**（真实运行）和
**native x86-64**（差分参考）：

- 不依赖 libc：自带 `memcpy`/`memset`，只用内置类型（`unsigned long long`）；
- 导出 `i64 __x64_syscall(nr, a1..a6)`：按 Linux x86-64 ABI，`rax` 返回值，
  错误返回 `-errno`；
- 导出 `__x64_bad_addr(addr, width)` / `__x64_trap(where, reason)`，打印
  `x64lang: ...` 到 fd 2 后退出（native）或进宿主 trap（wasm）；
- `brk`：当前 break 从布局常量读，失败返回旧 break（Linux 语义）；
- `mmap`：仅支持 `MAP_PRIVATE|MAP_ANONYMOUS`，4 KiB 对齐，bump 分配，返回基址；
  其它标志 `-ENODEV`/`-EINVAL` 硬失败；`munmap` 从固定表里释放（不回收复用，
  写进语义文档）；`writev` 校验每个 iovec（16 字节 `{u64 base, u64 len}`）；
- 缓冲区一律先 `x64_check_range`，越界即 trap。

宿主接口（wasm import，module `env`）：

```c
int  __x64_host_fd_write(int fd, void *ptr, int len);   /* bytes 或 -errno */
int  __x64_host_fd_read(int fd, void *ptr, int len);
int  __x64_host_fd_close(int fd);
int  __x64_host_clock_gettime(int clk, void *sec, void *nsec);
int  __x64_host_getpid(void);
void __x64_host_exit(int code);                          /* JS 抛 X64Exit */
```

native 版本在同一文件用内联 `syscall` 实现同名函数（`__x64_host_exit` 直接
`exit_group`）。`x64_addr` / `x64_check_range` / 布局常量由提升后的 IR 提供，
runtime 只声明 `extern`，两边不复制数字。

## 6. 宿主适配层

- `wasm/host-node.mjs`：`createRuntime({ wasm, argv, env, stdin, stdout, stderr })`，
  `run()` 返回 `{ exitCode }`；fd 0/1/2 接 Node 标准流，其它 fd `-EBADF`；
  捕获 `X64Exit` 作为正常退出；`WebAssembly.RuntimeError` 变成可读诊断。
- `wasm/host-worker.mjs`：浏览器 Worker 版，`createWorkerHost(scope)`，用
  `postMessage` 流式转发 stdout/stderr，stdin 走预注入缓冲；入口文件负责
  `self.onmessage`。
- 两个适配层共享同一份 import 名字表；Node 侧用 `fs.readSync(0)`/`writeSync`，
  浏览器侧 fd 0 读注入缓冲、fd 1/2 发消息。

## 7. 构建与可复现

`scripts/build-wasm.sh <input.elf> <output.wasm>`：

```sh
build/x64lang <input.elf> -o build/<name>.ll
clang --target=wasm32 -O2 -Wno-override-module -nostdlib \
      -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
      build/<name>.ll wasm/x64_runtime.c -o <output.wasm>
sha256sum <output.wasm> > <output.wasm>.sha256
```

- 不写时间戳、不写绝对路径进 IR；同一输入两次构建字节相同；
- 仓库不提交 `.wasm`；`tests/run.sh` 断言“构建两次 sha256 相同”，
  `docs/wasm.md` 记录参考环境的 sha256（工具链版本变化时更新）。

## 8. CLI

```text
x64lang <elf> -o <out.ll> [--dump-ir] [--stats] [--dump-symbols]
x64lang --version   # x64lang 0.2.0-m1
```

- `--dump-ir`：提升成功后把 IR 打到 stdout（仍写 `-o` 文件）；
- `--stats`：stderr 输出 `x64lang: stats functions=N instructions=M syscalls=K traps=T`；
  计数来自 lifter 的出参 `Stats`，失败不打印 stats；
- 失败不留下半截 `.ll`（沿用 M0 约定）。

## 9. 任务拆分与文件所有权（并行开发约束）

| 任务 | 文件所有权 | 依赖 |
| --- | --- | --- |
| M1-0 lift 拆分（行为不变） | `src/x64/lift.c6` → `machine.c6`/`lower.c6` | 无 |
| M1-1 解码器扩展 | `src/x64/decode.c6` | 无 |
| M1-2 地址模型 + 可达集 | `src/x64/machine.c6`、`src/x64/lift.c6` | M1-0 |
| M1-3 指令 lift | `src/x64/lower.c6` + 差分夹具 | M1-0、M1-1 |
| M1-4 runtime C | `wasm/x64_runtime.c` | 接口已定（本文） |
| M1-5 宿主 + 构建脚本 | `wasm/host-*.mjs`、`scripts/build-wasm.sh` | 接口已定（本文） |
| M1-6 CLI | `src/main.c6`、`src/x64/lift.c6`（Stats 出参） | M1-2 |
| M1-7 夹具 + 测试整合 | `tests/fixtures/*`、`tests/*.sh`、`tests/run.sh` | M1-2..M1-6 |
| M1-8 文档 | `docs/*`、`README.md`、`TODO.md` | 全部 |

并行规则：同一时间只允许一个任务写同一文件；跨任务验证命令统一用
`flock /tmp/x64lang-verify.lock ...` 串行化，避免共享 `build/` 互相踩。

## 10. 风险与对策

1. **c6c 拆分风险**：模块间结构体/枚举共享或 `try` 传播可能触发 c6c 0.6.7 的坑。
   对策：M1-0 的验收是“IR 逐字节不变 + 全部测试通过”，失败则回滚为单文件，
   把 M1-2/M1-3 改为串行。
2. **指令语义错误**：移位/乘除/flags 是重灾区。对策：每个新增指令都有 native
   差分（提升后运行 vs 原二进制运行），不只断言“能编译”。
3. **wasm 宿主 trap/exit 语义**：`exit` 用 JS 异常穿过 wasm 栈，必须由适配层统一
   捕获；`unreachable` 不能被当成正常退出。对策：Node 适配层 + 专项测试覆盖
   正常退出、`__x64_trap`、`bad_addr` 三条路径。
4. **可复现性**：clang/wasm-ld 版本差异会改变字节。对策：测试只断言“同环境两次
   构建相同”，参考 sha256 记录工具链版本。
5. **范围膨胀**：M1 不承诺跑 BusyBox/libc 全量；不计入真实 CLI 覆盖，真实程序
   放到 M2 的覆盖矩阵。
6. **可达集误判**：跳转表/间接调用仍硬错误；只跟随直接 `call`，不猜测。
