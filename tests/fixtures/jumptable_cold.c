/* SPDX-License-Identifier: MIT */
/* tests/fixtures/jumptable_cold.c — a relative-32 switch table whose case label
 * lies *behind the end of the function that owns it*, in a module with no
 * .symtab. This is Alpine git's wt_status_print (vaddr 0x2bd450, table 0x3673a8,
 * cold labels 0x2bd5a0/0x2bd8c8/0x2bd900), the shape that made
 * `git status --porcelain` die with exit 132 in the firmware's /usr/bin/git.
 *
 *     cmp    $2,%edi
 *     ja     .Ldone
 *     lea    jt(%rip),%r10
 *     movslq (%r10,%rdi,4),%rax
 *     add    %r10,%rax
 *     jmp    *%rax
 *     ...
 *
 * With no symbol to state a size, the body is synthesised: lf_bound_linear walks
 * the linear stream and stops at the first terminator that dominates every
 * pending target -- here the `ret` that ends .Ldone, which the `ja` reaches. The
 * cold case below it is named by nothing but the table, so it is never decoded,
 * lf_mark_leaders has no instruction to promote, and the dispatcher has no row
 * for it: the indirect jump traps reason 4 (unknown control-flow target) on the
 * *target* address, exactly as the guest's __x64_trap reports it.
 *
 * jumptable.c cannot cover this: its labels sit inside a .size-dated symbol, so
 * the body is bounded by the symbol and already holds them. Only a stripped
 * image -- the firmware strips every row with `strip --strip-all` -- reproduces
 * the synthesised-bound rule, so run.sh builds this fixture and then strips it.
 *
 * status(0) = 7 (a label the walk decodes anyway), status(1) = 41 (the cold
 * label only the table names) and status(3) = 0 (outside the bounds check, the
 * `ja` path) sum to 48: the exit code says all three dispatches landed.
 *
 * build: gcc -nostdlib -static -no-pie -O1 -fno-asynchronous-unwind-tables
 *        -fno-stack-protector -fcf-protection=none -fno-pic ...
 */
__asm__(
	".text\n"
	".globl status\n"
	".type status,@function\n"
	"status:\n"
	"  cmp $2, %edi\n"
	"  ja  .Ldone\n"
	"  lea jt(%rip), %r10\n"
	"  movslq (%r10,%rdi,4), %rax\n"
	"  add %r10, %rax\n"
	"  jmp *%rax\n"
	".Lin:\n"			/* index 0: inside the synthesised body */
	"  mov $7, %eax\n"
	"  ret\n"
	".Ldone:\n"			/* the `ja` target: the walk ends here */
	"  xor %eax, %eax\n"
	"  ret\n"
	".Lcold:\n"			/* index 1: only the table names it */
	"  mov $41, %eax\n"
	"  ret\n"
	".size status, . - status\n"
	".section .rodata\n"
	".align 4\n"
	"jt:\n"
	"  .long .Lin - jt\n"
	"  .long .Lcold - jt\n"
	"  .long .Ldone - jt\n"
	".text\n"
	/* The three case labels are named globally with @notype -- exactly what
	 * jumptable.c does for jt_low/jt_high -- so a leg can read their addresses
	 * from the unstripped build and assert on the stripped lift, whose code
	 * layout is identical. */
	".globl jt2_low\n"
	".type jt2_low,@notype\n"
	"jt2_low = .Lin\n"
	".globl jt2_done\n"
	".type jt2_done,@notype\n"
	"jt2_done = .Ldone\n"
	".globl jt2_cold\n"
	".type jt2_cold,@notype\n"
	"jt2_cold = .Lcold\n"
);

extern long status(long);

void _start(void)
{
	long sum = status(0) + status(1) + status(3);
	__asm__ volatile("syscall" : : "a"(60L), "D"(sum) : "rcx", "r11", "memory");
	for (;;)
		;
}
