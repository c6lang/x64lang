<!-- SPDX-License-Identifier: MIT -->
# ABI providers：syscall/宿主服务的静态选型层

> 状态：设计收敛（无行为变更）。实现：`wasm/x64_abi_provider.h` +
> `wasm/x64_runtime.c` 的选型 plumbing；接线在 `scripts/build-wasm.sh`、
> `scripts/c99.sh`、`src/x64/c99/emit.c6`（生成的 c6os Makefile）、
> `tests/linux_abi_native.sh`。本文即 provider 审计表。
> 参照形状：c6os `abi/linux/linux_abi.c6` @ 8b105492（语义接口
> `linux_abi_*` + `linux_abi_dispatch`，per-arch impl 链接期静态选择，
> 无函数指针表/vtable/运行时架构分支，`LINUX_ABI_NOT_MINE` 交架构扩展）。

## 0. 结论先行（与 c6os 对齐的取舍）

- **只有一个选型宏** `X64_ABI_PROVIDER`，在编译期选定 provider 实现；
  `__x64_syscall` 仍是 guest 的唯一分派门，`__x64_linux_syscall` 仍是
  两个 linux provider 的唯一桥入口，legacy 的十个 `__x64_host_*` 仍是
  legacy provider 的唯一服务面。所有既有臂体（arm body）逐字保留，
  本次只改“哪个臂被选中”的 plumbing。
- **拒绝 `struct x64_abi` 函数指针表**：c6os 的决定是静态选择，这里成立
  且更强——wasm32 的传输面是**链接期固定的静态 import**
  （`env.__x64_host_*` 或 `linux.syscall`），模块实例化时不可替换；
  指针翻译也不同（wasm 线性偏移 vs native 宿主指针，见 §5），塞进函数
  指针表只会多一次运行时分支还表达不了 import 面。需要变化的只有
  “参与链接的是哪段实现代码”，这正是静态选择的定义。
- **NOT_MINE 的本项目对应物是默认 `-ENOSYS`**：没有 catch-all 转发；
  未进 allowlist 的号一律 `-ENOSYS`（与 linux 对未知号的回答同形），
  不会把 guest 裸地址误当线性偏移/宿主指针送过桥（runtime 注释已钉死
  这条理由）。

## 1. Provider 矩阵

| | `legacy_env` (1) | `c6os_wasm` (2) | `native_linux` (3) |
| --- | --- | --- | --- |
| 目标 | wasm32 + native（x86-64/aarch64/riscv64 参考） | wasm32 | native x86-64 |
| 选择方 | `build-wasm.sh` 默认腿与 `--native` 腿显式 `-DX64_ABI_PROVIDER=1` | `build-wasm.sh --linux-abi` 显式 `=2`；`--c99-target=c6os` 生成 Makefile 的 `C6OS_DEFS` 显式 `=2` | `scripts/c99.sh` 的 `RUNTIME_CFLAGS` 显式 `=3`；`tests/linux_abi_native.sh` 同 |
| 传输面 | wasm：`env` 的十个 `__x64_host_*` import；native：同十个符号由 runtime 以 per-arch 裸 syscall 定义 | 单个 import `linux.syscall(nr,a1..a6)->i64`（c6os 生成树中由 `x64c_c6os.c` 用 `__builtin_syscall` 定义同一入口） | runtime 内 `__x64_linux_syscall` = 六参裸 `syscall` 指令 |
| 宿主实现 | `js/api.mjs`/worker hosts（wasm）；本机内核的少量号（native 参考） | c6os 内核 `linux.syscall` 适配器 + arch impl（静态链接的另一份实现） | 产品进程所在的真实内核 |
| 指针过桥形态 | 宿主指针/共享内存中的 guest 窗口指针（JS host 按 fd/偏移直读） | wasm 线性内存偏移（`linux_offset` = 加宽） | 宿主指针（`linux_offset` = `(i64)(long)p` 恒等） |
| 进程映像 | wasm：host argv/envenv（`-1` = 无进程接口，M1/M2 回落常量栈）；native：捕获初始栈，`argv[0]` 钉死 `"x64lang"`，env 空 | 固定 `argc=1, argv=["x64lang"], envc=0`（除非 FORK/ARGV 门，见 §4） | 真实进程映像：support 层入口捕获 argc/argv/envp，guest 看见真实命令行（runtime 仍用 `__x64_host_argc/env` 十服务面取串） |
| 派生兼容 | — | `-DX64_LINUX_ABI` 单独存在且目标为 wasm → 2 | `-DX64_LINUX_ABI` 单独存在且目标为 x86-64 → 3 |

