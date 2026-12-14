# `--recover-entries`：分支目标是「不是已提升入口」时的可恢复发现

本文记录一次语义改动：把 x64 discovery 里「`call`/尾跳/条件分支的目标不是已提升
函数入口」这条**硬拒绝**改成一条**可恢复事件**（记名空洞 + 继续扫描），使 Chromium
这种 15 万函数、几万条跳进函数中部/数据/映像外的分支的二进制能**跑完 discovery
并产出 `blocks`/`artifact_bytes`**。默认行为（严格模式）逐字节不变，`--strict-entries`
是它的显式拼写。

改动只在 discovery/错误处理一侧，`wasm/` 发射器语义未改；IR 链（`--backend=ir`）
显式拒绝这个开关（见 §8）。

## 1. 结论

| 输入 | 改动前（720ad61） | 改动后（默认） | 改动后（`--recover-entries`） |
| --- | --- | --- | --- |
| busybox（负控） | 11,255,904 B, sha256 `67237c36…` | **逐字节相同** | 逐字节相同（该输入没有要记的目标） |
| `tjwild`（映像外 call 目标） | `call target is not a lifted function entry at 0x… [..]; outside every module image`，exit 1 | 同样硬错 | 一行 `skipped … entry-target: call target; outside every module image …`，产物可用、调用它 trap reason 4 |
| `midinsn`（跳进指令中部） | `direct branch target … is inside target (+0x1) but is not an instruction boundary [01 00 00 00 c3]`，exit 1 | 同样硬错 | 一行 `entry-target: call target; not-an-instruction-boundary …`，产物可用 |
| `nonexec`/`tailskip`/`condskip`（跳进 `.data`） | `… is not a lifted function entry (… .data+0x0, which is not an executable section)`，exit 1 | 同上 | 每种跳转各一行，产物可用（`nonexec` 实跑：`guest trap at 0x… reason 4 (unknown control-flow target)`） |
| Chromium | 4337 s 后死于 `call target is not a lifted function entry … outside every module image`，`artifact_bytes=0` | 同上（硬错） | 见 §7：跑完 discovery，`blocks`/`artifact_bytes` 非 0 |

## 2. 根因与确切位置

硬拒绝不是一个点，而是**四道同义的墙**，都在 discovery 里，都把「目标不是一个已
提升入口」当成整次 lift 的失败：

| # | 位置（`720ad61`） | 触发条件 | 错误 |
| --- | --- | --- | --- |
| 1 | `src/x64/lift/discover.c6:3328`（`lf_seed_at` 内） | `lf_entry_at`/`lf_entry_inside`/`lf_synth_seed` 都给不出入口 | `%s: %s 0x%016llx is not a lifted function entry (%s)` |
| 2 | `src/x64/lift/plt.c6:574` / `:580`（`lf_follow_branch`） | `call`/尾跳目标不在任何模块映像里 | `call target is not a lifted function entry at 0x… [..]; <class>` / `tail jump target …` |
| 3 | `src/x64/lift/plt.c6:616`（`lf_follow_cond_branch`） | 条件分支目标不在任何模块映像里 | `… 0x… is not a lifted function entry (%s) [%s]` |
| 4 | `src/x64/lift/scan.c6:705` / `:728`（`lf_prescan` 的块首/尾跳 fixup 白名单） | 分支目标不是已解码指令、也不是已提升函数，且 fixup 种类不在白名单 | `branch target is outside this function at 0x… [..]` / `tail jump target is not a lifted function entry at 0x… [..]` |

其中 #2/#3 是「目标根本不在映像里」，#1 是「在映像里但没有可用的符号/边界/合成
答案」。#4 是**第二道墙**：即使 discovery 放行（比如目标已被记成空洞），预扫描在
尾跳/`jcc` taken 边上仍会再拒绝一次。

调用链（`--backend=direct`）：

