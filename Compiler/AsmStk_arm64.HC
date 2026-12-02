// AsmStk_arm64.HC -- BSAAsmStmt for arm64: ONE statement of an `asm { Name:: ISA arm64; ... }`
// block (Compiler/AsmText.HC) to its words. A port of the host's A64AsmStmt
// (host/backend/arm64/be_arm64.c), form for form and word for word, so both compilers read one
// arm64 text the same way; the kernel smoke assembles every enc row of tests/isa/arm64.tsv
// (which GNU as holds) with THIS code on the arm and compares the bytes.
//
// A form the host does not have is not added here first: the host's encoder catalog is what
// GNU as checks. Anything else is refused with the form's name.
#define A64K_X		0
#define A64K_W		1
#define A64K_SP		2
#define A64K_XZR	3
#define A64K_WZR	4
#define A64K_D		5
#define A64S_MOVN	0
#define A64S_MOVZ	2
#define A64S_MOVK	3
U8 *a64as_p = NULL;
U0 A64AsW(I64 w)
{
  a64as_p[0] = w & 0xFF;
  a64as_p[1] = (w >> 8) & 0xFF;
  a64as_p[2] = (w >> 16) & 0xFF;
  a64as_p[3] = (w >> 24) & 0xFF;
  a64as_p += 4;
}

Bool A64AsReg(U8 *s, I64 *num, I64 *kind)
{
  I64 c = AsmTextLower(s[0]), n = 0, i = 1;
  if (AsmTextEq(s, "sp")) {
    *num = 31;
    *kind = A64K_SP;
    return TRUE;
  }
  if (AsmTextEq(s, "xzr")) {
    *num = 31;
    *kind = A64K_XZR;
    return TRUE;
  }
  if (AsmTextEq(s, "wzr")) {
    *num = 31;
    *kind = A64K_WZR;
    return TRUE;
  }
  if (AsmTextEq(s, "lr")) {
    *num = 30;
    *kind = A64K_X;
    return TRUE;
  }
  if (AsmTextEq(s, "fp")) {
    *num = 29;
    *kind = A64K_X;
    return TRUE;
  }
  if (c != 'x' && c != 'w' && c != 'd')
    return FALSE;
  if (s[1] < '0' || s[1] > '9')
    return FALSE;
  while (s[i] >= '0' && s[i] <= '9' && i < 4) {
    n = n * 10 + s[i] - '0';
    i++;
  }
  if (s[i])
    return FALSE;
  if (c == 'd') {
    if (n > 31)
      return FALSE;
    *kind = A64K_D;
  } else {
    if (n > 30)
      return FALSE;
    if (c == 'x')
      *kind = A64K_X;
    else
      *kind = A64K_W;
  }
  *num = n;
  return TRUE;
}

I64 A64AsX(U8 *s, Bool sp_ok, Bool zr_ok)
{
  //A 64-bit general register (x0-x30); sp_ok/zr_ok admit register 31 as that one.
  I64 n, k;
  if (!A64AsReg(s, &n, &k))
    return -1;
  if (k == A64K_X || (k == A64K_SP && sp_ok) || (k == A64K_XZR && zr_ok))
    return n;
  return -1;
}

I64 A64AsWr(U8 *s, Bool zr_ok)
{
  I64 n, k;
  if (!A64AsReg(s, &n, &k))
    return -1;
  if (k == A64K_W || (k == A64K_WZR && zr_ok))
    return n;
  return -1;
}

I64 A64AsD(U8 *s)
{
  I64 n, k;
  if (A64AsReg(s, &n, &k) && k == A64K_D)
    return n;
  return -1;
}

Bool A64AsImm(U8 *s, I64 *v)
{
  return s[0] == '#' && AsmTextNum(s + 1, v);
}

Bool A64AsMem(U8 *s0, I64 *rn, I64 *off)
{
  //[xN|sp] or [xN|sp, #off]; no pre/post index.
  U8 t[96];
  U8 *ops[3];
  U8 *mn;
  I64 len = StrLen(s0), n;
  if (len < 3 || s0[0] != '[' || s0[len - 1] != ']' || len >= 96)
    return FALSE;
  t[0] = 'm';
  t[1] = ' ';
  MemCpy(t + 2, s0 + 1, len - 2);
  t[len] = 0;
  n = AsmTextSplit(t, &mn, ops, 3);
  if (n < 1 || n > 2)
    return FALSE;
  *rn = A64AsX(ops[0], TRUE, FALSE);
  if (*rn < 0)
    return FALSE;
  *off = 0;
  return n == 1 || A64AsImm(ops[1], off);
}

