# Chromium 4 GiB code section 上限与 direct backend 多模块切分

本文记录把 direct 后端的单件 wasm 产物拆成多个共享内存/表/全局的 wasm 模块的
实现、实测数字、宿主装载契约和剩余工作。改动全部是 opt-in 的
`--split-module <K>`；不带该 flag 时单模块产物与改前逐字节相同（负控 sha 见 §5.1）。

## 1. 问题：wasm32 单模块 code section 的 4 GiB 硬上限

wasm 二进制格式里每个 section 的长度是 u32 LEB128，因此单个 wasm32 模块的 code
section payload 不能超过 `0xffffffff` 字节。Chrome 的 lift 计划：

- `planned funcs = 529,552`、`blocks = 15,332,602`、`skipped = 9,389`
- 实际发射 `bodies = 520,222`（含 helper）
- 在 `encode.c6` 的 `w_finish_module` 处检查/拒绝，旧文案只有
  `the code section exceeds the wasm32 4 GiB section length limit`，没有精确字节数。

第一次只补诊断（不改架构）：错误文案带上
`(code_payload=%llu bytes bodies=%u functions=%u blocks=%u)`，并且 caller 在
`w_finish_module` 前设置 `m->nblocks = st->blocks`。用这份二进制在 Chrome 上重跑
（`--backend=direct --soft-mmu --lift-all --skip-undecodable --recover-entries
--direct-stack-guard --lift-jobs 8 --lib-path … --argv chrome --stats`）：

- 结果：
  `x64lang: /usr/lib/chromium/chromium: the code section exceeds the wasm32 4 GiB section length limit (code_payload=7079774481 bytes bodies=520253 functions=520253 blocks=15852879)`
- 测量：`--lift-jobs 8` 下 wall **17m08.7s**、user CPU **113m29.3s**（6809 CPU s）、
  sys 24.4s；parent `VmHWM` 约 16,395,284 KiB（join 时连续 code buffer 与共享
  range mapping 同时在内存，见 §6）；plan 460.3s、emit.setup 103.1s、
  emit.phase 454.9s、emit.tail 461.4s（其中 epilogue 6.5s）；
  `emit.body=1,433,527.4 ms`，
  发射 guest body 520,222 个，加上 31 个 helper/wrapper 共 520,253 个。
- 结论：单件 code payload **7,079,774,481 bytes**（6.59 GiB），是 4 GiB 上限的
  **1.648 倍**（超出 2,784,807,185 bytes）；不能靠 wasm32 单模块的 section 长度
  字段容纳。之前按 busybox 比例估的 ~7.5 GB 与实测 7.08 GB 同量级。

完整日志在 `/media/winger/_dde_data/xl-out/mm/probe3.log`（`X64LANG_TIMING=1`；
同一命令用旧 `WM_FORK_CODE_RATIO=8` 时子进程 code 区溢出会静默回退 serial，
见 §2.4）。

## 2. 多模块切分设计

### 2.1 共享物与模块角色

`--split-module K`（K∈2..64）把一个 direct 程序切成 K 个 wasm 模块：

| | module 0（leader） | module k（follower，k≥1） |
|---|---|---|
| memory | 定义 `w_memory(mem.pages)`；写入全部 data segment | import `env.memory`，无 data segment |
| table | 定义 `w_table(nemit)` 张 funcref 表 | import `env.__indirect_function_table` |
| globals | 定义全部 `WG_*`（`WG_MXCSR=0x1f80`；soft 模式 `WG_WIN_TABLE` 初始化为 `mem.table_host` 且 immutable），导出 `__w_g0..__w_{G-1}` | 按同样顺序 import 全部 `env.__w_g0..`（mutability 与 leader 一致） |
| exports | `memory`、`__indirect_function_table`、`__w_g*`、soft 的 `__w_win_table`、`_start` | `memory`、`__indirect_function_table`（import 后再导出） |
| import 函数 | 原有 `linux.syscall`、`env.__x64_bad_addr`、`env.__x64_trap`（以及可选 host-signals 四个） | 与 leader 相同 |

因为 follower 的 wasm 全局索引与 leader 完全一致（导入的全局排在最前，之后没有
新定义全局），所有 guest body 里的 `global.get/set` 字节不变；同理 table 的索引
和 memory 索引也不变。

所有模块共享**同一张 funcref 表**：表有 `nemit` 行，按 address 顺序对应程序的每一个
已发射函数（`WFnEntry.addr`），类型统一是 `() -> ()`。每个模块的 active element
segment 只填自己切片的行：`w_elem(m, slice_base, tbl, slice_count)`，元素是本地
函数索引 `guest_base+q`。因此模块 0 先实例化、follower 后实例化，**全部实例化完
之后**表中每一行都指向正确模块中的本地函数；`_start` 必须最后调用。

数据只由 module 0 写入一次：各 ELF image 的段、初始栈、soft-MMU 窗口表、x87 常量
镜像、以及合并后的 interior re-entry 表都走 leader 的 `w_data`；follower 只有表
元素段，没有任何 active data segment。

### 2.2 切分与跨模块分派

切分按 emitted 函数的**地址顺序**做连续加权划分，权重是计划里的 x86 字节数
（最小 1 字节），`slo[]` 边界只依赖 plan，因此完全确定，不依赖 `--lift-jobs`：

- 每个 emitted 函数获得全局表行 `slot = g`、所属切片 `slice`；
- 在本切片内获得本地 wasm 函数索引 `idx = guest_base + (g - slo[slice])`；
  其它切片函数的 `WFnEntry.idx = 0`，但 `WFnEntry.slot` 仍是全局行号。

每个模块的 `WLower.fns` 都是**整个程序**的 `WFnEntry` 数组（`nemit` 项），因此：

- 直接 `call rel32` 到别的切片：`wl_branch_slot` 发现 `wl_has_fn` 为真但本地
  `idx==0`，返回 0；`WD_CALL` 在 `l->split_modules != 0` 时用
  `wl_known_slot` 取出目标全局行号，调用 `wl_call_slot`：与普通 `wl_call` 相同的
  guest frame（push return / materialise flags / spill），然后
  `i32.const slot; call_indirect (type ()->())`，最后 `wl_reload`。这不会走运行时
  `__w_slot` 线性地址查找链（对 52 万函数来说那条链很慢），只是一个常量
  `call_indirect`。
- 跨切片 tail jump（`jmp rel` 或条件跳转的 taken 边）：`blocks.c6` 的
  `wb_tail_to` 在 `callee==0` 时用 `wl_known_slot` 找全局行号，走
  `wl_tailcall_slot`：`wl_sync_expect`、flags、spill、常量 `call_indirect`、
  `return`（不压新返回地址，保持 tail-transfer 语义）。
- 未解析/被 skip 的地址仍走原 table dispatch / reason-4 trap；IFUNC 仍走
  `wl_call_ifunc`；kind-0 `.plt` stub 解析到跨切片定义时和直接跨切片调用相同。

`__w_slot` 在每个模块里都覆盖整个程序的 `nemit` 个函数（slot 返回全局行号），
`__w_resume` 也一样；所以 `call *r/m`、间接跳转和中段 re-entry 在任何切片里都能
解析到共享表的全局行号。

### 2.3 interior re-entry 表（`--recover-entries` / longjmp）

单模块的 resume 表是冻结的 6 字节行（`u32 addr delta + u16 slot` 两条并列数组），
因为单模块最多 65,535 行左右；Chrome 有 >65,536 个 named block，而且 split 的
slot 是全局行号，所以旧 split 使用 `l->res_slot32 = 1`：每行 8 字节
（`u32 delta + u32 slot`）；现在 split 默认改走 §2.6 的 12 字节绝对地址索引表
（`u64 addr + u32 slot`），`--resume-chain` 仍强制回退到内联比较链。

各切片的 body 发射时通过 `wl_resume_add` 把 `(addr, global slot)` 写进各自的
`capres` 预备区；所有切片发射完后，parent 把所有行的 `(addr, slot)` 合并、按
`(addr, slot)` 排序、按 `addr` 去重，再把 merged 表挂到每个切片的 `l`。module 0
用 `wl_emit_resume_helper` 写入 data segment（`res_table_host`），follower 用
`wl_emit_resume_helper_nodata`：只发同样的 helper body，不重复写数据。Chrome
split（改前）实测 `resume_rows=24969 resume_table_bytes=199752`；改后的 12 B/行
索引表实测 `resume_rows=24969 resume_table_bytes=299628`（24,969×12），slot 表
520,222×12 = 6,242,664 B（只在 leader），见 §5.6/§5.8。

入口：只有 module 0 声明/导出 `_start` wrapper（`wm_body_wrapper`，其中包含
TCB、load-time rows、loader seed、IFUNC slots、constructors 等初始化）。wrapper 用
`wm_guest_call` 调用入口函数：入口在本切片时是普通 `call`，入口在其它切片时是
`i32.const slot; call_indirect`。入口函数自己的 `wl_prologue` 在它所属切片的 body
里发射，所以入口函数可以落在任意切片；`--split-module` 不要求入口在切片 0。

`wm_guest_call` 也用于 wrapper 里对 IFUNC/constructor 入口的调用以及普通 body 里
的跨切片调用（`module.c6` 的 init/ifunc helper 复用同一判定）。

### 2.4 并行发射

`--lift-jobs N` 的 fork-per-range 机制扩展了一个 `only_slice` 过滤器：在 split
模式下，对每个切片依次调用同一个 `wm_emit_bodies_parallel`（每个切片内部再按
x86 权重切成 `jobs*2` 个连续 range，最多 64 个 child）。每个 child 只发射属于
该切片的函数，slot/base body 索引按本地 `idx - nimport` 对齐；parent 按 range
顺序拼接 code 字节并合并 re-entry rows/coverage/stats。任何 range 失败则这一片
不 join，由原来的 serial 循环重跑该切片（输出逐字节相同）。

每个 range 的输出区按 `x86_bytes * 64 + 8 MiB` 做匿名共享映射
（`WM_FORK_CODE_RATIO=64`、`WM_FORK_CODE_SLACK=8 MiB`），只按实际写入的 code
页提交物理内存。busybox 级规模的 wasm/x86 比例 <4.5×，但 Chromium 的 520k-body
range 超过旧的 8× 上限，会让每个子进程在写完 range 后以 rc=3 失败、parent 静默
回退到 serial（一次 Chrome 实测因此退回 5000 s 级单线程）。改成 64× 后 Chrome
split 的 4 个切片共 64 个 range 都真正并行 join（`emit.merge` 每片约 3.2 s）。
实测出货 busybox `--split-module 2`：`--lift-jobs 1` 71 s，`--lift-jobs 8` 11 s
（约 6.5×）。