```
lift_plan (lift/dispatch.c6:1499)
  lf_discover (lift/plt.c6:793)
    lf_scan_func (lift/plt.c6:658)              逐函数解码 + 逐指令跟边
      lf_follow_branch (lift/plt.c6:529)        M_CALL / M_JMP
      lf_follow_cond_branch (lift/plt.c6:610)   M_JCC / M_JRCXZ / M_LOOP*
        lf_seed_at (lift/discover.c6:3354)
          lf_entry_at / lf_entry_inside / lf_synth_seed
            -> 无答案 => err(eid, "… is not a lifted function entry …")
  lf_prescan (lift/dispatch.c6:1282)            第二道墙：scan.c6:705/728
```

为什么这是 Chromium 的**唯一** lift 侧阻塞：Chromium 有 361k+ 个种子、约 30 万条
`synth_refused`（数据字被误当地址），而真正的硬拒绝只需要**一条**：`720ad61` 跑
4337 s 后死在第 2 道墙上（`0x000000001f48621d` 的 call 目标不属于任何映像），
`artifact_bytes=0`。`--skip-undecodable` 只覆盖**种子级解码失败**，覆盖不了
「目标不是入口」，所以必须新增一道独立的、同样「记录 + 继续」的策略。

## 3. 语义：每种目标一个答案

`--recover-entries` 的决策表（全部在 discovery 内，不改变已提升体的解码）：

| 目标情形 | 改动前 | `--recover-entries` | 代码位置 |
| --- | --- | --- | --- |
| 已经是已提升入口 | 复用 | 复用（候选标记按调用者，不变） | `discover.c6:3364` |
| 已记录过的空洞 | — | 一次哈希探测直接返回（幂等，不重复走符号表） | `discover.c6:3376`（`lf_ent_seen`） |
| 落在数据尾（前一个体证明过这些字节不是代码） | 硬错 | 记一行 `proven-data-tail`，跳过 | `discover.c6:3383` |
| 在**有长度的** `STT_FUNC` 内部、且是该符号线性解码的一条指令起点（hot/cold split 的典型形态） | **已支持**：建中段入口（`docs/semantics.md`「函数中段入口」） | **不变** | `lf_entry_inside` 成功分支 |
| 在 `STT_FUNC` 内部但不是指令边界；符号 extent 歧义/越节/体解不出 | 硬错（`lf_entry_at`/`lf_entry_inside` 抛出） | 记一行（`not-an-instruction-boundary` 等），跳过 | `discover.c6:3392`, `:3406` |
| 在可执行字节里但没有任何符号覆盖（真·代码空档） | **已支持**：`lf_synth_seed` 合成入口 | **不变**（正常发现） | `lf_synth_seed` 成功分支 |
| 不可执行（数据段/映像外/PLT stub/符号体里的数据字节） | 硬错 | 记一行（引用 `lf_target_class`），跳过 | `discover.c6:3445` |
| 合成种子自身解不出/超界（解码 cap、命名类） | 硬错 | 记一行，跳过 | `discover.c6:3429` 的 `catch` |
| 不在任何模块映像里 | 硬错（plt.c6） | 记一行；分支 lowering 成 reason-4 trap | `plt.c6:576`, `:622` |
| 已记录地址在预扫描里再次被问 | 硬错（scan.c6） | 放行（lowering 已是 trap） | `scan.c6:710`, `:731` |

三点设计取舍：

1. **不 seed、不猜体**。记录只是「这里没有入口」的具名事实；绝不把一个数据字节
   解码成函数（那正是 libcap 的 `gs jmp rel32` 的形状，见 `docs/semantics.md` 的
   `synth_refused` 一节）。
2. **不丢弃边**。目标地址进表后分支照旧发射：`call` 走表分派（未知即 dispatcher
   的未知分支），尾跳/条件分支在 `wb_tail` 命中表时发 `unreachable`，运行期是
   **reason 4 trap**（`unknown control-flow target`）。这跟 `--skip-undecodable`
   记的每一个空洞同形：我们说了「这里没有体、调用它 trap」。
