// BackStk_x86_64.HC -- x86-64's primitives for the neutral guest back end Compiler/BackStk.HC
// (include this file first). Each primitive appends machine code to tmpi->ic_body.
//
// REGISTERS. A = r10, B = r11, P = rcx; none of them is a logical register, so loading one
// operand never clobbers another. Logical registers (KernelA's numbers, StkRegs.HH):
//   r0 (RAX) -> rax   r1 (RCX) -> rsi   r2 (RDX) -> rdi   r3 (RBX) -> r9
//   r5 (RBP) -> rbp   r8 -> r8          r9 -> rbx
// r9 is the one temporary the front end keeps across a call (upstream's REGG_STK_TMP is not
// in REGG_CLOBBERED), so it is the SysV callee-saved rbx; BSAEnter saves it and BSALeave
// restores it. The host back end itself never uses rbx (ArchTask.HC). rax, rdx and rcx are
// borrowed inside DIV and the shifts and put back, so a live logical r0 survives them.
//
// CONVENTION (SELF_HOST_PER_ISA.md, "K5 design"). Arguments arrive in rdi, rsi, rdx, rcx, r8,
// r9, the rest on the stack above the return address, and the caller pops. BSAEnter pops the
// return address, pushes the register arguments back in reverse, pushes the return address
// again and builds the frame: [rbp+16+8i] is argument i, as the front end expects. BSACall
// loads the registers from the pushed slots and moves rsp past them for the call only.
//
// FIXED SIZE: every form has one length (disp32, imm64, rel32, a REX byte always).
#define BS_ARCH		"x86-64"
#define BS_SLOT		8
#define X86_A		10
#define X86_B		11
#define X86_P		1
#define X86_RAX		0
#define X86_RCX		1
#define X86_RDX		2
#define X86_RBX		3
#define X86_RSP		4
#define X86_RBP		5
#define X86_RSI		6
#define X86_RDI		7
#define X86_R8		8
#define X86_R9		9
#define X86_R10		10
#define X86_R11		11
extern U0 BSRefuse(CIntermediateCode *tmpi, U8 *why);
extern U0 BSB(CIntermediateCode *tmpi, I64 b);
extern U0 BSW32(CIntermediateCode *tmpi, I64 w);
extern U0 BSW64(CIntermediateCode *tmpi, I64 w);
#include "/Compiler/AsmText.HC"
I64 X86Phys(CIntermediateCode *tmpi, I64 which)
{
  //A machine register named by the neutral code (BS_A/BS_B/BS_P).
  switch (which) {
    case 0 :
    return X86_A;
    case 1 :
    return X86_B;
    case 2 :
    return X86_P;
  }
  BSRefuse(tmpi, "bad machine register");
  return 0;
}

I64 X86Logical(CIntermediateCode *tmpi, I64 lreg)
{
  switch (lreg & 0x3F) {
    case REG_RAX :
    return X86_RAX;
    case REG_RCX :
    return X86_RSI;
    case REG_RDX :
    return X86_RDI;
    case REG_RBX :
    return X86_R9;
    case REG_RBP :
    return X86_RBP;
    case REG_R8 :
    return X86_R8;
    case 9 :
    return X86_RBX;
  }
  BSRefuse(tmpi, "a logical register with no x86-64 mapping");
  return 0;
}

U0 X86Rex(CIntermediateCode *tmpi, I64 w, I64 r, I64 b)
{
  BSB(tmpi, 0x40 | (w << 3) | ((r >> 3) << 2) | (b >> 3));
}

U0 X86ModRR(CIntermediateCode *tmpi, I64 r, I64 rm)
{
  BSB(tmpi, 0xC0 | ((r & 7) << 3) | (rm & 7));
}

U0 X86ModMem(CIntermediateCode *tmpi, I64 r, I64 base, I64 disp)
{
  //[base+disp32], always the disp32 form; rsp/r12 need a SIB byte.
  BSB(tmpi, 0x80 | ((r & 7) << 3) | (base & 7));
  if ((base & 7) == 4)
    BSB(tmpi, 0x24);
  BSW32(tmpi, disp);
}

U0 X86MovRR(CIntermediateCode *tmpi, I64 dst, I64 src)
{
  //mov dst, src (REX.W 89 /r)
  X86Rex(tmpi, 1, src, dst);
  BSB(tmpi, 0x89);
  X86ModRR(tmpi, src, dst);
}

U0 X86MovImm(CIntermediateCode *tmpi, I64 dst, I64 imm)
{
  //movabs dst, imm64
  X86Rex(tmpi, 1, 0, dst);
  BSB(tmpi, 0xB8 + (dst & 7));
  BSW64(tmpi, imm);
}

U0 X86Push(CIntermediateCode *tmpi, I64 r)
{
  X86Rex(tmpi, 0, 0, r);
  BSB(tmpi, 0x50 + (r & 7));
}

U0 X86Pop(CIntermediateCode *tmpi, I64 r)
{
  X86Rex(tmpi, 0, 0, r);
  BSB(tmpi, 0x58 + (r & 7));
}

