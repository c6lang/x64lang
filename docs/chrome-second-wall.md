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
墙，不是解决第二堵墙本身。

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
并立即暴露出另一个独立问题（`.rodata` > 16 MiB 导致 rel32 表未种子化，reason 4）。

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
- 若要从 x64lang 侧继续追 reason 4：把 `.rodata` 纳入 rel32 表发现（或仅对
  LEA 候选基址流式扫描而不受 `LF_MAX_DATA_SCAN` 限制），对 `0x892f845` 加回归；
  重新 lift r6（16 分钟级）后再跑同一 cage hack，确认下一处未满足的大 VA
  预留/页表行为。此工作不改变 §四 的结构结论。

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
