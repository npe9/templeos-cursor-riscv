// AsmStk_m68k.HC -- BSAAsmStmt for m68k: ONE statement of an `asm { Name:: ISA m68k; ... }`
// block (Compiler/AsmText.HC) to its big-endian words. A port of the host's M68AsmStmt
// (host/backend/m68k/be_m68k.c), form for form and word for word, so both compilers read one
// 68040 text the same way; the kernel smoke assembles every enc row of tests/isa/m68k.tsv
// (which GNU as holds) with THIS code on the arm and compares the bytes.
//
// GNU (MIT) syntax: source first. Registers with or without `%`. A branch must name its size
// (.s, .w or .l), as on the host: an unsized one would be relaxed by GNU, and a body whose bytes
// depend on a relaxation choice is the m68k reach bug waiting to recur. A form the host does not
// have is not added here first: the host's encoder catalog is what GNU as checks, and
// `make m68k-ea-check` holds the host's effective-address families (M68AsEaForms here) to it over
// every size and mode. So must every other mnemonic with more than one size name it: GNU reads a
// bare `add` as add.w.
// THE KIND IS THE EA MODE'S BIT NUMBER: 0..6 are the mode field itself, 7..11 are mode 7's
// register field plus 7, so an EA class (M68C_*) is a mask over kinds.
#define M68K_D		0
#define M68K_A		1
#define M68K_AIND	2
#define M68K_POST	3
#define M68K_PRE	4
#define M68K_DISP	5
#define M68K_IDX	6
#define M68K_ABSW	7
#define M68K_ABSL	8
#define M68K_PCD	9
#define M68K_PCX	10
#define M68K_IMM	11
#define M68K_FP		12
#define M68K_OTHER	13
#define M68C_ALL	0xFFF
#define M68C_DATA	0xFFD
#define M68C_ALT	0x1FF
#define M68C_DALT	0x1FD
#define M68C_MALT	0x1FC
#define M68C_CTL	0x7E4
#define M68C_CALT	0x1E4
#define M68K_FMT_L	0
#define M68K_FMT_D	5
class CM68AsOp
{
  I64 kind, rn, v;
  I64 xw;
  //IDX, PCX: the brief extension word without its displacement
  U8 pc[96];
  //PCD, PCX: the target's text, empty when v is a literal displacement
};
U8 *m68as_p = NULL;
U8 *m68as_out = NULL;
CAsmText *m68as_a = NULL;
I64 m68as_sz = 0;
// the statement being encoded: its bytes, its block, its size suffix (0: none)
U0 M68AsW(I64 w)
{
  m68as_p[0] = (w >> 8) & 0xFF;
  m68as_p[1] = w & 0xFF;
  m68as_p += 2;
}

U0 M68AsL(I64 v)
{
  M68AsW ((v >> 16) & 0xFFFF);
  M68AsW(v & 0xFFFF);
}

Bool M68AsRegName(U8 *s, I64 *kind, I64 *rn)
{
  I64 c;
  if (*s == '%')
    s++;
  if (AsmTextEq(s, "sp")) {
    *kind = M68K_A;
    *rn = 7;
    return TRUE;
  }
  if (AsmTextEq(s, "fp")) {
    *kind = M68K_A;
    *rn = 6;
    return TRUE;
  }
  c = AsmTextLower(s[0]);
  if ((c == 'd' || c == 'a') && s[1] >= '0' && s[1] <= '7' && !s[2]) {
    if (c == 'd')
      *kind = M68K_D;
    else
      *kind = M68K_A;
    *rn = s[1] - '0';
    return TRUE;
  }
  if (c == 'f' && AsmTextLower(s[1]) == 'p' && s[2] >= '0' && s[2] <= '7' && !s[3]) {
    *kind = M68K_FP;
    *rn = s[2] - '0';
    return TRUE;
  }
  return FALSE;
}

Bool M68AsAReg(U8 *s, I64 *rn)
{
  I64 k;
  return M68AsRegName(s, &k, rn) && k == M68K_A;
}

Bool M68AsIndex(U8 *s, I64 *xw)
{
  //`Xn`, `Xn.w`, `Xn.l`, each with an optional `*1|2|4|8`: the brief extension word's top byte.
  I64 k, n, scale = 0, lng = 1;
  U8 *q = AsmTextChr(s, '*');
  if (q) {
    if (q[1] == '1')
      scale = 0;
    else if (q[1] == '2')
      scale = 1;
    else if (q[1] == '4')
      scale = 2;
    else if (q[1] == '8')
      scale = 3;
    else
      return FALSE;
    if (q[2])
      return FALSE;
    *q = 0;
  }
  q = AsmTextChr(s, '.');
  if (q) {
    if (AsmTextEq(q, ".w"))
      lng = 0;
    else if (!AsmTextEq(q, ".l"))
      return FALSE;
    *q = 0;
  }
  if (!M68AsRegName(s, &k, &n) || k > M68K_A)
    return FALSE;
  *xw = (k << 15) | (n << 12) | (lng << 11) | (scale << 9);
  return TRUE;
}

Bool M68AsAbs(U8 *num, U8 *suf, CM68AsOp *o)
{
  //An absolute address: .w or .l as written, else the short form when its sign extension is the
  //address, as GNU picks. A .w that does not reach is refused.
  Bool fits;
  if (!AsmTextNum(num, &o->v) || o->v < -0x80000000 || o->v > 0xFFFFFFFF)
    return FALSE;
  o->v = o->v & 0xFFFFFFFF;
  fits = o->v < 0x8000 || o->v >= 0xFFFF8000;
  if (!*suf) {
    if (fits)
      o->kind = M68K_ABSW;
    else
      o->kind = M68K_ABSL;
  } else if (AsmTextEq(suf, ".l"))
    o->kind = M68K_ABSL;
  else if (AsmTextEq(suf, ".w") && fits)
    o->kind = M68K_ABSW;
  else
    return FALSE;
  return TRUE;
}

Bool M68AsIsPc(U8 *s)
{
  return AsmTextEq(s, "%pc") || AsmTextEq(s, "pc");
}

