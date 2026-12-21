// Cmp on the m68k guest: sources written to the RedSea disk, compiled to .BIN modules by the
// guest's own compiler (Compiler/BackStk.HC, AOT), Loaded from the disk and called.
//   Two.PRJ  two functions and a global, callee first; compiled twice (the host compares the files)
//   Fwd.PRJ  a forward and a recursive call, an import of each kind, strings, a switch, a function
//            pointer, a literal address, a top-level statement, and code across a 64 KiB block
//   Rt.PRJ   what needs a run-time helper of the image: division, F64 conversions, a`b, GetTSC,
//            try/catch/throw. Compiler and loader are ONE image here, so a compiling image's address
//            left in the module would run right: the host finds each import in the file, and its
//            field empty (the control kernel_aot_rt_control.hc goes red only there)
//   Asm.PRJ  asm{} blocks: called before and after they are assembled, through a pointer and from the
//            image; x86 blocks in it are dropped, as the host drops them. The host compares the bytes
//   Task.PRJ Fs and Gs (IC_FS, IC_MOV_FS, IC_GS, IC_MOV_GS) under its own names: members of every width
//            at their offsets, after the image points Fs at another task and Gs at another CPU block
//   Post.PRJ StrLen (IC_STRLEN, an import of the image's StrLen) and post-steps through pointers:
//            *d++=*s++ on locals by value, *cp->h++ through a pointer, *ps_w++/-- on a module global
//            (ASSIGN_PP folds its address, DEREF_PP does not in AOT), each at its pointee's width
//            Bt in a branch and LBtr on fields by address: a local, a pointer, a global
//   Que.PRJ the interns that are calls to the image's own functions (BackStk.HC BSRtIntern), each an
//            import by name: QueInit/QueIns/QueInsRev/QueRem walked in ring order, ToUpper, and
//            Sqr/Sqrt/Abs (no CALL_START: their value is their res); and Bts/Btr/Btc/Bt by value and
//            in branches on an I16 local; the integer ones (AbsI64, SqrI64 for SqrI64 and SqrU64,
//            MaxI64, MinI64, ModU64, SwapI64), Bsf/Bsr, GetRBP/GetRSP, and `--x` in a branch
//   Bad*.PRJ blocks with no place in a module: an error each, and no BIN
// A module that read and wrote its global through the same WRONG address would agree with itself,
// so the module's stores are read here through the export's address, and the reverse.
// The host judges the files: tests/kernel/redsea_img.py check-aot.
#include "kernel_up.hc"
#define CMP_ARCH_DIR "m68k"
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_m68k.HC"
#include "/Compiler/BackStk.HC"
#include "/Compiler/StkPubs.HC"
#define AOT_PASS  0x4B41
#define AOT_STACK 0x100000
#define AOT_LIT   0x1E000000
I64 aot_fails = 0;
I64 aot_host_g = 0x0500000006;
I64 AotHost(I64 a, I64 b)
{
  return a * 1000 + b + aot_host_g;
}

U0 AotSym(U8 *name, I64 val)
{
  //A kernel symbol a module imports by name.
  CHashExport *e = CAlloc(sizeof(CHashExport));
  e->str = StrNew(name);
  e->type = HTT_EXPORT_SYS_SYM | HTF_IMM;
  e->val = val;
  HashAdd(e, Fs->hash_table);
}

I64 AotVal(U8 *name)
{
  CHashExport *e = HashFind(name, Fs->hash_table, HTT_EXPORT_SYS_SYM);
  if (!e) {
    Print("AOT: no export %s\n", name);
    aot_fails++;
    return 0;
  }
  return e->val;
}

U0 AotIs(U8 *what, I64 got, I64 want)
{
  if (got != want) {
    Print("AOT: %s is %X, want %X\n", what, got, want);
    aot_fails++;
  }
}

I64 AotCall(U8 *name, I64 a, I64 b)
{
  I64 (*f2)(I64 a, I64 b);
  f2 = AotVal(name);
  if (!f2)
    return 0;
  return (*f2)(a, b);
}

I64 AotCall1(U8 *name, I64 a)
{
  I64 (*f1)(I64 a);
  f1 = AotVal(name);
  if (!f1)
    return 0;
  return (*f1)(a);
}

I64 AotCmp(U8 *prj, U8 *src, U8 *bin)
{
  FileWrite(prj, src, StrLen(src));
  return Cmp(prj,, bin);
}

