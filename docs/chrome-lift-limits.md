# Chromium `--stats` 的两个剩余限制：块表上限与末尾条件分支 fall-through

本文记录把 Chromium 直译推进到完整 `--stats` 时最后两个核心限制的定位、修法和实测。
两项都修完后，Chromium 已通过 14.3M blocks 与 libc `0xa3ac3` 的末尾 `jb`，在 prescan
结束时有完整进度（`funcs=529730 blocks=15343962 skipped=9067`），随后撞到新的上限
`EXPORT_MAX`；产物没有写出。第 4 节给出新阻塞的精确位置、需要的容量和本次实测数据。

## 1. 块表上限 `LF_MAX_BLOCK_ENTRIES`

### 1.1 根因

块表是程序级 `PlanBlock` 数组，每个基本块 leader 一行。Chromium 的 110 个模块（主
PIE + 109 个 DSO）需要 **14,275,631** 个块记录（本次修复 jcc 后实测为
**15,343,962**），而旧上限是 `2^23 = 8,388,608`：

- `src/x64/lift/driver.c6`：`LF_MAX_BLOCK_ENTRIES = 8388608`；
- `src/x64/wasm/blocks.c6`：`WB_MAX_BLOCKS = 8388608`（每函数块表的配套上限）。

`Prog` 的块记录在 `lf_record_block_case`（`discover.c6`）和并行 prescan 的
`lf_pre_merge_blocks`（`fixups.c6`）两处增长与检查，任一处到达旧上限都会以
`more block-level entries than LF_MAX_BLOCK_ENTRIES` 硬错误结束。

### 1.2 改法：提高上限 + `--max-blocks` 可配置

- `src/x64/lift/driver.c6`
  - `LF_MAX_BLOCK_ENTRIES = 33554432`（`2^25`，对 14.3M 留 2.35× 余量）；
  - 新增 `LF_PAD_MAX = 4096`（见第 2 节）；
  - 新增静态变量 `lf_max_blocks` 与 `set_max_blocks(u64)`，`0` 表示恢复编译期默认值；
  - `Prog` 新增 `u32 max_blocks`（`driver.c6:513`）。
- `src/x64/lift/discover.c6`
  - 新增 `lf_block_limit(Prog*)`（`discover.c6:2365-2368`）；
  - `lf_record_block_case` 用 `maxb` 检查并限制容量翻倍（`discover.c6:2375-2390`）；
  - 错误文案改为 `more block-level entries than LF_MAX_BLOCK_ENTRIES (see --max-blocks)`。
- `src/x64/lift/fixups.c6`
  - `lf_pre_merge_blocks` 使用同一个 `lf_block_limit(p)`（`fixups.c6:829-852`），保证并行
    prescan 与串行 append 在同一上限处失败。
- `src/x64/lift/dispatch.c6`
  - `lift_plan` 的两条入口（`dispatch.c6:1273-1275` 与 `1505-1507`）把
    `--max-blocks` 复制到 `p->max_blocks`；同时填充 `PlanFunc.fall_entry`。
- `src/main.c6`
  - `Cli.max_blocks`（`main.c6:142-144`）；
  - `--max-blocks <n>` 解析与校验（`main.c6:861-873`）：`1 .. 0xffffffff`，
    非法值报 `--max-blocks needs a positive count up to 4294967295`；
  - 两条执行路径调用 `set_max_blocks`（`main.c6:1906`、`2597`）。
- `src/x64/wasm/blocks.c6`
  - `WB_MAX_BLOCKS = 33554432`（`blocks.c6:86`），随全局上限同步提高，保证单个病态
    函数不会先于全局表报错。

默认值仍是 33,554,432；`--recover-entries` 仍是 opt-in，未改默认值。

### 1.3 每行大小与 14.3M blocks 的内存估算

没有压缩行结构，前后都是 **24 B/行**：

- `PlanBlock`（`src/x64/lift/driver.c6:341`）：`u64 addr` + `u64 fn_addr` + `u32 mod`
  + `bool named`（+3 B padding）= **24 B**。`Plan.blocks` 就是这份记录本身，不再拷贝第二份。
