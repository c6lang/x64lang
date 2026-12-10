# --win-fast 内联探针与 @x64_win_find 语义对齐修复设计（sub-067）

## 0. 背景与证据

- sub-050 PTY 实测（产物 app 181,355,208 B，`--win-fast` + C99 后端全量重生成，
  8972 fn）：30 s 内 0 B 输出、无 first-frame、idle 100%、SIGINT 后 rc=-2 且
  escapes=[]（进程在信号处理安装前就自旋在启动路径，从未进 TUI）。
- 同协议 basegen（default-off）对照：first-frame 0.427 s、正常进 TUI、rc=0。
- 结论（sub-050）：回归隔离至 --win-fast 探针路径；点名
  `machine.c6 win_fast_ptr_dyn` 与 `addr.c6` 助手不一致。
- 本设计先对照三方实现列候选，再以最小复现逐条判别，最后单点修复。

## 1. 三方对照基础

### 1.1 权威窗口 memo：`@x64_win_find`（src/x64/lift/addr.c6:370-474，memo 探针 379-397）

命中条件（全部 unsigned，ENTRY 块内联计算后 `br i1 %mvalid, %mhit, %wsearch0`）：

```
%mgok    : memo_gen == win_gen                     (icmp eq, i64)
%mnz     : width >u 0                              (icmp ugt)
%mwok    : width <=u memo_size
%mlim    : memo_size - width
%moffok  : (addr - memo_base) <=u %mlim            (减法回绕即拒绝越界)
%mfit    : %mnz & %mwok & %moffok
%minrange: (memo_next == -1) | (addr <u memo_next) (后继行下界)
%mvalid  : %mgok & %mfit & %minrange
```

未命中回落 `%wsearch0` 二分搜索（`wcheck` 块复核同一接受规则，含 `%nz`），
命中回填 memo（`whit` 写 base/size/ptr/gen/next）。`@x64_win_add` 每次插入
`@x64_win_gen += 1`（addr.c6:344-348），使旧 memo 整表失效。

### 1.2 权威 perm：`x64_perm_allows`（wasm/x64_runtime.c:3019-3062）

```
width==0 || !g_prot_any            -> 1 (允许)
addr > ~0ULL-(width-1)             -> 1 (回绕守卫)
page == last_page 且(home slot gen==g_tlb_gen && slot.page==page)
                                   -> prot 位 (READ=1 / WRITE=2)
否则逐页 x64_page_perm_for(...)     -> 任一页缺位即 0
```

TLB 布局冻结（wasm/x64_runtime.c:2780-2805）：65536 槽 × 16 B，
`page i64 @0, gen u32 @8, prot u8 @12`，`slot=((page>>12)^(page>>22))&65535`；
`g_tlb_gen` 初值 1（冷槽 gen=0 永不命中）；只有 `x64_page_put/del` 与
`x64_page_perm_for` 尾部重填写槽，mmap 窗页从不入槽。

### 1.3 内联窗口探针：`win_fast_ptr_dyn`（src/x64/machine.c6:2045-2115）

逐项与 1.1 对照后，命中计算为：

```
gok    : fill == gen                                  ✓ 同 1.1
off    : addr - mbase                                 ✓
wok    : width <=u msize                              ✓
offok  : off <=u (msize - width)                      ✓
fit    : wok & offok                                  ✗ 缺 width>0 项!
inrange: (mnext==-1) | (addr <u mnext)                ✓
valid  : gok & fit & inrange                          ✗ 同上
```

命中边 `%x64wf`：`host = memo_ptr + off`（store 时先 `call @x64_smc_check(%st,addr,width)`
再 join）；未命中边 `%x64ws`：load 调 `@x64_addr`、store 调 `@x64_store_addr`；
`%x64wj` phi 合并。load 的编译期宽度在 `checked_ptr`（machine.c6:2137）以
`width != 0` 守卫、永不进入探针；store 的宽度是动态 SSA 值，经
`emit_store_addr_call`（machine.c6:2500-2504）无条件进入探针动态宽度路径。

### 1.4 内联 perm 探针：`perm_probe`（src/x64/machine.c6:1407-1492）

与 1.2 对照：`g_prot_any==0` 直通 join ✓；`end=addr+width, nocarry=(end>=u addr)` ✓；
`single=(page==((end-1)&~4095))` ✓；`nz=(width>u 0)` ✓；
`idx=((page>>12)^(page>>22))&65535, boff=idx<<4`，GEP `[1048576 x i8]` ✓；
`pok=(slot.page==page)`、`gok=(slot.gen==g_tlb_gen)` ✓（偏移 8 i32 / 12 i8 与冻结布局一致）；
`bit = prot & (write?2:1)` 与 `X64_PERM_READ=1/X64_PERM_WRITE=2` 一致 ✓；
其余一律落 `%x64ps` 调 `@__x64_perm_read/__x64_perm_write` ✓。

