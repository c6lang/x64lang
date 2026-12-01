# 语义

本文定义 M1/M2 前端**接受什么**、每条指令**翻译成什么**、以及**哪些东西
是硬错误**。清单之外的一切都报错，不会“尽力而为”。运行时行为
（系统调用、trap、客户机窗口、dlopen）以 `wasm/x64_runtime.c` 与
`src/x64/lift.c6` / `src/x64/link.c6` 为准；M2 的程序模型见 §12，冻结设计见
`docs/m2-design.md`。

## 1. 输入

- ELF64、小端（`EI_CLASS=2`、`EI_DATA=1`）、`EI_VERSION=1`；
- `e_type` 为 `ET_EXEC`，或 `ET_DYN`（M2 起动态段与重定位在提升期解析，见
  §12；`ET_DYN` 模块按槽位分配基址）；
- 必须有程序头（`PT_LOAD`）与节头；`e_phentsize=56`、`e_shentsize=64`；
- 必须有 `.symtab` 或 `.dynsym`，且链接到合法字符串表；
- 入口必须是可执行节里一个 `STT_FUNC` 且 `st_size != 0` 的符号起点；
- M2 起输入是 1 个主程序 + 至多 15 个 DSO（`DT_NEEDED` 递归解析或 `--lib`
  显式给出，合计不超过 `MODULE_MAX=16`）；不读 `LD_LIBRARY_PATH`、不扫目录；
- **提升种子**（M2 起）：主程序入口；每个模块有长度的**导出** `STT_FUNC`；
  `init_array`/`fini_array`/`DT_INIT`/`DT_FINI` 指向的函数；`--lift-all` 时
  再加上 `.symtab` 里所有有长度的 `STT_FUNC`；最后按直接 `call` 扩展可达集。
  只被函数指针调用的**非导出**本地函数不在默认集合里，需要 `--lift-all`，
  否则运行期以 reason 4 trap（§12.3）；
- 上限：文件 64 MiB、映像跨度 8 MiB、模块 16、程序头 32、节头 256、符号
  8192、单函数 4096 条指令、每模块函数 128 个、全程序 512 个、每模块重定位
  8192 条、全程序导出 16384 个、每模块构造器 128 个；
- 不可达的 `STT_FUNC` 不解码，因此死代码里的未支持字节不阻塞提升；**可达
  范围内**的未支持指令仍然是带地址 + 字节的硬错误。

**硬错误**：`ET_REL`（`.o`）、大端、非 ELF、截断、符号表缺失、入口或可达
`call` 目标没有长度、可达函数互相重叠、指令越过函数末尾、入口不是有长度函数
的起点等。M2 另加：`DT_NEEDED` 找不到、重复 `DT_SONAME`、重定位指向未定义
强符号、不支持的 TLS/IFUNC/`DT_RELR` 重定位、代码重定位未被提升器消费、
`jmp` 落到另一个函数的中间（§12.7）。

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
| `call rel32` | 直接 `call` 到已提升函数入口（可跨模块） |
| `call *r/m` | 读 `r/m` 的 64 位目标，`call @__x64_call(target, %st)`（§12.4） |
| `jmp *r/m` | 同上，再 `ret void`（尾调） |
| `syscall` | `rax = @__x64_syscall(rax, rdi, rsi, rdx, r10, r8, r9)` |
| `nop` | 不发射任何指令（`90`、`48 90`） |
| 多字节 `nop` | `0f 1f /0`、`66 0f 1f /0`、`66 90` 都不发射指令 |
| `endbr64` | `f3 0f 1e fa`，不发射任何指令（dispatcher 不依赖 ENDBR） |
| `ud2` | `call @__x64_trap(addr, 3)` + `unreachable` |
| `int3` | 同 `ud2`，仍是 reason 3（不模拟任何信号处理器） |

**硬错误**：`ff /3`/`/5`/`/6`（far call、far jmp、`push`）、`adc`/`sbb`（需要
CF 输入建模）、通用 16 位操作数（`0x66`，仅上述 nop 形式例外）、`0x67` 与段
前缀、x87/SSE/AVX/MMX、字符串指令、`loop`/`jrcxz`、`int`（`cd`）/`hlt`/
`lahf`/`sahf`/`pushf`/`popf`、未知操作码、两个 REX 前缀、两个 `0x66` 前缀、
`lea` 的 `mod=3` 形式、越界的 ModRM/SIB/disp/imm，以及 `f6/f7 /0,/1` 的立即数
`test`。间接目标本身合法（`ff /2`、`ff /4`）；目标未知是运行期 trap
（reason 4），不是提升期错误。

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
- 因此：读返回地址的代码、依赖栈布局的 thunk、栈回溯**语义不同**。这是
  已记录的偏差（`docs/design.md` §5）。M2 只补了间接/跨模块派发（§12.4），
  **没有**补压/弹返回地址；这部分仍未实现；