### 2.5 V8 的额外限制：1 GiB source 与 7,654,321 B 单函数

即使每片 code section < 4 GiB，Chromium/Node 的 V8 还有两个硬限制，在
Chrome K=4/K=8 实测中先后撞到：

1. **模块 buffer 上限 1 GiB**：`new WebAssembly.Module(bytes)` 对 >1 GiB 的
   source 直接抛
   `CompileError: WebAssembly.Module(): buffer source exceeds maximum size of 1073741824`。
   Chrome 总产物（索引后最终 7,191,794,962 B，见 §5.6）仍超过 7×1 GiB，所以
   浏览器可装载的片数至少为 `ceil(total_bytes / 1 GiB)` = 8；K=4 的每片
   1.75–1.84 GB 无法装载。
2. **单函数体上限 7,654,321 B**：V8 拒绝
   `size 15237839 > maximum function size 7654321 @+…`。Chrome 只有两个
   helper 超过它（它们在单模块里也会超限，与 split 本身无关）：
   - `__w_slot`：520,222 个函数 × 每个 18 B 的 unrolled compare/select =
     9,355,750 B；
   - leader 的 `_start` wrapper：1,012,192 条 load-time relocation row 内联展开
     约 15.2 MB（另有 7 个 COPY，busybox 规模只有 1,540 行，不触发）。

   split 模式此前为 `nemit > 40,000` 的输入提供按阈值的 helper 分块；现在
   默认走 §2.6 的索引表，`slot_table_host != 0` 时不再声明 chunk helper（所以
   Chrome 的 `__w_slot` 是常数大小二分查找，不再撞 7,654,321 B 单函数上限）。
   旧分块路径（单模块分支与未启用索引的 fallback）完全不变，所以默认单模块
   产物逐字节不动：
   - `nemit > 40,000` 且 `slot_table_host == 0` 时，`wm_slice_setup` 在每个模块的
     现有 helper 之后声明 `ceil(nemit/40000)` 个 `__w_slot` chunk 函数（同
     `(i64)->i32` 类型），`wl_emit_slot_helper` 只发一个小 dispatcher：依次 `call`
     各 chunk，用 `select(cand, res, cand != nfn)` 合并；每个 `wl_emit_slot_chunk`
     只包含自己那 40k 项，body ~720 KB。总字节几乎不变（只是多 14 个小函数头和
     dispatcher）。
   - leader 的 `load->nrelocs > 40,000` 时，在模块 helper 之后声明
     `ceil(nrelocs/40000)` 个 load-time chunk（以及每 256 个 COPY 一个 chunk），
     wrapper 只发 `call chunk0; call chunk1; …`；`wm_body_load_relocs`/
     `wm_body_load_copies` 按范围发射原来的 const/store 序列（`wm_body_load_time`
     本身复用这两个函数，单模块字节不变）。
   - 这两个阈值都高于 busybox（4,155 个函数、1,540 条 reloc、7 条 COPY），所以
     §5.2/§5.3 的 busybox split 产物与哈希保持原样。
   - 用临时把阈值降到 500/10/4 的 busybox shipped split 验证过 chunk 路径：
     `new WebAssembly.Module` 通过，`direct_host.mjs` 输出与单模块逐字节相同
     （含 slot 9 个 chunk、reloc 154 个 chunk、copy 2 个 chunk），再恢复阈值
     重建最终二进制。

### 2.6 resume/slot 索引

split 路径不再让每个模块携带全程序 O(n) 的 `__w_slot` compare/select 链，
也不再用 O(n) 游标遍历 `__w_resume` 的行；两张索引表都只在共享线性内存里
放一份，由 module 0 写好，所有切片用同一组常数地址：

- **`__w_slot` 索引表**（`lower.c6:1701` `wl_emit_slot_table`）：`nemit` 行，
  `12 B/row` = 并列的 `nemit` 个小端 `u64` 绝对函数入口地址 + `nemit` 个小端
  `u32` 全局槽号（不是交错的；地址列在 `host`，槽号列在 `host + nemit*8`）。
  `l->fns` 按 guest 地址升序，重复项保持原顺序；`wl_emit_slot_helper`
  （`lower.c6:1733`）在 `slot_table_host != 0` 时只发射常数大小的
  **upper_bound 二分查找**：`lo=0, hi=nfn, res=nfn`，循环 `mid=lo+((hi-lo)>>1)`，
  `addr[mid] <= key` 则 `lo=mid+1` 否则 `hi=mid`；结束后若 `lo>0` 且
  `addr[lo-1] == key` 则 `res=slots[lo-1]`。因此重复键仍是**最后一个**匹配项
  获胜（与旧 select 链顺序的最后一次覆盖相同），未命中返回 `nfn` 哨兵——caller
  仍用 `>= nfn` 触发 reason-4 `WT_BAD_TARGET`，语义不变。`l->slot_table_host`
  字段在 `lower.c6:750` 声明、`lower.c6:807` 初始化，由 `module.c6` 的
  `WSliceCtx.slot_table_host`（`module.c6:4733`）传给每个切片的 `l`
  （`module.c6:4980`）。module 0 在 epilogue 调 `wl_emit_slot_table(..., 1)`
  （`module.c6:5537-5538`），follower 不写 data segment。
- **`__w_resume` 索引表**（`lower.c6:2053` `wl_emit_resume_index`）：仅在
  split、非 `--resume-chain`、`nres != 0` 且 `res_addr` 严格递增（合并后本来
  就按 `(addr,slot)` 排序去重）时启用，`nres` 行 × `12 B/row` = 并列的 `u64`
  绝对中断地址列 + `u32` 全局槽号列。`wl_emit_resume_helper_impl`
  （`lower.c6:2210`）在此条件下走这个函数，否则退回旧 chain/table 路径。
  它做 **lower_bound 二分查找**（`addr[mid] < key` 则 `lo=mid+1` 否则
  `hi=mid`）；命中时把 `WG_PENDING` 设为查询地址并返回该行 slot，未命中时
  `WG_PENDING=0` 且返回 `nfn`——命中/未命中对 `WG_PENDING` 的副作用与旧表
  完全一致。module 0 用 `wl_emit_resume_helper(..., 1)` 写表，follower 用
  `_nodata` 版本发同样 body 不写数据（`module.c6:5542-5545`）。
- **内存预留**（`module.c6:5118-5168` 附近）：`wm_split_into` 在 `win_end`
  （soft-MMU 再加 `W_STACK_IMAGE_GUARD`）之后先预留 resume 表（若有）再预留
  slot 表；`nemit*12` 做溢出检查、必须落在 wasm32 的 4 GiB 内；soft 形状把
  `mem.bytes` page-up 增长（非 soft 形状抬高 `mem.low_limit`）。跟随者复用
  leader 的内存故不需要自己的数据段。索引启用时 `wm_slice_setup`
  （`module.c6:4877`）把 `nslot_chunk` 置 0，避免为常数大小的新 helper 再发
  chunk。

Chrome K=8 实测（§5.6）：slot 表 520,222×12 = 6,242,664 B（leader data 偏移
`0x17e634ac`），resume 表 24,969×12 = 299,628 B；每片 `__w_slot` body 实测
133 B、`__w_resume` body 137 B，follower 无 data segment。

单模块路径不碰这两张索引表：单模块 `__w_slot` 仍是原展开链、`__w_resume`
仍是冻结的 6 B/行 delta 表（`--resume-chain` 仍强制链），所以默认单模块产物
逐字节不变。

## 3. CLI 与产物形状

```
x64lang <input> --backend=direct --split-module K [--lift-jobs N] --stats -o out.wasm
```

- `K` 必须是 2..64；只对 direct 后端有效（IR/C99 已有 `--program-module`/
  `--func-range`）；不能和 `--survey` 合用。
- 输出文件是 `<out>.0`、`<out>.1`、…、`<out>.<K-1>`；每片写完后 stderr 打印
  `x64lang: wrote <path> (<bytes> bytes of wasm)`，`--stats` 另外打印每片
  `stats split slice=<i> bytes=<n> path=<p>` 和
  `stats split modules=<K> total_bytes=<sum>`。
- 不带 `--split-module`（或 `--split-module 1`）时走原单模块路径，产物字节不变。

## 4. 宿主侧实例化契约

`--split-module K` 产物不是单文件 artifact，而是 K 个共享同一 wasm memory、
funcref table 和 WG_* globals 的模块：`<out>.0` 是 leader（定义 memory/table/
globals、写入全部 data segment、导出 `_start`），`<out>.1..K-1` 是 follower
（import 共享对象，只用自己的 active element segment 填表）。wasm 产物本身不带
slice 总数/哈希/成员列表元数据，宿主必须把同一次 split 的全部文件作为一个集合
装载；当前只有文件命名 `<out>.0..` 和 stderr stats 可对照。

### 4.1 import / export 表

以下按产物实际段（`WebAssembly.Module.imports/exports` 以及二进制 section
2/4/5/6/7/9/11）列出：

| 项 | module 0（leader） | module k（k≥1，follower） |
|---|---|---|
| 函数 import（顺序固定） | `linux.syscall (i64×7)->i64`、`env.__x64_bad_addr (i64,i64)->()`、`env.__x64_trap (i64,i64)->()`；`--host-signals` 时再按序 `env.__x64_host_signal_take ()->i64`、`env.__x64_host_signal_info (i64,i64)->i64`、`env.__x64_host_signal_pending ()->i64`、`env.__x64_host_signal_blocked ()->i64` | 与 leader 完全相同、同顺序 |
| 共享对象 import（顺序：table、memory、globals） | 无（自己定义） | `env.__indirect_function_table`（funcref table，min=`nemit`，无 max）、`env.memory`（min=`mem.pages`，无 max）、`env.__w_g0..__w_{G-1}`（i64 global，mutability 与 leader 一致；soft 模式 `__w_g9` immutable） |
| 定义 | memory（`mem.pages`，无 max）；funcref table（`nemit` 行，无 max）；`__w_g0..__w_{G-1}`：i64，`WG_MXCSR`(g4)=`0x1f80`，soft 的 `WG_WIN_TABLE`(g9)=`table_host` 且 immutable，其余初始 0、mutable；全部 active data segment（image/stack/window table/x87/合并后的 resume 表） | 无 memory/table/global 定义，无 data segment |
| globals 数 G | 默认 6；`--soft-mmu` +4（g6..g9: CUR_BASE/SIZE/HOST/WIN_TABLE）=10；`--host-signals` +3（g_sig_depth/g_sig_restart/g_sig_restored）=13 | 同 leader |
| exports | `__w_g0..__w_{G-1}`、`memory`、`__indirect_function_table`、soft 的 `__w_win_table`（g9 别名，宿主读窗口表用）、`_start`（wrapper） | `memory`、`__indirect_function_table`（与 leader 导出同一对象）；无 `_start` |
| active element segment | 最多 1 个，填表行 `[0, c0)`（空切分时可 0 行/无段） | 最多 1 个，填自己的连续行 `[off, off+ck)`；0 行切片无 element 段 |

