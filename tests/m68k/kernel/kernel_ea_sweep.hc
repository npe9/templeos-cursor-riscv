// The GUEST assembler (Compiler/AsmText.HC + Compiler/AsmStk_m68k.HC) over every form
// tests/scripts/check_m68k_ea.py generates: tests/scripts/run_m68k_ea_guest.sh loads its --rows
// file at EA_ROWS, one `<hex>|<text>` a line, the hex `-` for a form the HOST refuses. K5 checks
// the table's rows; this is the whole mnemonic x size x mode space.
#include "kernel_up.hc"
#define CMP_ARCH_DIR "m68k"
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_m68k.HC"
#include "/Compiler/BackStk.HC"
#define EA_ROWS	0x1C000000
#define EA_STACK	0x100000
#define EA_SHOW	40
#define EA_PASS	0x4B4541
I64 ea_equal = 0, ea_refused = 0, ea_bad = 0;
U8 *EaHex(U8 *dst, U8 *code, I64 n)
{
  U8 *h = "0123456789abcdef";
  I64 i;
  for (i = 0; i < n && i < 40; i++) {
    dst[2 * i] = h[(code[i] >> 4) & 15];
    dst[2 * i + 1] = h[code[i] & 15];
  }
  dst[2 * i] = 0;
  return dst;
}

U0 EaBody(I64 arg)
{
  U8 *s = EA_ROWS;
  U8 *text;
  U8 *hex;
  U8 *code;
  U8 got[96];
  U8 err[256];
  I64 n;
  no_warn arg;
  CInit;
  while (*s) {
    hex = s;
    while (*s != '|')
      s++;
    *s = 0;
    s++;
    text = s;
    while (*s != '\n')
      s++;
    *s = 0;
    s++;
    code = AsmTextBlock(text, 1, &n, err);
    if (code) {
      EaHex(got, code, n);
      Free(code);
    } else
      StrCpy(got, "-");
    if (StrCmp(got, hex)) {
      if (ea_bad < EA_SHOW)
        Print("ea DIFFER: %s: guest %s host %s\n", text, got, hex);
      ea_bad++;
    } else if (code)
      ea_equal++;
    else
      ea_refused++;
  }
}

I64 main()
{
  U8 *stk;
  KUp;
  RVTrapInit;
  stk = MAlloc(EA_STACK);
  M68kCallOnStack ((stk(I64) + EA_STACK) & ~15, &EaBody, 0);
  Print("EA sweep: equal=%d refused=%d differ=%d\n", ea_equal, ea_refused, ea_bad);
  if (ea_bad || !ea_equal)
    return 1;
  return EA_PASS;
}
