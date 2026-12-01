# 语义

本文定义 M1 前端**接受什么**、每条指令**翻译成什么**、以及**哪些东西是硬
错误**。清单之外的一切都报错，不会“尽力而为”。M1 的运行时行为（系统调用、
trap、四个地址窗口）以 `wasm/x64_runtime.c` 与 `src/x64/lift.c6` 为准。

## 1. 输入

- ELF64、小端（`EI_CLASS=2`、`EI_DATA=1`）、`EI_VERSION=1`；
- `e_type` 为 `ET_EXEC`，或 `ET_DYN`（接受头部与节；不处理重定位，因此只对
  “无需重定位就能按 vaddr 摆放”的映像有意义）；
- 必须有程序头（`PT_LOAD`）与节头；`e_phentsize=56`、`e_shentsize=64`；
- 必须有 `.symtab` 或 `.dynsym`，且链接到合法字符串表；
- 入口必须是可执行节里一个 `STT_FUNC` 且 `st_size != 0` 的符号起点；
- **只提升入口可达集**：从入口出发，函数内每条直接 `call rel32` 的目标必须是
  另一个带长度的函数符号起点，目标入队；不可达的 `STT_FUNC` 不解码、不发射。
  因此，不可达函数里的未支持字节不会阻塞提升；**可达范围内**的未支持指令仍然
  是带地址 + 字节的硬错误；
- 上限：文件 64 MiB、映像跨度 8 MiB、程序头 32、节头 256、符号 8192、
  单函数 4096 条指令、函数 128 个、文件内可加载字节 4 MiB（IR 体积保护）。

**硬错误**：`ET_REL`（`.o`）、大端、非 ELF、截断、符号表缺失、入口或可达
`call` 目标没有长度、可达函数互相重叠、指令越过函数末尾、入口不是有长度函数
的起点等。

## 2. 指令子集与逐条语义

记客户机状态：`gpr[16]`、`rip`、`rflags`、客户机内存。宽度 `W ∈ {1,2,4,8}`
字节。`load_r(r,W)` 读寄存器（小于 8 字节按架构值读出，零扩展成 i64），
`store_r(r,W,v)` 写回（W=4 清零高 32 位；W=1/2 读改写合并）。

### 2.1 传送、地址与扩展

| 指令 | 语义 |
| --- | --- |
| `mov r/m, imm` | `B8+r`（W=4/8）；`C7 /0` 为 imm32，`C6 /0` 为 imm8，符号扩展到 W |
| `mov r/m, r`、`mov r, r/m` | 寄存器或经 `@x64_addr` 的内存 load/store（W=1/4/8） |
| `lea r, m` | **只做地址运算**，不访存、不过 `@x64_addr`（RIP 相对按静态下一条指令地址） |
| `movzx r, r/m8/16` | 零扩展后写入 W（W=4/8） |
| `movsx r, r/m8/16` | 符号扩展后写入 W（W=4/8） |
| `movsxd r64, r/m32` | `trunc i32` 再 `sext i64` |
| `cdqe` (`cltq`) | 把 `eax` 符号扩展到 `rax`（`int`→`long` 必用；仅 `REX.W 98`） |
| `xchg r/m, r` | 先读两侧再交换写回（含 `xchg rax, r` 的 `90+rd` 形式） |
| `bswap r32/r64` | 按字节反转；不更新 flags |

### 2.2 算术与逻辑

| 指令 | 语义 |
| --- | --- |
| `add/sub/and/or/xor` | 在 `iW` 上运算，结果写回，按 §3 更新 flags |
| `cmp a, b` | 计算 `a - b` 并更新 flags，不写回 |
| `test a, b` | 计算 `a & b` 并更新 flags，不写回 |
| `inc/dec` | `±1`、更新除 CF 以外的 flags（CF 保持原值；OF 见 §3.1）；`0xFE /0,/1` 为 `r/m8`，`0xFF /0,/1` 为 `r/m32/64` |
| `neg` | `0 - x`；CF = `x != 0`，OF = `x == INT_MIN`，其余 flags 按结果 |
| `not` | 按位取反；Intel 对该形式不定义 flags，实现也不改 flags |
| `imul r, r/m` | 有符号乘，结果低 W 位写回；CF=OF=积不能由低 W 位符号扩展回来 |
| `imul r, r/m, imm8/32` | 同上，源乘立即数（目标不是输入） |
| `imul r/m`（单操作数） | 2W 位有符号积进 `rdx:rax` 等寄存器对；CF=OF 表示高半不是低半的符号扩展 |
| `mul r/m`（单操作数） | 同上，但为无符号积；CF=OF 表示高半非零 |
| `div/idiv r/m` | 2W 位被除数 ÷ 操作数，商/余数进对应寄存器对；除零或商溢出是 #DE |
| `cdq` / `cqo` | `cdq` 用 `eax` 的符号写 `edx`（W=4 写清高半）；`cqo` 用 `rax` 的符号写 `rdx` |