- 直接后端的 `WBlk`（`src/x64/wasm/module.c6`，字段 `addr/fn_addr/named`）同样是
  **24 B/行**；`main.c6:2018-2029` 用 `calloc(plan.nblocks, sizeof(WBlk))` 精确分配。

`PlanBlock` 数组按 256 起步倍增，14.3M 落在 16,777,216 行容量上：

| 项目 | 14,275,631 blocks | 本次实际 15,343,962 blocks |
|---|---:|---:|
| `PlanBlock` 容量/行数 | 16,777,216 行 × 24 B = **402,653,184 B（384 MiB）** | 同左，仍为 16M 容量 = **384 MiB** |
| `WBlk` 精确行数 × 24 B | 342,615,144 B（**326.75 MiB**） | 368,255,088 B（**351.2 MiB**） |
| 两张块表合计（估算） | **710.75 MiB** | **735.2 MiB** |
| 其它计划表（粗算） | `PlanFunc` 32 B × 529,730 ≈ 16.2 MiB；`WFunc` 32 B × nfunc ≈ 16.2 MiB；`WFnState` ≈ 96 B × nfunc ≈ 48.5 MiB | 同量级 |

实际 Chromium（本次运行，prescan 结束时、尚未进入 emit，所以还没有分配 `WBlk`）：

- **峰值 RSS = 1,366,216 KiB = 1,334.2 MiB ≈ 1.303 GiB**
- 同一宿主上前一轮在 14,275,631 blocks 撞 jcc 错误时测得 **RSS 1,334,912 KiB
  （1.273 GiB）**，与上面的块表+计划表量级一致。
- 如果进入 emit，`WBlk` 再占约 **351 MiB**（15.34M blocks 时），之后还有 wasm 模块
  编码缓冲；这是后续实测的预期增量。

### 1.4 下一个会撞上的结构上限

当前计划数据与各上限对比（Chromium 实测/上限）：

| 上限 | 位置 | 当前需要 | 上限 | 余量 |
|---|---|---:|---:|---|
| 块记录 | `LF_MAX_BLOCK_ENTRIES` / `WB_MAX_BLOCKS` | 15,343,962 | 33,554,432 | 2.19× |
| 函数总数 | `LF_MAX_FUNCS_TOTAL` / `MAX_FUNCS` / `W_MAX_FUNCS` | 529,730（非跳过约 520.7k） | 1,048,576 | ~2× |
| 模块数 | `W_MAX_MODULES` / `MODULE_MAX` | 110 | 256 | 2.33× |
| **导出符号** | **`EXPORT_MAX`（`elf.c6:344`，检查在 `export.c6:38-40`）** | **44,317** | **16,384** | **已撞，见第 4 节** |
| wasm 类型 | `W_MAX_TYPES` | 未到 emit | 256 | 待测 |
| wasm 局部变量组 | `W_MAX_LOCALS` | 未到 emit | 64 | 待测 |
| wasm 导出数 | `W_MAX_EXPORTS` | 未到 emit | 512 | 待测 |
| wasm 名字 | `W_MAX_NAMES` | 仅 helper 命名 | 32 | 不随函数数增长 |
| wasm32 内存/段长度 | wasm spec u32 / 4 GiB | 未到 emit | 4 GiB 线性内存与 u32 section length | 待测 |

`W_MAX_FUNCS`、`MAX_FUNCS`、`LF_MAX_FUNCS_TOTAL` 都在 1,048,576，当前函数数只用了约一半。
下一个真正卡住 Chromium 的是导出表（44,317 > 16,384），不是块表或函数表。

## 2. 末尾条件分支没有 fall-through

### 2.1 地址与字节现场

报错地址：`conditional branch has no fall-through inside this function at
0x0000000050fadac3 [0f 82 b7 4d 07 00]`。

Chromium 加载的 `libc.so.6` 基址为 `0x50f00000`，因此：

- 地址 `0x50fadac0..0x50fadac9` 对应 libc 文件虚址 `0xa3ac0..0xa3ac9`；
- 该范围是一个独立 FDE `pc=0xa3ac0..0xa3ac9`（`readelf --debug-dump=frames` 可查），
  字节为：

  ```
  0xa3ac0: 48 39 d1              cmp %rdx,%rcx
  0xa3ac3: 0f 82 b7 4d 07 00     jb  0x118880 <__chk_fail@@GLIBC_2.3.4>
  ```

