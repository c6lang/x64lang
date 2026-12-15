# Chrome 8 片产物首个运行时墙：根因、修复与重 lift 后的新第一墙

日期：2026-12-15 · 主机：44 核 Xeon · Node.js v24.13.1 ·
旧产物：`/media/winger/_dde_data/xl-out/mm2/chrome.wasm.0..7`（只读，未改动）·
修复版产物：`/media/winger/_dde_data/xl-out/r6/chrome.wasm.0..7`（本工作树重新 lift）·
关联 c6os 记录：`docs/chrome-runtime-first-run.md`（c6os 树，§七）。

## 〇、结论

旧 mm2 产物的第一墙（guest PC `0x18935565`、reason 6 `misaligned SSE memory operand`、
exit 132、stdout 0 B）**不是 syscall 缺口，也不是 `movaps` 指令翻译错误，而是提升器
在 `_start` 之前调用 IFUNC resolver / ELF constructor 时给 guest 栈设置了错误的入口
奇偶性**：

- Chrome 的 libglib 等静态/动态 DSO constructor 在 `_start` 之前由 direct 后端的
  wrapper 代码调用；这些函数是普通 SysV guest 函数，入口必须像 `call` 之后一样
  `rsp % 16 == 8`。
- 修复前 `src/x64/wasm/module.c6` 的 `wm_ifunc_push_state`、`wm_body_ifuncs`、
  `wm_init_call` 在 `WG_EXPECT=0`（表面返回到宿主帧的哨兵，**不压入 guest 返回地址**）
  下直接把 `rsp` 设为 `l->stack_top`（`0x7fffff810f00`，`% 16 == 0`）。被调 guest
  函数执行 `push %rbp; mov %rsp,%rbp` 后 `rbp % 16 == 8`，后续
  `movaps %xmm3,-0x30(%rbp)` 地址未 16 对齐而触发 reason 6。
- 修复：新增 `wm_guest_call_rsp(WLower *l) = l->stack_top - 8`，仅用于上述三处
  wrapper 对普通 guest 函数的调用；进程入口 `wl_prologue` 仍保持 `rsp = stack_top`
  （与 `[rsp]=argc` 的 Linux 进程入口布局一致）。被调函数 `ret` 弹掉 `stack_top-8`
  的占位字后回到 wrapper，不破坏 `stack_top` 以上的初始栈。
- 旧 mm2 产物内已经编译进旧常量，**修复 host 不能改变旧 wasm**；旧 8 片用新 host
  重跑仍在 `0x18935565` reason 6。用修复版 x64lang 重新 lift 的 r6 8 片已经跨过
  `0x18935565`（`movaps` 完成并返回），在 direct_host 与 c6os adapter 上均停在
  **新第一墙：guest trap `0x1892ff39` reason 3（`int3`，undefined instruction），
  exit 132，stdout 0 B**。新墙发生在分配器初始化向软 MMU/宿主请求 32 GiB `mmap`
  失败后的 `int3` 致命路径，与栈对齐无关。
- 回归：新增 DSO constructor 与 IFUNC 两个对齐敏感 fixture（`init_parity`、
  `ifunc_parity`）；修复前基线 x64lang 对两者均发 reason 6 trap，修复后均 exit 0；
  另在 `tests/direct_host.mjs` 保留 opt-in `--trap-dump` 诊断（默认产物/默认运行
  字节不变）。

## 一、旧产物 trap 现场

旧 mm2 8 片用 `tests/direct_host.mjs --timing --trap-dump --expect-exit 0` 运行：

```text
info: timing total: modules=8 compile=12331.226ms instantiate=191.809ms run=337.248ms table_rows=520222 shared_globals=10
x64lang: guest trap at 0x0000000018935565 reason 6 (misaligned SSE memory operand)
FAIL: /media/winger/_dde_data/xl-out/mm2/chrome.wasm.0: exit code 132, want 0
```