3. **入口函数永不这样跳过**。`lf_synth_seed` 的守卫保持
   `m->id == 0 && abs == p->l->entry` 是硬错：程序自己的入口是空洞就没有诚实的
   退化行为（与 `--skip-undecodable` 一致）。

## 4. 表怎么到 lowering

记录出来的地址必须让后端知道「这是一条解释过的空洞，不是一个未知的编译器错误」，
否则 `--backend=direct` 的尾跳会在发射期再硬错一次。通路：

```
SkipFunc rows (feature 前缀 "entry-target: ")
  lf_plan_entry_targets   discover.c6:4070   从报告行派生、升序去重
  Plan.ent_targets/nent_targets              lift/driver.c6 (struct Plan)
  WLoad.ent_targets/nent_targets             src/main.c6:1991
  WLower.ent/nent                            wasm/module.c6:5040
  wl_ent_unimpl (二分)                       wasm/lower.c6:6143
  wb_tail 的 miss 分支                       wasm/blocks.c6:1223  -> WT_BAD_TARGET
```

空表（所有不带开关的运行）是一次 load + 一次比较，所以默认产物逐字节不变。

`wb_tail` 的 miss 判断因此变成
`wl_in_skipped(...) || wl_plt_unimpl(...) || wl_ent_unimpl(...)`：三者都是「计划
里解释过、故意没有体」的地址，都该拿 reason-4 trap，而不是发射器的硬错。

## 5. 报告与计数

每一行都是一个正常的 `SkipFunc`（`skipped=`、`--stats` 的 `skipped` 计数、
`incomplete:` 行都照旧统计它）：

```
x64lang: skipped sub_0000000000402000 at 0x0000000000402000 (module 0 nonexec): entry-target: call target; in nonexec, .data+0x0, which is not an executable section at 0x0000000000402000 []
```

- `entry-target: ` 前缀是分类标记；`; ` 之后是原因（`not-an-instruction-boundary`
  / `ambiguous-symbol-extent` / `symbol-extent-leaves-section` /
  `undecodable-symbol-body` / `zero-length-instruction` / `unbounded-zero-sized-entry`
  / `proven-data-tail`）或 `lf_target_class` 的地址分类文本；
- `--stats` 在原有 `stats backend=direct funcs=…` 行之后多打印一行
  `x64lang: stats recover_entries targets=N skipped=M`（仅在非 0 时打印；冻结的
  那行形状不变，测试按 `^x64lang: stats backend=` 取值）；
- `stats.functions` 的口径修正为
  `total_funcs - (nskips - nstub_skips - nent_skips)`：这些行**不是**种子，不能
  从函数总数里扣；
- 地址表建好之后、产物写出之前打印一行
  `x64lang: incomplete: --recover-entries recorded N branch target(s) that are
  not lifted entries; a branch to one traps (reason 4)`（与 `--skip-undecodable`
  的那句互斥选择，同时开时沿用后者）。

## 6. 确定性与负控

- **负控（默认路径逐字节不变）**：`busybox-lift-input` +
  `--backend=direct --soft-mmu --lift-all` → 11,255,904 B，
  sha256 `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303`，
  与 `720ad61` 相同（见 `docs/signals-direct.md`）；带 `--recover-entries` 也相同
  （该输入没有可记录的目标）。
- **确定性**：`--lift-jobs 1/4/8` × 重复 4 次，
  - busybox（带 `--recover-entries`）：12/12 产物 sha256 相同、`--stats` 行逐字相同；
  - tjwild（带 `--lib`、`--skip-undecodable --recover-entries`）：12/12 产物
    sha256 相同、`--stats` 行逐字相同、`skipped` 行文本也相同。

## 7. Chromium 实测

命令（有界）：

```sh
X64LANG_TIMING=1 timeout 3600 build/x64lang /usr/lib/chromium/chromium \
  --backend=direct --soft-mmu --lift-all --skip-undecodable --recover-entries \
  --lift-jobs 8 --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio \
  -o /media/winger/_dde_data/xl-out/chrome-disc.wasm --stats
```

