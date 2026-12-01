# 语义

本文定义 M0 前端**接受什么**、每条指令**翻译成什么**、以及**哪些东西是硬
错误**。清单之外的一切都报错，不会“尽力而为”。

## 1. 输入

- ELF64、小端（`EI_CLASS=2`、`EI_DATA=1`）、`EI_VERSION=1`；
- `e_type` 为 `ET_EXEC`，或 `ET_DYN`（只解析头与节，不处理重定位）；
- 必须有程序头（`PT_LOAD`）与节头；`e_phentsize=56`、`e_shentsize=64`；
- 必须有 `.symtab` 或 `.dynsym`，且链接到合法字符串表；
- 只提升 `STT_FUNC` 且 `st_size != 0` 的符号，且区间落在可执行节内；
- 上限：文件 64 MiB、映像跨度 8 MiB、程序头 32、节头 256、符号 8192、
  单函数 4096 条指令、函数 128 个、文件内可加载字节 4 MiB（IR 体积保护）。

**硬错误**：`ET_REL`（`.o`）、大端、非 ELF、截断、符号表缺失、符号无长度、
函数互相重叠、入口不是某个有长度函数的起点。

## 2. 指令子集与逐条语义

记客户机状态：`gpr[16]`、`rip`、`rflags`、客户机内存。宽度 `W ∈ {1,2,4,8}`
字节。`load_r(r,W)` 读寄存器（小于 8 字节按架构值读出，零扩展成 i64），
`store_r(r,W,v)` 写回（W=4 清零高 32 位；W=1/2 读改写合并）。

| 指令 | 语义 |
| --- | --- |
| `mov r, imm` | `store_r(r, W, imm)`（`B8+r` 为 W=4/8；`C7 /0` 为 imm32 符号扩展到 W） |
| `mov r/m, r`、`mov r, r/m` | 寄存器或经 `@x64_addr` 的内存 load/store |
| `movzx r, r/m8/16` | 零扩展后写入 W |
| `movsxd r64, r/m32` | `trunc i32` 再 `sext i64` |
| `cdqe` (`cltq`) | 把 `eax` 符号扩展到 `rax`（`int`→`long` 必用） |
| `lea r, m` | **只做地址运算**，不访存、不过 `@x64_addr`（RIP 相对按静态下一条指令地址） |
| `add/sub/and/or/xor` | 在 `iW` 上运算，结果写回，按 §3 更新 flags |
| `cmp a, b` | 计算 `a - b` 并更新 flags，不写回 |
| `test a, b` | 计算 `a & b` 并更新 flags，不写回 |
| `inc/dec` | `±1`、更新除 CF 以外的 flags（CF 保持原值） |
| `push r64` | `rsp -= 8`；`store @x64_addr(rsp) = r` |
| `pop r64` | `r = load @x64_addr(rsp)`；`rsp += 8` |
| `jmp rel8/32` | `br label %L<target>`（目标 = 下一条指令地址 + 位移） |
| `jcc rel8/32` | 按 §4 取条件，`br i1`，落空到下一地址 |
| `call rel32` | `call void @x64_<addr>_<目标>(ptr %st)`；目标必须是已提升函数的入口 |
| `ret` | `ret void`（不弹客户机栈上的返回地址，见 §5） |
| `syscall` | `rax = @__x64_syscall(rax, rdi, rsi, rdx, r10, r8, r9)` |
| `nop`、`endbr64` | 不发射任何指令 |

**硬错误**：间接 `call`/`jmp`（`ff /2`、`ff /4`）、`adc`/`sbb`（需要 CF 输入
建模）、`0x66`/`0x67` 与段前缀、x87/SSE/AVX/MMX、字符串指令、`loop`/`jrcxz`、
`int`/`int3`/`hlt`/`lahf`/`sahf`/`pushf`/`popf`、未知操作码、两个 REX 前缀、
`lea` 的 `mod=3` 形式、越界的 ModRM/SIB/disp/imm。

## 3. flags

在**指令宽度**（i8/i16/i32/i64）上计算，然后合并进 `rflags`：

```
加法:  zf = (r == 0)  sf = (r <s 0)  cf = (r <u a)  of = ((a^r) & (b^r)) <s 0
减法:  zf = (r == 0)  sf = (r <s 0)  cf = (a <u b)  of = ((a^b) & (a^r)) <s 0
逻辑:  zf/sf 同上，cf = 0，of = 0
PF:    低字节 1 的个数为偶数（llvm.ctpop.i8 + icmp eq 0）
合并:  rflags = (rflags & ~(CF|PF|ZF|SF|OF)) | 新位   （inc/dec 保留 CF）
```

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

