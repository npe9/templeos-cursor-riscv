// AsmStk_x86_64.HC -- BSAAsmStmt for x86-64: ONE statement of an `asm { Name:: ISA x86-64; ... }`
// block (Compiler/AsmText.HC) to its bytes. Intel syntax, as x86_64-elf-as reads it with
// .intel_syntax noprefix. A port of the host's X86AsmStmt (host/backend/x86/be_x86.c), form for
// form and byte for byte: GNU's choices (imm8 > the rax short form > imm32, rel8 > rel32 unless
// `{disp32}`), so the kernel smoke can compare every enc row of tests/isa/x86-64.tsv with what
// THIS code assembles on the arm.
//
// A form the host does not have is not added here first. Anything else is refused by name.
#define X86AS_AX	0
#define X86AS_CX	1
#define X86AS_DX	2
#define X86AS_SP	4
#define X86AS_BP	5
//X86AsOp.kind
#define X86AS_K_REG	0
#define X86AS_K_XMM	1
#define X86AS_K_MEM	2
#define X86AS_K_IMM	3
#define X86AS_K_OTHER	4
class CX86AsOp
{
  I64 kind, rg, bits, v, base;
};
U8 *x86as_p = NULL;
U0 X86AsB(I64 b)
{
  *x86as_p = b & 0xFF;
  x86as_p++;
}

U0 X86AsLe(I64 v, I64 n)
{
  I64 i;
  for (i = 0; i < n; i++)
    X86AsB(v >> (8 * i));
}

I64 X86AsRex(Bool w, I64 rg, I64 rm)
{
  I64 r = 0x40;
  if (w)
    r |= 8;
  if (rg & 8)
    r |= 4;
  if (rm & 8)
    r |= 1;
  return r;
}

Bool X86AsRexNeeded(Bool w, I64 rg, I64 rm)
{
  return w || (rg & 8) || (rm & 8);
}

U0 X86AsMemRM(I64 rg, I64 base, I64 disp)
{
  //ModRM (+SIB for rsp/r12, disp8 for rbp/r13 at 0) for [base+disp].
  I64 mod;
  if (!disp && (base & 7) != X86AS_BP)
    mod = 0;
  else if (disp >= -128 && disp <= 127)
    mod = 1;
  else
    mod = 2;
  X86AsB ((mod << 6) | ((rg & 7) << 3) | (base & 7));
  if ((base & 7) == X86AS_SP)
    X86AsB(0x24);
  if (mod == 1)
    X86AsB(disp);
  else if (mod == 2)
    X86AsLe(disp, 4);
}

U0 X86AsModRR(I64 rg, I64 rm)
{
  X86AsB(0xC0 | ((rg & 7) << 3) | (rm & 7));
}

U0 X86AsSse(I64 pfx, I64 op, Bool w, I64 rg, I64 rm)
{
  X86AsB(pfx);
  if (w || (rg & 8) || (rm & 8))
    X86AsB(X86AsRex(w, rg, rm));
  X86AsB(0x0F);
  X86AsB(op);
  X86AsModRR(rg, rm);
}
U8 *x86as_r64 = "rax\0rcx\0rdx\0rbx\0rsp\0rbp\0rsi\0rdi\0";
U8 *x86as_r32 = "eax\0ecx\0edx\0ebx\0esp\0ebp\0esi\0edi\0";
U8 *x86as_r16 = "ax\0\0cx\0\0dx\0\0bx\0\0sp\0\0bp\0\0si\0\0di\0\0";
U8 *x86as_r8 = "al\0\0cl\0\0dl\0\0bl\0\0spl\0bpl\0sil\0dil\0";
Bool X86AsReg(U8 *s, I64 *rg, I64 *bits)
{
  I64 i, n = 0, c;
  for (i = 0; i < 8; i++) {
    if (AsmTextEq(s, x86as_r64 + 4 * i)) {
      *rg = i;
      *bits = 64;
      return TRUE;
    }
    if (AsmTextEq(s, x86as_r32 + 4 * i)) {
      *rg = i;
      *bits = 32;
      return TRUE;
    }
    if (AsmTextEq(s, x86as_r16 + 4 * i)) {
      *rg = i;
      *bits = 16;
      return TRUE;
    }
    if (AsmTextEq(s, x86as_r8 + 4 * i)) {
      *rg = i;
      *bits = 8;
      return TRUE;
    }
  }
  if ((s[0] == 'r' || s[0] == 'R') && s[1] >= '0' && s[1] <= '9') {
    i = 1;
    while (s[i] >= '0' && s[i] <= '9' && i < 4) {
      n = n * 10 + s[i] - '0';
      i++;
    }
    if (n < 8 || n > 15)
      return FALSE;
    *rg = n;
    c = AsmTextLower(s[i]);
    if (!c) {
      *bits = 64;
      return TRUE;
    }
    if (s[i + 1])
      return FALSE;
    if (c == 'd') {
      *bits = 32;
      return TRUE;
    }
    if (c == 'w') {
      *bits = 16;
      return TRUE;
    }
    if (c == 'b') {
      *bits = 8;
      return TRUE;
    }
  }
  return FALSE;
}