校验（`wasm/x64_abi_provider.h`，全部编译期 `#error`，无静默回落）：
provider 值不在 {1,2,3}；`=2` 而非 wasm 目标；`=3` 而非 x86-64；
`=1` 与 `-DX64_LINUX_ABI` 并存；linux provider 与 `X64_LINUX_ABI=0` 并存；
只写 `-DX64_LINUX_ABI` 而目标既非 wasm 也非 x86-64。裸 `X64_LINUX_ABI=0`
（无 provider）按“关”归一化——所有构建系统都这么写它。

## 2. 入口点审计表（2026-12-09，基线 79da3e3）

| 入口 | legacy_env | c6os_wasm | native_linux |
| --- | --- | --- | --- |
| `__x64_syscall(st,nr,a1..a6)` | 唯一分派门（112 个 `case X64_NR_*`，三 provider 共用同一 switch） | 同 | 同 |
| `__x64_linux_syscall` | 不存在（符号不定义、不导入） | `linux.syscall` import 声明 | runtime 定义（`raw_syscall6`，r10/r8/r9 传 4/5/6 参） |
| 十服务 `__x64_host_fd_write/read/close, clock_gettime, getpid, exit, argc, envc, arg, env` | wasm：十个 `env` import；native：十个定义（3 参裸 syscall + x86-64 初始栈捕获） | 不导入；仅 FORK 门下另有 env 的部分重叠导入（fork/wait4/execve/argc/envc/arg/env） | 十个定义仍在同一 TU（`diag_exit`/`proc_fetch_string`/进程映像取串用），分派主干绕过它们直过桥 |
| `__x64_host_net_*` 八个 | 仅 `X64_ENABLE_NET` 时：wasm 为 env import，native 为 `-ENOSYS` 存根 | 不存在（socket 走桥号 41/42/44/45/54/55） | 不存在（同左） |
| `diag_exit(code)` | 宏 → `__x64_host_exit` | 函数 → 桥 `exit_group(231)` 后调用方 `__builtin_trap` 守卫 | 宏 → `__x64_host_exit`（native 定义；不走桥） |
| `proc_fetch_string(i,is_env,dst,cap)` | 宏 → `__x64_host_arg/env` | 函数：FORK 时走 env 导入；`X64_LINUX_ABI_ARGV` 时走编译期 argv；否则钉死 `"x64lang"`（index/env 被忽略） | 宏 → `__x64_host_arg/env`（native 定义读捕获栈） |
| `linux_offset(p)` | 不存在 | 加宽线性偏移 | 恒等宿主指针 |
| 诊断写 fd 2（`diag_write`） | `__x64_host_fd_write(2,…)` | 桥 `write(2, linux_offset(buf), len)`（runtime 自有缓冲，无 guest 地址翻译） | 同左（恒等指针） |

宏汤的旧坐标（已收敛）：选型原由 `{__wasm__} × {X64_LINUX_ABI} ×
{X64_ENABLE_FORK} × {X64_ENABLE_NET} × {X64_LINUX_ABI_ARGV}` 在
runtime 内 30+ 处 `#if` 与脚本传参共同决定；现收敛为
provider 宏（选型）+ FORK/NET/ARGV（正交功能门，§4）。
`-DX64_LINUX_ABI` 在全部三条选择路径上与 `X64_ABI_PROVIDER` 并写保留
兼容，头文件双向派生、矛盾即报错。

## 3. 每个 provider 转发什么、本地答什么

### 3.1 三 provider 恒本地（沙箱拥有地址布局）

