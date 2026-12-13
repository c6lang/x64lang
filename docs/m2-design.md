# M2 设计 — 多模块 / DSO 与静态已知动态加载

> 状态：设计定稿，实施前冻结接口。本文是 M2 的工程契约：先定形状与验收，再拆任务。
> 上位文档：`docs/roadmap.md`（M2 范围与验收）、`docs/m1-design.md`（M1 契约）、
> `docs/semantics.md`（逐条语义）、`docs/coding-style.md`（强制规范）。
> 执行清单进 `TODO.md` 的 M2 段；本文只覆盖 M2，M3 的运行时服务、解释器回退、
> 真实 `ld.so` 行为都不在范围内；TLS 的通用动态部分也不在范围内，静态子集见 §13。

阅读顺序（给实施者）：§0 定边界 → §3 定地址布局 → §4/§5 定解析与重定位 →
§6 定控制流 → §10 直接按任务卡开工；§11/§12 是验收与风险。

## 0. 范围、验收与一句话架构

### 0.1 一句话架构

**一个程序 = N 个模块（主程序 + DSO），全部在提升期已知。** 每个模块一个客户机
映像窗口；符号解析、重定位、GOT 槽内容、`init_array` 列表都在提升期算完并写进
同一份 LLVM IR。运行时只剩三件事：把映像复制进客户机内存、按表应用数据重定位、
用 `switch` 把间接目标派发到已提升函数。**M2 没有运行时提升，也没有解释器。**

这意味着三个必须写清楚的推论：

1. **输出是一个 LLVM 模块**，不是“每个 DSO 一个 `.ll` 再 `llvm-link`”。理由见
   §2.5：`%x64.state`、客户机窗口、`@_start`、dispatcher 都只有一份，按 DSO 拆分
   只会在链接期重新引入同一批全局符号冲突，M2 不付这个成本。
2. **`dlopen` 能打开的库是闭集**：命令行为每个候选库给了 `--lib`，它在提升期被
   提升并映射；运行期 `dlopen` 只是“切换标志 + 跑构造器”。任意新 `.so` 的运行时
   加载需要运行时提升或解释器，M2 不做（§8 逐条说明）。
3. **指令字节的自修改在 M2 里是硬失败**，不是“尽力而为”。GOT/函数指针这类
   **数据驱动**的动态派发是完全支持的（§9.4）；改写代码字节则会得到带地址的
   诊断（§9），checkpoint 重提升协议留给 M3。

### 0.2 与 M1 的关系

- M1 的“按可达集提升”“四窗口地址模型”“`x64_addr(addr,width)`”“一个静态
  ET_EXEC/ET_DYN”“`PASS: x64lang M1`”全部保留，M2 只是把它们扩成 N 个模块。
- 单模块输入（没有任何 DSO，也没有 `--lib`）仍走 M1 路径：函数名保持
  `@x64_<addr>_<name>`，`@x64_mem` 仍是主映像全局。**M2 不承诺 `.ll` 与 M1
  逐字节相同**（新增了 `@x64_apply_relocs`、`@__x64_call`、`@x64_store_addr`），
  但 M1 的全部断言（名字形状、volatile 访存、`@x64_addr` 签名、`@_start` 导出、
  trap 退出码）必须继续成立。
- 错误码段规则不变（`docs/design.md` §6）：**只追加，不插队**。特别是
  `src/x64/machine.c6` 的 `BAD_SYM = 12` 被 `src/x64/lift.c6` 的测试
  （`mach_bad == mach_oom + 11`）钉住，M2 的新错误码必须从 13 开始追加。

### 0.3 验收（roadmap 的 M2 条目，逐条对应）

| roadmap 验收 | M2 的落地方式 | 测试腿 |
| --- | --- | --- |
| `libadd.so` + `ET_DYN` 主程序，退出码等于原生 | 静态已知多模块：`--lib` 或 `--lib-path` 解析 `DT_NEEDED` | §11 L2–L5 |
| IR 里出现对另一个模块 `define` 的直接 `call` | PLT32/PC32 重定位在提升期解析成跨模块直接调用 | §11 L4 |
| 重定位错误（指向不存在符号）是硬错误并给符号名与地址 | `x64.link` 的 `UNDEF`，消息含模块、符号、类型、偏移 | §11 L12 |
| `dlopen` 后调用被加载库函数 | 预提升库 + 句柄/引用计数 + 局部作用域 | §11 L7 |
| 函数指针间接调用 | GLOB_DAT/64 数据重定位 + `@__x64_call` 分派表 | §11 L6 |
| 自修改代码 | 写可执行窗口 → 带地址诊断（§9 说明为什么不是“执行补丁”） | §11 L8–L9 |
| 末行 `PASS: x64lang M2` | §11.5 | L1–L14 |

### 0.4 明确不做（写进 `docs/semantics.md` 的覆盖表）

- 运行时提升任意新 `.so`；卸载后重新加载；JIT；解释执行回退；增量重提升。
- TLS 的通用动态部分（`R_X86_64_TLSGD/TLSLD`、`TLSDESC`、`__tls_get_addr`、
  每线程 DTV）、线程、信号、`fork`；静态 TLS 在 §13 的范围内。
- IFUNC（`STT_GNU_IFUNC`、`R_X86_64_IRELATIVE`）、版本化符号选择、`DT_REL`、
  `DT_TEXTREL`、`DT_FILTER`/`DT_AUXILIARY`。（`DT_SYMBOLIC`/`DF_SYMBOLIC` 曾在
  这一列；S6j 起改为**建模**——链接期“自优先”由 `x64.link` 实现，见 §1.5、§4.2
  与 `docs/x64lang-direct-d3-plan.md` §9f.16。）
- `PT_GNU_RELRO` 的页保护（GOT 仍是普通可写客户机内存）、`mprotect`。
- 真实 libc：M2 的“程序”是自包含二进制 + 本文夹具；`libc.so.6` 出现在
  `DT_NEEDED` 时会在符号解析处报缺失符号，不假装能跑。
- CS/SS/DS/ES 段前缀/16 位操作数/SSE 等 M1 未覆盖的指令子集不因 M2 而扩大；只加
  `ff /2`、`ff /4`（§6.3）。

### 0.5 与 `docs/design.md` §7 的差异（M2-9 负责同步原文）

`docs/design.md` 是 M0 时代写的目标形态，M2 落地时有三处必须改口径。列在这里，
免得实施者以为是漏掉的设计：

| design.md 的说法 | M2 的做法 | 理由 |
| --- | --- | --- |
| 一个 DSO = 一个 LLVM 模块 | 一个程序 = 一个 LLVM 模块 | §2.5：`%x64.state`/窗口/`_start`/dispatcher 只有一份 |
| PLT stub 提升成“读 GOT → 间接跳转”的块 | 不提升 PLT，`call foo@plt` 直接解析成对定义的调用 | §6.2：resolver 协议在 AOT 里没有对应物 |
| 未知间接目标进解释器回退 | 一律 trap（reason 4） | §6.4/§9.1：M2 没有解释器，假回退会伪造语义 |
| `__x64_dlopen` 失败返回负 errno | 返回 0（NULL），错误走 `dlerror` | §8.4：没有 TLS 就没有每个线程独立的 errno |
| （未规定提升范围） | 导出 + 可达 + `--lift-all` | §4.6：AOT 必须显式定义“哪些函数存在” |

GOT 的**数据形状**仍然保留（`docs/design.md` §7.2 的那半句成立），只是 PLT 的
**代码形状**不保留。

## 1. ELF 与动态段：`x64.elf` 的扩展

### 1.1 解析目标

`x64.elf` 负责“把文件里的动态链接元数据读成有界结构”，不做解析策略（谁依赖谁、
哪个符号赢、放在哪个地址，都是 `x64.link` 的事）。

新增输入面：

- `PT_DYNAMIC` 段 → `DT_*` 数组（16 字节一项，`DT_NULL` 终止）；
- `.dynsym`（`SHT_DYNSYM`）与 `.dynstr`（`SHT_STRTAB`）：**保留原始下标**；
- 重定位表：`DT_RELA`/`DT_RELASZ`/`DT_RELAENT` 与
  `DT_JMPREL`/`DT_PLTRELSZ`/`DT_PLTREL`；
- `DT_NEEDED`、`DT_SONAME`、`DT_RPATH`/`DT_RUNPATH`、`DT_FLAGS`/`DT_FLAGS_1`、
  `DT_RELACOUNT`/`DT_RELCOUNT`、`DT_PLTGOT`、`DT_INIT`/`DT_FINI`、
  `DT_INIT_ARRAY`/`DT_INIT_ARRAYSZ`、`DT_FINI_ARRAY`/`DT_FINI_ARRAYSZ`。

两个容易踩的实现要点：

1. **`DT_*` 里的地址是虚拟地址，翻译必须走 `PT_LOAD`**，不能只靠节头。剥离过的
   `.so` 仍可能有节头，但 ELF 只保证程序头；新增
   `u64!error vaddr_to_file(Elf *e, u64 vaddr, u64 size)`，遍历 `PT_LOAD`
   的 `[p_vaddr, p_vaddr + p_filesz)`，命中后返回 `p_offset + (vaddr - p_vaddr)`，
   未命中给 `RELOC`/`DYN_TAG` 错误（带地址）。
2. **`.dynsym` 不能排序、不能丢弃 `SHN_UNDEF`**。重定位的 `r_sym` 是原始下标；
   现有的 `parse_syms` 会丢掉未定义符号并按 `st_value` 排序——那是“提升用符号表”
   的正确行为，但不是 dynsym 的行为。M2 必须新增一张**原样**的 `dynsyms` 表，
   与 `syms` 并存（`syms` 的语义和 M1 完全不变）。

### 1.2 新结构与字段

```c
enum DynConst {
    DYN_MAX = 512,          /* PT_DYNAMIC 条目上限 */
    NEEDED_MAX = 16,        /* 单个模块的 DT_NEEDED 上限 */
    RELOC_MAX = 8192,       /* 单个模块的 RELA 条目上限 */
    EXPORT_MAX = 16384,     /* 全程序导出符号上限（dlsym 表） */
};

struct Dynamic {
    u64 needed[NEEDED_MAX];     /* 指向 dynstr 的偏移 */
    u32 nneeded;
    u64 symtab, strtab, strsz, syment;
    u64 rela, relasz, relaent;
    u64 jmprel, pltrelsz, pltrel;   /* DT_PLTREL 必须是 DT_RELA */
    u64 pltgot;
    u64 init, fini;
    u64 init_array, init_arraysz;
    u64 fini_array, fini_arraysz;
    u64 soname, rpath, runpath;     /* dynstr 偏移，0 表示没有 */
    u64 flags, flags1;
    u64 relacount, relcount;
    u64 hash, gnu_hash;             /* 只记录，M2 不用（§4.5） */
    bool has_rel;                   /* DT_REL：拒绝 */
    bool has_relr;                  /* DT_RELR：解码成 RELATIVE 行（§1.5） */
    bool has_textrel;               /* DT_TEXTREL / DF_TEXTREL：拒绝 */
    bool has_symbolic;              /* DT_SYMBOLIC / DF_SYMBOLIC：记录（S6j） */
};

struct Reloc {
    u64 offset;     /* r_offset，模块链接期虚拟地址 */
    u64 sym;        /* r_sym，dynsyms 下标；RELATIVE 时为 0 */
    u32 type;       /* R_X86_64_* */
    i64 addend;     /* RELA 显式 addend */
    bool plt;       /* true = 来自 DT_JMPREL */
};
```

`struct Elf` 追加字段（不动既有字段，保持 M1 初始化形状）：

```c
    Dynamic dyn;
    bool has_dyn;
    Symbol *dynsyms;        /* 原样下标，含 SHN_UNDEF 与空符号 */
    u32 ndynsym;
    Reloc *relocs;
    u32 nreloc;
```

### 1.3 新函数（全部可失败用出参 + `T!error`）

```c
static void!error parse_dynamic(Elf *e);          /* parse_into 末尾调用 */
static void!error parse_dynsym(Elf *e);           /* 总是尝试，失败仅在需要时上报 */
static void!error parse_relocs(Elf *e);

bool has_dynamic(Elf *e);
Dynamic *dynamic(Elf *e);                         /* 0 = 没有 PT_DYNAMIC */
Symbol *dynsym_at(Elf *e, u64 idx);               /* 越界返回 0 */
u32 ndynsym(Elf *e);
char!error *dynstr_at(Elf *e, u64 off);           /* 有界、必须 NUL 终止 */
u8[:] dynstr_bytes(Elf *e);
Reloc *reloc_table(Elf *e);
u32 nreloc(Elf *e);
u64!error vaddr_to_file(Elf *e, u64 vaddr, u64 size);
```

边界与形状检查（每条失败都有独立错误码或明确文本）：

- `p_filesz % 16 != 0` → `DYNAMIC`；条目数 > `DYN_MAX` → `TOO_MANY`；
- `DT_NULL` 之前没有终止符（读到段尾仍未终止）→ `DYNAMIC`；
- `DT_SYMENT != 24`、`DT_RELAENT != 24`、`DT_PLTREL != DT_RELA` → `DYN_TAG`；
- `DT_RELASZ % 24 != 0` 或 `DT_PLTRELSZ % 24 != 0` → `RELOC`；
- 重定位条数 > `RELOC_MAX` → `TOO_MANY`；
- `DT_NEEDED` 数 > `NEEDED_MAX` → `NEEDED`；
- 每条 `r_offset` 必须落在 `[image_base, image_base + image_size)`，否则
  `RELOC`（这是**有界性**检查；语义检查在 `x64.link`）；
- 有 `DT_SYMTAB` 就必须有 `DT_STRTAB` + `DT_STRSZ`，否则 `DYN_TAG`；
- `DT_JMPREL` 存在时 `DT_PLTRELSZ` 必须存在，反之亦然。

### 1.4 `DT_*` 支持矩阵

| tag | 值 | M2 处理 |
| --- | --- | --- |
| `DT_NULL` | 0 | 终止 |
| `DT_NEEDED` | 1 | 解析依赖（§2.3） |
| `DT_PLTRELSZ` | 2 | `.rela.plt` 字节数 |
| `DT_PLTGOT` | 3 | 记录；校验落在映像内 |
| `DT_HASH` | 4 | 记录，不用 |
| `DT_STRTAB`/`DT_STRSZ` | 5/10 | dynstr 定位与上限 |
| `DT_SYMTAB`/`DT_SYMENT` | 6/11 | dynsym 定位，`syment == 24` |
| `DT_RELA`/`DT_RELASZ`/`DT_RELAENT` | 7/8/9 | `.rela.dyn` |
| `DT_INIT`/`DT_FINI` | 12/13 | 单个函数指针，§7.2 |
| `DT_SONAME` | 14 | 模块名（缺失时用 basename） |
| `DT_RPATH`/`DT_RUNPATH` | 15/29 | 只支持字面 `$ORIGIN` 前缀（§2.3） |
| `DT_SYMBOLIC` | 16 | 记录；链接期“自优先”由 `x64.link` 建模（S6j，§1.5/§4.2） |
| `DT_REL` 等 | 17–19 | 拒绝：`DT_REL is not supported` |
| `DT_PLTREL` | 20 | 必须是 `DT_RELA` |
| `DT_TEXTREL` | 22 | 拒绝（代码页永不改写） |
| `DT_JMPREL` | 23 | `.rela.plt` |
| `DT_BIND_NOW` | 24 | 接受（M2 本来就是立即绑定） |
| `DT_INIT_ARRAY`/`DT_INIT_ARRAYSZ` | 25/27 | §7 |
| `DT_FINI_ARRAY`/`DT_FINI_ARRAYSZ` | 26/28 | §7 |
| `DT_FLAGS` | 30 | 只看 `DF_TEXTREL`/`DF_SYMBOLIC` |
| `DT_PREINIT_ARRAY`/`SZ` | 32/33 | 拒绝（只对主程序合法，M2 不需要） |
| `DT_RELRSZ`/`DT_RELR`/`DT_RELRENT` | 35/36/37 | 解码成 `R_X86_64_RELATIVE` 行（§1.5） |
| `DT_GNU_HASH` | `0x6ffffef5` | 记录，不用（§4.5） |
| `DT_SYMTAB_SHNDX` | 34 | 拒绝（需要辅助节表） |
| `DT_FLAGS_1` | `0x6ffffffb` | 记录；`DF_1_NOW` 接受，其余忽略 |
| `DT_RELACOUNT`/`DT_RELCOUNT` | `0x6ffffff9/fa` | 记录，只作统计 |
| `DT_VERSYM`/`DT_VERNEED*`/`DT_VERDEF*` | … | 解析但不使用（§1.5） |