Bool AotLoad(U8 *bin)
{
  CBinFile *bfh = NULL;
  DskChg('A'); //from the disk, not from what this mount remembers
  try {
    bfh = Load(bin);
  } catch {
    Print("AOT: Load threw %c\n", Fs->except_ch);
    Fs->catch_except = TRUE;
  }
  if (bfh)
    return TRUE;
  Print("AOT: %s not loaded\n", bin);
  aot_fails++;
  return FALSE;
}

U0 AotTwo()
{
  I64 *g;
  U8 *src = "I64 two_g=5;\n"
        "I64 TwoMul(I64 a,I64 b)\n{\n  two_g=two_g+a;\n  return a*b;\n}\n"
        "I64 TwoSum(I64 n)\n{\n  I64 i,s=0;\n  for (i=1;i<=n;i++)\n    s+=TwoMul(i,3);\n  two_g+=1000;\n  return s+two_g;\n}\n";
  AotIs("Two.PRJ errors", AotCmp("A:/Two.PRJ", src, "A:/Two.BIN"), 0);
  AotIs("Two.PRJ errors, again", Cmp("A:/Two.PRJ",, "A:/Two2.BIN"), 0);
  if (!AotLoad("A:/Two.BIN"))
    return;
  g = AotVal("two_g");
  if (!g)
    return;
  AotIs("two_g as loaded", *g, 5);
  AotIs("TwoMul(7,0x100000001)", AotCall("TwoMul", 7, 0x100000001), 0x700000007);
  AotIs("two_g after TwoMul", *g, 12);
  *g = 100;
  AotIs("TwoSum(4)", AotCall1("TwoSum", 4), 30 + 110 + 1000);
  *g = 0x200000000;
  AotIs("TwoSum(10)", AotCall1("TwoSum", 10), 165 + 0x200000000 + 55 + 1000);
  AotIs("two_g at the end", *g, 0x200000000 + 55 + 1000);
}

U0 AotFwd()
{
  I64 *lit = AOT_LIT, i;
  U8 *src = "import I64 AotHost(I64 a,I64 b);\nimport I64 aot_host_g;\nextern I64 FwdLater(I64 a,I64 b);\n"
        "I64 fwd_main=0;\nU8 *fwd_s=\"module\";\n"
        "I64 FwdTop(I64 a)\n{\n  return FwdLater(a,1)+FwdLater(a,2);\n}\n"
        "I64 FwdLater(I64 a,I64 b)\n{\n  return a*10+b;\n}\n"
        "I64 FwdFact(I64 n)\n{\n  if (n<2)\n    return 1;\n  return n*FwdFact(n-1);\n}\n"
        "I64 FwdHost(I64 a,I64 b)\n{\n  aot_host_g=aot_host_g+1;\n  return AotHost(a,b);\n}\n"
        "I64 FwdStr(I64 i)\n{\n  U8 *s=\"local\";\n  return s[i]*256+fwd_s[i];\n}\n"
        "I64 FwdSwitch(I64 i)\n{\n  switch (i) {\n    case 1: return 11;\n    case 2: return 22;\n    case 4: return 44;\n  }\n  return 99;\n}\n"
        "I64 FwdPtr(I64 a)\n{\n  I64 (*f)(I64 a,I64 b)=&FwdLater;\n  return (*f)(a,7);\n}\n"
        "U0 FwdPoke(I64 v)\n{\n  *0x1E000000(I64 *)=v;\n}\n"
        "U8 fwd_pad[0xF700];\n"
        "I64 FwdPad(I64 n)\n{\n  I64 i,s=0;\n  for (i=0;i<n;i++) {\n"
        "    s=s*3+i; s=s^0x1234567; s=s+FwdTop(i); s=s*5-i; s=s^0x7654321; s=s+FwdTop(i);\n"
        "    s=s*3+i; s=s^0x1234567; s=s+FwdTop(i); s=s*5-i; s=s^0x7654321; s=s+FwdTop(i);\n"
        "    s=s*3+i; s=s^0x1234567; s=s+FwdTop(i); s=s*5-i; s=s^0x7654321; s=s+FwdTop(i);\n"
        "    s=s*3+i; s=s^0x1234567; s=s+FwdTop(i); s=s*5-i; s=s^0x7654321; s=s+FwdTop(i);\n"
        "  }\n  return s;\n}\n"
        "fwd_main+=3;\n";
  I64 s, j, t;
  AotSym("AotHost", &AotHost);
  AotSym("aot_host_g", &aot_host_g);
  AotIs("Fwd.PRJ errors", AotCmp("A:/Fwd.PRJ", src, "A:/Fwd.BIN"), 0);
  if (!AotLoad("A:/Fwd.BIN"))
    return;
  lit = AotVal("fwd_main");
  if (lit)
    AotIs("fwd_main (the top-level statement)", *lit, 3);
  AotIs("FwdTop(4)", AotCall1("FwdTop", 4), 83);
  AotIs("FwdFact(15)", AotCall1("FwdFact", 15), 1307674368000);
  AotIs("FwdHost(2,3)", AotCall("FwdHost", 2, 3), 2003 + 0x0500000007);
  AotIs("aot_host_g", aot_host_g, 0x0500000007);
  AotIs("FwdStr(2)", AotCall1("FwdStr", 2), 'c' * 256 + 'd');
  AotIs("FwdSwitch(2)", AotCall1("FwdSwitch", 2), 22);
  AotIs("FwdSwitch(3)", AotCall1("FwdSwitch", 3), 99);
  AotIs("FwdSwitch(4)", AotCall1("FwdSwitch", 4), 44);
  AotIs("FwdPtr(6)", AotCall1("FwdPtr", 6), 67);
  lit = AOT_LIT;
  *lit = 0;
  AotCall1("FwdPoke", 0x1122334455667788);
  AotIs("the literal address", *lit, 0x1122334455667788);
  //The straddling function's twin. Its code must lie on both sides of module offset 0x10000.
  s = 0;
  for (i = 0; i < 5; i++) {
    t = i * 20 + 3;
    for (j = 0; j < 4; j++) {
      s = s * 3 + i;
      s = s ^ 0x1234567;
      s = s + t;
      s = s * 5 - i;
      s = s ^ 0x7654321;
      s = s + t;
    }
  }
  AotIs("FwdPad(5)", AotCall1("FwdPad", 5), s);
}

