// ArchAsmDis.HC (m68k) -- one 68040 instruction to text, for `u` and `t` at `asm> `
// (Compiler/StkAsmDis.HC). The syntax is the guest assembler's (Compiler/AsmStk_m68k.HC, GNU MIT with
// sizes), but a branch target and a PC-relative operand are the ADDRESS they reach.
// Coverage: the integer set but movep, the BCD and chk families, cas.w/.l, bit fields and the
// memory-indirect modes; the FPU's register, move and scc forms. The rest is data.
#define ASM_DIS_UNIT 2
#define ASM_DIS_PAD 10
I64 m68dis_i = 0, m68dis_pc = 0, m68dis_bad = 0;
//bytes taken so far, the instruction's address, and whether something did not decode
U8 *m68dis_cc = "t\0f\0hi\0ls\0cc\0cs\0ne\0eq\0vc\0vs\0pl\0mi\0ge\0lt\0gt\0le\0";
U8 *M68DisNth(U8 *list, I64 n)
{
  while (n-- > 0)
    list += StrLen(list) + 1;
  return list;
}

I64 M68DisW()
{
  I64 v = asm_dis_buf[m68dis_i] << 8 | asm_dis_buf[m68dis_i + 1];
  m68dis_i += 2;
  return v;
}

I64 M68DisSW()
{
  I64 v = M68DisW;
  if (v & 0x8000)
    v -= 0x10000;
  return v;
}

I64 M68DisSL()
{
  I64 v = M68DisW << 16;
  v |= M68DisW;
  if (v & 0x80000000)
    v -= 0x100000000;
  return v;
}

U0 M68DisImm(U8 *dst, I64 sz)
{
  //An immediate of size 0/1/2 (b/w/l)
  I64 v;
  if (sz == 2)
    v = M68DisSL;
  else {
    v = M68DisSW;
    if (!sz) {
      //the word's high byte is 0, or the sign's
      if (v & 0xFF00 && !(-128 <= v < 0))
        m68dis_bad = 1;
      v &= 0xFF;
      if (v & 0x80)
        v -= 0x100;
    }
  }
  if (-1024 <= v <= 1024)
    CatPrint(dst, "#%d", v);
  else {
    if (sz == 1)
      v &= 0xFFFF;
    v &= 0xFFFFFFFF;
    CatPrint(dst, "#0x%X", v);
  }
}

U0 M68DisIdx(U8 *dst, I64 x)
{
  //",Xn.s*k)" of a brief extension word
  CatPrint(dst, ",%%%s%d.%s", x & 0x8000 ? "a" : "d", (x >> 12) & 7, x & 0x800 ? "l" : "w");
  if (x & 0x600)
    CatPrint(dst, "*%d", 1 << ((x >> 9) & 3));
  StrCat(dst, ")");
}

U0 M68DisA(U8 *dst, I64 rn)
{
  if (rn == 7)
    StrCat(dst, "%sp");
  else
    CatPrint(dst, "%%a%d", rn);
}
// Which operands an instruction takes, by EA kind (the mode, or 7 + the register field): the bits
// of the assembler's M68C_* masks.
U0 M68DisEa(U8 *dst, I64 ea, I64 sz, I64 cls)
{
  I64 mode = (ea >> 3) & 7, rn = ea & 7, k = mode, x, at;
  if (mode == 7)
    k = 7 + rn;
  if (k > 11 || !Bt(&cls, k)) {
    m68dis_bad = 1;
    return;
  }
  switch (k) {
    case 0 :
    CatPrint(dst, "%%d%d", rn);
    break;
    case 1 :
    M68DisA(dst, rn);
    break;
    case 2 :
    StrCat(dst, "(");
    M68DisA(dst, rn);
    StrCat(dst, ")");
    break;
    case 3 :
    StrCat(dst, "(");
    M68DisA(dst, rn);
    StrCat(dst, ")+");
    break;
    case 4 :
    StrCat(dst, "-(");
    M68DisA(dst, rn);
    StrCat(dst, ")");
    break;
    case 5 :
    x = M68DisSW;
    CatPrint(dst, "%d(", x);
    M68DisA(dst, rn);
    StrCat(dst, ")");
    break;
    case 6 :
    x = M68DisW;
    if (x & 0x100)
      m68dis_bad = 1;
    at = x & 0xFF;
    if (at & 0x80)
      at -= 0x100;
    CatPrint(dst, "%d(", at);
    M68DisA(dst, rn);
    M68DisIdx(dst, x);
    break;
    case 7 :
    x = M68DisSW & 0xFFFFFFFF;
    asm_dis_target = x;
    CatPrint(dst, "0x%X.w", x);
    break;
    case 8 :
    x = M68DisSL & 0xFFFFFFFF;
    asm_dis_target = x;
    CatPrint(dst, "0x%X.l", x);
    break;
    case 9 :
    at = m68dis_pc + m68dis_i;
    at += M68DisSW;
    asm_dis_target = at;
    CatPrint(dst, "(0x%X,%%pc)", at);
    break;
    case 10 :
    at = m68dis_pc + m68dis_i;
    x = M68DisW;
    if (x == 0x170) {
      //the full format with a long displacement and no index: the host's far lea
      at += M68DisSL;
      CatPrint(dst, "(0x%X.l,%%pc)", at);
    } else {
      if (x & 0x100)
        m68dis_bad = 1;
      at += x & 0xFF;
      if (x & 0x80)
        at -= 0x100;
      CatPrint(dst, "(0x%X,%%pc", at);
      M68DisIdx(dst, x);
    }
    asm_dis_target = at;
    break;
    case 11 :
    if (sz == 2) {
      x = m68dis_i;
      asm_dis_target = M68DisSL & 0xFFFFFFFF;
      m68dis_i = x;
    }
    M68DisImm(dst, sz);
    break;
  }
}

