// StkPubs.HC -- the kernel's public functions, callable from guest-compiled code on the arms
// whose guest back end is Compiler/BackStk.HC (x86-64, arm64). ISA-NEUTRAL. Include it after
// BackStk.HC; call BSPubsInit after CInit, before the first line is compiled.
//
// A host-compiled image has no hash entries for its own functions, so a line that names one is
// "undefined". Each BSPub here hands the guest FRONT END the function's prototype as text
// ("extern <proto>;" through ExePutS), so the member list, defaults and varargs members are the
// ones the front end builds itself, then wires the host address in and clears Cf_EXTERN. A
// call then lowers to IC_CALL, and BSACall passes the host's registers, which is what both a
// host function and a guest-compiled one take (BackStk.HC, THE CONVENTION).
//
// THE GATE. A prototype here is only text, and the host compiler does not check an extern
// against a definition (a later extern silently REPLACES the signature), so a wrong one would
// pass arguments the callee does not read. Every plant prints its signature as the guest front
// end built it ("proto NAME RET NARGS VA PARAMS DEFAULTS", pointers as I64); the host compiler
// prints the same line for every function the image DEFINES (HOLYC_PROTOS=<file>); and
// tests/scripts/run_kernel_smoke.sh requires every guest line to be one of the host's. A
// function the image only IMPORTS has no host line, so it cannot be planted by mistake.
// Class-pointer parameters are written as U8 * here: the guest table has no kernel classes,
// and the calling convention sees only an 8-byte slot. A NULL default is written 0: the
// guest table has no kernel macros either (NULL there is an "Invalid lval", and the extern
// is left with NO members).
#define BS_PUBS_KERNEL 66
I64 bs_pubs_planted = 0, bs_pubs_bad = 0;
U8 *BSPubRt(CHashClass *c)
{
  if (!c)
    return "?";
  if (c->ptr_stars_cnt)
    return "I64";
  switch (c->raw_type) {
    case RT_I0 :
    return "I0";
    case RT_U0 :
    return "U0";
    case RT_I8 :
    return "I8";
    case RT_U8 :
    return "U8";
    case RT_I16 :
    return "I16";
    case RT_U16 :
    return "U16";
    case RT_I32 :
    return "I32";
    case RT_U32 :
    return "U32";
    case RT_I64 :
    return "I64";
    case RT_U64 :
    return "U64";
    case RT_F64 :
    return "F64";
  }
  return "?";
}

I64 BSPubArgs(CHashFun *f)
{
  //The members a call passes: a varargs function's arg_cnt leaves out its argc and argv
  //members, which the host's count (and its calling convention) includes.
  if (Bt(&f->flags, Ff_DOT_DOT_DOT))
    return f->arg_cnt + 2;
  return f->arg_cnt;
}

U0 BSPubPrint(CHashFun *f)
{
  //The line HOLYC_PROTOS writes for the same function (host/compiler.c).
  CMemberLst *m = f->member_lst_and_root;
  I64 k, any = 0, n = BSPubArgs(f);
  Print("proto %s %s %d %d ", f->str, BSPubRt(f->return_class), n, Bt(&f->flags, Ff_DOT_DOT_DOT));
  if (!n)
    Print("-");
  for (k = 0; k < n && m; k++) {
    if (k)
      Print(",");
    Print("%s", BSPubRt(m->member_class));
    m = m->next;
  }
  Print(" ");
  m = f->member_lst_and_root;
  for (k = 0; k < n && m; k++) {
    if (m->flags & MLF_STR_DFT_AVAILABLE) {
      if (any)
        Print(",");
      Print("%d=s", k);
      any = 1;
    } else if (m->flags & MLF_DFT_AVAILABLE) {
      if (any)
        Print(",");
      Print("%d=%d", k, m->dft_val);
      any = 1;
    }
    m = m->next;
  }
  if (!any)
    Print("-");
  Print("\n");
}