Bool M68AsOp(U8 *s0, CM68AsOp *o)
{
  U8 s[96];
  U8 *part[3];
  U8 *par;
  U8 *q;
  I64 l = StrLen(s0), np = 0, i = 0;
  Bool pc;
  if (l >= 96 || !l)
    return FALSE;
  StrCpy(s, s0);
  o->kind = 0;
  o->rn = 0;
  o->v = 0;
  o->xw = 0;
  o->pc[0] = 0;
  if (M68AsRegName(s, &o->kind, &o->rn))
    return TRUE;
  if (s[0] == '#') {
    o->kind = M68K_IMM;
    return AsmTextNum(s + 1, &o->v);
  }
  par = AsmTextChr(s, '(');
  if (!par) {
    //0x1000, 0x1000.w, 0x1000.l; anything else is a name
    if (s[0] >= '0' && s[0] <= '9') {
      q = AsmTextChr(s, '.');
      if (!q)
        return M68AsAbs(s, "", o);
      *q = 0;
      if (q[1] && !q[2] && AsmTextLower(q[1]) == 'w')
        return M68AsAbs(s, ".w", o);
      if (q[1] && !q[2] && AsmTextLower(q[1]) == 'l')
        return M68AsAbs(s, ".l", o);
      return FALSE;
    }
    o->kind = M68K_OTHER;
    return TRUE;
  }
  if (s[0] == '-' && par == s + 1 && s[l - 1] == ')') {
    s[l - 1] = 0;
    o->kind = M68K_PRE;
    return M68AsAReg(s + 2, &o->rn);
  }
  if (par == s && l > 3 && s[l - 1] == '+' && s[l - 2] == ')') {
    s[l - 2] = 0;
    o->kind = M68K_POST;
    return M68AsAReg(s + 1, &o->rn);
  }
  q = AsmTextChr(par, ')');
  if (q && par == s && q[1] == '.') {
    //(0x1000).w
    *q = 0;
    return M68AsAbs(s + 1, q + 1, o);
  }
  if (!q || q[1]) {
    //(%a1):(%a2) and the like: the instruction decides
    o->kind = M68K_OTHER;
    return TRUE;
  }
  //d(%aN), (d,%aN), and either with an index; %pc for %aN
  *q = 0;
  *par = 0;
  if (par != s)
    part[np++] = s;
  q = par + 1;
  while (q) {
    if (np == 3)
      return FALSE;
    while (*q == ' ')
      q++;
    part[np++] = q;
    q = AsmTextChr(q, ',');
    if (q) {
      *q = 0;
      q++;
    }
  }
  if (np == 1) {
    if (M68AsAReg(part[0], &o->rn)) {
      o->kind = M68K_AIND;
      return TRUE;
    }
    return M68AsAbs(part[0], "", o);
  }
  if (!M68AsAReg(part[0], &o->rn) && !M68AsIsPc(part[0])) {
    //a displacement comes first
    i = 1;
    if (!AsmTextNum(part[0], &o->v))
      StrCpy(o->pc, part[0]);
  }
  pc = M68AsIsPc(part[i]);
  if (!pc && (!M68AsAReg(part[i], &o->rn) || o->pc[0]))
    return FALSE;
  if (np > i + 2)
    return FALSE;
  if (np == i + 2) {
    if (!M68AsIndex(part[i + 1], &o->xw))
      return FALSE;
    if (pc)
      o->kind = M68K_PCX;
    else
      o->kind = M68K_IDX;
    return TRUE;
  }
  if (pc) {
    o->kind = M68K_PCD;
    l = StrLen(o->pc);
    //lea (target.l,%pc) is a form of its own
    if (l > 2 && AsmTextEq(o->pc + l - 2, ".l"))
      o->kind = M68K_OTHER;
  } else if (o->v)
    o->kind = M68K_DISP;
  else
    //0(%aN) is (%aN), as GNU encodes it
    o->kind = M68K_AIND;
  return TRUE;
}

I64 M68AsEaNoExt(CM68AsOp *o)
{
  //The 6-bit EA field of an operand with NO extension word, or -1.
  switch (o->kind) {
    case M68K_D :
    return o->rn;
    case M68K_A :
    return 0x08 | o->rn;
    case M68K_AIND :
    return 0x10 | o->rn;
    case M68K_POST :
    return 0x18 | o->rn;
    case M68K_PRE :
    return 0x20 | o->rn;
  }
  return -1;
}

I64 M68AsCond(U8 *s)
{
  //The condition field, or -1.
  if (AsmTextEq(s, "t"))
    return 0;
  if (AsmTextEq(s, "f"))
    return 1;
  if (AsmTextEq(s, "hi"))
    return 2;
  if (AsmTextEq(s, "ls"))
    return 3;
  if (AsmTextEq(s, "cc") || AsmTextEq(s, "hs"))
    return 4;
  if (AsmTextEq(s, "cs") || AsmTextEq(s, "lo"))
    return 5;
  if (AsmTextEq(s, "ne"))
    return 6;
  if (AsmTextEq(s, "eq"))
    return 7;
  if (AsmTextEq(s, "vc"))
    return 8;
  if (AsmTextEq(s, "vs"))
    return 9;
  if (AsmTextEq(s, "pl"))
    return 10;
  if (AsmTextEq(s, "mi"))
    return 11;
  if (AsmTextEq(s, "ge"))
    return 12;
  if (AsmTextEq(s, "lt"))
    return 13;
  if (AsmTextEq(s, "gt"))
    return 14;
  if (AsmTextEq(s, "le"))
    return 15;
  return -1;
}

I64 M68AsCtrlReg(U8 *s)
{
  if (*s == '%')
    s++;
  if (AsmTextEq(s, "dfc"))
    return 0x001;
  if (AsmTextEq(s, "cacr"))
    return 0x002;
  if (AsmTextEq(s, "vbr"))
    return 0x801;
  return -1;
}
// The cache set a cpusha operand names (dc 1, ic 2, bc 3), or -1.
I64 M68AsCaches(U8 *s)
{
  if (*s == '%')
    s++;
  if (AsmTextEq(s, "dc"))
    return 1;
  if (AsmTextEq(s, "ic"))
    return 2;
  if (AsmTextEq(s, "bc"))
    return 3;
  return -1;
}

I64 M68AsD16(I64 d)
{
  //A 16-bit displacement word; 1 when d does not fit.
  if (d < -32768 || d > 32767)
    return 1;
  M68AsW(d & 0xFFFF);
  return 0;
}

U0 M68AsFpFromEa(I64 fmt, I64 opmode, I64 dst, I64 ea)
{
  M68AsW(0xF200 | ea);
  M68AsW ((1 << 14) | (fmt << 10) | (dst << 7) | opmode);
}

U0 M68AsFpToEa(I64 fmt, I64 src, I64 ea)
{
  M68AsW(0xF200 | ea);
  M68AsW ((3 << 13) | (fmt << 10) | (src << 7));
}

I64 M68AsBranch(I64 sz, I64 cond, I64 t, I64 r)
{
  //b<cc>.s/.w/.l to t from the opcode at r: the displacement is from r+2. 1 when out of range.
  I64 d = t - (r + 2);
  if (sz == 's') {
    M68AsW(0x6000 | (cond << 8) | (d & 0xFF));
    return d < -128 || d > 127 || d == 0 || d == -1;
  }
  if (sz == 'w') {
    M68AsW(0x6000 | (cond << 8));
    M68AsW(d & 0xFFFF);
    return d < -32768 || d > 32767;
  }
  M68AsW(0x60FF | (cond << 8));
  M68AsL(d & 0xFFFFFFFF);
  return d < -0x80000000 || d > 0x7FFFFFFF;
}

