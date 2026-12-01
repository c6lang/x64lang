# 设计

## 1. 定位

把 x86-64 机器码当作 LLVM 的一门“源语言”：一门没有文法、没有类型、指令变长、
语义由 CPU 手册定义的源语言。前端 `x64lang` 的职责不是“反编译成好看的 C”，
而是**忠实地把一段二进制变成 LLVM 能继续优化的 IR**，让 LLVM 去承担它最擅长
的部分：目标选择、寄存器分配、指令选择、链接。

因此前端要自己做四件事，一件都不能省：

1. **读**：ELF 结构，全部有界读取，坏输入给结构化错误而不是段错误；
2. **解码**：逐条指令的编码长度与操作数（REX、ModRM/SIB、disp/imm）；
3. **恢复**：基本块与跳转边，客户机寄存器/标志/内存的可观测状态；
4. **翻译**：每条指令 → IR；系统调用 → 运行时调用；走出已知代码 → trap。

## 2. 流水线

```
   ELF 文件
      │  x64.elf       解析头/程序头/节/符号表，建立 image_base/image_size
      ▼
   Elf{segs,secs,syms,entry}
      │  x64.decode    每条指令 → Insn{mnem, dst, src, len, raw}
      ▼
   Insn[]（一个函数内的全部指令）
      │  x64.lift      leader 分析 → 基本块 → 逐条发射
      ▼
   x64.ir 缓冲（LLVM IR 文本）
      │  clang / llc   x86-64、wasm32、aarch64、riscv64 …
      ▼
   可执行文件 / .wasm / .o
```

模块划分刻意让“字节层事实”和“语义”分离：`x64.decode` 不知道寄存器有宽度、
不知道 flags 怎么算；`x64.lift` 不知道 ModRM 怎么编码。解码器的单元测试因此
只断言长度和操作数（`48 8d 35 f4 0f 00 00` 必须是 7 字节、RIP+0xff4），
提升器的测试断言 IR 形状（有 `@_start`、有 `@__x64_syscall` 调用边）。

| 模块 | 职责 | 不做什么 |
| --- | --- | --- |
| `x64.types` | 定宽整数名、GPR 编号、RFLAGS 位 | 不含逻辑 |
| `x64.diag` | 一行诊断：`what at 0x… [bytes]` | 不分配、不抛错 |
| `x64.elf` | ELF64 读取与校验，符号查询 | 不解释指令 |
| `x64.decode` | 指令编码 → `Insn` | 不解释语义 |
| `x64.ir` | IR 文本缓冲、零分配格式化 | 不知道 x86 |
| `x64.lift` | 状态模型、CFG、flags、内存、syscall | 不碰文件与命令行 |
| `main.c6` | 命令行、错误汇报、写文件 | 不含提升逻辑 |

## 3. 状态模型

客户机的 CPU 状态是一个显式聚合，住在 `@_start` 的 alloca 里：

```llvm
%x64.state = type { [16 x i64], i64, i64 }   ; gpr[16], rip, rflags
```

- **寄存器**：每次读都是 `getelementptr` + `load`，每次写都是 `store`。
  32 位写入按 x86-64 语义清零高 32 位（`and 0xffffffff` 后整体存 i64）；
  8/16 位写入读改写合并。LLVM 可以把这些 load/store 提到寄存器里，也能在
  调试时被解释器观察——状态是真的，不是“假装”。
- **RIP**：每个基本块入口写一次当前地址，用于诊断与 trap 定位；RIP 相对寻址
  在 `lea`/内存操作数里用静态已知的下一条指令地址计算，不依赖这个字段。
- **RFLAGS**：`add/sub/cmp/test/and/or/xor/inc/dec` 之后显式计算
  CF/PF/ZF/SF/OF 并合并进 rflags（AF 与 DF/IF 继承入口值，子集里没人读它们，
  `lahf`/`pushf` 直接拒绝）。`jcc` 再把位取出来做条件分支。
- **内存**：两个全局 `@x64_mem`（ELF 映像，基址 `image_base`）与
  `@x64_stack`（64 KiB，基址 `0x7fffffe00000`）。所有客户机访存都经过
  `@x64_addr(i64) -> ptr`：映像内 → 映像指针，栈窗口内 → 栈指针，否则
  `@__x64_bad_addr` + `unreachable`。越界是**被诊断的 trap**，不是宿主段错误。

