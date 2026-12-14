# Direct 后端发射器：栈化与窥孔（emitter peephole）

基线：x64lang `main` `29e8e1d`（工作树 `/tmp/xl-peep`）。
范围：只改 direct 后端发射器 `src/x64/wasm/{module,lower,encode}.c6`、CLI `src/main.c6` 与本文档；不动前端、解码器、IR 链，不改变任何既有 CLI 语义（只新增一个默认开启、可关闭的 peephole 开关）。

默认开启；`--no-peephole` 关闭全部优化；`--peephole` 是默认值的显式写法。

---

## 1. 开关与负控

`main.c6`:

| 位置 | 内容 |
|---|---|
| `src/main.c6:79-82` | `Cli.peephole` 字段及注释 |
| `src/main.c6:247-251` | usage 中 `--no-peephole` / `--peephole` 说明 |
| `src/main.c6:697` | 默认 `c->peephole = 1` |
| `src/main.c6:830-837` | 解析 `--peephole` / `--no-peephole` |
| `src/main.c6:2184` | `soft.peephole = c->peephole ? 1 : 0` |

`src/x64/wasm/module.c6`:

| 位置 | 内容 |
|---|---|
| `src/x64/wasm/module.c6:266-269` | `WSoft.peephole` |
| `src/x64/wasm/module.c6:4586` | `m->peephole = soft.peephole ? 1 : 0` |
| `src/x64/wasm/module.c6:5018` | `l.peephole = soft.peephole ? 1 : 0` |

负控输入：`/tmp/guest-build/busybox-lift-input`（1,469,168 B，sha256 `d8fafc4672e1a57ebbca83fa076db0904276801dbf2f4ca9aff84aec29002d65`），命令
`x64lang <input> --backend=direct --soft-mmu --lift-all [--no-peephole|--peephole] --stats -o <out>`：

| 模式 | 字节 | sha256 |
|---|---:|---|
| `--no-peephole`（等于基线 `29e8e1d`） | 11,255,904 | `67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303` |
| 默认（peephole 开） | 10,237,574 | `0a87d44e93106d87843e6a12a5250358dd45f06d34f48244ca4fbc8413884acd` |
| `--peephole` 显式 | 10,237,574 | `0a87d44e93106d87843e6a12a5250358dd45f06d34f48244ca4fbc8413884acd` |

`--no-peephole` 的 sha256 与 `29e8e1d` 基线逐字节相同（不是近似相同）：包括本地声明数量/形状、每个 spill/reload 的 `i32.const` 地址序列、以及 `w_end_body` 不进入 peephole。

确定性：负控输入在 `--lift-jobs 1/4/8` 下，`--no-peephole` 三次都是 `67237c36…`；peephole 开三次（每个 job 数跑两次，共 6 个产物）都是 `0a87d44e…`。

出货 busybox 负控（`/tmp/gsig/img/busybox --lib /tmp/gsig/img/ld-musl-x86_64.so.1 --backend=direct --soft-mmu --lift-all --host-signals --direct-stack-guard --recover-entries --stats`）：
`--no-peephole` 的 raw 为 133,227,107 B，sha256 `09d9741d8df0208cf6da1de72d190c7d112356da09977c2b6bb0a474e9efe725`，与 `29e8e1d` 基线完全一致。

---

## 2. 实测体积（busybox 客机）

输入：`/tmp/gsig/img/busybox`（808,712 B）+ `/tmp/gsig/img/ld-musl-x86_64.so.1`（662,120 B）。
命令：上面的出货命令生成 raw；再用
`wasm-opt --enable-simd --enable-nontrapping-float-to-int --enable-sign-ext --enable-mutable-globals --enable-bulk-memory --enable-multivalue --enable-reference-types raw.wasm -Oz -o out.wasm`。
压缩：`gzip -9 -n -c`，`xz -9e -T2 -c`。

| 产物 | 优化前（`--no-peephole` / 基线） | 优化后（默认） | 差值 | 比例 |
|---|---:|---:|---:|---:|
| raw wasm | 133,227,107 B | 123,780,602 B | -9,446,505 B | **-7.091%** |
| `wasm-opt -Oz` | 107,700,755 B | 106,534,129 B | -1,166,626 B | **-1.083%** |
| raw + `gzip -9` | 9,636,779 B | 9,499,261 B | -137,518 B | **-1.427%** |
| `-Oz` + `gzip -9` | 10,541,750 B | 10,474,081 B | -67,669 B | **-0.642%** |
| raw + `xz -9e` | 2,790,840 B | 2,761,316 B | -29,524 B | **-1.058%** |
| `-Oz` + `xz -9e` | 4,012,848 B | 3,991,152 B | -21,696 B | **-0.541%** |

