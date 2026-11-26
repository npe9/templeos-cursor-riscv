// BackStk.HC -- the guest back end for the arms without register variables (x86-64, arm64):
// SELF_HOST_PER_ISA.md 5.3, K5. ISA-NEUTRAL. It is COCCompile's OptPass789A: it lowers each
// intermediate code to machine code through a small set of per-arm PRIMITIVES, which
// Compiler/BackStk_<isa>.HC defines (include that file first). rv64 keeps its own back end
// (OptPass_RV.HC); this one is not a translation of it.
//
// THE MODEL. Three machine registers per arm: A (the accumulator), B (the second operand) and
// P (a pointer kept across a load and a store). A binary IC loads arg2 into B FIRST, then arg1
// into A: arg2 is the later push when both are STK, and a REG arg2 is copied out before A is
// written. The result goes to res. Logical registers (StkRegs.HH: KernelA's numbers) are mapped
// to machine ones by the arm, which refuses a number it has no mapping for.
//
// THE CONVENTION. The front end emits UPSTREAM's: parameters at [frame+16+8i], arguments pushed
// (the first last), the caller pops (IC_ADD_RSP), varargs inline. Host-compiled kernel code
// passes registers. The arm translates at exactly two places: BSAEnter/BSALeave (rebuild the
// upstream layout from the argument registers) and BSACall (load the argument registers from
// the pushed slots). See SELF_HOST_PER_ISA.md, "K5 design".
//
// FIXED SIZE. Every primitive's length depends only on operand KINDS, never on a label or
// address value (branches, calls and PC-relative loads use their longest form). COCCompile
// sizes with buf NULL, then emits; the emit pass must return the size the last sizing pass
// returned, and throws if it does not.
//
// REFUSALS ARE LOUD. An IC (or an operand form) with no lowering prints its name and throws
// 'Compiler'. It never emits nothing.
// The BS_ constants are in StkRegs.HH, which the arm file needs first.
CCmpCtrl *bs_sized_cc = NULL;
I64 bs_sized_size = 0;
U0 BSRefuse(CIntermediateCode *tmpi, U8 *why)
{
  Print("BackStk %s: no lowering for IC %s (%s)\n", BS_ARCH, intermediate_code_table[tmpi->ic_code].name, why);
  throw('Compiler');
}

U0 BSB(CIntermediateCode *tmpi, I64 b)
{
  if (tmpi->ic_cnt >= IC_BODY_SIZE - 1)
    BSRefuse(tmpi, "body longer than IC_BODY_SIZE");
  tmpi->ic_body[tmpi->ic_cnt++] = b;
}

U0 BSW32(CIntermediateCode *tmpi, I64 w)
{
  BSB(tmpi, w & 0xFF);
  BSB(tmpi, (w >> 8) & 0xFF);
  BSB(tmpi, (w >> 16) & 0xFF);
  BSB(tmpi, (w >> 24) & 0xFF);
}

U0 BSW64(CIntermediateCode *tmpi, I64 w)
{
  BSW32(tmpi, w);
  BSW32(tmpi, (w >> 32) & 0xFFFFFFFF);
}

U0 BSLoadArg(CIntermediateCode *tmpi, I64 dst, CICArg *a)
{
  BSALoad(tmpi, dst, a->type, a->reg, a->disp);
}

U0 BSStoreRes(CIntermediateCode *tmpi, I64 src)
{
  //The IC's result, if it has one.
  if (tmpi->res.type & MDG_MASK)
    BSAStore(tmpi, src, tmpi->res.type, tmpi->res.reg, tmpi->res.disp);
}

Bool BSIsF64(CIntermediateCode *tmpi)
{
  //Any floating-point work. K5 lowers none of it yet.
  if (tmpi->ic_flags & (ICF_RES_TO_F64 | ICF_RES_TO_INT | ICF_ARG1_TO_F64 | ICF_ARG1_TO_INT | ICF_ARG2_TO_F64 | ICF_ARG2_TO_INT | ICF_USE_F64))
    return TRUE;
  if (tmpi->ic_class && tmpi->ic_class->raw_type == RT_F64)
    return TRUE;
  return FALSE;
}

Bool BSUns(CIntermediateCode *tmpi)
{
  if (tmpi->ic_flags & ICF_USE_UNSIGNED)
    return TRUE;
  return tmpi->ic_class && tmpi->ic_class->raw_type & RTF_UNSIGNED;
}