客户机内存是**外部可变**的（运行时 shim、未来的 `dlopen`/JIT 都可能改它），
所以每一处客户机 load/store 都是 `load volatile`/`store volatile`，这是
`docs/coding-style.md` §7/§10 的硬要求，不是优化提示。两条理由同时成立：

1. `@x64_addr` 是导出函数，它把指向 `@x64_mem`/`@x64_stack` 的指针交给外部，
   在 LLVM 看来指针逃逸了；
2. `volatile` 保证即使指针没逃逸，优化器也不能把客户机访存合并、重排或删掉。

**别让优化器把“没有副作用”的客户机代码整段折掉**——这是 M0 之前可行性研究
里最硬的一条教训（研究原文未随仓库迁入，结论保留在此）。寄存器之间的纯计算
循环仍然允许被折叠（例如 `sumloop` 的加法链），这没有语义损失：可观测行为
只有系统调用与退出码。`tests/run.sh` 会断言 `aluops.ll` 里同时存在
`load volatile i64` 与 `store volatile i64`。

## 4. CFG 恢复

一个函数 = 一个带长度的 `STT_FUNC` 符号区间 `[addr, addr+size)`：

1. **解码全部指令**，任何一条越过函数末尾都是错误（不猜填充）。
2. **标 leader**：函数首地址；每条 `jcc` 的目标与落空地址；每条 `jmp` 的目标；
   终结指令（`jmp/jcc/ret`）之后的那条（死代码也必须是块起点，否则 LLVM
   不允许）。
3. **发块**：遇到 leader 就开新块；上一块没有终结符时补一条落到新块的
   `br`。块尾遇到 `jmp` → `br`，`jcc` → `br i1`，`ret` → `ret void`。
4. 函数末尾没有终结符（例如最后一条是 `syscall`）时，发
   `call @__x64_trap(addr, 1)` + `unreachable`：走出已提升的代码是硬语义错误，
   不是“随便返回”。

跳转目标必须落在本函数内、且正好是某条指令的起始地址，否则报
`branch target is outside this function at 0x… [bytes]`。

## 5. 调用约定映射（已记录的偏差）

`call rel32` → `call void @x64_<addr>_<name>(ptr %st)`；`ret` → `ret void`。客户机
的 `rsp` **不**因为调用而减 8，返回地址也不进客户机栈。理由：M0 只有直接
调用，一条 LLVM 调用边足以表达；这样 `ret` 不需要动态 dispatcher。

代价，写清楚：读自己返回地址的代码（栈回溯、`__builtin_return_address`、
把返回地址当数据用的 thunk）在 M0 下不正确。`push/pop` 仍然用真实的客户机栈，
所以 `sumloop` 的 `push %rbx` 与局部变量访问是忠实的。要恢复完整语义需要
M2 的“压返回地址 + 间接跳转 dispatcher”。

## 6. 错误模型

- 每个模块自带 `enum Error`，`OK = 0`，其余显式写成从 1 开始的模块内序号；
  c6c 把序号映射进**定义模块专属**的区间（`x64.elf.IO = 77336577`、
  `x64.lift.OOM = 19116033`），所以 1 号成员在不同模块里不冲突——这就是
  “每个模块一个错误码段”，由编译器保证。比较一律用符号
  （`ex.id == (int)x64.elf.TRUNCATED`），绝不写数字字面量。
  `err(id, msg)` 带 id 与一行文本，**文本才是跨模块稳定的契约**。
- 段号是规范的一部分：新模块取下一个空闲段；新错误码**追加在枚举末尾**
  （插在中间会让既有成员的序号平移）。这两条由 `x64.lift` 的测试
  “错误码段跨模块不重叠，且模块内序号连续”守着：它断言
  `x64.elf.TRUNCATED == x64.elf.IO + 1`、`x64.lift.BAD_SYM == x64.lift.OOM + 11`，
  且不同模块的同号成员不相等。
