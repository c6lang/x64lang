# callstack：C99 产物 rc=134 与原生 rc=0 的定位报告

结论先说：**这是 C99 发射层的一行语义错误，不是 lifter 的问题。**
`src/x64/c99/emit_cf.c6` 的 `cf_switch()` 把 switch 的条件读成了 `in->cond`，
而解析器把 switch 的条件存在 `in->ops[0]`（`in->cond` 只属于 `br`）。
于是每个 switch 都被发射成 `switch (0)`，永远走 `default`；callstack 的
mid-function 跳转因此重新执行函数入口的 `sub $32, %rsp`，把 guest `%rsp`
一路压穿 guest 栈窗口，运行时报
`x64lang: bad guest address 0x00007fffff00fff8 width 8` 并退出 134。

## 1. 复现

夹具：`tests/fixtures/callstack.c`（`cs_midjump_entry`）。原生参照：

```sh
cc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables \
   -fno-stack-protector -fcf-protection=none -fno-pic \
   tests/fixtures/callstack.c -o build/callstack.native
./build/callstack.native >/tmp/native.out; echo "native_rc=$?"   # native_rc=0，211 字节
```

C99 产物（`scripts/c99.sh` 原样使用）：

```sh
sh scripts/c99.sh build/callstack.native build/callstack.c99 --cc cc
./build/callstack.c99 >/tmp/c99.out 2>/tmp/c99.err; echo "c99_rc=$?"
# c99_rc=134
# /tmp/c99.err: x64lang: bad guest address 0x00007fffff00fff8 width 8

# 加上 --opt O0 时宿主栈先溢出，同一根因表现为 139（SIGSEGV）：
sh scripts/c99.sh build/callstack.native build/callstack.o0 --cc cc --opt O0
./build/callstack.o0; echo "o0_rc=$?"    # 139
```

差异只在最后两行：C99 产物在 `retimm rsp=8 ret=ok` 之后停下，
缺少 `midjump rsp=8 ret=ok` 和 `failures=0000000000000000`，说明
`cs_midjump_entry` 的尾块没有跑完。

**替代路径说明**：诊断时 `./build.sh` 是红的（21 行错误，
`build/symbols_build.log` 第一条为
`src/x64/c99/ast.c6:339: 结构体没有成员 'nchunks'`，根因是 c99 的
`struct Module` 与 `src/x64/link.c6:210` 的 `Module` 撞名）。因此上面的
命令实际跑在一个临时镜像 `/tmp/c99diag` 里：内容与工作树一致，只先应用了
`docs/c99-design.md` §6.6 的命名空间约定（`Module`→`IrModule`、
`Insn`→`IrInsn`），`scripts/c99.sh` 和所有 c99 源文件未做功能性改动。
本报告引用的生成物路径形如 `/tmp/c99diag/callstack.c99.d/x64c_code_001.c`。
该替代只影响“怎么把 x64lang 编出来”，不影响下面的根因判断。

## 2. 定位：IR 是对的，C 是错的

IR（`build/callstack.ll:2258` 起的 `x64_0000000000401156_cs_midjump_entry`；
switch 在 `:2292`）：

```llvm
x64entryok9:
  switch i64 %t3, label %L4198742 [
    i64 4198763, label %L4198763
  ]
L4198742:                                    ; 函数入口块（%rip = 0x401156）
  store i64 4198742, ptr %t1
  %t21 = getelementptr %x64.state, ptr %st, i32 0, i32 0, i64 4   ; guest %rsp
  %t22 = load i64, ptr %t21
  %t23 = add i64 0, 32
  %t24 = sub i64 %t22, %t23                  ; sub $32, %rsp
L4198763:                                    ; 函数内 jmp 的尾块（7:）
  store i64 4198763, ptr %t1
  ...
  %t60 = add i64 0, 32
  %t61 = add i64 %t59, %t60                  ; add $32, %rsp
```

`%t3` 是 `%x64.state` 的 member 1（guest `%rip`，见 `src/x64/lift.c6:255`
的布局注释），即间接跳转的目标地址。IR 明确表达了语义：`%rip==0x401156`
走入口块，`%rip==0x40116b`（`7:`）走尾块。入口的 frame check
（`%t4 = state+11` = RET_EXPECTED，`br` 到 `x64entryok9`）也已经通过，
所以问题不在 lift 出的控制流。

对应的 C（`callstack.c99.d/x64c_code_001.c:209`，函数
`x64_0000000000401156_cs_midjump_entry` 从 `:10` 开始）：

```c
Lbb_6:
  switch (0) {                 /* <- 应为 switch (t3) */
  case 4198763ull:
    goto Lbb_8;
    break;
  default:
    goto Lbb_7;
  }
Lbb_7:                         /* 入口块再次执行 */
  uint64_t t150 = 4198742ull;
  memcpy(t1, &t150, 8);
  t21 = (uint8_t *)(st + 32);
```

