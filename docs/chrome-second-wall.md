# Chrome 第二堵墙：PartitionAlloc 32 GiB GigaCage 预保留与 wasm32 4 GiB 线性内存

（2026-12-15；产物 `/media/winger/_dde_data/xl-out/r6/chrome.wasm.{0..7}`，
x64lang `b0d9d19`；宿主 `/usr/lib/chromium/chromium` Build ID
`5723d9fd6a6db768504c478e26031ac5ca205ab9`，Chromium 139.0.7258.66 PIE，
guest image base `0x10000000`。）

## 〇、结论

r6 已跨过 reason 6（`0x18935565` 的 `movaps` 对齐 trap），但随即在
`0x1892ff39` 撞上 **reason 3（`int3`）**，exit 132、stdout 0 B。直接原因不是
栈对齐/`getrandom`/线程模型，而是：

1. **`0x8934cc0`（`PartitionAddressSpace::Init`）在 `0x8934d58` 调用
   `0x892f970`，请求 `0x800000000`（32 GiB）对齐 32 GiB 的匿名只读预留**
   （`mmap64` 实参 `hint=0xed000000000`、`len=0x800000000`、`prot=0`、
   `flags=0x22`、`fd=-1`、`off=0`）。
2. direct_host / c6os adapter 的 soft-MMU `mmap` 窗口（kind 3）只有
   **16 MiB**（基址 `0x80000000`，module 第 100 行），且实现拒绝落在窗口外的
   非零 hint，返回 **`-EINVAL`（errno 22）**；两次相同的 `mmap64` 尝试均失败后
   `0x892fc40` 返回 0。
3. `0x8934cc0` 检查返回值非零失败，走 `0x8935256: call 0x892fef0` 致命路径；
   该路径拼 `"error"` 后在 `0x892ff39: int3` 停机，x64lang 报 reason 3。

**根因分类（见 §四）**：这是 **(a) wasm32 4 GiB 线性内存/VA 的结构性限制**，
不是 (b) 软 MMU 窗口参数可调、不是 (c) Chrome flag/env 可关、也不能用
(d) 在 4 GiB 内返回一个 guest VA 假装成功来绕过：

- 32 GiB 连续预留超过 wasm32 线性内存上限（4 GiB，实测 `memory.grow` 到
  65536 页成功，仅 4 GiB）。
- 该 mmap 的 `alignment = 32 GiB`。在 4 GiB guest VA 内，唯一 32 GiB 对齐的
  地址是 `0`，而 `0` 被 `0x8934cc0` 当作失败（`test %rax,%rax; je fatal`），
  所以**不存在**一个能通过对齐检查且非零的 4 GiB 内返回值。
- 即使 hack 返回 `0x800000000` 绕过初始化，Chrome 紧接着就访问
  `base+0x1000`（`0x892f7f0` 的 `mprotect`/`pkey_mprotect` 路径），不是
  "只保留不用的区域"；且 32 GiB 笼子与 4 GiB 线性内存之间必然产生模 4 GiB
  的地址别名（PartitionAlloc 两个 16 GiB pool 会整段重叠）。

因此对**未修改的 Chrome 139 二进制**，第二堵墙是结构性的：需要 64 位 guest
VA（wasm64/memory64 或带分页的 VA 虚拟化），或者重编 Chrome 去掉
GigaCage/V8 sandbox/pointer compression 等大 VA 保留；现有的 flag 和软 MMU
窗口几何都解决不了。后续还有 16 GiB configurable pool、4 GiB V8 pointer
compression cage、1 TiB V8 sandbox、Oilpan CagedHeap 等多笔独立大 Va 预留
（§三），即使单独修掉本堵墙也仍在 4 GiB 预算之外。

> **更正旧文档**：`docs/chrome-first-trap.md` §6.3 / c6os 旧记录把 direct_host
> soft-MMU `mmap` 窗口写成 256 MiB，那是 native C99 后端的
> `MMAP_SIZE_NATIVE=268435456`（`src/x64/machine.c6`）。direct wasm 模块实际
> 编码的 mmap 行是 **16 MiB**（`src/x64/wasm/module.c6:6996`：
> `soft.rows[2].size = 0x1000000ull`），实测窗口表也确认为
> `base=0x80000000 size=0x1000000 host=0x144e7000 kind=3`。这不改变根因判断
> （32 GiB 无论 16 MiB 还是 256 MiB 都放不下），但数字应以本文件为准。

## 一、基线现场与调用链

### 1.1 产物/宿主

- 产物：`/media/winger/_dde_data/xl-out/r6/chrome.wasm.{0..7}`（8 片，leader +
  7 followers）；direct wasm 模块 `mem_pages=6214`（407,240,704 B），未声明
  memory 上限，host 可 grow。
- 宿主：Node `direct_host`（探针版 `/tmp/wall2/dh_probe.mjs`）和 c6os `adapter`
  （`/tmp/wall2/adapter-r6.mjs`）。两边 baseline 都是：
  `trap at 0x1892ff39 reason 3`、exit 132、stdout 0 B。
- 窗口表探针（direct_host 启动时）：116 行；关键行：
  - row[100] `base=0x80000000 size=0x1000000 host=0x144e7000 kind=3`（mmap）
  - row[114] `base=0x95d60000 size=0x100000 host=0x1743d000 kind=2`（TLS）
  - row[115] `base=0x7fffff010000 size=0x801000 host=0x1753d000 kind=2`（stack）
  - `win_end=0x17d3d000`。

### 1.2 mmap 请求与失败

direct_host 日志（`/tmp/wall2/base.err:122-123`）：

```text
PROBE mmap hint=0xed000000000 len=0x800000000 prot=0x0 flags=0x22 fd=-1 off=0x0 -> 0x-16 (row base=0x80000000 size=0x1000000)
PROBE mmap hint=0xed000000000 len=0x800000000 prot=0x0 flags=0x22 fd=-1 off=0x0 -> 0x-16 (row base=0x80000000 size=0x1000000)
trap-dump: rip=0x000000001892ff39 reason=3 (undefined instruction)
```

- `0x-16` 是探针把 `BigInt(-22)` 以 hex 打印成 `-0x16`，即 **errno 22
  (`EINVAL`)**，不是 `-16`。trap 现场 `rdx=0x16`、`rcx=0x22` 也对应 22/0x22。
- `hint=0xed000000000` = `0xed << 36` = 474 × 32 GiB，是 32 GiB 对齐的合法
  user VA（来自 `0x892feb0` 的随机地址，再由 `0x892f970` 用 `-alignment`
  掩码对齐）。它落在 `[0x80000000, 0x81000000)` 之外，shim 按规则返回
  `-EINVAL`。
- 即使 shim 忽略 hint、按窗口基址走，`len=32 GiB` 也远超 16 MiB 窗口，会因
  `at + want > host + size` 得到 `-ENOMEM`。两种情况下 `0x892fc40` 均返回 0。
