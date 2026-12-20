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
// pointer to one, a narrow one that wraps), two a switch (a jump table; a start:/end: block),
// nine F64 (see the hF* twins), and four
// calls through a pointer or to an extern defined after its caller (hFq, hFh8, hYe, hGq).
// Three more read storage through byte views (hBw, hCd, hSu: the big-endian rules M12b/c/d,
// docs/MULTIARCH.md); on m68k each has a control with its rule off (run_kernel_smoke.sh).
//
// The arm defines, before including this file (after its kernel_up.hc):
//   K5_ARCH, CMP_ARCH_DIR, KCallOnStack (as K4), and includes, in this order,
//   /Compiler/StkRegs.HH, /Compiler/CompilerFront.PRJ, /Compiler/BackStk_<isa>.HC,
//   /Compiler/BackStk.HC, /Kernel/Arch/<isa>/ArchAsmDoc.HC (the enc rows K5AsmRows assembles).
#include "/Compiler/StkPubs.HC"
#define K5_PASS   0x4B35
#define K5_STACK  0x100000
#define K5_LINES  46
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
// Ten arguments: arm64 passes the 9th and 10th on the stack (x86 the 7th and up).
I64 hE10(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, I64 j)
{
  return a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h + 9 * i + 10 * j;
}

I64 hCall10(I64 (*f)(I64, I64, I64, I64, I64, I64, I64, I64, I64, I64))
{
  return f(1, 2, 3, 4, 5, 6, 7, 8, 9, 10) * 2 + f(10, 9, 8, 7, 6, 5, 4, 3, 2, 1);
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
// F64 (bit patterns in integer registers, as the host passes them): arithmetic and a call
// returning one, integer<->F64 conversions, every comparison and compare-and-branch on
// ordered values, signed zeros and a NaN, compound assignment, ++/--, unary minus and F64 %,
// through a pointer, a host function taking and returning F64, and an F64 global.
// THREE HOST DEFECTS shape the twins (docs/HOLYC_STRUCT_LIMITS.md, all oracle-blind): the host
// compiles F64 `++`/`--` as an integer step of the bits (#37), F64 `%=` as an integer
// remainder of the bits (#36), and `int += F64` as an add of the bits (#38). The guest does
// upstream's F64 arithmetic, so where its line uses those operators the twin uses the spelling
// the host gets right (`y = y + 1`, `y = y % 7.5`, `i = i + 1.5`): the same value, by upstream's
// definition. And the guest skips `if (a<b)` for a NaN, as the host does (OptLib.HC OptBrZero).
F64 hFa(F64 a, F64 b)
{
  return a *b + a / b - (a - b);
}

I64 hFb()
{
  F64 r = hFa(1.5, -2.25);
  return r(I64);
}

I64 hFc(I64 n)
{
  F64 x = n;
  x = x / 4;
  return x * 1000;
}

I64 hFk(F64 a, F64 b)
{
  I64 r = 0;
  if (a < b)
    r += 1;
  if (a <= b)
    r += 2;
  if (a > b)
    r += 4;
  if (a >= b)
    r += 8;
  if (a == b)
    r += 16;
  if (a != b)
    r += 32;
  return r + (a < b) * 64 + (a > b) * 128 + (a == b) * 256 + (a != b) * 512 + (a <= b) * 1024 + (a >= b) * 2048;
}

F64 hFn()
{
  I64 b = 0x7FF8000000000000;
  return b(F64);
}

F64 hFe(F64 x)
{
  F64 y = x, z;
  y += 1.5;
  y *= -x;
  y -= 0.25;
  y /= 2;
  y = y + 1;
  y = y + 1;
  z = y;
  y = y - 1;
  y = y - 1;
  y += z * 10;
  y = y % 7.5;
  return -y + (x % 0.75) + (y % -0.5);
}

I64 hFe2()
{
  F64 r = hFe(3.1);
  return r(I64);
}

F64 hFp(F64 *p)
{
  p[1] = p[0] * 2;
  *p += p[1];
  p[1] = p[1] + 1;
  return *p;
}

I64 hFP()
{
  F64 a[2];
  a[0] = 1.25;
  a[1] = 0;
  return (hFp(a) + a[1]) * 100;
}

F64 hFh(F64 a, I64 b)
{
  return a *b - 0.5;
}

I64 hFhc()
{
  I64 k = 2;
  F64 r = hFh(2.5, 3) * 2 + hFh(k, 5);
  return r(I64);
}
F64 hgF = 1.5;
I64 hGf()
{
  hgF *= 3;
  hgF += hgF;
  return hgF * 10;
}
// F64 truthiness is the BIT PATTERN's (upstream's ICToBool and a branch test the integer):
// -0.0 is TRUE, a NaN is true.
I64 hFt(F64 x, F64 y)
{
  I64 r = 0;
  if (x)
    r += 1;
  if (!x)
    r += 2;
  if (x && y)
    r += 4;
  if (x || y)
    r += 8;
  r += !x * 16;
  return r;
}

I64 hFi()
{
  I64 i = 5;
  U8 b = 250;
  i = i + 1.5;
  i = i * 2.5;
  b = b + 10.75;
  i = i - b / 4.0;
  return i * 1000 + b;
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
// Calls through a pointer (IC_SET_RAX + IC_PUSH_REGS + IC_CALL_INDIRECT: the pointer is the
// stack slot after the arguments) and to an extern not yet defined (IC_CALL_INDIRECT2: through
// its exe_addr, filled by the definition that follows). A LOCAL function pointer is declared
// and then assigned: upstream PrsVarLst re-parses a local initialiser from after the type, so
// `I64 (*fp)(I64 a)=&F;` reads as a call `(*fp)(I64 a)` ("Missing expression"), on rv64 too.
I64 hTw(I64 a, I64 b)
{
  return a * 10 + b;
}

I64 hFq()
{
  I64 (*fp)(I64 a, I64 b);
  fp = &hTw;
  return fp(3, 4) + fp(fp(1, 2), 5) * 1000;
}

I64 hFh8()
{
  I64 (*q)(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h);
  q = &hE8;
  return q(1, 2, 3, 4, 5, 6, 7, 8) - q(8, 7, 6, 5, 4, 3, 2, 1);
}

I64 hXe(I64 a)
{
  return a *a - 3;
}

I64 hYe(I64 n)
{
  return hXe(n) * 2 + 1;
}
I64 (*hgfp)(I64 a, I64 b) = &hTw;
I64 hGq()
{
  return hgfp(5, 6) * 3;
}
// The big-endian byte views (docs/MULTIARCH.md M12b-d). On m68k the host mirrors each one, so
// the guest front end must too (Compiler/PrsExp.HC, PrsVar.HC); on a little-endian arm both
// sides leave them alone. Each value is asymmetric: an unmirrored view answers another number.
// M12b: Bts on an I64, a U32 array element and a U16 (bit 9 of a U16 is in its LOW byte's
// neighbour).
I64 hBw()
{
  I64 f = 0;
  U32 a[2];
  U16 h = 0;
  a[0] = 0;
  a[1] = 0;
  Bts(&f, 3);
  Bts(&f, 12);
  Bts(&a[1], 9);
  Bts(&h, 9);
  return f + Bt(&f, 12) * 0x10000 + a[1] * 0x100000 + h * 0x10000000;
}
// M12d: a scalar-typed class, members read and written over the integer.
U16 class hCt
{
  U8 lo, hi;
};

I64 hCd()
{
  U16 w = 0x1234;
  U16 x = 0;
  hCt *p = &w;
  hCt *q = &x;
  q->lo = 0x56;
  q->hi = 0x78;
  return p->lo + p->hi * 0x100 + x * 0x10000;
}
// M12c: integer-union elements, a constant and a variable index (the guest line declares the
// union itself: its guest U32 is a memberless type until then).
I64 hSu()
{
  U32 v = 0x11223344;
  I64 k = 1;
  return v.u8[0] + v.u16[1] * 0x100 + v.u8[3] * 0x1000000 + v.u8[k] * 0x100000000;
}
U8 *k5_src[K5_LINES] = {"1+2;", "I64 F(I64 a,I64 b){I64 c=a*b; return c+a;} F(6,7);", "I64 H(){I64 i,s=0; for(i=0;i<10;i++) s+=i; return s;} H;", "I64 Wh(I64 n){I64 r=1; while(n>1){r*=n; n--;} return r;} Wh(10);", "I64 D(I64 a,I64 b=7){return a/b+a%b;} D(100)+D(-50,3)*1000;", "U64 Us(U64 a,U64 b){return a/b+(a>>3)+(a<b);} Us(0xFFFFFFFFFFFFFFF0,3);", "Bool Cm(I64 a,I64 b){return a<b && b!=3 || !a;} Cm(1,2)*100+Cm(2,1)*10+Cm(0,0);", "U8 Nw(U8 a,U16 b){U8 c=a+b; return c;} Nw(200,100);", "I64 Nst(){return F(F(1,2),3);} Nst;", "I64 E8(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h){return a+2*b+3*c+4*d+5*e+6*f+7*g+8*h;} E8(1,2,3,4,5,6,7,8);", "I64 Ptr(I64 *p){*p+=5; p[1]=p[0]*2; return -p[1];} I64 PT(){I64 a[2]; a[0]=1; a[1]=0; return Ptr(a)*10+a[0];} PT;", "I64 Sh(I64 x,I64 n){return (x<<n)+(x>>n)+(~x);} Sh(-100,3);", "I64 Pp(){I64 i=5,j; j=i++; j+=++i*10; return j*100+i;} Pp;", "1+;", "Print(\"K5 says %d\\n\",6*7); StrLen(\"hello\")*2+7;", "I64 Sb(I64 a,I64 b){return a-b*2-(b-a);} Sb(5,20);", "hE8(1,2,3,4,5,6,7,8)-hE8(8,7,6,5,4,3,2,1);", "hN8(251)*3;", "I64 Gd(I64 a,I64 b){return a*100+b;} hCallFp(&Gd,3,4);", "Str2I64(\"ff\",16)+Str2I64(\"12\");", "I64 Ms(){U8 *s=MAlloc(16); I64 r; StrCpy(s,\"abc\"); r=StrLen(s)*1000+s[1]; Free(s); return r;} Ms;", "StrOcc(\"abc\",'b');", "I64 gK=5; I64 *gKp=&gK; *gKp+=37; gK*2;", "U8 gB=250; gB+=10; gB;", "I64 Sw(I64 a){I64 r=0; switch(a){case -2: r+=1; case -1: r+=10; break; case 3...5: r=500; break; case 7: return 70; default: r=-9;} return r;} Sw(-2)+Sw(-1)*10+Sw(4)*100+Sw(7)*1000+Sw(6)*100000+Sw(-3)*1000000;", "I64 Sse(I64 a){I64 r=0; switch(a){start: r=1; case 1: r+=10; break; case 2: r+=20; break; end: r*=3;} return r;} Sse(1)*1000+Sse(2)*10+Sse(5);", "F64 Fa(F64 a,F64 b){return a*b+a/b-(a-b);} I64 Fb(){F64 r=Fa(1.5,-2.25); return r(I64);} Fb;", "I64 Fc(I64 n){F64 x=n; x=x/4; return x*1000;} Fc(7)+Fc(-9)*10000;", "I64 Fk(F64 a,F64 b){I64 r=0; if (a<b) r+=1; if (a<=b) r+=2; if (a>b) r+=4; if (a>=b) r+=8; if (a==b) r+=16; if (a!=b) r+=32; return r+(a<b)*64+(a>b)*128+(a==b)*256+(a!=b)*512+(a<=b)*1024+(a>=b)*2048;} F64 Fn(){I64 b=0x7FF8000000000000; return b(F64);} Fk(1.0,2.0)+Fk(3.0,-1.0)*4096+Fk(2.0,2.0)*0x1000000+Fk(-0.0,0.0)*0x1000000000+Fk(1.0,Fn)*0x1000000000000;", "F64 Fe(F64 x){F64 y=x,z; y+=1.5; y*=-x; y-=0.25; y/=2; y++; ++y; z=y--; --y; y+=z*10; y%=7.5; return -y+(x%0.75)+(y%-0.5);} I64 Fe2(){F64 r=Fe(3.1); return r(I64);} Fe2;", "F64 Fp(F64 *p){p[1]=p[0]*2; *p+=p[1]; p[1]++; return *p;} I64 FP(){F64 a[2]; a[0]=1.25; a[1]=0; return (Fp(a)+a[1])*100;} FP;", "I64 Fhc(){I64 k=2; F64 r=hFh(2.5,3)*2+hFh(k,5); return r(I64);} Fhc;", "F64 gF=1.5; gF*=3; gF+=gF; I64 gq=gF*10; gq;", "I64 Ft(F64 x,F64 y){I64 r=0; if (x) r+=1; if (!x) r+=2; if (x && y) r+=4; if (x || y) r+=8; r+=!x*16; return r;} Ft(0.5,0.0)+Ft(-0.0,1.0)*32+Ft(Fn,0.0)*1024+Ft(0.0,0.0)*32768;", "I64 Fi(){I64 i=5; U8 b=250; i+=1.5; i*=2.5; b+=10.75; i-=b/4.0; return i*1000+b;} Fi;", "I64 Tw(I64 a,I64 b){return a*10+b;} I64 Fq(){I64 (*fp)(I64 a,I64 b); fp=&Tw; return fp(3,4)+fp(fp(1,2),5)*1000;} Fq;", "I64 Fh8(){I64 (*q)(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h); q=&hE8; return q(1,2,3,4,5,6,7,8)-q(8,7,6,5,4,3,2,1);} Fh8;", "extern I64 Xe(I64 a); 0;", "I64 Ye(I64 n){return Xe(n)*2+1;} I64 Xe(I64 a){return a*a-3;} Ye(7);", "I64 (*gfp)(I64 a,I64 b)=&Tw; I64 Gq(){return gfp(5,6)*3;} Gq+gfp(7,8);", "I64 T10(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h,I64 i,I64 j){return a+2*b+3*c+4*d+5*e+6*f+7*g+8*h+9*i+10*j;} T10(1,2,3,4,5,6,7,8,9,10)+hE10(10,9,8,7,6,5,4,3,2,1)*1000+hCall10(&T10)*1000000;", "I64 Bw(){I64 f=0; U32 a[2]; U16 h=0; a[0]=0; a[1]=0; Bts(&f,3); Bts(&f,12); Bts(&a[1],9); Bts(&h,9); return f+Bt(&f,12)*0x10000+a[1]*0x100000+h*0x10000000;} Bw;", "U16 class Ct {U8 lo,hi;};", "I64 Cd(){U16 w=0x1234; U16 x=0; Ct *p=&w; Ct *q=&x; q->lo=0x56; q->hi=0x78; return p->lo+p->hi*0x100+x*0x10000;} Cd;", "U32i union U32 {U8i u8[4]; U16i u16[2];};", "I64 Su(){U32 v=0x11223344; I64 k=1; return v.u8[0]+v.u16[1]*0x100+v.u8[3]*0x1000000+v.u8[k]*0x100000000;} Su;"};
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
  k5_want[26] = hFb;
  k5_want[27] = hFc(7) + hFc(-9) * 10000;
  k5_want[28] = hFk(1.0, 2.0) + hFk(3.0, -1.0) * 4096 + hFk(2.0, 2.0) * 0x1000000 + hFk(-0.0, 0.0) * 0x1000000000 + hFk(1.0, hFn) * 0x1000000000000;
  k5_want[29] = hFe2;
  k5_want[30] = hFP;
  k5_want[31] = hFhc;
  k5_want[32] = hGf;
  k5_want[33] = hFt(0.5, 0.0) + hFt(-0.0, 1.0) * 32 + hFt(hFn, 0.0) * 1024 + hFt(0.0, 0.0) * 32768;
  k5_want[34] = hFi;
  k5_want[35] = hFq;
  k5_want[36] = hFh8;
  // The front end drops the rest of a line after a file-scope `extern` (measured on rv64's
  // repl-cmp too), so the extern is a line of its own; the next line's Ye is compiled while
  // Xe is still extern (IC_CALL_INDIRECT2), then Xe is defined and Ye runs.
  k5_want[37] = 0;
  k5_want[38] = hYe(7);
  k5_want[39] = hGq + hgfp(7, 8);
  k5_want[40] = hE10(1, 2, 3, 4, 5, 6, 7, 8, 9, 10) + hE10(10, 9, 8, 7, 6, 5, 4, 3, 2, 1) * 1000 + hCall10(&hE10) * 1000000;
  k5_want[41] = hBw;
  // A file-scope class declaration ends the line (as `extern` does): its own line, answering 0;
  // the next line uses it, so a declaration that did not compile fails there.
  k5_want[42] = 0;
  k5_want[43] = hCd;
  k5_want[44] = 0;
  k5_want[45] = hSu;
}

U0 K5Plant()
{
  //The kernel's public functions (Compiler/StkPubs.HC), then this test's host functions.
  I64 n = BSPubsInit;
  if (n != BS_PUBS_KERNEL) {
    Print("K5 pubs: %d of %d planted\n", n, BS_PUBS_KERNEL);
    k5_fails |= 4;
  }
  //A Cmp reads the compiler's own table and not the task's (StkPubs.HC BSCmpNames).
  if (!HashSingleTableFind("PUSHFD", cmp.asm_hash, HTT_DEFINE_STR) || !HashSingleTableFind("IC_LOCK_BTS", cmp.asm_hash, HTT_DEFINE_STR) || !HashSingleTableFind("CliPrim", cmp.asm_hash, HTT_FUN) || HashSingleTableFind("throw", cmp.asm_hash, HTT_FUN)) {
    Print("K5 pubs: the host's names are not in the table a Cmp reads\n");
    k5_fails |= 2;
  }
  BSPub("I64 hE8(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h)", &hE8);
  BSPub("I8 hN8(I64 x)", &hN8);
  BSPub("I64 hCallFp(U8 *f,I64 a,I64 b)", &hCallFp);
  BSPub("F64 hFh(F64 a,I64 b)", &hFh);
  BSPub("I64 hE10(I64 a,I64 b,I64 c,I64 d,I64 e,I64 f,I64 g,I64 h,I64 i,I64 j)", &hE10);
  BSPub("I64 hCall10(U8 *f)", &hCall10);
  if (bs_pubs_bad)
    k5_fails |= 2;
  Print("K5 pubs: planted=%d bad=%d\n", bs_pubs_planted, bs_pubs_bad);
}
// Every enc row of tests/isa/<arm>.tsv (GNU as holds its bytes), assembled by the GUEST
// assembler (Compiler/AsmText.HC + the arm's AsmStk_<isa>.HC) on the arm, from the rendered
// arch_asm_enc_raw. A row that assembles to other bytes fails K5; a row refused is listed by
// name and counted, and the smoke requires the count it pins.
I64 k5_asm_equal = 0, k5_asm_refused = 0, k5_asm_differ = 0;
U0 K5AsmRows()
{
  U8 *s = arch_asm_enc_raw;
  U8 *bar;
  U8 *nl;
  U8 *code;
  U8 hex[128];
  U8 got[160];
  U8 text[256];
  U8 err[256];
  I64 n, i, hl, tl;
  ArchAsmDocInit;
  s = arch_asm_enc_raw;
  while (*s) {
    bar = s;
    while (*bar && *bar != '|')
      bar++;
    nl = bar;
    while (*nl && *nl != '\n')
      nl++;
    hl = bar - s;
    tl = nl - bar - 1;
    if (!*bar || hl >= 128 || tl >= 256 || tl < 1) {
      Print("asmrow: malformed record\n");
      k5_asm_differ++;
      return;
    }
    MemCpy(hex, s, hl);
    hex[hl] = 0;
    MemCpy(text, bar + 1, tl);
    text[tl] = 0;
    code = AsmTextBlock(text, 1, &n, err);
    if (!code) {
      Print("asmrow refused: %s: %s\n", text, err);
      k5_asm_refused++;
    } else {
      got[0] = 0;
      for (i = 0; i < n && i < 79; i++)
        CatPrint(got, "%02x", code[i]);
      Free(code);
      if (StrCmp(got, hex)) {
        Print("asmrow DIFFER: %s: got %s want %s\n", text, got, hex);
        k5_asm_differ++;
      } else
        k5_asm_equal++;
    }
    s = nl;
    if (*s)
      s++;
  }
  Print("K5 asm rows: equal=%d refused=%d differ=%d\n", k5_asm_equal, k5_asm_refused, k5_asm_differ);
  if (k5_asm_differ || !k5_asm_equal)
    k5_fails |= 4;
}

U0 K5Body(I64 arg)
{
  I64 i, got;
  no_warn arg;
  CInit;
  K5Plant;
  K5Wants;
  K5AsmRows;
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