U0 X86Load(CIntermediateCode *tmpi, I64 dst, I64 raw, I64 base, I64 disp)
{
  //dst = [base+disp], extended by the type.
  switch (raw) {
    case RT_I8 :
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x0F);
    BSB(tmpi, 0xBE);
    break;
    case RT_U8 :
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x0F);
    BSB(tmpi, 0xB6);
    break;
    case RT_I16 :
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x0F);
    BSB(tmpi, 0xBF);
    break;
    case RT_U16 :
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x0F);
    BSB(tmpi, 0xB7);
    break;
    case RT_I32 :
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x63);
    break;
    case RT_U32 :
    X86Rex(tmpi, 0, dst, base);
    BSB(tmpi, 0x8B);
    break;
    default:
    X86Rex(tmpi, 1, dst, base);
    BSB(tmpi, 0x8B);
  }
  X86ModMem(tmpi, dst, base, disp);
}

U0 X86Store(CIntermediateCode *tmpi, I64 src, I64 raw, I64 base, I64 disp)
{
  //[base+disp] = src, truncated to the type.
  switch (raw) {
    case RT_I8 :
    case RT_U8 :
    X86Rex(tmpi, 0, src, base);
    BSB(tmpi, 0x88);
    break;
    case RT_I16 :
    case RT_U16 :
    BSB(tmpi, 0x66);
    X86Rex(tmpi, 0, src, base);
    BSB(tmpi, 0x89);
    break;
    case RT_I32 :
    case RT_U32 :
    X86Rex(tmpi, 0, src, base);
    BSB(tmpi, 0x89);
    break;
    default:
    X86Rex(tmpi, 1, src, base);
    BSB(tmpi, 0x89);
  }
  X86ModMem(tmpi, src, base, disp);
}

U0 BSALoad(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 dst = X86Phys(tmpi, which);
  switch (type & MDG_MASK) {
    case MDF_IMM :
    X86MovImm(tmpi, dst, disp);
    break;
    case MDF_REG :
    X86MovRR(tmpi, dst, X86Logical(tmpi, lreg));
    break;
    case MDF_DISP :
    X86Load(tmpi, dst, type & 0xFF, X86Logical(tmpi, lreg), disp);
    break;
    case MDF_STK :
    X86Pop(tmpi, dst);
    break;
    case MDF_RIP_DISP32 :
    //A global: disp is its ABSOLUTE address (JIT; OptPass4 folds ABS_ADDR into it). rdx is
    //no logical register's home and is only borrowed (saved) by division.
    X86MovImm(tmpi, X86_RDX, disp);
    X86Load(tmpi, dst, type & 0xFF, X86_RDX, 0);
    break;
    default:
    BSRefuse(tmpi, "an operand mode with no x86-64 load (SIB)");
  }
}

U0 BSAStore(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 src = X86Phys(tmpi, which);
  switch (type & MDG_MASK) {
    case MDF_REG :
    X86MovRR(tmpi, X86Logical(tmpi, lreg), src);
    break;
    case MDF_DISP :
    X86Store(tmpi, src, type & 0xFF, X86Logical(tmpi, lreg), disp);
    break;
    case MDF_STK :
    X86Push(tmpi, src);
    break;
    case MDF_RIP_DISP32 :
    X86MovImm(tmpi, X86_RDX, disp);
    X86Store(tmpi, src, type & 0xFF, X86_RDX, 0);
    break;
    default:
    BSRefuse(tmpi, "a result mode with no x86-64 store (SIB)");
  }
}

U0 BSALoadThru(CIntermediateCode *tmpi, I64 which, I64 ptr, I64 raw)
{
  X86Load(tmpi, X86Phys(tmpi, which), raw, X86Phys(tmpi, ptr), 0);
}

U0 BSAStoreThru(CIntermediateCode *tmpi, I64 ptr, I64 which, I64 raw)
{
  X86Store(tmpi, X86Phys(tmpi, which), raw, X86Phys(tmpi, ptr), 0);
}

U0 BSALea(CIntermediateCode *tmpi, I64 which, I64 lreg, I64 disp)
{
  //dst = logical register + disp (lea dst, [base+disp32])
  I64 dst = X86Phys(tmpi, which), base = X86Logical(tmpi, lreg);
  X86Rex(tmpi, 1, dst, base);
  BSB(tmpi, 0x8D);
  X86ModMem(tmpi, dst, base, disp);
}

U0 BSAPushLogical(CIntermediateCode *tmpi, I64 lreg)
{
  X86Push(tmpi, X86Logical(tmpi, lreg));
}

U0 BSAPopLogical(CIntermediateCode *tmpi, I64 lreg)
{
  X86Pop(tmpi, X86Logical(tmpi, lreg));
}

U0 BSAImm(CIntermediateCode *tmpi, I64 which, I64 imm)
{
  X86MovImm(tmpi, X86Phys(tmpi, which), imm);
}

U0 BSASwapAB(CIntermediateCode *tmpi)
{
  //xchg r10, r11
  X86Rex(tmpi, 1, X86_B, X86_A);
  BSB(tmpi, 0x87);
  X86ModRR(tmpi, X86_B, X86_A);
}

// THE HOLD (BSLogical: a chained compare's parked word, lifted off the stack across one IC).
// rdx: no logical register, and the only primitives that borrow it (a global's address in
// BSALoad/BSAStore, DIV) never run inside a chain's &&, whose operands are temporaries.
U0 BSAHoldPop(CIntermediateCode *tmpi)
{
  X86Pop(tmpi, X86_RDX);
}