I64 A64AsCond(U8 *s)
{
  U8 *cc = "eq\0ne\0hs\0lo\0mi\0pl\0vs\0vc\0hi\0ls\0ge\0lt\0gt\0le\0al\0";
  I64 i;
  for (i = 0; i < 15; i++)
    if (AsmTextEq(s, cc + 3 * i))
      return i;
  if (AsmTextEq(s, "cs"))
    return 2;
  if (AsmTextEq(s, "cc"))
    return 3;
  return -1;
}
U8 *a64as_sysreg = "midr_el1\0mpidr_el1\0id_aa64pfr0_el1\0id_aa64isar0_el1\0cntfrq_el0\0currentel\0sctlr_el1\0spsr_el1\0elr_el1\0sp_el0\0esr_el1\0far_el1\0vbar_el1\0tpidr_el1\0cntv_tval_el0\0cntv_ctl_el0\0cntv_cval_el0\0nzcv\0\0";
I64 a64as_sysreg_enc[18] = {0xD5380000, 0xD53800A0, 0xD5380400, 0xD5380600, 0xD53BE000, 0xD5384240, 0xD5381000, 0xD5384000, 0xD5384020, 0xD5384100, 0xD5385200, 0xD5386000, 0xD538C000, 0xD538D080, 0xD53BE300, 0xD53BE320, 0xD53BE340, 0xD53B4200};
#define A64AS_SYSREG_RO	6	//the first 6 are read-only
I64 A64AsSysReg(U8 *name)
{
  U8 *s = a64as_sysreg;
  I64 i = 0;
  while (*s) {
    if (AsmTextEq(name, s))
      return i;
    s += StrLen(s) + 1;
    i++;
  }
  return -1;
}
I64 a64as_narrow_bits[18] = {8, 8, 8, 8, 16, 16, 16, 16, 32, 32, 32, 32, 8, 8, 16, 16, 32, 32};
Bool A64AsNarrow(U8 *mn, U8 *rt, I64 *d, I64 *bits, I64 *sgn)
{
  //The narrow load/store mnemonics: rt, width and signedness from the spelling. ldr/str with a
  //W register is the 32-bit form; the signed loads take an X destination.
  U8 *names = "ldrb\0ldurb\0strb\0sturb\0ldrh\0ldurh\0strh\0sturh\0ldr\0ldur\0str\0stur\0ldrsb\0ldursb\0ldrsh\0ldursh\0ldrsw\0ldursw\0\0";
  U8 *s = names;
  I64 i = 0;
  while (*s) {
    if (AsmTextEq(mn, s)) {
      *bits = a64as_narrow_bits[i];
      if (i >= 12) {
        *sgn = 1;
        *d = A64AsX(rt, FALSE, FALSE);
      } else {
        *sgn = 0;
        *d = A64AsWr(rt, mn[0] == 's' || mn[0] == 'S');
      }
      return *d >= 0;
    }
    s += StrLen(s) + 1;
    i++;
  }
  return FALSE;
}
//The encoders: each one word, as the host's of the same name. A return of 1 is "does not
//fit", 2 "misaligned".
I64 A64AsAddSubImm(I64 rd, I64 rn, I64 imm, Bool sub)
{
  I64 base = 0x91000000;
  if (sub)
    base = 0xD1000000;
  if (imm < 0) {
    if (sub)
      base = 0x91000000;
    else
      base = 0xD1000000;
    imm = -imm;
  }
  if (imm <= 0xFFF) {
    A64AsW(base | (imm << 10) | (rn << 5) | rd);
    return 0;
  }
  if (!(imm & 0xFFF) && imm <= 0xFFF000) {
    A64AsW(base | (1 << 22) | ((imm >> 12) << 10) | (rn << 5) | rd);
    return 0;
  }
  return 1;
}

I64 A64AsRel(I64 target, I64 pc, I64 bits)
{
  //Branch distance in WORDS, or a status: the host's "report, do not refuse" -- the word is
  //always emitted (a forward label holds a guess in the first pass).
  I64 off = target - pc, d = off >> 2, lim = 1 << (bits - 1);
  if (off & 3)
    return 2;
  if (d < -lim || d > lim - 1)
    return 1;
  return 0;
}