### 1.5 明确不支持，以及要给的错误文本

- **`DT_RELR`**（新版 binutils 默认 `-z pack-relative-relocs`）：**支持**。地址字
  （bit 0 清）给一个槽并把游标移到它之后，bitmap 字（bit 0 置）给
  `where + 8*(bit-1)` 的每个置位槽并把游标移过 63 槽块；每个槽在文件映像里已经
  存着 `base + addend`，所以直接成为一条 `R_X86_64_RELATIVE` 行，追加在
  `.rela.dyn`/`.rela.plt` 之后，并计入 `--stats relocs=`。只有**畸形的表**是
  硬错误：`DT_RELRENT` 不是 8、`DT_RELRSZ` 不是 8 的倍数、`DT_RELR` 与
  `DT_RELRSZ` 只出现一个、表不被 `PT_LOAD` 覆盖、bitmap 先于任何地址字
  （`DT_RELR starts with a bitmap word`）、槽落在装载映像之外
  （`DT_RELR slot is outside the loadable image`）。
- **`DT_REL`**：x86-64 Linux 用 RELA；REL 直接拒绝。
- **`DT_TEXTREL`/`DF_TEXTREL`**：M2 不写可执行页（§9），文本重定位没有落点。
- **`DT_SYMBOLIC`/`DF_SYMBOLIC`**：**支持**（S6j）。它是一条*查找序*规则，不是表
  形状：带标签的模块在搜索全局作用域之前先搜自己。所以“哪一处定义赢”是链接期
  决定，`x64.link` 在 `lk_symbol` 里按 `Module.symbolic` 建模，和“预载但不在全局
  作用域”共用同一条 `lk_own_global` 路径（§4.2）。直连后端不发布符号表，这条规则
  就是它对外可观测的全部，因此完全兑现。唯一不能复现的是**运行期**
  `dlsym(RTLD_DEFAULT, name)` 由*调用者*所在的模块决定答案（glibc 按调用者作用域
  解析；实测：从带标签的 DSO 内部 dlsym 得到它自己的 `foo`，同一调用从 main 发出
  得到全局那一个）。IR 链的 `@x64_sym_*` 表按 (name, module) 排序、与调用者无关，
  表达不了这条，于是在那一对 (模块, 符号) 上**按名字拒绝**，而不是按全局序给出
  一个错答案。标签存在但两序答案处处相同（node 闭包里五个带标签模块全部如此，
  因为 ld 的 `-Bsymbolic` 已静态绑定、没有自指重定位残留）时，运行期那半边是惰性的。
- **版本化符号**：只解析 `.gnu.version` 的存在性（`DT_VERSYM`），**按无版本名匹配**。
  同名不同版本的符号在 M2 里等价；夹具不使用版本化依赖。
- **IFUNC**：`STT_GNU_IFUNC` 与 `R_X86_64_IRELATIVE` 在 `x64.link` 处硬错误
  （带符号名与地址）。
- **TLS**：静态 TLS 由 §13 在提升期一次排布；`TPOFF64`/`GOTTPOFF`/`DTPMOD64`/
  `DTPOFF64` 解析出值，`TLSGD`/`TLSLD`/`DTPOFF32`/`TPOFF32`/`TLSDESC` 家族仍
  `unsupported relocation <NAME> at 0x… (…)` 硬错误。
- **`PT_GNU_RELRO`**：只记录，不做页保护；GOT 在运行期仍可写（这也是 §9.4 的
  动态派发能工作的原因之一）。
- **`.gnu.hash`/`.hash`**：M2 **不用**。我们在提升期拥有全部符号表，`dlsym`
  查的是自己发射的有序导出表（§4.5），不需要按 ELF 哈希表查文件。也就是说
  `DT_GNU_HASH` 的存在与否不影响 M2；哈希表是“只有文件、没有运行时符号表”的
  loader 才需要的优化。
- **`-z now` / full RELRO / `DF_BIND_NOW`**：接受，因为 M2 就是立即绑定。

### 1.6 `x64.elf` 与 `x64.link` 的分界

| 关注点 | 归属 |
| --- | --- |
| `DT_*` 解析、dynsym/dynstr、重定位表、地址→文件偏移 | `x64.elf` |
| 模块图、依赖搜索、基址分配、符号解析、COPY 尺寸、重定位值计算 | `x64.link` |
| IR 文本、访问函数与 dispatcher 发射 | `x64.machine`/`x64.lower`/`x64.lift` |

## 2. CLI 与输入模型

### 2.1 命令行

```text
x64lang <exe> -o <out.ll> [--lib PATH]... [--lib-path DIR]...
        [--lift-all] [--dump-ir] [--dump-symbols] [--stats]
x64lang --version          # x64lang 0.3.0-m2
```

- **恰好一个位置参数**：主程序。所有 DSO 一律用 `--lib`（显式文件）或
  `--lib-path`（搜索目录）给出；不接受第二个位置参数，避免“谁是主程序”的歧义。
- `--lib PATH` 可重复。它有两个身份：若某个 `DT_NEEDED` 字符串解析到它，它就是
  依赖（启动即初始化）；否则它是 **dlopen 候选**（映像启动即复制，但构造器与
  符号可见性要等 `dlopen`）。
- `--lib-path DIR` 可重复，按命令行顺序参与搜索；M2 **不读** `LD_LIBRARY_PATH`、
  不扫目录、不看 `ldconfig` 缓存——确定性优先。
- `--lift-all`：把每个模块 `.symtab` 里的所有有长度 `STT_FUNC` 都当种子（M2 的
  默认只提升“导出函数 + 可达 + 重定位指向的函数”，见 §4.6）。
- `--dump-ir`/`--stats`/`--dump-symbols` 沿用 M1；多模块下 `--dump-symbols` 每行
  前缀 `[<module>]`，`--stats` 追加 `modules=N relocs=R exports=E dispatcher=D`。

### 2.2 模块编号与顺序（确定性来源）

1. **模块 0 = 主程序**（唯一位置参数）。
2. 从模块 0 开始 **BFS**：按当前模块 `DT_NEEDED` 的**文件顺序**逐个解析，命中新
   文件就追加为下一个模块 id 并入队。
3. BFS 结束后，命令行上未被命中的 `--lib` 按**命令行顺序**追加，并对它们递归做
   同样的 BFS（它们的 `DT_NEEDED` 也要解析）。
4. 模块 id 一旦分配不再变化。函数/全局的 IR 名字由 id 决定（§4.4），所以同一
   `(主程序, --lib 列表, 文件内容)` 永远得到同一份 IR。

### 2.3 `DT_NEEDED` 搜索算法

对模块 `M` 的每个 `DT_NEEDED` 字符串 `S`，按下列顺序取第一个存在的文件：

1. 某个 `--lib` 的文件满足：路径字符串 == `S`；或它的 `DT_SONAME` == `S`；
   或它的 basename == `S`（三者按此优先级，且 `--lib` 之间按命令行顺序）。
2. 每个 `--lib-path DIR`（命令行顺序）：`DIR/S`。
3. 引用者 `M` 自己的目录下的 `S`（等价于 `$ORIGIN`）。
4. `DT_RPATH`/`DT_RUNPATH` 里以字面 `$ORIGIN` 开头的项（把 `$ORIGIN` 替换成
   `M` 的目录）；其它形式的 RPATH **不支持**（不猜 `$LIB`/`$PLATFORM`）。

找不到 = 硬错误（不是警告）：

```text
x64lang: build/fixtures/m2/main_add: DT_NEEDED 'libadd.so' of 'main_add'
         not found (searched: --lib, --lib-path, $ORIGIN)
```

（实际是一行；这里折行只是排版。）

### 2.4 重复、冲突、缺失

| 情况 | 行为 |
| --- | --- |
| 同一文件被 `--lib` 给两次（解析后路径相同） | 只加载一次；`--stats` 里 `modules_dup` 计数 +1，不打印 |
| 两个不同文件声明同一个 `DT_SONAME` | 硬错误：`two inputs claim SONAME 'libadd.so': '<a>' and '<b>'` |
| 两个 `DT_NEEDED` 解析到同一模块 | 一个模块，两条依赖边 |
| `DT_NEEDED` 找不到 | 硬错误，含 `S`、引用模块名、搜索位置 |
| `--lib` 的文件不是 `ET_DYN`（`ET_EXEC` 不能当 DSO） | 硬错误 |
| 模块数 > `MODULE_MAX`(16) | 硬错误：`more than 16 modules (MODULE_MAX)` |
| 依赖成环 | 允许（ELF 允许）；初始化顺序用 §7.1 的“访问即标记”后序，确定 |

### 2.5 输出形状：一个 LLVM 模块

单文件输出的固定段落顺序（同一输入必然同字节）：

```text
; x64lang M2 -- program: <exe>; modules: <name>@0x<base> ...
%x64.state = type { [16 x i64], i64, i64, i64, i64,
                    [16 x i128], [8 x i128], i64, i64, i64 }
                          ; + fs_base, gs_base, xmm[16], x87 (8 i128 + 3 words)
@x64_mem / @x64_mod_<n> / @x64_stack / @x64_heap / @x64_mmap / @x64_rt
@x64_<窗口>_base/_size（i64 全局）+ @x64_mod_count/@x64_mod_base[]/@x64_mod_size[]
@x64_mod_names[]/@x64_mod_soname[]/@x64_mod_preload[]
@x64_sym_*（导出符号表，供 dlsym）
@x64_img_<m>_<seg>
declare ...（运行时符号）
define ptr @x64_addr(...) / ptr @x64_store_addr(...) / void @x64_check_range(...)
define void @x64_load_image()
define void @x64_apply_relocs()
define void @__x64_call(i64, ptr) + @__x64_rt_<name>(ptr) + @x64_init_module(i64)
每个提升函数（模块 id 升序，模块内地址升序）
define i64 @_start()
```

为什么不分模块输出：`%x64.state` 类型、四/五个窗口、`@_start`、dispatcher 都只有
一份。若按 DSO 拆 `.ll`，就必须引入 `llvm-link`、把窗口所有者单独拆出去、再让
链接器消除重复全局；M2 拿不到任何收益。`docs/design.md` §7.1 的“一个 DSO 一个
LLVM 模块”在 M2 被本条替代，由 M2-9 在 `docs/design.md` 里标注“M2 起改为单模块”。

## 3. 加载期内存布局

### 3.1 窗口表（M1 四窗口 + 模块窗口 + rt 窗口）

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image（模块 0） | 主程序 `image_base`（ET_EXEC `0x400000`；ET_DYN 见 §3.2） | ≤ 16 MiB | 主程序 `PT_LOAD` |
| module（模块 1..n） | `MODULE_BASE + id * MODULE_SLOT`（id 从 1 起；主程序 ET_DYN 占第 0 槽） | `image_size` ≤ 16 MiB | 每个 DSO 一个独立全局 |
| stack | `x64.machine.stack_base()`（`0x7fffff010000`） | 8 MiB | guest `rsp` |
| heap | `0x04000000` | 4 MiB | `brk` |
| mmap | `0x05000000` | 16 MiB | 匿名映射 bump |
| **rt**（新） | `0x06000000` | 64 KiB | runtime 与客户机共享的小数据区（§3.6） |

```c
enum Layout {
    MODULE_MAX = 16,
    MODULE_BASE = 0x10000000,     /* 256 MiB */
    MODULE_SLOT = 0x01000000,     /* 16 MiB，等于 IMAGE_MAX(16 MiB)，一槽一映像 */
    RT_BASE = 0x06000000,
    RT_SIZE = 65536,
    RT_TRAMP_OFF = 0x1000,        /* trampoline 区起点 */
    RT_TRAMP_STRIDE = 16,
    RT_DLERROR_OFF = 0x2000,      /* dlerror 字符串缓冲 */
};
```

模块槽区间 `[0x10000000, 0x20000000)` 与 heap/mmap/rt/stack 均不重叠；主程序
ET_EXEC 在 `0x400000` 附近也不会撞上。`MODULE_BASE` 与 `RT_BASE` 都能放进
32 位 `enum`（c6c 枚举是 32 位），超过 32 位的地址（如 stack base）继续用函数。

### 3.2 基址分配

对每个模块按 id 顺序：

1. `ET_EXEC` **只允许主程序**：基址 = 链接期 `image_base`（不能重定位），必须页对齐；
   `DT_NEEDED`/`--lib` 里出现 `ET_EXEC` 就是硬错误（`'x' is ET_EXEC, not a DSO`）。
2. `ET_DYN` 模块：基址 = 分配器给出的槽。分配器从 `MODULE_BASE` 起，每个新模块
   取当前槽并前进 `MODULE_SLOT`；主程序是 ET_DYN 时占第 0 槽
   （`0x10000000`），DSO 从 `0x11000000` 起。**忽略 ELF 的 `p_vaddr` 为零的
   偏好基址**，也**不做 ASLR**：确定性是 M2 的验收要求。
3. 任何模块的 `[base, base + image_size)` 与已分配模块、heap/mmap/rt/stack、
   主程序映像相交 → 硬错误：
   `module 'libadd.so' at 0x0000000001100000 overlaps module 'main_add' at 0x...`。
4. 绝对值换算统一用
   `abs(vaddr) = base + (vaddr - elf->image_base)`；对 `SHN_ABS` 符号例外
   （§4.2）。

### 3.3 映像复制

沿用 M1 的 `@x64_load_image`，只是变成“每个模块一遍”：

- 每个 `PT_LOAD`（`p_filesz != 0`）对应一个 `@x64_img_<m>_<seg>` 私有常量；
- `getelementptr [<image_size> x i8], ptr @x64_mod_<m>, i64 0, i64 <dst>` +
  `llvm.memcpy`，`dst = p_vaddr - image_base`；
- `p_memsz > p_filesz` 的尾部（bss）不用写：全局初值就是零；
- 所有模块复制完再跑 `@x64_apply_relocs`（顺序不能反，否则 GOT 补丁会被初值覆盖）。

### 3.4 GOT/PLT 在客户机内存里的位置

**不新开 GOT 窗口。** 每个模块的 `.got`/`.got.plt` 本来就在它自己的 `PT_LOAD`
（RW 段）里，`DT_PLTGOT` 与 `r_offset` 都指向那里。所以：

- 映像复制把 GOT 的初值（链接器写进去的 `PLT+6`、`_DYNAMIC` 等）带进客户机内存；
- `@x64_apply_relocs` 按 `DT_RELA`/`DT_JMPREL` 覆写对应槽位（§5）；
- 运行期读 GOT 槽就是普通 `load volatile`，没有额外窗口。