## 5. 调用与栈

- `call` 不压客户机返回地址，`ret` 也不弹；两者直接映射到 LLVM 的
  `call`/`ret`。`rsp` 只被 `push`/`pop` 改变。
- 因此：读返回地址的代码、依赖栈布局的 thunk、栈回溯在 M0 下**语义不同**。
  这是已记录的偏差（`docs/design.md` §5），M2 的 dispatcher 会补上。
- 被调用函数通过 `%st` 共享寄存器状态；SysV 参数寄存器（rdi/rsi/rdx/rcx/r8/r9）
  和返回值（rax）就是客户机自己的寄存器，因此普通函数调用是忠实的。

## 6. 内存模型

- 映像窗口：`[image_base, image_base + image_size)`，`image_size` 是全部
  `PT_LOAD` 的并集按 4 KiB 向上取整后的跨度；内容由 `@x64_load_image` 从
  `@x64_img_*` 常量 `memcpy` 进来，bss 部分保持零。
- 栈窗口：基址 `0x7fffffe00000`，大小 64 KiB；`rsp` 初值 = 基址 + 大小。
- 任何落在这两个窗口之外的客户机地址 → `@__x64_bad_addr(addr)` → 退出码 134，
  并打印 `x64lang: bad guest address 0x...`。
- 访存按指令宽度用 `load volatile i8/i16/i32/i64`（`align 1`，允许非对齐）。
  `volatile` 是语义要求，不是优化开关：客户机内存对外部可见且可被运行时改写，
  `tests/run.sh` 会断言提升结果里同时存在 `load volatile i64` 与
  `store volatile i64`（见 §8）。
- 小端：与宿主一致，`iW` 的 load/store 天然小端；大端后端上需要显式字节序
  处理，这是 M4 的验收项之一。

## 7. 系统调用

`syscall` 指令读 `rax` 为调用号，参数依次为 `rdi, rsi, rdx, r10, r8, r9`，
返回值写回 `rax`。M0 的参考运行时只实现：

| nr | 名字 | 行为 |
| --- | --- | --- |
| 1 | `write` | `write(fd, @x64_addr(buf), n)`，缓冲区地址经 `@x64_addr` 翻译 |
| 60 | `exit` | 立即退出，退出码 = `rdi` |

其他调用号：native 运行时打印 `unimplemented guest syscall` 并以 133 退出
（不是静默返回 0）。wasm 运行时把 `write`/`exit` 记录进全局变量，不触碰宿主。

**不建模**：`rcx`/`r11` 被 `syscall` 破坏这件事（宿主 `syscall` 会破坏它们，
但客户机看到的 `%st` 里没有写回）。子集里没有代码在 `syscall` 之后读
`rcx`/`r11`；M3 处理。

## 8. 优化与可观测性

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

如果需要逐条观察，用 `--dump-symbols` 看符号、`opt -passes=verify` 检查 IR
形状；`tests/run.sh` 里的 volatile 断言就是这条规则的回归测试。

## 9. 64 位客址 → 32 位宿主（wasm32）

- 客址始终是 `i64` 上的算术；`x64_addr` 用 `sub` + `icmp ult i64` 判断窗口，
  与宿主指针宽度无关。
- 宿主指针只在 `@x64_mem`/`@x64_stack` 内部产生，`getelementptr` 的索引是
  `i64`（wasm32 上也是 i64），不会溢出成 32 位。
- 边界情形：两个窗口都必须完整落在 wasm32 线性内存能表示的范围里
  （`@x64_mem` 8 MiB 上限、`@x64_stack` 64 KiB），否则链接期就会失败，而不是
  运行期悄悄截断。
- 运行时实现的 ABI 类型必须用 `long long`/`unsigned long long`，不能用
  `long`：wasm32 上 `long` 是 32 位，会和 IR 的 `i64` 对不上（本项目的
  `tests/runtime/wasm_shim.c` 因此全部写死 `long long`）。

## 10. 未定义行为

下列情况前端**拒绝**而不是给出“某种”语义：走出已提升函数的控制流（trap）、
访问窗口外的地址（trap）、`call` 到未知入口（编译期错误）、跳转落到指令中间
（编译期错误）、同一段字节被两个函数符号覆盖（编译期错误）。
