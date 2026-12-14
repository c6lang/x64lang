# 语义

本文定义 M1/M2 前端**接受什么**、每条指令**翻译成什么**、以及**哪些东西
是硬错误**。清单之外的一切都报错，不会“尽力而为”。运行时行为
（系统调用、trap、客户机窗口、dlopen）以 `wasm/x64_runtime.c` 与
`src/x64/lift.c6` / `src/x64/link.c6` 为准；M2 的程序模型见 §12，冻结设计见
`docs/m2-design.md`。

## 1. 输入

- ELF64、小端（`EI_CLASS=2`、`EI_DATA=1`）、`EI_VERSION=1`；
- `e_type` 为 `ET_EXEC`，或 `ET_DYN`（M2 起动态段与重定位在提升期解析，见
  §12；`ET_DYN` 模块按槽位分配基址）；
- 必须有程序头（`PT_LOAD`）与节头；`e_phentsize=56`、`e_shentsize=64`；
- 必须有 `.symtab` 或 `.dynsym`，且链接到合法字符串表；
- 入口必须是可执行节里一个 `STT_FUNC` 且 `st_size != 0` 的符号起点；
- **零长度的 crt 入口（唯一例外）**：`st_size == 0` 的 `STT_FUNC` 只在它的节
  名**恰好**是 `.init` 或 `.fini` 时被接受（glibc 的 crti 就是这样记录 `_init`/
  `_fini` 的，而 `call_fini` 会尾跳 `_fini`）。长度**不是**猜的：从 `st_value`
  起在该节内逐条解码，直到第一条 `ret`/`ret imm`/`hlt`，以那一刻的结尾作为
  函数长度并记入诊断表。找不到终止指令、字节越过节尾或下一个已分配节、或
  在终止指令前遇到无条件的 `jmp`/`jmp *r/m`（此时「线性结尾」已无意义）都是
  硬错误，绝不退化成「提到节尾」；其它任何零长度 `STT_FUNC` 仍然不能作为
  入口（§12.3）；
- M2 起输入是 1 个主程序 + 至多 15 个 DSO（`DT_NEEDED` 递归解析或 `--lib`
  显式给出，合计不超过 `MODULE_MAX=16`）；不读 `LD_LIBRARY_PATH`、不扫目录；
- **提升种子**（M2 起）：主程序入口；每个模块有长度的**导出** `STT_FUNC`；
  `init_array`/`fini_array`/`DT_INIT`/`DT_FINI` 指向的函数；`--lift-all` 时
  再加上 `.symtab` 里所有有长度的 `STT_FUNC`；最后按直接 `call`/`jmp`/
  条件分支扩展可达集。
  零长度的 `.init`/`.fini` 符号在**被入口、init/fini 地址或直接
  `call`/尾跳/条件分支命名**时按上一条的规则定界并加入，不会被 `--lift-all`
  主动扫进来（`--lift-all` 仍只取有长度的符号）。只被函数指针调用的**非导出**
  本地函数不在默认集合里，需要 `--lift-all`，否则运行期以 reason 4 trap
  （§12.3）。唯一例外是 glibc 静态启动的 `call_fini`：它由
  `__cxa_atexit` 注册、只在 `__libc_start_main` 的 LEA 中出现；提升器按该
  符号名播种它，否则正常返回会在 `.fini_array` 前 trap；
- **合成种子的前置门（`lf_synth_entry_gate`）**：可达代码把某个地址**具体化**
  进寄存器（`mov $imm32` / `lea`，`lf_seed_code_ref`），或某个指针形状的数据
  字命名了一个地址（`lf_seed_data_refs`），而在**符号表没有覆盖它的**模块里
  （stripped 映像只有 `.dynsym`），提升器会把该地址**合成**成一个入口。合成是
  这里唯一一处「猜代码」，所以它必须过两道和**分支目标**完全相同的检查：
  1. 字节必须是**可执行的**——拥有它的节要 `SHF_ALLOC|SHF_EXEC`；映像带程序头
     时，映射该字节的 `PT_LOAD` 还必须带 `PF_X`。落在 `PF_W`/`PF_R` 段里的是
     数据（一个长得像地址的值，不是代码），拒绝并记 `no-executable-section` /
     `not-in-exec-segment`；
  2. **没有有长度的 `STT_FUNC` 已经以「非指令边界」的方式拥有这些字节**——
     判定就是 `lf_seed_at` 给分支目标用的同一个 `lf_entry_inside`。从一个已声明
     函数的中段合成入口只会造出控制流：它解出来的字节是另一条指令的操作数。
     拒绝记 `inside-symbol`（符号体没有在指令边界上到达该地址）或
     `symbol-body`（符号体本身定不出来：两个符号同界、体越出其可执行节、或
     体解不出）。

  三种结果：**允许**（没有符号声明这些字节，交给 `lf_synth_bounds` 用 CFI /
  节尾 / 上限定界）；**允许中段边界**（`lf_entry_inside` 的第 2 种答案，和分支
  拿到的是同一个中段入口，计数为 `synth_midboundary`）；**拒绝**（什么也不注册，
  调用方保留自己的诊断）。拒绝**不是** skip 行、也不是程序里的空洞：拥有那些
  字节的函数会从它自己的入口照常提升。每个被拒绝的地址只判定一次（按地址
  去重），因为拒绝不注册 `Func`，后续 pass 会再次命名同一个常量。

  证据（chromium + libcap.so.2，本前端实测）：chromium 的分配器 shim 在
  chromium+0x3c38ca8 处 `b8 08 e7 f0 6d  mov $0x6df0e708,%eax` 返回一个 32 位
  常量；在程序模型里这个数正好等于 libcap 的基址 0x6df0a000 + 0x4708。而
  libcap+0x4708 在 `.text`（0x34e0..0x796b）里、由 `PT_LOAD` 的 `R E`
  （`PF_R|PF_X`，0x3000..0x7975）映射——**它确实在可执行段里**，段级检查分不开
  它和真代码。真正决定它身份的是符号表：它在 `cap_prctlw`（0x46c0，87 字节）
  的 +0x48，而 0x4707 是 `e8 64 e9 ff ff  call __errno_location@plt`，0x4708
  是这条位移的第二个字节；从那里解码得到的 `64 e9 ff ff f7 db` 是
  `gs jmp rel32`，目标 0x49e8e70d 在 604,504,065 字节之外、不在任何模块映像里。
  拒绝这个合成入口不丢任何东西：`cap_prctlw` 从 0x46c0 照常提升。
- **合成种子的具名诊断**：默认静默；`--stats` 打开后，每个被拒绝的地址打印一行
  `x64lang: synth_refused abs=… mod=… kind=… seg=… section=… sym=… off=… bytes=…`
  （被允许的中段边界打印 `x64lang: synth_entry abs=…`），并在 stats 行追加
  `synth_refused=N synth_seeds=M synth_midboundary=K`。`kind` 是拒绝原因，
  `seg`/`section`/`sym`/`off`/`bytes` 是判定所依据的映像证据。**没有触发这道门的
  映像**，默认运行的 stderr 与加门之前逐字节相同（诊断只在 `--stats` 下出现）；
  触发了的映像，差别正是「拒绝一个猜出来的入口」本身，不是诊断文本；
- **分支目标不可提升时的具名分类**：`call`/尾跳/条件分支的目标不是已提升入口时
  仍是**硬错误**（见下），但诊断在原有句子之后加上目标**实际在哪**：
  `outside every module image`（不属于任何模块）、`in <模块>, <节>+0x…, which is
  not an executable section`（在映像里但不在可执行节）、`in <模块>, <可执行
  节>+0x…, inside the sized function <符号>+0x…`（可执行字节，落在已声明函数体
  内）、`in <模块>, <可执行节>+0x…, and no sized function covers it`（可执行
  字节，没有任何入口）。没有一档被降级成运行期 trap：可执行字节里的空档是真
  覆盖缺口，降级等于猜函数体；镜像外/非可执行段的目标则从源头就不会被**合成**
  成入口（上一条）。错误码不变，`… is not a lifted function entry` 这个前缀也
  不变（测试按它匹配）；
- **入口空洞的可恢复模式（`--recover-entries`，仅 `--backend=direct`）**：上一条
  的每一个硬错误都可以改成**记一行、继续 discovery**——这正是大型二进制（15 万
  函数以上、几万条跳进函数中部/数据/映像外的分支）跑完发现所需的策略。记录出来
  的目标是一个正常的 `SkipFunc`（`sub_<addr>`，feature 前缀 `entry-target: `，
  后面是 `call target`/`tail jump target`/`conditional branch target` 与原因：
  `not-an-instruction-boundary`、`ambiguous-symbol-extent`、
  `symbol-extent-leaves-section`、`undecodable-symbol-body`、
  `zero-length-instruction`、`unbounded-zero-sized-entry`、`proven-data-tail`，
  或 `lf_target_class` 的地址分类）；它计入 `skipped=`，并从函数计数里扣
  （`stats.functions` 减去它，见 `nent_skips`）。**语义不猜**：不 seed、不把数据
  字节解码成函数，也不丢边——`call` 走表分派（未知分支），尾跳/条件分支在
  `wb_tail` 命中这张表时发 `unreachable`，运行期是 dispatcher 的 **reason 4**
  trap（`unknown control-flow target`），与 `--skip-undecodable` 记的每一个空洞
  同形。已支持的中段入口（目标在 `STT_FUNC` 内、且是指令边界）**不受影响**：
  它照旧提升成独立入口。程序自己的入口永不这样跳过。默认（不带开关）逐字节、
  逐诊断与改动前相同，`--strict-entries` 是严格模式的显式拼写（last-one-wins）；
  IR 链（`--backend=ir`）拒绝这个开关。详见
  `docs/discovery-recoverable-entries.md`；
- **合成体解出的「出映像分支」（`synth-no-image` / `body-no-image`）**：一个
  直接 `call`/尾跳/条件分支的目标如果**不属于任何模块映像**，它就不可能是这个
  已加载程序的边——PIE/DSO 的每条真直接边都落在某个映像里（唯一的例外是指向 0
  的未定义弱符号调用，那是另一条规则：降级为 reason-4 trap，本规则不碰它）。
  因此产生它的那段指令流**不是这个模块的代码**；当这段指令流属于一个**合成体**
  （没有任何符号为入口作证，见上两条）时，性质就是 libcap 那一个字节的同一类
  数据误读，只是晚一道墙：`tjvet` 挡在门口，这里挡在身体里。

  于是语义只有一条：**不为它提升函数体**。默认（不开开关）仍是硬错误——就是
  上面那条「分支目标不是已提升入口」，只是诊断里带着 `outside every module
  image` 这个分类；`--skip-undecodable` 把这个**整个函数**记成具名空洞，走的是
  该开关既有的契约（「函数体解不出就记一行、留空、调用它 trap」），而不是新造
  一条放宽规则：
  - skip 行的 feature 前缀是 `synth-no-image: `（合成体，数据误读类）或
    `body-no-image: `（有符号作证的身体，说明它的体界越进了数据）。两个前缀
    是两件事，报告里分开计数，读者能一眼分清；
  - 空洞没有函数体，因此调用它落到 dispatcher 的 **reason 4** trap，和
    `undecodable:`/`unbounded:` 的每一行同形；产物照旧打 `x64lang:
    incomplete: --skip-undecodable left N seeded function(s)…`；
  - 一具身体只记一行，`feature` 里带该体内出映像分支的**总数**和第一条的
    kind/目标（`synth-no-image: 3 branch(es) out of every image, first a call to
    0x…`），所以一次测量能拿到分布而不是只拿到撞墙的那一条；
  - 入口函数永不这样跳过：程序自己的入口是空洞就没有诚实的退化行为，和
    decode 失败那条规则一致。

  计数分开两处：`synth_oob`/`synth_oob_funcs`（合成体，及其被判空的身体数）与
  `body_oob`/`body_oob_funcs`（有符号作证的身体）。`--stats` 打印一行
  `x64lang: stats synth_oob=N synth_oob_funcs=M body_oob=K body_oob_funcs=L`
  （两个都 0 时不打印），并在每条事件上打印一行
  `x64lang: synth_oob insn=… mod=… func=sub_… off=… synth=1 src=data-word|code-ref
  kind=call|tail-jump|cond target=… bytes=…`（`body_oob` 同形，`synth=0`）。
  `src` 是种子来源：`data-word` 指指针形状的立即数/指针槽/`R_X86_64_RELATIVE`
  addend（`lf_try_synth_seed` 的每个调用点都是这一类），`code-ref` 指分支目标或
  构造/析构入口。`--skip-undecodable` 的半途快照也带这两类数
  （`partial:` 行的 `synth-no-image=`/`body-no-image=`）。
- **函数中段入口（hot/cold split）**：直接 `call`/`jmp`/条件分支（`jcc`、
  `jrcxz`，`rel8` 与 `rel32` 两种编码）的目标如果严格落在一个**有长度的**
  `STT_FUNC`（含本地 `.cold` 符号）内部而不是符号起点，只要它正好是该符号
  自身线性解码出来的一条指令的起点，就按该地址**单独**提升为一个入口，长度
  = `st_value + st_size - 目标地址`（符号必须完全落在拥有它的可执行节内），
  代码可以与被包含的符号重复。目标只能被一个不同的 `(st_value, st_size)`
  区间包含：同界的别名算同一个界，两个不同的界是歧义；歧义、越节的符号、
  以及不是指令边界的目标都是带**精确地址与字节**的硬错误。提升器**不**把
  跳转改写成符号入口，也**不**依赖被跳过的 prologue；中段入口照常进入
  dispatcher，被跳过的字节不执行（§12.3）；
- **jcc 的前缀跳过边界（唯一放宽「必须是已有指令起点」的地方）**：如果跨过
  目标的那条指令以一段 legacy 前缀开头（`f0` LOCK、`f2`/`f3`、`66`、`67`、
  `2e`/`36`/`3e`/`26`/`64`/`65` 段前缀；**不含** REX），而目标正好是这段前缀
  之后的第一个字节，那么目标在硬件上就是下一条指令的起点：uya-agent 的
  `74 01`（`je +1`）在 0x8b6602 跳过 `lock incl 0x40b9f5(%rip)` 的 `f0`，两个
  后继都是真实的（落空边是有锁的 RMW，taken 边是无锁的同一个操作）。这条规则
  **只**对 `jcc` 生效，并且要求从目标地址独立线性解码到符号末尾：解码失败、
  出现零长度指令、或任何指令跨出符号界都是带**精确地址与字节**的硬错误。目标
  落在立即数或位移里（它前面不是前缀串）没有这个例外，`call`/尾跳也不走它。
  **这条只覆盖函数入口**；同一个形状出现在**函数内部**（目标落在本函数的一条
  指令中间）时归块模型的 leader 规则管，direct 后端为此另有一条更窄的拆分规则，
  见 §2.29；
- **没有符号定界的 body 同样适用前缀跳过**：上一条的规则由 `lf_entry_inside`
  在**有长度**的 `STT_FUNC` 里执行；一个**合成入口**（stripped 映像里没有任何
  `STT_FUNC` 覆盖的 body，界来自 unwind 信息 / 节尾 / 上限）没有符号可查，于是
  同一个形状由**定界走查本身**接受（`lf_bound_linear` 的
  `lf_prefix_skip_target`）。chromium 在 libc.so.6+0x978cc 正是这一处：
  `74 01`（`je +1`）落在 `f0 48 0f b1 3e`（`lock cmpxchg %rdi,(%rsi)`）的 `f0`
  之后，从 0x978cf 独立解出 `48 0f b1 3e` = 无锁的 `cmpxchg %rdi,(%rsi)`，两条
  解码在 `lock` 形式的末尾汇合。规则与有符号时**完全相同**：只对 `jcc` 生效
  （`call`/尾跳落到前缀串之后仍是硬错误；同一个目标若也被一条 `jmp` 命名则不放
  宽），目标必须是跨越它的那条指令开头那段 legacy 前缀之后的第一个字节，且目标
  的字节必须能**独立解码**——解不出来是带精确地址与字节的硬错误，不是空洞。两
  条指令的字节区间**重叠**而不是被截短或合并：有锁的那条保持 5 字节，前缀跳过
  的入口从目标地址解出自己的 4 字节；两个区间都是**函数**区间（嵌套，不是部分
  重叠），`lf_finish_funcs` 允许嵌套区间、`lf_record_block_case` 只记录 leader，
  所以 wasm 侧不需要新的区间表示，dispatcher 里目标地址就是它自己的函数行。
  tests/fixtures/lockskip_synth.c 是这一条的常驻回归（`tests/insns.sh`），
  tests/fixtures/lockskip.c 是**有符号**的那一半（`tests/run.sh`）；
- **条件分支的两个后继都保留**：`jcc`/`jrcxz` 的 taken 边到另一个已提升
  入口（符号入口或上一条的中段入口）时，它进入一个合成块
  `call void @<目标>(ptr %st)` + `ret void`（与跨函数 tail `jmp` 同一形状），
  fall-through 边仍是本函数下一条指令的块。发射的 IR 始终是
  `br i1 <cond>, label <taken>, label <fall-through>`，提升器**绝不**把它
  折叠成无条件跳转；目标非法时按上一条的规则硬错误；
- **条件分支的 fall-through 也可以离开函数**：`jcc`/`jrcxz` 是函数最后一条
  指令、且 fall-through 地址是另一个已提升入口时，untaken 边同样进入合成块
  `call void @<目标>(ptr %st)` + `ret void`（tail 形状，保留调用者压入的返回
  地址）。glibc 的 checked 字符串包装就是这个形状：
  `__mempcpy_chk_avx512_no_vzeroupper` 整条符号是 `cmp` + `jb __chk_fail`，
  后面紧接着下一个符号的实现。两个中间可执行字节若是对齐用 `nop`（它们不属于
  任何符号），提升器按 nop 不产生效果把它们跳过，落在其后的入口上；其它字节
  仍是硬错误。taken 边与 fall-through 边可以同时离开函数，但每个目标都必须是
  已提升入口；
- 上限：文件 64 MiB、映像跨度 16 MiB、模块 16、程序头 32、节头 256、符号
  8192、单函数 4096 条指令、每模块函数 128 个、全程序 512 个、每模块重定位
  8192 条、全程序导出 16384 个、每模块构造器 128 个；
- 不可达的 `STT_FUNC` 不解码，因此死代码里的未支持字节不阻塞提升；**可达
  范围内**的未支持指令仍然是带地址 + 字节的硬错误。唯一例外是 `--lift-all`
  的 CPU-feature 跳过，以及可达提升里**仅**由地址具体化（`lea`/立即数）或
  IFUNC 解析器产生的候选函数：种子函数如果只因为解码器尚未实现的 CPU 特性编码
  （VEX/EVEX/AVX 前缀 `c4`/`c5`/`62`、SSE 的 `0f ae` 组里尚未实现的
  扩展状态/缓存形式——目前只剩 `clflush`，XSAVE 家族六条已实现见 §2.12.2——
  `0f 38`/`0f 3a` SIMD 映射等）解不出来，就把
  (模块、符号、地址、首个未支持字节) 记进 IR 头的 `; skipped ...` 行
  （按模块、地址排序，stderr 同时打印，`--stats` 追加 `skipped=N`）并把它
  排除出模块：不进 dispatcher、不计数、不解码。其它任何错误（真正的非法
  操作码、截断、前缀、范围、目标）仍是硬错误，入口函数永远不跳过，被跳过的
  函数永远不会被执行——调用它是 dispatcher 的 reason 4 trap，与函数指针指向
  未提升实现的答案相同；

**硬错误**：`ET_REL`（`.o`）、大端、非 ELF、截断、符号表缺失、入口或可达
`call` 目标没有长度（零长度 `.init`/`.fini` 例外见上节）、可达函数互相重叠、
指令越过函数末尾、入口不是有长度函数的起点等。M2 另加：`DT_NEEDED`
找不到、重复 `DT_SONAME`、重定位指向未定义强符号、不支持的 TLS 重定位、畸形的 `DT_RELR` 表、代码重定位
未被提升器消费、`jmp`/`call` 落到不是指令边界的函数中段或
定界有歧义的中段（§12.7）。

## 2. 指令子集与逐条语义

记客户机状态：`gpr[16]`、`rip`、`rflags`、FS/GS 段基址、客户机内存（`%x64.state` = `{ [16 x i64], i64 rip, i64 rflags, i64 fs_base, i64 gs_base }`，段基址见 §2.6）。宽度 `W ∈ {1,2,4,8}`
字节。`load_r(r,W)` 读寄存器（小于 8 字节按架构值读出，零扩展成 i64），
`store_r(r,W,v)` 写回（W=4 清零高 32 位；W=1/2 读改写合并）。

**操作数宽度**由 `op_size(0x66, REX)` 决定，与硬件一致：`REX.W` → 8；否则有
`0x66` → 2；否则 4（64 位模式下默认是 32 位，**不是** 64 位；`push`/`pop` 是
架构例外，默认 64 位，见 §2.3）。8 位形式
（`88`/`8a`、`00`/`02`、`f6`、`c0`、`80`、`a8`、`fe` 等）没有 16 位变体，`0x66`
在它们上面按架构**被消费而不改变宽度**。`66 90` 仍是 `nop`（§2.4），字符串指令
用它选元素宽度（§2.8），近分支的目标恒为 64 位（§2.9）。

### 2.1 传送、地址与扩展

| 指令 | 语义 |
| --- | --- |
| `mov r/m, imm` | `B8+r`（W=2/4/8：`0x66` 取 imm16，`REX.W` 取 imm64，否则 imm32）；`C7 /0` 为 imm16/imm32，`C6 /0` 为 imm8，符号扩展到 W |
| `mov r/m, r`、`mov r, r/m` | 寄存器或经 `@x64_addr` 的内存 load/store（W=1/2/4/8）；W=2 的寄存器写只替换低 16 位（§2.9） |
| 8 位高字节寄存器 | 没有 `REX` 时 8 位寄存器码 4..7 是 `AH/CH/DH/BH`：它们是 `RAX..RBX` 的 bit 8..15，读是抽取、写是把那一个字节合并回去（其余 56 位不动）；有 `REX` 时同一码是 `SPL/BPL/SIL/DIL`。解码器在唯一的分发收尾处判定一次并记进 `Operand.high`，所以每条指令臂都不必重复这条规则。混淆两者的代价是静默的错值——glibc 的 `strtod` 正是用 `mov %bh, m8` 存 long double 的指数 |
| `lea r, m` | **只做地址运算**，不访存、不过 `@x64_addr`（RIP 相对按静态下一条指令地址） |
| `movzx r, r/m8/16` | 零扩展后写入 W（W=2/4/8：`0x66` 时目标是 16 位，`0f b7` 的源恒为 16 位） |
| `movsx r, r/m8/16` | 符号扩展后写入 W（W=2/4/8；`66 0f b6` 是 `movsx r16, r/m8`，`66 0f bf` 是 `movsx r16, r/m16`） |
| `movsxd r64, r/m32` | **一字节 `0x63`**（`movslq`）：`trunc i32` 再 `sext i64`；无 `REX.W` 时为 32 位目标，符号扩展是恒等，仍写 32 位（清零高半）。两字节 `0f 63` 是 **PACKSSWB**（MMX），它是硬错误，不是 `movsxd` |
| `cdqe` (`cltq`) | 把 `eax` 符号扩展到 `rax`（`int`→`long` 必用；仅 `REX.W 98`，写满 64 位） |
| `cwde` | 裸 `98`（无 `0x66`、无 `REX.W`）：`eax = sign_extend(ax)`。目标是 **32 位**，所以写回**清零** `rax` 的高 32 位（与下面 `cbw` 的合并相反，硬件实测 `98` 在 `rax = 0x112233445566ffff` 上得 `0x00000000ffffffff`） |
| `cbw` | `66 98`：`ax = sign_extend(al)`，只写低 16 位，高 48 位保持（`REX.W` 在前时才是 `cdqe`，见 §2.9 的前缀顺序） |
| `xchg r/m, r` | 先读两侧再交换写回（含 `xchg rax, r` 的 `90+rd` 形式） |
| `cmpxchg r/m, r` | `0f b0` 为字节、`0f b1` 为 4 字节（`REX.W` 为 8 字节）：`temp = r/m`，累加器（AL/EAX/RAX）**等于** `temp` 时 `r/m = r`、ZF=1，否则累加器 `= temp`、ZF=0；`CF/PF/SF/OF` 取 `累加器 - temp` 的减法结果（`AF` 不建模，见 §3）。累加器最终总是 `temp`（相等时两者本来就相等）。带 `lock` 的内存形式是一条 LLVM `cmpxchg ... seq_cst seq_cst`，不加 `lock` 的与寄存器形式是 load/select/store |
| `bswap r32/r64` | 按字节反转；不更新 flags |

### 2.2 算术与逻辑

| 指令 | 语义 |
| --- | --- |
| `add/sub/and/or/xor` | 在 `iW` 上运算，结果写回，按 §3 更新 flags |
| `adc a, b` | `a + b + CF`，写回并按 §3 更新 flags。CF 既是输入也是输出，所以在提交 flags **之前**从 `rflags` 读出旧值（§3 的两步加法） |
| `sbb a, b` | `a - b - CF`，写回并按 §3 更新 flags。借位链同样先读旧 CF（§3 的两步减法） |
| `add/or/adc/sbb/and/sub/xor/cmp/test al/eax, imm` | 累加器立即数形式：`04/0c/14/1c/24/2c/34/3c/a8` 是 `al, imm8`，`05/0d/15/1d/25/2d/35/3d/a9` 是 `ax/eax/rax, imm16/imm32`。目的操作数只能是累加器（这些操作码没有 r/m 形式）；`0x66` 取 imm16，`REX.W` 仍取 **imm32 并符号扩展**到 64 位（Intel 没有 64 位立即数编码），所以 `48 05 ff ff ff ff` 是 `add rax, -1`。`0x66` 与 `REX.W` 都不能把 8 位形式加宽 |
| `cmp a, b` | 计算 `a - b` 并更新 flags，不写回 |
| `test a, b` | 计算 `a & b` 并更新 flags，不写回。编码：`84/85` 为 `r/m, r`（寄存器形式的标准编码），`a8/a9` 为 `al/eax, imm`，`f6/f7 /0` 为 `r/m, imm`（imm8；`0x66` 取 imm16，否则 imm32 并符号扩展到操作数宽度，所以 `48 f7 /0 imm32` 的 64 位形式与硬件一致）。`0x66` 只在 `66 f7 /0` 上选 16 位操作数；`66 f6` 仍是字节（没有 16 位字节形式，前缀按硬件忽略）。`f6/f7 /1` 不是有文档的编码，是硬错误（见下面的清单） |
| `inc/dec` | `±1`、更新除 CF 以外的 flags（CF 保持原值；OF 见 §3.1）；`0xFE /0,/1` 为 `r/m8`，`0xFF /0,/1` 为 `r/m16/32/64`（`0x66` 选 16 位） |
| `bsf r, r/m` / `bsr r, r/m` | `0f bc` / `0f bd`。目的操作数只能是寄存器（`ModRM.reg`），源可以是 `r/m`：`0x66` 取 16 位、`REX.W` 取 64 位、否则 32 位。源非零时结果是最低/最高有效置位的 **0 基下标**，`ZF=0`；源为零时 `ZF=1`。Intel 对**零源的目的值**与**其余四个算术 flags** 都只说 undefined：本实现把这两处都定死并记录在此——零源**不改目的寄存器**（连 32 位目的的高 32 位也不清），`SF/CF/OF/PF` **完全不写**（保留上一条指令留下的值）。因此零源时的目的值是**本实现的确定性选择，不是架构承诺**；`tests/fixtures/bitscan.c` 把非零源在 16/32/64 位、寄存器/内存源上与真实 CPU 逐条对比（结果 + `setcc` 取的 ZF），零源则打印目的值以钉住所选行为（本机 CPU 恰好也是「不变」，文档不据此声称架构正确）；另外四个 flags **不参与对比**——本机 CPU 的 `bsf`/`bsr` 会把 `OF`/`SF` 清零，与这里「完全不写」不同，而两者都不是架构契约，所以 fixture 只打印 `ZF`。`f3 0f bc`/`f3 0f bd` **不是** `bsf`/`bsr`：那是下一行的 `tzcnt`/`lzcnt`（零源结果有定义且不同），本实现按各自的助记符解码与降级，绝不混用 |
| `tzcnt r, r/m` / `lzcnt r, r/m` | `f3 0f bc` / `f3 0f bd`。F3 是**强制前缀**（与 SSE 的 `0x66`/F2/F3 同类），所以解码后 `Insn.rep` 被清零；宽度规则与位扫描相同：`0x66` 取 16 位、`REX.W` 取 64 位、否则 32 位，且 `66 f3` 与 `f3 66` 两种前缀顺序都接受。计数在**操作数宽度**上计算：结果是尾部/头部零的个数，源为零时结果就是操作数宽度（16/32/64）。因此与 `bsf`/`bsr` 不同，这里没有未定义的目的值——目的寄存器**总被写**（16 位并入高 48 位、32 位清零高 32 位、64 位整写）。flags：`CF=1` 当且仅当源为零，`ZF=1` 当且仅当结果为零（即被扫描的那一端位为 1），二者是两个不同的谓词；`SF`/`OF` 按架构清零；`AF`/`PF` 架构上是 undefined——`AF` 在整条 lifter 里都不建模（从入口 rflags 继承，§3.1），`PF` 固定提交 0，这是与测试机 CPU 一致的**确定性选择**，不是架构承诺（`tests/fixtures/tzcnt.c` 打印 PF 并以原生运行为参照）。**direct 后端**（`d3-s6e`）见 §2.28：`i64.ctz`/`i64.clz` 按操作数宽度算，`ZF` 要在宽度掩码**之后**判断——16 位形式的写入会把目的高 48 位并进临时槽，未掩码的零测试会让 `tzcnt ax, ax` 配源 1 丢 `ZF`，`tzcnt.c` 的 `tz16.1` 行抓到过这条。`f2 0f bc`/`f2 0f bd` 不是这两条指令，仍是前缀硬错误。**测试**：`src/x64/decode/bsf.c6` 钉住宽度、两种前缀顺序、`rep` 清零、`REX.R` 扩展与 `f2`/截断错误；`src/x64/lower/bsf.c6` 钉住 `cttz`/`ctlz` 的计算宽度（i16/i32/i64）、`is_zero_undef=false`、两个独立零测试与五 flag 提交；`tests/fixtures/tzcnt.c` 在 16/32/64 位、寄存器/内存源、零/非零源上把目的值与 `CF/ZF/SF/OF/PF`、退出码逐条与真实 CPU 对比 |
| `bt/bts/btr/btc r/m, r` / `r/m, imm8` | `0f a3/ab/b3/bb` 与 `0f ba /4../7`。位测试/置位/清位/取反；`0x66` 取 16 位、`REX.W` 取 64 位、否则 32 位。CF = 被选位的**旧值**，`ZF/SF/OF/PF` 一个位都不写；`bt` 不写操作数。内存目的地是**位串**：寄存器偏移是有符号字偏移，imm8 先按操作数宽度取模，细节、页边界行为与 LOCK 规则见 §2.11 |
| `neg` | `0 - x`；CF = `x != 0`，OF = `x == INT_MIN`，其余 flags 按结果；`0x66` 时 `x` 是 16 位（`66 f7 /3`） |
| `not` | 按位取反；Intel 对该形式不定义 flags，实现也不改 flags；`0x66` 时是 16 位取反（`66 f7 /2`） |
| `imul r, r/m` | 有符号乘，结果低 W 位写回；CF=OF=积不能由低 W 位符号扩展回来 |
| `imul r, r/m, imm8/32` | 同上，源乘立即数（目标不是输入） |
| `imul r/m`（单操作数） | 2W 位有符号积进 `rdx:rax` 等寄存器对；CF=OF 表示高半不是低半的符号扩展 |
| `mul r/m`（单操作数） | 同上，但为无符号积；CF=OF 表示高半非零 |
| `div/idiv r/m` | 2W 位被除数 ÷ 操作数，商/余数进对应寄存器对；除零或商溢出是 #DE |
| `cdq` / `cqo` / `cwd` | `cdq` 用 `eax` 的符号写 `edx`（写满 `edx` 的全部 32 位；32 位写**清零** `rdx` 高 32 位）；`cqo`（`REX.W 99`）用 `rax` 的符号写 `rdx`（写满 64 位）；`cwd`（`66 99`）用 `ax` 的符号写 `dx`，只写低 16 位、高 48 位保持。三者都不改 flags |

`div/idiv` 的 8/16/32 位形式用宿主 64 位除法；64 位形式用无 libcall 的
128/64 restoring 除法（`udiv128_loop`）。商溢出在发射除法前显式检查并
`@__x64_trap(addr, 2)`，因此不会把 LLVM 的未定义除法结果漏给客户机。

累加器立即数形式由 `src/x64/decode.c6` 的「9 个操作 × al/eax 两种形式（18 个操作码）× 4 种宽度」表逐条钉住
助记符、长度与符号扩展（操作码掩码必须取 `0xf8`，取 `0xfc` 会让每个 `add`
静默变成 `cmp`），`src/x64/lower.c6` 钉住 `adc`/`sbb` 的「两次运算 + 两个进位
相或」和「先读旧 CF 再提交」的顺序，`tests/fixtures/accimm.c` 则把 18 个操作码
在 8/16/32/64 位、CF 输入 0 和 1 上逐条与 native 执行对比（结果 + `setcc` 取
的五位 flags，种子带高 32 位的位以暴露写宽错误）；`tests/run.sh` 经
`tests/insns.sh` 的 accimm 段把它挂进验收。

