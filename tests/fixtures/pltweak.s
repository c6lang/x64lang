/* SPDX-License-Identifier: MIT */
/* tests/fixtures/pltweak.s -- a shared-library tail jump through its own weak
 * undefined PLT slot (PlanPlt kind 3). The slot is 0 at run time, so the tail
 * jump is the dispatcher's reason-4 trap, never a hard emitter error.
 * build: gcc -shared -fPIC -nostdlib -o libpltweak.so pltweak.s */
.text
.globl pltweak_tail
.type pltweak_tail,@function
pltweak_tail:
    jmp pltweak_missing@PLT
.size pltweak_tail, .-pltweak_tail
.weak pltweak_missing
.type pltweak_missing,@function
