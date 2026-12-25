// ArchAsmDis.HC (x86-64) -- one instruction to text, for `u` and `t` at `asm> `
// (Compiler/StkAsmDis.HC). Intel syntax as the guest assembler reads it (Compiler/AsmStk_x86_64.HC),
// but a branch target is the ADDRESS it reaches; [rip+d] stays as written, and asm_dis_target has
// its address. Coverage: 64-bit mode's integer instructions and the scalar-double SSE2 the
// compilers emit. Segment and address-size prefixes, x87, string and vector instructions are data.
#define ASM_DIS_UNIT 1
#define ASM_DIS_PAD 10
I64 x86dis_i = 0, x86dis_bad = 0, x86dis_rex = 0, x86dis_66 = 0, x86dis_rep = 0;
I64 x86dis_mod = 0, x86dis_reg = 0, x86dis_rm = 0;
//the ModRM fields, with REX.R and REX.B in
I64 x86dis_rip = 0;
//1: the operand was [rip+d], and asm_dis_target holds d until the length is known
U8 x86dis_mem[64];
U8 *x86dis_cc = "o\0no\0b\0ae\0e\0ne\0be\0a\0s\0ns\0p\0np\0l\0ge\0le\0g\0";
U8 *X86DisNth(U8 *list, I64 n)
{
  while (n-- > 0)
    list += StrLen(list) + 1;
  return list;
}

I64 X86DisB()
{
  if (x86dis_i >= 15) {
    x86dis_bad = 1;
    return 0;
  }
  return asm_dis_buf[x86dis_i++];
}

I64 X86DisLe(I64 n)
{
  //n little-endian bytes, sign-extended
  I64 i, v = 0;
  for (i = 0; i < n; i++)
    v |= X86DisB << (8 * i);
  if (n < 8 && Bt(&v, 8 * n - 1))
    v -= 1 << (8 * n);
  return v;
}

U0 X86DisNum(U8 *dst, I64 v)
{
  if (-1024 <= v <= 1024)
    CatPrint(dst, "%d", v);
  else if (v < 0 && v > -0x100000000)
    CatPrint(dst, "-0x%X", -v);
  else
    CatPrint(dst, "0x%X", v);
}

U0 X86DisR(U8 *dst, I64 r, I64 bits)
{
  if (r >= 8) {
    CatPrint(dst, "r%d%s", r, bits == 64 ? "" : bits == 32 ? "d" : bits == 16 ? "w" : "b");
    return;
  }
  switch (bits) {
    case 64 :
    StrCat(dst, x86as_r64 + 4 * r);
    break;
    case 32 :
    StrCat(dst, x86as_r32 + 4 * r);
    break;
    case 16 :
    StrCat(dst, x86as_r16 + 4 * r);
    break;
    default:
    if (r >= 4 && !x86dis_rex)
      StrCat(dst, X86DisNth("ah\0ch\0dh\0bh\0", r - 4));
    else
      StrCat(dst, x86as_r8 + 4 * r);
  }
}

U0 X86DisModRM()
{
  //Take the ModRM byte, SIB and displacement; a memory operand's text goes to x86dis_mem.
  I64 m = X86DisB, sib, base, idx, d = 0, any = 0;
  x86dis_mod = m >> 6;
  x86dis_reg = (m >> 3 & 7) | (x86dis_rex & 4) << 1;
  x86dis_rm = (m & 7) | (x86dis_rex & 1) << 3;
  if (x86dis_mod == 3)
    return;
  StrCpy(x86dis_mem, "[");
  if ((m & 7) == 4) {
    sib = X86DisB;
    base = (sib & 7) | (x86dis_rex & 1) << 3;
    idx = (sib >> 3 & 7) | (x86dis_rex & 2) << 2;
    if ((sib & 7) == 5 && !x86dis_mod)
      d = X86DisLe(4);
    else {
      X86DisR(x86dis_mem, base, 64);
      any = 1;
    }
    if (idx != 4) {
      if (any)
        StrCat(x86dis_mem, "+");
      X86DisR(x86dis_mem, idx, 64);
      CatPrint(x86dis_mem, "*%d", 1 << (sib >> 6));
      any = 1;
    }
  } else if ((m & 7) == 5 && !x86dis_mod) {
    StrCat(x86dis_mem, "rip");
    d = X86DisLe(4);
    any = 1;
    x86dis_rip = 1;
    asm_dis_target = d;
  } else {
    X86DisR(x86dis_mem, x86dis_rm, 64);
    any = 1;
  }
  if (x86dis_mod == 1)
    d = X86DisLe(1);
  else if (x86dis_mod == 2)
    d = X86DisLe(4);
  if (d || !any) {
    if (d >= 0 && any)
      StrCat(x86dis_mem, "+");
    X86DisNum(x86dis_mem, d);
  }
  StrCat(x86dis_mem, "]");
}

