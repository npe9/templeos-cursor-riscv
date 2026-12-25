// ArchAsmDis.HC (arm64) -- one A64 instruction to text, for `u` and `t` at `asm> `
// (Compiler/StkAsmDis.HC). The syntax is the guest assembler's (Compiler/AsmStk_arm64.HC), but a
// branch target and adr's operand are the ADDRESS they reach. Coverage: the forms that assembler
// has, plus the indexed and extended-register ones the back ends emit. The rest is data.
// A call's address is built by movz and movk, so asm_dis_target follows a run of them.
#define ASM_DIS_UNIT 4
#define ASM_DIS_PAD 4
I64 a64dis_run = 0, a64dis_run_pc = -1, a64dis_run_rd = 0;
//the constant the movz/movk run before a64dis_run_pc has built in x<a64dis_run_rd>
U8 *a64dis_cc = "eq\0ne\0hs\0lo\0mi\0pl\0vs\0vc\0hi\0ls\0ge\0lt\0gt\0le\0al\0nv\0";
U8 *A64DisNth(U8 *list, I64 n)
{
  while (n-- > 0)
    list += StrLen(list) + 1;
  return list;
}

U0 A64DisR(U8 *dst, I64 r, U8 *r31)
{
  //An X register; register 31 is sp or xzr by the form
  if (r == 31)
    StrCat(dst, r31);
  else
    CatPrint(dst, "x%d", r);
}

I64 A64DisSext(I64 v, I64 bits)
{
  v &= (1 << bits) - 1;
  if (Bt(&v, bits - 1))
    v -= 1 << bits;
  return v;
}

U0 A64DisImm(U8 *dst, I64 v)
{
  if (-1024 <= v <= 1024)
    CatPrint(dst, "#%d", v);
  else
    CatPrint(dst, "#0x%X", v);
}

U0 A64DisMem(U8 *dst, I64 rn, I64 off)
{
  StrCat(dst, "[");
  A64DisR(dst, rn, "sp");
  if (off)
    CatPrint(dst, ", #%d", off);
  StrCat(dst, "]");
}

U0 A64DisTarget(U8 *dst, I64 at)
{
  asm_dis_target = at;
  CatPrint(dst, "0x%X", at);
}

Bool A64DisSys(I64 w, U8 *dst)
{
  I64 i, b = w & 0xFFFFFFE0, rt = w & 31;
  U8 *s = a64as_sysreg;
  U8 *nm = NULL;
  switch (w) {
    case 0xD503201F :
    nm = "nop";
    break;
    case 0xD503203F :
    nm = "yield";
    break;
    case 0xD503207F :
    nm = "wfi";
    break;
    case 0xD5033FDF :
    nm = "isb";
    break;
    case 0xD69F03E0 :
    nm = "eret";
    break;
    case 0xD5033B9F :
    nm = "dsb ish";
    break;
    case 0xD5033A9F :
    nm = "dsb ishst";
    break;
    case 0xD508751F :
    nm = "ic iallu";
    break;
  }
  if (nm) {
    StrCat(dst, nm);
    return TRUE;
  }
  if ((w & 0xFFFFF0FF) == 0xD50340DF) {
    CatPrint(dst, "msr daifset, #%d", (w >> 8) & 15);
    return TRUE;
  }
  if ((w & 0xFFFFF0FF) == 0xD50340FF) {
    CatPrint(dst, "msr daifclr, #%d", (w >> 8) & 15);
    return TRUE;
  }
  if (rt == 31)
    return FALSE;
  switch (b) {
    case 0xD50B7B20 :
    CatPrint(dst, "dc cvau, x%d", rt);
    return TRUE;
    case 0xD5088360 :
    CatPrint(dst, "tlbi vaae1is, x%d", rt);
    return TRUE;
    case 0xD53B4220 :
    CatPrint(dst, "mrs x%d, daif", rt);
    return TRUE;
    case 0xD51B4220 :
    CatPrint(dst, "msr daif, x%d", rt);
    return TRUE;
    case 0xD53BE040 :
    CatPrint(dst, "mrs x%d, cntvct_el0", rt);
    return TRUE;
    case 0xD5100240 :
    CatPrint(dst, "msr mdscr_el1, x%d", rt);
    return TRUE;
  }
  for (i = 0; *s; i++) {
    if (b == a64as_sysreg_enc[i]) {
      CatPrint(dst, "mrs x%d, %s", rt, s);
      return TRUE;
    }
    if (i >= A64AS_SYSREG_RO && b == a64as_sysreg_enc[i] - 0x200000) {
      CatPrint(dst, "msr %s, x%d", s, rt);
      return TRUE;
    }
    s += StrLen(s) + 1;
  }
  return FALSE;
}