I64 A64AsMemImm(I64 rt, I64 rn, I64 off, Bool load)
{
  I64 op;
  if (off >= 0 && !(off & 7) && (off >> 3) <= 0xFFF) {
    op = 0xF9000000;
    if (load)
      op = 0xF9400000;
    A64AsW(op | ((off >> 3) << 10) | (rn << 5) | rt);
    return 0;
  }
  if (off >= -256 && off <= 255) {
    op = 0xF8000000;
    if (load)
      op = 0xF8400000;
    A64AsW(op | ((off & 0x1FF) << 12) | (rn << 5) | rt);
    return 0;
  }
  return 1;
}

I64 A64AsMemNarrow(I64 rt, I64 rn, I64 off, Bool load, I64 bits, I64 sgn)
{
  I64 size, op, scale;
  switch (bits) {
    case 8 :
    size = 0;
    scale = 1;
    break;
    case 16 :
    size = 1 << 30;
    scale = 2;
    break;
    case 32 :
    size = 2 << 30;
    scale = 4;
    break;
    default:
    return 1;
  }
  if (!load)
    op = 0x39000000;
  else if (!sgn)
    op = 0x39400000;
  else
    op = 0x39800000;
  if (off >= 0 && !(off % scale) && off / scale <= 0xFFF) {
    A64AsW(size | op | ((off / scale) << 10) | (rn << 5) | rt);
    return 0;
  }
  if (off >= -256 && off <= 255) {
    A64AsW(size | (op & ~(1 << 24)) | ((off & 0x1FF) << 12) | (rn << 5) | rt);
    return 0;
  }
  return 1;
}

I64 A64AsExtend(I64 rd, I64 rn, I64 bits, Bool sgn)
{
  I64 imms, op = 0xD3400000;
  switch (bits) {
    case 8 :
    imms = 7;
    break;
    case 16 :
    imms = 15;
    break;
    case 32 :
    imms = 31;
    break;
    default:
    return 1;
  }
  if (sgn)
    op = 0x93400000;
  A64AsW(op | (imms << 10) | (rn << 5) | rd);
  return 0;
}

I64 A64AsLogicOp(U8 *mn)
{
  //The 3-register data-processing forms, by name; 0 = not one.
  if (AsmTextEq(mn, "and"))
    return 0x8A000000;
  if (AsmTextEq(mn, "orr"))
    return 0xAA000000;
  if (AsmTextEq(mn, "eor"))
    return 0xCA000000;
  if (AsmTextEq(mn, "bic"))
    return 0x8A200000;
  if (AsmTextEq(mn, "orn"))
    return 0xAA200000;
  if (AsmTextEq(mn, "mul"))
    return 0x9B007C00;
  if (AsmTextEq(mn, "sdiv"))
    return 0x9AC00C00;
  if (AsmTextEq(mn, "udiv"))
    return 0x9AC00800;
  if (AsmTextEq(mn, "lsl"))
    return 0x9AC02000;
  if (AsmTextEq(mn, "lsr"))
    return 0x9AC02400;
  if (AsmTextEq(mn, "asr"))
    return 0x9AC02800;
  return 0;
}

I64 A64AsFpOp(U8 *mn)
{
  if (AsmTextEq(mn, "fadd"))
    return 0x1E602800;
  if (AsmTextEq(mn, "fsub"))
    return 0x1E603800;
  if (AsmTextEq(mn, "fmul"))
    return 0x1E600800;
  if (AsmTextEq(mn, "fdiv"))
    return 0x1E601800;
  return 0;
}

