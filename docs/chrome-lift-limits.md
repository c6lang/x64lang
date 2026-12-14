# Chromium 直译限制清单：从 `EXPORT_MAX` 到完整 `--stats` / 产物

本文记录在 x64lang 基线 **`29e8e1d`** 上把 Debian Chromium 的整程序 direct lift
继续推进时依次撞到并处理掉的限制。上一版文档（同文件历史）已经记录了两项更早的
阻塞（`LF_MAX_BLOCK_ENTRIES` 从 2^23 提到 2^25、末尾 `jcc` 跨 NOP 填充 fall-through
到下一个已提升入口）；本文补充后续的 `EXPORT_MAX`、soft-MMU 窗口重叠、direct 后端
`vzeroupper`/VEX 跳过门、PLT 尾跳目标（weak undefined / skipped / size-0 skip row）
的修复、新增回归 fixture、五门/负控/`tests/run.sh` 结果，以及剩余上限清单。

所有实验都在独立工作树 `/tmp/xl-exp`（main `29e8e1d` 的 worktree）里完成，未改动共享
签出；Chrome 输入与所有 GB 级中间产物都在仓库外 `/media/winger/_dde_data/xl-out/exp/`。

## 1. `EXPORT_MAX`：16,384 → 131,072，并支持 `--max-exports`

### 1.1 用途、实测需求与改法

导出表是 `x64.lift` 在计划阶段收集的全部 `.dynsym` 导出符号（`STT_FUNC`/`STT_OBJECT`、
`STB_GLOBAL`/`STB_WEAK`、`STV_DEFAULT`、非 `SHN_UNDEF`、有名字），
`lf_count_exports` 先计数并检查上限，`lf_collect_exports` 再 `calloc(total, sizeof(ExportSym))`
并排序；IR 链的 dlsym/metadata 使用该表，direct 链也在后端分叉前统一经过这个检查。

- 旧上限：`src/x64/elf.c6` 的 `EXPORT_MAX = 16384`。
- Chromium 实测需要：**44,317** 个导出符号，分布在 **110** 个模块；最大的模块是
  `libstdc++.so.6` 5,974、`libicuuc.so.74` 3,891、`libc.so.6` 2,996、
  `libgio-2.0.so.0` 2,136、`libglib-2.0.so.0` 1,877、`libasound.so.2` 1,843。
- 改法：`EXPORT_MAX = 131072`（2^17，对 44,317 留 **2.96×** 余量；是旧值的 8 倍，
  也是实际需求的 2.70 倍以上的旧值检查）。
- `--max-exports <n>`：`src/main.c6` 的 `Cli.max_exports` + 解析（`1..0xffffffff`，
  非法值 rc=2，报 `--max-exports needs a positive count up to 4294967295, got '...'`）；
  `src/x64/lift/driver.c6` 的 `lf_max_exports`/`set_max_exports`；
  `src/x64/lift/export.c6` 的 `lf_count_exports` 使用 `lf_max_exports != 0 ? ... : EXPORT_MAX`，
  错误文案为 `more exported symbols than EXPORT_MAX (see --max-exports)`。

### 1.2 每个导出的内存与容量影响

`ExportSym`（`src/x64/lift/driver.c6`）字段为：

```
const char *name;  // 8 B，指向 ELF .dynstr
u64 addr;          // 8 B
u32 mod;           // 4 B
u8  kind;          // 1 B (+3 B padding)
```

即 **24 B/行**（结构体对齐后 24 B；`_Static_assert` 未新增，按字段核算）。表只在
`lf_collect_exports` 里按实际 `total` 精确分配，不按上限预分配：

| | 行数 × 24 B | 字节 | 备注 |
|---|---:|---:|---|
| Chromium 实际 44,317 导出 | 44,317 × 24 | **1,063,608 B（1.014 MiB）** | 本次 Chrome 计划阶段实际分配 |
| 旧上限 16,384 | 16,384 × 24 | 393,216 B（384 KiB） | 已撞 |
| 新默认上限 131,072 | 131,072 × 24 | **3,145,728 B（3.0 MiB）** | 最大可能表；实际仍只分配 1.014 MiB |

