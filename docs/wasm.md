# wasm 运行时与宿主层（M1-4 / M1-5 / M2-7）

> 状态：M1 的 wasm 路径与 M2 的 dlopen/SMC runtime 都已实现并通过验收。
> 上位文档：`docs/m1-design.md` §2/§5/§6/§7、`docs/m2-design.md`
> §3.6/§6.5/§8/§9；逐条语义基线：`docs/semantics.md`；编码规范：
> `docs/coding-style.md`。本文描述 wasm 侧的运行时契约、宿主 ABI、构建方式和
> 已知限制。

## 1. 文件与职责

| 文件 | 职责 |
| --- | --- |
| `wasm/x64_runtime.c` | syscall + dlopen + SMC runtime（wasm32 与 native 各编一次） |
| `wasm/host-node.mjs` | Node 宿主层：`createRuntime({ wasm, argv, env, stdin, stdout, stderr })` → `{ run() }` |
| `wasm/host-worker.mjs` | 浏览器 Worker 宿主层：`createWorkerHost(scope)`，消息式 stdout/stderr/exit |
| `scripts/build-wasm.sh` | 提升 ELF → IR → wasm32 / native；写 sha256；不重建编译器 |
| `tests/run_host.mjs` | 用真实 Node 宿主跑一个 `.wasm` 并比较 stdout/退出码/诊断 |
| `tests/wasm_runtime.sh` | M1 runtime + Node 宿主自测（mock 模块，不依赖提升器） |
| `tests/m2_runtime.sh` | M2 dlopen/dlsym/dlclose/dlerror + SMC 自测（mock 模块） |
| `tests/host_worker_smoke.mjs` | Worker 宿主自测（假 scope + 极小 wasm） |