Bool X86AsParseOp(U8 *s0, CX86AsOp *o)
{
  U8 s[96];
  U8 *q;
  U8 *t;
  U8 *op = NULL;
  U8 *e;
  I64 width = 0, len, disp = 0, bb, n;
  if (StrLen(s0) >= 96)
    return FALSE;
  StrCpy(s, s0);
  MemSet(o, 0, sizeof(CX86AsOp));
  q = s;
  if (AsmTextNEq(q, "byte ptr", 8)) {
    width = 8;
    q += 8;
  } else if (AsmTextNEq(q, "word ptr", 8)) {
    width = 16;
    q += 8;
  } else if (AsmTextNEq(q, "dword ptr", 9)) {
    width = 32;
    q += 9;
  } else if (AsmTextNEq(q, "qword ptr", 9)) {
    width = 64;
    q += 9;
  }
  while (*q == ' ')
    q++;
  if (*q == '[') {
    len = StrLen(q);
    if (q[len - 1] != ']')
      return FALSE;
    q[len - 1] = 0;
    q++;
    for (t = q; *t; t++)
      if (*t == '+' || *t == '-') {
        op = t;
        break;
      }
    if (op) {
      if (!AsmTextNum(op + 1, &disp))
        return FALSE;
      if (*op == '-')
        disp = -disp;
      *op = 0;
    }
    e = q + StrLen(q);
    while (e > q && e[-1] == ' ') {
      e--;
      *e = 0;
    }
    while (*q == ' ')
      q++;
    o->kind = X86AS_K_MEM;
    o->bits = width;
    o->v = disp;
    if (AsmTextEq(q, "rip")) {
      o->base = -1;
      return TRUE;
    }
    return X86AsReg(q, &o->base, &bb) && bb == 64;
  }
  if (width)
    return FALSE;
  if (X86AsReg(q, &o->rg, &o->bits)) {
    o->kind = X86AS_K_REG;
    return TRUE;
  }
  if (AsmTextNEq(q, "xmm", 3) && q[3] >= '0' && q[3] <= '9') {
    n = q[3] - '0';
    if (q[4] >= '0' && q[4] <= '9') {
      n = n * 10 + q[4] - '0';
      if (q[5])
        return FALSE;
    } else if (q[4])
      return FALSE;
    if (n > 15)
      return FALSE;
    o->kind = X86AS_K_XMM;
    o->rg = n;
    return TRUE;
  }
  if (AsmTextNum(q, &o->v)) {
    o->kind = X86AS_K_IMM;
    return TRUE;
  }
  o->kind = X86AS_K_OTHER;
  return TRUE;
}
U8 *x86as_cc_names = "o\0no\0b\0c\0nae\0ae\0nb\0nc\0e\0z\0ne\0nz\0be\0na\0a\0nbe\0s\0ns\0p\0np\0l\0nge\0ge\0nl\0le\0ng\0g\0nle\0\0";
I64 x86as_cc_vals[28] = {0, 1, 2, 2, 2, 3, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 9, 10, 11, 12, 12, 13, 13, 14, 14, 15, 15};
Bool X86AsCc(U8 *s, I64 *cc)
{
  U8 *t = x86as_cc_names;
  I64 i = 0;
  while (*t) {
    if (AsmTextEq(s, t)) {
      *cc = x86as_cc_vals[i];
      return TRUE;
    }
    t += StrLen(t) + 1;
    i++;
  }
  return FALSE;
}