- `jb` 的目标 `__chk_fail` 是另一个已提升/已定义函数入口；fall-through 地址是
  `0xa3ac9`，其后是 **0x37 字节、5 条 11 字节 NOP** 的对齐填充，直到下一个 FDE
  `0xa3b00..0xa4052` 的入口：

  ```
  0xa3ac9: 66 66 2e 0f 1f 84 00 00 00 00 00   (NOP ×5，共 0x37 字节)
  0xa3b00: 48 89 f8 ...                       (下一函数入口，FDE 0xa3b00)
  ```

所以 `0xa3ac0` 是一个 9 字节的完整小函数，两条边都离开本函数：taken 到
`__chk_fail`，fall-through 跨过 0x37 字节 NOP 到 `0xa3b00` 这个已提升入口。
这不是函数切分算错，也不是 discovered 范围错误，语义上 fall-through 就是一个合法
的跨函数尾调用目标。

### 2.2 根因（两层）

1. **padding 步行上限太小**：`lf_mark_leaders`（`src/x64/lift/scan.c6:690-713`）在
   `find_func_at(fall) == 0` 时调用 `lf_padding_entry` 跨 NOP 找下一个已提升入口。
   `lf_padding_entry` 原来使用固定的 16 字节上限；libc 这里有 0x37（55）字节 NOP，
   步行到第二个 11 字节 NOP 就越过上限返回 0，于是 `lf_mark_leaders` 报
   `conditional branch has no fall-through inside this function`。
2. **直接后端没有末尾条件分支的跨函数 fall-through 语义**：IR 链的
   `emit_cond_edges` 已经使用 `Insn.fall_entry` 做条件尾调用，但 `wasm/blocks.c6` 的
   `wb_edges` 只在 `last + 1 < w->nin` 时给 fall 后继，`wb_plain` 在 `fall == WBN_NONE`
   时一律走 `wb_off_end`（reason-1 trap）。即使 discovery 解析出 `fall_entry`，直接
   后端的 untaken 边仍会错误地变成 off-end trap。

### 2.3 修法

1. `src/x64/lift/driver.c6:101-112`：新增 `LF_PAD_MAX = 4096`（一页；只跳过 NOP，
   最终仍要求落在已提升入口，因此不会把非代码地址猜成边）。
2. `src/x64/lift/scan.c6:450-470`：`lf_padding_entry` 的 `limit` 从固定 16 改为
   `off + LF_PAD_MAX`。
3. 把解析出的 fall-through 入口传遍直接后端，而不是重新推导：
   - `src/x64/machine.c6:286-294`：`Func.fall_entry`；
   - `src/x64/lift/scan.c6:711-713`：`lf_mark_leaders` 解析出 `next` 后同时写
     `ins->fall_entry`（IR 链既有字段）和 `f->fall_entry`（计划/直接后端）；
   - `src/x64/lift/driver.c6:608-615`：`PlanFunc.fall_entry`；
   - `src/x64/lift/dispatch.c6:1632-1634`：`PlanFunc` 填充时复制；
   - `src/main.c6:2010-2015`：plan → `WFunc.fall_entry`；
   - `src/x64/wasm/module.c6:335-345`、`533-543`、`4597-4599`：`WFunc` / `WFnState`
     字段与拷贝；
   - `src/x64/wasm/module.c6:3333-3334`：`wm_views` 把 `fall_entry` 放到最后一条
     `WInsn.fall_addr`（`src/x64/wasm/lower.c6:438-441` 新增字段）；
   - `src/x64/wasm/module.c6:3966-3972`：`wm_mark_reachable` 把 fall-through 目标
     标成可达，保证非 `--lift-all` 模式下目标 body 也会发射。