- `0x892fc40`（`0x892fc73` 与 `0x892fcf1`）在失败时对**同一组参数**尝试两次
  `mmap64`（`addr=hint, len=32 GiB, prot=0, flags=0x22, fd=-1, off=0`），两次
  都失败后记录 errno 到全局 `0x10d82030` 并返回 NULL。

### 1.3 为什么是 fatal `int3`

`0x892f970` 失败返回 0；`0x8934cc0` 在 `0x8934d58` 之后检查返回值：

- 失败分支 `je 0x8935256` → `call 0x892fef0`（致命处理函数）→ 构造
  `"error "`（trap 时栈上 `[rsp]=0x202000726f727265`，`[rsp+8]=0x16`，
  `rsi=0x116cd609` = 字符串 VA `0x10000000+0x16cd609`）→
  `0x892ff39: int3`（`cc`，后随 `0f 0b`）→ reason 3、exit 132。
- 成功路径（若有）：把基址写入全局 `0x10c40000`，把 `base+0x400000000`
  写入 `0x10c40008`，并调用 `0x892e220` 两次登记 2 个 16 GiB pool（type 1
  `[base, base+16GiB)`、type 2 `[base+16GiB, base+32GiB)`）。
- `0x8934e6b` 还检查可选的 configurable 256 MiB pool（见 §三）；本 run 未走到
  这里，就被 32 GiB 失败截断。
- rbp 链（direct_host）：`#0 0x7fffff810c90 [rbp+8]=0x1893525b`（fatal 调用
  返回点 `0x893525b`）→ `#1 ...=0x18935581` → `#2 0x7fffff810d50
  [rbp+8]=0x18943f74`（`0x89353e0` 配置帧）→ `#3 ...=0x1893b259` →
  `#4 ...=0x1893abdd` → `#5 ...=0x20f6e4e9` → `#6 0x20f53d60`；这与
  `0x8934cc0 → 0x89353e0` 的分配器初始化链一致，和旧的 `0x8935565` 对齐
  trap 帧无关。

### 1.4 反汇编依据（关键指令）

`0x8934cc0`（`PartitionAddressSpace::Init`）：

- `0x8934d58: call 0x892f970`，调用前 `rdi=0`（hint）、
  `rsi=0x800000000`（size）、`rdx=0x800000000`（alignment）、`rcx=0`
  （addend）、`r8=0xffffffff00000000`（accessibility config，低 32 位 0）、
  `r9=0`，栈参数 `0xfd`（region type，成功后用于 `prctl(PR_SET_VMA)` 名索引）
  和 `-1`（fd）。
- 成功返回后 `0x10c40000 = base`，`0x10c40008 = base+0x400000000`。

`0x892f970`（`AddressPoolManager` 的 AllocPages/Reserve 包装）：

- `0x892f9bd: call 0x892feb0` 取随机 hint；`0x892f9cb: and %rbx,%rdi`
  其中 `rbx = -alignment`；`0x892f9d1: add %r12,%rdi`（addend=0）。
- `0x892f9de: call 0x892fc40`（真正 mmap 包装）。
- 返回后检查 `0x892f9f7` 的 `(ret & (alignment-1)) == rcx`；不对齐则
  `munmap` 重试；最坏返回 0。

`0x892fc40`：

- 入口把 `r8d` 存为 `r15d`（fd=-1），`ecx` 存为 `r14d`（region type=0xfd），
  `rdx` 存为 `rbx`（config，低 32 位是 prot 表索引）。
- `0x892fc67: mov $0x22,%ecx`，`0x892fc73: call mmap64@plt`；prot 查表
  `0x2094a0c`（`0,1,3,3,5,5,7,7`），索引 0 → `PROT_NONE`；`fd=-1`、`off=0`。
- 失败后在同函数内重试一次，仍失败则返回 0；成功则在 `0x892fd16` 起按
  `r14d-0xfb` 查 `0x109fb080` 的名字表，调用
  `prctl(PR_SET_VMA=0x53564d41, 0, addr, len, name)`。

### 1.5 为什么不是 Chrome flag / env 问题

用 r6 + c6os adapter 同一批 wasm 连续跑两组 argv（`/tmp/wall2/adapter-r6.log`）：

| run | argv | 结果 |
|---|---|---|
| #1 | `chrome --version` | `trap at 0x1892ff39 reason 3`，exit 132，stdout 0 B，`syscalls={"getrandom":4}`，`run=166.1 ms`，`guestCalls=6 kernelCalls=4`，followers=7 |
| #2 | `chrome --headless=new --no-sandbox --disable-gpu --single-process --no-zygote --disable-dev-shm-usage --disable-features=PartitionAllocBackupRefPtr --enable-features=PartitionAllocFewerMemoryRegions --dump-dom about:blank` | **同一 PC/同一 reason**：`0x1892ff39` reason 3，exit 132，stdout 0 B，`syscalls={"getrandom":4}`，`run=7.9 ms` |

- `0x8934cc0` 的 32 GiB 预留是无条件编译期行为，不经过 argv/env 解析；
  这些是 `_start` 之前的分配器初始化（构造器）的一部分。
- 二进制里确实有 `PartitionAllocFewerMemoryRegions`（字符串 `0x166f9c5`，
  Feature 结构文件偏移 `0x1481498` → `0x10c3f768`）和
  `PartitionAllocBackupRefPtr`（字符串 `0x16bec95`，结构文件偏移 `0x14814b0` →
  `0x10c3f778`），但 `0x8934cc0` 的 32 GiB 映射调用在 feature 检查之外；
  实测启用/禁用 flags 均不改变 PC 和 reason。
- `--no-sandbox` 只关 Chrome sandbox；它不关 PartitionAlloc GigaCage，也不关
  V8 sandbox/pointer-compression cage。二进制字符串里也没有 `--no-v8-sandbox`
  这类开关。

## 二、绕过实验：32 GiB 映射成功之后立刻遇到第二道（lifting）墙

为了区分"只是 mmap 调用被窗口拒绝"还是"整个 VA 模型不成立"，在 `/tmp` 的
direct_host 副本 `/tmp/wall2/dh_hack.mjs` 上做了最小 hack
（`CAGE_HACK=1 CAGE_BIG256=1`）：

1. `memory.grow(65536 - 6214)`：pages `6214 -> 65536`，成功（407 MB → 4 GiB，
   约 3 ms）；这是 wasm32 能给出的全部线性内存。
2. 找到窗口表 row[114]（TLS，`base=0x95d60000 host=0x1743d000 size=0x100000
   kind=2`），把 `size` 改成 `0xf6a2a0000`，使该行覆盖
   `[0x95d60000, 0x1000000000)`（到 64 GiB）。这样 `__w_xlate` 的二分查找
   会把 `0x800000000..0x1000000000` 也路由到该行；由于 wasm32 宿主偏移是
   i32，`host + (va - base)` 实际按 2^32 回绕，4 GiB 以上的每个地址都会与
   4 GiB 内的地址别名。