Bool X86AsCr(U8 *s, I64 *n)
{
  if (AsmTextEq(s, "cr0"))
    *n = 0;
  else if (AsmTextEq(s, "cr2"))
    *n = 2;
  else if (AsmTextEq(s, "cr3"))
    *n = 3;
  else if (AsmTextEq(s, "cr4"))
    *n = 4;
  else
    return FALSE;
  return TRUE;
}

Bool X86AsSreg(U8 *s, I64 *n)
{
  U8 *t = "es\0cs\0ss\0ds\0fs\0gs\0";
  I64 i;
  for (i = 0; i < 6; i++)
    if (AsmTextEq(s, t + 3 * i)) {
      *n = i;
      return TRUE;
    }
  return FALSE;
}

Bool X86AsR64(CX86AsOp *o)
{
  return o->kind == X86AS_K_REG && o->bits == 64;
}

Bool X86AsR32(CX86AsOp *o)
{
  return o->kind == X86AS_K_REG && o->bits == 32;
}

Bool X86AsMemB(CX86AsOp *o)
{
  //memory with a register base (not rip)
  return o->kind == X86AS_K_MEM && o->base >= 0;
}

U0 X86AsStoreMem(I64 base, I64 disp, I64 src, I64 bits)
{
  if (bits == 8) {
    if (X86AsRexNeeded(FALSE, src, base))
      X86AsB(X86AsRex(FALSE, src, base));
    X86AsB(0x88);
  } else if (bits == 16) {
    X86AsB(0x66);
    if (X86AsRexNeeded(FALSE, src, base))
      X86AsB(X86AsRex(FALSE, src, base));
    X86AsB(0x89);
  } else if (bits == 32) {
    if (X86AsRexNeeded(FALSE, src, base))
      X86AsB(X86AsRex(FALSE, src, base));
    X86AsB(0x89);
  } else {
    X86AsB(X86AsRex(TRUE, src, base));
    X86AsB(0x89);
  }
  X86AsMemRM(src, base, disp);
}
//LoadMem kinds
#define X86AS_LD_I8	0
#define X86AS_LD_U8	1
#define X86AS_LD_I16	2
#define X86AS_LD_U16	3
#define X86AS_LD_I32	4
#define X86AS_LD_U32	5
#define X86AS_LD_I64	6
U0 X86AsLoadMem(I64 dst, I64 base, I64 disp, I64 kind)
{
  switch (kind) {
    case X86AS_LD_I8 :
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x0F);
    X86AsB(0xBE);
    break;
    case X86AS_LD_U8 :
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x0F);
    X86AsB(0xB6);
    break;
    case X86AS_LD_I16 :
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x0F);
    X86AsB(0xBF);
    break;
    case X86AS_LD_U16 :
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x0F);
    X86AsB(0xB7);
    break;
    case X86AS_LD_I32 :
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x63);
    break;
    case X86AS_LD_U32 :
    if (X86AsRexNeeded(FALSE, dst, base))
      X86AsB(X86AsRex(FALSE, dst, base));
    X86AsB(0x8B);
    break;
    default:
    X86AsB(X86AsRex(TRUE, dst, base));
    X86AsB(0x8B);
  }
  X86AsMemRM(dst, base, disp);
}

U0 X86AsAluRR(Bool w, I64 op, I64 dst, I64 src)
{
  if (X86AsRexNeeded(w, src, dst))
    X86AsB(X86AsRex(w, src, dst));
  X86AsB(op);
  X86AsModRR(src, dst);
}

Bool X86AsAluImm(Bool w, I64 ext, I64 rd, I64 imm)
{
  //imm8 > the rax short form > imm32, as GNU as picks. FALSE: does not fit.
  Bool i8;
  if (!w) {
    imm &= 0xFFFFFFFF;
    if (imm & 0x80000000)
      imm |= ~0xFFFFFFFF;
  }
  if (imm < -0x80000000 || imm > 0x7FFFFFFF)
    return FALSE;
  i8 = imm >= -128 && imm <= 127;
  if (!i8 && rd == X86AS_AX) {
    if (w)
      X86AsB(X86AsRex(TRUE, 0, 0));
    X86AsB ((ext << 3) | 5);
  } else {
    if (X86AsRexNeeded(w, 0, rd))
      X86AsB(X86AsRex(w, 0, rd));
    if (i8)
      X86AsB(0x83);
    else
      X86AsB(0x81);
    X86AsB(0xC0 | (ext << 3) | (rd & 7));
  }
  if (i8)
    X86AsLe(imm, 1);
  else
    X86AsLe(imm, 4);
  return TRUE;
}