`div/idiv` 的 8/16/32 位形式用宿主 64 位除法；64 位形式用无 libcall 的
128/64 restoring 除法（`udiv128_loop`）。商溢出在发射除法前显式检查并
`@__x64_trap(addr, 2)`，因此不会把 LLVM 的未定义除法结果漏给客户机。

### 2.3 条件、移位与栈

| 指令 | 语义 |
| --- | --- |
| `setcc r/m8` | 按 §4 取条件，写 0/1 到字节操作数（flags 只读） |
| `cmovcc r, r/m` | 条件成立取源、否则保留目标；**32 位目标无论是否成立都清零高 32 位** |
| `shl/shr/sar r/m, 1` | 计数 1；按 §3.2 更新 flags |
| `shl/shr/sar r/m, imm8` | 计数取 imm8，再按宽度掩码 |
| `shl/shr/sar r/m, cl` | 计数取 `cl`，再按宽度掩码 |
| `push r64` | `rsp -= 8`；`store @x64_addr(rsp) = r` |
| `push imm8/imm32` | 立即数先符号扩展到 64 位，再按 `push r64` 写入 |
| `push r/m64` | 操作数宽度 8（要求 `REX.W`），再按 `push r64` 写入 |
| `pop r64` | `r = load @x64_addr(rsp)`；`rsp += 8` |
| `leave` | `rsp = rbp`；`pop rbp`（Intel LEAVE） |
| `ret` | `ret void`（不弹客户机栈上的返回地址，见 §5） |
| `ret imm16` | `rsp += imm16`，然后 `ret void`（不弹返回地址） |

### 2.4 控制流、系统调用与特殊指令

| 指令 | 语义 |
| --- | --- |
| `jmp rel8/32` | `br label %L<target>`（目标 = 下一条指令地址 + 位移） |
| `jcc rel8/32` | 按 §4 取条件，`br i1`，落空到下一地址 |
| `call rel32` | `call void @x64_<addr>_<目标>(ptr %st)`；目标必须是已提升函数的入口 |
| `syscall` | `rax = @__x64_syscall(rax, rdi, rsi, rdx, r10, r8, r9)` |
| `nop` | 不发射任何指令（`90`、`48 90`） |
| 多字节 `nop` | `0f 1f /0`、`66 0f 1f /0`、`66 90` 都不发射指令 |
| `endbr64` | `f3 0f 1e fa`，不发射任何指令（本前端不用函数地址间接调用） |
| `ud2` | `call @__x64_trap(addr, 3)` + `unreachable` |
| `int3` | 同 `ud2`，仍是 reason 3（不模拟任何信号处理器） |

**硬错误**：间接 `call`/`jmp`（`ff /2`、`ff /4`）、`adc`/`sbb`（需要 CF 输入
建模）、通用 16 位操作数（`0x66`，仅上述 nop 形式例外）、`0x67` 与段前缀、
x87/SSE/AVX/MMX、字符串指令、`loop`/`jrcxz`、`int`（`cd`）/`hlt`/`lahf`/
`sahf`/`pushf`/`popf`、未知操作码、两个 REX 前缀、两个 `0x66` 前缀、`lea` 的
`mod=3` 形式、越界的 ModRM/SIB/disp/imm，以及 `f6/f7 /0,/1` 的立即数 `test`。

## 3. flags

在**指令宽度**（i8/i16/i32/i64）上计算，然后合并进 `rflags`：