- 与 `docs/coding-style.md` §5.2 的差异（有意为之，记录在 §9）：该节举例说
  “在 `diag.c6` 集中定义”，实际实现是**每模块一个 `enum Error`**；集中的是
  段号约定与上面那条结测试，而不是一个全局枚举。理由：c6c 的错误 id 编码
  以**定义模块**为基准，把全部代码塞进一个枚举反而会让 5 个模块共用一段，
  失去“按模块定位故障”的能力。
- 所有诊断都过 `x64.diag`，格式统一：
  `unsupported opcode at 0x0000000000401000 [06]`、
  `call target is not a lifted function entry at 0x… [e8 …]`。
- 可失败函数**不返回聚合**（见 `docs/coding-style.md` 的 c6c 规避一节），
  用出参 + `T!error`。
- CLI 只在整份提升成功后才写文件：失败的提升不会留下半个 `.ll`。

## 7. 动态库与多模块（本轮只设计，不实现）

目标形态：**一个 ELF/DSO = 一个 LLVM 模块**，动态库之间的调用就是模块之间的
调用，由 LLVM 链接器（或我们的模块合并器）拼接。

### 7.1 映射关系

| 目标文件概念 | LLVM 侧 |
| --- | --- |
| 可执行文件 / `libfoo.so` | 一个 `Module`（独立的 `%x64.state` 使用方） |
| 导出的 `STT_FUNC` | `define` + 外部可见（并记录 `st_value`/`st_size`） |
| 导入的 `STT_FUNC`（`UND`） | `declare`，名字带上“来自哪个 DSO”以消歧 |
| 导出数据对象 | `global`（大小取 `st_size`） |
| `.init_array` / `.fini_array` | 模块级初始化函数列表，由 loader 依次调用 |

### 7.2 需要的新接口

- **符号表 / 符号解析**：`{dso, name, value, size, bind, type}` 的全局视图；
  同名符号按 ELF 的查找顺序（主可执行文件 → 依赖序）解析，`RTLD_LOCAL` 不进
  全局视图。
- **重定位**：`R_X86_64_*` 里 M0 之后必须先支持 `RELATIVE`、`GLOB_DAT`、
  `JUMP_SLOT`、`64`、`PC32`、`PLT32`。静态链接阶段（M1）可以直接在 IR 里把
  引用改成目标模块的 `define`；动态阶段（M2）必须保留 `GOT`/`PLT` 形状。
- **GOT / PLT**：作为客户机数据区的一部分分配（GOT 槽里放客户机地址），
  `PLT` stub 提升成一个“读 GOT → 间接跳转”的块；间接跳转需要一个
  dispatcher：`switch (target)` 到已知函数入口，未知目标 → trap 或（M2 后期）
  进入解释执行回退。
- **动态加载器**：`dlopen`/`dlsym`/`dlclose` 是**运行时**行为，静态提升无法
  预知。接口设计为一个可选的宿主回调：
  `i64 @__x64_dlopen(ptr path, i64 flags)`，它把新 DSO 提升/链接进同一个
  `%x64.state` 空间；失败返回负 errno，客户机看到的是真实返回值。
- **TLS**：`R_X86_64_TLSGD/TLSIE/TPOFF*` 与 `%fs` 段寻址。M3 用“客户机 TCB”
  实现：`%fs` 基址存进状态，`TPOFF` 变成 `fs_base + off` 的地址运算
  （`0x64` 段前缀因此在 M3 才会被解码器接受）。
- **`init_array`**：模块加载后按序调用；在 LLVM 侧是一个 `void @x64_init_N()`
  ，由 `@_start`（或 loader）在 `main` 之前调用。
- **`dlopen` / JIT / 自修改代码**：这三者都要求“运行中产生新代码”。静态提升
  无法覆盖，设计上的回退是**保留解释器**：dispatcher 遇到未知目标时进入
  解释执行（同一套 `Insn` 语义，只是不发射 IR），并把热点交给 JIT。这条回退
  是 M2 之后的工作，不是 M0 的遗留。

### 7.3 为什么不现在做

多模块会引入重定位与符号解析；先有 M0 的“单模块、静态、直接调用”闭环，才能
保证后面每一步都有可运行的验收，而不是先搭一个大而空的多模块框架。