**PLT 代码不提升**（决策与理由见 §6.2）：`.plt` 的字节会随映像复制进来，但没有任何
客户机代码跳进去——所有 `call foo@plt` 都在提升期解析成对目标模块 `define` 的
直接调用。所以“GOT/PLT 作为客户机数据区的一部分分配”在 M2 的准确含义是：
**GOT 槽是真实的客户机内存，PLT stub 只是死字节**。

### 3.5 `@x64_addr` 的扩展与新增的 `@x64_store_addr`

`@x64_addr(i64 %addr, i64 %width)` 的窗口链按固定顺序展开：

```text
模块 0（@x64_mem）→ 模块 1..n（@x64_mod_<n>，id 升序）
→ stack → heap → mmap → rt → 失败
```

单模块输入的窗口顺序与 M1 完全一致（image, stack, heap, mmap），rt 追加在最后，
所以 M1 的 `ok0/w1/...` 标签序列不变。每个窗口的判定继续用
“先 `sub base`、再 `icmp ule`”的无符号写法，避免 `addr + width` 溢出。

**每个客户机 store 都改走 `@x64_store_addr`**（SMC 检查，§9.3）：

```llvm
define ptr @x64_store_addr(ptr %st, i64 %addr, i64 %width) {
entry:
  ; 每个模块的每个 PF_X 段各一个检查块，串成一条链：
  ;   check0 →(命中) smc0 ；否则 check1 →(命中) smc1 ；… → via_addr
  %off = sub i64 %addr, 268435456        ; 0x10000000 = 模块 0 的基址
  %hit = icmp ule i64 %off, 8388607      ; 真实判定还要组合 width 的边界
  br i1 %hit, label %smc0, label %via_addr
smc0:
  %rip = getelementptr %x64.state, ptr %st, i32 0, i32 1
  %r   = load i64, ptr %rip
  call void @__x64_smc(i64 %r, i64 %addr, i64 %width)
  unreachable
via_addr:
  %p = call ptr @x64_addr(i64 %addr, i64 %width)
  ret ptr %p
}
```

`@x64_load_image`/`@x64_apply_relocs` 的写不经过它（loader 写是合法的），见 §9.3。

### 3.6 runtime 数据窗口 `@x64_rt` 与元数据

`@x64_rt` 是专门留给 runtime 的一块客户机可寻址内存，布局固定：

| 偏移 | 大小 | 内容 |
| --- | --- | --- |
| `0x0000` | 4 KiB | 保留（零） |
| `0x1000` | 16 B × k（k ≤ 4） | runtime trampoline 的“客户机地址”（不映射代码，§6.5） |
| `0x2000` | 4 KiB | `dlerror()` 字符串缓冲（runtime 写，guest 读） |
| `0x3000` | 剩余 | 保留给 M3 的 `argv`/`env` |

`dlerror()` 返回 `x64_rt_base + RT_DLERROR_OFF`，这个地址落在窗口内，客户机
`printf("%s", dlerror())` 能正常读。trampoline 地址同理放在窗口内，客户机把它当
数据读只会读到零，不会 trap。

模块元数据用“宿主侧指针数组”暴露给 runtime（由 wasm-ld 做链接期重定位，不属于
客户机重定位）：

```llvm
@x64_mod_count = global i64 3, align 8
@x64_mod_name_0 = private unnamed_addr constant [9 x i8] c"main_add\00", align 1
@x64_mod_names = global [3 x ptr] [ptr @x64_mod_name_0, ...], align 8
@x64_mod_soname = global [3 x ptr] [...]
@x64_mod_base = global [3 x i64] [...]
@x64_mod_size = global [3 x i64] [...]
@x64_mod_preload = global [3 x i64] [...]      ; 1 = 只经 --lib 给出
```

`x64_runtime.c` 声明 `extern unsigned long long x64_mod_count;`、
`extern const char *x64_mod_names[];` 等；类型一律 64 位整型，不用 `long`
（wasm32 上 `long` 是 32 位，`docs/semantics.md` §9 已记录这个坑）。

## 4. 符号解析

### 4.1 作用域

- **全局作用域**（装载期）：模块 0，然后 `DT_NEEDED` BFS 顺序，最后是 dlopen 时
  用 `RTLD_GLOBAL` 加入的模块（运行期追加）。
- **模块局部作用域**：`STB_LOCAL`、`STV_HIDDEN` 的定义只在定义它的模块内可见；
  `STV_PROTECTED` 的定义**导出但不可被抢占**（永远绑定自己）；`--lib` 预载但未被
  `dlopen(RTLD_GLOBAL)` 的模块**不在**全局作用域。
- M2 只有这两层；没有 `RTLD_NEXT`。`DT_SYMBOLIC`/`DF_SYMBOLIC`（S6j）在链接期把
  “自身”插到这两层之前：带标签的模块先搜自己，再搜全局作用域。

### 4.2 查找算法（一次重定位的视角）

`R` 是模块 `M` 里的一条重定位，`s = M.dynsyms[R.sym]`：

1. `s.shndx == SHN_UNDEF` → 在**全局作用域**按名字查（§4.3）。
2. `s.shndx == SHN_ABS` → 值是 `s.value`（不加重定位基址，与 glibc 的语义一致）。
   ET_DYN 里若出现 `0 < s.value < image_size` 的 ABS 符号，说明链接器把它当成了
   映像内地址却没发 `RELATIVE`，M2 判为硬错误（`ABS symbol 'x' has in-image value`），
   不猜该不该重基。
3. `s.shndx != 0` 且 `s.bind == STB_LOCAL` 或 `s.vis != STV_DEFAULT` → **本模块
   局部绑定**：`abs = M.base + (s.value - M.image_base)`。
4. `s.shndx != 0`、`STB_GLOBAL`/`STB_WEAK`、`STV_DEFAULT` → 走全局作用域查找
   （允许被主程序或更早的模块抢占；这是真实的 ELF 语义，也是 §11 L6 夹具要测的）。
   查不到时回退到本模块的定义（理论上查得到，因为 `M` 自己就在作用域里）。

局部绑定优先于全局查找这一条很重要：它让 `__dso_handle`、`_GLOBAL_OFFSET_TABLE_`
这类 `STV_HIDDEN` 符号不会被别的模块同名符号顶掉。

还有一个边角：`--lib` 预载、尚未 `dlopen` 的模块**不在全局作用域**里。它的重定位
在提升期解析时作用域是 `[自己] + 全局作用域`（自己排第一），等价于真实 loader 在
`dlopen` 时把对象放进自己的局部作用域再解析。装载期已激活的模块则严格按全局序
（它自己在序里，位置由 BFS 决定）。

### 4.3 全局作用域查找与绑定规则

```text
find_global(name):
    best_weak = null
    for m in global_scope_order:                 # 模块 0 → 依赖 BFS 序
        for s in m.dynsyms (原始顺序):
            if s.name != name or s.shndx == UNDEF or s.bind == LOCAL: continue
            if s.vis != STV_DEFAULT: continue    # 不出本模块
            if s.type == STT_GNU_IFUNC: 硬错误（带符号名）
            if s.bind == STB_WEAK: best_weak ??= s; continue
            return s                              # 第一个强定义
    return best_weak                              # 可能为 null
```

- **同名多定义**：按作用域序第一个强定义获胜；`STB_WEAK` 只在没有强定义时兜底。
  这就是“同名符号按 ELF 查找序解析”，并且和 `--lib` 的 CLI 顺序一致。
- **同一模块内同名别名**：`r_sym` 已经确定是哪一条，直接用它的 `value`；提升函数
  入口时沿用 `elf.find_func` 的“优先取有 size 的那条”。
- **未定义弱引用**：解析成客户机地址 0（真实语义）；间接调用 0 会在 dispatcher 里
  以 reason 4 trap，调用方正常代码会先判空。
- **类型**：`STT_FUNC` 才允许作为调用目标；`STT_OBJECT` 只能取地址/COPY；
  `STT_NOTYPE` 定义按对象处理并记一条 `--stats` 计数（`notype=N`）。
- **size 为 0 的 `STT_FUNC`**：不能作为提升入口（`docs/semantics.md` §1）；
  `dlsym` 命中它 → 返回地址但在 IR 侧不可调用 → 提升期报
  `exported function 'x' has no size`（只在该符号被引用/被 dlsym 表收录时）。

### 4.4 IR 命名方案（确定性 + 无碰撞）

| 场景 | 名字 |
| --- | --- |
| 单模块（M1 兼容） | `@x64_<16hex addr>_<sanitized>` |
| 多模块（≥ 2 个） | `@x64_m<id>_<16hex addr>_<sanitized>`，`id` 十进制 |
| runtime trampoline | `@__x64_rt_<name>`（`internal`） |
| runtime 入口 | `@__x64_dlopen` 等（`declare`） |
| 客户机数据符号 | **不单独发全局**；值是常量 `base + st_value`，活在模块映像里 |
| dispatcher | `@__x64_call` |
| SMC 检查 | `@x64_store_addr` / `@__x64_smc` |

唯一性论证：`(id, abs_addr)` 二元组唯一（模块窗口互不重叠、id 唯一），
`sanitize` 只影响可读性不影响唯一性；单模块模式沿用 M1 名字，M1 的
`^define internal void @x64_[0-9a-f]{16}_` 断言继续成立。

数据符号不发独立 LLVM 全局是刻意的：客户机数据已经作为字节存在于模块映像里，
再发一个 `@x64_obj_*` 只会有两份内存和一致性问题。需要“数据地址”时一律用常量。

### 4.5 `dlsym` 用的导出表

`dlsym` 需要“名字 → 客户机地址”，而 runtime 手里没有 ELF 文件。所以提升期发射
一张按 `(name, module id)` 排序的平面表：

```llvm
@x64_sym_count = global i64 7, align 8
@x64_sym_names = global [7 x ptr] [ptr @x64_sym_name_0, ...], align 8  ; 已排序
@x64_sym_addr  = global [7 x i64] [...]   ; 绝对客户机地址
@x64_sym_mod   = global [7 x i64] [...]   ; 定义模块 id
@x64_sym_kind  = global [7 x i64] [...]   ; 1=FUNC, 2=OBJECT
```

只收录 `STT_FUNC`/`STT_OBJECT`、`STB_GLOBAL`/`STB_WEAK`、`STV_DEFAULT`、且
`shndx != UNDEF` 的符号；上限 `EXPORT_MAX`。`.gnu.hash` 在这里没有用处，
线性扫描（或按名字二分）都由我们自己的表完成——M2 不实现 ELF 哈希查找。

### 4.6 提升种子（哪些函数必须被提升）

间接调用的目标在提升期不可知，所以种子必须覆盖“可能被拿到地址的函数”：

- 模块 0：`e_entry`；所有有长度的**导出** `STT_FUNC`；`--lift-all` 时再加
  `.symtab` 的全部有长度 `STT_FUNC`；
- DSO：所有有长度的导出 `STT_FUNC`；`--lift-all` 同上；
- 所有模块：`init_array`/`fini_array`/`DT_INIT`/`DT_FINI` 指向的函数（§7.2）；
- 然后按直接 `call` 继续扩展可达集（M1 的 `discover` 逻辑，跨模块版本）。

**不提升**的函数（地址只在 `.symtab` 里、没导出、也没被直接调用）如果被间接
调用，运行期会以 `reason 4` trap 并给目标地址——这是 M2 的显式契约，
`--lift-all` 是逃生口。

## 5. 重定位

### 5.1 记号与两种落点

- `S` = 符号的绝对客户机地址（`§4` 解析结果，可能为 0）；
- `A` = `RELA` 显式 addend（`i64`）；
- `P` = 重定位地址的绝对值 `abs(r_offset)`；
- `B` = 引用模块的基址。

**数据重定位**（`r_offset` 落在非 `PF_X` 段）在运行期由 `@x64_apply_relocs`
写客户机内存。**代码重定位**（`r_offset` 落在 `PF_X` 段、且这 4/8 字节被某条已
解码指令的位移/立即数消费）在提升期被“吃掉”：值变成 IR 里的常量或直接调用目标，
不再写内存（§5.3）。同一张表按“是否被提升器消费”分成两类，消费集合由提升器
在发射前标好（`Reloc.consumed`，`x64.link` 里的临时数组，不是 ELF 字段）。

落在 `PF_X` 段却**没有**被任何已解码指令消费的重定位（填充区里的 `.word sym`、
跳转表用的 4 字节地址）→ 硬错误：
`code relocation at 0x... (R_X86_64_PC32) is not consumed by a lifted instruction`。
M2 不把这种表项当数据写进代码页（§9 的写检查也不允许运行期再改它）。

### 5.2 支持矩阵

| 类型 | 值 | 宽度 | M2 处理 |
| --- | --- | --- | --- |
| `R_X86_64_NONE` | — | — | 忽略 |
| `R_X86_64_64` | `S + A` | 8 | 数据；函数指针表、`&func` |
| `R_X86_64_PC32` | `S + A - P` | 4 | 代码：提升器消费；数据：写 4 字节（i32 范围检查） |
| `R_X86_64_PLT32` | `S + A - P` | 4 | 同 PC32，但 `S` 是**定义地址**不是 PLT stub |
| `R_X86_64_GLOB_DAT` | `S` | 8 | GOT 槽；忽略 addend |
| `R_X86_64_JUMP_SLOT` | `S` | 8 | GOT 槽；立即绑定（覆盖初值） |
| `R_X86_64_RELATIVE` | `B + A` | 8 | 最常见；`init_array`、GOT、vtable |
| `R_X86_64_COPY` | 见 §5.5 | `st_size` | 两遍里的第二遍 |
| `R_X86_64_32` | `S + A` | 4 | 零扩展范围检查（`S + A <= 0xffffffff`） |
| `R_X86_64_32S` | `S + A` | 4 | `i32` 符号范围检查 |
| `R_X86_64_PC64` | `S + A - P` | 8 | 少见，照写 |
| `R_X86_64_GOTPCREL` 及 `*X` 变体 | 编码值 | 4 | 只校验：解码出的地址在本模块映像内且有对应动态重定位；不写内存 |
| `R_X86_64_TPOFF64` | `S_tls + A - TP` | 8 | 32 位符号范围检查；值必为负（§13） |
| `R_X86_64_GOTTPOFF` | `S_tls + A - TP` | 8 | 数据槽填写与 TPOFF64 相同；落在可执行段则硬错误 |
| `R_X86_64_DTPMOD64` | 定义模块的 1 基 TLS id | 8 | 模块没有 TLS 块则 `RELOC` |
| `R_X86_64_DTPOFF64` | `st_value + A` | 8 | 块内偏移，模板基址相消（§13） |
| 其它（`TLSGD`/`TLSLD`/`*32`/`TLSDESC`/IFUNC/SIZE/`GOTOFF`…） | — | — | 硬错误（带类型名 + 地址） |

范围检查失败的错误：

```text
x64lang: build/fixtures/m2/main_add: libadd.so: relocation R_X86_64_32 at
         0x0000000000204100 value 0x100000000 does not fit in 32 bits
```

（实际一行，仅在此处折行。）

### 5.3 代码重定位怎么“变成 IR”

提升器在 `discover` 之后、发射之前做一遍 **fixup 预扫描**：对每个模块、每条
`PC32`/`PLT32`，找到覆盖它的那条指令，把解析结果写进与指令平行的
`struct Fixup`（`x64.machine` 所有，由提升驱动的预扫描填充；预扫描调用
`x64.link.reloc_value` 取值，`x64.link` 自己不碰 `Lifter`）：