4. `src/x64/wasm/blocks.c6`
   - `wb_tail_to(e, in, target)`（`blocks.c6:1180-1235`）抽出按目标地址跳转的尾调用
     逻辑，`wb_tail` 仍传入 `in->dst.disp`；
   - 新增 `wb_cond_fall(e, in)`（`blocks.c6:1244-1248`）：`fall_addr == 0` 时保留原来的
     `wb_off_end`，否则对 `fall_addr` 发 `wb_tail_to`；
   - `wb_plain` 的两条末尾条件分支路径（taken 在外与 taken 在内，
     `blocks.c6:1370-1400`）在 `fall == WBN_NONE` 时调用 `wb_cond_fall`，生成
     `if (cond) { tail taken } ; tail fall` / `if (cond) { br taken } ; tail fall`
     的 wasm 形状，与 IR 链的条件尾调用语义一致。
   - 没有修改 IR 链的 lowering（`lower/int.c6` / `lower/x87.c6` 未动）；IR 链原本就
     按 `Insn.fall_entry` 生成合法的 `br i1` 两目标边。

### 2.4 最小复现 fixture

新增 `tests/fixtures/condpad.c`：用真实 libc 字节形态构造

```
condpad_entry:  cmp %esi,%edi ; jb condpad_fail        (9 字节，symbol size=9)
                <5 × 11 字节真实 libc NOP，正好 0x37 字节>
condpad_next:   mov $42,%eax ; ret
condpad_fail:   mov $99,%eax ; ret
```

- `condpad_entry(1,2)` 走 taken → `99`；
- `condpad_entry(2,1)` 走 fall-through 跨 0x37 字节 NOP → `42`；
- `condpad_next()` 作为普通入口 → `42`；
- 全部相等才 `exit 42`。直接后端和 IR 链都必须退出 42，且 stdout/stderr 字节一致。

`tests/run.sh` 已接入 `build_fixture condpad.c condpad` 和
`d2_case "$FIXTURES/condpad" condpad 42 ...`（新增 11 条 `ok` 断言，见第 3 节）。

手工验证摘要：

```
build/x64lang .../condpad --backend=direct --stats  ->  exit 42 (node direct host), validate true
build/x64lang .../condpad --backend=ir   --stats  ->  IR wasm exit 42
--max-blocks 1   -> exit 1, more block-level entries than LF_MAX_BLOCK_ENTRIES (see --max-blocks)
--max-blocks 0   -> exit 2, --max-blocks needs a positive count up to 4294967295
```

## 3. 验收、负控与确定性

### 3.1 五道门（全绿）

在 `/tmp/xl-lim` 用最终 `build/x64lang`（18265716 字节）：

| 门 | 结果 |
|---|---|
| `tests/insns.sh` | `exit=0`, `PASS: insns differential`（112 s） |
| `tests/program_module.sh` | `exit=0`, `PASS: program module`（4 s） |
| `tests/split_proto.sh` | `exit=0`, `PASS: split prototype`（16 s） |
| `tests/m4_table_dispatch.sh` | `exit=0`, `PASS: m4 table dispatch`（2 s） |
| `tests/d5_slim.sh` | `exit=0`, `PASS: d5 data slim`（1 s） |

### 3.2 `tests/run.sh`

日志重定向到仓库外（`/tmp/lim-test-run2.log`），FAIL 集合排序后与基线
`/media/winger/_dde_data/xl-out/base-fails.txt` **逐行相同**（17 行，diff 为空）。

- 结果：**1081 ok, 1 skip, 17 FAIL**（基线 1070 ok / 1 skip / 17 FAIL；多出的 11 条
  全部来自新增的 `condpad` 回归断言：1 条编译 + 10 条直接/IR/validate 断言）。
- `FAIL: x64lang M4` 与基线的 17 条预存在失败完全一致，没有新增失败或 skip。
- 备注（预存在、非本次引入）：`src/x64/lower/bittest.c6:122` 的
  `u8 bts[4] = {0xf0,0x48,0x0f,0xab,0x08};` 是 4 元素数组给了 5 个初始化值，
  个别运行会因越界写到相邻栈字节而使 LOCK BTS 单测失败（12 failures 而非基线的
  11）；重跑后恢复到 11 failures，最终验收日志为基线 FAIL 集合。此问题与本次改动无关。

### 3.3 busybox 负控与确定性