U0 A64DisExt(U8 *dst, I64 rm, I64 opt, I64 sh)
{
  //", Rm, extend #sh": an index or an extended operand. opt 3 and 7 take an X register.
  StrCat(dst, ", ");
  if (rm == 31)
    CatPrint(dst, "%szr", (opt & 3) == 3 ? "x" : "w");
  else
    CatPrint(dst, "%s%d", (opt & 3) == 3 ? "x" : "w", rm);
  CatPrint(dst, ", %s", A64DisNth("uxtb\0uxth\0uxtw\0uxtx\0sxtb\0sxth\0sxtw\0sxtx\0", opt));
  if (sh)
    CatPrint(dst, " #%d", sh);
}

Bool A64DisLoadStore(I64 w, U8 *dst)
{
  I64 size = w >> 30, opc = (w >> 22) & 3, rt = w & 31, rn = (w >> 5) & 31, off, scaled = (w >> 24) & 1, k, opt = -1;
  U8 *nm;
  U8 *sfx;
  if ((w & 0x3F000000) == 0x39000000)
    off = ((w >> 10) & 0xFFF) << size;
  else if ((w & 0x3F200C00) == 0x38000000)
    off = A64DisSext(w >> 12, 9);
  else if ((w & 0x3F204C00) == 0x38204800) {
    //[Xn, Rm, extend]
    opt = (w >> 13) & 7;
    scaled = 1;
  } else if ((w & 0x3F200400) == 0x38000400) {
    //[Xn], #off and [Xn, #off]!
    off = A64DisSext(w >> 12, 9);
    opt = 8;
    scaled = 1;
  } else
    return FALSE;
  if (opc == 3 || opc == 2 && size == 3)
    return FALSE;
  if (opc)
    nm = scaled ? "ldr" : "ldur";
  else
    nm = scaled ? "str" : "stur";
  sfx = "";
  if (opc == 2)
    sfx = A64DisNth("sb\0sh\0sw\0", size);
  else if (size < 2)
    sfx = A64DisNth("b\0h\0", size);
  k = size == 3 || opc == 2;
  CatPrint(dst, "%s%s ", nm, sfx);
  if (rt == 31)
    CatPrint(dst, "%szr", k ? "x" : "w");
  else
    CatPrint(dst, "%s%d", k ? "x" : "w", rt);
  StrCat(dst, ", ");
  if (opt < 0) {
    A64DisMem(dst, rn, off);
    return TRUE;
  }
  StrCat(dst, "[");
  A64DisR(dst, rn, "sp");
  if (opt == 8) {
    CatPrint(dst, w & 0x800 ? ", #%d]!" : "], #%d", off);
    return TRUE;
  }
  k = (w >> 12) & 1;
  if (opt == 3) {
    StrCat(dst, ", ");
    A64DisR(dst, (w >> 16) & 31, "xzr");
    if (k)
      CatPrint(dst, ", lsl #%d", size);
  } else
    A64DisExt(dst, (w >> 16) & 31, opt, size * k);
  StrCat(dst, "]");
  return TRUE;
}