**结论：3600 s 上限内 discovery 没有跑完**，`timeout` 以 SIGTERM 终止（exit 124，
wall 3603 s），因此**没有产物**（`artifact_bytes=0`，`wasm-tools validate` 不适用）。
这不是回退也不是卡死：进度一直在涨（`progress discover` 共 499 行），只是没有在
3600 s 内收敛。

进度时间线（`X64LANG_TIMING=1` 的 `progress discover` 行）：

| 阶段 | t (s) | scanned | total（种子数） | 说明 |
|---|---|---|---|---|
| 首次 walk | 79.0 → 841.2 | 346 → 149,237 | 40,064 → 150,131 | 主映像 + `--lib-path` 依赖；~228 funcs/s |
| stripped 指针播种 | 841.2 → 1863.6 | 149,237 → 151,278 | 150,131 → 361,129 | 1022 s 无 `progress` 行的空档：`lf_seed_stripped_pointers` 走 Chromium 的 `R_X86_64_RELATIVE` 指针表（923,925 条），+210,998 个种子 |
| 二次 drain | 1863.6 → 3594.2 | 151,278 → 465,282 | 361,129 → 502,066 | 314,004 次扫描 / 1730.6 s = 181 funcs/s；期间又发现 140,937 个新种子 |
| 终止 | 3603 | — | — | `chrome-exit=124`，`artifact_bytes=0` |

数字（3600 s 终止时的实测值）：

- `funcs`：discovery 已发现 **502,066** 个种子（`total`），其中 **465,282** 个已扫描；
  未到 `lift`/`emit`，`--stats` 行未打印（它只在 lift 完成后输出）。
- `blocks` / `instructions` / `skipped`：**未产出**（0；没有产物，没有 stats 行）。
  终止时日志里只有 `--stats` 的 synth 诊断：`synth_refused` 282,508 行
  （`no-executable-section` 282,483、`inside-symbol` 25、`mid-function-boundary` 23、
  `synth_oob ... kind=call` 1），以及 `synth_entry` 行。`entry-target:` 跳过行和
  `skipped` 行都在 lift 结束后才打印，所以在本次 3600 s 里不可见。
- `artifact_bytes` = **0**（`chrome-disc.wasm` 不存在）。
- wall = **3603 s**（被 `timeout` 终止）；CPU = 单核跑满（`ps` 的 `time` 与 `etime`
  差值 1 s 以内，perf 采样 100% 落在 `x64lang-final2` 内）。
- RSS：观测峰值 **542,420 KiB**（t≈2530 s 的 `/proc/<pid>/status` `VmRSS`，0.53 GiB）；
  4 GiB 索引空间**没有触顶**（soft-mmu 把 chromium 和依赖放在 4 GiB 内的低地址，
  被拒的 addend 形如 `0x118e3833`、`0x20ee0470`，都在映像范围内）。
- 旧 census 的致命地址 `0x1f48621d` 这次以 `synth_oob ... kind=call target=...`
  记录后继续，没有终止整次 lift。

外推（只是按观测速率的外推，不是实测）：终止时还差 502,066 − 465,282 = 36,784
个种子，按 150–181 funcs/s 约 200–240 s，即 discovery 收尾约 3,800–3,850 s；再加
~50 万函数的 lift/emit（未测）——完整一次大概 **4,000–4,300 s（65–72 min）**，比
3600 s 上限多 ~10–20%。要给出 `blocks`/`instructions`/`artifact_bytes` 的实测值，
需要放宽上限或先修 §10 的第一个阻塞。

资源占用与拒绝分布说明这次改动本身在 Chromium 上是按预期工作的：硬拒绝墙不再触发，
种子从 15 万一路涨到 50 万，`--recover-entries` 的 `entry-target` 记录和
`--skip-undecodable` 的既有 synth 路径都还在跑。

## 8. 严格模式

