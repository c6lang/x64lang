# x64lang 编码规范（C6）

> 状态：强制规范；M0 起执行。
> 适用：`x64lang` 所有 `.c6` 源文件、测试、构建脚本和 LLVM IR 生成器。
> 目标不是“像 C 一样能跑”，而是**可审计、可测试、边界明确、充分发挥 C6**。
> 本文与 `docs/design.md`、`docs/semantics.md` 冲突时，语义/设计优先；发现规范本身有问题，
> 先改本文再改代码。

## 0. 三条底线

1. **不伪造语义**：未实现的指令、寻址、重定位、动态加载必须返回带地址/字节的硬错误，
   不允许“跳过继续”、静默 NOP、或输出看起来能跑的假 IR。
2. **不越界读 guest**：ELF、段、指令、重定位都来自不可信输入；每次读取前校验
   `offset + size <= len`，整数运算防溢出。
3. **不泄漏、不吞错**：资源用 `defer`/`errdefer`；错误用 `T!error` 传播；库代码不
   `printf`、不 `exit()`、不依赖全局可变状态。

## 1. 文件、模块与目录

### 1.1 一个文件一个模块

```c
/* SPDX-License-Identifier: MIT */
/* x64/elf.c6 — ELF64 reader; no guest code execution. */
module x64.elf;

import x64.diag;
```

- `module` 必须是文件第一个声明（SPDX/注释可在前），模块名必须等于路径：
  `src/x64/elf.c6` -> `module x64.elf;`。
- 例外（父文件 + part）：一个模块的实现拆到子目录的多份 part 时，父文件
  （`src/x64/lift.c6`、`src/x64/c99.c6`）声明 `module <父路径>;` 并
  `#include "<dir>/<part>.c6"` 把 part 拉进同一个编译单元，part 也就写父模块名
  （`src/x64/c99/ast.c6` -> `module x64.c99;`），且**永远不单独编译**——c6c 的
  `import` 只共享声明，跨模块调用在链接期是未定义符号（`docs/c99-design.md` §6.6）。
  新拆的模块走这个模式，不要再退回"一份 part 一个模块"。
- `import` 只放在文件顶部；禁止循环 import；禁止巨型单文件。
- `main.c6` 是唯一不带 `module` 的文件；只做 CLI 参数/文件 I/O/调用库。
- 不复制 c6os、McSema、RetDec、Remill 的代码；只参考公开语义/文档，保留出处。

建议布局：

```text
src/main.c6
src/x64/elf.c6        # ELF64 header/program/section/symbol reader
src/x64/decode.c6     # x86_64 instruction decoder
src/x64/lift.c6       # instruction -> IR builder
src/x64/ir.c6         # textual LLVM IR writer
src/x64/diag.c6       # error codes, address/bytes formatting
src/x64/arena.c6      # bounded arena allocator
src/x64/types.c6      # shared structs/slices, no logic
```

### 1.2 文件头

每个 `.c6` 文件必须有：

```c
/* SPDX-License-Identifier: MIT */
/* <relative path> — <one-line purpose>. */
```

第三方来源/算法参考写在文件头 `Reference:` 行；不允许把第三方代码直接粘进来。

### 1.3 文件与函数规模、拆分约定

**度量口径**

- 文件规模 = `wc -l` 的物理行数，含注释与 `test` 块；不剔除空行，避免口径漂移。
- 函数规模 = 从定义行的 `{` 到匹配的 `}` 之间的行数，含中间注释与空行。
- 平铺的 `switch` 分发表按函数规模计算，但适用下面的“分发表例外”。

**上限**

| 对象 | 建议 | 硬上限 | 超限时 |
| --- | --- | --- | --- |
| 单个 `.c6` 文件 | 1000 行 | 2000 行 | 不得再加新职责；开行为不变的拆分提交 |
| 单个函数 | 80 行 | 200 行 | 先提 helper；一次只做一件事 |
| 单个 `test` 块 | 40 行 | 80 行 | 拆成多个 test，每个只钉一个契约 |

- **分发表例外**：`decode()` 这类“opcode → 长度/操作数形式”的平铺 switch 允许
  到 400 行，但每个 case 体超过 20 行必须委托给 helper，主函数只做前缀、长度与
  分组调度。当前唯一豁免是 `src/x64/decode.c6` 的 `decode()`（541 行）；拆它需要
  单独的差分测试计划，不随手改。
- 常量表、字符串表和纯数据不计入“函数规模”，但一个文件里的表超过 300 行时，
  应移到专门的常量模块或由脚本生成。

**拆分时机**（满足任一即拆，不按行数机械拆）