- 被调用函数通过 `%st` 共享寄存器状态；SysV 参数寄存器（rdi/rsi/rdx/rcx/r8/r9）
  和返回值（rax）就是客户机自己的寄存器，因此普通函数调用是忠实的；
- `@_start` 是导出入口：`define i64 @_start() #0`，返回客户机 `rax`，并带
  `attributes #0 = { "stackrealign" }`。宿主可以不带调用帧直接进入它，native
  入口（`-Wl,-e,_start`）的 `rsp` 因此不满足 SysV 的 8 mod 16 约定；
  `stackrealign` 让 LLVM 在入口先重整栈。wasm32 没有这个入口约定，属性无害；
- `rsp` 初值 = 栈窗口基址 + 64 KiB；`rflags` 初值 `0x202`；GPR 初值全零；
- `rcx`/`r11` 被 `syscall` 破坏这件事仍未写回 `%st`（§7）。

## 6. 内存模型

客户机地址是 i64；M1 映射四个窗口，M2 追加模块窗口与 `@x64_rt`（§12.1）：

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image（模块 0） | `ET_EXEC` 基址或 `0x10000000` | `image_size` ≤ 8 MiB | 主程序 |
| module（id 1..n） | `0x10000000 + id * 0x01000000` | `image_size` ≤ 8 MiB | DSO |
| stack | `0x7fffff800000` | 64 KiB（`0x10000`） | guest `rsp` |
| heap | `0x4000000` | 4 MiB（`0x400000`） | `brk` |
| mmap | `0x5000000` | 16 MiB（`0x1000000`） | `mmap` 匿名映射 |
| rt | `0x6000000` | 64 KiB（`0x10000`） | `dlerror` 缓冲、trampoline 地址 |

- 每个模块一个映像窗口：`[base, base + image_size)`，`image_size` 是该模块全部
  `PT_LOAD` 的并集按 4 KiB 向上取整后的跨度；内容由 `@x64_load_image()` 逐模块
  从 `@x64_img_*` 常量 `memcpy` 进来，bss 部分保持零；
- stack/heap/mmap/rt 与全部模块窗口由模块零初始化；`brk` 只动 heap 窗口，
  `mmap` 只动 mmap 窗口；
- `@x64_addr(addr, width)` 的检查顺序是**模块 0 → 模块 1..n（id 升序）→ stack
  → heap → mmap → rt**。每个窗口的判定是
  `width > 0 && width <= size && addr - base <= size - width`（无符号比较，
  先减后比，避免 `addr + width` 溢出），因此一次访问必须完整落在一个窗口里；
- **每个客户机 store 都走 `@x64_store_addr(ptr %st, addr, width)`**（M2 起）：
  先按各模块 `PF_X` 段判定，命中可执行字节就调
  `@__x64_smc(where, addr, width)` 并退出 132，否则尾调 `@x64_addr`（§12.5）；
  `@x64_load_image`/`@x64_apply_relocs` 的 loader 写是例外；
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
返回值写回 `rax`。失败按 Linux x86-64 约定返回 `-errno`。M2 沿用 M1 的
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
  代码在 `syscall` 之后读它们；依赖该副作用的代码在 M1/M2 下语义不同
  （M3 处理）。

`dlopen`/`dlsym`/`dlclose`/`dlerror` **不是系统调用**：它们是 M2 runtime 提供的
符号，由重定位/直接调用绑定到 `@__x64_rt_<name>` trampoline（§12.6）。因此它们
的失败信息走 `dlerror`，不走 `-errno`；M2 没有 TLS，也就没有每个线程独立的
`errno`。

## 8. trap 与硬错误

`@__x64_trap(where, reason)` 写 fd 2 一行诊断后退出 132：

| reason | 含义 | 诊断文字 | 退出码 |
| --- | --- | --- | --- |
| 1 | 走出已提升函数末尾 | `fell off the end of a lifted function` | 132 |
| 2 | #DE：除数为 0 或商溢出 | `divide error` | 132 |
| 3 | `ud2`/`int3` 等未定义指令 | `undefined instruction` | 132 |
| 4 | 未知控制流目标 | `unknown control-flow target` | 132 |

格式：`x64lang: guest trap at 0x<16 位小写十六进制> reason N (<文字>)`。
M1 的提升器只发射 reason 1/2/3；**M2 起** `@__x64_call` dispatcher 会发射
reason 4（未知间接目标，§12.4）——仍然没有解释器回退。