trap 时 guest 状态（`--trap-dump` 读线性内存 `0x100` 的 GPR spill 与 `0x800` 的 XMM spill）：

```text
rip=0x0000000018935565 reason=6 (misaligned SSE memory operand)
rax=0x0000000000000000 rcx=0x0000000000000000 rdx=0x0000000000000000
rbx=0x0000000020d890c0 rsi=0x0000000000000008 rdi=0x00007fffff810ca8
r8 =0x0000000000000000 r9 =0x0ee9c49f7a55300b r10=0x0000000000000000
r11=0x0000000000000000 r12=0x0000000000000000 r13=0x0000000000000000
r14=0x00007fffff810d70 r15=0x00000000209fb158 flags=0x0000000000000012
rsp=0x00007fffff810cf8 (rsp % 16 = 8)
rbp=0x00007fffff810d58 (rbp % 16 = 8)
```

rbp 链（每个 `[rbp]` 是上层 rbp，`[rbp+8]` 是返回地址）：

```text
#0 rbp=0x00007fffff810d58 [rbp]=0x00007fffff810dd8 [rbp+8]=0x0000000018943f74
#1 rbp=0x00007fffff810dd8 [rbp]=0x00007fffff810e68 [rbp+8]=0x000000001893b259
#2 rbp=0x00007fffff810e68 [rbp]=0x00007fffff810e98 [rbp+8]=0x000000001893abdd
#3 rbp=0x00007fffff810e98 [rbp]=0x0000000020f53d60 [rbp+8]=0x0000000020f6e4e9
#4 rbp=0x0000000020f53d60 [rbp]=0x0000000000000000
```

栈顶仍保留着初始进程栈（`_start` 还没有消费它）：

```text
[0x00007fffff810f00] = 0x0000000000000001   (argc = 1)
[0x00007fffff810f08] = 0x0000000000000300   (argv[0])
[0x00007fffff810f18] = 0x0000000000000307   (envp[0])
[0x00007fffff810f28..] = auxv (AT_PHDR=3, AT_PHENT=0x40, ...)
```

`0x18935565 - 0x10000000 = 0x8935565`，对应 `/usr/lib/chromium/chromium`
`.text 0x89353e0` 函数：

```text
89353e4: 55                 push   %rbp
89353e5: 48 89 e5           mov    %rsp,%rbp
89353e8: 41 56              push   %r14
89353ea: 53                 push   %rbx
89353eb: 48 83 ec 50        sub    $0x50,%rsp
...
8935560: 41 0f 10 5e 30     movups 0x30(%r14),%xmm3
8935565: 0f 29 5d d0        movaps %xmm3,-0x30(%rbp)   <-- 旧 trap PC
...
893557c: e8 3f f7 ff ff     call   8934cc0
8935590: 48 83 c4 50        add    $0x50,%rsp
8935594: 5b                 pop    %rbx
8935595: 41 5e              pop    %r14
8935597: 5d                 pop    %rbp
8935598: c3                 ret
```

## 二、根因证明

1. **trap 时 `_start` 栈入口仍原封不动**：`0x7fffff810f00` 仍是
   `[argc=1][argv0=0x300][NULL][envp0=0x307][NULL][auxv...]`，且栈上没有
   `_start` 的返回地址。说明 trap 发生在 `_start` 之前、由 wrapper 的
   IFUNC/constructor 执行路径进入的 guest 函数中。
2. **帧链每一步都偏 8**：`#0..#3` 的 `rbp % 16` 全部为 8（`0x...d58`、`0x...dd8`、
   `0x...e68`、`0x...e98`），而 SysV guest 函数经 `push %rbp; mov %rsp,%rbp`
   后 `rbp % 16` 应为 0。`#3` 返回地址 `0x20f6e4e9` 是 libglib constructor 的
   调用者，随后进入 `0x8943f74 -> 0x893b259 -> 0x893abdd` 的 Chrome/libc 调用链。