### 1.5 SMC：`@x64_smc_check`（addr.c6:734-748 定义，链体 622-722 与 `@x64_store_addr` 共享）

store 探针命中边调用之；链体以 `%st` 状态块 member 1（rip）调 `@__x64_smc`
后 `unreachable`，未命中任何 PF_X 段则 `ret void`。语义与 `@x64_store_addr`
入口链逐字节相同（同一 `lf_emit_smc_chain` 生成）。

### 1.6 头部声明（src/x64/lift.c6:954-968）

仅 `--win-fast && !soft-mmu` 时 emit `@g_perm_tlb=[1048576 x i8]`、
`@g_tlb_gen/@g_prot_any i32` external global；分发侧
`src/x64/lift/dispatch.c6:1232` 仅此时 emit `@x64_smc_check` 定义。
CLI 拒绝路径在 src/main.c6:2328-2338（`--soft-mmu` / `--backend=direct` 均 exit 2）。

## 2. 候选差异与判别实验

### C1 窗口命中缺 `width > 0` 项（已确认静态差异）

- 位置：machine.c6 `win_fast_ptr_dyn` 的 `fit` 计算（对照 addr.c6:386 `%mnz`）。
- 后果：动态宽度 store 为 0 时，探针可在 `addr==memo_base`（冷 memo
  base=0/size=0 时 `offok` 要求 addr<=0）或 memo 已填充且宽度 0 落在行内时
  **误命中**，返回 `memo_ptr+off` 而非走 `@x64_store_addr -> @x64_addr ->
  @x64_win_find` 的拒绝路径（`wcheck` 的 `%nz` 为假 -> null -> `@__x64_bad_addr` trap）。
  即：非法零宽 store 被静默放行并写入 memo 行内偏移处。
- 可达性审计：load 路径编译期宽度 `!=0` 守卫使之不可达；store 路径全部调用方
  （`store_ptr_addr` op->size、`emit_call_push` 常量 8、push 的
  `store_width(size)`、string `store_at` 的元素 size）当前均传编译期常量 ≥1，
  故该差异**静态确证但当前可达性存疑**——若复现证明 store 宽度恒 ≥1，
  则 C1 不是启动自旋的根因，仍须按题面要求补齐对齐（语义正确性），
  根因另找（见 C6/C8）。
- 判别实验：① 审计全部 `emit_store_addr_call` 调用方宽度来源（已完成，见 §3）；
  ② 在探针发射点加 width>0 项后以自制 fixture 对照 `.ll` 差异面；
  ③ 若 fixture 出现零宽 store 误命中，C1 为根因；否则排除。

### C2 gen 失效处理

- 对照：内联探针与 `@x64_win_find` 均读活的 `@x64_win_gen/@x64_win_memo_gen`
  并要求相等；`@x64_win_add` 递增 `win_gen` 使两者同时失效。静态一致。
- 判别实验：`tests/win_table.sh` 本身不走 --win-fast；复现时以 win-fast 版
  `.ll` 链接同驱动，验证 win_add 后新窗可达、旧 memo 不误命中（行尾精确边界）。

### C3 perm 位掩码（rwx vs 只读）

- 对照：`bitv = write ? 2 : 1` 与 `X64_PERM_WRITE=2 / X64_PERM_READ=1` 一致；
  `x64_prot_to_perm` 的 PROT_WRITE=>R|W(3) 亦在位测内。静态一致。
- 判别实验：`tests/fixtures/mprotect_sw.c` 九模式（PROT_NONE 读/写 fault、
  PROT_READ 写 fault、`write(2)` 入 PROT_NONE 得 -EFAULT、munmap 后 fault、
  image/stack 页保护）以 --win-fast 逐模式复跑，输出须与 native 逐字节相同、
  fault 模式 lifted rc=134。任一模式输出/码漂移即 C3（或 C4）成立。

### C4 跨窗 / 尾页处理

- 对照：探针 `offok` 与 `%inrange`（`addr < memo_next`）与 1.1 逐项相同；
  行尾跨界（`addr+width` 超 memo_size）`offok` 为假 -> 回落搜索拒绝，
  与权威路径一致。静态一致。但注意探针命中只看 memo 一行：
  访问落在 memo 行外但在其它行内时必然 miss 回落（正确，仅性能）。
- 判别实验：自制两页 fixture——mmap 两页、交替读写两页、跨页加载
  （页尾 8 字节读）、mprotect 切换页 0 为 PROT_READ 后继续读、再切回 RW 写；
  --win-fast 开/关两版输出与 rc 须一致。

### C5 store/load 路径不对称

- 对照：load 探针在 `checked_ptr` 内、编译期宽度守卫 `width!=0` 之后；
  store 探针在 `emit_store_addr_call` 内、动态宽度无守卫（C1 的根源）；
  且 store 命中边多一步 `@x64_smc_check`，load 无（与权威路径一致：
  `@x64_store_addr` 本就先跑 SMC 链）。跳转不对称本身与权威等价，
  唯一实质差异即 C1 的宽度守卫缺失。