### 1.3 回归 fixture 与测试

- `tests/fixtures/exportlimit.c`：一个 4 个导出符号的 `libexportlimit.so`，构建命令
  `gcc -shared -fPIC -O1 -nostdlib -fno-pie` 形态写入 `tests/run.sh`。
- `tests/run.sh` 的 `D2 limits: VEX.256 refusal/skip and --max-exports` 段验证：
  `--max-exports 2` 对 4 个导出报 `more exported symbols than EXPORT_MAX (see --max-exports)`
  且不写产物；`--max-exports 100` 写出可 `WebAssembly.validate`、可被 `direct_host.mjs`
  跑出 `exit 0` 的产物；`--max-exports 0` rc=2。

## 2. soft-MMU 窗口重叠：模块基址跨过 0x80000000 的 mmap 行

### 2.1 现象与数字

把 `EXPORT_MAX` 提高后第一次 Chrome 重跑（run1，wall 636.966 s / CPU 636.857 s，
RSS 1,730,264 KiB）在 prescan 完成后报：

```
x64lang: /usr/lib/chromium/chromium: two guest windows overlap in the soft-MMU table
```

run2 在 0.939 s 即报更具体的：

```
module 'libbsd.so.0' at 0x0000000088000000 overlaps module 'libbrotlicommon.so.1' at 0x0000000088000000
```

原因：`link_assign_bases`（`src/x64/link/deps.c6`）从 `MODULE_BASE = 0x10000000` 起以
`MODULE_SLOT = 0x01000000`（16 MiB）为最小步长向上放置 ET_DYN 模块。Chromium 主镜像
span `0x10f0977c` 页对齐到 `0x10f0a000`，加上 109 个 DSO 槽位后游标到达
`0x8df0a000`，跨过 `--soft-mmu` 的 mmap 窗口：

- `soft_mmu_mmap_base() = 0x80000000`（2 GiB）
- `soft_mmu_mmap_size() = 0x08000000`（**128 MiB**，可用 128 MiB - 4 KiB）
- 区间 `[0x80000000, 0x88000000)`；模块按 16 MiB 槽位放置时正好落在其首地址。

旧代码只把四个固定窗口（heap `0x04000000` 4 MiB、mmap `0x05000000` 16 MiB、
rt `0x06000000` 64 KiB、stack `0x7fffff010000`）作为重叠检查行，soft-MMU 窗口
不在这四行里，所以放置时没有遇到冲突，直到 `wm_layout` 发射 soft-MMU 表才发现。

### 2.2 修法

1. `src/x64/link.c6` 新增 `lk_soft_mmu_win` / `set_soft_mmu_window(bool)`；`src/main.c6`
   在 `link_assign_bases` 之前按 `c->soft_mmu` 设置（`run_direct` 同时也设置 direct
   标记，见第 3 节）。
2. `src/x64/link/deps.c6`：
   - 重叠检查行从 4 行扩展为 5 行，第 5 行是 `[soft_mmu_mmap_base(), +soft_mmu_mmap_size())`
     （仅在 `--soft-mmu` 时启用；非 soft 路径四行与字节布局保持不变）；
   - ET_DYN 放置时若当前 `[base, base+size)` 与 soft-mmap 行重叠，直接把 `base` 跳到
     `WIN_BASE[4] + WIN_SIZE[4] = 0x88000000` 并设 `stepped`；
   - 关键修复：步越后 `cursor = base + span`（而不是旧 `cursor += span`，否则下一模块
     仍从旧游标增长并再次落入窗口，两个模块都落到 `0x88000000`）；
   - TLS 窗口若与 soft-mmap 行重叠也跳到 `0x88000000`，并参与 5 行重叠检查。
3. `src/x64/wasm/module.c6` 的 `wm_layout` 失败文案带上两个窗口的精确范围：
   `two guest windows overlap in the soft-MMU table: [0x... +0x...) and [0x... +0x...)`，
   方便定位；不影响正常布局。

这项修改只对 `--soft-mmu` 生效，busybox/普通 non-soft 程序的模块基址分配保持逐字节
不变。