group-1 的 `r/m, r` 与 `r, r/m` 两个方向合起来是一张完整的 32 字节图：
`00/08/10/18/20/28/30/38` 是 `r/m8, r8`，`01/09/11/19/21/29/31/39` 是
`r/m16/32/64, r16/32/64`（`0x66` 取 16 位、`REX.W` 取 64 位），`+2`/`+3` 是同一
操作的寄存器目的地方向（`r, r/m`）。解码器按 `op & 0xfc` 选操作、bit 1 选方向、
bit 0 选宽度类（字节形式不受 `0x66`/`REX.W` 影响），`src/x64/lower.c6` 的两个方向
共用**同一段** ALU/flags 代码——包括 `adc`/`sbb` 的「先读旧 CF、两次运算、两个进位
相或」，不存在第二份 flag 实现：单元测试逐字节比较两个方向生成的 IR 相等。
`tests/fixtures/alu_rmr.c` 把 8 个操作 × 4 种宽度 × 寄存器/内存目的地（以及 `adc`/
`sbb` 的 CF 输入 0/1）与真实 CPU 对比结果和 `setcc` 取的五位 flags；`sbb r/m64,
r64`（`4d 19` 这类真实出现的编码）的借位链是其中单独钉住的一条。`cmp`
（`38/39`）与 `test` 一样只更新 flags、不写目的地，`38/39` 的内存目的地因此**不会**
被写。`80/81/83 /2,/3`（`adc`/`sbb r/m, imm`）仍是 `OPERAND` 硬错误，见 §2.4。

### 2.3 条件、移位与栈

| 指令 | 语义 |
| --- | --- |
| `setcc r/m8` | 按 §4 取条件，写 0/1 到字节操作数（flags 只读） |
| `cmovcc r, r/m` | 条件成立取源、否则保留目标；**32 位目标无论是否成立都清零高 32 位** |
| `shl/shr/sar r/m, 1` | 计数 1；按 §3.2 更新 flags |
| `shl/shr/sar r/m, imm8` | 计数取 imm8，再按宽度掩码 |
| `shl/shr/sar r/m, cl` | 计数取 `cl`，再按宽度掩码 |
| `rol/ror r/m, 1/imm8/cl` | 循环移位：`(x<<n)|(x>>((W-n)&(W-1)))`（`ror` 交换两半），结果按 W 掩码；`CF` 取最后移出的位，计数为 1 时 `OF` 见 §3.2 |
| `shld/shrd r/m, r, imm8/cl` | 双精度移位：把目标和源拼成 2W 位窗口移位，结果留在 W 位目标里；计数按宽度掩码，掩码后为 0 时不改 flags 但目标仍写回。`CF`/`OF` 与 §3.2 的移位同规则，内存目的地是整字读-改-写（§2.15） |
| `push r64` | `rsp -= 8`；`store @x64_addr(rsp) = r`（`66 50+r` 是 `push r16`：`rsp -= 2`，写 2 字节） |
| `push imm8/imm16/imm32` | 立即数先符号扩展到操作数宽度，再按 `push` 写入（槽宽 64 位；`0x66` 时槽宽 16 位、`68` 取 imm16） |
| `push r/m16/64` | 64 位模式下默认就是 64 位（裸 `ff /6` 合法，`REX.W` 不改变结果）；`0x66` 且没有 `REX.W` 时是 16 位形式；64 位形式 `rsp -= 8`、8 字节 store，16 位形式 `rsp -= 2`、2 字节 store |
| `pop r64` | `r = load @x64_addr(rsp)`；`rsp += 8`（`66 58+r` 是 `pop r16`：读 2 字节、`rsp += 2`，寄存器只写低 16 位） |
| `pop r/m16/64` | `8f /0`，pop 的 ModRM 形式。64 位模式下槽宽默认 64 位（32 位 `pop r/m` 不可编码），`0x66` 时 16 位，但 **`0x66`+`REX.W` 仍是 64 位**（REX.W 胜过 66H，与 `ff /6` 同规则，硬件实测 `66 48 8f c0` 的 rsp 步进是 8）。`mod=3` 与内存目的地都合法；**内存目的地的有效地址用自增后的 `rsp` 计算**（先读旧 `rsp` 的槽、`rsp += 槽宽`，再算 EA 并写入），所以 `popq 8(%rsp)` 写到 `old_rsp + 16`；`tests/fixtures/poprm.c` 用真实 CPU 对比钉住这个顺序（含 16/64 位与 `0x66`+`REX.W` 三种宽度）。`/1../7` 是带字节的 `MODRM` 硬错误 |
| `pushf` | `9c`：`rsp -= 槽宽`；压出模型 flag 字 **或 bit 1**（硬件把 bit 1 钉死为 1）。槽宽默认 8，`0x66` 下 2；`0x66`+`REX.W` 仍是 8（REX.W 在后胜出），`REX.W` 在 `0x66` 前则被作废、仍是 2——均硬件实测（§2.34） |
| `popf` | `9d`：读槽宽字节、`rsp += 槽宽`，只回写被建模的六位 `0xcc5`（CF\|PF\|ZF\|SF\|DF\|OF）；未建模的位（AF/TF/IF/IOPL/NT/AC/ID）**静默忽略**，不是陷阱。`0x66` 形式回写同样的六位（§2.34） |
| `xadd r/m8, r8` | `0f c0`。`temp = dest`；`dest = dest + src`；`src = temp`：**源寄存器也是目的地**，收到目的地的旧值。先写 `src` 再写 `dest`（硬件顺序，`xadd %rax,%rax` 因此留下 `2*old`）。flags 按 `dest + src` 走 ADD（§3.1） |
| `xadd r/m16/32/64, r16/32/64` | `0f c1`：`0x66` 为 16 位、`REX.W` 为 64 位、否则 32 位；语义同上，宽度决定写回时的高位规则（32 位写零扩展、8/16 位合并） |
| `leave` | `rsp = rbp`；`pop rbp`（Intel LEAVE） |
| `ret` | 从 `[rsp]` 读客户机返回地址，加 8，与入口记录的返回值核对后回到调用点（§5） |
| `ret imm16` | 先从 `[rsp]` 读返回地址并 `rsp += 8`，再额外加 `imm16`，然后按 `ret` 核对返回地址（§5） |

### 2.4 控制流、系统调用与特殊指令

| 指令 | 语义 |
| --- | --- |
| `jmp rel8/32` | `br label %L<target>`（目标 = 下一条指令地址 + 位移） |
| `jcc rel8/32` | 按 §4 取条件，`br i1`，落空到下一地址。目标在本函数内时 `br` 到它的块标签；目标是另一个已提升入口（§1 的符号入口或中段入口）时，taken 边进合成块 `call <目标>` + `ret void`，fall-through 仍是本函数的块：始终是两个后继，绝不折叠成无条件跳转 |
| `jrcxz`/`jecxz rel8` | `e3`。默认地址大小 64 位，测试 `RCX`；`0x67` 选 32 位地址大小，测试 `ECX`（零扩展）。`0x66` 和 REX **不**改变被测试的寄存器（硬件实测，见下）。不读写任何 flag；目标同样是「下一条指令地址 + 符号扩展的 rel8」。两个后继与 `jcc` 同规则：目标可以在另一个已提升入口里 |
| `xbegin rel16/32` | `c7 f8`。模型没有事务内存，因此是**确定性立即 abort**：`EAX` 写入 `_XABORT_CONFLICT = 4`（合法的非零 RTM abort 状态，bit 2），然后 `br` 到编码的 fallback 目标（下一条指令地址 + 位移）；**不执行事务体**，也不伪装成功。`0x66` 的 `rel16` 被符号扩展成 64 位目标。这是 glibc `__lll_lock_elision` 走非事务路径的语义（§2.10） |
| `xabort imm8` | `c6 f8`。事务外是体系结构定义的 **no-op**（硬件实测：不产生信号、继续执行下一条），模型从不进入事务，因此不发射任何 IR。LOCK 前缀非法的规则仍按通用前缀校验处理 |
| `call rel32` | 直接 `call` 到已提升函数入口（可跨模块） |
| `call *r/m` | 读 `r/m` 的 64 位目标，`call @__x64_call(target, %st)`（§12.4） |
| `jmp *r/m` | 同上，再 `ret void`（尾调） |
| `syscall` | `rax = @__x64_syscall(%st, rax, rdi, rsi, rdx, r10, r8, r9)`（§7） |
| `nop` | 不发射任何指令（`90`、`48 90`） |
| 多字节 `nop` | `0f 1f /0`、`66 0f 1f /0`、`66 90` 都不发射指令 |
| `endbr64` | `f3 0f 1e fa`，不发射任何指令（dispatcher 不依赖 ENDBR） |
| `rdsspd`/`rdsspq` | `f3 [REX.W] 0f 1e /1`：模型没有 CET 影子栈，按体系结构「影子栈关闭」写 0；不碰 flag、不访存（§2.17） |
| `incsspd`/`incsspq` | `f3 [REX.W] 0f ae /5`：模型没有 CET 影子栈，所以是**诚实的 no-op**，不发射任何指令；计数寄存器、flag 都不变、不访存（§2.18） |
| `ud2` | `call @__x64_trap(addr, 3)` + `unreachable` |
| `int3` | 同 `ud2`，仍是 reason 3（不模拟任何信号处理器） |
| `hlt` | `call @__x64_trap(addr, 5)` + `unreachable`（ring 3 的 `#GP`，不是 `#UD`；§8） |
| `rdpkru`/`wrpkru` | `0f 01 ee`/`ef`。§2.10 的 CPUID 不报 PKU/OSPKE，`CR4.PKE` 因此为 0，两条在模型 CPU 上是 `#UD`：`call @__x64_trap(addr, 3)` + `unreachable`。**不建模 PKRU、不读 `ECX` 选择子**（`#UD` 先于 `#GP(0)`），也不伪造权利值（§2.31） |
| `cpuid` | 按 §2.10 的固定虚拟 CPU 模型写 `EAX`/`EBX`/`ECX`/`EDX`，不读宿主 CPU |

### 2.5 `0x67`（地址大小覆盖，32 位有效地址）

`0x67` 只改变**有效地址**的计算方式；操作数宽度、flags 和控制流目标都不变。

- **没有内存操作数的形式**（`67 e8 rel32`、`67 e9 rel32`、`jcc`、`push/pop r`、
  `syscall`、`int3`、`nop`、`endbr64` 等）：前缀被消费后按原语义提升，分支
  目标仍是「下一条指令地址 + 位移」。gcc 就是这样为低地址直接调用发出
  `67 e8 rel32`（uya-agent 的 `_start`）。
- **`jrcxz`/`jecxz`**（`e3 rel8`）是 `0x67` 真正改变操作数的形式：默认地址
  大小是 64 位，测试整个 `RCX`；`67 e3` 测试 `ECX`（读 32 位并零扩展，
  所以 `RCX = 0x1_0000_0000` 时 `jrcxz` 不跳、`jecxz` 跳）。`0x66` 对
  被测试寄存器没有影响（`66 e3` 仍测 `RCX`，硬件实测），REX 也不改变它。
  这两种形式的目标都是 64 位客址，不因地址大小而截断。
- **带 ModRM/SIB 内存操作数的形式**：基址/索引读 32 位寄存器并零扩展
  （`REX.B`/`REX.X` 仍然生效，所以 `r8d`..`r15d` 可用），`disp` 按原规则符号
  扩展；三者之和按 `2^32` 取模，结果零扩展成 64 位后交给 `@x64_addr` /
  `@x64_store_addr`。例如 `eax = 0x0ffffff8` 时 `0x67 8b 40 10` 访问 0，而不是
  `0x100000008`。
- `lea` 用同一套 32 位地址运算；即使 `REX.W`，目标写的也是零扩展后的 32 位值。
- `mod=0` 且 `rm=101` 仍然是指令相对寻址，但相对的是 **EIP**：下一条指令地址 +
  `disp32`，再按 `2^32` 取模并零扩展（Intel 的 EIP 相对形式）。
- SIB 的 `base=5, mod=0` 是**绝对** `disp32`；在 `0x67` 下该位移零扩展
  （`0xfffffff0` 就是 4 GiB-16，而不是 -16）。
- **字符串指令的隐式寄存器**（`a4..a7`/`aa..af`）：`0x67` 把它们改成
  `ECX`/`ESI`/`EDI`，读 32 位并零扩展，写回也按 32 位清零高半（§2.8）；元素
  宽度不变。`67 f3 a5` 就是「用 ecx 计数的 32 位 rep movs」，与硬件一致。
- **仍然不支持的隐式地址形式**（moffs `a0..a3`、ins/outs `6c..6f`、
  `loop`/`loope`/`loopne` `e0..e2`）：`0x67` 与这些操作码组合时报
  `0x67 on a moffs/ins/loop form is not supported`，并带上客址与已消费字节。
- 重复的 `0x67`（`67 67`）与前缀族里的其它重复一样是幂等的：硬件把它当作
  一个地址大小覆盖，本实现也保持 `addr32 = 1`、宽度不变。`0x67` 后跟 FS/GS
  段前缀（`0x64`/`0x65`）时两者都生效，地址先按上面的 32 位规则算完再叠加
  段基址（§2.6）。CS/SS/DS/ES 段前缀也被消费：`67 2e 8b 00` 就是
  `67 8b 00` 的 32 位有效地址加载，前缀不改变地址，也不记成段覆盖（§2.6）。

### 2.6 `0x64`/`0x65`（FS/GS 段覆盖）

`0x64` 覆盖为 FS、`0x65` 覆盖为 GS。两者的区别只在**基址取自哪里**：段基址
存在 `%x64.state` 里（成员 3 是 FS、4 是 GS），由 `arch_prctl(2)` 设置，初值 0
（§7）。解码结果记在 `Insn.seg` 上：0 = 无，1 = FS，2 = GS，与运行时的
`x64_state_seg_base`/`x64_state_set_seg_base` 的 `which` 编号一致。

- **只影响访存**：带 ModRM/SIB 内存操作数的形式在算完有效地址后加段基址；
  `lea` 不访问内存，所以 `64 48 8d 04 25 ...` 的段前缀**不生效**（GAS 也为此
  发 "segment override on `lea' is ineffectual"）。`64 e8`/`64 e9`/`64 90` 等
  没有内存操作数的形式与 §2.5 一样：前缀被消费，语义不变。
- **与 `0x67` 的组合**：先按 §2.5 把 32 位有效地址取模零扩展，**再**加段基址，
  所以 `67 64 8b 00` 在 FS 基址为 0x1000、`eax = 0xffffffff` 时访问 0x1000
  而不是 0x100000fff。
- **加载/存储两条路径都加**：`mov %fs:0x28,%rax` 与该地址的存储走同一个
  `mem_addr_seg`，所以 canary 的读写落到同一处。
- **字符串指令上只作用于源操作数**：`64 a4`（`movsb` 从 FS:[rsi] 读）与
  `65 a7`（`cmps` 的源）把基址加在 `[rSI]` 上；目的 `ES:[rDI]` 在 64 位模式下
  ES 基址恒为 0，`stos`/`scas` 的覆盖在硬件上被忽略。本实现在
  `stos`/`scas` 上**拒绝**段前缀而不是丢掉它，理由是「不静默丢前缀」优先于
  「照抄硬件的忽略」（§2.8）。
- 重复的同一个段前缀（`64 64`、`65 65`）是幂等的，硬件接受、本实现也接受
  （段基址只加一次）。**FS 与 GS 同时出现时取最后一个**，这也是硬件的行为
  （在真 CPU 上实测：`64 65` 读的是 GS 基址、`65 64` 读的是 FS 基址）；
  前缀可以写多次，但只有最后一个 FS/GS 生效，所以不存在「两个基址相加」或
  「前一个也留着」的形式。`0x64` 与前缀族（REX/`0x66`/`0x67`/`0xf0`/`0xf2`/
  `0xf3`/CS/DS/ES/SS）可任意顺序混用。
- 段基址是**每个 `%x64.state` 一份**的普通状态：提升出来的代码都从传入的
  `%st` 读，没有全局变量，所以两个 state 各有各的 FS/GS。

**CS/SS/DS/ES（`0x26`/`0x2e`/`0x36`/`0x3e`）**：这四条在 64 位模式下是**合法
前缀，但段基址恒为 0**，所以它们被消费、不改变有效地址，也**不记进
`Insn.seg`**——那会凭空造出一个基址，比拒绝更糟。由此得到的规则（都在真 CPU 上
实测过，并由 `tests/fixtures/segpfx.c` 原生/lifted 对跑）：

- **单独出现不改变地址**：`2e 8b 00`/`3e 8b 00`/`26 8b 00`/`36 8b 00` 与
  `8b 00` 是同一份 IR；重复（`2e 2e`）与混用（`2e 3e`）同样幂等。加载和存储
  两条路径一致，`2e 48 89 10` 写的还是 `[rax]`。
- **不取消 FS/GS**：`2e 64`、`64 2e` 都是 FS，`3e 65`、`65 3e` 都是 GS，
  `64 65 2e`、`2e 64 65` 都是 GS。只有 FS/GS 才会加基址（§2.6），CS/DS/ES/SS 的
  字节在它前后都等于没写。
- **REX 规则不变**：`48 2e 8b 00` 里的 REX 被后面的 legacy 前缀作废，因此是
  32 位加载（和 `48 66 ...` 同理），且仍然没有基址。
- **它们是提示，不是语义**：`2e`/`3e` 用在 `jcc` 上是分支预测提示，`3e` 用在
  间接 `call`/`jmp`/`ret` 上是 CET 的 NOTRACK。本模型里两者都只被消费：
  `2e 0f 85 rel32` 的目标仍是「下一条指令 + rel32」，`3e ff /2` 就是普通的间接
  call，`3e c3` 就是普通的 ret。NOTRACK 抑制的是影子栈检查，**本模型没有影子
 栈**，而 M2 的 dispatcher 依旧会拒绝未知的间接目标，所以「忽略」在这里是精确
  等价而不是猜测；真正依赖 CET 强制执行的客人本来就在子集之外。
- **最常见的来源是填充**：gcc/glibc 在函数之间铺的长 NOP 就带 CS 前缀
  （`66 66 2e 0f 1f 84 00 00 00 00 00`，11 字节），这是 0x2e 在普通静态二进制
  里出现的主要形式。
- `stos`/`scas` 上仍是 FS/GS 被拒绝（见上），而 CS/DS/ES/SS 在这两个形式上被
  消费：目的 `ES:[rDI]` 的基址恒为 0，一个没有基址的前缀没有「作者本意」可言，
  所以消费它是精确的。

**硬错误**：`ff /3`/`/5`（far call、far jmp）、`adc`/`sbb` 的 r/m **立即数**
形式（`80/81/83 /2,/3`：本子集只解码它们的累加器立即数形式与 `10/11/18/19` 的
`r/m, r` / `r, r/m` 形式，见 §2.2；`/2`、`/3` 报 `OPERAND` 而不是猜一个）、
没有 16 位编码的 `0x66` 形式（`66 63` = `movsxd r16`、
`66 0f c8..cf` = `bswap r16`，两者都带名字报 `OPERAND`；其余 16 位形式见
§2.9）、`f6/f7 /1`（没有文档的
`test r/m, r` 别名：LLVM MC 直接拒绝它，binutils 把 `/1 + imm32` 当作 `/0` 的
立即数形式；本实现不猜客人要哪一种，报 `MODRM` 硬错误，`0x84/0x85` 才是
`test r/m, r` 的标准编码）、`0x67`
与仍不支持的隐式地址形式（moffs/ins/outs，见 §2.5）、x87/SSE/AVX/MMX
（含 `0f 63` PACKSSWB）、
`loop`、`int`（`cd`）/`lahf`/`sahf`/`pushf`/`popf`、`0f 01` 里除已建模的 `xgetbv` 与 trap 化的 `xend`/`xtest` 之外的成员（`sgdt`/`sidt`/`lgdt`/`lidt`/`smsw`/`lmsw`/`invlpg` 等，见 §2.10）、未知操作码、
两个 REX 前缀、冲突的 `f2`/`f3` rep 前缀、
`lock` 用在非 RMW 形式或寄存器目的地上、
`lock neg/not/adc/sbb`（见 §2.7）、
`f2`/`f3` 用在字符串指令以外的形式上（`f3 90`、`f3 c3`、`f3 0f 1e fa` 除外，
见 §2.8）、`stos`/`scas` 上的段前缀、
`lea` 的 `mod=3` 形式、
越界的 ModRM/SIB/disp/imm。间接目标本身
合法（`ff /2`、`ff /4`）；目标未知是运行期 trap（reason 4），不是提升期错误。

### 2.7 `0xf0`（LOCK）

`0xf0` 收集在前缀扫描里（与 REX/`0x66`/`0x67`/FS/GS 可任意顺序混用），
**解码后**按下表校验，只有通过才置 `Insn.locked = 1`。任何不通过都是带客址与
已消费字节的 `PREFIX` 硬错误，绝不当作空操作丢掉。

- Intel 的 LOCK-able 列表是 ADD/ADC/AND/BTC/BTR/BTS/CMPXCHG/DEC/INC/NEG/NOT/
  OR/SBB/SUB/XADD/XCHG，它们都是**内存**读改写形式：寄存器目的地带 LOCK 在
  硬件上是 `#UD`，本实现同样报 `lock prefix on a non-lockable form`。
- 本子集**能原子下降**的形式：`add`/`sub`/`and`/`or`/`xor`（group-1）、
  `fe`/`ff /0,/1` 的 `inc`/`dec`、内存 `xchg`（`xchg` 即使不加 `0xf0` 也是
  隐式 lock，下降只看目的地是不是内存）、`cmpxchg`、`xadd`，以及
  `bts`/`btr`/`btc` 的内存形式（`atomicrmw or/and/xor`，§2.11）。
- `neg`/`not` 架构上可 LOCK，但 LLVM 没有对应的 `atomicrmw`，把
  load/op/store 直接拼起来会**静默非原子**：本实现报
  `lock prefix on a form this subset cannot lower atomically (neg/not/adc/sbb)`，
  而不是把它们归类成「不可 LOCK」。`adc`/`sbb` 的内存读改写形式（`f0 48 11 ..`）
  架构上同样可 LOCK，但它们的原子语义是 `dest = dest + src + CF`：`atomicrmw`
  没法把 CF 带进去，先把 CF 折进源再做一次原子加也不是一次读改写，所以它们同样
  走这条「架构可 LOCK、本子集不能原子下降」的错误，而不是被当成普通 RMW 静默
  非原子。
- `bt`/`bts`/`btr`/`btc` 中只有 `bts`/`btr`/`btc` 的**内存**形式可 LOCK，
  下降为一条 `atomicrmw or/and/xor`（§2.11）；`bt` 不写内存，硬件对
  `lock bt` 是 `#UD`，本实现报 `lock prefix on a non-lockable form`。
  任意寄存器目的地同样报这条错误。`adc`/`sbb` 的累加器立即数形式（§2.2）
  目的地是**寄存器**，
  带 `lock` 的 `f0 14 ..` 报 `lock prefix on a non-lockable form`（与硬件
  `#UD` 一致）。寄存器目的地的 `xadd`（`f0 0f c1 c8`）同理报
  `lock prefix on a non-lockable form`。
- 下降方式：`add`/`sub`/`and`/`or`/`xor`/`inc`/`dec` 是**一条**
  `atomicrmw <op> ... seq_cst`（不再有普通 store）；内存 `xchg` 是
  `atomicrmw xchg ... seq_cst`；`lock cmpxchg` 是
  `%pair = cmpxchg ptr %p, iW %acc, iW %src seq_cst seq_cst`，再用
  `extractvalue` 取旧值与成功位（`ZF` 就是成功位，`CF/PF/SF/OF` 由旧值参与
  的减法得到）。`fence seq_cst` 由 `mfence`/`lfence`/`sfence` 产生
  （§2.12.2）。
- **`--lift-all` 与 0f ae 组的其它形式**：`lfence`/`mfence`/`sfence` 已实现
  （§2.12.2），XSAVE 家族六条（`xsave`/`xrstor`/`xsaveopt` 与
  `xrstors`/`xsavec`/`xsaves`）也已实现（§2.12.2）；只剩 `clflush` 这类
  缓存形式不在子集里，提升期是带地址与字节的硬错误；只有 `--lift-all` 的
  整程序调查模式会把
  **只**因为这个原因解不出来的种子函数记成 skipped（IR 头的 `; skipped ...`
  行、stderr、`--stats skipped=N`），排除出模块，并在调用它的地方发射
  dispatcher 的 reason 4 trap（§1）。分类只看 ModRM 行与 `/digit`：mod=3 的
  `/5../7` 是 fence 行，解不出来就是硬错误，不会被整组记成 CPU-feature
  skip。uya-agent 的 `__memmove_sse2_unaligned_erms` 首条 `sfence`
  （`0f ae f8`）现在正常提升，不再出现在 skipped 列表里。
- **`--skip-undecodable`（opt-in，默认关闭）**：把 seed 阶段**任何**解不出来的
  函数都变成记录并跳过，而不是让整次提升 abort。这是测量用的开关——Chrome 的
  `.text` 会停在第一条解不出的指令上，于是 `total_funcs`、块数、产物大小这三个
  数一个都读不到（§2.33 记的 `0f 13` 就是这么被发现的）。打开后：
  - 每个跳过的 seed 一行 `skipped <name> at 0x<addr> (module <id> <name>):
    undecodable: <解码器原文> at 0x<where> [<原始字节>]`，IR 头里同时是
    `; skipped ...` 行，`--stats` 追加 `skipped=N`；
  - 产物**明确标记不完整**：stderr 打印
    `x64lang: incomplete: --skip-undecodable left N seeded function(s) out of
    this artifact; it does not implement them, and a call to one traps (reason 4)`。
    direct 后端不产 IR，`lift_plan` 因此把同样的行文本放进 `Plan.skip_rows`
    （`nskip_rows`），由 CLI 打印——两个后端对同一个洞的描述不能有两种说法；
  - **stub 的 GOT 槽指向非函数符号**（`STT_NOTYPE`、无 size：libopenh264 的
    `WelsPrefetchZero_mmx` 就是这样一个汇编符号）属于同一类洞，记一行
    `skipped <符号名> at 0x<stub> (module <id> <name>): plt stub names
    non-function at 0x<stub> []`，然后**把 stub 本身留下不实现**：不合成 seed、
    不猜函数体范围（那是本前端设计上拒绝的事），`call`/`jmp` 到该 stub 就是
    dispatcher 的 reason 4 trap——IR 链发 `FX_SKIP`（值取 stub 地址），direct
    后端在 `Plan.plts` 里拿到 kind 5，`wl_branch_slot` 据此回答「不是已提升的
    函数体」，tail 位置由 `wl_plt_unimpl` 走同一个 trap。不开开关时这一句仍是
    `PLT stub at 0x… names non-function '…'` 硬错误，一字未变；
  - 调查**中途被拒**时（`lift_plan` 失败），带开关的 run 额外打印一行
    `x64lang: partial: --skip-undecodable reached funcs=<total_funcs>
    blocks=<nblocks> skipped=<nskips> (seeds=<nskips-plt>: undecodable=…
    unbounded=… cpu-feature=…; plt-stub=…) before the refusal`，让 Chrome 的规模
    至少有个下限数；`skipped` 是**行数**，而 .plt stub 行不是被跳过的 seed（stub
    从来不是函数，`total_funcs` 里没有它），所以按类别分开计数，seed 类的跳过数
    是 `skipped - plt-stub`。计划完成而产物没写出来（后端发射阶段拒绝）时是
    `x64lang: partial: ... planned funcs=... blocks=... skipped=... but wrote no
    artifact`。开关关闭时这两行都不存在，失败输出与原来逐字节相同。
  - 条目函数（entry）仍然**永不跳过**：入口是洞就没有诚实的回退行为；
  - 默认行为逐字节不变：不开开关时没有任何 skip 行，`--backend=ir` 与
    `--backend=direct` 的产物 sha256 与 main 完全相同（用 `tests/fixtures/movlps`
    这类没有洞的程序验证过）；
  - 与 `--cache-dir` 互斥：缓存键里没有这个开关，命中的条目会把「完整」和
    「不完整」互相顶替，所以直接按名字拒绝。
  `tests/fixtures/holey.c` 是它的 fixture（`rdrand`，`0f c7 /6`，不属于任何
  CPU-feature 类，正是原先会 abort 的形状），`tests/insns.sh` 的
  `skip_undecodable` 腿要求：不开开关必须 abort 且报出解码器的原文、开了必须
  成功并打印行与 incomplete 标记、产出的程序 stdout 与退出码与原生 ELF 一致。
- `lock xadd` 是**一条** `atomicrmw add ... seq_cst`：它返回的旧值同时喂给
  源寄存器的写回（`src = 旧值`，且在目的地的写之前发射）和 ADD flags 的加法，
  因此这条形式的 flags 与源寄存器都描述原子指令真正看到的那一次读改写，而不是
  另一次独立 load 的结果——这是本子集中唯一在并发下也诚实的 RMW。`xadd` 的
  宽度由 `atomicrmw` 的类型决定（i8/i16/i32/i64），与 `Insn.dst.size` 一致。
- **诚实说明（单线程）**：x64lang 现在只有一个 wasm 线程，`lock` 在本进程内
  的可观测语义与不带 `lock` 的读改写在单线程下相同；上面这些 `atomicrmw` /
  `cmpxchg` 的真正跨线程原子性要等 wasm threads 运行时落地才兑现。实现没有把
  `lock` 当成空操作：IR 里看到的就是原子指令，等到多线程运行时不需要改语义。
  wasm32（无 shared memory）后端会把 `atomicrmw`/`cmpxchg` 展开成普通读改写，
  正好等于同一个单线程模型（`tests/m4_atomics.sh` 的四个后端都对比真实执行）。

### 2.8 字符串指令与 REP/REPNE

| 指令 | 宽度 | 语义 |
| --- | --- | --- |
| `a4` `movsb` / `a5` `movs` | 1；2/4/8 | `b = load [rSI]`；`store ES:[rDI] = b`；两端前进 |
| `aa` `stosb` / `ab` `stos` | 1；2/4/8 | `store ES:[rDI] = AL/AX/EAX/RAX`；`rDI` 前进 |
| `ac` `lodsb` / `ad` `lods` | 1；2/4/8 | `AL/AX/EAX/RAX = load [rSI]`（小于 4 字节是读改写合并）；`rSI` 前进 |
| `a6` `cmpsb` / `a7` `cmps` | 1；2/4/8 | `a = load [rSI]`、`b = load ES:[rDI]`，按 §3 计算 `a - b` 的 flags；两端前进 |
| `ae` `scasb` / `af` `scas` | 1；2/4/8 | 与 `cmps` 相同，但左操作数是累加器；`rDI` 前进 |

- **元素宽度**：`a4`/`a6`/`aa`/`ac`/`ae` 恒为 1 字节（`REX.W` 在硬件上被忽略）；
  其余由 `0x66`（2）、`REX.W`（8）、默认（4）决定。64 位模式默认操作数是 32 位，
  **不是** 64 位：`movsq`/`stosq` 必须有 `REX.W`。`0x66` 与 `0xf3`/`0xf2`
  可以任意顺序写（`66 f3 a5` 与 `f3 66 a5` 等价）。
- **隐式寄存器**：`RSI`/`RDI`/`RCX`（`0x67` 时是 `ESI`/`EDI`/`ECX`，读 32 位零
  扩展、写回零扩展，见 §2.5）。累加器是 `AL`/`AX`/`EAX`/`RAX`；`movs` 不读累加器，
  `lods` 不写内存。
- **DF**（`rflags` 位 10）为 0 时索引寄存器 `+W`，为 1 时 `-W`。DF 由 `cld`
  （`fc`，清 0）与 `std`（`fd`，置 1）维护，它们是子集里仅有的两个 DF 写入者；
  入口 `rflags = 0x202` 所以初值 0。每条字符串指令都**重新读** DF，所以循环中途
  改 DF（例如自修改后的 `std`）会立即生效，与硬件一致。`add i64` 的回绕等于硬件
  对 `rSI`/`rDI` 的 64 位加减，`0x67` 下的 32 位写回则在 `2^32` 处回绕。
- **`rep`（`f3`）/`repne`（`f2`）**：`movs`/`stos`/`lods` 用 `RCX` 计数，
  `rep` 与 `repne` 同义；`cmps`/`scas` 上 `f3` 是 `repe`（ZF=1 继续）、`f2` 是
  `repne`（ZF=0 继续）。
  - **先测 `RCX`**：`RCX == 0` 时一次也不访存、不改 flags、`RCX` 保持 0；
  - 每次迭代：访存 → 前进索引 → `RCX--` → 判断是否继续（比较形式把
    `RCX != 0` 与 ZF 条件相与）；
  - 循环结束后各寄存器是最后一次迭代后的架构值（`RCX` 递减过、`rSI`/`rDI`
    前进过），比较形式的 flags 是最后一次比较的结果；
  - 实现是一个在**单条指令内**展开的 LLVM 循环（标签名带该指令的客址），每次
    迭代都从 `%st` 重读计数/索引/DF 并写回，因此循环中的状态始终是架构状态，
    不会被 SSA 副本掩盖。