产物 sha256：
- raw off `09d9741d…`；raw on `1544eaa29169065f3e775065861e97783796e545c56903760999e3c44a824418`
- `-Oz` off `99865f34…`（基线出货文件）；`-Oz` on `eedf9673a5562ebaabcea72669752ea1cf8a143cfec43d4595d9ce82be88668b`

解读：raw 的体积主要被 `wasm-opt -Oz` 和压缩器吸收，因此 raw 的 -7.09% 在 `-Oz` 后剩 -1.083%，在 `gzip -9`/`xz -9e` 上仍保留约 0.5%–1.4%。这是发射器冗余（常量地址、局部寄存器搬运、掩码）的固有性质：`-Oz` 能消除一部分，但无法免费重建跨函数 spill/reload 的局部基址缓存或改变发射器生成的指令形状。

---

## 3. 已实现的优化项

### 3.1 Spill/reload 常量地址基址缓存（发射器级，最大单项）

位置：
- `src/x64/wasm/lower.c6:493-500`：新增 4 个 i32 local 槽 `WL_STBASE=56`、`WL_XBASE=57`、`WL_XBASE2=58`、`WL_FBASE=59`，`WL_NLOCALS=60`。
- `src/x64/wasm/lower.c6:937-961`：`wl_local_groups(locs,&n,peephole)`；peephole 关闭时仍只发原来的 3 个 run（总 local 数仍是 56）——这是 `--no-peephole` 逐字节复现的关键。peephole 开启时追加第 4 个 run：`count=4, type=i32`（局部索引空间末尾 56..59，不重编号既有 local 0..55）。
- `src/x64/wasm/lower.c6:2998-3018`：`wl_base_init`，在函数入口（`wl_enter` 行 6624、`wl_prologue` 行 6669）一次性把四个常量写入 local：`state_base=0x100`、`state_base+128=0x180`、`xmm_base=0x800`、`xmm_base+128=0x880`。
- `src/x64/wasm/lower.c6:3020-3050`（`wl_spill`）、`3065-3095`（`wl_reload`）：peephole 分支用 `local.get base` + `memarg offset` 访问状态块，替代原来每个访问前重新 `i32.const base+k*8/k*16`；旧路径原样保留在 `else` 后的循环中。
- `src/x64/wasm/module.c6:3495`、`5192`、`5248`：三处 `wl_local_groups` 调用点（含 survey/refused 占位 body）传入对应 flag。

wasm 语义论证：
1. `state_base=0x100`、`xmm_base=0x800` 是整个模块共享的固定 guest 状态地址（既有的跨函数 spill/reload 约定），不是运行时变量；把它存入 local 只是寄存器分配/常量缓存，写一次等于原先生成的立即数常量。
2. 线性内存 load/store 的地址是 `i32`；`local.get base; i32.load/store offset=k` 与 `i32.const (base+k); i32.load/store offset=0` 计算出的有效地址都是 `base+k`，且 `local.get` 的 local 类型是 `i32`，类型完全匹配（这是第一版把 base 槽误声明为 i64 后在验证器发现的，已改为第 4 个 `i32` local run）。
3. GPR 槽偏移 0..120、XMM 低 8 个槽偏移 0..112、高 8 个槽用 `WL_XBASE2` 后偏移仍 0..112、flag 字单独用 `WL_FBASE` 后偏移 0：所有 memarg offset 都保持 1 字节 uleb，避免高槽 128..240 的 offset 变 2 字节反而吃掉收益。
4. 四个 local 在函数入口、任何 spill/reload 与任何 guest 指令之前初始化；lifted body 内没有指令会改写这些 local（它们不在 guest 寄存器/guest 状态编号中，是发射器私有槽）。因此每次访问时值恒等于常量。
5. flag-off 时 `wl_base_init` 不发射、`wl_spill/reload` 走旧路径、`wl_local_groups` 仍发 56 个 local 的 3 个 run，故字节完全不变。

收益（负控逐 opcode 统计）：
- 负控 raw 中 18,654 个 spill/reload stage，每个 stage 有 33 个状态地址（16 GPR + 1 flags + 16 XMM）。基线每地址是 3 B 的 `i32.const`，改后每地址 2 B `local.get`，共省 `18,654 × 33 = 615,582 B`；扣掉每函数 4×(`i32.const`+`local.set`)=20 B 的初始化（1534 个函数 = 30,680 B）和第 4 个 local run 的 2 B/函数声明（3,068 B），净约 **581.8 KB**。
- 这是负控 raw 总减少 1,018,330 B 的主要来源（约 57%）。