I64 AotTop()
{
  return BSTryTop;
}

I64 AotCall0(U8 *name)
{
  I64 (*f0)();
  f0 = AotVal(name);
  if (!f0)
    return 0;
  return (*f0)();
}

U0 AotRt()
{
  U8 *src = "class CTask {I64 except_ch; I64 catch_except; I64 except_callers[8];};\n"
        "import CTask *Fs;\n"
        "import U0 throw(I64 ch=0);\n"
        "import I64 AotTop();\n"
        "public _intern IC_GET_TSC I64 TscPrim();\n"
        "I64 RtDiv(I64 a,I64 b)\n{\n  return a/b;\n}\n"
        "I64 RtMod(I64 a,I64 b)\n{\n  return a%b;\n}\n"
        "U64 RtUDiv(U64 a,U64 b)\n{\n  return a/b;\n}\n"
        "U64 RtUMod(U64 a,U64 b)\n{\n  return a%b;\n}\n"
        "I64 RtDivEqu(I64 a,I64 b)\n{\n  a/=b;\n  return a;\n}\n"
        "I64 RtF(I64 a,I64 b)\n{\n  F64 d=a;\n  d=d/b;\n  return d*1000.0;\n}\n"
        "I64 RtFMod(I64 a,I64 b)\n{\n  F64 d=a,e=b;\n  d=d/4.0;\n  return (d%e)*100.0;\n}\n"
        "I64 RtAddEqu(I64 a)\n{\n  a+=1.5;\n  return a;\n}\n"
        "I64 RtPow(I64 a,I64 b)\n{\n  F64 d=a,e=b;\n  return d`e;\n}\n"
        "I64 RtTsc()\n{\n  return TscPrim;\n}\n"
        "I64 RtThrow(I64 a)\n{\n  if (a>2)\n    throw(a*0x100000001);\n  return a;\n}\n"
        "I64 RtTry(I64 a,I64 b)\n{\n  I64 r=b;\n  try {\n    r+=RtThrow(a);\n    r+=100;\n  } catch {\n    r+=Fs->except_ch;\n    r+=1000;\n  }\n  return r;\n}\n"
        "I64 RtNest(I64 a,I64 b)\n{\n  I64 r=0;\n  try {\n    try {\n      RtThrow(a);\n      r+=10;\n    } catch {\n      r+=1;\n      throw(Fs->except_ch+b);\n    }\n    r+=50;\n  } catch {\n    r+=Fs->except_ch;\n  }\n  return r;\n}\n"
        "I64 RtOwnThrow(I64 a)\n{\n  if (a>2)\n    ThrowPrim;\n  return a;\n}\n"
        "I64 RtOwn(I64 a,I64 b)\n{\n  I64 r=b;\n  try {\n    r+=RtOwnThrow(a);\n    r+=100;\n  } catch {\n    r+=1000;\n  }\n  return r;\n}\n"
        "I64 RtRet(I64 a,I64 b)\n{\n  try {\n    if (a)\n      return b/a;\n  } catch {\n    return 8;\n  }\n  return 7;\n}\n"
        "I64 RtTop()\n{\n  I64 in=0;\n  try {\n    in=AotTop;\n  } catch {\n    in=0;\n  }\n  if (in && in!=AotTop)\n    return 3;\n  return 0;\n}\n";
  I64 a = -1000000007, b = 13, i, t;
  U64 ua = a, ub = 10;
  F64 d = 77, e = 5;
  AotSym("AotTop", &AotTop);
  AotIs("Rt.PRJ errors", AotCmp("A:/Rt.PRJ", src, "A:/Rt.BIN"), 0);
  if (!AotLoad("A:/Rt.BIN"))
    return;
  AotIs("RtDiv", AotCall("RtDiv", a, b), -76923077);
  AotIs("RtMod", AotCall("RtMod", a, b), -6);
  AotIs("RtUDiv", AotCall("RtUDiv", a, 10), ua / ub);
  AotIs("RtUMod", AotCall("RtUMod", a, 10), ua % ub);
  AotIs("RtDivEqu", AotCall("RtDivEqu", 1 << 40, -3), -366503875925);
  AotIs("RtF(22,7)", AotCall("RtF", 22, 7), 3142);
  AotIs("RtF(-22,7)", AotCall("RtF", -22, 7), -3142);
  AotIs("RtFMod(77,5)", AotCall("RtFMod", 77, 5), 425);
  AotIs("RtAddEqu(40)", AotCall1("RtAddEqu", 40), 41);
  i = Pow(d, e);
  AotIs("RtPow(77,5)", AotCall("RtPow", 77, 5), i);
  t = AotCall0("RtTsc");
  AotIs("the image's counter", bs_m68k_tsc, t);
  AotIs("RtTsc again", AotCall0("RtTsc"), t + 1);
  AotIs("RtTry(2,5)", AotCall("RtTry", 2, 5), 107);
  AotIs("RtTry(3,5)", AotCall("RtTry", 3, 5), 5 + 0x300000003 + 1000);
  AotIs("RtNest(1,9)", AotCall("RtNest", 1, 9), 60);
  AotIs("RtNest(4,9)", AotCall("RtNest", 4, 9), 1 + 0x400000004 + 9);
  AotIs("RtOwn(2,5)", AotCall("RtOwn", 2, 5), 107);
  AotIs("RtOwn(3,5), the module's own throw", AotCall("RtOwn", 3, 5), 1005);
  AotIs("RtRet(6,45)", AotCall("RtRet", 6, 45), 7);
  AotIs("RtRet(0,45)", AotCall("RtRet", 0, 45), 7);
  AotIs("RtRet(5,45)", AotCall("RtRet", 5, 45), 9);
  AotIs("RtTop (the handler chain, read by the image)", AotCall0("RtTop"), 3);
  AotIs("handlers left", bs_try_top, 0);
  //With no handler in the module, its throw is the image's.
  i = 0;
  try {
    AotCall1("RtThrow", 6);
    i = 1;
  } catch {
    i = Fs->except_ch;
    Fs->catch_except = TRUE;
  }
  AotIs("a throw out of the module", i, 0x600000006);
}