```
加法:  zf = (r == 0)  sf = (r <s 0)  cf = (r <u a)  of = ((a^r) & (b^r)) <s 0
减法:  zf = (r == 0)  sf = (r <s 0)  cf = (a <u b)  of = ((a^b) & (a^r)) <s 0
逻辑:  zf/sf 同上，cf = 0，of = 0
PF:    低字节 1 的个数为偶数（llvm.ctpop.i8 + icmp eq 0）
合并:  rflags = (rflags & ~(CF|PF|ZF|SF|OF)) | 新位   （inc/dec 保留 CF）
```

`cmp`/`test` 只更新 flags，不写回；`not`/`xchg`/`bswap`/`cdq`/`cqo` 不改
flags；`div`/`idiv` 不定义 flags，M1 的实现保持 rflags 原值。

### 3.1 MUL/IMUL 与 INC/DEC 的边界

- `MUL`/`IMUL` 在 Intel 上只定义 `CF`/`OF`；实现也计算 `SF/ZF/PF`（由低 W 位
  结果推出）以便输出确定，但这些位**不是架构契约**，客户机不应依赖；
- `inc/dec`：解码器支持 `0xFE /0,/1`（`r/m8` 字节形式，`REX.W` 不会加宽）与
  `0xFF /0,/1`（`r/m32/64`，`REX.W` 选 64 位）。`OF` 按 Intel 定义计算——`inc`
  当且仅当 W 位结果等于该宽度的有符号最小值（操作数原本是 `INT_MAX`，加一回绕
  到 `INT_MIN`）时为 1；`dec` 当且仅当 W 位源等于有符号最小值（`INT_MIN` 减一
  回绕到 `INT_MAX`）时为 1。`ZF/SF/PF` 按结果计算，`CF` 保持不变。
  `tests/fixtures/insns.c` 的 `incdec` 差分记录在真实 `inc/dec` 之后用 `seto`
  取 `OF`，钉住 8/32/64 位的 `INT_MAX`/`INT_MIN` 环绕和 `dec 0` 反例（旧近似
  会在 `inc 0x7f`/`inc INT_MAX`、`dec 0` 上给出相反的 `OF`）；`incdec8` 再把
  四个字节边界的结果与 `OF` 位单独打包；
- `AF` 不建模。

### 3.2 移位

- 计数先掩码：W=8 用 `0x3f`，W=1/2/4 用 `0x1f`；
- **掩码后计数为 0**：不改任何 flag（实现保存并恢复整份 rflags），但目标仍被
  写回；对 32 位寄存器来说，这次写回仍然清零高 32 位（硬件行为）；
- `CF`：计数在 `1..W` 时是最后移出的那一位；计数大于 W 时 Intel 未定义，
  实现给出的值不作为契约；
- `OF`：只有计数为 1 时有架构定义（`shl` 为结果 MSB XOR CF，`shr` 为原操作数
  MSB，`sar` 为 0）；计数大于 1 时 Intel 未定义，实现输出确定值但不承诺；
- `SF/ZF/PF` 按移位结果计算。

**AF 不建模**，DF/IF/TF 等控制位从入口值（`0x202`）继承：子集里没有任何
指令读它们，`lahf`/`pushf` 被拒绝而不是伪造。

## 4. 条件码

| cc | 指令 | 条件 |
| --- | --- | --- |
| 0/1 | `o`/`no` | `OF` / `!OF` |
| 2/3 | `b`/`ae` | `CF` / `!CF` |
| 4/5 | `e`/`ne` | `ZF` / `!ZF` |
| 6/7 | `be`/`a` | `CF|ZF` / `!(CF|ZF)` |
| 8/9 | `s`/`ns` | `SF` / `!SF` |
| 10/11 | `p`/`np` | `PF` / `!PF` |
| 12/13 | `l`/`ge` | `SF!=OF` / `SF==OF` |
| 14/15 | `le`/`g` | `ZF|(SF!=OF)` / `!ZF&(SF==OF)` |

`jcc`、`setcc`、`cmovcc` 共用同一套读取逻辑（`lower.c6` 的 `jcc_cond`），不会
出现三种条件实现漂移。

## 5. 调用与栈