3. **wrapper 调用点**：修复前 `src/x64/wasm/module.c6` 中：
   - `wm_ifunc_push_state`：设置 guest 状态并把 `rsp` 设为 `l->stack_top`，再以
     `WG_EXPECT=0` 调 resolver；
   - `wm_body_ifuncs`：对每个 resolver 重新把 `rsp` 设为 `l->stack_top`；
   - `wm_init_call`：对 constructor 同样设置 `rsp = l->stack_top`。
   `WG_EXPECT=0` 时 wasm 调用的返回由宿主帧接收，不会往 guest 栈压返回地址；
   但 guest 被调函数本身仍是普通 SysV 函数，需要 `call` 后 `rsp % 16 == 8`
   的入口状态。`stack_top` 低 16 位为 0（`0x7fffff810f00`），因此入口
   `rsp % 16 = 0`，`push %rbp` 后 `rbp % 16 = 8`，`-0x30(%rbp)` 地址落在
   `...d28`（%16=8），`movaps` 触发 reason 6（`rsp` 此时为 `...cf8`）。
4. **不是 `movaps` lowering 问题**：`movaps` 的地址检查正确捕获了未对齐；
   同一条指令在修复后（`rbp` 对齐）正常执行并继续调用 `0x8934cc0`。

## 三、修复

在 `src/x64/wasm/module.c6` 增加：

```c
/* rsp for a wrapper's ordinary guest call: an IFUNC resolver or a constructor
 * is a SysV callee, so at its entry rsp % 16 == 8 (the state after a call pushed
 * an 8-byte return address). The wasm call itself uses the host-frame sentinel
 * WG_EXPECT=0, so there is no guest return word to push; reserve one word just
 * below stack_top so ret pops it and restores rsp == stack_top. */
static u64 wm_guest_call_rsp(WLower *l)
{
    return l->stack_top - 8ull;
}
```

并将三处 wrapper 调用前的 `(i64)l->stack_top` 改为
`(i64)wm_guest_call_rsp(l)`：

- `wm_ifunc_push_state`（resolver 调用）；
- `wm_body_ifuncs`（每个 resolver 前的状态重置）；
- `wm_init_call`（constructor 调用）。

进程入口 `wl_prologue` 保持 `rsp = l->stack_top`，因为 Linux `_start` 的 ABI 是
对齐的栈顶加 `[rsp]=argc`，不能改成 `-8`。

## 四、回归 fixture 与诊断

### 4.1 新 fixture

- `tests/fixtures/init_parity.c`：共享库 `libinitparity.so` 的 `.init_array`
  constructor，含 `push %rbp; mov %rsp,%rbp` 和 `movaps %xmm0,-0x10(%rbp)`，
  通过内联汇编记录 `rsp`/`rbp` 奇偶性；运行后打印 `PARITY 0` 并设置
  `ctor_ran`，`init_parity_value()` 返回 42（仅当 constructor 已跑）。
- `tests/fixtures/init_parity_main.c`：PIE `_start`，仅当
  `init_parity_value()==42` 时 exit 0。必须动态链接 `libinitparity.so`，因为
  静态 ET_EXEC 在 `src/x64/lift/initfini.c6` 的 `lf_plan_inits` 中不会生成
  wrapper init 行。
- `tests/fixtures/ifunc_parity.c`：静态 IFUNC resolver `pick()` 做同样的
  对齐 SSE 存储检查，仅在 resolver 返回 42 且 `seen_parity==0` 时 exit 0，
  覆盖 wrapper 的 IFUNC resolver 调用路径。

修复前基线 `x64lang`（sha256 `6d7dff1c8f5ab13caa5e109e21259a1710cd80bf750248ab24a9c9b4beac2532`）
对两个 fixture 的 lift 结果：

