// The m68k guest compiles its own kernel: Cmp("A:/Kernel/Kernel_m68k") on the m68k guest, which
// writes A:/Kernel/Kernel_m68k.BIN.Z. tests/scripts/m68k_guest_boot.sh boots that BIN. The disk is
// the tracked Kernel/Compiler/Adam sources (tools/mk_redsea_seed_img.py).
#include "kernel_up.hc"
#define CMP_ARCH_DIR "m68k"
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_m68k.HC"
#include "/Compiler/BackStk.HC"
#include "/Compiler/StkPubs.HC"
#define GCMP_PRJ "A:/Kernel/Kernel_m68k"
#define GCMP_STACK 0x1000000
I64 gcmp_errs = -1;
U0 GCmpPlant()
{
  // What rv64's RVExePubHostNamesIn / RVExePubExeIn give a Cmp: the host's intrinsic names and
  // statement words in the compiler's own table, and the #exe{} helpers in the task's.
  CHashTable *t = Fs->hash_table;
  BSPub("U8 Option(I64 num,U8 val)", &Option);
  BSPub("U0 StreamPrint(U8 *fmt,...)", &StreamPrint);
  BSPub("U8 Cd(U8 *dirname=0,U8 make_dirs=0)", &Cd);
  BSPub("U0 StreamDir()", &StreamDir);
  DefineLoad("__DIR__", "#exe{StreamDir;}");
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
  Fs->hash_table = cmp.asm_hash;
  BSInternDecl("public _intern %d U0 IntPrim();\n", IC_LINT);
  ExePutS("#define INT IntPrim\n");
  BSInternName("IC_PORT_IN_U8", IC_IN_U8);
  BSInternName("IC_PORT_IN_U16", IC_IN_U16);
  BSInternName("IC_PORT_IN_U32", IC_IN_U32);
  BSInternName("IC_PORT_OUT_U8", IC_OUT_U8);
  BSInternName("IC_PORT_OUT_U16", IC_OUT_U16);
  BSInternName("IC_PORT_OUT_U32", IC_OUT_U32);
  BSInternName("IC_XCHG_I64", IC_LXCHG_I64);
  BSInternName("IC_LOCK_BTS", IC_LBTS);
  BSInternName("IC_LOCK_BTR", IC_LBTR);
  BSInternName("IC_LOCK_BTC", IC_LBTC);
  BSInternName("IC_GET_FLAGS", IC_GET_RFLAGS);
  BSInternName("IC_SET_FLAGS", IC_SET_RFLAGS);
  BSInternName("IC_GET_TSC", IC_RDTSC);
  BSInternDecl("public _intern %d U0 HltPrim();\n", IC_LHLT);
  BSInternDecl("public _intern %d U0 CliPrim();\n", IC_LCLI);
  BSInternDecl("public _intern %d U0 StiPrim();\n", IC_LSTI);
  BSInternDecl("public _intern %d U0 PushFdPrim();\n", IC_LPUSHFD);
  BSInternDecl("public _intern %d U0 PopFdPrim();\n", IC_LPOPFD);
  BSInternDecl("public _intern %d U0 PausePrim();\n", IC_LPAUSE);
  ExePutS("#define HLT HltPrim;\n");
  ExePutS("#define CLI CliPrim;\n");
  ExePutS("#define STI StiPrim;\n");
  ExePutS("#define PUSHFD PushFdPrim;\n");
  ExePutS("#define POPFD PopFdPrim;\n");
  ExePutS("#define PAUSE PausePrim;\n");
  Fs->hash_table = t;
}

U0 GCmpRun(I64 arg)
{
  no_warn arg;
  CInit;
  BSPubsInit;
  GCmpPlant;
  Print("GCMP START %s\n", GCMP_PRJ);
  gcmp_errs = Cmp(GCMP_PRJ);
  Print("GCMP DONE errs=%d\n", gcmp_errs);
}
I64 main()
{
  U8 *stk;
  KUp;
  RVTrapInit;
  RVMountVirtioDisk('A');
  Cd("A:/");
  stk = MAlloc(GCMP_STACK);
  M68kCallOnStack((stk(I64) + GCMP_STACK) & ~15, &GCmpRun, 0);
  return 0x4B43;
}