I64 X86AsAluOp(U8 *mn, Bool imm)
{
  //The ALU group: the reg,reg opcode, or (imm) the /ext of 81/83. -1: not one.
  if (AsmTextEq(mn, "add")) {
    if (imm)
      return 0;
    return 0x01;
  }
  if (AsmTextEq(mn, "or")) {
    if (imm)
      return 1;
    return 0x09;
  }
  if (AsmTextEq(mn, "and")) {
    if (imm)
      return 4;
    return 0x21;
  }
  if (AsmTextEq(mn, "sub")) {
    if (imm)
      return 5;
    return 0x29;
  }
  if (AsmTextEq(mn, "xor")) {
    if (imm)
      return 6;
    return 0x31;
  }
  if (AsmTextEq(mn, "cmp")) {
    if (imm)
      return 7;
    return 0x39;
  }
  if (AsmTextEq(mn, "test") && !imm)
    return 0x85;
  return -1;
}

I64 BSAAsmStmt(CAsmText *a, U8 *stmt, U8 *out)
{
  Bool force32 = FALSE, locked = FALSE, w;
  U8 *mn;
  U8 *op[4];
  CX86AsOp o0, o1, o2;
  I64 n, r, t = 0, cc, cr, d8, x, bits;
  while (TRUE) {
    //prefixes: {disp32} (as's pseudo-prefix) and lock
    while (*stmt == ' ' || *stmt == '\t')
      stmt++;
    if (AsmTextNEq(stmt, "{disp32}", 8)) {
      force32 = TRUE;
      stmt += 8;
    } else if (AsmTextNEq(stmt, "lock ", 5)) {
      locked = TRUE;
      stmt += 5;
    } else
      break;
  }
  n = AsmTextSplit(stmt, &mn, op, 4);
  if (n < 0) {
    StrPrint(a->err, "too many operands");
    return -1;
  }
  MemSet(&o0, 0, sizeof(CX86AsOp));
  MemSet(&o1, 0, sizeof(CX86AsOp));
  MemSet(&o2, 0, sizeof(CX86AsOp));
  if (n >= 1 && !X86AsParseOp(op[0], &o0)) {
    StrPrint(a->err, "bad operand '%s'", op[0]);
    return -1;
  }
  if (n >= 2 && !X86AsParseOp(op[1], &o1)) {
    StrPrint(a->err, "bad operand '%s'", op[1]);
    return -1;
  }
  if (n >= 3 && !X86AsParseOp(op[2], &o2)) {
    StrPrint(a->err, "bad operand '%s'", op[2]);
    return -1;
  }
  x86as_p = out;
  r = AsmTextPc(a);
  if (locked) {
    if (AsmTextEq(mn, "xchg") && n == 2 && X86AsMemB(&o0) && !o0.v && (!o0.bits || o0.bits == 64) && X86AsR64(&o1)) {
      X86AsB(0xF0);
      X86AsB(X86AsRex(TRUE, o1.rg, o0.base));
      X86AsB(0x87);
      X86AsMemRM(o1.rg, o0.base, 0);
    } else if ((AsmTextEq(mn, "bts") || AsmTextEq(mn, "btr") || AsmTextEq(mn, "btc")) && n == 2 && X86AsMemB(&o0) && !o0.v && o0.bits == 32 && X86AsR32(&o1)) {
      X86AsB(0xF0);
      if (X86AsRexNeeded(FALSE, o1.rg, o0.base))
        X86AsB(X86AsRex(FALSE, o1.rg, o0.base));
      X86AsB(0x0F);
      if (AsmTextEq(mn, "bts"))
        X86AsB(0xAB);
      else if (AsmTextEq(mn, "btr"))
        X86AsB(0xB3);
      else
        X86AsB(0xBB);
      X86AsMemRM(o1.rg, o0.base, 0);
    } else {
      StrPrint(a->err, "no encoder for lock %s with these operands", mn);
      return -1;
    }
  } else if (AsmTextEq(mn, "ret") && !n)
    X86AsB(0xC3);
  else if (AsmTextEq(mn, "ud2") && !n) {
    X86AsB(0x0F);
    X86AsB(0x0B);
  } else if (AsmTextEq(mn, "cqo") && !n) {
    X86AsB(0x48);
    X86AsB(0x99);
  } else if (AsmTextEq(mn, "pushfq") && !n)
    X86AsB(0x9C);
  else if (AsmTextEq(mn, "popfq") && !n)
    X86AsB(0x9D);
  else if (AsmTextEq(mn, "cli") && !n)
    X86AsB(0xFA);
  else if (AsmTextEq(mn, "sti") && !n)
    X86AsB(0xFB);
  else if (AsmTextEq(mn, "pause") && !n) {
    X86AsB(0xF3);
    X86AsB(0x90);
  } else if (AsmTextEq(mn, "hlt") && !n)
    X86AsB(0xF4);
  else if (AsmTextEq(mn, "iretq") && !n) {
    X86AsB(0x48);
    X86AsB(0xCF);
  } else if (AsmTextEq(mn, "int3") && !n)
    X86AsB(0xCC);
  else if (AsmTextEq(mn, "rdtsc") && !n) {
    X86AsB(0x0F);
    X86AsB(0x31);
  } else if (AsmTextEq(mn, "cpuid") && !n) {
    X86AsB(0x0F);
    X86AsB(0xA2);
  } else if (AsmTextEq(mn, "invlpg") && n == 1 && X86AsMemB(&o0) && o0.base == X86AS_AX && !o0.v) {
    X86AsB(0x0F);
    X86AsB(0x01);
    X86AsB(0x38);
  } else if (AsmTextEq(mn, "movabs") && n == 2 && X86AsR64(&o0) && o1.kind == X86AS_K_IMM) {
    X86AsB(X86AsRex(TRUE, 0, o0.rg));
    X86AsB(0xB8 + (o0.rg & 7));
    X86AsLe(o1.v, 8);
  } else if (AsmTextEq(mn, "push") && n == 1 && X86AsR64(&o0)) {
    if (o0.rg & 8)
      X86AsB(0x41);
    X86AsB(0x50 + (o0.rg & 7));
  } else if (AsmTextEq(mn, "push") && n == 1 && o0.kind == X86AS_K_IMM) {
    if (o0.v < -128 || o0.v > 127) {
      StrPrint(a->err, "push imm: -128..127 only (6A ib)");
      return -1;
    }
    X86AsB(0x6A);
    X86AsB(o0.v);
  } else if ((AsmTextEq(mn, "lidt") || AsmTextEq(mn, "sidt")) && n == 1 && X86AsMemB(&o0) && !o0.bits) {
    if (o0.base & 8)
      X86AsB(X86AsRex(FALSE, 0, o0.base));
    X86AsB(0x0F);
    X86AsB(0x01);
    if (mn[0] == 'l' || mn[0] == 'L')
      X86AsMemRM(3, o0.base, o0.v);
    else
      X86AsMemRM(1, o0.base, o0.v);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR64(&o0) && X86AsCr(op[1], &cr)) {
    if (o0.rg & 8)
      X86AsB(X86AsRex(FALSE, 0, o0.rg));
    X86AsB(0x0F);
    X86AsB(0x20);
    X86AsModRR(cr, o0.rg);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsCr(op[0], &cr) && X86AsR64(&o1)) {
    if (o1.rg & 8)
      X86AsB(X86AsRex(FALSE, 0, o1.rg));
    X86AsB(0x0F);
    X86AsB(0x22);
    X86AsModRR(cr, o1.rg);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR32(&o0) && X86AsSreg(op[1], &cr)) {
    if (o0.rg & 8)
      X86AsB(X86AsRex(FALSE, 0, o0.rg));
    X86AsB(0x8C);
    X86AsModRR(cr, o0.rg);
  } else if (AsmTextEq(mn, "pop") && n == 1 && X86AsR64(&o0)) {
    if (o0.rg & 8)
      X86AsB(0x41);
    X86AsB(0x58 + (o0.rg & 7));
  } else if ((AsmTextEq(mn, "call") || AsmTextEq(mn, "jmp")) && n == 1 && X86AsR64(&o0)) {
    if (o0.rg & 8)
      X86AsB(0x41);
    X86AsB(0xFF);
    if (mn[0] == 'c' || mn[0] == 'C')
      X86AsModRR(2, o0.rg);
    else
      X86AsModRR(4, o0.rg);
  } else if (AsmTextEq(mn, "call") && n == 1 && o0.kind == X86AS_K_OTHER) {
    if (!AsmTextTarget(a, op[0], &t))
      return -1;
    X86AsB(0xE8);
    X86AsLe(t - (r + 5), 4);
  } else if (n == 1 && o0.kind == X86AS_K_OTHER && (AsmTextEq(mn, "jmp") || ((mn[0] == 'j' || mn[0] == 'J') && X86AsCc(mn + 1, &cc)))) {
    if (!AsmTextTarget(a, op[0], &t))
      return -1;
    d8 = t - (r + 2);
    if (!force32 && d8 >= -128 && d8 <= 127) {
      if (AsmTextEq(mn, "jmp"))
        X86AsB(0xEB);
      else
        X86AsB(0x70 | cc);
      X86AsB(d8);
    } else if (AsmTextEq(mn, "jmp")) {
      X86AsB(0xE9);
      X86AsLe(t - (r + 5), 4);
    } else {
      X86AsB(0x0F);
      X86AsB(0x80 | cc);
      X86AsLe(t - (r + 6), 4);
    }
  } else if (n == 1 && o0.kind == X86AS_K_REG && o0.bits == 8 && AsmTextNEq(mn, "set", 3) && X86AsCc(mn + 3, &cc)) {
    if (o0.rg > 3) {
      StrPrint(a->err, "setcc on al/cl/dl/bl only");
      return -1;
    }
    X86AsB(0x0F);
    X86AsB(0x90 | cc);
    X86AsB(0xC0 | (o0.rg & 3));
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR64(&o0) && X86AsR64(&o1)) {
    X86AsB(X86AsRex(TRUE, o1.rg, o0.rg));
    X86AsB(0x89);
    X86AsModRR(o1.rg, o0.rg);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR32(&o0) && X86AsR32(&o1))
    X86AsAluRR(FALSE, 0x89, o0.rg, o1.rg);
  else if (AsmTextEq(mn, "lea") && n == 2 && X86AsR64(&o0) && o1.kind == X86AS_K_MEM && !o1.bits) {
    if (o1.base < 0)
      X86AsB(X86AsRex(TRUE, o0.rg, 0));
    else
      X86AsB(X86AsRex(TRUE, o0.rg, o1.base));
    X86AsB(0x8D);
    if (o1.base < 0) {
      //RIP-relative: mod=00 rm=101; [rip+v] is v past this 7-byte instruction
      X86AsB (((o0.rg & 7) << 3) | 5);
      X86AsLe(o1.v, 4);
    } else
      X86AsMemRM(o0.rg, o1.base, o1.v);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsMemB(&o0) && o1.kind == X86AS_K_REG) {
    bits = o0.bits;
    if (!bits)
      bits = 64;
    if (bits != o1.bits) {
      StrPrint(a->err, "operand sizes differ");
      return -1;
    }
    if (bits == 8 && o1.rg >= 4 && o1.rg < 8) {
      StrPrint(a->err, "byte store from al/cl/dl/bl or r8b..r15b only");
      return -1;
    }
    X86AsStoreMem(o0.base, o0.v, o1.rg, bits);
  } else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR64(&o0) && X86AsMemB(&o1) && (!o1.bits || o1.bits == 64))
    X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_I64);
  else if (AsmTextEq(mn, "mov") && n == 2 && X86AsR32(&o0) && X86AsMemB(&o1) && (!o1.bits || o1.bits == 32))
    X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_U32);
  else if ((AsmTextEq(mn, "movzx") || AsmTextEq(mn, "movsx")) && n == 2 && X86AsR64(&o0) && X86AsMemB(&o1) && (o1.bits == 8 || o1.bits == 16)) {
    if (mn[3] == 's' || mn[3] == 'S') {
      if (o1.bits == 8)
        X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_I8);
      else
        X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_I16);
    } else {
      if (o1.bits == 8)
        X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_U8);
      else
        X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_U16);
    }
  } else if (AsmTextEq(mn, "movsxd") && n == 2 && X86AsR64(&o0) && X86AsMemB(&o1) && o1.bits == 32)
    X86AsLoadMem(o0.rg, o1.base, o1.v, X86AS_LD_I32);
  else if (AsmTextEq(mn, "movzx") && n == 2 && o0.kind == X86AS_K_REG && (o0.bits == 64 || o0.bits == 32) && o1.kind == X86AS_K_REG && (o1.bits == 8 || o1.bits == 16)) {
    if (o1.bits == 8 && o1.rg >= 4 && o1.rg < 8) {
      StrPrint(a->err, "movzx from al/cl/dl/bl only");
      return -1;
    }
    w = o0.bits == 64;
    if (X86AsRexNeeded(w, o0.rg, o1.rg))
      X86AsB(X86AsRex(w, o0.rg, o1.rg));
    X86AsB(0x0F);
    if (o1.bits == 8)
      X86AsB(0xB6);
    else
      X86AsB(0xB7);
    X86AsModRR(o0.rg, o1.rg);
  } else if ((x = X86AsAluOp(mn, FALSE)) >= 0 && n == 2 && o0.kind == X86AS_K_REG && o1.kind == X86AS_K_REG && o0.bits == o1.bits && (o0.bits == 64 || o0.bits == 32))
    X86AsAluRR(o0.bits == 64, x, o0.rg, o1.rg);
  else if ((x = X86AsAluOp(mn, TRUE)) >= 0 && n == 2 && o0.kind == X86AS_K_REG && (o0.bits == 64 || o0.bits == 32) && o1.kind == X86AS_K_IMM) {
    if (!X86AsAluImm(o0.bits == 64, x, o0.rg, o1.v)) {
      StrPrint(a->err, "the operand is out of range for %s", mn);
      return -1;
    }
  } else if (AsmTextEq(mn, "imul") && n == 2 && X86AsR64(&o0) && X86AsR64(&o1)) {
    X86AsB(X86AsRex(TRUE, o0.rg, o1.rg));
    X86AsB(0x0F);
    X86AsB(0xAF);
    X86AsModRR(o0.rg, o1.rg);
  } else if ((AsmTextEq(mn, "not") || AsmTextEq(mn, "neg") || AsmTextEq(mn, "div") || AsmTextEq(mn, "idiv")) && n == 1 && X86AsR64(&o0)) {
    if (AsmTextEq(mn, "not"))
      x = 2;
    else if (AsmTextEq(mn, "neg"))
      x = 3;
    else if (AsmTextEq(mn, "div"))
      x = 6;
    else
      x = 7;
    X86AsB(X86AsRex(TRUE, 0, o0.rg));
    X86AsB(0xF7);
    X86AsModRR(x, o0.rg);
  } else if ((AsmTextEq(mn, "shl") || AsmTextEq(mn, "shr") || AsmTextEq(mn, "sar")) && n == 2 && o0.kind == X86AS_K_REG && (o0.bits == 64 || o0.bits == 32)) {
    if (AsmTextEq(mn, "shl"))
      x = 4;
    else if (AsmTextEq(mn, "shr"))
      x = 5;
    else
      x = 7;
    w = o0.bits == 64;
    if (o1.kind == X86AS_K_IMM) {
      if (o1.v == 1) {
        StrPrint(a->err, "a shift by 1 is the D1 form, which has no encoder here");
        return -1;
      }
      if (o1.v < 0 || o1.v > 63) {
        StrPrint(a->err, "shift count out of range");
        return -1;
      }
      if (X86AsRexNeeded(w, 0, o0.rg))
        X86AsB(X86AsRex(w, 0, o0.rg));
      X86AsB(0xC1);
      X86AsModRR(x, o0.rg);
      X86AsB(o1.v);
    } else if (o1.kind == X86AS_K_REG && o1.bits == 8 && o1.rg == X86AS_CX && w) {
      X86AsB(X86AsRex(TRUE, 0, o0.rg));
      X86AsB(0xD3);
      X86AsModRR(x, o0.rg);
    } else {
      StrPrint(a->err, "shift by an immediate or cl");
      return -1;
    }
  } else if ((AsmTextEq(mn, "bt") || AsmTextEq(mn, "bts") || AsmTextEq(mn, "btr") || AsmTextEq(mn, "btc")) && n == 2 && o0.kind == X86AS_K_REG && (o0.bits == 64 || o0.bits == 32) && o1.kind == X86AS_K_IMM && o1.v >= 0 && o1.v < o0.bits) {
    if (AsmTextEq(mn, "bt"))
      x = 4;
    else if (AsmTextEq(mn, "bts"))
      x = 5;
    else if (AsmTextEq(mn, "btr"))
      x = 6;
    else
      x = 7;
    w = o0.bits == 64;
    if (X86AsRexNeeded(w, 0, o0.rg))
      X86AsB(X86AsRex(w, 0, o0.rg));
    X86AsB(0x0F);
    X86AsB(0xBA);
    X86AsModRR(x, o0.rg);
    X86AsB(o1.v);
  } else if (AsmTextEq(mn, "in") && n == 2 && o0.kind == X86AS_K_REG && o0.rg == X86AS_AX && o0.bits <= 32 && o1.kind == X86AS_K_REG && o1.rg == X86AS_DX && o1.bits == 16) {
    if (o0.bits == 16)
      X86AsB(0x66);
    if (o0.bits == 8)
      X86AsB(0xEC);
    else
      X86AsB(0xED);
  } else if (AsmTextEq(mn, "out") && n == 2 && o0.kind == X86AS_K_REG && o0.rg == X86AS_DX && o0.bits == 16 && o1.kind == X86AS_K_REG && o1.rg == X86AS_AX && o1.bits <= 32) {
    if (o1.bits == 16)
      X86AsB(0x66);
    if (o1.bits == 8)
      X86AsB(0xEE);
    else
      X86AsB(0xEF);
  } else if (AsmTextEq(mn, "xchg") && n == 2 && X86AsMemB(&o0) && o0.base == X86AS_DX && !o0.v && X86AsR64(&o1) && o1.rg == X86AS_AX) {
    X86AsB(0x48);
    X86AsB(0x87);
    X86AsB(0x02);
  } else if (AsmTextEq(mn, "movq") && n == 2 && o0.kind == X86AS_K_XMM && X86AsR64(&o1))
    X86AsSse(0x66, 0x6E, TRUE, o0.rg, o1.rg);
  else if (AsmTextEq(mn, "movq") && n == 2 && X86AsR64(&o0) && o1.kind == X86AS_K_XMM)
    X86AsSse(0x66, 0x7E, TRUE, o1.rg, o0.rg);
  else if (AsmTextEq(mn, "cvtsi2sd") && n == 2 && o0.kind == X86AS_K_XMM && X86AsR64(&o1))
    X86AsSse(0xF2, 0x2A, TRUE, o0.rg, o1.rg);
  else if (AsmTextEq(mn, "cvttsd2si") && n == 2 && X86AsR64(&o0) && o1.kind == X86AS_K_XMM)
    X86AsSse(0xF2, 0x2C, TRUE, o0.rg, o1.rg);
  else if ((AsmTextEq(mn, "addsd") || AsmTextEq(mn, "subsd") || AsmTextEq(mn, "mulsd") || AsmTextEq(mn, "divsd") || AsmTextEq(mn, "sqrtsd")) && n == 2 && o0.kind == X86AS_K_XMM && o1.kind == X86AS_K_XMM) {
    if (AsmTextEq(mn, "addsd"))
      x = 0x58;
    else if (AsmTextEq(mn, "subsd"))
      x = 0x5C;
    else if (AsmTextEq(mn, "mulsd"))
      x = 0x59;
    else if (AsmTextEq(mn, "divsd"))
      x = 0x5E;
    else
      x = 0x51;
    X86AsSse(0xF2, x, FALSE, o0.rg, o1.rg);
  } else if (AsmTextEq(mn, "cmpsd") && n == 3 && o0.kind == X86AS_K_XMM && o1.kind == X86AS_K_XMM && o2.kind == X86AS_K_IMM && o2.v >= 0 && o2.v <= 7) {
    X86AsB(0xF2);
    if ((o0.rg & 8) || (o1.rg & 8))
      X86AsB(X86AsRex(FALSE, o0.rg, o1.rg));
    X86AsB(0x0F);
    X86AsB(0xC2);
    X86AsModRR(o0.rg, o1.rg);
    X86AsB(o2.v);
  } else {
    StrPrint(a->err, "no x86-64 encoder for this form (%s with %d operand(s))", mn, n);
    return -1;
  }
  return x86as_p - out;
}