- **段覆盖**：`movs`/`lods`/`cmps` 的**源**操作数可以带 FS/GS（`64`/`65`），基址
  加在 `[rSI]` 上；目的是 `ES:[rDI]`，64 位模式下 ES 基址恒为 0。`stos`/`scas`
  的 FS/GS 段前缀在硬件上被忽略，本实现**报错**而不是丢掉：`segment override on
  an ES-destination string form is not supported`，带客址与已消费字节。CS/DS/
  ES/SS（`0x26`/`0x2e`/`0x36`/`0x3e`）是另一回事：它们没有基址，任何形式上都只
  被消费（§2.6），所以 `2e aa` 就是普通的 `stosb`。
- **访存路径**：源走 `@x64_addr(addr, W)`，目的走
  `@x64_store_addr(%st, addr, W)`（因此自修改代码检查对字符串写同样生效，§12.5），
  load/store 都是 `volatile` + `align 1`，宽度就是元素宽度：`RCX = 0` 不会多读一个
  元素，`0x67` 的 32 位回绕在交给 `@x64_addr` 之前完成。
- **重叠的 `rep movs`**：Intel 只保证非重叠语义；与硬件一样，实现按地址升序
  （DF=0）逐元素前进，不承诺 `memmove` 行为。`tests/fixtures/insns.c` 的字符串组
  只比较非重叠拷贝，重叠情形不作契约。
- **`f3`/`f2` 在字符串指令以外**：只有六个架构拼写被接受——`f3 90`（`pause`，
  单线程客户机里是 nop）、`f3 c3`（`rep ret`，AMD 的返回 thunk 拼写，等价于
  `ret`）、`f3 0f 1e fa`（`endbr64`，不发射指令，§2.4）、`f3 0f bc`/
  `f3 0f bd`（`tzcnt`/`lzcnt`，F3 是**强制前缀**，§2.2）与 `f3 [REX.W] 0f 1e /1`
  （`rdsspd`/`rdsspq`，F3 是强制前缀，写 0，§2.17）。其余组合（`f2 90`、
  `f2 c3`、`f2 0f bc`、`f3 0f 1e /0`、`f3` 与 `0x66` 的非 `0f bc/bd` 形式等）都是带
  客址与已消费字节的硬错误 `unsupported 0xf2 prefix` / `unsupported 0xf3 prefix`；
  `f0` 与 rep 同现时由 §2.7 的 LOCK 校验拒绝（字符串指令不是可 LOCK 形式）。
  重复的同一个 rep 前缀（`f3 f3`、`f2 f2`）是幂等的，按一次 rep 处理；`f2 f3` /
  `f3 f2` 会把 REPE 改成 REPNE，硬件静默取最后一个，本实现报
  `conflicting 0xf2/0xf3 rep prefixes`。
- **`cld`/`std`**：只改 DF，保留 CF/PF/ZF/SF/OF 原值（是一段
  `rflags & ~DF` / `rflags | DF` 的掩码读改写，不是 §3 的五位合并）。
- **`cmc`**（`f5`）：只反转 CF，保留 PF/ZF/SF/OF 原值（位 0 的异或读改写，
  和 `cld`/`std` 一样不是 §3 的五位合并）。它没有操作数，所以 `REX` 在它上面
  与 `f4`（`hlt`）一样被消费而忽略，不报错。

### 2.9 `0x66`（操作数大小覆盖，16 位操作数）

`0x66` 是**操作数宽度**覆盖：它把 `W` 从默认的 4 变成 2，`REX.W` 仍然优先
（§2 开头）。它与 `0x67`（地址宽度，§2.5）正交，两者可任意顺序同现：`67 66 89
45 fe` 是「32 位有效地址 + 16 位存储」，地址按 §2.5 取模零扩展、操作数仍为 2
字节。

- **前缀顺序**：只有紧挨操作码的那个 `REX` 生效；`REX` 后面再出现 legacy 前缀时，
  整个 `REX` 失效（不是「谁先出现谁赢」）。硬件实测：`66 48 98` 的 `REX` 在最后，
  按 `REX.W` 解释为 `cdqe`；`48 66 98` 的 `0x66` 在 `REX` 之后，`REX` 被忽略，
  是 `cbw`（`rax = 0x1122334455668000` 上得 `0x1122334455660000`，高 48 位保持）；
  `48 66 99` 同理是 `cwd` 而**不是** `cqo`。解码器的前缀扫描因此在前缀不是 `REX`
  时清掉已收集的 `REX`，两种顺序都按硬件解释；`tests/fixtures/cdqo.c` 把
  `66 48 98` 与 `48 66 98`（以及 `66 48 99`/`48 66 99`）都放进来与真实 CPU 逐字节
  对比。注意 `0x66` 在 `REX` **之前**时两者都有效：`66 48 98` 仍是 64 位的 `cdqe`。
- **16 位寄存器是 `RAX..RDI`/`R8..R15` 的低 16 位**：读是 `load i16`（零扩展成
  i64），写是读改写合并 —— `new = (old & ~0xffff) | (val & 0xffff)`。所以
  `mov $0x1111,%ax` 只替换 `rax` 的低半，高 48 位保持原值（与 32 位写清零高半
  不同，见 §2 开头）。`r8w..r15w` 由 `REX.B`/`REX.R` 选择，不需要 `REX.W`。
- **flags 取 16 位结果**：`add/adc/sub/sbb/and/or/xor/cmp/test/inc/dec/neg/not` 的
  `CF/SF/OF` 都由 i16 运算得到（§3），`PF` 仍看结果低字节；`bsf`/`bsr` 的 `ZF`
  同样取自 i16 比较（其余 flags 不写，见 §2.2）。
- **立即数**：`B8+r` 取 imm16、`C7 /0` 取 imm16、`81 /digit` 取 imm16、`68` 取
  imm16、`69` 取 imm16，`83`/`6a` 仍是符号扩展的 imm8。立即数按 16 位符号扩展
  到操作数宽度后再写回（`66 c7 45 fe e5 8f` 的 imm 是 `0xff8fe5` 的 16 位截断），
  与 32 位形式的规则相同。
- **8 位形式忽略 `0x66`**：`88`/`8a`、`00`/`02`、`80`、`84`、`a8`、`c0`、`c6`、
  `f6`、`fe` 没有 16 位变体，前缀被消费而宽度不变（`66 88 c0` 仍是
  `mov %al,%al`），这是硬件的忽略行为，不是丢前缀。
- **没有操作数的形式同样忽略**：`66 90` 是 `nop`，`66 f4` 仍是 `hlt`，`66 fc` 仍是
  `cld`（§2.4、§2.8 的「忽略」规则）。近分支（`e8`/`e9`/`ff /2`/`ff /4`/`c3`）的
  目标在 64 位模式下恒为 64 位，`0x66` 被消费而不改变语义。
- **字符串指令**用它选元素宽度（`66 a5` = `movsw`，§2.8），这是 `0x66` 最早的
  用途，行为不变。
- **BT 家族**：`66 0f a3/ab/b3/bb` 与 `66 0f ba /4../7` 是 16 位形式，
  位串字宽随之为 2 字节；CF = 被选位，`ZF/SF/OF/PF` 不写（§2.11）。
- **仍然拒绝的形式**（都带客址、已消费字节与名字，不猜宽度）：`66 63`
  （`movsxd r16`，架构上不存在 16 位编码）、`66 0f c8..cf`（`bswap r16`，同样
  不存在）。`66 f6 /1` 之类仍按通用规则拒绝（`f6/f7 /1` 本身没有文档编码）。
- **重复前缀**：同一个 legacy 前缀重复出现是幂等的，硬件接受、本实现也接受：
  `66 66 89 c0` 仍是 `mov %ax,%ax`，`66 66 66 90` 仍是 nop，`67 67 8b 00`
  仍是一个 32 位地址的 load，`f0 f0` 仍是一次 LOCK，`f3 f3` / `f2 f2` 仍是
  一次 rep，`64 64` / `65 65` 仍加一次段基址。唯一的例外是冲突的 rep 对
  （`f2 f3` / `f3 f2`，见 §2.8）和冲突的 FS/GS 段前缀（见 §2.6）：它们会改变
  语义，报硬错误而不是静默取最后一个。REX 不是可重复前缀，两个 REX 仍是硬错误。
- **测试**：`tests/fixtures/wide16.c` 在真实执行的 native 与提升程序之间逐字节
  对比（部分写合并、16 位 flags、`rol`/`ror`、`cbw`/`cwd`、`pushw`/`popw`、
  `movzx`/`movsx`、`0x67`+`0x66` 的组合），`tests/run.sh` 的 wide16 段把它挂进
  验收；`src/x64/decode.c6`/`lower.c6` 的单元测试逐条钉住编码、宽度与 IR 形状。
  `tests/fixtures/cdqo.c` 是同一族 `0x98`/`0x99` 的差分证据：六种形式（含
  `66 48`/`48 66` 两种前缀顺序）在 8/16/32 位边界值上执行，记录**完整的**
  `rax`/`rdx` 与前后各一次的 CF/PF/ZF/SF/OF，与真实 CPU 逐字节对比，所以写宽
  （32 位清零 / 16 位合并 / 64 位全写）错了就是一次 diff，而不是一个手写期望。

### 2.10 `cpuid`（固定虚拟 CPU 模型）

`0f a2` 没有操作数：`EAX` 选叶、`ECX` 选子叶，写回 `EAX`/`EBX`/`ECX`/`EDX` 四个
32 位寄存器（各自清零高 32 位，§2 开头的写宽规则）。**提升器就是虚拟 CPU**：
答案来自下面这张固定表，与运行提升程序的主机无关，也与真实 CPU 无关，所以
同一份输入在任何宿主上提升出**字节相同**的 IR。`ECX` 子叶被忽略（所有叶都只
回答子叶 0），未列出的叶返回四个 0。基线是 `SSE2`：`AVX`/`AVX2` 一律
**不声明** —— 提升器没有实现它们，声明了就是谎报能力，库代码会走进提升不了的
路径。`XSAVE`/`OSXSAVE` 是唯一的例外：`xgetbv` 已经建模（本节的 `xgetbv` 条目），
所以叶 1 把这两位置上，按 `cpuid` 分支的静态 glibc 因此确定地走 SSE 路径。

| 叶 | EAX | EBX | ECX | EDX |
| --- | --- | --- | --- | --- |
| 0 | `0x00000001`（最大基本叶） | `0x756e6547` | `0x6c65746e` | `0x49656e69` |
| 1 | `0x000006f0`（family 6 / model 0xf / stepping 0） | 0 | `0x0c000000` | `0x07008005` |
| 7 | 0 | 0 | 0 | 0 |
| `0x80000000` | `0x80000001`（最大扩展叶） | 0 | 0 | 0 |
| `0x80000001` | 0 | 0 | 0 | `0x20000800` |
| 其它 | 0 | 0 | 0 | 0 |

- 叶 0 的 `EBX`/`ECX`/`EDX` 是 `"GenuineIntel"` 的字节序拼写，但**不**代表
  真实厂商：它只是让按厂商分支的库代码走进这条 SSE2 基线路径；
- 叶 1 `EDX = 0x07008005`：`FPU`(0) | `DE`(2) | `CMOV`(15) | `FXSR`(24) |
  `SSE`(25) | `SSE2`(26)；`TSC`(4)、`MSR`(5)、`CX8`(8)、`CLFSH`(19)、`MMX`(23)
  都不置位。`ECX = 0x0c000000`：只有 `XSAVE`(26) 与 `OSXSAVE`(27) 置位；
  `SSE3`/`SSSE3`/`SSE4.1`/`SSE4.2`/`AVX`/`FMA`/`PCLMUL`/`POPCNT` 全 0，`AVX`(28)
  不置位保证 IFUNC 解析器不会去找 YMM 版本。`TSC` 不置位并不表示 `rdtsc` 无法执行：模型解码并
  下降 `rdtsc`（§2.14），但它返回的是 1 GHz 构造的单调纳秒计数器而不是硬件
  TSC，所以模型不对外宣称 `TSC` 特性；按该位分支的代码走"没有 TSC"的路径，
  那也在模型语义内；
- 叶 7（结构化扩展特性）整叶为 0，包括 `AVX2`(EBX bit 5)、`BMI1`/`BMI2`、
  `ERMS` 等；
- 叶 `0x80000001` `EDX = 0x20000800`：`SYSCALL`(11) | `LM`(29)；`NX`(20)、
  `1GB` 页(26)、`RDTSCP`(27) 都不置位；`ECX` 全 0；
- **子叶**：只用 `ECX` 的**当前值**参与选叶，不实现任何 `ECX=1..n` 的扩展回答
  （包括 `AVX` 叶的 `XCR0`）。写回 `ECX` 之后它才变成叶号本身，与硬件一致；
- **前缀**：`0x66` 被消费（`66 0f a2` 仍是 `cpuid`），`f2`/`f3`/LOCK 仍是带
  地址与字节的硬错误（与 §2.4 的 `syscall` 同规则）；
- **`xgetbv`（`0f 01 d0`）是建模的**，`xend`（d5）与 `xtest`（d6）不是：
  busybox/glibc 的扫描里只有这三个 `0f 01` 成员，chromium 的 pkey 路径另外贡献
  `rdpkru`（ee）与 `wrpkru`（ef），见下条与 §2.31。模型置 `XSAVE`/`OSXSAVE`，所以
  `xgetbv` 是合法指令，读 `ECX` 选选择子；`XCR0` 的答案是常量 **`0x3`** ——
  bit 0（x87 状态）| bit 1（SSE 状态），高半 `EDX` 恒 0，bit 2（AVX/YMM 状态）
  不置，与叶 1 不声明 `AVX` 一致。这个值是提升器写进代码的常量，**不读宿主的
  `XCR0`**，所以同一份输入在任何宿主上提升出字节相同的 IR、运行出相同的值。
  `ECX != 0` 的选择子硬件报 `#GP(0)`，模型报 reason 5（与 ring 3 的 `hlt`
  同一个 reason），不返回任何状态。**为什么要建模**：静态 glibc 的 IFUNC
  解析器（`update_active`）在测到 `OSXSAVE` 之后调 `xgetbv` 读状态字，用它
  选择 SSE 还是 AVX 版本的 `memcpy`/`strlen`；不声明 `XSAVE` 它走不到这条路径，
  声明了却不实现 `xgetbv` 就会在启动时撞上未支持指令，而"声明 + 恒定
  `x87|SSE`"让解析器确定地选 SSE —— 正是模型真正实现的那条路径。
  `tests/fixtures/xgetbv.c` 打印宿主义宿主与模型都同意的三个字段
  （`XSAVE|OSXSAVE`、`XCR0 & 3`、高半），并在内部断言 AVX 状态位与 IFUNC 门控
  （AVX 未声明时必选 SSE 路径），所以这条差分不依赖宿主的 CPU 特性；
  `tests/fixtures/xgetbv_bad.c` 钉住 `ECX != 0` 的 reason 5。
- **`xend`/`xtest` 仍是 `#UD`**：模型不置 `RTM`，所以它们对模型 CPU 仍是
  reason 3 的确定性 trap，既不读宿主事务状态也不伪造"不在事务中"的返回值；
  `tests/fixtures/group7.c` 钉住这条 trap 路径。
- **`rdpkru`/`wrpkru` 同样是 `#UD`**：`CPUID.(EAX=7,ECX=0)` 的 `ECX[3]`（OSPKE）
  与 `EDX[3]`（PKU）都不置——本节叶 7 四个寄存器全是 0——所以 `CR4.PKE = 0`，
  两条编码在模型 CPU 上未定义。答案是具名解码（§2.31）+ reason 3 trap，
  **不建模 PKRU、不读 `ECX` 选择子、不伪造权利值**；`tests/fixtures/pku.c` 与
  `tests/fixtures/pku_gate.c` 钉住。
- **不做的事**：`cpuid` 的答案只让 `xgetbv` 这一条指令从"未支持"变成"支持"，
  其它未支持指令不变。`0f 01` 的其余成员（`sgdt`/`sidt`/`lgdt`/`lidt`/`smsw`/
  `lmsw`/`invlpg` 等，以及不是指令的 `0f 01 ea`）仍是带组名的硬错误，不猜操作数编码。
- **`xbegin` 是唯一的例外**：它**解码并执行**（`c7 f8`，§2.4），但按
  「没有事务内存」实现成确定性立即 abort——`EAX = 4`，控制流只去 fallback
  目标，从不进入事务体。这不等于在 `cpuid` 里声明 `RTM`：模型仍然不提供
  任何事务，所以没有任何代码能观察到「在事务中」。`xbegin` 的立即 abort
  与它配套的 `xabort` no-op 让含有这把锁的二进制可以整体提升；
  `tests/fixtures/xbegin.c` 用真实执行钉住 fallback 路径、`EAX=4`、以及
  事务体里的 `xend` 字节从未执行。
- **`xend`/`xtest` 与 `xbegin` 的一致性**：在模型里 `xbegin` 的唯一后继是
  fallback，所以事务体（包括其中的 `xend`）**不可达**——always-abort 的
  `xbegin` 永远不会执行到 `xend`。如果控制流从别处到达 `xend`/`xtest`，
  它们保持 reason 3 的确定性 trap；这是「虚拟 CPU 不声明 RTM」的诚实答案
  （不声明 RTM 的 CPU 上这两条指令就是 `#UD`），而不是伪造事务或伪造
  「不在事务中」的返回值。`tests/insns.sh` 的 `xend`/`xtest` trap 用例和
  `xbegin` 属性用例分别覆盖这两半。
- **direct 后端**（`d3-s6e`）把这一组逐条落地：`xend`/`xtest` 与 `ud2` 同一个
  body（reason 3），`xabort` 是显式 no-op 行，`xbegin` 写 `EAX = 4` 后无条件下转
  fallback，因此它在块模型里是单后继终止指令、事务体是不可达块但仍被提升；
  fallback 目标落在别的函数里时按名字拒绝。见 §2.28。
- **测试**：`tests/fixtures/cpuid.c` 打印六个叶（含一个未知叶），
  `tests/expected/cpuid.out` 是模型的逐字节期望；`tests/run.sh` 的 cpuid 段
  只比较**提升运行**与模型，**不**与 native 比较 —— native 打印的是宿主的叶，
  那正是本模型的对照组。`src/x64/decode.c6`/`lower.c6` 的单元测试钉住编码、
  四个寄存器的写宽与模型里每一位的取值。

### 2.11 `bt`/`bts`/`btr`/`btc`（位测试与内存位串）

`0f a3`/`0f ab`/`0f b3`/`0f bb` 是 `r/m, r`（ModRM.reg 是位偏移寄存器），
`0f ba /4,/5,/6,/7` 是 `r/m, imm8`（/4 `bt`、/5 `bts`、/6 `btr`、/7 `btc`）。
`0x66` 取 16 位，`REX.W` 取 64 位，否则 32 位；寄存器与内存目的地都有。
`bts` 置位、`btr` 清位、`btc` 取反，`bt` 只读。CF 得到被选位的**旧值**，
`ZF/SF/OF/PF` 完全不写（Intel 对这四个位只说 undefined；本实现选择保留，
`tests/fixtures/bitops.c` 用三个不同的 flags 预置与真实 CPU 对比）。

**位偏移规则**（真 CPU 实测，与 SDM 的位串模型一致）：

- **寄存器目的地**：寄存器偏移与 imm8 都先对操作数宽度取模（16/32/64），所以
  `btl %ecx,%eax` 的 `ecx=0x101` 选 bit 1，`btq $100` 选 bit 36。
- **内存目的地 + 寄存器偏移**：偏移是**有符号位串**。包含该位的字在
  `EA + (offset DIV W*8) * W`，位下标是 `offset MOD W*8`：
  `btq %rcx,(%rax)` 在 `rcx=100` 时读 `EA+8` 处的 8 字节字、选 bit 36，
  实际选中字节 12 的 bit 4；`rcx=-1` 的 16 位形式读 `EA-2` 处的字、选 bit 15，
  写落在 `EA-1` 的 bit 7。偏移**不**被操作数宽度掩掉。
- **内存目的地 + imm8**：立即数先对 `W*8` 取模，所以 `btsq $100,(%rax)` 是
  `EA` 处 8 字节字的 bit 36（字节 4 的 bit 4），**不是** `EA+12` 处的字。
- **访存宽度**：读是 `EA`（位串形式则是字地址）处的 W 字节 volatile load，
  所以 `bts64 $0` 在页末最后一个字节上会读整个 8 字节字并可能跨页 fault；
  写只改被选中的那一位（`or/and/xor (1<<bit)`），值上等同于单字节写。未加锁
  时是普通读改写（与硬件的非原子形式一样，在并发下不承诺原子）。

**LOCK**：只有 `bts`/`btr`/`btc` 的内存形式可带 `0xf0`；`bt` 不写内存，硬件
`#UD`，本实现报 `lock prefix on a non-lockable form`。加锁的访存形式下降为
**一条** `atomicrmw or/and/xor`（`btr` 的掩码是 `~(1<<bit)`），CF 取自
`atomicrmw` 返回的旧值，而不是另一次 load；因此位与 CF 都描述同一次原子读改写。
单线程下与 `lock` 的架构可观测结果相同，跨线程原子性等 wasm threads 运行时
（与 §2.7 的其它 `atomicrmw` 同一约定）。寄存器目的地带 LOCK 仍是
`lock prefix on a non-lockable form`。

**测试**：`tests/fixtures/bitops.c` 把 16/32/64 位、寄存器/内存目的地、
寄存器/立即数偏移、跨字偏移、负数偏移与 `lock` 形式在 native 与提升程序之间
逐字节对比（值、CF/ZF/SF/OF/PF 与 32 字节缓冲区）；`src/x64/decode.c6`/
`lower.c6` 的单元测试钉住编码、ModRM 字段、LOCK 校验、位串地址算术、
CF-only 提交与 `atomicrmw` 形状。

### 2.12 x87（`d8`–`df`、`9b`、`0f ae /0,/1`）

**范围**：分两级，都对编码诚实、都不做近似。

- **实现级**：下表与 §2.27 的每条形式都有真实下降（拷贝 80 位编码、清一位、搬
  状态字、分类与比较、按 EFLAGS 条件在两个 80 位编码之间 select）。语义精确到
  "不 round"这一条：本子集没有 x87 浮点算术语义。
- **解码级（"trap if run"）**：整镜像扫描必须能**跨过**的算术/整数转换形式——
  `d8`/`dc` 的 m32fp/m64fp、`da` 的 m32int、`db`/`dd`/`df` 的整数载入/存储、
  `dd` 的 m64、`d9 /0,/2,/3` 的 m32 `fld`/`fst`/`fstp`、`d9 f0..ff` 的超越函数组，
  以及 `d8`/`dc`/`da`/`de` 里仍未实现的那部分 mod=3 寄存器组——会被**解码并
  命名**成各自的 `X87Op`，但下降成一条**确定性 trap**：`reason 3`（模型 CPU 的
  `#UD`，与 `xend`/`xtest` 同一个 reason），地址是这条指令自己的客户机
  地址，trap 上方还有一行 IR 注释点出指令名与编码。解码它们是为了让 `--lift-all`
  不因为 `printf_core` 里存在、而启动路径不执行的 `fild`/`fimul` 丢掉整个函数；
  真执行到它时给精确诊断，而不是静默跳过、近似或截断。
- `da c0..df`/`db c0..df` 的 `fcmovcc` 两种拼写已经从"解码级"升到实现级
  （§2.27）：它是两份 80 位编码之间的 select，不需要舍入模型。

其余编码仍在**提升期**按名字拒绝并带精确地址与字节（`d9 /1`、`d9 e4` 的 `ftst`、
`d9 ef` 的保留常数、`db e0/e1/e4` 的 `fneni`/`fndisi`/`fsetpm`、`db /4,/6` 的
保留编码、`df /4,/6` 的 `fbld`/`fbstp` m80BCD、`dd /4,/6` 的 `frstor`/`fnsave`、
`dd /7` 的 `fnstsw m16`、`dd /5` 的保留编码、以及 `de /0../7` 的 m16int 算术）；
`--lift-all` 的 `x87 FP (unmodelled)` 分类把这些函数跳过并记录。不做 SSE 近似、
不把 80 位截成 64 位。

**状态**（`%x64.state` 追加成员 6–9，前六个成员不动；MXCSR 是成员 10，见
§2.12.1）：

```llvm
%x64.state = type { [16 x i64], i64, i64, i64, i64,
                    [16 x i128], [8 x i128], i64, i64, i64, i64 }
; 0 gpr  1 rip  2 rflags  3 fs_base  4 gs_base  5 xmm[16]
; 6 x87 数据寄存器  7 状态字  8 控制字  9 标记字  10 MXCSR
```

- 数据寄存器存的是**80 位编码本身**：bit 0–63 尾数（整数位在 bit 63）、
  bit 64–78 偏置指数、bit 79 符号，bit 80–127 必须为 0。LLVM 没有 i80，用
  i128 装这 80 位是唯一不丢信息的载体；`fldt`/`fstpt` 就是两条
  volatile load/store，没有转换、没有舍入、没有 denormal 冲刷，于是伪
  denormal、unnormal、带载荷的 NaN 都能原样存活，差分测试可以逐位比较。
- 状态字 bit 11–13 是 TOP。标记字是 16 位、按**物理**寄存器顺序 2 位一组：
  00 valid、01 zero、10 special（NaN、无穷、denormal、unnormal、伪
  denormal）、11 empty。tag 不另行保存分类：每次 push/拷贝时按值重新分类，
  `fxrstor` 载入时也一样。
- 起动状态：控制字 `0x037f`、状态字 0、标记字 `0xffff`——即 `fninit` 留给这
  三个字的结果；`db e3` 的 `fninit` 本身也建模了（§2.27），夹具仍用 `fldenv`
  装一份同样的环境来复位，两条路径互为对照。

**清单**（每条都有单元测试与差分测试）：

| 编码 | 指令 | 语义 |
| --- | --- | --- |
| `d9 c0+i` | `fld %st(i)` | push 一份拷贝，tag 取拷贝的分类（所以 `fld %st(0)` 复制出来的零仍是 zero，不是 valid） |
| `d9 c8+i` | `fxch %st(i)` | 交换载荷与 tag（i=0 是 no-op） |
| `d9 e0` | `fchs` | 翻转 ST(0) 的符号位 |
| `d9 e1` | `fabs` | 只清符号位；NaN 的尾数/指数不动 |
| `d9 e5` | `fxam` | 写 C0–C3（下表），不改异常位，空栈不 fault |
| `d9 e8..ed` | `fld1`/`fldl2t`/`fldl2e`/`fldpi`/`fldlg2`/`fldln2` | 推入精确的 80 位常量编码（§2.27） |
| `d9 ee` | `fldz` | push +0.0 的精确 80 位编码 |
| `db e2` / `db e3` | `fnclex` / `fninit` | 只清异常位 / 写复位 cw+sw+tw（§2.27） |
| `da`/`db c0..df` | `fcmovcc %st(i),%st` | EFLAGS 条件在两个 80 位编码之间 select（§2.27） |
| `d9 /4` | `fldenv m28` | 见下 |
| `d9 /5` | `fldcw m16` | `(v & 0x1f3f) \| 0x0040` |
| `d9 /6` | `fnstenv m28` | 见下 |
| `d9 /7` | `fnstcw m16` | 控制字原样存储 |
| `db /5` | `fldt m80` | 10 字节原样入栈 |
| `db /7` | `fstpt m80` | 10 字节原样出栈，然后 pop |
| `db e8+i` | `fucomi %st(i)` | CF/ZF/PF 与状态字 IE/DE/SF，见下 |
| `df e8+i` | `fucomip %st(i)` | 同上，再 pop 一次 |
| `db f0+i` | `fcomi %st(i)` | 同 `fucomi`，但 qNaN 也置 IE，见下 |
| `df f0+i` | `fcomip %st(i)` | 同上，再 pop 一次 |
| `dd d8+i` | `fstp %st(i)` | i≠0 先拷到 ST(i)（tag 取分类）再 pop |
| `df e0` | `fnstsw %ax` | 状态字进 AX，RAX 高 48 位不动 |
| `0f ae /0` | `fxsave m512` | 见下（要求 16 字节对齐，否则 reason 6） |
| `0f ae /1` | `fxrstor m512` | 见下 |
| `0f ae /4`..`/6`、`0f c7 /3`..`/5` | `xsave`/`xrstor`/`xsaveopt`/`xrstors`/`xsavec`/`xsaves m576` | 见 §2.12.2（64 字节对齐；`EDX:EAX` 门控；头部只并入 XSTATE_BV 低字节） |
| `9b` | `fwait` | no-op（没有待决异常可等）；所以 `9b d9 /7` 就是 `fwait`+`fstcw` |

**解码级形式（"trap if run"）**：下表的形式解码、命名，但下降成
`call void @__x64_trap(i64 <本指令地址>, i64 3)` 加 `unreachable`；trap 上方是
`; x87 <助记符> <操作数类> (<op> <modrm>): decoded, not modelled; traps when executed`。
`aux` 里放 `/digit`（内存形式）或整个 ModRM 字节（寄存器形式），注释就是用它拼出来的。
两条性质是契约的一部分：**不访问客户机内存**（不发 `@x64_addr`/`@x64_store_addr`），
**不改 `%x64.state`**——指令根本没有在这个模型上执行。

| 编码 | 指令 | `X87Op` |
| --- | --- | --- |
| `d8 /0../7` | `fadd`/`fmul`/`fcom`/`fcomp`/`fsub`/`fsubr`/`fdiv`/`fdivr` m32fp | `X87_FPARITH_MEM`（宽度 4） |
| `dc /0../7` | 同上，m64fp | `X87_FPARITH_MEM`（宽度 8） |
| `da /0../7` | `fiadd`/`fimul`/`ficom`/`ficomp`/`fisub`/`fisubr`/`fidiv`/`fidivr` m32int | `X87_FIARITH_M32` |
| `d9 /0,/2,/3` | `fld`/`fst`/`fstp` m32fp（i128 ↔ IEEE single 需要舍入模型） | `X87_M32_MEM` |
| `db /0../3` | `fild`/`fisttp`/`fist`/`fistp` m32int | `X87_INT_MEM`（宽度 4） |
| `dd /0,/2,/3` | `fld`/`fst`/`fstp` m64 | `X87_M64_MEM` |
| `dd /1` | `fisttp` m64int | `X87_INT_MEM`（宽度 8） |
| `df /0../3` | `fild`/`fisttp`/`fist`/`fistp` m16int | `X87_INT_MEM`（宽度 2） |
| `df /5,/7` | `fild`/`fistp` m64int | `X87_INT_MEM`（宽度 8） |
| `d9 f0..ff` | `f2xm1`/`fyl2x`/…/`fsqrt`/`fcos` 整组超越函数 | `X87_TRANS_REG` |
| `d8`/`dc` mod=3 | `fadd`/`fmul`/… `%st(i),%st` | `X87_ARITH_REG`（aux = ModRM） |
| `de` mod=3 | `faddp`/`fmulp`/`fucompp`/`fcompp`/… | `X87_ARITH_REG`（aux = ModRM） |

`0x66` 前缀在这些形式上一律按非法前缀拒绝（本子集没有 x87 的 16 位"等待"变体）。

**push/pop**：push 写 `(TOP-1)&7`、更新 TOP、tag 取分类；pop 把 TOP 处的 tag
置 11 并把 TOP 加一，**载荷留在槽里**（与硬件一致；空槽的载荷是上次留下的
字节，模型不承诺它有语义）。`fld` 不置任何异常位——sNaN 与 unnormal 也不置。

**控制字掩码**：`fldcw` 与 `fldenv` 都是 `(v & 0x1f3f) | 0x0040`，即 bit 6
恒为 1、bit 7 与 13–15 读回 0（实测 `0x0000→0x0040`、`0xffff→0x1f7f`、
`0x037f→0x037f`）。

**环境**（64 位模式 28 字节）：控制字@0、状态字@4、标记字@8、FOP@6（2 字节）、
FIP@12（8 字节）、FDP@20（8 字节）。

- `fnstenv` 写 cw/sw/tw，FOP 与 FIP/FDP 写 **0**（模型不跟踪"最后一条 x87
  指令"，见"已知差距"），然后把**在线**控制字或上 `0x003f`（屏蔽全部异常）
  ——这是被提升程序自己的 handler 依赖的硬件规则。
- `fldenv` 装 cw（掩码同上）、sw（`(v >> 32) & 0x7f7f`：bit 7 ES 与 bit 15 B
  不装载，实测 `fsw = 0xffff` 读回 `0x7f7f`）、tw（物理顺序 2 位码）。
  注意环境里状态字在**偏移 4**，和 `fxsave` 镜像里的偏移 2 不是一回事。

**`fxam` 的 C0–C3**（实测，12 个类别加上空栈）：