I64 M68AsFail(U8 *fmt, U8 *arg)
{
  StrPrint(m68as_a->err, fmt, arg);
  return -1;
}

Bool M68AsIs(CM68AsOp *o, I64 cls)
{
  return o->kind <= M68K_IMM && ((cls >> o->kind) & 1);
}

I64 M68AsEa(CM68AsOp *o)
{
  if (o->kind <= M68K_IDX)
    return (o->kind << 3) | o->rn;
  return 0x38 | (o->kind - M68K_ABSW);
}

Bool M68AsNoSize(U8 *mn, U8 *want)
{
  //Is the size suffix missing or not one of want ("bwl")? The reason is in err.
  if (!m68as_sz) {
    StrPrint(m68as_a->err, "%s must name its size: %s", mn, want);
    return TRUE;
  }
  if (!AsmTextChr(want, m68as_sz)) {
    StrPrint(m68as_a->err, "%s: the sizes are %s", mn, want);
    return TRUE;
  }
  return FALSE;
}

Bool M68AsByteA(CM68AsOp *o)
{
  if (m68as_sz != 'b' || o->kind != M68K_A)
    return FALSE;
  M68AsFail("an address register has no byte size%s", "");
  return TRUE;
}

I64 M68AsImm(I64 v)
{
  //An immediate of the instruction's size. A byte's word is the value's low 16 bits, as GNU writes
  //it (#-1 is ffff, #255 is 00ff); the CPU reads the low byte.
  I64 lo = -0x80000000, hi = 0xFFFFFFFF;
  if (m68as_sz == 'b') {
    lo = -128;
    hi = 255;
  } else if (m68as_sz == 'w') {
    lo = -32768;
    hi = 65535;
  }
  if (v < lo || v > hi)
    return M68AsFail("the immediate does not fit the size%s", "");
  if (m68as_sz == 'l')
    M68AsW ((v >> 16) & 0xFFFF);
  M68AsW(v & 0xFFFF);
  return 1;
}

I64 M68AsExt(CM68AsOp *o)
{
  //The operand's own extension words. A %pc displacement counts from ITS extension word.
  //1, or -1 with err set.
  I64 d = o->v, t = 0;
  if (o->kind == M68K_IMM)
    return M68AsImm(d);
  if (o->pc[0]) {
    if (!AsmTextTarget(m68as_a, o->pc, &t))
      return -1;
    d = t - (AsmTextPc(m68as_a) + (m68as_p - m68as_out));
  }
  if (o->kind == M68K_DISP || o->kind == M68K_PCD) {
    if (d < -32768 || d > 32767)
      return M68AsFail("the displacement does not fit 16 bits%s", "");
    M68AsW(d & 0xFFFF);
  } else if (o->kind == M68K_IDX || o->kind == M68K_PCX) {
    if (d < -128 || d > 127)
      return M68AsFail("a displacement with an index is -128..127%s", "");
    M68AsW(o->xw | (d & 0xFF));
  } else if (o->kind == M68K_ABSW)
    M68AsW(d & 0xFFFF);
  else if (o->kind == M68K_ABSL)
    M68AsL(d);
  return 1;
}

I64 M68AsExt2(CM68AsOp *s, CM68AsOp *d)
{
  if (M68AsExt(s) < 0)
    return -1;
  return M68AsExt(d);
}

I64 M68AsRegList(U8 *s0)
{
  //A movem register list, %d0-%d3/%a0/%a6, as the mask with d0 at bit 0. 0 if it is not one.
  U8 s[96];
  U8 *p = s;
  U8 *q;
  U8 *dash;
  I64 m = 0, k, rn, k2, r2, last;
  if (StrLen(s0) >= 96)
    return 0;
  StrCpy(s, s0);
  while (p) {
    q = AsmTextChr(p, '/');
    if (q) {
      *q = 0;
      q++;
    }
    dash = AsmTextChr(p, '-');
    if (dash) {
      *dash = 0;
      dash++;
    }
    if (!M68AsRegName(p, &k, &rn) || k > M68K_A)
      return 0;
    if (k)
      rn += 8;
    last = rn;
    if (dash) {
      if (!M68AsRegName(dash, &k2, &r2) || k2 > M68K_A)
        return 0;
      if (k2)
        r2 += 8;
      last = r2;
      if (last < rn)
        return 0;
    }
    while (rn <= last) {
      m |= 1 << rn;
      rn++;
    }
    p = q;
  }
  return m;
}

I64 M68AsDPair(U8 *s0, I64 *hi, I64 *lo)
{
  //"Dh:Dl" or "Dl" (then *hi = *lo). 2 or 1 registers read, 0 if neither.
  U8 s[48];
  U8 *c;
  I64 k;
  if (StrLen(s0) >= 48)
    return 0;
  StrCpy(s, s0);
  c = AsmTextChr(s, ':');
  if (!c) {
    if (!M68AsRegName(s, &k, lo) || k != M68K_D)
      return 0;
    *hi = *lo;
    return 1;
  }
  *c = 0;
  if (!M68AsRegName(s, &k, hi) || k != M68K_D)
    return 0;
  if (!M68AsRegName(c + 1, &k, lo) || k != M68K_D)
    return 0;
  return 2;
}

I64 M68AsZf()
{
  //The usual size field, bits 7..6.
  if (m68as_sz == 'b')
    return 0;
  if (m68as_sz == 'w')
    return 0x40;
  return 0x80;
}
// The families below are the host's M68AsmEaForms, one function a family. Each returns 1:
// encoded; 0: not these operands (the caller goes on); -1: refused, err set. b is the mnemonic
// without its size, in lower case; mn as typed.
I64 M68AsMove(U8 *mn, U8 *b, U8 **op, CM68AsOp *s, CM68AsOp *d)
{
  I64 w = 0;
  if (!b[4] && m68as_sz == 'w') {
    //the status register, whole (supervisor) or its low byte
    if (AsmTextEq(op[0], "%sr"))
      w = 0x40C0;
    else if (AsmTextEq(op[0], "%ccr"))
      w = 0x42C0;
    if (w && M68AsIs(d, M68C_DALT)) {
      M68AsW(w | M68AsEa(d));
      return M68AsExt(d);
    }
    w = 0;
    if (AsmTextEq(op[1], "%sr"))
      w = 0x46C0;
    else if (AsmTextEq(op[1], "%ccr"))
      w = 0x44C0;
    if (w && M68AsIs(s, M68C_DATA)) {
      M68AsW(w | M68AsEa(s));
      return M68AsExt(s);
    }
  }
  if (s->kind > M68K_IMM || d->kind > M68K_IMM)
    return 0;
  if (M68AsNoSize(mn, "bwl") || M68AsByteA(s) || M68AsByteA(d))
    return -1;
  if (b[4] && d->kind != M68K_A)
    return M68AsFail("%s needs an address register destination", mn);
  if (!M68AsIs(d, M68C_ALT))
    return M68AsFail("%s cannot write its second operand", mn);
  if (m68as_sz == 'l' && s->kind == M68K_IMM && d->kind == M68K_D && ((s->v >= -128 && s->v <= 127) || (s->v >= 0xFFFFFF80 && s->v <= 0xFFFFFFFF))) {
    //moveq, as GNU encodes it
    M68AsW(0x7000 | (d->rn << 9) | (s->v & 0xFF));
    return 1;
  }
  //the move opcode's size field is NOT in size order: byte 0x1000, long 0x2000, word 0x3000
  w = 0x2000;
  if (m68as_sz == 'b')
    w = 0x1000;
  else if (m68as_sz == 'w')
    w = 0x3000;
  M68AsW(w | ((M68AsEa(d) & 7) << 9) | ((M68AsEa(d) >> 3) << 6) | M68AsEa(s));
  return M68AsExt2(s, d);
}