```c
enum FixKind {
    FX_NONE = 0,
    FX_ABS = 1,     /* 值 = 绝对客户机地址（数据/地址常量） */
    FX_FUNC = 2,    /* 值 = 目标函数 addr，mod = 目标模块 id */
    FX_RT = 3,      /* runtime 提供的符号，value = 序号 */
};

struct Fixup {
    u8 kind;
    u32 mod;
    u64 value;
    char name[MAX_NAME];   /* relocation symbol, sanitized; see below */
};
```

`name` is an M2 as-built addition to the frozen sketch above: `x64.lower` cannot
look a cross-module target up in its own `Func` table (it has no `Linker` and
must not import `x64.link`), so the lift driver's fixup pre-scan copies the
relocation symbol into `name` (truncated to `MAX_NAME - 1`, sanitized by
`x64.machine.sanitize`) together with the `reloc_value` result, and the lifter
reuses it for the IR name. The other fields keep their §5.3 meaning; `name` is
empty for `FX_NONE`/`FX_ABS`.

`x64.lower`/`x64.machine` 只消费 `Fixup`，不依赖 `x64.link`（分层干净、任务可并行）：

| 指令/操作数 | `FX_NONE` | `FX_FUNC` | `FX_ABS` | `FX_RT` |
| --- | --- | --- | --- | --- |
| `call rel32` | 本模块直接调用 | 目标模块直接调用 | 硬错误（调用数据） | 调 trampoline |
| `jmp rel32` | 本模块内跳转 | `call`+`ret`（尾调） | 硬错误 | `call`+`ret` |
| RIP 相对 `lea`/`mov`（`PC32`+数据符号） | 按字节算 | — | 用 `FX_ABS` 常量当代替 `next+disp` | — |
| 其它 | — | — | 数据重定位，不进 fixup | — |

跨模块直接调用的 IR 形状（这就是 roadmap 验收要的那行）：

```llvm
; main_add 的 _start 里，call add@plt（R_X86_64_PLT32，符号 add，定义在 libadd.so）
  call void @x64_m1_0000000000001000_add(ptr %st)
```

单模块、同模块、且编码值与解析值一致时，退化成 M1 的形状，不再触发任何新路径。

### 5.4 `@x64_apply_relocs` 的形状

重定位数量可能上千（`RELATIVE` 尤其多），所以**统一用三张常量表 + 一个循环**，
不为每条重定位发一段 IR：

```llvm
@x64_reloc_addr  = private constant [3 x i64] [i64 269484088, i64 ...]
@x64_reloc_value = private constant [3 x i64] [i64 268435456, i64 ...]
@x64_reloc_width = private constant [3 x i32] [i32 8, i32 8, i32 4]

define void @x64_apply_relocs() {
entry:
  br label %loop
loop:
  %i        = phi i64 [ 0, %entry ], [ %next, %body ]
  %ap       = getelementptr [3 x i64], ptr @x64_reloc_addr, i64 0, i64 %i
  %addr     = load i64, ptr %ap, align 8
  %vp       = getelementptr [3 x i64], ptr @x64_reloc_value, i64 0, i64 %i
  %val      = load i64, ptr %vp, align 8
  %wp       = getelementptr [3 x i32], ptr @x64_reloc_width, i64 0, i64 %i
  %w32      = load i32, ptr %wp, align 4
  %w        = zext i32 %w32 to i64
  %p        = call ptr @x64_addr(i64 %addr, i64 %w)   ; 越界立刻 trap
  %is8      = icmp eq i32 %w32, 8
  br i1 %is8, label %body8, label %body4
body8:
  store volatile i64 %val, ptr %p, align 1
  br label %body
body4:
  %v4 = trunc i64 %val to i32
  store volatile i32 %v4, ptr %p, align 1
  br label %body
body:
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 3
  br i1 %done, label %ret, label %loop
ret:
  ret void
}
```

- `N == 0` 时只发 `ret void`（不发空表 GEP）。
- 表项顺序 = 模块 id 升序、模块内 `.rela.dyn` 文件序、再 `.rela.plt` 文件序；
  这个顺序进 IR，保证确定性。
- 值（`B + A`、`S`、`S + A`、`S + A - P`）在提升期算好，32 位范围检查也在提升期做。
- 走 `@x64_addr` 而不是直接 GEP 到模块全局：一是跨模块统一，二是多一层
  “绝不写到窗口外”的防线（越界是 `bad_addr` trap，不是宿主越界）。
- 宽度只支持 8 和 4；其它宽度在提升期就拒绝。

### 5.5 `COPY` 与两遍顺序

`R_X86_64_COPY`（非 PIE 主程序导入 DSO 的数据对象时常见）要求“把定义方的对象
字节复制到引用方预留的位置”。做法：

1. **第一遍**：`RELATIVE`、`64`、`GLOB_DAT`、`JUMP_SLOT`、`PC32`（数据落点）、
   `32`、`32S` 全部按 §5.4 的表写；
2. **第二遍**：`COPY`。源 = 定义模块映像里 `abs(S)` 处 `st_size` 字节，目标 =
   引用模块的 `abs(r_offset)`；用 `llvm.memcpy` 在 `@x64_apply_relocs` 末尾发一段
   （数量很小，直接展开，不进表）。

必须先第一遍再第二遍：定义方的数据对象自己可能带 `RELATIVE` 重定位，复制前要
先把它补好。`st_size == 0` 的 COPY（没有长度）是硬错误：
`COPY relocation for 'x' has st_size 0`。

### 5.6 错误与夹具设计

错误消息统一带“引用模块 + 重定位类型 + 偏移 + 符号名”：

```text
x64lang: build/fixtures/m2/main_add: libundef.so: relocation at 0x0000000000003fd8
         (R_X86_64_GLOB_DAT) needs symbol 'undefined_here', which no module defines
```

（实际一行，仅在此处折行。）四个字段是硬性要求：**引用模块名、重定位偏移、
类型名、符号名**。少了任何一个，用户都没法在真实 `.so` 里定位问题。
统一由 `x64.link` 的 `UNDEF` 错误产生。

错误夹具（`tests/fixtures/m2/`）：

- `libundef.c` → 一个引用 `extern long undefined_here;` 的 DSO（`GLOB_DAT`）。
  测试命令是 `x64lang main_add --lib libundef.so -o ...`：`libundef.so` 只是预载
  模块、从未 `dlopen`，但**预载模块的重定位同样在提升期解析**，所以照样报错。
  这条腿同时钉住“不会因为没 `dlopen` 就把错误推迟到运行期”这个契约。
- `libtls.c` + `main_tls.c` → `__thread long tls_var = 7` 与它的读写方
  （`-ftls-model=initial-exec`，工具链不生成 `TPOFF64` 时跳过该腿）。这是 §13
  静态 TLS 的正向验收：`7` 来自 `.tdata` 的初始映像，`9` 是写到块里的值。
- `libpacked.c` → 不带 `-z nopack-relative-relocs` 构建；工具链默认打包时直接
  得到 `DT_RELR`，否则测试用 `-Wl,-z,pack-relative-relocs` 显式重建一份
  `libpacked-relr.so`（工具链不支持该特性时跳过）。`main_packed.c` 的
  `DT_NEEDED` 指向它，正例断言解码后的 `relocs=`，畸形副本断言 §1.5 的错误。

## 6. GOT/PLT 与间接控制流

### 6.1 GOT 槽布局

M2 不发明自己的 GOT，槽位就是链接器给的：

- `GLOB_DAT`：`r_offset` 指向 `.got` 里 8 字节槽，写 `S`（符号绝对地址）；
- `JUMP_SLOT`：`r_offset` 指向 `.got.plt` 里 8 字节槽，写 `S`（立即绑定，覆盖
  链接器写入的 `PLT+6` 初值）；
- `DT_PLTGOT` 的 `[0]`/`[1]`/`[2]` 由常规数据重定位写入（`[0]` 通常是 `_DYNAMIC`
  的地址），M2 不把它当 resolver 用（`[1]`/`[2]` 只在真实惰性绑定里有意义）；
- **惰性绑定**：M2 做的是立即绑定。roadmap 里的“惰性绑定”在 M2 记为偏差：
  真正的惰性绑定需要 resolver trampoline 在运行期改写 GOT 并进入解释器，M2 没有
  运行时提升。GOT/PLT 的**形状**保留，`JUMP_SLOT` 槽在装载期写死。

### 6.2 PLT 的处理方式（决策 + 理由）

**决策：不提升 `.plt` stub，PLT32/PC32 直接解析到符号定义。**

理由：

1. PLT stub 没有 `STT_FUNC` 符号（只有节符号），要提升它就得扫描 `.plt` 字节、
   自造函数入口，还要解析 `push <index>; jmp plt0` 的 resolver 协议；
2. resolver 协议要求运行期把控制权交给动态链接器再回来——在 AOT 里没有对应物，
   假装支持只会得到“能跑但语义错”的实现；
3. 静态已知的场景里，`call foo@plt` 的目标是确定的，直接调用目标模块的 `define`
   既满足 roadmap 验收（“IR 里出现对另一个模块 `define` 的直接 `call`”），也让
   跨模块调用对 LLVM 内联友好；
4. 需要保留间接形状的是 **`-fno-plt` 生成的 `call *foo@GOTPCREL(%rip)`**——
   这条路径我们完整支持：从客户机 GOT 槽读数（该槽已被 `GLOB_DAT` 写好），
   走 dispatcher。

`.plt` 的字节仍会被复制进客户机映像（`PT_LOAD` 的一部分），但没有任何提升后的
代码跳进去；它只是“数据”。这条写进 `docs/semantics.md` 的覆盖表，避免有人以为
“PLT 也被提升了”。

### 6.3 `call *r/m` 与 `jmp *r/m` 的降级

解码器（M2-0）新增两个助记符（追加到 `enum Mnem`，不插队）：

- `M_CALL_IND = 60`：`ff /2`，`r/m64` 是目标；
- `M_JMP_IND = 61`：`ff /4`，`r/m64` 是目标，`is_term` 为真。

取 60/61 而不是紧接 `M_RET_IMM = 45`，是为了给 M1 收尾（46–59 还空着）留出
不重编号的余地；实现时用 `static assert M_CALL_IND > M_RET_IMM` 兜底，真冲突就
顺延并同步本节与解码单测。

操作数形式：`mod=3`（寄存器）与 `mod=0/1/2`（内存，含 RIP 相对）。`ff /3`（far
call）、`ff /5`（far jmp）继续硬错误（M1 的口径；`ff /6` 的 64 位默认后来按硬件
修正，见 docs/semantics.md §2.3）。

降级形状：

```llvm
; call *%rax
  %t7 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %t8 = load i64, ptr %t7
  call void @__x64_call(i64 %t8, ptr %st)

; jmp *0x1234(%rip)   ; -fno-plt 的 GOT 间接调用走这里
  %t9  = call ptr @x64_addr(i64 269484088, i64 8)   ; 0x10100038 = .got 里 add 的槽
  %t10 = load volatile i64, ptr %t9, align 1
  call void @__x64_call(i64 %t10, ptr %st)
  ret void
```

内存形式必须**先 load 目标指针**（`operand_val` 的 K_MEM 路径已经这样做了），
不能把槽地址当目标。

### 6.4 dispatcher

case 不写成 `switch`，而是三张并行的常量表 + 一个二分查找：全程序 lift 的
case 数是 ~216k（函数入口 + 全部基本块 leader），一个 case 一个基本块会让
`@__x64_call` 变成 21 万块的大函数，clang `-O0` 编不完。表是数据，查找是固定
十几条指令，和 case 数无关：

```llvm
@x64_dispatch_addr = private constant [N x i64] [   ; 间接目标地址，严格升序去重
    i64 4198400, i64 4198411, i64 268435456, ...
], align 8
@x64_dispatch_fn = private constant [N x ptr] [     ; 拥有该地址的函数（leader 归外层函数）
    ptr @x64_m0_0000000000401000__start, ...
], align 8
@x64_dispatch_kind = private constant [N x i8] [    ; 0 = 已提升函数, 1 = runtime trampoline
    i8 0, i8 0, i8 0, ...
], align 1

define void @__x64_call(i64 %target, ptr %st) {
entry:
  %rip = getelementptr %x64.state, ptr %st, i32 0, i32 1
  br label %search
search:                                             ; 区间 [lo, hi) 为空 = 未命中
  %lo = phi i64 [ 0, %entry ], [ %lo.next, %cont ]
  %hi = phi i64 [ N, %entry ], [ %hi.next, %cont ]
  ...
  %mid  = lshr i64 (lo + hi), 1                     ; 只 load 一行，不扫表
  %addr = load i64, ptr @x64_dispatch_addr[mid]
  br i1 (addr == %target), label %found, label %cont
found:
  ...                                               ; kind 0: store %target, %rip; call %fn(%st); ret
                                                      ; kind 1: call %fn(%st); pop 客户机帧（reason 8 用该地址）; ret
unknown:
  call void @__x64_trap(i64 %target, i64 4)
  unreachable
}
```

- `@x64_dispatch_addr` 按地址**严格升序且去重**：`lf_build_dispatch` 合并时
  排序去重，`lf_emit_dispatch_tables` 在发射前再断言一次（重复或乱序是内部
  错误，不是猜测）；二分查找依赖这个不变量；

- 行集合（旧称 case 集合）= 全部已提升函数入口 + 每个已提升函数的**全部基本块 leader**（提升前
  的 `lf_mark_leaders` 已经算出，按地址去重后合并）+ 被引用到的 runtime
  trampoline，按客户机地址升序，保证同一输入同字节；
- 一个 leader 行调用**拥有该基本块的函数**，不是另起一个函数：函数合成的
  `entry` 块从 `%st.rip` 读回地址，`switch i64 %pc, label %L<首指令> [...]`
  跳到匹配的客户机标签（默认 = 首指令，兼容旧调用者）。case 因此不是
  “一个函数一个 case”，而是“一个可恢复的块一个 case”；
- 命中行把 `%target` 存进 `%st.rip`（命中即相等，和旧 case 里存常量等价），
  runtime trampoline 行存的是 kind=1：它没有已提升的 `ret`，所以由 dispatcher
  在这里补一次 pop（`@__x64_trap` 的 reason 8 用命中的地址）；
- 客户机 `call` 语义把 callee 入口写进 `%st.rip`，所以**所有**发射到已提升
  函数的 `call void @...(ptr %st)` 之前都先 `store` 该地址：直接 call、尾调
  fixup、init/fini、IFUNC resolver 都一样。`ret` 仍不恢复 rip（M1 扁平返回
  模型），但每个客户机基本块入口自己写 rip，所以返回后的下一条指令仍可被
  间接目标命中；
- 上限：每模块 `MAX_FUNCS = 65536`，全程序 `MAX_FUNCS_TOTAL = 65536`，另有
  全程序基本块 leader 上限 `LF_MAX_BLOCK_ENTRIES = 1048576`；超过就硬错误，
  不允许 dispatcher 无界膨胀。这些常量是**硬闸**而不是分配尺寸：每模块的
  函数表按该模块实际携带的 `STT_FUNC` 符号数分配（`lf_func_cap()`），既让
  ~10k 函数的静态 glibc 二进制可 lift，又把内存占用绑到输入大小而不是
  `MODULE_MAX * MAX_FUNCS * sizeof(Func)`；
- `reason 4` 复用 M1 的“未知控制流目标”，消息里带目标地址（`docs/wasm.md` §6）；
  任何没有被提升的地址（函数中间的非指令边界、未知符号、地址 0）都仍然走这里，
  **不猜**；
