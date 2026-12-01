/* badop: a fixture the front end must *refuse*.
 *
 * 0x06 is `push es`, valid in 32-bit mode and invalid in 64-bit mode. It is
 * outside the M0 subset, so x64lift must stop with a structured error that
 * names the guest address and the bytes -- never skip the byte and emit code
 * that looks plausible but is wrong.
 *
 * .size is spelled out because x64lift lifts sized STT_FUNC symbols only: an
 * assembler-local symbol without a size is not enough (see docs/design.md).
 *
 * build: gcc -nostdlib -static -no-pie -fcf-protection=none
 */
__asm__(
    ".text\n"
    ".global _start\n"
    ".type _start, @function\n"
    "_start:\n"
    ".byte 0x06\n"                 /* unsupported: push es in 64-bit mode */
    "mov $60, %eax\n"
    "xor %edi, %edi\n"
    "syscall\n"
    ".size _start, .-_start\n"
);
