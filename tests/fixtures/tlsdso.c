/* tlsdso: a shared object whose __thread variables carry a non-zero
 * initializer. It is built with the initial-exec model, so each access is a
 * %fs-relative read through a TPOFF64 slot the direct backend resolves against
 * its own static-TLS layout. The static-TLS window is zero RAM, so get_dtv()
 * returns 0 unless the direct backend copies this object's PT_TLS .tdata image
 * into the object's block before the first guest instruction (the ld.so step
 * the IR chain emits as @x64_load_tls). This is the Chrome shape: the locale
 * pointer glibc's _nl_find_msg dereferences lives in libc.so.6's .tdata, so a
 * missed copy is exactly Chrome's "bad guest address 0xa8" (see
 * docs/chrome-second-wall.md 8). */
__thread int dtv = 0x5678;
__thread int dtb;
int get_dtv(void) { return dtv + dtb; }