## 8. C6 用法要点

- 一个 `.c6` 文件 = 一个 `module`，模块名 = 相对 `src/` 的路径（`x64/elf.c6`
  → `module x64.elf;`）；`import x64.elf;` 只共享声明，代码仍需逐个文件编译。
- 失败路径用 `T!error` + `return err(id, msg)`，调用方 `try` 或
  `catch ex { … }`（catch 块必须以 `return`/`err`/`goto` 结束）。
- 清理用 `defer` / `errdefer`：`x64.elf.parse_into` 用
  `errdefer release(e)` 保证失败路径不泄漏输入缓冲。
- 字节视图是 `u8[:]` 切片，遍历用 `foreach`（**必须带大括号**）。
- 状态查询用元组返回 `(bool, u64)`，不用出参；但**可失败的函数不返回聚合**，
  见下一条。
- 生成 IR 的行用零分配 `f".."` 插值拼装，片段来自 `x64.ir.ref_*`（内部是
  16 槽环，同一行里多个片段互不覆盖）。

### 8.1 对 c6c 0.6.7 的两个规避

1. **可失败函数不要返回结构体**。`T v = try f();` 在 `f` 走错误路径时，c6c
   先把返回值当指针复制（`rep movsb` 从空指针读），直接段错误。所以
   `x64.elf.parse_into`/`load` 都是“填出参 + `T!error`”，而不是
   `Elf!error load(...)`。同理，`Instruction` 用 `Insn *out`。
2. **无符号类型不要用 `x /= 10`**。c6c 会把复合赋值编译成**有符号**除法
   （`0xffffffffffffffff /= 10` 得 0），写成 `x = x / 10` 就正确；
   `x % 10` 没有问题。`x64.ir` 的十进制格式化因此用显式赋值。

这两条都写进了 `docs/coding-style.md`（§15 的“c6c 0.6.7 已知问题”），
避免后来人再踩。

## 9. 与本仓库规范的对应关系

`docs/coding-style.md` 是强制规范；本实现的自查结果：

| 规范条目 | 落地方式 |
| --- | --- |
| §1.1 一个文件一个模块、模块名=路径 | 7 个文件，`module x64.*`；`main.c6` 无 module |
| §1.2 文件头 SPDX + 路径 | 每个 `.c6` 前两行固定为 SPDX 与 `src/… — 用途` |
| §3 行宽 ≤ 100 | `awk 'length > 100'` 在 `src/` 下为 0 行 |
| §4 显式宽度整数 | `u8/u16/u32/u64/i64/bool`，地址/偏移一律 `u64` |
| §5 `T!error` / `err` / `try` / `catch` | 库函数全部可失败即返回 `T!error`；CLI 统一 `x64lang: …` |
| §5.2 错误码号段 | 每模块 `enum Error`（段号由 c6c 编码），见 §6 与上面那条测试 |
| §6 `defer`/`errdefer` | `load`/`parse_into`/`lift` 的缓冲与表都登记清理；循环内无 defer |
| §7 切片与 guest 内存 | `parse_into` 收 `u8[:]`；段/节字节用 `u8[:]` 视图；访存 `volatile` |
| §8 结构体优先、不用泛型 | 结果用命名结构体/2 元组；M0 没有泛型与 `interface` |
| §9 注释解释语义 | 每条 flags/零扩展规则都注明出处与边界 |
| §10 IR 确定性、显式状态、flags | `%x64.state`、ZF/SF/CF/OF/PF 显式；符号顺序 = 地址顺序 |
| §10 函数命名 `x64_<addr>_<name>` | 例：`@x64_0000000000401000__start` |
| §11 每个模块至少一个测试 | 23 个 `test` 块（展开 103 次运行）；每个错误码都有触发用例 |
| §12 只读输入、限制规模 | `FILE_MAX`/`PHDR_MAX`/`SHDR_MAX`/`SYM_MAX` 等上限全部显式 |

仍存在的偏差只有两处，都是**有意记录**而不是遗漏：`call`/`ret` 不压客户机
返回地址（§5 已解释），错误码不集中在一个枚举里（§6 已解释）。