I64 BSAAsmStmt(CAsmText *a, U8 *stmt, U8 *out)
{
  U8 *mn;
  U8 *op[5];
  U8 *ls;
  I64 n = AsmTextSplit(stmt, &mn, op, 5), r, v = 0, t = 0, rc = 0, d, x, y, z, sh, len, w;
  Bool load, pre, unscaled, scaled_ok;
  if (n < 0) {
    StrPrint(a->err, "too many operands");
    return -1;
  }
  a64as_p = out;
  r = AsmTextPc(a);
  if (AsmTextEq(mn, "ret") && !n)
    A64AsW(0xD65F03C0);
  else if (AsmTextEq(mn, "yield") && !n)
    A64AsW(0xD503203F);
  else if (AsmTextEq(mn, "wfi") && !n)
    A64AsW(0xD503207F);
  else if (AsmTextEq(mn, "isb") && !n)
    A64AsW(0xD5033FDF);
  else if (AsmTextEq(mn, "eret") && !n)
    A64AsW(0xD69F03E0);
  else if (AsmTextEq(mn, "dsb") && n == 1 && AsmTextEq(op[0], "ish"))
    A64AsW(0xD5033B9F);
  else if (AsmTextEq(mn, "dsb") && n == 1 && AsmTextEq(op[0], "ishst"))
    A64AsW(0xD5033A9F);
  else if (AsmTextEq(mn, "brk") && n == 1 && A64AsImm(op[0], &v) && !v)
    A64AsW(0xD4200000);
  else if ((AsmTextEq(mn, "br") || AsmTextEq(mn, "blr")) && n == 1 && (x = A64AsX(op[0], FALSE, FALSE)) >= 0) {
    if (AsmTextEq(mn, "br"))
      A64AsW(0xD61F0000 | (x << 5));
    else
      A64AsW(0xD63F0000 | (x << 5));
  } else if ((AsmTextEq(mn, "b") || AsmTextEq(mn, "bl")) && n == 1) {
    if (!AsmTextTarget(a, op[0], &t))
      return -1;
    rc = A64AsRel(t, r, 26);
    w = 0x14000000;
    if (AsmTextEq(mn, "bl"))
      w = 0x94000000;
    A64AsW(w | (((t - r) >> 2) & 0x3FFFFFF));
  } else if (n == 1 && AsmTextNEq(mn, "b.", 2) && A64AsCond(mn + 2) >= 0) {
    if (!AsmTextTarget(a, op[0], &t))
      return -1;
    rc = A64AsRel(t, r, 19);
    A64AsW(0x54000000 | ((((t - r) >> 2) & 0x7FFFF) << 5) | A64AsCond(mn + 2));
  } else if (AsmTextEq(mn, "ic") && n == 1 && AsmTextEq(op[0], "iallu"))
    A64AsW(0xD508751F);
  else if (AsmTextEq(mn, "dc") && n == 2 && AsmTextEq(op[0], "cvau") && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xD50B7B20 | x);
  else if ((AsmTextEq(mn, "cbz") || AsmTextEq(mn, "cbnz")) && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0) {
    if (!AsmTextTarget(a, op[1], &t))
      return -1;
    rc = A64AsRel(t, r, 19);
    w = 0xB4000000;
    if (AsmTextEq(mn, "cbnz"))
      w = 0xB5000000;
    A64AsW(w | ((((t - r) >> 2) & 0x7FFFF) << 5) | d);
  } else if ((AsmTextEq(mn, "stp") || AsmTextEq(mn, "ldp")) && (n == 3 || n == 4) && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (y = A64AsX(op[1], FALSE, FALSE)) >= 0) {
    //writeback only: [xn, #off]! (pre) or [xn], #off (post)
    load = mn[0] == 'l' || mn[0] == 'L';
    len = StrLen(op[2]);
    if (n == 3 && len > 2 && op[2][len - 1] == '!') {
      op[2][len - 1] = 0;
      if (!A64AsMem(op[2], &x, &v)) {
        StrPrint(a->err, "expected [xN, #off]!");
        return -1;
      }
      pre = TRUE;
    } else if (n == 4 && A64AsMem(op[2], &x, &t) && !t && A64AsImm(op[3], &v))
      pre = FALSE;
    else {
      StrPrint(a->err, "%s: only the writeback forms [xN, #off]! and [xN], #off", mn);
      return -1;
    }
    if (v % 8 || v < -512 || v > 504)
      rc = 1;
    else {
      if (load) {
        if (pre)
          w = 0xA9C00000;
        else
          w = 0xA8C00000;
      } else {
        if (pre)
          w = 0xA9800000;
        else
          w = 0xA8800000;
      }
      A64AsW(w | (((v / 8) & 0x7F) << 15) | (y << 10) | (x << 5) | d);
    }
  } else if (AsmTextEq(mn, "adr") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0) {
    if (!AsmTextTarget(a, op[1], &t))
      return -1;
    t -= r;
    if (t < -(1 << 20) || t > (1 << 20) - 1)
      rc = 1;
    A64AsW(0x10000000 | ((t & 3) << 29) | (((t >> 2) & 0x7FFFF) << 5) | d);
  } else if ((AsmTextEq(mn, "add") || AsmTextEq(mn, "sub")) && n == 3 && (d = A64AsX(op[0], TRUE, FALSE)) >= 0 && (x = A64AsX(op[1], TRUE, FALSE)) >= 0 && A64AsImm(op[2], &v))
    rc = A64AsAddSubImm(d, x, v, AsmTextEq(mn, "sub"));
  else if ((AsmTextEq(mn, "add") || AsmTextEq(mn, "sub")) && n == 3 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0 && (y = A64AsX(op[2], FALSE, FALSE)) >= 0) {
    w = 0x8B000000;
    if (AsmTextEq(mn, "sub"))
      w = 0xCB000000;
    A64AsW(w | (y << 16) | (x << 5) | d);
  } else if (AsmTextEq(mn, "add") && n == 4 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0 && (y = A64AsWr(op[2], FALSE)) >= 0 && AsmTextEq(op[3], "sxtw"))
    A64AsW(0x8B20C000 | (y << 16) | (x << 5) | d);
  else if (AsmTextEq(mn, "mov") && n == 2 && (d = A64AsX(op[0], TRUE, FALSE)) >= 0 && (x = A64AsX(op[1], TRUE, FALSE)) >= 0) {
    if (d == 31 || x == 31)
      rc = A64AsAddSubImm(d, x, 0, FALSE);
    //reg 31 is sp here
    else A64AsW(0xAA0003E0 | (x << 16) | d);
  } else if ((AsmTextEq(mn, "movz") || AsmTextEq(mn, "movk") || AsmTextEq(mn, "movn")) && (n == 2 || n == 3) && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && A64AsImm(op[1], &v)) {
    sh = 0;
    if (n == 3) {
      ls = op[2] + 3;
      while (*ls == ' ')
        ls++;
      if (!AsmTextNEq(op[2], "lsl", 3) || !A64AsImm(ls, &sh) || sh % 16) {
        StrPrint(a->err, "the shift must be `lsl #0/16/32/48`");
        return -1;
      }
    }
    if (AsmTextEq(mn, "movz"))
      w = A64S_MOVZ;
    else if (AsmTextEq(mn, "movk"))
      w = A64S_MOVK;
    else
      w = A64S_MOVN;
    if (v < 0 || v > 0xFFFF || sh < 0 || sh > 48)
      rc = 1;
    else
      A64AsW(0x92800000 | (w << 29) | ((sh / 16) << 21) | (v << 5) | d);
  } else if ((AsmTextEq(mn, "ldr") || AsmTextEq(mn, "str") || AsmTextEq(mn, "ldur") || AsmTextEq(mn, "stur")) && n == 2 && (d = A64AsX(op[0], FALSE, AsmTextEq(mn, "str") || AsmTextEq(mn, "stur"))) >= 0) {
    if (!A64AsMem(op[1], &x, &v)) {
      StrPrint(a->err, "expected [xN] or [xN, #off]");
      return -1;
    }
    unscaled = mn[2] == 'u' || mn[2] == 'U';
    scaled_ok = v >= 0 && !(v & 7) && (v >> 3) <= 0xFFF;
    if (unscaled == scaled_ok) {
      if (unscaled)
        StrPrint(a->err, "offset %d wants ldr/str", v);
      else
        StrPrint(a->err, "offset %d wants ldur/stur", v);
      return -1;
    }
    rc = A64AsMemImm(d, x, v, mn[0] == 'l' || mn[0] == 'L');
  } else if (n == 2 && A64AsMem(op[1], &x, &v) && A64AsNarrow(mn, op[0], &d, &y, &z)) {
    load = mn[0] == 'l' || mn[0] == 'L';
    unscaled = mn[2] == 'u' || mn[2] == 'U';
    t = y / 8;
    scaled_ok = v >= 0 && !(v % t) && v / t <= 0xFFF;
    if (unscaled == scaled_ok) {
      if (unscaled)
        StrPrint(a->err, "offset %d wants the scaled form", v);
      else
        StrPrint(a->err, "offset %d wants the unscaled form", v);
      return -1;
    }
    rc = A64AsMemNarrow(d, x, v, load, y, z);
  } else if (AsmTextEq(mn, "scvtf") && n == 2 && (d = A64AsD(op[0])) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0x9E620000 | (x << 5) | d);
  else if (AsmTextEq(mn, "fcvtzs") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsD(op[1])) >= 0)
    A64AsW(0x9E780000 | (x << 5) | d);
  else if (AsmTextEq(mn, "fcvtms") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsD(op[1])) >= 0)
    A64AsW(0x9E700000 | (x << 5) | d);
  else if (AsmTextEq(mn, "fcvtas") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsD(op[1])) >= 0)
    A64AsW(0x9E640000 | (x << 5) | d);
  else if (AsmTextEq(mn, "fmov") && n == 2 && (d = A64AsD(op[0])) >= 0 && (x = A64AsX(op[1], FALSE, TRUE)) >= 0)
    A64AsW(0x9E670000 | (x << 5) | d);
  else if (AsmTextEq(mn, "fmov") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsD(op[1])) >= 0)
    A64AsW(0x9E660000 | (x << 5) | d);
  else if ((AsmTextEq(mn, "fsqrt") || AsmTextEq(mn, "fabs") || AsmTextEq(mn, "fneg")) && n == 2 && (d = A64AsD(op[0])) >= 0 && (x = A64AsD(op[1])) >= 0) {
    if (AsmTextEq(mn, "fsqrt"))
      w = 0x1E61C000;
    else if (AsmTextEq(mn, "fabs"))
      w = 0x1E60C000;
    else
      w = 0x1E614000;
    A64AsW(w | (x << 5) | d);
  } else if ((w = A64AsFpOp(mn)) && n == 3 && (d = A64AsD(op[0])) >= 0 && (x = A64AsD(op[1])) >= 0 && (y = A64AsD(op[2])) >= 0)
    A64AsW(w | (y << 16) | (x << 5) | d);
  else if (AsmTextEq(mn, "fcmp") && n == 2 && (d = A64AsD(op[0])) >= 0 && (x = A64AsD(op[1])) >= 0)
    A64AsW(0x1E602000 | (x << 16) | (d << 5));
  else if (AsmTextEq(mn, "mrs") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && AsmTextEq(op[1], "daif"))
    A64AsW(0xD53B4220 | d);
  else if (AsmTextEq(mn, "mrs") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && AsmTextEq(op[1], "cntvct_el0"))
    A64AsW(0xD53BE040 | d);
  else if (AsmTextEq(mn, "mrs") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (z = A64AsSysReg(op[1])) >= 0)
    A64AsW(a64as_sysreg_enc[z] | d);
  else if (AsmTextEq(mn, "msr") && n == 2 && AsmTextEq(op[0], "daif") && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xD51B4220 | x);
  else if (AsmTextEq(mn, "msr") && n == 2 && (z = A64AsSysReg(op[0])) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0) {
    if (z < A64AS_SYSREG_RO) {
      StrPrint(a->err, "msr %s: that system register is read-only", op[0]);
      return -1;
    }
    A64AsW ((a64as_sysreg_enc[z] & ~0x00200000) | x);
  } else if (AsmTextEq(mn, "msr") && n == 2 && AsmTextEq(op[0], "daifset") && A64AsImm(op[1], &v) && v >= 0 && v <= 15)
    A64AsW(0xD50340DF | (v << 8));
  else if (AsmTextEq(mn, "msr") && n == 2 && AsmTextEq(op[0], "daifclr") && A64AsImm(op[1], &v) && v >= 0 && v <= 15)
    A64AsW(0xD50340FF | (v << 8));
  else if (AsmTextEq(mn, "tlbi") && n == 2 && AsmTextEq(op[0], "vaae1is") && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xD5088360 | x);
  else if (AsmTextEq(mn, "ubfx") && n == 4 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0 && A64AsImm(op[2], &v) && A64AsImm(op[3], &t)) {
    if (v == 12 && t == 44)
      A64AsW(0xD3400000 | (12 << 16) | (55 << 10) | (x << 5) | d);
    else if (!v && (t == 8 || t == 16 || t == 32))
      rc = A64AsExtend(d, x, t, FALSE);
    else {
      StrPrint(a->err, "ubfx #%d, #%d has no encoder (only #0 with 8/16/32, and #12, #44)", v, t);
      return -1;
    }
  } else if ((AsmTextEq(mn, "sxtb") || AsmTextEq(mn, "sxth") || AsmTextEq(mn, "sxtw")) && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsWr(op[1], FALSE)) >= 0) {
    if (mn[3] == 'b' || mn[3] == 'B')
      rc = A64AsExtend(d, x, 8, TRUE);
    else if (mn[3] == 'h' || mn[3] == 'H')
      rc = A64AsExtend(d, x, 16, TRUE);
    else
      rc = A64AsExtend(d, x, 32, TRUE);
  } else if (AsmTextEq(mn, "ldaxr") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && A64AsMem(op[1], &x, &v) && !v)
    A64AsW(0xC85FFC00 | (x << 5) | d);
  else if (AsmTextEq(mn, "ldaxrb") && n == 2 && (d = A64AsWr(op[0], FALSE)) >= 0 && A64AsMem(op[1], &x, &v) && !v)
    A64AsW(0x085FFC00 | (x << 5) | d);
  else if (AsmTextEq(mn, "stlr") && n == 2 && (d = A64AsX(op[0], FALSE, TRUE)) >= 0 && A64AsMem(op[1], &x, &v) && !v)
    A64AsW(0xC89FFC00 | (x << 5) | d);
  else if (AsmTextEq(mn, "stlxr") && n == 3 && (z = A64AsWr(op[0], FALSE)) >= 0 && (d = A64AsX(op[1], FALSE, TRUE)) >= 0 && A64AsMem(op[2], &x, &v) && !v)
    A64AsW(0xC800FC00 | (z << 16) | (x << 5) | d);
  else if (AsmTextEq(mn, "stlxrb") && n == 3 && (z = A64AsWr(op[0], FALSE)) >= 0 && (d = A64AsWr(op[1], TRUE)) >= 0 && A64AsMem(op[2], &x, &v) && !v)
    A64AsW(0x0800FC00 | (z << 16) | (x << 5) | d);
  else if ((w = A64AsLogicOp(mn)) && n == 3 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, TRUE)) >= 0 && (y = A64AsX(op[2], FALSE, FALSE)) >= 0)
    A64AsW(w | (y << 16) | (x << 5) | d);
  else if (AsmTextEq(mn, "msub") && n == 4 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0 && (y = A64AsX(op[2], FALSE, FALSE)) >= 0 && (z = A64AsX(op[3], FALSE, FALSE)) >= 0)
    A64AsW(0x9B008000 | (y << 16) | (z << 10) | (x << 5) | d);
  else if (AsmTextEq(mn, "mvn") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xAA200000 | (x << 16) | (31 << 5) | d);
  else if (AsmTextEq(mn, "neg") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (x = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xCB000000 | (x << 16) | (31 << 5) | d);
  else if (AsmTextEq(mn, "cmp") && n == 2 && (x = A64AsX(op[0], FALSE, FALSE)) >= 0 && A64AsImm(op[1], &v)) {
    if (v < 0 || v > 0xFFF)
      rc = 1;
    else
      A64AsW(0xF1000000 | (v << 10) | (x << 5) | 31);
  } else if (AsmTextEq(mn, "cmp") && n == 2 && (x = A64AsX(op[0], FALSE, FALSE)) >= 0 && (y = A64AsX(op[1], FALSE, FALSE)) >= 0)
    A64AsW(0xEB000000 | (y << 16) | (x << 5) | 31);
  else if (AsmTextEq(mn, "cset") && n == 2 && (d = A64AsX(op[0], FALSE, FALSE)) >= 0 && (z = A64AsCond(op[1])) >= 0 && z < 14)
    A64AsW(0x9A9F07E0 | ((z ^ 1) << 12) | d);
  else {
    StrPrint(a->err, "no arm64 encoder for this form (%s with %d operand(s))", mn, n);
    return -1;
  }
  if (rc == 1) {
    StrPrint(a->err, "the operand is out of range for %s", mn);
    return -1;
  }
  if (rc) {
    StrPrint(a->err, "%s: misaligned or unencodable operand", mn);
    return -1;
  }
  return a64as_p - out;
}