3. 在 `mmap` shim 里：对 `len=0x800000000` 返回 `0x800000000`，对后续
   `len=0x10000000` 返回 `0x840000000`；其余窗口外 hint 仍走 bump。

结果（`/tmp/wall2/hack1.err`）：

```text
HACK grow: pages 6214 -> 65536 (old=6214)
HACK row[114] base=0x95d60000 host=0x1743d000 size 0xf6a2a0000 (ends 0x1000000000)
PROBE mmap hint=0xed000000000 len=0x800000000 prot=0x0 flags=0x22 fd=-1 off=0x0 -> 0x800000000
PROBE syscall nr=157 a1=0x53564d41 a2=0x0 a3=0x800000000 a4=0x800000000
trap-dump: rip=0x000000001892f845 reason=4 (unknown control-flow target)
```

- 成功了：32 GiB mmap 返回 `0x800000000`，`0x8934d58` 认为成功，Chrome 走到
  `0x892fd16` 的 `prctl(PR_SET_VMA=0x53564d41, 0, 0x800000000, 0x800000000,
  "…")`（syscall 157；direct_host 返回 0），并继续初始化。
- 但随即在 guest `rip=0x1892f845`（chromium `0x892f845`）报 **reason 4
  (unknown control-flow target)**。寄存器：`rax=0x800000000`，
  `rcx=0`，`rdx=0xffffffff00000003`，`rsi=0x1000`，`rdi=0x800001000`，
  `r14=0x20d890c0`，`r15=0x4000`；栈上 `[rsp]=0x189317bc`（返回点
  `0x89317bc`）、`[rsp+8]=0x800200000`，以及 `"spansize"`/`"slotsize"`。
  也就是**分配器已经在 `base+0x1000` 处提交/设置页权限**，并没有把 32 GiB
  预留当空壳。
- 调用链：`0x8930dc0`（PartitionRoot 初始化路径）→ `0x89317b7:
  call 0x892f7f0`，`rdi=base+0x1000=0x800001000`、`rsi=0x1000`、`rdx` 低
  32 位 `=3`（`PageAccessibilityConfiguration`，0..7 枚举）、`ecx` 来自
  `0x5c(%r14)`；`0x892f7f0` 内部 `0x892f82b: notrack jmp *%rax` 跳表分发
  到 case `0x892f845`。外层帧链 `0x89317bc → 0x893b6bb → 0x893abdd → …`。

### 2.1 为什么 reason 4 是独立的 lifter 覆盖缺口

`0x892f7f0` 的跳转表在 `0x20949e8`（`lea` 于 `0x892f81d`；7 项 rel32）：

| case 索引 | 目标 |
|---|---|
| 0, 1 | `0x892f82e` |
| 2 | `0x892f894` |
| 3, 4 | `0x892f845` |
| 5, 6 | `0x892f838` |
| 7 | `0x892f852` |

`0x892f845` 不在 x64lang 的 lifted 块/resume 表里，所以间接跳转无法命中，
报 reason 4。原因在 `src/x64/lift/discover.c6` 的 rel32 表种子扫描：

- `lf_table_section_at` 要求节大小 `s->size <= LF_MAX_DATA_SCAN`；
- `LF_MAX_DATA_SCAN = 16 * 1024 * 1024`（`src/x64/lift/driver.c6:39`）；
- Chromium `.rodata` vaddr `0x1548100`、大小 **`0x1094908`
  （17,385,736 B）**，比 16 MiB 上限多 **608,520 B**；
- 于是整个 `.rodata` 被跳过，`0x20949e8` 的 rel32 表没有被重新种下，
  `0x892f845` 等 case 块没有提升。

这与 32 GiB 墙正交：即使把 `.rodata` 扫描上限提高/改成按 LEA 基点流式扫描
并重新 lift 以修掉 reason 4，hack 仍然依赖模 4 GiB 别名（不健全），且接下来
还有 §三的大 VA 预留。把 `.rodata` 上限修掉的价值是让实验能继续暴露下一个真实
墙，不是解决第二堵墙本身。该修复及重 lift 复测见 §七。

## 三、Chrome 139 在启动早期还有多笔大 VA 保留

即使只把 PartitionAlloc GigaCage 32 GiB 这一笔"糊"过去，静态反汇编已经能
定位到多笔互相独立、总量远大于 4 GiB 的预留：

| 位置/函数 | 请求/行为 | 失败字符串/证据 |
|---|---|---|
| `0x8934cc0`（本轮第二墙） | `0x800000000` = 32 GiB，对齐 32 GiB（2×16 GiB GigaCage pool） | fatal `0x892fef0` → `int3 0x892ff39` |
| `0x8934e6b`/`0x8934eab`（同函数后续） | 可选的 configurable pool：`0x10000000` = 256 MiB，对齐 256 MiB；只有 config 字节条件满足且全局 `0x10c40018 == -1` 才做 | `0x892f970`；本 run 未执行到 |
| `0x8930030`（调用者 `0x8936877`） | `0x400000000` = 16 GiB，对齐 4 KiB；配套 `syscall(319=memfd_create)` + `ftruncate64(16 GiB)`，字符串 `0x15dee6a "configurable_pool_shadow"` | `0x892f970` |
| `0x42e2cf3`（`0x42e2be0` 内） | 4 GiB（`0x100000000`）V8 pointer-compression cage，对齐 4 GiB；随后还有 128 MiB（`0x8000000`）、256 MiB（`0x10000000`）子空间和 `pkey_mprotect` | fatal string `0x184d0cb "Failed to reserve virtual memory for process-wide V8 pointer compression cage"`，xref `0x42e3291` |
| `0x45efc30`/`0x45f0000`（V8 sandbox） | 默认 8 GiB、可至 1 TiB（`0x10000000000`，`movabs` 于 `0x45efe45` / 写入 `[rbx+0x10]` 于 `0x45f020f`），对齐 4 GiB；映射 `0x900000000`、`0x10900000000`、`0x11200000000` 等 | fatal string `0x15d6c7f "Failed to reserve the virtual address space for the V8 sandbox"`，xref `0x45effcb` |
| `0x4a25760`（Oilpan CagedHeap） | 通过虚拟地址空间 vtable 预留 cage，随后 commit | fatal strings `0x1a2e0fd "Oilpan: CagedHeap reservation."`（xref `0x4a25712`）、`0x1a7b680 "Oilpan: CagedHeap commit CageHeapLocalData."`（xref `0x4a257d2`） |

结论：Chrome 的多个堆/沙箱都假设自己拥有独立的 64 位 VA 区段和对齐；在
wasm32 的单块 4 GiB 线性内存里，它们既无法同时容纳，也无法通过取模别名保持
隔离和 32 GiB 对齐语义。换 flag 只影响其中个别功能，不能把编译期的大 cage
全部关掉。