U0 BSAHoldPush(CIntermediateCode *tmpi)
{
  X86Push(tmpi, X86_RDX);
}

// PORT I/O: in/out take the port in dx and the data in al/ax/eax. rax is the logical REG_RAX
// and rdx is the chain hold, so both are saved around the instruction.
U0 BSAPortIn(CIntermediateCode *tmpi, I64 bits)
{
  X86Push(tmpi, X86_RAX);
  X86Push(tmpi, X86_RDX);
  X86MovRR(tmpi, X86_RDX, X86_A);
  BSB(tmpi, 0x31); //xor eax, eax: the read is zero-extended
  BSB(tmpi, 0xC0);
  if (bits == 16)
    BSB(tmpi, 0x66);
  if (bits == 8)
    BSB(tmpi, 0xEC); //in al, dx
  else
    BSB(tmpi, 0xED); //in ax/eax, dx
  X86MovRR(tmpi, X86_A, X86_RAX);
  X86Pop(tmpi, X86_RDX);
  X86Pop(tmpi, X86_RAX);
}

// ATOMIC EXCHANGE: xchg [r10], r11 (4D 87 1A; a memory xchg is locked without a prefix), then
// A = the old value. Bytes from x86_64-elf-as.
U0 BSAXchg(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0x4D);
  BSB(tmpi, 0x87);
  BSB(tmpi, 0x1A);
  X86MovRR(tmpi, X86_A, X86_B);
}

// LOCKED BIT OP: the host's LockBitOpDword on r10 (field) / r11 (bit), rcx borrowed and put
// back. lock bt{s,r,c} on the aligned dword holding byte field+(bit>>3), at bit
// (addr&3)*8+(bit&7); setc + movzx make the old bit exactly 0 or 1. Bytes from x86_64-elf-as.
U0 BSALockBit(CIntermediateCode *tmpi, I64 op)
{
  //push rcx; mov rcx,r11; sar rcx,3; add r10,rcx; and r11d,7; mov ecx,r10d; and ecx,3;
  //shl ecx,3; add r11d,ecx; and r10,-4; lock (REX.RB) 0F
  BSW32(tmpi, 0xD9894C51);
  BSW32(tmpi, 0x03F9C148);
  BSW32(tmpi, 0x41CA0149);
  BSW32(tmpi, 0x4407E383);
  BSW32(tmpi, 0xE183D189);
  BSW32(tmpi, 0x03E1C103);
  BSW32(tmpi, 0x49CB0141);
  BSW32(tmpi, 0xF0FCE283);
  BSB(tmpi, 0x45);
  BSB(tmpi, 0x0F);
  if (op == 0)
    BSB(tmpi, 0xAB); //bts
  else if (op == 1)
    BSB(tmpi, 0xB3); //btr
  else
    BSB(tmpi, 0xBB); //btc
  BSB(tmpi, 0x1A); //[r10], r11d
  BSB(tmpi, 0x41); //setc r10b
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0x92);
  BSB(tmpi, 0xC2);
  BSB(tmpi, 0x45); //movzx r10d, r10b
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0xB6);
  BSB(tmpi, 0xD2);
  BSB(tmpi, 0x59); //pop rcx
}

// SYSTEM OPS (BSSysOp). Bytes from x86_64-elf-as.
U0 BSAGetFlags(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0x9C); //pushfq
  X86Pop(tmpi, X86_A);
}

U0 BSASetFlags(CIntermediateCode *tmpi)
{
  X86Push(tmpi, X86_A);
  BSB(tmpi, 0x9D); //popfq
}

U0 BSAInvlPg(CIntermediateCode *tmpi)
{
  BSW32(tmpi, 0x3A010F41); //invlpg [r10]
}

U0 BSATrap(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0xCC); //int3
}

U0 BSAHlt(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0xF4);
}

U0 BSAPause(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0xF3); //pause
  BSB(tmpi, 0x90);
}

// THE STACK POINTER, for try/throw only (BackStk.HC BSTry): A = rsp, rsp = A.
U0 BSAGetSp(CIntermediateCode *tmpi)
{
  X86MovRR(tmpi, X86_A, X86_RSP);
}

U0 BSASetSp(CIntermediateCode *tmpi)
{
  X86MovRR(tmpi, X86_RSP, X86_A);
}

U0 BSASetFp(CIntermediateCode *tmpi)
{
  X86MovRR(tmpi, X86_RBP, X86_A);
}

U0 BSAIrq(CIntermediateCode *tmpi, Bool on)
{
  //sti / cli
  if (on)
    BSB(tmpi, 0xFB);
  else
    BSB(tmpi, 0xFA);
}

U0 BSAGetTsc(CIntermediateCode *tmpi)
{
  //rdtsc; shl rdx,32; or rax,rdx; mov A,rax -- rax and rdx saved around it, as BSAPortOut
  X86Push(tmpi, X86_RAX);
  X86Push(tmpi, X86_RDX);
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0x31);
  BSB(tmpi, 0x48);
  BSB(tmpi, 0xC1);
  BSB(tmpi, 0xE2);
  BSB(tmpi, 0x20);
  BSB(tmpi, 0x48);
  BSB(tmpi, 0x09);
  BSB(tmpi, 0xD0);
  X86MovRR(tmpi, X86_A, X86_RAX);
  X86Pop(tmpi, X86_RDX);
  X86Pop(tmpi, X86_RAX);
}