### 3.2 `encode.c6` 函数体窥孔：常量折叠、掩码/恒等、局部寄存器搬运

位置：
- `src/x64/wasm/encode.c6:624`：`WModule.peephole` 字段（默认 0，旧单元测试手工构造 `WModule` 时行为不变）。
- `src/x64/wasm/encode.c6:1260-1286`：整个 peephole 设计说明注释；`1288` 起 `PeepInsn`、`pe_uleb`、`pe_sleb`、`pe_insn` 解码器；`1452-1562` 重编码/常量折叠/恒等判断；`1565-1776` `pe_pass` 单轮规则；`1778-1814` `pe_run` 固定点循环；`1816-1823` `w_end_body` 在追加结尾 `end` 后若 `m->peephole` 调用 `pe_run`。
- `src/x64/wasm/module.c6:266-269`、`4586`：把 `WSoft.peephole` 传到 `WModule.peephole`。

实现安全边界：
- `pe_insn` 只解码 direct 发射器实际会发出的指令子集；遇到未知/不支持的 opcode 直接放弃该 body（不改写），因此即使未来发射器新增指令也不会被误解析破坏。
- 每条规则都检查新编码严格更短（`nlen < olen`）才替换；`pe_pass` 只保留更短的整 body 结果；`pe_run` 最多 8 轮固定点（set/get→tee 后再喂给 tee/drop 等规则）。
- 解码/重编码都使用原指令的原始 LEB 常量值（sleb 正确符号扩展 i32/i64），不经过浮点解析，`f32/f64.const` 的 NaN payload/负零保持原字节。

具体规则与 wasm 语义：

| 规则 | 语义论证 | 编码收益 |
|---|---|---|
| `i64.const 0xffffffff; i64.and` → `i32.wrap_i64; i64.extend_i32_u` | 对任意 i64 `x`，`x & 0x00000000ffffffff` 得到低 32 位零扩展；`i64.extend_i32_u(i32.wrap_i64(x))` 正是同一结果 | 7 B → 2 B；负控命中 38,034 次，约 **190 KB** |
| `i64.const -1; i64.and` → 删除两者 | `x & -1 == x`（i64） | 3 B → 0；负控 `i64.const & i64.and` 非 mask 命中约 3 万次（含此项与同类常量） |
| `i32.const -1; i32.and` → 删除两者 | `x & -1 == x`（i32） | 3 B → 0 |
| `i64.const 0; {i64.add,sub,or,xor,shl,shr_s,shr_u,rotl,rotr}` → 删除两者 | 0 是加/减/或/异或/移 0/旋转 0 的单位元（注意二进制操作数顺序：栈上是 `x; 0; op`，结果为 `x op 0`；`sub` 是 `x-0=x`，不含 `0-x`） | 省 2 B/次 |
| `i32.const 0; {对应 i32 运算}` → 删除两者 | 同上（i32） | 省 2 B/次 |
| `i64.const 0; i64.eq` → `i64.eqz`；`i64.const 0; i64.ne` → `i64.eqz; i32.eqz` | `x == 0` 直接是 `eqz(x)`；`x != 0` 是 `!eqz(x)`，结果类型均为 i32 | 省 1–2 B/次 |
| `i32.const 0; i32.eq` → `i32.eqz`；`...ne` → `i32.eqz; i32.eqz` | 同上（i32） | 省 1–2 B/次 |
| `i32/i64.const c; i32/i64.eqz`、`i64.const; i32.wrap_i64`、`i32.const; i64.extend_i32_s/u`、`i32/i64.const; extend8/16/32_s` 折叠 | 这些是一元运算作用在栈顶常量上，可直接按 wasm 位宽语义算出结果；有符号扩展按 8/16/32 位截断后符号扩展，符号/零扩展严格区分 | 折叠后更短才发，每次省数字节 |
| 双常量算术/比较折叠（i32 0x6a..0x78、0x46..0x4f；i64 0x7c..0x8a、0x51..0x5a） | 纯位运算/比较无副作用；移位按低 5/6 位取模；旋转在移 0 时单独处理（避免 UB 式 `>> 32/64`）；比较结果类型固定为 i32（`pe_fold64` 的 `is32` 分支发 i32 const） | 负控 `i64.const+const` 约 6.6k 对，折叠为更短常量 |
| `(i32|i64).extend_i32_s/u; i32.wrap_i64` → 删除两者 | wrap 只取低 32 位，扩展后低 32 位就是原 i32 位模式（signed/unsigned 都一样） | 省 2 B/次 |
| `local.set X; local.get X` → `local.tee X` | 栈顶值 v：set 存 X 并弹栈，get 再把 X 压回，净效果是 X=v 且栈顶仍是 v；tee 做同样的事 | 4 B → 2 B；负控非重叠命中 92,841 次（理论 185.7 KB） |
| `local.get X; local.set X` → 删除两者 | get 压入 X 当前值，set 又立刻存回同一个 X，栈和 X 都不变 | 省 4 B/次；负控 6,469 次，理论 25.9 KB |
| `local.tee X; drop` → `local.set X` | tee 存 X 并保留栈顶，drop 丢掉它；等价于 set 消费栈顶存 X | 3 B → 2 B；负控 10,951 次，省 10.9 KB |
| `local.tee X; local.tee X` → `local.tee X` | 第二次 tee 写入同一个刚写入的值，栈顶副本不变 | 省 2 B/次 |
| `local.set X; local.set X` → `drop; local.set X` | 原序列先存第二个栈顶值 b 到 X，再存第一个值 a，最终 X=a 且两个值出栈；替换后先 drop b，再 set a，结果一致 | 4 B → 3 B |
| `local.get X; drop` → 删除两者 | 纯压栈后丢弃，无副作用 | 省 2 B/次 |
| `local.get X; local.tee X` → `local.get X` | get 压入 v，tee 再存同一个 v 并保留栈顶，X 不变 | 省 2 B/次 |

