/* aluops: the ALU/flags paths of the lifter, on real code.
 *
 * Every operation here is compiled by gcc from ordinary C, at -O0 with
 * volatile globals so the compiler cannot fold it away. That produces the
 * wide forms the decoder and lifter must handle:
 *
 *   8-bit   movzbl / addb  $imm8,(mem) / mov %al,(mem)
 *   32-bit  add/sub/xor/and/or with imm32 and register forms
 *   64-bit  add/sub with disp8-memory operands, cdqe (int -> long)
 *   flags   test/je, cmp/jne, inc/dec (which leave CF alone)
 *   frame   push %rbp / mov %rsp,%rbp / rsp-relative locals
 *
 * The contract: the lifted program must exit with the same code as this
 * binary (45 as of writing), so the wide-operand and flag paths are compared
 * against a real execution rather than against hand-written expectations.
 *
 * build: gcc -nostdlib -static -no-pie -O0 -fcf-protection=none
 */
#define SYS_exit 60

static volatile unsigned char u8v = 200;
static volatile int i32v = -7;
static volatile long out;

int _start(void)
{
    long acc = 7;
    acc = acc + 35;
    acc = acc - 12;
    acc = acc ^ 0x55;
    acc = acc & 0xff;
    acc = acc | 0x100;
    acc = acc + 1;
    acc = acc - 1;
    u8v = (unsigned char)(u8v + 56);
    unsigned char c = (unsigned char)acc;
    unsigned int w = (unsigned int)acc * 2u;   /* 32-bit: no 0x66 prefix */
    int n = i32v;
    acc = acc + (long)c;
    acc = acc + (long)w;
    acc = acc + (long)n;
    if ((acc & 4) != 0)
        acc = acc + 8;
    if (acc == 12345)
        acc = 1;
    out = acc;
    __asm__ volatile ("syscall"
                      :
                      : "a"((long)SYS_exit), "D"(acc)
                      : "rcx", "r11", "memory");
    __builtin_unreachable();
}