## 3. direct 后端：`vzeroupper`/`vzeroall` 与 VEX/EVEX/x87 的 discover 跳过门

### 3.1 run3 的 `vzeroupper` 拒绝

run3（wall 661.638 s / CPU 661.537 s / RSS 1,728,160 KiB）在 `emit.setup=101707.7`
阶段失败：

```
/usr/lib/chromium/chromium: 0x000000001263cb1a [c5 f8 77] vex unsupported by the direct backend
```

`c5 f8 77` 是 `vzeroupper`。direct 后端的 128-bit 向量模型有 16 个 v128 XMM locals
（`WL_XMM_BASE=32`、scratch `WL_V128TMP=30`/`WL_V128TMP2=31`），原来把全部 `M_VEX`
中非 128-bit 形式一刀拒绝。修法（`src/x64/wasm/lower.c6`）：

- 新增 WS id `WS_VZEROUPPER = 132`、`WS_VZEROALL = 133`（按 decoder 的 SSE id 表编号；
  其它 VEX-only id 仍按名称拒绝）；
- `wl_sse` 的 VEX 形状检查只对 `WS_VZEROALL` 放宽 `vlen != 16`；
- `WS_VZEROUPPER`：模型不保存 255:128 高位，低 128 位不变，做 no-op；
- `WS_VZEROALL`：清零全部 16 个 XMM local（按 `wl_v128_zero` + `wl_xmm_put`）。

### 3.2 `--skip-undecodable` 的 direct skip 门

direct 解码器接受 VEX/EVEX/BMI 等编码，但 direct lowering 只覆盖其中 128-bit 子集。
原来只有 decoder 层失败才会在 discovery 阶段形成 skip row；一条可解码但 direct 不能
lower 的指令要等到发射阶段才以硬错误爆出（run3 的 `vzeroupper` 之前/之后还会有大量
此类指令）。新增：

- `src/x64/decode.c6` 的 `decode_direct_reason(const Insn *in)`（约 line 1405）：
  对 M_VEX/M_SSE/M_X87/M_ANDN..M_KTEST/块所属指令做镜像判断，返回原因串或 0。原因串：
  - `direct backend: EVEX is unsupported`
  - `direct backend: VEX.256 is unsupported`
  - `direct backend: x87 transcendental is unsupported`（D9 F0..FF 中未建模的
    fptan/fxtract/fsin/fcos/fsincos/fdecstp/fincstp；建模的 9 个成员仍可 lower）
  - `direct backend: BMI/AVX2/k-register/movbe is unsupported`
  - `direct backend: AVX broadcast is unsupported`
  - `direct backend: EVEX broadcast is unsupported`
  - `direct backend: string compare is unsupported`
  - `direct backend: SSE/EVEX opcode is unsupported`
  - `direct backend: mnemonic is unsupported`
- `src/x64/lift/driver.c6` 新增 `lf_direct_only` / `set_direct_only(bool)`；`src/main.c6`
  在 `run_direct` 设 1，在 IR `run` 设 0；
- `src/x64/lift/plt.c6` 的 `lf_scan_func` 在 `p->skip_undecodable && lf_direct_only`
  时（模块 0 的 process entry 除外）先扫一遍已解码指令，遇到原因即调用
  `lf_record_skip` 记录 `(addr, reason, bytes)` 并返回；不继续跟分支/计数，dispatcher
  对它的调用落到 reason-4 trap。没有该 flag 时仍在发射阶段按原样报精确指令和字节，
  默认拒绝契约不变。

run8 实测共 **9,389** 条 skip row，分类如下（与 run5 的 9,386 条同量级，run5 多了
3 条 VEX/PLT 差异）：

| 类别 | 条数 |
|---|---:|
| undecodable | 5,580 |
| VEX（decoder 已识别但形状未覆盖） | 2,384 |
| **direct backend（新增跳过门命中）** | **433** |
| EVEX decoder 未知 | 414 |
| SSSE3/SSE4 0f38/0f3a map | 296 |
| SSE（decoder 其它 SSE 未建模） | 203 |
| plt stub names non-function | 59 |
| unbounded body | 9 |
| x87（decoder 层） | 7 |
| movbe | 3 |
| synth-no-image | 1 |
| **合计** | **9,389** |

