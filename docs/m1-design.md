# M1 设计 — wasm-linux 静态多函数 + syscall runtime

> 状态：已实现并通过 M1 验收（`PASS: x64lang M1`）。本文是 M1 的工程契约：
> 先定接口与验收，再拆任务；实现与契约的差异集中在 §11。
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

M1 验收（`./tests/run.sh` 末行 `PASS: x64lang M1`，93 个 ok / 0 FAIL）：

- `hello`/`sumloop`/`aluops`：同一份 `.ll` 经真实 runtime 在 native 与 wasm32/
  Node 里运行，stdout 逐字节一致、退出码 0/55/45 一致。M1 删除了 M0 的测试假
  runtime，测试只链接 `wasm/x64_runtime.c`；
- `multi`：互相调用 + `write`/`writev`/`write` 三次非 exit 系统调用的多函数
  夹具，native / wasm 输出逐字节一致，退出 26；
- `badaddr`：窗口外 store → `x64lang: bad guest address 0x0000000000001000
  width 8`，退出码 134；
- `reachable`：不可达函数里的 SSE 指令不阻塞提升（证明按可达集提升），IR 里
  没有 `dead_sse`，活路径退出 7；
- `insns`：新增指令子集的 native 差分，59 条记录 stdout 逐字节一致、退出码
  一致；`divzero`/`idivovf` 与 `ud2`/`int3` 的 trap 路径也覆盖；
- 构建两次 `.wasm` 的 sha256 相同；`--dump-ir` / `--stats` 行为有测试；
- C6 模块测试（8 文件 `c6c -I src -test src/x64/*.c6`）491 test(s)，0 失败。

实际验收命令见 §8；逐条偏差见 §11。

## 2. guest 地址空间（四窗口）

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image | ELF `image_base`（`ET_EXEC` 通常 `0x400000`） | `image_size`（M1 原文 ≤ 8 MiB；当前 `IMAGE_MAX` = 16 MiB，见 `docs/m2-design.md` §3.1） | `PT_LOAD` 映像，只由 `x64_load_image()` 写入 |
| stack | `0x7fffff010000` | 8 MiB | guest `rsp` 初值 = 基址 + 大小 |
| heap | `0x0000000004000000` | 4 MiB | `brk` |
| mmap | `0x0000000005000000` | 16 MiB | `mmap` 匿名映射 bump 分配 |

四个窗口都是模块内全局：`@x64_mem`、`@x64_stack`、`@x64_heap`、`@x64_mmap`。
提升器同时发射布局常量（`global i64`），供 runtime C 读取，避免两边写死不一致：

```llvm
@x64_image_base = global i64 <image_base>
@x64_image_size = global i64 <image_size>
@x64_stack_base = global i64 140737471643648
@x64_stack_size = global i64 8388608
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
- 导出 `i64 __x64_syscall(ptr st, i64 nr, i64 a1..a6)`：第一个参数是本次执行的
  `%x64.state`（运行时只通过它读写客户机状态，没有全局变量），其余按
  Linux x86-64 ABI，`rax` 返回值，错误返回 `-errno`；
- `arch_prctl`(158)：FS/GS 基址就住在 `%x64.state` 的最后两个成员里，
  `ARCH_SET_FS`/`ARCH_SET_GS`/`ARCH_GET_FS`/`ARCH_GET_GS` 读写它们，
  其它 `code` → `-EINVAL`，越界基址 → `-EPERM`，GET 的指针不在窗口内 →
  `-EFAULT`（基址本身只存数，不是线程局部存储）；
- 导出 `__x64_bad_addr(addr, width)` / `__x64_trap(where, reason)`，打印
  `x64lang: ...` 到 fd 2 后退出（native）或调用宿主 exit（wasm）；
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
- 两个适配层共享同一份 import 名字表；Node 侧用 `fs.readSync(0)` 读 stdin，
  用 `process.stdout/stderr.write` 或自定义 sink 写 stdout/stderr，浏览器侧
  fd 0 读注入缓冲、fd 1/2 发消息。

## 7. 构建与可复现

`scripts/build-wasm.sh <input.elf> <output.wasm>`：

```sh
build/x64lang <input.elf> -o build/<name>.ll
clang --target=wasm32 -O2 -Wno-override-module -nostdlib \
      -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory -Wl,--allow-undefined \
      build/<name>.ll wasm/x64_runtime.c -o <output.wasm>