- M2 **没有解释器回退**：未知目标一律 trap。解释器是 M3 的事，写在这里是为了
  防止实施者顺手写一个“猜目标 = 返回 0”的假实现。

### 6.5 runtime trampoline（`dlopen` 等）

runtime 提供的函数不在客户机地址空间里，但客户机可能把它的地址当数据传/存。
所以给每个被引用到的 runtime 符号一个**客户机地址**（落在 `@x64_rt` 的
trampoline 区），并让 dispatcher 认识它：

```llvm
define internal void @__x64_rt_dlopen(ptr %st) {
entry:
  %rdi_p = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 7
  %a1    = load i64, ptr %rdi_p
  %rsi_p = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 6
  %a2    = load i64, ptr %rsi_p
  %r     = call i64 @__x64_dlopen(i64 %a1, i64 %a2)
  %rax_p = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  store i64 %r, ptr %rax_p
  ret void
}
```

dispatcher 的 case 就是 `i64 <0x06001000 + i*16>` → `call @__x64_rt_dlopen(ptr %st)`。
直接 `call dlopen@plt`（有 PLT32 重定位）也走同一个 trampoline，保证直接/间接
两条路径只有一份 ABI 编解码代码。客户机 ABI 就 SysV：参数 `rdi/rsi/rdx/rcx/r8/r9`，
返回值 `rax`（M2 只有 `dlopen` 用两参、`dlsym` 两参、`dlclose` 一参、
`dlerror` 零参）。

### 6.6 直接跨函数 tail `jmp`

M1 拒绝“跳转目标不在本函数内”。M2 分三种：

1. 目标是本模块已提升函数入口 → `call void @x64_m<id>_..._(ptr %st)` + `ret void`
   （尾调）；这正是 M1 里 `jmp label` 在函数内的形状，只是目标换模块；
2. 目标是另一模块的已提升函数入口（通常来自 PLT32 重定位）→ 同上，直接调用；
3. 目标落在某个已提升函数**中间**（`jmp rel32` 到别人的基本块）→ M2 硬错误：
   `tail jump target 0x... is not a lifted function entry`。直接分支的目标在
   提升期就必须能定界，绝不改成运行期猜测；**运行期**才知道的间接目标另走
   dispatcher，见 §6.4 的块级 leader case 与 §6.6b 之后的新增说明。

   **后续修订（hot/cold split）**：会撞上这条的真实形状是编译器把冷块放在
   有长度的本地 `.cold` 符号里、热路径直接 `jmp` 到该符号内部一条指令的起点
   （uya-agent 的 `jmp uw_update_context_1.cold+0x5`）。现在这类目标按
   `docs/semantics.md` §1 的“函数中段入口”规则**单独提升**：长度由
   `st_value + st_size` 定界，从目标地址开始解码，绝不改写成符号入口，也不
   执行被跳过的 prologue；不是指令边界或定界有歧义时仍是带地址与字节的硬
   错误。`tail jump target ... is not a lifted function entry` 只剩给真正的
   未知目标。

### 6.6b 直接跨函数条件分支（jcc/jrcxz）

uya-agent 的可达路径在 `0x8618b9` 撞上 `je __libc_message.cold`（`0f 84`
rel32）：条件分支的目标是另一个有长度符号的入口。规则与 §6.6 的 tail `jmp`
完全相同——目标按 `docs/semantics.md` §1 的符号入口/中段边界规则**单独提升**，
长度由 `st_value + st_size` 定界，绝不改写成符号入口，不是指令边界或定界有
歧义时是带精确地址与字节的硬错误。

区别是条件分支**有两个后继**，两者都必须保留：taken 边进入一个合成块
`call void @<目标>(ptr %st)` + `ret void`（跨函数 tail `jmp` 的同一形状），
fall-through 边仍是本函数下一条指令的块。IR 里它始终是
`br i1 <cond>, label <taken>, label <fall-through>`，**绝不**折叠成
无条件 `br`。合成块按**分支指令自己的地址**命名（`x64x<16hex>`），因此同一
函数里多条条件分支指向同一个外部入口时标签仍互不相同。`jrcxz` 用同一规则；
`xbegin` 在本模型只有 fallback 一个后继（`x64.lower` 发射无条件 `br`），目标
越界仍是硬错误。

### 6.6c 间接目标的块级 resume

`call *r/m`/`jmp *r/m` 的目标在提升期未知（编译器跳转表、函数指针），没法像
§6.6/§6.6b 那样在提升期定界。dispatcher（§6.4）现在按**每个基本块 leader**
建 case：case 体先把目标写入 `%st.rip`，再调用拥有该块的已提升函数；函数的
合成 `entry` 块从 `%st.rip` 读回地址并 `switch` 到匹配的客户机标签，默认落回
首指令（旧的“从函数第一条指令开始”行为）。于是运行期命中任意块边界都能继续
执行，不需要解释器、不需要为每个块生成独立函数、也不需要把目标改写成符号
入口。

块 leader 由 `lf_mark_leaders` 在 prescan 阶段对每个已提升函数算出（首指令、
终结指令的后继、函数内 `jmp`/`jcc` 目标、跨函数跳转的落点等），去重后按地址
合并；一个地址同时是函数入口与某块 leader 时入口优先。`uya-agent` 的
`__libc_start_main` 在 `0x85b54f` 用 `jmp *%rdx` 查一张本地标签表
（`0x9f2500`，默认块 `+0xffa`），正是这个形状。不是指令边界的地址永远没有
case，dispatcher 仍然 reason 4 trap——`tests/fixtures/midind_bad.c` 锁死这一点。

客户机 `call` 的 rip 语义（callee 地址）由每个调用点的
`x64.machine.emit_set_rip` 维护：直接 call、尾调 fixup、`init_array`/IFUNC
resolver 调用都先写 `%st.rip`，dispatcher 的每个 case 也写。`ret` 仍不恢复
rip（§6.7），但每个块入口自己写 rip，所以间接目标总能看到执行到哪。

### 6.7 返回语义：保持不变的部分与偏差

- 返回语义**完全沿用 M1 的扁平模型**：`call` 不压客户机返回地址，`ret` 不弹；
  LLVM 的 `call`/`ret` 就是客户机的 `call`/`ret`。间接调用只是把目标换成
  `@__x64_call`，被调用函数仍然用同一个 `%st`，返回后调用方继续执行。
- `jmp *`/跨函数 `jmp` 用 `call` + `ret` 实现；语义等价（被调函数 `ret` 回到
  “我们的调用方”），代价是**不保证尾调优化**，深链会吃宿主栈。这是实现选择，
  不影响可观察行为；如果将来需要 `musttail`，签名必须是 `void(ptr)`，而
  dispatcher 是 `void(i64, ptr)`，所以 M2 明确不做 `musttail`。
- **仍然不正确**的代码（与 M1 相同，写进语义文档）：读自己返回地址的栈回溯、
  `push <ret>; jmp foo` 手工调用 thunk、把返回地址当数据。M2 不修这个；修它需要
  把返回地址压客户机栈并让 `ret` 走 dispatcher（M3）。

## 7. `init_array` / `fini_array`

### 7.1 顺序

初始化顺序 = **依赖先行**（glibc 的 `_dl_init` 语义），在一个模块内部：

1. `DT_INIT`（若存在）；
2. `DT_INIT_ARRAY` 按**下标升序**。

终结顺序 = **依赖后行**（反向），模块内部：

1. `DT_FINI_ARRAY` 按**下标降序**；
2. `DT_FINI`。

确定性算法（对模块图做后序 DFS，访问前标记以打断环）：

```text
init_order = []
visit(m):
    if m.visited: return
    m.visited = 1
    for d in m.needed (DT_NEEDED 文件序): visit(d)
    append(init_order, m.id)
for m in modules (id 升序): visit(m)
fini_order = reverse(init_order)
```

后序保证“依赖先于依赖者”。`--lib` 预载但未被依赖的模块也在 `init_order` 里，
但 `@x64_init_program` **只静态展开“装载期已激活”的模块**（`DT_NEEDED` 可达的
那些 + 主程序，主程序在最后）；预载模块的构造器要等 `dlopen` 的 0→1 时刻由
`x64_init_module(id)` 调用（§8.5）。这两条路径调用的是同一个函数，顺序不会分叉。

### 7.2 入口解析（提升期完成）

`init_array` 的每一项在运行期是“函数指针 8 字节”，但它的值在提升期就能确定：

- 若这 8 字节被一条 `RELATIVE`（或 `64`）重定位覆盖 → 值 = `B + A`（或 `S + A`）；
- 否则读文件里这 8 字节：ET_EXEC 里是绝对地址；ET_DYN 里非 0 但**没有**重定位
  覆盖 → 硬错误（多半是漏了 `RELATIVE`）；值为 0 视为链接器填充，跳过并计入
  `--stats` 的 `init_null=N`（不静默当成错误，也不静默当入口）；
- 值必须等于某个**已提升函数入口**，否则硬错误：
  `init_array entry 0x... is not a lifted function`；
- 该函数同时被加入提升种子（§4.6），所以“只被构造器引用的函数”也能被提升。

数组项数上限 `INITFN_MAX = 128`（每模块），超过 → `TOO_MANY`。

### 7.3 在 `_start` 里的挂钩

`@_start` 的顺序（`exit_group` 不会返回，所以 fini 只在“从 entry 正常返回”时跑）：

```llvm
define i64 @_start() {
entry:
  %st = alloca %x64.state, align 8
  store %x64.state zeroinitializer, ptr %st
  call void @x64_load_image()
  call void @x64_apply_relocs()
  ; M1 的 rsp = stack_base + stack_size、rflags = 0x202 两句原样插在这里
  call void @x64_init_program()                        ; init_order，静态展开
  call void @x64_m0_0000000000401000__start(ptr %st)   ; 主程序 e_entry
  %rax_p = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 0
  %rv    = load i64, ptr %rax_p                        ; 先取退出码
  call void @x64_fini_program()
  ret i64 %rv
}
```

**顺序为什么是“先 `apply_relocs`、再设 `rsp`、再 init”**：构造器可能读写
GOT/数据（需要重定位已完成），也可能用栈（需要 `rsp` 已就绪）。`rflags` 也必须
在 init 前写好，构造器里的 `jcc` 依赖它。

### 7.4 `dlopen` 时的 init

`@x64_init_module(i64 %mod)` 是 module id 的 `switch`：每个 case 静态展开该模块的
`DT_INIT` + `init_array` 直接调用。`@x64_init_program` 只是按 §7.1 顺序调用它；
runtime 的 `__x64_dlopen` 在“0 → 1 引用”时调用同一个 `x64_init_module(id)`。
这样启动期和 dlopen 期只有一份构造器调用代码，不会出现两套顺序。

`fini` 同理：`@x64_fini_module(i64 %mod)`；进程正常返回时 `@x64_fini_program`
按 `fini_order` 调用**仍然加载**的模块。

### 7.5 不支持

- `DT_PREINIT_ARRAY`（只对主程序合法且 M2 不需要）→ 拒绝；
- 运行期改写 `.init_array` 后再 `dlopen`：构造器列表在提升期已固化，改写不生效
  （写进语义文档）；
- 构造器抛出的 `exit_group`：宿主直接退出，后续构造器不跑（与真实进程一致）。

## 8. `dlopen` / `dlsym` / `dlclose`

### 8.1 能力边界（先说实话）

| 能力 | M2 | 说明 |
| --- | --- | --- |
| `dlopen` 一个 `DT_NEEDED` 里已有的库 | ✅ | 映像已复制，返回句柄 + 引用计数 |
| `dlopen` 一个 `--lib` 预提升但未 `NEEDED` 的库 | ✅ | 映像已复制；0→1 时跑构造器 |
| `dlsym` 函数/数据符号 | ✅ | 查 §4.5 的导出表，返回客户机地址 |
| 引用计数、重复 `dlopen` 返回同一句柄 | ✅ | `refcount++` |
| `dlclose` 卸下代码/数据 | ❌ | 不 `munmap`、不重置数据、不再跑 fini（NODELETE 语义） |
| 打开任意新 `.so`（提升期没见过） | ❌ | 需要运行时提升/JIT/解释器；M3 |
| 卸载后重新加载并重新初始化 | ❌ | 同上 |
| 版本化符号选择（`foo@GLIBC_2.34`） | ❌ | 按无版本名匹配 |
| TLS 符号（`__tls_get_addr`） | ❌ | 没有 `%fs`/TLS 模型 |
| `RTLD_NEXT`、`dladdr`、`dlinfo` | ❌ | 返回失败 + `dlerror` |

“能工作”的部分都建立在同一个事实上：**库在提升期已经被提升并映射**，`dlopen`
只是把它从“不可见/未初始化”切换到“可见/已初始化”。这正是 AOT 能给的极限，
也是 M3 要突破的边界（运行时重提升或解释器）。

### 8.2 客户机 ABI

runtime 提供四个符号，客户机看到的就是 libdl 的四个函数：

```c
void *dlopen(const char *path, int flags);   /* 失败返回 NULL */
void *dlsym(void *handle, const char *name); /* 失败返回 NULL */
int   dlclose(void *handle);                 /* 0 或 -1 */
char *dlerror(void);                         /* 有错误返回字符串地址，否则 NULL */
```

提升器把它们当**运行期内部符号**：`@__x64_dlopen(i64 path_gaddr, i64 flags)` 等，
参数/返回值都是客户机 `i64`（guest 地址或句柄），trampoline 负责在 guest 寄存器
与 C 参数之间搬（§6.5）。四个 `declare` 与四个 trampoline 都只在**被引用**时发射，
顺序固定为 `dlopen`、`dlsym`、`dlclose`、`dlerror`。

符号解析规则：名字在“全局作用域”里查不到、但属于这四个之一 → 绑定到 runtime；
若某个已提升模块**真的定义**了 `dlopen`（例如静态链接了 libdl 的 stub），按作用域
序它是强定义，优先于 runtime——不允许静默覆盖用户代码。

### 8.3 句柄与查找

- 句柄 = `module_id + 1`（非 0 的整数），对客户机完全不透明；`dlopen(NULL, ...)`
  返回主程序的句柄（模块 0 → 句柄 1）。
- `dlsym(handle, name)`：`handle != 0` 时只在 `handle-1` 模块的导出表里找；
  `handle == 0`（`RTLD_DEFAULT`）按全局作用域顺序找；`RTLD_NEXT`（`(void*)-1`）
  返回 NULL + `dlerror("RTLD_NEXT is not supported in M2")`。
- `path == NULL` 的 `dlopen` 也返回主程序句柄（`dlopen(NULL)` 的真实语义）。
- 路径匹配（M2 的确定规则）：**先比 `DT_SONAME`，再比 basename**，都精确匹配、
  区分大小写；不认识 `./`、`../` 的规范化，也不做 `realpath`（会依赖 CWD）。
  匹配失败就是“不在静态集合里”，给 `dlerror`：
  `cannot dlopen 'libx.so': not lifted (M2 lifts only --lib/DT_NEEDED inputs)`。
- `flags`：只理解 `RTLD_LAZY`(1)、`RTLD_NOW`(2)、`RTLD_GLOBAL`(0x100)、
  `RTLD_LOCAL`(0)。`LAZY` 与 `NOW` 等价（都是立即绑定）；`GLOBAL` 把模块加入
  全局作用域（影响之后的 `dlsym`/重定位），`LOCAL` 不加入；其它位
  （`RTLD_NOLOAD`、`RTLD_NODELETE`、`RTLD_DEEPBIND`、`RTLD_FIRST`）→ NULL +
  `dlerror("unsupported dlopen flags 0x...")`。