| 类别 | C3 C2 C1 C0（正 / 负） | 状态字 |
| --- | --- | --- |
| 零 | 1 0 0 0 / 1 0 1 0 | `0x4000` / `0x4200` |
| 规格化 | 0 1 0 0 / 0 1 1 0 | `0x0400` / `0x0600` |
| 无穷 | 0 1 0 1 / 0 1 1 1 | `0x0500` / `0x0700` |
| qNaN / sNaN | 0 0 0 1 / 0 0 0 1 | `0x0100`（C1 取符号） |
| denormal / 伪 denormal | 1 1 0 0 / 1 1 1 0 | `0x4400` / `0x4600` |
| unnormal（整数位为 0） | 0 0 0 0 / 0 0 1 0 | `0x0000` / `0x0200` |
| 空栈 | 1 0 0 1（C1 = 0） | `0x4100` |

即 `C3 = zero\|denorm\|empty`、`C2 = normal\|inf\|denorm`、
`C0 = nan\|inf\|empty`、`C1 = 符号 && !empty`。

**`fucomi`/`fucomip`**：结果写进 **CF/ZF/PF**（有序相等 → ZF；ST(0) <
ST(i) → CF；无序 → ZF=CF=PF=1），SF=OF=0，AF 保持（Intel 对 SF/OF/AF 只说
undefined，本实现选择清掉 SF/OF）。比较用的是 80 位编码的"幅值"
`(指数 << 64) | 尾数` 的 i128 无符号比较，符号只在幅值相等时参与，因此
+0 = −0。状态字：sNaN 或空栈 → IE，空栈另外 → SF，denormal 操作数 → DE；
qNaN 不置 IE。空栈不 fault（没有 `#MF`）。sNaN 的判定必须先确认"是 NaN"
（指数全 1 且尾数在整数位以下非零），否则无穷会被误判成 sNaN 而白置 IE——
这是差分测试抓到的第一个模型错误。

**`fcomi`/`fcomip`**：比较结果与 `fucomi`/`fucomip` 完全相同（同一条
CF/ZF/PF 规则、同一条 80 位幅值比较、同一次 `fnstsw` 可观测量）——这两个是
"安静比较"，区别只在状态字：`fcomi` 对 **qNaN** 也置 IE，而 `fucomi` 只在
sNaN 上置 IE。所以模型里 `fcomi` = `fucomi` 多或进一个 qNaN-IE 项，没有第二套
比较逻辑。

**`fxsave`/`fxrstor`**：

- 头部：cw@0、sw@2、缩写标记字@4（按**物理**寄存器一位，1 = 非空）、
  FOP@6、FIP@8、FDP@16、mxcsr@24 = **在线**的 MXCSR（`%x64.state` 成员 10，
  §2.12.1 的 `ldmxcsr`/`stmxcsr`/`fxrstor` 都会改它）、mxcsr_mask@28 =
  `0x0000ffff`；
- `ST(i)` 在 `32+16i`，按**逻辑**顺序（槽 i 就是 ST(i)），载荷后 6 字节写 0；
- `XMM(i)` 在 `160+16i`，来自模型自己的 XMM 状态；
- 416–511 字节**不动**：那段是 XSAVE 扩展状态（头部在 +512，§2.12.2），
  `fxsave` 写 0 就是编造；
- `fxrstor` 装 cw/sw/缩写标记字/mxcsr 与 16 个 XMM，载荷按逻辑顺序放回
  `(新 TOP + i) & 7`，缩写标记字展开成 2 位码：空 → 11，占用 → **该寄存器
  载荷的分类**（实测：零载荷回来是 01、denormal 回来是 10，不是一律 00；
  按槽号而不是物理寄存器号去索引标记字会得到另一个答案）。

**已知差距**（有意，不假装）：

1. `fnstenv`/`fxsave` 的 FIP/FDP/FOP 写 0：模型不跟踪最后一条 x87 指令的
   地址与操作码。
2. `fxsave` 的 XMM 槽来自模型的 XMM 状态（起动为零，只有客户机执行了建模的
   SSE 形式才会变），不是宿主进程里的 XMM。
3. 未屏蔽的 x87 异常**不会 trap**：IE/DE/ZE/OE/UE/PE 记进状态字（`fnstsw`/
   `fnstenv` 可观测），但没有 `#MF`，§8 的 reason 表里也没有它。
4. 416–511 字节保持客户机原样（它们不是 x87 状态）。
5. 没有栈溢出/下溢 fault：满栈 push 仍然写。

**测试**：`tests/fixtures/x87.c` 在 native 与提升程序之间逐字节对比 87 条记录
（状态字/标记字/控制字、80 位恒等、12 个 `fxam` 类别、`fucomi` 的 CF/ZF/PF 与
IE/DE/SF、`fldcw` 掩码、`fnstenv`/`fldenv`、`fwait`、`fxsave` 镜像与 `fxrstor`
复原）。夹具只打印"客户机真能观察到"的东西，并刻意跳过上面第 1、2 条差距涉及
的字段，所以它的 native 输出就是参照；读载荷前也一定先把载荷槽写成确定值
（`fninit` 不清数据寄存器，模型则从零开始，未写过的槽两边必然不同）。
`src/x64/{decode,machine,lower,lift}.c6` 的单元测试钉住编码表、tag/TOP 组合、
每条下降形状与状态类型。

### 2.12.1 `ldmxcsr` / `stmxcsr`（`0f ae /2,/3`）

| 编码 | 指令 | 语义 |
| --- | --- | --- |
| `0f ae /2` | `ldmxcsr m32` | 把客机的 32 位 MXCSR 字装进本 state 的成员 10 |
| `0f ae /3` | `stmxcsr m32` | 把成员 10 的 32 位字原样写回客机内存 |

- **只有一个操作数，而且只能是内存**：两条指令都没有寄存器形式（ModRM.mod
  = 3 是 `#UD`，实测 `0f ae d1`/`0f ae d8` 都是 SIGILL），也不受 REX.W 加宽：
  操作数永远是 32 位（`48 0f ae /3` 仍写 4 字节）。REX.R 是 /digit 的一部分
  （`44 0f ae /3` 仍是 stmxcsr），REX.B/REX.X 像任何内存形式一样扩展基址/
  索引。
- **`0x66` 按前缀硬错误拒绝**：实测 `66 0f ae /2`、`66 0f ae /3` 都是
  SIGILL（这条组里 `0x66` 是别的成员的选择位），所以拒绝就是硬件行为，不是
  近似。
- **地址走 `@x64_addr`/`@x64_store_addr`，宽度 4**：窗口校验、取指/SMC 检查、
  FS/GS 段基址（§2.6）和 `0x67` 的 32 位有效地址（§2.5）与任何 4 字节访存
  完全一致。
- **MXCSR 是每 context 的一枚 32 位字**（`%x64.state` 成员 10），起动值
  `0x1f80`（六个异常全屏蔽、就近舍入、FZ/DAZ 关）。它不能靠
  `zeroinitializer`（0 会把六个异常全打开），由驱动的 `lf_emit_fp_reset`
  显式写入。`ldmxcsr` 原样存、`stmxcsr` 原样还，save→改→restore 是恒等。
- **不假装异常语义**：MXCSR 的粘性异常位与屏蔽位不驱动任何运算，宿主 FP 环境
  也从不被触碰；模型只读它的**舍入控制位 13–14**，唯一的读者是 SSE2 的
  `cvtsd2si`/`cvtss2si`（`0f 2d`）——它们按 RC=00 就近偶数、01 向下、10 向上、
  11 截断舍入，**先舍入再查整数范围**（所以 `2^31-0.4` 在向上舍入下得到整数不定
  值），写出 GPR。截断形式 `cvttsd2si`/`cvttss2si`（`0f 2c`）恒向零舍入，不读
  MXCSR。这正是被调查客户机的用法：`stmxcsr` 保存、调用可能改舍入模式的
  callee、`ldmxcsr` 还原（阻塞点就是 `__unordtf2` 里的 `stmxcsr 0x2c(%rsp)`）。
- **`0f 2c`/`0f 2d` 的前缀就是操作码**：F2 选 double、F3 选 float，`REX.W` 只把
  目的 GPR 加宽到 64 位（源仍是 m64/m32，不随 REX.W 加宽）。没有 F2/F3 的同一
  字节是 MMX 的 `cvttps2pi`/`cvtps2pi`（`0x66` 下是 `cvttpd2pi`/`cvtpd2pi`）；
  本模型没有 MMX 寄存器堆，所以这些拼写按名字拒绝并带字节（等价于硬件对不在
  子集内的编码的 `#UD`），绝不丢前缀去当 SSE 形式解码。
- **已知差距（有意，不假装）**：MXCSR 的高 16 位在架构上是保留位，硬件
  `ldmxcsr` 遇到非零保留位会 `#GP`（实测 bit 16..31 每一位都是 SIGSEGV）。
  模型**原样保留**这个字：既不静默清位、也不编造一个 trap——§8 的 reason 表
  里没有"保留位"这一项，编一个只会把 SIGSEGV 说成别的信号。客户机只写定义位
  （正常编译器就是这样）时与硬件逐位一致；写了保留位的客户机得到的是"字被
  保留"，而不是"假装 fault 过"。
- **`fxsave`/`fxrstor` 保持一致**：`fxsave` 的 mxcsr@24 写**在线**的成员 10
  （不再是常量 `0x1f80`），mxcsr_mask@28 仍是 `0x0000ffff`；`fxrstor` 把
  mxcsr@24 原样装回成员 10，所以 fxsave→fxrstor 对 MXCSR 也是恒等。
  XSAVE 家族的 SSE 半是同一份映像的同一部分（§2.12.2），区别只在门控与对齐。
- **测试**：`src/x64/decode/x87.c6` 钉住 /2 与 /3、m32、SIB/disp8/RIP 相对、
  FS/GS/`0x67`、REX.W/REX.R/REX.B，以及寄存器形式与 `0x66` 的拒绝；
  `src/x64/lower/tests.c6` 钉住"只搬成员 10 的 32 位字、只走
  `@x64_addr`/`@x64_store_addr` 宽度 4、FS 加成员 3 的段基址、`0x67` 截断到
  32 位"；`tests/fixtures/mxcsr.c` 在 native 与提升程序之间逐字节比较 13 条
  记录（复位值、六个定义字段各自往返、block 与 around-call 的 save/restore、
  fxsave 的 mxcsr 字段与 fxrstor 的复原）。`tests/fixtures/cvtround.c` 另行把
  `0f 2c`/`0f 2d` 的 50 条记录（两种目的宽度、寄存器与内存源、四种 RC 模式、
  NaN/±∞/`1e30`/`2^63` 与"舍入后才越界"的边界）在 native 与提升程序之间逐字节
  对比，两条 `stmxcsr`/`ldmxcsr` 记录证明舍入模式来自在线 MXCSR 字而不是写死的
  就近偶数。

### 2.12.2 `lfence` / `mfence` / `sfence`（`0f ae /5,/6,/7`，`mod = 3`）

| 编码 | 指令 | 语义 |
| --- | --- | --- |
| `0f ae /5`（mod=3） | `lfence` | 之后的 load 不得越过之前的 load |
| `0f ae /6`（mod=3） | `mfence` | 之前的访存全部完成后才允许之后的访存 |
| `0f ae /7`（mod=3） | `sfence` | 之前的 store 不得越过之后的 store |

- **整行都是 fence，只有 `/digit` 选指令**：三条编码只差 ModRM.reg。硬件
  忽略 ModRM.r/m 和 REX.B/W/R/X（实测 `0f ae e9`、`0f ae f1`、`0f ae f9`
  与 `41 0f ae e8/f0/f8` 都正常执行），所以解码器接受整个 mod=3 `/5../7`
  行；`0x66` 是这条组的其它成员选择位，实测 `66 0f ae f0` 是 SIGILL，按
  前缀硬错误拒绝。
- **不碰寄存器/flags/内存**：解码结果没有操作数（`dst`/`src`/`aux` 都是
  `K_NONE`），下降只发射一条 `fence seq_cst`。`seq_cst` 比 `lfence`/
  `sfence` 更强，只会多排序、不会少排序；无 wasm threads 的后端可以把它
  降成空指令。
- **两个后端各发什么（fence 语义的唯一口径就是这一条）**：IR 链发
  `fence seq_cst`（`src/x64/lower/x87.c6` 的 `M_LFENCE/M_MFENCE/M_SFENCE`
  分支），因为优化器会围着它重排，约束必须交给后端；direct 后端发**一条显式
  的 wasm `nop`**（`src/x64/wasm/lower.c6` 的 `wl_fence`），而不是"什么都
  不发"。理由：单线程 guest 里 fence 不改变任何可观察的值（wasm32 的内存模型
  已经排好单线程的每一次访存），但这条指令必须被解码、进块模型、并在 body 里
  留下一个显式的排序点——将来接 wasm threads / shared memory 时，靠走查 body
  找齐 fence 站点是唯一可行的做法，被静默丢掉的指令会让那次走查出错。所以它
  也不复用 `WD_NOP`：`0x90` 与 `0f 1f /0` 是真的什么都不发，fence 是"本后端
  已经满足的约束"，不是"本后端缺的指令"。块模型这边 fence 是普通直落指令
  （不是块出口，`wb_edges` 走 default 分支给一条直落边），所以它既不会标出
  leader、也不会改后继，reason-4/dispatcher 的账与没有 fence 的同形函数完全
  相同。
- **同组其它形式**：`/0`/`/1` 的访存形式是 fxsave/fxrstor（§2.12.3），
  `/2`/`/3` 的访存形式是 ldmxcsr/stmxcsr（§2.12.1），`/4`/`/5`/`/6` 的访存
  形式是 xsave/xrstor/xsaveopt（下）；`/7` 的访存形式（clflush）和
  `/0../4` 的 mod=3 形式**各自按名字**拒绝（`clflush (0f ae /7) is not in
  this subset`，mod=3 报 `#UD`），不会被当成 fence 或 CPU-feature skip。
- **XSAVE 家族（`0f ae /4,/5,/6` 与 `0f c7 /3,/4,/5`）**：`xsave`/
  `xrstor`/`xsaveopt`、`xrstors`/`xsavec`/`xsaves`，六条在模型里**同语义
  下降**。布局是在宿主上逐字节探得的硬件布局（不是设计文档初版的
  “头部在前”——那在硬件上是错的）：512 字节的旧 FXSAVE 映像在偏移 0，
  与 `fxsave` 逐字段相同；64 字节 XSTATE 头部在 **+512**，其中只有
  XSTATE_BV 的低字节被写——保存时把入选分量位**或并入已有字节**（探得：
  `0xff` 预填的头部除低字节外逐字节不变，`0x00` 预填的恰好得到该选择），
  XCOMP_BV 与保留尾巴（520..575）永不写；576 之后一字节不动。区域必须
  **64 字节对齐**（探得 `+16/+8/+63` fault、`+64` 可用；`#GP(0)` → 同
  一条 reason 6）。`EDX:EAX` 是分量掩码，有效选择为 `mask & 3`（模型
  XCR0 = ×87|SSE = 3，本无更高分量；探得 `EAX=0xffffffff` 保存两者、
  `EDX=0xffffffff, EAX=2` 只保存 SSE）——**逐分量门控**：保存时被掩掉的
  分量一个字节都不写（`EAX=2` 时 ×87 词与其载荷保留预填字节），恢复时
  先读 BV 再与掩码 **AND**（BV=3、EAX=0x10 时什么都不恢复，探得），
  被掩掉的分量**连读都不读**。恢复端读到 XCR0 之外的 BV 位或 XCOMP/保留
  位在硬件上是 `#GP`（探得），模型按 `BV & mask & 3` 处理并忽略其余——
  这是有意写明的偏差：编一个 reason 5 的 `#GP` 只会在区域合法的客户机
  （如 glibc 的解析器，它先清零头部槽位再保存）身上误报，而模型 CPUID
  自己就不声明扩展分量，被恢复的选中位也至多两个。六条同语义的理由：
  `xsavec`/`xsaves`/`xrstors` 在探得宿主上 CPUID 不声明、执行即 `#SIGILL`
  （没有 native 原形可抄），且它们与 `xsave`/`xsaveopt` 的差别（压缩/
  监督）在只有两个分量的模型里不可观察；guest 走 glibc 解析器分支时
  取的也是 `xsave` 路径。校验：576 字节一次窗口校验（direct）/ 逐字段
  访问即校验（IR），与 fxsave 的 512 字节同法。发现端不再把访存形式归
  为 “XSAVE” skip（uya-agent 的两个解析器函数由此从 skip 变成提升）。
  测试：`tests/fixtures/xsavedirect.c`（native 原形；`xsavec` 等三条不
  执行，只由解码测试钉字节）。
- **`--lift-all` 的分类按行收窄**：只有真正未实现的扩展状态/缓存形式才进
  `lf_skip_feature`；fence 行解码失败是硬错误，因此 uya-agent 的
  `__memmove_sse2_unaligned_erms`（首条 `sfence`）不再被跳过。
- **测试**：`src/x64/decode/atomics.c6` 钉住三条编码、r/m/REX 忽略、`0x66`
  与其它成员拒绝；`src/x64/lower/atomics.c6` 钉住三条都只发射一条
  `fence seq_cst`；`tests/fixtures/fences.c` 在已知寄存器/flags、fence 前
  store 与 fence 后 reload 的条件下打印 9 条记录，`tests/run.sh` 比较
  native、提升 native 与 wasm32 的 stdout 与退出码。direct 侧另有两条：
  `src/x64/wasm/module.c6` 把三条编码各建一次模块，要求三个模块逐字节相同、
  每个比同长度的 `0f 1f 00` 体正好多一个字节、且多出来的那个字节是
  `WOP_NOP`（`0x01`）；`tests/fixtures/fencesdirect.c` 是 direct 后端的
  端到端腿（`tests/run.sh` 的 `d6_case`），把三条 fence 与 load/store、
  分支、循环交错，native 与 direct 的 stdout 逐字节比较。

### 2.12.3 direct 后端的 FXSAVE 镜像与 MXCSR（`d3-s6d`）

§2.12 的 `fxsave`/`fxrstor` 与 §2.12.1 的 `ldmxcsr`/`stmxcsr` 两条后端都要
有；本节是它们的**唯一口径**，IR 描述"这个 512 字节映像是什么"，direct 描述
"同一份映像如何从它自己的 x87 栈机与 XMM 寄存器文件里取出来"。

- **双方的映像逐字段同构**：cw@0、sw@2、缩写标记字@4（按**物理**寄存器一位，
  1 = 非空）、byte 5 保留写 0、FOP@6、FIP@8、FDP@16、mxcsr@24 =
  **在线** MXCSR、mxcsr_mask@28 = `0x0000ffff`；`ST(i)` 在 `32+16i`
  （**逻辑**顺序，载荷后 6 字节写 0）；`XMM(i)` 在 `160+16i`；416–511 字节
  **不动**。direct 的 8 个槽位就是它自己的线性内存里的 8 × 16 字节区域
  （`XM_SLOT`，`x64/wasm/lower.c6`），XMM 槽来自每函数的 v128 局部——所以
  镜像只能在 `wl_x87` 里**内联**发射，不能做成一个 helper 函数。
- **整个 512 字节一次窗口校验**：`wl_xlate_tmp` 的宽度参数从 `u8` 放宽到
  `u32`，`fxsave`/`fxrstor` 用 512 而不是 16 × 16——软 MMU 下"跨窗口"和
  "越界"要在第一条字节写入之前就判定，分 16 次探测会出现"写到一半才 fault"。
- **16 字节对齐是硬要求**：两条指令的地址 `& 15 != 0` 直接发 reason 6
  （`misaligned SSE memory operand`），不静默降级成非对齐访问。reason 6 的
  文字说 SSE 是因为这张表比 x87 映像组更早（§8 冻结），地址与理由都是精确的。
  `tests/fixtures/fxsavedirect.c` 的 `-DFXS_ALIGN` 一遍（注：该夹具目前没有
  `build_fixture`/`d6_case` 注册，只经 `tests/ir/all.sh` 的自动语料进入
  roundtrip 检查，端到端对齐腿由 `xsavedirect_align` 补上）：原生
  SIGSEGV（139）、提升程序 132。
- **MXCSR 与 `ldmxcsr`/`stmxcsr` 是同一个字**：direct 的 MXCSR 是一个 wasm
  全局（`WG_MXCSR`，起动 `0x1f80`），`ldmxcsr` 原样存、`stmxcsr` 原样还、
  `fxsave` 写@24、`fxrstor` 从@24 装，四条路径同一个字，所以"镜像里的
  mxcsr"与"`stmxcsr` 读到的字"是**构造上**相等，不是两个碰巧一样的常量。
- **哪些位是" honoured"，哪些只是"carried"**：舍入控制位 13–14 **被遵守**
  ——direct 的 `cvtsd2si`/`cvtss2si`（`0f 2d`）读 `wl_rc()` 再舍入，所以
  RC=00 下 `cvtsd2si(2.7)` 是 3、RC=11 下是 2（夹具的 `rcnear`/`rctrunc`）。
  FZ（bit 15）、DAZ（bit 6）、异常屏蔽位与粘性位**只被搬运**：direct 后端
  没有任何一条下降会 flush denormal 或抬起一个浮点异常，所以开了 FZ/DAZ 的
  客户机拿到的是 IEEE-754 结果。这是**差距，不是近似**：位被原样保留、原样
  读回（夹具的 `mxcarry`/`mxcarry2`），但运算不据此改变。动态位无法"按名字
  拒绝"——拒绝它就等于在硬件不 trap 的地方编一个 trap，比说清楚更糟。
- **`fxrstor` 装 cw 用架构规则** `(v & 0x1f3f) | 0x0040`（bit 6 强制 1），
  sw 用 `& 0x7f7f`；空槽的载荷是**未定义**状态：硬件留着被弹出的值，direct
  的 `XF_POP` 写一个 SNaN 形状的哨兵（读空寄存器时得到 indefinite + IE，
  而不是复活弹出的值），两条都不被任何指令观察到，所以映像里那一格只保证
  "写了"，不保证"是什么"（夹具因此只钉 `st7w` 这个"没留下 0xaa"的记录）。
- **已知差距**：§2.12 的 1（FIP/FDP/FOP 写 0）在 direct 上同样成立——这是
  direct 侧唯一不能与硬件逐字节比较的形态字段，夹具用 `fipfdpw` 记录"写了
  而不是留着客户机的旧字节"。§2.12 的 2、3、4、5 在 direct 上原样沿用。
- **`fldcw`/`fldenv` 的 bit 6 是既有偏差，本节不修**：它们仍存
  `v & 0x1f3f`（丢掉强制位 6），只有 `fxrstor` 用了完整规则。修它会给每个
  装控制字的程序多发字节（静态 busybox 钉值会从 `42,215,441` 变
  `42,215,473`），不属于这一片的范围，记在
  `docs/x64lang-direct-d3-plan.md` §9f.10 交给管控制字的那一片。
- **测试**：解码侧 `src/x64/decode/x87.c6`（/0 /1 的访存形式、mod=3 拒绝、
  `0x66`）与 `src/x64/decode/tests.c6`（四种访存形式的 SIB/disp8/RIP 相对/
  `%gs`/REX.B/REX.R 拼写、`/4../7` 各自的名字、mod=3 的 `#UD`）；
  `src/x64/wasm/module.c6` 的"子集外指令按地址/字节/名字报错"钉子已改到
  `0f 31`（`rdtsc`）——`fxsave` 不再是被拒的那一条。端到端是
  `tests/fixtures/fxsavedirect.c`：31 条记录（镜像逐字段、save→clobber→
  restore 的整机状态、MXCSR 四条路径、FZ/DAZ 搬运、RC 被遵守），native 与
  direct 的 stdout 逐字节相同（注册状态见上一条）。XSAVE 的对应腿是
  `tests/fixtures/xsavedirect.c`（`d6_case xsavedirect` +
  `d6_trap xsavedirect_align`）：同一份映像加头部并入、逐分量门控记录，
  并经自动语料进入 `tests/ir/all.sh`。

### 2.13 `xorps` / `xorpd`（`0f 57`、`66 0f 57`）

| 编码 | 指令 | 语义 |
| --- | --- | --- |
| `0f 57 /r` | `xorps %xmm, %xmm` 或 `xorps m128, %xmm` | `dst = dst XOR src`，128 位逐位 |
| `66 0f 57 /r` | `xorpd %xmm, %xmm` 或 `xorpd m128, %xmm` | 同上，只是前缀不同 |

两个前缀是**同一个运算的两个编码**（`xorps` 是 SSE、`xorpd` 是 SSE2），所以
解码成同一对 `sse_op`（`SS_XORPS`/`SS_XORPD`）但**不合并助记符**；下降完全
共享：`%dst = load i128`、源按操作数形式读（XMM 成员 5 或 16 字节内存）、
`xor i128`、`store i128`。要点：

- **整 128 位都参与**：这不是"低 64 位异或、高 64 位保持不变"。名字里的
  `ps`/`pd` 只影响编码与浮点域，语义是纯位运算——没有舍入、没有
  denormal/NaN 处理、不置任何浮点异常位；
- **不写 flags**：`CF/PF/ZF/SF/OF` 一位都不动（§3）；
- **目的兼第一源**：`xorpd %xmm1,%xmm0` 写 `%xmm0`；`%xmm1` 不被写，客户机
  随后读到的 `%xmm1` 是原值。夹具把编码源也打印出来钉住这一点；
- **内存形式是 m128 且要求 16 字节对齐**：`66 0f 57 05 b2 9e 19 00`
  （`xorpd 0x199eb2(%rip),%xmm0`）读的是完整 16 字节。**实测**：`8 mod 16`
  的地址触发 `#GP(0)`，与 `movdqa` 同类，而**不是** `movups`/`movdqu` 的
  免对齐规则；所以下降发射 reason 6（`misaligned SSE memory operand`）的
  确定性 trap，不静默读 8/16 字节。`tests/fixtures/ssealign.c` 的
  `-DMISALIGNED_XORPD`/`-DMISALIGNED_XORPS` 让 native 拿到 SIGSEGV（139）、
  提升程序退出 132；
- **前缀**：`f2 0f 57`、`f3 0f 57` 不是这两个指令的别名（`f3 0f 57` 在
  SSE3 里没有对应形式），按前缀硬错误拒绝；VEX 编码的 `vxorps`/`vxorpd`
  （`c5`/`c4` 开头）不在子集内，同样按名字硬错误，不做"近似成 SSE"；
- **测试**：`src/x64/decode/sse_forms.c6` 与 `src/x64/lower/sse_forms.c6`
  的单元测试钉住两个前缀、寄存器/16 字节内存源、REX.R/REX.B、对齐 trap；
  `tests/fixtures/xorpd.c` 在 native 与提升程序之间逐字节比较 29 条记录
  （四种编码 × 四组数据：普通、低 64 位相同/高 64 位不同、镜像、全 1/全 0）。

### 2.13.1 `andps` / `andpd`（`0f 54`、`66 0f 54`）

| 编码 | 指令 | 语义 |
| --- | --- | --- |
| `0f 54 /r` | `andps %xmm, %xmm` 或 `andps m128, %xmm` | `dst = dst AND src`，128 位逐位 |
| `66 0f 54 /r` | `andpd %xmm, %xmm` 或 `andpd m128, %xmm` | 同上，只是前缀不同 |

与 §2.13 的 `xorps`/`xorpd` 完全同形：两个前缀是同一个运算的两个编码，目的
兼第一源，整 128 位参与，不写 flags；内存形式是 m128 且要求 16 字节对齐
（`8b9fa1` 处的 `66 0f 54 0d 27 dc 13 00` 是 `andpd 0x13dc27(%rip),%xmm1`，
源地址 `0x9f7bd0` 恰好 16 字节对齐），非对齐地址发射 reason 6 的确定性
trap。区别只有逻辑运算本身：`and i128` 而不是 `xor i128`。`f2 0f 54`、
`f3 0f 54` 不是这两个指令的别名（SSE3 没有对应形式），按前缀硬错误拒绝。

**测试**：`src/x64/decode/sse_forms.c6` 与 `src/x64/lower/sse_forms.c6` 的
单元测试钉住两个前缀、寄存器/16 字节内存源、REX.R/REX.B、对齐 trap 与
`f2`/`f3` 拒绝。

### 2.14 `rdtsc`（`0f 31`）

`0f 31` 没有操作数：把 64 位计数器写进 `EDX:EAX`——`EAX` 是低 32 位、
`EDX` 是高 32 位，两者都是 **32 位寄存器写**（各自清零 `RAX`/`RDX` 的高 32
位）。不写 flags。`0x66`/`0x67`/REX 前缀按 Intel 规则**忽略**（解码器消费掉，
指令仍是同一条）；`LOCK`/`f2`/`f3` 是带名字的硬错误。

**模型值**（本模型的语义，不是硬件 TSC）：

- 值 = 运行时的 `CLOCK_MONOTONIC` 换算成**纳秒**（`sec * 1e9 + nsec`），由
  运行时函数 `__x64_rdtsc` 提供（`wasm/x64_runtime.c`；wasm 与 native 三个
  后端同一份实现）；
- 运行时把上一次的答案记在**每个运行时实例**里，`now < last` 时返回 `last`，
  所以同一实例内**非递减**；两个连续 `rdtsc` 完全可以相等（不是周期计数）；
- **速率是构造出来的 1 GHz**，不是宿主 `TSC` 频率，也不是"每指令一拍"；
- **不是序列化指令**：它不排序前后的客户机访存，也没有 `lfence` 语义；
  需要序列化的代码自己加屏障，模型不假装；
- **不是硬件 TSC**：宿主时钟可能被虚拟机/容器暂停，值与 CPU 周期无关。
  客户机若把它当硬件 TSC 去和其他时钟交叉校准，得到的频率就是 1 GHz；
- **`cpuid` 的 `TSC` 位仍不置位**（§2.10）：模型实现了 `rdtsc` 解码/下降，
  但返回值不是硬件 TSC，所以模型对外不宣称 `TSC` 特性；按该位分支的代码走
  "没有 TSC"的路径，那也在模型语义内。两者并不矛盾：指令可执行 ≠ 宣称
  硬件 TSC；
- 宿主时钟服务失败（`clock_gettime` 返回错误）不是"计数器暂时读不到"：
  运行时打印诊断并退出 1，**不**伪造常量、不返回 0；direct 后端同一情形发
  reason 9 的 trap（见 §2.28），也不返回 0；
- **`rdtscp`（`0f 01 f9`）拒绝**：它还要写 `AUX`（TSC_AUX）寄存器，模型没有
  这个状态。`d3-s6e` 起这是**带名字的**拒绝（诊断写清 `TSC_AUX` 不可建模），
  不再是 `0f 01` 组名硬错误——因为 `rdtsc` 本身已经可下降，泛化的组名会让
  "为什么这条不行"无从判断。仍然绝不静默当作 `rdtsc`。
- **direct 后端**用同一个模型、不同的落地方式（不新增导入、钳制状态放在模块
  低页、失败发 reason 9）：见 §2.28。

**测试**：`src/x64/decode/tests.c6`/`src/x64/lower/tests.c6` 钉住无操作数、
前缀处理、`rdtscp` 拒绝、EDX:EAX 的精确拆分（`EAX = 低 32 位`、`EDX = 高
32 位`，两次 32 位掩码写）与不碰 flags；`tests/fixtures/rdtsc.c` 是 native
与提升程序之间的**性质**差分（单调、两半写、高半不吞掉流逝时间、低半是活
计数器、种子 `EDX` 被覆盖），不比较具体值；`tests/fixtures/rdtsclink.c` 是
**只跑提升程序**的精确检查：两次 `CLOCK_MONOTONIC` 夹住 `rdtsc` 的组合值
（±1 ms），若两半交换/符号扩展/组合顺序错，误差是 2^32 纳秒量级，必然越界。

### 2.15 `shld`/`shrd`（`0f a4/a5/ac/ad`）

| 编码 | 指令 | 计数 |
| --- | --- | --- |
| `0f a4 /r ib` | `shld r/m16/32/64, r16/32/64, imm8` | imm8 |
| `0f a5 /r` | `shld r/m16/32/64, r16/32/64, cl` | `CL` |
| `0f ac /r ib` | `shrd r/m16/32/64, r16/32/64, imm8` | imm8 |
| `0f ad /r` | `shrd r/m16/32/64, r16/32/64, cl` | `CL` |

宽度规则与单操作数移位相同：`0x66` 选 16 位，`REX.W` 选 64 位（**REX.W 胜过
`0x66`**），64 位模式默认 32 位；`ModRM.reg` 是被移入的源寄存器，`ModRM.r/m`
是目标，`REX.R`/`REX.B` 照常扩展这两个字段。`0x67`、FS/GS 只影响内存目的地
的地址（§2.5、§2.6），不改变宽度。

`n` = 计数按宽度掩码后的值（16/32 位用 `0x1f`，64 位用 `0x3f`）：

- `shld`: `dest = ((dest << n) | (src >> (W - n))) & (2^W - 1)`；
- `shrd`: `dest = ((dest >> n) | (src << (W - n))) & (2^W - 1)`。

这等价于把 `(dest:src)`（`shld` 目标在高半）拼成 2W 位再左移/右移，最终取目标
宽度。因此**计数可以大于 W**：16 位形式在 `n = 17..31` 时（掩码后）会从窗口
更靠上的位置取位。Intel 把 `n > W` 的结果定义为未定义；本实现仍按上面的表达式
给出确定值，但**它不是架构契约**，native 差分只覆盖 `n <= W`，该分支由单元测试
固定（§11）。