`wasm/x64_runtime.c` 不包含任何头文件、不依赖 libc。它只声明提升模块提供的
地址模型、模块元数据与布局常量，自己不带任何布局数字。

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
```

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image（模块 0） | `ET_EXEC` 基址或 `0x10000000` | `image_size` ≤ 8 MiB | 主程序 |
| module（id 1..n） | `0x10000000 + id * 0x01000000` | `image_size` ≤ 8 MiB | DSO |
| stack | `0x7fffff800000` | 64 KiB | guest `rsp` |
| heap | `0x4000000` | 4 MiB | `brk` |
| mmap | `0x5000000` | 16 MiB | 匿名映射 bump 分配 |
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

## 3. 系统调用

`long long __x64_syscall(nr, a1..a6)` 按 Linux x86-64 ABI 返回：成功是结果，
失败是 `-errno`。已实现：

| nr | 名称 | 参数 | 行为 |
| --- | --- | --- | --- |
| 0 | `read` | `fd, buf, count` | `count == 0` 返回 0 且不碰指针；否则校验/翻译缓冲区后交给宿主 |
| 1 | `write` | `fd, buf, count` | 同上 |
| 3 | `close` | `fd` | fd 交给宿主；Node/Worker 只维护 0/1/2 的开关状态，重复 close 为 `-EBADF` |
| 9 | `mmap` | `addr, len, prot, flags, fd, off` | 仅 `MAP_PRIVATE|MAP_ANONYMOUS`，见 §4 |
| 11 | `munmap` | `addr, len` | 仅整段释放，见 §4 |
| 12 | `brk` | `addr` | 当前 break 从 `x64_heap_base` 起；`brk(0)` 返回当前值；区间外返回旧值 |
| 20 | `writev` | `fd, iov, count` | 每项 16 字节 `{ u64 base, u64 len }`，`count <= 1024`；零长度项跳过 |
| 39 | `getpid` | — | wasm 恒为 1；native 为真实 pid |
| 60 | `exit` | `status` | 调宿主 exit，绝不返回；状态取低 8 位 |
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
- **clock_gettime**：只支持 `CLOCK_REALTIME`(0) 与 `CLOCK_MONOTONIC`(1)，其它时钟
  返回 `-EINVAL`（两个宿主实现一致，避免 native/wasm 差分漂移）。
- **退出码**：运行时就做 `status & 0xff`，与 POSIX `wait(2)` 保留的 8 位一致。

## 4. mmap / munmap 限制

`mmap` 只实现 **私有匿名** 映射，语义范围写死如下（超出即硬失败）：

- `flags` 必须等于 `MAP_PRIVATE | MAP_ANONYMOUS`（`0x22`）：
  - 未带 `MAP_ANONYMOUS` → `-ENODEV`（没有文件/设备后端）；
  - 带 `MAP_SHARED`、`MAP_FIXED` 或其它位 → `-EINVAL`；
- `len <= 0` → `-EINVAL`；`len` 向上取整到 4 KiB；
- `prot` 只接受 `0x7` 以内的位，其它位 → `-EINVAL`
  （prot 只校验，不真正做页保护：每个窗口本来就是同一块线性内存）；
- `fd` 必须是 `-1`，`offset` 必须是 0，否则 `-EINVAL`；
- `addr` 仅当作 hint，运行时忽略它，从 `x64_mmap_base` 起 bump 分配；
- 窗口装不下、或固定表（64 项）耗尽 → `-ENOMEM`；
- 返回的地址 4 KiB 对齐；窗口初值为 0 且 **从不复用**，所以新映射天然是零页。

`munmap` 只释放 **整段** 映射：

- `addr` 必须 4 KiB 对齐、`len > 0`；
- 必须命中表中某项的起始地址且 `len` 等于登记长度，否则 `-EINVAL`；
- 释放后地址空间 **不回收复用**（`used` 只增不减），表项可以给后续映射复用；
- 对已释放或越界的地址调用 `munmap` 返回 `-EINVAL`，不假装成功。

这些限制是 M1/M2 的显式契约；M3 若需要 `MAP_FIXED`/文件映射/部分释放，先改
本文和 `docs/m1-design.md`，再改实现。

## 5. 宿主 ABI（六个 import，M2 不变）

M2 没有增加任何宿主 import：`dlopen`/`dlsym`/`dlclose`/`dlerror`、SMC 诊断与
模块元数据都由 runtime C 和提升模块内部完成。wasm32 构建仍从 `env` 导入下面
六个函数（native 构建在同一文件里用内联 `syscall` 实现同名函数）：

```c
int  __x64_host_fd_write(int fd, void *ptr, int len);   /* 字节数或 -errno */
int  __x64_host_fd_read(int fd, void *ptr, int len);
int  __x64_host_fd_close(int fd);                        /* 0 或 -errno */
int  __x64_host_clock_gettime(int clk, void *sec, void *nsec);
int  __x64_host_getpid(void);
void __x64_host_exit(int code);                          /* Node 抛 X64Exit */
```

- `ptr` 是 **宿主指针**：运行时先用 `x64_addr()` 翻译 guest 地址，宿主拿到的
  指针直接索引导出的线性内存。宿主仍应做一次边界检查（两个适配层都做了，
  越界返回 `-EFAULT`）。
- 两个 JS 适配层里 fd 0/1/2 之外一律 `-EBADF`；native 参考把 fd 直接交给宿主
  `syscall`，因此行为与 JS 沙箱不完全相同。M1 的验收只覆盖 0/1/2。
- `close` 只关闭 guest 视角，不关闭 Node 进程流。
- `clock_gettime` 的 `sec`/`nsec` 是两个 8 字节宿主指针，宿主分别写入；
  Node 侧用 `DataView.setBigInt64`，native 侧用 `clock_gettime(2)` 后拷贝。
- `getpid` 在 wasm 恒为 1（沙箱）。
- `__x64_host_exit` 在 Node 里抛 `X64Exit` 穿过 wasm 栈；Worker 里转成
  `{ type: 'exit', exitCode }` 消息，绝不让异常跨 worker 边界。

### Node 适配层

```js
import { createRuntime } from './wasm/host-node.mjs';