其中 direct backend 433 条的细分：VEX.256 306、EVEX 78、BMI/AVX2/k-register/movbe 26、
AVX broadcast 13、string compare 7、x87 transcendental 3。

## 4. 发射阶段尾跳错误：PLT weak/skipped 目标与 size-0 skip row

### 4.1 现象与诊断

run5（wall 653.151 s / CPU 653.063 s / RSS 1,728,496 KiB）在 `emit.setup=99583.7`
失败，错误只有一句：

```
x64lang: /usr/lib/chromium/chromium: jump target is neither a block of this function nor a lifted function
```

`src/x64/wasm/blocks.c6` 的 `wb_tail_to` 增加临时诊断后，run7（wall 664.911 s /
CPU 664.832 s / RSS 1,729,548 KiB）给出真实地址：

```
jump target 0x1263fb40 at instruction 0x12640400 is neither a block of function
0x12640400..0x12640405 nor a lifted function (mnem=12 fall=0)
```

`0x1263fb40` 在 run7 的 skip 表中是一条 **size 0** 的跳过记录（SSSE3/SSE4 0f 3a map
起头的合成目标）。同一个错误还有另外两种 shape：

1. 弱未定义 PLT 槽（`PlanPlt kind 3`）的尾跳，slot 运行期为 0；
2. `PlanPlt kind 0` 的 PLT stub 指向的定义被 `--skip-undecodable` 跳过，或 recorded
   entry hole。

### 4.2 修法（`src/x64/wasm/lower.c6`）

- `wl_in_skipped`：原来的 `addr - k->addr < k->size` 对 `size == 0` 的合成 skip row
  永远为空；现在对 `k->size == 0` 做 `addr == k->addr` 精确命中，非 0 仍做范围检查。
  这解释了 Chromium 的 `0x1263fb40`：该行只有起始地址，没有可界定的长度。
- `wl_branch_slot`：对 `e->kind == 0` 的 PLT alias，target 查不到 lifted body 时，若
  `wl_in_skipped(l, e->target) || wl_ent_unimpl(l, e->target)` 返回 0（call 走表分派，
  tail jump 走 reason-4 trap），不再报
  `the .plt stub at ... jumps to ..., which is not a lifted function`。
- `wl_plt_unimpl`：除原有 kind 5（非函数槽）外，接受 kind 3（弱未定义，运行期为 0 的
  address-0 trap）和 kind 0 且目标为 skipped/entry-hole；tail jump 命中这些情况时
  发射 reason-4 trap 路径。
- `blocks.c6` 的 `wb_tail_to` 保留带地址/指令/函数范围/助记符的诊断信息（见上），
  并在注释里同步 kind 0/3/5 的语义。
- 新增最小复现 fixture：
  - `tests/fixtures/pltweak.s` / `libpltweak.so`：DSO 内 `jmp pltweak_missing@PLT`
    指向 `STB_WEAK` 未定义函数（`PlanPlt kind 3`），lift 必须成功写出、validate、
    direct host 跑出 hello；
  - `tests/fixtures/pltvex.c` / `libpltvex.so`：DSO 内 `jmp pltvex_target@PLT`
    指向 VEX.256 目标，`--skip-undecodable` 下成为 kind 0→skipped，同前验证，
    并检查 skip 行名字包含 `pltvex_target` 与 `direct backend: VEX.256 is unsupported`；
  - `tests/fixtures/skip0tail.s`：`_start` 在 `argc == 777` 的静态不可达分支调用
    `skip0_caller`，后者 `jmp` 到一个无 symbol/无 size、首字节 `0f 3a` 的合成目标，
    使 discovery 记录 **size 0** skip row；运行时 `argc != 777` 直接 exit 0，但 lift
    必须成功写出并 validate，且 stderr 出现 `skipped sub_...: SSSE3/SSE4 0f 3a map`。