- `call` 不压客户机返回地址，`ret`/`ret imm16` 也不弹；两者直接映射到 LLVM 的
  `call`/`ret`。`rsp` 只被 `push`/`pop`/`leave`/`ret imm16` 改变；
- 因此：读返回地址的代码、依赖栈布局的 thunk、栈回溯在 M1 下**语义不同**。
  这是已记录的偏差（`docs/design.md` §5），M2 的 dispatcher 会补上；
- 被调用函数通过 `%st` 共享寄存器状态；SysV 参数寄存器（rdi/rsi/rdx/rcx/r8/r9）
  和返回值（rax）就是客户机自己的寄存器，因此普通函数调用是忠实的；
- `@_start` 是导出入口：`define i64 @_start() #0`，返回客户机 `rax`，并带
  `attributes #0 = { "stackrealign" }`。宿主可以不带调用帧直接进入它，native
  入口（`-Wl,-e,_start`）的 `rsp` 因此不满足 SysV 的 8 mod 16 约定；
  `stackrealign` 让 LLVM 在入口先重整栈。wasm32 没有这个入口约定，属性无害；
- `rsp` 初值 = 栈窗口基址 + 64 KiB；`rflags` 初值 `0x202`；GPR 初值全零；
- `rcx`/`r11` 被 `syscall` 破坏这件事仍未写回 `%st`（§7）。

## 6. 内存模型

客户机地址是 i64；M1 只映射四个窗口：

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image | ELF `image_base` | ELF `image_size`（≤ 8 MiB） | `PT_LOAD` 映像 |
| stack | `0x7fffffe00000` | 64 KiB（`0x10000`） | guest `rsp` |
| heap | `0x4000000` | 4 MiB（`0x400000`） | `brk` |
| mmap | `0x5000000` | 16 MiB（`0x1000000`） | `mmap` 匿名映射 |

- 映像窗口：`[image_base, image_base + image_size)`，`image_size` 是全部
  `PT_LOAD` 的并集按 4 KiB 向上取整后的跨度；内容由 `@x64_load_image()` 从
  `@x64_img_*` 常量 `memcpy` 进来，bss 部分保持零；
- stack/heap/mmap 三个全局窗口由模块零初始化；`brk` 只动 heap 窗口，
  `mmap` 只动 mmap 窗口；
- `@x64_addr(addr, width)` 依次检查 image、stack、heap、mmap。每个窗口的判定
  是 `width > 0 && width <= size && addr - base <= size - width`（无符号比较，
  先减后比，避免 `addr + width` 溢出），因此一次访问必须完整落在一个窗口里；
- `@x64_check_range(addr, len)` 给系统调用缓冲区用：`len == 0` 直接通过（不
  校验指针，Linux 允许任意指针配 0 长度）；否则把 `len` 当宽度交给
  `@x64_addr`，所以整段区间也必须落在一个窗口里；
- 任何越界访问 → `@__x64_bad_addr(addr, width)`，写 fd 2
  `x64lang: bad guest address 0x... width N` 后退出 134；
- 访存按指令宽度用 `load volatile i8/i16/i32/i64`（`align 1`，允许非对齐）。
  `volatile` 是语义要求，不是优化开关：客户机内存对外部可见且可被运行时改写，
  `tests/run.sh` 会断言提升结果里同时存在 `load volatile i64` 与
  `store volatile i64`（见 §9）；
- 小端：与宿主一致，`iW` 的 load/store 天然小端；大端后端上需要显式字节序
  处理，这是 M4 的验收项之一。

`mmap` 用一个固定 64 项表记录活映射（`wasm/x64_runtime.c`）：只支持
`MAP_PRIVATE|MAP_ANONYMOUS`，按 4 KiB 向上取整，从 `x64_mmap_base` 起 bump
分配；返回地址页对齐。`munmap` 只接受与表中某项**起始地址和长度都相等**的
整段释放，释放后地址空间**不复用**（表项可复用）。这些数字来自
`docs/m1-design.md` §2 与 `src/x64/lift.c6`，运行时不重复写死布局。

## 7. 系统调用