1. 文件超过硬上限，或新增职责会超过建议值且没有现成归属；
2. 一个函数出现两个以上可独立命名的阶段（解析 / 决策 / 发射 / 报告）；
3. 一组类型或常量被两个以上模块使用，却住在某个消费者里；
4. 改一处必须同时理解两个不相干的子系统，或两个子系统总是一起改动、从不同时
   单独测试。

**拆分方式**（按优先级）

1. **先提纯函数**：无状态 helper 提到最近的上游模块（如 `x64.machine` 的 IR
   helper），签名只留必要参数，不把 `Lifter`/`Linker` 互相带进去。
2. **再提子领域模块**：按职责命名，`module` 名必须等于相对路径（§1.1）；公共
   API 只放被依赖方（`types`/`elf`/`link`/`machine`），`lower`/`lift` 只向下依赖。
3. **测试跟着被测代码**：模块自己的契约测试留在同文件；跨模块集成测试放调用方；
   拆出去的测试必须能被 `tests/run.sh` 的逐模块 `-test` 枚举到。
4. **共享物进上游**：被两个模块使用的常量/类型进 `types.c6` 或专门的常量模块，
   不复制，也不通过 import 消费者去“借”常量。

**拆分纪律**

- 一次拆分提交只“搬家”，不改行为：拆分前后 `./tests/run.sh` 的
  `PASS: x64lang M1`（或当时里程碑的 PASS 行）与 `./tests/insns.sh` 的记录数必须
  一致；功能改动另起提交。
- 新模块必须同步：`build.sh`（`src/x64/*.c6` glob 自动覆盖，确认路径）、
  `c6c.yaml` 的 `sources`、`tests/run.sh` 的逐模块 `-test` 列表（若含测试）、
  `docs/design.md` 的模块图。漏一处就会出现“测试没跑但显示绿”。
- import 图必须无环；禁止为了一个常量 import 整个模块，也禁止 `lower` 反向
  import `lift`。分层方向固定：`lift → lower → machine → elf/decode/ir/types`；
  `link` 与 `lift` 平级、互不 import。
- 拆分后更新文件头的“负责什么/不做什么”（§1.2）；不做只按行数切、没有独立职责
  和可测试边界的拆分。

**现状与豁免**

- 2026-12-01 基线：`src/x64/lift.c6`、`src/x64/link.c6`、`src/x64/elf.c6` 已超过
  2000 行硬上限，是 M1/M2 快速推进留下的结构债。M2 收尾后按 `TODO.md` 的
  “结构债拆分”逐模块拆，一次一个模块、行为不变。
- 拆分完成前，这三个文件只接受修 bug、补测试和小范围接口补齐，不再加入新职责；
  新代码优先落到新模块。
- 本节数字是评审门槛，不写成 CI 硬失败；自动化最多给提示，避免用“拆行”刷指标。

## 2. 命名

| 对象 | 规则 | 示例 |
|---|---|---|
| 模块 | 小写点分路径 | `x64.elf` |
| 类型/结构体/枚举 | `CamelCase` | `X64Insn`, `Elf64Header` |
| 函数/变量/字段 | `snake_case` | `decode_one`, `guest_addr` |
| 常量/错误码 | `UPPER_SNAKE`，带模块前缀 | `X64_ERR_TRUNC` |
| 内部函数/全局 | `static`；必要时 `g_` 前缀 | `static u32 read_u32(...)` |
| 测试块 | 描述行为，不写“test1” | `test "decoder rejects truncated REX"` |

禁止：`data`, `tmp`, `foo`, `handle`, `buf2` 这类无语义名；禁止用拼音缩写。
`X64`/`ELF`/`IR` 等缩写保持大写。

## 3. 格式化

- 4 空格缩进，禁止 Tab；行宽 ≤ 100 列；文件末尾一个换行。
- K&R 花括号：函数/控制语句左花括号不换行；`else` 与右花括号同行。
- 一元运算符紧贴；二元运算符两侧空格；逗号后空格。
- 每个变量单独一行并初始化（C6 要求初始化，`static`/VLA 除外）。
- 指针星号靠类型：`u8 *p`；函数指针/切片按 C6 习惯保持可读。
- 不写多重赋值、隐藏副作用、`a++ + ++a` 这类未定义/难读表达式。
- 超过 3 个参数的结果优先用结构体/元组，不用 out-param 堆叠。

```c
static u32 read_u32le(u8[:] bytes, u32 off)
{
    if (off > bytes.len || bytes.len - off < 4)
        return 0; /* caller checks err */
    return (u32)bytes[off]
        | ((u32)bytes[off + 1] << 8)
        | ((u32)bytes[off + 2] << 16)
        | ((u32)bytes[off + 3] << 24);
}
```