U0 X86DisE(U8 *dst, I64 bits)
{
  //The r/m operand. A 64-bit one in memory has no size word, as in the tables; bits 0 = none ever.
  if (x86dis_mod == 3) {
    X86DisR(dst, x86dis_rm, bits);
    return;
  }
  switch (bits) {
    case 8 :
    StrCat(dst, "byte ptr ");
    break;
    case 16 :
    StrCat(dst, "word ptr ");
    break;
    case 32 :
    StrCat(dst, "dword ptr ");
    break;
  }
  StrCat(dst, x86dis_mem);
}

U0 X86DisSized(U8 *dst, I64 bits)
{
  //The r/m operand where no register gives the size: a 64-bit one in memory names it.
  if (x86dis_mod != 3 && bits == 64)
    StrCat(dst, "qword ptr ");
  X86DisE(dst, bits);
}

U0 X86DisX(U8 *dst)
{
  //The r/m operand as an xmm register or a double in memory
  if (x86dis_mod == 3)
    CatPrint(dst, "xmm%d", x86dis_rm);
  else
    StrCat(dst, x86dis_mem);
}

U0 X86DisRel(U8 *dst, I64 pc, I64 n)
{
  I64 d = X86DisLe(n);
  asm_dis_target = pc + x86dis_i + d;
  CatPrint(dst, "0x%X", asm_dis_target);
}

U0 X86DisRE(U8 *dst, U8 *nm, I64 rbits, I64 ebits)
{
  //nm reg, r/m
  X86DisModRM;
  CatPrint(dst, "%s ", nm);
  X86DisR(dst, x86dis_reg, rbits);
  StrCat(dst, ", ");
  if (rbits == ebits)
    X86DisE(dst, x86dis_mod == 3 ? ebits : 64);
  else
    X86DisE(dst, ebits);
}

U0 X86DisER(U8 *dst, U8 *nm, I64 bits)
{
  //nm r/m, reg
  X86DisModRM;
  CatPrint(dst, "%s ", nm);
  X86DisE(dst, bits);
  StrCat(dst, ", ");
  X86DisR(dst, x86dis_reg, bits);
}