U0 M68DisRegs(U8 *dst, I64 mask, I64 rev)
{
  //movem's register list, runs of two or more as d2-d4. rev: the order of the -(An) form.
  I64 i, j, any = 0, bits = 0;
  for (i = 0; i < 16; i++)
    if (rev && Bt(&mask, 15 - i) || !rev && Bt(&mask, i))
      bits |= 1 << i;
  if (!bits)
    m68dis_bad = 1;
  for (i = 0; i < 16; i++)
    if (Bt(&bits, i)) {
      j = i;
      while (j != 7 && j != 15 && Bt(&bits, j + 1))
        j++;
      if (any++)
        StrCat(dst, "/");
      CatPrint(dst, "%%%s%d", i < 8 ? "d" : "a", i & 7);
      if (j > i)
        CatPrint(dst, "-%%%s%d", j < 8 ? "d" : "a", j & 7);
      i = j;
    }
}

U0 M68DisFp(I64 w, U8 *dst)
{
  I64 e, op, fmt;
  U8 *nm = NULL;
  if ((w & 0xFFF8) == 0xF240) {
    e = M68DisW;
    if (e > 15)
      m68dis_bad = 1;
    else
      CatPrint(dst, "fs%s %%d%d", M68DisNth("f\0eq\0ogt\0oge\0olt\0ole\0ogl\0or\0un\0ueq\0ugt\0uge\0ult\0ule\0ne\0t\0", e), w & 7);
    return;
  }
  if ((w & 0xFFC0) != 0xF200) {
    m68dis_bad = 1;
    return;
  }
  e = M68DisW;
  fmt = (e >> 10) & 7;
  op = e & 0x7F;
  switch (op) {
    case 0x00 :
    nm = "fmove";
    break;
    case 0x03 :
    nm = "fintrz";
    break;
    case 0x04 :
    nm = "fsqrt";
    break;
    case 0x18 :
    nm = "fabs";
    break;
    case 0x1A :
    nm = "fneg";
    break;
    case 0x20 :
    nm = "fdiv";
    break;
    case 0x21 :
    nm = "fmod";
    break;
    case 0x22 :
    nm = "fadd";
    break;
    case 0x23 :
    nm = "fmul";
    break;
    case 0x26 :
    nm = "fscale";
    break;
    case 0x28 :
    nm = "fsub";
    break;
    case 0x38 :
    nm = "fcmp";
    break;
  }
  switch (e >> 13) {
    case 0 :
    if (!nm || w & 0x3F)
      m68dis_bad = 1;
    else
      CatPrint(dst, "%s.x %%fp%d,%%fp%d", nm, fmt, (e >> 7) & 7);
    return;
    case 2 :
    case 3 :
    if (fmt != 0 && fmt != 5 || !nm || e >> 13 == 3 && op) {
      m68dis_bad = 1;
      return;
    }
    CatPrint(dst, "%s.%s ", nm, fmt ? "d" : "l");
    if (e >> 13 == 3)
      CatPrint(dst, "%%fp%d,", (e >> 7) & 7);
    if (fmt)
      M68DisEa(dst, w & 0x3F, 2, e >> 13 == 3 ? 0x1FC : 0x7FC);
    else
      M68DisEa(dst, w & 0x3F, 2, e >> 13 == 3 ? 0x1FD : 0xFFD);
    if (e >> 13 == 2)
      CatPrint(dst, ",%%fp%d", (e >> 7) & 7);
    return;
    case 4 :
    case 5 :
    if ((e & 0x1FFF) != 0x1000)
      m68dis_bad = 1;
    else if (e >> 13 == 4) {
      StrCat(dst, "fmove.l ");
      M68DisEa(dst, w & 0x3F, 2, 0xFFD);
      StrCat(dst, ",%fpcr");
    } else {
      StrCat(dst, "fmove.l %fpcr,");
      M68DisEa(dst, w & 0x3F, 2, 0x1FD);
    }
    return;
  }
  m68dis_bad = 1;
}