U0 AotAsm()
{
  U8 *src = "extern I64 AsmAd(I64 a,I64 b);\n"
        "I64 AsmFwd(I64 a)\n{\n  return AsmAd(a,1)*10+AsmAd(a,2);\n}\n"
        "U8 asm_pad[3];\n"
        "asm {\n  AsmAd:: ISA m68k;\n  move.l 12(%sp),%d0 // a, the high half; not a label: x\n  move.l 16(%sp),%d1\n"
        "  move.l 4(%sp),%d2; move.l 8(%sp),%d3\n  add.l %d3,%d1\n  addx.l %d2,%d0\n  rts\n}\n"
        "asm { AsmOld::\n  PUSH RBP\n  MOV RBP,RSP // x86\n  POP RBP\n  RET\n}\n"
        "asm { AsmSum:: ISA m68k; moveq #0,%d0; moveq #0,%d1; moveq #10,%d2; L: add.l %d2,%d1; subq.l #1,%d2; bne.s L; rts }\n"
        "I64 AsmAft(I64 a,I64 b)\n{\n  return AsmAd(a,b)*1000+AsmSum;\n}\n"
        "I64 AsmPtr(I64 a)\n{\n  I64 (*f)(I64 a,I64 b)=&AsmAd;\n  return (*f)(a,7);\n}\n"
        "I64 AsmIn(I64 a)\n{\n  asm { MOV RAX,U64 [RBP] }\n  return a+1;\n}\n";
  AotIs("Asm.PRJ errors", AotCmp("A:/Asm.PRJ", src, "A:/Asm.BIN"), 0);
  if (!AotLoad("A:/Asm.BIN"))
    return;
  AotIs("AsmAd, from the image", AotCall("AsmAd", 0x1FFFFFFFF, 0x300000002), 0x500000001);
  AotIs("AsmSum, from the image", AotCall0("AsmSum"), 55);
  AotIs("AsmFwd(4)", AotCall1("AsmFwd", 4), 56);
  AotIs("AsmAft(30,12)", AotCall("AsmAft", 30, 12), 42055);
  AotIs("AsmPtr(6)", AotCall1("AsmPtr", 6), 13);
  AotIs("AsmIn(8)", AotCall1("AsmIn", 8), 9);
  if (HashFind("AsmOld", Fs->hash_table, HTT_EXPORT_SYS_SYM)) {
    Print("AOT: the x86 block was not dropped\n");
    aot_fails++;
  }
}

