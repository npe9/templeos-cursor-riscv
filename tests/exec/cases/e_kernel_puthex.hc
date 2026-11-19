// StrA_RV's asm-callable print helpers, called the way an asm caller does: the value in a0, through
// an `_extern` alias of the label. Their asm versions printed and then returned to 0 (an asm `call`
// lowers to IC_CALL, whose tail push moved sp under the block's own `ld ra`), so this case TRAPPED
// before they became HolyC. The output goes to a capture sink, and main returns 7 only if every
// helper returned AND printed exactly what it should.
#include "/Kernel/Kernel_RV.PRJ"
U8 cap[128];
I64 cap_n;
Bool CapPutS(U8 *st)
{
  while (*st && cap_n < 127)
    cap[cap_n++] = *st++;
  return TRUE;
}

Bool CapPutKey(I64 ch, I64 sc)
{
  sc = sc;
  if (cap_n < 127)
    cap[cap_n++] = ch;
  return TRUE;
}
_extern PUT_HEX_U8 U0 Hx8(I64 n);
_extern PUT_HEX_U16 U0 Hx16(I64 n);
_extern PUT_HEX_U32 U0 Hx32(I64 n);
_extern PUT_HEX_U64 U0 Hx64(I64 n);
_extern PUT_CHARS U0 Hch(I64 n);
_extern PUT_STR U0 Hst(U8 *s);
I64 main()
{
  MemSet(&keydev.put_key_head, 0, sizeof(CKeyDevEntry));
  QueInit(&keydev.put_key_head);
  KeyDevAdd(&CapPutKey, &CapPutS, 0, FALSE);
  Fs->display_flags = 0;
  kbd.scan_code = 0;
  cap_n = 0;
  Hx8(0xAB);
  Hst("|");
  Hx16(0xAB);
  Hst("|");
  Hx32(0xAB);
  Hst("|");
  Hx64(0x123456789ABCDEF0);
  Hst("|");
  Hch(0x434241);
  Hst("|");
  Hst("str");
  cap[cap_n] = 0;
  if (StrCmp(cap, "AB|00AB|000000AB|123456789ABCDEF0|ABC|str"))
    return 1;
  return 7;
}