## 四、分类判断（(a)～(d)）

| 类别 | 判断 | 依据 |
|---|---|---|
| **(a) wasm32 4 GiB VA 结构限制** | **是，根因** | 32 GiB 连续且 32 GiB 对齐的预留；wasm32 线性内存最大 4 GiB（实测 grow 到 65536 页成功即上限）；Chrome 启动早期还有 16 GiB/4 GiB/1 TiB 等独立区域；4 GiB 内不存在非零的 32 GiB 对齐基址 |
| **(b) 软 MMU 窗口策略可调** | **否** | direct 模块 mmap 行固定 16 MiB（`module.c6:6996`），旧文档的 256 MiB 是 native C99 常量；即使把行扩到软设计上限 128 MiB 或填满 4 GiB，也远小于 32 GiB，且其他窗口（407 MB image、8 MiB stack、TLS 1 MiB 等）已占用线性内存 |
| **(c) Chrome flag/env 绕过** | **否** | 32 GiB 在 `_start` 前无条件执行；`--version` 与完整 headless/feature flags 两组都在同一 PC `0x1892ff39` reason 3 停下；无禁用 GigaCage/V8 sandbox 的可用 flag |
| **(d) 让 32 GiB 请求成功（返回 4 GiB 内 guest VA）** | **否/不安全** | 返回基址必须非零且 32 GiB 对齐；4 GiB 窗口内唯 32 GiB 对齐值为 0（被当失败）；若返回窗口外/别名地址，Chrome 立刻在 `base+0x1000` 提权/提交页，且两个 16 GiB pool 在模 4 GiB 下整段别名，破坏隔离语义 |

**综合判定**：对这份 stock Chrome 产物，第二堵墙是 **(a)**，不是可通过 x64lang
软 MMU 参数或运行参数绕过的策略问题。实验里的 cage hack 只是用于验证"越过
mmap 之后会发生什么"的探针，不是可交付的修复；它本身依赖不健全的 4 GiB 别名，
并立即暴露出另一个独立问题（`.rodata` > 16 MiB 导致 rel32 表未种子化，reason 4；已在 §七 根因修复并重测）。

## 五、复现与证据

所有实验都在 `/tmp` 副本或本 x64lang worktree 进行，未改 `/media/.../xl-out/r6`：

- 基线 direct_host 探针：`/tmp/wall2/dh_probe.mjs`（`direct_host.mjs` 副本，
  只加 `PROBE` 打印）；运行命令形态：
  `node /tmp/wall2/dh_probe.mjs /media/winger/_dde_data/xl-out/r6/chrome.wasm.0 --part .../chrome.wasm.1 ... --part .../chrome.wasm.7 --timing --trap-dump --expect-exit 0`。
  日志：`/tmp/wall2/base.err`（`PROBE` 与 trap-dump）、`/tmp/wall2/base.out`。
- cage hack：`/tmp/wall2/dh_hack.mjs`，环境 `CAGE_HACK=1 CAGE_BIG256=1`；日志
  `/tmp/wall2/hack1.err`、`/tmp/wall2/hack1.out`。
- adapter 两组 argv：`/tmp/wall2/adapter-r6.mjs`（加载 8 片 r6 到 c6os
  `adapter.mjs` 的 `createRuntime({guestModules})`，`PROBE_ARGSETS` 传入两组
  argv）；日志 `/tmp/wall2/adapter-r6.log`、结果
  `/tmp/wall2/adapter-r6.{0,1}.json`。
- 二进制反汇编（只读）：`objdump -d --start-address=0x8934cc0
  --stop-address=0x8935600 /usr/lib/chromium/chromium`；`0x892f970..0x892fd80`；
  `0x892f7f0..0x892f8c0`；跳表 `0x20949e8`；字符串/节表用 `readelf -S`。
- 已按这条路径从 x64lang 侧修掉 reason 4 根因：`.rodata` 不再受
  `LF_MAX_DATA_SCAN` 整节跳过（改为窗口化扫描），并一并修掉重 lift 暴露的
  rel32 表种子与 synthesised body 冷块扩展问题，对 `0x892f845` 加了回归；完整修复、重 lift
  与 cage hack 复测结果见 §七。此工作不改变 §四 的结构结论。

## 六、对 c6os 可行性的含义

- 对"原样 stock Chrome 二进制 + wasm32 4 GiB 线性内存"路线：第二堵墙不是
  线程/futex，而是启动早期分配器的 32 GiB/16 GiB/4 GiB/1 TiB VA 预保留；
  在 4 GiB 内无法满足，因而**当前不可行**（与 `docs/chrome-runtime-first-run.md`
  和 `docs/chrome-firmware-feasibility.md` 的结论一致）。
- 若要继续走通，需要产品/架构级改动，至少满足其一：
  1. 64 位 guest VA/memory64 且大于 4 GiB 的线性内存/分页虚拟化（非当前
     wasm32 产物能力）；
  2. 从源码重编 Chrome，关掉/缩小 PartitionAlloc GigaCage 与 BRP、V8 sandbox/
     pointer-compression cage、Oilpan CagedHeap 等（不再是"提升现成二进制"）；
  3. 另做完整的 64 位 VA 模拟/分页层并重新评估性能与隔离语义。
- 任何"再多加一个 syscall case / 调大窗口 / 加一个 `--disable-*` flag 就能过"
  的说法，都不符合本次实测。

## 七、`.rodata` 扫描上限的根因修复（2026-12-15）

§二 记录的 `0x1892f845` reason 4 有一个直接的 lifter 根因，但修复并不止
16 MiB 那个整节上限：只去掉扫描上限后重新 lift，八片仍全部通过
`new WebAssembly.Module`，可 cage hack 仍在同一个 `0x1892f845` 停下，直到
rel32 跳转表种子上限与 synthesised body 冷块扩展一起修掉才跨过去。
下面是完整修复、回归测试、重 lift 与 cage hack 复测。本节不改变 §四 关于
stock Chrome 在 wasm32 4 GiB VA 下不可行的结构结论。

### 7.1 扫描上限根因与窗口化修复

- 旧代码在 `src/x64/lift/driver.c6:39` 定义 `LF_MAX_DATA_SCAN = 16 * 1024 *
  1024`，并在 `lf_table_section_at`（`discover.c6`）、`lf_seed_data_refs`、
  `lf_seed_stripped_pointers` 三处把 `section->size > LF_MAX_DATA_SCAN` 的节
  整节跳过。Chromium `.rodata`（vaddr `0x1548100`）大小 `0x1094908` =
  **17,385,736 B**，只比 16 MiB 多 608,520 B，却让 `0x20949e8` 的 rel32 表
  完全不可见；它的 case `0x892f845` 没被提升为 dispatcher 块，于是 guest
  `0x1892f845` 报 reason 4。