class CAotTask {
  I64 self;
  U32 sig;
  I32 inh;
  I64 wake;
  U8 b0;
  I8 b1;
  U16 h0;
  I16 h1;
  U16 h2;
  I64 *ptr;
  F64 f;
};
class CAotCpu {
  I64 self, num;
  CAotTask *seth;
};
U0 AotTask()
{
  U8 *src = "class CTk {I64 self; U32 sig; I32 inh; I64 wake; U8 b0; I8 b1; U16 h0; I16 h1; U16 h2; I64 *ptr; F64 f;};\n"
        "class CTc {I64 self,num; CTk *seth;};\n"
        "public _intern 0x15 CTk *TkFs();\n"
        "public _intern 0x17 CTc *TkGs();\n"
        "I64 TkSelf()\n{\n  return TkFs;\n}\n"
        "I64 TkSig()\n{\n  return TkFs->sig;\n}\n"
        "I64 TkInh()\n{\n  return TkFs->inh;\n}\n"
        "I64 TkBytes(I64 a,I64 b)\n{\n  return TkFs->b0*a+TkFs->b1*b;\n}\n"
        "I64 TkHalf(I64 a,I64 b)\n{\n  return TkFs->h1*a+TkFs->h2*b;\n}\n"
        "I64 TkF64(I64 a)\n{\n  F64 d=TkFs->wake;\n  return (d+TkFs->f)*a;\n}\n"
        "I64 TkDeep(I64 i)\n{\n  return TkFs->ptr[i];\n}\n"
        "I64 TkSub(I64 a,I64 b)\n{\n  return a-b;\n}\n"
        "I64 TkArg(I64 a)\n{\n  return a*10+TkSub(TkFs->wake,TkSub(TkFs->b0,a));\n}\n"
        "I64 TkIf(I64 a)\n{\n  if (TkFs && TkFs->wake>a)\n    return 1;\n  return 2;\n}\n"
        "I64 TkSet(I64 a)\n{\n  TkFs->h1=a;\n  TkFs->wake+=a;\n  return 0;\n}\n"
        "I64 TkCpu()\n{\n  return TkGs;\n}\n"
        "I64 TkNum()\n{\n  return TkGs->num;\n}\n"
        "I64 TkSeth()\n{\n  return TkGs->seth->wake;\n}\n";
  I64 (*f0)();
  I64 (*f1)(I64 a);
  I64 (*f2)(I64 a, I64 b);
  I64 r[14], more[3], i;
  CAotTask *t = CAlloc(sizeof(CTask));
  CAotCpu *c = CAlloc(sizeof(CCPU));
  CTask *old_fs = Fs;
  CCPU *old_gs = Gs;
  AotIs("Task.PRJ errors", AotCmp("A:/Task.PRJ", src, "A:/Task.BIN"), 0);
  if (!AotLoad("A:/Task.BIN"))
    return;
  AotIs("TkSelf, the image's task", AotCall0("TkSelf"), Fs);
  AotIs("TkInh, the image's task", AotCall0("TkInh"), WIG_TASK_DFT);
  AotIs("TkCpu, the image's CPU", AotCall0("TkCpu"), Gs);
  t->sig = 0x89ABCDEF;
  t->inh = -5;
  t->wake = 0x100000007;
  t->b0 = 0xF1;
  t->b1 = -2;
  t->h0 = 0x1111;
  t->h1 = -3;
  t->h2 = 0xF234;
  t->ptr = more;
  t->f = 0.5;
  more[1] = 0x700000009;
  c->num = 0x300000004;
  c->seth = t;
  //AotVal reads Fs->hash_table, so each function is found before Fs moves.
  for (i = 0; i < 14; i++)
    r[i] = 0;
  f0 = AotVal("TkSelf");
  f1 = AotVal("TkF64");
  f2 = AotVal("TkBytes");
  if (!f0 || !f1 || !f2)
    return;
  Fs = t;
  Gs = c;
  r[0] = (*f0)();
  r[1] = (*f1)(2);
  r[2] = (*f2)(1000, 1);
  Fs = old_fs;
  f0 = AotVal("TkSig");
  f1 = AotVal("TkDeep");
  f2 = AotVal("TkHalf");
  Fs = t;
  r[3] = (*f0)();
  r[4] = (*f1)(1);
  r[5] = (*f2)(0x100000, 1);
  Fs = old_fs;
  f0 = AotVal("TkInh");
  f1 = AotVal("TkArg");
  Fs = t;
  r[6] = (*f0)();
  r[7] = (*f1)(1);
  Fs = old_fs;
  f0 = AotVal("TkCpu");
  f1 = AotVal("TkIf");
  Fs = t;
  r[8] = (*f0)();
  r[9] = (*f1)(0x100000006) * 10 + (*f1)(0x100000007);
  Fs = old_fs;
  f0 = AotVal("TkNum");
  f1 = AotVal("TkSet");
  Fs = t;
  r[10] = (*f0)();
  (*f1)(-100);
  Fs = old_fs;
  f0 = AotVal("TkSeth");
  Fs = t;
  r[11] = (*f0)();
  Fs = old_fs;
  Gs = old_gs;
  AotIs("TkSelf", r[0], t);
  AotIs("TkF64(2)", r[1], 0x20000000F);
  AotIs("TkBytes(1000,1)", r[2], 0xF1 * 1000 - 2);
  AotIs("TkSig", r[3], 0x89ABCDEF);
  AotIs("TkDeep(1)", r[4], 0x700000009);
  AotIs("TkHalf(0x100000,1)", r[5], -3 * 0x100000 + 0xF234);
  AotIs("TkInh", r[6], -5);
  AotIs("TkArg(1)", r[7], 10 + 0x100000007 - (0xF1 - 1));
  AotIs("TkCpu", r[8], c);
  AotIs("TkIf", r[9], 12);
  AotIs("TkNum", r[10], 0x300000004);
  AotIs("TkSet's I16", t->h1, -100);
  AotIs("TkSet's neighbours", t->b0 * 0x100000000 + t->h0 * 0x10000 + t->h2, 0xF1 * 0x100000000 + 0x1111F234);
  AotIs("TkSet's I64, through Gs", r[11], 0x100000007 - 100);
}

