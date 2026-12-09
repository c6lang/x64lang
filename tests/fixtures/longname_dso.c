/* longname_dso: a >512-byte *undefined* symbol name, the path that used to be
 * truncated silently instead of refused.
 *
 * x64.elf's NAME_MAX was the refusal that stopped node; the other half of the
 * same problem was x64.link's ImportRef.name, a char[LINK_NAME_MAX = 96]
 * filled by lk_copy(), which truncates at 95 bytes. In --module mode that
 * string is emitted verbatim as @x64_import_name_<i> and is the key a runtime
 * loader resolves by, so truncating it renames the import -- a wrong answer, not
 * a refusal. It is now an owned exact-length copy.
 *
 * The DSO below calls a 600-byte-named symbol it does not define, so --module
 * mode records one import row for it. tests/run.sh lifts this file with
 * --module --backend=ir and requires the emitted IR to carry the whole 600-byte
 * name in @x64_import_name_0, byte for byte.
 */
extern void _ZN5c6os8longnameC12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXE(void);

void longname_dso_entry(void)
{
    _ZN5c6os8longnameC12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgs12TemplateArgsXXXXXXXE();
}