### 8.4 失败与 `dlerror`

- `dlopen` 失败：返回 0，把一行文本写进 `@x64_rt` 的 `dlerror` 缓冲
  （截断到 256 字节，保证 NUL 结尾），`dlerror()` 随后返回该客户机地址；
- `dlsym` 失败：同上，文本含符号名与句柄；
- `dlerror()` 读取后清空错误状态（真实语义：返回一次，下次调用返回 NULL）；
- **没有 `errno`**：M2 没有 TLS，glibc 的 `errno` 是 TLS 变量，M2 无法在不引入
  TLS 的情况下实现一个“每个线程独立”的 errno。所有失败信息走 `dlerror`；
  `docs/semantics.md` 的 syscall 章节同步记这一条偏差。

### 8.5 引用计数与“卸载”

- 每个模块在 `@x64_rt` 的元数据里没有可变状态（runtime C 自己维护一张
  `refcount[MODULE_MAX]` 静态表，初值：`DT_NEEDED` 可达的模块 = 1，`--lib`
  预载但未激活的 = 0）；
- `dlopen`：`refcount++`；`0 → 1` 时调用 `x64_init_module(id)`，并把模块加入
  全局作用域（`RTLD_GLOBAL`）或只留在句柄可见（`RTLD_LOCAL`）；
- `dlclose`：`refcount--`（下限 0），返回 0；**不** `munmap`、**不**跑 fini、
  **不**重置数据。写进文档：这是 NODELETE 语义，真实 glibc 可能卸载；
- 进程正常返回时，`@x64_fini_program` 只对 `refcount > 0` 的模块跑 fini；
- 重复 `dlopen` 同一个库：返回同一句柄，`refcount++`，不重复跑构造器。

### 8.6 与真实 `ld.so` 的偏差（写进语义文档）

| 点 | M2 | glibc |
| --- | --- | --- |
| 绑定时机 | 立即 | 惰性（`RTLD_LAZY`） |
| `dlclose` | 只减计数 | 可能卸载 |
| `dlerror` | 一行、每次清空 | 同左，但文案不同 |
| `errno` | 不设置 | 部分路径设置 |
| 路径规范化 | SONAME/basename 精确匹配 | 完整路径解析 |
| 版本选择 | 无 | 有 |
| 构造函数顺序 | 依赖先行 | 依赖先行（一致） |

## 9. 自修改代码

### 9.1 三个候选方案的评估

| 方案 | 需要什么 | M2 可行性 | 结论 |
| --- | --- | --- | --- |
| A. 写可执行窗口 → 带地址诊断 trap | `@x64_store_addr` 一次范围检查 | ✅ 完全可做 | **选它** |
| B. 整模块失效 → 宿主重提升 → 从 checkpoint 重跑 | 运行时提升器、快照、resume、宿主协议 | ❌ 要在 Node 侧调 `x64lang` | M3 |
| C. 补丁页重提升为“替代函数” | 运行期重提升同一段字节 | ❌ 等于 B 的子集，仍要运行时提升 | M3 |

**选择 A，理由**：M2 的代码在提升期就从字节变成了 IR，运行期没有任何东西会去
“重新读指令”。不引入运行时提升/JIT 的前提下，让补丁**生效**在物理上不可能；
唯一诚实的行为是：**明确告诉用户哪条指令写哪个地址，然后停下**。猜一个“大概
没变”的继续执行，等于伪造语义，违反 `docs/coding-style.md` §0。

### 9.2 客户机可见行为

```text
x64lang: self-modifying code at 0x00000000004011a8: write to 0x0000000000401200 width 1
exit 132
```

- `where` = 发起写的那条指令的客户机地址（来自 `%st.rip`，每个基本块入口会写）；
- `addr`/`width` = 被写的客户机地址与宽度；
- 退出码 132 与 `__x64_trap` 同族（trap 家族），便于测试脚本统一断言；
- 诊断写 fd 2，纯文本一行，十六进制固定 16 位小写（与 `diag.at_addr` 一致）。

### 9.3 `@x64_store_addr` 的实现要点

- 每个 `PF_X` 的 `PT_LOAD` 产生一个检查块：`addr >= base+lo && width <= size &&
  addr - (base+lo) <= size - width`（沿用 M1 的无符号写法）；
- 检查块命中 → 读 `%st.rip`、调 `@__x64_smc(where, addr, width)`、`unreachable`；
- 不命中 → 尾调 `@x64_addr`（窗口链只写一遍，IR 体积可控）；
- `x64.machine.store_mem`、`push`、以及任何写客户机内存的路径都改用它；
  `@x64_load_image`/`@x64_apply_relocs` 例外（loader 的写是合法的，且
  `TEXTREL` 已被拒绝）；
- 判定用**段区间**而不是页：`.data.rel.ro` 和 `.text` 可能共享一页，按页判会把
  正常的 RELRO 写误判成 SMC。真实硬件按页保护，我们按段模拟，语义更精确也更少
  误报（写进文档）。
- 成本：每个 store 多一次函数调用 + 最多 N 次范围比较。N ≤ 16。M2 接受这个
  开销；性能优化（只检查“可写且可执行”的段、或编译期证明地址在数据窗口）留给
  M3 的体积/性能预算阶段。

### 9.4 仍然支持的“动态派发”（这是很重要的一半）

写代码字节会 trap，但下面这些是**运行时生效**的，因为间接调用每次都从客户机
内存读目标：

- `GOT` 槽/函数指针在运行期被改写（自修改 GOT、`dlsym` 赋值、跳转表构建）→
  下一次 `call *r/m` 立刻用新值；
- `dlopen`/`dlsym` 得到的地址可以存进任意客户机数据再间接调用；
- `init_array` 之外的“函数指针表”初始化（`RELATIVE` 写入）→ dispatcher 认识。

也就是说 M2 支持**数据驱动的自我修改**，只拒绝**指令字节的自我修改**。
夹具分成两个：`smc_ok`（改写函数指针表 → 正常跑完，退出码与原生一致）和
`smc_trap`（改写代码字节 → 诊断 + 132）。

### 9.5 夹具与验收

- `tests/fixtures/m2/smc_ok.c`：把 `ops[0]` 从 `add` 改成 `sub`（数据在 `.data`），
  再通过函数指针调用，退出码由结果决定；native/lifted 一致。
- `tests/fixtures/m2/smc_trap.c`：取一个函数的地址，把它的首字节改成 `ret`，
  再调用；期望 stdout 为空、stderr 含
  `self-modifying code at 0x<insn>: write to 0x<addr> width 1`、退出码 132。
  **这条腿不与 native 比较**（native 会真的执行补丁），在测试脚本里显式注明。
- 反向断言：`smc_trap` 的 `.ll` 里必须出现 `@x64_store_addr` 和 `@__x64_smc`，
  且**没有**“补丁后的替代函数”这类猜测产物。

### 9.6 后续（M3 的 checkpoint 重提升协议草案，这里只记录）

1. `@x64_store_addr` 命中时，不直接退出，而是把 `%x64.state` + 全部模块窗口的
   字节 + “下一条要执行的客户机地址”交给宿主（导出函数 `@x64_snapshot()`）；
2. 宿主（Node）调用 `x64lang --resume <snapshot> --lib ...` 重新提升；
3. 新 wasm 实例装载快照，用 `@x64_resume(ptr)` 按 `%st.rip` 的 `switch` 跳到
   对应块继续；
4. 浏览器端没有编译器，只能停在诊断——这条协议注定是“宿主持有工具链”的模式。

M2 只保证诊断信息足够支撑这条协议（`where`/`addr`/`width` 三个地址都在消息里）。

## 10. 任务拆分与文件所有权

### 10.1 波次

| 波次 | 任务（可并行） |
| --- | --- |
| 0 | M2-0 解码器、M2-1 ELF 动态段、M2-7 runtime |
| 1 | M2-2 链接器、M2-3 lifter 状态（不同文件，接口已在本文冻结） |
| 2 | M2-4 多模块驱动、M2-5 间接/重定位感知 lower |
| 3 | M2-6 CLI 与构建脚本 |
| 4 | M2-8 夹具与测试 |
| 5 | M2-9 文档 |
| 6 | M2-A 总验收（只跑命令，不改文件） |

规则：**同一波次里没有任何两个任务写同一个文件**；每个文件只出现在下表的一行。
跨任务验证命令统一用 `flock /tmp/x64lang-verify.lock ...` 串行化，避免共享
`build/` 互相踩（沿用 `docs/m1-design.md` §9）。

### 10.2 任务卡

| 任务 | 文件所有权 | 依赖 | 验证命令 |
| --- | --- | --- | --- |
| M2-D0 本设计 | `docs/m2-design.md` | — | `grep -n '^## ' docs/m2-design.md` |
| M2-0 间接 call/jmp 解码 | `src/x64/decode.c6` | — | `c6c -I src -test src/x64/decode.c6` |
| M2-1 ELF 动态段 | `src/x64/elf.c6` | — | `c6c -I src -test src/x64/elf.c6` |
| M2-2 链接器 | `src/x64/link.c6`（新） | M2-1 | `c6c -I src -test src/x64/link.c6` |
| M2-3 lifter 状态与 fixup | `src/x64/machine.c6` | — | `c6c -I src -test src/x64/machine.c6` |
| M2-4 多模块驱动 | `src/x64/lift.c6` | M2-1/2/3 | 见任务卡 |
| M2-5 间接控制流与 fixup 消费 | `src/x64/lower.c6` | M2-0/3 | `c6c -I src -test src/x64/lower.c6` |
| M2-6 CLI 与构建脚本 | `src/main.c6`、`scripts/build-wasm.sh` | M2-4 | 见任务卡 |
| M2-7 runtime libdl/SMC | `wasm/x64_runtime.c`、`tests/m2_runtime.sh` | 接口已定 | `m2_runtime.sh` |
| M2-8 夹具与测试 | `tests/fixtures/m2/*`、`tests/run.sh`、`tests/expected/m2.*` | M2-6/7 | `run.sh` |
| M2-9 文档收尾 | `docs/semantics.md`、`docs/wasm.md`、`docs/design.md`、`TODO.md`、`README.md` | 全部 | 自查 |
| M2-A 总验收 | 无（只读） | 全部 | §11.5 |

#### M2-0 解码器：`ff /2`、`ff /4`

- 目标：`M_CALL_IND = 60`、`M_JMP_IND = 61`（追加到 `enum Mnem`，不改既有序号）；
  `mod=3` 与 `mod=0/1/2`（含 RIP 相对）两种操作数形式；`Insn` 追加
  `u32 fixup`（初值 `0xffffffff`，由 driver 填，解码器不碰）。
- 边界：`ff /3`/`ff /5`、CS/SS/DS/ES 段前缀、`0x67` 继续硬错误；`is_term` 由
  M2-5 加 `M_JMP_IND`。
- 验收：每种形式一条长度 + 操作数单测；截断、非法 ModRM、越过函数末尾各一条；
  既有解码单测不变。

#### M2-1 ELF 动态段

- 目标：§1.2/§1.3 的结构、函数、错误码；`dynsyms` 保留原始下标；重定位表；
  `vaddr_to_file` 走 `PT_LOAD`。
- 边界：不改 `syms`/`parse_syms` 对外的语义；新错误码从 `TOO_MANY+1` 追加；
  `IMAGE_MAX` 的报错文案从“for M0”改成“for M2”。
- 验收：合成 ELF 单测（坏 `DT_SYMENT`、`DT_RELAENT`、越界 `r_offset`、截断
  `DT_NULL`、超 `DYN_MAX`/`RELOC_MAX`）；对 `build/fixtures/m2/libadd.so` 的
  端到端读取测试（夹具未构建时以明确错误失败，沿用 `hello` 测试的约定）。

#### M2-2 链接器 `x64.link`

- 目标：`Module`/`Linker`/`SymbolView`、`link_add_input`、`link_resolve_needed`、
  `link_assign_bases`、`link_build_scope`、`find_global`、`reloc_value`（§5.2 的
  公式 + 范围检查）、COPY 计划、`init_order` 计算。
- 边界：不发射 IR、不读写文件（文件由 `elf.load` 交进来）、不碰 `Lifter`。
- 验收：用 §11 夹具的 `.so` 做单测（缺库、缺符号、SONAME 冲突、基址重叠、
  `32` 溢出、`COPY` 尺寸）；每个新错误码都有触发用例。

#### M2-3 lifter 状态与 fixup

- 目标：`struct Fixup` + `FixupKind`；`Func` 追加 `u32 mod`；`Lifter` 追加
  `u32 mod`、`u32 nmod`、`Fixup *fixups`、`u32 nfixup`（**不放 `Linker *`**，否则
  machine 就要依赖 link，破坏 §5.3 的分层）；`func_ir_name`（§4.4）；
  `emit_dispatch_call(l, target_value)`；`emit_store_addr_call`；新错误码
  **从 `BAD_SYM+1 = 13` 开始追加**（`PROGRAM`、`MODULE`、`FIXUP`、`DISPATCH`）。
- 边界：不改 `sanitize`/`find_func_at`/`load_reg`/`store_reg` 的行为；不改
  `BAD_SYM` 及之前的序号（`src/x64/lift.c6` 的测试钉住它）。
- 验收：名字格式单测（单模块/多模块/长名字截断到 `MAX_NAME`）；fixup 索引越界
  的防御；`c6c -test src/x64/machine.c6` 全绿，`lift.c6` 的错误码段测试仍绿。

#### M2-4 多模块驱动 `x64.lift`

- 目标：`lift_program(Linker*, ir.Buf*, const char *main_path, bool lift_all,
  Stats*)`（`lift_all` 是 M2-6 的 `--lift-all` 在驱动里的落点）；所有模块的
  globals/blobs/`@x64_load_image`/`@x64_apply_relocs`/`@x64_init_program`/
  `@x64_init_module` dispatcher/`@_start`；种子集合（§4.6）；单模块时退化为 M1
  形状；`Stats` 追加 `modules/relocs/exports/dispatcher/init_null` 计数；现有
  `lift(Elf*, const char*, ir.Buf*, Stats*)` 保留为一模块 `Linker` 的包装，直到
  M2-6 把 CLI 切到 `lift_program`。`machine.store_mem` 的 store 路径在本任务改为
  `@x64_store_addr`（store 统一走 SMC 检查，load 仍走 `@x64_addr`）。
- 边界：不解析/不链接（用 `x64.link` 的结果）；不改 M1 的函数名规则；失败的提升
  不留半个 `.ll`（沿用 `main.c6` 的约定）。
- 验收：单模块 hello/sumloop/aluops 的 IR 形状断言仍成立；`libadd + ET_DYN` 的
  IR 里出现 `call void @x64_m1_..._add(ptr %st)`；`@x64_apply_relocs` 的表项数等于
  `--stats` 的 `relocs`。

#### M2-5 lower：间接控制流与 fixup

- 目标：`M_CALL`/`M_JMP` 消费 `Fixup`（跨模块直接调用、尾调、runtime trampoline）；
  `M_CALL_IND`/`M_JMP_IND` 走 `@__x64_call`；所有 store 走 `@x64_store_addr`；
  `is_term` 加 `M_JMP_IND`。
- 边界：`FX_NONE` 路径必须与 M1 输出逐字节一致（这是回归保护）；不得自己解析
  符号（只读 fixup）。
- 验收：`mov eax,42` 的既有单测不变；新增“间接 jmp 以 `ret void` 结束”的文本
  断言；store 路径断言出现 `@x64_store_addr`。

