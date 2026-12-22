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
// AOT (an arm whose BackStk_<isa>.HC defines BS_AOT; the others refuse the compile). The code goes
// into a module that Load places anywhere, so an address the front end gives as a MODULE OFFSET
// (IC_ABS_ADDR, IC_CALL, MDF_RIP_DISP32) is made PC-relative and needs no patch-table entry; a
// call to a function with no body yet is patched by AOTGlblsResolve through BSAotCallPatch, and
// an import by Load. An address of the COMPILING image (a run-time helper, the try chain) means
// nothing in a module: there it is an import BY NAME (BSRtAddr, BSRtFix), which BSPubsInit gives
// the image that Loads (BSRtNames). A new &name in a back end must go the same way.
// Labels, strings and jump tables are PC-relative within the function either way.
U0 BSRefuse(CIntermediateCode *tmpi, U8 *why)
{
  bs_aot_rip = -1;
  Print("BackStk %s: no lowering for IC %s (%s)\n", BS_ARCH, intermediate_code_table[tmpi->ic_code].name, why);
  throw('Compiler');
}

U0 BSRtFix(CIntermediateCode *tmpi, U8 *name, I64 at)
{
  //AOT: Load stores the address of the image's run-time <name> into the field at body offset at.
  if (bs_rt_cnt >= BS_RT_FIXES)
    BSRefuse(tmpi, "more than BS_RT_FIXES run-time names");
  bs_rt_name[bs_rt_cnt] = name;
  bs_rt_at[bs_rt_cnt] = at;
  bs_rt_cnt++;
}