- **掩码后计数为 0**：不改变任何 flag（保存并恢复整份 `rflags`），但目标仍按
  操作数宽度写回：16 位寄存器合并低 16 位（高 48 位不变），32 位寄存器写清零
  高 32 位（硬件实测 `shldl` 计数 0 会把 `RAX` 高半清零），64 位是恒等写。
- `CF` 是最后移出的位：`shld` 取原目标的 bit `W-n`（`n = W` 时就是 bit 0），
  `shrd` 取原目标的 bit `n-1`；`SF/ZF/PF` 按结果计算。
- `OF` 只在计数为 1 时有架构定义：`shld` 为「结果 MSB XOR CF」（此时 CF 就是
  原 MSB，与单操作数 `shl` 的表达式一致），`shrd` 为原目标的 MSB（与 `shr`
  一致）。其余计数 Intel 未定义，实现确定性地写 0，但不承诺。
- `AF` 未定义，不建模。
- **内存目的地是整字读-改-写**：按操作数宽度经 `@x64_addr` 读 W 字节，再经
  `@x64_store_addr` 写回 W 字节（volatile、`align 1`）；其余字节不动。
- `LOCK` 不是这些形式的合法前缀，按通用规则拒绝（§2.7）。
- **测试**：`src/x64/decode/tests.c6` 钉住四个编码、imm8/CL、16/32/64 宽度、
  `REX.R` 源扩展、`0x67` 与截断；`src/x64/lower/opsize16.c6` 钉住计数掩码、
  count 0 的结果/flag select、16 位合并与 32/64 位写宽度；
  `tests/fixtures/dblshift.c` 在 native 与提升程序之间逐字节比较 105 条记录
  （三个宽度 × 两个方向 × imm8/CL × 计数 0/1/普通/W-1/W/掩码后 0/1，加 21 条
  内存读-改-写记录）。计数 17..31 的 16 位结果按上面的未定义理由不进入 native
  差分。

### 2.16 `movmskps` / `movmskpd`（`0f 50`、`66 0f 50`）

| 编码 | 指令 | 结果 |
| --- | --- | --- |
| `0f 50 /r` | `movmskps r32/r64, xmm` | 4 位掩码，bit i = 第 i 个 32 位车道的符号位 |
| `66 0f 50 /r` | `movmskpd r32/r64, xmm` | 2 位掩码，bit i = 第 i 个 64 位车道的符号位 |

- 源操作数**只能是 XMM 寄存器**（`mod = 3`）。ModRM 的内存形式是 `#UD`，解码器
  按名字与客址拒绝（`0f 50 needs a register operand (movmskps)` /
  `66 0f 50 needs a register operand (movmskpd)`），不把它当作 m128 读取。
- 这是**符号位提取**，不是浮点比较：实现把 128 位看成 `<4 x i32>` /
  `<2 x i64>`，与 0 做 `icmp slt`，再把 `<4 x i1>`/`<2 x i1>` 位转成 `i4`/`i2`
  并零扩展。因此 `-0.0`、负 NaN、负无穷都按符号位计入，且不产生任何浮点异常
  （`fcmp` 在这里既不是 LLVM 允许的 `icmp` 类型，也会在 NaN 上给出不同答案）。
- 目的寄存器的高位：`REX.W` 选 64 位写，但掩码本身只有 4/2 位，写入值零扩展
  （硬件实测 `48 0f 50 c0` 在 `RAX` 留下 `0xd`，不是符号扩展的 `-1`）；没有
  `REX.W` 时是 32 位写，照常清零高 32 位。
- `REX.R` 扩展目的 GPR，`REX.B` 扩展源 XMM；`0x66` 选 `movmskpd`，没有前缀是
  `movmskps`。`f3`/`f2` 不是别名，按前缀硬错误拒绝。
- 不写任何 flag。
- **测试**：`src/x64/decode/sse_forms.c6` 与 `src/x64/lower/sse_forms.c6` 钉住
  两个编码、寄存器限定、`REX.R`/`REX.B`/`REX.W` 与整数车道比较的形状；
  `tests/fixtures/movmsk.c` 用 +0/-0、`-1.0/+1.0`、无穷、正负 NaN 和逐车道
  符号模式，在 native 与提升程序之间逐字节比较 18 条记录（目的寄存器先置全 1，
  所以 32/64 位写的清零/零扩展都能看出来）。

### 2.17 `rdsspd` / `rdsspq`（CET 影子栈指针读，`f3 [REX.W] 0f 1e /1`）

| 编码 | 指令 | 目的 |
| --- | --- | --- |
| `f3 0f 1e /1`（`mod = 3`） | `rdsspd r32` | ModRM.r/m 的 32 位寄存器，32 位写（清零高 32 位） |
| `f3 REX.W 0f 1e /1`（`mod = 3`） | `rdsspq r64` | ModRM.r/m 的 64 位寄存器，64 位写 |

- **本模型没有 CET 影子栈**。关闭影子栈时，体系结构规定 `rdssp` 把 0 写进
  目的寄存器（不是任意值、也不是保留旧值）；这正是真实 `_Unwind_Resume` 的
  用法：`rdsspq %rdx; test %rdx,%rdx; je ...` 用 0 判断"没有影子栈"。提升器
  因此**写入 0**，既不是伪造一个 SSP（会谎称存在影子栈），也不是丢弃指令
  （会让目的寄存器未定义）。这是本模型对"没有影子栈"的**诚实**回答，不是
  对硬件 SSP 的近似。
- F3 是**强制前缀**（和 `tzcnt`/`lzcnt`、SSE 编码一样），`Insn.rep` 被清零，
  所以这条指令永远不会被后续消费者当作字符串形式。
- `ModRM.reg` 是 `/1` 数码：`REX.R` 属于操作码扩展、**被忽略**；`REX.B`
  扩展目的寄存器（`f3 49 0f 1e cc` 是 `rdsspq %r12`）。`mod` 必须是 `3`：
  `/1` 的访存形式在硬件上是 `#UD`，解码器按名字与已消费字节拒绝，不发明
  一次 load。
- **不写任何 flag，不访问任何内存**。目的寄存器写入走 `store_reg` 的宽度
  策略（64 位整体写；32 位写掩码清零高半），IR 里没有 flags word、没有
  `load`、没有 `@x64_addr`/`@x64_store_addr`。
- `0f 1e` 的其余 `/digit` 是**精确拒绝**的：`/0`、`/2../6`、`/7` 且
  `rm != 2/3`、以及 `/1` 的 `mod != 3` 都是带客址与字节的
  `unsupported 0xf3 prefix` 硬错误；`f3 0f 1e fb`（`endbr32`）保持原有拒绝，
  `f2 0f 1e ...` 是 `unsupported 0xf2 prefix`，`0x66`/`0xf0`/REX 多前缀按
  通用规则处理。**`f3 0f 1e fa`（`endbr64`）仍是 4 字节 no-op**：`/7` 且
  `rm = 2` 的既有解码逐字节不变（§2.4）。
- **测试**：`src/x64/decode/rdssp.c6` 钉住两种宽度、`REX.B`/`REX.R`、`rep`
  清零、`endbr64` 不被吞掉与所有拒绝形式；`src/x64/lower/rdssp.c6` 逐字节
  断言 IR（一个 0 常量、一个 GPR 槽、一次 store，且没有 flags/load/访存）；
  `tests/fixtures/rdssp.c` 是**只跑提升程序**的性质检查：64 位与 32 位形式
  都写 0、32 位写清零高半、CF/ZF 在读取前后不变。宿主 CPU 没有 CET，native
  执行会 `#UD`，所以不比较 native 值（与 §2.14 的 `rdtsc` 同一处理方式）。
  **direct 后端**（`d3-s6e`）同一语义、同一写法（0 常量 + 宽度写策略），
  由 `tests/fixtures/miscdirect_cet.c` 与 IR 链的 `rdssp.c` 各钉一次；见 §2.28。

### 2.18 `incsspd` / `incsspq`（CET 影子栈指针增减，`f3 [REX.W] 0f ae /5`）

| 编码 | 指令 | 计数 |
| --- | --- | --- |
| `f3 0f ae /5`（`mod = 3`） | `incsspd r32` | ModRM.r/m 的 32 位寄存器（只读），SSP 加 N |
| `f3 REX.W 0f ae /5`（`mod = 3`） | `incsspq r64` | ModRM.r/m 的 64 位寄存器（只读），SSP 加 N |

- **本模型没有 CET 影子栈**，因此 `incsspd`/`incsspq` 没有可以增加的对象。
  提升器把这条指令建模为**诚实的 no-op：不发射任何 IR**。这不是"少写了一条
  指令"的省略，而是模型的完整语义：
  - 不能伪造 `SSP += N`：那会凭空造出一个影子栈，后续 `rdssp` 的"0 = 没有
    影子栈"判断（§2.17）也会自相矛盾；
  - 不能 trap：真实静态二进制（glibc 的 `_Unwind_Resume`）在
    `f3 48 0f ae e9`（`incsspq %rcx`）之后紧跟
    `f3 48 0f ae ea`（`incsspq %rdx`），把一个"没有影子栈所以不会执行到"的
    判断强加给提升器只会让整条路径无法提升；
  - 不能写计数寄存器：硬件只**读**它（32 位形式读低 32 位），所以 32 位
    形式写回还会错误地清零高半。no-op 让寄存器保持原值。
- 因此**计数寄存器不变、所有 flags 不变、不访问任何内存**；IR 缓冲区逐字节
  为空，连 flags word 的 GEP、`load`、`store` 和 `@x64_addr`/`@x64_store_addr`
  都不存在。
- F3 是**强制前缀**（和 `rdssp`、`tzcnt`/`lzcnt`、SSE 编码一样），
  `Insn.rep` 被清零，所以它不会被后续消费者当作字符串形式；`0x66` 与 F3
  的组合仍按通用规则是前缀硬错误（这条指令没有 16 位形式，宽度只由 REX.W
  选择）。
- `ModRM.reg` 是 `/5` 数码：`REX.R` 属于操作码扩展、**被忽略**；`REX.B`
  扩展计数寄存器（`f3 49 0f ae e9` 是 `incsspq %r9`）。`mod` 必须是 `3`：
  计数是寄存器，`/5` 的访存形式在硬件上是 `#UD`，解码器按名字与已消费字节
  拒绝，不发明一次 load。`0x67` 没有访存操作数可改，被消费并记录。
- **`/4` 不是 `incsspd`**：F3 前缀下 `0f ae /4` 是 `ptwrite`（没有 F3 时同一
  数码是访存形式的 `xsave`），所以 F3 的 `/4` 必须保持拒绝，不能被别名成
  32 位形式（无 F3 时 `/4` 已在 §2.12.2 解码为 xsave）。其余 `/digit` 同样**精确拒绝**：F3 下 `/0../3` 的 `mod = 3` 是
  `fsgsbase` 组、`/0../3` 的访存形式是 fxsave/fxrstor/ldmxcsr/stmxcsr 的
  F3 拼写（不在子集内，前缀不被静默丢弃）、`/6` 的访存形式是
  `clrssbsy`、`/6`/`/7` 的 `mod = 3` 不是编码，全部都带客址与已消费字节
  报错；**没有 F3 的 `0f ae e9` 是 `lfence`（§2.12.2，r/m 被忽略），不是
  incssp**，`f2` 是 `unsupported 0xf2 prefix`，缺 ModRM 是 `TRUNCATED`。无
  前缀的 `/0../3`（fxsave/fxrstor/ldmxcsr/stmxcsr）与 `0f ae /6` 的 mfence
  解码逐字节不变，因为这个分支只在扫描到 F3 时运行。
- **测试**：`src/x64/decode/incssp.c6` 钉住两种宽度、`REX.B`/`REX.R`、`rep`
  清零、`0x67`、REX 在 F3 之前被忽略，以及 `/4`、`/0../3`、`/5` 访存、
  `/6`、`/7`、无 F3、`f2`、截断的精确拒绝；`src/x64/lower/incssp.c6` 断言
  三种形式的 IR 缓冲区为空（没有寄存器写、flags、load/store、访存调用）；
  `tests/fixtures/incssp.c` 是**只跑提升程序**的性质检查：`incsspq %rcx`、
  `incsspd %ecx`、`incsspq %rdx` 之后计数寄存器（含 32 位形式的整个 64 位
  值）不变，且 CF/ZF/SF/OF 在两套初值下都不变。宿主 CPU 没有 CET，native
  行为依赖硬件，所以不比较 native 值（与 §2.17 的 `rdssp` 同一处理方式）。
  **direct 后端**（`d3-s6e`）不能"什么都不发"：它发一条显式 wasm `nop`（与
  fence 同一处理，§2.12.2），语义仍是"读计数寄存器、什么都不改"；见 §2.28。

### 2.19 SSE2 的移位立即数组（`66 0f 71` / `66 0f 72` / `66 0f 73`）

| 编码 | 指令 | lane |
| --- | --- | --- |
| `66 0f 71 /2` | `psrlw $imm8` | 8 × i16，逻辑右移 |
| `66 0f 71 /4` | `psraw $imm8` | 8 × i16，算术右移 |
| `66 0f 71 /6` | `psllw $imm8` | 8 × i16，逻辑左移 |
| `66 0f 72 /2` | `psrld $imm8` | 4 × i32 |
| `66 0f 72 /4` | `psrad $imm8` | 4 × i32 |
| `66 0f 72 /6` | `pslld $imm8` | 4 × i32 |
| `66 0f 73 /2` | `psrlq $imm8` | 2 × i64 |
| `66 0f 73 /3` | `psrldq $imm8` | 整寄存器 16 字节 |
| `66 0f 73 /6` | `psllq $imm8` | 2 × i64 |
| `66 0f 73 /7` | `pslldq $imm8` | 整寄存器 16 字节 |

- 计数是 imm8，而且**不按 lane 宽度掩码**（§3.2 那套「计数按宽度取模」是
  标量移位的规则，这里不适用）：`imm8 >= lane 宽度` 时每个 bit 都移出，
  逻辑移位得 0，算术移位由符号位填满整条 lane。所以 `psrlq $64` 是 0，
  不是「原值」也不是「按 64 取模后再移」。
- 下降方式：按 lane 的 `lshr`/`ashr`/`shl`，位移量是 `min(imm8, W-1)`；
  `imm8 >= W` 且不是 `ashr` 时再与 `zeroinitializer` 相与（`ashr` 的 `min`
  已经给出符号填满）。常数计数因此只走一条路径，不会因为「移位量等于宽度」
  而落进 LLVM 的 poison 语义。
- `psrldq`/`pslldq` 是整寄存器的字节移位：把 XMM 当 i128 做 `lshr`/`shl`
  `n*8`；`n >= 16` 直接给 0（不发射 `shl i128 ..., 128`），`n = 0` 就是
  一次寄存器自拷贝。
- 组里没列出的 `/digit`（`71 /0,/1,/3,/5,/7`、`72 /0,/1,/3,/5,/7`、
  `73 /0,/1,/4,/5`）与 `mod != 3` 都是带名字的硬错误，不按相邻成员猜；
  `0x66` 是这个组的必要条件，没有它就是 MMX 域的形式，报
  `unsupported two-byte opcode` 硬错误。

### 2.20 `movnti`（`0f c3`）

`movnti r32/r64, m32/m64`：把通用寄存器原样写进内存的**普通存储**，
`REX.W` 选 8 字节，否则 4 字节。

- 没有 64 位以下的其它宽度：没有 16 位编码（`0x66` 形式是 `#UD`，报
  `PREFIX` 硬错误），也没有 `movnti r/m, r` 的方向。
- 目的地只能是内存：`mod = 3` 是 `#UD`（存储没有寄存器目的地），报
  `MODRM` 硬错误。
- 不改任何 flags；不改 XMM/MMX 状态；**没有对齐要求**（§8 的 reason 6
  只属于 `movaps`/`movapd`/`movdqa`/`movntdq`）。
- `lock` 前缀是 `#UD`（存储没有可原子化的读改写），报 `PREFIX` 硬错误。
- 下降方式与 `mov` 的内存目的地完全同一条路径（一个 store），所以
  `movnti` 与 `mov` 的差别只有「不读目的地、不碰 flags」这两点——
  非临时性写回在单线程模型里不可观测，不额外建模。

### 2.21 `66 0f 14` / `66 0f 15`：`unpcklpd` / `unpckhpd`

两条都是"每侧取一个 qword 交错"：`unpcklpd` 取 `DST[63:0]` 与 `SRC[63:0]`，
`unpckhpd` 取 `DST[127:64]` 与 `SRC[127:64]`，结果是 `<2 x i64>` 的
shufflevector（掩码 `{0,2}` / `{1,3}`），纯数据搬运，不产生浮点异常也不舍入。
内存形式是 legacy 的 **对齐 m128**：宿主实测非对齐操作数触发 `#GP`（reason 6），
所以下降先查 16 字节对齐再 `@x64_addr` 读 16 字节。
不带 `0x66` 的同一字节是 `unpcklps`/`unpckhps`（打包单精度），本子集不建模它，
按名字拒绝，而不是当成这两条之一。

### 2.22 `66 0f fa`：`psubd`

四条 32 位车道逐车道相减，车道之间不借位——下降成 `sub <4 x i32>`，不是
`sub i128`（后者会把低车道的借位传进高车道，是完全不同的运算）。内存形式同为
对齐 m128（实测 `#GP`）。`0f fa`（无前缀）是 MMX 的 `psubd`，需要本模型没有的
MMX 寄存器堆，按名字拒绝。

### 2.23 `0f 55` / `0f 56`（`andnps`/`andnpd`/`orps`/`orpd`）

四条都是整 128 位按位运算，因此下降在 i128 上做。`andnps`/`andnpd` 定义是
`~DST & SRC`：**被取反的是目的地**，下降成 `xor dst, -1` 再 `and src`，交换操作数
会得到另一个结果。`orps`/`orpd` 是 `or`。内存形式都是对齐 m128。

### 2.24 `0f c2 ib`：`cmpps` / `cmppd` / `cmpss` / `cmpsd`

前缀就是操作码：无前缀打包单精度、`0x66` 打包双精度、`f3` 标量单精度、`f2`
标量双精度；操作数宽度随之是 m128 / m128 / m32 / m64。`imm8[2:0]` 是谓词，其余位
被硬件忽略但原样带在 `aux` 里：

| imm8 | 含义 | LLVM |
|---|---|---|
| 0 | 相等 | `oeq` |
| 1 | 小于 | `olt` |
| 2 | 小于等于 | `ole` |
| 3 | 无序（任一为 NaN） | `uno` |
| 4 | 不等 | `une` |
| 5 | 不小于（无序或 ≥） | `uge` |
| 6 | 不大于（无序或 ≤） | `ugt` |
| 7 | 有序（都不是 NaN） | `ord` |

打包形式每车道写全 1/全 0 掩码，掩码按整数向量 `sext` 出来后 bitcast 成浮点
类型（它是位型而不是数值）；标量形式只写车道 0，目的地上半原样保留。

### 2.25 `0f e6`：`cvttpd2dq` / `cvtpd2dq` / `cvtdq2pd`

- `66 0f e6` `cvttpd2dq`：取整方向是**向零**，与 MXCSR.RC 无关；
- `f2 0f e6` `cvtpd2dq`：先按 MXCSR.RC 舍入（复位值最近偶数），再做范围判定；
  顺序是语义的一部分：2^31−0.6 在 round-up 下先变成 2^31 从而越界；
- 两条都写低 64 位的两个 dword，并**清零高 64 位**；NaN、无穷、越界给整数不定值
  `0x80000000`（每车道独立）；
- `f3 0f e6` `cvtdq2pd`：把两个 dword 扩成两个 double，只读低 64 位（寄存器形式
  先 `trunc` 再 bitcast），内存形式是 m64，**不要求对齐**（实测，与打包 m128 相反）。

前两条的 m128 源是对齐的（实测 `#GP`）。

### 2.26 浮点算术（`0f 58/59/5c/5e`）、平方根（`0f 51`）、min/max（`0f 5d/5f`）与 `shufps`（`0f c6`）

`add/sub/mul/div` 的四种宽度（无前缀 ps、`0x66` pd、`f3` ss、`f2` sd）都是逐车道
IEEE-754 运算；SSE 算术**永远**是就近偶数舍入，MXCSR.RC 不作用于它们，所以下降
就是 LLVM 的 `fadd/fsub/fmul/fdiv`，不需要也不允许引入舍入模式。

`sqrt` 是唯一"结果按正确舍入定义"的运算，`llvm.sqrt` 正好就是该定义，因此下降用
内建而不是近似。标量 `sqrtss/sqrtsd` 只替换车道 0（其余位来自目的地）。

`min*/max*` 的架构规则是"比较不成立就取**第二个**源操作数"，所以 NaN 操作数与
相等的 `+0/-0` 都按这条落地：下降成 `fcmp olt/ogt` + `select`，绝不能换成宿主的
`fmin`/`fmax`（它们对 NaN 与零号的处理不同）。

`shufps`（无前缀）每车道两位：车道 0/1 取自目的地，车道 2/3 取自源（拼接索引
4/5）；`shufpd`（`0x66`）每车道一位。两者都是纯位型 shufflevector。`f2`/`f3` 在这
个字节上不拼任何指令。

### 2.27 x87：常量加载、`fnclex`/`fninit`、`fcmov*`，以及两组"精确解码但陷阱"的形式

`d9 e8..ee` 推入七个体系结构常量。模型不做宿主 `long double` 求值，而是把实测的
10 字节编码直接作为 i128 载荷压栈（`fld1 = 3fff 8000…`、`fldpi = 4000 c90fdaa2…`、
`fldz = 全零`），所以 `fldc`+`fstpt` 在全部 80 位上恒等，NaN/非规格化也不例外。
`d9 ef` 是保留编码，按名字拒绝。

`db e2`/`db e3` 是 `fnclex`/`fninit`：前者只清状态字的异常位（掩码 `0xFF40`，
保留 TOP 与条件码），后者写复位控制字 `0x037f`、状态字 0 与全空 tag word
`0xffff`。`db e0/e1/e4`（`fneni`/`fndisi`/`fsetpm`）是 8087/287 时代的控制，真实
CPU 上是空操作，但本子集没有客户机发出它们，仍按名字拒绝而不是"猜成空操作"。

`da/db c0..df` 是八条 `fcmovcc`：条件是 **EFLAGS**（`fcmovb` 看 CF、`fcmove` 看
ZF、`fcmovbe` 看 `CF|ZF`、`fcmovu` 看 PF，`db` 的四种拼写是它们的否定），不是 x87
比较结果。搬移是两份 80 位编码之间的 `select`，不产生任何舍入或异常；`ST(i)` 为空
时目的地不变（tag 也不变），这也正是"未屏蔽时本该 `#IS`"的可观测结果。

两组形式**精确解码、执行即陷阱**，因为它们需要本模型没有的 80 位舍入/超越函数
模型，而随便近似会造成静默精度损失：

- `d9 /0,/2,/3`：`fld/fst/fstp m32`（i128 ↔ IEEE single 的转换需要舍入模型）；
  `dd /0../3` 的 m64 形式同理；
- `d9 f0..ff`：`f2xm1/fyl2x/…/fcos` 整组超越函数。

陷阱与"按名字拒绝"的区别是刻意的：这些编码在动态模块（musl 的 long double
printf/`exp2l`、`log1pl`）里**只出现在不会被执行的路径上**，精确解码让 `--lift-all`
跑完整模块，真被执行时则显式 `__x64_trap` 而不是给出错误数值。

### 2.28 direct 后端的 S6e 单点补口（`d3-s6e`）

`d3-s6e` 补上 direct 后端（§9.1）最后五处"解码器建模、下降器没有"的单点缺口：
`f3 0f bc/bd`（`tzcnt`/`lzcnt`，§2.2）、`0f 31`（`rdtsc`，§2.14）、
`0f 01 d5/d6`、`c6 f8 ib`、`c7 f8`（`xend`/`xtest`/`xabort`/`xbegin`，§2.10）、
`f3 [REX.W] 0f 1e /1`（`rdssp`，§2.17）与 `f3 [REX.W] 0f ae /5`（`incssp`，
§2.18）。**一个模型、两条下降路径**：IR 链与 direct 后端在每一条上的可观测
行为必须一致，所以本节只写 direct 侧的**落地形态**和它比 IR 链多受的两条约束
（模块 ABI 不许长出新导入、trap 原因号只能扩不能改），语义本身仍归上面各节。

**`tzcnt`/`lzcnt` 是这五组里唯一"不是模型问题"的**：direct 后端按操作数宽度算
`i64.ctz`/`i64.clz`，零源的结果就是宽度本身（16/32/64），写入走 `wl_put_gpr`
的 16 位并入 / 32 位清零 / 64 位整写策略，flags 与 IR 链逐位相同
（`CF = 源 == 0`、`ZF = 计数 == 0`、`SF/OF/PF` 清零、`AF` 不建模）。**`ZF` 必须
在操作数宽度上判断**：16 位形式的写入把目的高 48 位并进了临时槽，直接对合并后
的值做零测试会让 `tzcnt ax, ax` 配源 1 丢掉 `ZF`；`tests/fixtures/tzcnt.c` 的
`tz16.1` 行就是这么抓到这条的，direct 侧的记录因此写 `(WL_TMP3 & 宽度掩码) == 0`。

**`rdtsc` 在 direct 后端不新增导入**。模块的 ABI 只有三项
（`linux.syscall`、`env.__x64_bad_addr`、`env.__x64_trap`），而宿主的导入
允许列表不是本切片能扩的，所以计数器来自
`linux.syscall(228, CLOCK_MONOTONIC, ts, …)`：同一个时钟、同一份
`sec*1e9 + nsec` 构造、同一个"`now < last` 就返回 `last`"的钳制（§2.14），
只是钳制状态存在模块低页的 `0x190`/`0x1a0`（`--soft-mmu` 下这两个偏移要减去
窗口 scratch 基址，因为模块自己的 scratch 不是客户机地址）。指针本身走
`WM_SYS_PTR` 的 `{228, 2, 0}` 行，所以软 MMU 会像 `uname` 的缓冲区一样先把它
翻译成线性偏移。**宿主时钟服务失败（负 errno）不是 0**：模块发
`env.__x64_trap(rip, 9)`——本切片新增的原因号 9「宿主拒绝了这项服务」
（`WT_HOST`），1..8 的既有编号一个都没动；已经存在但只认 1..8 的宿主会把它
报成"unknown reason"，那也比伪造一个时间戳诚实。

**`xend`/`xtest`/`xabort`/`xbegin`** 在 direct 后端逐条按 §2.10：`xend`/`xtest`
是 reason 3 的确定性 trap（与 `ud2` 同一个 body，模块里按字节相同来钉），
`xabort` 是显式 no-op 行（`WD_NOP`，一个字节都不发），`xbegin` 先写
`EAX = 4` 再**无条件下转到 fallback 目标**。因此块模型把 `xbegin` 当成
**单后继终止指令**（和 `jmp` 同一类）：fallback 目标成为它的唯一后继，事务体
那一段成为不可达块——仍然被提升（客户机可以用地址进入），只是模型从不进入，
这正是 §2.10 那条"always-abort 的 `xbegin` 永远执行不到 `xend`"在块图层面的
形态。fallback 目标不在本函数内时按名字拒绝：一个挂在别的函数上的 fallback
不是这个模型能兑现的形状，猜成尾调用会变成"声称 abort 了从未开始的事务"。

**`rdssp`/`incssp`** 按 §2.17/§2.18：`rdssp` 写 0（32/64 位目的，写宽策略同 IR
链）；`incssp` 发一条**显式 wasm `nop`**，与 fence（§2.12.2）同一处理——"读一下
计数寄存器、什么都不改"是完整语义，但它在字节流里必须留下痕迹，否则"根本没写
这条指令"和"写对了"在模块字节上无法区分。

**测试**：`tests/fixtures/miscdirect.c` 是 `tzcnt`/`lzcnt`/`rdtsc`/`xabort` 的
native-对-direct 逐字节差分（含零源、三个宽度、两个定义 flag、`rdtsc` 的单调性
与两半写、`xabort` 在 CPUID 无 RTM 时的跳过）；`tests/fixtures/tzcnt.c`、
`xbegin.c`、`rdtsclink.c` 是 IR 链的三条腿，本切片起也跑 direct 后端，两条路径
因此被同一份期望约束（`rdtsclink.c` 才是"速率是构造出来的 1 GHz"的运行时证明）；
`tests/fixtures/miscdirect_tsx.c`（两个 leg）钉住 `xend`/`xtest` 走到 reason 3、
退出码 132、且指令之后那行永不执行；`tests/fixtures/miscdirect_cet.c` 钉住
`rdssp` 写 0 与 `incssp` 的 no-op 契约（计数寄存器整 64 位不变、`rsp` 不动、
`CF`/`ZF` 存活）。`src/x64/wasm/module.c6` 的子集外拒绝用例从 `0f 31` 移到
`0f 01 f9`（`rdtscp`）：S6e 之后**解码器建模的指令全部有下降**，剩下的拒绝只
有解码器的具名形式拒绝与块模型的形状拒绝，这一点记在
`docs/x64lang-direct-d3-plan.md` §9f.11。

### 2.29 跳进 LOCK 前缀之后：direct 后端的指令边界（`d3-s6f`）

§1 的"jcc 的前缀跳过边界"那条规则只回答**函数入口**：一个直接分支的目标落在
一个有长度的 `STT_FUNC` 内部、而它前面正好是一段 legacy 前缀时，提升器把目标
当作一个独立入口播种。它没有回答**函数内部**的同一个形状——块模型的 leader 规则
仍然要求每个直接分支的目标是"本函数线性解码出来的一条指令的起点"，于是一个
`je` 跳过 `lock inc` 的 `f0` 会让**整个函数**以
`branch target is not an instruction boundary of this function` 拒绝。
uya-agent 的 `_dl_mcount` 就是这一处（§2.7 的 LOCK 与 §1 的中段入口都不覆盖它）：

```
8ecbb9  64 83 3c 25 18 00 00 00 00   cmp DWORD PTR fs:0x18,0x0   ; __libc_multiple_threads
8ecbc2  74 01                        je  8ecbc5                  ; 单线程：跳过 lock
8ecbc4  f0 ff 05 55 48 42 00         lock inc DWORD PTR [rip+0x424855]   ; narcs
```

**两条后继都是真的**：`0x8ecbc4` 跑有锁的 RMW，`0x8ecbc5` 跑无锁的同一个操作
（同一条指令去掉前缀，6 字节，结束地址与有锁形式相同）。所以 `0x8ecbc5` 在硬件
上是**指令起点**，不是"指令中间"。

direct 后端把这条指令拆成 `[f0]=nop` + `[ff 05 …]=inc`，依据是它自己的内存模型：
**本后端跑一个客户 CPU，LOCK 在这里是惰性的**（`x64/wasm/lower.c6` 的
`wl_xadd`/`wl_cmpxchg`/`wl_bit` 对 `lock add`/`lock or`/`lock xchg` 说的是同一句
——load/modify/store 本身就是整个事务），因此 `lock inc [m]` 与 `inc [m]` 发射
**逐字节相同**的 body。拆开之后两条边都被忠实表达：落空边执行 nop 再执行无锁
RMW，taken 边直接执行无锁 RMW。

**这与 IR 链不冲突，因为 IR 链的 LOCK 不是惰性的**：§2.7 把
`lock add/inc/dec/…` 下降成一条 `atomicrmw … seq_cst`。所以这条拆分**只在
direct 后端自己的解码里做**（`x64/wasm/module.c6` 的 `wm_decode`），
提升器的指令流（两个后端共享的那一份）一个字节都不动——`wm_view` 根本不把
`Insn.locked` 带进 `WInsn`，正是"这个后端没有原子语义"的既有表述。

规则是窄的，三条都是证明义务：

- 目标必须由**直接转移**命名（`jmp`/`jcc`/`jrcxz`/`xbegin`，即块模型的
  `wb_cond_flow` + `wb_jump_flow`），因为只有这些目标的 `dst.disp` 会被
  `wb_leaders`/`wb_edges` 当客机地址去查；
- 目标必须严格落在一条已解码指令内部，且两者之间的**每一个字节都是 `0xf0`**。
  落在立即数、位移或 ModRM 里的目标没有这段前缀串，仍是同一条硬错误——那正是
  **线性解码解同步**的样子，检查必须继续拒绝它。`0x66`/`0x67`/`f2`/`f3`/段前缀
  同样不拆：它们在本模型里**有**语义（操作数宽度、重复、段基），去掉就变了；
- 从目标地址**独立解码**出来的指令必须**正好结束在同一条指令的结束地址**上。
  对 `0xf0` 这条恒成立（LOCK 不改变长度），它存在是为了让"前缀集合可以安全
  放宽"这件事有一个可验证的门槛，而不是靠 `0xf0` 的特殊性。

三条都成立时，跨过目标的那条指令变成 `[前缀 nop]` + `[裸 body]`：指令流仍然
连续、有序、总长度不变，所以 `wb_find_insn` 的二分、`fall-through 是 i+1` 的
规则与 D5 的字节切分看到的字节与拆分前完全一样——只是多了一个边界。**块模型的
完整性检查一个字都没改**：它仍然要求每个直接分支目标是本函数的一条指令起点，
仍然按同一条报文拒绝解同步的解码。