Bool BSPubIdent(I64 c)
{
  return c == '_' || (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

CHashFun *BSPub(U8 *proto, U8 *addr)
{
  //Plant one function: <proto> is its HolyC prototype without "extern" or ';'.
  U8 name[64];
  U8 *src;
  CHashFun *f;
  I64 i = 0, j, e;
  while (proto[i] && proto[i] != '(')
    i++;
  j = i;
  while (j > 0 && proto[j - 1] == ' ')
    j--;
  e = j;
  while (j > 0 && BSPubIdent(proto[j - 1]))
    j--;
  if (e == j || e - j >= 64) {
    Print("pub: no name in '%s'\n", proto);
    bs_pubs_bad++;
    return NULL;
  }
  MemCpy(name, proto + j, e - j);
  name[e - j] = 0;
  if (!addr) {
    Print("pub %s: no address\n", name);
    bs_pubs_bad++;
    return NULL;
  }
  if (HashFind(name, Fs->hash_table, HTT_FUN)) {
    Print("pub %s: already in the table\n", name);
    bs_pubs_bad++;
    return NULL;
  }
  src = MStrPrint("extern %s;", proto);
  ExePutS(src);
  Free(src);
  f = HashFind(name, Fs->hash_table, HTT_FUN);
  if (!f || !Bt(&f->flags, Cf_EXTERN)) {
    Print("pub %s: the prototype did not plant\n", name);
    bs_pubs_bad++;
    return NULL;
  }
  // The prototype's own parameter count (commas + 1; "..." is argc and argv): a parse error
  // in the prototype leaves the extern planted with fewer members, and ExePutS answers 0
  // either way.
  e = 0;
  j = 0;
  for (i = 0; proto[i]; i++) {
    if (proto[i] == '(')
      j = 1;
    else if (j == 1 && proto[i] != ' ' && proto[i] != ')')
      j = 2;
    if (proto[i] == ',')
      e++;
  }
  if (j == 2)
    e++;
  if (StrFind("...", proto))
    e++;
  if (BSPubArgs(f) != e) {
    Print("pub %s: %d members, the prototype has %d\n", name, BSPubArgs(f), e);
    bs_pubs_bad++;
    return NULL;
  }
  f->exe_addr = addr;
  LBtr(&f->flags, Cf_EXTERN);
  f->type |= HTF_PUBLIC;
  bs_pubs_planted++;
  BSPubPrint(f);
  return f;
}
// THE HOST'S INTRINSIC NAMES, at the prompt. Kernel/KUtilsPortable.HC and the exec cases declare
// `_intern IC_PORT_IN_U8 U8 PortInU8(I64 port);` and the like, with the HOST compiler's names
// (host/holyc_compiler.h, which numbers them 0xC0 up). The guest numbers the same operations in
// CompilerA.HH under stock names (IC_IN_U8, IC_SWAP_I64, IC_RDTSC...), and the prompt's table
// has no IC_ names at all, so the declaration alone failed to PARSE ("Invalid lval") even in a
// source that never calls the function (K6: 12 exec cases stopped there). Each name is planted
// as a #define of the guest's own code, in the prompt's table only: a #define in a header the
// host also reads would rename the host's intrinsic (an IC_INVLPG define once did). A call
// site then reaches the back end, which lowers the IC or REFUSES it by name.
U0 BSInternName(U8 *host_name, I64 guest_ic)
{
  U8 *src = MStrPrint("#define %s %d\n", host_name, guest_ic);
  ExePutS(src);
  Free(src);
}

U0 BSInternDecl(U8 *fmt, I64 guest_ic)
{
  U8 *src = MStrPrint(fmt, guest_ic);
  ExePutS(src);
  Free(src);
}

U0 BSHostIcNames()
{
  // Into Fs->hash_table, whichever table that is: the prompt's, or a Cmp's (BSCmpNames).
  BSInternName("IC_PORT_IN_U8", IC_IN_U8);
  BSInternName("IC_PORT_IN_U16", IC_IN_U16);
  BSInternName("IC_PORT_IN_U32", IC_IN_U32);
  BSInternName("IC_PORT_OUT_U8", IC_OUT_U8);
  BSInternName("IC_PORT_OUT_U16", IC_OUT_U16);
  BSInternName("IC_PORT_OUT_U32", IC_OUT_U32);
  //IC_XCHG_I64 is an ATOMIC exchange returning the old value: the guest's own IC_LXCHG_I64
  //(CompilerA.HH), NOT IC_SWAP_I64, which is stock SwapI64(I64 *n1,I64 *n2), a non-atomic swap
  //of two pointees. Named apart so the host, which reads CompilerA.HH too, keeps its own.
  BSInternName("IC_XCHG_I64", IC_LXCHG_I64);
  BSInternName("IC_LOCK_BTS", IC_LBTS);
  BSInternName("IC_LOCK_BTR", IC_LBTR);
  BSInternName("IC_LOCK_BTC", IC_LBTC);
  BSInternName("IC_GET_FLAGS", IC_GET_RFLAGS);
  BSInternName("IC_SET_FLAGS", IC_SET_RFLAGS);
  BSInternName("IC_INVLPG", IC_INVLPG);
  BSInternName("IC_GET_TSC", IC_RDTSC);
  BSInternDecl("public _intern %d U0 HltPrim();\n", IC_LHLT);
  BSInternDecl("public _intern %d U0 CliPrim();\n", IC_LCLI);
  BSInternDecl("public _intern %d U0 StiPrim();\n", IC_LSTI);
  BSInternDecl("public _intern %d U0 PushFdPrim();\n", IC_LPUSHFD);
  BSInternDecl("public _intern %d U0 PopFdPrim();\n", IC_LPOPFD);
  BSInternDecl("public _intern %d U0 PausePrim();\n", IC_LPAUSE);
}

U0 BSInternNames()
{
  BSHostIcNames;
  // KernelB.HH's conversions, which kernel sources call without declaring (KUtilsPortable's
  // Exp/Ln), and the host's `HLT;` statement (SysHlt) as a call to a planted intern. The
  // define is the prompt's only: a halt in an asm{} block is spelled `hlt` (case matters to a
  // macro, not to the assembler's mnemonic match).
  BSInternDecl("public _intern %d I64 ToI64(F64 d);\n", IC_TO_I64);
  BSInternDecl("public _intern %d F64 ToF64(I64 i);\n", IC_TO_F64);
  ExePutS("#define HLT HltPrim()\n");
  ExePutS("#define CLI CliPrim()\n");
  ExePutS("#define STI StiPrim()\n");
  ExePutS("#define PUSHFD PushFdPrim()\n");
  ExePutS("#define POPFD PopFdPrim()\n");
  ExePutS("#define PAUSE PausePrim()\n");
  // The host's `lock` statement: a spin acquire of ONE word before the statement and a release
  // after it, the word's address planted as STMT_LOCK_ADDR (host/backend/target.h). The front
  // end calls these two when it finds them (PrsStmt.HC PrsLockStmt); the exchange is the
  // atomic IC_LXCHG_I64 every stack arm already lowers. One word per prompt image.
  BSInternDecl("public _intern %d I64 StmtLockXchg(I64 *dst,I64 d);\n", IC_LXCHG_I64);
  ExePutS("I64 bs_stmt_lock;\n");
  ExePutS("U0 StmtLockEnter(){while (StmtLockXchg(&bs_stmt_lock,1)) {}}\n");
  ExePutS("U0 StmtLockLeave(){StmtLockXchg(&bs_stmt_lock,0);}\n");
  ExePutS("#define STMT_LOCK_ADDR (&bs_stmt_lock)\n");
  // The host's try/catch/throw (PrsStmt.HC PrsTryBlk takes the host path when ThrowPrim is
  // planted; BackStk.HC BSTry). throw() stores the code twice, as the host's IC_THROW does: into
  // the prompt's own task block and through Fs, the cell a catcher reads; a program may point Fs
  // elsewhere (x_try does), so the prompt's Fs is its OWN global, never the image's, whose
  // hash_table the compiler reads after the line runs. With no handler in the line, the throw
  // goes to the image's own (BSThrowHost).
  BSInternDecl("public _intern %d U0 ThrowPrim();\n", IC_LTHROW);
  ExePutS("class CTask {I64 except_ch; I64 catch_except; I64 except_callers[8];};\n");
  ExePutS("CTask bs_task;\n");
  ExePutS("CTask *Fs;\n");
  ExePutS("Fs=&bs_task;\n");
  ExePutS("U0 throw(I64 ch=0){bs_task.except_ch=ch; if (Fs) Fs->except_ch=ch;" " if (!BSTryTop) BSThrowHost(ch); ThrowPrim;}\n");
  // and KernelA.HH's own first constants, which every kernel source assumes (x_lbit stopped at
  // an undefined FALSE)
  BSInternName("NULL", NULL);
  BSInternName("TRUE", TRUE);
  BSInternName("FALSE", FALSE);
  BSInternName("ON", ON);
  BSInternName("OFF", OFF);
}
// A Cmp looks names up in cmp.asm_hash and never in the prompt's table, so the host's names go
// there too (rv64's twin: RVExePubHostNamesIn, RVExePubs.HC). Only what a project cannot bring
// itself: its own headers define CTask, Fs, throw and TRUE. The statement words carry their ';'
// here, because kernel sources write `PUSHFD` alone on its line with none. The prototypes' types
// come from the same table (CInit put them there). ExePutS does not throw a compile error, so
// Fs->hash_table is always put back; a name that did not plant is counted in bs_pubs_bad.
U0 BSCmpWord(U8 *word, U8 *body)
{
  U8 *src = MStrPrint("#define %s %s\n", word, body);
  ExePutS(src);
  Free(src);
  if (!HashSingleTableFind(word, cmp.asm_hash, HTT_DEFINE_STR)) {
    Print("Cmp name %s: did not plant\n", word);
    bs_pubs_bad++;
  }
}

U0 BSCmpNames()
{
  CHashTable *task_table = Fs->hash_table;
  if (!cmp.asm_hash || task_table == cmp.asm_hash) {
    Print("Cmp names: no table of the compiler's own\n");
    bs_pubs_bad++;
    return;
  }
  Fs->hash_table = cmp.asm_hash;
  BSHostIcNames;
  BSInternDecl("public _intern %d U0 IntPrim();\n", IC_LINT);
  BSCmpWord("INT", "IntPrim");
  //`INT n`: PrsStmt reads the number after it, so there is no ';' here.
  BSCmpWord("HLT", "HltPrim;");
  BSCmpWord("CLI", "CliPrim;");
  BSCmpWord("STI", "StiPrim;");
  BSCmpWord("PUSHFD", "PushFdPrim;");
  BSCmpWord("POPFD", "PopFdPrim;");
  BSCmpWord("PAUSE", "PausePrim;");
  //x86 statements with no meaning here, which the host skips (host/parser.c, the same eight).
  BSCmpWord("CLD", ";");
  BSCmpWord("STD", ";");
  BSCmpWord("MOV_RAX_CR2", ";");
  BSCmpWord("MOV_CR2_RAX", ";");
  BSCmpWord("MOV_RAX_CR3", ";");
  BSCmpWord("MOV_CR3_RAX", ";");
  BSCmpWord("WBINVD", ";");
  BSCmpWord("INVD", ";");
  //try/catch with the prompt's semantics (PrsStmt.HC PrsTryHost), on the same chain of handlers:
  //a module's throw() is its own, or an import of the prompt's.
  BSInternDecl("public _intern %d U0 ThrowPrim();\n", IC_LTHROW);
  Fs->hash_table = task_table;
}
// What a #exe{} body needs. PrsStreamBlk compiles it against Fs->hash_table and not the project's
// table, so a project's own KernelA.HH does not help it (rv64's twin: RVExePubExeIn). ON and OFF
// are BSInternNames'.
U0 BSExeNames()
{
  BSPub("U8 Option(I64 num,U8 val)", &Option);
  BSPub("U0 StreamPrint(U8 *fmt,...)", &StreamPrint);
  BSPub("U0 StreamDir()", &StreamDir);
  BSPub("U8 Cd(U8 *dirname=0,U8 make_dirs=0)", &Cd);
  DefineLoad("__DIR__", "#exe{StreamDir;}");
  BSInternName("OPTf_ECHO", OPTf_ECHO);
  BSInternName("OPTf_TRACE", OPTf_TRACE);
  BSInternName("OPTf_WARN_UNUSED_VAR", OPTf_WARN_UNUSED_VAR);
  BSInternName("OPTf_WARN_PAREN", OPTf_WARN_PAREN);
  BSInternName("OPTf_WARN_DUP_TYPES", OPTf_WARN_DUP_TYPES);
  BSInternName("OPTf_WARN_HEADER_MISMATCH", OPTf_WARN_HEADER_MISMATCH);
  BSInternName("OPTf_EXTERNS_TO_IMPORTS", OPTf_EXTERNS_TO_IMPORTS);
  BSInternName("OPTf_KEEP_PRIVATE", OPTf_KEEP_PRIVATE);
  BSInternName("OPTf_NO_REG_VAR", OPTf_NO_REG_VAR);
  BSInternName("OPTf_GLBLS_ON_DATA_HEAP", OPTf_GLBLS_ON_DATA_HEAP);
  BSInternName("OPTf_NO_BUILTIN_CONST", OPTf_NO_BUILTIN_CONST);
  BSInternName("OPTf_USE_IMM64", OPTf_USE_IMM64);
}

// The run-time names a module imports (BackStk.HC BSRtAddr), where Load looks them up. Pow is one
// too; its BSPub line plants it.
U0 BSRtName(U8 *name, U8 *addr)
{
  CHashExport *e;
  if (HashFind(name, Fs->hash_table, HTT_EXPORT_SYS_SYM))
    return;
  e = CAlloc(sizeof(CHashExport));
  e->str = StrNew(name);
  e->type = HTT_EXPORT_SYS_SYM | HTF_IMM;
  e->val = addr;
  HashAdd(e, Fs->hash_table);
}

U0 BSRtNames()
{
#ifdef BS_AOT
  BSRtName("bs_try_top", &bs_try_top);
  BSRtName("bs_fs_slot", &Fs);
  BSRtName("bs_gs_slot", &Gs);
  BSARtNames;
#endif
}

U0 BSThrowHost(I64 ch)
{
  throw(ch);
}

I64 BSPubsInit()
{
  //Chain the task's table to the compiler's (the opcode and type names), then plant. Returns
  //the number planted; BS_PUBS_KERNEL is the number of BSPub lines below.
  I64 n0 = bs_pubs_planted;
  if (cmp.asm_hash)
    cmp.asm_hash->next = NULL;
  if (adam_task->hash_table != cmp.asm_hash)
    adam_task->hash_table->next = cmp.asm_hash;
  BSPub("U0 Print(U8 *fmt,...)", &Print);
  BSPub("U0 PutChars(U64 ch)", &PutChars);
  BSPub("I64 StrLen(U8 *st)", &StrLen);
  BSPub("I64 StrCmp(U8 *a,U8 *b)", &StrCmp);
  BSPub("I64 StrNCmp(U8 *a,U8 *b,I64 n)", &StrNCmp);
  BSPub("I64 StrICmp(U8 *a,U8 *b)", &StrICmp);
  BSPub("U8 *StrCpy(U8 *dst,U8 *src)", &StrCpy);
  BSPub("U8 *StrNew(U8 *buf,U8 *mem_task=0)", &StrNew);
  BSPub("U8 *StrFind(U8 *needle,U8 *haystack_str,I64 flags=0)", &StrFind);
  BSPub("U8 *StrPrint(U8 *dst,U8 *fmt,...)", &StrPrint);
  BSPub("U8 *CatPrint(U8 *_dst,U8 *fmt,...)", &CatPrint);
  BSPub("U8 *MStrPrint(U8 *fmt,...)", &MStrPrint);
  BSPub("I64 Str2I64(U8 *st,I64 radix=10,U8 **_end_ptr=0)", &Str2I64);
  BSPub("U8 *MAlloc(I64 size,U8 *mem_task=0)", &MAlloc);
  BSPub("U8 *CAlloc(I64 size,U8 *mem_task=0)", &CAlloc);
  BSPub("U0 Free(U8 *ptr)", &Free);
  BSPub("I64 MSize(U8 *src)", &MSize);
  BSPub("U8 *MemCpy(U8 *dst,U8 *src,I64 cnt)", &MemCpy);
  BSPub("U8 *MemSet(U8 *dst,I64 val,I64 cnt)", &MemSet);
  BSPub("I64 MemCmp(U8 *ptr1,U8 *ptr2,I64 cnt)", &MemCmp);
  BSPub("I64 ToUpper(I64 c)", &ToUpper);
  //The queue ops (Kernel/KUtilsPortable.HC): what IC_QUE_* call (BackStk.HC BSRtIntern).
  BSPub("U0 QueInit(I64 *head)", &QueInit);
  BSPub("U0 QueIns(I64 *entry,I64 *pred)", &QueIns);
  BSPub("U0 QueInsRev(I64 *entry,I64 *succ)", &QueInsRev);
  BSPub("U0 QueRem(I64 *entry)", &QueRem);
  //The integer interns' bodies (KUtilsPortable.HC): what IC_ABS_I64, IC_SQR_I64/U64, IC_MAX_I64,
  //IC_MIN_I64, IC_MOD_U64 and IC_SWAP_I64 call.
  BSPub("I64 AbsI64(I64 v)", &AbsI64);
  BSPub("I64 SqrI64(I64 i)", &SqrI64);
  BSPub("I64 MaxI64(I64 a,I64 b)", &MaxI64);
  BSPub("I64 MinI64(I64 a,I64 b)", &MinI64);
  BSPub("U64 ModU64(U64 *q,U64 d)", &ModU64);
  BSPub("U0 SwapI64(I64 *n1,I64 *n2)", &SwapI64);
  //IC_BSF and IC_BSR's bodies (KUtilsPortable.HC)
  BSPub("I64 Bsf(I64 v)", &Bsf);
  BSPub("I64 Bsr(I64 v)", &Bsr);
  //IC_GET_RBP and IC_GET_RSP's bodies (Kernel/Arch/<isa>/ArchStack.HC)
  BSPub("U8 *GetRBP()", &GetRBP);
  BSPub("U8 *GetRSP()", &GetRSP);
  //try/throw at the prompt (BSInternNames' throw()): the innermost handler record, and the
  //image's own throw for a line with none
  BSPub("I64 BSTryTop()", &BSTryTop);
  BSPub("U0 BSThrowHost(I64 ch)", &BSThrowHost);
  //The bit strings (Kernel/KUtilsPortable.HC bodies; Btc has none). Byte-addressed: on a
  //big-endian arm the guest front end mirrors the index at the call (M12b).
  //Bool is spelled U8: the host's Bool is U8, the guest table's I8 (CInit), and a planted
  //signature must be the host's.
  BSPub("U8 Bt(U8 *bit_field,I64 bit)", &Bt);
  BSPub("U8 Bts(U8 *bit_field,I64 bit)", &Bts);
  BSPub("U8 Btr(U8 *bit_field,I64 bit)", &Btr);
  BSPub("U8 BEqu(U8 *bit_field,I64 bit,I64 val)", &BEqu);
  BSPub("U8 LBts(U8 *bit_field,I64 bit)", &LBts);
  BSPub("U8 LBtr(U8 *bit_field,I64 bit)", &LBtr);
  BSPub("U8 LBtc(U8 *bit_field,I64 bit)", &LBtc);
  BSPub("U8 LBEqu(U8 *bit_field,I64 bit,I64 val)", &LBEqu);
  //The F64 library: ordinary functions on these arms, not intrinsics (upstream's x87
  //_intern ICs). Sqrt/Sqr/Abs and Floor/Trunc/Round are this ISA's bodies
  //(Kernel/Arch/<isa>/ArchF64.HC, ArchUtils.HC); the rest is portable HolyC
  //(KMathPortable.HC, KUtilsPortable.HC). Pow is also what a`b calls (BackStk.HC BSPower).
  BSPub("F64 Sqrt(F64 d)", &Sqrt);
  BSPub("F64 Sqr(F64 d)", &Sqr);
  BSPub("F64 Abs(F64 d)", &Abs);
  BSPub("F64 Floor(F64 d)", &Floor);
  BSPub("F64 Ceil(F64 d)", &Ceil);
  BSPub("F64 Round(F64 d)", &Round);
  BSPub("F64 Trunc(F64 d)", &Trunc);
  BSPub("F64 Exp(F64 d)", &Exp);
  BSPub("F64 Ln(F64 d)", &Ln);
  BSPub("F64 Log2(F64 d)", &Log2);
  BSPub("F64 Log10(F64 d)", &Log10);
  BSPub("F64 Pow10(F64 d)", &Pow10);
  BSPub("F64 Sin(F64 d)", &Sin);
  BSPub("F64 Cos(F64 d)", &Cos);
  BSPub("F64 Tan(F64 d)", &Tan);
  BSPub("F64 ATan(F64 d)", &ATan);
  BSPub("F64 Pow(F64 base,F64 power)", &Pow);
  BSInternNames;
  BSExeNames;
  BSCmpNames;
  BSRtNames;
  return bs_pubs_planted - n0;
}