- `tests/run.sh` 的现有 `D2 limits` 段新增 PLT/skip0tail 回归（以及 VEX skip、
  `--max-exports` 段）。

### 4.3 run8 的 `branch target is not an instruction boundary`：prefix-skip 中段入口是外部边

run8（wall 716.309 s / CPU 716.206 s / RSS 1,831,332 KiB）跑完了 discovery、
prescan 和 `emit.setup`，在 emit 阶段失败，只留下：

```
x64lang: partial: --skip-undecodable planned funcs=529552 blocks=15332602 skipped=9389 but wrote no artifact
x64lang: /usr/lib/chromium/chromium: branch target is not an instruction boundary of this function
```

出错路径不是 discovery 的入口恢复，而是 `src/x64/wasm/blocks.c6` 的 direct 基本块
构建：`wb_leaders` / `wb_edges` 对函数范围内**每个**条件/无条件分支目标都要求
`wb_find_insn` 找到精确指令边界。但 discovery 对 sized function 内跳到 legacy
prefix（不止 `0xf0`，也包括 `0x66`/`0x67` 等）之后的目标，会按
`lf_entry_inside`/`lf_prefix_skip_target` 把它种成一个**独立的中段入口函数**；
于是外层函数的线性解码里该地址位于跨前缀指令中间，而 `wl_find_fn` 已知道它。
此前只有 `wm_lock_split` 专门拆 `0xf0` run，其余 prefix 目标会在这里被误判为
非法内部边界。

最小复现：`tests/fixtures/prefixjcc.s` 中 `_start` 的 `je 1f` 跳过单字节 `0x66`
落到 `1f` 的 `0x90`：

```
401004: 74 01          je     401007
401006: 66 90          xchg   %ax,%ax
```

旧二进制（`c64269e5…`）报完全相同的
`branch target is not an instruction boundary of this function`；新二进制正常
lift、validate、direct host 运行 exit 0。

修法（`src/x64/wasm/blocks.c6`）：

- 新增 `wb_known_target(WLower *l, addr)`：地址若是已 lifted 函数入口
  （`wl_find_fn`）、skipped body（`wl_in_skipped`）、recorded entry hole
  （`wl_ent_unimpl`）或未实现 PLT stub（`wl_plt_unimpl`），就是计划已解释的
  外部边；
- `wb_leaders`：目标在 `[entry,end_addr)` 内但 `wb_find_insn == WBN_NONE` 时，
  若 `wb_known_target` 为真则按外部跳转处理（不标内部 leader，交给
  `wb_tail_to` 走 tail call / reason-4 trap），否则保留硬错误并附带
  `target/instruction/function/mnem/len` 诊断；
- `wb_edges`：同样对已解释外部目标不加内部 successor，其余中段目标继续报错；
- `wb_analyse` 增加 `WLower *l` 参数（module emitter 传 `l`，单测传 `0` 保持
  原边界拒绝语义）；`wb_lmsg`/`wb_emsg` 保留 `"branch target is not an
  instruction boundary"` / `"branch target is not a block start"` 前缀以兼容
  现有断言；
- 新 fixture `tests/fixtures/prefixjcc.s` 加入 `tests/run.sh` 的 D2 limits 段，
  验证旧错不回归且 direct host exit 0。

### 4.4 run9 的下一道硬墙：wasm32 code section 4 GiB

run9 使用 `603e3905…` 二进制跑完整个计划与发射阶段，没有再遇到语义/边界错误，
但在最后的模块 framing 阶段撞到 wasm32 的固有上限：

```
x64lang: timing emit.setup=102516.6
x64lang: timing emit.phase=1421895.1
x64lang: timing emit.views=11053.8 emit.analyse=19418.0 emit.body=1226599.3 bodies=520222
x64lang: timing emit.tail=1424126.5
x64lang: partial: --skip-undecodable planned funcs=529552 blocks=15332602 skipped=9389 but wrote no artifact
x64lang: /usr/lib/chromium/chromium: the code section exceeds the wasm32 4 GiB section length limit
```

