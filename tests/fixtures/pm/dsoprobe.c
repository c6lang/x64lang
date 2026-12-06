/* dsoprobe: the DSO half of the program-module coexistence check.
 *
 * A --module DSO with exactly one exported function. pm_mark() writes one
 * marker byte into the *process heap window* (guest 0x04000000 + 0x100), which
 * is a window every module of the process shares: the program module owns the
 * bytes and the host points this DSO's heap row at them. So a marker that
 * arrives there proves the call really crossed the module boundary into this
 * DSO's lifted body, through prog1's dispatcher and the shared table.
 *
 * build: gcc -shared -fPIC -nostdlib -Wl,-z,nopack-relative-relocs
 *                    -Wl,-soname,dsoprobe.so ...
 */
void pm_mark(void)
{
    *(volatile unsigned char *)(0x04000000ULL + 0x100) = 0xc6;
}