U0 AotPost()
{
  U8 *src = "class CPs {I64 pad; I16 *h;};\n"
        "public _intern 0x84 I64 PsLen(U8 *s);\n"
        "U8 ps_b[8];\nI32 ps_ws[4];\nI32 *ps_w;\nI16 *ps_h;\n"
        "I64 PsLen2(U8 *s)\n{\n  return PsLen(s)*10+PsLen(\"\");\n}\n"
        "I64 PsCopy(U8 *s)\n{\n  U8 *d=ps_b;\n  I64 k=0;\n  while (*d++=*s++)\n    k++;\n  return k*100+(d==&ps_b[6]);\n}\n"
        "I64 PsHalf()\n{\n  I16 hs[4];\n  CPs c,*cp=&c;\n  I64 x,y;\n  hs[0]=-7;\n  hs[1]=300;\n  c.h=hs;\n"
        "  x=*cp->h++;\n  y=*cp->h++;\n  *cp->h++=-4;\n  return x*1000+y+(c.h==&hs[3] && hs[2]==-4)*1000000;\n}\n"
        "I64 PsWide(I64 a)\n{\n  ps_w=ps_ws;\n  *ps_w++=a;\n  *ps_w++=-a;\n  *ps_w--=9;\n  return ps_w==&ps_ws[1];\n}\n"
        "public _intern 0x77 Bool Bt(U8 *f, I64 b);\npublic _intern 0x7C Bool LBtr(U8 *f, I64 b);\nI64 ps_bg=0x100;\n"
        "I64 PsBit(I64 *p,I64 i)\n{\n  I64 r=0;\n  I16 h=0x100;\n  if (Bt(&h,8))\n    r+=1000;\n  if (Bt(p,3) && !Bt(p,2))\n    r+=100;\n"
        "  if (Bt(&ps_bg,i) && !Bt(&ps_bg,i+1))\n    r+=10;\n  r+=LBtr(&ps_bg,8)*1000000;\n  if (!ps_bg)\n    r++;\n  return r;\n}\n"
        "I64 PsGlob()\n{\n  I64 x=*ps_h++,y=*ps_h++;\n  I64 z=*ps_h--;\n  return x*1000000+y*1000+z;\n}\n";
  U8 *b;
  I32 *ws;
  I16 hs[4], **h;
  I64 *bg, bv;
  AotIs("Post.PRJ errors", AotCmp("A:/Post.PRJ", src, "A:/Post.BIN"), 0);
  if (!AotLoad("A:/Post.BIN"))
    return;
  b = AotVal("ps_b");
  ws = AotVal("ps_ws");
  h = AotVal("ps_h");
  if (!b || !ws || !h)
    return;
  AotIs("PsLen2", AotCall1("PsLen2", "hello"), 50);
  AotIs("PsCopy", AotCall1("PsCopy", "hello"), 501);
  AotIs("PsCopy's bytes", b[0] + b[4] * 0x100 + b[5] * 0x10000, 0x6F68);
  AotIs("PsHalf", AotCall0("PsHalf"), 1000000 - 7000 + 300);
  ws[3] = 0x12345;
  AotIs("PsWide", AotCall1("PsWide", 70000), 1);
  AotIs("PsWide's I32s", ws[0] == 70000 && ws[1] == -70000 && ws[2] == 9 && ws[3] == 0x12345, 1);
  hs[0] = -1;
  hs[1] = 2;
  hs[2] = 3;
  hs[3] = 4;
  *h = hs;
  AotIs("PsGlob", AotCall0("PsGlob"), -1000000 + 2000 + 3);
  AotIs("PsGlob's pointer", *h, &hs[1]);
  bg = AotVal("ps_bg");
  if (!bg)
    return;
  bv = 8;
  AotIs("PsBit", AotCall("PsBit", &bv, 8), 1001111);
  AotIs("PsBit's LBtr", *bg, 0);
}