- `nemit` 是本程序实际发射的 guest 函数数；表行按 emitted 函数地址顺序全局编号，
  各模块 element 段按 module 顺序无间隙、无重叠地覆盖 `[0, nemit)`。
- follower 的 global/memory/table 索引空间与 leader 一致（导入的排在前面，之后没有
  新定义全局），所以 guest body 里的 `global.get/set`、table/memory 索引字节不变。
- 跨切片直接调用/尾跳转是 `i32.const slot; call_indirect (type ()->())`，只要求
  调用发生时共享表对应行已被某片的 element 段填好。

### 4.2 实例化顺序与填表

1. 对 module 0 和所有 follower 各做一次 `new WebAssembly.Module(bytes)`；编译顺序
   任意（装载/编译耗时见 §5.8）。
2. **先实例化 module 0**。它定义 memory/table/globals 并把所有 data segment 写入
   线性内存；宿主从 `WebAssembly.Module.exports(module0)` 的真实 export 描述取得
   `memory`、`__indirect_function_table` 和各 global 的**同一个**
   `WebAssembly.Memory` / `WebAssembly.Table` / `WebAssembly.Global` 对象。
3. 按每个 follower 自己的 `WebAssembly.Module.imports(follower)` 描述绑定 import：
   host 函数绑定 `linux.syscall` / `env.__x64_bad_addr` / `env.__x64_trap` /
   可选四个信号服务；`env.memory`、`env.__indirect_function_table`、`env.__w_gN`
   绑定到上一步 leader 导出的原对象（`WebAssembly.Global` 直接传对象，不能传数值
   拷贝）。宿主不应假设某个 follower 一定 import 了全部共享对象，应以实际 import
   段为准。
4. **实例化所有 follower**（典型按 `<out>.1..<out>.K-1` 或 `--part` 顺序）。每个
   follower 的 active element segment 在这一步把自己的本地函数索引写进共享表对应
   行。follower 之间的行区间互不重叠，因此 follower 彼此顺序不影响结果（实测
   K=4 反序实例化输出一致），但必须在 leader 之后、`_start` 之前；follower 实例
   对象要保留引用。
5. 全部实例化完成后，**只调用一次 leader 导出的 `_start`**。follower 没有
   `_start`；不要在 follower 全部实例化前调用 `_start`（第一次跨片
   `call_indirect` 会落到空表行而 trap）。
6. 退出码/stdout/stderr 语义与单模块相同：`_start` 不返回；guest 的
   `exit`/`exit_group` 经 `linux.syscall` 抛出退出码（宿主按 8 bit 掩码）；syscall
   shim 捕获的字节与单模块逐字节一致。

**未实例化的切片**：本方案没有 IR 路径那种 lazy loader stub，跨片调用直接
`call_indirect` 到共享表行。未实例化的非空切片，其表行仍是 `null`，第一次调用到
该行就 trap `RuntimeError: null function or function signature mismatch`，不能在
运行时补装载。因此契约要求：**所有非空切片必须在 `_start` 之前实例化**。唯一例外
是切分边界产生的 0 行空切片（例如 `ljmp` K=8 的 slice 2：没有 guest 函数、没有
element 段、只有 helper），它不贡献任何表行，省略它可以正常运行（已实测）；非空
切片即使本次执行没调用到，也不能从产物证明安全，不能作为通用省略依据。

### 4.3 memory.grow 与共享对象语义

- follower 通过 `env.memory` 导入的是 leader 定义的同一个 `WebAssembly.Memory`
  对象。模块声明 `min=mem.pages`、无 maximum，因此 `memory.grow(N)` 合法。
- 从宿主（`instance.exports.memory.grow(N)`）或任一 guest 实例调用 grow 都扩展
  同一块线性内存：所有实例看到新增页（初始为 0），已有 image/stack/window table
  数据保持不变；data segment 只在 leader 实例化时写一次，grow 后不需要重新实例化、
  没有数据重定位，table/global 也不受影响。
- JS 侧注意：grow 后 `memory.buffer` 会 detach，宿主必须重新读取
  `memory.buffer`（`tests/direct_host.mjs` 的 read/buffer/DataView 每次新建），不能
  缓存旧 ArrayBuffer/DataView。
- 实测：`tests/direct_host_split.mjs synthetic-grow` 用一对最小 wasm 模块证明
  follower 在 `memory.grow(1)` 后向新页（offset 65536）写入 42、更新 leader 导出的
  共享 global，leader/host 都能读回；`tests/direct_host_split.sh` 用 `ljmp` K=2 加
  `--grow-pages 1` 跑通且输出与单模块一致。

### 4.4 失败模式

| 情形 | 观察 / 结果 | 契约要求 |
|---|---|---|
| 漏传非空 follower | leader 能实例化；`_start` 第一次跨片调用 trap `RuntimeError: null function or function signature mismatch`；`direct_host.mjs` exit 1 | 必须在 `_start` 前实例化全部非空切片；无 lazy 补载 |
| 漏传 0 行空切片 | 可正常运行（`ljmp` K=8 省略 slice 2 仍 exit 47、204 B 输出一致） | 只有无 element 行的切片可以省略，不要依赖 |
| follower 当位置参数 leader / 顺序反了 | 实例化前失败：`imports env.__indirect_function_table before module 0 exported it`（或 env.memory）；wasm 链接也缺共享对象 | 位置参数必须是 `<out>.0` leader，follower 走 `--part` |
| 重复传同一 follower | 能运行且输出相同（第二实例的 element 段把同一批行重填成它的函数，幂等；实测 k2 重复 `--part` 仍 exit 47） | 属误用；宿主应保证每个 follower 恰好传一次 |
| 把 leader 当 `--part` 重复实例化 | 失败：`exported memory memory is not the shared memory`（leader 再实例化会新建 memory/table 而非共享） | 同上 |
| 混用不同 K 的切片（K=2 leader + K=4 follower） | 表长度/global 布局可能相同，wasm 链接不报错，个别组合甚至跑出相同输出；element 行区间不连续/被覆盖，可能错调同签名函数 | 产物集合必须来自同一次 split；`direct_host_split.mjs verify` 拒绝不连续行区间；产品 artifact 需记录 slice 列表/hash |
| follower import 缺失或类型/mutability/table min/memory min 不匹配 | `new WebAssembly.Instance` 抛 `LinkError`（如 imported global type/mutability mismatch），宿主报告 exit 1 | 绑定必须传 leader 真实导出对象，不手工构造 Memory/Table/Global |
| 未知 host import / 缺少 leader 导出 | 参考宿主报错：`<path>: unsupported import ...` 或 `imports env.__w_gN, which module 0 did not export` | 宿主按每模块真实 import 段装配并明确报错 |
| guest exit/trap | 与单模块同一套 X64Exit/X64Diag 处理；退出码 8 bit 掩码；stdout/stderr 逐字节一致 | split 不改变 guest 可见 ABI |

### 4.5 参考宿主 `tests/direct_host.mjs` 与契约测试

- `tests/direct_host.mjs`：位置参数是 module 0，可重复 `--part <follower>`。它从
  每个模块真实的 `WebAssembly.Module.imports/exports` 装配 import 对象：host 服务
  按需绑定，`env.memory`/`env.__indirect_function_table`/`env.__w_g*` 绑定到
  leader 导出的同一对象；先实例化 leader，再按 `--part` 顺序实例化全部 follower，
  校验 follower 导出的 memory/table 与共享对象 `===`，保留所有实例，最后调用
  `_start`。新增选项：`--timing`（逐模块打印 read/compile/instantiate 与总
  compile/instantiate/run/timing 行）、`--grow-pages N`（全部切片实例化后、
  `_start` 前调用共享 `memory.grow(N)`）。单模块（无 `--part`）路径行为不变。
  另外把 `open(2)` 归入与 `openat`/`stat` 相同的“无文件系统、返回 -ENOENT”模型，
  使 `busybox df -h` 走到自身的缺失文件回退而不是宿主 unsupported 错误。
- `tests/direct_host_split.mjs verify <leader> --part <follower>...`：解析二进制
  section 2/4/5/6/7/9/11，校验上表的 import/export 表、global 类型/可变性、
  follower 无 data segment、table/memory 限制，以及所有 element 段连续无重叠地
  划分 `[0, nemit)`；`synthetic-grow` 子命令跑 §4.3 的最小两模块
  memory.grow/shared-global/table-fill 测试。
- `tests/direct_host_split.sh`：用 `ljmp` fixture 跑 K=2/4/8 的
  `--lift-jobs 1/4/8` 确定性、结构校验、`direct_host.mjs` 输出/exit 一致性、
  `--timing`、`--grow-pages`、失败模式（漏 follower、follower 当位置参数、重复
  follower、混合 K）和 synthetic-grow。最后一行
  `PASS: direct split host contract`。

**尚未完成（见 §7）**：c6os 的 `web/x64-alpine` 适配器仍按单模块 artifact 读取；
把加载链改成上面的多实例装配、并把 artifact 布局/元数据（slice 列表、每片
hash/bytes）写进产品产物格式，是下一阶段工作。当前 Chrome 实测只做到“生成 K 片 +
每片 `new WebAssembly.Module` 验证”，未在浏览器里运行 split 产物（Chromium 的
JS 装载侧还需要多实例接线）。

## 5. 实测结果

### 5.1 负控（默认单模块字节不变）