U0 BSAPortOut(CIntermediateCode *tmpi, I64 bits)
{
  X86Push(tmpi, X86_RAX);
  X86Push(tmpi, X86_RDX);
  X86MovRR(tmpi, X86_RDX, X86_A);
  X86MovRR(tmpi, X86_RAX, X86_B);
  if (bits == 16)
    BSB(tmpi, 0x66);
  if (bits == 8)
    BSB(tmpi, 0xEE); //out dx, al
  else
    BSB(tmpi, 0xEF); //out dx, ax/eax
  X86Pop(tmpi, X86_RDX);
  X86Pop(tmpi, X86_RAX);
}

U0 X86AluAB(CIntermediateCode *tmpi, I64 opc)
{
  //A = A op B, the "op r/m64, r64" form (01 add, 29 sub, 21 and, 09 or, 31 xor, 39 cmp, 85 test).
  X86Rex(tmpi, 1, X86_B, X86_A);
  BSB(tmpi, opc);
  X86ModRR(tmpi, X86_B, X86_A);
}

U0 X86Shift(CIntermediateCode *tmpi, I64 ext)
{
  //A shifted by B's low byte: rcx (P) is borrowed for the count and put back.
  X86Push(tmpi, X86_RCX);
  X86MovRR(tmpi, X86_RCX, X86_B);
  X86Rex(tmpi, 1, 0, X86_A);
  BSB(tmpi, 0xD3);
  X86ModRR(tmpi, ext, X86_A);
  X86Pop(tmpi, X86_RCX);
}

U0 X86Div(CIntermediateCode *tmpi, Bool uns, Bool rem)
{
  //rdx:rax / B, with rax and rdx (logical r0 and a call register) saved around it.
  X86Push(tmpi, X86_RAX);
  X86Push(tmpi, X86_RDX);
  X86MovRR(tmpi, X86_RAX, X86_A);
  if (uns) {
    // xor edx, edx
    BSB(tmpi, 0x31);
    BSB(tmpi, 0xD2);
  } else {
    // cqo
    BSB(tmpi, 0x48);
    BSB(tmpi, 0x99);
  }
  X86Rex(tmpi, 1, 0, X86_B);
  BSB(tmpi, 0xF7);
  if (uns)
    X86ModRR(tmpi, 6, X86_B);
  else
    X86ModRR(tmpi, 7, X86_B);
  if (rem)
    X86MovRR(tmpi, X86_A, X86_RDX);
  else
    X86MovRR(tmpi, X86_A, X86_RAX);
  X86Pop(tmpi, X86_RDX);
  X86Pop(tmpi, X86_RAX);
}

U0 BSAOp(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_ADD :
    X86AluAB(tmpi, 0x01);
    break;
    case BS_SUB :
    X86AluAB(tmpi, 0x29);
    break;
    case BS_AND :
    X86AluAB(tmpi, 0x21);
    break;
    case BS_OR :
    X86AluAB(tmpi, 0x09);
    break;
    case BS_XOR :
    X86AluAB(tmpi, 0x31);
    break;
    case BS_MUL :
    // imul r10, r11
    X86Rex(tmpi, 1, X86_A, X86_B);
    BSB(tmpi, 0x0F);
    BSB(tmpi, 0xAF);
    X86ModRR(tmpi, X86_A, X86_B);
    break;
    case BS_SHL :
    X86Shift(tmpi, 4);
    break;
    case BS_SHR :
    X86Shift(tmpi, 5);
    break;
    case BS_SAR :
    X86Shift(tmpi, 7);
    break;
    case BS_DIV :
    X86Div(tmpi, FALSE, FALSE);
    break;
    case BS_UDIV :
    X86Div(tmpi, TRUE, FALSE);
    break;
    case BS_MOD :
    X86Div(tmpi, FALSE, TRUE);
    break;
    case BS_UMOD :
    X86Div(tmpi, TRUE, TRUE);
    break;
    default:
    BSRefuse(tmpi, "bad BSAOp");
  }
}

I64 X86Cc(CIntermediateCode *tmpi, I64 cond)
{
  //The x86 condition code for a BS_ condition after cmp A, B (or test).
  switch (cond) {
    case BS_EQ :
    case BS_EQ + BS_UNS :
    case BS_Z :
    case BS_ANDZ :
    return 0x4;
    case BS_NE :
    case BS_NE + BS_UNS :
    case BS_NZ :
    case BS_ANDNZ :
    return 0x5;
    case BS_LT :
    return 0xC;
    case BS_GT :
    return 0xF;
    case BS_LE :
    return 0xE;
    case BS_GE :
    return 0xD;
    case BS_LT + BS_UNS :
    return 0x2;
    case BS_GT + BS_UNS :
    return 0x7;
    case BS_LE + BS_UNS :
    return 0x6;
    case BS_GE + BS_UNS :
    return 0x3;
  }
  BSRefuse(tmpi, "bad condition");
  return 0;
}

U0 X86SetA(CIntermediateCode *tmpi, I64 cc)
{
  //A = the flag as 0/1: setcc r10b; movzx r10, r10b
  X86Rex(tmpi, 0, 0, X86_A);
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0x90 + cc);
  X86ModRR(tmpi, 0, X86_A);
  X86Rex(tmpi, 1, X86_A, X86_A);
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0xB6);
  X86ModRR(tmpi, X86_A, X86_A);
}