U0 X86Dis0F(I64 pc, U8 *dst, I64 bits)
{
  I64 o = X86DisB, k, n;
  U8 *nm = NULL;
  if (0x80 <= o <= 0x8F) {
    CatPrint(dst, "j%s ", X86DisNth(x86dis_cc, o & 15));
    X86DisRel(dst, pc, 4);
    return;
  }
  if (0x90 <= o <= 0x9F) {
    X86DisModRM;
    CatPrint(dst, "set%s ", X86DisNth(x86dis_cc, o & 15));
    X86DisE(dst, 8);
    return;
  }
  if (0x40 <= o <= 0x4F) {
    StrPrint(x86dis_mem + 48, "cmov%s", X86DisNth(x86dis_cc, o & 15));
    X86DisRE(dst, x86dis_mem + 48, bits, bits);
    return;
  }
  if (x86dis_rep == 0xF2) {
    //scalar double
    switch (o) {
      case 0x10 :
      case 0x11 :
      X86DisModRM;
      StrCat(dst, "movsd ");
      if (o == 0x11) {
        X86DisX(dst);
        CatPrint(dst, ", xmm%d", x86dis_reg);
      } else {
        CatPrint(dst, "xmm%d, ", x86dis_reg);
        X86DisX(dst);
      }
      return;
      case 0x2A :
      X86DisModRM;
      CatPrint(dst, "cvtsi2sd xmm%d, ", x86dis_reg);
      X86DisSized(dst, bits);
      return;
      case 0x2C :
      case 0x2D :
      X86DisModRM;
      CatPrint(dst, "cvt%ssd2si ", o == 0x2C ? "t" : "");
      X86DisR(dst, x86dis_reg, bits);
      StrCat(dst, ", ");
      X86DisX(dst);
      return;
      case 0x51 :
      nm = "sqrtsd";
      break;
      case 0x58 :
      nm = "addsd";
      break;
      case 0x59 :
      nm = "mulsd";
      break;
      case 0x5C :
      nm = "subsd";
      break;
      case 0x5E :
      nm = "divsd";
      break;
      case 0xC2 :
      nm = "cmpsd";
      break;
    }
    if (!nm) {
      x86dis_bad = 1;
      return;
    }
    X86DisModRM;
    CatPrint(dst, "%s xmm%d, ", nm, x86dis_reg);
    X86DisX(dst);
    if (o == 0xC2)
      CatPrint(dst, ", %d", X86DisB);
    return;
  }
  if (x86dis_rep) {
    x86dis_bad = 1;
    return;
  }
  switch (o) {
    case 0x01 :
    X86DisModRM;
    k = x86dis_reg & 7;
    if (x86dis_mod == 3 || k != 1 && k != 3 && k != 7) {
      x86dis_bad = 1;
      return;
    }
    CatPrint(dst, "%s ", k == 1 ? "sidt" : k == 3 ? "lidt" : "invlpg");
    X86DisE(dst, 0);
    return;
    case 0x0B :
    StrCat(dst, "ud2");
    return;
    case 0x20 :
    case 0x22 :
    X86DisModRM;
    if (x86dis_mod != 3)
      x86dis_bad = 1;
    StrCat(dst, "mov ");
    if (o == 0x22)
      CatPrint(dst, "cr%d, ", x86dis_reg);
    X86DisR(dst, x86dis_rm, 64);
    if (o == 0x20)
      CatPrint(dst, ", cr%d", x86dis_reg);
    return;
    case 0x31 :
    StrCat(dst, "rdtsc");
    return;
    case 0xA2 :
    StrCat(dst, "cpuid");
    return;
    case 0x6E :
    case 0x7E :
    if (!x86dis_66 || bits != 64) {
      x86dis_bad = 1;
      return;
    }
    X86DisModRM;
    StrCat(dst, "movq ");
    if (o == 0x6E)
      CatPrint(dst, "xmm%d, ", x86dis_reg);
    X86DisE(dst, 64);
    if (o == 0x7E)
      CatPrint(dst, ", xmm%d", x86dis_reg);
    return;
    case 0xA3 :
    X86DisER(dst, "bt", bits);
    return;
    case 0xAB :
    X86DisER(dst, "bts", bits);
    return;
    case 0xB3 :
    X86DisER(dst, "btr", bits);
    return;
    case 0xBB :
    X86DisER(dst, "btc", bits);
    return;
    case 0xBA :
    X86DisModRM;
    k = x86dis_reg & 7;
    if (k < 4) {
      x86dis_bad = 1;
      return;
    }
    CatPrint(dst, "%s ", X86DisNth("bt\0bts\0btr\0btc\0", k - 4));
    X86DisSized(dst, bits);
    CatPrint(dst, ", %d", X86DisB);
    return;
    case 0xAF :
    X86DisRE(dst, "imul", bits, bits);
    return;
    case 0xBC :
    X86DisRE(dst, "bsf", bits, bits);
    return;
    case 0xBD :
    X86DisRE(dst, "bsr", bits, bits);
    return;
    case 0xB0 :
    X86DisER(dst, "cmpxchg", 8);
    return;
    case 0xB1 :
    X86DisER(dst, "cmpxchg", bits);
    return;
    case 0xC0 :
    X86DisER(dst, "xadd", 8);
    return;
    case 0xC1 :
    X86DisER(dst, "xadd", bits);
    return;
    case 0xB6 :
    case 0xB7 :
    case 0xBE :
    case 0xBF :
    n = 8;
    if (o & 1)
      n = 16;
    X86DisRE(dst, o < 0xB8 ? "movzx" : "movsx", bits, n);
    return;
  }
  x86dis_bad = 1;
}