run9 测量：wall 2100.162 s、utime 2040.960 s、stime 10.456 s、CPU 2051.416 s、
maxrss 9,200,104 KiB，无产物。计划/发射计数：`planned funcs=529552`、
`blocks=15332602`、`skipped=9389`、实际发射 `bodies=520222`（含 helper）。
`w_finish_module` 在分配最终产物前检查 code payload 是否超过 u32 LEB128 上限
`0xffffffff`（`src/x64/wasm/encode.c6` 新增的溢出保护），本次触发该保护而不是
静默截断 section header。错误文案没有打印精确 payload 字节数；按 busybox 产物的
比例估算（11,255,904 B / 23,003 blocks ≈ 489 B/block，Chrome 15,332,602 blocks
约 **7.5 GB**，仅为估算，不是 run9 实测值），超出 4 GiB 约 1.7 倍，无法靠单个
wasm32 模块的 section 长度字段容纳。

## 5. 验收结果（最终构建 `build/x64lang`）

最终工作树改动编译出的 `build/x64lang`：**18,336,600 字节**，
sha256 `603e3905d0c492edabc5db99f277fa2856675a0723ad8ea7e67ce075419c058f`。

### 5.1 五门（全部 PASS）

| 门 | 断言数 | 结果 | wall |
|---|---:|---|---:|
| `tests/insns.sh` | 549 | `PASS: insns differential` | 114 s |
| `tests/program_module.sh` | 56 | `PASS: program module` | 5 s |
| `tests/split_proto.sh` | 52 | `PASS: split prototype` | 16 s |
| `tests/m4_table_dispatch.sh` | 31 | `PASS: m4 table dispatch` | 2 s |
| `tests/d5_slim.sh` | 33 | `PASS: d5 data slim` | 1 s |

### 5.2 `tests/run.sh`

在 `/tmp/xl-exp` 运行 `bash tests/run.sh`（日志 `/tmp/exp-run-final4.log`）：

- `1108 ok, 1 skip, 17 FAIL`，wall 384 s；
- `grep '^FAIL: ' | sort` 与基线 `/media/winger/_dde_data/xl-out/base-fails.txt`（17 行）
  **逐行相同**（`diff -u` 为空）；
- `FAIL: x64lang M4` 及 17 条预存在失败与基线一致；无新增失败或 skip；
- 新增的 `exportlimit` / `vexskip` / `pltweak` / `pltvex` / `skip0tail` /
  `prefixjcc` 回归断言全部 `ok`（例如 `ok: pltvex: a PLT tail jump to a skipped
  target traps and still writes a running artifact`、`ok: skip0tail: a tail jump to a
  size-0 skip row traps and still writes a running artifact`、`ok: prefixjcc: a
  prefix-skipped mid-function branch target is an external edge`）；
- 备注（预存在、非本次功能改动）：`src/x64/lower/bittest.c6` 的
  `u8 bts[4] = {0xf0,0x48,0x0f,0xab,0x08};` 是 4 元素数组给了 5 个初始化值，会写相邻
  栈字节使 LOCK BTS 单测偶发多 1 个 failure；本次顺手改为 `bts[5]`，保证 run.sh 的
  FAIL 集合稳定等于基线，不改变任何 emitted wasm。

### 5.3 busybox 负控与确定性

输入 `/tmp/guest-build/busybox-lift-input`（1,469,168 B，sha256
`d8fafc4672e1a57ebbca83fa076db0904276801dbf2f4ca9aff84aec29002d65`），
所有运行均带 `--backend=direct --soft-mmu --lift-all --stats`，产物写到
`/tmp/bb-control-final4/`：

| 运行 | bytes | sha256 |
|---|---:|---|
| flag-off（无额外 flag） | 11,255,904 | `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303` |
| flag-off + `--recover-entries` | 11,255,904 | `67237c36…`（不变） |
| `--direct-stack-guard` | 11,255,904 | `0b0b0c6f5a67f31b4f18890271842e6529e7381f606208e07cd54a383b1c59d3` |
| `--direct-stack-guard --recover-entries` | 11,255,904 | `0b0b0c6f…`（不变） |
| 再加 `--lift-jobs 1` | 11,255,904 | `0b0b0c6f…` |
| 再加 `--lift-jobs 4` | 11,255,904 | `0b0b0c6f…` |
| 再加 `--lift-jobs 8` | 11,255,904 | `0b0b0c6f…` |