M2 的自修改代码是独立诊断，同样退出 132：

```text
x64lang: self-modifying code at 0x<16 位小写十六进制>:
         write to 0x<16 位小写十六进制> width N
```

（实际是一行；这里折行只为排版。）

`where` 是发起写的那条指令的地址（`%st.rip`），`addr`/`width` 是被写的客户机
地址与宽度。判定按 `PF_X` **段**区间，不按页，所以 `.data.rel.ro` 与 `.text`
共享一页时不会误报（§12.5）。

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

如果需要逐条观察，用 `--dump-symbols` 看符号（多模块时每行带 `[<module>]`
前缀）、`--dump-ir` 看 IR、`--stats` 看
`functions/instructions/syscalls/traps/modules/relocs/exports/dispatcher` 计数，
用 `opt -passes=verify` 检查 IR 形状；`tests/run.sh` 里的 volatile 断言就是这条
规则的回归测试。

## 10. 64 位客址 → 32 位宿主（wasm32）

- 客址始终是 `i64` 上的算术；`x64_addr` 用 `sub` + `icmp ult i64` 判断窗口，
  与宿主指针宽度无关；
- 宿主指针只在 `@x64_mem`/`@x64_mod_<n>`/`@x64_stack`/`@x64_heap`/`@x64_mmap`/
  `@x64_rt` 内部产生，`getelementptr` 的索引是 `i64`（wasm32 上也是 i64），
  不会溢出成 32 位；
- 边界情形：所有窗口都必须完整落在 wasm32 线性内存能表示的范围里
  （每模块映像 ≤ 8 MiB、最多 16 个模块、栈 64 KiB、堆 4 MiB、mmap 16 MiB、
  rt 64 KiB，合计约 148 MiB），否则链接期就会失败，而不是运行期悄悄截断；
- 运行时 ABI 的整数类型用 `long long`/`unsigned long long`（`wasm/x64_runtime.c`
  的 `i64`/`u64` 别名），不能用 `long`：wasm32 上 `long` 是 32 位，会和 IR 的
  `i64` 对不上。唯一的例外是 `memcpy`/`memset` 的 size 参数用 `unsigned long`
  （native 64 位、wasm32 32 位），因为 LLVM 把 i64 内存内在函数降成 libcall 时
  按各目标的 `size_t` 传长度。

## 11. 未定义行为

下列情况前端**拒绝**而不是给出“某种”语义：走出已提升函数的控制流
（trap）、访问窗口外的地址（trap）、`call` 到未知入口（编译期错误）、
直接 `jmp` 落到另一个函数中间（编译期错误）、同一段字节被两个可达函数
符号覆盖（编译期错误）、可达代码里出现子集外操作码（编译期错误）、
写已提升的可执行字节（trap，退出 132）。间接 `call`/`jmp` 是支持的：
目标未知才 trap（reason 4），不猜目标；跳转表作为客户机数据是支持的，
只要表项指向已提升函数的入口。

## 12. M2 多模块程序模型

`docs/m2-design.md` 是冻结的工程契约；本节只写客户机可见的行为与限制。

### 12.1 一个程序 = 一个 LLVM 模块

- 主程序 + 全部 `DT_NEEDED`/`--lib` DSO 在提升期已知，合并成**同一份 LLVM
  模块**。`%x64.state`、客户机窗口、`@_start`、`@__x64_call` 都只有一份；不是
  “每个 DSO 一个 `.ll` 再 `llvm-link`”；
- 模块 id 0 = 主程序；其余按 `DT_NEEDED` 文件序 BFS 分配，BFS 结束后未被命中
  的 `--lib` 再按命令行顺序追加。同一 `(主程序, --lib 列表, 文件内容)` 得到
  同一份 IR，不做 ASLR；
- 槽位：`ET_EXEC` 主程序用链接基址；`ET_DYN` 模块（含 `ET_DYN` 主程序）用
  `0x10000000 + id * 0x01000000`。主程序 ET_DYN 占 0 槽 `0x10000000`，DSO 从
  `0x11000000` 起；模块窗口区间是 `[0x10000000, 0x20000000)`；
- runtime 窗口 `@x64_rt` 在 `0x06000000`（64 KiB）：`0x1000` 起是
  `__x64_rt_<name>` trampoline 的客户机地址（只是数值，不映射代码），`0x2000`
  起是 `dlerror` 字符串缓冲；客户机读它们只会读到数据，不会 trap；
- `@x64_addr` 按“模块 0 → 模块 1..n → stack → heap → mmap → rt”检查（§6）。

