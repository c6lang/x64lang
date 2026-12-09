/* S5f2 fixture, module 0 (negative leg): the same continuation, one
 * instruction too far.
 *
 * sv_main.c's `call *sv_setjmp@GOTPCREL(%rip)` is statically named by its slot
 * row. Here the slot is loaded into %rax first and the call is `call *%rax`:
 * the target is the same function, the shape is the same function, and the
 * instruction after the call is the same block -- but nothing in the image
 * spells the target at the call site, and a register value is not a name. The
 * continuation must stay unnamed, so the run must end in the reason-4 trap at
 * the resume address rather than in 42.
 *
 * The value is the one the positive leg proves correct; only the way it is
 * carried differs, which is what makes this a negative case and not a second
 * positive one.
 *
 * docs/x64lang-direct-d3-plan.md 9f.5. */

__asm__(
".text\n"
".globl sv_run\n"
".type sv_run,@function\n"
"sv_run:\n"
"  sub $0x58,%rsp\n"
"  mov sv_setjmp@GOTPCREL(%rip),%rax\n" /* the slot's value, in a register */
"  lea 0x8(%rsp),%rdi\n"
"  call *%rax\n"
"  test %rax,%rax\n"
"  jne 1f\n"
"  mov $0x1,%esi\n"
"  lea 0x8(%rsp),%rdi\n"
"  call *sv_longjmp@GOTPCREL(%rip)\n"
"1:\n"
"  add $0x58,%rsp\n"
"  mov $0x2a,%eax\n"
"  ret\n"
".size sv_run,.-sv_run\n"
".globl _start\n"
".type _start,@function\n"
"_start:\n"
"  call sv_run\n"
"  mov %eax,%edi\n"
"  mov $0x3c,%eax\n"
"  syscall\n"
".size _start,.-_start\n"
);