U0 BSRtAddr(CIntermediateCode *tmpi, I64 which, U8 *name, U8 *addr)
{
  //which = the address of the image's run-time <name>: addr under JIT, an import in a module.
#ifdef BS_AOT
  if (bs_aot_rip >= 0) {
    BSAImportAddr(tmpi, which);
    BSRtFix(tmpi, name, bs_fix_at);
    return;
  }
#endif
  no_warn name;
  BSAImm(tmpi, which, addr);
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
// THE CONVERSIONS. The front end marks an IC whose operand or result changes between F64 and
// integer with ICF_ARG1/ARG2/RES_TO_F64/_INT, and upstream's OptPass789A converts around the
// IC: each operand after it is loaded, the result before it is stored. Here BSLoadArg and
// BSStoreRes do it, and record what they did in bs_cvt_done; ICToStk refuses an IC that
// carries a conversion its lowering never applied, rather than emit the unconverted bits.
#define BS_CVT_FLAGS (ICF_RES_TO_F64 | ICF_RES_TO_INT | ICF_ARG1_TO_F64 | ICF_ARG1_TO_INT | ICF_ARG2_TO_F64 | ICF_ARG2_TO_INT)
I64 bs_cvt_done = 0;
U0 BSCvtFlag(CIntermediateCode *tmpi, I64 which, I64 to_f64, I64 to_int)
{
  if (tmpi->ic_flags & to_f64) {
    BSACvt(tmpi, which, TRUE);
    bs_cvt_done |= to_f64;
  } else if (tmpi->ic_flags & to_int) {
    BSACvt(tmpi, which, FALSE);
    bs_cvt_done |= to_int;
  }
}

U0 BSLoadArg(CIntermediateCode *tmpi, I64 dst, CICArg *a)
{
  BSALoad(tmpi, dst, a->type, a->reg, a->disp);
  if (a == &tmpi->arg1)
    BSCvtFlag(tmpi, dst, ICF_ARG1_TO_F64, ICF_ARG1_TO_INT);
  else if (a == &tmpi->arg2)
    BSCvtFlag(tmpi, dst, ICF_ARG2_TO_F64, ICF_ARG2_TO_INT);
}

U0 BSStoreRes(CIntermediateCode *tmpi, I64 src)
{
  //The IC's result, if it has one, converted first if the IC says so (src changes).
  if (tmpi->res.type & MDG_MASK) {
    BSCvtFlag(tmpi, src, ICF_RES_TO_F64, ICF_RES_TO_INT);
    BSAStore(tmpi, src, tmpi->res.type, tmpi->res.reg, tmpi->res.disp);
  }
}

Bool BSF(CIntermediateCode *tmpi)
{
  //An arithmetic IC works on F64 unless OptPass6 marked it integer: upstream's own test.
  return !(tmpi->ic_flags & ICF_USE_INT);
}

Bool BSFCmp(CIntermediateCode *tmpi)
{
  //A comparison (or compare-and-branch) of two F64s: OptPass012's mark.
  return ToBool(tmpi->ic_flags & ICF_USE_F64);
}

Bool BSUns(CIntermediateCode *tmpi)
{
  if (tmpi->ic_flags & ICF_USE_UNSIGNED)
    return TRUE;
  return tmpi->ic_class && tmpi->ic_class->raw_type & RTF_UNSIGNED;
}

// PORT I/O (PortInU8.. / PortOutU8..: `_intern IC_PORT_*`, planted as IC_IN_*/IC_OUT_*). The
// operands are always loaded, so the eval stack stays balanced on every arm. BSAPortIn leaves the
// read ZERO-EXTENDED in A (x86-64: in al/ax/eax,dx); an arm with no port space answers 0, and its
// BSAPortOut drops the write, as the host back ends do (tests/x86/exec/x_portio.hc). An OUT's
// own value is 0 on every arm. Like every `_intern` with res_cnt 0 (CInit.HC), the IC stands
// between CALL_START and CALL_END and has NO result operand: its value goes to the return
// register, where the CALL_END after it takes it (upstream OptPass789A; the rv64 guest's
// GetRSP, limit #45). A store to the null res would emit nothing and the call would answer
// whatever the return register held.
U0 BSPortIn(CIntermediateCode *tmpi, I64 bits)
{
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAPortIn(tmpi, bits);
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

U0 BSPortOut(CIntermediateCode *tmpi, I64 bits)
{
  //arg1 is the VALUE and arg2 the PORT: measured by x_portio on x86-64 (the scratch-register
  //round trips fail with the two swapped), which is the order the host pops them in too.
  BSLoadArg(tmpi, BS_B, &tmpi->arg1);
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSAPortOut(tmpi, bits);
  BSAImm(tmpi, BS_A, 0);
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// ATOMIC EXCHANGE (LXchgI64's body: `_intern IC_XCHG_I64 I64 XchgPrimI64(I64 *dst, I64 d)`,
// planted as IC_LXCHG_I64). BSAXchg stores B at the address in A and leaves the OLD value in A,
// atomically: x86-64 xchg [A],B (a memory xchg is locked), arm64 an ldaxr/stlxr loop, m68k a
// cas2.l loop -- the host back ends' forms. A res_cnt-0 intern, as the port group above: the
// value goes to the return register for CALL_END. Operand order as OUT's: arg1 is the second
// parameter (d), arg2 the first (dst); measured by x_xchg (with the two swapped it FAULTs at
// address 0: the store goes through d).
U0 BSXchg(CIntermediateCode *tmpi)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg1);
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSAXchg(tmpi);
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// LOCKED BIT OPS (LBts/LBtr/LBtc's bodies: `_intern IC_LOCK_BT* Bool LBt*Prim(U8 *bit_field,
// I64 bit)`, planted as IC_LBTS/LBTR/LBTC). BSALockBit sets/clears/flips bit (bit&7) of the BYTE
// at A + (B >> 3) (arithmetic: a negative bit is below the field) atomically and leaves the OLD
// bit, exactly 0 or 1, in A: x86-64 lock bt* on the aligned dword holding that byte, arm64 an
// ldaxrb/stlxrb loop, m68k a cas.b loop -- the host back ends' forms. op: 0 set, 1 reset, 2
// complement. Operands and result as BSXchg (arg1 the bit, arg2 the field). OptPass4 folds a
// field `&local` into arg2 itself and marks the IC ICF_BY_VAL (stock x86 bt takes a memory
// operand), so then the field is arg2's ADDRESS, not its value.
U0 BSLockBit(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg1);
  if (tmpi->ic_flags & ICF_BY_VAL) {
    if ((tmpi->arg2.type & MDG_MASK) != MDF_DISP)
      BSRefuse(tmpi, "a locked bit op on a by-value field that is not a DISP operand");
    BSALea(tmpi, BS_A, tmpi->arg2.reg, tmpi->arg2.disp);
  } else
    BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSALockBit(tmpi, op);
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// THE SYSTEM OPS the kernel's portable bodies use (Kernel/KUtilsPortable.HC: GetRFlags,
// SetRFlags, InvlPg, SysHlt), in the host back ends' forms. Each is a res_cnt-0 intern (the
// value goes to the return register). GET reads the interrupt-status word (x86-64 RFLAGS, arm64
// DAIF, m68k SR zero-extended); SET writes it; INVLPG invalidates every address space's entry
// for one page; HLT is one halt (hlt / wfi / stop #$2000), which no K6 row runs. CLI and STI
// mask and unmask interrupts (cli/sti, msr daifset/daifclr #2, ori/andi to SR's IPL). RDTSC is
// GetTSC's body (`_intern IC_GET_TSC`): x86-64 rdtsc with edx:eax joined, arm64 cntvct_el0, and
// on m68k, which has no counter, the host's software counter (advances by one per read).
// PUSHFD parks the GET word in one machine-stack slot (the arm's STK push, as an IC result is
// pushed) and POPFD pops it back through SET: balanced within a statement list, as on the host.
// PAUSE is the spin hint (pause / yield / nop). LINT (`INT n`, Panic's debugger entry; n is
// dropped, as on the host) is the host's trap word: int3 / brk #0 / illegal. GET_RAX (GetRAX)
// is the return register as it stands, as rv64 reads a0: after a call, that call's value.
// SET_RBP (SetRBP, KExcept.HC) writes the frame register with the arm's BSASetFp, the one a
// throw uses; GetRBP/GetRSP are calls (BSRtIntern).
U0 BSSysOp(CIntermediateCode *tmpi, I64 ic)
{
  switch (ic) {
    case IC_GET_RFLAGS :
    BSAGetFlags(tmpi);
    break;
    case IC_SET_RFLAGS :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSASetFlags(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_INVLPG :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSAInvlPg(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LHLT :
    BSAHlt(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LCLI :
    BSAIrq(tmpi, FALSE);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LSTI :
    BSAIrq(tmpi, TRUE);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LPUSHFD :
    BSAGetFlags(tmpi);
    BSAStore(tmpi, BS_A, MDF_STK, 0, 0);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LPOPFD :
    BSALoad(tmpi, BS_A, MDF_STK, 0, 0);
    BSASetFlags(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LPAUSE :
    BSAPause(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_LINT :
    BSATrap(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
    case IC_RDTSC :
    BSAGetTsc(tmpi);
    break;
    case IC_GET_RAX :
    BSAFromRet(tmpi);
    break;
    case IC_SET_RBP :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSASetFp(tmpi);
    BSAImm(tmpi, BS_A, 0);
    break;
  }
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// Fs AND Gs (`_intern IC_FS CTask *Fs()`, KernelB.HH). No arm here has x86's segment registers: the
// current task and CPU are the image's globals Fs and Gs, so both ICs read that slot when they run.
// IC_FS/IC_GS is the pointer, a res_cnt-0 intern as the port group above. IC_MOV_FS/IC_MOV_GS is
// what OptPass012 makes of Fs->member: ic_data is the member's offset and ic_class its class, whose
// width is the load's (on a big-endian arm a wider load is a wrong value); it has an ordinary
// result. In a module the slot is an import named bs_fs_slot/bs_gs_slot, NOT Fs/Gs: Load would find
// the prompt's own global of that name (StkPubs.HC BSInternNames).
U0 BSTaskReg(CIntermediateCode *tmpi, Bool is_gs, Bool is_mov)
{
  if (is_gs)
    BSRtAddr(tmpi, BS_P, "bs_gs_slot", &Gs);
  else
    BSRtAddr(tmpi, BS_P, "bs_fs_slot", &Fs);
  BSALoadThru(tmpi, BS_A, BS_P, RT_I64);
  if (is_mov) {
    BSAImm(tmpi, BS_B, tmpi->ic_data);
    BSAOp(tmpi, BS_ADD);
    BSALoadThru(tmpi, BS_A, BS_A, CmpRawType(tmpi->ic_class));
  } else
    BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// The arm supplies three primitives for it alone: BSAGetSp (A = sp), BSASetSp and BSASetFp.
// TRY / CATCH / THROW with the HOST's semantics (host/parser.c KW_TRY): a catch always ends the
// exception, and throw unwinds to the innermost handler. The handler record is four machine-stack
// slots pushed at TRY_ENTER, directly below the statement-level sp, and bs_try_top points at it:
//   [sp] prev record   [sp+1 slot] fp   [+2] pad   [+3] the catch address
// so sp at the record PLUS four slots is the sp the try started at. TRY_LEAVE pops it. THROW
// points sp at the innermost record and POPS it (prev back into bs_try_top, fp, the pad, the catch
// address), which leaves sp exactly at the try's own statement-level sp, then jumps: no field is
// read by offset, so the slot size (arm64 16, else 8) and byte order never enter. A pad keeps the
// record a multiple of 16 bytes on x86-64. Only sp and fp come back, as on the host: this back end
// keeps no local in a register (and the front end sets CCF_NO_REG_OPT in a function with a try).
// The except_ch stores are the planted throw()'s (StkPubs.HC), not the IC's. A record a `break`
// or `goto` jumps out of stays on the chain (as stock TempleOS's SysTry record does); the prompt
// clears bs_try_top before every line (StkRepl.HC). bs_try_top is the kernel's (KRtPort.HC).
I64 BSTryTop()
{
  return bs_try_top;
}

U0 BSTry(CIntermediateCode *tmpi)
{
  switch (tmpi->ic_code) {
    case IC_LTRY_ENTER :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //the catch address
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //the pad
    BSALoad(tmpi, BS_A, MDF_REG + RT_I64, REG_RBP, 0);
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //fp
    BSRtAddr(tmpi, BS_P, "bs_try_top", &bs_try_top);
    BSALoadThru(tmpi, BS_A, BS_P, RT_I64);
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //prev
    BSAGetSp(tmpi);
    BSRtAddr(tmpi, BS_P, "bs_try_top", &bs_try_top);
    BSAStoreThru(tmpi, BS_P, BS_A, RT_I64);
    break;
    case IC_LTRY_LEAVE :
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //prev
    BSRtAddr(tmpi, BS_P, "bs_try_top", &bs_try_top);
    BSAStoreThru(tmpi, BS_P, BS_A, RT_I64);
    BSAAddSp(tmpi, 3 * 8); //fp, pad, catch address (the front end's 8 bytes a slot)
    break;
    case IC_LTHROW :
    BSRtAddr(tmpi, BS_P, "bs_try_top", &bs_try_top);
    BSALoadThru(tmpi, BS_A, BS_P, RT_I64);
    BSASetSp(tmpi);
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //prev
    BSRtAddr(tmpi, BS_P, "bs_try_top", &bs_try_top);
    BSAStoreThru(tmpi, BS_P, BS_A, RT_I64);
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //fp
    BSASetFp(tmpi);
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //the pad
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0); //the catch address
    BSAJmpA(tmpi);
    break;
  }
}

U0 BSBinary(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

U0 BSFBinary(CIntermediateCode *tmpi, I64 op)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAFOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}

U0 BSFBits(CIntermediateCode *tmpi, I64 op, I64 mask)
{
  //-x flips the sign bit: integer work on the pattern, as both host back ends do.
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAImm(tmpi, BS_B, mask);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
}
// CHAINED COMPARES (1<x<5, value context; a branch gets the *2 forms instead). The front end
// emits a<b, IC_PUSH_CMP, (pushed b)<c, &&: the first compare carries ICF_PUSH_CMP, the second
// ICF_POP_CMP. As upstream (BackB ICCmp, BackLib ICMov MDf_STK): the first pushes its loaded
// (converted) arg2 on the machine stack ABOVE its own result, IC_PUSH_CMP emits nothing, and the
// second pops that value as its arg1, whatever arg1 says.
U0 BSCmpLoad(CIntermediateCode *tmpi)
{
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  if (tmpi->ic_flags & ICF_POP_CMP) {
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
    BSCvtFlag(tmpi, BS_A, ICF_ARG1_TO_F64, ICF_ARG1_TO_INT);
  } else
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  if (tmpi->ic_flags & ICF_PUSH_CMP)
    BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
}

U0 BSCmpStore(CIntermediateCode *tmpi)
{
  //A pushed result goes UNDER the pushed arg2 (the next compare pops arg2 first).
  if (tmpi->ic_flags & ICF_PUSH_CMP && (tmpi->res.type & MDG_MASK) == MDF_STK) {
    BSCvtFlag(tmpi, BS_A, ICF_RES_TO_F64, ICF_RES_TO_INT);
    BSALoad(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
    BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  } else
    BSStoreRes(tmpi, BS_A);
}

U0 BSFCmpSet(CIntermediateCode *tmpi, I64 cond)
{
  BSCmpLoad(tmpi);
  BSAFCmpSet(tmpi, cond);
  BSCmpStore(tmpi);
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
  BSCmpLoad(tmpi);
  if (BSUns(tmpi))
    cond += BS_UNS;
  BSACmpSet(tmpi, cond);
  BSCmpStore(tmpi);
}

Bool BSParkAbove(CIntermediateCode *tmpi)
{
  //A 3+-long chain is ((a<b && b<c) && c<d): when its first && runs, the middle link has
  //already parked c (the IC_PUSH_CMP right after this &&), so an operand of this && that is on
  //the stack lies UNDER the parked word. Without the lift, `(x>0)+(0<x<3<5)` popped the parked
  //3 as an operand (limit #40; the rv64 guest's RVParkAbove, the same test).
  CIntermediateCode *n;
  if (!(tmpi->ic_flags & ICF_POP_CMP) || !((tmpi->arg1.type | tmpi->arg2.type) & MDF_STK))
    return FALSE;
  n = tmpi->next;
  while (n && n->ic_code && n->ic_code <= IC_NOP2)
    n = n->next;
  return n && n->ic_code == IC_PUSH_CMP;
}

U0 BSLogical(CIntermediateCode *tmpi, I64 op)
{
  //&&, ||, ^^ on values already computed: normalise both to 0/1, then combine.
  Bool park = BSParkAbove(tmpi);
  if (park)
    BSAHoldPop(tmpi);
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAUnary(tmpi, BS_BOOL);
  BSASwapAB(tmpi);
  BSAUnary(tmpi, BS_BOOL);
  BSAOp(tmpi, op);
  BSStoreRes(tmpi, BS_A);
  if (park)
    BSAHoldPush(tmpi);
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

U0 BSFArithEqu(CIntermediateCode *tmpi, I64 op)
{
  //arg2 is F64 (its producer carries RES_TO_F64 when it was not). An INTEGER target with an
  //F64 right-hand side (i+=1.5: OptPass012 marks it F64 from arg2 alone) is upstream's
  //ICFOpEqu: the target converted to F64, the op, converted back (toward zero), stored at
  //its own width.
  Bool int_loc = BSLocType(tmpi) != RT_F64;
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLocPtr(tmpi);
  BSLocLoad(tmpi, BS_A);
  if (int_loc)
    BSACvt(tmpi, BS_A, TRUE);
  BSAFOp(tmpi, op);
  if (int_loc)
    BSACvt(tmpi, BS_A, FALSE);
  BSLocStore(tmpi, BS_A);
  BSStoreRes(tmpi, BS_A);
}

U0 BSFIncDec(CIntermediateCode *tmpi, I64 sign, Bool post)
{
  //++/-- on an F64 adds 1.0. A post form keeps the OLD value on the eval stack while the
  //new one is stored: x+1.0-1.0 is not x for every x (2^53 rounds).
  BSLocPtr(tmpi);
  BSLocLoad(tmpi, BS_A);
  if (post)
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
  BSAImm(tmpi, BS_B, 0x3FF0000000000000);
  if (sign > 0)
    BSAFOp(tmpi, BS_FADD);
  else
    BSAFOp(tmpi, BS_FSUB);
  BSLocStore(tmpi, BS_A);
  if (post)
    BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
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

// IC_BR_MM_ZERO/NOT_ZERO: OptBrZero's `if (--x)` / `while (--x)` (an integer IC_MM_ in a branch).
// The decrement is stored at the target's width, by value or through the pointer, and the branch
// tests the NEW value as stored in A. A pointer steps by its pointee's size, as BSIncDec.
U0 BSBrMM(CIntermediateCode *tmpi, I64 cond, I64 rip)
{
  CHashClass *tmpc = tmpi->ic_class;
  I64 step = -1;
  if (tmpc && tmpc->ptr_stars_cnt && (tmpc - 1)->size != 1)
    step = -(tmpc - 1)->size;
  BSLocPtr(tmpi);
  BSLocLoad(tmpi, BS_A);
  BSAImm(tmpi, BS_B, step);
  BSAOp(tmpi, BS_ADD);
  BSLocStore(tmpi, BS_A);
  BSABr(tmpi, cond, rip, BSBrAddr(tmpi));
}

U0 BSRtCall(CIntermediateCode *tmpi, U8 *name, U8 *addr, I64 n)
{
  //Call the image's run-time function <name> with the n arguments pushed.
#ifdef BS_AOT
  if (bs_aot_rip >= 0) {
    BSACall(tmpi, 0, n, -1, BS_CALL_IMPORT);
    BSRtFix(tmpi, name, bs_fix_at);
    return;
  }
#endif
  no_warn name;
  BSACall(tmpi, addr, n, -1, BS_CALL_IMM);
}

U0 BSPower(CIntermediateCode *tmpi)
{
  //a`b is a call to the kernel's Pow (Kernel/KMathPortable.HC), the function the host
  //compiler calls for the same operator (host/parser.c ParseExp): an ordinary function, not
  //an intrinsic. OptPass012 makes both operands F64; arg2 (the exponent) is on top, so it is
  //loaded first. No CALL_START saved the live temporaries for this call, so it saves the
  //front end's three (r0, r8, r9: StkRegs.HH) itself; A, B and the call's own registers are
  //no logical register's home on any arm.
  BSLoadArg(tmpi, BS_B, &tmpi->arg2);
  BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSAPushLogical(tmpi, REG_RAX);
  BSAPushLogical(tmpi, REG_R8);
  BSAPushLogical(tmpi, 9);
  //Slot 0 is the first argument: push the exponent, then the base.
  BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
  BSRtCall(tmpi, "Pow", &Pow, 2);
  BSAAddSp(tmpi, 16);
  BSAFromRet(tmpi);
  BSAPopLogical(tmpi, 9);
  BSAPopLogical(tmpi, REG_R8);
  BSAPopLogical(tmpi, REG_RAX);
  BSStoreRes(tmpi, BS_A);
}

// *p++ AND *p++=v (and --): OptPass012 merges the DEREF or ASSIGN with the __PP/__MM of its pointer
// into DEREF_PP/MM or ASSIGN_PP/MM, upstream BackB.HC ICDerefPostIncDec/ICAssignPostIncDec. arg1 is
// the POINTER VARIABLE: by value (ICF_BY_VAL, OptPass4 folded its LEA or global address) the
// operand itself, else its address, which BSPtrVarLoad leaves in P for BSPtrVarStore. The variable
// is read and written as an I64 whatever arg1's raw type says (OptPass4 gives a global the
// POINTEE's). The step is the pointee's size: DEREF's ic_class is the pointee, ASSIGN's ic_class2
// (OptPass4, from t.class2) the pointer.
U0 BSPtrVarLoad(CIntermediateCode *tmpi, I64 dst)
{
  if (tmpi->ic_flags & ICF_BY_VAL) {
    if (tmpi->arg1.type & (MDF_STK | MDF_IMM))
      BSRefuse(tmpi, "a pointer variable by value that is not a place");
    BSALoad(tmpi, dst, (tmpi->arg1.type & MDG_MASK) + RT_I64, tmpi->arg1.reg, tmpi->arg1.disp);
  } else {
    BSLoadArg(tmpi, BS_P, &tmpi->arg1);
    BSALoadThru(tmpi, dst, BS_P, RT_I64);
  }
}

U0 BSPtrVarStore(CIntermediateCode *tmpi, I64 src)
{
  if (tmpi->ic_flags & ICF_BY_VAL)
    BSAStore(tmpi, src, (tmpi->arg1.type & MDG_MASK) + RT_I64, tmpi->arg1.reg, tmpi->arg1.disp);
  else
    BSAStoreThru(tmpi, BS_P, src, RT_I64);
}

U0 BSDerefIncDec(CIntermediateCode *tmpi, I64 sign)
{
  //A = p; p = p+step; A = *p_old at the POINTEE's width, as BSDeref. Upstream loads at the narrower
  //of that and res's: the low end of a wider value at the same address only on little-endian.
  I64 t = tmpi->arg1_type_pointed_to, step;
  if (!tmpi->ic_class)
    BSRefuse(tmpi, "a post-step dereference with no class");
  step = tmpi->ic_class->size *sign;
  if (!t)
    t = tmpi->res.type & 0xFF;
  BSPtrVarLoad(tmpi, BS_A);
  BSAImm(tmpi, BS_B, step);
  BSAOp(tmpi, BS_ADD);
  BSPtrVarStore(tmpi, BS_A);
  BSAOp(tmpi, BS_SUB);
  //No result, no load: upstream's move to a null res emits nothing.
  if (tmpi->res.type & MDG_MASK) {
    BSALoadThru(tmpi, BS_A, BS_A, t);
    BSStoreRes(tmpi, BS_A);
  }
}

U0 BSAssignIncDec(CIntermediateCode *tmpi, I64 sign)
{
  //*p = v at the pointee's width, res = v, then p = p+step. v (arg2) is the later push: first.
  CHashClass *c = tmpi->ic_class2;
  I64 step;
  if (!c || !c->ptr_stars_cnt)
    BSRefuse(tmpi, "a post-step assignment with no pointer class");
  step = (c - 1)->size *sign;
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSPtrVarLoad(tmpi, BS_B);
  BSAStoreThru(tmpi, BS_B, BS_A, BSLocType(tmpi));
  BSStoreRes(tmpi, BS_A);
  BSAImm(tmpi, BS_A, step);
  BSAOp(tmpi, BS_ADD);
  BSPtrVarStore(tmpi, BS_A);
}

// An intern whose body is the image's own function <name> (StkPubs.HC plants its BSPub line, so
// a module imports it by that name), as POWER is a call to Pow: StrLen, ToUpper, the queue ops
// (Kernel/KUtilsPortable.HC) and Sqr/Sqrt/Abs (Kernel/Arch/<isa>/ArchF64.HC). n is 1 or 2. An
// intern's arg1 is its LAST parameter (BSXchg), so with two, arg2 is pushed last, into slot 0.
// Most are res_cnt-0 interns, as the port group: the value goes to the return register for
// CALL_END. PrsFunCall gives the template range (IC_SQR..IC_ATAN) no CALL_START or CALL_END:
// their value is their res alone, as BSPower's. Either way the front end's three live
// temporaries are saved here, as BSPower does. n 0 is GetRBP/GetRSP (Kernel/Arch/<isa>/ArchStack.HC,
// functions by the user's decision, docs/SELF_HOST_PER_ISA.md): the body answers ITS CALLER's frame
// pointer, which is this function's, and the caller's sp at the call, which is below the three
// saved temporaries.
U0 BSRtIntern(CIntermediateCode *tmpi, U8 *name, U8 *addr, I64 n)
{
  if (n)
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  if (n == 2) {
    BSASwapAB(tmpi);
    BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  }
  BSAPushLogical(tmpi, REG_RAX);
  BSAPushLogical(tmpi, REG_R8);
  BSAPushLogical(tmpi, 9);
  if (n == 2)
    BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  if (n)
    BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
  BSRtCall(tmpi, name, addr, n);
  if (n)
    BSAAddSp(tmpi, 8 * n);
  BSAFromRet(tmpi);
  BSAPopLogical(tmpi, 9);
  BSAPopLogical(tmpi, REG_R8);
  BSAPopLogical(tmpi, REG_RAX);
  if (!(IC_SQR <= tmpi->ic_code <= IC_ATAN))
    BSARetFromA(tmpi);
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

// A branch's or JMP's target, through the label's forwarding chain as stock's back end resolves
// it (BackB.HC ICCmpAndBranch, OptPass789A IC_JMP: OptLabelFwd). OptPass012 forwards a label
// that is directly followed by a JMP to the JMP's own target (lb->fwd). Read without the chain,
// `if (a) { if (b) return x; } else y;` fell into the else when b was false, on x86-64 and arm64
// alike (K6 x_lbit answered 1E46, not 1FFF); following it fixed that. A block whose last
// statement is not such an if was right either way.
I64 BSBrAddr(CIntermediateCode *tmpi)
{
  CCodeMisc *lb = tmpi->ic_data;
  if (!lb)
    return 0;
  lb = OptLabelFwd(lb);
  if (lb->addr == INVALID_PTR)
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
  // OptLib makes *2 forms of integer chains and keeps an F64 chain in VALUE form
  // (OptCmpChainF64), so no branch should carry these flags. Upstream pops at a CMF_POP_CMP
  // label instead; that is not lowered here, so refuse rather than drop the push.
  if (tmpi->ic_flags & (ICF_PUSH_CMP | ICF_POP_CMP))
    BSRefuse(tmpi, "a chained compare in a branch (F64 chain)");
  if (cond < BS_Z && BSFCmp(tmpi)) {
    // F64: the IEEE relation as 0/1 in A (B keeps arg2 for a *2 form), then branch on it.
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSAFCmpSet(tmpi, cond);
    cond = BS_NZ;
  } else if (cond < BS_Z) {
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    if (BSUns(tmpi))
      cond += BS_UNS;
  } else if (cond >= BS_ANDZ) {
    BSLoadArg(tmpi, BS_B, &tmpi->arg2);
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  } else
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
  BSABr(tmpi, cond, rip, BSBrAddr(tmpi));
  // The *2 forms (chained compares, 1<i<j) leave arg2 in res on the fall-through path.
  if (two && tmpi->res.type & MDG_MASK)
    BSAStore(tmpi, BS_B, tmpi->res.type, tmpi->res.reg, tmpi->res.disp);
}

U0 BSBitStrGet(CIntermediateCode *tmpi)
{
  //Bt's test (IC_BT, and `if (Bt(field,bit))`, which OptLib fuses into BR_BT): bit (bit&7) of the
  //BYTE at field+(bit>>3), arithmetic, as BSALockBit. Byte by byte on every arm; on a big-endian
  //one the front end has already mirrored the index for the field's width (M12b). arg1 the bit,
  //arg2 the field, as the locked ops. Two machine-stack slots carry what A and B cannot hold at
  //once. Leaves the byte shifted down in A and 1 in B: the bit is A&B.
  BSLoadArg(tmpi, BS_B, &tmpi->arg1);
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSASwapAB(tmpi);
  BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSAImm(tmpi, BS_B, 3);
  BSAOp(tmpi, BS_SAR);
  BSALoad(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSAOp(tmpi, BS_ADD);
  BSALoadThru(tmpi, BS_A, BS_A, RT_U8);
  BSALoad(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSASwapAB(tmpi);
  BSAStore(tmpi, BS_B, MDF_STK + RT_I64, 0, 0);
  BSAImm(tmpi, BS_B, 7);
  BSAOp(tmpi, BS_AND);
  BSASwapAB(tmpi);
  BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
  BSAOp(tmpi, BS_SHR);
  BSAImm(tmpi, BS_B, 1);
}

U0 BSBrBitStr(CIntermediateCode *tmpi, I64 cond, I64 rip)
{
  BSBitStrGet(tmpi);
  BSABr(tmpi, cond, rip, BSBrAddr(tmpi));
}

// Bt as a VALUE (IC_BT outside a branch): a res_cnt-0 intern as the locked ops, so the bit goes
// to the return register for CALL_END too.
U0 BSBitTest(CIntermediateCode *tmpi)
{
  if (tmpi->ic_flags & (ICF_BY_VAL | ICF_SWAP))
    BSRefuse(tmpi, "a bit test with a folded operand");
  BSBitStrGet(tmpi);
  BSAOp(tmpi, BS_AND);
  BSARetFromA(tmpi);
  BSStoreRes(tmpi, BS_A);
}

// Bts/Btr/Btc in a branch (OptLib fuses `if (Bts(..))` into BR_BTS, and LBts the same way with
// ICF_LOCK): the bit op, then a branch on its old bit. The op is BSALockBit's for both: a locked
// op is a right unlocked one, and the fused LBtr keeps its lock. OptPass3 folds only BR_BT and
// BR_NOT_BT by value, and OptPass4 nothing on these arms, so a folded operand here is refused.
U0 BSBrBitOp(CIntermediateCode *tmpi, I64 op, I64 cond, I64 rip)
{
  if (tmpi->ic_flags & (ICF_BY_VAL | ICF_SWAP))
    BSRefuse(tmpi, "a bit-op branch with a folded operand");
  BSLoadArg(tmpi, BS_B, &tmpi->arg1);
  BSLoadArg(tmpi, BS_A, &tmpi->arg2);
  BSALockBit(tmpi, op);
  BSABr(tmpi, cond, rip, BSBrAddr(tmpi));
}

U0 BSBrBit(CIntermediateCode *tmpi, I64 cond, I64 rip)
{
  //OptPass3 turns BR_AND_ZERO / BR_AND_NOT_ZERO with a ONE-BIT immediate mask into BR_NOT_BT /
  //BR_BT by value (ICF_BY_VAL), the immediate rewritten to the bit's INDEX. Test the mask again.
  //Not by value it is a bit string (BSBrBitStr): OptPass4 never folds its field on these arms.
  CICArg *v, *b;
  if (!(tmpi->ic_flags & ICF_BY_VAL)) {
    BSBrBitStr(tmpi, cond, rip);
    return;
  }
  if ((tmpi->arg1.type & MDG_MASK) == MDF_IMM) {
    b = &tmpi->arg1;
    v = &tmpi->arg2;
  } else if ((tmpi->arg2.type & MDG_MASK) == MDF_IMM) {
    b = &tmpi->arg2;
    v = &tmpi->arg1;
  } else
    BSRefuse(tmpi, "a bit branch without an immediate bit index");
  if (!(0 <= b->disp < 64))
    BSRefuse(tmpi, "a bit branch index out of range");
  BSLoadArg(tmpi, BS_A, v);
  BSAImm(tmpi, BS_B, 1 << b->disp);
  BSABr(tmpi, cond, rip, BSBrAddr(tmpi));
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

U0 BSCall(CIntermediateCode *tmpi, I64 how)
{
  //Count the pushed arguments at this call's depth (a nested call's CALL_END with a pushed
  //result counts once), and find the varargs argc push, which PrsFunCall marks. For
  //BS_CALL_SLOT the function pointer was pushed (IC_PUSH_REGS) before the arguments, so it
  //is slot n, and the caller pops it with them.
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
  if (how == BS_CALL_SLOT) {
    // PrsFunCall pops the pointer with the arguments (ADD_RSP n*8+8), or, for a Ff_RET1
    // type (PrsFunJoin sets it whenever there are arguments), ADD_RSP1 n*8 then ADD_RSP 8.
    // This back end's caller pops either way (BSAAddSp), so both shapes are the same code.
    if (tmpi->ic_data != n * 8)
      BSRefuse(tmpi, "argument count disagrees with CALL_INDIRECT");
    if (!(t && t->ic_code == IC_ADD_RSP && t->ic_data == n * 8 + 8) && !(t && t->ic_code == IC_ADD_RSP1 && t->ic_data == n * 8 && t->next && t->next->ic_code == IC_ADD_RSP && t->next->ic_data == 8))
      BSRefuse(tmpi, "argument count disagrees with ADD_RSP");
    BSACall(tmpi, 0, n, va_slot, how);
    return;
  }
  if (n && !(t && (t->ic_code == IC_ADD_RSP || t->ic_code == IC_ADD_RSP1) && t->ic_data == n * 8))
    BSRefuse(tmpi, "argument count disagrees with ADD_RSP");
  BSACall(tmpi, tmpi->ic_data, n, va_slot, how);
}

CHashExport *BSRtImport(CCmpCtrl *cc, U8 *name)
{
  //The module's import entry for the run-time <name>, made on first use. The entry's own name has
  //a space, so no source can mean it: a module that defines or imports the same name itself keeps
  //its own entry. PrsExp.HC uses it for `&Fs` (IC_ADDR_IMPORT of bs_fs_slot).
  CHashExport *h;
  U8 *st = MStrPrint("run time %s", name);
  h = HashSingleTableFind(st, cc->htc.glbl_hash_table, HTT_EXPORT_SYS_SYM);
  if (h)
    Free(st);
  else {
    h = CAlloc(sizeof(CHashExport));
    h->str = st;
    h->type = HTT_EXPORT_SYS_SYM | HTF_IMPORT;
    h->import_name = StrNew(name);
    HashAdd(h, cc->htc.glbl_hash_table);
  }
  h->use_cnt++; //AOTGlblsResolve drops the list of an entry nobody used
  return h;
}

#ifdef BS_AOT
U0 BSImportRecAt(CHashExport *h, I64 at)
{
  //Load stores h's address into the field at offset at of this IC. A global's entry and a
  //function's keep the list in the same member (CHashSrcSym). aot stays NULL: rip is already a
  //module offset, and Cmp's import writer adds aot->rip2 when it is set.
  CAOTImportExport *ie;
  ie = CAlloc(sizeof(CAOTImportExport));
  ie->type = BS_IMPORT_IET;
  ie->rip = bs_aot_rip + bs_ic_rip + at;
  ie->next = h->ie_lst;
  h->ie_lst = ie;
}

U0 BSImportRec(CHashExport *h, Bool emit)
{
  if (emit)
    BSImportRecAt(h, bs_fix_at);
}

U0 BSRtRecs(CCmpCtrl *cc)
{
  //The emitted IC's run-time names, as imports.
  I64 i;
  for (i = 0; i < bs_rt_cnt; i++)
    BSImportRecAt(BSRtImport(cc, bs_rt_name[i]), bs_rt_at[i]);
}

U0 BSExternRec(CHashFun *f, Bool emit)
{
  CExternUsage *eu;
  if (!emit)
    return;
  eu = CAlloc(sizeof(CExternUsage));
  eu->rip = bs_aot_rip + bs_ic_rip + bs_fix_at;
  eu->next = f->ext_lst;
  f->ext_lst = eu;
}
#endif
// AOTGlblsResolve (AsmResolve.HC): the function called at module offset rip (what BSExternRec
// recorded) has its body at module offset target.
U0 BSAotCallPatch(CCmpCtrl *cc, I64 rip, I64 target)
{
#ifdef BS_AOT
  BSACallPatch(cc, rip, target);
#else
  no_warn cc, rip, target;
  Print("BackStk %s: no forward-call patch on this arm\n", BS_ARCH);
  throw('Compiler');
#endif
}

U0 BSEnterLeave(CCmpCtrl *cc, CIntermediateCode *tmpi, Bool enter)
{
  CHashFun *fun = cc->htc.fun;
  I64 frame = tmpi->ic_data, nargs = 0;
  bs_enter_fun = fun;
  if (frame < 0)
    frame = -frame;
  if (fun) {
    nargs = fun->arg_cnt;
    // A varargs definition: argc and argv arrive after the fixed arguments (argv a pointer,
    // the host convention), and the front end reads argc at argument slot arg_cnt and argv[i]
    // INLINE after it (upstream's stack-aliased argv). The arm copies the values into its
    // argument block, so its size is known only at run time; arg_cnt excludes argc/argv.
    if (Bt(&fun->flags, Ff_DOT_DOT_DOT)) {
      if (enter)
        BSAEnterVa(tmpi, nargs, frame);
      else
        BSALeaveVa(tmpi, frame);
      return;
    }
  }
  if (enter)
    BSAEnter(tmpi, nargs, frame);
  else
    BSALeave(tmpi, nargs, frame);
}

U0 ICToStk(CCmpCtrl *cc, CIntermediateCode *tmpi, I64 rip, Bool emit)
{
  CCodeMisc *lb;
  I64 code = tmpi->ic_code, i;
  tmpi->ic_cnt = 0;
  bs_cvt_done = 0;
  bs_ic_rip = rip;
  bs_rt_cnt = 0;
  switch (code) {
    case IC_NOP1 :
    case IC_NOP2 :
    case IC_END :
    case IC_END_EXP :
    case IC_CALL_END2 :
    break;
    case IC_PUSH_CMP :
    // The value is already on the machine stack (BSCmpLoad); upstream converts it in place.
    if (tmpi->res.type & MDG_MASK && tmpi->ic_flags & (ICF_RES_TO_F64 | ICF_RES_TO_INT)) {
      BSALoad(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
      BSCvtFlag(tmpi, BS_A, ICF_RES_TO_F64, ICF_RES_TO_INT);
      BSAStore(tmpi, BS_A, MDF_STK + RT_I64, 0, 0);
    }
    break;
    case IC_LABEL :
    lb = tmpi->ic_data;
    lb->addr = rip;
    break;
    //IC_ADDR's arg1 already holds the address (upstream lowers it as IC_MOV too). A cast that
    //survived the passes (`(x)(T)`, and every prefix `(T)x`: OptPass012 keeps a was-paren cast)
    //is a move as well, as in stock OptPass789A: lowered as nothing, its result slot was never
    //written and the next IC read a stale value (Kp answered 1000, not 11111).
    case IC_HOLYC_TYPECAST :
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
    //An F64 constant is its bit pattern (OptPass3 already folded any conversion into it).
    case IC_IMM_F64 :
    BSAImm(tmpi, BS_A, tmpi->ic_data);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_ABS_ADDR :
    //A global's address (&g): absolute under JIT, a module offset in an AOT compile.
    if (bs_aot_rip >= 0)
      BSALeaPc(tmpi, BS_A, rip, tmpi->ic_data - bs_aot_rip);
    else
      BSAImm(tmpi, BS_A, tmpi->ic_data);
    BSStoreRes(tmpi, BS_A);
    break;
#ifdef BS_AOT
    case IC_ADDR_IMPORT :
    //The address of an imported global (ic_data its CHashGlblVar).
    BSAImportAddr(tmpi, BS_A);
    BSImportRec(tmpi->ic_data, emit);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_CALL_EXTERN :
    BSCall(tmpi, BS_CALL_EXT);
    BSExternRec(tmpi->ic_data, emit);
    break;
    case IC_CALL_IMPORT :
    BSCall(tmpi, BS_CALL_IMPORT);
    BSImportRec(tmpi->ic_data, emit);
    break;
#endif
    case IC_RIP :
    //`$$`: this IC's own address, PC-relative so it holds wherever the code is placed.
    BSALeaPc(tmpi, BS_A, rip, rip);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_STR_CONST :
    BSALeaPc(tmpi, BS_A, rip, BSLabelAddr(tmpi));
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_GET_LABEL :
    //A label's address (a try's catch address): PC-relative, forwarded as a branch's is.
    BSALeaPc(tmpi, BS_A, rip, BSMiscAddr(OptLabelFwd(tmpi->ic_data)));
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_ADD :
    if (BSF(tmpi))
      BSFBinary(tmpi, BS_FADD);
    else
      BSBinary(tmpi, BS_ADD);
    break;
    case IC_SUB :
    if (BSF(tmpi))
      BSFBinary(tmpi, BS_FSUB);
    else
      BSBinary(tmpi, BS_SUB);
    break;
    case IC_MUL :
    if (BSF(tmpi))
      BSFBinary(tmpi, BS_FMUL);
    else
      BSBinary(tmpi, BS_MUL);
    break;
    case IC_DIV :
    if (BSF(tmpi))
      BSFBinary(tmpi, BS_FDIV);
    else if (BSUns(tmpi))
      BSBinary(tmpi, BS_UDIV);
    else
      BSBinary(tmpi, BS_DIV);
    break;
    case IC_MOD :
    if (BSF(tmpi))
      BSFBinary(tmpi, BS_FMOD);
    else if (BSUns(tmpi))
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
    if (tmpi->res.type.raw_type == RT_F64)
      BSFBits(tmpi, BS_XOR, 0x8000000000000000);
    else
      BSUnaryIC(tmpi, BS_NEG);
    break;
    case IC_COM :
    BSUnaryIC(tmpi, BS_COM);
    break;
    case IC_NOT :
    // !x of an F64 keeps x's class (OptPass012), and the folder makes !0.0 the DOUBLE 1.0. So
    // does this: upstream's ICNot leaves the integer 1 there, which a later F64 use (!x*16) or
    // RES_TO_INT reads as a denormal. The test itself is on the bits (-0.0 is true).
    if (tmpi->ic_class && tmpi->ic_class->raw_type == RT_F64) {
      BSLoadArg(tmpi, BS_A, &tmpi->arg1);
      BSAUnary(tmpi, BS_NOT);
      BSACvt(tmpi, BS_A, TRUE);
      BSStoreRes(tmpi, BS_A);
    } else
      BSUnaryIC(tmpi, BS_NOT);
    break;
    case IC_TO_BOOL :
    BSUnaryIC(tmpi, BS_BOOL);
    break;
    case IC_EQU_EQU :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_EQ);
    else
      BSCmpSet(tmpi, BS_EQ);
    break;
    case IC_NOT_EQU :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_NE);
    else
      BSCmpSet(tmpi, BS_NE);
    break;
    case IC_LESS :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_LT);
    else
      BSCmpSet(tmpi, BS_LT);
    break;
    case IC_GREATER :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_GT);
    else
      BSCmpSet(tmpi, BS_GT);
    break;
    case IC_LESS_EQU :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_LE);
    else
      BSCmpSet(tmpi, BS_LE);
    break;
    case IC_GREATER_EQU :
    if (BSFCmp(tmpi))
      BSFCmpSet(tmpi, BS_GE);
    else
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
    if (BSF(tmpi))
      BSFArithEqu(tmpi, BS_FADD);
    else
      BSArithEqu(tmpi, BS_ADD);
    break;
    case IC_SUB_EQU :
    if (BSF(tmpi))
      BSFArithEqu(tmpi, BS_FSUB);
    else
      BSArithEqu(tmpi, BS_SUB);
    break;
    case IC_MUL_EQU :
    if (BSF(tmpi))
      BSFArithEqu(tmpi, BS_FMUL);
    else
      BSArithEqu(tmpi, BS_MUL);
    break;
    case IC_DIV_EQU :
    if (BSF(tmpi))
      BSFArithEqu(tmpi, BS_FDIV);
    else if (BSUns(tmpi))
      BSArithEqu(tmpi, BS_UDIV);
    else
      BSArithEqu(tmpi, BS_DIV);
    break;
    case IC_MOD_EQU :
    if (BSF(tmpi))
      BSFArithEqu(tmpi, BS_FMOD);
    else if (BSUns(tmpi))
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
    if (BSF(tmpi))
      BSFIncDec(tmpi, 1, TRUE);
    else
      BSIncDec(tmpi, 1, TRUE);
    break;
    case IC__MM :
    if (BSF(tmpi))
      BSFIncDec(tmpi, -1, TRUE);
    else
      BSIncDec(tmpi, -1, TRUE);
    break;
    case IC_PP_ :
    if (BSF(tmpi))
      BSFIncDec(tmpi, 1, FALSE);
    else
      BSIncDec(tmpi, 1, FALSE);
    break;
    case IC_MM_ :
    if (BSF(tmpi))
      BSFIncDec(tmpi, -1, FALSE);
    else
      BSIncDec(tmpi, -1, FALSE);
    break;
    case IC_POWER :
    BSPower(tmpi);
    break;
    case IC_DEREF :
    BSDeref(tmpi);
    break;
    case IC_DEREF_PP :
    BSDerefIncDec(tmpi, 1);
    break;
    case IC_DEREF_MM :
    BSDerefIncDec(tmpi, -1);
    break;
    case IC_ASSIGN_PP :
    BSAssignIncDec(tmpi, 1);
    break;
    case IC_ASSIGN_MM :
    BSAssignIncDec(tmpi, -1);
    break;
    case IC_STRLEN :
    BSRtIntern(tmpi, "StrLen", &StrLen, 1);
    break;
    case IC_TOUPPER :
    BSRtIntern(tmpi, "ToUpper", &ToUpper, 1);
    break;
    case IC_QUE_INIT :
    BSRtIntern(tmpi, "QueInit", &QueInit, 1);
    break;
    case IC_QUE_INS :
    BSRtIntern(tmpi, "QueIns", &QueIns, 2);
    break;
    case IC_QUE_INS_REV :
    BSRtIntern(tmpi, "QueInsRev", &QueInsRev, 2);
    break;
    case IC_QUE_REM :
    BSRtIntern(tmpi, "QueRem", &QueRem, 1);
    break;
    case IC_SQR :
    BSRtIntern(tmpi, "Sqr", &Sqr, 1);
    break;
    case IC_SQRT :
    BSRtIntern(tmpi, "Sqrt", &Sqrt, 1);
    break;
    case IC_ABS :
    BSRtIntern(tmpi, "Abs", &Abs, 1);
    break;
    //The integer group (KUtilsPortable.HC). SqrU64 is SqrI64: the low 64 bits of i*i are the
    //same signed or unsigned. MaxU64, MinU64 and SignI64 have no body in the image yet.
    case IC_ABS_I64 :
    BSRtIntern(tmpi, "AbsI64", &AbsI64, 1);
    break;
    case IC_SQR_I64 :
    case IC_SQR_U64 :
    BSRtIntern(tmpi, "SqrI64", &SqrI64, 1);
    break;
    case IC_MAX_I64 :
    BSRtIntern(tmpi, "MaxI64", &MaxI64, 2);
    break;
    case IC_MIN_I64 :
    BSRtIntern(tmpi, "MinI64", &MinI64, 2);
    break;
    case IC_MOD_U64 :
    BSRtIntern(tmpi, "ModU64", &ModU64, 2);
    break;
    case IC_SWAP_I64 :
    BSRtIntern(tmpi, "SwapI64", &SwapI64, 2);
    break;
    //The bit scans (KUtilsPortable.HC): -1 for zero, and the scan is over the 64 UNSIGNED bits.
    case IC_BSF :
    BSRtIntern(tmpi, "Bsf", &Bsf, 1);
    break;
    case IC_BSR :
    BSRtIntern(tmpi, "Bsr", &Bsr, 1);
    break;
    case IC_GET_RBP :
    BSRtIntern(tmpi, "GetRBP", &GetRBP, 0);
    break;
    case IC_GET_RSP :
    BSRtIntern(tmpi, "GetRSP", &GetRSP, 0);
    break;
    //ToF64/ToI64 (`_intern IC_TO_F64/IC_TO_I64`, KernelB.HH) are res_cnt-0 interns like the port
    //group: the value must reach the return register for CALL_END. Stored to res alone, the call
    //answered whatever that register held (ToI64(-87.3) read 0x41B57B0; Exp(-60.0) was a NaN).
    case IC_TO_F64 :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSACvt(tmpi, BS_A, TRUE);
    BSARetFromA(tmpi);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_TO_I64 :
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSACvt(tmpi, BS_A, FALSE);
    BSARetFromA(tmpi);
    BSStoreRes(tmpi, BS_A);
    break;
    case IC_BR_ZERO :
    BSBranch(tmpi, BS_Z, rip, FALSE);
    break;
    case IC_BR_NOT_ZERO :
    BSBranch(tmpi, BS_NZ, rip, FALSE);
    break;
    case IC_BR_MM_ZERO :
    BSBrMM(tmpi, BS_Z, rip);
    break;
    case IC_BR_MM_NOT_ZERO :
    BSBrMM(tmpi, BS_NZ, rip);
    break;
    case IC_BR_AND_ZERO :
    BSBranch(tmpi, BS_ANDZ, rip, FALSE);
    break;
    case IC_BR_AND_NOT_ZERO :
    BSBranch(tmpi, BS_ANDNZ, rip, FALSE);
    break;
    case IC_BR_BT :
    BSBrBit(tmpi, BS_ANDNZ, rip);
    break;
    case IC_BR_NOT_BT :
    BSBrBit(tmpi, BS_ANDZ, rip);
    break;
    case IC_BR_BTS :
    BSBrBitOp(tmpi, 0, BS_NZ, rip);
    break;
    case IC_BR_NOT_BTS :
    BSBrBitOp(tmpi, 0, BS_Z, rip);
    break;
    case IC_BR_BTR :
    BSBrBitOp(tmpi, 1, BS_NZ, rip);
    break;
    case IC_BR_NOT_BTR :
    BSBrBitOp(tmpi, 1, BS_Z, rip);
    break;
    case IC_BR_BTC :
    BSBrBitOp(tmpi, 2, BS_NZ, rip);
    break;
    case IC_BR_NOT_BTC :
    BSBrBitOp(tmpi, 2, BS_Z, rip);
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
    BSAJmp(tmpi, rip, BSBrAddr(tmpi));
    break;
    case IC_CALL_START :
    // ic_data: the logical registers live across the call, saved here, restored at CALL_END.
    for (i = 0; i < REG_REGS_NUM; i++)
      if (Bt(&tmpi->ic_data, i))
        BSAPushLogical(tmpi, i);
    break;
    case IC_CALL :
    if (bs_aot_rip >= 0)
      BSCall(tmpi, BS_CALL_MOD);
    else
      BSCall(tmpi, BS_CALL_IMM);
    break;
    case IC_CALL_INDIRECT2 :
    // JIT: an extern called before it is defined, through its exe_addr, read at the call.
    BSCall(tmpi, BS_CALL_MEM);
    break;
    case IC_CALL_INDIRECT :
    BSCall(tmpi, BS_CALL_SLOT);
    break;
    case IC_SET_RAX :
    // PrsFunCall's function pointer, kept in logical r0 until IC_PUSH_REGS pushes it.
    BSLoadArg(tmpi, BS_A, &tmpi->arg1);
    BSAStore(tmpi, BS_A, MDF_REG + RT_I64, REG_RAX, 0);
    break;
    case IC_PUSH_REGS :
    for (i = 0; i < REG_REGS_NUM; i++)
      if (Bt(&tmpi->ic_data, i))
        BSAPushLogical(tmpi, i);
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
    case IC_IN_U8 :
    BSPortIn(tmpi, 8);
    break;
    case IC_IN_U16 :
    BSPortIn(tmpi, 16);
    break;
    case IC_IN_U32 :
    BSPortIn(tmpi, 32);
    break;
    case IC_OUT_U8 :
    BSPortOut(tmpi, 8);
    break;
    case IC_OUT_U16 :
    BSPortOut(tmpi, 16);
    break;
    case IC_OUT_U32 :
    BSPortOut(tmpi, 32);
    break;
    case IC_LXCHG_I64 :
    BSXchg(tmpi);
    break;
    case IC_BT :
    BSBitTest(tmpi);
    break;
    //Bts/Btr/Btc: the locked forms are right unlocked ones (BSBrBitOp).
    case IC_BTS :
    case IC_LBTS :
    BSLockBit(tmpi, 0);
    break;
    case IC_BTR :
    BSLockBit(tmpi, 1);
    break;
    case IC_BTC :
    BSLockBit(tmpi, 2);
    break;
    case IC_LBTR :
    BSLockBit(tmpi, 1);
    break;
    case IC_LBTC :
    BSLockBit(tmpi, 2);
    break;
    case IC_GET_RFLAGS :
    case IC_SET_RFLAGS :
    case IC_INVLPG :
    case IC_LHLT :
    case IC_LCLI :
    case IC_LSTI :
    case IC_LPUSHFD :
    case IC_LPOPFD :
    case IC_LPAUSE :
    case IC_LINT :
    case IC_RDTSC :
    case IC_GET_RAX :
    case IC_SET_RBP :
    BSSysOp(tmpi, tmpi->ic_code);
    break;
    case IC_FS :
    BSTaskReg(tmpi, FALSE, FALSE);
    break;
    case IC_GS :
    BSTaskReg(tmpi, TRUE, FALSE);
    break;
    case IC_MOV_FS :
    BSTaskReg(tmpi, FALSE, TRUE);
    break;
    case IC_MOV_GS :
    BSTaskReg(tmpi, TRUE, TRUE);
    break;
    case IC_LTRY_ENTER :
    case IC_LTRY_LEAVE :
    case IC_LTHROW :
    BSTry(tmpi);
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
#ifdef BS_AOT
  if (emit)
    BSRtRecs(cc);
#endif
  // Every conversion the IC carries must have been applied (to an operand or result the IC
  // has: upstream converts only those too).
  i = tmpi->ic_flags & BS_CVT_FLAGS;
  if (!(tmpi->arg1.type & MDG_MASK))
    i &= ~(ICF_ARG1_TO_F64 | ICF_ARG1_TO_INT);
  if (!(tmpi->arg2.type & MDG_MASK))
    i &= ~(ICF_ARG2_TO_F64 | ICF_ARG2_TO_INT);
  if (!(tmpi->res.type & MDG_MASK))
    i &= ~(ICF_RES_TO_F64 | ICF_RES_TO_INT);
  if (i & ~bs_cvt_done)
    BSRefuse(tmpi, "an F64/integer conversion its lowering does not apply");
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
  bs_aot_rip = -1;
  if (cc->flags & CCF_AOT_COMPILE) {
#ifdef BS_AOT
    bs_aot_rip = cc->aotc->rip;
#else
    BSRefuse(tmpi, "AOT compile: this back end emits JIT code only");
#endif
  }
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
    ICToStk(cc, tmpi, rip, buf != NULL);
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
      // No lowering here reads one (they are upstream's x87 operands), but a table the front
      // end made is laid out as upstream does, so an address taken of it stays valid.
      rip = (rip + 7) & ~7;
      cm->addr = rip;
      if (buf && cm->float_consts)
        MemCpy(buf + rip, cm->float_consts, cm->num_consts *sizeof(F64));
      rip += cm->num_consts *sizeof(F64);
    }
    cm = cm->next;
  }
  //The front end stores AOT code as whole 8-byte words: the last one's tail must not be heap bytes.
  if (bs_aot_rip >= 0)
    while (rip & 7) {
      if (buf)
        buf[rip] = 0;
      rip++;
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
    if (bs_aot_rip < 0)
      BSACodeDone(buf, rip);
  }
  bs_aot_rip = -1;
  return rip;
}
