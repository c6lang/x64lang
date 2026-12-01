# wasm 运行时与宿主层（M1-4 / M1-5）

> 状态：已实现并自测。上位文档：`docs/m1-design.md` §2/§5/§6/§7；
> 逐条语义基线：`docs/semantics.md`；编码规范：`docs/coding-style.md`。
> 本文描述 wasm 侧的运行时契约、宿主 ABI、构建方式和已知限制。

## 1. 文件与职责

| 文件 | 职责 |
| --- | --- |
| `wasm/x64_runtime.c` | 唯一的 syscall runtime；同一份源码编译到 wasm32（真实运行）和 native x86-64（差分参考） |
| `wasm/host-node.mjs` | Node 宿主层：`createRuntime({ wasm, argv, env, stdin, stdout, stderr })` → `{ run() }` |
| `wasm/host-worker.mjs` | 浏览器 Worker 宿主层：`createWorkerHost(scope)`，消息式 stdout/stderr/exit |
| `scripts/build-wasm.sh` | 提升 ELF → IR → wasm32 / native；写 sha256；不重建编译器 |
| `tests/wasm_runtime.sh` | runtime + Node 宿主自测（mock 模块，不依赖提升器） |
| `tests/host_worker_smoke.mjs` | Worker 宿主自测（假 scope + 极小 wasm） |

`wasm/x64_runtime.c` 不包含任何头文件、不依赖 libc。它只声明提升模块提供的
地址模型与布局常量，自己不带任何布局数字。

## 2. 客户机地址空间与外部符号

运行时从提升模块读取以下符号（`docs/m1-design.md` §2），**只声明、不定义**：

```c
void *x64_addr(long long addr, long long width);   /* guest 地址 → 宿主指针 */
void  x64_check_range(long long addr, long long len);
unsigned long long x64_image_base, x64_image_size;
unsigned long long x64_stack_base, x64_stack_size;
unsigned long long x64_heap_base, x64_heap_size;
unsigned long long x64_mmap_base, x64_mmap_size;
```

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image | ELF `image_base` | `image_size` | `PT_LOAD` 映像 |
| stack | `0x7fffffe00000` | 64 KiB | guest `rsp` |
| heap | `0x4000000` | 4 MiB | `brk` |
| mmap | `0x5000000` | 16 MiB | 匿名映射 bump 分配 |

任何 guest 指针进入宿主前都必须先过 `x64_check_range()` 再用 `x64_addr()` 翻译；
越界一律由提升模块调用 `__x64_bad_addr(addr, width)` trap，运行时不静默回绕。

## 3. 系统调用

`long long __x64_syscall(nr, a1..a6)` 按 Linux x86-64 ABI 返回：成功是结果，
失败是 `-errno`。已实现：

| nr | 名称 | 参数 | 行为 |
| --- | --- | --- | --- |
| 0 | `read` | `fd, buf, count` | `count == 0` 返回 0 且不碰指针；否则校验/翻译缓冲区后交给宿主 |
| 1 | `write` | `fd, buf, count` | 同上 |
| 3 | `close` | `fd` | 0 / `-EBADF`；fd 0/1/2 由宿主适配层维护开关状态 |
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
- **writev 溢出与越界**：先整体校验 `count * 16`，再逐项校验每个 iovec；任何一项
  越界即 trap，不会写出半截数据再猜。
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
- `len == 0` → `-EINVAL`；`len` 向上取整到 4 KiB；
- `prot` 只接受 `PROT_READ|PROT_WRITE|PROT_EXEC` 的组合，其它位 → `-EINVAL`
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

这些限制是 M1 的显式契约；M2 若需要 `MAP_FIXED`/文件映射/部分释放，先改本文和
`docs/m1-design.md`，再改实现。

## 5. 宿主 ABI（六个 import）