U0 AotRefused(U8 *prj, U8 *src, U8 *bin)
{
  if (!AotCmp(prj, src, bin)) {
    Print("AOT: %s compiled\n", prj);
    aot_fails++;
  }
  if (FileFind(bin)) {
    Print("AOT: %s was written\n", bin);
    aot_fails++;
  }
}

U0 AotQue()
{
  U8 *src = "public _intern 0x80 U0 QI(I64 *h);\npublic _intern 0x81 U0 QIn(I64 *e,I64 *p);\n"
        "public _intern 0x82 U0 QIr(I64 *e,I64 *s);\npublic _intern 0x83 U0 QR(I64 *e);\n"
        "public _intern 0x1E I64 TU(U8 ch);\npublic _intern 0xB2 F64 Sq2(F64 d);\n"
        "public _intern 0xB4 F64 Rt2(F64 d);\npublic _intern 0xB3 F64 Ab2(F64 d);\n"
        "public _intern 0x77 Bool Bt(U8 *f, I64 b);\npublic _intern 0x78 Bool Bts(U8 *f, I64 b);\n"
        "public _intern 0x79 Bool Btr(U8 *f, I64 b);\npublic _intern 0x7A Bool Btc(U8 *f, I64 b);\n"
        "public _intern 0xA9 I64 Ab3(I64 i);\npublic _intern 0xB0 I64 Sq3(I64 i);\npublic _intern 0xB1 U64 Sq4(U64 i);\n"
        "public _intern 0xAD I64 Mx(I64 a,I64 b);\npublic _intern 0xAB I64 Mn(I64 a,I64 b);\n"
        "public _intern 0xAF U64 Md(U64 *q,U64 d);\npublic _intern 0xA8 U0 Sw(I64 *a,I64 *b);\n"
        "I64 QuInt(I64 n)\n{\n  I64 a=n,b=-n,r;\n  U64 q=100;\n  r=(Ab3(-n)==n)+(Sq3(-n)==49)*10+(Sq4(n+1)==64)*100+(Mx(n,-3)==n && Mn(n,-3)==-3)*1000;\n"
        "  r+=(Md(&q,n)==2 && q==14)*10000;\n  Sw(&a,&b);\n  return r+(a==-n && b==n)*100000;\n}\n"
        "public _intern 0x7E I64 Bf(I64 v);\npublic _intern 0x7F I64 Br(I64 v);\n"
        "I64 QuBs(I64 n)\n{\n  return (Bf(n*16)==4)+(Br(n*16)==6)*10+(Bf(n-7)==-1 && Br(n-7)==-1)*100+(Bf(-n)==0)*1000+(Br(-n)==63)*10000;\n}\n"
        "public _intern 0x71 U8 *GR();\npublic _intern 0x73 U8 *GS();\n"
        "U8 **QuGq()\n{\n  return GR;\n}\n"
        "I64 QuFr(I64 n)\n{\n  I64 i=n,r=0;\n  U8 b=2,*q=&b,**f=GR,*s=GS,**g=QuGq;\n  I32 *p;\n  while (--i)\n    r++;\n"
        "  if (--q[0])\n    r+=10;\n  if (!--q[0])\n    r+=100;\n  p=8;\n  if (--p)\n    r+=1000;\n  if (!--p)\n    r+=10000;\n"
        "  return r+(*g==f && s<f)*100000;\n}\n"
        "I64 qu_h[2],qu_a[2],qu_b[2],qu_c[2];\n"
        "I64 QuWalk()\n{\n  I64 w=0,*p=qu_h[0];\n  while (p!=qu_h) {\n    w=w*10+(p==qu_a)+(p==qu_b)*2+(p==qu_c)*3;\n    p=*p;\n  }\n  return w;\n}\n"
        "I64 QuRing()\n{\n  I64 r;\n  QI(qu_h);\n  QIn(qu_a,qu_h);\n  QIn(qu_b,qu_h);\n  QIr(qu_c,qu_h);\n  r=QuWalk;\n  QR(qu_a);\n  return r*1000+QuWalk;\n}\n"
        "I64 QuUp(I64 c)\n{\n  return TU(c);\n}\n"
        "I64 QuSqr()\n{\n  return Sq2(3.0)+Rt2(16.0)*100.0+Ab2(-2.5)*10000.0;\n}\n"
        "I64 QuBits(I64 i)\n{\n  I64 r=0;\n  I16 h=0x400;\n  r+=Bts(&h,i)*1000000;\n  if (!Bts(&h,i))\n    r+=1000;\n"
        "  if (Btr(&h,i))\n    r+=100;\n  if (Btc(&h,i))\n    r+=5000;\n  r+=Bt(&h,i)*10;\n  return r+(h==0x600);\n}\n";
  I64 *qh;
  AotIs("Que.PRJ errors", AotCmp("A:/Que.PRJ", src, "A:/Que.BIN"), 0);
  if (!AotLoad("A:/Que.BIN"))
    return;
  qh = AotVal("qu_h");
  if (!qh)
    return;
  AotIs("QuRing", AotCall0("QuRing"), 213023);
  AotIs("QuRing's tail", qh[1], AotVal("qu_c"));
  AotIs("QuUp", AotCall1("QuUp", 'q') * 0x100 + AotCall1("QuUp", 'Q'), 0x5151);
  AotIs("QuSqr", AotCall0("QuSqr"), 25409);
  AotIs("QuBits", AotCall1("QuBits", 9), 111);
  AotIs("QuInt", AotCall1("QuInt", 7), 111111);
  AotIs("QuBs", AotCall1("QuBs", 7), 11111);
  AotIs("QuFr", AotCall1("QuFr", 4), 111113);
}