输入 `/tmp/guest-build/busybox-lift-input`（1,469,168 B，sha256
`d8fafc4672e1a57ebbca83fa076db0904276801dbf2f4ca9aff84aec29002d65`），
命令 `x64lang <input> --backend=direct --soft-mmu --lift-all [flags] --stats -o …`：

| 运行 | bytes | sha256 |
|---|---:|---|
| `--no-peephole` | 11,255,904 | `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303` |
| 默认（peephole on） | 10,237,574 | `0a87d44e93106d87843e6a12a5250358dd45f06d34f48244ca4fbc8413884acd` |
| `--no-peephole --direct-stack-guard` | 11,255,904 | `0b0b0c6f5a67f31b4f18890271842e6529e7381f606208e07cd54a383b1c59d3` |
| 默认 + `--direct-stack-guard` | 10,237,574 | `f215085a267249afbcf65af1106100176e9d3915afa0fdf53dda40eb537980e5` |

与改前 pinned 值逐字节相同。

### 5.2 中等输入：busybox-lift-input 的 split 体积与确定性

同一输入加 `--argv busybox,--list`（单模块 10,237,565 B）：

| K | slice bytes | total bytes | 相对单模块 | sha256 |
|---:|---|---:|---:|---|
| 2 | 4,631,820 / 5,626,846 | 10,258,666 | +21,101 (+0.206%) | `4fd715bc…` / `c92a8307…` |
| 4 | 1,796,672 / 2,837,596 / 2,775,154 / 2,856,268 | 10,265,690 | +28,125 (+0.275%) | `dc8c4699…` / `c7df3ad3…` / `f786cdf6…` / `e3f676bf…` |

（以上为 `resume/slot 索引` 之后的最终值；改前 K=2 为 10,286,054 B / `bf922fa0…` /
`4f7630cc…`，K=4 为 10,340,740 B / `069d1bab…` / `619da887…` / `e896ed94…` /
`f99c838c…`，见 §5.8。）

- `--lift-jobs 1/4/8`：K=2、K=4 和 K=8 的每片字节与 sha 全部相同（`cmp` 全部一致）；
- 各片通过 `WebAssembly.validate` / `new WebAssembly.Module`，并通过
  `direct_host_split.mjs verify`（K=2/4/8 分别 36/72/144 项契约检查）；
- `node tests/direct_host.mjs <out>.0 --part <out>.1… --expect-exit 0` 运行 busybox
  `--list`：K=2/4/8 都 exit 0，stdout 与单模块逐字节相同（262 B）。

### 5.3 出货 busybox（多模块程序 + `--host-signals` + `--recover-entries`）

输入 `/tmp/gsig/img/busybox` + `/tmp/gsig/img/ld-musl-x86_64.so.1`，参数与
`docs/emitter-peephole.md` 一致：
`--backend=direct --soft-mmu --lift-all --host-signals --direct-stack-guard
--recover-entries --argv busybox,--list --stats`。单模块 baseline：
123,780,593 B（`def` 配置；无 argv 的负控为 123,780,602 B）。

| K | slice bytes | total bytes | 相对单模块 | sha256 |
|---:|---|---:|---:|---|
| 2 | 64,763,389 / 59,040,103 | 123,803,492 | +22,899 (+0.0185%) | `e4bab6db…` / `b93168bd…` |
| 4 | 34,756,586 / 30,022,078 / 31,399,906 / 27,650,534 | 123,829,104 | +48,511 (+0.0392%) | `1a00adb9…` / `f22d8b2e…` / `ec9f1109…` / `8f5c4183…` |

（以上为 `resume/slot 索引` 之后的最终值；改前 K=2 为 123,889,010 B /
`9658603f…` / `7a6e1f16…`，K=4 为 124,055,458 B / `50f85151…` / `0d11bf20…` /
`5a4a31f3…` / `8fea071c…`，见 §5.8。）

- `resume_rows=1362 resume_table_bytes=16,344`（1362 × 12 B，绝对地址索引表；
  改前 split 为 1362 × 8 = 10,896 B；单模块冻结布局为 1362 × 6 = 8,172 B）；
- K=2 `--lift-jobs 8` wall 10.8 s；K=2 `--lift-jobs 1/4/8` 逐片 sha 相同（见 §5.8）；
- K=2/K=4 都由 `direct_host.mjs --part` 真实执行 `busybox --list`，exit 0，
  stdout 2031 B 与单模块逐字节相同。

### 5.4 longjmp / interior re-entry 夹具

`tests/fixtures/ljmp.c`（编译成 `/tmp/xl-idx-work/fix/ljmp`，`--backend=direct --soft-mmu --lift-all`）：
单模块 25,395 B（`resume_rows=3`, 18 B）与 split K=2 27,704 B（`resume_rows=3`,
36 B，12 B/行；改前 split 28,138 B / 24 B）都在 `direct_host.mjs` 下执行成功，
stdout 逐字节相同（exit 47，fixture 自身语义）；覆盖 direct/nested/sigsetjmp 和
表跳转的 longjmp。

### 5.5 五道门与 `tests/run.sh`（最终构建）

| 门 | ok 行 | 结果 | wall |
|---|---:|---|---:|
| `tests/insns.sh` | 549 | `PASS: insns differential` | 112 s |
| `tests/program_module.sh` | 56 | `PASS: program module` | 5 s |
| `tests/split_proto.sh` | 89 | `PASS: split prototype` | 27 s |
| `tests/m4_table_dispatch.sh` | 31 | `PASS: m4 table dispatch` | 6 s |
| `tests/d5_slim.sh` | 33 | `PASS: d5 data slim` | 1 s |

`tests/run.sh`（本轮最终二进制 `build/x64lang` sha
`6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`，日志
`/tmp/xl-idx-work/gates/run.log`）：
- `1108 ok, 1 skip`，`FAIL: x64lang M4`（预存在基线失败），
  wall 483 s；
- `grep '^FAIL: ' | sort` 与 `/media/winger/_dde_data/xl-out/base-fails.txt`
  **逐行相同**（17 行，`diff -u` 为空）。
- 本轮宿主侧改动后复跑（`/tmp/xl-mm2/final-run.log`，私有 flock 隔离，避免与
  其他 worktree 争用 `/tmp/x64lang-verify.lock`）：`1108 ok, 1 skip`、wall 374 s，
  17 行 FAIL 与 `base-fails.txt` 的 `diff -u` 仍为空（`M1/M2: 1018 ok, 1 skip`,
  `M3: 84 ok, 0 skip`, `M4: 6 ok, 0 skip`）；五道门复跑
  `insns.sh` 549、`program_module.sh` 56、`split_proto.sh` 89、
  `m4_table_dispatch.sh` 31、`d5_slim.sh` 33 全部 PASS。
- 本轮（`cada42c`）在独立 worktree `/tmp/xl-final` 用 `C6C=... ./build.sh` 重建，
  `build/x64lang` sha256 同为 `6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`
  （size 20,147,184 B）；五道门重跑仍为 549/56/89/31/33 全 PASS（wall
  109/5/26/2/1 s，日志 `/tmp/xl-final-gates/`）。

### 5.6 Chrome split 实测（K=4 与 K=8）

Chrome 单件 code payload 7,079,774,481 B > 4 GiB，所以 K=2 才越过 wasm32 的
section 上限；另外本机 Node 24.13.1（V8）的 `new WebAssembly.Module` 对 buffer
source 有 **1 GiB** 的硬上限（`CompileError: buffer source exceeds maximum size
of 1073741824`），因此要在 V8/Chrome 里真正装载，每片必须 ≤ 1 GiB，Chrome 的
~7.22 GB 产物需要 **K≥8**。下面先给 K=4 的完整 stats/每片 hash，再给每片都
通过 `new WebAssembly.Module` 的 K=8。

#### K=4

命令（`X64LANG_TIMING=1`，输出在 `/media/winger/_dde_data/xl-out/mm/`）：

```
time X64LANG_TIMING=1 timeout 3000 /tmp/xl-mm/build/x64lang \
  /usr/lib/chromium/chromium --backend=direct --soft-mmu --lift-all \
  --skip-undecodable --recover-entries --direct-stack-guard \
  --split-module 4 --lift-jobs 8 \
  --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --stats -o /media/winger/_dde_data/xl-out/mm/chrome-split.wasm
```

结果：wall **18m19.2s**，user CPU **113m30.1s**（6810 CPU s），sys 44.4s；
parent `VmHWM` 16,342,944 KiB（同 §1 的 join 重叠说明），每片都 < 4 GiB：

| 片 | bytes | sha256 | `new WebAssembly.Module` |
|---|---:|---|---|
| 0 | 1,831,026,574 | `031cfdfa5c49e6162ec1115078547532f8c0c18d4ffdee31fbd63751c12a83f2` | `CompileError`（>V8 1 GiB 上限） |
| 1 | 1,838,693,231 | `3b13bc6115e31e082f70db94fb0e169200cb778e2898c2426c0e85c4da6a48ce` | 同上 |
| 2 | 1,751,638,906 | `a2789ebaf2a4e94577c0dabac8445de037e794faba1de3a1985c09434724dddb` | 同上 |
| 3 | 1,800,041,862 | `03b3ee1f1a9103a8baa3b0ea4f2266dee34a9a1cc521415f9431937439c1d0b5` | 同上 |

总产物 bytes：**7,221,400,573**（4 片；日志
`/media/winger/_dde_data/xl-out/mm/split2.log`，sha 列表
`chrome-split.sha256`）。Chrome split 的 stats：

```
x64lang: stats split modules=4 total_bytes=7221400573
x64lang: stats backend=direct modules=110 relocs=1012192 copies=0 plts=21847
x64lang: stats backend=direct funcs=520343 blocks=15852879 instructions=66213957 syscalls=621 bytes=7221400573 structured=344620 dispatcher=175602 reachable=511546 plan=529552 direct_functions=520222 direct_insns=66213957 unsupported_insns=0
x64lang: stats data_bytes=105257460 dropped_code_bytes=0 dropped_ptload_bytes=260202557 data_segments=330 resume_rows=24969 resume_table_bytes=199752
```