const runtime = await createRuntime({ wasm, stdin, stdout, stderr });
const { exitCode } = await runtime.run();
```

- `wasm`：`WebAssembly.Module`、`ArrayBuffer` 或 `Uint8Array`（如 `readFileSync`）。
- `stdin`：省略时同步读真实 fd 0（`fs.readSync(0, ...)`，读到 EOF 返回 0）；
  传入 `Uint8Array`/`Buffer`/字符串时从注入字节读，每次 `run()` 重置游标。
- `stdout`/`stderr`：Node `Writable` 或 `{ write(bytes) }` 字节 sink；省略时用
  `process.stdout`/`process.stderr`。
- `argv`/`env` 目前只保留在返回值上（M1/M2 没有把 argv/env 交给 guest 的
  ABI；这是 M3 的进程接口）。
- 返回值：`{ run(), argv, env }`；`run()` 只解析一次，返回 `{ exitCode }`。
- 错误路径：`X64Exit` → 正常退出码；`WebAssembly.RuntimeError` → stderr 打
  `x64lang: wasm trap: ...` 并返回 134；其它异常 → `x64lang: host error: ...` + 1。
  绝不静默吞掉。

### Worker 适配层

```js
import { createWorkerHost } from './wasm/host-worker.mjs';
createWorkerHost(self);   // 在 worker 入口文件里
```

消息协议：

```text
主线程 → worker: { type: 'run', wasm, argv, env, stdin: Uint8Array }
worker → 主线程: { type: 'stdout', data: Uint8Array }
                 { type: 'stderr', data: Uint8Array }
                 { type: 'exit', exitCode: number }
```

- fd 0 从消息里的 `stdin` 字节读；fd 1/2 每次调用发一条消息（字节是拷贝，
  worker 内的 guest 之后改写内存不会影响已发出的数据）；
- 多次 `run` 串行执行，每次使用新实例和新的 stdin 游标；
- 未知消息类型回一条 stderr 诊断，不崩溃、不退出。

## 6. 诊断与退出码

```text
x64lang: bad guest address 0x000000000000dead width 8      -> exit 134
x64lang: guest trap at 0x0000000000401234 reason 4 (...)   -> exit 132
x64lang: self-modifying code at 0x00000000004011a8:
         write to 0x0000000000401200 width 1               -> exit 132
```

- `__x64_bad_addr(addr, width)`：地址固定 16 位小写十六进制（`0x` + 16 位），
  再带访问宽度；写 fd 2 后以 134 退出。
- `__x64_trap(where, reason)`：`reason` 1 = 走出已提升函数末尾，2 = 除零/商溢出，
  3 = 未定义指令，4 = 未知控制流目标；消息里同时有数字和文字，退出码 132。
  M1 只发 1/2/3；**M2 的 `@__x64_call` dispatcher 会发 reason 4**（没有解释器
  回退，未知间接目标一律 trap）。
- `__x64_smc(where, addr, width)`：客户机写已提升的可执行字节时打印
  `x64lang: self-modifying code at 0x<insn>: write to 0x<addr> width N` 后退出
  132。它**不会**重提升代码或打补丁；数据驱动的派发（改函数指针/GOT）
  仍然生效。上面第三条实际是一行，这里折行只为排版。
- 三条诊断都只写 fd 2；fd 2 也写不出去时仍然以对应状态退出。提升期错误
  （TLS/IFUNC/`DT_RELR`、未定义符号等）由 CLI 打印 `x64lang: ...` 并退出 1，
  不写 `.ll`。

native 参考实现有一个额外细节：测试与 `scripts/build-wasm.sh --native` 用
`-Wl,-e,_start` 把 C 函数当进程入口，内核给的 `rsp` 是 16 字节对齐，而 C ABI
假设入口是 8 mod 16。提升出的 `@_start` 本身带 `stackrealign` 属性
（`attributes #0 = { "stackrealign" }`），运行时在 `__x64_syscall` /
`__x64_bad_addr` / `__x64_trap`（以及 `memcpy`/`memset`）入口再用
`force_align_arg_pointer` 重整一次，两道保险都针对同一个入口约定。

## 7. 构建

```sh
./build.sh                                             # 只构建 build/x64lang
scripts/build-wasm.sh <input.elf> <output.wasm>        # 提升 + wasm32 链接
scripts/build-wasm.sh <input.elf> <output.wasm> --lib <dep.so>   # M2 程序模型
scripts/build-wasm.sh --native <input.elf> <output>    # 同一 IR + runtime 的 native 参考
scripts/build-wasm.sh <input.ll> <output.wasm>         # 已经是 IR，跳过提升（测试用）
```

实际命令（wasm32）：