U0 BSBinary(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

U0 BSBinaryConst(CIntermediateCode *tmpi, I64 op)
{
  //arg1 op ic_data.
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAImm(tmpi, BS_B, tmpi->ic_data);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

U0 BSCmpSet(CIntermediateCode *tmpi, I64 cond)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  if (BSUns(tmpi))
    cond += BS_UNS;
  BSACmpSet(tmpi, cond);
  BSStoreRes(tmpi, BS_A);
}

U0 BSLogical(CIntermediateCode *tmpi, I64 op)
{
  //&&, ||, ^^ on values already computed: normalise both to 0/1, then combine.
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAUnary(tmpi, BS_BOOL);
  BSASwapAB(tmpi);
  BSAUnary(tmpi, BS_BOOL);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

U0 BSUnaryIC(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAUnary(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

I64 BSLocType(CIntermediateCode *tmpi)
{
  //The width of an assignment's target: arg1_type_pointed_to, by value or through a pointer.
  I64 pt = tmpi->arg1_type_pointed_to;
  if (!pt)
    pt = RT_I64;
  return pt;
}

U0 BSLocLoad(CIntermediateCode *tmpi, I64 dst)
{
  //dst = the target's current value. Through a pointer, the pointer is already in P.
  if (tmpi->ic_flags & ICF_BY_VAL)
    BSALoad(tmpi, dst, (tmpi->arg1.type & MDG_MASK) + BSLocType(tmpi), tmpi->arg1.reg, tmpi->arg1.disp);
  else
    BSALoadThru(tmpi, dst, BS_P, BSLocType(tmpi));
}

U0 BSLocStore(CIntermediateCode *tmpi, I64 src)
{
  if (tmpi->ic_flags & ICF_BY_VAL)
    BSAStore(tmpi, src, (tmpi->arg1.type & MDG_MASK) + BSLocType(tmpi), tmpi->arg1.reg, tmpi->arg1.disp);
  else
    BSAStoreThru(tmpi, BS_P, src, BSLocType(tmpi));
}

U0 BSLocPtr(CIntermediateCode *tmpi)
{
  //Through a pointer: P = arg1 (the pointer value). By value there is nothing to do.
  if (!(tmpi->ic_flags & ICF_BY_VAL))
    BSLoadArg(tmpi, BS_P, &tmpi->arg1);
}

U0 BSAssign(CIntermediateCode *tmpi)
{
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSLocPtr(tmpi);
  BSLocStore(tmpi, BS_A);
  BSStoreRes(tmpi, BS_A);
}

U0 BSArithEqu(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLocPtr(tmpi);
  BSLocLoad(tmpi, BS_A);
  BSAOp(tmpi, op);
  BSLocStore(tmpi, BS_A);
  BSStoreRes(tmpi, BS_A);
}

U0 BSIncDec(CIntermediateCode *tmpi, I64 sign, Bool post)
{
  //++/--. A pointer steps by its pointee's size, as on rv64 (BackA_RV ICPostIncDec).
  CHashClass *tmpc = tmpi->ic_class;
  I64 step = sign;
  if (tmpc && tmpc->ptr_stars_cnt && (tmpc - 1)->size != 1)
    step = (tmpc - 1)->size *sign;
  BSLocPtr(tmpi);
  BSLocLoad(tmpi, BS_A);
  BSAImm(tmpi, BS_B, step);
  BSAOp(tmpi, BS_ADD);
  BSLocStore(tmpi, BS_A);
  if (post)
    BSAOp(tmpi, BS_SUB);
  BSStoreRes(tmpi, BS_A);
}

U0 BSDeref(CIntermediateCode *tmpi)
{
  I64 pt = tmpi->arg1_type_pointed_to;
  if (!pt)
    pt = tmpi->res.type & 0xFF;
  BSLoadArg(tmpi, BS_P, &tmpi->arg1);
  BSALoadThru(tmpi, BS_A, BS_P, pt);
  BSStoreRes(tmpi, BS_A);
}

I64 BSLabelAddr(CIntermediateCode *tmpi)
{
  CCodeMisc *lb = tmpi->ic_data;
  if (!lb || lb->addr == INVALID_PTR)
    return 0;
  return lb->addr;
}

I64 BSMiscAddr(CCodeMisc *cm)
{
  if (!cm || cm->addr == INVALID_PTR)
    return 0;
  return cm->addr;
}

U0 BSSwitch(CIntermediateCode *tmpi, I64 rip, Bool nobound)
{
  //arg1 = value - lo, arg2 = the range (PrsSwitch). Out of range (unsigned) goes to dft;
  //then a jump through the CMT_JMP_TABLE, which holds 8-byte offsets FROM THE TABLE (so the
  //code is position-independent), emitted after the code by OptPass789A.
  CCodeMisc *jt = tmpi->ic_data;
  if (nobound)
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  else {
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSABr(tmpi, BS_GE + BS_UNS, rip, BSMiscAddr(jt->dft));
  }
  BSAImm(tmpi, BS_B, 3);
  BSAOp(tmpi, BS_SHL);
  BSALeaPc(tmpi, BS_B, rip, BSMiscAddr(jt));
  BSAOp(tmpi, BS_ADD);
  BSALoadThru(tmpi, BS_B, BS_A, RT_I64);
  BSALeaPc(tmpi, BS_A, rip, BSMiscAddr(jt));
  BSAOp(tmpi, BS_ADD);
  BSAJmpA(tmpi);
}

U0 BSBranch(CIntermediateCode *tmpi, I64 cond, I64 rip, Bool two)
{
  if (cond < BS_Z) {
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    if (BSUns(tmpi))
      cond += BS_UNS;
  } else if (cond >= BS_ANDZ) {
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  } else
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSABr(tmpi, cond, rip, BSLabelAddr(tmpi));
  // The *2 forms (chained compares, 1<i<j) leave arg2 in res on the fall-through path.
  if (two && tmpi->res.type & MDG_MASK)
    BSAStore(tmpi, BS_B, tmpi->res.type, tmpi->res.reg, tmpi->res.disp);
}

CIntermediateCode *BSCallStart(CIntermediateCode *tmpi)
{
  //The CALL_START that opens this call, skipping nested calls.
  I64 depth = 0;
  CIntermediateCode *t = tmpi->last;
  while (t && t->ic_code) {
    if (t->ic_code == IC_CALL_END || t->ic_code == IC_CALL_END2)
      depth++;
    else if (t->ic_code == IC_CALL_START) {
      if (!depth)
        return t;
      depth--;
    }
    t = t->last;
  }
  return NULL;
}

U0 BSCall(CIntermediateCode *tmpi)
{
  //Count the pushed arguments at this call's depth (a nested call's CALL_END with a pushed
  //result counts once), and find the varargs argc push, which PrsFunCall marks.
  CIntermediateCode *start = BSCallStart(tmpi);
  CIntermediateCode *t;
  I64 depth = 0, n = 0, argc_at = -1, va_slot = -1;
  if (!start)
    BSRefuse(tmpi, "no CALL_START");
  t = start->next;
  while (t != tmpi) {
    if (t->ic_code == IC_CALL_START)
      depth++;
    else if (t->ic_code == IC_CALL_END || t->ic_code == IC_CALL_END2) {
      depth--;
      if (!depth && t->ic_flags & ICF_PUSH_RES)
        n++;
    } else if (!depth && t->ic_code > IC_NOP2 && t->ic_flags & ICF_PUSH_RES) {
      if (t->ic_flags & ICF_RV_VA_ARGC)
        argc_at = n;
      n++;
    }
    t = t->next;
  }
  // Pushed in reverse, so push k lands in slot n-1-k ([sp] is slot 0, the first argument).
  if (argc_at >= 0)
    va_slot = n - 1 - argc_at;
  // The caller's ADD_RSP must pop exactly what was counted.
  t = tmpi->next;
  if (n && !(t && (t->ic_code == IC_ADD_RSP || t->ic_code == IC_ADD_RSP1) && t->ic_data == n * 8))
    BSRefuse(tmpi, "argument count disagrees with ADD_RSP");
  BSACall(tmpi, tmpi->ic_data, n, va_slot);
}

U0 BSEnterLeave(CCmpCtrl *cc, CIntermediateCode *tmpi, Bool enter)
{
  CHashFun *fun = cc->htc.fun;
  I64 frame = tmpi->ic_data, nargs = 0;
  if (frame < 0)
    frame = -frame;
  if (fun) {
    if (Bt(&fun->flags, Ff_DOT_DOT_DOT))
      BSRefuse(tmpi, "a varargs function definition");
    nargs = fun->arg_cnt;
  }
  if (enter)
    BSAEnter(tmpi, nargs, frame);
  else
    BSALeave(tmpi, nargs, frame);
}

U0 ICToStk(CCmpCtrl *cc, CIntermediateCode *tmpi, I64 rip)
{
  CCodeMisc *lb;
  I64 code = tmpi->ic_code, i;
  tmpi->ic_cnt = 0;
  if (BSIsF64(tmpi))
    switch (code) {
      case IC_NOP1 :
      case IC_NOP2 :
      case IC_LABEL :
      case IC_END :
      case IC_END_EXP :
      case IC_CALL_END2 :
      case IC_RETURN_VAL2 :
      case IC_RET :
      case IC_ENTER :
      case IC_LEAVE :
      break;
      default:
      BSRefuse(tmpi, "floating point");
    }
  switch (code) {
    case IC_NOP1 :
    case IC_NOP2 :
    case IC_END :
    case IC_END_EXP :
    case IC_CALL_END2 :
    case IC_HOLYC_TYPECAST :
    break;
    case IC_LABEL :
    lb = tmpi->ic_data;
    lb->addr = rip;
    break;
    //IC_ADDR's arg1 already holds the address (upstream lowers it as IC_MOV too).
    case IC_ADDR :
    case IC_MOV :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_LEA :
    // The address of a DISP operand (a local array, a member).
    if ((tmpi->arg1.type & MDG_MASK) != MDF_DISP)
      BSRefuse(tmpi, "LEA of a non-DISP operand");
    BSALea(tmpi, BS_A, tmpi->arg1.reg, tmpi->arg1.disp);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_IMM_I64 :
    //IC_ABS_ADDR: a global's address (&g). Under JIT, ic_data is the absolute address.
    case IC_ABS_ADDR :
    BSAImm(tmpi, BS_A, tmpi->ic_data);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_STR_CONST :
    BSALeaPc(tmpi, BS_A, rip, BSLabelAddr(tmpi));
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_ADD :
    BSBinary(tmpi, BS_ADD);
    break;
    case IC_SUB :
    BSBinary(tmpi, BS_SUB);
    break;
    case IC_MUL :
    BSBinary(tmpi, BS_MUL);
    break;
    case IC_DIV :
    if (BSUns(tmpi))
      BSBinary(tmpi, BS_UDIV);
    else
      BSBinary(tmpi, BS_DIV);
    break;
    case IC_MOD :
    if (BSUns(tmpi))
      BSBinary(tmpi, BS_UMOD);
    else
      BSBinary(tmpi, BS_MOD);
    break;
    case IC_AND :
    BSBinary(tmpi, BS_AND);
    break;
    case IC_OR :
    BSBinary(tmpi, BS_OR);
    break;
    case IC_XOR :
    BSBinary(tmpi, BS_XOR);
    break;
    case IC_SHL :
    BSBinary(tmpi, BS_SHL);
    break;
    case IC_SHR :
    if (BSUns(tmpi))
      BSBinary(tmpi, BS_SHR);
    else
      BSBinary(tmpi, BS_SAR);
    break;
    case IC_ADD_CONST :
    BSBinaryConst(tmpi, BS_ADD);
    break;
    case IC_SUB_CONST :
    BSBinaryConst(tmpi, BS_SUB);
    break;
    case IC_SHL_CONST :
    BSBinaryConst(tmpi, BS_SHL);
    break;
    case IC_SHR_CONST :
    if (BSUns(tmpi))
      BSBinaryConst(tmpi, BS_SHR);
    else
      BSBinaryConst(tmpi, BS_SAR);
    break;
    case IC_UNARY_MINUS :
    BSUnaryIC(tmpi, BS_NEG);
    break;
    case IC_COM :
    BSUnaryIC(tmpi, BS_COM);
    break;
    case IC_NOT :
    BSUnaryIC(tmpi, BS_NOT);
    break;
    case IC_TO_BOOL :
    BSUnaryIC(tmpi, BS_BOOL);
    break;
    case IC_EQU_EQU :
    BSCmpSet(tmpi, BS_EQ);
    break;
    case IC_NOT_EQU :
    BSCmpSet(tmpi, BS_NE);
    break;
    case IC_LESS :
    BSCmpSet(tmpi, BS_LT);
    break;
    case IC_GREATER :
    BSCmpSet(tmpi, BS_GT);
    break;
    case IC_LESS_EQU :
    BSCmpSet(tmpi, BS_LE);
    break;
    case IC_GREATER_EQU :
    BSCmpSet(tmpi, BS_GE);
    break;
    case IC_AND_AND :
    BSLogical(tmpi, BS_AND);
    break;
    case IC_OR_OR :
    BSLogical(tmpi, BS_OR);
    break;
    case IC_XOR_XOR :
    BSLogical(tmpi, BS_XOR);
    break;
    case IC_ASSIGN :
    BSAssign(tmpi);
    break;
    case IC_ADD_EQU :
    BSArithEqu(tmpi, BS_ADD);
    break;
    case IC_SUB_EQU :
    BSArithEqu(tmpi, BS_SUB);
    break;
    case IC_MUL_EQU :
    BSArithEqu(tmpi, BS_MUL);
    break;
    case IC_DIV_EQU :
    if (BSUns(tmpi))
      BSArithEqu(tmpi, BS_UDIV);
    else
      BSArithEqu(tmpi, BS_DIV);
    break;
    case IC_MOD_EQU :
    if (BSUns(tmpi))
      BSArithEqu(tmpi, BS_UMOD);
    else
      BSArithEqu(tmpi, BS_MOD);
    break;
    case IC_AND_EQU :
    BSArithEqu(tmpi, BS_AND);
    break;
    case IC_OR_EQU :
    BSArithEqu(tmpi, BS_OR);
    break;
    case IC_XOR_EQU :
    BSArithEqu(tmpi, BS_XOR);
    break;
    case IC_SHL_EQU :
    BSArithEqu(tmpi, BS_SHL);
    break;
    case IC_SHR_EQU :
    if (BSUns(tmpi))
      BSArithEqu(tmpi, BS_SHR);
    else
      BSArithEqu(tmpi, BS_SAR);
    break;
    case IC__PP :
    BSIncDec(tmpi, 1, TRUE);
    break;
    case IC__MM :
    BSIncDec(tmpi, -1, TRUE);
    break;
    case IC_PP_ :
    BSIncDec(tmpi, 1, FALSE);
    break;
    case IC_MM_ :
    BSIncDec(tmpi, -1, FALSE);
    break;
    case IC_DEREF :
    BSDeref(tmpi);
    break;
    case IC_BR_ZERO :
    BSBranch(tmpi, BS_Z, rip, FALSE);
    break;
    case IC_BR_NOT_ZERO :
    BSBranch(tmpi, BS_NZ, rip, FALSE);
    break;
    case IC_BR_AND_ZERO :
    BSBranch(tmpi, BS_ANDZ, rip, FALSE);
    break;
    case IC_BR_AND_NOT_ZERO :
    BSBranch(tmpi, BS_ANDNZ, rip, FALSE);
    break;
    case IC_BR_EQU_EQU :
    BSBranch(tmpi, BS_EQ, rip, FALSE);
    break;
    case IC_BR_EQU_EQU2 :
    BSBranch(tmpi, BS_EQ, rip, TRUE);
    break;
    case IC_BR_NOT_EQU :
    BSBranch(tmpi, BS_NE, rip, FALSE);
    break;
    case IC_BR_NOT_EQU2 :
    BSBranch(tmpi, BS_NE, rip, TRUE);
    break;
    case IC_BR_LESS :
    BSBranch(tmpi, BS_LT, rip, FALSE);
    break;
    case IC_BR_LESS2 :
    BSBranch(tmpi, BS_LT, rip, TRUE);
    break;
    case IC_BR_GREATER :
    BSBranch(tmpi, BS_GT, rip, FALSE);
    break;
    case IC_BR_GREATER2 :
    BSBranch(tmpi, BS_GT, rip, TRUE);
    break;
    case IC_BR_LESS_EQU :
    BSBranch(tmpi, BS_LE, rip, FALSE);
    break;
    case IC_BR_LESS_EQU2 :
    BSBranch(tmpi, BS_LE, rip, TRUE);
    break;
    case IC_BR_GREATER_EQU :
    BSBranch(tmpi, BS_GE, rip, FALSE);
    break;
    case IC_BR_GREATER_EQU2 :
    BSBranch(tmpi, BS_GE, rip, TRUE);
    break;
    case IC_JMP :
    BSAJmp(tmpi, rip, BSLabelAddr(tmpi));
    break;
    case IC_CALL_START :
    // ic_data: the logical registers live across the call, saved here, restored at CALL_END.
    for (i = 0; i < REG_REGS_NUM; i++)
      if (Bt(&tmpi->ic_data, i))
        BSAPushLogical(tmpi, i);
    break;
    case IC_CALL :
    BSCall(tmpi);
    break;
    case IC_CALL_END :
    BSAFromRet(tmpi);
    for (i = REG_REGS_NUM - 1; i >= 0; i--)
      if (Bt(&tmpi->ic_data, i))
        BSAPopLogical(tmpi, i);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_ADD_RSP :
    case IC_ADD_RSP1 :
    BSAAddSp(tmpi, tmpi->ic_data);
    break;
    case IC_ENTER :
    BSEnterLeave(cc, tmpi, TRUE);
    break;
    case IC_LEAVE :
    BSEnterLeave(cc, tmpi, FALSE);
    break;
    case IC_RET :
    BSARet(tmpi);
    break;
    case IC_RETURN_VAL :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSARetFromA(tmpi);
    break;
    case IC_RETURN_VAL2 :
    break;
    case IC_SUB_CALL :
    BSASubCall(tmpi, rip, BSMiscAddr(OptLabelFwd(tmpi->ic_data)));
    break;
    case IC_SWITCH :
    BSSwitch(tmpi, rip, FALSE);
    break;
    case IC_NOBOUND_SWITCH :
    BSSwitch(tmpi, rip, TRUE);
    break;
    default:
    BSRefuse(tmpi, "not lowered yet");
  }
}

I64 OptPass789A(CCmpCtrl *cc, COptReg *reg_offsets, U8 *buf, CDbgInfo **_dbg)
{
  //Sizing passes (buf NULL) and the emit pass, COCCompile's calls.
  CIntermediateCode *tmpi;
  CCodeMisc *cm;
  I64 rip = 0, i, guard = 0;
  no_warn reg_offsets;
  if (_dbg)
    *_dbg = NULL;
  tmpi = cc->coc.coc_head.next;
  //JIT only: a global's address is emitted as an absolute immediate (IC_ABS_ADDR,
  //MDF_RIP_DISP32), which an AOT BIN would have to relocate.
  if (cc->flags & CCF_AOT_COMPILE)
    BSRefuse(tmpi, "AOT compile: this back end emits JIT code only");
  while (tmpi->ic_code) {
    if (++guard > 100000) {
      Print("BackStk %s: more than 100000 ICs\n", BS_ARCH);
      throw('Compiler');
    }
    tmpi->ic_flags = tmpi->ic_flags & ~(ICF_PREV_DELETED | ICF_DONT_RESTORE) | ICF_CODE_FINAL;
    if (tmpi->ic_code == IC_ASM)
      BSRefuse(tmpi, "asm{} has no guest assembler on this arm yet");
    if (tmpi->ic_flags & ICF_PASS_TRACE && (Bt(&cc->saved_pass_trace, cc->pass) || Bt(&cc->saved_pass_trace, 9)))
      ICPut(cc, tmpi);
    ICToStk(cc, tmpi, rip);
    if (buf)
      for (i = 0; i < tmpi->ic_cnt; i++)
        buf[rip + i] = tmpi->ic_body[i];
    rip += tmpi->ic_cnt;
    tmpi = tmpi->next;
  }
  cm = cc->coc.coc_next_misc;
  while (cm != &cc->coc.coc_next_misc) {
    if (cm->type == CMT_STR_CONST) {
      cm->addr = rip;
      if (buf)
        MemCpy(buf + rip, cm->str, cm->st_len);
      rip += cm->st_len;
    } else if (cm->type == CMT_JMP_TABLE) {
      rip = (rip + 7) & ~7;
      cm->addr = rip;
      if (buf)
        for (i = 0; i < cm->range; i++)
          (buf + rip)(I64 *)[i] = cm->jmp_table[i]->addr - rip;
      rip += cm->range * 8;
    } else if (cm->type == CMT_FLOAT_CONSTS) {
      Print("BackStk %s: no float constants yet\n", BS_ARCH);
      throw('Compiler');
    }
    cm = cm->next;
  }
  if (!buf) {
    bs_sized_cc = cc;
    bs_sized_size = rip;
  } else {
    if (bs_sized_cc != cc || bs_sized_size != rip) {
      Print("BackStk %s: the emit pass made %d bytes, the sizing pass %d\n", BS_ARCH, rip, bs_sized_size);
      throw('Compiler');
    }
#ifdef BS_CTRL_TRAP_FILL
    // The K5 control: overwrite what was emitted with the arm's trap instruction, so an
    // answer can only come from executing the emitted bytes.
    BSATrapFill(buf, rip);
#endif
    BSACodeDone(buf, rip);
  }
  return rip;
}
