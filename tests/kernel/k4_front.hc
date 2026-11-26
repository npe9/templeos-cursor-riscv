// The K4 front-end walk, shared by tests/kernel/k4_body.hc (every arm) and the rv64 twin
// (tests/arm64/kernel_k4_rv64.hc). ISA-NEUTRAL: it needs only Print and the compiler front end.
// Every image prints the same `parsed:` / `passes:` lines, and each arm's smoke compares its
// lines with the rv64 twin's, recorded in tests/arm64/kernel_k4_ic.txt.
#define K4_LINE   "1+2*3<<2;"
#define K4_WANT   25
I64 k4_fails = 0, k4_raw = 0, k4_left = 0, k4_folded = 0, k4_ops = 0;
I64 K4Walk(CCmpCtrl *cc)
{
  //Print the live ICs; count them, the IMM_I64 K4_WANT rows and the arithmetic left over.
  CIntermediateCode *tmpi = cc->coc.coc_head.next;
  I64 n = 0, c;
  while (tmpi != &cc->coc.coc_head) {
    c = tmpi->ic_code;
    if (c != IC_NOP1 && c != IC_NOP2) {
      n++;
      Print(" %s", intermediate_code_table[c].name);
      if (c == IC_IMM_I64) {
        Print("(%d)", tmpi->ic_data);
        if (tmpi->ic_data == K4_WANT)
          k4_folded++;
      } else if ((tmpi->arg1.type & MDG_MASK) == MDF_IMM) {
        // After the passes a constant lives in an argument, not in an IMM_I64.
        Print("(imm %d)", tmpi->arg1.disp);
        if (tmpi->arg1.disp == K4_WANT)
          k4_folded++;
      }
      if (c == IC_ADD || c == IC_MUL || c == IC_SHL)
        k4_ops++;
    }
    tmpi = tmpi->next;
  }
  Print("\n");
  return n;
}

U0 K4Front(U8 *line, Bool run_passes)
{
  COptReg reg_offsets[REG_REGS_NUM];
  I64 type;
  CCmpCtrl *cc = CmpCtrlNew(line, CCF_DONT_FREE_BUF);
  QueIns(cc, Fs->last_cc);
  try {
    Lex(cc);
    COCInit(cc);
    if (PrsStmt(cc,,, CMPF_PRS_SEMICOLON))
      k4_fails |= 2;
    if (cc->coc.coc_head.next == &cc->coc.coc_head)
      k4_fails |= 4;
    else {
      cc->coc.coc_head.last->ic_flags &= ~ICF_RES_NOT_USED;
      ICAdd(cc, IC_RETURN_VAL2, 0, 0);
      ICAdd(cc, IC_RET, 0, 0);
      Print("parsed:");
      k4_raw = K4Walk(cc);
      k4_folded = 0;
      k4_ops = 0;
      if (run_passes) {
        // COCCompile's front half (Compiler/PrsLib.HC), up to OptPass789A.
        cc->pass = 0;
        COCHeaderPut(cc, 1, TRUE);
        OptPass012(cc);
        COCHeaderPut(cc, 2, TRUE);
        OptPass012(cc);
        COCHeaderPut(cc, 3, TRUE);
        OptPass3(cc, reg_offsets);
        COCHeaderPut(cc, 4, TRUE);
        OptPass4(cc, reg_offsets, &type);
        COCHeaderPut(cc, 5, TRUE);
        OptPass5(cc);
        COCHeaderPut(cc, 6, TRUE);
        OptPass6(cc);
      }
      Print("passes:");
      k4_left = K4Walk(cc);
    }
  } catch {
    Fs->catch_except = TRUE;
    Print("K4: the front end threw %c\n", Fs->except_ch);
    k4_fails |= 8;
  }
  QueRem(cc);
}