输入：`/tmp/guest-build/busybox-lift-input`（1,469,168 B，
sha256 `d8fafc4672e1a57ebbca83fa076db0904276801dbf2f4ca9aff84aec29002d65`），
所有运行均带 `--backend=direct --soft-mmu --lift-all`：

| 运行 | 字节数 | sha256 | stats 行 |
|---|---:|---|---|
| flag-off（默认） | 11,255,904 | `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303` | 相同 |
| `--direct-stack-guard` | 11,255,904 | `0b0b0c6f5a67f31b4f18890271842e6529e7381f606208e07cd54a383b1c59d3` | 相同 |
| `--direct-stack-guard --recover-entries` | 11,255,904 | `0b0b0c6f…`（不变） | 相同 |
| 再加 `--lift-jobs 1` | 11,255,904 | `0b0b0c6f…` | 相同 |
| 再加 `--lift-jobs 4` | 11,255,904 | `0b0b0c6f…` | 相同 |
| 再加 `--lift-jobs 8` | 11,255,904 | `0b0b0c6f…` | 相同 |

所有 stats 行均为：

```
x64lang: stats backend=direct funcs=1508 blocks=23003 instructions=84714 syscalls=191 bytes=11255904 structured=1130 dispatcher=373 reachable=1362 plan=1503 direct_functions=1503 direct_insns=84714 unsupported_insns=0
```

`--recover-entries` 仍为 opt-in；flag-off 产物保持 `67237c36…` 逐字节不变。

## 4. Chromium 实测（`timeout 2400`，有界结束）

### 4.1 命令与测量方式

工作目录 `/tmp/xl-lim`，二进制约 18.27 MB；`X64LANG_TIMING=1`，输出到仓库外：

```sh
X64LANG_TIMING=1 timeout 2400 build/x64lang /usr/lib/chromium/chromium \
  --backend=direct --soft-mmu --lift-all --skip-undecodable --recover-entries \
  --direct-stack-guard --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  --argv chrome --stats -o /media/winger/_dde_data/xl-out/lim/chrome.wasm
```

本次用 Python `resource.getrusage(RUSAGE_CHILDREN)` 记录 wall/CPU/峰值 RSS（宿主机
没有 `/usr/bin/time`）；日志：`/media/winger/_dde_data/xl-out/lim/chrome.stderr`
（约 44 MB，含 `synth_refused` 行），测量：`.../lim/chrome.measure`。

### 4.2 结果

**进程在 461.808 s 以 exit code 1 结束，没有产物。**

| 指标 | 实测 |
|---|---:|
| wall | 461.808 s（远小于 2400 s 上限，不是 timeout） |
| user CPU | 458.208 s |
| sys CPU | 3.539 s |
| **CPU 总秒** | **461.747 s** |
| **峰值 RSS** | **1,366,216 KiB = 1,334.2 MiB ≈ 1.303 GiB** |
| artifact_bytes | **0**（未写出 `/media/.../chrome.wasm`） |
| sha256 / `WebAssembly.validate` | 不适用（无产物） |

关键进度（stderr）：

```
timing entry_at=319.9 n=217660 entry_inside=664.0 n=217660 synth=43335.6 n=217264 scan=277090.5 n=529730
timing lift.discover=314159.8
timing lift.finish_funcs=11178.1
timing lift.prescan=135396.9
partial: --skip-undecodable reached funcs=529730 blocks=15343962 skipped=9067
  (seeds=9008: undecodable=5580 unbounded=9 cpu-feature=3418 synth-no-image=1 ...
   plt-stub=59) before the refusal
stats synth_refused=321684 synth_seeds=812613 synth_midboundary=24
stats synth_oob=1 synth_oob_funcs=1 body_oob=0 body_oob_funcs=0
```

因此 `--stats` 的最终一行（含 `instructions/syscalls/bytes`）没有打印；但 discovery 与
prescan 均已完整跑完，**blocks 已达到 15,343,962**（超过 14.3M），并且 **libc
`0xa3ac3` 的 `jb` 不再报 fall-through 错误**。

### 4.3 新阻塞：`EXPORT_MAX`

失败点：

```
x64lang: /usr/lib/chromium/chromium: more exported symbols than EXPORT_MAX
```

