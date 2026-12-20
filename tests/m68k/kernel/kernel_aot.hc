// Cmp on the m68k guest: sources written to the RedSea disk, compiled to .BIN modules by the
// guest's own compiler (Compiler/BackStk.HC, AOT), Loaded from the disk and called.
//   Two.PRJ  two functions and a global, callee first; compiled twice (the host compares the files)
//   Fwd.PRJ  a forward and a recursive call, an import of each kind, strings, a switch, a function
//            pointer, a literal address, a top-level statement, and code across a 64 KiB block
//   Div.PRJ, Tsc.PRJ, Asm.PRJ  what the back end cannot place in a module: errors, and no BIN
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

U0 AotRun(I64 arg)
{
  no_warn arg;
  CInit;
  BSPubsInit;
  AotTwo;
  AotFwd;
  AotRefused("A:/Div.PRJ", "I64 Div(I64 a,I64 b)\n{\n  return a/b;\n}\n", "A:/Div.BIN");
  AotRefused("A:/Tsc.PRJ", "public _intern IC_GET_TSC I64 TscPrim();\nI64 Tsc()\n{\n  return TscPrim;\n}\n", "A:/Tsc.BIN");
  AotRefused("A:/Asm.PRJ", "asm { AsmF:: ISA m68k; rts }\nI64 AsmG()\n{\n  return 1;\n}\n", "A:/Asm.BIN");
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