#### M2-6 CLI 与构建脚本

- 目标：`src/main.c6` 的 `--lib`/`--lib-path`/`--lift-all`、多模块错误前缀、
  `--dump-symbols` 的模块前缀、`--stats` 新键、版本 `0.3.0-m2`；
  `scripts/build-wasm.sh` 透传 `--lib`/`--lib-path`。
- 边界：`tests/run.sh` 归 M2-8；CLI 不复制链接逻辑。
- 验收：`./build.sh`；单模块与多模块各一次提升；`--version` 输出；
  `--lib` 缺失时退出码非 0 且 `x64lang:` 前缀。

#### M2-7 runtime：`dlopen`/`dlsym`/`dlclose`/`dlerror` + SMC

- 目标：§8 的四个函数与句柄/引用计数/`dlerror` 缓冲；`__x64_smc(where, addr,
  width)`；模块元数据 extern 声明；`@x64_rt` 的读写只用窗口内偏移。
- 边界：不改 syscall 表；不引入 libc；所有整型 64 位；不假设 `long` 宽度。
- 验收：`tests/m2_runtime.sh`（自带 mock 提升模块）覆盖成功/失败/`dlerror` 清空/
  重复 `dlopen`/`dlclose` 到 0；wasm32 与 native 两份构建输出一致。

#### M2-8 夹具与测试

- 目标：§11 的夹具、构建命令、14 条腿、`PASS: x64lang M2`。
- 边界：只改 `tests/**`；M1 腿一条都不删；不依赖网络。
- 验收：`flock /tmp/x64lang-verify.lock ./tests/run.sh` 末行 `PASS: x64lang M2`。

#### M2-9 文档收尾

- 目标：`docs/semantics.md`（重定位/多模块/GOT/SMC/`dlopen` 覆盖表与“不支持”）、
  `docs/wasm.md`（`@x64_rt`、`@x64_store_addr`、`__x64_smc`、libdl 宿主契约）、
  `docs/design.md` §7（按本文 §0.5 的五条改口径，并注明“M2 起”）、`TODO.md`
  勾选、`README.md` 状态。
- 边界：不改本文；不写“已支持”而实际是硬错误的东西。
- 验收：三处文档与实现一致；`docs/semantics.md` 的覆盖表包含 §0.4 的全部条目。

## 11. 测试与验收

### 11.1 `tests/run.sh` 的结构

- 现有的 M1 各节原样保留，**一条都不删**；
- 新增 8–12 节（M2 腿），全部离线；夹具用 gcc 从 `tests/fixtures/m2/*.c` 现场
  构建，不提交二进制；
- 最后一行改为 `PASS: x64lang M2`；M1 腿失败同样置 `FAILED=1`，所以 M2 不可能在
  M1 红的情况下通过；
- 多模块构建两次 `.ll` 用 `cmp` 比较，`.wasm` 用 sha256 比较（沿用 M1 模式）。

### 11.2 夹具清单与构建命令

```sh
M2FIX="$BUILD/fixtures/m2"
mkdir -p "$M2FIX" "$BUILD/m2"

# DSO：导出 add/sub，固定 RELA（不要 DT_RELR）
DSO="-shared -fPIC -O1 -nostdlib -Wl,-z,nopack-relative-relocs"
# 主程序：ET_DYN、_start 入口、未定义符号留给 runtime（dlopen 走 trampoline）
MAIN="-pie -O1 -nostdlib -Wl,-e,_start -Wl,-z,nopack-relative-relocs \
      -Wl,--unresolved-symbols=ignore-all -Wl,-rpath,\$ORIGIN -L$M2FIX"

gcc $DSO  -Wl,-soname,libadd.so tests/fixtures/m2/libadd.c -o "$M2FIX/libadd.so"
gcc $MAIN -ladd              tests/fixtures/m2/main_add.c -o "$M2FIX/main_add"
gcc $MAIN                    tests/fixtures/m2/indirect.c -o "$M2FIX/indirect"
gcc $MAIN                    tests/fixtures/m2/dlopen.c   -o "$M2FIX/dlopen"
gcc $MAIN                    tests/fixtures/m2/smc_ok.c   -o "$M2FIX/smc_ok"
gcc $MAIN                    tests/fixtures/m2/smc_trap.c -o "$M2FIX/smc_trap"
gcc $MAIN                    tests/fixtures/m2/badcall.c  -o "$M2FIX/badcall"
gcc $DSO                     tests/fixtures/m2/libundef.c -o "$M2FIX/libundef.so"

# 可选负向夹具（工具链不支持该特性时跳过对应腿，见 §11.4）
gcc $DSO -fPIC -ftls-model=initial-exec tests/fixtures/m2/libtls.c \
    -o "$M2FIX/libtls.so" || true
gcc -shared -fPIC -O1 tests/fixtures/m2/libpacked.c -o "$M2FIX/libpacked.so" || true
```

`$ORIGIN` 在脚本里是普通变量展开，需要按上例转义；`MAIN` 里的
`--unresolved-symbols=ignore-all` 让 `dlopen`/`dlsym` 保持 `SHN_UNDEF`，
由 §8.2 的 runtime 绑定接管。

夹具构建后立刻用 `readelf` 做“夹具自检”（不满足就 FAIL，避免测试测了个空）：

```sh
readelf -d "$M2FIX/main_add" | grep -q "NEEDED.*libadd.so"
readelf -r "$M2FIX/main_add" | grep -q R_X86_64_PLT32
readelf -r "$M2FIX/indirect" | grep -qE 'R_X86_64_(GLOB_DAT|64)'
readelf -d "$M2FIX/libadd.so" | grep -q SONAME
```

若某个工具链拒绝 `--unresolved-symbols=ignore-all` 与 `-pie` 的组合，退化为
`gcc -shared -Wl,-e,_start` 构建 ET_DYN 主程序（`e_type` 仍是 `ET_DYN`，
`DT_NEEDED` 与 `_start` 都成立）；测试脚本二选一但只选一次，分支写死，不做
运行时探测循环。

### 11.3 正向腿

| 腿 | 内容 | 断言 |
| --- | --- | --- |
| L2 | 夹具构建 + `readelf` 自检 | 8 个文件存在、4 条 grep 命中 |
| L3 | 提升 `main_add --lib libadd.so` 两次 | 两个 `.ll` `cmp` 相同；`--stats` 的 `modules=2` |
| L4 | 跨模块调用形状 | `grep -c 'call void @x64_m1_.*_add(ptr %st)'` ≥ 1 |
| L5 | 三路运行 `main_add` | native / lifted-native / wasm 的 exit 码与 stdout 一致 |
| L6 | `indirect` 三路 | 函数指针调用与 native 一致；`.ll` 含 `@__x64_call` 与至少 2 行分派表 |
| L7 | `dlopen` 三路 | `dlopen("libadd.so")` → `dlsym` → 调用 → `dlclose`；三路一致 |
| L8 | `smc_ok` 三路 | 改写函数指针表后结果与 native 一致 |
| L9 | `smc_trap` | stderr 含 `self-modifying code at 0x`；退出 132；**不与 native 比较** |
| L10 | 未知间接目标（`badcall`） | 假指针调用 → `reason 4` + 132 |
| L13 | wasm 双构建 | 两次 sha256 相同（`scripts/build-wasm.sh` 已内建） |
| L14 | CLI | `--version` 是 `0.3.0-m2`；`--stats` 含 `modules/relocs/exports` |

### 11.4 负向腿

| 腿 | 命令 | 断言 |
| --- | --- | --- |
| L11 | 提升 `main_add` 但不给 `--lib` | 非 0 退出；stderr 含 `DT_NEEDED 'libadd.so'`；不留 `.ll` |
| L12 | `main_add --lib libundef.so` | stderr 含模块名、符号名、`GLOB_DAT`、偏移 |
| L12b | `main_tls --lib libtls.so` | 三条腿都是退出 0 且空 stdout（`7` → 写 `9` → 读回 `9`）；`.ll` 含一块 TLS、
`@x64_load_tls`、`@x64_tls_setup`，`TPOFF64` 槽为负数；否则 `skip:` |
| L12c | `libpacked-relr.so` + `main_packed`（若生成 `DT_RELR`） | 提升被接受并写出 IR；`relocs=` 等于 readelf 的 RELA 行数加 `.relr.dyn` 槽数；畸形副本（bitmap 先于地址字、槽越出映像）被拒绝；否则 `skip:` |
| L12d | 两个 `--lib` 声明同一 SONAME（`cp` 一份） | stderr 含 `two inputs claim SONAME` |

`skip:` 只在工具链确实无法生成该特性时打印，且不影响 `PASS`——这与
`docs/m1-design.md` §10 的“不伪造环境”一致。

### 11.5 判定

```text
$ flock /tmp/x64lang-verify.lock ./tests/run.sh
...
PASS: x64lang M2
```

- 版本号：`x64lang 0.3.0-m2`；
- 单模块腿（hello/sumloop/aluops/badop）必须仍然全绿；
- `c6c -I src -test src/x64/*.c6` 0 失败（新增模块各自带测试块）；
- `opt -passes=verify` 接受多模块 `.ll`；
- `git status` 干净（提交前）；
- 离线：不访问网络，不依赖 `LD_LIBRARY_PATH` 之外的宿主环境（测试脚本自己设置）。

## 12. 风险与未决问题

### 12.1 c6c 0.6.7 的坑（`docs/coding-style.md` §15 已记录，这里只说 M2 的新增面）

1. **可失败函数不返回聚合**：`x64.link` 的 `link_add_input` 等一律
   “填出参 + `T!error`”，不要写 `Linker!error`。
2. **错误码只追加**：`x64.elf`、`x64.machine`、`x64.link` 各自 `enum Error`
   从 1 递增，插入中间会让 `lift.c6` 的段号测试失败。
3. **枚举 32 位**：`MODULE_BASE`/`RT_BASE` 能放进 `enum Const`；`stack_base()`
   继续用函数返回 64 位。
4. **f-string 不插枚举成员**：枚举先赋给局部 `int` 再插值。
5. **`x /= 10` 在无符号上是坏代码**：`x64.link` 里若要做十进制/哈希格式化，
   写成 `x = x / 10`。
6. **`catch` 块必须以 `return`/`err()`/`goto` 结束**：`x64.link` 的错误恢复分支
   照此写。
7. **`struct Insn` 变大**：解码三张表（`Insn`/leaders/fixups）按程序里最大的
   `STT_FUNC st_size` 分配（`lf_insn_cap()`，硬闸 `MAX_INSNS = 65536`），所以
   `calloc` 仍与输入的函数大小同阶；新增 `u32 fixup` 不改变这一点，但不要在
   这个结构里塞字符串。
8. **新模块名必须是路径**：`src/x64/link.c6` → `module x64.link;`，`import` 不
   成环（`lift` → `lower` → `machine`，`lift` → `link`，`link` → `elf`）。

### 12.2 wasm32 与 4 GiB / 32 位指针

- 客户机地址始终是 `i64` 算术，窗口判定与宿主指针宽度无关（M1 已建立）。
- 新增的模块窗口是**独立全局**，只有实际大小进 wasm 线性内存：16 个模块 ×
  16 MiB（`IMAGE_MAX`）= 256 MiB，加 stack/heap/mmap/rt ≈ 276 MiB，远低于 wasm32
  的 4 GiB 上限，也低于常见引擎的 2 GiB 默认上限。M2 不引入“整段客户机地址空间”。
- `getelementptr [SIZE x i8], ptr @x64_mod_<n>, i64 0, i64 %off` 在 wasm32 上
  用 i64 索引，`%off < SIZE ≤ 16 MiB`，不会截断成 32 位。
- runtime C 里所有尺寸/地址用 `unsigned long long`；`memcpy`/`memset` 的长度
  仍用 `unsigned long`（M1 的教训：wasm32 的 `size_t` 是 32 位）。
- `@x64_rt` 是 64 KiB 的普通全局；trampoline 地址只是数值，不映射代码。

### 12.3 ELF 生态现实

- **现代工具链默认 `DT_RELR`**：M2 解码 packed bitmap（§1.5），把每个槽当作
  `R_X86_64_RELATIVE`；夹具仍固定 `-z nopack-relative-relocs` 以保持 M2 其他腿的
  `.rela.dyn` 形状可预期，L12c 单独构建打包版本。
- **`-fno-plt` 的 GOTPCREL 家族**：M2 只做“编码值一致性校验”，不重写；如果某个
  链接器把它留成需要改写的动态重定位，报 `unsupported relocation` 而不是猜。
- **PLT stub 地址作为数据**（`lea foo@plt`）：M2 不支持（§6.2），GLOB_DAT 槽里
  放的是定义地址。
- **`DT_SYMBOLIC`**：别只接受标签——链接期必须真的换成自优先（§1.5、S6j）。
  可观测的那处运行期差别（调用者相关 `dlsym`）按名字拒绝，不要静默按全局序。
  **版本化**：拒绝或忽略（§1.5），不要“看起来能跑”。
- **libc**：M2 的验收夹具自包含；真实 libc 的 TLS/IFUNC/大量符号会撞上 §0.4 的
  边界，属于 M3。

### 12.4 性能与体积

- dispatcher 的 case 数 = 提升函数入口数 + 去重后的基本块 leader 数（§6.6c）；
  `MAX_FUNCS_TOTAL = 65536` 与 `LF_MAX_BLOCK_ENTRIES = 1048576` 是 IR/二进制体积
  的硬闸，超出直接报错而不是悄悄退化。表本身按实际数量分配，dispatcher 的
  `calloc` 用 `total_funcs + nblocks + 4`（runtime trampoline 上限）而不是常量
  上限。case 数变多换来的是间接目标可落在任意块边界，而不是只能落在函数入口。
- 每个 store 多一次 `@x64_store_addr` 调用；LLVM 可能内联，但不要指望。M2 的
  目标是正确性，体积/冷启动预算在 M3 统一处理。
- `@x64_apply_relocs` 是线性循环，`RELOC_MAX = 8192`；表常量会被 LLVM 放进数据段
  （几百 KB 上限），这是可接受的。

### 12.5 未决问题（实施中若改变结论，先改本文再改代码）

1. **`jmp rel32` 到另一个函数中间**：M2 曾判硬错误；真实程序（解释器主循环、
   computed goto）会撞上。**已解决**：落在有长度符号内部的**合法指令边界**仍按
   `docs/semantics.md` §1 单独提升为入口（hot/cold split，uya-agent 的
   `.cold+0x5`）；**运行期**才知道的间接目标（跳转表、函数指针）现在按 §6.6c
   走块级 resume：dispatcher 认识每个基本块 leader，case 把目标写进 `%st.rip`
   并调用拥有该块的函数，函数的 `entry` 用 `switch` 跳回该标签。仍然拒绝的是
   非指令边界与定界歧义——它们没有 case，运行期 reason 4 trap，绝不猜测。
2. **PLT stub 作为间接目标**：如果某个客户程序把 `foo@plt` 的地址当函数指针用，
   M2 的 dispatcher 不认识这个地址（因为它没被提升），会 trap。是否值得为 `.plt`
   合成“读 GOT → 派发”的小函数？留作 M3 的可选项，M2 先记录为限制。
3. **`dlopen` 的路径规范化**：M2 用 SONAME/basename 精确匹配；真实程序可能传
   `./libfoo.so`、`/abs/libfoo.so`。是否在 `--lib` 里额外记录 basename 集合以放宽
   匹配？当前只做精确匹配 + basename，若夹具不够用再放宽（先改文档）。