所有 7 次运行的完整 stats 行逐字相同：

```
x64lang: stats backend=direct funcs=1508 blocks=23003 instructions=84714 syscalls=191 bytes=11255904 structured=1130 dispatcher=373 reachable=1362 plan=1503 direct_functions=1503 direct_insns=84714 unsupported_insns=0
```

`--recover-entries` 仍是 opt-in；flag-off 产物逐字节保持 `67237c36…`。

## 6. Chromium 实测历史与本次最终 run

命令（输出重定向由 `/media/winger/_dde_data/xl-out/lim/measure_run.py` 记录
wall/user/sys CPU/`RUSAGE_CHILDREN` maxrss，`X64LANG_TIMING=1`）：

```sh
X64LANG_TIMING=1 timeout 3600 build/x64lang /usr/lib/chromium/chromium \
  --backend=direct --soft-mmu --lift-all --skip-undecodable --recover-entries \
  --direct-stack-guard --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --stats -o /media/winger/_dde_data/xl-out/exp/chrome.wasm
```

历史 run（均归档在 `/media/winger/_dde_data/xl-out/exp/chrome-run*.stderr`）：

| run | 限制/错误事件 | wall s | CPU s | maxrss KiB | 结果 |
|---|---|---:|---:|---:|---|
| run1 | 旧 `EXPORT_MAX` 修复前，prescan 后 soft-MMU 重叠 | 636.966 | 636.857 | 1,730,264 | no artifact |
| run2 | 模块基址重叠诊断（`libbsd`/`libbrotlicommon` at 0x88000000） | 0.939 | 0.939 | 411,220 | no artifact |
| run3 | emit.setup 时 `vzeroupper` `[c5 f8 77]` 被 direct 拒绝 | 661.638 | 661.537 | 1,728,160 | no artifact |
| run5 | direct skip 门后 emit.setup 尾跳硬错误（旧文案） | 653.151 | 653.063 | 1,728,496 | no artifact |
| run7 | 加诊断后确认 `0x1263fb40` size-0 skip 目标 | 664.911 | 664.832 | 1,729,548 | no artifact |
| run8 | PLT/size-0 修复二进制（`c64269e5…`）；emit 中段 prefix-skip 边界错 | 716.309 | 716.206 | 1,831,332 | no artifact（`branch target is not an instruction boundary`） |
| run9 | block model 外部边修复二进制（`603e3905…`）；完整 emit 后撞 wasm32 4 GiB code section 上限 | 2100.162 | 2051.416 | 9,200,104 | no artifact（`the code section exceeds the wasm32 4 GiB section length limit`；`bodies=520222`） |

run8 的 discovery/prescan 进度（stderr）：

- `timing lift.discover=315014.3 ms`（entry_at 325.1/217513，entry_inside 665.1，
  synth 43244.5，scan 278865.3，n=529552）
- `timing lift.finish_funcs=10603.6 ms`
- `timing lift.prescan=134048.9 ms`
- `timing lift.mark_runtime+exports=247.3 ms`
- `timing lift.count_dispatch=98674.1 ms`
- `timing emit.setup=97300.8 ms`
- 跳过 9,389 个种子函数（见第 3.2 节分类），其中 433 条来自新增 direct skip 门。
- 最终 `--stats` 与产物结果：run8 在 block model 边界错处未写出产物（见 4.3）；
  run9 跑完所有 520,222 个 body 后在 `w_finish_module` 的 4 GiB code section
  检查处失败，仍未写出产物（见 4.4）。没有可报告的成功 `--stats` / artifact
  validation；已测量到的最新进度是 run9 的 wall/CPU/RSS、timer 和
  `planned funcs=529552 blocks=15332602 skipped=9389 bodies=520222`。

## 7. 剩余限制清单与代价预估（进入 emit/编码后仍需观察）