**测试**：`src/x64/wasm/module.c6` 的四条用例。（1）上面那 19 个字节原样能发射，
且与"`74 00`（目标落在 `lock inc` 第一个字节上，本来就不拆）"的参照体相比正好
多一条指令、多一个块——`st.insns` 不数控制流，所以是 4 对 3、块 3 对 2；
（2）同一形状把 `0xf0` 换成 `0x66`（`66 90`）必须继续按同一条边界错误拒绝；
（3）`eb 03` 跳进 `48 8b 05 11 22 33 44` 的位移里必须继续拒绝——这两个用例钉住
"新规则没有退化成'任何目标都接受'"；（4）`lock inc [m]` 与 `inc [m]` 发射
逐字节相同的 body（操作数用绝对 `disp32` 形式、无锁那条补一个 `0x90`，让两个
程序等长——函数体在末尾物化"最后一条指令之后"的客户地址），这一条就是拆分
合法性的全部理由。`docs/x64lang-direct-d3-plan.md` §9f.12 是实测账。

### 2.30 `66 0f 68` / `66 0f 69` / `66 0f 65`：`punpckhbw` / `punpckhwd` / `pcmpgtw`

三条都是 SSE2 打包形式，来源是 libpcre2-8.so.0 的 UTF-8 校验循环：`0x238fa`、
`0x246f8`、`0x25d15` 三处的 `66 0f 68`（`punpckhbw %xmm1,%xmm0`），以及紧随其后的
`66 44/45/41 0f 65` 与 `66 45/41 0f 69`（REX.R/REX.B 把目的地/源扩到 xmm8..xmm10）。

- `66 0f 68 /r` `punpckhbw xmm, xmm/m128`：两个操作数的**高 8 个字节**逐字节
  交错，各自的低半不参与。下降成 `<16 x i8>` 上的 `shufflevector`，掩码
  `{8,24,9,25,10,26,11,27,12,28,13,29,14,30,15,31}`。
- `66 0f 69 /r` `punpckhwd`：同一条交错，车道宽换成 16 位，掩码
  `{4,12,5,13,6,14,7,15}`。
- `66 0f 65 /r` `pcmpgtw`：逐字**带符号**比较，真则全 1 假则全 0，下降成
  `icmp sgt <8 x i16>` 再 `sext`。

实测（宿主 `gcc -O2` 探针，`/tmp/probe-hl/probe.c`、`probe2.c`）：A =
`10 11 .. 1f`、B = `a0 a1 .. af` 时 `punpckhbw` 得 `18 a8 19 a9 .. 1f af`、
`punpckhwd` 得字序列 `1918 a9a8 1b1a abaa 1d1c adac 1f1e afae`；`pcmpgtw` 对
`0007 ffff 8000 7fff 0001 0000 f000 0100` 与 `0007 0001 7fff 8000 ffff 0000
1000 ffff` 得 `0000 0000 0000 ffff ffff 0000 0000 ffff`——只有带符号解释成立
（`0xffff > 0x0001` 无符号为真、带符号为假），所以是 `sgt` 而不是 `ugt`。
三条的内存形式都把**非 16 字节对齐**的 m128 操作数打成 `#GP`（同探针里
`punpcklbw`、`punpckhqdq` 同样），因此本轮新增的三条都带对齐检查（`aligned = 1`，
与 §2.21/§2.22 同一规则）。同族更早的成员（`punpckl*`、`punpckh*dq`、四条既有
`cmp`）在对齐探针之前下降，仍传 0——改它们会连带改变现有 guest 的可观测行为，
不在本轮范围内。

不带 `0x66` 的同一字节是 MMX 的 `punpckhbw` / `punpckhwd` / `pcmpgtw`，本模型没有
MMX 寄存器堆，按名字拒绝（`#UD`）；`f2`/`f3` 在这三个字节上不拼任何指令，落回
调用方那条带地址与字节的通用错误。

**测试**：`src/x64/decode/sse_forms.c6` 钉编码与两条拒绝，
`src/x64/lower/sse_forms.c6` 钉 IR 形状（shufflevector 掩码、`icmp sgt <8 x i16>`、
对齐 trap），`tests/fixtures/ssepack.c` 的 `punpcklbw_r`、`punpckhbw_r/_m`、
`punpckhwd_r/_m`、`pcmpgtw_r/_m` 与宿主原生输出逐字节对比。

### 2.31 `0f 01 ee` / `0f 01 ef`：`rdpkru` / `wrpkru`（保护密钥寄存器）

来源是 `/usr/lib/chromium/chromium`：`.text` 里 `0xaa62097` 等 6 处
`0f 01 ee`，位于 `0xaa61fa0` 这个真函数内（`endbr64; push %rbp; …`，同函数先
`call pkey_alloc@plt` 再读 PKRU）。`objdump -d` 确认 `0f 01 ee` = `rdpkru`、
`0f 01 ef` = `wrpkru`、`0f 01 ea` = `(bad)`（不存在）。这是 Chrome 的 pkey
内存隔离路径，与 §2.10 的 `xend`/`xtest` 同一形状：**字节在活函数里，但被
程序自己的 CPUID 检查挡住**。

架构语义（Intel SDM `RDPKRU`/`WRPKRU`）：`PKRU` 是一个 32 位寄存器，
`ECX` 选寄存器组而**只有 0 有定义**（其他值 `#GP(0)`）；`rdpkru` 把 `PKRU` 写进
`EAX`（`EDX` 置 0），`wrpkru` 从 `EDX:EAX` 取新值。两条都要求 `CR4.PKE = 1`，
而内核只在 `CPUID.(EAX=7,ECX=0):ECX[bit 3] = OSPKE` 且 `EDX[bit 3] = PKU` 时才
置这一位；否则这两条编码是 `#UD`。Ring 3 可以直接执行它们（不需要特权），所以
真正决定可达性的是那份 CPUID 答案。

**本模型不报 PKU**，所以两条都是 `#UD`，证据有三处：
`src/x64/lower/m1.c6:321`（`case 7:` 返回 0）、
`src/x64/wasm/lower.c6:4754` 的 `wl_cpuid_value`（**没有 `case 7` 分支**，leaf 7
落到 4785 行的 `default: return 0`，而 `WL_CPUID_LEAVES`（4752）里确实列了 7）、
以及钉住它的 `tests/expected/cpuid.out` 第 3 行
`00000007: 00000000 00000000 00000000 00000000`（`src/x64/lower/tests.c6:91`
的 cpuid 测试同样断言 leaf 7 四个寄存器全 0）。

于是模型的答案是**具名解码 + reason 3 陷阱**，两条后端一致：

- 解码：`M_RDPKRU`（132）/`M_WRPKRU`（133），三个字节，`dst`/`src`/`aux` 全空
  —— `ECX` 是隐式的架构选择子，和 `cpuid` 的四个输出、`xgetbv` 的 `ECX` 同理，
  不是编码里的操作数。`0x66`/`0x67`/REX 被硬件忽略（通用前缀扫描吃掉、长度照加），
  `lock` 仍是「非可锁形式」错误，`f2`/`f3` 仍是「不支持的前缀」错误，而相邻的
  `0f 01 ea` **继续报 group-7 硬错误**（长度与字节照旧精确）。
- IR 链：`src/x64/lower/x87.c6` 里它们是**自己的 `case`**，发射
  `call @__x64_trap(rip, 3)` + `unreachable`，与 `ud2` 同一具身；不并进
  `M_RDTSC`、也不并进 `M_XEND`，更不给任何假值。
- direct 后端：`WD_ROWS` 里两行 `WD_TRAP_UD`（trap body 共享、助记符各自独立），
  所以它们永远不会成为 `wl_unsupported` 的拒绝项。

**刻意没有做的两件事**：不建模 PKRU 寄存器，也不伪造一个权利值。伪造
（`0xffffffff` 全拒绝或 `0` 全允许）会让一个跳过 CPUID 探测的客人相信它的写保护
生效了，那是静默错值；而 **soft-MMU 根本不用 protection key 做页保护**（页权限在
窗口表与 `--soft-mmu` 的地址翻译里，§6、§10），所以即便模型化了 PKRU 也不会真的
拦住任何一次写。**这条臂不可达的前提就是 §2.10 的 CPUID 不报 PKU**：谁要把
leaf 7 的 OSPKE/PKU 位置 1，就必须同时在这里补上 PKRU 寄存器与
`ECX != 0 → #GP(0)`（reason 5）的选择子检查，并把「数值语义正确但安全语义缺失」
这句话写进代码——不能只改 CPUID。

和 `xend`/`xtest` 一样，这两条**不进 `is_term`**：陷阱之后的指令仍然被发射，
`unreachable` 之后的死代码由优化器删除，LLVM 验证器接受（`tests/fixtures/group7.c`
的 xend 腿就是这个形状，`opt -passes=verify` 通过）。让提升停下来不是目的——
让 231 MB 的 `.text` 因为 6 个永不执行的字节整块丢掉才是，所以这里选的是
「精确解码 + 精确陷阱」。

**测试**：`src/x64/decode/group7.c6`（助记符、长度、前缀、无操作数、真实的
`0f 01 ee ba 02 00 00 00` 序列里第二条仍从第 4 字节开始、`0f 01 ea` 仍是 group-7
硬错误、`lock`/`f3` 两条前缀错误）；`src/x64/lower/group7.c6`（恰好一条 reason-3
trap 且带本指令地址、0 次 `load`/`store`、不碰 ECX 槽）；
`src/x64/wasm/module.c6`（两行覆盖存在、`WM_*` 与 `M_*` 取值相同、未被并到
`M_XEND`）；`tests/fixtures/pku.c`（`-DUSE_RDPKRU`/`-DUSE_WRPKRU`，
`tests/insns.sh` 用 `model_trap_check` 只钉提升侧：exit 132 + reason 3 + 客户地址；
原生侧在有/无 PKU 的机器上分别是 SIGILL 与真读值，故只记录不断言）；
`tests/fixtures/pku_gate.c`（`lifted_only` 性质腿：照 Chrome 的 CPUID gate 写，
断言 leaf 7 两位都是 0 因此**不进入** rdpkru 分支，退出码 0；rdpkru 的字节仍在
函数里，所以提升必须成功才谈得上这个退出码）；`tests/run.sh` 的
`d6_model_trap rdpkru/wrpkru/pku_gate` 把同样三条钉在 direct 后端上。

### 2.32 SSE2 的 pack 家族与字/双字车道算术（`66 0f 63/67/6b` + `fd/f9/fa`）

Chrome 停在 `66 0f 6b`（packssdw）之后，这一节把该组里**能产出数据**的六条一次建模完。
语义全部先在本机（AVX2，`/tmp/gt`）跑原生得到，再对照提升结果；`tests/fixtures/sse2pack.c`
就是这个真值表，14 条记录、寄存器形式与 `m128` 形式各一份，退出码 168。

| 编码 | 助记符 | 车道 | 数据规则（硬件实测） |
| --- | --- | --- | --- |
| `66 0f 6b /r` | packssdw | 4×i32 → 8×i16 | **有符号饱和**到 −32768..32767：`0x7fffffff`→`0x7fff`（截断会得 `0xffff`）、`0x80000000`→`0x8000`、`0xffff8000`→`0x8000` |
| `66 0f 67 /r` | packuswb | 8×i16 → 16×i8 | **带符号源、无符号目的**：钳到 0..255。`0x0100`→`0xff`、`0xffff`(=−1)→`0x00`、`0xff7f`(=−129)→`0x00`。按无符号读源会把 −1 当成 65535 截成 `0xff`，值就错了 |
| `66 0f 63 /r` | packsswb | 8×i16 → 16×i8 | 钳到 −128..127：`0xffff`→`0x80`、`0x8000`→`0x80`、`0x0100`→`0xff` |
| `66 0f fd /r` | paddw | 8×i16 | **回绕**不加饱和：`0x7fff+0x0001`=`0x8000` |
| `66 0f f9 /r` | psubw | 8×i16 | 回绕：`0x007f−0x8001`=`0x807e` |
| `66 0f fa /r` | psubd | 4×i32 | 回绕（此前已建模，本 fixture 补上真值） |

pack 的方向由硬件确认：ModRM.reg 目的地是**低半**的来源，r/m 操作数是**高半**的来源
（`packssdw %xmm1,%xmm0` 里 dword0 来自 xmm0、dword3 来自 xmm1）。两条源拼一半的做法在
IR 侧是 `shufflevector {n.., n..}`，在 direct 侧是 wasm 的窄化指令。

**为什么每条一个 id、一行 dispatch**：这六条的差别只在**数据**（饱和/回绕、半序、车道宽度），
合并进别的 case 不会报错、只会静默产出错字节。`SS_PACKSSDW..SS_PSUBW` = 160..164，与
`WS_PACKSSDW..WS_PSUBW` 逐值相等（`wl_view` 原样搬运 `sse_op`，见 §9.1）。direct 侧用到的
SIMD 窄化码是 `i8x16.narrow_i16x8_s` = `fd 65`、`i8x16.narrow_i16x8_u` = `fd 66`、
`i16x8.narrow_i32x4_s` = `fd 85 01`，均由 `clang-19 -msimd128` + `llvm-objdump` 读出。

**没有 0x66 的拼写**（`0f 63/65/67/68/69/6b/f9/fd`）是 MMX 同名指令，本模型没有 MMX 寄存器堆，
一律按名字拒绝（`src/x64/decode/sse.c6` 的 `mmx_refusal` 表）。`0f 6b` 之前落的是通用
「unsupported two-byte opcode」，现在按 `MMX packssdw` 拒绝——Chrome 停过的那六个字节仍会在这里
被点名，只是名字更准。

**测试**：`src/x64/decode/sse_forms.c6`（六条的 id/长度/操作数形状 + `m128` 形式 + 五条 MMX 拒绝）；
`src/x64/lower/sse_forms.c6`（饱和钳位的 IR 形状：界值、比较符号、窄化截断、拼半，
以及 pack 里不得出现车道加法）；`tests/fixtures/sse2pack.c` + `tests/insns.sh`（原生差分，
逐字节 stdout 相等）；`tests/run.sh` 的 `d2_case sse2pack`（direct 后端产物与原生 stdout 相等）。

### 2.33 `0f 13`：`movlps m64, xmm`（低半存储）

`0f 17`（`movhps m64, xmm`，§2.28 之前的半块搬移组）存的是源 XMM 的**高** 64 位，`0f 13`
是它的镜像：存**低** 64 位，其余什么都不写。Chrome 停在这条上（`0f 13 43 40`，
`objdump` 读作 `movlps %xmm0,0x40(%rbx)`）。

真值先在本机跑原生 ELF 得到（`tests/fixtures/movlps.c`，目的地 16 字节先灌 `0xee`，
`%xmm0` = `11..18 21..28`、`%xmm1` = `a1..a8 b1..b8`）：

| 编码 | 助记符 | 记录（存储后 16 字节） |
| --- | --- | --- |
| `0f 13 07` | movlps `%xmm0,(%rdi)` | `1112131415161718` + `eeeeeeeeeeeeeeee` |
| `0f 13 43 40` | movlps `%xmm0,0x40(%rbx)` | 同上（Chrome 的原字节） |
| `0f 13 87 80…` | movlps `%xmm0,0x80(%rdi)`（disp32） | 同上 |
| `41 0f 13 00` | movlps `%xmm0,(%r8)`（REX.B） | 同上 |
| `0f 13 46 03` | movlps `%xmm0,0x3(%rsi)`（**未对齐** m64） | 同上：不 #GP |
| `0f 13 0f` | movlps `%xmm1,(%rdi)` | `a1a2a3a4a5a6a7a8` + `ee…` |
| `0f 17 07` | movhps `%xmm0,(%rdi)`（对照） | `2122232425262728` + `ee…` |

三条规则因此被钉住：**写哪一半**（低半，取 `trunc i128 → i64`；`lshr i128, 64` 是 `0f 17`）、
**写多少**（正好 8 字节，16 字节 store 会把后 8 个 `0xee` 抹掉）、**对齐**（`movlps` 不是对齐搬移，
`+3` 的 m64 不 fault）。

**`0f 13` 的 mod=3 不是「寄存器形式」**：本机实测 `0f 13 c1` 与 `0f 17 c1` 都是 `#UD`（SIGILL，退出 132），
Intel SDM 对 `0F 13 /r` 也只列 `m64, xmm1`。所以解码器按名字拒绝它
（`0f 13 with a register operand is #UD on hardware`），和 `0f 17` 的处理一致——这不是本模型的
subset 缺口，是硬件事实。

**id**：`SS_MOVLPS_ST = 165` / `WS_MOVLPS_ST = 165`（逐值相等，`wm_view` 原样搬运 `sse_op`）。
不与 `SS_MOVHPS_ST = 22` 合并：两条编码只差「哪半」，合并后不会报错、只会静默写错 8 字节。

**测试**：`src/x64/decode/sse_forms.c6`（disp8/disp32/REX.B/reg 字段选源 + mod=3 具名拒绝）；
`src/x64/lower/sse_forms.c6`（必须是 `trunc i128 → i64`，且不得出现 `lshr i128`）；
`src/x64/wasm/module.c6`（两个 id 与解码器一致且互不相等）；`tests/fixtures/movlps.c` +
`tests/insns.sh`（原生差分逐字节）；`tests/run.sh` 的 `d2_case movlps`（direct 后端，退出码 68）。

### 2.34 `9c` / `9d`：`pushf` / `popf`（RFLAGS 镜像进出栈）

`9c` 把 RFLAGS 压栈，`9d` 从栈上读回。两条都没有编码操作数，所以解码器只填
`dst.size` = **栈槽宽度**：默认 8（64 位模式下不存在 32 位 push），`0x66` 下 2。
REX.W 与 `0x66` 的先后由既有的前缀循环决定（legacy 前缀会把已见到的 REX 作废），
各条拼写的 rsp 步进在本机原生 ELF 上实测：

| 编码 | 助记符 | 实测 rsp 步进 |
| --- | --- | --- |
| `9c` | pushfq | 8 |
| `9d` | popfq | 8 |
| `66 9c` | pushfw | 2 |
| `66 9d` | popfw | 2 |
| `48 9c` | pushfq（REX.W 冗余） | 8 |
| `48 9d` | popfq（REX.W 冗余） | 8 |
| `66 48 9c` | pushfq（REX.W 在后，胜出） | 8 |
| `48 66 9c` | pushfw（REX 在 legacy 前缀前是死的） | 2 |

#### pushf：镜像 = 模型 flag 字 + bit 1

模型把六个 flag 存在**真实 RFLAGS 位位置**上的一个字里（`x64.types.FlagBit`：
CF=0、PF=2、ZF=6、SF=7、DF=10、OF=11，掩码 `0xcc5`），所以 push 出去的值就是
这个字**或上 bit 1**——硬件把 bit 1 钉死为 1，且**不可清除**（实测：`popf` 的
操作数里 bit 1 为 0 时，再 `pushf` 读回来 bit 1 仍是 1）。

未建模的位一律读 0：AF(4)、TF(8)、IOPL(12/13)、NT(14)、AC(18)、ID(21)。IF(9)
读的是**入口字**的值——IR 链的入口字是 `0x202`（§3），因此 `pushf` 的镜像里
IF 读 1；direct 后端的入口字是 `0x002`，因此读 0。这个差异**与 pushf/popf 无关**
（是两侧入口 flag 字的历史差异）：`tests/fixtures/pushf.c` 的比较掩码把 bit 9
排除在外，`pushf_model.c` 则以各自入口字为基准断言"其余位不变"，所以两条腿在
两个后端上都成立。要让两个后端在 `pushf` 的镜像上逐位相同，得先统一入口字，
那是另一件事。

本机原生（`gcc -O1` 静态 ELF，用户态 CPL3）实测的镜像：

| 情形 | 原生镜像 | 掩码 `0xcc7` 后 |
| --- | --- | --- |
| 静止（`cld; xor %eax,%eax`） | `0x0000000000000206` | `0x046` |
| `add $1,$1`（结果 2） | `0x0000000000000202` | `0x002` |
| `add $-1,$1`（结果 0，带进位） | `0x0000000000000257` | `0x047` |
| `cmp INT64_MIN,-1`（OF+SF） | `0x0000000000000293` | `0x083` |
| `cmp 0,0`（ZF+PF） | `0x0000000000000246` | `0x046` |
| `stc` | `0x0000000000000203` | `0x003` |
| `shl $1`（`0x8000…0`） | CF+PF+ZF+OF | `0x847` |

静止时置位的位是 **9、2、1**：IF、PF、bit 1。AF 在 `add $-1,$1` 和
`cmp INT64_MIN,-1` 上是 1（`0x257`、`0x293`），但模型不建模 AF，所以那些位在
lifted 侧读 0——这是**已知且已文档化**的差异，fixture 的比较掩码把 AF 排除。

#### popf：只回写被建模的六位，其余**静默忽略**

`popf` 从栈上读镜像，只把六个被建模的位写回 flag 字：`0xcc5` =
CF|PF|ZF|SF|DF|OF。其余位保持原值（因此未建模的那些读 0），**不是具名陷阱**：
`pushf; …; popf` 是真实程序里的日常序列，为不可建模的位陷阱会把整个程序打死，
而忽略它是无害的——子集里没有任何指令读 AF/TF/IOPL。

**这里修掉了一个真 bug（实测证明，不是猜）**：IR 链原来的掩码是 `0x8d5` =
CF|PF|**AF**|ZF|SF|OF ——它写了一个没人建模的位（AF），却漏掉了 **DF**，唯一被
建模的控制位。后果是 `std; pushf; cld; popf` 之后 DF 仍然是 0，而硬件会恢复它
（实测 `in=0x602 → out=0x602`，DF=1）；direct 后端的 `wl_popf` 本来就按 bit 10
恢复 DF。掩码改为 `0xcc5` 后两侧与硬件一致，`tests/fixtures/pushf.c` 的 `df_rt` /
`rt_xor_df` / `rt_set_df` / `rtw_set_df` / `rt_set_all` 记录钉住这条回归。

**原生实测：popf 在 CPL3 到底能写哪些位**（逐位 pop → push → 比对）：

| 位 | 名称 | popf 能写吗 |
| --- | --- | --- |
| 0 | CF | **是** |
| 1 | （保留） | 否：恒为 1，清不掉 |
| 2 | PF | **是** |
| 3 / 5 / 15 | 保留 | 否：恒为 0 |
| 4 | AF | **是** |
| 6 | ZF | **是** |
| 7 | SF | **是** |
| 8 | TF | **是**：写入 1 后进程立刻 SIGTRAP（`pushf_model.c` 的原生腿就是退出 133） |
| 9 | IF | 否：CPL3 忽略，读回仍是 1 |
| 10 | DF | **是** |
| 11 | OF | **是** |
| 12/13 | IOPL | 否：CPL3 忽略 |
| 14 | NT | **是** |
| 16 / 17 | RF / VM | 否：忽略 |
| 18 | AC | **是**：写入 1 后下一条未对齐访问 SIGBUS |
| 19 / 20 | VIF / VIP | 否：忽略 |
| 21 | ID | 否：恒为 1（CPU 支持 CPUID） |
| 22–31、32–63 | 保留 / 高半 | 否：恒为 0 |

所以"CPL3 下硬件忽略 TF"这句话是**错的**——单步调试正是靠 `popf` 写 TF。
硬件真正忽略的是 IF、IOPL、RF、VM、VIF、VIP；AF/TF/NT/AC 都是可写的。本模型对
这六位没有状态，于是选择**静默忽略**（而非具名陷阱），并由
`tests/fixtures/pushf_model.c` 把"不陷阱、六位照写、其余不变"钉成契约。

**测试**：`tests/fixtures/pushf.c` + `tests/insns.sh` 的 `differential pushf`
（原生 vs IR 链逐字节 stdout：`lazy_*` 惰性 flags 落地、`rt_*`/`df_rt` 往返、
6 条 rsp 步进记录）；`tests/fixtures/pushf_model.c` + `lifted_only pushfmodel`
（未建模位的契约；lifted-only 因为原生腿会 SIGTRAP）；direct 后端用
`--backend=direct` + `tests/direct_host.mjs` 跑同一 fixture 与原生逐字节比对。
### 2.35 SSE2 的饱和加减八条（`66 0f d8/d9/dc/dd` + `e8/e9/ec/ed`）

Chrome 链剩下的最大一块纯数据缺口：光 `66 0f d9`（psubusw）在普查里就 17,270 条，八条合计
29,922 条（`scripts/x64-census/gap-tables.txt` 的 legacy SSE 行；VEX 形另算、不归本节）。
八条的内容只有一个词：**饱和**。同样两个操作数，§2.32 的 `paddw`/`psubw` 回绕，这里钳住——
`0x7fff + 0x0001` 在那边是 `0x8000`，在这边是 `0x7fff`。

真值先在本机（AVX2，`/tmp/gt`）跑原生 ELF 得到，`tests/fixtures/ssetsat.c` 就是那张表：
八个家族 × 5 条记录（X/Y 两序、P/Q 两序、`(%rdi)` 内存形且 `%xmm1` 先灌 `0xdeadc0de`），
共 40 行，退出码 250。操作数是可辨识的非零值：

```
X = 00 01 7f 80 ff fe 01 81 8f 90 10 00 7f ff 00 80
Y = ff 01 01 7f 80 ff fe 01 81 90 0f ff 7f 00 80 01
P = 7f 80 ff 01  ×4        Q = 01 80 80 7f  ×4      （车道按小端读：P 的 word0 = 0x807f）
```

| 编码 | 助记符 | 车道 | 钳位 | 决定性真值（硬件实测，括号里是「不钳位会得」） |
| --- | --- | --- | --- | --- |
| `66 0f d8 /r` | psubusb | 16×u8 | 0..255 | `P−Q` byte3 `0x01−0x7f`=`0x00`（回绕 `0x82`）；`X−Y` byte0 `0x00−0xff`=`0x00`（`0x01`） |
| `66 0f d9 /r` | psubusw | 8×u16 | 0..65535 | `Q−P` word0 `0x8001−0x807f`=`0x0000`（回绕 `0xff82`）；word1 `0x7f80−0x01ff`=`0x7d81`（不钳、原样出） |
| `66 0f dc /r` | paddusb | 16×u8 | 0..255 | `P+Q` byte1 `0x80+0x80`=`0xff`（回绕 `0x00`）；byte3 `0x01+0x7f`=`0x80`（不到界，原样） |
| `66 0f dd /r` | paddusw | 8×u16 | 0..65535 | `P+Q` word0 `0x807f+0x8001`=`0xffff`（回绕 `0x0080`）；word1 `0x01ff+0x7f80`=`0x817f` |
| `66 0f e8 /r` | psubsb | 16×i8 | −128..127 | `Q−P` byte2 `0x80−0xff`=`0x81`(=−127)；`P−Q` byte3 `0x01−0x7f`=`0x82`(=−126)，都不到界 |
| `66 0f e9 /r` | psubsw | 8×i16 | −32768..32767 | `Q−P` word0 `0x8001−0x807f`=`0xff82`(=−126)；`P−Q` word1 `0x01ff−0x7f80`=`0x827f` |
| `66 0f ec /r` | paddsb | 16×i8 | −128..127 | `P+Q` byte0 `0x7f+0x01`=`0x7f`（回绕 `0x80`）；byte1 `0x80+0x80`=`0x80`(=−128，回绕 `0x00`) |
| `66 0f ed /r` | paddsw | 8×i16 | −32768..32767 | `P+Q` word0 `0x807f+0x8001`=`0x8000`(=−32768，回绕 `0x0080`)；word1 `0x01ff+0x7f80`=`0x7fff` |

三条规则被这张表钉死：**往哪边钳**由前缀字节决定（`d8/d9/dc/dd` 无符号、`e8/e9/ec/ed` 有符号，
同一个 `0x80+0x80` 在 `paddusb` 是 `0xff`、在 `paddsb` 是 `0x80`）；**两个方向都要钳**（上界见
`paddsb`，下界见 `psubusb`，所以每个家族都跑 X/Y 与 P/Q 两个顺序）；**内存形是 `m128` 对齐形**——
`-DMISALIGNED_PSUBUSW` 那条腿把 `(%rdi)` 挪到 8 mod 16 的地址，原生直接吃 `#GP(0)`（退出 139、
stdout 0 字节），提升后是 `reason 6 (misaligned SSE memory operand)`、退出 132，与 §2.13、§2.32
同一条规则。

**id**：`SS_PSUBUSB..SS_PADDSW` = 166..173，`WS_*` 逐值相等（`wm_view` 原样搬运 `sse_op`，见 §9.1）。
八条各有各的 id，一条也不并进 `paddw`/`psubw`：那会把饱和静默丢掉、数字看着仍然像样。
IR 侧（`sse_sat_bin`）把每条加宽一倍做**不会溢出**的加减，再用**带符号**比较钳上界/下界、
截窄回目的车道——无符号族里也用带符号比较是必须的：借位的结果在加宽后是负数，
用无符号比较会被绕回范围内。direct 侧一条 x86 指令对一条 wasm 指令，因为 wasm 本来就有饱和车道算术：
`i8x16.sub_sat_u`=`fd 73`、`i8x16.add_sat_u`=`fd 70`、`i8x16.sub_sat_s`=`fd 72`、
`i8x16.add_sat_s`=`fd 6f`、`i16x8.sub_sat_u`=`fd 93`、`i16x8.add_sat_u`=`fd 90`、
`i16x8.sub_sat_s`=`fd 92`、`i16x8.add_sat_s`=`fd 8f`（编号由 Node 的 V8 在每个码点上报的
助记符确认，行为由 `tests/fixtures/ssetsat.c` 的三方比对确认）。i32x4/i64x2 没有饱和车道算术，
本节也不需要它们。

**没有 0x66 的拼写**（`0f d8/d9/dc/dd/e8/e9/ec/ed`）是 MMX 同名指令，本模型没有 MMX 寄存器堆，
一律按名字拒绝（`src/x64/decode/sse.c6` 的 `mmx_refusal` 表，八条逐一点名）。`f3`/`f2` 的拼写在
这些字节上不表示任何指令，保留调用方的通用错误。

**测试**：`src/x64/decode/sse_forms.c6`（八条的 id/长度/操作数形状、`m128` 形式、REX、以及
`0f d8` 等的具名 MMX 拒绝）；`src/x64/wasm/module.c6`（八个 id 与解码器一致、且不与回绕的
`paddb/paddw/psubb/psubw` 同值）；`tests/fixtures/ssetsat.c` + `tests/insns.sh` 的
`differential ssetsat`（原生差分逐字节 40 行 + 退出码）与 `trap_check ssetsat_mis … 139 6`；
`tests/run.sh` 的 `d2_case ssetsat ssetsat 250`（direct 后端产物与原生 stdout 相等）。

### 2.36 SSE2/SSSE3/SSE4.1 的整数乘加八条（`66 0f d5/e4/e5/f5/f6` + `0f 38 04/0b/40`）

Chrome 链上第二大的一块纯数据缺口，比 §2.35 还大一倍：八条合计 64,779 条，其中
`pmaddwd` 20,060、`pmullw` 5,907、`psadbw` 5,553、`pmaddubsw` 3,966、`pmulld` 2,938
（`scripts/x64-census/gap-tables.txt` 的 legacy SSE 行；VEX 形是另一个 worker 的地盘，
不计入本节）。

这八条都叫「乘」，但没有两条可以合并：区别在于**取积的哪一半**、**按什么符号扩宽**、
**车道多宽**、以及**是否跨车道求和**。八条全部是真值先行，`tests/fixtures/sse2mul.c`
是那张表：A/B（word 极值对）、X/Y（正负混合）、U/V（`pmaddubsw` 的非交换对）、
M/N（dword 极值对），每条指令 5 个记录（两序 + `(%rdi)` 内存形且 `%xmm1` 先灌
`0xdeadbeef`），共 40 行，退出码 236。助记符逐条用 `objdump -d` 核对过——`66 0f 38 0b`
离 SSSE3 的水平加组（`0x01 phaddw` … `0x07 phsubsw`）只差一个字节，不能凭表认。

A 的 word 车道是 `0001 ffff 8000 7fff 0100 ff00 1234 abcd`，B 是
`7fff 0001 8000 ffff ffff 0100 abcd 1234`。同一对车道，三种取半法给三个不同答案：

| 编码 | 助记符 | A/B 原生真值（前 4 个 word） | 钉住的规则 |
|---|---|---|---|
| `66 0f d5` | pmullw | `ff7f ffff 0000 0180` | 取积的**低** 16 位：`0x7fff*0xffff` 得 `0x8001` |
| `66 0f e5` | pmulhw | `0000 ffff 0040 ffff` | 取**有符号**积的高 16 位：`0xffff` 当 -1，故得 `0xffff` |
| `66 0f e4` | pmulhuw | `0000 0000 0040 fe7f` | 取**无符号**积的高 16 位：同一个 `0xffff` 当 65535，故得 `0x0000` |
| `66 0f f5` | pmaddwd | `fe7f0000 0180ff3f 00fffeff 489f06f4` | 两个 word 积**相加**成一个 dword：车道 0 是 `1*32767 + (-1)*1 = 32766` |
| `66 0f f6` | psadbw | `7b03000000000000 0c03000000000000` | **水平**：8 个字节绝对差求和进一个 qword，另一个 qword 同理，高 6 字节清零 |
| `66 0f 38 04` | pmaddubsw | `ff7f 7fff 0081 8080` | 第一操作数**无符号**、第二**有符号**，配对求和后饱和到 ±32767 |
| `66 0f 38 0b` | pmulhrsw | `0100 0000 0080 ffff` | `(a*b + 0x4000) >> 15`，取低 16 位，**不饱和** |
| `66 0f 38 40` | pmulld | `02000000 01000080 00000000 01000080` | dword 车道的低 32 位：同一对字节下 `pmullw` 给 `0000`，这里给 `00000002` |