```sh
build/x64lang <input.elf> -o <output.wasm>.tmp.ll [--lib <dep.so>]...
clang --target=wasm32 -O2 -Wno-override-module -nostdlib \
      -Wl,--no-entry -Wl,--export=_start -Wl,--export-memory \
      -Wl,--allow-undefined <output.wasm>.tmp.ll wasm/x64_runtime.c -o <output.wasm>
sha256sum <output.wasm> > <output.wasm>.sha256
```

- 脚本 **不重建编译器**：`build/x64lang` 不存在时直接报错并提示先跑 `./build.sh`；
- `CLANG=` 可覆盖 clang；额外参数原样传给 clang；
- 处理 ELF 时临时 `.ll` 放在输出旁边，脚本退出（含信号）时删除；
- 输出旁写 `<output>.sha256`（`sha256sum` 格式），同时打印到 stdout；
- native 模式用 `clang -O2 -Wno-override-module -fno-builtin -nostdlib -static
  -Wl,-e,_start <ir> wasm/x64_runtime.c -o <output>`；
- `memcpy`/`memset` 的 size 类型用 `unsigned long`（native 为 64 位，等价于
  `unsigned long long`；wasm32 的 size_t 是 32 位，LLVM 把 i64 memcpy 内在函数
  降成 libcall 时按 32 位传长度，写死 64 位反而会签名不匹配）。

**兼容性**：本 runtime 对应 M1/M2 的两参数地址模型（`x64_addr(i64,i64)`、
`x64_check_range`、8 个布局常量）；M2 追加模块元数据/导出表（weak 声明）、
`__x64_dlopen`/`__x64_dlsym`/`__x64_dlclose`/`__x64_dlerror` 与 `__x64_smc`。
真实夹具（`hello`/`sumloop`/`aluops`/`multi`/`badaddr`/`reachable`，以及 M2 的
`main_add`/`indirect`/`dlopen`/`smc_ok`/`smc_trap`/`badcall`）都由
`tests/run.sh` 经 `scripts/build-wasm.sh` + 本 runtime 在 Node 里运行，不再使用
任何记录式假 runtime；`tests/wasm_runtime.sh` 与 `tests/m2_runtime.sh`
各自自带一个实现对应 ABI 的 mock 模块，用于不依赖提升器地自测 runtime
和宿主。M0 的旧版 `x64_addr(i64)`、`__x64_bad_addr(i64)` 接口已不兼容，
旧 shim 也已从仓库删除。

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
>
> M1-8 同步文档时重新核对过：mock IR 与工具链未变，重新构建得到同一 sha256，
> 因此这里**没有**重新生成参考值。

## 10. 测试

M1/M2 的 wasm 相关测试分四层，全部是真实执行：

```sh
flock /tmp/x64lang-verify.lock ./tests/run.sh           # PASS: x64lang M2（172 个 ok）
flock /tmp/x64lang-verify.lock ./tests/insns.sh         # PASS: insns differential
flock /tmp/x64lang-verify.lock ./tests/wasm_runtime.sh  # PASS: wasm runtime M1
flock /tmp/x64lang-verify.lock ./tests/m2_runtime.sh    # PASS: m2 runtime（29 个 ok）
node tests/host_worker_smoke.mjs                        # PASS: host worker smoke
```

- `tests/run.sh`：从 `tests/fixtures/*.c` 用 c6c 编出静态 ELF，`build/x64lang`
  提升，`scripts/build-wasm.sh` 链接真实 `wasm/x64_runtime.c`，再由
  `node tests/run_host.mjs` 跑 wasm32；同一夹具的 native 参考由
  `scripts/build-wasm.sh --native` 链接生成。M1 腿覆盖 `hello`/`sumloop`/
  `aluops`/`multi` 的 stdout 与退出码（0/55/45/26）、`badaddr` 的 134 与
  `x64lang: bad guest address 0x0000000000001000 width 8`、`reachable` 的不可达
  SSE 不进 IR。M2 腿覆盖 `main_add`（跨模块直接调用，三路 42）、`indirect`
  与 `smc_ok`（dispatcher 与数据驱动派发）、`dlopen`（闭集加载）、`badcall`
  （reason 4 + 132）、`smc_trap`（SMC 诊断 + 132，不与 native 比较），以及
  缺 `DT_NEEDED`、未定义 `GLOB_DAT`、TLS/`DT_RELR`、重复 SONAME 负向腿。
  脚本末尾还做两次构建的字节比较与 sha256 比较。