Bool A64DisThree(I64 w, U8 *dst)
{
  //Rd, Rn, Rm, all X, no shift; and what is written with fewer
  I64 rd = w & 31, rn = (w >> 5) & 31, rm = (w >> 16) & 31;
  U8 *nm = NULL;
  switch (w & 0xFFE0FC00) {
    case 0x8B000000 :
    nm = "add";
    break;
    case 0xCB000000 :
    nm = "sub";
    break;
    case 0xEB000000 :
    nm = "subs";
    break;
    case 0xAB000000 :
    nm = "adds";
    break;
    case 0x8A000000 :
    nm = "and";
    break;
    case 0xEA000000 :
    nm = "ands";
    break;
    case 0xAA000000 :
    nm = "orr";
    break;
    case 0xCA000000 :
    nm = "eor";
    break;
    case 0x8A200000 :
    nm = "bic";
    break;
    case 0xAA200000 :
    nm = "orn";
    break;
    case 0x9B007C00 :
    nm = "mul";
    break;
    case 0x9AC00C00 :
    nm = "sdiv";
    break;
    case 0x9AC00800 :
    nm = "udiv";
    break;
    case 0x9AC02000 :
    nm = "lsl";
    break;
    case 0x9AC02400 :
    nm = "lsr";
    break;
    case 0x9AC02800 :
    nm = "asr";
    break;
  }
  if (!nm)
    return FALSE;
  if (rn == 31 && !StrCmp(nm, "orr"))
    StrCat(dst, "mov ");
  else if (rn == 31 && !StrCmp(nm, "orn"))
    StrCat(dst, "mvn ");
  else if (rn == 31 && !StrCmp(nm, "sub"))
    StrCat(dst, "neg ");
  else if (rd == 31 && !StrCmp(nm, "subs")) {
    StrCat(dst, "cmp ");
    A64DisR(dst, rn, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, rm, "xzr");
    return TRUE;
  } else {
    CatPrint(dst, "%s ", nm);
    A64DisR(dst, rd, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, rn, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, rm, "xzr");
    return TRUE;
  }
  A64DisR(dst, rd, "xzr");
  StrCat(dst, ", ");
  A64DisR(dst, rm, "xzr");
  return TRUE;
}

Bool A64DisFp(I64 w, U8 *dst)
{
  I64 rd = w & 31, rn = (w >> 5) & 31, rm = (w >> 16) & 31;
  U8 *nm = NULL;
  switch (w & 0xFFFFFC00) {
    case 0x9E620000 :
    CatPrint(dst, "scvtf d%d, ", rd);
    A64DisR(dst, rn, "xzr");
    return TRUE;
    case 0x9E670000 :
    CatPrint(dst, "fmov d%d, ", rd);
    A64DisR(dst, rn, "xzr");
    return TRUE;
    case 0x9E780000 :
    nm = "fcvtzs";
    break;
    case 0x9E700000 :
    nm = "fcvtms";
    break;
    case 0x9E640000 :
    nm = "fcvtas";
    break;
    case 0x9E660000 :
    nm = "fmov";
    break;
  }
  if (nm) {
    CatPrint(dst, "%s ", nm);
    A64DisR(dst, rd, "xzr");
    CatPrint(dst, ", d%d", rn);
    return TRUE;
  }
  switch (w & 0xFFFFFC00) {
    case 0x1E61C000 :
    nm = "fsqrt";
    break;
    case 0x1E60C000 :
    nm = "fabs";
    break;
    case 0x1E614000 :
    nm = "fneg";
    break;
    case 0x1E604000 :
    nm = "fmov";
    break;
  }
  if (nm) {
    CatPrint(dst, "%s d%d, d%d", nm, rd, rn);
    return TRUE;
  }
  if ((w & 0xFFE0FC1F) == 0x1E602000) {
    CatPrint(dst, "fcmp d%d, d%d", rn, rm);
    return TRUE;
  }
  switch (w & 0xFFE0FC00) {
    case 0x1E602800 :
    nm = "fadd";
    break;
    case 0x1E603800 :
    nm = "fsub";
    break;
    case 0x1E600800 :
    nm = "fmul";
    break;
    case 0x1E601800 :
    nm = "fdiv";
    break;
  }
  if (!nm)
    return FALSE;
  CatPrint(dst, "%s d%d, d%d, d%d", nm, rd, rn, rm);
  return TRUE;
}

