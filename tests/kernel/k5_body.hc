// K5 (docs/SELF_HOST_PER_ISA.md 5.3), ISA-NEUTRAL: the guest compiler compiles HolyC to the
// arm's own machine code and runs it. The image links the front end (CompilerFront.PRJ) and the
// neutral back end Compiler/BackStk.HC over the arm's primitives. Each line goes through the
// real ExePutS -> LexStmt2Bin -> COCCompile -> OptPass789A -> Call, as at the prompt.
//
// THE GATE. Every line's answer is compared with a HOST-compiled twin of the same source
// (the h* functions below, compiled by holyc-riscv --target <arm> into this image), so the
// guest back end must agree with the host back end on the same ISA. The lines go past what the
// front end folds: frame locals, loops, calls with 8 arguments, nested calls, pointers, narrow
// stores, signed and unsigned division and shifts, ++/--, &&/||, a default argument, a
// varargs call into the kernel (Print), and a compile error that must land back in the loop.
// The kernel functions are planted by Compiler/StkPubs.HC from prototype TEXT; the smoke
// diffs each signature the guest built against the host compiler's (HOLYC_PROTOS). Six more
// lines call host functions: eight arguments, a narrow signed return, a host function calling
// a guest one through a pointer, defaults from a prototype, MAlloc/StrCpy/Free, and a kernel
// function that is NOT planted (a compile error, not a trap). Two lines use globals (a
// pointer to one, a narrow one that wraps), two a switch (a jump table; a start:/end: block).
//
// The arm defines, before including this file (after its kernel_up.hc):
//   K5_ARCH, CMP_ARCH_DIR, KCallOnStack (as K4), and includes, in this order,
//   /Compiler/StkRegs.HH, /Compiler/CompilerFront.PRJ, /Compiler/BackStk_<isa>.HC,
//   /Compiler/BackStk.HC.
#include "/Compiler/StkPubs.HC"
#define K5_PASS   0x4B35
#define K5_STACK  0x100000
#define K5_LINES  26
I64 k5_fails = 0, k5_bad = 0;
// The host twins. Keep each one the same source as its guest line.
I64 hF(I64 a, I64 b)
{
  I64 c = a *b;
  return c + a;
}

I64 hH()
{
  I64 i, s = 0;
  for (i = 0; i < 10; i++)
    s += i;
  return s;
}

I64 hWh(I64 n)
{
  I64 r = 1;
  while (n > 1) {
    r *= n;
    n--;
  }
  return r;
}

I64 hD(I64 a, I64 b = 7)
{
  return a / b + a % b;
}

U64 hUs(U64 a, U64 b)
{
  return a / b + (a >> 3) + (a < b);
}

Bool hCm(I64 a, I64 b)
{
  return a < b && b != 3 || !a;
}

U8 hNw(U8 a, U16 b)
{
  U8 c = a + b;
  return c;
}

I64 hE8(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h)
{
  return a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h;
}

I64 hPtr(I64 *p)
{
  *p += 5;
  p[1] = p[0] * 2;
  return -p[1];
}

I64 hPT()
{
  I64 a[2];
  a[0] = 1;
  a[1] = 0;
  return hPtr(a) * 10 + a[0];
}

I64 hSh(I64 x, I64 n)
{
  return (x << n) + (x >> n) + (~x);
}

I64 hPp()
{
  I64 i = 5, j;
  j = i++;
  j += ++i * 10;
  return j * 100 + i;
}

I64 hSb(I64 a, I64 b)
{
  return a - b * 2 - (b - a);
}
// Host functions planted for the call shapes the guest-to-guest lines cannot show: a host
// callee with eight arguments, a narrow signed return, and a host function that calls a
// guest-compiled function through a pointer (so a guest function must take the host's
// registers too).
I8 hN8(I64 x)
{
  return x;
}

I64 hGd(I64 a, I64 b)
{
  return a * 100 + b;
}