三条最容易做错、也全部由真值钉死的规则：

1. **`pmulhrsw` 不饱和。** `0x8000 * 0x8000 = 2^30`，`(2^30 + 0x4000) >> 15 = 0x8000`——
   硬件把这个值原样留在 word 车道上（原生 `pmulhrsw_ab:01000000**0080**ffff…`）。
   wasm SIMD 有 `i16x8.q15mulr_sat_s`，算术完全相同但它**饱和**，同一车道给 `0x7fff`
   （direct 后端第一版就是这样，被三方比对逐字节抓出来：`0080` vs `ff7f`）。
   正确做法是逐半用 `extmul` 在 32 位车道里加偏置再算术右移，最后用**字节 gather**
   取每车道低两字节——gather 不钳位，narrow 会。
2. **`pmaddubsw` 非交换。** 第一操作数无符号、第二有符号，所以 `_uv` 与 `_vu` 故意
   给不同字节（车道 0：`0x7fff` vs `0x017e`）。wasm 的 `extmul` 只有全 signed 或
   全 unsigned 两种，因此两个操作数要**分别**扩宽（`extend_low/high_i8x16_u` 与
   `_s`）再在 word 车道相乘；乘积本身精确（`255*127 = 32385`、`255*(-128) = -32640`
   都在 i16 内），唯一会溢出的是配对求和，而那正是硬件饱和的地方——`i16x8.add_sat_s`。
3. **`psadbw` 是水平的，且写两个车道。** 八条里唯一输入字节、输出两个 qword 的一条。
   配对求和不能跨 qword 边界，否则两个 qword 的内容会互换；direct 后端把四个 dword
   先 zip 成 `[0,2,1,3]` 再扩宽相加，就是为了让 0+1 落在车道 0、2+3 落在车道 1。

解码侧：八条各占一个 `SseOp`，id 追加在 `SS_PMULLW = 174 … SS_PMULLD = 181`
（§2.35 的 166-173 之后），不得重排。`0f d5/e4/e5/f5/f6` 的**无 66 形**是同名 MMX
指令，模型没有 MMX 寄存器堆，因此保留**具名**拒绝
（`0f d5 without 66 is the MMX pmullw (#UD: no MMX file in this model)`）；
`0f 38` 三条没有无前缀形，`0f 38` 本身仍走 caller 的通用拒绝。

direct 后端的码点（V8 探针逐条报名字确认）：`pmullw` = `i16x8.mul`（`fd 95 01`）、
`pmulld` = `i32x4.mul`（`fd b5 01`）、`pmaddwd` = `i32x4.dot_i16x8_s`（`fd ba 01`，
一条就够，分组正是编码的定义）、`pmulhuw`/`pmulhw` = 两个 `extmul` + 移位 + `narrow`
（`fd bc/bd/be/bf`、`fd a8/aa`、`fd 85/86`）、`pmaddubsw` = 两对 `extend` + `mul` +
字节 shuffle + `add_sat_s`、`pmulhrsw` = 两个 `extmul` + `i32x4.add` + `shr_s` + 字节
gather、`psadbw` = `sub_sat_u` ×2 + `max_u` + 两轮 `extadd_pairwise` + zip + `extend`
+ `i64x2.add`。IR 侧则全部是纯 IR（加宽 → 乘 → 带符号钳位 → 截窄），不引入 intrinsic。

八条的 m128 都是**对齐**形：`-DMISALIGNED_PMULLW` / `-DMISALIGNED_PMULLD` /
`-DMISALIGNED_PMADDUBSW` 三条腿各让一条指令访问 8 mod 16 地址，原生一律 `#GP(0)`
（状态 139、stdout 空），提升侧必须在同一处停下并给 reason 6。

回归：`tests/insns.sh` 的 `differential sse2mul`（40 条逐字节 + 退出码 236）与
`sse2mul_mis_w` / `sse2mul_mis_d` / `sse2mul_mis_ubsw` 三条 `trap_check`，
`tests/run.sh` 的 `d2_case … sse2mul 236`，以及 `src/x64/wasm/module.c6` 里
「八条 id 与解码器逐值一致且两两不相等」的 in-tree test。

## 3. flags

在**指令宽度**（i8/i16/i32/i64）上计算，然后合并进 `rflags`：16 位形式的
进位取自 bit 15（`icmp ult i16`），`SF` 是 bit 15（`icmp slt i16`），`PF` 仍取
结果低字节，与硬件一致：

```
加法:  zf = (r == 0)  sf = (r <s 0)  cf = (r <u a)  of = ((a^r) & (b^r)) <s 0
减法:  zf = (r == 0)  sf = (r <s 0)  cf = (a <u b)  of = ((a^b) & (a^r)) <s 0
逻辑:  zf/sf 同上，cf = 0，of = 0
PF:    低字节 1 的个数为偶数（llvm.ctpop.i8 + icmp eq 0）
合并:  rflags = (rflags & ~(CF|PF|ZF|SF|OF)) | 新位   （inc/dec 保留 CF）
```

`adc`/`sbb` 的进位不能照抄单次加减那一行：它要带上 CF 输入，而 `i64` 没有
W+1 位类型可用。实现把它拆成**两次 W 位运算**，再把两个进位相或——两个进位
都只是上面的普通进位/借位判断，所以 CF 的语义仍是「这次加减有没有进位」：

```
adc:  t = a + b        r = t + CF      cf = (t <u a) | (r <u t)
sbb:  d = a - b        r = d - CF      cf = (a <u b) | (d <u CF)
```

ZF/SF/PF 取最终结果 `r`；OF 仍用上面的加法/减法公式，但代入的是**原始** `b`
（不是 `b + CF`）——那正是 Intel 对 `adc`/`sbb` 定义的三操作数溢出（OF 表示
`a ± b ± CF` 的有符号结果放不进 W 位），`tests/fixtures/accimm.c` 对 8/16/32/64
位、CF 输入 0 和 1 全部用 `setcc` 与硬件对比。旧 CF 必须在写回 flags **之前**
从 `rflags` 读出，否则读到的是本次运算刚写进去的进位。

`cmp`/`test` 只更新 flags，不写回；`not`/`xchg`/`bswap` 与整个 `0x98`/`0x99`
家族（`cwde`/`cdqe`/`cbw`、`cdq`/`cqo`/`cwd`）不改 flags（`tests/fixtures/cdqo.c`
在每条指令前后各取一次 CF/PF/ZF/SF/OF，原生运行的 `flagdiff` 记录必须是 0）；
`div`/`idiv` 不定义 flags，M1 的实现保持 rflags 原值。

`bt`/`bts`/`btr`/`btc` 是**只写 CF** 的一条：
`rflags = (rflags & ~1) | (bit ? 1 : 0)`，`ZF/SF/OF/PF` 一个位都不动
（§2.11）。`src/x64/machine.c6` 的 `flags_set_cf` 是唯一的 CF-only 提交
路径，加锁形式也用它，CF 来自 `atomicrmw` 的旧值。

`bsf`/`bsr` 是**只写 ZF** 的一条：`rflags = (rflags & ~64) | (ZF ? 64 : 0)`，
`SF/CF/OF/PF` 一个位都不动。Intel 对这四个位只说 undefined，保留旧值是本实现的
确定性选择（不是架构契约），`src/x64/machine.c6` 的 `flags_set_zf` 是唯一的 ZF-only
提交路径。`tzcnt`/`lzcnt`（`f3 0f bc`/`f3 0f bd`）**不是** ZF-only：它们走通用的
五 flag 提交（`flags_commit`，掩码 `-2246`），`CF`=源为零、`ZF`=结果为零、
`SF`/`OF`/`PF` 清零（§2.2 的 `tzcnt`/`lzcnt` 行）。

DF 是唯一被建模的**控制位**：`cld`/`std` 改它（§2.8），字符串指令读它。
其余控制位（IF/TF/IOPL……）仍从入口值 `0x202` 继承，因为子集里没有指令读它们；
`lahf`/`sahf` 被拒绝而不是伪造。`pushf`/`popf` 已建模（§2.34）：`pushf` 压出的是
这个字**或上 bit 1**，`popf` 只写回 `0xcc5`（CF|PF|ZF|SF|DF|OF），未建模的位
（AF/TF/IF/IOPL/NT/AC/ID）在镜像里读 0 或继承入口字，写入则**静默忽略**。

`cmpxchg` 的 flags 是 `累加器 - temp` 的**减法**结果（`temp` 是目的操作数的
原值），与 `cmp` 共用同一段发射代码：相等时差值 0，于是 ZF=1、CF=0、SF=0、
OF=0、PF=1；不相等时的位由真实差值决定。CMOVcc/jcc 跟在 `cmpxchg` 后面读到
的就是这些位，不是上一次算术留下的旧值。`ZF` 也可以看成「比较成功」，两种
定义在架构上等价，实现从差值取（锁定的内存形式则直接用 `cmpxchg` 的成功位，
两者一致）。

### 3.1 MUL/IMUL 与 INC/DEC 的边界

- `MUL`/`IMUL` 在 Intel 上只定义 `CF`/`OF`；实现也计算 `SF/ZF/PF`（由低 W 位
  结果推出）以便输出确定，但这些位**不是架构契约**，客户机不应依赖；
- `inc/dec`：解码器支持 `0xFE /0,/1`（`r/m8` 字节形式，`REX.W` 不会加宽）与
  `0xFF /0,/1`（`r/m16/32/64`：`0x66` 选 16 位，`REX.W` 选 64 位）。`OF` 按 Intel 定义计算——`inc`
  当且仅当 W 位结果等于该宽度的有符号最小值（操作数原本是 `INT_MAX`，加一回绕
  到 `INT_MIN`）时为 1；`dec` 当且仅当 W 位源等于有符号最小值（`INT_MIN` 减一
  回绕到 `INT_MAX`）时为 1。`ZF/SF/PF` 按结果计算，`CF` 保持不变。
  `tests/fixtures/insns.c` 的 `incdec` 差分记录在真实 `inc/dec` 之后用 `seto`
  取 `OF`，钉住 8/32/64 位的 `INT_MAX`/`INT_MIN` 环绕和 `dec 0` 反例（旧近似
  会在 `inc 0x7f`/`inc INT_MAX`、`dec 0` 上给出相反的 `OF`）；`incdec8` 再把
  四个字节边界的结果与 `OF` 位单独打包；
- `AF` 不建模。

### 3.2 移位

- 计数先掩码：W=8 用 `0x3f`，W=1/2/4 用 `0x1f`；
- **掩码后计数为 0**：不改任何 flag（实现保存并恢复整份 rflags），但目标仍被
  写回；对 32 位寄存器来说，这次写回仍然清零高 32 位（硬件行为）；
- `CF`：计数在 `1..W` 时是最后移出的那一位；计数大于 W 时 Intel 未定义，
  实现给出的值不作为契约；
- `OF`：只有计数为 1 时有架构定义（`shl` 为结果 MSB XOR CF，`shr` 为原操作数
  MSB，`sar` 为 0）；计数大于 1 时 Intel 未定义，实现输出确定值但不承诺；
- `SF/ZF/PF` 按移位结果计算。
- `shld`/`shrd`（§2.15）：掩码与 count 0 的规则同上；`CF` 是最后移出的位
  （`shld` 为原目标 bit `W-n`，`shrd` 为原目标 bit `n-1`）；`OF` 只在计数为 1
  时有定义（`shld` = 结果 MSB XOR CF，`shrd` = 原目标 MSB），其余计数实现写 0
  但不承诺；16 位操作数在掩码后计数大于 W 时 Intel 未定义。
- `rol`/`ror`：结果按 W 掩码后重组，`CF` 是最后移出的位（`rol` 取结果 bit 0，
  `ror` 取结果 bit W-1）；`OF` 只在计数为 1 时有定义（`rol`: 结果 MSB XOR CF，
  `ror`: 结果 MSB XOR 结果 bit W-2），其余计数输出确定值但不算契约。掩码后计数
  为 0 时与 `shl`/`shr` 一样保留整份 `rflags`。

**AF 不建模**，IF/TF/IOPL 等控制位从入口值（`0x202`）继承：子集里没有任何
指令读它们，`lahf`/`pushf` 被拒绝而不是伪造。DF 是例外：它被 `cld`/`std` 维护
并被字符串指令读取（§2.8）。

## 4. 条件码

| cc | 指令 | 条件 |
| --- | --- | --- |
| 0/1 | `o`/`no` | `OF` / `!OF` |
| 2/3 | `b`/`ae` | `CF` / `!CF` |
| 4/5 | `e`/`ne` | `ZF` / `!ZF` |
| 6/7 | `be`/`a` | `CF|ZF` / `!(CF|ZF)` |
| 8/9 | `s`/`ns` | `SF` / `!SF` |
| 10/11 | `p`/`np` | `PF` / `!PF` |
| 12/13 | `l`/`ge` | `SF!=OF` / `SF==OF` |
| 14/15 | `le`/`g` | `ZF|(SF!=OF)` / `!ZF&(SF==OF)` |

`jcc`、`setcc`、`cmovcc` 共用同一套读取逻辑（`lower/int.c6` 的 `jcc_cond`），不会
出现三种条件实现漂移。`tests/fixtures/jcc.c` 对 16 个 cc 逐一用三种形式
（16 条 `setcc`、16 条真实分支、16 条 `cmovcc`）跑同一组操作数，覆盖相等、
有符号大小、`INT64_MIN-1` 与 `INT64_MAX-(-1)` 的溢出边界、无符号借位/进位
和 PF 奇偶，并与真实 CPU 逐字节对比。它钉住了两个曾经的实现错误：
cc=15（`g`/`nle`）算成了 `!(ZF & (SF==OF)) = !ZF || (SF!=OF)`（负差值上
`jg`/`setg`/`cmovg` 会误触发），cc=11（`np`）直接返回了 `PF` 而不是 `!PF`。

## 5. 调用与栈

- `call` 先把 `rsp -= 8`，把「下一条指令的地址」（`insn.addr + insn.len`，包含
  全部前缀字节）写到 `[rsp]`，并在 `%x64.state` 的成员 11 记录本帧应返回的
  地址；`ret` 从 `[rsp]` 读回该值、`rsp += 8`、与成员 11 核对后恢复调用点；
  `ret imm16` 在弹出返回地址后再额外加 `imm16`；
- 宿主进入 `@_start` 时没有客户机调用帧（成员 11 = 0，`[rsp]` 是 argc），只有
  这一帧跳过检查。检查只在**函数符号入口**执行：直接调用、间接调用到符号
  入口、init/fini/IFUNC resolver 的调用点都会先把 `%st.rip` 设为该地址；跳到
  函数中间的基本块是函数内跳转，不压新返回地址，也不重跑入口检查。入口检查
  拒绝两种不可能由 `call` 产生的帧：`%rsp` 未按 8 字节对齐（reason 7），或
  `[rsp]` 与调用点记录的返回地址不一致（reason 8）。它不强制
  `%rsp % 16 == 8`：GCC 对不需要 16 字节对齐的 static callee 会降低首选栈
  边界，真实 Linux 二进制的函数入口既可能是 8 也可能是 0 mod 16，两者都是
  合法的调用结果；
- 因此读返回地址的代码、`__builtin_return_address`、依赖栈布局的 thunk 和
  栈回溯现在与硬件一致。尾调（`jmp`/`jmp *`）不压新的返回地址，成员 11 保持
  外层调用者的值；
- 被调用函数通过 `%st` 共享寄存器状态；SysV 参数寄存器（rdi/rsi/rdx/rcx/r8/r9）
  和返回值（rax）就是客户机自己的寄存器，因此普通函数调用是忠实的；
- `@_start` 是导出入口：`define i64 @_start() #0`，返回客户机 `rax`，并带
  `attributes #0 = { "stackrealign" }`。宿主可以不带调用帧直接进入它，native
  入口（`-Wl,-e,_start`）的 `rsp` 因此不满足 SysV 的 8 mod 16 约定；
  `stackrealign` 让 LLVM 在入口先重整栈。wasm32 没有这个入口约定，属性无害；
- `rsp` 初值 = 栈窗口基址 + 64 KiB；`rflags` 初值 `0x202`；GPR 初值全零；
  FS/GS 段基址初值 0（与 Linux 进程入口一致，`arch_prctl` 之前没有 TLS）；
- `rcx`/`r11` 被 `syscall` 破坏这件事仍未写回 `%st`（§7）。

## 6. 内存模型

客户机地址是 i64；M1 映射四个窗口，M2 追加模块窗口与 `@x64_rt`（§12.1）：

| 窗口 | 基址 | 大小 | 用途 |
| --- | --- | --- | --- |
| image（模块 0） | `ET_EXEC` 基址或 `0x10000000` | `image_size` ≤ 16 MiB | 主程序 |
| module（id 1..n） | `0x10000000 + id * 0x01000000` | `image_size` ≤ 16 MiB | DSO |
| stack | `0x7fffff010000` | 8 MiB（`0x800000`） | guest `rsp` |
| heap | `0x4000000` | 4 MiB（`0x400000`） | `brk` |
| mmap | `0x5000000` | 16 MiB（`0x1000000`） | `mmap` 匿名映射 |
| rt | `0x6000000` | 64 KiB（`0x10000`） | `dlerror` 缓冲、trampoline 地址 |

- 每个模块一个映像窗口：`[base, base + image_size)`，`image_size` 是该模块全部
  `PT_LOAD` 的并集按 4 KiB 向上取整后的跨度；内容由 `@x64_load_image()` 逐模块
  从 `@x64_img_*` 常量 `memcpy` 进来，bss 部分保持零；
- stack/heap/mmap/rt 与全部模块窗口由模块零初始化；`brk` 只动 heap 窗口，
  `mmap` 只动 mmap 窗口；
- `@x64_addr(addr, width)` 的检查顺序是**模块 0 → 模块 1..n（id 升序）→ stack
  → heap → mmap → rt**。每个窗口的判定是
  `width > 0 && width <= size && addr - base <= size - width`（无符号比较，
  先减后比，避免 `addr + width` 溢出），因此一次访问必须完整落在一个窗口里；
- **每个客户机 store 都走 `@x64_store_addr(ptr %st, addr, width)`**（M2 起）：
  先按各模块 `PF_X` 段判定，命中可执行字节就调
  `@__x64_smc(where, addr, width)` 并退出 132，否则尾调 `@x64_addr`（§12.5）；
  `@x64_load_image`/`@x64_apply_relocs` 的 loader 写是例外；
- `@x64_check_range(addr, len)` 给系统调用缓冲区用：`len == 0` 直接通过（不
  校验指针，Linux 允许任意指针配 0 长度）；否则把 `len` 当宽度交给
  `@x64_addr`，所以整段区间也必须落在一个窗口里；
- 任何越界访问 → `@__x64_bad_addr(addr, width)`，写 fd 2
  `x64lang: bad guest address 0x... width N` 后退出 134；
- 访存按指令宽度用 `load volatile i8/i16/i32/i64`（`align 1`，允许非对齐）。
  `volatile` 是语义要求，不是优化开关：客户机内存对外部可见且可被运行时改写，
  `tests/run.sh` 会断言提升结果里同时存在 `load volatile i64` 与
  `store volatile i64`（见 §9）；
- 小端：与宿主一致，`iW` 的 load/store 天然小端；大端后端上需要显式字节序
  处理，这是 M4 的验收项之一。

`mmap` 用一个固定表记录活映射（`wasm/x64_runtime.c`）：只支持
`MAP_PRIVATE|MAP_ANONYMOUS`，按 4 KiB 向上取整，从 `x64_mmap_base` 起 bump
分配；返回地址页对齐。`munmap` 只接受与表中某项**起始地址和长度都相等**的
整段释放，释放后地址空间**不复用**（表项可复用）。这些数字来自
`docs/m1-design.md` §2 与 `src/x64/lift.c6`，运行时不重复写死布局。

**软件页权限。** 本模型没有 MMU，`mprotect` 用一张 4 KiB 页粒度的软件页表
实现（`wasm/x64_runtime.c`）。每个 guest load/store 在 `@x64_addr` /
`@x64_store_addr` 之后由提升代码调用 `__x64_perm_read` /
`__x64_perm_write`；检查失败时写
`x64lang: guest protection fault at 0x... width N` 到 fd 2 并以 134
退出，绝不是一个静默的成功读/写。表项只在权限与窗口默认值不同时存在；
module/stack/heap/rt 的默认权限是读|写，mmap 窗口内没有活映射的页默认
`PROT_NONE`（因此 `munmap` 后访问会 fault），活映射的默认权限来自 `mmap`
的 `prot`。`mprotect` 只接受完整落在一个 modeled window 或一个活 mmap
映射内的范围；否则 `-ENOMEM`。`PROT_EXEC` 被接受但不执行：提升后的代码是
Wasm 代码，没有从 guest 字节取指的通路，本模型只约束读/写。

## 7. 系统调用

`syscall` 指令读 `rax` 为调用号，参数依次为 `rdi, rsi, rdx, r10, r8, r9`，
返回值写回 `rax`。失败按 Linux x86-64 约定返回 `-errno`。M2 沿用 M1 的
`wasm/x64_runtime.c` 实现：

| nr | 名字 | 参数 | 行为 |
| --- | --- | --- | --- |
| 0 | `read` | `fd, buf, count` | `count < 0` → `-EINVAL`；`0` → 0（不查 fd/指针）；否则校验并翻译缓冲区 |
| 1 | `write` | `fd, buf, count` | 同 `read` |
| 3 | `close` | `fd` | `0..0xffff` 交给宿主；Node/Worker 只实现 0/1/2，重复 close 为 `-EBADF` |
| 9 | `mmap` | `addr, len, prot, flags, fd, off` | 仅私有匿名映射，见 §6 |
| 10 | `mprotect` | `addr, len, prot` | 软件页权限表：校验参数与范围，成功后更新页权限；读/写按 §6 生效（`PROT_EXEC` 不执行） |
| 11 | `munmap` | `addr, len` | 仅整段释放，见 §6 |
| 12 | `brk` | `addr` | break 从 `heap_base` 起；`brk(0)` 返回当前值；越界返回旧值 |
| 20 | `writev` | `fd, iov, count` | 每项 16 字节 `{base,len}`，`count <= 1024`；零长度项跳过 |
| 39 | `getpid` | — | wasm 恒为 1；native 为真实 pid |
| 60 | `exit` | `status` | 调宿主退出，不返回；状态取低 8 位 |
| 158 | `arch_prctl` | `code, addr` | 只支持 FS/GS 基址：`ARCH_SET_FS`/`ARCH_SET_GS` 写本 state 的基址，`ARCH_GET_FS`/`ARCH_GET_GS` 读出到 `addr` |
| 202 | `futex` | `uaddr, op, val, timeout, uaddr2, val3` | Linux-ABI 前向（仅 linux provider）：`uaddr`/`uaddr2` 与 timeout `timespec` 先经 guest 窗口校验（越界 → `-EFAULT`），再以 `x64_addr()` 解析的宿主指针原样交给内核——native_linux 下 guest 窗口即宿主内存，futex 字就是 guest 自己的字；`op` 原样转发，内核回答 `-EAGAIN`/`-ETIMEDOUT`/`-EINVAL`。单线程模型下匹配的 `WAIT` 只能靠超时返回 |
| 228 | `clock_gettime` | `clk, ts` | guest `timespec` 16 字节 `{i64 sec, i64 nsec}`；仅时钟 0/1 |
| 231 | `exit_group` | `status` | 同 `exit` |
| 290 | `eventfd2` | `initval, flags` | Linux-ABI 前向（仅 linux provider）：纯标量对直达内核，坏 flags 由内核回 `-EINVAL`；生成的 uya-agent 反应堆以此为 waker（sub-014 审计：此前无此臂，waker 为 `-ENOSYS`，按键永不唤醒 UI 任务） |

其它编号返回 `-ENOSYS`（Linux 对“未实现”的正式回答），不伪造成功。

要点：

- **fd**：`read`/`write`/`writev` 先接受 `0..0xffff` 的 fd 编号，再由宿主
  适配层判定；Node/Worker 只实现 fd 0/1/2，其它 fd 返回 `-EBADF`。native
  参考实现直接把 fd 交给宿主 `syscall`；
- **零长度**：`read`/`write` 的 `count == 0` 直接返回 0，不校验 fd 与指针；
  `writev` 的零长度项同样不翻译其 `base`；
- **writev 溢出与越界**：`count < 0` 或 `count > 1024` → `-EINVAL`；否则先校验
  iovec 数组本身，再逐项校验并写出每个缓冲区。后续项越界会在前面的字节已经
  写出之后 trap（与真实 `writev` 的部分写一致）；短写返回已接受的字节数；
- **brk**：只允许 `[heap_base, heap_base + heap_size]`（含尾地址）；越界不是
  错误，按 Linux 返回旧 break。break 由运行时自己记，初始值来自
  `x64_heap_base`；
- **mmap**：`len <= 0`、`prot` 含 `0x7` 之外的位、缺 `MAP_PRIVATE`、带
  `MAP_SHARED`/`MAP_FIXED` 等其它位、`fd != -1`、`offset != 0` → `-EINVAL`；
  缺 `MAP_ANONYMOUS` → `-ENODEV`；窗口或固定映射表（1024 项）耗尽 → `-ENOMEM`。`addr` 仅
  当 hint，运行时忽略它；
- **munmap**：`addr` 非 4 KiB 对齐、`len <= 0`、地址不是表中某项起点、或长度
  与登记长度不等 → `-EINVAL`；成功返回 0，地址空间不回收；
- **mprotect**：`addr` 非 4 KiB 对齐、`len < 0`、`addr + len` 回绕 64 位、
  `prot` 含 `0x03000007`（`PROT_READ|PROT_WRITE|PROT_EXEC|PROT_GROWSDOWN|
  PROT_GROWSUP`）之外的位（包括任意高 32 位非零）→ `-EINVAL`；`len == 0`
  返回 0。范围必须完整落在一个 modeled window（module 映像、stack、heap、
  rt）或一个活 mmap 映射内，否则 `-ENOMEM`。合法调用更新 §6 的软件页权限表：
  `PROT_NONE` 的读/写、`PROT_READ` 页的写都会以
  `x64lang: guest protection fault at 0x... width N` 退出 134；`mprotect`
  恢复 `PROT_READ|PROT_WRITE` 后同一访问成功。`PROT_EXEC` 接受但不执行
  （提升后的代码不从 guest 字节取指）。不调用宿主 `mprotect(2)`，不依赖宿主
  MMU。`PROT_SEM`(0x8) 也不接受（本模型没有信号量）。Linux 6.12 对
  `addr + len` 回绕的同一区间可能先报 `-ENOMEM`；本模型按上面的契约返回
  `-EINVAL`，native 参考夹具对该条记录使用文档值并在 `tests/run.sh` §8n 中
  保留原始内核结果作为对照；同理，Linux 对完全未映射的 `mprotect` 范围可能
  返回 0，而本模型要求活映射并返回 `-ENOMEM`；
- **clock_gettime**：只支持 `CLOCK_REALTIME`(0) 与 `CLOCK_MONOTONIC`(1)，其它
  时钟返回 `-EINVAL`（两个宿主实现一致，避免 native/wasm 差分漂移）；
- **arch_prctl**：只实现 FS/GS 基址，`code` 是 `ARCH_SET_GS`(0x1001)、
  `ARCH_SET_FS`(0x1002)、`ARCH_GET_FS`(0x1003)、`ARCH_GET_GS`(0x1004)。
  SET 把 `addr` 写进**本 state** 的对应成员并返回 0；`addr >= TASK_SIZE_MAX`
  （0x800000000000，47 位用户空间上限）→ `-EPERM`，与内核一致，失败的 SET
  不改基址。GET 先把 `addr` 当 8 字节 guest 指针校验：整段落在某个窗口里才写
  基址并返回 0，否则 `-EFAULT`（不是 trap：真实内核这里返回 `-EFAULT`）。其它
  `code` → `-EINVAL`。基址本身不做窗口校验（glibc 会把 mmap 出来的块装进去），
  也不模拟内核的 `ARCH_SET_CPUID`/`ARCH_MAP_VDSO_*`；
- **退出码**：运行时就做 `status & 0xff`，与 POSIX `wait(2)` 保留的 8 位一致；
- **不建模**：`rcx`/`r11` 被 `syscall` 破坏这件事没有写回 `%st`。子集里没有
  代码在 `syscall` 之后读它们；依赖该副作用的代码在 M1/M2 下语义不同
  （M3 处理）。

`dlopen`/`dlsym`/`dlclose`/`dlerror` **不是系统调用**：它们是 M2 runtime 提供的
符号，由重定位/直接调用绑定到 `@__x64_rt_<name>` trampoline（§12.6）。因此它们
的失败信息走 `dlerror`，不走 `-errno`。M2 仍然没有线程，也就没有每个线程
独立的 `errno`；FS/GS 基址只是 `%x64.state` 里的两个成员（§2.6），
供 `arch_prctl` 与 `mov %fs:`/`mov %gs:` 使用，不等于实现了线程局部存储。

### 7.1 信号投递（`rt_sigaction`/`rt_sigprocmask`）

仅 `native_linux` x86-64 provider 启用 guest handler 投递；wasm32 保持
`-ENOSYS`。模型如下（实现见 `wasm/x64_runtime.c` 的 `sys_rt_sigaction` /
`x64_deliver_pending` / `__x64_syscall` 边界）：

- **影子表不回漏**：运行时按 signo 记录 guest 最后装的
  `kernel_sigaction` 四字（handler/flags/restorer/mask）。`SIG_DFL`/`SIG_IGN`
  仍原样转发内核并更新影子；真实 guest handler 则在内核里装一个 runtime
  自备的 host 蹦床（`SA_RESTORER` 指向 runtime 的 `rt_sigreturn` 小桩）——
  guest VA 绝不进 host `rt_sigaction`。`oldact` 与 `act==NULL` 查询一律从
  影子合成，host 蹦床地址永不出现在 guest 内存里；内核错误（如
  SIGKILL/SIGSTOP 装真 handler `-EINVAL`、坏 signo、`size!=8`）不更新影子；
- **边界投递**：host 蹦床只递增 `volatile pending[signo]`。投递只发生在
  `__x64_syscall` 回程：先保存整份 `%x64.state`，在 guest 栈上压
  `-1` sentinel（`RET_EXPECTED_LONGJMP`，guest `ret` 照常弹栈）、设
  `rdi=signo`、`rsi=rdx=0`，经 `__x64_call(handler, st)` 运行 guest handler，
  返回后整份恢复被中断上下文（内存副作用保留，如 `sigx_on_term` 的
  termios 恢复与 `exit(128+sig)`）。pending 先清零再投递，同 signo 不
  重入（`active[]` held）；投递期间新到的信号留 pending，handler 返回后
  继续投递。handler 内再进 `__x64_syscall` 可重入（状态全在调用栈上）；
- **SA_SIGINFO 偏差**：`rsi`(siginfo*) 与 `rdx`(ucontext*) 恒填 0，不合成
  `siginfo`/`ucontext`。只读 signo 的 handler（如 uya-agent `sigx`）不受
  影响；
- **SA_RESTART 与 never-restart**：host act 不设 `SA_RESTART`，阻塞调用先
  回 `-EINTR`，边界投递后再按 guest flags 重发。但 Linux 从不重启的接口
  即使带 `SA_RESTART` 也直接返回 `-EINTR`，本模型同样不重发：
  `poll(7)`、`ppoll(271)`、`select(23)`、`pselect6(270)`、`epoll_wait(232)`、
  `epoll_pwait(281)`、`nanosleep(35)`、`clock_nanosleep(230)`。这保证
  guest 主循环（检查 SIGWINCH 标志、TUI 的 epoll 等待）能看到 handler 已跑；
  `futex(202)` 走内核 restart-block，本模型重发与之等价。重发的相对超时
  按原值重发，不按剩余时间重算（近似）；
- **限制**：纯用户态自旋等待下一次 syscall 才投递（无函数入口插桩）；
  guest `sa_mask` 不在投递期间应用到 host（host 蹦床掩码为 0）；
  `rt_sigprocmask` 仍转发内核，guest 阻塞语义真实；guest restorer 不执行
  （handler 经 sentinel 栈帧返回，不走 `rt_sigreturn(15)`）；
- **验收**：`tests/sigdeliver.sh` + `tests/fixtures/sigdeliver.c`（SIGWINCH
  置标志不退出、SIGINT 写标记后 `exit(130)`），native 与生成版双跑对比。

## 8. trap 与硬错误

`@__x64_trap(where, reason)` 写 fd 2 一行诊断后退出 132：