## 4. 类型与整数

- 机器码/ELF 字段用显式宽度：`u8/u16/u32/u64/i64/bool`；禁止用 `int` 表示地址/长度。
- guest 地址、文件偏移、长度用 `u64`/`u32` 中能表达范围的最小类型；跨界转换必须显式
  检查，不用隐式截断。
- 小端读取集中实现（`read_u16le/read_u32le/read_u64le`），禁止在各处手写移位。
- 有符号/无符号混合运算必须显式转换；所有可能溢出的加法/乘法先检查：
  `if (a > max - b) return err(...)`。
- 位域只用于**外部格式**，且加 `static_assert` 或运行时布局测试；内部状态用普通字段。
- `bool` 只表达真假；错误不要用 `bool` + 全局 errno，统一 `T!error`。

## 5. 错误处理：C6 的 `T!error` / `err` / `try` / `catch`

### 5.1 规则

- 所有可能失败的库函数返回 `T!error`（`T` 可为 `void`）；禁止返回 `-1` 让调用方猜。
- 错误码来自模块号段；在 `src/x64/diag.c6` 集中定义，禁止散落魔法数字。
- `err(id, "message")` 的消息必须包含**足够定位信息**：阶段、偏移、期望/实际；
  例如 `err(X64_ERR_BAD_MODRM, "modrm reg out of range at 0x4010a3")`。
- 调用方用 `try` 原样传播，或用 `catch e { ... }` 就地处理并清空错误槽；
  不允许“catch 后继续用未初始化结果”。
- 公共 API 不打印；CLI (`main.c6`) 统一打印 `x64lang: <message>` 到 stderr。
- 不允许 `assert` 代替运行时校验；`assert` 只用于内部不变量，且不能依赖 guest 输入。

```c
X64Insn!error decode_one(u8[:] code, u32 pc)
{
    if (pc >= code.len)
        return err(X64_ERR_TRUNC, "instruction starts past end");
    ...
    return insn;
}

void lift(...)
{
    X64Insn insn = try decode_one(code, pc);
    ...
}
```

### 5.2 错误码号段

在 `diag.c6` 定义（示例，实际以项目 `errbase.def` 为准）：

```c
enum X64Err {
    X64_ERR_TRUNC       = (1 << 27) | (1 << 12) | 1,
    X64_ERR_BAD_ELF     = (1 << 27) | (1 << 12) | 2,
    X64_ERR_BAD_MODRM   = (1 << 27) | (1 << 12) | 3,
    X64_ERR_UNSUPPORTED = (1 << 27) | (1 << 12) | 4,
};
```

新增错误码必须同时加测试（至少覆盖触发路径）。

## 6. 资源管理：`defer` / `errdefer`

- 拿到资源后**下一行**登记清理：
  ```c
  u8 *buf = malloc(n);
  if (!buf) return err(X64_ERR_NOMEM, "malloc");
  defer free(buf);
  ```
- 失败路径的撤销用 `errdefer`：
  ```c
  File *f = open(...);
  if (!f) return err(...);
  errdefer remove(tmp_path);
  defer close(f);
  ```
- `defer` 是**函数帧**语义，LIFO；**不要在循环里登记 per-iteration 资源**（会累积到
  函数退出）。循环内资源用显式 `free` 或每轮独立 helper 函数。
- 不允许 `goto cleanup` 与 `defer` 混用两套清理；统一 `defer`。
- 分配失败必须检查；禁止 `malloc` 后直接解引用。
- 核心路径优先 arena（一次性释放），但 arena 也必须有界；单文件输入上限显式定义。

## 7. 切片、边界与 guest 内存

- 字节序列用 `u8[:]`，不要 `u8*` + 长度两参数（除非是 C 互操作边界）。
- 读取前检查；封装：
  ```c
  bool slice_has(u8[:] s, u64 off, u64 n)
  {
      return off <= s.len && n <= (u64)s.len - off;
  }
  ```
- `foreach` 遍历字节/数组；需要索引时用显式 `u32 i`，不要在循环体里改切片长度。
- guest 线性内存是**不可信、外部可变**的：LLVM IR 中每次 guest load/store 用
  `volatile`；不能在 frontend 里假设 guest 内存内容不变。
- 禁止把 guest 指针直接当宿主指针；所有地址是 guest 地址，经显式映射/边界检查。
- 字符串/命令输出不拼进 shell；路径不拼 `..`；CLI 只接受显式文件。

## 8. 结构体、方法、元组、接口、泛型