U0 M68DisOp0(I64 w, U8 *dst)
{
  //immediate and bit operations, cas
  I64 sz = (w >> 6) & 3, ea = w & 0x3F, x, y;
  U8 *nm = M68DisNth("ori\0andi\0subi\0addi\0\0eori\0cmpi\0\0", (w >> 9) & 7);
  U8 *bit = M68DisNth("btst\0bchg\0bclr\0bset\0", sz);
  if (w & 0x100) {
    CatPrint(dst, "%s %%d%d,", bit, (w >> 9) & 7);
    M68DisEa(dst, ea, 0, sz ? 0x1FD : 0xFFD);
    return;
  }
  if ((w & 0xFF00) == 0x0800) {
    CatPrint(dst, "%s #%d,", bit, M68DisW & 0xFF);
    M68DisEa(dst, ea, 0, sz ? 0x1FD : 0x7FD);
    return;
  }
  if (w == 0x0EFC) {
    x = M68DisW;
    y = M68DisW;
    if ((x & 0x8E38) != 0x8000 || (y & 0x8E38) != 0x8000)
      m68dis_bad = 1;
    CatPrint(dst, "cas2.l %%d%d:%%d%d,%%d%d:%%d%d,", x & 7, y & 7, (x >> 6) & 7, (y >> 6) & 7);
    CatPrint(dst, "(%%a%d):(%%a%d)", (x >> 12) & 7, (y >> 12) & 7);
    return;
  }
  if ((w & 0xFFC0) == 0x0AC0) {
    x = M68DisW;
    if (x & 0xFE38)
      m68dis_bad = 1;
    CatPrint(dst, "cas.b %%d%d,%%d%d,", x & 7, (x >> 6) & 7);
    M68DisEa(dst, ea, 0, 0x1FC);
    return;
  }
  if (sz == 3 || !*nm) {
    m68dis_bad = 1;
    return;
  }
  CatPrint(dst, "%s.%s ", nm, M68DisNth("b\0w\0l\0", sz));
  if (ea == 0x3C && sz < 2 && !(w & 0x400 && w & 0x200) && (w & 0xF00) != 0x400 && (w & 0xF00) != 0xC00) {
    x = M68DisW;
    if (sz)
      CatPrint(dst, "#0x%X,%%sr", x);
    else
      CatPrint(dst, "#%d,%%ccr", x & 0xFF);
    return;
  }
  M68DisImm(dst, sz);
  StrCat(dst, ",");
  M68DisEa(dst, ea, sz, (w & 0xF00) == 0xC00 ? 0x7FD : 0x1FD);
}

U0 M68DisMovec(I64 w, U8 *dst)
{
  I64 x = M68DisW;
  U8 *c = NULL;
  U8 r[8];
  switch (x & 0xFFF) {
    case 0x000 :
    c = "%sfc";
    break;
    case 0x001 :
    c = "%dfc";
    break;
    case 0x002 :
    c = "%cacr";
    break;
    case 0x800 :
    c = "%usp";
    break;
    case 0x801 :
    c = "%vbr";
    break;
  }
  if (!c) {
    m68dis_bad = 1;
    return;
  }
  StrPrint(r, "%%%s%d", x & 0x8000 ? "a" : "d", (x >> 12) & 7);
  if (w & 1)
    CatPrint(dst, "movec %s,%s", r, c);
  else
    CatPrint(dst, "movec %s,%s", c, r);
}