截至 run9，计划阶段与所有 guest 函数体发射本身均已跑通；剩下的阻塞是 wasm32
code section 的 4 GiB 硬上限（4.4）。下表是当前限制状态、实测数字和后续改法/代价
预估：

| 上限 | 位置 | 当前值 | Chromium 估算/风险 | 需要时改法/代价 |
|---|---|---:|---|---|
| wasm 函数数 `W_MAX_FUNCS` | `src/x64/wasm/encode.c6` | 1,048,576 | 计划 529,552（含跳过 9,389；非跳约 520,163），约 2× 余量 | 提高上限并检查函数索引/表分派索引 u32 范围 |
| wasm 类型数 `W_MAX_TYPES` | `encode.c6` | 256 | 待 emit 实测；若每函数签名类型不合并可能撞 | 提高或按签名去重/hash 合并 |
| 每函数 local 声明组 `W_MAX_LOCALS` | `encode.c6` | 64 | 现有函数未撞；direct 每函数最多固定 XMM/GPR/scratch 组 | 提高或合并同类型 local 组 |
| wasm 导出数 `W_MAX_EXPORTS` | `encode.c6` | 512 | 待 emit 实测；导出的是 guest 入口/表 helper，不是 44k ELF 导出 | 按需提高；导出表行很小 |
| wasm 名字数 `W_MAX_NAMES` | `encode.c6` | 32 | 仅 helper 命名，不随 529k 函数增长 | 基本不会撞 |
| wasm32 code section 长度 | `encode.c6` `put_section`/`put_code_section`/`w_finish_module` | 0xffffffff | **run9 实测撞顶**：520,222 bodies / 15,332,602 blocks，code payload 超过 4 GiB；保护文案已触发（未打印精确字节数；按 busybox 比例估算约 7.5 GB） | wasm32 单模块不能有第二个 code section；只能把输出拆成多个 wasm 模块（共享 memory/table/globals、跨模块调用/表分派/启动链，估计 1.5–3k LOC + 至少 2–4 次 35 min Chrome 实测）或大幅压缩编码 >45%（需 wasm 级 peephole/惰性 flags 等，代价同样大且不确定）；下一步先给错误文案补精确 bytes |
| wasm32 线性内存 | 运行时/soft-MMU 布局 | 4 GiB 地址空间 | 当前 windows 覆盖 guest 地址不重叠，soft-mmu 页表/内存段按实际窗口构建；本次已修模块窗口步越 | 若超 4 GiB 需调整 guest 地址映射或拆模块 |
| direct x87/D9 未建模成员 | `decode.c6`/`lower.c6` | 9/16 成员 lower，7 个拒绝 | run8 已以 skip 行记录 3 条 `x87 transcendental is unsupported` | 需要时补 fsin/fcos/fptan/fxtract/fsincos/fdecstp/fincstp 语义 |
| direct 其它 VEX/EVEX/BMI/string compare | `decode.c6` | 以 skip 行+reason-4 trap 兜底 | run8 已记录 433 条 direct skip（VEX.256 306、EVEX 78…） | 逐个实现可减少 trap 面；不影响 lift 完成 |
| PLT/weak 未解析目标 | `lower.c6` | weak kind3 / skipped kind0 / size0 skip 均走 reason-4 trap | 本次已修；无新硬错误 | 无 |
| 多 wasm 模块输出 | 尚无 | 单模块 | run9 证明单模块字节数不够；需要新的 artifact 布局/加载契约 | 设计并实现多模块输出与共享 runtime/表/内存，或先支持最大函数子集的可运行产物（需产品确认，不能默默丢函数） |
| 4 GiB 边界的精确诊断 | `encode.c6` | 只有布尔拒绝 | 本次错误未带精确 code payload 字节数 | 下一次把 `code_payload` 打印进错误并记录；无需改架构 |
| 其他未跑到的发射错误 | `lower.c6`/`module.c6` | — | run9 已完整发射 520,222 bodies，未见其它 emit/lower 语义错误；run8 的 block 边界错已由 4.3 修复 | 若未来拆模块引入新错误，按最小复现修 |