U0 X86TestA(CIntermediateCode *tmpi)
{
  //test r10, r10
  X86Rex(tmpi, 1, X86_A, X86_A);
  BSB(tmpi, 0x85);
  X86ModRR(tmpi, X86_A, X86_A);
}

U0 BSACmpSet(CIntermediateCode *tmpi, I64 cond)
{
  X86AluAB(tmpi, 0x39);
  X86SetA(tmpi, X86Cc(tmpi, cond));
}

U0 BSAUnary(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_NEG :
    X86Rex(tmpi, 1, 0, X86_A);
    BSB(tmpi, 0xF7);
    X86ModRR(tmpi, 3, X86_A);
    break;
    case BS_COM :
    X86Rex(tmpi, 1, 0, X86_A);
    BSB(tmpi, 0xF7);
    X86ModRR(tmpi, 2, X86_A);
    break;
    case BS_NOT :
    X86TestA(tmpi);
    X86SetA(tmpi, 0x4);
    break;
    case BS_BOOL :
    X86TestA(tmpi);
    X86SetA(tmpi, 0x5);
    break;
    default:
    BSRefuse(tmpi, "bad BSAUnary");
  }
}
// FLOATING POINT. A and B hold F64 bit patterns; xmm0 = A, xmm1 = B, xmm2 a scratch. No
// logical register lives in an xmm register (the host back end passes F64 in integer
// registers too), so these need saving by nobody. Encodings checked with x86_64-elf-as.
U0 X86Sse(CIntermediateCode *tmpi, I64 pfx, I64 rex, I64 op, I64 modrm)
{
  //pfx [REX] 0F op modrm; rex 0 means none.
  BSB(tmpi, pfx);
  if (rex)
    BSB(tmpi, rex);
  BSB(tmpi, 0x0F);
  BSB(tmpi, op);
  BSB(tmpi, modrm);
}

U0 X86ToXmm(CIntermediateCode *tmpi, I64 xmm, I64 gpr)
{
  //movq xmm, gpr (66 REX.W 0F 6E)
  X86Sse(tmpi, 0x66, 0x48 | (gpr >> 3), 0x6E, 0xC0 | (xmm << 3) | (gpr & 7));
}

U0 X86FromXmm(CIntermediateCode *tmpi, I64 gpr, I64 xmm)
{
  //movq gpr, xmm (66 REX.W 0F 7E)
  X86Sse(tmpi, 0x66, 0x48 | (gpr >> 3), 0x7E, 0xC0 | (xmm << 3) | (gpr & 7));
}

U0 X86Sd(CIntermediateCode *tmpi, I64 op, I64 dst, I64 src)
{
  //addsd 58, mulsd 59, subsd 5C, divsd 5E: xmm dst = dst op src
  X86Sse(tmpi, 0xF2, 0, op, 0xC0 | (dst << 3) | src);
}

U0 X86Cvtsi2sd(CIntermediateCode *tmpi, I64 xmm, I64 gpr)
{
  X86Sse(tmpi, 0xF2, 0x48 | (gpr >> 3), 0x2A, 0xC0 | (xmm << 3) | (gpr & 7));
}

U0 X86Cvttsd2si(CIntermediateCode *tmpi, I64 gpr, I64 xmm)
{
  X86Sse(tmpi, 0xF2, 0x48 | ((gpr >> 3) << 2), 0x2C, 0xC0 | ((gpr & 7) << 3) | xmm);
}

U0 BSAFOp(CIntermediateCode *tmpi, I64 op)
{
  X86ToXmm(tmpi, 0, X86_A);
  X86ToXmm(tmpi, 1, X86_B);
  switch (op) {
    case BS_FADD :
    X86Sd(tmpi, 0x58, 0, 1);
    break;
    case BS_FSUB :
    X86Sd(tmpi, 0x5C, 0, 1);
    break;
    case BS_FMUL :
    X86Sd(tmpi, 0x59, 0, 1);
    break;
    case BS_FDIV :
    X86Sd(tmpi, 0x5E, 0, 1);
    break;
    case BS_FMOD :
    // xmm2 = a/b, truncated through a signed i64 (A is free: a is in xmm0), *b; a - that.
    X86ToXmm(tmpi, 2, X86_A);
    X86Sd(tmpi, 0x5E, 2, 1);
    X86Cvttsd2si(tmpi, X86_A, 2);
    X86Cvtsi2sd(tmpi, 2, X86_A);
    X86Sd(tmpi, 0x59, 2, 1);
    X86Sd(tmpi, 0x5C, 0, 2);
    break;
    default:
    BSRefuse(tmpi, "bad BSAFOp");
  }
  X86FromXmm(tmpi, X86_A, 0);
}