U0 M68DisOp4(I64 w, U8 *dst)
{
  //the miscellany
  I64 sz = (w >> 6) & 3, ea = w & 0x3F, rn = w & 7, mode = (w >> 3) & 7, x;
  U8 *nm;
  switch (w) {
    case 0x4AFC :
    StrCat(dst, "illegal");
    return;
    case 0x4E71 :
    StrCat(dst, "nop");
    return;
    case 0x4E72 :
    CatPrint(dst, "stop #0x%X", M68DisW);
    return;
    case 0x4E73 :
    StrCat(dst, "rte");
    return;
    case 0x4E75 :
    StrCat(dst, "rts");
    return;
    case 0x4E76 :
    StrCat(dst, "trapv");
    return;
    case 0x4E7A :
    case 0x4E7B :
    M68DisMovec(w, dst);
    return;
  }
  if ((w & 0x1C0) == 0x1C0 && mode) {
    StrCat(dst, "lea ");
    M68DisEa(dst, ea, 2, 0x7E4);
    StrCat(dst, ",");
    M68DisA(dst, (w >> 9) & 7);
    return;
  }
  if ((w & 0xFFF0) == 0x4E40) {
    CatPrint(dst, "trap #%d", w & 15);
    return;
  }
  x = 0;
  switch (w & 0xFFF8) {
    case 0x4808 :
    case 0x4E50 :
    CatPrint(dst, "link.%s ", w & 0x400 ? "w" : "l");
    M68DisA(dst, rn);
    StrCat(dst, ",#");
    if (w & 0x400)
      x = M68DisSW;
    else
      x = M68DisSL;
    CatPrint(dst, "%d", x);
    return;
    case 0x4840 :
    CatPrint(dst, "swap %%d%d", rn);
    return;
    case 0x4880 :
    CatPrint(dst, "ext.w %%d%d", rn);
    return;
    case 0x48C0 :
    CatPrint(dst, "ext.l %%d%d", rn);
    return;
    case 0x49C0 :
    CatPrint(dst, "extb.l %%d%d", rn);
    return;
    case 0x4E58 :
    StrCat(dst, "unlk ");
    M68DisA(dst, rn);
    return;
  }
  if ((w & 0xFB80) == 0x4880) {
    //movem: to registers with bit 10
    x = M68DisW;
    CatPrint(dst, "movem.%s ", w & 0x40 ? "l" : "w");
    if (w & 0x400) {
      M68DisEa(dst, ea, 2, 0x7EC);
      StrCat(dst, ",");
      M68DisRegs(dst, x, FALSE);
    } else {
      M68DisRegs(dst, x, mode == 4);
      StrCat(dst, ",");
      M68DisEa(dst, ea, 2, 0x1F4);
    }
    return;
  }
  if ((w & 0xFF80) == 0x4C00) {
    x = M68DisW;
    if (x & 0x83F8)
      m68dis_bad = 1;
    nm = M68DisNth("mulu\0muls\0divu\0divs\0", (w >> 6 & 1) << 1 | (x >> 11 & 1));
    if (w & 0x40 && !(x & 0x400) && (x >> 12 & 7) != (x & 7))
      //a 32/32 division that keeps the remainder
      CatPrint(dst, "%sl.l ", nm);
    else
      CatPrint(dst, "%s.l ", nm);
    M68DisEa(dst, ea, 2, 0xFFD);
    if (x & 0x400 || w & 0x40 && (x >> 12 & 7) != (x & 7))
      CatPrint(dst, ",%%d%d:%%d%d", x & 7, x >> 12 & 7);
    else
      CatPrint(dst, ",%%d%d", x >> 12 & 7);
    return;
  }
  if (sz == 3)
    switch (w & 0xFFC0) {
      case 0x40C0 :
      StrCat(dst, "move.w %sr,");
      M68DisEa(dst, ea, 1, 0x1FD);
      return;
      case 0x42C0 :
      StrCat(dst, "move.w %ccr,");
      M68DisEa(dst, ea, 1, 0x1FD);
      return;
      case 0x44C0 :
      StrCat(dst, "move.w ");
      M68DisEa(dst, ea, 1, 0xFFD);
      StrCat(dst, ",%ccr");
      return;
      case 0x46C0 :
      StrCat(dst, "move.w ");
      M68DisEa(dst, ea, 1, 0xFFD);
      StrCat(dst, ",%sr");
      return;
      case 0x4AC0 :
      StrCat(dst, "tas ");
      M68DisEa(dst, ea, 0, 0x1FD);
      return;
    }
  nm = NULL;
  if ((w & 0xFFC0) == 0x4840)
    nm = "pea ";
  else if ((w & 0xFFC0) == 0x4E80)
    nm = "jsr ";
  else if ((w & 0xFFC0) == 0x4EC0)
    nm = "jmp ";
  if (nm) {
    StrCat(dst, nm);
    M68DisEa(dst, ea, 2, 0x7E4);
    return;
  }
  switch (w & 0xFF00) {
    case 0x4000 :
    nm = "negx";
    break;
    case 0x4200 :
    nm = "clr";
    break;
    case 0x4400 :
    nm = "neg";
    break;
    case 0x4600 :
    nm = "not";
    break;
    case 0x4A00 :
    nm = "tst";
    break;
  }
  if (!nm || sz == 3 || mode == 1 && !sz) {
    m68dis_bad = 1;
    return;
  }
  CatPrint(dst, "%s.%s ", nm, M68DisNth("b\0w\0l\0", sz));
  M68DisEa(dst, ea, sz, (w & 0xFF00) == 0x4A00 ? 0xFFF : 0x1FD);
}