注：以上负控命中数是优化前模式扫描的相邻匹配计数，实际 `pe_pass` 从左到右贪心并可能与其他规则重叠（例如 `set_get_same` 与 `get_set_same` 重叠），所以各项理论值不能直接相加；总效果以 §2 的实测字节差为准。

### 3.3 `module.c6` 的 flag 透传与 local 声明形状

这是 3.1/3.2 能被开关控制且负控逐字节复现的基础设施：
- `WSoft.peephole` → `WModule.peephole` 控制 `w_end_body` 是否进 `pe_run`。
- `WSoft.peephole` → `WLower.peephole` 控制 local 声明是否多一个 i32 run、入口是否发 base init、spill/reload 是否走基址缓存。
- `wl_local_groups` 在 flag-off 时仍只发 3 个 run（56 locals），保证 `--no-peephole` 的 code section body 尺寸、局部索引编码与基线完全一致（见 §1 的 sha 复现）。
- `blocks.c6:1895` 的单元测试调用补了 `peephole=0` 实参，保持旧测试行为不变。

---

## 4. 正确性验证

### 4.1 五道门

在 `/tmp/xl-peep` 以默认（peephole 开）构建运行：

| 门 | 结果 | ok 行数 |
|---|---|---:|
| `tests/insns.sh` | PASS: insns differential | 549 |
| `tests/program_module.sh` | PASS: program module | 56 |
| `tests/split_proto.sh` | PASS: split prototype | 52 |
| `tests/m4_table_dispatch.sh` | PASS: m4 table dispatch | 31 |
| `tests/d5_slim.sh` | PASS: d5 data slim | 33 |

### 4.2 验证器与 runs

- 负控 peephole-on 产物通过 `new WebAssembly.Module(bytes)`（`VALID`），同时说明没有类型错误。
- 出货 busybox raw-on 被 `wasm-opt -Oz` 成功解析/验证/优化（exit 0），`-Oz` 产物即 `eedf9673…`。
- `tests/insns.sh`（549 checks）在默认 peephole 下通过；包含大量直方图/差分测试与 `direct_host.mjs` 真实执行，逐字节比较 stdout/native 参考。
- `tests/run.sh`（完整套件）在 `/tmp/xl-peep` 运行结果：
  - `1081 ok, 1 skip`；`FAIL` 行 = 保存的基线 `/media/winger/_dde_data/xl-out/base-fails.txt` 的 17 行全部存在，**外加 1 行** `FAIL: LOCK BTS/BTR/BTC：单条 atomicrmw，CF 取自原子旧值: lock bts %rcx,(%rax) must decode`。
  - 该额外失败是**环境/toolchain 漂移**而非本改动：`/media/winger/_dde_data/superc/c6c/build/c6c` 在本轮开始前被重建（mtime 2026-12-15 06:43），用同一 c6c 在**未改动的共享 x64lang 检出** `/media/winger/_dde_data/x64lang` 运行 `c6c -I src -test src/x64/lower.c6`，同样得到 `312 test(s), 12 failure(s)` 且同一行 LOCK BTS 失败；`src/x64/lower`、`src/x64/decode` 与本工作树改动前逐文件相同（`diff -rq` 无输出）。
  - 额外 11 个 ok 行来自当前树 `tests/run.sh` 已包含 `condpad` D2 用例（保存的基线日志比当前树旧，D2 7 个夹具里没有 condpad；当前日志 D2 多 10 个 ok 行，fixture 构建多 1 个 ok 行）。这不是 peephole 引入的测试跳过或失败。
  - 基线 17 个 FAIL 行逐行仍在，且没有新增与 peephole 相关的失败。