`syscall` 指令读 `rax` 为调用号，参数依次为 `rdi, rsi, rdx, r10, r8, r9`，
返回值写回 `rax`。失败按 Linux x86-64 约定返回 `-errno`。M1 的
`wasm/x64_runtime.c` 实现：

| nr | 名字 | 参数 | 行为 |
| --- | --- | --- | --- |
| 0 | `read` | `fd, buf, count` | `count < 0` → `-EINVAL`；`0` → 0（不查 fd/指针）；否则校验并翻译缓冲区 |
| 1 | `write` | `fd, buf, count` | 同 `read` |
| 3 | `close` | `fd` | `0..0xffff` 交给宿主；Node/Worker 只实现 0/1/2，重复 close 为 `-EBADF` |
| 9 | `mmap` | `addr, len, prot, flags, fd, off` | 仅私有匿名映射，见 §6 |
| 11 | `munmap` | `addr, len` | 仅整段释放，见 §6 |
| 12 | `brk` | `addr` | break 从 `heap_base` 起；`brk(0)` 返回当前值；越界返回旧值 |
| 20 | `writev` | `fd, iov, count` | 每项 16 字节 `{base,len}`，`count <= 1024`；零长度项跳过 |
| 39 | `getpid` | — | wasm 恒为 1；native 为真实 pid |
| 60 | `exit` | `status` | 调宿主退出，不返回；状态取低 8 位 |
| 228 | `clock_gettime` | `clk, ts` | guest `timespec` 16 字节 `{i64 sec, i64 nsec}`；仅时钟 0/1 |
| 231 | `exit_group` | `status` | 同 `exit` |

其它编号返回 `-ENOSYS`（Linux 对“未实现”的正式回答），不伪造成功。

要点：

- **fd**：`read`/`write`/`writev` 先接受 `0..0xffff` 的 fd 编号，再由宿主
  适配层判定；Node/Worker 只实现 fd 0/1/2，其它 fd 返回 `-EBADF`。native
  参考实现直接把 fd 交给宿主 `syscall`；
- **零长度**：`read`/`write` 的 `count == 0` 直接返回 0，不校验 fd 与指针；
  `writev` 的零长度项同样不翻译其 `base`；
- **writev 溢出与越界**：`count < 0` 或 `count > 1024` → `-EINVAL`；否则先校验
  iovec 数组本身，再逐项校验并写出每个缓冲区。后续项越界会在前面的字节已经
  写出之后 trap（与真实 `writev` 的部分写一致）；短写返回已接受的字节数；
- **brk**：只允许 `[heap_base, heap_base + heap_size]`（含尾地址）；越界不是
  错误，按 Linux 返回旧 break。break 由运行时自己记，初始值来自
  `x64_heap_base`；
- **mmap**：`len <= 0`、`prot` 含 `0x7` 之外的位、缺 `MAP_PRIVATE`、带
  `MAP_SHARED`/`MAP_FIXED` 等其它位、`fd != -1`、`offset != 0` → `-EINVAL`；
  缺 `MAP_ANONYMOUS` → `-ENODEV`；窗口或 64 项表耗尽 → `-ENOMEM`。`addr` 仅
  当 hint，运行时忽略它；
- **munmap**：`addr` 非 4 KiB 对齐、`len <= 0`、地址不是表中某项起点、或长度
  与登记长度不等 → `-EINVAL`；成功返回 0，地址空间不回收；
- **clock_gettime**：只支持 `CLOCK_REALTIME`(0) 与 `CLOCK_MONOTONIC`(1)，其它
  时钟返回 `-EINVAL`（两个宿主实现一致，避免 native/wasm 差分漂移）；
- **退出码**：运行时就做 `status & 0xff`，与 POSIX `wait(2)` 保留的 8 位一致；
- **不建模**：`rcx`/`r11` 被 `syscall` 破坏这件事没有写回 `%st`。子集里没有
  代码在 `syscall` 之后读它们；依赖该副作用的代码在 M1 下语义不同（M3 处理）。

## 8. trap 与硬错误

`@__x64_trap(where, reason)` 写 fd 2 一行诊断后退出 132：