U0 BSAFCmpSet(CIntermediateCode *tmpi, I64 cond)
{
  //A = (A cond B) as 0/1, IEEE: every relation but != is false on a NaN. cmpsd's predicates
  //are lt 1, le 2, eq 0, neq-unordered 4; > and >= are < and <= with the operands swapped.
  I64 dst = 0, src = 1, pred;
  X86ToXmm(tmpi, 0, X86_A);
  X86ToXmm(tmpi, 1, X86_B);
  switch (cond) {
    case BS_LT :
    pred = 1;
    break;
    case BS_LE :
    pred = 2;
    break;
    case BS_GT :
    pred = 1;
    dst = 1;
    src = 0;
    break;
    case BS_GE :
    pred = 2;
    dst = 1;
    src = 0;
    break;
    case BS_EQ :
    pred = 0;
    break;
    case BS_NE :
    pred = 4;
    break;
    default:
    BSRefuse(tmpi, "bad F64 condition");
  }
  X86Sse(tmpi, 0xF2, 0, 0xC2, 0xC0 | (dst << 3) | src);
  BSB(tmpi, pred);
  X86FromXmm(tmpi, X86_A, dst);
  // and r10, 1 (REX.W 81 /4 imm32)
  X86Rex(tmpi, 1, 0, X86_A);
  BSB(tmpi, 0x81);
  X86ModRR(tmpi, 4, X86_A);
  BSW32(tmpi, 1);
}

U0 BSACvt(CIntermediateCode *tmpi, I64 which, Bool to_f64)
{
  //which = ToF64(which) (signed) or ToI64(which) (truncated toward zero), in place.
  I64 r = X86Phys(tmpi, which);
  if (to_f64) {
    X86Cvtsi2sd(tmpi, 0, r);
    X86FromXmm(tmpi, r, 0);
  } else {
    X86ToXmm(tmpi, 0, r);
    X86Cvttsd2si(tmpi, r, 0);
  }
}

U0 BSABr(CIntermediateCode *tmpi, I64 cond, I64 rip, I64 target)
{
  //Compare (or test), then jcc rel32 to the buffer offset target.
  if (cond == BS_Z || cond == BS_NZ)
    X86TestA(tmpi);
  else if (cond == BS_ANDZ || cond == BS_ANDNZ)
    X86AluAB(tmpi, 0x85);
  else
    X86AluAB(tmpi, 0x39);
  BSB(tmpi, 0x0F);
  BSB(tmpi, 0x80 + X86Cc(tmpi, cond));
  BSW32(tmpi, target - (rip + tmpi->ic_cnt + 4));
}

U0 BSAJmp(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  BSB(tmpi, 0xE9);
  BSW32(tmpi, target - (rip + tmpi->ic_cnt + 4));
}

U0 BSAJmpA(CIntermediateCode *tmpi)
{
  //jmp A (FF /4)
  X86Rex(tmpi, 0, 0, X86_A);
  BSB(tmpi, 0xFF);
  X86ModRR(tmpi, 4, X86_A);
}

U0 BSALeaPc(CIntermediateCode *tmpi, I64 which, I64 rip, I64 target)
{
  //lea dst, [rip+rel32]
  I64 dst = X86Phys(tmpi, which);
  X86Rex(tmpi, 1, dst, 0);
  BSB(tmpi, 0x8D);
  BSB(tmpi, 0x05 | ((dst & 7) << 3));
  BSW32(tmpi, target - (rip + tmpi->ic_cnt + 4));
}

U0 X86AddRsp(CIntermediateCode *tmpi, I64 bytes)
{
  //add rsp, imm32 (a negative imm is a sub)
  BSB(tmpi, 0x48);
  BSB(tmpi, 0x81);
  BSB(tmpi, 0xC4);
  BSW32(tmpi, bytes);
}

U0 BSAAddSp(CIntermediateCode *tmpi, I64 bytes)
{
  //The front end counts 8 bytes a slot, which is x86's own slot.
  X86AddRsp(tmpi, bytes);
}
I64 x86_arg_regs[6] = {X86_RDI, X86_RSI, X86_RDX, X86_RCX, X86_R8, X86_R9};
U0 X86RspOp(CIntermediateCode *tmpi, I64 rex, I64 op, I64 r, I64 disp)
{
  //[rsp+disp] with the short disp8 form when it fits: an IC body has 131 bytes.
  if (rex)
    X86Rex(tmpi, 1, r, X86_RSP);
  BSB(tmpi, op);
  if (disp >= -128 && disp < 128) {
    BSB(tmpi, 0x44 | ((r & 7) << 3));
    BSB(tmpi, 0x24);
    BSB(tmpi, disp);
  } else
    X86ModMem(tmpi, r, X86_RSP, disp);
}

U0 X86CallVaWide(CIntermediateCode *tmpi, I64 va_slot)
{
  //A varargs call with more wire arguments (the fixed ones, argc, argv) than registers. The
  //host passes them as any other call: 0-5 in registers, 6 and up at [rsp], [rsp+8].. at the
  //call, and the caller pops them. Those k words are pushed below the slots, last first, so
  //the slots (and the values argv points at) stay put. r10 holds the target; r11 is free.
  I64 i, j = 0, k = va_slot + 2 - 6;
  // lea r11, [rsp+8*(va_slot+1)] (argv, the inline values after argc); push r11
  X86RspOp(tmpi, 1, 0x8D, X86_R11, (va_slot + 1) * 8);
  X86Push(tmpi, X86_R11);
  j++;
  for (i = va_slot; i >= 6; i--) {
    // push qword [rsp+d]
    X86RspOp(tmpi, 0, 0xFF, 6, (i + j) * 8);
    j++;
  }
  for (i = 0; i < 6; i++)
    X86RspOp(tmpi, 1, 0x8B, x86_arg_regs[i], (i + k) * 8);
  // call r10
  X86Rex(tmpi, 0, 0, X86_R10);
  BSB(tmpi, 0xFF);
  X86ModRR(tmpi, 2, X86_R10);
  X86AddRsp(tmpi, k * 8);
}