### 4.3 真 guest

- `tests/insns.sh` 的差分 gate 通过（含直接生成 wasm 并由 `tests/direct_host.mjs` 执行、与 native 输出逐字节比较）。
- signals/alarm：按 `docs/signals-direct.md` 编译 `tests/signals-direct/alarm.c` 和 `rsp-parity.c`，分别用 `--backend=direct --host-signals`（peephole 开/关都测）生成 wasm，再由 `node tests/direct_host.mjs <wasm> --expect-exit 0` 执行：
  - alarm 输出 `ALARM` + `ok`，exit 0；
  - rsp-parity 输出 `PARITY 0` + `ok`，exit 0。
- ping 相关 fixture：将 c6os 的 `web/x64-alpine` **复制到 `/tmp/c6os-alpine-ping`**（不改动 c6os 仓），把复制树中的 `build/busybox-sh-uya.wasm` 替换为本次 peephole-on 的 `-Oz` 产物 `eedf9673…`，运行
  `node web/x64-alpine/tests/check-ping-container-guest-node.mjs`：
  `PASS: x64-alpine container-guest ping (substituted guest, seq=0,1,2)`，覆盖 `ping -c 3 127.0.0.1`、`ping -c 1 127.0.0.53`、`ping -c 2 1.2.3.4` 及 busybox multi-call exec 路径。

---

## 5. 未做项与收益估计

以下是进一步可削减但本轮**未做**的项目，按估计收益/风险列出：

1. **控制流形状窥孔**（仅函数体内、不跨 block）：
   - `br 0; end` 模式在负控基线约 4,556 次 × 3 B = 13,668 B；
   - `return; end` 在函数顶层尾部约 9,890 次 × 1 B（去掉多余 return）= 9,890 B；
   - `if ... else ... end` 空分支/单一 `block ... end`（约 1,387 个 block × 3 B ≈ 4 KB；`if_empty_then_else` 约 4.5 KB）。
   - 估计 raw 再省 20–35 KB（约 0.2%），但需要跟踪 blocktype/label 深度，容易影响结构化校验，本轮未冒险做。
2. **函数内常量池/公共子表达式**：负控 raw 中 `i64.const` 仍占约 1.36 MB；同一函数内重复出现的 2–5 B 超过 `local.get`(2 B) 的常量可以提升为由一个 local 初始化。收益取决于重复频率和额外 local 声明/初始化开销，估计 raw 50–150 KB（压缩后仅数 KB 级，因 `-Oz` 和 gzip/xz 对重复立即数本来有较好压缩）；需要逐函数数据流/局部槽分配，收益/复杂度不划算。
3. **跨基本块寄存器缓存/死 store 消除**：发射器当前按指令边界 spill/reload；若做函数级活跃性分析可去掉更多 state store/load，理论 raw 收益可能达数百 KB，但会触及 direct 后端的控制流/异常边界（软 MMU、trap、间接分支）正确性，风险远高于本轮收益；且 `wasm-opt -Oz` 会重排/删除一部分，保留到压缩后的比例更低。
4. **结构化 `block`/`if` 标记压缩与短编码**：与项 1 重叠，需 `pe_insn` 支持块结构栈；收益同为几十 KB raw 量级。
5. **运行时速度优化**：本轮 3.1 把 33 个常量改为 4 个 base local 后，发射耗时从负控约 1.3 s 增至约 5.5 s、出货 busybox lift 约 13 s 增至约 71 s（peephole 逐 body 固定点解码/重编码，且 C6 的 Vec 逐字节 append 有调用开销）。本轮优先验证正确性与体积，未做 peephole 的流式缓冲/单轮快速路径优化；若需要可把 `g_peep` 追加改成预留容量的直接写入以降低开销。

---

## 6. 改动文件清单

- `src/main.c6`
- `src/x64/wasm/module.c6`
- `src/x64/wasm/lower.c6`
- `src/x64/wasm/encode.c6`
- `src/x64/wasm/blocks.c6`（单元测试调用实参适配）
- `docs/emitter-peephole.md`（本文档）