| reason | 含义 | 诊断文字 | 退出码 |
| --- | --- | --- | --- |
| 1 | 走出已提升函数末尾 | `fell off the end of a lifted function` | 132 |
| 2 | #DE：除数为 0 或商溢出 | `divide error` | 132 |
| 3 | `ud2`/`int3` 等未定义指令 | `undefined instruction` | 132 |
| 4 | 未知控制流目标 | `unknown control-flow target` | 132 |

格式：`x64lang: guest trap at 0x<16 位小写十六进制> reason N (<文字>)`。
M1 的提升器只会发射 reason 1/2/3：间接控制流在提升期就是硬错误，reason 4 的
编号留给 M2 dispatcher，运行时已经能打印它。

地址越界是另一条路径：`@__x64_bad_addr(addr, width)` 打印
`x64lang: bad guest address 0x<16 位小写十六进制> width N` 后退出 134。

可达代码里的未支持操作码是**提升期**硬错误，不是 guest trap：CLI 打印
`x64lang: <elf>: unsupported opcode at 0x<16 位十六进制> [<opcode>]` 并退出 1，
且不写出半截 `.ll`（`badop` 夹具验证 `[06]`）。

`tests/insns.sh` 另把 native 信号与提升结果对齐：native 除零是 SIGFPE（shell
状态 136），`ud2` 是 SIGILL（132），`int3` 是 SIGTRAP（133）；提升后一律通过
`@__x64_trap` 退出 132，并带客户机地址与 reason。

## 9. 优化与可观测性

M0 之前那轮可行性研究留下一课（原文未随仓库迁入，结论保留）：
**LLVM 会把没有副作用的循环整段折成闭式结果**，于是“跑一遍看中间状态”的
观察手段会失效。本项目的对策，按强度排序：

1. **客户机访存一律 `volatile`**（`docs/coding-style.md` §7/§10）：优化器不能
   合并、重排、删除它们，也不能假设两块客户机地址不别名；
2. 客户机内存还通过导出的 `@x64_addr` 逃逸到模块外，指针逃逸让别名分析
   更保守；
3. 系统调用是不透明的外部调用，编译器不能跨过它做重排或删除；
4. 寄存器之间的纯计算（`sumloop` 的加法链）**允许**被折叠——这没有语义损失，
   可观测行为（系统调用序列、退出码）保持不变。

如果需要逐条观察，用 `--dump-symbols` 看符号、`--dump-ir` 看 IR、
`--stats` 看 `functions/instructions/syscalls/traps` 计数，用
`opt -passes=verify` 检查 IR 形状；`tests/run.sh` 里的 volatile 断言就是这条
规则的回归测试。

## 10. 64 位客址 → 32 位宿主（wasm32）

- 客址始终是 `i64` 上的算术；`x64_addr` 用 `sub` + `icmp ult i64` 判断窗口，
  与宿主指针宽度无关；
- 宿主指针只在 `@x64_mem`/`@x64_stack`/`@x64_heap`/`@x64_mmap` 内部产生，
  `getelementptr` 的索引是 `i64`（wasm32 上也是 i64），不会溢出成 32 位；
- 边界情形：四个窗口都必须完整落在 wasm32 线性内存能表示的范围里（映像
  8 MiB、栈 64 KiB、堆 4 MiB、mmap 16 MiB），否则链接期就会失败，而不是
  运行期悄悄截断；
- 运行时 ABI 的整数类型用 `long long`/`unsigned long long`（`wasm/x64_runtime.c`
  的 `i64`/`u64` 别名），不能用 `long`：wasm32 上 `long` 是 32 位，会和 IR 的
  `i64` 对不上。唯一的例外是 `memcpy`/`memset` 的 size 参数用 `unsigned long`
  （native 64 位、wasm32 32 位），因为 LLVM 把 i64 内存内在函数降成 libcall 时
  按各目标的 `size_t` 传长度。

## 11. 未定义行为

下列情况前端**拒绝**而不是给出“某种”语义：走出已提升函数的控制流（trap）、
访问窗口外的地址（trap）、`call` 到未知入口（编译期错误）、跳转落到指令中间
（编译期错误）、同一段字节被两个可达函数符号覆盖（编译期错误）、可达代码里
出现子集外操作码（编译期错误）、间接 `call`/`jmp` 或跳转表（编译期错误，不
猜目标）。