I64 M68AsAddSub(U8 *mn, U8 *b, CM68AsOp *s, CM68AsOp *d)
{
  //add sub, adda suba, addi subi, addq subq, addx subx
  I64 w = 0xD000, zf = M68AsZf, form = b[3], q = 0x5000, imm = 0x0600;
  if (b[0] == 's') {
    w = 0x9000;
    q = 0x5100;
    imm = 0x0400;
  }
  if (form == 'x') {
    if (s->kind != d->kind || (s->kind != M68K_D && s->kind != M68K_PRE))
      return 0;
    if (M68AsNoSize(mn, "bwl"))
      return -1;
    if (s->kind == M68K_PRE)
      w |= 8;
    M68AsW(w | 0x100 | (d->rn << 9) | zf | s->rn);
    return 1;
  }
  if (s->kind > M68K_IMM || d->kind > M68K_IMM)
    return 0;
  if ((form == 'i' || form == 'q') && s->kind != M68K_IMM)
    return 0;
  if (M68AsNoSize(mn, "bwl") || (form != 'i' && (M68AsByteA(s) || M68AsByteA(d))))
    return -1;
  if (form == 'a' && d->kind != M68K_A)
    return M68AsFail("%s needs an address register destination", mn);
  if (form == 'q' && (s->v < 1 || s->v > 8))
    return M68AsFail("%s takes #1..8", mn);
  if ((form == 'q' && !M68AsIs(d, M68C_ALT)) || (form == 'i' && !M68AsIs(d, M68C_DALT)))
    return M68AsFail("%s cannot write its second operand", mn);
  if (form == 'q' || (!form && s->kind == M68K_IMM && s->v >= 1 && s->v <= 8 && M68AsIs(d, M68C_ALT))) {
    M68AsW(q | ((s->v & 7) << 9) | zf | M68AsEa(d));
    return M68AsExt(d);
  }
  if (form == 'i' || (d->kind != M68K_A && s->kind == M68K_IMM && M68AsIs(d, M68C_DALT))) {
    M68AsW(imm | zf | M68AsEa(d));
    return M68AsExt2(s, d);
  }
  if (d->kind == M68K_A) {
    if (m68as_sz == 'l')
      w |= 0x100;
    M68AsW(w | 0xC0 | (d->rn << 9) | M68AsEa(s));
    return M68AsExt(s);
  }
  if (d->kind == M68K_D) {
    M68AsW(w | (d->rn << 9) | zf | M68AsEa(s));
    return M68AsExt(s);
  }
  if (s->kind == M68K_D && M68AsIs(d, M68C_MALT)) {
    M68AsW(w | 0x100 | (s->rn << 9) | zf | M68AsEa(d));
    return M68AsExt(d);
  }
  return M68AsFail("one operand of %s must be a register or #immediate", mn);
}

I64 M68AsLogic(U8 *mn, U8 *b, U8 **op, CM68AsOp *s, CM68AsOp *d)
{
  //and or eor, andi ori eori
  I64 k = 0, w = 0x8000, zf = M68AsZf;
  Bool imm = b[StrLen(b) - 1] == 'i', sr;
  if (b[0] == 'a') {
    k = 0x0200;
    w = 0xC000;
  } else if (b[0] == 'e') {
    k = 0x0A00;
    w = 0xB000;
  }
  sr = AsmTextEq(op[1], "%sr");
  if (s->kind == M68K_IMM && (sr || AsmTextEq(op[1], "%ccr"))) {
    if (sr) {
      if (M68AsNoSize(mn, "w"))
        return -1;
    } else if (M68AsNoSize(mn, "b"))
      return -1;
    M68AsW(k | 0x3C | zf);
    return M68AsExt(s);
  }
  if (s->kind > M68K_IMM || d->kind > M68K_IMM)
    return 0;
  if (M68AsNoSize(mn, "bwl"))
    return -1;
  if (s->kind == M68K_IMM && M68AsIs(d, M68C_DALT)) {
    M68AsW(k | zf | M68AsEa(d));
    return M68AsExt2(s, d);
  }
  if (imm)
    return M68AsFail("%s takes #immediate and a data register or memory", mn);
  if (b[0] == 'e') {
    //eor exists only as eor Dn,<ea>
    if (s->kind != M68K_D || !M68AsIs(d, M68C_DALT))
      return M68AsFail("%s takes a data register or #immediate first", mn);
  } else if (d->kind == M68K_D && M68AsIs(s, M68C_DATA)) {
    M68AsW(w | (d->rn << 9) | zf | M68AsEa(s));
    return M68AsExt(s);
  } else if (s->kind != M68K_D || !M68AsIs(d, M68C_MALT))
    return M68AsFail("%s works on data registers, memory and #immediate, one of them not memory", mn);
  M68AsW(w | 0x100 | (s->rn << 9) | zf | M68AsEa(d));
  return M68AsExt(d);
}