`brk/mmap/munmap/mprotect`（软件页位图状态机）、`arch_prctl` 的 FS/GS 基址
（per-context `%x64.state`）、`writev` 的循环组装（逐 iovec 一次 write，
号 20 永不整表过桥——宿主无法按 guest 地址模型重走 iovec 数组）、
`__x64_rdtsc`（`CLOCK_MONOTONIC` 纳秒值单调钳制，1GHz 构造）、
trap 记录与 fd-2 诊断文本。

### 3.2 legacy_env 核心转发面

`read/write/close`（经十服务，close 在 NET 门下改走 `net_close` 同一宿主 fd 表）、
`clock_gettime`（宿主双指针形态：`__x64_host_clock_gettime(clk, sec_ptr, nsec_ptr)`，
native 定义校验 clk∈{0,1}）、`getpid`（native 按构建架构号：x86-64=39、
aarch64/riscv64=172）、`exit/exit_group`（`a1 & 0xff` 后 `__x64_host_exit`）。
其余号默认 `-ENOSYS`。NET 门追加 `socket/connect/sendto/recvfrom/getsockopt`
分派（注：`setsockopt` 无 legacy 分派，见 §5）。

### 3.3 c6os_wasm 与 native_linux 共享 allowlist（同一臂体、同一 switch）

重新指向桥：`read/write/close/getpid/clock_gettime/exit/exit_group`
（`clock_gettime` 改为单 16 字节 timespec 偏移过桥，宿主按 x86-64 布局直写）。
per-number 转发（指针操作数先 `x64_check_range`+`x64_addr`/`x64_out_ptr`
校验翻译，再以偏移/恒等指针过桥；92 处 `__x64_linux_syscall` 调用）：

- 文件/目录：`open/openat/stat/lstat/fstat/newfstatat/statfs/fstatfs/statx/
  access/faccessat2/getdents64/pread64`，`chdir/fchdir`，`rename/renameat/
  renameat2/unlink/unlinkat/symlink/symlinkat/chmod/fchmod/fchmodat/mkdir/
  mkdirat/rmdir/link/linkat/readlink/readlinkat`，`utimensat/utimes/futimesat`，
  `mknod/mknod/mknodat`，`chown/lchown/fchown/fchownat`。
- fd/杂项：`lseek/dup/dup2/dup3`，`pipe/pipe2`（两号都落桥 `pipe2(293)`，
  出参 8 字节双 fd 先校验），`nanosleep/fcntl/getcwd/gettimeofday/gettid/
  ioctl/sysinfo/poll/ppoll/getrandom/setrlimit/prlimit64`，`uname`，`fsync/
  fdatasync/personality/umask`，`getpriority/setpriority`。
- 身份：`getuid/getgid/geteuid/getegid/getppid` 直转发（桥宿主 own 答案，
  不在 runtime 伪造）；`getgroups`（size>64K → `-EINVAL`、list 校验后偏移）、
  `getresuid/getresgid`（三指针逐个可空校验）。
- 网络：`socket/connect/sendto/recvfrom/setsockopt/getsockopt` 全转发。
- 信号：`rt_sigaction/rt_sigprocmask`（§5 详述，79da3e3）。
- 私有号：`X64_NR_MODULE_RUN = 0x434F5301`（BusyBox `uya-agent` builtin，
  只在 linux 两 provider 有臂；legacy 恒 `-ENOSYS`）。
- fork 家族：FORK 门下走 env Asyncify 导入（见 §4）；门关时走 native 转发臂
  （仅 fork 形 clone：低字节 exit-signal ∈ {0,SIGCHLD}、其余 flag 位与
  child_stack 必零 → 桥 `fork(57)`；`wait4` 转发含 144 字节 rusage 校验；
  `execve` 转发臂整表翻译）——该臂按 native 进程语义写，见 §5 风险。

## 4. 正交功能门（不是 provider，不得互相推导）