U0 M68DisAlu(I64 w, U8 *dst)
{
  //lines 8 9 B C D: or/div, sub, cmp/eor, and/mul/exg, add
  I64 line = w >> 12, op = (w >> 6) & 7, sz = op & 3, ea = w & 0x3F, mode = (w >> 3) & 7, r = (w >> 9) & 7;
  U8 *s = M68DisNth("b\0w\0l\0\0", sz);
  U8 *nm;
  if (sz == 3) {
    if (line == 8 || line == 12) {
      if (line == 8)
        nm = "div";
      else
        nm = "mul";
      CatPrint(dst, "%s%s.w ", nm, op == 7 ? "s" : "u");
      M68DisEa(dst, ea, 1, 0xFFD);
      CatPrint(dst, ",%%d%d", r);
      return;
    }
    if (line == 9)
      nm = "suba";
    else if (line == 11)
      nm = "cmpa";
    else
      nm = "adda";
    sz = 1;
    if (op == 7)
      sz = 2;
    CatPrint(dst, "%s.%s ", nm, sz == 2 ? "l" : "w");
    M68DisEa(dst, ea, sz, 0xFFF);
    StrCat(dst, ",");
    M68DisA(dst, r);
    return;
  }
  if (line == 12 && op >= 4) {
    nm = NULL;
    switch (w & 0x1F8) {
      case 0x140 :
      nm = "exg %%d%d,%%d%d";
      break;
      case 0x148 :
      nm = "exg %%a%d,%%a%d";
      break;
      case 0x188 :
      nm = "exg %%d%d,%%a%d";
      break;
    }
    if (nm) {
      CatPrint(dst, nm, r, w & 7);
      return;
    }
  }
  if (line == 11 && op >= 4) {
    if (mode == 1) {
      CatPrint(dst, "cmpm.%s (", s);
      M68DisA(dst, w & 7);
      StrCat(dst, ")+,(");
      M68DisA(dst, r);
      StrCat(dst, ")+");
      return;
    }
    CatPrint(dst, "eor.%s %%d%d,", s, r);
    M68DisEa(dst, ea, sz, 0x1FD);
    return;
  }
  if (line == 8)
    nm = "or";
  else if (line == 9)
    nm = "sub";
  else if (line == 11)
    nm = "cmp";
  else if (line == 12)
    nm = "and";
  else
    nm = "add";
  if (op >= 4 && mode < 2) {
    if (line != 9 && line != 13) {
      m68dis_bad = 1;
      return;
    }
    if (mode)
      CatPrint(dst, "%sx.%s -(%%a%d),-(%%a%d)", nm, s, w & 7, r);
    else
      CatPrint(dst, "%sx.%s %%d%d,%%d%d", nm, s, w & 7, r);
    return;
  }
  if (op >= 4) {
    CatPrint(dst, "%s.%s %%d%d,", nm, s, r);
    M68DisEa(dst, ea, sz, 0x1FC);
    return;
  }
  CatPrint(dst, "%s.%s ", nm, s);
  M68DisEa(dst, ea, sz, line == 8 || line == 12 || !sz ? 0xFFD : 0xFFF);
  CatPrint(dst, ",%%d%d", r);
}