- 根因修复不是把常数调大后不管内存/时间：删除 `LF_MAX_DATA_SCAN`，在
  `driver.c6` 用 `LF_DATA_SCAN_WINDOW = 4 * 1024 * 1024` 只界定内层循环的
  窗口。节的字节数本来已由 ELF 解析器的 `FILE_MAX`（1 GiB）与 `IMAGE_MAX`
  （1 GiB）及 `has_bytes()` 约束；`bytes_of()` 返回已加载 image 的零拷贝
  slice，扫描不按节大小分配内存，时间与真实文件字节数保持线性。窗口是 8
  的倍数，8 字节绝对指针或 4 字节 rel32 表项不会跨窗口。
- `discover.c6` 中三处对节大小全有或全无的判断都被去掉；绝对指针扫描新增
  `lf_data_word` 并在 `LF_DATA_SCAN_WINDOW` 窗口里遍历 `code.len / 8` 个字，
  rel32 节点的表扫描仍只遍历 `has_bytes()` 认可的 `.rodata*` / `.data*` /
  `.got*` 节。

### 7.2 次级上限：rel32 表种子与按函数自身的表扩展冷块

只修 §7.1 后，`/tmp/wall2/dh_hack.mjs`（`CAGE_HACK=1 CAGE_BIG256=1`）在
`0x1892f845` 仍然 reason 4。为定位它，对 Chromium 主模块按
`lf_seed_rel32_tables` 的 pass 1/pass 2 规则做了一次只读模拟，实测：

- LEA 候选基点去重后 **152,488** 个，低于 `LF_MAX_REL32_BASES = 262,144`
  （没有撞上限）；
- 通过 8-entry 验证的表 **17,321** 个，合法表项 **352,034** 个，去重目标
  **136,707** 个；
- `0x20949e8` 那张表之前已有约 **177,964** 个表项；旧的
  `LF_MAX_REL32_ENTRIES = 65,536` 在表之前就耗尽预算，`lf_seed_rel32_entries`
  遇到 `*added >= 65,536` 直接 `break`，目标表的 entry 一个都没种下；
- 旧 `LF_TABLOCK_MAX = 4,096` 也会把 `0x892f845` 从 `lf_note_table_target`
  的冷块列表里丢掉（且旧实现是逐项线性查重，加上 `lf_bound_linear` 每个
  synthesised body 线性扫全列表，放开上限会退化成二次复杂度）；
- 旧 `LF_MAX_REL32_TABLE = 4,096` 截断了一张真实的 5,597 项表。

对应修复（`src/x64/lift/driver.c6`、`src/x64/lift/discover.c6`）：

- `LF_MAX_REL32_ENTRIES = 1,048,576`（实测全量的约 3 倍），
  `LF_MAX_REL32_TABLE = 16,384`（最长表的约 3 倍），并把预算检查移到读表循环
  开头，预算耗尽后不再继续扫描；
- 删除模块级 `tablock` 目标列表，不再在 `lf_bound_linear` 里按
  `(start, start+LF_SYNTH_NEAR_MAX]` 拉取整个模块的所有表目标。改为：只有当
  synthesised body 的线性解码**自己解码到** `lea table(%rip)` 时，才调用
  `lf_note_body_table` 读该表的 signed 32-bit 项（同一套连续两个非 text 即停
  的证据规则与表项上限），把落在 `(start, min(end, start+NEAR_MAX)]` 的最远
  目标并进 `tneed`。这样只有真正拥有该 switch 表的函数为其冷块延长身体；
  若只是把旧模块级列表的上限放开，它会把邻近函数的表目标也算到每个 body
  上，Chromium 实测会把输出从约 7.4 GB 推到 13.8 GB、块数翻近一倍并使单片
  超过 V8 的 1 GiB 上限；按 body 自身 LEA 限定后恢复到 `r6` 同量级；
- `LF_MAX_REL32_BASES` 保持 262,144（Chrome 实测 152,488，未撞，仍有约 1.7 倍
  余量）；`FILE_MAX`/`IMAGE_MAX` 1 GiB 不变。

### 7.3 回归测试（不提交 17 MB 级二进制）

- `tests/fixtures/jumptable_big.c`：相对-32 跳转表位于 `.rodata` 开头，后面
  用 `JT_PAD_BYTES` 填零；三个构建给出精确 `.rodata` 大小 `0xffffff`
  （16 MiB - 1）、`0x1000000`（16 MiB）、`0x1100000`（17 MiB，超过旧上限）。
  `jt_switch` 是 sized 函数，`_start` 四次切换求和后 `exit(84)`。旧二进制
  在 16 MiB-1/16 MiB 能过、17 MiB 在 `jt_low` reason 4；新二进制全部 exit 84。
- `tests/fixtures/dataptr_big.c`：`.data` 先填 16 MiB + 0x2000，再放绝对
  8 字节函数指针 `dp_fp`；另有 `objcopy --strip-all` 的
  `dataptr_big_stripped` 变体，覆盖有符号表/无符号表两条扫描路径。旧二进制
  两者都 reason 4，新二进制两者 exit 37。
- 以上都接在 `tests/run.sh` 的 8r3 段（含 `readelf` 精确节大小断言、
  direct lift 与 `direct_host.mjs` 运行）。

### 7.4 重 lift 结果

按文档既定命令重新 lift 到 `/media/winger/_dde_data/xl-out/rodata/`（未改
`r6`/`mm2`），`rc=0`，wall **1057.783 s**（约 17.6 min），峰值 RSS
**16,936,768 KB**（约 16.15 GiB）；八片均通过 `new WebAssembly.Module`
（`ALL_OK 8`，单片最大 1,026,390,779 B，低于 V8 的 1,073,741,824 B 上限）。

| 统计项 | r6 基线 | 本次（§七 修复后） | 变化 |
|---|---:|---:|---:|
| split 总字节 | 7,191,794,962 | 7,661,377,393 | +469,582,431（+6.5%） |
| funcs | 520,489 | 531,586 | +11,097 |
| blocks | 15,852,879 | 16,548,166 | +695,287 |
| instructions | 66,213,957 | 69,440,789 | +3,226,832 |
| syscalls | 621 | 621 | 0 |
| structured | 344,620 | 352,273 | +7,653 |
| dispatcher | 175,602 | 179,046 | +3,444 |
| reachable | 511,546 | 522,782 | +11,236 |
| plan | 529,552 | 540,846 | +11,294 |
| direct_functions | 520,222 | 531,319 | +11,097 |
| `synth_refused` | 321,658 | 330,682 | +9,024 |
| `synth_seeds` | 812,409 | 832,730 | +20,321 |
| `synth_midboundary` | 24 | 24 | 0 |
| `synth_oob` / `synth_oob_funcs` | 1 / 1 | 1 / 1 | 0 |
| `body_oob` / `body_oob_funcs` | 0 / 0 | 0 / 0 | 0 |
| skipped 函数行数 | 9,389 | 9,586 | +197 |
| `data_bytes` | 105,257,460 | 105,257,460 | 0 |
| `dropped_ptload_bytes` | 260,202,557 | 260,202,557 | 0 |
| `resume_rows` | 24,969 | 134,277 | +109,308 |
| `resume_table_bytes` | 299,628 | 1,611,324 | +1,311,696 |
| `mem_pages` / `mem_bytes` | 6,214 / 407,240,704 | 6,243 / 409,141,248 | +29 / +1,900,544 |

