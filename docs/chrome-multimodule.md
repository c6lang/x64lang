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
索引表估算见 §5.8。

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
   Chrome 总产物 ~7.26 GB，所以浏览器可装载的片数至少为
   `ceil(total_bytes / 1 GiB)` = 8；K=4 的每片 1.75–1.84 GB 无法装载。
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

## 4. 宿主装载契约与 `tests/direct_host.mjs`

`tests/direct_host.mjs` 增加了可重复的 `--part <path>`：位置参数是 module 0，
每个 `--part` 是 follower。宿主顺序：

1. `new WebAssembly.Module(bytes0)`、`new WebAssembly.Module(bytesK)`；
2. 用原有 host imports（`linux.syscall`、`env.__x64_bad_addr/trap`、可选信号
   imports）实例化 module 0；
3. 把 module 0 的导出对象装配成 follower 的 `env` imports：
   `env.memory = instance.exports.memory`、
   `env.__indirect_function_table = instance.exports.__indirect_function_table`、
   每个 `__w_g*` global 直接传同一个 `WebAssembly.Global` 对象；
4. 依次实例化所有 follower（它们的 active element segment 此时填满共享表自己的
   行）；
5. 最后调用 module 0 导出的 `_start`。

单模块路径不变（不传 `--part` 时行为与原来完全一致）。

**尚未完成的宿主适配（见 §7）**：c6os 的 `web/x64-alpine` 适配器目前仍按单模块
artifact 读取；把它的加载链改成上面的多实例装配、并把 artifact 文件布局/元数据
（slice 列表、每片 hash/bytes）写进产品产物格式，是下一阶段工作。当前 Chrome
实测只做到“生成 K 片 + 每片 `new WebAssembly.Module` 验证”，未在浏览器里运行
split 产物（Chromium 的 JS 装载侧还需要多实例接线）。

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

- `--lift-jobs 1/4/8`：K=2 和 K=4 的每片字节与 sha 全部相同（`cmp` 全部一致）；
- 各片通过 `WebAssembly.validate` / `new WebAssembly.Module`；
- `node tests/direct_host.mjs <out>.0 --part <out>.1… --expect-exit 0` 运行 busybox
  `--list`：exit 0，stdout 与单模块逐字节相同（262 B）。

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
- **Chrome 估算（未重跑 18m 级 Chrome，按 §5.6 基线 + 已验证的每行/每 helper
  字节外推）：** 520,222 个函数 × 12 B = 6,242,664 B 的 slot 表（只写 leader
  一份），resume 表 24,969 行从 8 B/行涨到 12 B/行增加 99,876 B，data 共增加
  约 6.34 MB；每个模块的 `__w_slot` 从 ~9.36 MB（520,222 × 18 B，旧 14 个
  chunk + dispatcher）降到常数 ~128 B，且不再声明 chunk helper。K=4 预计
  `7,221,400,573 − 4×9.36 MB + 6.34 MB ≈ 7.190 GB`（约 -31.1 MB，-0.43%），
  K=8 预计 `7,260,300,850 − 8×9.36 MB + 6.34 MB ≈ 7.192 GB`（约 -68.5 MB，
  -0.94%）；每片仍 <1 GiB（最大片从 969.8 MB 降到约 966.8 MB，data 表增长只
  落在 leader，其他片只减 body），K≥8 的 V8 装载前提不变。soft-MMU 线性内存
  预留增加约 6.34 MB（约 97 页）。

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

## 6. 体积与开销观察

- split 的总字节：**索引改动后** busybox-lift-input K=2 只比单模块多 +0.206%
  （改前 +0.47%），出货 busybox K=2 只多 +0.0185%（改前 +0.088%），K=4 分别
  +0.275% / +0.0392%。多出来的主要是每片重复的 names/表元素段/import 段，
  以及 shared memory 里只写一次的 12 B/行 slot/resume 索引表；guest body 不
  重复，每个模块的 `__w_slot`/`__w_resume` 已是常数大小二分查找。`wl_call_slot`
  把跨切片直接调用换成常量 `call_indirect`；Chrome 估算见 §5.8。
- 并行发射对 shipped busybox split K=2 从 71 s 降到 11 s；Chrome split
  K=4/K=8 使用 `--lift-jobs 8`，16 个 worker 真正并行 join。

## 7. 剩余工作

1. **宿主多模块实例化与适配器接线**：`tests/direct_host.mjs` 已支持
   `--part`，但 c6os 的 `web/x64-alpine` 适配器/加载器还没有支持 `<out>.k`
   多片产物；需要：
   - 产品 artifact 格式记录 slice 列表、每片 bytes/sha（当前 split 只写
     `<out>.k` 文件与 stderr stats）；
   - 适配器按 §4 的顺序先实例化 leader，把 leader 的 memory/table/globals 导出
     装配给 follower，再全部实例化后调用 `_start`；
   - 浏览器/wasm runtimes 里验证真实执行（Node `direct_host.mjs` 已能运行中等
     输入和出货 busybox；Chrome K=8 每片已通过 Node 的
     `new WebAssembly.Module`，但 K=4 每片超过 V8 1 GiB source 上限，因此浏览器
     侧还必须按 `K >= ceil(total_bytes / 1GiB)` 选片数（Chrome 需 K≥8，且
     V8 单函数体上限 7,654,321 B 已由 §2.5 的分块处理），并在真实 Chromium
     页面里运行一次多实例装载；本轮只做了逐片模块编译校验，未在浏览器里执行
     完整 Chrome guest）；
   - 适配器需要处理 V8 模块数/实例化内存上限，以及对 `--recover-entries`
     的 split u32 resume 表与单模块 6 B 行格式共存。
2. **内存增长**：follower 通过 `env.memory` 导入 leader 的 memory 后，
   `memory.grow` 的可见性/重分配行为沿用 wasm 共享 memory 对象语义；本轮测试用例
   的 memory 固定为 `mem_pages`，尚未覆盖 guest 主动 `memory.grow` 或跨片增长后
   的数据重定位。需要单独的 growth/边界压力测试。
3. **性能与剩余测量**：
   - split 的 `__w_slot`/`__w_resume` 已改为共享内存索引表 + 二分查找（§2.6/
     §5.8），Chrome 的 52 万函数 `__w_slot` 不再分 14 个 chunk，单函数体上限
     也不再命中；busybox 实测与环境见 §5.8。尚未在真实 Chromium 里运行
     split 产物测浏览器内间接调用性能，也尚未重跑 Chrome K=4/K=8 生成新产物
     （总字节只有按已测每行/每 helper 的外推，约 −68.5 MB）；
   - busybox `sh` 的 echo/printf 循环在 direct_host 下因 guest 走 syscall 58
     （vfork）无法测量；`--list`/嵌套 `sh` 循环已测且无明显回退；
   - split 的 fallback serial 路径仍慢（Chrome 单线程发射显著慢于 8 jobs）；
     fork 并行的失败回退目前会重跑整片 serial；
   - Chrome 实测的 wall/CPU/RSS 见 §5.6。
4. **产物布局优化**：当前 `wm_split_into` 同时在内存里保存 K 个模块的 code
   buffer（总和与单模块相同），最终逐个 `w_finish_module` 写出；Chrome 级输入
   需要 ~10 GB 级 RSS（与单模块发射时相当）。若需要进一步降低峰值，可改成分片
   流式/临时文件拼接。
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
- `tests/direct_host.mjs`：`--part` 多 follower 实例化与 exports 装配。
- `docs/parallel-emit.md`：更新 fork code area 比例说明（8× → 64×）。
- `docs/chrome-multimodule.md`：本文。