### 12.2 元数据、装载、重定位表、init/fini 顺序

- 提升期发射 `@x64_mod_count/names/soname/base/size/preload` 与
  `@x64_sym_count/names/addr/mod/kind`（`dlsym` 用的导出表，按 `(name, id)`
  排序）。runtime 用弱声明读取它们，所以 M1 单模块 IR 仍能链接；
- `@_start` 的顺序固定：零初始化 `%st` → `@x64_load_image()`（逐模块复制
  `PT_LOAD`）→ `@x64_apply_relocs()` → 写 `rsp`/`rflags` →
  `@x64_init_program()` → 主程序入口 → 取 `rax` → `@x64_fini_program()` →
  返回退出码。`exit_group` 不返回，所以只有正常返回才跑 fini；
- 数据重定位由 `@x64_apply_relocs` 用三张常量表（地址/值/宽度）+ 一个循环
  写入；宽度只有 4/8，越界走 `bad_addr` trap。`COPY` 在第二遍用 `memcpy`
  完成，保证定义方的 `RELATIVE` 已经先补好；
- init 顺序是**依赖先行**（`DT_INIT` 后 `init_array` 下标升序），fini 顺序是
  **依赖后行**（`fini_array` 下标降序后 `DT_FINI`）。`@x64_init_module(id)`
  是一份按 id 的 `switch`，启动期与 `dlopen` 的 0→1 共用它；
- `@x64_init_program` 只静态展开启动期已激活的模块；`--lib` 预载但未被依赖的
  模块要等 `dlopen` 才跑构造器。`DT_PREINIT_ARRAY` 不支持（提升期拒绝）。

### 12.3 符号解析、提升范围与跨模块直接调用

- 全局作用域顺序 = 模块 0 → `DT_NEEDED` BFS 序；`--lib` 预载但未
  `dlopen` 的模块不在全局作用域里。同名符号按此顺序取第一个强定义，
  弱定义只在没有强定义时兜底；
- `STB_LOCAL`/`STV_HIDDEN` 只在本模块可见；`STV_PROTECTED` 导出但不可抢占；
  未定义弱引用解析成地址 0（真实语义），调用 0 会在 dispatcher 里 reason 4；
- 提升范围：入口 + 每个模块有长度的导出 `STT_FUNC` + init/fini 指向的函数 +
  `--lift-all` 的全部有长度 `STT_FUNC`，再按直接 `call` 扩展。**只被间接调用
  的本地非导出函数**必须用 `--lift-all`，否则 dispatcher 不认识它的地址；
- `call foo@plt`（`PLT32`/`PC32`）在提升期解析成目标模块 `define` 的直接
  `call`；`.plt` 字节仍在客户机映像里，但没有提升代码跳进去。`GOT`/`GLOB_DAT`
  仍是真实客户机数据，`-fno-plt` 的 `call *foo@GOTPCREL(%rip)` 走 §12.4；
- `STT_GNU_IFUNC` 是硬错误；`STT_OBJECT` 只能取地址/`COPY`；无长度的
  `STT_FUNC` 不能作为入口。

### 12.4 间接控制流与 `@__x64_call` dispatcher

- `call *r/m`（`ff /2`）与 `jmp *r/m`（`ff /4`）支持寄存器和内存操作数；
  内存形式先 `load volatile i64` 取目标，再把目标交给
  `@__x64_call(i64 %target, ptr %st)`。`jmp *` 是 `call` + `ret` 的尾调，
  不保证宿主尾调优化；
- `@__x64_call` 是一个按客户机地址升序的 `switch`，case 集合 = 全部已提升函数
  + 被引用到的 `__x64_rt_<name>` trampoline；未知目标 →
  `@__x64_trap(target, 4)`（`guest trap ... reason 4`，退出 132）；
- **没有解释器回退**：M2 不解释未知目标，也不“猜一个函数继续跑”；
  解释器与运行时重提升都不在 M2；
- 上限：每模块 128 个函数、全程序 512 个 dispatcher case；超出是提升期
  硬错误；
- 间接调用共享同一个 `%st`，返回语义仍是 M1 的扁平模型（不压/不弹客户机
  返回地址，§5）。

### 12.5 `@x64_store_addr` 与自修改代码

- M2 起每个客户机 store（含 `push` 与 `x64.machine` 的写路径）都先走
  `@x64_store_addr(ptr %st, i64 %addr, i64 %width)`：它按每个模块的 `PF_X`
  **段**区间检查，命中就调 `@__x64_smc(where, addr, width)` 并退出 132，未命中
  才尾调 `@x64_addr`；