U0 BSACall(CIntermediateCode *tmpi, I64 target, I64 n, I64 va_slot, I64 how)
{
  //Slot i ([rsp+8i]) is argument i. A varargs callee gets the fixed arguments and argc in
  //registers, then argv = the address of the inline values that follow them. The target goes
  //to r10 first (no argument register): BS_CALL_SLOT reads slot n before rsp moves.
  I64 i, regs = n;
  if (how == BS_CALL_SLOT)
    X86Load(tmpi, X86_R10, RT_I64, X86_RSP, n * 8);
  else {
    // movabs r10, target (BS_CALL_MEM: then mov r10, [r10])
    X86MovImm(tmpi, X86_R10, target);
    if (how == BS_CALL_MEM)
      X86Load(tmpi, X86_R10, RT_I64, X86_R10, 0);
  }
  if (va_slot >= 0) {
    regs = va_slot + 1;
    if (regs + 1 > 6) {
      X86CallVaWide(tmpi, va_slot);
      return;
    }
  } else if (regs > 6)
    regs = 6;
  for (i = 0; i < regs; i++)
    X86Load(tmpi, x86_arg_regs[i], RT_I64, X86_RSP, i * 8);
  if (va_slot >= 0) {
    // lea reg, [rsp+8*(va_slot+1)]
    X86Rex(tmpi, 1, x86_arg_regs[regs], X86_RSP);
    BSB(tmpi, 0x8D);
    X86ModMem(tmpi, x86_arg_regs[regs], X86_RSP, regs * 8);
  }
  if (regs)
    X86AddRsp(tmpi, regs * 8);
  // call r10
  X86Rex(tmpi, 0, 0, X86_R10);
  BSB(tmpi, 0xFF);
  X86ModRR(tmpi, 2, X86_R10);
  if (regs)
    X86AddRsp(tmpi, -regs * 8);
}

I64 X86Frame(I64 frame)
{
  //Locals, rounded to 16, plus 16 for the saved rbx (and alignment).
  return ((frame + 15) & ~15) + 16;
}

U0 BSAEnter(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  I64 i, regs = nargs, f = X86Frame(frame);
  if (regs > 6)
    regs = 6;
  X86Pop(tmpi, X86_R10);
  for (i = regs - 1; i >= 0; i--)
    X86Push(tmpi, x86_arg_regs[i]);
  X86Push(tmpi, X86_R10);
  X86Push(tmpi, X86_RBP);
  X86MovRR(tmpi, X86_RBP, X86_RSP);
  X86AddRsp(tmpi, -f);
  X86Store(tmpi, X86_RBX, RT_I64, X86_RSP, 0);
}

U0 BSALeave(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  I64 regs = nargs, f = X86Frame(frame);
  if (regs > 6)
    regs = 6;
  X86Load(tmpi, X86_RBX, RT_I64, X86_RBP, -f);
  X86MovRR(tmpi, X86_RSP, X86_RBP);
  X86Pop(tmpi, X86_RBP);
  X86Pop(tmpi, X86_R10);
  X86AddRsp(tmpi, regs * 8);
  X86Push(tmpi, X86_R10);
  BSB(tmpi, 0xC3);
}

U0 X86EnterVaWide(CIntermediateCode *tmpi, I64 n, I64 f)
{
  //BSAEnterVa when argv (and maybe argc and the last fixed ones) came on the stack: wire
  //argument i >= 6 is at [rax+8(i-6)] once the return address is popped and rax is the entry
  //rsp. Every argument register may be live, so argc and argv are read as memory operands.
  I64 i;
  X86Pop(tmpi, X86_R10);
  X86MovRR(tmpi, X86_RAX, X86_RSP);
  // r11 = argv + argc*8
  if (n < 6)
    X86MovRR(tmpi, X86_R11, x86_arg_regs[n]);
  else
    X86Load(tmpi, X86_R11, RT_I64, X86_RAX, (n - 6) * 8);
  BSB(tmpi, 0x49);
  BSB(tmpi, 0xC1);
  BSB(tmpi, 0xE3);
  BSB(tmpi, 3);
  // add r11, [rax+argv]
  X86Rex(tmpi, 1, X86_R11, X86_RAX);
  BSB(tmpi, 0x03);
  X86ModMem(tmpi, X86_R11, X86_RAX, (n + 1 - 6) * 8);
  // L: cmp r11, [rax+argv] (7); jbe D (2); sub r11, 8 (4); push qword [r11] (3); jmp L (2)
  X86Rex(tmpi, 1, X86_R11, X86_RAX);
  BSB(tmpi, 0x3B);
  X86ModMem(tmpi, X86_R11, X86_RAX, (n + 1 - 6) * 8);
  BSB(tmpi, 0x76);
  BSB(tmpi, 9);
  BSB(tmpi, 0x49);
  BSB(tmpi, 0x83);
  BSB(tmpi, 0xEB);
  BSB(tmpi, 8);
  BSB(tmpi, 0x41);
  BSB(tmpi, 0xFF);
  BSB(tmpi, 0x33);
  BSB(tmpi, 0xEB);
  BSB(tmpi, 0xEE);
  // the fixed arguments and argc, last first: the stack ones by push qword [rax+d]
  for (i = n; i >= 0; i--) {
    if (i < 6)
      X86Push(tmpi, x86_arg_regs[i]);
    else {
      // push qword [rax+d8]
      BSB(tmpi, 0xFF);
      BSB(tmpi, 0x70);
      BSB(tmpi, (i - 6) * 8);
    }
  }
  X86Push(tmpi, X86_R10);
  X86Push(tmpi, X86_RBP);
  X86MovRR(tmpi, X86_RBP, X86_RSP);
  X86AddRsp(tmpi, -f);
  X86Store(tmpi, X86_RBX, RT_I64, X86_RSP, 0);
  X86Store(tmpi, X86_RAX, RT_I64, X86_RSP, 8);
}