```text
init_old.wasm  -> guest trap at 0x000000001100101a reason 6, exit 132
ifunc_old.wasm -> guest trap at 0x0000000000401027 reason 6, exit 132
```

修复版 `x64lang`（sha256 `46a3d97469e1bbd374388aa1ed341cd649a53aa35c3d324e310e721147ec1aed`）：

```text
init.wasm  -> exit 0, stdout "PARITY 0"
ifunc.wasm -> exit 0
```

`tests/run.sh` 新增构建与 5 条断言：native `init_parity_main` 退出 0 且输出
`PARITY 0`；direct backend 能 lift `init_parity_main`；direct_host 运行退出 0
且 stdout 与 native 相同并含 `PARITY 0`；direct backend 能 lift `ifunc_parity`；
direct_host 运行 `ifunc_parity` 退出 0。

### 4.2 `--trap-dump`

`tests/direct_host.mjs` 新增 opt-in `--trap-dump`：仅在 guest trap 时从线性内存
`0x100` 读 GPR（`rsp`/`rbp` 及其 `%16`）、`0x180` flags，打印栈窗口、`[rbp-0x40..+0x80]`
与 rbp 链（每层读保存的 rbp 和返回地址）。不加该 flag 时输出与产物字节不变，也
不修改被运行的 wasm。此诊断用于上面的现场抓取和后续新墙定位。

## 五、门禁与负控

修复版 `x64lang` 下：

| 门禁 | 结果 |
|---|---:|
| `tests/insns.sh` | **549 ok** |
| `tests/program_module.sh` | **56 ok** |
| `tests/split_proto.sh` | **89 ok** |
| `tests/m4_table_dispatch.sh` | **31 ok** |
| `tests/d5_slim.sh` | **33 ok** |
| `tests/direct_host_split.sh` | **23 ok** |
| `tests/run.sh`（完整） | **1116 ok, 1 skip**（比基线 1108 ok 多 8 条：3 个新 fixture 构建 + 5 条 D3 断言）；17 条 `FAIL:` 与 `/media/winger/_dde_data/xl-out/base-fails.txt` 逐行一致（均为既存失败） |

四个负控（输入 busybox 产物 `d8fafc4672e1a57ebbca83fa076db0904276801dbf2f4ca9aff84aec29002d65`）

```text
--no-peephole                      67237c366dc63c49c37989b41ae59d65256ba7e82e67eca251f683a2cd5b3303
default                            0a87d44e93106d87843e6a12a5250358dd45f06d34f48244ca4fbc8413884acd
--no-peephole --direct-stack-guard 0b0b0c6f5a67f31b4f18890271842e6529e7381f606208e07cd54a383b1c59d3
default --direct-stack-guard       f215085a267249afbcf65af1106100176e9d3915afa0fdf53dda40eb537980e5
```

四个 sha256 与修复前逐字节一致。

## 六、重新 lift 的 r6 产物与运行结果

### 6.1 产物

用修复版 x64lang 以同样参数重新 lift 到 `/media/winger/_dde_data/xl-out/r6/`：

```sh
cd /tmp/xl-r6
X64LANG_TIMING=1 ./build/x64lang /usr/lib/chromium/chromium \
  --backend=direct --soft-mmu --lift-all --skip-undecodable --recover-entries \
  --direct-stack-guard --lib-path /usr/lib/x86_64-linux-gnu \
  --lib-path /usr/lib/x86_64-linux-gnu/pulseaudio --argv chrome \
  --split-module 8 --lift-jobs 8 --stats \
  -o /media/winger/_dde_data/xl-out/r6/chrome.wasm
```

lift 结果 `direct.emit=531281.3 ms`；8 片字节数仍为 7,191,794,962 B（与 mm2 相同）。
只有 leader 片 0 的 sha256 变化，follower 片 1..7 与旧 mm2 **逐字节 sha256 完全相同**，
佐证修复只影响 `module.c6` 在 leader 中生成的 wrapper 代码：