- 判别实验：同 C1 审计 + C4 fixture 中读写混合序列；观察 store 侧是否
  出现 load 侧没有的行为漂移。

### C6 `@x64_smc_check` 副作用与 `%st` 假设

- 对照：命中边调用 `@x64_smc_check(ptr %st, ...)`，链体读 `%st` member 1 为 rip
  调 `@__x64_smc`。所有 store 调用方均在带 `%st` 形参的 guest 函数体内发射，
  静态成立。但 store 命中边此后**每次 guest store 多一次函数调用 + 全 PF_X
  段链扫描**——若链体在 C99 后端翻译后退化（如段数多时线性链被翻译成
  深嵌套或热点符号），可表现为启动期 CPU 满载“自旋”（实际在 SMC 链内空转），
  与 SIGINT 前未进 TUI 的证据相容。
- 判别实验：复现自旋后以 `perf record/report`（或 gdb 采样 bt）取第一热点
  符号+地址：若落在 `x64_smc_check`/`__x64_smc` 链或其展开体，C6 成立；
  若落在探针命中边本身/phi join 附近，则回到 C1/C8。

### C7 memo_ptr 未填充 / 空 memo 边

- 对照：冷 memo（size=0, ptr=null, next=-1, gen=-1）：宽度≥1 时 `%mwok` 为假必 miss ✓；
  宽度 0 时与 C1 同源（仅 addr==0 时误命中且 host=null+0）。
  已填充 memo 的 ptr 来自 `whit` 的行 ptr（lifter 行均为全局背面，非 null），
  静态成立。
- 判别实验：冷启动首访即 store 的 fixture（C4）覆盖；与 C1 合并判定。

### C8 探针块形状与后端（C99）翻译交互

- 背景：sub-050 的 wf 产物为 C99 后端（`x64c_code_*.c`）。探针把每次访问
  从“一次调用”膨胀为 3 个基本块 + phi join + perm 探针 3 块（共 ~6 块/访问点，
  258k perm 调用点量级）。若 C99 发射器对 phi 边/`br` 目标/`select` 形状有
  翻译缺陷（如 join 块赋值未在某条边执行、陈旧指针被用），可表现为
  错误指针写入 -> guest 状态损坏 -> 启动期死循环，且 .ll 与 IR 后端（clang）
   native 链接可能正常——与“两版 .ll 须逐字节、fix 限于 emitter 侧”的题面
  约束相容（修复 = 让内联探针块形状与权威助手逐项同形）。
- 判别实验：同一 fixture 分别走 `--backend=ir`（native 链接运行）与
  `--backend=c99`（生成源码 gcc 编译运行），--win-fast 开/关四象限：
  若仅 C99+win-fast 自旋而 IR+win-fast 正常，C8 成立且热点在生成的 C 代码；
  两后端都自旋则回到 C1/C6 语义根因。

## 3. 调用方宽度审计（C1 可达性）

`emit_store_addr_call(l, addr_tmp, width_tmp)` 全部动态宽度调用方：

| 调用方 | 宽度来源 | 值域 |
|---|---|---|
| machine.c6 `store_ptr_addr` | `(u64)op->size` | 操作数尺寸，≥1 |
| machine.c6 `emit_call_push` | `add i64 0, 8` | 恒 8 |
| lower/int.c6 push | `store_width(size)`，size=ins->dst.size | ≥1 |
| lower/m1.c6 `push_value` | `store_width(size)` | ≥1 |
| lower/string.c6 `store_at` | `add i64 0, size`，元素 size | ≥1 |

load 侧 `checked_ptr` 编译期宽度 `width!=0` 守卫（machine.c6:2137）已排除零宽。
结论：C1 为**确证的语义差异**，但当前调用方不产生零宽 store；
因此它单独不能解释启动自旋，须以 §2 复现（尤其 C6/C8 判别）定根因，
修复仍按题面做“逐项对齐”的单点修正（补 `width>0` 项），
不顺手重构其它路径。

## 4. 修复计划（复现定根因后执行）

1. `win_fast_ptr_dyn` 的 `fit` 补 `%nz = icmp ugt i64 width, 0` 项，
   与 addr.c6:386 逐项同形（恒为修复项，单点）。
2. 若复现证明根因在 C6/C8（探针块形状/后端交互），在同一函数内做最小
   形状对齐（不改命中语义、不动权威助手），并以四象限复现回归验证。
3. default-off `.ll` 须与修复前逐字节相同（`cmp` 出示）：
   修复只触及 --win-fast 发射分支，off 路径不 emit 探针，天然满足；
   仍以实测 cmp 为准。
4. 门禁：build.sh、linux_abi_native（all 60）、mprotect_sw（69）、
   win_table、ir 三数、m3_cache（65 ok）、sigdeliver（PASS，240 s）、
   --win-fast 两拒绝路径（exit 2 且不产文件）。

## 5. 复现记录（执行后回填）

（步骤 2 的数字与热点在此回填。）