`resume_rows=24,969`、`resume_table_bytes=199,752`（=24,969×8 B，split 的
u32-slot 行）；`data_segments=330` 只写在 leader。数据只落 leader，
4 个切片都 1.75–1.84 GB，`new WebAssembly.Module` 在 Node/V8 的 1 GiB source
上限处拒绝（K=4 早于 §5.7 两个既有编码缺陷的修正，只保留作字节/耗时对照；
它同样会命中 §5.7 的 `i64x2.mul`/`pshufd` 问题）；这说明浏览器侧需要把 K 提到 8。

#### K=8（V8 可装载）

```
time X64LANG_TIMING=1 timeout 3000 /tmp/xl-mm/build/x64lang \
  /usr/lib/chromium/chromium --backend=direct --soft-mmu --lift-all \
  --skip-undecodable --recover-entries --direct-stack-guard \
  --split-module 8 --lift-jobs 8 \
  --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --stats -o /media/winger/_dde_data/xl-out/mm/chrome-mm.wasm
```

结果：wall **16m43.6s**，user CPU **88m42.1s**（5322.1 CPU s），sys 1m0.1s；8 片每片都 < 1 GiB 且每片都通过 Node 24.13.1 的 `new WebAssembly.Module`（编译校验每片 1.5–1.8 s，全 8 片共 17.5 s）。

| 片 | bytes | sha256 | `new WebAssembly.Module` |
|---|---:|---|---|
| 0 | 969,845,833 | `6fcf41c2f670e5f90c8df1e4c2fe6d168ba95b1d7d9fad55368f2b5d0d90b713` | VALID（1,513 ms） |
| 1 | 870,865,209 | `877ed91c9efdf242882f75315d07fef4038e95d77104ff1865f508189a90bba7` | VALID（1,632 ms） |
| 2 | 956,192,238 | `403deb2d8ae159af242fc504a5265aa6d29005630131120d8ccdc6ec9c401744` | VALID（1,762 ms） |
| 3 | 892,568,949 | `5c0878d486d8cd7d8c47563bf4cc51afbfca53e6f12ffa98e4189b7284d74c19` | VALID（1,686 ms） |
| 4 | 894,697,819 | `dfca90a5f0b43b9981713f4783580de8cbf26cec6d55bbc5da83cf8abd58fb07` | VALID（1,666 ms） |
| 5 | 866,632,264 | `8c677a10d80f54e2aa9714f32c145e1ba19ece26f795ea56fa14c9e43399be3f` | VALID（1,605 ms） |
| 6 | 911,054,058 | `d148ff54bf3f7da5bc2b7b77a59383344ae68cd3610cd115e285176c238c3d16` | VALID（1,677 ms） |
| 7 | 898,444,480 | `196e15c4ab3adf11bdc2e910d09764d1ce62a46f6a2e0d229bb5d848889e7960` | VALID（1,640 ms） |

总产物 bytes：**7,260,300,850**（8 片；日志
`/media/winger/_dde_data/xl-out/mm/chrome-mm8.log`，sha 列表
`chrome-mm.sha256`）。stats：

```
x64lang: stats split modules=8 total_bytes=7260300850
x64lang: stats backend=direct modules=110 relocs=1012192 copies=0 plts=21847
x64lang: stats backend=direct funcs=520601 blocks=15852879 instructions=66213957 syscalls=621 bytes=7260300850 structured=344620 dispatcher=175602 reachable=511546 plan=529552 direct_functions=520222 direct_insns=66213957 unsupported_insns=0
x64lang: stats data_bytes=105257460 dropped_code_bytes=0 dropped_ptload_bytes=260202557 data_segments=330 resume_rows=24969 resume_table_bytes=199752
```

最终二进制 `build/x64lang` sha256 `b6ca2091651bae892d1394fca65de7d861ac9ff17e993739988fc24544ff4cda`。
K=8 的相对单模块（7,079,774,481 code payload；单模块产物因 4 GiB 失败未写出）
体积差主要来自 330 个 data 段、每片重复的 helpers/names/elems 与 split resume
表；与修完 §5.7 两个编码缺陷前的 K=8 相比，每片增加 306–13,901 B
（`pshufd`/`pshuflw` m128 源现在真正装载内存而不是误读 XMM 局部变量）。

#### K=8 最终实测（`cada42c` + resume/slot 索引 + peephole）

二进制：main `cada42c` 在独立 worktree `/tmp/xl-final` 用
`C6C=/media/winger/_dde_data/superc/c6c/build/c6c ./build.sh` 重建，
`build/x64lang` sha256 `6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`
（20,147,184 B；与共享签出的 `build/x64lang` 相同）。命令与上面 K=8 相同，
只把 `-o` 改到 `/media/winger/_dde_data/xl-out/mm2/chrome.wasm`：

```
X64LANG_TIMING=1 timeout 2400 /tmp/xl-final/build/x64lang \
  /usr/lib/chromium/chromium --backend=direct --soft-mmu --lift-all \
  --skip-undecodable --recover-entries --direct-stack-guard \
  --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --split-module 8 --lift-jobs 8 --stats \
  -o /media/winger/_dde_data/xl-out/mm2/chrome.wasm
```

同一命令跑两次（不同输出目录）验证确定性：两轮 8 片 sha256 **逐字节相同**；最终
计时/RSS 取完整采样的一轮：
- wall **972.25 s（16m12.3s）**（另一轮 969.89 s / 16m09.9s；上轮
  `b6ca2091` 基线 16m43.6s，-31.4 s）；
- user CPU **5335.4 s（88m55.4s）**、sys **55.9 s**（另一轮 5327.5 / 54.6 s）；
- parent `ru_maxrss` **15,987,408 KiB**（~15.25 GiB；采样 VmHWM 峰值
  15,996,244 KiB，fork 子进程峰值 VmHWM 7,935,044 KiB）；
- `X64LANG_TIMING=1`：`direct.emit=520580.1 ms`（另一轮 522021.4 ms）。

| 片 | bytes | 相对上轮 B | sha256 | `new WebAssembly.Module`（Node 24.13.1） |
|---|---:|---:|---|---|
| 0 | 966,832,330 | -3,013,503 | `842f60b209cf67f85211df9ac6fd3af960b087709a9e42112d1e87b9d23f42e4` | VALID（1,507 ms） |
| 1 | 861,509,154 | -9,356,055 | `40cd8293a5a8415dbb1da4a326167ce3fcc88a380261e7e61d6991e1b07df39f` | VALID（1,482 ms） |
| 2 | 946,836,183 | -9,356,055 | `16d3bb927319e954f0459630a62cf9fb07cdddb6db5a80d55314fed74d1b54d9` | VALID（1,616 ms） |
| 3 | 883,212,894 | -9,356,055 | `3154d09a4be6bc4ecf8cbe9f1ce37281ae027395c3bcd48f6bd6eadc4be81873` | VALID（1,542 ms） |
| 4 | 885,341,764 | -9,356,055 | `22b408cbe8b79d54b11ddcf87a632a7081a2749724fdab12b0c75bc262dbbacc` | VALID（1,521 ms） |
| 5 | 857,276,209 | -9,356,055 | `e9780134a8db3a9d1ab7ac44f37aeae16dbe6913fd560aea13346baa0b89aa3a` | VALID（1,486 ms） |
| 6 | 901,698,003 | -9,356,055 | `aac391db4f4f3e437bea4abe48f72587d715d01cee5c71f0176ea7f92997cf23` | VALID（1,529 ms） |
| 7 | 889,088,425 | -9,356,055 | `22c834eae8b825088fb00bcb851ae63f6177eb6d484789d45d1a76de3df9a85c` | VALID（1,486 ms） |

总产物 bytes：**7,191,794,962**（8 片；日志
`/media/winger/_dde_data/xl-out/mm2/chrome-mm8.log`，sha 列表
`chrome.sha256`，逐片验证记录 `module-verify.jsonl`）。8 片 `new WebAssembly.Module`
全部通过，module 编译合计 12,169 ms（加读文件 4,377 ms 共 16,546 ms）；上轮合计
17.5 s 是含读文件的 8 片总和。完整 stats：

```
x64lang: stats split slice=0 bytes=966832330 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.0
x64lang: stats split slice=1 bytes=861509154 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.1
x64lang: stats split slice=2 bytes=946836183 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.2
x64lang: stats split slice=3 bytes=883212894 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.3
x64lang: stats split slice=4 bytes=885341764 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.4
x64lang: stats split slice=5 bytes=857276209 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.5
x64lang: stats split slice=6 bytes=901698003 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.6
x64lang: stats split slice=7 bytes=889088425 path=/media/winger/_dde_data/xl-out/mm2/chrome.wasm.7
x64lang: stats split modules=8 total_bytes=7191794962
x64lang: timing direct.emit=522021.4
x64lang: stats backend=direct modules=110 relocs=1012192 copies=0 plts=21847
x64lang: stats backend=direct funcs=520489 blocks=15852879 instructions=66213957 syscalls=621 bytes=7191794962 structured=344620 dispatcher=175602 reachable=511546 plan=529552 direct_functions=520222 direct_insns=66213957 unsupported_insns=0
x64lang: stats synth_refused=321658 synth_seeds=812409 synth_midboundary=24
x64lang: stats synth_oob=1 synth_oob_funcs=1 body_oob=0 body_oob_funcs=0
x64lang: stats coverage=100 opcodes
x64lang: stats data_bytes=105257460 dropped_code_bytes=0 dropped_ptload_bytes=260202557 data_segments=330 resume_rows=24969 resume_table_bytes=299628
x64lang: stats soft_mmu=1 windows=116 mem_pages=6214 mem_bytes=407240704
```

计划/计数口径：`plan=529,552`（planned funcs）、`blocks=15,852,879`、
`skipped` 日志行 **9,389**（与上轮相同）、`direct_functions=520,222`（guest
bodies，加上 helper 后 `funcs=520,489`）、`instructions=66,213,957`。日志
`/media/winger/_dde_data/xl-out/mm2/chrome-mm8.log`（两轮非 timing 的 stats
行逐行相同，第二轮的 `timing direct.emit=520580.1`）。

**与上轮对比（wasm section 解析，见 `inspect.txt`）：**

- 总字节 `7,260,300,850 → 7,191,794,962 B`，实测 **-68,505,888 B**
  （**-0.9436%**，-65.33 MiB），与上轮按每行/每 helper 外推的 -68.5 MB 吻合；
  最大片 `969,845,833 → 966,832,330 B`，8 片仍全部 <1 GiB。