关键 timing（`X64LANG_TIMING=1`，ms）：`discover.init_seeds=33913.2`、
`discover.stripped_pointers=18977.2`、`entry_inside.synth=64012.5`、
`entry_inside.scan=306535.0`、`lift.discover=360559.6`、
`lift.finish_funcs=11851.8`、`lift.plan_total=506972.2`、
`emit.setup=536960.9`、`emit.body=1161151.3`（bodies=531319）、
`direct.emit=546403.9`。`lift.discover` 比 r6（316801.3）多约 44 s，来自
全量 rel32 表扫描与更多种子/块；总 wall 仍被 8 个 worker 并行 emit 支配。

切片大小与 sha256（`/media/winger/_dde_data/xl-out/rodata/chrome.sha256`）：

| slice | bytes | sha256 |
|---|---:|---|
| 0 | 1,026,390,779 | `6a3e9eefc44266a6ac3c46886805acfd6be639b9347f78db17386937f2ce987f` |
| 1 | 943,350,517 | `ccf144cda3a0f31b1ac39fab48c6238ba35dd646109dd5dded8f8c952a9f859c` |
| 2 | 1,021,603,983 | `0e3ccde70e85d9faa48d81d4fdb6fed5f908571a4a6a0b96f8e1242805ae8987` |
| 3 | 955,668,195 | `17131bd06dd67df88c3b948ff279d468a3d0dc275a3dd07a7cc74836ad10e728` |
| 4 | 927,563,957 | `27e311f165a7d17a9d658b5f65d1cb153b80dc5588693c4db8f28974545f2cda` |
| 5 | 920,856,836 | `99d82285a9ed5b3bf3b6c2fde24664af8955ae4aa82db1d8e4590ef5df749236` |
| 6 | 966,263,950 | `d1f0d6333745f1bed519798e52a9646a8a204318e31d198d392db5544569ae2b` |
| 7 | 899,679,176 | `a314f576089264c26b2a035a639c8bdcbe3639c219284a9f8b574421ae7ef3c8` |

### 7.5 cage hack 复测与下一个 lifter 缺口

对本次八片重新运行 `/tmp/wall2/dh_hack.mjs`（`CAGE_HACK=1 CAGE_BIG256=1`，
`--timing --trap-dump --expect-exit 0`，并加 `PROBE_TRACE=1` 记录 syscall；
日志 `/tmp/wall2/rodata2.{out,err}`；完整 syscall 序列用同一 harness 的诊断
副本 `/tmp/wall2/dh_diag.mjs` 记录在 `/tmp/wall2/rodata2all.{out,err}`）：

- 结果：**不再在 `0x1892f845`（guest `0x892f845`）撞 reason 4**；八片全部
  compile/instantiate 通过（`table_rows=531319 shared_globals=10`），本次
  run **394.746 ms**（诊断副本 376–406 ms）。
- 新的终点：**没有 trap PC/reason**（`--trap-dump` 无输出）；guest 以
  **exit 134** 结束，stderr 只有 `x64lang: bad guest address
  0x00000000000000a8 width 8`（54 B），stdout 0 B。也就是说 reason-4 跳表缺口
  已跨过，但软 MMU 在访问 guest 地址 `0xa8`（width 8）时失败。
- 失败前完整 syscall 序列（11 次，按序）：4×`getrandom(318)`（8 B，确定性
  填充） → `mmap(9,hint=0xed000000000,len=0x800000000,prot=0,flags=0x22)`
  返回 `0x800000000`（cage hack 将 row[114] 1 MiB 窗口扩到 32 GiB：
  `HACK grow pages 6243 -> 65536`） → `prctl(157,a1=0x53564d41,...)` →
  5×`mprotect(10)`（`0x800001000/0x1000`、`0x800004000/0x4000`、
  `0x800008000/0x4000`、`0x80000c000/0x4000`、`0x800010000/0x4000`，
  prot=3） → 坏地址 `0xa8`。没有 `write`/`open`/`exit`，guest 输出为空。
- 下一个 lifter/运行时间缺口（与本节的 reason-4 修复分开）：坏地址
  `0xa8` 的 shape 与 TCB/TLS 访问一致；direct 后端的 TCB 字段初始化
  （`module.c6` 的 `wm_musl_tcb_sites`）目前只识别 musl 的 `__init_tp`
  字节形，Chromium 的 glibc 模块不会被播种 `TCB+0xa8`。这需要单独的根因
  分析和修复；它不是缺失的 dispatcher 目标，也不影响本次 `.rodata`/rel32
  修复的验收。

### 7.6 验收

本节所有数字都由 monitor 在合并前独立复跑核对（构建二进制 sha256
`0f6c28691ecc10ef…`，worktree `build/x64lang`）：

- 五道门全过：`tests/insns.sh` **549 ok**、`tests/program_module.sh` **56 ok**、
  `tests/split_proto.sh` **89 ok**、`tests/m4_table_dispatch.sh` **31 ok**、
  `tests/d5_slim.sh` **33 ok**；`tests/direct_host_split.sh` **23 ok**。
- 全量 `tests/run.sh`：**1131 ok、1 skip**，FAIL 行与基线
  `/media/winger/_dde_data/xl-out/base-fails.txt` 排序去重后
  **逐行相同**（`diff` 为空；17 条既存失败，含 5 条 `unit tests: … c6c -test`）。
- busybox 四个负控**逐字节不变**：`--no-peephole` → `67237c36…`（11,255,904 B）、
  默认 → `0a87d44e…`（10,237,574 B）、`--direct-stack-guard --no-peephole` →
  `0b0b0c6f…`（11,255,904 B）、`--direct-stack-guard` → `f215085a…`
  （10,237,574 B）。也就是说本节改动只影响 Chromium 这类超大节的发现路径。
- 回归夹具的**前后对照**（同一批 ELF，旧二进制 = x64lang main `4a084aa` 的
  `build/x64lang`，新二进制 = 本修复；宿主 `tests/direct_host.mjs`）：

  | 夹具 | 旧二进制 | 新二进制 |
  |---|---|---|
  | `jumptable_big_16m1`（.rodata = 16 MiB − 1） | exit 84 | exit 84 |
  | `jumptable_big_16m`（.rodata = 16 MiB） | exit 84 | exit 84 |
  | `jumptable_big_17m`（.rodata = 17 MiB） | **reason 4** | **exit 84** |
  | `dataptr_big`（绝对函数指针在 .data 16 MiB 之后） | **exit 132（reason 4）** | **exit 37** |
  | `dataptr_big_stripped`（同上，`objcopy --strip-all`） | **exit 132（reason 4）** | **exit 37** |