I64 hCallFp(I64 (*f)(I64, I64), I64 a, I64 b)
{
  return f(a, b) + 1;
}
// Globals: a guest global is an absolute address (MDF_RIP_DISP32 / IC_ABS_ADDR under JIT).
I64 hgK = 5;
I64 hGl()
{
  I64 *p = &hgK;
  *p += 37;
  return hgK * 2;
}
U8 hgB = 250;
I64 hGb()
{
  hgB += 10;
  return hgB;
}
// switch: a jump table (bounded, with a default, a range and a fall-through), and a
// start:/end: block (IC_SUB_CALL).
I64 hSw(I64 a)
{
  I64 r = 0;
  switch (a) {
    case -2 :
    r += 1;
    case -1 :
    r += 10;
    break;
    case 3...5 :
    r = 500;
    break;
    case 7 :
    return 70;
    default:
    r = -9;
  }
  return r;
}

I64 hSse(I64 a)
{
  I64 r = 0;
  switch (a) {
    start:
    r = 1;
    case 1 :
    r += 10;
    break;
    case 2 :
    r += 20;
    break;
    end:
    r *= 3;
  }
  return r;
}

I64 hMs()
{
  U8 *s = MAlloc(16);
  I64 r;
  StrCpy(s, "abc");
  r = StrLen(s) * 1000 + s[1];
  Free(s);
  return r;
}
U8 *k5_src[K5_LINES] = {"1+2;", "I64 F(I64 a,I64 b){I64 c=a*b; return c+a;} F(6,7);", "I64 H(){I64 i,s=0; for(i=0;i<10;i++) s+=i; return s;} H;", "I64 Wh(I64 n){I64 r=1; while(n>1){r*=n; n--;} return r;} Wh(10);", "I64 D(I64 a,I64 b=7){return a/b+a%b;} D(100)+D(-50,3)*1000;", "U64 Us(U64 a,U64 b){return a/b+(a>>3)+(a<b);} Us(0xFFFFFFFFFFFFFFF0,3);", "Bool Cm(I64 a,I64 b){return a<b && b!=3 || !a;} Cm(1,2)*100+Cm(2,1)*10+Cm(0,0);", "U8 Nw(U8 a,U16 b){U8 c=a+b; return c;} Nw(200,100);", "I64 Nst(){return F(F(1,2),3);} Nst;", "I64 E8(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h){return a+2*b+3*c+4*d+5*e+6*f+7*g+8*h;} E8(1,2,3,4,5,6,7,8);", "I64 Ptr(I64 *p){*p+=5; p[1]=p[0]*2; return -p[1];} I64 PT(){I64 a[2]; a[0]=1; a[1]=0; return Ptr(a)*10+a[0];} PT;", "I64 Sh(I64 x,I64 n){return (x<<n)+(x>>n)+(~x);} Sh(-100,3);", "I64 Pp(){I64 i=5,j; j=i++; j+=++i*10; return j*100+i;} Pp;", "1+;", "Print(\"K5 says %d\\n\",6*7); StrLen(\"hello\")*2+7;", "I64 Sb(I64 a,I64 b){return a-b*2-(b-a);} Sb(5,20);", "hE8(1,2,3,4,5,6,7,8)-hE8(8,7,6,5,4,3,2,1);", "hN8(251)*3;", "I64 Gd(I64 a,I64 b){return a*100+b;} hCallFp(&Gd,3,4);", "Str2I64(\"ff\",16)+Str2I64(\"12\");", "I64 Ms(){U8 *s=MAlloc(16); I64 r; StrCpy(s,\"abc\"); r=StrLen(s)*1000+s[1]; Free(s); return r;} Ms;", "StrOcc(\"abc\",'b');", "I64 gK=5; I64 *gKp=&gK; *gKp+=37; gK*2;", "U8 gB=250; gB+=10; gB;", "I64 Sw(I64 a){I64 r=0; switch(a){case -2: r+=1; case -1: r+=10; break; case 3...5: r=500; break; case 7: return 70; default: r=-9;} return r;} Sw(-2)+Sw(-1)*10+Sw(4)*100+Sw(7)*1000+Sw(6)*100000+Sw(-3)*1000000;", "I64 Sse(I64 a){I64 r=0; switch(a){start: r=1; case 1: r+=10; break; case 2: r+=20; break; end: r*=3;} return r;} Sse(1)*1000+Sse(2)*10+Sse(5);"};
I64 k5_want[K5_LINES];
U0 K5Wants()
{
  k5_want[0] = 1 + 2;
  k5_want[1] = hF(6, 7);
  k5_want[2] = hH;
  k5_want[3] = hWh(10);
  k5_want[4] = hD(100) + hD(-50, 3) * 1000;
  k5_want[5] = hUs(0xFFFFFFFFFFFFFFF0, 3);
  k5_want[6] = hCm(1, 2) * 100 + hCm(2, 1) * 10 + hCm(0, 0);
  k5_want[7] = hNw(200, 100);
  k5_want[8] = hF(hF(1, 2), 3);
  k5_want[9] = hE8(1, 2, 3, 4, 5, 6, 7, 8);
  k5_want[10] = hPT;
  k5_want[11] = hSh(-100, 3);
  k5_want[12] = hPp;
  // A compile error: ExePutS catches it and answers 0.
  k5_want[13] = 0;
  k5_want[14] = StrLen("hello") * 2 + 7;
  k5_want[15] = hSb(5, 20);
  k5_want[16] = hE8(1, 2, 3, 4, 5, 6, 7, 8) - hE8(8, 7, 6, 5, 4, 3, 2, 1);
  k5_want[17] = hN8(251) * 3;
  k5_want[18] = hCallFp(&hGd, 3, 4);
  k5_want[19] = Str2I64("ff", 16) + Str2I64("12");
  k5_want[20] = hMs;
  // A kernel function this image does not plant: a compile error, back in the loop.
  k5_want[21] = 0;
  k5_want[22] = hGl;
  k5_want[23] = hGb;
  k5_want[24] = hSw(-2) + hSw(-1) * 10 + hSw(4) * 100 + hSw(7) * 1000 + hSw(6) * 100000 + hSw(-3) * 1000000;
  k5_want[25] = hSse(1) * 1000 + hSse(2) * 10 + hSse(5);
}