- 每片差值：leader **-3,013,503 B**，7 个 follower 各 **-9,356,055 B**。
- `__w_slot` 从 290 B dispatcher + 14 个 chunk（711,754 + 12×720,010 + 4,006 =
  9,355,880 B，合计 **9,356,170 B**）降到常数二分查找 `__w_slot` body
  **133 B**（无 chunk；旧文“~128 B”为正文估算，含 body 头的实测值是 133 B）；
  `__w_resume` body **101 → 137 B**。
- leader 二进制 data 段 `336 个 / 105,460,507 B → 337 个 / 111,803,047 B`
  （+6,342,540 B；stats 的 `data_segments=330` 口径两轮相同，这里按 section 11
  实解析：slot 表新增 1 段，resume 表段原地扩大）：slot 表段
  **6,242,664 B @ 0x17e634ac**（520,222×12），
  resume 表段 **299,628 B**（24,969×12，比旧 8 B/行多 99,876 B）；follower 仍
  0 data segment。leader 分项：`-9,356,037`（slot helper+14 chunks 减少）
  `+36`（resume helper 变大）`-14`（function section 少 14 个函数条目）
  `-40`（code section body-size LEB 缩短）`+6,342,552`（data section 总增量，
  含段头）`= -3,013,503 B`。stats 同步变为 `funcs=520489`（上轮 520601，少
  8×14 个 chunk helper 函数）、`resume_table_bytes=299628`、
  `mem_pages=6214 mem_bytes=407,240,704`（上轮 6113 / 400,621,568，soft-MMU
  预留 +101 页）。
- 确定性：两次完整 Chrome K=8 输出逐片 sha 相同；与 §5.8 的 busybox K=2/K=4
  确定性结论一致。

**压缩实测（`cada42c` 新产物，`/media/winger/_dde_data/xl-out/mm2/cmp-work/`）：**
8 片并行压缩（gzip 与 xz 同时启动，44 核主机；`gzip -9 -n`、`xz -9e -T2`），
压缩后 sha256 记录在 `cmp-work/sha/compressed.sha256`，大文件测完已删除：

| 档 | 总字节 | MiB | 对比 raw 7,191,794,962 B | user CPU 合计 | 并发耗时 |
|---|---:|---:|---:|---:|---|
| raw | 7,191,794,962 | 6,858.59 | 1.00× | — | — |
| gzip -9 -n | 554,978,789 | 529.27 | **12.96×** | 224.7 s | 最慢片 52.4 s（8 片并行） |
| xz -9e -T2 | 238,213,528 | 227.18 | **30.19×** | 3438.3 s | 最慢片 269.8 s（8 片并行；与 gzip 同跑全脚本 wall 269.9 s） |

（上轮 raw 7,260,300,850 B 的实测是 gzip 569,823,964 B / 12.74×、xz
246,062,668 B / 29.51×；本轮 raw 更小且比率略高。）

| 片 | raw | gzip -9 -n（比率） | xz -9e -T2（比率） |
|---:|---:|---:|---:|
| 0 | 966,832,330 | 97,180,586（9.95×） | 46,817,092（20.65×） |
| 1 | 861,509,154 | 66,339,868（12.99×） | 29,740,384（28.97×） |
| 2 | 946,836,183 | 67,919,683（13.94×） | 34,386,968（27.53×） |
| 3 | 883,212,894 | 61,926,920（14.26×） | 28,873,864（30.59×） |
| 4 | 885,341,764 | 65,070,265（13.61×） | 25,463,244（34.77×） |
| 5 | 857,276,209 | 58,329,949（14.70×） | 22,534,704（38.04×） |
| 6 | 901,698,003 | 66,113,798（13.64×） | 29,473,232（30.59×） |
| 7 | 889,088,425 | 72,097,720（12.33×） | 20,924,040（42.49×） |

**最小片解压验证：** 最小片 slice 5（857,276,209 B，sha256 `e9780134…`）经
`gzip -dc` / `xz -dc` 解压后 sha256 均为
`e9780134a8db3a9d1ab7ac44f37aeae16dbe6913fd560aea13346baa0b89aa3a`，
`new WebAssembly.Module` 通过（gzip 1,442 ms、xz 1,499 ms）；纯解压到 `/dev/null`
gzip 3.381 s（约 253.6 MB/s）、xz 2.313 s（约 370.6 MB/s）。日志
`cmp-work/logs/verify.log`；验证后临时压缩/解压文件已删除，`cmp-work/` 只剩
`logs/` 与 `sha/`（16 KB）。

### 5.7 Node 编译时暴露的两个既有编码缺陷（与本 split 改动独立）

K=8 的每片 ≤1 GiB 且单函数 ≤7,654,321 B 之后，Node 的
`new WebAssembly.Module` 才真正开始逐个编译 Chrome 的 51 万函数体，结果又
发现两个在旧单模块路径上同样存在、但从未被 V8 编译覆盖的缺陷：

1. **`i64x2.mul` 的 SIMD opcode 写错**：`src/x64/wasm/encode.c6` 里
   `WS_I64X2_MUL = 212`（0xd4），而 0xd4 是标准 SIMD 的保留槽，正确值是
   **213（0xd5）**（`0xfd 0xd5 0x01`）。Chrome slice0 的 code section 里有
   596 处 `fd d4 01`，V8 报
   `Compiling function #3688 failed: invalid simd opcode`。改成 213 后，
   slice0 通过（只补丁该 3 字节的旧产物 1.5 s 内编译通过，确认没有别的
   SIMD opcode 错误）。该指令只在 Chrome 的 pmuludq 类 lowering 中出现，
   busybox/负控不发射它，所以默认哈希和全部负控逐字节不变。
2. **`pshufd`/`pshuflw` 的 m128 内存源被当成 XMM 寄存器 255**：
   `src/x64/wasm/lower.c6` 的 `WS_PSHUFD` 与 `WS_PSHUFLW` 直接调用
   `wl_xmm_get(m, ins->src.reg)` 两次；当源是内存操作数时 decoder 的
   `src.reg` 是占位值 255，于是发出 `local.get 287`（32+255），而函数只声明
   60 个局部变量。V8 报
   `Compiling function #20706 failed: invalid local index: 287 @+271710577`
   （slice4）。`pshufhw` 早已改用 `wl_sse_val128(m, l, ins, &ins->src, 0)`；
   现在 `pshufd`/`pshuflw` 也同样走该路径（调用两次，寄存器形式的字节完全
   不变）。用 `tests/fixtures/pshufhw.c`（含 pshufd/pshuflw/pshufhw 的
   寄存器与 m128 内存形式）编译后直接 split K=2 验证：两片都通过
   `new WebAssembly.Module`，`direct_host.mjs --part` 的 stdout 1233 B、
   exit 112 与 native 逐字节一致。
3. 两个修正都只影响 Chrome 才会走的指令/操作数形式：修正后的最终二进制
   `build/x64lang` sha256
   `b6ca2091651bae892d1394fca65de7d861ac9ff17e993739988fc24544ff4cda`
   （size 19,136,185 B）在 busybox 负控、busybox-lift-input split K=2 上的
   sha256 与改前完全相同（见 §5.1/§5.2）。

### 5.8 resume/slot 索引：字节、正确性与性能

本节记录 §2.6 的实现实测。所有数字都来自最终二进制
`build/x64lang` sha256 `6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`
（size 20,147,184 B）；单模块负控四个 sha 仍与 §5.1 逐字节相同。

**helper body 与数据表字节（按 wasm name/code section 解析）：**

| 输入 / split | 每个模块 `__w_slot` | 每个模块 `__w_resume` | slot 表 | resume 表（改前 → 改后） |
|---|---:|---:|---:|---:|
| busybox-lift-input K=2 | 23,993 → 128 B | 97 → 131 B | 1,503 × 12 = 18,036 B | 557 × 8 = 4,456 → 557 × 12 = 6,684 B |
| 出货 busybox K=2 | 70,580 → 128 B | 97 → 131 B | 4,155 × 12 = 49,860 B | 1,362 × 8 = 10,896 → 1,362 × 12 = 16,344 B |

- busybox-lift-input K=2：两片 body 共省 `2 × (23,865 - 34) = 47,662 B`；leader
  新增/扩大的 data 为 `18,036 + 2,228 + 10`（新 data segment 头）`= 20,274 B`；
  净变化 `-27,388 B`，分片字节 `4,635,377 / 5,650,677 → 4,631,820 / 5,626,846`，
  总计 `10,286,054 → 10,258,666 B`（相对单模块 +0.47% → +0.206%），
  `mem_pages 457 → 458`、`mem_bytes 29,949,952 → 30,015,488`。
- 出货 busybox K=2：body 共省 `2 × (70,452 - 34) = 140,836 B`；data 增加
  `49,860 + 5,448 + 10 = 55,318 B`；净变化 `-85,518 B`，分片字节
  `64,778,489 / 59,110,521 → 64,763,389 / 59,040,103`，总计
  `123,889,010 → 123,803,492 B`（相对单模块 +0.088% → +0.0185%），新 stats
  `mem_pages=494 mem_bytes=32,374,784`。
- K=4：busybox-lift-input `10,340,740 → 10,265,690 B`（-75,050 B），出货
  busybox `124,055,458 → 123,829,104 B`（-226,354 B）；逐片字节与 hash 见
  §5.2/§5.3。
- **Chrome K=8 实测（`cada42c` 重跑，见 §5.6）：** 8 片总字节
  `7,260,300,850 → 7,191,794,962 B`（**-68,505,888 B，-0.9436%**，与上轮
  按每行/每 helper 字节外推的 -68.5 MB 吻合）。leader 的 slot 表实测
  `520,222 × 12 = 6,242,664 B`（data 段偏移 `0x17e634ac`），resume 表
  `24,969 × 12 = 299,628 B`（+99,876 B），leader 二进制 data 总量
  `105,460,507 → 111,803,047 B`（+6,342,540 B），follower 仍为 0 data segment；
  soft-MMU `mem_pages 6113 → 6214`、`mem_bytes 400,621,568 → 407,240,704`
  （+6,619,136 B，+101 页）。
  每个模块的 `__w_slot` 实测 `9,356,170 B`（290 B dispatcher + 14 个 chunk
  共 9,355,880 B）→ `133 B`（常数二分查找，无 chunk；含 body 头的实测值，
  旧称 ~128 B），`__w_resume` 实测 `101 → 137 B`；因此每个 follower 净减
  `9,356,055 B`，leader 因新增 6,342,540 B data 只减 `3,013,503 B`
  （逐片字节/统计见 §5.6）。每片仍 <1 GiB（最大片 966,832,330 B），K≥8 的
  V8 装载前提不变。K=4 未用最终二进制重跑（每片仍 >1 GiB 不可被 V8 装载），
  §5.6 的 K=4 保留为索引前基线。