I64 M68AsCmp(U8 *mn, U8 *b, CM68AsOp *s, CM68AsOp *d)
{
  //cmp cmpa cmpi cmpm
  I64 form = b[3], zf = M68AsZf, w = 0xB0C0;
  if (s->kind > M68K_IMM || d->kind > M68K_IMM)
    return 0;
  if (M68AsNoSize(mn, "bwl") || M68AsByteA(s) || M68AsByteA(d))
    return -1;
  if ((!form || form == 'a') && d->kind == M68K_A) {
    if (m68as_sz == 'l')
      w = 0xB1C0;
    M68AsW(w | (d->rn << 9) | M68AsEa(s));
    return M68AsExt(s);
  }
  if ((!form || form == 'i') && s->kind == M68K_IMM && M68AsIs(d, M68C_DATA) && d->kind != M68K_IMM) {
    M68AsW(0x0C00 | zf | M68AsEa(d));
    return M68AsExt2(s, d);
  }
  if ((!form || form == 'm') && s->kind == M68K_POST && d->kind == M68K_POST) {
    M68AsW(0xB108 | (d->rn << 9) | zf | s->rn);
    return 1;
  }
  if (!form && d->kind == M68K_D) {
    M68AsW(0xB000 | (d->rn << 9) | zf | M68AsEa(s));
    return M68AsExt(s);
  }
  return M68AsFail("%s compares its SECOND operand, a register (or memory with #immediate)", mn);
}

I64 M68AsMulDiv(U8 *mn, U8 *b, U8 **op, CM68AsOp *s)
{
  //mulu muls divu divs, divul divsl
  I64 two, hi = 0, lo = 0, x;
  Bool div = b[0] == 'd', sgn = b[3] == 's';
  if (!M68AsIs(s, M68C_DATA))
    return 0;
  if (b[4]) {
    if (M68AsNoSize(mn, "l"))
      return -1;
  } else if (M68AsNoSize(mn, "wl"))
    return -1;
  two = M68AsDPair(op[1], &hi, &lo);
  if (!two || (two == 2 && m68as_sz == 'w'))
    return M68AsFail("%s takes a data register, or with .l two: Dh:Dl", mn);
  if (m68as_sz == 'w') {
    x = 0xC0C0;
    if (div)
      x = 0x80C0;
    if (sgn)
      x |= 0x100;
    M68AsW(x | (lo << 9) | M68AsEa(s));
    return M68AsExt(s);
  }
  x = 0x4C00;
  if (div)
    x = 0x4C40;
  M68AsW(x | M68AsEa(s));
  x = lo << 12;
  if (sgn)
    x |= 0x800;
  if (two == 2 && !b[4])
    x |= 0x400;
  if (div || two == 2)
    x |= hi;
  M68AsW(x);
  return M68AsExt(s);
}

I64 M68AsShiftType(U8 *b)
{
  //asl asr 0, lsl lsr 1, roxl roxr 2, rol ror 3; -1: not a shift
  if (!StrCmp(b, "asl") || !StrCmp(b, "asr"))
    return 0;
  if (!StrCmp(b, "lsl") || !StrCmp(b, "lsr"))
    return 1;
  if (!StrCmp(b, "roxl") || !StrCmp(b, "roxr"))
    return 2;
  if (!StrCmp(b, "rol") || !StrCmp(b, "ror"))
    return 3;
  return -1;
}

I64 M68AsShift(U8 *mn, U8 *b, I64 n, CM68AsOp *s, CM68AsOp *d)
{
  I64 type = M68AsShiftType(b), w = 0xE000, zf = M68AsZf;
  if (b[StrLen(b) - 1] == 'l')
    w |= 0x100;
  if (n == 1 && M68AsIs(s, M68C_MALT)) {
    //memory: one bit, a word
    if (M68AsNoSize(mn, "w"))
      return -1;
    M68AsW(w | 0xC0 | (type << 9) | M68AsEa(s));
    return M68AsExt(s);
  }
  if (n != 2 || d->kind != M68K_D || (s->kind != M68K_IMM && s->kind != M68K_D))
    return M68AsFail("%s takes #1..8 or a data register, then a data register (or one memory word)", mn);
  if (M68AsNoSize(mn, "bwl"))
    return -1;
  w |= zf | (type << 3) | d->rn;
  if (s->kind == M68K_IMM) {
    if (s->v < 1 || s->v > 8)
      return M68AsFail("an immediate shift is #1..8%s", "");
    M68AsW(w | ((s->v & 7) << 9));
  } else
    M68AsW(w | 0x20 | (s->rn << 9));
  return 1;
}

I64 M68AsBit(U8 *mn, U8 *b, CM68AsOp *s, CM68AsOp *d)
{
  //btst bchg bclr bset
  I64 k = 0, cls = M68C_DALT, want = 'b', top = 7;
  if (b[1] == 't')
    cls = M68C_DATA;
  else if (!StrCmp(b, "bchg"))
    k = 0x40;
  else if (!StrCmp(b, "bclr"))
    k = 0x80;
  else
    k = 0xC0;
  if ((s->kind != M68K_IMM && s->kind != M68K_D) || d->kind > M68K_IMM)
    return 0;
  if (!M68AsIs(d, cls) || (s->kind == M68K_IMM && d->kind == M68K_IMM))
    return M68AsFail("%s cannot take that operand", mn);
  if (d->kind == M68K_D) {
    want = 'l';
    top = 31;
  }
  if (m68as_sz && m68as_sz != want)
    return M68AsFail("%s is .l on a data register and .b on memory", b);
  if (s->kind == M68K_IMM) {
    if (s->v < 0 || s->v > top)
      return M68AsFail("the bit number is 0..31 in a data register, 0..7 in memory%s", "");
    M68AsW(0x0800 | k | M68AsEa(d));
    M68AsW(s->v);
  } else
    M68AsW(0x0100 | (s->rn << 9) | k | M68AsEa(d));
  m68as_sz = 'b';
  return M68AsExt(d);
}

I64 M68AsMovem(U8 *mn, U8 **op, CM68AsOp *s, CM68AsOp *d)
{
  I64 m, w = 0, k, zf = 0;
  if (M68AsNoSize(mn, "wl"))
    return -1;
  if (m68as_sz == 'l')
    zf = 0x40;
  m = M68AsRegList(op[0]);
  if (m && (M68AsIs(d, M68C_CALT) || d->kind == M68K_PRE)) {
    if (d->kind == M68K_PRE) {
      //-(An) reads the mask from the other end
      for (k = 0; k < 16; k++)
        if ((m >> k) & 1)
          w |= 0x8000 >> k;
      m = w;
    }
    M68AsW(0x4880 | zf | M68AsEa(d));
    M68AsW(m);
    return M68AsExt(d);
  }
  m = M68AsRegList(op[1]);
  if (m && (M68AsIs(s, M68C_CTL) || s->kind == M68K_POST)) {
    M68AsW(0x4C80 | zf | M68AsEa(s));
    M68AsW(m);
    return M68AsExt(s);
  }
  return M68AsFail("%s takes a register list and -(%%aN), or (%%aN)+ and a list, or other memory", mn);
}