- 诊断：`x64lang: self-modifying code at 0x<insn>: write to 0x<addr> width N`。
  `where` 来自 `%st.rip`（每个基本块入口写），因此能定位到发起写的指令；
- 判段不判页：`.data.rel.ro` 与 `.text` 共享一页时不误报，比按页保护
  更精确；
- **数据驱动的自我修改仍然生效**：改写函数指针、GOT 槽、跳转表数据后，
  下一次 `call *r/m` 立刻读到新目标；只有改写**指令字节**才 trap。

### 12.6 闭集 `dlopen` / `dlsym` / `dlclose` / `dlerror`

- 能打开的库是提升期见过的闭集：`DT_NEEDED` 里的库，或命令行 `--lib`
  给出的库。其它路径一律失败，`dlerror` 文本是
  `cannot dlopen '<path>': not lifted (M2 lifts only --lib/DT_NEEDED inputs)`；
- 客户机 ABI：`void *dlopen(const char *, int)`、
  `void *dlsym(void *, const char *)`、`int dlclose(void *)`、
  `char *dlerror(void)`；句柄 = `module_id + 1`，`dlopen(NULL)` 返回主程序句柄；
- 只理解 `RTLD_LAZY`/`RTLD_NOW`（等价，都是立即绑定）、`RTLD_GLOBAL`、
  `RTLD_LOCAL`；其它位、`RTLD_NEXT`、版本化符号选择都是失败 + `dlerror`；
- 失败返回 0（`dlclose` 返回 -1）并把一行文本写进 `@x64_rt` 的 `dlerror`
  缓冲；`dlerror()` 读一次后清空。**没有 `errno`**（没有 TLS）；
- `dlclose` 只减引用计数：不 `munmap`、不跑 fini、不重置数据（NODELETE）；
  重复 `dlopen` 返回同一句柄，0→1 时才跑构造器；
- 按 SONAME 再按 basename 精确匹配，不做 `realpath`/`./` 规范化，不读
  `LD_LIBRARY_PATH`、不扫目录。

### 12.7 重定位支持与 M2 的硬错误

支持的 `R_X86_64_*`：`NONE`、`64`、`PC32`、`PLT32`、`GLOB_DAT`、`JUMP_SLOT`、
`RELATIVE`、`COPY`、`32`、`32S`、`PC64`，以及 `GOTPCREL` 家族的一致性校验
（不重写）。TLS（`TLSGD`/`TLSLD`/`DTPMOD64`/`DTPOFF*`/`TPOFF*`/`GOTTPOFF`/
`TLSDESC`）、IFUNC（`IRELATIVE`/`STT_GNU_IFUNC`）与其它未知类型是硬错误：

```text
x64lang: libtls.so: unsupported relocation R_X86_64_TPOFF64 at 0x0000000000001007
         (TLS is not supported in M2)
x64lang: libpacked.so: DT_RELR is not supported; rebuild with -z nopack-relative-relocs
```

`DT_RELR`/`DT_REL`/`TEXTREL`/`DT_SYMBOLIC`/版本化符号都不支持；`DT_RELR`
的错误带重建建议。符号解析失败（`DT_NEEDED` 找不到、重复 SONAME、
未定义强符号）在提升期报错，消息带模块名、重定位类型、
偏移与符号名，例如：

```text
x64lang: main_add: libundef.so: relocation at 0x0000000000003fd8 (R_X86_64_GLOB_DAT)
         needs symbol 'undefined_here', which no module defines
x64lang: two inputs claim SONAME 'libadd.so': 'a/libadd.so' and 'b/libadd.so'
```

这些都是**提升期**错误：退出 1，不写 `.ll`。运行期的 `self-modifying code` 与
`reason 4` 是 trap，退出 132；地址越界退出 134。`mprotect` 与 `PT_GNU_RELRO`
页保护都不实现（GOT 始终是可写客户机内存）。

### 12.8 M2 明确不做

- 运行时提升/重提升、JIT、checkpoint/resume、解释器回退；任意新 `.so` 的
  `dlopen`；卸载后重新加载；
- TLS、线程、信号、`fork`/`exec`、guest argv/env；
- IFUNC、版本化符号、`DT_RELR`、`DT_REL`、`TEXTREL`、`DT_SYMBOLIC`、
  `DT_PREINIT_ARRAY`、`DT_FILTER`/`DT_AUXILIARY`；
- 惰性绑定、PLT 提升、`foo@plt` 作为函数指针、`jmp` 进入另一个函数中间；
- `mprotect`/RELRO 页保护；真实 libc 的完整符号面。