I64 ArchDis(I64 pc, U8 *dst)
{
  I64 w, sz, ea, mode, r, x;
  m68dis_i = 0;
  m68dis_pc = pc;
  m68dis_bad = 0;
  w = M68DisW;
  sz = (w >> 6) & 3;
  ea = w & 0x3F;
  mode = (w >> 3) & 7;
  r = (w >> 9) & 7;
  switch (w >> 12) {
    case 0 :
    M68DisOp0(w, dst);
    break;
    case 1 :
    case 2 :
    case 3 :
    x = (w >> 6) & 7;
    sz = 1;
    if (w >> 12 == 1)
      sz = 0;
    else if (w >> 12 == 2)
      sz = 2;
    CatPrint(dst, "move%s.%s ", x == 1 ? "a" : "", M68DisNth("b\0w\0l\0", sz));
    M68DisEa(dst, ea, sz, sz ? 0xFFF : 0xFFD);
    StrCat(dst, ",");
    r |= x << 3;
    x = asm_dis_target;
    M68DisEa(dst, r, sz, sz ? 0x1FF : 0x1FD);
    if (x >= 0)
      asm_dis_target = x;
    break;
    case 4 :
    M68DisOp4(w, dst);
    break;
    case 5 :
    if (sz == 3) {
      x = (w >> 8) & 15;
      if (mode == 1) {
        if (x == 1)
          CatPrint(dst, "dbra %%d%d,", w & 7);
        else
          CatPrint(dst, "db%s %%d%d,", M68DisNth(m68dis_cc, x), w & 7);
        x = pc + 2;
        x += M68DisSW;
        asm_dis_target = x;
        CatPrint(dst, "0x%X", x);
      } else {
        CatPrint(dst, "s%s ", M68DisNth(m68dis_cc, x));
        M68DisEa(dst, ea, 0, 0x1FD);
      }
    } else {
      if (!r)
        r = 8;
      CatPrint(dst, "%s.%s #%d,", w & 0x100 ? "subq" : "addq", M68DisNth("b\0w\0l\0", sz), r);
      M68DisEa(dst, ea, sz, sz ? 0x1FF : 0x1FD);
    }
    break;
    case 6 :
    r = (w >> 8) & 15;
    if (!r)
      StrCat(dst, "bra");
    else if (r == 1)
      StrCat(dst, "bsr");
    else
      CatPrint(dst, "b%s", M68DisNth(m68dis_cc, r));
    x = w & 0xFF;
    if (!x) {
      x = M68DisSW;
      StrCat(dst, ".w");
    } else if (x == 0xFF) {
      x = M68DisSL;
      StrCat(dst, ".l");
    } else {
      if (x & 0x80)
        x -= 0x100;
      StrCat(dst, ".s");
    }
    x += pc + 2;
    asm_dis_target = x;
    CatPrint(dst, " 0x%X", x);
    break;
    case 7 :
    if (w & 0x100)
      m68dis_bad = 1;
    x = w & 0xFF;
    if (x & 0x80)
      x -= 0x100;
    CatPrint(dst, "moveq #%d,%%d%d", x, r);
    break;
    case 8 :
    case 9 :
    case 11 :
    case 12 :
    case 13 :
    M68DisAlu(w, dst);
    break;
    case 14 :
    if (sz == 3) {
      if (w & 0x800)
        m68dis_bad = 1;
      CatPrint(dst, "%s%s.w ", M68DisNth("as\0ls\0rox\0ro\0", r & 3), w & 0x100 ? "l" : "r");
      M68DisEa(dst, ea, 1, 0x1FC);
    } else {
      CatPrint(dst, "%s%s.%s ", M68DisNth("as\0ls\0rox\0ro\0", mode & 3), w & 0x100 ? "l" : "r", M68DisNth("b\0w\0l\0", sz));
      if (w & 0x20)
        CatPrint(dst, "%%d%d", r);
      else {
        if (!r)
          r = 8;
        CatPrint(dst, "#%d", r);
      }
      CatPrint(dst, ",%%d%d", w & 7);
    }
    break;
    case 15 :
    if ((w & 0xFFF8) == 0xF508)
      CatPrint(dst, "pflush (%%a%d)", w & 7);
    else if ((w & 0xFF3F) == 0xF438 && sz)
      CatPrint(dst, "cpusha %%%s", M68DisNth("\0dc\0ic\0bc\0", sz));
    else
      M68DisFp(w, dst);
    break;
    default:
    m68dis_bad = 1;
  }
  if (m68dis_bad)
    return 0;
  return m68dis_i;
}