sha256sum <output.wasm> > <output.wasm>.sha256
```

- 不写时间戳、不写绝对路径进 IR；同一输入两次构建字节相同；
- `--native` 用同一份 IR 和 `wasm/x64_runtime.c` 链接宿主参考程序
  （`-Wl,-e,_start`），供测试做差分；
- 仓库不提交 `.wasm`；`tests/run.sh` 对 `hello` 和 `multi` 断言“两次构建
  字节相同、sha256 相同”，`docs/wasm.md` 记录参考环境的 mock sha256（工具链
  版本变化时更新）。

## 8. CLI

```text
x64lang <elf> -o <out.ll> [--dump-ir] [--stats] [--dump-symbols]
x64lang --version   # x64lang 0.2.0-m1
```

- `--dump-ir`：提升成功后把 IR 打到 stdout（若同时给了 `-o` 也写文件）；
- `--stats`：stderr 输出 `x64lang: stats functions=N instructions=M syscalls=K traps=T`；
  计数来自 lifter 的出参 `Stats`，失败不打印 stats；
- 失败不留下半截 `.ll`（沿用 M0 约定）。

M1 的实际验收命令（本机用 `flock /tmp/x64lang-verify.lock` 串行化）：

```sh
./build.sh
flock /tmp/x64lang-verify.lock ./tests/run.sh          # PASS: x64lang M1
flock /tmp/x64lang-verify.lock ./tests/insns.sh        # PASS: insns differential
flock /tmp/x64lang-verify.lock ./tests/wasm_runtime.sh # PASS: wasm runtime M1
node tests/host_worker_smoke.mjs                       # PASS: host worker smoke
c6c -I src -test src/x64/types.c6 src/x64/diag.c6 src/x64/elf.c6 \
    src/x64/decode.c6 src/x64/ir.c6 src/x64/machine.c6 src/x64/lower.c6 \
    src/x64/lift.c6                                    # 491 test(s), 0 failure(s)
```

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

## 11. 实现与契约的差异（as built）

1. **`_start` 带 `stackrealign`**：`define i64 @_start() #0`，并发射
   `attributes #0 = { "stackrealign" }`。native 差分用 `-Wl,-e,_start` 直接
   进入 C 函数，内核给的 `rsp` 是 16 字节对齐，不重整会在 clang 的对齐 SSE
   spill 上崩溃；wasm32 没有这个入口约定，属性无害。对应提交 `38b225a`。
2. **`x64.elf` 的 catch 体改写**：重建后的 c6c 0.6.7 严格执行“catch 体必须以
   `return`/`err`/`goto` 结尾”，空文件/目录两个测试原本以条件 `return` 结束，
   改成置失败标志后 `goto` 到原有的 post-catch 检查；断言语义不变。对应提交
   `0c4809b`。
3. **c6c `-test` 的 512 项注册表上限**：`import` 会文本重放依赖闭包的测试块。
   `x64.lift` 因此不直接 import `decode`/`ir`（它们经 `machine`/`lower` 间接
   内联），8 文件命令的 491 个测试才能全部注册并执行；`tests/run.sh` 用
   `grep -c '^PASS:'` 必须等于汇总的 test 数来防止“少跑但显示通过”。
4. **64 位除法的无 libcall 实现**：`udiv128_loop` 用 64 步 restoring 除法
   （i128 余数 + `lshr`/`sub`/`select`），避免 `udiv i128` 降成 `__udivti3`。
   `-nostdlib` 的 native/wasm 测试链接不提供该 libcall；8/16/32 位形式仍用宿主
   的 64 位除法。
5. **M1-7 的夹具名**：`tests/fixtures/` 下是 `hello.c`、`sumloop.c`、`aluops.c`、
   `multi.c`（互调 + `write`/`writev`/`write`）、`badaddr.c`（地址 + 宽度 trap）、
   `reachable.c`（不可达 SSE）、`badop.c`（提升期硬错误）、`insns.c`（指令差分）、
   `divzero.c`（#DE：64/32 位 × 除零/商溢出）、`ud2.c`（`ud2`/`int3`）。
   `tests/insns.sh` 负责指令与 trap 差分，`tests/run.sh` 负责其余夹具的
   native/wasm32 一致性。
6. **M1-8 之后修复的语义缺口（M1-9/M1-10）**：`inc/dec` 的 `OF` 过去按“结果/源
   是否等于 -1/0”判断，与 Intel 的溢出规则不一致。现在 `src/x64/lower.c6` 的
   `emit_incdec` 把 `size_sign(size)` 截断到 W 位，`inc` 用 W 位结果、`dec` 用
   W 位源与它做 `icmp eq`（形状与 `neg` 的 `INT_MIN` 检查一致），`ZF/SF/PF` 与
   保留 `CF` 的行为不变。`src/x64/decode.c6` 补上 `0xFE /0,/1`（`r/m8`，`REX.W`
   不会加宽）的 `inc/dec` 解码，`0xFF /0,/1`（`r/m32/64`）保持原样。
   `tests/fixtures/insns.c` 的 `incdec` 差分记录覆盖 8/32/64 位的
   `INT_MAX`/`INT_MIN` 环绕与 `dec 0` 反例（旧的 -1/0 判断在这些位置给出相反的
   `OF`），`incdec8` 再把四个字节边界的结果与 `OF` 位单独打包；native 与提升后
   stdout 逐字节一致，记录数 58→59。