| 门 | 语义 | 与 provider 的关系 |
| --- | --- | --- |
| `X64_ENABLE_FORK` | X4d：fork/vfork/wait4 经 env Asyncify 导入启停、execve 拷贝编组（32KiB BSS 缓冲，超限 `-E2BIG`）、`x64_async_buf`、soft-mmu 多进程槽位（break/mmap 按 pid 分槽） | 只在 wasm 两分支有导入定义（legacy 的 fork 臂在 `X64_SOFT_MMU` 交叉处引用选择进程槽位）；`#ifdef X64_LINUX_ABI` 内的 fork 分派在门开时用导入臂、门关时用 native 转发臂。无脚本在仓内传它（外部宿主构建按需自加） |
| `X64_ENABLE_NET` | 八个 `env.__x64_host_net_*` 导入/native 存根 + 五个分派 case | 与 linux provider 互斥（`&& !X64_LINUX_ABI`）：linux 面用桥号替代八导入。由 `tests/net_echo.sh` 传 `-DX64_ENABLE_NET=1` |
| `X64_LINUX_ABI_ARGV` | 编译期 argv 向量（诊断腿：无进程接口的宿主测参数分支） | 只影响 c6os_wasm 的 `proc_fetch_string`/`x64_init_stack`；provider 2/3 的派生不受它影响 |
| `X64_SOFT_MMU` / `X64_RTLD` | 软件 MMU / 运行时装载链接形态 | 与 provider 正交（build-wasm `--soft-mmu`/loader 腿），runtime 的范围检查语义随之切换，不属本层 |

## 5. 发散风险（guest 可见的静默差异面，按条目盯防）

1. **2907662 原生桥 vs c6os 桥（transport 不对称）**：两 linux provider
   共用臂体，但桥另一端一个是真实内核、一个是 c6os 适配器。身份号
   （uid/gid）在 native 返回真实值、在 c6os 由适配器 own；`ioctl(TCGETS)`
   见到 `-ENOTTY`（已转发）还是 `-ENOSYS`（未进 allowlist）都只说明本侧
   宿主。指针形态差异（偏移 vs 恒等指针）集中在 `linux_offset` 一处，
   新增臂必须经它，不得手写 `(i64)p`。
2. **79da3e3 sigaction 臂**：既有代码对两 linux provider 相同——
   `size!=8` → `-EINVAL`；act 的 handler 为真 guest 地址（非 0/1）→
   `-ENOSYS` 且不安装（无交付 trampoline，伪造成功是最坏态）；
   SIG_DFL/SIG_IGN 连 flags/restorer/mask 原样转发（DFL/IGN 的 restorer
   永不被跳入，glibc 的 `__restore_rt` 形状在此放行）；查询侧读回的真实
   宿主 handler 地址原样回 guest（guest 无法调用它，再装回必 `-ENOSYS`）。
   `rt_sigprocmask` 同款窗口校验后转发。风险点：宿主侧装的 handler 会经
   oldact “泄漏”进 guest 视图——这是如实转发内核答案，勿在任何一侧单方
   改写，改必须双侧同改并重跑 `tests/linux_abi_native.sh` 的信号断言。
3. **无 FORK 的 c6os_wasm 会进 native fork 转发臂**：`#ifdef X64_LINUX_ABI`
   分派中门关分支按“native 进程”语义写（clone 形 → 桥 fork、
   wait4 含 rusage、execve 转发臂）。在 c6os_wasm 上单次 `linux.syscall`
   无法“返回两次”，fork 语义不成立——该组合（provider=2 且无 FORK 且
   guest 真 fork）属未支持区，预期失败模式是入桥后不可续跑而非静默成功；
   c6os 进程模型需要 fork 时必须开 FORK 门（Asyncify 导入臂）。
4. **进程映像三形态**：legacy-native 与 native_linux 看真实 stack（但
   legacy-native 的 `argv[0]` 钉死 `"x64lang"`、env 恒空；C99 产品经
   support 层改名 `x64_init_stack` 后看真实 env）；c6os_wasm 钉死
   `argc=1/envc=0`。跨 provider 对照 fixture 时须先对齐进程映像，
   否则 argv/env 差异会被误读为 syscall 差异。