4. **`--lib` 预载模块的 `DT_NEEDED`**：M2 会递归解析（BFS），所以一个从未被
   `dlopen` 的预载库的依赖也会被提升、映射、但**不初始化**。是否浪费体积？
   这是确定性的代价，M3 可以加 `--lazy-lib` 再优化。
5. **`fini` 是否在 `dlclose` 时跑**：M2 选择 NODELETE（不跑）。如果客户验收需要
   “打开→关闭→再打开会重新构造”，M3 的运行时提升/重置内存才有意义。
6. **错误消息的本地化**：全部英文（与现有代码/测试一致），不因 M2 改变。

---

## 附录 A — 新增错误码与消息清单（实现时逐条对照）

`x64.elf`（从 `TOO_MANY = 14` 之后追加）：

| 码 | 名字 | 触发 | 消息形态 |
| --- | --- | --- | --- |
| 15 | `DYNAMIC` | `PT_DYNAMIC` 损坏/未终止 | `dynamic section has no DT_NULL` |
| 16 | `DYN_TAG` | 必需 `DT_*` 缺失/形状错 | `DT_SYMENT is not 24` |
| 17 | `DYNSTR` | dynstr 越界/未终止 | `string offset past .dynstr` |
| 18 | `DYNSYM` | `.dynsym` 形状错 | `dynsym size is not a multiple of 24` |
| 19 | `RELOC` | 重定位表越界/不整除 | `relocation entry past end of file` |
| 20 | `RELOC_TYPE` | 类型不支持 | `unsupported relocation R_X86_64_TLSDESC at 0x…` |
| 21 | `RELR` | `DT_RELR` 表畸形 | `DT_RELR starts with a bitmap word` / `DT_RELR slot is outside the loadable image at 0x…` |
| 22 | `NEEDED` | `DT_NEEDED` 过多/命名坏 | `more DT_NEEDED entries than NEEDED_MAX` |

`x64.machine`（从 `BAD_SYM = 12` 之后追加）：

| 码 | 名字 | 触发 |
| --- | --- | --- |
| 13 | `PROGRAM` | program 形状不合法（模块数为 0、元数据不一致） |
| 14 | `MODULE` | 模块数为 0/超过 `MODULE_MAX` |
| 15 | `FIXUP` | fixup 索引越界/与指令不匹配 |
| 16 | `DISPATCH` | dispatcher case 超限/重复 |

`x64.link`（新模块，1 起）：

| 码 | 名字 | 触发 |
| --- | --- | --- |
| 1 | `OOM` | 分配失败 |
| 2 | `MISSING` | `DT_NEEDED` 找不到（含搜索位置） |
| 3 | `DUPLICATE` | SONAME 冲突 |
| 4 | `OVERLAP` | 模块窗口相交 |
| 5 | `UNDEF` | 符号无定义（含模块/类型/偏移） |
| 6 | `RELOC` | 重定位值计算失败（范围/落点） |
| 7 | `IFUNC` | IFUNC 符号 |
| 8 | `TOO_MANY` | 模块/导出符号/函数超限 |

完整消息（CLI 会加 `x64lang: <主输入>: ` 前缀；下面每条实际是一行，折行只为排版）：

```text
DT_NEEDED 'libadd.so' of 'main_add' not found (searched: --lib, --lib-path, $ORIGIN)
two inputs claim SONAME 'libadd.so': 'a/libadd.so' and 'b/libadd.so'
more than 16 modules (MODULE_MAX)
module 'libadd.so' at 0x0000000001100000 overlaps module 'main_add' at 0x…
libundef.so: relocation at 0x… (R_X86_64_GLOB_DAT) needs symbol 'undefined_here',
  which no module defines
libadd.so: unsupported relocation R_X86_64_TLSGD at 0x… (general-dynamic TLS needs
  __tls_get_addr, which M2 does not provide)
libadd.so: COPY relocation for 'foo', an STT_GNU_IFUNC symbol: a byte copy cannot
  hold a resolver's answer
main_add: init_array entry 0x… is not a lifted function
main_add: COPY relocation for 'x' has st_size 0
```

## 附录 B — 布局与 ABI 摘要（实现时照抄）

| 常量 | 值 | 备注 |
| --- | --- | --- |
| `MODULE_MAX` | 16 | 模块总数（含主程序） |
| `MODULE_BASE` | `0x10000000` | 第 0 槽 |
| `MODULE_SLOT` | `0x01000000` | 16 MiB |
| `IMAGE_MAX` | 16 MiB | 等于 `MODULE_SLOT`，见 `x64.elf` |
| `RT_BASE` | `0x06000000` | `@x64_rt` |
| `RT_SIZE` | `0x00010000` | 64 KiB |
| `RT_TRAMP_OFF` | `0x1000` | 第 i 个 trampoline = `RT_BASE + 0x1000 + 16*i` |
| `RT_DLERROR_OFF` | `0x2000` | `dlerror` 缓冲 |
| `RT_RANDOM_OFF` | `0x2100` | M3：`AT_RANDOM` 的 16 个字节（确定性，非密码学随机） |
| `HEAP_BASE`/`HEAP_SIZE` | `0x04000000` / 4 MiB | 沿用 |
| `MMAP_BASE`/`MMAP_SIZE` | `0x05000000` / 16 MiB | 沿用；`--backend=direct`、`--c99-target=c6os` 的线性内存窗口 |
| `MMAP_BASE_NATIVE`/`MMAP_SIZE_NATIVE` | `0x40000000` / 256 MiB | 仅 `--backend=c99 --c99-target=native`：窗口是 `.bss` 预留；**不能**压模块区 `[0x10000000, 0x20000000)`，否则所有 `--lib`/`--rtld` 程序链接期失败（`docs/wasm.md` §4） |
| `TLS_BASE`/`TLS_SIZE` | `0x20000000` / 1 MiB | 静态 TLS 窗口，§13 |
| `TLS_TCB_SIZE` | 256 | `TP` 之后的 TCB：`%fs:0`/`%fs:0x28` 落在其中 |
| `STACK_BASE`/`STACK_SIZE` | `0x7fffff010000` / 8 MiB | 沿用 `x64.machine.stack_base()` |
| `MAX_FUNCS` | 65536/模块 | 硬闸；表按 `STT_FUNC` 符号数分配 |
| `MAX_FUNCS_TOTAL` | 65536 | 硬闸 + dispatcher 上限 |
| `MAX_BLOB` | 16 MiB | 每模块 `PT_LOAD` 文件字节和，与 `IMAGE_MAX` 一致 |
| `RELOC_MAX` | 8192/模块 | 重定位表与 `apply_relocs` 上限 |
| `DYN_MAX` | 512 | `PT_DYNAMIC` 条目 |
| `NEEDED_MAX` | 16 | 每模块依赖数 |
| `EXPORT_MAX` | 16384 | 全程序导出符号 |
| `INITFN_MAX` | 128/模块 | 构造器数 |

运行时符号（IR 侧 `declare`）：

```llvm
declare i64 @__x64_syscall(ptr, i64, i64, i64, i64, i64, i64, i64) ; M1
declare i64 @x64_state_seg_base(ptr, i64)                       ; FS/GS 读
declare void @x64_state_set_seg_base(ptr, i64, i64)             ; FS/GS 写
declare void @__x64_bad_addr(i64, i64)                          ; M1
declare void @__x64_trap(i64, i64)                              ; M1，reason 1..4
declare void @__x64_smc(i64, i64, i64)                          ; M2：where, addr, width
declare i64 @__x64_dlopen(i64, i64)                             ; M2
declare i64 @__x64_dlsym(i64, i64)                              ; M2
declare i64 @__x64_dlclose(i64)                                 ; M2
declare i64 @__x64_dlerror()                                    ; M2
```

导出给 runtime 的模块元数据：

```llvm
@x64_mod_count = global i64 <N>
@x64_mod_names = global [<N> x ptr] [...]     ; DT_SONAME 或 basename
@x64_mod_soname = global [<N> x ptr] [...]    ; 无 SONAME 时为 null
@x64_mod_base = global [<N> x i64] [...]      ; 分配的基址
@x64_mod_size = global [<N> x i64] [...]      ; image_size
@x64_mod_preload = global [<N> x i64] [...]   ; 1 = 只经 --lib 给出
@x64_rt_base = global i64 100663296
@x64_rt_size = global i64 65536
```

只有带 `PT_TLS` 的程序才有下面这组（§13.4），否则一个字节都不发射：

```llvm
@x64_tls = global [1048576 x i8] zeroinitializer, align 16
@x64_tls_base = global i64 536870912
@x64_tls_size = global i64 1048576
@x64_tls_tp = global i64 <TLS_BASE + tp_off>
@x64_mod_tls_count = global i64 <M>            ; 只有带 PT_TLS 的模块计数
@x64_mod_tls_base = global [<M> x i64] [...]   ; 块的绝对客户机地址
@x64_mod_tls_off = global [<M> x i64] [...]    ; 相对 TP 的偏移（负数）
@x64_mod_tls_init = global [<M> x i64] [...]   ; .tdata 映像的绝对地址，0 = 没有
@x64_mod_tls_filesz = global [<M> x i64] [...] ; 要拷贝的字节数
@x64_mod_tls_size = global [<M> x i64] [...]   ; 整块 = filesz + .tbss
@x64_mod_tls_id = global [<M> x i64] [...]     ; DTV 的 1 基编号
declare void @x64_tls_setup(ptr)               ; runtime：把 TP 写进 %st 的 FS base
```

## 13. 静态 TLS（增量）

> 本节是追加的实现增量：§0–§12 与附录不改，与“TLS 一律拒绝”的旧表述冲突处以本节为准。
> 范围是**静态 TLS 的一个子集**，不是通用的 TLS 运行时。

### 13.1 范围与边界

- 单线程、单进程：线程指针是**程序常量**，没有 `__tls_get_addr()`、没有 DTV、
  没有每线程块；`fork`/线程仍不在范围内（§0.4）。
- 排布在**提升期一次算好**：`x64.link` 的 `link_assign_tls()` 遍历模块，
  `x64.elf` 只负责把 `PT_TLS` 读出来（§1.2 的 `has_tls`/`tls_*` 字段）。
- 解析的重定位：`R_X86_64_TPOFF64`、`R_X86_64_GOTTPOFF`（数据槽形式）、
  `R_X86_64_DTPMOD64`、`R_X86_64_DTPOFF64`。这四种是
  `-ftls-model=initial-exec` 的 DSO 与 local-exec 可执行文件真正产生的全部形式。
- 仍拒绝（带类型名与地址的硬错误）：`TLSGD`/`TLSLD`（需要 `__tls_get_addr()`）、
  `DTPOFF32`/`TPOFF32`（小代码模型变体，没有输入会产生）、
  `GOTPC32_TLSDESC`/`TLSDESC`/`TLSDESC_CALL`（描述符需要 GOT 对和解析器）。
  `GOTTPOFF` 若落在可执行段（说明初始执行访问没有被静态链接器松弛），也拒绝：
  改写寻址模式不是本模型敢猜的事。

### 13.2 布局（x86-64 TLS variant II）

```text
TLS_BASE + 0                    module 0 的块（主程序有 PT_TLS 时）
          ...                   之后按模块编号升序，每个有 PT_TLS 的模块一块
          tp_off                最后一个块按 16 对齐之后就是 TP
TP = TLS_BASE + tp_off          块全在 TP 之下 => 相对 TP 的偏移为负数
TP + 0                           TCB：%fs:0 自指针、%fs:0x28 canary
TP + TLS_TCB_SIZE               窗口末尾（TLS_BASE + TLS_SIZE）
```

- 块的起点按该模块 `p_align` 对齐；`p_align` 先夹到 4096，再取“不超过它的
  最大 2 的幂”，所以非 2 的幂的 `p_align` 不会浪费窗口也不会错位。
- 块大小是 `p_memsz`，其中前 `p_filesz` 字节来自 `PT_TLS` 的 `.tdata` 映像，
  其余是 `.tbss`——窗口本身是 `zeroinitializer`，所以 `.tbss` 不需要任何代码。
- `TLS_TCB_SIZE = 256` 覆盖 glibc/musl 用到的 TCB 头部（`%fs:0`、`%fs:0x28`
  canary、`%fs:0x10` 的 `dtv` 指针字段不会被 TLS 变量踩到）。
- 两种错误：模板不在模块映像内 → `RELOC`（带模块名、虚拟地址、
  `IMAGE_MAX` 常量都在错误里）；排布超过 `TLS_SIZE` → `TOO_BIG`。

### 13.3 重定位取值

| 类型 | 值 | 宽度 | 备注 |
| --- | --- | --- | --- |
| `TPOFF64` | `S_tls + A - TP` | 8 | `S_tls` 是块内偏移；须在 `i32` 范围内（variant II
下为负，高位全 1） |
| `GOTTPOFF` | 同上 | 8 | 写 GOT 槽（数据）；落在可执行段则硬错误 |
| `DTPMOD64` | 定义模块的 `tls_id` | 8 | 1 基，`__tls_get_addr()` 的第一个参数形态；模块没有块则 `RELOC` |
| `DTPOFF64` | `st_value + A` | 8 | 块内偏移：模板基址在相减中消掉，所以不出现绝对地址 |

`r_sym == 0` 的空符号是**本模块自己的块**（glibc 的 `libc.so.6` 就这么写它的
`TPOFF64`），此时整个值来自 addend。未定义的弱引用没有块，取 `def = 本模块`、
`S_tls = 0`，与 ELF 的宽松解析一致。

### 13.4 `%fs` 与元数据

- 每个上下文的 FS/GS base 就存在 `%x64.state` 的成员 3/4 里（沿用 M1 的
  `@x64_state_seg_base`/`@x64_state_set_seg_base`），所以 `%fs` 相对访存
  经过 `@x64_addr` 时落在最后一行窗口——TLS 窗口（§13.2），行序在 rt 之后。
- 初始 `%fs` 由 runtime 的 `x64_tls_setup(ptr %st)` 设置：它只把 `@x64_tls_tp`
  写进成员 3。`@_start` 在 `@x64_apply_relocs()` 之前调用它，构造器/析构器/
  IFUNC 解析器用的临时状态（`lf_emit_state_init`）也调用同一个函数——那些路径
  同样是客户机代码，同样会读 `%fs`。
- 初始化映像的拷贝是 `@x64_load_tls()`：两端都走 `@x64_addr`，所以默认窗口模型
  和 `--soft-mmu` 模型（数据在私有 arena 里）都是对的。软 MMU 的窗口表把 TLS
  窗口作为第 5 行以 kind 2（清零 RAM）映射，映射发生在拷贝之前。
- 没有 `PT_TLS` 的程序不发射 `@x64_tls*`、`@x64_mod_tls_*`、`@x64_load_tls`、
  `x64_tls_setup` 的 declare，窗口表也不多那一行：产物与之前逐字节相同
  （`tests/expected/default-artifacts.sha256`）。

### 13.5 验收

- 单元测试：`src/x64/elf.c6` 的 `PT_TLS` 解析两条、`src/x64/link.c6` 的布局与
  四种重定位取值两条（含“没有 `PT_TLS` 时零成本”与超预算 `TOO_BIG`）。
- 端到端 L12b：`main_tls --lib libtls.so`，原生、提升后原生、wasm32 三条腿都是
  退出 0，且 `get() == 7`、`set(9)` 之后 `get() == 9`；`.ll` 里必须有一个块、
  `@x64_load_tls`、`@x64_tls_setup`，且 `TPOFF64` 槽是负数。
- 静态 BusyBox 的 `%fs:0x28` canary 腿不变（那个程序没有 `PT_TLS`，路径与之前
  完全一样）。