I64 M68AsOneOp(U8 *mn, U8 *b, CM68AsOp *s)
{
  //one operand: neg negx not clr tst, jsr jmp pea, tas, s<cc>, swap ext unlk trap
  I64 k = -1, sz = m68as_sz, cls = M68C_DALT;
  if (!StrCmp(b, "neg"))
    k = 0x4400;
  else if (!StrCmp(b, "negx"))
    k = 0x4000;
  else if (!StrCmp(b, "not"))
    k = 0x4600;
  else if (!StrCmp(b, "clr"))
    k = 0x4200;
  else if (!StrCmp(b, "tst")) {
    k = 0x4A00;
    cls = M68C_ALL;
  }
  if (k >= 0) {
    if (s->kind > M68K_IMM)
      return 0;
    if (M68AsNoSize(mn, "bwl") || M68AsByteA(s))
      return -1;
    if (!M68AsIs(s, cls))
      return M68AsFail("%s cannot take that operand", mn);
    M68AsW(k | M68AsZf | M68AsEa(s));
    return M68AsExt(s);
  }
  if (!StrCmp(b, "jsr"))
    k = 0x4E80;
  else if (!StrCmp(b, "jmp"))
    k = 0x4EC0;
  else if (!StrCmp(b, "pea"))
    k = 0x4840;
  if (k >= 0 && M68AsIs(s, M68C_CTL) && (!sz || (sz == 'l' && k == 0x4840))) {
    M68AsW(k | M68AsEa(s));
    return M68AsExt(s);
  }
  if (!StrCmp(b, "swap") && s->kind == M68K_D && (!sz || sz == 'w')) {
    M68AsW(0x4840 | s->rn);
    return 1;
  }
  if (!StrCmp(b, "ext") && s->kind == M68K_D && (sz == 'w' || sz == 'l')) {
    if (sz == 'w')
      M68AsW(0x4880 | s->rn);
    else
      M68AsW(0x48C0 | s->rn);
    return 1;
  }
  if (!StrCmp(b, "unlk") && s->kind == M68K_A && !sz) {
    M68AsW(0x4E58 | s->rn);
    return 1;
  }
  if (!StrCmp(b, "trap") && s->kind == M68K_IMM && !sz) {
    if (s->v < 0 || s->v > 15)
      return M68AsFail("%s takes #0..15", mn);
    M68AsW(0x4E40 | s->v);
    return 1;
  }
  if (sz && sz != 'b')
    return 0;
  if (!StrCmp(b, "tas") && M68AsIs(s, M68C_DALT)) {
    M68AsW(0x4AC0 | M68AsEa(s));
    return M68AsExt(s);
  }
  //GNU spells shs and slo scc and scs
  if (b[0] == 's' && M68AsIs(s, M68C_DALT) && StrCmp(b, "shs") && StrCmp(b, "slo")) {
    k = M68AsCond(b + 1);
    if (k >= 0) {
      M68AsW(0x50C0 | (k << 8) | M68AsEa(s));
      return M68AsExt(s);
    }
  }
  return 0;
}

I64 M68AsDbcc(U8 *mn, U8 *b, U8 **op, CM68AsOp *s)
{
  I64 k, t = 0;
  if (!StrCmp(b, "dbra"))
    k = 1;
  else
    k = M68AsCond(b + 2);
  if (k < 0 || !StrCmp(b, "dblo"))
    return 0;
  if (s->kind != M68K_D || (m68as_sz && m68as_sz != 'w'))
    return M68AsFail("%s takes a data register and a target", mn);
  if (!AsmTextTarget(m68as_a, op[1], &t))
    return -1;
  t -= AsmTextPc(m68as_a) + 2;
  if (t < -32768 || t > 32767)
    return M68AsFail("the target does not reach%s", "");
  M68AsW(0x50C8 | (k << 8) | s->rn);
  M68AsW(t & 0xFFFF);
  return 1;
}

I64 M68AsTwoRegs(U8 *mn, U8 *b, CM68AsOp *s, CM68AsOp *d)
{
  //lea exg link
  I64 sz = m68as_sz;
  if (!StrCmp(b, "lea") && d->kind == M68K_A && M68AsIs(s, M68C_CTL) && (!sz || sz == 'l')) {
    M68AsW(0x41C0 | (d->rn << 9) | M68AsEa(s));
    return M68AsExt(s);
  }
  if (!StrCmp(b, "exg") && !sz && s->kind <= M68K_A && d->kind <= M68K_A) {
    if (s->kind == M68K_D && d->kind == M68K_D)
      M68AsW(0xC140 | (s->rn << 9) | d->rn);
    else if (s->kind == d->kind)
      M68AsW(0xC148 | (s->rn << 9) | d->rn);
    else if (s->kind == M68K_D)
      //the data register's field is first
      M68AsW(0xC188 | (s->rn << 9) | d->rn);
    else
      M68AsW(0xC188 | (d->rn << 9) | s->rn);
    return 1;
  }
  if (!StrCmp(b, "link") && s->kind == M68K_A && d->kind == M68K_IMM && sz != 'b') {
    if (!sz) {
      m68as_sz = 'w';
      if (d->v < -32768 || d->v > 32767)
        m68as_sz = 'l';
    }
    if (m68as_sz == 'w') {
      if (d->v < -32768 || d->v > 32767)
        return M68AsFail("%s takes -32768..32767", mn);
      M68AsW(0x4E50 | s->rn);
    } else
      M68AsW(0x4808 | s->rn);
    return M68AsExt(d);
  }
  return 0;
}

I64 M68AsEaForms(U8 *mn, U8 *b, I64 n, U8 **op, CM68AsOp *s, CM68AsOp *d)
{
  //The families with a general effective address, every size and mode the 68040 has for them.
  if (n == 1) {
    if (M68AsShiftType(b) >= 0)
      return M68AsShift(mn, b, n, s, d);
    return M68AsOneOp(mn, b, s);
  }
  if (!n) {
    if (M68AsShiftType(b) >= 0)
      return M68AsShift(mn, b, n, s, d);
    if (!StrCmp(b, "trapv") && !m68as_sz) {
      M68AsW(0x4E76);
      return 1;
    }
    return 0;
  }
  if (n != 2)
    return 0;
  if (!StrCmp(b, "move") || !StrCmp(b, "movea"))
    return M68AsMove(mn, b, op, s, d);
  if ((!StrNCmp(b, "add", 3) || !StrNCmp(b, "sub", 3)) && (!b[3] || (!b[4] && AsmTextChr("aiqx", b[3]))))
    return M68AsAddSub(mn, b, s, d);
  if (!StrNCmp(b, "cmp", 3) && (!b[3] || (!b[4] && AsmTextChr("aim", b[3]))))
    return M68AsCmp(mn, b, s, d);
  if (!StrCmp(b, "and") || !StrCmp(b, "or") || !StrCmp(b, "eor") || !StrCmp(b, "andi") || !StrCmp(b, "ori") || !StrCmp(b, "eori"))
    return M68AsLogic(mn, b, op, s, d);
  if (!StrCmp(b, "mulu") || !StrCmp(b, "muls") || !StrCmp(b, "divu") || !StrCmp(b, "divs") || !StrCmp(b, "divul") || !StrCmp(b, "divsl"))
    return M68AsMulDiv(mn, b, op, s);
  if (M68AsShiftType(b) >= 0)
    return M68AsShift(mn, b, n, s, d);
  if (!StrCmp(b, "btst") || !StrCmp(b, "bchg") || !StrCmp(b, "bclr") || !StrCmp(b, "bset"))
    return M68AsBit(mn, b, s, d);
  if (!StrCmp(b, "movem"))
    return M68AsMovem(mn, op, s, d);
  if (b[0] == 'd' && b[1] == 'b')
    return M68AsDbcc(mn, b, op, s);
  return M68AsTwoRegs(mn, b, s, d);
}

