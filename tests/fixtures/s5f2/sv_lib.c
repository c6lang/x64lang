/* S5f2 fixture, module 1: a setjmp whose continuation is a named block.
 *
 * sv_setjmp and sv_longjmp are the real shapes with a 0x40-byte buffer:
 *
 *   sv_setjmp   spills the six callee-saved ABI registers, stores the caller's
 *               resume frame (`lea 0x8(%rsp)`) and resume address (`mov (%rsp)`)
 *               at +0x30 and +0x38, and returns 0. Every one of those stores is
 *               what x64.lift's lf_setjmp_shape() looks for; a function that
 *               spills fewer registers is not a setjmp and gets no continuation.
 *   sv_longjmp  reloads the six registers, sets %rsp from +0x30 and jumps
 *               through +0x38 -- an *interior* transfer into sv_setjmp's caller,
 *               which is the block the continuation form has to name.
 *
 * Both are written in asm because the shapes are the fixture: a C compiler is
 * free to spill a different set, and then the fixture would stop testing the
 * rule it exists for. Neither touches libc, so the DSO needs no dependency,
 * and the buffer belongs to the caller (it is the caller's frame).
 *
 * docs/x64lang-direct-d3-plan.md 9f.5. */

__asm__(
".text\n"
".globl sv_setjmp\n"
".type sv_setjmp,@function\n"
"sv_setjmp:\n"
"  mov %rbx,0x00(%rdi)\n"
"  mov %rbp,0x08(%rdi)\n"
"  mov %r12,0x10(%rdi)\n"
"  mov %r13,0x18(%rdi)\n"
"  mov %r14,0x20(%rdi)\n"
"  mov %r15,0x28(%rdi)\n"
"  lea 0x8(%rsp),%rdx\n"
"  mov %rdx,0x30(%rdi)\n"
"  mov (%rsp),%rdx\n"
"  mov %rdx,0x38(%rdi)\n"
"  xor %eax,%eax\n"
"  ret\n"
".size sv_setjmp,.-sv_setjmp\n"
".globl sv_longjmp\n"
".type sv_longjmp,@function\n"
"sv_longjmp:\n"
"  mov %rsi,%rax\n"
"  test %rax,%rax\n"
"  jne 1f\n"
"  mov $1,%eax\n"
"1:\n"
"  mov 0x00(%rdi),%rbx\n"
"  mov 0x08(%rdi),%rbp\n"
"  mov 0x10(%rdi),%r12\n"
"  mov 0x18(%rdi),%r13\n"
"  mov 0x20(%rdi),%r14\n"
"  mov 0x28(%rdi),%r15\n"
"  mov 0x30(%rdi),%rsp\n"
"  jmp *0x38(%rdi)\n"
".size sv_longjmp,.-sv_longjmp\n"
);