```text
old mm2 chrome.wasm.0: 842f60b209cf67f85211df9ac6fd3af960b087709a9e42112d1e87b9d23f42e4
new r6  chrome.wasm.0: 69866e80dc648a09869a4894a8f16af6defdd35492abcd13e99c267bb05da2a7
slices 1..7 sha256: 与 mm2 chrome.sha256 完全相同
```

### 6.2 旧 mm2 8 片 + 修复版 host（仍 trap，预期）

`/media/winger/_dde_data/xl-out/mm2/chrome.wasm.0..7` 未改动，用带 `--trap-dump`
的新 host 运行仍在旧 trap：

```text
info: timing total: modules=8 compile=12331.226ms instantiate=191.809ms run=337.248ms
x64lang: guest trap at 0x0000000018935565 reason 6 (misaligned SSE memory operand)
FAIL: .../mm2/chrome.wasm.0: exit code 132, want 0
```

### 6.3 新 r6 8 片 + `direct_host.mjs`（跨过原 trap，撞新墙）

```sh
cd /tmp/xl-r6
node tests/direct_host.mjs /media/winger/_dde_data/xl-out/r6/chrome.wasm.0 \
  --part /media/winger/_dde_data/xl-out/r6/chrome.wasm.1 ... --part ...7 \
  --timing --trap-dump --expect-exit 0 --save-out /tmp/r6-new-guest.out
```

实测：

```text
info: timing total: modules=8 compile=12062.792ms instantiate=189.083ms run=339.598ms table_rows=520222 shared_globals=10
FAIL: .../r6/chrome.wasm.0: exit code 132, want 0
ok: .../r6/chrome.wasm.0: host ran the guest through the exported _start
trap-dump: rip=0x000000001892ff39 reason=3 (undefined instruction)
```

- **已跨过旧 PC `0x18935565`**：新 trap 的 rbp 链中段包含
  `#2 rbp=0x00007fffff810d50 [rbp+8]=0x18943f74`（即旧 trap 所在函数
  `0x89353e0` 的帧）；它完成了 `movaps` 并 `call 0x8934cc0`，随后在更深调用中
   trap。新 trap 时：
  - `rsp=0x00007fffff810c70`（`rsp % 16 = 0`），`rbp=0x00007fffff810c90`
    （`rbp % 16 = 0`），`rbp` 链 `%16` 均为 0：对齐修复生效。
  - guest 退出码 132；`--save-out` 0 B（guest stdout 为空；guest stderr 仅
    runtime 的 75 B trap 诊断 `x64lang: guest trap ...`）；没有到达任何
    `write`/`exit_group`。
- **新墙现场**：rip `0x1892ff39` = chromium `.text 0x892ff39`，指令字节 `cc`（`int3`）；
  其后是 `0f 0b`（`ud2`）。trap 前栈帧与寄存器表明它位于
  `0x892fef0`（致命错误处理函数）里，由 `0x8934cc0` 的 `0x8935256: call 0x892fef0`
  进入。`0x8934cc0` 是分配器初始化路径；它在 `0x8934d58` 调用
  `0x892f970`，请求 `0x800000000`（32 GiB）的映射（`rsi=0x800000000`、
  `rdx=0x800000000`，`0x892fc40` 最终调用 `mmap64@plt`）。direct wasm 模块的
  soft-MMU `mmap` 窗口行实际是 **16 MiB**（`src/x64/wasm/module.c6:6996`：
  `soft.rows[2].size = 0x1000000ull`；旧记录里的 256 MiB
  `MMAP_SIZE_NATIVE=268435456` 属于 native C99 后端），且请求带非零 hint
  （由 `0x892feb0` 产生、对齐到 32 GiB 的 `0xed000000000`）落在窗口外，
  shim 返回 `-EINVAL`（errno=22，写入全局 `0x10d82030`；trap 时 `rdx=0x16`
  即 22）。映射失败后
  致命处理函数用 `0x5979020` 构造 `"error"` 消息（trap 时
  `rsi=0x16cd609` 指向该字符串，`rdi=rbx=0x7fffff810c70` 栈上为
  `0x202000726f727265` = `"error \0 "`），最后执行 `int3`，x64lang 将其作为
  reason 3（undefined instruction）上报并 exit 132。**这不是对齐问题**，而是
  soft-MMU/宿主 mmap 模型无法满足该 32 GiB 预保留映射导致分配器走 `int3`
  致命路径。