- 重 lift 的八片全部通过 `new WebAssembly.Module`（Node v24.13.1，
  1.5–1.6 s/片；总计 7,661,377,393 B；最大片 1,026,390,779 B < V8 的
  1,073,741,824 B source 上限），sha256 与 §7.4 的表一致。
- cage hack 复跑（`CAGE_HACK=1 CAGE_BIG256=1 … --timing --trap-dump`）确认
  `0x1892f845` 的 reason 4 已消失：`compile=12,910 ms / instantiate=199 ms /
  run=393 ms`、`table_rows=531,319 shared_globals=10`，终点是
  `x64lang: bad guest address 0x00000000000000a8 width 8`（exit 134，
  stdout 0 B），与 §7.5 记录的下一缺口（glibc 的 `TCB+0xa8` 未被播种）一致。
- 结构结论不变：§四的 (a) 类 wasm32 4 GiB VA 上限仍是否决 stock Chrome 的那条，
  本节的修复只是让实验可以继续往下暴露真实缺口。


## 八、根因修复：direct 后端缺 PT_TLS `.tdata` 模板复制（2026-12-15）

§7.6 记录的下一缺口是 `x64lang: bad guest address 0x00000000000000a8 width 8`
（exit 134，stdout 0 B）。本节给出定性证据、根因修复、回归与重 lift/复测结果。

### 8.1 定性 `0xa8`（guest PC → 反汇编）

cage hack 的 bad-addr 导入只报 `(addr,width)`，不含 PC；用 `--trap-dump`
读 call-boundary 的 GPR 溢出块（guest 线性 `0x100`）再走 `[rbp]`/rsp 栈扫描，
把 guest PC 映回宿主 ELF 的偏移（chromium PIE 基址 `0x10000000`，libc.so.6
基址 `0x50f0a000`）。命中 libc.so.6 的

```
3707d: 48 8b 05 e4 ee 19 00  mov 0x1d5f68(%rip),%rax   # TPOFF64 槽
37084: 64 48 8b 00           mov %fs:(%rax),%rax       # TLS locale 变量地址
37088: 48 8b 00              mov (%rax),%rax           # <-- 读到 0（缺口）
3708b: 48 8b 80 a8 00 00 00  mov 0xa8(%rax),%rax       # <-- bad address 0xa8
```

`0xa8` 是 glibc `_nl_find_msg` 读 locale 结构的字段偏移；基址来自一个
`.tdata` 初始化的 `__thread` 变量（`__libc_tsd_LOCALE`/locale 指针），它住在
libc.so.6 的 PT_TLS 里（vaddr `0x1d2c20`，FileSiz `0x10`），通过 `%fs:TPOFF`
读取。现场探针（§7.6 的 dh_pc）确认：

- `%fs` 基址正确，TPOFF 槽 `libc+0x1d5f68` 已被重定位解析为 `-0x620`；
- `%fs + 槽` 得到的地址处 `[addr] = 0`（NULL）——静态 TLS 窗口是**零 RAM**；
- libc 的 `.tdata` 镜像本身非零（`{0x1d73c0, _res}`，2/2 字非零）。

**判定**：direct 后端保留了 TLS 窗口作为零 RAM，但从不把各模块的 PT_TLS
`.tdata` 初始镜像复制进该模块的静态 TLS 块。IR 链在 `x64_load_tls`
（`src/x64/lift/relocs.c6` 的 `lf_emit_load_tls`）里做这件事，direct 后端没有
等价步骤，于是 `.tdata` 初始化的 glibc `__thread` 变量读到 0，链到空基址加
`0xa8`。

最小复现：`gcc -nostartfiles` 的 glibc 动态 PIE，构造函数里 `strerror(2)`
（走 `_nl_find_msg`）即可精确复现 `0xa8`；普通 glibc 程序则在
`__libc_start_main` 的 `_rtld_global`（另一道后墙，见 §8.6）先停。

### 8.2 修复（根因、ELF 事实驱动）

新增 `src/x64/wasm/module.c6:2094` 的 `wm_body_load_tls(m, img, mem)`：

- 遍历 `wm_nmod(img)` 个模块；对 `e->tls_filesz != 0` 的模块，
  源地址 `src_host = mem->mod_host[mod] + (e->tls_vaddr - e->image_base)`
  （模块自身镜像行内的 `.tdata`），
  目的地址 `dst_host = mem->tls_host + (mem->tls_window + mem->tls_off[mod])
  - mem->tls_base`（TLS 行 1:1 宿主连续，`tls_host` 是 TP 的宿主偏移）；
- 按 `wm_body_load_copies` 的形状发 8 字节 + 逐字节复制；
- 守卫 `if (!mem->soft || mem->tls_host == 0 || wm_nmod(img) <= 1) return 0;`
  ——单模块产物（如 busybox）不发一个字节，保字节同一。

数据通路：
- `WSoft` 增 `u64 tls_window; u64 tls_off[W_MAX_MODULES];`（`module.c6:296`），
  `WMem` 增同名字段（`module.c6:345`）；`wm_layout` 在找到 TLS 行处复制；
  `src/main.c6` 的 `direct_soft_windows` 从 `link_tls_window(lk)` /
  `lk->mods[ti].tls_off` 填充。
- 调用点 `module.c6:2923`，紧跟在 `wm_body_load_time`（重定位 + COPY，
  `module.c6:2916`）之后、`wm_body_loader_seed`/`wm_body_ifuncs`/
  `wm_body_inits`/`wm_guest_call(entry)` 之前。**发射顺序证据**：`.tdata`
  先由 load_time 完成重定位（含 `R_X86_64_64 _res` 这类指针字），再被
  load_tls 复制，最后才执行第一条 guest 指令——正是 ld.so 的 TLS init 次序。
- `wm_body_load_tls` 里有一行 `x64lang: tls template ...` 的 stderr 调试输出，
  受 `X64LANG_TLS_DEBUG` 环境变量门控（默认不发、不改产物字节）。

为什么是根因而非绕过：完全由每个模块自身的 ELF 事实（PT_TLS 的
`tls_vaddr/tls_filesz/image_base`、`tls_off`、`tls_base`）驱动，不硬编码
`0xa8`、不向宿主塞假数据，且对任意带 PT_TLS 的 ELF 泛化（musl 以外同样成立）。

### 8.3 回归（不依赖 Chrome）