- `tests/insns.sh`：`insns.c` 的 59 条记录在 native 与提升后逐字节比较
  stdout/退出码；`divzero`/`divzero32`/`idivovf`/`idivovf32` 对齐 #DE 路径，
  `ud2`/`int3` 对齐未定义指令路径（native 退出状态 136/132/133，提升后 132）。
- `tests/wasm_runtime.sh`：覆盖 write / read（注入 stdin 回显）/ writev（含零长度
  项）/ close（含二次 close 的 `-EBADF`）/ brk（初始值、增长、越界返回旧值）/
  mmap+munmap（错误标志、`fd`、`offset`、`prot`、`ENOMEM`、不回收复用）/
  clock_gettime（0、1 和非法时钟）/ getpid / exit / exit_group / `exit(300)` 的
  低 8 位；`__x64_bad_addr`（地址 + 宽度 + 退出 134）与 trap reason 1..4（退出
  132）；六个 import 名字与类型、双构建 sha256、Node `Writable` 与字节 sink
  两种宿主；同一批场景 native x86-64 与 wasm32 的 stdout/stderr 逐字节一致。
- `tests/m2_runtime.sh`：用带 M2 模块元数据的 mock 模块覆盖 `dlopen`（SONAME/
  basename、重复句柄、`dlopen(NULL)`）、引用计数与 0→1 构造器、未知库/非法
  flags/非法句柄/`RTLD_NEXT` 的精确 `dlerror` 文本、`dlsym` 的句柄与全局作用域
  可见性、`dlclose` 的 NODELETE 语义、SMC 精确诊断与退出 132、无元数据构建的
  清晰失败；native 与 wasm32 的 stdout/stderr 逐字节一致。
- `tests/host_worker_smoke.mjs`：Worker 消息协议的 stdout/stderr/exit、注入
  stdin、`_start` 正常返回的退出码，以及 wasm trap → 134 + 诊断。
- C6 模块测试现在是 9 个模块、620 test(s)、0 失败；`tests/run.sh` 逐模块
  调用 `c6c -I src -test src/x64/<mod>.c6`，并用 `grep -c '^PASS:'` 等于
  汇总数来保证没有漏跑（c6c 的 512 项注册表会把超出的测试块静默丢掉，
  所以不能把 9 个模块塞进一个进程）。

## 11. M1/M2 已知限制

- guest 拿不到 argv/env（M3 的进程接口）；
- 只有 fd 0/1/2；没有 open/stat/socket 等文件与网络系统调用，未实现编号返回
  `-ENOSYS`；
- 没有线程、信号、`fork`/`exec`，也没有 TLS/IFUNC/`DT_RELR`（后三者是提升期
  硬错误）；
- **M2 的自修改代码只诊断，不重提升**：客户机 store 走 `@x64_store_addr`，写
  已提升的可执行字节时调 `@__x64_smc` 并退出 132；没有 JIT、checkpoint/resume
  或解释器回退。未知间接目标是 reason 4 + 132；
- **M2 的 `dlopen` 是闭集**：只能打开 `DT_NEEDED`/`--lib` 给出的库，任意
  新 `.so` 不支持；绑定是立即绑定，没有惰性绑定/PLT 提升；`dlclose` 不
  卸载、不跑 fini、不重置数据（NODELETE）；
- 输出是**一个 LLVM 模块**，不是每个 DSO 一个 `.ll`；wasm32 无通用 64 位地址
  空间，窗口总量约 148 MiB（16 × 8 MiB 模块 + stack/heap/mmap/rt）；
- Node 侧 stdin 用同步 `readSync`，输出不处理背压（写入即视为接受）；
- Worker 侧 stdin 必须预注入，不能在运行中追加；
- mmap 是纯 bump 分配器，`prot` 只校验不执行，`munmap` 只释放整段且空间不复用；
- 时区/单调时钟精度取决于宿主（`Date.now` 毫秒、`performance.now` 微秒级）；
- native 参考只支持 x86-64 Linux（其他后端属于 M4）。
