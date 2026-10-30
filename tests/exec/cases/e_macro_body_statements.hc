// WHAT A FUNCTION-LIKE MACRO BODY REALLY ACCEPTS, measured rather than asserted.
//
// docs/HOLYC_STRUCT_LIMITS.md #30 said "a macro body must be an **expression**" and "there is no
// `do { ... } while (0)` either -- the same parse error, from the `do`". **BOTH HALVES OF THAT
// ARE WRONG**, and this file is what says so: `if`, `while`, `do`/`while(0)` and a bare block all
// compile and run in a macro body.
//
// The real defect is narrower and this case pins its EDGE: inside an `if` in a macro body, a
// MACRO PARAMETER used as an ARRAY BASE does not parse.
//
//     #define M(f,s,v) if (v) f[s] = 1;        error: Expected ';' or ','   <- f is a parameter
//     #define M(s,v)   if (v) arr[s] = 1;      compiles                     <- arr is a global
//     #define M(f,s,v) f[s] = v;               compiles                     <- no `if`
//     #define M(f,s,v) do { f[s] = v; } while (0)   compiles                <- `if` is the trigger
//
// Parenthesising the parameter does not help, nor does bracing the arm, nor putting it in the
// `else`; and the `if` triggers it even inside a `do` block. So the workaround NASA's
// SC_SET_HKTLM_RTS_MASK needs -- re-expressing the body as one assignment -- is still the right
// one, because that macro has exactly the failing shape. What changes is that a translator should
// NOT avoid `while` or `do`/`while(0)` in a macro body: those work.
//
// EVERY LINE BELOW IS A SHAPE THAT COMPILES. The ones that do not cannot be in this file at all
// -- the compiler refuses the unit -- so the failing side is recorded in the doc's matrix and
// re-measured by hand. That asymmetry is why this file pins the WORKING shapes: if one of them
// ever stopped compiling, the next translator would reach for the hand-collapsed expression
// everywhere instead of only where it is needed.
U8 arr[4];
I64 g;
U8 *pp;

#define M_ASSIGN(f, s, v)  f[s] = v
#define M_IF_GLOBAL(s, v)  if (v) arr[s] = 1;
#define M_IF_SCALAR(x)     if (x) { g = 7; }
#define M_IF_DEREF(x)      if (x) *pp = 3;
#define M_IF_READ(x)       if (x) g = arr[1];
#define M_WHILE(f, s, v)   while (v) { f[s] = 9; v = 0; }
#define M_DO(f, s, v)      do { f[s] = v; } while (0)
#define M_BLOCK(x)         { g = x; }
#define M_TERNARY(f, s, v) f[s] = (v) ? 5 : 0

I64 main()
{
  I64 r = 0;
  I64 k;

  pp = arr;

  // an assignment through a parameter-subscript, with no `if`: the shape that works
  M_ASSIGN(arr, 0, 11);
  r = r * 100 + arr[0];
  // 11

  // an `if` whose body subscripts a GLOBAL array -- the parameter is only the index
  arr[1] = 0;
  M_IF_GLOBAL(1, 1);
  r = r * 100 + arr[1];
  // 1

  // an `if` over a scalar parameter, braced body
  g = 0;
  M_IF_SCALAR(1);
  r = r * 100 + g;
  // 7

  // an `if` whose body writes through a dereferenced global pointer
  arr[0] = 0;
  M_IF_DEREF(1);
  r = r * 100 + arr[0];
  // 3

  // an `if` whose body READS a global subscript
  arr[1] = 4;
  g = 0;
  M_IF_READ(1);
  r = r * 100 + g;
  // 4

  // a `while` whose body subscripts a PARAMETER -- this is the one the doc's "must be an
  // expression" claim forbids outright, and it works
  k = 1;
  M_WHILE(arr, 2, k);
  r = r * 100 + arr[2];
  // 9

  // `do { ... } while (0)`, which the doc said was "the same parse error, from the `do`"
  M_DO(arr, 3, 6);
  r = r * 100 + arr[3];
  // 6

  // a bare block
  g = 0;
  M_BLOCK(8);
  r = r * 100 + g;
  // 8

  // and the documented workaround's own shape, a conditional EXPRESSION
  M_TERNARY(arr, 0, 1);
  r = r * 100 + arr[0];
  // 5

  return r;
}