- 检查位置：`src/x64/lift/export.c6:38-40`，`lf_count_exports`（被 `lift_plan` 在
  `dispatch.c6:1304` / `1524` 调用，位于 prescan 完成后、返回 plan 之前，所以
  直接后端的 `WBlk`/emit 尚未开始）。
- 上限定义：`src/x64/elf.c6:344`，`EXPORT_MAX = 16384`。
- **实际需要：44,317 个导出符号**（按 `lf_count_exports` 的同一谓词统计 Chromium
  的 110 个模块：`.dynsym` 中 `STT_FUNC`/`STT_OBJECT`、`STB_GLOBAL`/`STB_WEAK`、
  `STV_DEFAULT`、`shndx != SHN_UNDEF`、名字非空；用 `readelf --dyn-syms -W` 逐模块
  实测求和）。

贡献最大的模块（同谓词）：

| 模块 | 导出数 |
|---|---:|
| libstdc++.so.6 | 5,974 |
| libicuuc.so.74 | 3,891 |
| libc.so.6 | 2,996 |
| libgio-2.0.so.0 | 2,136 |
| libglib-2.0.so.0 | 1,877 |
| libasound.so.2 | 1,843 |
| libxml2.so.2 | 1,784 |
| libopenh264.so.7 | 1,635 |
| libgnutls.so.30 | 1,359 |
| libX11.so.6 | 1,235 |
| 其余 100 个模块 | 合计约 21,587 |

需要把 `EXPORT_MAX` 至少提高到 44,317；按同一预算风格，下一档 2 的幂是
**65,536**（1.48× 余量，`ExportSym` 24 B/行 × 65,536 ≈ 1.5 MiB），或 **131,072**
（2.96× 余量，约 3 MiB）。`ExportSym` 实际只在导出表中占 24 B/行；直接后端在
`lf_collect_exports` 之后并不使用该表，主要是 IR 链的 dlsym/metadata 需要，当前
阻塞发生在后端分叉之前，所以两种后端都会先撞到它。

### 4.4 产物合法性结论

`/media/winger/_dde_data/xl-out/lim/chrome.wasm` 不存在，`artifact_bytes=0`；
没有 sha256，也没有可交给 `node -e 'new WebAssembly.Module(...)'` 或
`wasm-tools validate` 的产物。下一步是先提高 `EXPORT_MAX`（至少 65,536）并重跑同一条
`timeout 2400` 命令；在 emit 阶段还要继续观察第 1.4 节列出的 wasm32 4 GiB 内存/段长度、
`W_MAX_TYPES=256`、`W_MAX_LOCALS=64` 等限制。

## 5. 改动文件

- `src/x64/lift/driver.c6`（`LF_MAX_BLOCK_ENTRIES`、`LF_PAD_MAX`、`--max-blocks`
  全局、`Prog.max_blocks`、`PlanFunc.fall_entry`）
- `src/x64/lift/discover.c6`（`lf_block_limit`、块表检查/错误文案）
- `src/x64/lift/fixups.c6`（并行 prescan 合并使用 `lf_block_limit`）
- `src/x64/lift/scan.c6`（`lf_padding_entry` 使用 `LF_PAD_MAX`；发布 `Func.fall_entry`）
- `src/x64/lift/dispatch.c6`（`max_blocks` 与 `PlanFunc.fall_entry` 填充）
- `src/x64/machine.c6`（`Func.fall_entry`）
- `src/x64/wasm/blocks.c6`（`WB_MAX_BLOCKS`、`wb_tail_to`、`wb_cond_fall`、末尾条件
  分支 fall-through 尾调用）
- `src/x64/wasm/lower.c6`（`WInsn.fall_addr`）
- `src/x64/wasm/module.c6`（`WFunc/WFnState.fall_entry`、`wm_views`、可达性）
- `src/main.c6`（`--max-blocks` CLI、`WFunc.fall_entry` 拷贝）
- `tests/fixtures/condpad.c`（新增最小复现）
- `tests/run.sh`（构建并运行 `condpad` 直接/IR 回归）
- `docs/chrome-lift-limits.md`（本文）