- 公共结果用命名结构体；多返回值优先元组，但**超过 2 个字段用结构体**，避免
  `(a,b,c,d)` 难读。
- 方法接收者放第一个参数，类型明确：
  ```c
  u32 X64Insn_len(X64Insn *self) { return self->len; }
  ```
- 需要替换后端/输出（IR 文本、调试 dump、未来二进制）时用 `interface`；
  接口方法保持窄（emit/name/len），不要把所有逻辑塞进 vtable。
- 泛型只在**至少两种实例**且逻辑完全相同时使用；不要为单一类型造模板。
  M0 的 decoder/ELF 不需要泛型。
- `@T` 托管引用仅用于 CLI/工具层；核心 decoder/lifter 用显式所有权，禁止环。
- 禁止在核心路径使用 `spawn`/`async`/`task`；解码/提升必须确定性、可重放。
  如果未来并行 lift 多个函数，先在设计中定义顺序/错误聚合，再实现。

## 9. 风格：注释与文档

- 注释解释“**为什么/语义**”，不逐行翻译代码。
- 每个非显然的指令语义（flags、零扩展、异常）写一行出处/规则。
- 公共函数用简短注释说明：输入、输出、错误、是否分配、是否读 guest。
- 不写“TODO: implement”长期占位；未实现直接返回 `X64_ERR_UNSUPPORTED` 并列在
  `docs/semantics.md` 的覆盖表。
- 代码注释用英文；设计/用户文档用中文（与项目文档一致）。

## 10. LLVM IR 生成规范

- 输出必须是**确定性**文本：同输入 -> 同字节；符号、全局、函数顺序排序。
- 每个 guest 函数一个 `define`；外部符号用 `declare`；命名：
  `x64_<addr>_<sanitized_name>`；`__x64_syscall` 等运行时符号集中在 runtime shim。
- CPU 状态显式：GPR、RIP、RFLAGS、FS/GS 段基址、guest 内存基址/长度；不允许把 guest 寄存器
  直接映射成宿主 LLVM 局部变量后丢失跨指令状态。
- flags 显式建模；至少 ZF/SF/CF/OF；每条影响 flags 的指令更新；`adc/sbb/cmov/setcc/jcc`
  必须读取同一个 flags 模型。
- 32 位写零扩展、8/16 位写保留高位；移位计数掩码、符号扩展逐条实现。
- guest 内存访问 emit `load volatile`/`store volatile`；不要把 guest 数据当 LLVM 常量，
  除非已证明只读且不会被运行时改写。
- 不使用“未定义行为”换取优化；LLVM 优化器不得改变 guest 可观察行为。发现优化器
  闭式化/删除循环时，先修 IR（volatile/opaque），不是改测试。
- 不支持的控制流（间接跳转、跳转表、自修改、动态代码）必须**硬错误**并写地址；
  不允许猜测目标。
- IR 生成器不依赖 LLVM 库；只输出文本；兼容目标由 `clang`/`llvm-as` 验证。

## 11. 测试规范

- 每个模块至少一个 `test "..." { ... }` 块，覆盖正常 + 边界 + 错误。
- 测试断言**具体值/字节/错误码**，不只断言“非空/不崩”。
- 解码器：每个 opcode 的正常/截断/非法 ModRM 用例；随机 fuzz 输入只用于崩溃/越界，
  不能作为唯一正确性证据。
- Lifter：fixture 的 native/qemu/wasm 差分；输出 IR 必须能被 `clang` 编译；
  退出码/标准输出逐字节比较。
- 每个新增 `X64_ERR_*` 都有触发测试；每个不支持指令都有“带地址的硬错误”测试。
- 测试必须可离线复现，不依赖网络；fixture 由脚本用 `gcc -nostdlib -static -no-pie`
  生成，或提交小型二进制并附 sha256/生成命令。
- 运行：
  ```sh
  ./build.sh
  ./tests/run.sh
  /path/to/c6c -test <module tests>
  ```
  末行必须是 `PASS: ...`；失败不能吞。

## 12. 安全与法律边界

- frontend 只读输入文件，**不执行** guest 代码；不映射 guest 为可执行宿主内存。
- 输入大小/段数/符号数/重定位数设上限；拒绝循环/超大表。
- 不实现“绕过授权/反调试/解密”的功能；翻译不改变版权，输出仍受输入许可证约束。
- 第三方代码/许可证必须记录在 `NOTICE`；AGPL 代码（如 McSema）不得复制进本项目。
- 用户必须有权翻译/分发输入二进制；README/CLI 不得暗示“翻译即获得授权”。

## 13. 评审清单（PR/提交前）