**正确性：**

- `new WebAssembly.Module` / `WebAssembly.validate`：busybox-lift-input K=2/K=4、
  出货 busybox K=2/K=4、全部夹具分片均通过；出货 K=2 与 K=4 都经
  `direct_host.mjs --part` 执行 `--list`，exit 0，stdout 2031 B 与改前/单模块
  逐字节相同。
- 夹具（`/tmp/xl-idx-work/fix`，`--backend=direct --soft-mmu --lift-all
  --split-module 2`，单模块 vs split 逐字节比较 stdout/stderr/exit）：
  `callind` exit 0（stdout 442 B）；`ljmp` exit 47（204 B，resume_rows=3）；
  `ljtab` exit 46（102 B）；`jmpind` exit 46（204 B）；`ljmp_bad` 两片都
  reason-4 trap（exit 132、stderr 相同，覆盖 slot 未命中 + 空 resume 表）；
  自建 `stress`（320 个函数 + 函数指针表调用首/尾/全范围，stats
  `direct_functions=322`）exit 0、stdout 102 B 相同；自建 `resume1`（1 行
  resume 表，n=1 边界）exit 0；自建 `dup` 通过直接改 leader slot 表验证重复键
  **last-wins**（把较早一行的地址改成后一行的地址并把 slot 指向错误函数：
  未改/改后均 exit 0，而把后一行 slot 改错则 exit 55，证明查找确实取最后一
  行；见 `dup.lastdup`/`dup.wrongslot`）。n=0 的 resume 由 `callind`/`ljmp_bad`
  覆盖，n=1 的 resume 由 `resume1` 覆盖；slot 表在 split 下至少有 `K≥2` 行
  （`K ≤ nemit` 且 `K ≥ 2`），查找循环对 n=0/n=1 的边界由 loop 条件与 `lo>0`
  守卫静态保证，`dup` 的 4 行小表实测了首尾与重复键。
- 确定性：busybox-lift-input K=2/K=4 的 `--lift-jobs 1/4/8` 每片 sha 全部相同；
  出货 busybox K=2 的 `--lift-jobs 1/4/8` 每片 sha 全部相同（`e4bab6db…` /
  `b93168bd…`，见 §5.3/§5.5）。`tests/run.sh` 的 FAIL 集合与基线 17 行相同
  （见 §5.5）。

**性能（Node v24.13.1，同一主机，`direct_host.mjs`）：**

- **跨片间接调用微基准**：自建 `callbench` 有 320 个 dummy 函数保证 K=2 切分，
  `_start`（高地址、slice 1）通过 volatile 函数指针调用低地址 slice 0 的 `f0`
  1 次或 100,000 次，7 次中位数；把 1 次与 100k 次的 wall 差作为调用成本
  （差值消去 Node 启动/模块编译）：

  | 腿 | 1 次 | 100k 次 | 差值 | ns/次 |
  |---|---:|---:|---:|---:|
  | 改前（线性链） | 37.14 ms | 63.95 ms | 26.81 ms | 268 |
  | 改后（二分索引） | 36.46 ms | 52.74 ms | 16.28 ms | 163 |

  稳态调用成本从 268 ns 降到 163 ns（-105 ns，-39%；100k 次循环段 1.65×）。

- **busybox `--list`**（K=2 split，7 次中位数）：busybox-lift-input 改前 70.05 ms
  → 改后 70.17 ms；出货 busybox 改前 379.80 ms → 改后 378.29 ms（均在噪声内，
  这些命令本身几乎不走 `__w_slot`）。
- **busybox `sh` 嵌套循环 10k**（busybox-lift-input K=2；脚本
  `for a in 1..100; do for b in 1..100; do :; done; done`，5 次中位数）：
  改前 609.82 ms → 改后 612.94 ms（+0.5%，噪声内）。`sh` echo 1k/printf
  循环在 `direct_host.mjs` 下因 guest 触发 `unsupported syscall 58`（vfork）
  无法执行（改前/改后同样失败），故无实测；`docs/wasm.md` 表中的单模块
  `--list` 5.04 ms、`sh` 嵌套 10k 498.97 ms、`sh` echo 1k 162.66 ms 是另一
  宿主/IR 表分派测量的参考值，不能与本节的 `direct_host` wall（含 Node
  启动/编译）直接对比。

### 5.9 宿主侧多模块实测（本轮，`/tmp/xl-mm2/`）

生成物放在 `/tmp/xl-mm2/`（不写入 c6os 仓库），运行时 Node v24.13.1。除特别说明
外，每个用例跑 5 次，表中墙钟、compile/instantiate/run 都是 5 次中位数；`--timing`
数据来自 `tests/direct_host.mjs`，墙钟用 `date +%s.%N` 包住整个 node 进程。V8 对
函数体按需编译，所以 compile 列是模块基线编译，首次执行开销计入 run；文件 read
单列在 `--timing` 里（K=2 时 leader/follower 各约 39.5/36.5 ms）。

#### 出货 busybox（`--host-signals`/`--direct-stack-guard`/`--recover-entries`）

单模块 123,780,593 B（sha256 `c14a674f…`），K=2 两片
64,778,489 / 59,110,521 B，合计 123,889,010 B（sha256 `9658603f…` / `7a6e1f16…`）；
`--lift-jobs 8` 生成墙钟：单模块 9.78 s，K=2 10.95 s（K=2 jobs 1 为 71 s），jobs 1/8
每片字节一致。`--list` 单模块 5 次宿主实跑：

| 用例（argv） | 输出 single = K2 | exit | single wall | K2 wall | single compile/inst/run (ms) | K2 compile/inst/run (ms) |
|---|---|---:|---:|---:|---|---|
| `--argv busybox,--list` | 2031 B stdout，一致（`7a85e4b7…`） | 0/0 | 0.382 s | 0.384 s | 202.98 / 3.90 / 28.66 | 203.12 / 4.03 / 30.57 |
| `sh -c 'echo hi; for i in 1 2 3; do echo $i; done'` | 9 B stdout `hi\n1\n2\n3\n`，一致 | 0/0 | 1.097 s | 1.056 s | 202.08 / 3.71 / 239.79 | 202.63 / 4.18 / 234.26 |
| `sh -c 'i=0; while [ $i -lt 100 ]; do echo line$i; i=$((i+1)); done'` | 690 B stdout（100 行），一致 | 0/0 | 1.441 s | 1.352 s | 208.46 / 3.90 / 379.80 | 203.36 / 4.06 / 380.04 |
| `--argv busybox,df,-h` | stdout 67 B 表头一致；stderr 44 B `df: /proc/mounts: No such file or directory` | 1/1 | 0.440 s | 0.443 s | 203.23 / 6.00 / 42.61 | 202.12 / 4.10 / 40.14 |

- `--list` K=2 的分片实例化耗时（5 次中位数）：leader read ≈39.5 ms、compile
  ≈104.5 ms、**instantiate ≈0.98 ms**（范围 0.89–1.05 ms）；follower read ≈36.5 ms、
  compile ≈98.0 ms、**instantiate ≈3.14 ms**（范围 3.03–6.43 ms，偶发一次 6.43 ms
  属 V8/GC 抖动）；总 instantiate 中位数 4.03 ms。`sh` 两个用例的分片趋势相同
  （leader instantiate ≈0.9 ms，follower ≈3.1 ms）。
- `--list` K=2 的 `table_rows=4155 shared_globals=13`（13 个 `__w_g*`；soft 的
  `__w_win_table` 是 g9 的导出别名，另计）。
- `df -h` 在参考宿主里是“无文件系统”的抽检：`open(2)` 与 `stat/openat/access` 一样
  返回 `-ENOENT`，所以 guest 自己走缺失 `/proc/mounts` 的回退并打印相同 stderr/exit；
  不是完整文件系统测试。`ping -c 1 127.0.0.1` 在 direct_host 里没有 socket 模型
  （syscall 41 未支持），单模块和 K=2 都同样报 unsupported syscall 41，故抽检选
  `df -h`。

#### 中等输入 busybox-lift-input（K=2/4/8 全部由宿主执行）

`--argv busybox,--list`，单模块 10,237,565 B（stride 负控无 argv 为 10,237,574 B）；
各 K 的 `--lift-jobs 1/4/8` 字节/哈希见 §5.2，三组 jobs 全部逐字节一致。

| K | 产物总 bytes | 宿主 compile total | 宿主 instantiate total | 宿主 run | table_rows | shared_globals(`__w_g*`) | 输出 |
|---:|---:|---:|---:|---:|---:|---:|---|
| 单模块 | 10,237,565 | 17.73 ms | 1.06 ms | 9.07 ms | — | — | exit 0，262 B |
| 2 | 10,286,054 | 17.33 ms | 1.28 ms | 10.02 ms | 1503 | 10 | exit 0，262 B 一致 |
| 4 | 10,340,740 | 18.63 ms | 1.79 ms | 12.50 ms | 1503 | 10 | exit 0，262 B 一致 |
| 8 | 10,457,484 | 19.21 ms | 3.76 ms | 11.99 ms | 1503 | 10 | exit 0，262 B 一致 |

（单模块计时为 1 次参考值，K=2/4/8 各 1 次；三组 K 的产物均通过
`direct_host_split.mjs verify`，分别 36/72/144 项检查。）

#### `ljmp` 契约/边界测试（`tests/direct_host_split.sh`）

`tests/direct_host_split.sh` 在本轮全部通过（`PASS: direct split host contract`）：
K=2/4/8 × jobs 1/4/8 字节确定性、结构校验（38/74/146 项）、`direct_host.mjs`
exit 47/204 B 输出与单模块一致、`--timing`、`--grow-pages 1`、失败模式与
`synthetic-grow` 9 项检查。关键边界实测：

- 省略非空 follower（K=2 只给 leader）：leader 能实例化，首个跨片调用 trap
  `null function or function signature mismatch`；