`switch (0)` 永远命中 `default`，也就是 `Lbb_7`/`L4198742`：先把 guest
`%rip` 写回 `0x401156`，再执行一次 `sub $32, %rsp`，然后又被同一个
`switch (0)` 送回入口块。如此循环，guest `%rsp` 每次减 32，直到越出
guest 栈窗口，在 `0x00007fffff00fff8` 上取 8 字节时被运行时拒绝（134）；
`-O0` 时宿主栈布局先崩（139）。同一份 guest 程序原生运行
（`./build/callstack.native`）rc=0，可见 guest 代码本身没有问题。

## 3. 根因：switch 的条件字段选错

- `src/x64/c99/parse.c6:1318` `parse_switch()`：
  `in->ty = ...; in->ops[0] = parse_value(...); in->nops = 1;`
  **从不写 `in->cond`**。
- `src/x64/c99/parse.c6:1307` `parse_br()` 才写 `in->cond`。
- `src/x64/c99/ast.c6:1792` `ast_print_switch()` 打印的是
  `ty_print(in->ty)` + `val_print(in->ops[0])`，与解析器一致；
  IR 文本能原样来回，也印证了 `ops[0]` 才是 switch 的条件。
- `src/x64/c99/emit_cf.c6:197` `cf_switch()` 却在 `:204` 用了
  `emit.put_value(e, in->cond);`。`in->cond` 对 switch 永远是 0，
  于是 `switch (0)`。

在 callstack 一个产物里 `grep 'switch (0)'` 共 20 处（`x64c_code_001.c`
7 处），即**所有** switch 都退化成只走 default，不只这一个夹具。

## 4. 最小修复（只改 C99 层）

`src/x64/c99/emit_cf.c6:204`：

```c
     emit.put_str(e, "switch (");
-    emit.put_value(e, in->cond);
+    /* switch 的条件在 ops[0]（parse_switch），cond 是 br 的字段；
+       兜底保留 emit.c6 里两个手工构造 sw->cond 的自测节点。 */
+    emit.put_value(e, in->ops[0] != 0 ? in->ops[0] : in->cond);
     emit.put_str(e, ") {");
```

语义：switch 分派读 `ops[0]`；`in->cond` 仅用于 `br`。若想彻底去掉兜底，
同一补丁里把 `src/x64/c99/emit.c6:3355` 和 `:3690` 两个自测节点从
`sw->cond = ...` 改成
`sw->nops = 1; sw->ops[0] = ...`，然后写成 `emit.put_value(e, in->ops[0]);`
即可（`ast.c6:2432` 的单测已经是 `ops[0]` 写法）。

## 5. 验证

在临时镜像里按上面一行修改后重新生成并编译：

```sh
grep -c 'switch (0)' callstack.fix.d/*.c      # 0（修复前 20）
grep -n 'switch' callstack.fix.d/x64c_code_001.c | head
# 209:  switch (t3) {
./callstack.fix >/tmp/fix.out; echo "rc=$?"   # rc=0
cmp /tmp/native.out /tmp/fix.out && echo identical   # identical，211 字节
```

修复后输出完整：`midjump rsp=8 ret=ok` 和
`failures=0000000000000000` 都回来了，和原生逐字节相同。

## 6. 为什么不需要改 lifter

- IR 的 `switch i64 %t3` 与 case 表（`0x40116b -> L4198763`）完全正确，
  `build/callstack.ll:2291-2293`；`%t3` 正是 guest `%rip`，语义没有歧义。
- 入口 frame check 只对 `%rip==0x401156 && ret_expected!=0` 生效，
  callstack 的真实调用满足它，且检查通过后才到出错的 switch；把
  `L4198763` 误当新符号入口的 trap reason 8 从未触发。
- 失败点是一个纯 C 文本生成错误：IR 的 `ops[0]` 被写成了 `cond`。
  改 C99 层即可，lifter 无需改动。

## 7. 风险

1. 一行修复影响**所有** switch：之前的 `switch (0)` 让 case 全部失效，
   修复后任何依赖“意外走 default”的测试都会暴露；这是好事，但要
   跑一遍 `tests/c99/run.sh` 的 switch 相关夹具。
2. `emit.c6:3355`/`:3690` 的自测节点仍写 `cond`；若采用无兜底的
   `ops[0]` 写法而不同时改这两处，c6c 自测会拿到空条件。上面的兜底
   写法可以避免，但长期应统一到 `ops[0]`。
3. 生成 C 的 `case` 值是 `uint64_t`，`switch (t3)` 的类型也是
   `uint64_t`；负数 case（如 `i64 -1` 的 switch）在 C 里按无符号比较，
   与 LLVM switch 的位模式语义一致，本夹具不涉及但回归时应覆盖。
4. 本报告的行号取自修复前的快照；若 `./build.sh` 已因命名空间整合而
   变绿，`emit_cf.c6` 的行号可能整体位移，按函数名 `cf_switch` 定位。

## 8. 结论

`callstack` 的 C99 rc=134（`-O0` 时 139）是 `cf_switch` 读错字段导致的
单点 bug：switch 条件应取 `in->ops[0]`，却取了只属于 `br` 的 `in->cond`。
一行修复即可让产物与原生逐字节一致；lifter 的 IR 与入口 frame check
均正确，不需要改动。