5. **`diag_exit` 三拼写**：legacy/native 两处宏与 c6os_wasm 一处函数，
   以及 `proc_fetch_string` 三拼写——改诊断退出码（134/132/1）或串获取
   语义时三处同改；c6os 函数版依赖桥必抛，靠调用方 `__builtin_trap()`
   守卫，桥若返回则落 trap 而非静默继续。
6. **legacy 独有缺口**：`setsockopt`（54）、全部多指针文件号、身份号、
   `rt_sigaction` 在 legacy 恒 `-ENOSYS`（NET 门也只有 getsockopt 无
   setsockopt）。同一 guest 在三 provider 上的 `-ENOSYS` 集合不同——
   回归对照必须按 provider 分开记期望，不要跨 provider 共用期望表。
7. **exit 号穿行差异**：linux 两 provider 把 guest 的 60/231 原号过桥
   （`a1&0xff`），宿主抛 sentinel；legacy 走 `__x64_host_exit`。宿主若对
   60 与 231 记账不同（c6os 适配器正是如此），guest 可见的 exit nr 随
   provider 不同——在 linux 面这是契约字面，不得归一化。
8. **clock/getpid 形态**：legacy 的 clock 是双指针拆分（native 定义自带
   clk 白名单校验返回 `-EINVAL`），linux 面是单 timespec 过桥后由宿主对
   clk 负责；legacy native 的 getpid 按构建架构号，linux 面恒 x86-64 号
   （这也是 provider=3 只准 x86-64 的理由）。rdtsc 两面同走本地单调化。

## 6. 如何选择（命令级）

```sh
# legacy_env (1)：默认 wasm32（十个 env 导入）
scripts/build-wasm.sh in.elf out.wasm            # 脚本加 -DX64_ABI_PROVIDER=1
# legacy_env (1)：native 差分参考
scripts/build-wasm.sh --native in.elf out        # 同上（--target 跨架构亦然）
# c6os_wasm (2)：单导入 linux.syscall
scripts/build-wasm.sh --linux-abi in.elf out.wasm  # =2 且保留 -DX64_LINUX_ABI=1
# native_linux (3)：C99 产品
scripts/c99.sh in.elf -o prog                     # RUNTIME_CFLAGS 含 =3 且保留 -DX64_LINUX_ABI
# c6os_wasm (2)：--c99-target=c6os 生成树
#   Makefile 的 C6OS_DEFS = -DX64_ABI_PROVIDER=2 -DX64_LINUX_ABI=1 ...
# 手工等价写法（任选其一；并写时头文件校验一致性）
cc -DX64_ABI_PROVIDER=3 -c wasm/x64_runtime.c     # 或
cc -DX64_LINUX_ABI -c wasm/x64_runtime.c          # 旧拼写经派生同效（native x86-64→3，wasm→2）
```

## 7. 基线证据（79da3e3 改动前实测，回复后逐项复跑对拍）

| 腿 | 结果 |
| --- | --- |
| `flock ./build.sh` | exit 0 |
| `c6c -I src -test src/x64/c99.c6` | 93 test(s), 0 failure(s) |
| `sh tests/linux_abi_native.sh` | driver 42 ok, 0 failed → `PASS: native linux-abi runtime` |
| `sh tests/c99/run.sh --core` | 15/15（61 ok lines, 0 failure） |
| `sh tests/c99/run.sh --elf` | 23/23 |
| hello 默认 wasm（`-nostdlib` fixture） | 8173 B，sha256 `0a78db22…`，imports = 十个 `env.__x64_host_*`，`linux_abi_host.mjs --guest … --default-imports` → `PASS: default import set` |
| hello `--linux-abi` wasm | 12221 B，sha256 `874ae869…`，imports = 恰好 `[linux.syscall]` |

`tests/linux_abi_host.mjs` 的 `FAIL: default guest must import exactly 10`
在本轮基线里出现过一次：那是把 `--default-imports` 错传给了 linuxabi
产物（脚本语义：该旗标只查十导入模式，默认模式则要求恰好 `linux.syscall`
单个导入，见其 `checkImports`）。属误用调用、非回归；正确配对为默认产物
+`--default-imports`、linuxabi 产物走无旗标模式。
