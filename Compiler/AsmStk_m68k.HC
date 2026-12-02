// AsmStk_m68k.HC -- BSAAsmStmt for m68k: ONE statement of an `asm { Name:: ISA m68k; ... }`
// block (Compiler/AsmText.HC) to its big-endian words. A port of the host's M68AsmStmt
// (host/backend/m68k/be_m68k.c), form for form and word for word, so both compilers read one
// 68040 text the same way; the kernel smoke assembles every enc row of tests/isa/m68k.tsv
// (which GNU as holds) with THIS code on the arm and compares the bytes.
//
// GNU (MIT) syntax: source first. Registers with or without `%`. A branch must name its size
// (.s, .w or .l), as on the host: an unsized one would be relaxed by GNU, and a body whose bytes
// depend on a relaxation choice is the m68k reach bug waiting to recur. A form the host does not
// have is not added here first: the host's encoder catalog is what GNU as checks.
#define M68K_D		0
#define M68K_A		1
#define M68K_AIND	2
#define M68K_POST	3
#define M68K_PRE	4
#define M68K_DISP	5
#define M68K_IMM	6
#define M68K_FP		7
#define M68K_OTHER	8
// the move opcode's size field: NOT in size order (byte 0x1000, long 0x2000, word 0x3000)
#define M68K_SZB	0x1000
#define M68K_SZL	0x2000
#define M68K_SZW	0x3000
#define M68K_FMT_L	0
#define M68K_FMT_D	5
class CM68AsOp
{
  I64 kind, rn, v;
};

U8 *m68as_p = NULL;
U0 M68AsW(I64 w)
{
  m68as_p[0] = (w >> 8) & 0xFF;
  m68as_p[1] = w & 0xFF;
  m68as_p += 2;
}