wasm32 构建从 `env` 导入下面六个函数（native 构建在同一文件里用内联 `syscall`
实现同名函数）：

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
- fd 0/1/2 之外一律 `-EBADF`；`close` 只关闭 guest 视角，不关闭 Node 进程流。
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
- `argv`/`env` 目前只保留在返回值上（M1 没有把 argv/env 交给 guest 的 ABI）。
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
x64lang: guest trap at 0x0000000000401234 reason 1 (...)   -> exit 132
```

- `__x64_bad_addr(addr, width)`：地址固定 16 位小写十六进制（`0x` + 16 位），
  再带访问宽度；写 fd 2 后以 134 退出。
- `__x64_trap(where, reason)`：`reason` 1 = 走出已提升函数末尾，2 = 除零/商溢出，
  3 = 未定义指令，4 = 未知控制流目标；消息里同时有数字和文字，退出码 132。
- 两条诊断都只写 fd 2；fd 2 也写不出去时仍然以对应状态退出。

native 参考实现有一个额外细节：测试与 `scripts/build-wasm.sh --native` 用
`-Wl,-e,_start` 把 C 函数当进程入口，内核给的 `rsp` 是 16 字节对齐，而 C ABI
假设入口是 8 mod 16。运行时在 `__x64_syscall` / `__x64_bad_addr` / `__x64_trap`
（以及 `memcpy`/`memset`）入口做栈重整，避免与本文件无关的 SSE 对齐崩溃。

## 7. 构建

```sh
./build.sh                                             # 只构建 build/x64lang
scripts/build-wasm.sh <input.elf> <output.wasm>        # 提升 + wasm32 链接
scripts/build-wasm.sh --native <input.elf> <output>    # 同一 IR + runtime 的 native 参考
scripts/build-wasm.sh <input.ll> <output.wasm>         # 已经是 IR，跳过提升（测试用）
```

实际命令（wasm32）：

```sh
build/x64lang <input.elf> -o <output.wasm>.tmp.ll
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

**兼容性**：本 runtime 对应 M1-2 之后的两参数地址模型（`x64_addr(i64,i64)`、
`x64_check_range`、8 个布局常量）。M0 提升器产出的还是 `x64_addr(i64)`、
`__x64_bad_addr(i64)` 且没有布局常量，直接用它跑 `build-wasm.sh` 会链接失败；
`tests/wasm_runtime.sh` 因此自带一个实现同一 ABI 的 mock 模块，M1-7 再把真实
夹具接进来。

## 8. 可复现性

- 不把时间戳、随机数、绝对输出路径写进产物；同一工具链、同一输入（`.ll` 或
  ELF 内容相同、命令行路径相同）两次构建的 `.wasm` **字节相同**；
- `tests/wasm_runtime.sh` 每次构建两次并断言两个 sha256 相同、`cmp` 相同；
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

## 10. 测试

```sh
flock /tmp/x64lang-verify.lock ./tests/wasm_runtime.sh    # PASS: wasm runtime M1
node tests/host_worker_smoke.mjs                          # PASS: host worker smoke
```

`tests/wasm_runtime.sh` 覆盖：

- write / read（注入 stdin 回显）/ writev（含零长度项）/ close（含二次 close 的
  `-EBADF`）/ brk（初始值、增长、越界返回旧值）/ mmap+munmap（错误标志、`fd`、
  `offset`、`prot`、`ENOMEM`、不回收复用）/ clock_gettime（0、1 和非法时钟）/
  getpid / exit / exit_group / `exit(300)` 的低 8 位；
- `__x64_bad_addr`（地址 + 宽度 + 退出 134）与 trap reason 1..4（退出 132）；
- 六个 import 名字与类型、双构建 sha256、Node `Writable` 与字节 sink 两种宿主；
- 同一批场景 native x86-64 与 wasm32 的 stdout/stderr 逐字节一致、退出码一致
  （getpid 只比较“是真实正数”，exit 300 比较 44）。

`tests/host_worker_smoke.mjs` 覆盖 Worker 消息协议的 stdout/stderr/exit、
注入 stdin、`_start` 正常返回的退出码，以及 wasm trap → 134 + 诊断。

## 11. M1 已知限制

- guest 拿不到 argv/env（M3 的进程接口）；
- 只有 fd 0/1/2；没有 open/stat/socket 等文件与网络系统调用，未实现编号返回
  `-ENOSYS`；
- 没有线程、信号、`fork`/`exec`；
- Node 侧 stdin 用同步 `readSync`，输出不处理背压（写入即视为接受）；
- Worker 侧 stdin 必须预注入，不能在运行中追加；
- mmap 是纯 bump 分配器，`prot` 只校验不执行，`munmap` 只释放整段且空间不复用；
- 时区/单调时钟精度取决于宿主（`Date.now` 毫秒、`performance.now` 微秒级）；
- native 参考只支持 x86-64 Linux（其他后端属于 M4）。