U0 AotRun(I64 arg)
{
  no_warn arg;
  CInit;
  BSPubsInit;
  AotTwo;
  AotFwd;
  AotRt;
  AotAsm;
  AotTask;
  AotPost;
  AotQue;
  AotRefused("A:/BadOp.PRJ", "I64 BadG()\n{\n  return 1;\n}\nasm { BadOp:: ISA m68k; frob %d0 }\n", "A:/BadOp.BIN");
  AotRefused("A:/BadIsa.PRJ", "asm { BadIsa:: ISA arm64; ret }\n", "A:/BadIsa.BIN");
  AotRefused("A:/BadRv.PRJ", "asm { BadRv:: addi a0,a0,1 }\n", "A:/BadRv.BIN");
  AotRefused("A:/BadIn.PRJ", "I64 BadIn()\n{\n  asm { BadX:: ISA m68k; rts }\n  return 1;\n}\n", "A:/BadIn.BIN");
  AotRefused("A:/BadTwo.PRJ", "I64 BadTwo()\n{\n  return 1;\n}\nasm { BadTwo:: ISA m68k; rts }\n", "A:/BadTwo.BIN");
  AotRefused("A:/BadImp.PRJ", "import I64 BadImp();\nasm { BadImp:: ISA m68k; rts }\n", "A:/BadImp.BIN");
  Print("AOT: fails=%X\n", aot_fails);
}

I64 main()
{
  U8 *stk;
  KUp;
  RVTrapInit;
  RVMountVirtioDisk('A');
  Cd("A:/");
  stk = MAlloc(AOT_STACK);
  M68kCallOnStack((stk(I64) + AOT_STACK) & ~15, &AotRun, 0);
  if (aot_fails)
    return aot_fails;
  return AOT_PASS;
}