- [ ] 新文件有 SPDX + module 路径正确；无循环 import。
- [ ] 所有输入读取有边界检查；无隐式截断/溢出。
- [ ] 所有失败路径返回 `X64_ERR_*`，无 `printf`/`exit`/静默跳过。
- [ ] 资源有 `defer`/`errdefer`；循环内无累积 defer。
- [ ] 新增指令有解码 + lift + 差分测试；不支持的有硬错误测试。
- [ ] IR 确定性、guest 内存 volatile、flags 显式。
- [ ] `c6c -test`、`./tests/run.sh`、`clang` 编译 IR 全部通过。
- [ ] 新/改文件与函数的规模在 §1.3 内；超限已有豁免或拆分计划。
- [ ] 拆分提交只搬家，未夹带行为改动（测试 PASS 行与记录数不变）。
- [ ] 文档/覆盖表更新；没有把“未实现”写成“已支持”。

## 14. 反例（直接拒绝）

```c
/* 反例 1：越界读 + 隐式截断 */
u32 len = *(u32 *)(buf + off);          /* 未检查 off/对齐/长度 */

/* 反例 2：吞错 */
if (!parse()) { /* ignore */ }          /* 调用方不知道失败 */

/* 反例 3：循环里累积 defer */
for (u32 i = 0; i < n; i++) {
    u8 *p = malloc(16);
    defer free(p);                       /* 全部拖到函数退出，峰值泄漏 */
}

/* 反例 4：伪语义 */
if (op == 0x0f) return 0;                /* 未知 opcode 静默当 NOP */
```

违反以上规范不是风格问题，而是正确性/安全问题；评审应直接打回。

## 15. c6c 0.6.7 已知问题（实测，含规避写法）

以下都是在本项目里真跑出来的，不是传闻；踩到时照“规避”列写，并在提交说明里
注明，别改测试去迁就编译器。

| 现象 | 触发 | 规避 |
| --- | --- | --- |
| 段错误（`rep movsb` 读空指针） | `T v = try f();` 且 `f` 返回**聚合**（结构体）并走错误路径 | 可失败函数用**出参 + `T!error`**：`static void!error parse_into(Elf *e, u8[:] img)`；不要 `Elf!error load()` |
| 解析错误 `'!error' requires a function declarator` | 可失败函数返回**枚举**：`Ee!error f()` | 可失败函数只能返回 `void` 或非枚举标量；错误码只作为 `err(id, …)` 的第一参数 |
| `x /= 10` 在 `0xffffffffffffffff` 上得 0 | 无符号类型用复合赋值 `/=`, `%=` | 写成 `x = x / 10;`（`%` 无此问题） |
| `'catch' body must end with 'return', 'err()' or 'goto'` | `catch` 块末句不是三者之一（`void` 函数也一样） | `catch ex { … return err(...); }` 或 `catch ex { return 0; }` |
| `顶层声明缺名字` | `module x;` 用了不带点的模块名 | 模块名必须等于路径：`module x64.elf;` |
| f-string 里写枚举成员报错 | `f"{E3.OK3}"` | 先赋给局部变量再插值：`int a = (int)OK3;` |
| `-o` 指向目录时静默建目录 | `c6c -o build/dir/ file.c6` | `-o` 一律给文件名；脚本里用绝对文件名 |
| `-test` 注册表满（512 项） | `import` 会文本重放依赖闭包的 `test` 块；一条命令装下的测试块超过 512 | 本仓库用 8 文件命令 `c6c -I src -test src/x64/*.c6`（484 test(s)）；新增 import 或测试块前先重新核对注册数，`tests/run.sh` 用 `grep -c '^PASS:'` 核对没有漏跑 |

新增的规避必须同时写进本节和 `docs/design.md` §8.1，避免下一个人再花一次时间。

## 16. IR 文本发射的两个写法

- **一条 IR 语句 = 一次 `line()`**：`line()` 一定补换行，把一条 `add` 拆成两次
  `line()` 会变成两条语句。需要分段（例如控制在 100 列内）时用
  `ir.put(buf, "前半")` + `line(buf, "后半")`，两段拼起来仍是**同一行**。
- **同一行里的多个片段走 `x64.ir.ref_*` 环**：`ref_tmp/ref_u64/ref_ty/ref_label`
  返回 16 槽环形缓冲里的 `char*`，所以 `f"…{ref_tmp(a)}…{ref_tmp(b)}…"` 不会
  互相覆盖；但**不要跨过十几次 `ref_*` 调用后再用旧指针**，也不要把它存进
  结构体。需要长期持有就当场 `strcpy` 到调用方缓冲。
