/* S5f2 fixture, module 0 (positive leg): the setjmp continuation.
 *
 * sv_run calls sv_setjmp through its GOT slot -- `call *sv_setjmp@GOTPCREL(%rip)`,
 * which is what every -fno-plt build (a distro libc included) does -- so the
 * call is an indirect transfer whose only static name is a relocation row.
 * sv_longjmp then jumps back to the instruction after that call: a block in the
 * middle of sv_run that no branch, no relocation and no symbol names.
 *
 * Both calls are asm so the layout is a fixture property and not a compiler's
 * choice: the resume address has to be the first instruction of a block that
 * starts right after an indirect call, and the buffer has to be the caller's
 * own frame. sv_longjmp goes through a GOT slot of its own and must stay
 * unnamed (it never writes +0x30), so the run also pins the negative half of
 * the shape rule: the shape is what decides, not the slot.
 *
 * Exit 42 is that continuation running: sv_longjmp(1) returns 1 in %rax, the
 * false leg falls through to +0x58 and returns. Without the form the guest
 * lifts cleanly and traps reason 4 at the resume address instead.
 *
 * docs/x64lang-direct-d3-plan.md 9f.5. */

__asm__(
".text\n"
".globl sv_run\n"
".type sv_run,@function\n"
"sv_run:\n"
"  sub $0x58,%rsp\n"
"  lea 0x8(%rsp),%rdi\n"
"  call *sv_setjmp@GOTPCREL(%rip)\n"    /* 0 first pass, 1 resumed */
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