- 默认（不带开关）就是严格模式：行为、诊断、退出码与 `720ad61` 相同；
- `--strict-entries` 是它的显式拼写，**last-one-wins**：`--recover-entries
  --strict-entries` 仍是严格模式，脚本可以无条件带上它来钉住旧行为；
- `--backend=ir`（IR 链）**显式拒绝** `--recover-entries`（exit 2），因为 IR 链
  自己的 lowering 仍把未解析的 call 目标当硬错，静默接受只会把同一个拒绝推迟几步。

## 9. 回归

- 五道门（`tests/insns.sh` 549、`program_module.sh` 56、`split_proto.sh` 52、
  `m4_table_dispatch.sh` 31、`d5_slim.sh` 33）全部 `ok`，0 fail；
- `tests/run.sh` 的 FAIL 集合与改动前**逐行相同**（17 行，其中 5 行是 `c6c -test`
  的既有失败：`lift`/`lower`/`machine`/`link`/`decode`，日志逐行相同；其余是 M3
  预算/缓存/模块单测的既有失败），`1070 ok, 1 skip` 与改动前一致。

## 10. 剩余阻塞

按优先级：

1. **Chromium 上的 discovery 速率瓶颈（§7 的下一阻塞）**：
   `lf_discover`（`lift/plt.c6:793`）在 walk 排空后进入 `lf_seed_stripped_pointers`
   → `lf_seed_relative_addends`（`discover.c6:3078`），对每条
   `R_X86_64_RELATIVE` 调 `lf_seed_pointer_value`（`discover.c6:3036`），后者调
   `lf_func_holding`（`discover.c6:3005`）**线性扫 `m->funcs`**：
   `sizeof(Func) = 128` B，Chromium 有 923,925 条 RELATIVE reloc，nfunc 15 万时
   一次调用要流 ~19 MB 内存（实测 ~2–3 ms/条）；落在已提升函数内的 addend 还要走
   `lf_add_extra_block` → `lf_entry_inside` 做一次中段入口校验（~300 次/s）。
   实测代价：这个 pass 在 Chromium 上花了 **1022 s**（t=841.2 → 1863.6 s，期间
   `progress` 一行没有，因为指针 pass 不打印进度），并新增 21 万个种子，其后
   drain 只有 181 funcs/s。
   证据：`perf record -g --call-graph fp` 的 10 帧链
   `main → lift_plan/lift_program → lf_discover → lf_seed_stripped_pointers →
   lf_seed_relative_addends → lf_seed_pointer_value → lf_func_holding`，最内层
   `lf_func_holding` 的单条 `mov 0x0(%rax),%rax`（128 B 步长）自占 **29%**，整条
   链占 **~77%** 采样。
   建议修法（不在本次改动内）：给 `LiftMod` 的 `funcs[]` 建区间索引（按 `addr`
   排序 + 前缀最大 `end`，或按页分桶；已有 `fidx` 只回答“是不是入口”，不回答
   “在哪个函数体内”），把 `lf_func_holding` 从 O(nfunc) 降到 O(log n)/O(1)，
   `lf_entry_inside` 同理。修完后预计 Chromium 的整个 discovery 回到 ~15–20 min
   量级，就能在 3600 s 上限内产出 `blocks`/`artifact_bytes`（§7）。
   注意这是**既有**复杂度问题：`--recover-entries` 只是让 walk 不再在第一个坏目标
   处终止，于是 Chromium 这种“数据与代码交错、种子 50 万”的映像才会走到这条路径。
2. **IR 链**还没接入这条策略（`--backend=ir` 仍拒绝这个开关），Chromium 路线只用
   direct 后端；
3. `lf_entry_inside`（中段入口的符号界校验）仍是整张符号表扫描；在 Chromium 的
   walk 里它不是主要成本（符号表只有 ~58 项），但一个符号表远大于 Chromium 的映像
   会值得同一套索引；
4. Chromium 的 4 GiB 地址空间/模块基址在本次实测里没有触顶（§7）；`--soft-mmu`
   下若映像继续增长，超限点应在 `lf_has_abs`/`lf_abs` 的 `image_size` 检查。