U0 K5Plant()
{
  //The kernel's public functions (Compiler/StkPubs.HC), then this test's host functions.
  I64 n = BSPubsInit;
  if (n != BS_PUBS_KERNEL) {
    Print("K5 pubs: %d of %d planted\n", n, BS_PUBS_KERNEL);
    k5_fails |= 4;
  }
  BSPub("I64 hE8(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h)", &hE8);
  BSPub("I8 hN8(I64 x)", &hN8);
  BSPub("I64 hCallFp(U8 *f,I64 a,I64 b)", &hCallFp);
  if (bs_pubs_bad)
    k5_fails |= 2;
  Print("K5 pubs: planted=%d bad=%d\n", bs_pubs_planted, bs_pubs_bad);
}

U0 K5Body(I64 arg)
{
  I64 i, got;
  no_warn arg;
  CInit;
  K5Plant;
  K5Wants;
  for (i = 0; i < K5_LINES; i++) {
    got = ExePutS(k5_src[i]);
    if (got == k5_want[i])
      Print("k5 %d: %d ok\n", i, got);
    else {
      Print("k5 %d: got %d want %d FAIL\n", i, got, k5_want[i]);
      k5_bad++;
      k5_fails |= 1;
    }
  }
}

I64 main()
{
  U8 *stk;
  KUp;
  Print("TempleOS/%s K5: the guest compiler emits this arm and runs it\n", K5_ARCH);
  RVTrapInit;
  stk = MAlloc(K5_STACK);
  KCallOnStack ((stk(I64) + K5_STACK) & ~15, &K5Body, 0);
  Print("K5: fails=%X bad=%d of %d\n", k5_fails, k5_bad, K5_LINES);
  if (k5_fails)
    return k5_fails;
  return K5_PASS;
}