I64 ArchDis(I64 pc, U8 *dst)
{
  I64 o, k, bits, b8, n = 0;
  U8 *alu = "add\0or\0adc\0sbb\0and\0sub\0xor\0cmp\0";
  U8 *nm;
  x86dis_i = 0;
  x86dis_bad = 0;
  x86dis_rex = 0;
  x86dis_66 = 0;
  x86dis_rep = 0;
  x86dis_rip = 0;
  while (TRUE) {
    o = X86DisB;
    if (o == 0x66)
      x86dis_66 = 1;
    else if (o == 0xF2 || o == 0xF3)
      x86dis_rep = o;
    else if (o == 0xF0) {
      StrCat(dst, "lock ");
      n = 1;
    } else
      break;
    if (x86dis_i > 4)
      return 0;
  }
  if ((o & 0xF0) == 0x40) {
    x86dis_rex = o;
    o = X86DisB;
  }
  bits = 32;
  if (x86dis_rex & 8)
    bits = 64;
  else if (x86dis_66)
    bits = 16;
  b8 = 8;
  if (o & 1)
    b8 = bits;
  //the size of the forms whose low opcode bit picks byte or full
  if (x86dis_rep && o != 0x0F && !(o == 0x90 && x86dis_rep == 0xF3))
    return 0;
  if (n && o != 0x0F && o > 0x3F && o != 0x86 && o != 0x87 && !(0x80 <= o <= 0x83) && o < 0xF6)
    return 0;
  if (o < 0x40 && (o & 7) < 6) {
    nm = X86DisNth(alu, o >> 3);
    switch (o & 7) {
      case 0 :
      case 1 :
      X86DisER(dst, nm, b8);
      break;
      case 2 :
      case 3 :
      X86DisRE(dst, nm, b8, b8);
      break;
      default:
      CatPrint(dst, "%s ", nm);
      X86DisR(dst, 0, b8);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(b8 == 8 ? 1 : b8 == 16 ? 2 : 4));
    }
  } else if (0x50 <= o <= 0x5F) {
    CatPrint(dst, "%s ", o < 0x58 ? "push" : "pop");
    X86DisR(dst, (o & 7) | (x86dis_rex & 1) << 3, 64);
  } else if (0x70 <= o <= 0x7F) {
    CatPrint(dst, "j%s ", X86DisNth(x86dis_cc, o & 15));
    X86DisRel(dst, pc, 1);
  } else if (0xB0 <= o <= 0xBF) {
    k = (o & 7) | (x86dis_rex & 1) << 3;
    if (o < 0xB8) {
      StrCat(dst, "mov ");
      X86DisR(dst, k, 8);
      CatPrint(dst, ", %d", X86DisLe(1));
    } else if (bits == 64) {
      StrCat(dst, "movabs ");
      X86DisR(dst, k, 64);
      StrCat(dst, ", ");
      n = X86DisLe(8);
      X86DisNum(dst, n);
      asm_dis_target = n;
    } else {
      StrCat(dst, "mov ");
      X86DisR(dst, k, bits);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(bits / 8));
    }
  } else
    switch (o) {
      case 0x0F :
      X86Dis0F(pc, dst, bits);
      break;
      case 0x63 :
      X86DisRE(dst, "movsxd", bits, 32);
      if (bits != 64)
        x86dis_bad = 1;
      break;
      case 0x68 :
      CatPrint(dst, "push ");
      X86DisNum(dst, X86DisLe(4));
      break;
      case 0x6A :
      CatPrint(dst, "push %d", X86DisLe(1));
      break;
      case 0x69 :
      case 0x6B :
      X86DisRE(dst, "imul", bits, bits);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(o == 0x6B ? 1 : bits == 16 ? 2 : 4));
      break;
      case 0x80 :
      case 0x81 :
      case 0x83 :
      X86DisModRM;
      CatPrint(dst, "%s ", X86DisNth(alu, x86dis_reg & 7));
      X86DisSized(dst, b8);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(o != 0x81 ? 1 : bits == 16 ? 2 : 4));
      break;
      case 0x84 :
      case 0x85 :
      X86DisER(dst, "test", b8);
      break;
      case 0x86 :
      case 0x87 :
      X86DisER(dst, "xchg", b8);
      break;
      case 0x88 :
      case 0x89 :
      X86DisER(dst, "mov", b8);
      break;
      case 0x8A :
      case 0x8B :
      X86DisRE(dst, "mov", b8, b8);
      break;
      case 0x8C :
      X86DisModRM;
      if (x86dis_mod != 3 || (x86dis_reg & 7) > 5)
        x86dis_bad = 1;
      StrCat(dst, "mov ");
      X86DisR(dst, x86dis_rm, bits);
      CatPrint(dst, ", %s", X86DisNth("es\0cs\0ss\0ds\0fs\0gs\0\0\0", x86dis_reg & 7));
      break;
      case 0x8D :
      X86DisRE(dst, "lea", bits, bits);
      if (x86dis_mod == 3)
        x86dis_bad = 1;
      break;
      case 0x90 :
      StrCat(dst, x86dis_rep ? "pause" : "nop");
      if (x86dis_rex & 1)
        x86dis_bad = 1;
      break;
      case 0x98 :
      StrCat(dst, bits == 64 ? "cdqe" : bits == 32 ? "cwde" : "cbw");
      break;
      case 0x99 :
      StrCat(dst, bits == 64 ? "cqo" : bits == 32 ? "cdq" : "cwd");
      break;
      case 0x9C :
      StrCat(dst, "pushfq");
      break;
      case 0x9D :
      StrCat(dst, "popfq");
      break;
      case 0xA8 :
      case 0xA9 :
      StrCat(dst, "test ");
      X86DisR(dst, 0, b8);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(b8 == 8 ? 1 : b8 == 16 ? 2 : 4));
      break;
      case 0xC0 :
      case 0xC1 :
      case 0xD0 :
      case 0xD1 :
      case 0xD2 :
      case 0xD3 :
      X86DisModRM;
      k = x86dis_reg & 7;
      if (k == 6)
        x86dis_bad = 1;
      CatPrint(dst, "%s ", X86DisNth("rol\0ror\0rcl\0rcr\0shl\0shr\0\0sar\0", k));
      X86DisSized(dst, b8);
      if (o >= 0xD2)
        StrCat(dst, ", cl");
      else if (o >= 0xD0)
        StrCat(dst, ", 1");
      else
        CatPrint(dst, ", %d", X86DisB);
      break;
      case 0xC3 :
      StrCat(dst, "ret");
      break;
      case 0xC6 :
      case 0xC7 :
      X86DisModRM;
      if (x86dis_reg & 7)
        x86dis_bad = 1;
      StrCat(dst, "mov ");
      X86DisSized(dst, b8);
      StrCat(dst, ", ");
      X86DisNum(dst, X86DisLe(b8 == 8 ? 1 : b8 == 16 ? 2 : 4));
      break;
      case 0xC9 :
      StrCat(dst, "leave");
      break;
      case 0xCC :
      StrCat(dst, "int3");
      break;
      case 0xCF :
      StrCat(dst, "iretq");
      if (bits != 64)
        x86dis_bad = 1;
      break;
      case 0xE8 :
      StrCat(dst, "call ");
      X86DisRel(dst, pc, 4);
      break;
      case 0xE9 :
      StrCat(dst, "jmp ");
      X86DisRel(dst, pc, 4);
      break;
      case 0xEB :
      StrCat(dst, "jmp ");
      X86DisRel(dst, pc, 1);
      break;
      case 0xEC :
      case 0xED :
      StrCat(dst, "in ");
      X86DisR(dst, 0, b8);
      StrCat(dst, ", dx");
      break;
      case 0xEE :
      case 0xEF :
      StrCat(dst, "out dx, ");
      X86DisR(dst, 0, b8);
      break;
      case 0xF4 :
      StrCat(dst, "hlt");
      break;
      case 0xF6 :
      case 0xF7 :
      X86DisModRM;
      k = x86dis_reg & 7;
      if (k == 1)
        x86dis_bad = 1;
      CatPrint(dst, "%s ", X86DisNth("test\0\0not\0neg\0mul\0imul\0div\0idiv\0", k));
      X86DisSized(dst, b8);
      if (!k) {
        StrCat(dst, ", ");
        X86DisNum(dst, X86DisLe(b8 == 8 ? 1 : b8 == 16 ? 2 : 4));
      }
      break;
      case 0xFA :
      StrCat(dst, "cli");
      break;
      case 0xFB :
      StrCat(dst, "sti");
      break;
      case 0xFC :
      StrCat(dst, "cld");
      break;
      case 0xFD :
      StrCat(dst, "std");
      break;
      case 0xFE :
      case 0xFF :
      X86DisModRM;
      k = x86dis_reg & 7;
      if (k == 3 || k == 5 || k == 7 || o == 0xFE && k > 1) {
        x86dis_bad = 1;
        break;
      }
      CatPrint(dst, "%s ", X86DisNth("inc\0dec\0call\0\0jmp\0\0push\0", k));
      if (k > 1)
        b8 = 64;
      X86DisSized(dst, b8);
      break;
      default:
      x86dis_bad = 1;
    }
  if (x86dis_bad)
    return 0;
  if (x86dis_rip)
    asm_dis_target += pc + x86dis_i;
  return x86dis_i;
}