### 6.4 新 r6 8 片 + c6os adapter（同址同因）

用 c6os 树 `web/x64-alpine/web/adapter.mjs`，`createRuntime({guestModules})`，
`argv=["chrome","--version"]`（直接传 `guestModules`，未挂 slice-loader）：

```text
slice compile: 8 片合计 17012.7 ms
instantiate=565.1ms followers=7 guestIsGroup=true
run=174.0ms res={"exitCode":132,"exitNr":null,"returned":false,"forkCount":0,"execCount":0}
stdout(0 B)=""
syscalls={"getrandom":4}
traps=[{"kind":"direct-trap","pid":1,"pc":null,
        "message":"x64lang: guest trap at 0x1892ff39 reason 3","exitCode":132}]
guestCalls=6 kernelCalls=4 exitCode=132
```

adapter 路径与 direct_host 同址同因：都跨过 `0x18935565`，停在 `0x1892ff39`
reason 3，exit 132，stdout 0 B；新墙仍与 argv/c6os kernel 无关，属于分配器初始化
的 32 GiB 映射/软 MMU 窗口模型。

## 七、复现与证据文件

- 修复源码：`src/x64/wasm/module.c6`；回归 fixture：
  `tests/fixtures/init_parity.c`、`init_parity_main.c`、`ifunc_parity.c`；
  测试与诊断：`tests/run.sh`、`tests/direct_host.mjs`。
- 旧产物的 `--trap-dump` 运行日志：`/tmp/r6-run-fixed.log`（旧 mm2，仍 trap 0x18935565）。
- 新 r6 lift 日志：`/tmp/r6-chrome-lift.log`；输出目录：
  `/media/winger/_dde_data/xl-out/r6/chrome.wasm.{0..7}`；sha256：
  `/tmp/r6-chrome.sha256`。
- 新 r6 direct_host 运行日志：`/tmp/r6-new-direct.stdout`、`/tmp/r6-new-direct.stderr`；
  guest stdout/stderr 捕获：`/tmp/r6-new-guest.out`（0 B）、`/tmp/r6-new-guest.err`（75 B
  runtime trap 诊断）；adapter 运行日志：`/tmp/r6-chrome-run/adapter-version.log`、
  `/tmp/r6-chrome-run/adapter-multi.0.json`。
- 门禁日志：`/tmp/r6-gate-{insns,program_module,split_proto,m4_table_dispatch,d5_slim,direct_host_split}.log`；
  负控日志与产物：`/tmp/r6-neg/`。
- fixture 基线/修复对照 lift 与运行记录：`/tmp/r6-fix/`（旧/新 `init.wasm`、`ifunc.wasm`）。

## 八、第二堵墙（32 GiB PartitionAlloc GigaCage）

`0x1892ff39` 这一新墙的完整分析、窗口数字更正（direct wasm 的 mmap 行是
16 MiB，不是 256 MiB）、Chrome flag 实测、cage hack 越过 mmap 后在
`0x1892f845` 撞 reason 4 的过程，以及分类结论（structural wasm32 4 GiB
VA 限制），见独立文档 `docs/chrome-second-wall.md`。其中 `.rodata` 的
16 MiB 整节扫描上限（以及重 lift 后暴露的 rel32 表种子与 synthesised body 冷块扩展问题）
已根因修复、加入回归并重 lift 复测，见该文档新增的 §七。