Bool A64DisExcl(I64 w, U8 *dst)
{
  I64 rt = w & 31, rn = (w >> 5) & 31, rs = (w >> 16) & 31;
  U8 *b = "";
  U8 *r = "x";
  if (!(w >> 30)) {
    b = "b";
    r = "w";
  }
  switch (w & 0xBFFFFC00) {
    case 0x885FFC00 :
    case 0x085FFC00 :
    CatPrint(dst, "ldaxr%s ", b);
    break;
    case 0x889FFC00 :
    CatPrint(dst, "stlr ");
    break;
    default:
    if ((w & 0xBFE0FC00) != 0x8800FC00 && (w & 0xBFE0FC00) != 0x0800FC00)
      return FALSE;
    if (rs == 31)
      CatPrint(dst, "stlxr%s wzr, ", b);
    else
      CatPrint(dst, "stlxr%s w%d, ", b, rs);
  }
  if (rt == 31)
    CatPrint(dst, "%szr, ", r);
  else
    CatPrint(dst, "%s%d, ", r, rt);
  A64DisMem(dst, rn, 0);
  return TRUE;
}

I64 ArchDis(I64 pc, U8 *dst)
{
  I64 w = asm_dis_buf[0] | asm_dis_buf[1] << 8 | asm_dis_buf[2] << 16 | asm_dis_buf[3] << 24;
  I64 rd = w & 31, rn = (w >> 5) & 31, v, k;
  if ((w & 0xFFFFFC1F) == 0xD65F0000) {
    StrCat(dst, "ret");
    if (rn != 30)
      CatPrint(dst, " x%d", rn);
    return 4;
  }
  if ((w & 0xFFDFFC1F) == 0xD61F0000 && rn != 31) {
    CatPrint(dst, "%s x%d", w & 0x200000 ? "blr" : "br", rn);
    return 4;
  }
  if ((w & 0xFFE0001F) == 0xD4200000) {
    CatPrint(dst, "brk #%d", (w >> 5) & 0xFFFF);
    return 4;
  }
  if ((w & 0x7C000000) == 0x14000000) {
    CatPrint(dst, "%s ", w & 0x80000000 ? "bl" : "b");
    A64DisTarget(dst, pc + A64DisSext(w, 26) * 4);
    return 4;
  }
  if ((w & 0xFF000010) == 0x54000000) {
    CatPrint(dst, "b.%s ", A64DisNth(a64dis_cc, w & 15));
    A64DisTarget(dst, pc + A64DisSext(w >> 5, 19) * 4);
    return 4;
  }
  if ((w & 0xFE000000) == 0xB4000000) {
    CatPrint(dst, "%s ", w & 0x1000000 ? "cbnz" : "cbz");
    A64DisR(dst, rd, "xzr");
    StrCat(dst, ", ");
    A64DisTarget(dst, pc + A64DisSext(w >> 5, 19) * 4);
    return 4;
  }
  if ((w & 0x9F000000) == 0x10000000) {
    StrCat(dst, "adr ");
    A64DisR(dst, rd, "xzr");
    StrCat(dst, ", ");
    v = A64DisSext(w >> 5, 19) * 4;
    v += (w >> 29) & 3;
    A64DisTarget(dst, pc + v);
    return 4;
  }
  if ((w & 0x9F800000) == 0x91000000) {
    //add/sub/adds/subs #imm12{, lsl #12}
    v = (w >> 10) & 0xFFF;
    if (w & 0x400000)
      v <<= 12;
    k = (w >> 29) & 3;
    if (k == 3 && rd == 31) {
      StrCat(dst, "cmp ");
      A64DisR(dst, rn, "sp");
    } else if (!k && !v && (rd == 31 || rn == 31)) {
      StrCat(dst, "mov ");
      A64DisR(dst, rd, "sp");
      StrCat(dst, ", ");
      A64DisR(dst, rn, "sp");
      return 4;
    } else {
      CatPrint(dst, "%s ", A64DisNth("add\0adds\0sub\0subs\0", k));
      A64DisR(dst, rd, k & 1 ? "xzr" : "sp");
      StrCat(dst, ", ");
      A64DisR(dst, rn, "sp");
    }
    StrCat(dst, ", ");
    A64DisImm(dst, v);
    return 4;
  }
  if ((w & 0x9F800000) == 0x92800000 && (w >> 29 & 3) != 1) {
    CatPrint(dst, "%s ", A64DisNth("movn\0\0movz\0movk\0", (w >> 29) & 3));
    A64DisR(dst, rd, "xzr");
    CatPrint(dst, ", #0x%X", (w >> 5) & 0xFFFF);
    if (w >> 21 & 3)
      CatPrint(dst, ", lsl #%d", (w >> 21 & 3) * 16);
    v = ((w >> 5) & 0xFFFF) << ((w >> 21 & 3) * 16);
    if ((w >> 29 & 3) == 2) {
      a64dis_run = v;
      a64dis_run_rd = rd;
    } else if ((w >> 29 & 3) == 3 && a64dis_run_pc == pc && a64dis_run_rd == rd)
      a64dis_run |= v;
    else
      return 4;
    a64dis_run_pc = pc + 4;
    asm_dis_target = a64dis_run;
    return 4;
  }
  if ((w & 0x9FE00000) == 0x8B200000 && (w >> 10 & 7) < 5) {
    k = (w >> 29) & 3;
    CatPrint(dst, "%s ", A64DisNth("add\0adds\0sub\0subs\0", k));
    A64DisR(dst, rd, k & 1 ? "xzr" : "sp");
    StrCat(dst, ", ");
    A64DisR(dst, rn, "sp");
    A64DisExt(dst, (w >> 16) & 31, (w >> 13) & 7, (w >> 10) & 7);
    return 4;
  }
  if ((w & 0xFFC00000) == 0xD3400000 || (w & 0xFFC00000) == 0x93400000) {
    //ubfx and the sign extensions; imms >= immr
    v = (w >> 16) & 63;
    k = (w >> 10) & 63;
    if (rd == 31 || rn == 31 || k < v)
      return 0;
    if (w & 0x40000000)
      CatPrint(dst, "ubfx x%d, x%d, #%d, #%d", rd, rn, v, k - v + 1);
    else if (!v && (k == 7 || k == 15 || k == 31))
      CatPrint(dst, "sxt%s x%d, w%d", k == 7 ? "b" : k == 15 ? "h" : "w", rd, rn);
    else
      CatPrint(dst, "sbfx x%d, x%d, #%d, #%d", rd, rn, v, k - v + 1);
    return 4;
  }
  if ((w & 0xFFFF0FE0) == 0x9A9F07E0 && (w >> 12 & 15) < 14) {
    StrCat(dst, "cset ");
    A64DisR(dst, rd, "xzr");
    CatPrint(dst, ", %s", A64DisNth(a64dis_cc, (w >> 12 & 15) ^ 1));
    return 4;
  }
  if ((w & 0xFFE08000) == 0x9B008000 && (w >> 10 & 31) != 31) {
    StrCat(dst, "msub ");
    A64DisR(dst, rd, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, rn, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, (w >> 16) & 31, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, (w >> 10) & 31, "xzr");
    return 4;
  }
  if ((w & 0xFE000000) == 0xA8000000 && (w & 0x01800000)) {
    //stp/ldp: post 1, offset 2, pre 3
    k = (w >> 23) & 3;
    CatPrint(dst, "%s ", w & 0x400000 ? "ldp" : "stp");
    A64DisR(dst, rd, "xzr");
    StrCat(dst, ", ");
    A64DisR(dst, (w >> 10) & 31, "xzr");
    StrCat(dst, ", ");
    v = A64DisSext(w >> 15, 7) * 8;
    if (k == 1) {
      A64DisMem(dst, rn, 0);
      CatPrint(dst, ", #%d", v);
    } else if (k == 2)
      A64DisMem(dst, rn, v);
    else {
      StrCat(dst, "[");
      A64DisR(dst, rn, "sp");
      CatPrint(dst, ", #%d]!", v);
    }
    return 4;
  }
  if (A64DisSys(w, dst) || A64DisLoadStore(w, dst) || A64DisThree(w, dst) || A64DisFp(w, dst) || A64DisExcl(w, dst))
    return 4;
  return 0;
}