I64 M68AsFpOp(U8 *base)
{
  //The register-to-register FP opmodes the host has, or -1.
  if (!StrCmp(base, "fadd"))
    return 0x22;
  if (!StrCmp(base, "fsub"))
    return 0x28;
  if (!StrCmp(base, "fmul"))
    return 0x23;
  if (!StrCmp(base, "fdiv"))
    return 0x20;
  if (!StrCmp(base, "fmod"))
    return 0x21;
  if (!StrCmp(base, "fabs"))
    return 0x18;
  if (!StrCmp(base, "fintrz"))
    return 0x03;
  if (!StrCmp(base, "fcmp"))
    return 0x38;
  if (!StrCmp(base, "fsqrt"))
    return 0x04;
  if (!StrCmp(base, "fmove"))
    return 0x00;
  return -1;
}

I64 M68AsFsCond(U8 *c)
{
  //fs<cc> Dn: the predicates the host has, or -1.
  if (!StrCmp(c, "olt"))
    return 0x04;
  if (!StrCmp(c, "ne"))
    return 0x0E;
  if (!StrCmp(c, "eq"))
    return 0x01;
  if (!StrCmp(c, "ogt"))
    return 0x02;
  if (!StrCmp(c, "oge"))
    return 0x03;
  if (!StrCmp(c, "ole"))
    return 0x05;
  return -1;
}

Bool M68AsPairRegs(U8 *s, I64 *k1, I64 *r1, I64 *k2, I64 *r2, Bool ind)
{
  //"X:Y" with both halves registers (ind: both (An)).
  U8 x[48];
  U8 *c;
  CM68AsOp p1, p2;
  if (StrLen(s) >= 48)
    return FALSE;
  StrCpy(x, s);
  c = AsmTextChr(x, ':');
  if (!c)
    return FALSE;
  *c = 0;
  if (ind) {
    if (!M68AsOp(x, &p1) || !M68AsOp(c + 1, &p2) || p1.kind != M68K_AIND || p2.kind != M68K_AIND)
      return FALSE;
    *r1 = p1.rn;
    *r2 = p2.rn;
    *k1 = M68K_AIND;
    *k2 = M68K_AIND;
    return TRUE;
  }
  return M68AsRegName(x, k1, r1) && M68AsRegName(c + 1, k2, r2);
}