U0 BSAEnterVa(CIntermediateCode *tmpi, I64 n, I64 frame)
{
  //A varargs definition: n fixed arguments, then argc and argv (a pointer) in registers. The
  //argc values are copied from argv, last first, so the block above the return address is
  //the fixed arguments, argc, then argv[0..argc-1]: [rbp+16+8i] as the front end expects.
  //The entry rsp (rax: free at entry) is kept at [rbp-f+8] for BSALeaveVa, which cannot
  //size the block from argc (the body may assign it).
  I64 i, f = X86Frame(frame), rc, rv;
  if (n + 2 > 6) {
    X86EnterVaWide(tmpi, n, f);
    return;
  }
  rc = x86_arg_regs[n];
  rv = x86_arg_regs[n + 1];
  X86Pop(tmpi, X86_R10);
  X86MovRR(tmpi, X86_RAX, X86_RSP);
  // r11 = argv + argc*8: mov r11, argc; shl r11, 3; add r11, argv
  X86MovRR(tmpi, X86_R11, rc);
  BSB(tmpi, 0x49);
  BSB(tmpi, 0xC1);
  BSB(tmpi, 0xE3);
  BSB(tmpi, 3);
  X86Rex(tmpi, 1, rv, X86_R11);
  BSB(tmpi, 0x01);
  X86ModRR(tmpi, rv, X86_R11);
  // L: cmp r11, argv; jbe D; sub r11, 8; push qword [r11]; jmp L; D:
  X86Rex(tmpi, 1, rv, X86_R11);
  BSB(tmpi, 0x39);
  X86ModRR(tmpi, rv, X86_R11);
  BSB(tmpi, 0x76);
  BSB(tmpi, 9);
  BSB(tmpi, 0x49);
  BSB(tmpi, 0x83);
  BSB(tmpi, 0xEB);
  BSB(tmpi, 8);
  BSB(tmpi, 0x41);
  BSB(tmpi, 0xFF);
  BSB(tmpi, 0x33);
  BSB(tmpi, 0xEB);
  BSB(tmpi, 0xF2);
  for (i = n; i >= 0; i--)
    X86Push(tmpi, x86_arg_regs[i]);
  X86Push(tmpi, X86_R10);
  X86Push(tmpi, X86_RBP);
  X86MovRR(tmpi, X86_RBP, X86_RSP);
  X86AddRsp(tmpi, -f);
  X86Store(tmpi, X86_RBX, RT_I64, X86_RSP, 0);
  X86Store(tmpi, X86_RAX, RT_I64, X86_RSP, 8);
}

U0 BSALeaveVa(CIntermediateCode *tmpi, I64 frame)
{
  //rsp goes back to the entry rsp BSAEnterVa kept, then the return address is pushed again.
  I64 f = X86Frame(frame);
  X86Load(tmpi, X86_RBX, RT_I64, X86_RBP, -f);
  X86Load(tmpi, X86_R11, RT_I64, X86_RBP, 8 - f);
  X86MovRR(tmpi, X86_RSP, X86_RBP);
  X86Pop(tmpi, X86_RBP);
  X86Pop(tmpi, X86_R10);
  X86MovRR(tmpi, X86_RSP, X86_R11);
  X86Push(tmpi, X86_R10);
  BSB(tmpi, 0xC3);
}

U0 BSARet(CIntermediateCode *tmpi)
{
  BSB(tmpi, 0xC3);
}

U0 BSASubCall(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  //IC_SUB_CALL: call rel32 (a switch's start: block, which IC_RET returns from)
  BSB(tmpi, 0xE8);
  BSW32(tmpi, target - (rip + tmpi->ic_cnt + 4));
}

U0 BSARetFromA(CIntermediateCode *tmpi)
{
  X86MovRR(tmpi, X86_RAX, X86_A);
}

U0 BSAFromRet(CIntermediateCode *tmpi)
{
  X86MovRR(tmpi, X86_A, X86_RAX);
}

U0 BSATrapFill(U8 *buf, I64 size)
{
  //ud2 (0F 0B) everywhere: #UD, vector 6.
  I64 i;
  for (i = 0; i + 1 < size; i += 2) {
    buf[i] = 0x0F;
    buf[i + 1] = 0x0B;
  }
}

U0 BSACodeDone(U8 *buf, I64 size)
{
  //x86 keeps the instruction cache coherent with stores.
  no_warn buf, size;
}
#include "/Compiler/AsmStk_x86_64.HC"