- 省略 K=8 的 0 行切片 `ljmp-k8.wasm.2`（无 element 段，只有 helper）：exit 47、
  204 B 输出仍一致；
- follower 当位置参数：`imports env.__indirect_function_table before module 0
  exported it`；重复 follower 幂等（exit 47 一致）；混合 K=2 leader + K=4 followers
  被 `verify` 以“fills table rows”拒绝；
- 反序实例化 K=4 followers（3/2/1）输出仍一致，确认 follower 之间顺序无关。

### 5.10 负控复核（最终二进制 `cada42c`）

用最终 `build/x64lang`（main `cada42c`，sha256
`6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`）重跑 §5.1 的
四个负控（输入 `/tmp/guest-build/busybox-lift-input` sha256 `d8fafc46…`），
bytes 与 sha256 逐项相同：`67237c36…`（11,255,904）、`0a87d44e…`（10,237,574）、
`0b0b0c6f…`（11,255,904）、`f215085a…`（10,237,574）；与上一轮二进制
`b6ca2091…` 的结果也逐字节相同。

## 6. 体积与开销观察

- split 的总字节：**索引改动后** busybox-lift-input K=2 只比单模块多 +0.206%
  （改前 +0.47%），出货 busybox K=2 只多 +0.0185%（改前 +0.088%），K=4 分别
  +0.275% / +0.0392%。多出来的主要是每片重复的 names/表元素段/import 段，
  以及 shared memory 里只写一次的 12 B/行 slot/resume 索引表；guest body 不
  重复，每个模块的 `__w_slot`/`__w_resume` 已是常数大小二分查找。`wl_call_slot`
  把跨切片直接调用换成常量 `call_indirect`；Chrome K=8 最终实测总字节
  **7,191,794,962 B**（比索引前 7,260,300,850 B 少 68,505,888 B，-0.9436%），
  见 §5.6/§5.8。
- 并行发射对 shipped busybox split K=2 从 71 s 降到 11 s；Chrome split
  K=4/K=8 使用 `--lift-jobs 8`，16 个 worker 真正并行 join。

## 7. 剩余工作

1. **产品适配器接线**：Node 参考宿主已完整实现并测试 §4 契约
   （`tests/direct_host.mjs` 的 `--part`/`--timing`/`--grow-pages`、
   `tests/direct_host_split.mjs verify` / `synthetic-grow`、
   `tests/direct_host_split.sh`），但 c6os 的 `web/x64-alpine` 适配器/加载器还
   没有支持 `<out>.k` 多片产物；需要：
   - 产品 artifact 格式记录 slice 列表、每片 bytes/sha（当前 split 只写
     `<out>.k` 文件与 stderr stats，wasm 内没有集合标识，混合 K 可能链接通过）；
   - 适配器按 §4.2 的顺序先实例化 leader，按每个 follower 的真实 import 段把
     leader 的 memory/table/globals 原对象装配给 follower，全部实例化后再调用
     `_start`（不能省略非空切片，§4.4）；
   - 浏览器/wasm runtimes 里验证真实执行（Node `direct_host.mjs` 已能运行中等
     输入、出货 busybox 的 `--list`/`sh`/`df` 和 `ljmp` 边界；Chrome K=8 最终
     8 片已全部通过 Node v24.13.1 的 `new WebAssembly.Module`，§5.6，但 K=4 每片
     超过 V8 1 GiB source 上限，因此浏览器侧还必须按
     `K >= ceil(total_bytes / 1GiB)` 选片数（Chrome 需 K≥8，且 V8 单函数体上限
     7,654,321 B 已由 §2.5 的分块处理），并在真实 Chromium 页面里完成一次多实例
     装载并运行 Chrome guest；本轮只做了逐片模块编译校验，未在浏览器里执行完整
     Chrome guest）；
   - 适配器需要处理 V8 模块数/实例化内存上限，以及对 `--recover-entries`
     的 split 12 B/行绝对地址 resume 表与单模块 6 B 行格式共存；
   - **lazy follower**：当前契约要求 `_start` 前实例化全部非空切片（§4.2/§4.4），
     直接 `call_indirect` 方案没有 IR 路径那种 lazy loader stub；若要按需实例化/
     跳过未使用切片，需要新增 stub/补载机制与产物元数据，不是现有实现的自然延伸。
2. **内存增长**：follower 通过 `env.memory` 导入 leader 的 memory 后，
   `memory.grow` 的可见性/重分配行为沿用 wasm 共享 memory 对象语义；本轮测试用例
   的 memory 固定为 `mem_pages`，尚未覆盖 guest 主动 `memory.grow` 或跨片增长后
   的数据重定位。需要单独的 growth/边界压力测试。
3. **性能与剩余测量**：
   - split 的 `__w_slot`/`__w_resume` 已改为共享内存索引表 + 二分查找（§2.6/
     §5.8），Chrome 的 52 万函数 `__w_slot` 不再分 14 个 chunk，单函数体上限
     也不再命中；busybox 实测与环境见 §5.8。Chrome K=8 最终已重跑（§5.6：
     wall 16m12.3s、总字节 7,191,794,962 B），但仍未在真实 Chromium 里运行
     split 产物测浏览器内间接调用/启动性能；K=4 未用最终二进制重跑（每片仍
     >1 GiB 不可被 V8 装载）；
   - busybox `sh` 的 echo/printf 循环在 direct_host 下因 guest 走 syscall 58
     （vfork）无法测量；`--list`/嵌套 `sh` 循环已测且无明显回退；
   - split 的 fallback serial 路径仍慢（Chrome 单线程发射显著慢于 8 jobs）；
     fork 并行的失败回退目前会重跑整片 serial；
   - Chrome 实测的 wall/CPU/RSS 见 §5.6。
4. **产物布局优化**：当前 `wm_split_into` 同时在内存里保存 K 个模块的 code
   buffer（总和与单模块相同），最终逐个 `w_finish_module` 写出；Chrome 级输入
   实测 parent `ru_maxrss` 15,987,408 KiB（~15.25 GiB；§5.6）。若需要进一步
   降低峰值，可改成分片流式/临时文件拼接。
5. **切分权重**：目前按 x86 字节数连续加权；wasm 字节数/block 数更均匀的权重
   可以继续改善多片体积均衡和并行 worker 的尾延迟。

## 8. 修改文件

- `src/x64/wasm/encode.c6`：精确 4 GiB 错误诊断（`code_payload`/bodies/functions/
  blocks）、`WModule.nimp_all`/`nblocks`、table/memory/global 导入函数；并修正
  `WS_I64X2_MUL` 的 opcode（212/0xd4 是保留槽，正确值是 213/0xd5），Chrome
  slice 里 596 处 `fd d4 01` 在 Node 下报 `invalid simd opcode`，改为
  `fd d5 01` 后通过。该修正不改变任何现有 busybox/负控产物（它们不发射
  i64x2.mul），默认哈希不变。
- `src/x64/wasm/lower.c6`：`WFnEntry.slot`、`WLower.split_modules/split_index/
  res_slot32`、`wl_has_fn`/`wl_known_slot`、跨切片 tailcall `wl_tailcall_slot`、
  跨切片直接调用 `wl_call_slot`、split resume 表 u32 slot、helper nodata；
  `wl_emit_slot_chunk`/`wl_slot_chunk_size`（split 下 `__w_slot` 的 40k 项分块
  fallback，避开 V8 单函数体上限）；并修正 `WS_PSHUFD`/`WS_PSHUFLW` 的 m128
  内存源（改用 `wl_sse_val128`，不再把内存占位 reg=255 变成 `local.get 287`）。
  **本轮索引改动**：新增 `WLower.slot_table_host`、`wl_emit_slot_table`、
  `wl_emit_slot_helper` 的 upper_bound 二分查找分支、`wl_emit_resume_index`
  与 `wl_emit_resume_helper_impl` 的 split lower_bound 分支（单模块链/6 B 表
  保持不变）。
- `src/x64/wasm/blocks.c6`：跨切片 tail jump 走 `wl_tailcall_slot`。
- `src/x64/wasm/module.c6`：`wm_guest_call`、共享 memory/table/globals 装配、
  `wm_slice_setup`/`wm_split_into`/`wm_build_program_multi`、并行发射的
  `only_slice` 过滤、split parallel 回退；`wm_body_load_relocs`/
  `wm_body_load_copies` 与 leader wrapper 的 40k reloc-row chunk（避开 V8
  单函数体上限；`wm_body_load_time` 复用这两个函数，单模块字节不变）。
  **本轮索引改动**：`WSliceCtx.slot_table_host`、`wm_split_into` 的 resume/
  slot 表内存预留与 page-up、`wm_slice_setup` 在索引启用时关闭 `nslot_chunk`、
  leader epilogue 调用 `wl_emit_slot_table(..., 1)`。
- `src/main.c6`：`--split-module <K>` 解析/校验/输出循环与 stats。
- `tests/direct_host.mjs`：多模块宿主 —— `--part` 多 follower 实例化、按真实
  imports/exports 描述装配共享 memory/table/globals、follower 导出身份校验、
  `--timing`、`--grow-pages`；`open(2)` 返回 `-ENOENT` 的无文件系统模型；单模块
  路径行为不变。
- `tests/direct_host_split.mjs`：split 二进制 section 解析与 import/export/填表
  区间契约校验（`verify`），以及 `memory.grow`/共享 global/table 填行最小 wasm
  测试（`synthetic-grow`）。
- `tests/direct_host_split.sh`：`ljmp` fixture 的 K=2/4/8 × jobs 1/4/8 确定性、
  契约校验、宿主输出/exit 一致性、`--grow-pages` 和失败模式回归。
- `docs/parallel-emit.md`：更新 fork code area 比例说明（8× → 64×）。
- `docs/chrome-multimodule.md`：本文。
- **本轮 `cada42c` 实测（仅文档/测量，无源码改动）**：在独立 worktree
  `/tmp/xl-final` 重建 `build/x64lang`（sha256 `6d7dff1c…`），重跑五道门与四个
  负控；Chrome K=8 最终产物/日志在 `/media/winger/_dde_data/xl-out/mm2/`
  （`chrome-mm8.log`、`chrome.sha256`、`module-verify.jsonl`、`inspect.txt`、
  `cmp-work/`），复跑确定性/计时/RSS 证据在
  `/media/winger/_dde_data/xl-out/mm2-rerun/`（切片已删，仅留日志与 JSON）。