I64 BSAAsmStmt(CAsmText *a, U8 *stmt, U8 *out)
{
  U8 *mn;
  U8 *op[4];
  U8 base[16];
  U8 x[96];
  U8 *dot;
  CM68AsOp o0, o1, o2;
  I64 n = AsmTextSplit(stmt, &mn, op, 4), r, t = 0, rc = 0, cond, sz = 0, i, l, k, dc1, dc2, du1, du2, an1, an2, k1, k2, k3, k4;
  Bool d0, d1;
  if (n < 0) {
    StrPrint(a->err, "too many operands");
    return -1;
  }
  m68as_p = out;
  m68as_out = out;
  m68as_a = a;
  r = AsmTextPc(a);
  o0.kind = M68K_OTHER;
  o1.kind = M68K_OTHER;
  if (n >= 1 && !M68AsOp(op[0], &o0)) {
    StrPrint(a->err, "bad operand '%s'", op[0]);
    return -1;
  }
  if (n >= 2 && !M68AsOp(op[1], &o1)) {
    StrPrint(a->err, "bad operand '%s'", op[1]);
    return -1;
  }
  //mnemonic and size suffix
  if (StrLen(mn) >= 16) {
    StrPrint(a->err, "no m68k encoder for this form (%s with %d operand(s))", mn, n);
    return -1;
  }
  for (i = 0; mn[i]; i++)
    base[i] = AsmTextLower(mn[i]);
  base[i] = 0;
  dot = AsmTextChr(base, '.');
  if (dot) {
    sz = dot[1];
    if (!sz || dot[2]) {
      StrPrint(a->err, "bad size suffix in '%s'", mn);
      return -1;
    }
    *dot = 0;
  }
  d0 = o0.kind == M68K_D;
  d1 = o1.kind == M68K_D;
  m68as_sz = sz;
  k = M68AsEaForms(mn, base, n, op, &o0, &o1);
  if (k < 0)
    return -1;
  if (k)
    return m68as_p - out;
  if (!StrCmp(base, "rts") && !n && !sz)
    M68AsW(0x4E75);
  else if (!StrCmp(base, "nop") && !n && !sz)
    M68AsW(0x4E71);
  else if (!StrCmp(base, "illegal") && !n && !sz)
    M68AsW(0x4AFC);
  else if (!StrCmp(base, "stop") && n == 1 && o0.kind == M68K_IMM && !sz) {
    M68AsW(0x4E72);
    M68AsW(o0.v & 0xFFFF);
  } else if (!StrCmp(base, "pflush") && n == 1 && o0.kind == M68K_AIND && !sz)
    M68AsW(0xF508 | o0.rn);
  else if (!StrCmp(base, "cpusha") && n == 1 && !sz && o0.kind == M68K_OTHER && M68AsCaches(op[0]) >= 0)
    M68AsW(0xF438 | M68AsCaches(op[0]) << 6);
  else if (n == 1 && base[0] == 'b' && (sz == 's' || sz == 'w' || sz == 'l') && (!StrCmp(base, "bra") || !StrCmp(base, "bsr") || M68AsCond(base + 1) >= 0)) {
    if (!StrCmp(base, "bra"))
      cond = 0;
    else if (!StrCmp(base, "bsr"))
      cond = 1;
    else {
      cond = M68AsCond(base + 1);
      if (cond < 2) {
        StrPrint(a->err, "bt/bf are not branches (bra, bsr)");
        return -1;
      }
    }
    if (!AsmTextTarget(a, op[0], &t))
      return -1;
    rc = M68AsBranch(sz, cond, t, r);
  } else if (n == 1 && !sz && base[0] == 'b') {
    StrPrint(a->err, "a branch must name its size: %s.s, %s.w or %s.l", mn, mn, mn);
    return -1;
  } else if (n == 1 && d0 && !sz && base[0] == 'f' && base[1] == 's' && (cond = M68AsFsCond(base + 2)) >= 0) {
    M68AsW(0xF240 | o0.rn);
    M68AsW(cond & 0x3F);
  } else if (!StrCmp(base, "extb") && n == 1 && d0 && sz == 'l')
    M68AsW(0x49C0 | o0.rn);
  else if (!StrCmp(base, "moveq") && n == 2 && !sz && o0.kind == M68K_IMM && d1) {
    if (o0.v < -128 || o0.v > 127) {
      StrPrint(a->err, "moveq takes -128..127");
      return -1;
    }
    M68AsW(0x7000 | (o1.rn << 9) | (o0.v & 0xFF));
  } else if (!StrCmp(base, "movec") && n == 2 && !sz && o0.kind == M68K_OTHER && M68AsCtrlReg(op[0]) >= 0 && d1) {
    M68AsW(0x4E7A);
    M68AsW ((o1.rn << 12) | M68AsCtrlReg(op[0]));
  } else if (!StrCmp(base, "movec") && n == 2 && !sz && d0 && o1.kind == M68K_OTHER && M68AsCtrlReg(op[1]) >= 0) {
    M68AsW(0x4E7B);
    M68AsW ((o0.rn << 12) | M68AsCtrlReg(op[1]));
  } else if (!StrCmp(base, "cas") && n == 3 && sz == 'b' && d0 && d1) {
    if (!M68AsOp(op[2], &o2) || o2.kind != M68K_AIND) {
      StrPrint(a->err, "cas.b Dc,Du,(An)");
      return -1;
    }
    M68AsW(0x0AD0 | o2.rn);
    M68AsW ((o1.rn << 6) | o0.rn);
  } else if (!StrCmp(base, "cas2") && n == 3 && sz == 'l') {
    if (!M68AsPairRegs(op[0], &k1, &dc1, &k2, &dc2, FALSE) || !M68AsPairRegs(op[1], &k3, &du1, &k4, &du2, FALSE) || k1 || k2 || k3 || k4 || !M68AsPairRegs(op[2], &k1, &an1, &k2, &an2, TRUE)) {
      StrPrint(a->err, "cas2.l takes data registers and (An):(An)");
      return -1;
    }
    M68AsW(0x0EFC);
    M68AsW(0x8000 | (an1 << 12) | (du1 << 6) | dc1);
    M68AsW(0x8000 | (an2 << 12) | (du2 << 6) | dc2);
  } else if (!StrCmp(base, "lea") && n == 2 && o1.kind == M68K_A) {
    //(target.l,%pc): the full-format PC form, always 32-bit
    l = StrLen(op[0]);
    if (l >= 96 || l <= 8 || op[0][0] != '(' || !AsmTextEq(op[0] + l - 7, ".l,%pc)")) {
      StrPrint(a->err, "lea takes a memory address, not a register, #immediate, (%%aN)+ or -(%%aN)");
      return -1;
    }
    StrCpy(x, op[0]);
    x[l - 7] = 0;
    if (!AsmTextTarget(a, x + 1, &t))
      return -1;
    M68AsW(0x41C0 | (o1.rn << 9) | 0x3B);
    M68AsW(0x0170);
    M68AsL ((t - (r + 2)) & 0xFFFFFFFF);
  } else if (!StrCmp(base, "fmove") && n == 2 && sz == 'l' && d0 && o1.kind == M68K_FP)
    //floating point from here on
    M68AsFpFromEa(M68K_FMT_L, 0x00, o1.rn, o0.rn);
  else if (!StrCmp(base, "fmove") && n == 2 && sz == 'l' && o0.kind == M68K_FP && d1)
    M68AsFpToEa(M68K_FMT_L, o0.rn, o1.rn);
  else if (!StrCmp(base, "fmove") && n == 2 && sz == 'l' && o0.kind == M68K_IMM && AsmTextEq(op[1], "%fpcr")) {
    M68AsW(0xF23C);
    M68AsW(0x8000 | (4 << 10));
    M68AsL(o0.v & 0xFFFFFFFF);
  } else if (!StrCmp(base, "fmove") && n == 2 && sz == 'l' && AsmTextEq(op[0], "%fpcr") && d1) {
    M68AsW(0xF200 | o1.rn);
    M68AsW(0x8000 | (1 << 13) | (4 << 10));
  } else if (!StrCmp(base, "fmove") && n == 2 && sz == 'd' && o0.kind == M68K_DISP && o1.kind == M68K_FP) {
    M68AsFpFromEa(M68K_FMT_D, 0x00, o1.rn, 0x28 | o0.rn);
    rc = M68AsD16(o0.v);
  } else if (!StrCmp(base, "fmove") && n == 2 && sz == 'd' && o0.kind == M68K_FP && o1.kind == M68K_DISP) {
    M68AsFpToEa(M68K_FMT_D, o0.rn, 0x28 | o1.rn);
    rc = M68AsD16(o1.v);
  } else if (!StrCmp(base, "fmove") && n == 2 && sz == 'd' && o0.kind == M68K_FP && M68AsEaNoExt(&o1) >= 0 && o1.kind >= M68K_AIND)
    M68AsFpToEa(M68K_FMT_D, o0.rn, M68AsEaNoExt(&o1));
  else if (!StrCmp(base, "fmove") && n == 2 && sz == 'd' && o1.kind == M68K_FP && M68AsEaNoExt(&o0) >= 0 && o0.kind >= M68K_AIND)
    M68AsFpFromEa(M68K_FMT_D, 0x00, o1.rn, M68AsEaNoExt(&o0));
  else if (!StrCmp(base, "fscale") && n == 2 && sz == 'l' && o0.kind == M68K_IMM && o1.kind == M68K_FP) {
    M68AsFpFromEa(M68K_FMT_L, 0x26, o1.rn, 0x3C);
    M68AsL(o0.v & 0xFFFFFFFF);
  } else if (n == 2 && sz == 'x' && o0.kind == M68K_FP && o1.kind == M68K_FP) {
    k = M68AsFpOp(base);
    if (k < 0) {
      StrPrint(a->err, "no m68k FP encoder for %s", mn);
      return -1;
    }
    M68AsW(0xF200);
    M68AsW ((o0.rn << 10) | (o1.rn << 7) | k);
  } else {
    StrPrint(a->err, "no m68k encoder for this form (%s with %d operand(s))", mn, n);
    return -1;
  }
  if (rc) {
    StrPrint(a->err, "the operand is out of range for %s", mn);
    return -1;
  }
  return m68as_p - out;
}