| reason | 含义 | 诊断文字 | 退出码 |
| --- | --- | --- | --- |
| 1 | 走出已提升函数末尾 | `fell off the end of a lifted function` | 132 |
| 2 | #DE：除数为 0 或商溢出 | `divide error` | 132 |
| 3 | `ud2`/`int3`、模型 CPU 不支持的 `xend`/`xtest` 等未定义指令 | `undefined instruction` | 132 |
| 4 | 未知控制流目标 | `unknown control-flow target` | 132 |
| 5 | ring 3 的 `hlt`、`xgetbv` 的非 0 选择子（`#GP`，Linux 投递 SIGSEGV） | `privileged instruction` | 132 |
| 6 | `movaps`/`movdqa` 等的内存操作数未 16 字节对齐（`#GP`） | `misaligned SSE memory operand` | 132 |
| 7 | 客户机调用帧的 `%rsp` 未按 8 字节对齐 | `misaligned guest call stack` | 132 |
| 8 | `ret` 弹出的值与调用点记录的返回地址不一致 | `guest return address mismatch` | 132 |
| 9 | 主机拒绝了客户机无法绕过的服务（如 `rdtsc` 降成的 `clock_gettime(228)` 返回负 errno，见 §2.28） | `host refused a service` | 132 |

格式：`x64lang: guest trap at 0x<16 位小写十六进制> reason N (<文字>)`。
M1 的提升器只发射 reason 1/2/3；**M2 起** `@__x64_call` dispatcher 会发射
reason 4（未知间接目标，§12.4；无重定位的直接 `call 0`/`jmp 0` 也走同一个
case，§12.3）；**M5 起** `hlt` 发射 reason 5——`hlt` 在
ring 3 是特权指令，硬件给 `#GP(0)` 而不是 `#UD`，Linux 把它投递成 SIGSEGV，
所以它既不是 `nop`（会静默改变控制流），也不能复用 reason 3（那会把 `#UD`
的 SIGILL 谎报成 `#GP` 的 SIGSEGV）。**M6 起** 需要对齐的打包 SSE
访存（`movaps`/`movapd`/`movdqa`/`movntdq`）发射 reason 6：地址先按客户机
的 16 字节规则检查，不对就 trap，而不是让 IR 的 `align 16` 变成未定义行为。
`movups`/`movdqu`、所有标量形式与 `movnti`（§2.20：普通的 32/64 位整数
存储，硬件没有对齐要求）没有这个检查。客户机调用栈 ABI 落地后，
每个从函数符号入口进入的 guest 帧先检查 `%rsp` 的 8 字节对齐（reason 7），
`ret` 再核对 `[rsp]` 与调用点记录的返回地址（reason 8）；两者都是确定性
trap，绝不通过掩码 `%rsp` 掩盖坏帧。仍然没有解释器回退。

**x87 的异常不进这张表**：未屏蔽的 IE/DE/ZE/OE/UE/PE 只按 §2.12 记进状态字
（`fnstsw`/`fnstenv` 可观测），提升器不发射 `#MF` 对应的 trap，所以这张表不
因 x87 增加 reason；`fninit` 之后控制字是 `0x037f`（全部异常已屏蔽）也是同
一个约定的一部分。

M2 的自修改代码是独立诊断，同样退出 132：

```text
x64lang: self-modifying code at 0x<16 位小写十六进制>:
         write to 0x<16 位小写十六进制> width N
```

（实际是一行；这里折行只为排版。）

`where` 是发起写的那条指令的地址（`%st.rip`），`addr`/`width` 是被写的客户机
地址与宽度。判定按 `PF_X` **段**区间，不按页，所以 `.data.rel.ro` 与 `.text`
共享一页时不会误报（§12.5）。

地址越界是另一条路径：`@__x64_bad_addr(addr, width)` 打印
`x64lang: bad guest address 0x<16 位小写十六进制> width N` 后退出 134。

可达代码里的未支持操作码是**提升期**硬错误，不是 guest trap：CLI 打印
`x64lang: <elf>: unsupported opcode at 0x<16 位十六进制> [<opcode>]` 并退出 1，
且不写出半截 `.ll`（`badop` 夹具验证 `[06]`）。

`tests/insns.sh` 另把 native 信号与提升结果对齐：native 除零是 SIGFPE（shell
状态 136），`ud2` 是 SIGILL（132），`int3` 是 SIGTRAP（133），`hlt` 是
SIGSEGV（139）；提升后一律通过 `@__x64_trap` 退出 132，并带客户机地址与
reason。

## 9. 优化与可观测性

M0 之前那轮可行性研究留下一课（原文未随仓库迁入，结论保留）：
**LLVM 会把没有副作用的循环整段折成闭式结果**，于是“跑一遍看中间状态”的
观察手段会失效。本项目的对策，按强度排序：

1. **客户机访存一律 `volatile`**（`docs/coding-style.md` §7/§10）：优化器不能
   合并、重排、删除它们，也不能假设两块客户机地址不别名；
2. 客户机内存还通过导出的 `@x64_addr` 逃逸到模块外，指针逃逸让别名分析
   更保守；
3. 系统调用是不透明的外部调用，编译器不能跨过它做重排或删除；
4. 寄存器之间的纯计算（`sumloop` 的加法链）**允许**被折叠——这没有语义损失，
   可观测行为（系统调用序列、退出码）保持不变。

如果需要逐条观察，用 `--dump-symbols` 看符号（多模块时每行带 `[<module>]`
前缀）、`--dump-ir` 看 IR、`--stats` 看
`functions/instructions/syscalls/traps/modules/relocs/exports/dispatcher` 计数，
用 `opt -passes=verify` 检查 IR 形状；`tests/run.sh` 里的 volatile 断言就是这条
规则的回归测试。

### 9.1 默认后端：直出 wasm（`--backend=direct`）

`x64lang` 默认不再产出 LLVM IR，而是直接 x86-64 → wasm32 编码
（`src/x64/wasm/`），`-o` 写的是 `.wasm`。`--stats` 打 `backend=direct`、
`direct_functions=`、`direct_insns=`、`unsupported_insns=`（成功时恒为 0），
另有 `coverage=<n> opcodes` 一行：覆盖表就是 `x64.wasm.lower` 的分派表本身，
不手写名单，所以新增/删除一条分派就会改这个数。

覆盖表外的指令是硬错误（没有 auto，没有静默回退到 IR 管线）：退出码非 0，
stderr 恰好一行

```
<input>: <addr> [<opcode bytes>] <insn> unsupported by the direct backend
```

且不写输出文件（模块完整后才 rename 到位）。旧管线保留为显式的
`--backend=ir`，产物逐字节不变；`X64LANG_BACKEND` 只接受 `ir` / `direct`，
`auto` 是用例错误（退出 2）。只对 IR 管线有意义的开关（`--lib`、`--lift-all`、
`--dump-ir`、`--module`、`--program-module`、`--rtld`、`--table-base`、
`--soft-mmu`、提升缓存）必须显式配 `--backend=ir`，直出后端按名字拒绝它们，
不会静默忽略。

#### 9.1.1 数据侧死重：`--keep-ptload` 与 `--resume-chain`

data 段默认只装客**可读**的字节，两处死重因此不再入镜像：

- 覆盖表（§9.1 的 `coverage=<n> opcodes` 就是它）已经证明**可达指令覆盖**的
  字节不再作为 guest 数据重复一遍，计入 `dropped_code_bytes`；
- 可执行 `PT_LOAD`（`p_flags & PF_X`）里**只有代码**的那一段整段不入镜像：指令
  已经在 code 段里，data 段里的同一批字节没有任何读路径，计入
  `dropped_ptload_bytes`。「只有代码」是条件、不是修辞：`-z noseparate-code`
  （以及 binutils 2.31 之前）把 `.rodata` 折进 `R E` 段，那一段的文件字节里就有
  程序的字面量，此时整段照旧保留（`dropped_ptload_bytes=0`，data 段里那一段的
  字节与改动前逐字节相同），否则字面量读回来全是 NUL——`tests/d5_slim.sh` 用同一个程序的两条链接
  （默认 separate-code 与 `-Wl,-z,noseparate-code`）把这一对行为钉住。没有节头
  的镜像同理不猜：整段保留。

`--stats` 的第二条统计行报这几个数（另起一行，冻结的 `stats backend=direct`
行不增字段）：

```
x64lang: stats data_bytes=… dropped_code_bytes=… dropped_ptload_bytes=…
                data_segments=… resume_rows=… resume_table_bytes=…
```

读**自身 `.text`** 的 guest（把自己的机器码当数据处理：自校验、内嵌反汇编、
代码扫描）需要旧行为，用 `--keep-ptload` 恢复：此时
`dropped_ptload_bytes=0`，产物与开启前的发射器**逐字节相同**（同时给上
`--resume-chain` 就是完整的旧字节）。`--keep-ptload` 只影响 `PF_X` 段：
`PF_W` 段（`.data`/`.got`/`.bss` 的影子）一个字节也不多不少。

函数内部的重入点表（`__w_resume`，longjmp/siglongjmp 的落点解析）默认不再是
「每条记录一段 `i64.eq` + `select` 内联链」，而是线性内存里的两张平行数组：
排好序的 `u32` 差分表 + 对应的 `u16` slot 表，一个 `block`/`loop` 走一遍，
函数体大小与记录数无关（busybox 的 557 条：旧链 17,765 B → 新体 99 B，加
3,342 B 数据）。表放在 guest 的窗口之外：soft-MMU 形状是最后一个窗口之后的
页对齐处（页数按需长），1:1 形状是 `W_LOW_LIMIT`（镜像下限抬到表尾，覆盖它
的 `PT_LOAD` 是带名字的拒绝，而不是静默覆写）。`--resume-chain` 回到内联链，
是这条改动的负控：两种编码对同一个 `addr` 必须返回同一个 slot。
`resume_rows`/`resume_table_bytes` 是实际写出的规模，`--resume-chain` 下为 0。

## 10. 64 位客址 → 32 位宿主（wasm32）

- 客址始终是 `i64` 上的算术；`x64_addr` 用 `sub` + `icmp ult i64` 判断窗口，
  与宿主指针宽度无关；
- 宿主指针只在 `@x64_mem`/`@x64_mod_<n>`/`@x64_stack`/`@x64_heap`/`@x64_mmap`/
  `@x64_rt` 内部产生，`getelementptr` 的索引是 `i64`（wasm32 上也是 i64），
  不会溢出成 32 位；
- 边界情形：所有窗口都必须完整落在 wasm32 线性内存能表示的范围里
  （每模块映像 ≤ 16 MiB、最多 16 个模块、栈 64 KiB、堆 4 MiB、mmap 16 MiB、
  rt 64 KiB，合计约 276 MiB），否则链接期就会失败，而不是运行期悄悄截断；
- 运行时 ABI 的整数类型用 `long long`/`unsigned long long`（`wasm/x64_runtime.c`
  的 `i64`/`u64` 别名），不能用 `long`：wasm32 上 `long` 是 32 位，会和 IR 的
  `i64` 对不上。唯一的例外是 `memcpy`/`memset` 的 size 参数用 `unsigned long`
  （native 64 位、wasm32 32 位），因为 LLVM 把 i64 内存内在函数降成 libcall 时
  按各目标的 `size_t` 传长度。

## 11. 未定义行为

下列情况前端**拒绝**而不是给出“某种”语义：走出已提升函数的控制流
（trap）、访问窗口外的地址（trap）、`call` 到未知入口（编译期错误）、
直接 `jmp`/`call` 落到不是指令边界的函数中段或定界有歧义的中段（编译期
错误；合法边界上的中段会按 §1 单独提升为一个入口，`jcc` 跳过一个 legacy
前缀串后的第一个字节也按 §1 的前缀跳过规则单独提升）、两个可达函数区间
**部分**重叠而互不包含（编译期错误；一个区间完全包含另一个是合法的，中段
入口正是这种形状）、可达代码里出现子集外操作码（编译期错误）、
写已提升的可执行字节（trap，退出 132）。间接 `call`/`jmp` 是支持的：
目标未知才 trap（reason 4），不猜目标；跳转表作为客户机数据是支持的，
只要表项指向已提升函数的入口。

## 12. M2 多模块程序模型

`docs/m2-design.md` 是冻结的工程契约；本节只写客户机可见的行为与限制。

### 12.1 一个程序 = 一个 LLVM 模块

- 主程序 + 全部 `DT_NEEDED`/`--lib` DSO 在提升期已知，合并成**同一份 LLVM
  模块**。`%x64.state`、客户机窗口、`@_start`、`@__x64_call` 都只有一份；不是
  “每个 DSO 一个 `.ll` 再 `llvm-link`”；
- 模块 id 0 = 主程序；其余按 `DT_NEEDED` 文件序 BFS 分配，BFS 结束后未被命中
  的 `--lib` 再按命令行顺序追加。同一 `(主程序, --lib 列表, 文件内容)` 得到
  同一份 IR，不做 ASLR；
- 槽位：`ET_EXEC` 主程序用链接基址；`ET_DYN` 模块（含 `ET_DYN` 主程序）用
  `0x10000000 + id * 0x01000000`。主程序 ET_DYN 占 0 槽 `0x10000000`，DSO 从
  `0x11000000` 起；模块窗口区间是 `[0x10000000, 0x20000000)`；
- runtime 窗口 `@x64_rt` 在 `0x06000000`（64 KiB）：`0x1000` 起是
  `__x64_rt_<name>` trampoline 的客户机地址（只是数值，不映射代码），`0x2000`
  起是 `dlerror` 字符串缓冲，`0x2100` 起是 `AT_RANDOM` 指向的 16 个
  确定性字节（M3 进程模式；不是密码学随机数）；客户机读它们只会读到
  数据，不会 trap；
- `@x64_addr` 按“模块 0 → 模块 1..n → stack → heap → mmap → rt”检查（§6）。

### 12.2 元数据、装载、重定位表、init/fini 顺序

- 提升期发射 `@x64_mod_count/names/soname/base/size/preload` 与
  `@x64_sym_count/names/addr/mod/kind`（`dlsym` 用的导出表，按 `(name, id)`
  排序）。runtime 用弱声明读取它们，所以 M1 单模块 IR 仍能链接；
- `@_start` 的顺序固定：零初始化 `%st` → `@x64_load_image()`（逐模块复制
  `PT_LOAD`）→ `@x64_apply_relocs()` → `@x64_apply_ifuncs()` → 写
  `rsp`/`rflags` → `@x64_init_program()` → 主程序入口 → 取 `rax` →
  `@x64_fini_program()` →
  返回退出码。`exit_group` 不返回，所以只有正常返回才跑 fini；
- 数据重定位由 `@x64_apply_relocs` 用三张常量表（地址/值/宽度）+ 一个循环
  写入；宽度只有 4/8，越界走 `bad_addr` trap。`COPY` 在第二遍用 `memcpy`
  完成，保证定义方的 `RELATIVE` 已经先补好；
- init 顺序是**依赖先行**（`DT_INIT` 后 `init_array` 下标升序），fini 顺序是
  **依赖后行**（`fini_array` 下标降序后 `DT_FINI`）。`@x64_init_module(id)`
  是一份按 id 的 `switch`，启动期与 `dlopen` 的 0→1 共用它；
- `@x64_init_program` 只静态展开启动期已激活的模块；`--lib` 预载但未被依赖的
  模块要等 `dlopen` 才跑构造器。`DT_PREINIT_ARRAY` 不支持（提升期拒绝）。

### 12.3 符号解析、提升范围与跨模块直接调用

- 全局作用域顺序 = 模块 0 → `DT_NEEDED` BFS 序；`--lib` 预载但未
  `dlopen` 的模块不在全局作用域里。同名符号按此顺序取第一个强定义，
  弱定义只在没有强定义时兜底；
- `STB_LOCAL`/`STV_HIDDEN` 只在本模块可见；`STV_PROTECTED` 导出但不可抢占；
  未定义弱引用解析成地址 0（真实语义），调用 0 会在 dispatcher 里 reason 4；
  静态链接（或 stripped 映像）会丢掉命名它的那条 `PLT32`/`PC32` 重定位，只剩
  一条**无重定位**的 `call 0`/`jmp 0`：提升器对**恰好是 0** 的目标发射同样的
  dispatcher 调用，因此死代码里的空调用不再中断提升；**非零**的未知直接目标
  仍然是提升期硬错误（§12.4）；
- 提升范围：入口 + 每个模块有长度的导出 `STT_FUNC` + init/fini 指向的函数 +
  `--lift-all` 的全部有长度 `STT_FUNC`，再按直接 `call`/`jmp`/条件分支扩展；
  可达代码里的地址具体化（`lea` 或立即数恰好等于同模块有长度 `STT_FUNC` 的
  起点）也加入并按候选函数处理；另外扫描已分配的非执行数据节
  （`.data`/`.data.rel.ro`/`.got`/`.got.plt`）里对齐的 8 字节字，恰好等于同
  模块可执行节内有长度 `STT_FUNC` 起点时也加入。数据节只做精确等值匹配，
  不按节名猜对象、不取中段地址、不扫描 `ET_DYN` 的未重定位槽。
  零长度的 `.init`/`.fini` 只在被上面某条路径点名时按 §1 的定界规则加入。
  直接 `jmp`/条件分支落到一个有长度符号内部的合法指令边界时，该中段也按 §1
  的规则**单独**加入提升集（它自己是 dispatcher 的一个 case，不改写成符号
  入口，也不执行被跳过的 prologue）。`jcc` 跳到一段 legacy 前缀之后的第一个
  字节（uya-agent 的 `74 01` 跳过 `lock incl` 的 `f0`）时，这个前缀跳过的
  边界按 §1 的同一规则单独提升，前提是它自己从目标线性解码到符号末尾。
  条件分支的 fall-through 仍然留在原函数，
  taken 边调用这个入口：两个后继都保留，绝不退化成无条件跳转。**没有任何
  地址具体化或数据指针引用、也不被直接调用的本地非导出函数**仍必须用
  `--lift-all`，否则 dispatcher 不认识它的地址；
- `call foo@plt`（`PLT32`/`PC32`）在提升期解析成目标模块 `define` 的直接
  `call`；`.plt` 字节仍在客户机映像里，但没有提升代码跳进去。`GOT`/`GLOB_DAT`
  仍是真实客户机数据，`-fno-plt` 的 `call *foo@GOTPCREL(%rip)` 走 §12.4；
- 该 PLT 桩的 GOT 槽若带 `R_X86_64_IRELATIVE`（IFUNC），**不**解析成直接
  `call`：提升成“读该槽 + `@__x64_call`”的间接分派，槽由 §12.7 的启动步骤
  在入口前用客户机 resolver 的返回值填好。返回的实现只被函数指针引用，因此
  和任何间接目标一样，需要 `--lift-all`（或另有直接调用）才被提升，否则
  dispatcher 在实现地址处以 reason 4 trap；提升器不会把 resolver 地址或
  `.plt` 桩地址当成实现。直接 tail `jmp foo@plt` 指向同一个槽时形状相同：
  它也是把槽里的实现交给 `@__x64_call`，再补 `ret void`（§12.4 的 tail 形状），
  不会因为目标不是“已提升函数入口”而拒绝；
- 静态非 PIE 取 `&foo`（`foo` 是 IFUNC）得到的是 **`.plt` 桩地址**，不是
  resolver/实现地址；glibc 自己就这么做（`__add_to_environ` 把
  `strcmp@plt` 作为比较函数指针传给 `__tfind`）。因此提升器扫描每个
  `.plt*` 节里 `ff 25` 形式、GOT 槽带 `R_X86_64_IRELATIVE` 的桩（有
  `endbr64` 时用 `endbr64` 的地址），为桩地址加一行 dispatcher case，指向一个
  只做“读该槽 + `@__x64_call`”的内部 thunk。间接 `call *` 命中桩地址时于是走
  与直接 `call foo@plt` 相同的槽，而不是在桩上 reason 4 trap；桩本身仍不被
  当成实现，槽里若选中未提升的实现，trap 落在实现地址；
- `STT_GNU_IFUNC` 作为**符号**（`dlsym`/`GLOB_DAT` 查找目标）仍是硬错误；
  `STT_OBJECT` 只能取地址/`COPY`；无长度的 `STT_FUNC` 不能作为入口，唯一例外
  是 §1 的零长度 `.init`/`.fini`：节名必须恰好是这两个名字之一，长度按解码到
  的 `ret`/`ret imm`/`hlt` 定界，定不出来就仍是硬错误；

### 12.4 间接控制流与 `@__x64_call` dispatcher

- `call *r/m`（`ff /2`）与 `jmp *r/m`（`ff /4`）支持寄存器和内存操作数；
  内存形式先 `load volatile i64` 取目标，再把目标交给
  `@__x64_call(i64 %target, ptr %st)`。`jmp *` 是 `call` + `ret` 的尾调，
  不保证宿主尾调优化；
- `@__x64_call` 按客户机地址升序查一张常量表（`@x64_dispatch_addr`，二分
  查找，不扫描），行集合 = 全部已提升函数入口 + 每个已提升函数的基本块 leader
  （去重）+ 被引用到的 `__x64_rt_<name>` trampoline + IFUNC `.plt` 桩别名
  （§12.3），`@x64_dispatch_fn` 给出
  每行调用的函数、`@x64_dispatch_kind` 区分已提升函数与 runtime trampoline；
  未知目标 → `@__x64_trap(target, 4)`（`guest trap ... reason 4`，退出 132）。
  块 leader 的行把目标写进 `%st.rip`，调用**拥有该块**的函数，
  函数合成的 `entry` 再从 `%st.rip` `switch` 到匹配的客户机标签——所以
  `call *`/`jmp *` 命中函数中间的合法基本块边界时能继续执行，不必另生成函数，
  也不把它改写成符号入口。`midind` 夹具验证间接跳转与间接调用两条路径；
  `midind_bad` 验证落在指令中间的地址没有 case、仍以精确地址 reason 4 trap。
  客户机 `call` 本来就把 callee 地址写进 rip，所以直接 call、尾调 fixup、
  init/fini、IFUNC resolver 的调用点也都先写 `%st.rip`；`ret` 不把 `[rsp]`
  写回 `%st.rip`，控制沿 wasm 返回边回到调用点的下一条指令，而每个基本块
  入口仍会写 `%st.rip`（§5）；
- **无重定位的直接 `call 0`/`jmp 0`**（地址 0 不属于任何模块映像）是空目标：
  `call 0` 降成 `call @__x64_call(i64 0, ptr %st)` + `unreachable`，`jmp 0`
  降成同一个调用 + `ret void`（尾调形状）。因为 `unreachable` 结束了
  `call 0` 所在的基本块，紧随其后的指令会另起标签；只在执行到时 trap
  （reason 4），没执行时行为完全不变。它**不是**提升期错误：这段代码完全
  可能是死代码（gcc 为带守卫的弱调用就是这样发的），把它当 nop 又会改变
  真正执行到的空调用的行为。**只有地址 0** 走这条路径——其它未知直接目标
  仍按“缺少已提升函数”报硬错误，绝不退化成运行期 trap 来掩盖覆盖缺口；
- **没有解释器回退**：M2 不解释未知目标，也不“猜一个函数继续跑”；
  解释器与运行时重提升都不在 M2；
- 上限：每模块 `MAX_FUNCS = 65536`、全程序 `MAX_FUNCS_TOTAL = 65536` 个函数入口，
  另有全程序 `LF_MAX_BLOCK_ENTRIES = 1048576` 个基本块 leader；超出是提升期
  硬错误；
- 间接调用共享同一个 `%st`；`call *r/m` 与直接 `call` 一样先压入返回地址并
  写成员 11，`ret` 按 §5 弹出、核对并返回，不再走 M2 的扁平模型。

### 12.5 `@x64_store_addr` 与自修改代码

- M2 起每个客户机 store（含 `push` 与 `x64.machine` 的写路径）都先走
  `@x64_store_addr(ptr %st, i64 %addr, i64 %width)`：它按每个模块的 `PF_X`
  **段**区间检查，命中就调 `@__x64_smc(where, addr, width)` 并退出 132，未命中
  才尾调 `@x64_addr`；
- 诊断：`x64lang: self-modifying code at 0x<insn>: write to 0x<addr> width N`。
  `where` 来自 `%st.rip`（每个基本块入口写），因此能定位到发起写的指令；
- 判段不判页：`.data.rel.ro` 与 `.text` 共享一页时不误报，比按页保护
  更精确；
- **数据驱动的自我修改仍然生效**：改写函数指针、GOT 槽、跳转表数据后，
  下一次 `call *r/m` 立刻读到新目标；只有改写**指令字节**才 trap。

### 12.6 闭集 `dlopen` / `dlsym` / `dlclose` / `dlerror`

- 能打开的库是提升期见过的闭集：`DT_NEEDED` 里的库，或命令行 `--lib`
  给出的库。其它路径一律失败，`dlerror` 文本是
  `cannot dlopen '<path>': not lifted (M2 lifts only --lib/DT_NEEDED inputs)`；
- 客户机 ABI：`void *dlopen(const char *, int)`、
  `void *dlsym(void *, const char *)`、`int dlclose(void *)`、
  `char *dlerror(void)`；句柄 = `module_id + 1`，`dlopen(NULL)` 返回主程序句柄；
- 只理解 `RTLD_LAZY`/`RTLD_NOW`（等价，都是立即绑定）、`RTLD_GLOBAL`、
  `RTLD_LOCAL`；其它位、`RTLD_NEXT`、版本化符号选择都是失败 + `dlerror`；
- 失败返回 0（`dlclose` 返回 -1）并把一行文本写进 `@x64_rt` 的 `dlerror`
  缓冲；`dlerror()` 读一次后清空。**没有 `errno`**（没有 TLS）；
- `dlclose` 只减引用计数：不 `munmap`、不跑 fini、不重置数据（NODELETE）；
  重复 `dlopen` 返回同一句柄，0→1 时才跑构造器；
- 按 SONAME 再按 basename 精确匹配，不做 `realpath`/`./` 规范化，不读
  `LD_LIBRARY_PATH`、不扫目录。

### 12.7 重定位支持与 M2 的硬错误

支持的 `R_X86_64_*`：`NONE`、`64`、`PC32`、`PLT32`、`GLOB_DAT`、`JUMP_SLOT`、
`RELATIVE`、`IRELATIVE`（IFUNC 槽，见下）、`COPY`、`32`、`32S`、`PC64`，
以及 `GOTPCREL` 家族的一致性校验（不重写）。TLS（`TLSGD`/`TLSLD`/
`DTPMOD64`/`DTPOFF*`/`TPOFF*`/`GOTTPOFF`/`TLSDESC`）、`STT_GNU_IFUNC`
**符号查找**与其它未知类型是硬错误：

```text
x64lang: libtls.so: unsupported relocation R_X86_64_TPOFF64 at 0x0000000000001007
         (TLS is not supported in M2)
x64lang: libpacked.so: DT_RELR starts with a bitmap word
```

`R_X86_64_IRELATIVE` 不再拒绝。静态映像没有 `PT_DYNAMIC` 时，提升器按节头读
分配的 `SHT_RELA` 节（`x64.elf.parse_static_irelocs`，只取类型 37 的条目：
`r_sym` 必须为 0）；`r_offset` 是客户机 GOT 槽，`r_addend` 是 resolver 的
客户机地址。槽值只有运行 resolver 才知道，所以提升器不猜：

- 每个 resolver 都是可达集种子（它在入口前必须运行），且必须是有长度的
  `STT_FUNC` 符号；否则硬错误，消息带模块名、槽地址与 resolver 地址；
- resolver 自身代码直接引用的实现地址（RIP-relative `lea`，或非 PIE 的
  `mov $impl` 绝对立即数）在可达遍历前作为候选种子；直接引用必须恰好是有长度
  的 `STT_FUNC`，不按符号名或已知地址特判，也不猜返回值。候选代码里的直接分支
  仍按 §1 的规则成为种子（候选标记随边传播）；
- 候选代码若用尚未实现的 CPU-feature 编码（`c4`/`c5`/`62` 的 VEX/EVEX/AVX，
  以及 `0f ae` 的扩展状态/缓存形式、`0f 38`/`0f 3a` 映射）、未建模的 x87 FP
  形式（`flds`/`fstps`/`fild`/`fistp` 与 m32/m64 算术，§2.12）或 SSE 的
  打包/未实现的 FP 算术（`0f 5d` `minps` 等；解码器只认 `add`/`mul`/`sub`/`div` 的标量形式）无法提升，可达模式
  只跳过该候选并打印确定
  的 `x64lang: skipped <name> at <addr> ...` 诊断；IR 头也有 `; skipped` 行，
  `--stats` 计 `skipped=<n>`。其它提升错误仍是硬错误；被跳过的候选没有
  dispatcher 行，客户机选中它就是 §12.3 的 reason 4 trap；
- 槽不进 `@x64_reloc_*` 数据表。`@_start` 在 `@x64_apply_relocs()` 之后、
  写 `rsp`/`rflags` 之前调用 `@x64_apply_ifuncs()`：它按“模块序 + 文件序”
  对每个 resolver 发 `@__x64_call(resolver, %st)`，再把返回的 `rax` 经
  `@x64_addr` 写回槽。顺序固定，同一输入产生同一份 IR；没有 IFUNC 时该函数
  体只有 `ret void`，所以 IR 形状不随输入变化；
- 两条 `IRELATIVE` 指向同一槽、resolver 不在映像内、resolver 自身又经 IFUNC
  槽调用（解析环，含自环）都是硬错误；
- 通过 IFUNC 槽的 `call foo@plt` 和 tail `jmp foo@plt` 都降为“读槽 +
  `@__x64_call`”（§12.3）；tail 形式再补 `ret void`。提升器在任何情况下都不把
  resolver 地址或 `.plt` 桩地址当作实现。

`DT_RELR` 支持：packed bitmap 解码成 `R_X86_64_RELATIVE` 行，追加在
`.rela.dyn`/`.rela.plt` 之后，计数进 `--stats relocs=`；只有畸形的表是硬错误
（bitmap 先于地址字、槽落在 `PT_LOAD` 之外、`DT_RELRSZ` 不是 8 的倍数、
`DT_RELRENT` 不是 8）。`DT_REL`/`TEXTREL`/版本化符号都不支持。`DT_SYMBOLIC`/
`DF_SYMBOLIC` 自 S6j 起**支持**：它是一条查找序规则，链接期“自优先”由
`x64.link` 建模（`Module.symbolic`），直连后端不发符号表，所以能观测到的部分
全部兑现；唯一不可复现的是运行期 `dlsym(RTLD_DEFAULT)` 的调用者相关答案，
那一对 (模块, 符号) 在 IR 链**按名字拒绝**。
符号解析失败（`DT_NEEDED` 找不到、重复 SONAME、
未定义强符号）在提升期报错，消息带模块名、重定位类型、
偏移与符号名，例如：

```text
x64lang: main_add: libundef.so: relocation at 0x0000000000003fd8 (R_X86_64_GLOB_DAT)
         needs symbol 'undefined_here', which no module defines
x64lang: two inputs claim SONAME 'libadd.so': 'a/libadd.so' and 'b/libadd.so'
```

这些都是**提升期**错误：退出 1，不写 `.ll`。运行期的 `self-modifying code` 与
`reason 4` 是 trap，退出 132；地址越界退出 134。`mprotect` 现在是软件页权限
表（§6/§7）：读/写保护会以 protection fault 退出 134；`PROT_EXEC` 不执行，
`PT_GNU_RELRO` 的页保护仍不实现（GOT 始终是可写客户机内存）。

### 12.8 M2 明确不做

### 12.9 动态模块复盘：合成种子的边界规则

`--lift-all` 要把一个没有符号边界的模块（musl 的 `.text` 里大量内部函数）提升完，
所以 `lf_bound_linear` 对**合成种子**（`LF_BOUND_SYNTH`）的边界规则是逐条明确的：

- 边界取"下一个符号或上限"，且 `limit` 用 `end - start` 计算——早期版本混用了
  两个不同的帧（`end - sec->addr`），会让任意位置的函数走过头，是一个真实 bug；
- `ud2`/`int3` 终止函数体：musl 的 `abort` 尾调用之后紧跟 `ud2`，它是函数的结束，
  不是需要继续解码的指令；
- 零长度的 dynsym 函数（如 `memset`）改用合成规则（`LF_BOUND_SYNTH`），否则会拿到
  符号表给的错误上限；严格符号规则（`LF_BOUND_SYMBOL`）仍然要求 `ret`，`fini`
  相关的 `tests/fixtures/fini_bad` 用它固定住"拒绝猜大小"的行为；
- 恰好走满边界的合成种子**接受**：体内每条指令都被解码，所有内部跳转目标都被
  解码过（`pos > need`）。尾部是"调用一个不返回的 helper"的函数（musl 的
  `pthread_cancel` 路径以 `call pthread_exit` 正好结束在自己的边界上）只有这条
  规则才能定长；严格符号规则下同样的形状仍然被拒绝，因为那里的边界是节尾。

- 运行时提升/重提升、JIT、checkpoint/resume、解释器回退；任意新 `.so` 的
  `dlopen`；卸载后重新加载；
- TLS、线程、信号、`fork`/`exec`、guest argv/env；
- `STT_GNU_IFUNC` 符号查找、版本化符号、`DT_REL`、`TEXTREL`、
  `DT_PREINIT_ARRAY`、`DT_FILTER`/`DT_AUXILIARY`；
- 惰性绑定、非 IFUNC 的 `foo@plt` 作为函数指针（IFUNC 桩地址见 §12.3）、
  `jmp` 进入另一个函数中间；
- `PROT_EXEC` 的取指执行保护、RELRO 页保护；真实 libc 的完整符号面。