U0 M68AsL(I64 v)
{
  M68AsW((v >> 16) & 0xFFFF);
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

Bool M68AsOp(U8 *s0, CM68AsOp *o)
{
  U8 s[96];
  U8 *c;
  U8 *par;
  I64 l = StrLen(s0);
  if (l >= 96)
    return FALSE;
  StrCpy(s, s0);
  o->kind = 0;
  o->rn = 0;
  o->v = 0;
  if (M68AsRegName(s, &o->kind, &o->rn))
    return TRUE;
  if (s[0] == '#') {
    o->kind = M68K_IMM;
    return AsmTextNum(s + 1, &o->v);
  }
  if (l > 3 && s[0] == '-' && s[1] == '(' && s[l - 1] == ')') {
    s[l - 1] = 0;
    o->kind = M68K_PRE;
    return M68AsAReg(s + 2, &o->rn);
  }
  if (l > 3 && s[0] == '(' && s[l - 1] == '+' && s[l - 2] == ')') {
    s[l - 2] = 0;
    o->kind = M68K_POST;
    return M68AsAReg(s + 1, &o->rn);
  }
  if (l > 2 && s[0] == '(' && s[l - 1] == ')') {
    s[l - 1] = 0;
    c = AsmTextChr(s, ',');
    if (!c) {
      o->kind = M68K_AIND;
      return M68AsAReg(s + 1, &o->rn);
    }
    *c = 0;
    o->kind = M68K_DISP;
    if (AsmTextNum(s + 1, &o->v) && M68AsAReg(c + 1, &o->rn))
      return TRUE;
    //(target.l,%pc) and the like: the instruction decides
    o->kind = M68K_OTHER;
    return TRUE;
  }
  par = AsmTextChr(s, '(');
  if (par && l > 1 && s[l - 1] == ')') {
    *par = 0;
    s[l - 1] = 0;
    o->kind = M68K_DISP;
    return AsmTextNum(s, &o->v) && M68AsAReg(par + 1, &o->rn);
  }
  o->kind = M68K_OTHER;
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

U0 M68AsMoveSz(I64 sz, I64 dmode, I64 dreg, I64 src_ea)
{
  M68AsW(sz | ((dreg & 7) << 9) | (dmode << 6) | src_ea);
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
  M68AsW((1 << 14) | (fmt << 10) | (dst << 7) | opmode);
}

U0 M68AsFpToEa(I64 fmt, I64 src, I64 ea)
{
  M68AsW(0xF200 | ea);
  M68AsW((3 << 13) | (fmt << 10) | (src << 7));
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

Bool M68AsShift(U8 *base, I64 *type, I64 *dir)
{
  //asl/asr/lsl/lsr/roxl/roxr/rol/ror: the type field and the direction (1 = left).
  I64 l = StrLen(base);
  if (!StrCmp(base, "asl") || !StrCmp(base, "asr"))
    *type = 0;
  else if (!StrCmp(base, "lsl") || !StrCmp(base, "lsr"))
    *type = 1;
  else if (!StrCmp(base, "roxl") || !StrCmp(base, "roxr"))
    *type = 2;
  else if (!StrCmp(base, "rol") || !StrCmp(base, "ror"))
    *type = 3;
  else
    return FALSE;
  *dir = base[l - 1] == 'l';
  return TRUE;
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
  U8 *colon;
  CM68AsOp o0, o1, o2;
  I64 n = AsmTextSplit(stmt, &mn, op, 4), r, t = 0, rc = 0, cond, sz = 0, szf, i, l, k, dh, dl, type, dir, src, dst, dc1, dc2, du1, du2, an1, an2, k1, k2, k3, k4;
  Bool d0, d1;
  if (n < 0) {
    StrPrint(a->err, "too many operands");
    return -1;
  }
  m68as_p = out;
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
    if (dot[2]) {
      StrPrint(a->err, "bad size suffix in '%s'", mn);
      return -1;
    }
    *dot = 0;
  }
  szf = M68K_SZL;
  if (sz == 'b')
    szf = M68K_SZB;
  else if (sz == 'w')
    szf = M68K_SZW;
  d0 = o0.kind == M68K_D;
  d1 = o1.kind == M68K_D;
  if (!StrCmp(base, "rts") && !n && !sz)
    M68AsW(0x4E75);
  else if (!StrCmp(base, "nop") && !n && !sz)
    M68AsW(0x4E71);
  else if (!StrCmp(base, "illegal") && !n && !sz)
    M68AsW(0x4AFC);
  else if (!StrCmp(base, "stop") && n == 1 && o0.kind == M68K_IMM && !sz) {
    M68AsW(0x4E72);
    M68AsW(o0.v & 0xFFFF);
  } else if ((!StrCmp(base, "jsr") || !StrCmp(base, "jmp")) && n == 1 && o0.kind == M68K_AIND && !sz) {
    if (base[1] == 's')
      M68AsW(0x4E90 | o0.rn);
    else
      M68AsW(0x4ED0 | o0.rn);
  } else if (!StrCmp(base, "pflush") && n == 1 && o0.kind == M68K_AIND && !sz)
    M68AsW(0xF508 | o0.rn);
  else if (!StrCmp(base, "cpusha") && n == 1 && !sz && o0.kind == M68K_OTHER && M68AsCaches(op[0]) >= 0)
    M68AsW(0xF438 | M68AsCaches(op[0]) << 6);
  else if (!StrCmp(base, "tas") && n == 1 && o0.kind == M68K_AIND && !sz)
    M68AsW(0x4AD0 | o0.rn);
  else if (!StrCmp(base, "clr") && n == 1 && sz == 'b' && o0.kind == M68K_AIND)
    M68AsW(0x4210 | o0.rn);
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
  } else if (n == 1 && d0 && base[0] == 's' && !sz && (cond = M68AsCond(base + 1)) >= 0)
    M68AsW(0x50C0 | (cond << 8) | o0.rn);
  else if (n == 1 && d0 && !sz && base[0] == 'f' && base[1] == 's' && (cond = M68AsFsCond(base + 2)) >= 0) {
    M68AsW(0xF240 | o0.rn);
    M68AsW(cond & 0x3F);
  } else if (n == 1 && sz == 'l' && d0 && (!StrCmp(base, "neg") || !StrCmp(base, "negx") || !StrCmp(base, "not") || !StrCmp(base, "tst"))) {
    if (!StrCmp(base, "neg"))
      M68AsW(0x4480 | o0.rn);
    else if (!StrCmp(base, "negx"))
      M68AsW(0x4080 | o0.rn);
    else if (!StrCmp(base, "not"))
      M68AsW(0x4680 | o0.rn);
    else
      M68AsW(0x4A80 | o0.rn);
  } else if (!StrCmp(base, "ext") && n == 1 && d0 && (sz == 'w' || sz == 'l')) {
    if (sz == 'w')
      M68AsW(0x4880 | o0.rn);
    else
      M68AsW(0x48C0 | o0.rn);
  } else if (!StrCmp(base, "extb") && n == 1 && d0 && sz == 'l')
    M68AsW(0x49C0 | o0.rn);
  else if (!StrCmp(base, "moveq") && n == 2 && !sz && o0.kind == M68K_IMM && d1) {
    if (o0.v < -128 || o0.v > 127) {
      StrPrint(a->err, "moveq takes -128..127");
      return -1;
    }
    M68AsW(0x7000 | (o1.rn << 9) | (o0.v & 0xFF));
  } else if ((!StrCmp(base, "add") || !StrCmp(base, "sub")) && n == 2 && sz == 'l' && d0 && d1) {
    if (base[0] == 's')
      M68AsW(0x9080 | (o1.rn << 9) | o0.rn);
    else
      M68AsW(0xD080 | (o1.rn << 9) | o0.rn);
  } else if ((!StrCmp(base, "addx") || !StrCmp(base, "subx")) && n == 2 && sz == 'l' && d0 && d1) {
    if (base[0] == 's')
      M68AsW(0x9180 | (o1.rn << 9) | o0.rn);
    else
      M68AsW(0xD180 | (o1.rn << 9) | o0.rn);
  } else if ((!StrCmp(base, "and") || !StrCmp(base, "or") || !StrCmp(base, "eor")) && n == 2 && sz == 'l' && d0 && d1) {
    //eor exists only as EOR.L Dn,<ea>: its register field is the SOURCE
    if (base[0] == 'e')
      M68AsW(0xB180 | (o0.rn << 9) | o1.rn);
    else if (base[0] == 'a')
      M68AsW(0xC080 | (o1.rn << 9) | o0.rn);
    else
      M68AsW(0x8080 | (o1.rn << 9) | o0.rn);
  } else if ((!StrCmp(base, "addq") || !StrCmp(base, "subq")) && n == 2 && sz == 'l' && o0.kind == M68K_IMM && d1) {
    if (o0.v < 1 || o0.v > 8) {
      StrPrint(a->err, "%s takes #1..8", mn);
      return -1;
    }
    M68AsW(0x5000 | ((o0.v & 7) << 9) | ((base[0] == 's') << 8) | (2 << 6) | o1.rn);
  } else if (!StrCmp(base, "andi") && n == 2 && sz == 'l' && o0.kind == M68K_IMM && d1) {
    M68AsW(0x0280 | o1.rn);
    M68AsL(o0.v & 0xFFFFFFFF);
  } else if (!StrCmp(base, "subi") && n == 2 && sz == 'l' && o0.kind == M68K_IMM && d1) {
    M68AsW(0x0480 | o1.rn);
    M68AsL(o0.v & 0xFFFFFFFF);
  } else if ((!StrCmp(base, "andi") || !StrCmp(base, "ori")) && n == 2 && sz == 'w' && o0.kind == M68K_IMM && o1.kind == M68K_OTHER && AsmTextEq(op[1], "%sr")) {
    if (base[0] == 'a')
      M68AsW(0x027C);
    else
      M68AsW(0x007C);
    M68AsW(o0.v & 0xFFFF);
  } else if (!StrCmp(base, "move") && n == 2 && sz == 'w' && o0.kind == M68K_OTHER && AsmTextEq(op[0], "%sr") && d1)
    M68AsW(0x40C0 | o1.rn);
  else if (!StrCmp(base, "move") && n == 2 && sz == 'w' && d0 && o1.kind == M68K_OTHER && AsmTextEq(op[1], "%sr"))
    M68AsW(0x46C0 | o0.rn);
  else if (!StrCmp(base, "move") && n == 2 && sz == 'w' && o0.kind == M68K_OTHER && AsmTextEq(op[0], "%ccr")) {
    //MOVE from CCR (68010+), to a no-extension ea that is not An: the host's M68MoveCcrToEa
    dst = M68AsEaNoExt(&o1);
    if (dst < 0 || dst >> 3 == 1) {
      StrPrint(a->err, "move.w %%ccr takes %%dN, (%%aN), (%%aN)+ or -(%%aN)");
      return -1;
    }
    M68AsW(0x42C0 | dst);
  } else if (!StrCmp(base, "move") && n == 2 && sz == 'w' && o1.kind == M68K_OTHER && AsmTextEq(op[1], "%ccr")) {
    //MOVE to CCR: the host's M68MoveEaToCcr
    src = M68AsEaNoExt(&o0);
    if (src < 0 || src >> 3 == 1) {
      StrPrint(a->err, "move.w to %%ccr takes %%dN, (%%aN), (%%aN)+ or -(%%aN)");
      return -1;
    }
    M68AsW(0x44C0 | src);
  }
  else if (!StrCmp(base, "movec") && n == 2 && !sz && o0.kind == M68K_OTHER && M68AsCtrlReg(op[0]) >= 0 && d1) {
    M68AsW(0x4E7A);
    M68AsW((o1.rn << 12) | M68AsCtrlReg(op[0]));
  } else if (!StrCmp(base, "movec") && n == 2 && !sz && d0 && o1.kind == M68K_OTHER && M68AsCtrlReg(op[1]) >= 0) {
    M68AsW(0x4E7B);
    M68AsW((o0.rn << 12) | M68AsCtrlReg(op[1]));
  } else if (!StrCmp(base, "bclr") && n == 2 && !sz && o0.kind == M68K_IMM && d1) {
    if (o0.v < 0 || o0.v > 31) {
      StrPrint(a->err, "bclr #0..31 on a data register");
      return -1;
    }
    M68AsW(0x0880 | o1.rn);
    M68AsW(o0.v & 31);
  } else if (!StrCmp(base, "mulu") && n == 2 && sz == 'l' && d0) {
    if (StrLen(op[1]) >= 48) {
      StrPrint(a->err, "bad Dl");
      return -1;
    }
    StrCpy(x, op[1]);
    dh = 0;
    colon = AsmTextChr(x, ':');
    if (colon) {
      *colon = 0;
      if (!M68AsRegName(x, &k, &dh) || k != M68K_D) {
        StrPrint(a->err, "bad Dh");
        return -1;
      }
      colon++;
    } else
      colon = x;
    if (!M68AsRegName(colon, &k, &dl) || k != M68K_D) {
      StrPrint(a->err, "bad Dl");
      return -1;
    }
    M68AsW(0x4C00 | o0.rn);
    if (colon != x)
      M68AsW((dl << 12) | (1 << 10) | dh);
    else
      M68AsW(dl << 12);
  } else if (!StrCmp(base, "cas") && n == 3 && sz == 'b' && d0 && d1) {
    if (!M68AsOp(op[2], &o2) || o2.kind != M68K_AIND) {
      StrPrint(a->err, "cas.b Dc,Du,(An)");
      return -1;
    }
    M68AsW(0x0AD0 | o2.rn);
    M68AsW((o1.rn << 6) | o0.rn);
  } else if (!StrCmp(base, "cas2") && n == 3 && sz == 'l') {
    if (!M68AsPairRegs(op[0], &k1, &dc1, &k2, &dc2, FALSE) || !M68AsPairRegs(op[1], &k3, &du1, &k4, &du2, FALSE) || k1 || k2 || k3 || k4 || !M68AsPairRegs(op[2], &k1, &an1, &k2, &an2, TRUE)) {
      StrPrint(a->err, "cas2.l takes data registers and (An):(An)");
      return -1;
    }
    M68AsW(0x0EFC);
    M68AsW(0x8000 | (an1 << 12) | (du1 << 6) | dc1);
    M68AsW(0x8000 | (an2 << 12) | (du2 << 6) | dc2);
  } else if (n == 2 && sz == 'l' && d1 && (o0.kind == M68K_IMM || d0) && M68AsShift(base, &type, &dir)) {
    if (o0.kind == M68K_IMM) {
      if (o0.v < 1 || o0.v > 8) {
        StrPrint(a->err, "an immediate shift is #1..8");
        return -1;
      }
      M68AsW(0xE000 | ((o0.v & 7) << 9) | (dir << 8) | (2 << 6) | (type << 3) | o1.rn);
    } else
      M68AsW(0xE000 | (o0.rn << 9) | (dir << 8) | (2 << 6) | (1 << 5) | (type << 3) | o1.rn);
  } else if (!StrCmp(base, "lea") && n == 2 && o1.kind == M68K_A) {
    if (o0.kind == M68K_DISP) {
      M68AsW(0x41C0 | (o1.rn << 9) | 0x28 | o0.rn);
      rc = M68AsD16(o0.v);
    } else {
      //(target.l,%pc): the full-format PC form, always 32-bit
      l = StrLen(op[0]);
      if (l >= 96 || l <= 8 || op[0][0] != '(' || !AsmTextEq(op[0] + l - 7, ".l,%pc)")) {
        StrPrint(a->err, "lea takes d16(%%aN) or (target.l,%%pc)");
        return -1;
      }
      StrCpy(x, op[0]);
      x[l - 7] = 0;
      if (!AsmTextTarget(a, x + 1, &t))
        return -1;
      M68AsW(0x41C0 | (o1.rn << 9) | 0x3B);
      M68AsW(0x0170);
      M68AsL((t - (r + 2)) & 0xFFFFFFFF);
    }
  } else if ((!StrCmp(base, "move") || !StrCmp(base, "movea")) && n == 2 && sz) {
    if (base[4] == 'a' && o1.kind != M68K_A) {
      StrPrint(a->err, "movea needs an address register destination");
      return -1;
    }
    if (o1.kind == M68K_A && sz == 'b') {
      StrPrint(a->err, "no byte move to an address register");
      return -1;
    }
    if (o0.kind == M68K_IMM && sz == 'l') {
      if (o1.kind == M68K_A) {
        M68AsW(0x2040 | (o1.rn << 9) | 0x3C);
        M68AsL(o0.v & 0xFFFFFFFF);
      } else if (d1) {
        M68AsMoveSz(M68K_SZL, 0, o1.rn, 0x3C);
        M68AsL(o0.v & 0xFFFFFFFF);
      } else {
        StrPrint(a->err, "move.l #imm takes a register destination");
        return -1;
      }
    } else if (o0.kind == M68K_DISP && d1) {
      if (!o0.v)
        M68AsMoveSz(szf, 0, o1.rn, 0x10 | o0.rn);
      else {
        M68AsMoveSz(szf, 0, o1.rn, 0x28 | o0.rn);
        rc = M68AsD16(o0.v);
      }
    } else if (o0.kind == M68K_DISP && o1.kind == M68K_A && sz == 'l') {
      if (!o0.v)
        M68AsW(0x2040 | (o1.rn << 9) | 0x10 | o0.rn);
      else {
        M68AsW(0x2040 | (o1.rn << 9) | 0x28 | o0.rn);
        rc = M68AsD16(o0.v);
      }
    } else if (o1.kind == M68K_DISP && d0) {
      if (!o1.v)
        M68AsMoveSz(szf, 2, o1.rn, o0.rn);
      else {
        M68AsMoveSz(szf, 5, o1.rn, o0.rn);
        rc = M68AsD16(o1.v);
      }
    } else if (o1.kind == M68K_DISP && o0.kind == M68K_A && sz == 'l') {
      if (!o1.v)
        M68AsMoveSz(M68K_SZL, 2, o1.rn, 0x08 | o0.rn);
      else {
        M68AsMoveSz(M68K_SZL, 5, o1.rn, 0x08 | o0.rn);
        rc = M68AsD16(o1.v);
      }
    } else {
      src = M68AsEaNoExt(&o0);
      dst = M68AsEaNoExt(&o1);
      if (src < 0 || dst < 0) {
        StrPrint(a->err, "no move encoder for these operands");
        return -1;
      }
      M68AsMoveSz(szf, dst >> 3, dst & 7, src);
    }
    if (!rc && ((o0.kind == M68K_DISP && !o0.v) || (o1.kind == M68K_DISP && !o1.v))) {
      StrPrint(a->err, "a zero displacement: write (%%aN), which is what this encodes");
      return -1;
    }
  }
  //floating point
  else if (!StrCmp(base, "fmove") && n == 2 && sz == 'l' && d0 && o1.kind == M68K_FP)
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
    M68AsW((o0.rn << 10) | (o1.rn << 7) | k);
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