新增 `tests/fixtures/tlsdso.c`（`__thread int dtv = 0x5678; __thread int dtb;`
以 `-ftls-model=initial-exec` 编成 DSO，访问走动态 `R_X86_64_TPOFF64`，
由 x64lang 自己解析）与 `tests/fixtures/tlsrepro.c`（`-nostartfiles` 自定义
`_start`，读 `__errno_location()`、`strerror_r(2,...)`（libc 的 `.tdata`
locale 指针）、`get_dtv()`（DSO 的 `.tdata`），三者都对才 exit 107）。
接进 `tests/run.sh` 的「8x」段（native 107 + 直抬后 107）。

| 二进制 | tlsrepro 裁决 |
|---|---|
| 旧（pre-fix，`0f6c2869…`） | `x64lang: bad guest address 0x00000000000000a8 width 8`（exit 134） |
| 新（本修复） | exit 107（errno + locale + DSO `__thread` 全部读到位） |

`get_dtv() == 0x5678` 即「非零初始化 `__thread` 变量读到位」的断言：它依赖
load_tls 在 load_time 之后、首条 guest 指令之前执行，次序一旦被无声打断就会
回落到 exit ≠ 107。

### 8.4 门禁与负控

- `tests/insns.sh` / `program_module.sh` / `split_proto.sh` /
  `m4_table_dispatch.sh` / `d5_slim.sh` / `direct_host_split.sh`：
  **549 / 56 / 89 / 31 / 33 + 23**，全 PASS。
- busybox 负控（`/tmp/guest-build/busybox-lift-input`，静态单模块、无 PT_TLS）
  四组 flag 产物逐字节同一：
  `--no-peephole` → `67237c36…`（11,255,904 B）、默认 → `0a87d44e…`
  （10,237,574 B）、`--no-peephole --direct-stack-guard` → `0b0b0c6f…`
  （11,255,904 B）、`--direct-stack-guard` → `f215085a…`（10,237,574 B）。
  **注**：该输入在本次会话中途被外部 `/tmp` 清理删除，上述四组 sha 是在删除
  前用本修复二进制核对的；最终二进制与那次只差一行 `X64LANG_TLS_DEBUG`
  门控的 stderr 输出（默认不发、不影响发射字节），故四组不变。

### 8.5 重 lift（`/media/winger/_dde_data/xl-out/tcb/`）

单次 lift，`--split-module 8 --lift-jobs 8`，**wall = 1056 s**，peak RSS 沿用
§7.4 基线约 16.9 GB（本次未单独插桩）。八片大小与 sha256：

| # | bytes | sha256 |
|---|---:|---|
| 0 | 1,026,391,535 | `84df2c0a…88646c` |
| 1 | 943,350,517 | `ccf144cd…f859c` |
| 2 | 1,021,603,983 | `0e3ccde7…e8987` |
| 3 | 955,668,195 | `17131bd0…10e728` |
| 4 | 927,563,957 | `27e311f1…5f2cda` |
| 5 | 920,856,836 | `99d82285…f749236` |
| 6 | 966,263,950 | `d1f0d633…69ae2b` |
| 7 | 899,679,176 | `a314f576…ae7ef3c8` |

合计 `7,661,378,149 B`（较 §7.4 的 `7,661,377,393 B` 增 `756 B`：这是为 110 个
模块发出的 `.tdata` 复制指令，属修复的预期增量；busybox 负控零增量已由 8.4 证明）。
最大片 `1,026,391,535 B < 1,073,741,824 B`（V8 source 上限）。八片各自
`new WebAssembly.Module` 全部通过（compile 1,508–1,737 ms/片，总计 12,730 ms；
instantiate ≈198 ms）。`stats: modules=110 direct_functions=531319
unsupported_insns=0`。

### 8.6 cage hack 复测与新终点

`CAGE_HACK=1 CAGE_BIG256=1 … --timing --trap-dump --expect-exit 134` 于
`/media/winger/_dde_data/xl-out/tcb/chrome.wasm.0 … .7`：

```
x64lang: bad guest address 0x0000000000000071 width 1
```

（exit 134，stdout 0 B；`compile=12,730 ms / instantiate=198 ms / run=405 ms`，
`table_rows=531319 shared_globals=10`。）`0xa8` 的 locale 空指针已消失，
末端前移到一个**新缺口：null 基址 + `0x71` 的 1 字节读**。复测的 syscall 前缀
与 §7.5 同类且更靠后：4×`getrandom(318,len 8)` → `mmap(hint=0xed000000000,
len=0x800000000,prot=0,flags=0x22)` → `0x800000000`（GigaCage，cage hack 服务）
→ `prctl(157=PR_SET_VMA,0x53564d41,…)` → **8×**`mprotect(10) prot=3`
（`0x800001000…`，较旧的 5 次更多）→ 读 `0x71`。

**下一缺口分类**：不是 lifter（代码已解码，`unsupported_insns=0`）；不是
syscall 覆盖（没有新 syscall 需求）；不是线程模型（尚未创建线程）；不是结构性
VA（cage hack 已服务 32 GiB VA）。属于**运行时数据未初始化**类——字节读发生在
clib 的 charset/gconv（栈回溯落在 `iconv_open`/`__gconv_open`）或 Chromium
早期 init（栈顶混有 chromium text `0x1893xxxx/0x1894xxxx`、`rdi=0x800014020`
为 live cage 地址）；与 §8.1 的 `_rtld_global` 同族，都是 ld.so/libc 运行期
初始化状态，而不是 ELF 初始镜像。

**附带发现（独立缺口，不在本次修复内）**：x64lang 把主可执行模块（mod 0）的
TLS 块放在窗口**底部**，而原生 ld 按 glibc 形态把主块贴在 TP **顶部**、其
local-exec `__thread` 访问把偏移**静态烘焙**进指令（如 `mov %fs:0; lea -8`），
不经重定位。于是 main 二进制内的 `__thread` 变量在 x64lang 下会读到错误槽
（DSO 的 initial-exec `TPOFF64` 由 x64lang 自身解析，不受影响）。Chrome 的
locale 在 libc（DSO）里，已由本次修复覆盖；这一布局对齐是 TLS 的后续缺口。

### 8.7 状态

- STATUS: 完成 `0xa8` 根因修复，回归/门禁/重 lift/复测齐备。
- CHANGED: `src/x64/wasm/module.c6`（WSoft/WMem 字段、`wm_body_load_tls`、调用点）、
  `src/main.c6`（`direct_soft_windows` 填充）、`tests/run.sh`（8x 段）、
  `tests/fixtures/tlsdso.c`、`tests/fixtures/tlsrepro.c`、本节文档。
- VERIFIED: 549/56/89/31/33+23 门禁；四负控逐字节同；旧 0xa8 / 新 107 回归；
  重 lift 八片 `new WebAssembly.Module` 通过；cage hack 终点 `0x71`。
- REMAINING: §8.6 的 gconv/早期 init null+0x71；§8.6 的主可执行 TLS 布局对齐；
  §四(a) 的 wasm32 4 GiB 结构性 VA 上限（stock Chrome 仍被其否决）。
