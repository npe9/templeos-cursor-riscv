# Structs by value: what this compiler does, and what it does not

Three limits found in one afternoon by translating NASA cFS, which is the first code in this tree
to move structs around by value at all. Each has a reproduction you can run; two are open.

Nothing in `Kernel/`, `Adam/` or `Compiler/` is affected today — every `*a = *b` in the tree is a
scalar copy, and the only by-value class returns are 8 bytes or smaller. These bite new code, and
they bit the cFS translation immediately.

## 1. Returning a class larger than 8 bytes — DIAGNOSED (was silent corruption)

There is no struct-return ABI. A `return` loads the value into `a0` with one `ld` and the caller
stores it with one `sd`. That is exactly right for a class of 8 bytes or fewer and silently
truncates everything larger.

    class S4  { U32 a; };              returns correctly
    class S8  { U32 a; U32 b; };       returns correctly
    class S12 { U32 a; U32 b; U32 c; } third field lost
    class S16 { I64 a; I64 b; };       second field lost; if it held a pointer, the first use
                                       faults -- observed as a load from 0x7a00000079, which is
                                       the two fields packed and used as an address

The RISC-V ABI wants `a0`+`a1` for up to 16 bytes and a hidden destination pointer beyond that.
Neither is implemented. `host/parser.c` has a `return_class` field on every function that is set
to NULL and never read, which is the shape of the missing feature.

**What was done:** the compiler now REFUSES such a return with a diagnostic naming the class and
its size, instead of miscompiling it. Nothing correct depended on the old behaviour, because the
old behaviour never produced a right answer. It does flag one piece of stock TempleOS --
`CDirEntry MGFind(...)` in `Adam/Opt/Utils/Merge.HC`, returning a ~100-byte class by value. That
file is in no host build (`MakeUtils.HC` includes it, and nothing in any `.PRJ` includes
`MakeUtils`), so it has been quietly uncompilable-correctly all along and now says so.

**Still open:** implementing the ABI. Until then, return a pointer or take a destination argument.
`CFE_Config_GetArrayValue` in `Kernel/Cfs/cfe/cfe_config.HC` is the one signature in the cFS
translation that deviates from NASA's for this reason, and it says so at the call site.

## 2. Assigning a class larger than 8 bytes copies only 8 when the LEFT side is not an instance — FIXED for a member LHS

    class S16 { I64 a; I64 b; };
    U0 CopyDeref(S16 *dst, S16 *src) { *dst = *src; }   // copies a, leaves b untouched

WHICH SIDE IS BROKEN, measured rather than inferred. With a 28-byte class and the same two
objects, the two directions are not alike:

    class RV   { U32 sig; I16 leap; U16 sel; U32 a; U32 b; U32 c; U32 d; U32 e; };
    class Area { U32 head; RV vars; U32 tail; };

    local = area.vars;      // LHS is a class INSTANCE -- all 28 bytes copied, correct
    area.vars = local;      // LHS is a MEMBER designator -- sig and leap arrive, `e` is 0

So it is not "a deref on the right" and not the class size on its own: it is whether the LEFT
side is a class instance. `tail` is untouched either way, so the bad case is a SHORT copy and not
an overrun -- which is why it reads as a plausible value rather than as a crash.

`ParseAssignment` emits `IC_BLOCK_COPY` only when the test at "Whole-struct assignment"
(`host/parser.c`) holds, and that test requires the left side to be a class INSTANCE --
`!pointed_to_type && !is_array` -- so a member or a dereferenced pointer falls through to the
ordinary single-store path and stores eight bytes.

**A fix was attempted and reverted** before this one. Extending the condition to "LHS ends in an
`IC_DEREF`" also caught `Entry->Datum.AsPointer = Ptr`, because a member store through a pointer
also ends in a deref and also leaves the ENCLOSING 16-byte class in `last_expr_class`. That
block-copied sixteen bytes where a single pointer store belonged and broke
`CFE_Config_SetString`.

**FIXED for a member LHS**, and the discriminator was already in the tree: `CMemberLst` carries
the member's OWN type, and for a scalar or a pointer member `member_class` is NULL. Instrumenting
the decision point across the five shapes that reach it settles it without guesswork —

| statement | `last_member` | `member_class` | `pointed_to_type` | wanted |
|---|---|---|---|---|
| `area.vars = local` | `vars`/28 | **`RV`** | 0 | copy 28 |
| `area.vars.sig = 5` | `sig`/4 | — | 0 | one store |
| `ent.Datum.AsPointer = &t` | `AsPointer`/8 | — | **4** | one store |
| `ent.Datum.AsInt = 7` | `AsInt`/8 | — | 0 | one store |
| `plain = 3` | — | — | — | one store |

`member_class != NULL` is the whole discrimination; the size, pointer, array and function-pointer
checks are belt and braces, and requiring it to EQUAL the LHS expression's class is what makes a
stale `last_member` from an earlier statement harmless.

`tests/exec/cases/e_struct_assign_member.hc` pins all five shapes, with the neighbours on both
sides of the copied member read back so a block copy of the wrong SIZE is caught too. Two
controls: removing the member branch reproduces the short copy, and dropping the `member_class`
guard fails both the case and the cfs gate -- the latter being exactly what the reverted attempt
broke.

**STILL OPEN: a bare `*dst = *src`** on a pointer-to-class. There is no member there, and the
pointee's class is not in hand at the decision point. No cFS source written so far does it:
across TIME, EVS, fs, ta, msg and config, every whole-struct assignment goes through an instance
or a member.

**No workaround needed any more** for the member form. `CFE_Config_GetArrayValue` still copies
field by field with a comment, which is harmless. The site that prompted this --
`CFE_TIME_ResetDataPtr->TimeResetVars = LocalResetVars` in `CFE_TIME_UpdateResetVars`, a 32-byte
assignment whose sibling four functions earlier goes the other way and always worked -- now
compiles to a 32-byte copy.

## 3. Indexed access to a local array reading zero in some frames — OPEN, not characterised

In one function -- `U32 a[3]; U32 ARR[3]; I64 b[3];` in `main`, three elements assigned per
source line -- `a` and `b` read back correctly and `ARR` read back as zero, with the addresses of
all three correct and 16 bytes apart. Reduced attempts did NOT reproduce it: two `U32[3]` locals
work, three arrays work, mixed sizes work, a trailing scalar works. So the trigger is something
narrower that this note does not yet name, and the reproduction above is the only one in hand.

It is recorded rather than chased because the cFS oracle did not need a stack array there: the C
declares `static const uint32 ARR[3]`, which is not on the stack, so the faithful HolyC is a
file-scope array and that is what the transcript uses.

**If you hit "an array reads back zero and its address looks right", start here.**

## 4. Indexing a parenthesised `&array[N]` expression is off by one — OPEN

    class Rec { I64 a; I64 b; };
    Rec tbl[10];
    #define SLICE (&tbl[4])

    tbl[6].a     -> 6      correct
    base = &tbl[4]; base[2].a -> 6      correct
    SLICE[2].a   -> 5      WRONG, and silently so

Taking the base into a local variable first is correct; indexing the parenthesised expression
directly is not.

**The mechanism is now known, and half of it is fixed.** Parenthesising a base threw away the
container symbol, and with it the ELEMENT SIZE, so `PtrElemInfo` fell back to 8 bytes. On a
16-byte record that is half a step, which is exactly the "one slot low" above. The same fallback
made a much simpler case silently wrong:

    U8 m[16];
    (m)[1]        read EIGHT bytes from m+8, not one byte from m+1
    (m)[1] = x    stored one byte AT m+8 — out of bounds on any U8 array shorter than 16

That half is FIXED: `cc->expr_elem_size` carries the element size across the parentheses, and
`tests/exec/cases/e_paren_base_subscript.hc` pins it for `U8`, `U16`, a local pointer, and both
the read and the write. It matters beyond the snippet, because a function-like macro that
indexes its argument produces exactly that shape — OSAL's

    #define OS_CPUSET_SET(cpu, cpusetptr) ... (cpusetptr)->affinity_mask[(cpu) / 8] |= ...

is one `->member` away from it, and a hand-written `(p)[(cpu)/8]` form is not. (NASA's own macro
goes through `->affinity_mask`, which was never affected; this was found by probing it, not by
it failing.)

The CLASS half — `(&tbl[4])[2]` where the element is a 16-byte record — is still wrong, still
one slot low, and the obvious fix is not the fix. Setting the element size at the `&` site from
`cc->last_expr_class` looks right and is not: after `h.arr[1]` where `arr` is `CBig *arr[4]`,
`last_expr_class` is `CBig` while the address points at a POINTER, and taking the class size
there made `&h.arr[1] - &h.arr[0]` scale by 64 and answer 0.
`tests/exec/cases/e_member_ptr_array.hc` returned 4 instead of 0x3c and said so. The `&` site
cannot tell the two cases apart; whatever closes this has to carry the size down from the
subscript rather than reconstruct it afterwards. The workaround below stands until then.

This is how OSAL's `OS_OBJECT_TABLE_GET(OS_global_count_sem_table, token)` went wrong. That macro
expands to `&tbl[OS_ObjectIndexFromToken(&tok)]` where the table itself is
`(&OS_common_table[OS_COUNTSEM_BASE])`, so the record came back one slot low, its `name_entry`
was NULL, and `strncpy` faulted on it. Nothing announced the off-by-one; the fault was two steps
downstream.

**Every `OS_global_*_table` in this port is such a macro.** They are all used through a local
base pointer for this reason, and any new one must be too.

### The same fallback applies to ARITHMETIC on `&array[i]`, not only to subscripting it

    W garr[8];              // W is 56 bytes
    garr + 1            ->  +56 bytes    correct
    &garr[1]            ->  +56 bytes    correct
    p = garr; p + 1     ->  +56 bytes    correct
    &garr[0] + 1        ->   +8 bytes    WRONG, and silently so
    &garr[0] + 7        ->  +56 bytes    WRONG, and a VALID element address

Measured for four containers -- a file-scope array, a class member array, a local array, and
through a pointer -- and all four are wrong the same way, which says the fallback is at the `&`
site and not in any of them. `tests/exec/cases/e_amp_index_plus_int.hc` pins it.

**The fifth line is why this needs its own case.** When `N * 8` happens to be a multiple of the
element size the wrong answer is a well-formed pointer to the wrong element, so the defect
produces a plausible address rather than a fault. The first probe written for it used `N = 3`
against a 56-byte element, where 3 bytes and 24 bytes both land inside element 0 and the two
explanations are the same number; only an `N` and a size whose product crosses an element
boundary tell "one byte per unit" from "eight".

**And `p += 1` is a THIRD answer: one byte.** Compound assignment to a pointer does not scale at
all, where `p = p + 1` and `++p` both do. Same case, last byte.

**Found from a transcript diff of one line.** `CS_GetTableTypeAsString` has a `default:` arm that
CS's own code cannot reach, because every caller passes `&CS_AppData.Tbl[n]` for n in 0..5; the
exercise reached it with `&CS_AppData.Tbl[0] + CS_NUM_TABLES`. `CS_TableWrapper_t` is 112 bytes,
so 6 * 8 = 48 is still inside element 0, `CS_GetTableId` returned 0, and the line read
`cFE Core` where NASA's C read `Undef`. The workarounds are #4's: name the array without the
`&`/subscript, or take the base into a local pointer variable first.

**One false lead, recorded because it cost two probes.** Reading a nine-field answer out of a
value packed with eight shifts -- seventy-two bits into sixty-four -- made a CORRECT spelling look
like it returned 8, and the next two probes went looking for compile-time pointer state leaking
across function boundaries. A third probe showed there is none: a `&garr[1]` in an earlier
function leaves nothing behind. **Check the width of the witness before believing what it says.**

### Calling through an element of a function-pointer ARRAY is a parse error

    I32 (*map[4])(U8 *);

    I32 (*fn)(U8 *); fn = map[0]; fn(&one);   OK
    call(map[3], &one);                       OK   (passed as an argument)
    map[0](&one);                             error: Expected ';' or ','

LOUD, not silent, so it is a boundary rather than a hazard — but it is the spelling a C reader
writes first. `tests/exec/cases/e_fnptr_array_call.hc` pins it along with the three that work
(0b15630b), including a NULL hole, because a table of handlers with gaps is the whole reason such
a table exists.

Measured BEFORE translating `cs_init.c`, not after it failed to compile: NASA's `CS_InitAllTables`
keeps four `static const` arrays indexed by checksum type, one of them
`CFE_TBL_CallbackFuncPtr_t`, and the question was whether that shape could be translated at all.
It can — NASA assigns the element to a local and passes the local on, which is the first working
spelling. cFE's own command-handler tables were checked and do not use the failing form either.
The workaround, if a later source does, is one assignment.

## 5. Compound assignment to a narrow struct field — FIXED

`x op= y` used to be emitted as a 64-bit read-modify-write whatever the destination's width.
On a 4-byte field that reads and writes 8 bytes, so the field NEXT to it takes part in the
arithmetic.

It hid well, because it only shows when the operation crosses bit 31:

| written | destination | neighbour |
|---|---|---|
| `a += 5` (a=10, b=20) | 15 | 20 — looks correct, the addend does not carry |
| `a *= 2` (a=10, b=20) | 20 | **40** — multiplied too |
| `a -= 3` (a=0, b=7) | -3 | **6** — the borrow came out of it |

The plain `=` path had computed the real store width for a long time (see the comment in
`ParseAssignment` about MMIO and the SiFive test finisher); every compound path passed
`RT_I64` instead. The fix gives them the same derivation, in `CompoundStoreType()`, and
narrows the load and the store in `EmitCompoundAssign` while leaving the arithmetic 64-bit.

Found by the cFS OSAL timer translation rather than by reasoning: `OS_TimeBase_CallbackThread`
does `timecb->wait_time -= tick_time` on an `int32` whose neighbour is `interval_time`, so a
ONE-SHOT timer — the one whose `interval_time` is 0 — had its interval borrowed to -1 and
fired on every later tick instead of once. The differential gate reported it as `t2` firing 3
times where NASA's own C fired it once.

Pinned by `tests/exec/cases/e_compound_assign_width.hc`, which returns 20070903 with the fix
and 40060803 without it.

## 6. Calling a function pointer held in a class member — FIXED

`x.fn(a)` and `p->fn(a)` did not work, and the two halves of the failure were not equally
visible:

| written | before |
|---|---|
| `m.fn(5);` | `error: Expected ';' or ','` |
| `r = m.fn(5);` | `error: Expected ';' or ','` |
| `if (m.fn(5)) ...` | `error: parse error` |
| `return m.fn(5);` | **compiled, and yielded the POINTER VALUE** |

Three parse errors cannot ship. The fourth can: measured at `0x8080007c`, the callee's address
inside the blob, where `6` was correct, with no diagnostic at all.

The cause was that a function-pointer member is indistinguishable from a plain `I64` member once
it is parsed — `raw_type` is `RT_I64` and `pointed_to_type` is 0 for both — so the postfix parser
took the load. `CMemberLst` now carries `is_func_ptr`, and the `.`/`->` cases call
`ParseFnPtrMemberCall` when the member holds a code address and a `(` follows.

The emitted shape is the one the `(*p)(args)` path already used, one IC shorter at the front.
`IC_CALL_INDIRECT` wants the code address on TOP of the eval stack, above the pushed arguments,
but the member access has already produced the pointer by the time the `(` is seen — it is
UNDER arguments that have not been parsed yet. So the pointer is parked in a frame slot, the
arguments are evaluated on top of it, and the pointer is reloaded last.

The frame slot cost a second fix. A local's offset is a `HOLY_LOCAL_MARKER` until the function's
frame size is known, and the two passes that resolve markers keyed on `IC_LEA`. An
`ICF_FRAME_SLOT` `IC_ASSIGN` is the other carrier, so the store landed at `s0 - 2^40` and the
first probe trapped on an illegal instruction after jumping to whatever the wild slot held.
`IcHoldsLocalMarker()` now names both.

Not supported, deliberately: `T (**fn)(...)` (a pointer to a function-pointer member) and arrays
of function-pointer members. Neither parses as a member declarator in the first place, so there
is no half-support to remove — an array of callbacks is written as an array of a one-member
wrapper class, which is what OSAL's event-handler table does.

Why it was worth a compiler change rather than a workaround: `Kernel/Cfs/osal` had been copying
the member to a local typed variable at four sites and saying so in a comment, and cFE's `fs`
module alone calls `Meta->OnEvent` in four places and `Meta->GetData` in one, with `es`, `tbl`
and `evs` using the same callback-table shape. A workaround repeated across every remaining
module is a deviation from NASA's source multiplied out.

Pinned by `tests/exec/cases/e_fnptr_member_call.hc`, which packs nine forms into one value.

## 7. Classes are fully packed — BY DESIGN, and it matters

There is no inter-member padding, no alignment and no tail padding:

```
class X { U8 a; U32 b; };     // sizeof 5, b at offset 1   (C: sizeof 8, b at 4)
class Y { U32 a; U8 b; };     // sizeof 5                  (C: sizeof 8)
```

This is authentic TempleOS and the kernel depends on it; it is not a defect. It becomes a
problem only when a class is supposed to mirror a C struct, which is the whole of the NASA cFS
translation. `tools/cfs/check_padding.py` is the gate: the C side is the real host compiler's
`offsetof`/`sizeof` from NASA's own headers, the HolyC side is a model that sums member sizes,
and the model's premise is itself pinned as `tests/exec/cases/e_class_packing.hc`.

Its first run found **17 of 53** translated classes wrong. Four were not padding at all but
members at the wrong WIDTH, which padding over would have buried:

| member | NASA | was |
|---|---|---|
| `OS_object_token_t.lock_mode` | `OS_lock_mode_t`, a C enum — 4 | `I64` — 8 |
| `OS_module_internal_record_t.module_type` | `OS_module_type_t`, a C enum — 4 | `I64` |
| `CFE_Config_ValueEntry.ActualType` | `CFE_ConfigType_t`, a C enum — 4 | `I64` |
| `OS_SockAddrData_t` (a union) | 32, rounded up from a 28-byte buffer | 28 |

A C enum whose enumerators fit in `int` is four bytes, so an enum-typed member is `I32`. The
token one cascaded: it made every `OS_object_token_t` 24 bytes against NASA's 20 and shifted
`OS_object_iter_t` and `OS_timecb_internal_record_t` with it.

The remaining thirteen are padding, written as `U8 _pad0[4];` members. `check_structs.py` skips
a member matching `_pad\d*` so the two gates do not fight: one owns field membership and order,
the other owns the bytes.

## 8. An array member in an aggregate initializer SWALLOWS THE NEXT VALUE — OPEN, and SILENT

**THE CODE BLOCK HERE SAID "parse error" AND IT WAS WRONG, which the prose below already
contradicted.** Measured 2026-10-29: the shape COMPILES and misplaces a value.

```
class E { I32 Number; U8 _pad0[4]; U8 *Name; };
E T[1] = {{-15, 0, "abc"}};        // COMPILES. Number = -15 correctly; Name is NULL
```

The `0` is taken as the whole of `_pad0`, and then `"abc"` lands in the padding rather than in
`Name` — so the first member reads correctly and the one after the array member is LOST. A probe
reading both as integers returns 85 for `Number + 100` and 0 for `Name != NULL`.

**The array member CAN appear if it gets its OWN braces**, which the old heading denied:
`class S { U8 n[4]; I64 v; }; S s = {{1,2,3,4}, 7};` compiles and both members land. So the defect
is the array member initialised POSITIONALLY by a bare scalar, not its presence.

With `U32 _pad0;` instead of the array, the same initializer compiles and the values land
correctly. So it is the array MEMBER initialised without braces that misparses, not the count of
elements or the zero.

Found while padding `OS_ErrorTable_Entry` for limit #7: OSAL's error-name table is 42 rows of
positional initializers, and NASA's C skips the padding silently because it uses the field
order, not designated initializers. The translation has to write the `0`. The padding member is
therefore a scalar at that one site, with a comment saying why it differs from the `U8 _pad0[N]`
used everywhere else.

The failure was loud but only at the gate, not at the compiler: the first attempt kept
`U8 _pad0[4]` and left the 42 rows alone, so the string pointer landed in the padding and
`OS_StatusToString` returned `OS_UNKNOWN(-15)` for every code in the table. Four transcript
lines, and the parse of the initializer had silently taken the second element as `_pad0`.

## 9. `sizeof` of a dereference or a member reached through a pointer — OPEN

```
sizeof(*p)                  parse error
sizeof(Hdr->Description)    parse error
sizeof(h.Description)       works
sizeof(CFE_FS_Header_t)     works
```

So it is the `*` and the `->`, not `sizeof` itself. The dot form on a value is fine.

This one is loud when it is at the top level of a file and silent-ish when it is inside an
include: the error reported is the generic `parse error` at `0:1` of the OUTERMOST file, with no
line number anywhere near the construct. It cost a bisect twice — once on
`StrNCpy(Hdr->Description, ..., sizeof(Hdr->Description) - 1)` in `cfe_fs_api.HC`, and again on
`MemSet(cpusetptr->affinity_mask, 0, sizeof(cpusetptr->affinity_mask))` in OSAL's cpu-set
helpers, where the whole of `cfe_ta_task.HC` appeared to be unparseable because one line four
includes deeper was.

cFS writes both forms constantly, so the translation names the type or the constant instead and
says so at each site. `check_padding.py` is what keeps the named constant and the real size the
same thing.

## 10. A call to a variadic function the compiler has not seen yet — OPEN, and SILENT

A HolyC variadic function receives an implicit `(argc, argv)` pair, and the CALL SITE is what
builds it. So the call site has to know the callee is variadic — and a call to a function that is
defined further down the file, with no prototype above, does not.

```
U0 Later(U16 a, U8 *f, ...);          // with this line:    argc=1, argv valid
U0 Caller()  { Later(1, "f %s", x); }
U0 Later(U16 a, U8 *f, ...) { ... }   // without it:         argc=9, argv stale
```

Measured, with the prototype removed from a four-argument call: `argc` came out as the last
ARGUMENT's value and `argv` as a pointer left over from an earlier frame. Nothing is reported at
compile time, and nothing is reported at run time either unless the callee actually reads `argv`
— so a format string with no conversions passes, and the same call with a `%d` in it reads an
arbitrary address. In `cfe_evs_utils.HC` it reached `StrPrintNV` as `nargs=1, args=NULL` and
faulted on a load from address 0, which is the lucky outcome.

C has the same requirement, so a prototype is 1:1 with NASA's header either way. What is
different is that C's compiler says `implicit declaration of function`. Two distinct shapes to
watch for, and both were present in this tree:

- `EVS_SendEvent`, defined at the bottom of `cfe_evs_utils.HC` and called from four places above
  it. Fixed by adding NASA's own prototype.
- `CFE_EVS_SendEvent`, declared NON-VARIADIC in `cfe_ta_task.HC` (a three-parameter stub
  declaration, from when EVS was not translated) and defined VARIADIC in `cfe_evs.HC`, which is
  included later. Every TA event call went through the non-variadic declaration. This one no
  checker could see: `check_signatures.py` compares the DEFINITION's arity against NASA's, and
  the definition was right.

## 11. `uv /= base` emits a SIGNED divide for an unsigned left operand — OPEN

```
U64 uv = 0xFEDCBA9876543210;
U64 base = 10;
uv % base      ->  unsigned, correct
uv / base      ->  unsigned, correct
uv /= base     ->  SIGNED
```

The binary form and the compound form of the same operation on the same two variables disagree:
the compound assignment does not consult the left operand's type for signedness. `%` is
unaffected, in either form.

Found in `StrPrintNV`'s digit loop, where `dig[ndig++] = hexd[uv % base]` was unsigned and
`uv /= base` on the next line was not. `%llu` of a value above 2^63 printed 17 digits where C
printed 20 — and the first digit was right, because the first `%` happens before the first
divide. Nothing below 2^63 is affected, which is every value cFS prints, so this had no visible
effect and would not have had one for a long time.

Worked around by writing `uv = uv / base`. `tests/exec/cases/e_strprint_hex.hc` pins the output,
and its `%llu` line is the case that fails if the compound form comes back.

## 12. A `static` local is a GLOBAL under the bare name, so two functions collide — FIXED

```
U0 A() { static I64 n; n++;     ... }
U0 B() { static I64 n; n += 10; ... }
```

Two functions, each with its own `static I64 n`. Running this faults:

```
TRAP mcause=0x5 (load-fault) mepc=blob+0x7bc mtval=0x0
...
    li   a0,0
    ld   a0,0(a0)
```

One of the two resolves to **address 0**. `parser.c` says what it does at the site —

```c
// For static variables, treat as globals scoped to function
if (is_static) {
  bool result = ParseGlobalVariable(cc, type, var_name);
```

— and the comment claims the scoping that the call does not do: the name goes into the global
hash table bare, so the second declaration lands on the first's entry and re-aims it. The same
file already warns about exactly this hazard for ordinary globals ("A global redefined with a
different type is almost always a COLLISION"); a function-static is that collision with the same
type, which is the case that stays silent.

Found translating cFS's dispatchers. `cfe_ta_dispatch.c` and `cfe_evs_dispatch.c` both cache
their message ids in function-local statics, and **both call them `CMD_MID` and
`SEND_HK_MID`** — every cFE module's dispatcher does. With both translated, `CFE_TA_TaskPipe`
faulted; the ta copy had been clobbered by the evs one four files later.

**FIXED**, and the EVS dispatcher now carries NASA's own names again.

The scoping is made real in two halves, because `ParseFunction` has thirteen exits and HolyC has
no nested functions:

- **At the declaration**, whatever the bare name means is UNLINKED from the table and remembered,
  so `ParseGlobalVariable` always builds a FRESH object and never re-aims an existing one. That
  is also what stopped a static local hijacking a real file-scope global of the same name — the
  further-out half of the same bug, which used to orphan the *global's* address.
- **When the next function definition starts**, the previous function's statics are RETIRED: each
  is re-added under a unique key, so it stays in the table and therefore stays resolvable by
  address, laid out and initialised, while the bare name goes back to whatever it displaced.

**A regression this fix shipped, found and fixed 2026-11-24:** both halves also ran for a
FILE-SCOPE `static I64 secret = 7;` (the same `is_static` branch parses it), so the next function
definition retired it to `secret$fnstatic1` and `main` reported `Undefined variable 'secret'`.
Compliance c090/p033 were red from that commit on for seven weeks. The bookkeeping now runs only
when `cc->symtab->parent` is set, i.e. inside a function body.

`tests/exec/cases/e_static_local_scope.hc` pins it: the same static name in three functions, two
statics each, one of them through the `static I64 a, b;` comma path, one with an initialiser that
must run once, and a file-scope `n`/`m` pair that must still read 500/600 afterwards. Its expected
value is computed from the arithmetic, not read off a run. Commenting out the retire call makes
the case crash.

One thing it does NOT do: retire the LAST function's statics, because nothing follows them. Their
bare names stay visible to file-scope code after that function — wrong, harmless, and written
down here rather than left to be rediscovered.


## 13. Re-including an already-included guarded file can lose the rest of the including file — OPEN

```
// m.hc
#include "u.HC"        // first time: read normally
#include "p.HC"        // p.HC also does #include "u.HC"
```

When `u.HC`'s guard is already satisfied, the re-include from inside `p.HC` is skipped — and
**everything after that line in `p.HC` is skipped with it.** No diagnostic, exit status 0, and the
functions simply are not in the binary.

Measured on the real thing, not on a model: `cfe_time_api.HC` included `cfe_time_utils.HC`, which
the driver had already included, and all forty-six of the API's functions vanished.
`tools/blob_imports.py` was what noticed — `CFE_TIME_Add` appeared as an UNRESOLVED IMPORT in a
unit that visibly defines it, which is not a state that should exist. `HOLYC_MAP` then confirmed
the file contributed nothing at all, and planting three marker functions at the top, middle and
end of it showed none of them arriving.

**Bisected to four comment lines.** Cutting `cfe_time_utils.HC` at balanced-brace boundaries and
re-testing each cut narrows it to these:

```
//   CFE_TIME_SetSource   #if CFE_PLATFORM_TIME_CFG_SOURCE == true   (0 here)
//   CFE_TIME_SetSignal   #if CFE_PLATFORM_TIME_CFG_SIGNAL == true   (0 here)
//   CFE_TIME_SetDelay    #if CFE_PLATFORM_TIME_CFG_CLIENT == true   (0 here)
// All three are whole-function #if bodies in cfe_time_utils.c, so ...
```

Rewording all four so the text does not contain `#if` fixes it, deterministically and
repeatably: with them, the API contributes 0 functions; without them, 46. That makes the
conditional-skip scanner counting directives inside COMMENTS the obvious suspect — the four
unmatched `#if`s would make the skip run past the file's own `#endif` and keep going.

**NOT YET CHARACTERISED, and that is said rather than papered over.** A synthetic file with one,
and then with four, `#if`-mentioning comments does NOT reproduce it, so the obvious mechanism is
not the whole story — position in the file, interaction with the nested `#ifndef CFE_PSP_SUCCESS`,
or file length may all matter. Anyone fixing this should start from
`cfe_time_utils.HC` at commit time and the bisect harness in the session log rather than from a
small case, because the small case is what misled this diagnosis for an hour.

**Workaround in use, and it is the better style anyway:** a translated unit does not include its
siblings. `cfe_time_api.HC` states its required include order in its header comment, as every
other file in `Kernel/Cfs` does, and the driver provides it. The comments are also reworded, so
the file is not relying on that alone.

**The real cost is the SILENCE.** A file that contributes nothing, with a clean exit, is the worst
shape a compiler bug can take. What caught it was an invariant, not a test: the import trailer
must not list a name the unit defines. That check already existed for a different reason --
`docs/CFS_PLAN.md` has the measurement where it caught a silent bind to the host C runtime.

## 14. A statement starting with an ALL-UPPER-CASE variable name was discarded — FIXED

```
I64 Y = 10;
Y++;        //  discarded.  Y stays 10.
Y += 5;     //  discarded.
Y = Y + 1;  //  works.
```

HolyC lets an x86 instruction be written bare in source (`MOV U64 [RSI],R13`), and `parser.c`
recognised one at statement start by its SHAPE: an all-upper-case name whose next token is not
one of `( = ; . -> , )`. Anything else was taken for an opcode with an operand and **the whole
line was skipped**, with a note and a clean exit. `++` is not in that list, so `Y++;` was an
instruction as far as the parser was concerned.

Lower-case and mixed-case names were never affected, which is why this survived: almost nothing
in the kernel names a variable in capitals, and neither does cFS. The one that did was mine.

**What found it was not a test.** `CFE_TIME_UnixToCalendar` walks a year at a time from the UNIX
epoch with `Y++`. With the increment gone every year was 365 days, so the walk from 1970 ended
where it started and `CFE_TIME_Print` rendered `1970-003` where glibc's `strftime` renders
`1980-001`. The differential transcript compared those two strings. A plausible date, not a
crash, in the one function whose output is a packet payload.

**And it took an hour longer than it should have**, because every small reproduction disagreed
with the next: varying the loop form, the initial value, the number of locals and pre- versus
post-increment each produced a passing case, and two near-identical functions differing only in a
variable's name behaved differently. The step that settled it was DISASSEMBLING the four-line
case and counting `addi rd,rs,1` instructions -- one emitted where two were written -- and then
sweeping all twenty-six letters, which showed twenty-five failing and lower case untouched. Read
the emitted code earlier than feels necessary; a shape this odd is a parser decision, not an
arithmetic one.

**The fix has two halves:**

- every modifying operator that can follow a name is excluded: `++ -- += -= *= /= &= |= ^= <<= >>= %=`
- **a name the compiler already knows as a local is not an instruction** -- the general guard,
  and the reason a future operator added to the lexer cannot reopen this

A first version also tested `cc->lex.hash_entry->type & HTT_GLBL_VAR`. Dropping that clause
changes nothing any gate can see -- all five probes, the exec case, the refusal and
`newline-semi-smoke` are identical with and without it -- because a global never reaches the
branch in the first place. It is not in the fix. An unwitnessed clause in a parser is a
liability, not insurance, which is the same rule [[hash-gates-need-properties]] states for gates.

**Each half has a gate that fails when only that half is removed, and finding them took a
second look.** The first version of the oracle was `Y++` and its eleven siblings, and that case
passes with EITHER half present -- so it witnessed the conjunction and nothing else. Someone
could delete the symbol check later and the gate would stay green. Two cases separate them:

- `tests/exec/cases/e_upper_name_stmt.hc` declares an all-caps ARRAY and assigns through it,
  `ARR[0] = 7;`. `[` is not an operator, so it is in neither list -- only the symbol-table guard
  keeps those lines. Remove that guard alone and this case fails.
- `tests/holyc/refused/upper_name_undeclared.hc` is a bare `FOO++;` on a name nothing declared,
  and the compiler must REFUSE it. The symbol check cannot fire on an undeclared name, so only
  the operator list makes the compiler look at the line at all; remove the list alone and the
  file compiles clean with the typo discarded. Checked by `make struct-refusals-check`.

An exec oracle can only witness the symbol guard and a refusal can only witness the operator
list, because the two halves differ in exactly that: whether the name is declared. The exec case
also includes a real `CLD` statement, so a "fix" that disabled the feature would be caught.

**IT IS LOCALS ONLY, AND THAT WAS WORTH MEASURING RATHER THAN ASSUMING.** Five one-function
probes, each the smallest program that can show one shape, run against the PRE-FIX compiler:

| probe | shape | pre-fix result |
|---|---|---|
| `p_loc_inc` | `I64 Y = 10; Y++;` | **10** — broken |
| `p_loc_arr` | `I64 ARR[3]; ARR[0] = 7;` | **0x808000e8** — broken, and reading uninitialised stack |
| `p_glb_inc` | `I64 GCTR; GCTR++;` | 11 — correct |
| `p_glb_arr` | `I64 GARR[3]; GARR[0] = 7;` | 7 — correct |
| `p_glb_memb` | `P GTAB[2]; GTAB[0].a = 7;` | 7 — correct |

A GLOBAL never reached that branch: it has a hash entry, so the parser took a different route
before the shape test could see it. A LOCAL does not, which is why `Y` inside
`CFE_TIME_UnixToCalendar` was the shape that broke and why nothing else in the tree was.
`CFG_ARR[0] = 11;` has been in the cFS differential oracle for several commits with a
byte-identical transcript, `RVDisasm.HC` fills `RN[0] = "zero"` through `RN[31]`, and
`cfe_target_config.HC` writes `CFE_CORE_MODULE_LIST[0].Name` — all globals, all always correct.

**AND A FINDING THAT DID NOT SURVIVE THE MEASUREMENT, recorded because the way it failed is the
reusable part.** An audit for an all-caps name followed by a modifying operator turned up
`bootstrap/seed/vim.hc:927` -- `VN++` inside the editor's file loader -- and with that increment
discarded the loader would write every line into `VLn[0]`, leave `VN` at 0, and the `VN < 1`
guard would then replace the lot with one blank line: opening a file with content would show an
empty buffer. It was written up as a second, independent instance of the same compiler bug.

It is not one. `VN` is declared at file scope on line 8 of that file, so it is a GLOBAL, and the
table above says globals were never affected. The editor was always fine. What produced the wrong
conclusion was reasoning from the SHAPE of the source line -- all caps, followed by `++` -- which
is the same reasoning the parser was doing wrong, and applying it without checking the one
property that turned out to decide the outcome. The grep was correct and the inference from it
was not.

The remaining audit result is the real one: outside the test cases, the only affected site in the
tree was `cfe_time_api.HC`'s `Y`. Nothing in this kernel names a LOCAL in capitals.



## 15. `#if <expr>` is UNCONDITIONALLY TRUE — OPEN

```c
#define Z 0
#if Z
  r += 1;      // taken
#else
  r += 2;      // skipped
#endif
```

`host/lexer.c`'s directive handler says it outright: *"#if — only literal 0 / non-zero"*. It
looks at the first non-blank character after the directive, treats a literal `0` as false, and
treats **anything else** as true. So `#if 0` works, and

- `#if MACRO` where `MACRO` is `0` — **true**
- `#if MACRO` where `MACRO` is `FALSE` — **true**
- `#if UNDEFINED_NAME` — **true**
- `#if (MACRO == 1)` where `MACRO` is `0` — **true**

`#ifdef` and `#ifndef` are evaluated properly, and the `#else` arm is correctly skipped. That last
part is what makes this quiet rather than loud: the file compiles, one branch runs, and it is the
wrong one. There is no diagnostic.

**What it costs in the kernel, which is not a hypothetical.** `Kernel/KernelA.HH:2785`:

```c
#define _CFG_HEAP_DBG FALSE

#if _CFG_HEAP_DBG
class CMemUsed { CHeapCtrl *hc; U8 *caller1,*caller2; CMemUsed *next,*last; I64 size; U0 start; };
#else
class CMemUsed { CHeapCtrl *hc; U0 caller1,caller2;   U0 next,last;         I64 size; U0 start; };
#endif
```

The `FALSE` is ignored, so this kernel uses the DEBUG layout. **Measured both ways** with the
declarations copied verbatim into an exec case, rather than inferred from reading them — which
matters here more than usual, because the thing in question is how this compiler reads text:

| layout | `CMemUsed` | `CMemUnused` |
|---|---|---|
| what `#if _CFG_HEAP_DBG` compiles today | **48** | **40** |
| what `#if 0` compiles, i.e. NASA's `#else` | **16** | **16** |

So it is 32 and 24 bytes of header per allocation that the configuration does not ask for. The
`#else` branch also COMPILES and gives 16, which was worth checking separately: it has never been
compiled in this port's life, and it leans on four `U0` zero-size members in non-trailing
positions — the shape limit #7's fix was about. It works.

**A correction to the first version of this entry, and it is the same error twice in one day.**
It said the three matching `#if _CFG_HEAP_DBG` blocks in `Kernel/Mem/MAllocFree.HC` maintain the
debug queue that goes with the layout. **`Kernel/Mem/MAllocFree.HC` is not in the RISC-V build** —
`Kernel/Kernel_RV.PRJ` includes `Mem/MakeMem` and not it, because that file is x86 assembly. The
claim came from grepping for the directive and reasoning about what the grep found, which is
exactly how the `vim.hc` paragraph under #14 went wrong. What IS built is `KernelA.HH`, so the
class DEFINITIONS are the real consequence and the queue maintenance is not. `Adam/AMem.HC` and
`tos/Misc/OSInstall.HC` have one site each and are likewise not in this kernel's project file.

**What it cost in cFS, and how it surfaced.** `cfe_time_tone.c`, `cfe_time_task.c` and
`cfe_time_dispatch.c` between them carry 35 configuration directives, and the first version of the
translation kept them. Every one was compiled in, including the time-CLIENT branches and the three
external-source branches this port does not build, so the blob referenced `CFE_TIME_SetDelay`,
`CFE_TIME_SetSignal`, `CFE_TIME_SetSource`, `OS_GetLocalMET` and `OS_SelectTone` — none of which
exist here. **The blob's import trailer is what caught it** ([[blob-import-trailer-witness]]);
nothing else would have, because each of those names is one a C runtime could plausibly bind.

**WHAT THE FIX CANNOT BE, and this is the part that took reading `tos/Doc/Directives.DD` to
learn.** HolyC's `#if` is not a preprocessor conditional. It is evaluated by a compiler that
EXECUTES CODE at compile time and can read the live kernel's globals, and two of the five distinct
`#if` expressions in this tree depend on exactly that:

```
Demo/Lectures/PCIInterrupts.HC:3   #if mp_cnt>1        mp_cnt is a RUNTIME KERNEL GLOBAL
tos/Misc/OSInstall.HC:217          #if __CMD_LINE__
Demo/WebLogDemo/WebLogRep.HC:525   #if __CMD_LINE__
```

and `__CMD_LINE__` is not a number. `tos/Doc/Directives.DD` defines it, with `__DATE__`,
`__TIME__`, `__LINE__`, `__FILE__` and `__DIR__`, as

```c
#define __CMD_LINE__ #exe{StreamPrint("%d",Fs->last_cc->flags&CCF_CMD_LINE && ...);}
```

— a `#exe` block that runs at compile time and PRINTS A DIGIT INTO THE TOKEN STREAM. This
compiler skips `#exe` blocks (`host/lexer.c`: "nothing to run here"), so `__CMD_LINE__` expands
to nothing at all.

So a constant-expression evaluator is the right fix for the four sites that are constants and
cannot be the fix for the other three. The shape that works:

- expand the `#define`s on the line; if what remains is a constant integer expression, EVALUATE it
  with HolyC's precedence — which covers `_CFG_HEAP_DBG`, `MAKE_LITE`, `MAKE_DBG` and `MAKE_STAFF`
- if it is not constant-foldable — empty after a skipped `#exe`, or naming a declared global like
  `mp_cnt` — keep today's behaviour of taking the branch, and emit a NOTE naming the expression.
  Today's behaviour becomes a recorded decision instead of a silent one, which is the whole
  complaint about the current state.

**TWO MORE LIVE WRONG BRANCHES, from the same grep.** `Demo/AcctExample/TOS/TOSDistro.HC` has
`#define MAKE_DBG 0` on line 6 and `#if MAKE_DBG` on line 332, so the debug branch of the distro
builder is compiled; `MAKE_LITE` is 1 and happens to be right by accident. Those are the only
`#if` sites in this tree whose values are plain numbers in the same file.

**Until it is implemented**, the translation resolves NASA's configuration directives BY HAND and
each one leaves a bracketed comment naming the guard, its value and which branch survived — so the
HolyC can still be read against the C line for line. `cfe_time_utils.HC` and every earlier TIME
file already did this; what changed is that these three had enough configuration in them to make
the silence dangerous rather than untidy.

**GATE: `tests/exec/cases/e_pp_if_known_wrong.hc`, and it is pinned to the WRONG value on
purpose.** It expects `0x457`, which is every `#if` branch taken; C would give `0x4c6`. If the
case starts failing, `#if` has been implemented and the pin should become `0x4c6` — not be made to
reproduce `0x457`. The manifest says so on the line above it. The case also includes a genuinely
true `#if 1`, so a "fix" that made every `#if` false would be caught too.

**When it is fixed, expect the kernel's heap layout to change** — `CMemUsed` 48 → 16 and
`CMemUnused` 40 → 16, measured above rather than predicted. That is the correct behaviour and it is
still a behavioural change to a running allocator, so it wants its own commit and its own
measurement rather than being folded into whatever implements the directive.

**THE BASELINE IS MEASURED AND GREEN**, which is the thing to have before touching the allocator —
a red baseline would make the change unmeasurable in the way `kernel-repl-exepubs-smoke` already
is. None of these is in the cFS gate set that found this limit:

```
make kernel-heap-smoke     OK
make kernel-fs-smoke       OK
make kernel-load-smoke     OK
make kernel-boot-smoke     OK
make kernel-strprint-smoke OK
```

**`make tos` is NOT a baseline target and cannot be one: it is INTERACTIVE.**
`tests/scripts/run_kernel_tos.sh` boots the image and waits at a HolyC prompt ("Quit: q"), so it
never exits and a script that waits on it hangs — which is what happened the first time this
baseline was taken. Its startup does print `RVWinMgr interactive FAIL (ExePutS)`, in the same
family as the nine pre-existing `kernel-repl-exepubs-smoke` failures, and that is worth a look on
its own account rather than as part of this.

## 16. `sizeof` through `->` does not parse, and it swallows the rest of the unit — OPEN

```c
P  s;
P *p = &s;

sizeof(s.arr)    // works
sizeof(s.one)    // works
sizeof(p->arr)   // PARSE ERROR
sizeof(p->one)   // PARSE ERROR
```

It is the ARROW specifically. `sizeof` of a member reached with `.` is fine for both an array and
a scalar; reached with `->` it is not, and the failure mode is the problem rather than the
refusal:

```
tests/exec/cases/driver.hc:0:1: error: parse error
(1 error(s))
```

**It names the TOP-LEVEL file, at line 0, column 1** — not the file the construct is in, not the
line, and with every other error in the unit suppressed. The construct consumes to end of input,
so a 1,477-line translation reported one error pointing at line 0 of the 4,300-line driver that
included it. Finding it took a bisect that recompiled the driver against progressively truncated
copies of the new file; the formatter accepted the file in isolation the whole time, because
`--fmt` parses with a different path.

**Where it came from.** `cfe_sb_priv.c`'s `CFE_SB_GetAppTskName` writes

```c
strncmp((char *)ptr->AppName, (char *)ptr->TaskName, sizeof(ptr->AppName))
```

which is ordinary C and appears throughout cFS. The translation substitutes the array's bound —
`CFE_MISSION_MAX_API_LEN` — which `check_padding.py` verifies on `CFE_ES_TaskInfo_t`, so the
number is measured rather than copied. That is the same substitution limit #9 records for
`sizeof(arr)/sizeof(arr[0])`, and the two are probably the same underlying gap.

**GATES.** `tests/exec/cases/e_sizeof_member.hc` pins that the DOT form works for an array, a
scalar and a nested member — the workaround's premise, so a change that broke it would be caught
rather than silently making every substituted bound wrong. `tests/holyc/refused/sizeof_arrow.hc`
pins that the arrow form is still REFUSED: it is wrong today, but being quietly ACCEPTED and
miscompiled would be worse, and that is the direction a careless fix would take it.

**When it is implemented**, the refusal case starts passing and should become an exec case
asserting the value. The arrow form is valid C, NASA uses it, and the substitution above is a
deviation that only exists because of this.

## 17. `fn(args)->member` resolves the arrow against the FIRST ARGUMENT's type — FIXED 2026-12-04 for a class-pointer return; refused otherwise

**Status 2026-12-04: FIXED.** Two defects, both gone:

1. *Class.* The member was looked up in the class the ARGUMENTS left behind. A call that returns
   a single-star class pointer now sets that class (`SetCallResultPtr`), so the member resolves
   against the return type.
2. *One load too many.* After that, `Fn()->m` compiled. However, the arrow still dereferenced the
   returned pointer before adding the member offset, as if the call had returned the ADDRESS of
   a pointer. The arrow now treats an `IC_CALL_END` tail as a value, the way it already treated
   a parenthesised one. At offset 0 the call's pushed result is dropped
   (`DerefDroppingAddressSlot`). `Fn()->m` and `(Fn())->m` now compile byte-identically.
   This is the bug stock code hit: Psalmody's `if (DocPut) DocPut->flags|=DOCF_FORM;` faulted
   at mtval 0x58, the offset of `flags` added to the first word of the CDoc. Any non-NULL
   first word read a different object **silently**.

`tests/exec/cases/e_call_arrow_member.hc` asserts eight shapes by value, with a decoy in every
first word so a stray load gives a wrong byte, not a trap. The shapes are: the original
`GetA(&b,1)->y`, a scalar-argument accessor at offset 0 and at offset 2, a bare `Cur->x`, a
chain through an offset-0 pointer, `|=` and `=` through the call, and the parenthesised form.
The old compiler traps on it.

**Still refused, on purpose:** `->` on a call that does NOT return a single-star class pointer
(`I64 *Fn()`, a call through a function-pointer member, whose return class is not recorded).
The error is `'->' on a call whose return type is not a class pointer`, pinned by
`tests/holyc/refused/call_arrow_nonclass.hc`. Before, the arguments' class stood in silently.
Hoist such a call into a typed local.

The history below is the record of how it was found.


```c
class A { U32 x; U32 y; };
class B { U32 p; };
A *GetA(B *b, U16 k);
...
return GetA(&b, 1)->y;      // error: No member 'y' in class 'B' (->)
```

`GetA` returns `A *`. The compiler reports class **`B`** — the type of the call's first
argument. So a member-access through a function's return value is refused, and the diagnostic
names a class that has nothing to do with the expression, which makes the first reading of it
"the wrong function is being called" rather than "this form is not supported".

**It refuses rather than miscompiling**, and that is the whole reason this is a limit and not a
defect report. Reading `y` at `B`'s offset for `y`, or at any offset of its own, would be a
silent wrong load in the middle of an expression. `tests/holyc/refused/call_arrow_member.hc` (now `tests/exec/cases/e_call_arrow_member.hc`)
pins the refusal.

**The workaround is a local**, and it compiles:

```c
A *p = GetA(&b, 1);
... p->y
```

Found translating `cfe_es_generic_pool.c`, whose exercise wants
`CFE_ES_GenPoolGetBucketState(&pool, 1)->BlockSize`. NASA writes this shape routinely —
`CFE_ES_ComputeCRC_GetParams(CrcType)->Algorithm` is in `cfe_es_crc.c`'s own caller — so the
translation will meet it again and the hoisted local is the standing answer.

**When it is fixed**, the refusal case starts passing and should become an exec case asserting
the member's value, and the hoisted locals in `tests/exec/cases/cfs_xlat_ccsdspri.hc` can be
inlined back.


### With a SCALAR first argument it does not refuse — it loads through zero

Everything above is what happens when the first argument is a class pointer: the arrow is resolved
against that class, the member is not found, and the compiler **says so**. A reader cannot miss it.

With an INTEGER first argument there is no class to resolve against, and the compiler **does not
refuse**:

    class R { U16 State; U16 Extra; U32 Tail; };
    R rtab[4];
    R *by_index(U16 i) { if (i < 4) return &rtab[i]; return NULL; }

    p = by_index(2); p->State     ->  0x33     correct
    by_index(2)->State            ->  TRAP mcause=0x5 (load-fault) mtval=0x0

`tests/exec/cases/e_call_arrow_int_arg.hc` pins the working spellings against the direct index
(0x33334403). The defect is **not** in that case's body, because a case that traps prints nothing
and asserts nothing — it was demonstrated once in a throwaway probe whose whole body was
`return by_index(2)->State;`, which produced **no ORACLE line at all**. So the two forms are not
"one is tidier": one returns `0x33` and the other does not return.

**This is the severity correction.** "Refuses" is a compile error on the offending line. This is a
null load three steps from its cause, inside a function whose own body is right — and **any
accessor that takes a scalar and returns a pointer is in this shape**. `cs_utils.h` alone has
nine of them (`CS_GetEepromResEntry(i)`, `CS_GetAppResEntry(i)`, …), each taking a `uint16` and
returning a typed pointer, and NASA writes that pattern constantly. Found when CS's step-2 exercise
died mid-line after printing `csi_tbl_res eep0=`.

**The workaround is unchanged: assign the call to a local, then dereference the local.**

## 18. There is no `volatile` qualifier, and it does not matter — MEASURED, NOT A LIMIT

**This entry was wrong when first written.** It said the missing `volatile` on
`CFE_ES_Global.SystemState` was an open deviation needing a workaround. It is not, and the
question that corrected it was "isn't all HolyC code volatile?" — which is very nearly the case
and is now a gate.

`CFE_ES_Global.SystemState` is `volatile sig_atomic_t` in cFE. `cfe_es_start.c` writes it as the
core comes up while `CFE_ES_WaitForSystemState` **spins reading it** from another task, so a
compiler that hoisted the load out of that loop would never see the write.

**This compiler does not hoist it.** The loop

```c
I32 SystemState;
while (SystemState != 7) n++;
```

compiles to a back edge targeting the `auipc`/`addi`/`lw` that materialises the global's address
and loads it — so the address is recomputed and the value re-read on **every iteration**:

```
  28: auipc a0,0x0          <- the back edge targets HERE
  2c: addi  a0,a0,1508      # SystemState
  30: lw    a0,0(a0)        <- the load, inside the loop
  ...
  6c: jalr  zero,-64(t0)    # 0x28
```

**Why it is true, from the source rather than from one loop.** `IcOptimize` runs constant
folding, cmp-to-branch, logical-bool elide, const-branch, if/else and call tail merge,
dead-after-jmp, and a frame-access peephole. There is no common-subexpression elimination, no
loop-invariant code motion and no load elimination. Every constant pass tests
`!(ic->ic_flags & ICF_GLBL_ADDR)` and therefore skips globals **by construction**. The register
slot cache (`O1Slot*`) is keyed by **frame offset** — a global does not have one. The local `n`
in the loop above is also re-loaded and re-stored through memory each iteration.

**It is a gate, not a belief**: `tests/scripts/check_global_reload.sh` compiles that probe,
disassembles it, and asserts that the global's load sits at or after the back edge's target. A
control that reads a local copy taken before the loop — exactly the code a hoisting compiler
would emit — was shown to fail it.

So no `volatile` is needed today, and the risk is not in the translation but in the compiler: a
future loop-invariant-motion pass would make the missing qualifier a real defect, and nothing
else in the gate set could see it (`check_padding` compares the field's *width*). That gate is
what turns a silent future regression into a failure.

Two things it does **not** claim. It says nothing about multi-word atomicity — `SystemState` is a
4-byte aligned `I32`, so a RISC-V `lw`/`sw` is atomic and the question does not arise. And it
says nothing about ordering across cores; the port is single-core today, and an SMP `cFE` would
need fences that no C `volatile` provides either.

---

## 19. A char array initialised from a string literal: three of four spellings are wrong — OPEN

`cfe_es_api.c` opens `CFE_ES_RegisterCDS` with two of these:

```c
char AppName[OS_MAX_API_NAME]                      = { "UNKNOWN" };
char CDSName[CFE_MISSION_ES_CDS_MAX_FULL_NAME_LEN] = { "" };
```

Four spellings were measured under QEMU. **Three produce different bytes than C does, with no
diagnostic at all** — the compiler accepts every one of them:

| Spelling | Scope | What lands in the array |
|---|---|---|
| `U8 A[20] = "UNKNOWN";` | local | the seven characters, terminator, tail zeroed — **correct** |
| `U8 A[20] = {"UNKNOWN"};` | local | `0x18`, then zeros |
| `U8 G[20] = "UNKNOWN";` | file | the string literal's **address**, as bytes (`30 02 80 80 …`) |
| `U8 G[20] = {"UNKNOWN"};` | file | all zeros |

The local unbraced form is correct in both respects that matter: the characters are copied, and
the thirteen bytes after the terminator are zero even when the stack underneath was deliberately
dirtied first. That is the form the translation uses, and `tests/exec/cases/
e_char_array_string_init.hc` pins it.

**The file-scope rows are the dangerous ones**, because the natural translation of NASA's
`static const char TAG[] = "<<FRAGMENT>> ";` is a file-scope array, and what it would compare
against NASA's characters is a pointer value or a run of zeros. The workaround is already in use
in `cfe_es_syslog.HC`: declare it as a `U8 *` to the literal instead of an array. The cost is
that `sizeof(TAG) - 1` no longer works, so the length has to be written out as a constant by
hand — which that file does, with the reason stated next to it.

Why this is OPEN rather than a deviation: the local form is enough for every site in the
translation so far, so nothing is blocked, but a compiler that accepts four spellings of one
construct and miscompiles three of them is a defect in the compiler, not a property of the
language.

---

## 20. A constant `A + B` in a call argument is scaled by another argument's pointee size — FIXED

This is limit 17's leak again, one stage further on. There, the arrow in `fn(args)->member`
resolved against the **first argument's** class and the compiler *refused*. Here the first
argument's **pointee size** reaches a constant fold in a later argument, and the compiler
*emits a wrong number*:

```c
U0 Two(U32 *p, U32 v);
...
U32 *r = Table;
Two(r, (0 | ((0x10 + 1) << 16)) + slot);
```

`0x10 + 1` is 17. The emitted instruction is `li a0,20` — that is `16 + 1*4`, and 4 is
`sizeof(U32)`, the pointee size of `r`. Change only `r`'s type and only the constant moves:

| `r`'s type | scale | emitted | correct |
|---|---|---|---|
| `U8 *`  | 1 | 17 | 17 |
| `U16 *` | 2 | 18 | 17 |
| `U32 *` | 4 | 20 | 17 |
| `U64 *` | 8 | 24 | 17 |

The rule is exactly `A + B*sizeof(*r)`, confirmed across five constant pairs: `0x10+1`→20,
`0x20+1`→36, `3+4`→19, `100+7`→128, `1+1`→5.

**The same expression is correct everywhere else**: assigned to a variable, passed to a
function with no pointer argument, or passed as the argument *before* the pointer. It needs a
pointer argument in the same call, and the pointer argument is what supplies the scale.

**It is a family, not a one-off.** The already-recorded `ptr = <const> + off` case scales `off`
by `sizeof(*ptr)` for the same reason, and limit 17 is the type of the first argument leaking
into the parse of what follows it. Three symptoms, one leak.

**How it was found, which is the part worth keeping.** `cfe_es_api.c`'s differential driver
plants ES's app table with `CFE_ES_AppRecordSetUsed(arp, CFE_ES_APPID_BASE + slot)`, and
`CFE_ES_APPID_BASE` expands to
`(CFE_RESOURCEID_MARK | ((OS_OBJECT_TYPE_USER + 1) << CFE_RESOURCEID_SHIFT))`. The
`OS_OBJECT_TYPE_USER + 1` became `OS_OBJECT_TYPE_USER + 4`, so every app id was planted at base
`0xC80000` instead of `0x110000`. `CFE_ES_GetAppID` then returned
`CFE_ES_ERR_RESOURCEID_NOT_VALID` for a record sitting right there, and what the transcript
showed was `CFE_TA_TaskInit: Call to CFE_ES_GetAppID Failed` — two modules away from the
arithmetic, the same distance as the dropped `(cpuaddr)` cast in `cfe_sb_priv.c`.

**The workaround was a local**, the same one limit 17 takes: compute the value into a variable
and pass the variable. `tests/exec/cases/e_call_arg_const_scaled.hc` pinned the broken form and
both correct ones side by side, so the day it was fixed the case would fail and say so. It did,
flipping from `0x141111` to `0x111111` — and that flip was the control for the fix.

### THE CAUSE, FOUND ONLY AFTER THREE OF ITS ARMS HAD BEEN FIXED SEPARATELY

There was never a missing boundary. **An integer literal was the only primary in `ParsePrimary`
that did not clear the pointer-tracking state** — the *string* literal three lines below it
always did, with the comment "a literal is a value: no auto-deref from a stale operand".
`ParseAdd` asks `PtrElemInfo` about its LEFT operand to decide whether an addition is pointer
arithmetic, and a literal left operand answered with whatever pointer happened to be current:
the assignment's target, the subscript's base, or the call's earlier argument.

Three arms were each fixed at their own boundary before anyone looked at the literal:

| arm | boundary that was patched | what it cost |
|---|---|---|
| `ptr = CONST + off` | `ParseAssignment`, after `=` | the HiFive PRCI reporting 52 MHz for all four PLLs; a PLIC cleanup zeroing 0x0C008200 |
| `member_array[CONST - 1]` (limit 23) | the subscript, before the index | a store 117 KB outside a 592 KB global; the ATA identify record read at every other word |
| `fn(ptr, CONST + x)` | **none existed** | every cFS app id planted at base 0xC80000 instead of 0x110000 |

Each patch was correct and none was the cause. Clearing the six fields at the literal closes all
three and needs no boundary at all.

**The lesson is the shape.** When the same arithmetic is wrong in three unrelated *syntactic*
positions, the bug is in something all three share, not in three places. The tell was in the
source the whole time: two adjacent primaries, one clearing the state and one not, and the one
that cleared it explaining why.

---

## 21. A struct copy into an array slot or through a bare pointer copies 8 bytes — OPEN, and SILENT

```c
class Ent { U32 Data; U32 Up; U32 Lo; };   /* 12 bytes */
Ent Slots[4];
Ent Src;
...
Slots[1] = Src;        /* Data and Up arrive. Lo does not. */
```

No diagnostic, no refusal: the bytes past the first eight are left exactly as they were. **It
is the destination form that decides**, and only two of six are broken:

| form | 12-byte class |
|---|---|
| `var = s` | whole |
| `var.member = s` | whole |
| `ptr->member = s` | whole |
| `var = arr[i]` (array on the **source** side) | whole |
| `arr[i] = s` | **first 8 bytes only** |
| `arr[i].member = s` | whole |
| `*ptr = s` | **first 8 bytes only** |
| `ptr->member = *p` (dereference on the **source** side) | whole |
| `arr[i] = *p` | **first 8 bytes only** |
| `arr[i] = arr[j]` | **first 8 bytes only** |

The size does not matter beyond being over eight. A 12-, 16-, 20- and 24-byte class all copy
exactly their first two words — so a six-word struct loses four words, not a tail. A 4- or
8-byte class is correct by accident.

**The destination decides, and nothing about the source changes it.** A dereference or a
subscript on the right is irrelevant: `ptr->member = *p` is whole and `arr[i] = *p` is not,
`var = arr[i]` is whole and `arr[i] = arr[j]` is not. These three were measured because
`tools/cfs/check_struct_copy.py` could not see any of them — its right-hand-side pattern matched
neither a leading `*` nor a subscript, so such a statement was not flagged, not exempted, and
not even counted. `AppRecPtr->StartParams = *Params;` in `cfe_es_apps.c` is the first form on a
344-byte block and `TaskList[NumTasks] = TaskList[0];` in the same file is the third, so both
were about to enter the tree unexamined.

**A class narrower than the store is still correct, and its neighbours are not touched.** This
is the measurement that could have gone the other way: an 8-byte store into one slot of an
array of 2-byte classes would overwrite the three slots after it, which is the recorded
array-deref store bug exactly — and cFE has such an array, `CFE_SBR_MSGMAP`, the message-id to
route hash map, written one slot at a time with NASA's own `CFE_SBR_MSGMAP[hash] = RouteId;`.
It does not happen; the store is at the type's width. Both this and `arr[i].member = s` are in
the case because `tools/cfs/check_struct_copy.py` depends on them: one is why its destination
pattern stops at the subscript, the other is why its one exemption is allowed.

**It is the silent counterpart of the one case the compiler does refuse.** A class *return* by
value over 8 bytes is a diagnostic, pinned by `tests/holyc/refused/struct_return_too_big.hc`,
and the boundary sits at the same 8 bytes for the same reason. A reader who knows that refusal
exists has every reason to assume the assignment is checked too. This is the same family as the
recorded array-deref store bug: a store through a computed address using a fixed 8-byte width
instead of the type's size.

**How it was found, which is the part worth keeping.** `cfe_es_perf.c`'s capture path builds a
performance log entry in a local — a marker word and a 64-bit hardware timestamp, twelve bytes —
and stores it with

```c
Perf->DataBuffer[DataEnd] = EntryData;
```

The marker arrived and **the timestamp never did**, in every entry of every capture. The
translation's transcript read `t0=0 t1=0` where NASA's read `t0=1 t1=2`: a performance log whose
timestamps are all zero, which is the one thing a performance log is for. **Nothing else in the
gate set could see it** — the layout matches, the signatures match, the function is present in
the blob — because the defect is in the store and not in any declaration. Only a differential
comparison of behaviour notices.

`tests/exec/cases/e_struct_copy_into_slot.hc` pins every form side by side, so the day it is
fixed the case fails and says which form changed. **The workaround is `MemCpy`**, and
`tools/cfs/check_struct_copy.py` refuses the bare form across the translated tree.

**And the second live site is the one that showed the gate was blind.** `cfe_es_appctrl.c`
snapshots a departing app's start parameters so they can be re-used to start it again:

```c
*RestartParamPtr = AppRecPtr->StartParams;        /* 344 bytes */
```

Eight bytes of 344 — the file name, the entry symbol, the stack size, the priority and the
exception action are all past them, so a restarting app would have come back with no entry
point and a zero stack. The gate reported `none of them a class copy` with a reassuring count
while that line was present, for three reasons that are one reason:

1. `CFE_ES_AppRecord_t *AppRecPtr;` was **not recognised as a declaration**, because the
   pattern had no room for the `*`. Pointer-to-record is how every function in cFS reaches a
   record, so this was the common case and not an edge one.
2. A base name it could not resolve was skipped **without being counted**. The printed line
   gave a number for one kind of hole and said nothing about this one.
3. Resolution **stopped at the base**: `x->member` was declared an unreadable hole, although
   the member's type is written down in the class declaration the gate had already parsed.

It now parses declarations with pointer depth — locals, parameters, comma-separated declarator
lists and function-pointer declarators — follows member accesses through the class bodies
(including `.HH` headers, where the kernel declares most of its classes), and treats an
unresolved right-hand side as a **failure with the name printed**. 254 assignments across 323
files, every right-hand side resolved, one exemption with its size stated. All four of its
failure modes were driven on purpose: the appctrl copy, the perf copy, a stale exemption, and
an unresolvable name.

A fourth defect in the same file is worth recording separately, because it is the shape the
project keeps finding: the failure path printed `line.strip()`, and `line` did not exist in
that scope. The gate would have raised `NameError` instead of reporting a finding. It had been
driven to failure once, before the matcher moved from lines to statements, and never again.

### REFINEMENT (HK): "8 bytes or less" rescues an array slot and NOT a bare pointer

The table in `tests/exec/cases/e_struct_copy_into_slot.hc` originally had two rows that looked
like they settled the small-class question between them:

```
  arr[i] = s        FIRST 8 BYTES ONLY   (wide class)
  narrow[i] = s     WHOLE, neighbours untouched   (2-byte class)
  *ptr = s          FIRST 8 BYTES ONLY   (wide class)
```

so the rule read as "a class of 8 bytes or less is correct by accident" and
`check_struct_copy.py` exempted small classes on size alone. **The narrow-through-a-bare-pointer
case was never measured**, and it does not follow:

```
  *np = narrow      EIGHT BYTES -- the NEIGHBOUR IS ZEROED
```

Measured by extending that case: slot 6 of a `Narrow[8]` (one `U16` each) takes the value and
slot 7 goes from 12 to **0**. An array-slot destination narrows the store to the type's width; a
bare-pointer destination does not.

**What forced the question** was `hk_utils.c`'s `HK_CheckForMissingData`:

```c
*MissingInputMid = CpyTblEntry->InputMid;     /* CFE_SB_MsgId -- 4 bytes */
```

-- eight bytes written through a caller-supplied pointer to a four-byte object. In HK's own
caller the extra four bytes land on padding after an 8-byte-aligned local, so the clobber is
invisible there, which is precisely why the translation uses `MemCpy` rather than taking the
exemption. `check_struct_copy.py`'s ALLOW preamble and its failure message now say that size is a
reason for `arr[i] =` and never for `*ptr =`.

## 22. A stack array in a huge function makes a file-scope `&function` read as 0 — OPEN, and SILENT

Adding three local arrays — 64 + 64 + 40 = 168 bytes — to a nested block of an already very
large function made a **function address in a file-scope initialiser, read 500 lines earlier in
the same run, come back as 0**. The call through it trapped:

```
TRAP mcause=0x0000000000000001 (insn-fault) mepc=0x0000000000000000 mtval=0x0000000000000000
```

The initialiser is `cfe_es_crc.HC`'s CRC parameter table:

```c
CFE_ES_ComputeCRC_Params_t CFE_ES_ComputeCRC_GetParams_CRC_PARAM_TABLE[CFE_ES_CrcType_MAX] =
    {{0, 0, NULL}, {0, 0, &CFE_ES_ComputeCRC_Algo_16_ARC}};
```

and the probe that reads it is in `tests/exec/cases/cfs_xlat_ccsdspri.hc`, in the same function
the arrays were added to but hundreds of lines before them. Removing the three arrays and
changing nothing else made it correct again. **The arrays are never read before the failing
call, and the failing call is not near them**, so this is a codegen effect, not a wild store
from the arrays themselves.

**What was measured, which matters more than the theory:**

| change | result |
|---|---|
| three arrays, 168 bytes total, in a nested block | `&Algo` reads **0** |
| three **scalar** locals (`I64` × 3) in the same place | correct |
| one array of **8** bytes | correct |
| one array of **64** bytes | correct |
| one array of **128** bytes | **0** |
| a minimal program: a file-scope `&fn` table and a `main` with a 32 KiB local array | correct |

So it is the **total stack arrays**, with a threshold between 64 and 128 bytes *added to this
function*, and it does **not** reproduce at small scale — a 32 KiB frame in a four-function
program is fine. It needs the driver's size: ~9,000 lines in one translation unit and a frame
that is already very large. That is the same precondition as the recorded deep-offset bugs
(limit on a variable-indexed store into a big local array, fixed 2026-09-16), and the symptom —
**a global's address emitted as zero** — is the tell recorded for the `static` local collision
(limit 13's neighbour, fixed 2026-10-01): an address that resolves to 0 means the name lost its
entry, not that the arithmetic was wrong.

**The workaround is to not grow the frame**: move the buffers to file scope.

### IT FIRED AGAIN, AND IT IS NOT ABOUT ARRAYS (2026-10-05)

Adding the `cfe_tbl_dumpctl.c` section to the same driver tripped it with **four scalar locals**
— a pointer, two `U32` and an `I64`, about 32 bytes, declared in a nested block. No array at
all. So the first write-up's "stack arrays" was incidental: what matters is the TOTAL frame of
this one enormous function, and anything that grows it counts.

The symptom was identical and still 775 lines away from the cause: `cp->Algorithm(...)` in the
**crc** section jumped to zero, `TRAP mcause=0x1 (insn-fault) mepc=0x0`, and the transcript
stopped there. The four locals are now file-scope `tdc_*` with a comment at the block saying
why; the C half keeps them in the block, where they belong.

**The diagnosis is cheap once the shape is known**: a translated section you just added, a trap
at `mepc=0` somewhere else entirely, and a function POINTER at the fault site. Hoist the new
locals first and only then look for a real bug — it cost one full run to confirm here, against
a whole afternoon the first time.

```c
U8 es_cdsbuf[64];                              /* was a local */
U8 es_cdsback[64];
U8 es_cdsnm[CFE_MISSION_ES_CDS_MAX_FULL_NAME_LEN];
...
U8 *cdsbuf = es_cdsbuf;                        /* in the block that used them */
```

**Why it is worth a numbered limit rather than a note.** Nothing in the gate set can see it.
The layout gates pass, the signatures pass, the function is in the blob, and the *source* is
correct — the defect is in the address of a symbol, produced at a scale no unit test reaches.
It was found only because the differential transcript stopped 500 lines early, and the thing
that made it diagnosable was `HOLYC_MAP` plus the trap's `mepc=0`: a call to address zero is a
function pointer that was never filled in. If a translated file ever needs a large local buffer
in a driver this size, expect this and move it out.

---

## 23. A class-member array indexed by a CONSTANT EXPRESSION addressed the wrong element — FIXED

`g.inner[8 - 1]` did not mean `g.inner[7]`. It resolved to

```
    &g.inner  +  8*sizeof(element)  -  sizeof(element)*sizeof(element)
```

For `CFE_TBL_Global.Registry[CFE_PLATFORM_TBL_MAX_NUM_TABLES - 1]`, a 424-byte element at
offset 8,184 in a 592,056-byte global, that is **117,320 bytes *before* the object** instead of
62,032 bytes into it. The store went into whichever global happened to precede it.

**Three forms, and only one was wrong**, which is why it survived:

| form | address |
|---|---|
| `g.inner[7]` — a bare literal | correct |
| `g.inner[n]`, `g.inner[n - 1]` — a variable | correct |
| `g.inner[8 - 1]` — a **constant expression** | **wrong** |
| `g.flat[8 - 1]` — one-byte elements | correct (the scale is 1, so `1*1 == 1`) |

**The cause is limit 20's leak, one place further on.** `ParseAdd` asks `PtrElemInfo` about its
left operand to decide whether the addition is pointer arithmetic. An integer literal sets none
of the pointer-tracking state — unlike a *string* literal, whose primary clears it explicitly
with the comment "a literal is a value: no auto-deref from a stale operand" — so `PtrElemInfo`
fell through to `cc->last_member`, which was **still the array being subscripted**. It decided
`8` was a pointer to a 12-byte element, scaled the `1` by 12, and then the subscript scaled the
whole index by 12 again.

**The fix** is to clear the pointer-tracking state at the subscript boundary, before the index
expression is parsed, and restore it after — the same clearing `ParseAdd` already does between
its own two operands, for the same reason. An index is an integer; what the base left behind
must not reach it. `host/parser.c`, in the `'['` case of the postfix loop.

**And then the real cause turned up one layer down.** The integer-literal primary did not clear
that state at all, where the string-literal primary beside it always had. Limit 20 records it,
along with the three boundaries that were each patched before anyone looked at the literal. The
subscript clearing stays — an index genuinely is an integer and saying so at the boundary is
right — but it is no longer what makes this case pass.

**It had a second live instance, in the disk driver.** `DrvSerialNum` and `DrvModelNum` read the
ATA identify-device record with `bd->dev_id_record[10 + i]`, where the member is a `U16 *`. The
constant left operand took the pointee size 2 from the stale member state, so `i` was scaled by
2 and then by 2 again: the loop read words `10, 12, 14, …` instead of `10, 11, 12, …`. Both
functions returned a serial and model string interleaved with the wrong half of the record.
Nothing pinned that output — they are only called from `DrvRep`, a human-readable report — which
is exactly why it went unnoticed.

**Pinned by** `tests/exec/cases/e_arr_index_const_minus.hc`, which measures the bare-literal,
constant-expression and variable forms side by side on both a member array and a pointer
member, so the three cannot drift apart again.

**What found it, which is the part worth keeping.** Not a unit test. The cFS differential
driver prints the offset of every deep member of `CFE_TBL_Global` as a **pointer difference** —
the compiler's own arithmetic — and compares it against the same difference computed by NASA's
C from the same header. `check_padding` had already agreed about all 347 class layouts, which
proves the two sides *describe* the same object; it says nothing about whether the compiler can
*reach* the offsets it agreed on. Those are two different properties and only the second one
was broken.

---

## 24. A function cannot RETURN a function pointer — OPEN, and a parse error

```c
class R { I32 (*Fn)(U8 *); };
I32 (*GetFn(R *r))(U8 *)      /* error: parse error, at 0:1 */
{
    return r->Fn;
}
```

A function pointer is fine as a **class member** (`I32 (*Fn)(U8 *);` parses, and
`tools/cfs/check_fnptr_members.py` compares seventeen of them against NASA's) and fine as a
**parameter**. It is only the RETURN position that the declarator parser cannot read.

**The workaround is to return a plain pointer** and let the caller cast. The pointer VALUE is
identical, which is the part that has to stay true; what is lost is the compiler checking the
call through it.

Hit by `CFE_TBL_RegRecGetValidationFunc`, whose NASA return type is `CFE_TBL_CallbackFuncPtr_t`
= `int32 (*)(void *)` — the accessor for a table's validation callback. Recorded at the site.

**There is no typedef in HolyC**, so the usual C escape — name the function-pointer type and
return the name — is not available either. Note also the error position: `0:1`, not the line of
the declarator. A parse error reported at the top of the file means the declarator parser gave
up before it had a position; do not go looking at line 1.

---

## 25. A `#if` written inside a `//` COMMENT is executed — OPEN, and the error lands in another file

Two innocuous-looking lines of prose in `Kernel/Cfs/CfsStr.HC`:

```c
// duplicate definition, and HolyC has no working `#if` to guard it with (see
// docs/HOLYC_STRUCT_LIMITS.md on `#if` being a no-op). Rename it there, do not guard it.
```

broke the cFS differential driver with **thirty errors, none of them in that file**:

```
Kernel/Cfs/cfe/cfe_es_resource.HC:218:65: error: Undefined variable 'CFE_SBR_RouteId'
Kernel/Cfs/cfe/cfe_sbr_map_hash.HC:44:31:  error: Undefined variable 'CFE_SBR_RouteId'
<macro expansion>:1:34:                    error: Undefined variable 'CFE_PLATFORM_SB_MAX_MSG_IDS'
   ... and twenty-seven more, in four files, none of them CfsStr.HC
```

The minimal reproducer is one line. In `CfsStr.HC`, in the middle of a comment block:

```c
// `#if`
```

**Measured, each one a separate compile of the whole driver:**

| the comment | position | result |
|---|---|---|
| backtick-`#if`-backtick | mid-comment-block | **fails** |
| **bare `#if`, no backticks** | **mid-comment-block** | **fails** |
| backtick-`#if`-backtick | immediately above the definition | passes |
| bare `#if`, mid-sentence | immediately above the definition | passes |
| backtick-`#if`-backtick then backtick-`#endif`-backtick | mid-comment-block | **fails** |
| backtick-`#endif`-backtick alone | mid-comment-block | passes |
| two innocuous comment lines of the same count | mid-comment-block | passes |

**THE FIRST DRAFT OF THIS TABLE WAS CONFOUNDED and said so by accident.** Every mid-block run
used backticks and every bare run was in the passing position, so "position" and "spelling"
were perfectly correlated and the missing cell — bare `#if` mid-block — had never been run.
It was run, and it FAILS. So **position is the variable and the backtick is not**, and the
prohibition below is about `#if` in a comment, not about any quoted form of it.

So: `#if` in a comment is honoured, `#endif` in a comment is not, and whether it fires depends
on **where in the file the comment sits** — a comment attached directly to a definition is
safe, a free-floating one is not.

### WHERE THE CODE IS, which is as far as this got

`host/lexer.c:1661`, in `LexNext`:

```c
// If preprocessor says skip, consume tokens until #else or #endif
if (cc->preprocessor_skip && *lex->ptr != '#') {
    while (*lex->ptr && *lex->ptr != '#') { ... advance ... }   // RAW TEXT
    if (*lex->ptr == '#') { HandlePreprocessor(cc); return LexNext(cc); }
}
```

**The skip loop scans RAW TEXT for the next `#`. It does not skip comments** — the
`SkipComment` call is in the loop above it, which this path has already left. So inside a
region the preprocessor is skipping, a `#` in a `//` comment reaches `HandlePreprocessor` like
any directive.

And `Kernel/Cfs/CfsStr.HC` **is** such a region: it is included by 21 files behind
`#ifndef CFS_STR_HC`, so from the second include onward its whole body is skipped. A commented
`#if` there opens a nested conditional while skipping, the file's real `#endif` closes THAT
instead of the guard, and the skip state leaks past EOF into the including file — which is
exactly the shape of the symptom, undefined names in files further down the include tree.

**That is a located mechanism, not a proven one.** A two-file minimal case — an include guard
re-entered with a commented `#if` in its body — does NOT reproduce, so something about scale
or about `HandlePreprocessor`'s depth bookkeeping is still missing, and the position dependence
is unexplained by this alone. The honest state: the trigger is pinned, the prohibition is
correct, the exact bookkeeping is not. Making the skip loop skip comments is the obvious fix
and is a lexer change, so it needs the byte-diff gate rather than a quick edit.

**This is not the same bug as #19, but it is the same code.** There, `#if <expr>` is a no-op
because only a literal `0` is false, so a guard never excludes anything. Here the directive is
being seen at all, from inside a comment, where it should be invisible. Both live in the
preprocessor path that `host/lexer.c` reaches from `LexNext`.

**How to apply:** never write `#if`, and by assumption no other `#`-directive, inside a HolyC
comment — spell it "the conditional-compilation directive" or "hash-if". And when a build
reports undefined names in files you did not touch, the include tree has been cut somewhere
upstream: check what you last edited for a `#` in prose before reading any of the errors. The
prose in this very document is why the sentence in `CfsStr.HC` now says
"conditional-compilation directive".

**Not pinned by a test yet** and it does not reproduce in a four-line program — the same
"needs a real translation unit" property as #22. Worth a dedicated look at the lexer's comment
path, because a comment that can silently cut an include tree is a trap no gate here can see.

## 26. A class PARAMETER passed by value carries only its first 8 bytes — OPEN, and SILENT

Limit 21's sibling, in the other syntactic position. A class passed by value as a function
parameter arrives truncated to one register, and the bytes past the first eight are **whatever
the next argument is**.

```c
class Big { U64 Offset; U8 Name[64]; };   /* 72 bytes */

I64 TakeByValue(Big b, I64 tag)
{
  /* b.Offset is the caller's value. b.Name[0] is TAG. */
}

Big g;
g.Offset = 4242;
g.Name[0] = 7;
TakeByValue(g, 55);
```

Measured, on the harness:

```
sizeof(Big)=72
  inside: Offset=4242 Name0=55 tag=55
  returned=999  caller Offset still=4242
```

`b.Offset` is right. `b.Name[0]` reads **55**, which is `tag` — the second argument register read
as if it were the ninth byte of the struct. And the by-value *semantics* are otherwise correct:
writing `b.Offset` inside does not reach the caller, so the first eight bytes really are a copy.

**Why this is the dangerous shape.** It compiles clean, and the FIRST FIELD IS ALWAYS RIGHT. A
one-field check passes. A class whose interesting member happens to be first passes. The failure
only appears when something past offset 8 is read, and then it reads as another argument's value
rather than as zero or garbage — a plausible number.

**The threshold is exactly 8, and that was worth measuring rather than assuming.** The RISC-V
LP64D ABI passes a 16-byte struct in a *register pair*, so a 16-byte class is the case where a
reader would expect it to work — and where a gate set at 8 would be rejecting correct code,
which is the one failure this project treats as unacceptable. Measured with two classes in one
probe:

```
want Two: A=111 B=222 tag=77
  Two(16): A=111 B=77 tag=77      <-- 16 bytes: B reads the TAG. No register pair.
want Half: A=333 B=444 tag=88
  Half(8): A=333 B=444 tag=88     <-- 8 bytes: whole, and the tag is intact
```

So one register, never two, and 8 bytes is genuinely safe. `CFE_TIME_SysTime_t` and `OS_time_t`
are both exactly 8 and both work.

Pinned by `tests/exec/cases/e_class_byval_param.hc`, which packs ten observations into one
`I64` — `0x1552554654` — each nibble commented "N today, M when fixed". Three are the ones to
check: the 72-byte class's ninth byte reads `5` (the tag) where `7` was written; the 16-byte
class's second word does the same; the 8-byte class reads `6`, whole. The last nibble is a
`Clobber` call whose write to the parameter does **not** reach the caller, which rules out "it
is silently passed by reference" — the first eight bytes really are a copy.

**Nothing in the port was broken by it, and that is luck, not design.** Eighty-six translated
functions take a class by value, and every one of the six types involved fits in a register:

| type | bytes |
|---|---|
| `CFE_SB_MsgId_t` | 4 |
| `CFE_SBR_RouteId_t` | 2 |
| `CFE_SB_Qos_t` | 2 |
| `CFE_TIME_SysTime_t` | 8 |
| `OS_time_t` | 8 |
| `OS_cpuset_t` | 1 |

cFS passes small opaque wrappers by value constantly and large structures by pointer, which is
why the cliff was never reached. The first thing to walk off it is MD's
`MD_UpdateTableDwellEntry(..., MD_SymAddr_t NewDwellAddress)` — 72 bytes, and NASA passes it by
value. The translation takes a pointer there, with the deviation recorded.

**So it is gated** rather than left to the next reader: `tools/cfs/check_struct_copy.py` already
refuses limit 21's assignment form, and it now also refuses a class-by-value parameter whose
MEASURED size exceeds 8 bytes. Measured, not listed — the size comes from the same layout model
`check_padding.py` compares against NASA, so a class that grows past the limit fails the gate
without anyone remembering to look.

## 27. A class DECLARATION INITIALISER carries only its first 8 bytes — OPEN, and SILENT

The third member of limit 21's family, and the one that makes the set genuinely surprising: the
**same copy** is whole as a statement and truncated as an initialiser. One extra line of source
changes the semantics.

| form | result |
|---|---|
| `S d; d = src;` | **whole** |
| `S d; d = p->m;` | **whole** |
| `S d; d = v.m;` | **whole** |
| `s.member = src;` | **whole** |
| `arr[i] = src;` | first 8 bytes, silently (#21) |
| `*ptr = src;` | first 8 bytes, silently (#21) |
| `f(src)` | first 8 bytes, silently (#26) |
| **`S d = src;`** | **first 8 bytes, silently (this one)** |
| **`S d = p->m;`** | **first 8 bytes, silently (this one)** |

Measured on the harness with a 72-byte class, `a` at offset 0 and `n[64]` after it:

```
assign_from_ptr  -> 7   a=5  n[0]=88  n[63]=77     all three, WHOLE
decl_from_ptr    -> 4   a=5  n[0]=0   n[63]=0      only `a`
decl_from_var    -> 2   a=5  n[0]=0                only `a`
sizeof(S) == 72  -> 9                              the compiler KNOWS the size it did not copy
```

**Found by a transcript divergence, not by reading, and the chase is the lesson.** NASA's
`MM_FillMemCmd` writes

```c
MM_SymAddr_t DestSymAddress = Msg->Payload.DestSymAddress;
```

where the other four handlers in `mm_cmds.c` declare and then assign — so **one of five broke**.
`MM_SymAddr_t`'s first eight bytes are its `Offset`, so the offset survived and the 64-byte
`SymName` did not. `MM_ResolveSymAddr` then saw a non-empty name in uninitialised stack, took the
symbol-lookup branch instead of the offset branch, and the fill went to `md_sym_addr + Offset`.
The command was built correctly and the address was wrong; the driver's own probe printed
`sz=288 n0=0 off=1048640 mt=3 nb=16`, which is to say *the setup is right*, three times before
the copy came under suspicion.

Two wrong guesses on the way, both cheap to rule out and worth recording because they are the
obvious ones: that `sizeof` of a **union variable** was short (it is — it returns the first
member's size — but the driver uses `sizeof(TypeName)`, which is correct), and that a plain class
assignment from a pointed-at member was truncated (it is not).

Pinned by `tests/exec/cases/e_class_decl_init.hc` → `0x7429`. It calls a `warm()` function first
to leave `0xAA` in the frame these probes reuse, because a declaration has no chance to be zeroed
and a run where the uncopied bytes happened to be zero would look like a successful copy of a
zero field.

**Refused by a gate, not remembered.** `tools/cfs/check_struct_copy.py` now flags any class-typed
local declared with a non-literal initialiser, and **exempts by SIZE rather than by site**: eight
bytes or less is copied whole, so the cFE scalar wrappers (`CFE_SB_MsgId`, `CFE_SBR_RouteId`,
`OS_time_t`, `CFE_TIME_SysTime`) are fine — seventeen existing sites, all of them 4 or 8 bytes. A
type the gate cannot measure is a **failure**, not a pass.

## 28. A WIDENING cast of a narrow LVALUE widens the LOAD — OPEN, and SILENT

```
class R { U16 a; U16 b; };
R r;  r.a = 0xFFFF;  r.b = 0xFFFF;

(r.a)(U32)      ==>  4294967295       // FOUR bytes: r.a and r.b together
r.a             ==>  65535            // the plain load is right
r.a & 0xFFFF    ==>  65535            // and so is the mask
```

HolyC's cast is a postfix **relabel**, not a conversion — which `docs/` has recorded since the
first week. What had not been written down is what a relabel does to an **lvalue**: it changes how
many bytes the compiler reads from that address. So a `(U32)` on a `U16` object reads the object
*and whatever follows it*.

It is silent whenever the following bytes are zero, which is most of the time.

### THE THREE FORMS, AND A LOCAL IS THE WORST

| form | measured | C |
|---|---|---|
| `(r.a)(U32)`, member, neighbour 0xFFFF | 4294967295 | 65535 |
| `(r.c)(U32)`, member, neighbour 0 | 4660 — **correct** | 4660 |
| `(arr[0])(U32)`, element, neighbour 0xFFFF | 4294967295 | 65535 |
| `(loc)(U32)`, a U16 **local** | **2155937791** | 65535 |
| `(r.e)(U32)`, a U8 member, three neighbours 0xFF | 4294967295 | 255 |

A local's neighbour is whatever the frame put there, so the value is not merely wrong but
**unpredictable from the source** — it moves when the frame layout moves.

### HOW IT BIT

`Kernel/Cfs/sc/sc_tbl.HC` translated NASA's

```c
#define SC_IDX_AS_UINT(arg)   ((unsigned int)(arg))
#define SC_IDNUM_AS_UINT(arg) ((unsigned int)(arg))
```

as `((arg)(U32))`, which is the obvious reading and is what a postfix-cast language wants you to
write. **83 uses between the two**, across five gated SC sources, with every static gate green —
`check_coverage`, `check_signatures`, `check_members`, `check_strings`, `check_structs`,
`check_padding` and `cfs-inblob` all pass, because the translation's TEXT is faithful and the
defect is in what the compiler does with it.

The first symptom appeared the first time SC ran: `SC_InitAtsTables` fills every entry-offset
record with `SC_ENTRY_OFFSET_INVALID` = `(uint16)(-1)`, and the exercise printed four consecutive
records as **4294967295** where the C half printed 65535 — two adjacent 0xFFFF halfwords read as
one word.

### THE WORKAROUND

`& 0xFFFF` (or `& 0xFF`), which forces a load of the declared width and is exactly value-equivalent
for an unsigned source. For a SIGNED narrow source a mask is not equivalent and the value must go
through a variable of the wider type first.

Pointer casts are unaffected and remain the port's normal idiom: `TableData(U32 *)` relabels a
pointer, which has one width.

### GATED

`tools/cfs/check_narrow_cast.py` refuses a widening cast whose operand resolves to a narrow
declaration, and `tests/exec/cases/e_widening_cast_lvalue.hc` pins all five forms above plus the
three safe spellings.

**THAT EXEC CASE PINS THE DEFECT, NOT CORRECTNESS.** Its expected values are this compiler's
mistake — 4294967295 where C gives 65535 — so **whoever fixes the relabel semantics must rewrite
it the same day**, and the gate's prohibition must be removed with it. #29 below is the worked
example of that transition: it was pinned the same way for one commit, then fixed at the root, and
its case now pins the CORRECT values from a C twin. Pinning a defect is the right thing to do
while it is open and a liability the moment it is not. Both halves of the gate were poisoned to prove they fire — and the first
version of the gate **passed its own poison**, because the test that skips arithmetic expressions
matched the minus sign in `->`.

## 29. `ptrarray[i][j]` scaled the inner subscript by the OUTER element's size — FIXED

```
U32 store[16];  store[k] = 1000 + k;
U32 *p32[2];    p32[0] = store;

p32[0][0]            ==>  4299262264296   // 0x000003E9_000003E8 -- store[0] AND store[1]
p32[0][1]            ==>  4307852198890   // store[2] and store[3] -- so the stride is 8
q = p32[0];  q[0]    ==>  1000            // correct
```

An element of `p32` is a pointer, eight bytes, and the inner subscript is scaled by that instead
of by `sizeof(U32)`. The read is also eight bytes wide, so the element is wrong **and** the width
is wrong, and the two compound. The pointee's size does not enter into it: a `U8 *` row behaves
the same.

### A TRUE TWO-DIMENSIONAL ARRAY IS FINE

```
U32 flat[2][8];     flat[1][i]      ==>  correct
class H { Rec Grid[2][4]; };  h.Grid[1][i].b  ==>  correct
```

**The two shapes are spelled identically.** `SC_OperData.AtsTblAddr[i][j]` is broken and
`SC_AppData.AtsCmdIndexBuffer[i][j]` is correct, and the only way to tell them apart is to read
the declaration — which is why the gate resolves it rather than matching the text. The port has
35 double-subscript sites; three were arrays of pointers.

### HOW IT BIT

`Kernel/Cfs/sc/sc_global.HC`'s three buffer accessors translated NASA's one-expression bodies
literally:

```c
return (SC_AtsEntry_t *)&SC_OperData.AtsTblAddr[AtsIndex][EntryOffset];
```

`SC_LoadAts` then walked the ATS at eight bytes per word instead of four and reported **2**
commands where the C half reported 4 — it read every other entry. A wrong stride inside a
one-line accessor presents as a wrong COUNT three functions away, which is the distance that makes
this class expensive.

### THE WORKAROUND

Hoist the row into a local:

```
SC_AtsEntry_t *SC_GetAtsEntryAtOffset(U16 AtsIndex, U16 EntryOffset)
{
  U32 *Row = SC_OperData.AtsTblAddr[SC_IDX_AS_UINT(AtsIndex)];

  return &Row[SC_IDX_AS_UINT(EntryOffset)](SC_AtsEntry_t *);
}
```

### THE FIX, IN TWO PARTS, AND THE SECOND IS WHY A SINGLE PROBE WAS NOT ENOUGH

**Part one, `host/parser.c`'s postfix loop.** The block that decides what a subscript leaves
behind had three clauses, for a symbol, a global and a member, and **every one of them required
`!is_array`** — so an array whose ELEMENTS are pointers matched none of them, `sdepth` stayed 0,
and the following subscript had no pointee to scale by. An array of pointers subscripted once
yields a pointer of its declared depth, exactly as `U8 **argv` does, so `sdepth` is
`ptr_depth + 1` and the existing `sdepth > 1` path does the rest. A class pointee's SIZE has to
come along too, since `PrimitiveTypeSize` cannot give it.

That fixed five of the eight forms. It did not fix a **member** array of primitive pointers —
which is exactly `SC_OperData.AtsTblAddr[i][j]`, the shape that started this.

**Part two, two new fields on `CMemberLst`.** The class-member declaration code has this, on
purpose:

```c
// `T *arr[N]` member: the ELEMENTS are pointers (8 bytes), not T.
if (ptr && is_array) { m->elem_size = 8; m->pointed_to_type = RT_I64; }
```

It is right — the FIRST subscript must stride one pointer — and it destroys the only record of
what the pointers point at. `arr_ptr_pointee` and `arr_ptr_elem_size` now keep it.

**AND THE FIRST ATTEMPT LOOKED COMPLETE.** A member array of CLASS pointers appeared to work
while the primitive case did not, because the probe's class happened to be `sizeof` 8 — so the old
broken stride and the right stride were the same number. The class in the exec case is now
deliberately 12 bytes.

### PINNED

`tests/exec/cases/e_ptrarray_chained_subscript.hc` — ten forms, every expected value from a C
twin: arrays of `U32 *`, `U8 *` and a 12-byte class pointer as a global, as a class member and as
a local; the hoisted-row spelling asserted EQUAL to the chained one; and a file-scope and a
member two-dimensional array as controls, since both were always correct and are spelled
identically to the form that was not.

`tools/cfs/check_narrow_cast.py` no longer refuses the shape — **a prohibition kept after its
defect is fixed is a false claim** — but it still COUNTS the sites, so the summary says how many
depend on this fix (three today, all in `Kernel/Cfs/sc/sc_global.HC`, where NASA's
one-expression bodies are restored).

## 30. A macro PARAMETER used as an ARRAY BASE inside an `if` does not parse — OPEN, and a parse error

**THIS ENTRY SAID SOMETHING BROADER AND WRONG UNTIL 2026-10-29.** It claimed "a macro body must be
an **expression**" and "there is no `do { ... } while (0)` either — the same parse error, from the
`do`". Both halves are false, and believing them makes a translator avoid three shapes that work.
What follows was measured one spelling at a time with the standalone compiler.

### WHAT A MACRO BODY REALLY ACCEPTS

```
#define M(f,s,v) f[s] = v;                            compiles          a parameter subscript, no `if`
#define M(x)     if (x) { g = 7; }                    compiles          an `if` over a scalar parameter
#define M(x)     if (x) g = 1;                        compiles          unbraced, same
#define M(s,v)   if (v) arr[s] = 1;                   compiles          GLOBAL array, parameter INDEX
#define M(x)     if (x) *pp = 3;                      compiles          an `if` writing through a pointer
#define M(x)     if (x) g = arr[1];                   compiles          an `if` READING a global subscript
#define M(f,s,v) while (v) { f[s] = 9; v = 0; }       compiles          a `while`, parameter subscript
#define M(f,s,v) do { f[s] = v; } while (0)           compiles          do/while(0), parameter subscript
#define M(x)     { g = x; }                           compiles          a bare block
#define M(f,s,v) f[s] = (v) ? 5 : 0                   compiles          the workaround's own shape
```

So statements are fine: `if`, `while`, `do`/`while(0)` and a bare block all compile AND run.
`tests/exec/cases/e_macro_body_statements.hc` pins every one of those ten shapes.

### AND WHAT DOES NOT

```
#define M(f,s,v) if (v) f[s] = 1;                     error: Expected ';' or ','
#define M(f,s,v) if (v) { f[s] = 1; }                 error
#define M(f,s,v) if (v) (f)[s] = 1;                   error      parenthesising does not help
#define M(f,s,v) if (v) { ; f[s] = 1; }               error      nor does a leading `;`
#define M(f,s,v) if (v) g = 1; else f[s] = 1;         error      the `else` arm too
#define M(f,s,v) if (1) f[1] = 1;                     error      a LITERAL index still fails
#define M(f,s,v) if (v) { g = f[s]; }                 error      even READING through the parameter
#define M(f,s,v) do { if (v) f[s] = 1; } while (0)    error      the `if` triggers it inside a `do`
```

**The trigger is a MACRO PARAMETER followed by `[` inside an `if`.** Not statements, not `do`, not
the subscript on its own — `f[s] = v;` compiles as a whole body and `arr[s]` compiles inside an
`if`. It is the combination, and the `if` is what carries it: replacing the `if` with a `while` or
a `do` makes the identical body parse.

This one is loud, which puts it in a different class from #26 through #29: the compiler refuses the
file rather than miscompiling it. It is recorded because the *workaround* is a judgement call and
because C code reaches for exactly this shape.

### WHY C CODE KEEPS HITTING IT

`do { ... } while (0)` is the standard way to make a multi-statement macro behave as one statement,
so `if (x) MACRO(a,b,c); else ...` binds the way it reads. cFS uses it: `SC_SET_HKTLM_RTS_MASK` in
`sc_cmds.h` is a `do`/`while` around an `if`/`else` that sets or clears one bit of a telemetry
mask.

### THE WORKAROUND, AND HOW TO CHECK IT

**Still the right workaround, and the narrowed defect is why.** NASA's `SC_SET_HKTLM_RTS_MASK` has
exactly the failing shape — a parameter subscripted inside an `if` — so wrapping it in
`do { ... } while (0)`, which does now compile, would not help: the `if` inside it is the trigger.
Re-express the body as a single assignment. For a set/clear pair:

```
// NASA:  do { if (v) f[w] |= bit; else f[w] &= ~bit; } while (0)
#define SC_SET_HKTLM_RTS_MASK(f, s, v)                                                            \
  f[s / SC_BITS_PER_HKTLM_WORD] = (f[s / SC_BITS_PER_HKTLM_WORD] &                                \
                                   ~(1 << (s % SC_BITS_PER_HKTLM_WORD))) |                        \
                                  ((v) ? (1 << (s % SC_BITS_PER_HKTLM_WORD)) : 0)
```

**CHECK IT AGAINST A C TWIN OF NASA'S OWN MACRO, NOT AGAINST YOUR READING OF IT.** Two values over
a pre-set word are enough: alternating bits into `0xFFFF` gives `mask=65530`, then setting all of
them gives `allset=65535`, and both halves print the same pair. That check found nothing wrong, and
it is the only reason the claim is worth making.

Three details the rewrite must keep:

- **the shift parentheses**, which are redundant in C and load-bearing here: `<<` is the TIGHTEST
  binary operator in HolyC (`host/parser.c:2729`, after TempleOS's `Compiler/CInit.HC`) and looser
  than `%` in C, so `1 << s % 4` means `(1 << s) % 4` here and `1 << (s % 4)` there.
  `tools/cfs/check_shift_parens.py` refuses the unparenthesised form, and that gate's own header is
  where the inversion is written up — **it has no number in this file at all.** An earlier draft of
  this entry cited it as "limit #15", which is a live section and is `#if <expr>` being
  unconditionally true: a wrong pointer that resolves is worse than one that dangles, because
  nothing looks broken when you follow it;
- **parentheses round the value argument**, because call sites pass an expression
  (`RtsInfoPtr->RtsStatus == SC_Status_EXECUTING`);
- and nothing else: the arithmetic is NASA's if/else for every `v`.

### A CONSEQUENCE THAT GOES THE RIGHT WAY

The forced form is **better behaved than the one it replaced**. A single expression is safe as the
unbraced body of another `if`; the bare `if`/`else` that a `do`/`while`-less translation would have
produced is not. So the limitation removed the hazard that NASA's wrapper exists to prevent,
rather than introducing it.

### NOT GATED, AND IT DOES NOT NEED TO BE

A violation does not compile, so the smoke is the gate. What a gate could not have told you is
which rewrite is correct, and that is what the C twin is for.

## 31. An indirect call through an ARRAY SUBSCRIPT does not parse — OPEN, and a parse error

```
I32 (*M[2])(U8 *);        // declaring the array is FINE, global or local
M[0] = &FA;

r = M[0](NULL);           // error: Expected ';' or ','
f = M[0];  r = f(NULL);   // OK
```

A call cannot be applied directly to an array subscript of function pointers. Copying the element
to a plain local first works. Measured at both global and local scope.

### WHAT STILL WORKS, BECAUSE THE SURROUNDING CLAIMS WERE WRONG

| form | result |
|---|---|
| `I32 (*M[2])(U8 *);` declared, global **or** local | parses |
| `M[0](NULL)` | **parse error** |
| `f = M[0]; f(NULL)` | OK |
| `w.fn(NULL)`, `p->fn(NULL)` | OK |
| `h[0].fn(NULL)` — subscript, then member, then call | OK |

So only the one form fails. A function-pointer MEMBER can be called in place through either `.`
or `->`, and even through a subscript of a wrapper-class array.

### IT WAS FOUND BY TWO PLACES IN THE TREE CONTRADICTING EACH OTHER

`Kernel/Cfs/osal/osapi_common.HC` asserted that `I32 (*h[4])(...)` "does not parse at any scope"
and that `sp->fn(...)` is a parse error, and justified a one-member wrapper-class array on that
basis. `Kernel/Cfs/cs/cs_init.HC:105` meanwhile declares `I32 (*TABLE_CALLBACK_MAP[...])(U8 *)`
as a local and has been gated and exercised for several commits. **Both notes could not be
right.** Bisecting eight forms showed the OSAL note wrong on both counts and produced the table
above; the note is corrected in place and says that its wrapper class is now history rather than
necessity.

The general lesson is the one this file keeps relearning: **a workaround kept past its defect
becomes a false claim about the language**, and the way it surfaces is two parts of the tree
disagreeing. #29 is the same story with the opposite ending — a prohibition removed the day its
defect was fixed.

### WHERE IT BITES NEXT

`sc_app.c`'s `SC_RegisterLoadableTables` has
`CFE_TBL_CallbackFuncPtr_t TblValidationFuncPtr[2] = {SC_ValidateRts, SC_ValidateAts}` and only
ever PASSES the elements to `CFE_TBL_Register`, never calls them — a subscript read with no
following `(`, which parses. The limit only reaches code that calls through the subscript.


## 32. The SECOND declarator in a multi-declarator POINTER statement is typed `I64*` — OPEN, and SILENT

> **NARROWED 2026-11-13: this is a FILE-SCOPE defect. A local is not affected, in any form.**
> Every instance below is a global, and the heading's wording ("a multi-declarator POINTER
> statement") claims more than was ever measured. Measured in one compile, so the arms cannot
> be blamed on different builds (`tests/scratch/decl_probes/x_comma_nodeclinit.hc` → `0xFFF`):
>
> | form | scope | second declarator |
> |---|---|---|
> | `U8 *h, *a, *b;` (no initialiser) | local | **correct** |
> | `U8 *ia = buf, *ib = buf;` | local | **correct** |
> | `U8 *amp_a = &buf[0], *amp_b = &buf[0];` — the exact initialiser expression this section measures | local | **correct** |
> | `U8 *gfirst = NULL, *gsecond = NULL;` — this section's construct | **file scope** | **`I64*`, as below** |
>
> The last row is the control: without it, "locals are clean" would be a statement about the
> probe rather than the compiler. It fires, so the probe can see the defect where it lives.
>
> **Why it was re-measured:** `bootstrap/seed/str.hc` writes `U8 *h, *a, *b;` inside every
> matcher, and those bodies are the source the X2a assembly conversions are taken from
> (`docs/MULTIARCH.md` §3aq). "Can these be copied as they stand" has a different answer from
> "is #32 open", and only the first one mattered. See [[holyc-limit-loudness-rots]]: a limit's
> *how it fails* goes stale faster than its *that it fails*.


```
U8 *a = &buf[0], *b = &buf[0];     // one statement, two declarators
```

`a` is a `U8*`. **`b` comes out an `I64*`** — it carries a pointee size of 8 *and* an 8-byte
load. Measured on a 64-byte buffer filled `0..63`, with both pointers set to `&buf[0]`:

| expression | expected | got |
|---|---|---|
| `solo[1]` (own statement) | 1 | 1 |
| `a[1]` (first declarator) | 1 | 1 |
| **`b[1]`** (second declarator) | 1 | **`0x0F0E0D0C0B0A0908`** |
| `*(a + 1)` | 1 | 1 |
| **`*(b + 1)`** | 1 | **`0x0F0E0D0C0B0A0908`** |

That value is bytes 8 through 15 read as one little-endian `I64`, which is the whole diagnosis:
stride 8, width 8.

Pointer subtraction shows it too, and **only when the bad operand is on the left**, because
subtraction scales by the left operand's pointee:

| expression | expected | got |
|---|---|---|
| `a - solo` | -8192 | -8192 |
| `solo - a` | 8192 | 8192 |
| `solo - b` | 4096 | 4096 |
| **`b - solo`** | -4096 | **-512** |
| **`b - a`** | 4096 | **512** |

### How it was found, and why nothing caught it sooner

An OSAL heap report said **7 MiB free out of a 64 MiB arena**. Both halves of that looked
plausible, which is the problem: a figure 8× too small is not obviously wrong, and an 8-byte
read of a byte array returns a number rather than faulting. The arena is
`Kernel/KBootRV.HC:149`:

```
U8 *heap_next = 0x82000400, *heap_end = 0x86000000;
```

`heap_end` is the second declarator, so `heap_end - heap_next` scaled by 8. With both operands
cast to `I64` the same function reports **63 MiB**, which is what `0x86000000 - 0x82000400` is.

### Where it bites in this tree

Three multi-declarator pointer statements exist, and on inspection **all three are latent**:

| site | second (and later) declarators | why it is harmless today |
|---|---|---|
| `Kernel/KGlbls.HC:11` | `CTask *sys_task_being_scrn_updated` | only ever COMPARED — `KTask.HC:461` does `task == sys_task_being_scrn_updated`; never indexed or dereferenced |
| `Kernel/RVDbgView.HC:23` | `CDoc *dbgv_dis, *dbgv_mem` | only ASSIGNED and PASSED BY VALUE to `DocNew`/`DocClear`/`DocPutS`; passing a pointer does not use its pointee size |
| `Kernel/KBootRV.HC:149` | `U8 *heap_end` | the one live case, and the subtraction is now cast |

`Kernel/KernelC.HH:723` repeats the KGlbls declaration as an `extern`, with the same shape.

### Workaround

**One declarator per statement**, or cast to `I64` before arithmetic. The cast is the better
fix where the value is a byte count anyway, since it says so.

### Gate

`tests/exec/cases/e_comma_declarator_ptr.hc` pins the behaviour, oracle `0x7`. It asserts the
bug is PRESENT, so **it will start failing the day the compiler is fixed** — which is the
signal to remove the casts added around it, and the pattern #29 established.

## 33. A COMPOUND assignment as the whole right-hand side of an assignment SWAPS the two lvalues — OPEN, and SILENT

```
I64 c = 20, d = 99;
d = (c += 5);        // intent: c becomes 25, d becomes 25
```

Measured: **`c` is 104 and `d` is 104.** The operation is applied to the OUTER destination
(`d`, which held 99, giving 104) and the result is then assigned to the INNER one (`c`). The
two lvalues trade places. Parentheses make no difference — `d = c += 5;` behaves the same —
and there is no diagnostic.

The IC stream says it outright (`HOLYC_IC_TRACE=1`, `d` at `FP-8`, `c` at `FP-16`):

```
IC_LEA      data=-8          <- the address pushed is d's, the OUTER destination
IC_PUSH_ARG
IC_IMM_I64  data=5
IC_ADD_EQU                   <- so this reads, adds to and writes back *d*
IC_ASSIGN   data=-16 flags=0x2  <- and the result lands in c
```

`IC_ADD_EQU` consumes "the lvalue address on the eval stack" (`EnsureLvalueAddressPushed`),
and for this shape the address sitting there is the enclosing assignment's, not its own.

### What still works — the defect is narrower than "nested assignment"

| shape | result |
|---|---|
| `b = (a = 7);` plain nested assignment | **works** — `a` and `b` both 7 |
| `d = c++;` increment as the whole RHS | **works** — `c` 21, `d` 20 |
| `if ((a += 5) == 25)` compound inside a condition | **works** |
| `r = r + ((b += 5) == 25) * 4;` compound nested in a larger expression | **works** |
| `d = (c += 5);` compound as the WHOLE right-hand side | **broken** |
| `d = c += 5;` the same without parentheses | **broken** |

So it is specifically a compound assignment that is the entire RHS of an assignment. Anything
that puts another operator between the two is fine, because then the compound assignment is
not the thing whose value the outer assignment consumes.

### How it was found

By an x86 backend case asserting the wrong thing. `tests/x86/exec/x_compound.hc` checked that
`got = (a += 5)` yields 25, and the cross-ISA oracle reported rv64 and x86-64 **agreeing** on
a value with that bit clear. Agreement is the oracle's pass condition, so the gate was green
on the backend and the failure was in the case's own expectation — which is exactly the class
of defect a cross-ISA differential is blind to: the defect is in `host/parser.c`, shared by
both targets, so both produce the same wrong answer. It took reading the IC trace to see that
the two lvalues had swapped rather than one of them being wrong.

### Where it bites in this tree

Two instances, both pre-existing:

| site | code | consequence |
|---|---|---|
| `Kernel/Mem/MemPhysical.HC:115` | `a=dev.mem64_ptr-=1<<30;` | in `Mem64DevAlloc`: `a` is **uninitialised** on the first iteration (`U8 *a;` at :110) and a stale pointer on later ones, so `a - 1GiB` is computed from that and stored into `dev.mem64_ptr` — the device-memory window walks from a junk address. Unreached today: the body is x86 page-table code (`MemPageTable`, `InvlPg`) |
| `Demo/WebLogDemo/WebLogRep.HC:92` | `src2=src+=4;` | `src2` holds a **stale pointer** from the date parse above (`:64` assigns it, `:67` walks it), so `src` is set to that old position + 4 and the GET-path parse continues from the wrong place. `src2`'s own value is then overwritten at `:93` before being read, so the damage is all on `src` |

Both are stock TempleOS spellings, which is why they are here: the shape is idiomatic in
Terry's code and the port inherited it.

`WebLogRep.HC:41` is **also** `U8 *src,*src2,*mon_lst=…` — a multi-declarator pointer
statement, i.e. #32 on the same variable. Two independent latent defects on one line of stock
code; #32's effect there is not re-measured here.

### Workaround

Split the statement:

```
c += 5;
d = c;
```

### Not fixed here

The lowering is in `host/parser.c`, which another session holds with uncommitted work, so
this entry records the defect and its two call sites rather than changing it. No gate pins it
yet; pinning it would follow #29/#32's pattern — a case that asserts the BUG and starts
failing the day it is fixed.

## 34. A decimal literal whose digits exceed `I64` range WRAPS — OPEN, and SILENT

```
F64 v = 9223372036854775808.0;   // intent: 2^63
```

Measured: **`v` is −2^63.** There is no diagnostic, and every arm agrees on it.

The lexer accumulates decimal digits into one signed `I64` and only then decides what kind of
token it has (`host/lexer.c:1234`, `:1288`, `:1300`):

```c
  I64 value = 0;
  ...
    while (*lex->ptr >= '0' && *lex->ptr <= '9') {
      value = value * 10 + (*lex->ptr - '0');     // <- wraps; no range check
  ...
    F64 f = (F64)value, scale = 0.1;              // <- the float path starts from the wrapped I64
```

so the integer part is reduced mod 2^64 before it ever becomes a float. Three measurements pin
that mechanism rather than merely the one wrong answer:

| literal | measured | why |
|---|---|---|
| `18446744073709551616.0` (2^64) | `0.0` | wraps to exactly 0 |
| `9223372036854775809.0` (2^63+1) | `0xC3E0000000000000` = −2^63 | wraps to −2^63+1, which rounds to −2^63 |
| `18446744073709551616.5` | `0.5` | the FRACTION is added to the already-wrapped value |
| `9223372036854775807.0` (`I64` max) | `0x43E0000000000000` = 2^63 | in range: correct, the conversion rounds up |
| `18446744073709551617` (no `.0`) | `1` | an INTEGER literal wraps identically — this is not an F64 defect |

`value` is signed, so the wrap is signed overflow in `host/lexer.c` — undefined in the host C,
not a defined operation. It is **measured** to wrap on this host build (Apple clang, arm64,
`-O2`); a different host compiler is entitled to do something else.

### How it was found, and why no gate had caught it

By adding a −2^63 row to `tests/x86/exec/x_f64_conv.hc`, which failed **on rv64 — the oracle's
own reference**. That is the tell for a frontend defect: like #33, the cross-ISA differential is
blind to it, because the defect is in `host/lexer.c`, shared by all five targets, so all five
produce the same wrong value and the oracle's pass condition is that they agree.

### Where it bites in this tree

Nothing today, and that is from a COMPLETE scan rather than a sampled one: every `.HC`, `.hc`
and `.HH` in the tree (1,876 files, excluding `build/`, `vendor/` and the agent worktrees under
`.claude/`) was parsed for decimal tokens of 19+ digits and the value compared against 2^63−1.
Twelve tokens exceed it; eleven are inside a string literal or a comment. The one real code site is
`h = 18446744073709551615;` in `tests/scratch/legacy/test_compiler_comprehensive.hc:16`, and it
survives only because 2^64−1 wraps to −1, whose bits are the all-ones the `U64` wanted. Nothing
in `Kernel/`, `Adam/` or `Compiler/` is affected — the two 19-digit constants in
`tests/exec/cases/kernel_bin_probe.hc` (`6364136223846793005`, `1442695040888963407`) are both
below 2^63. A `head`-truncated grep had made this look like a near miss; it is not, but the
distinction is only worth anything if the scan behind it was exhaustive.

### Workaround

Keep every literal's digits inside `I64` range and build the value by arithmetic:

```
Id(-FId(4611686018427387904.0) + -FId(4611686018427387904.0))   // -2^63, the committed row
```

Both halves are 2^62, exact as integers and exact as doubles, and the sum is exact.

**Not e-notation.** `9.223372036854775808e18` does avoid the wrap — its integer part is one
digit — but it comes out as `0x43DFFFFFFFFFFFFD`, three ULP below 2^63, for the separate reason
in #35.

### Not fixed here

The fix is a range check in `LexNumber` plus a decimal path that does not go through `I64` —
a frontend change whose blast radius is every numeric literal in the tree, so it belongs in its
own commit with its own gate rather than folded into a backend one. No gate pins it today;
pinning it would follow #29/#32's pattern, a case that asserts the BUG.

## 35. Decimal F64 literals are NOT correctly rounded — OPEN, and SILENT

The fraction loop multiplies each digit by a running `scale` that is itself inexact
(`host/lexer.c:1300-1305`):

```c
    F64 f = (F64)value, scale = 0.1;
    ...
        f += (F64)(*lex->ptr - '0') * scale;
        scale /= 10.0;                          // <- and `scale` is ALREADY inexact here
```

`0.1` is not representable, so the error starts at the FIRST fraction digit, before any
division has happened; `scale` is then re-rounded at every division and the errors accumulate. Measured against the correctly-rounded value:

| literal | compiler | correctly rounded | error |
|---|---|---|---|
| `0.1` | `3fb999999999999a` | `3fb999999999999a` | 0 |
| `1.5` | `3ff8000000000000` | `3ff8000000000000` | 0 |
| `3.141592653589793` | `400921fb54442d18` | `400921fb54442d18` | 0 |
| `2.675` | `4005666666666666` | `4005666666666666` | 0 |
| `1e-3` | `3f50624dd2f1a9fc` | `3f50624dd2f1a9fc` | 0 |
| `0.3` | `3fd3333333333334` | `3fd3333333333333` | **+1 ULP** |
| `0.7` | `3fe6666666666667` | `3fe6666666666666` | **+1 ULP** |
| `2.7` | `400599999999999a` | `400599999999999a` | 0 |
| `12.34` | `4028ae147ae147ae` | `4028ae147ae147ae` | 0 |
| `0.0000001` | `3e7ad7f29abcaf4a` | `3e7ad7f29abcaf48` | **+2 ULP** |
| `9.223372036854775808e18` | `43dffffffffffffd` | `43e0000000000000` | **−3 ULP** |

So it is sporadic, not uniform, and **one fraction digit is enough**: `0.3` and `0.7` are both
wrong while `2.7`, `0.1` and `12.34` are right. Which way a given constant goes cannot be read
off its length or its digit count.

This is the ALGORITHM, not the host's floating point. The loop was lifted into a standalone C
file and compiled three ways — default, `-ffp-contract=off` and `-ffp-contract=fast` — and all
three produce bit-identical results, equal to what the compiler emits (checked on `0.0000001`
and the `e18` literal, which is where a contracted `fmadd` would have shown up).

### Where it bites

Any `F64` literal whose fraction is not a dyadic rational (`.5`, `.25`, `.125`, ...) is at risk
of being one or two ULP off, from the first digit on. One place it bites immediately is this
tree's own tests: **a case that asserts the BITS of such a literal can fail on rv64**, the
oracle reference, for this reason and not because of any backend.

This corpus is exposed to that and currently gets away with it: `tests/x86/exec/x_f64_conv.hc`
asserts the bits of `2.7` and `x_float.hc` those of `0.1`, and **both of those literals happen
to land on the correctly rounded double**. That is luck, not a rule -- `0.7` in the same place
would have been wrong -- so new rows should prefer integers and binary-exact fractions, and a
row that must use a decimal fraction should have its expected bits checked against a correctly
rounded parse rather than against this compiler.

Like #34 and #33, the cross-ISA oracle cannot see it: all five arms are handed the same wrong
constant by the shared frontend and agree.

### Workaround

Integers, or fractions that are exact in binary (`.5`, `.25`, `.125`), or build the value at run
time (`FId(1.0) / FId(10.0)` is correctly rounded, because the division is the hardware's).

### Not fixed here

Correct rounding means keeping the digits as an integer significand with a decimal exponent and
doing one scaled division at the end, or carrying the fraction in extended precision — a rewrite
of `LexNumber`, which every numeric literal in the tree goes through. Same reasoning as #34:
its own commit and its own gate. Recorded, not changed.

## 36. `%=` on a double performs an INTEGER modulo on the BIT PATTERNS — OPEN, and SILENT

`+=`, `-=`, `*=` and `/=` each test the operand type and emit an F64 IC when it is
`RT_F64` (`host/parser.c`, the `bool f64 = (cc->last_expr_type == RT_F64);` line in each
of the four blocks). `%=` is handled in a DIFFERENT branch -- the one it shares with
`<<=` and `>>=`, where integer-only is correct -- and that branch has no such test:

```c
  if (cc->lex.token == TK_SHL_EQU || cc->lex.token == TK_SHR_EQU || cc->lex.token == TK_MOD_EQU) {
    int op = cc->lex.token == TK_SHL_EQU ? IC_SHL_EQU : cc->lex.token == TK_SHR_EQU ? IC_SHR_EQU : IC_MOD_EQU;
    ...
    ICAdd(cc, op, 0, RT_I64);          // <- unconditionally the INTEGER modulo
```

There is also no `IC_FMOD_EQU` for it to emit: the F64 compound-assign ICs stop at
`IC_FDIV_EQU` (`host/holyc_compiler.h`). So `f %= g` on two doubles takes the two 64-bit
IEEE-754 bit patterns, computes a signed integer remainder of them, and stores that back
into the double.

Note what is NOT wrong: the branch does run `cw = CompoundStoreType(cc)` and set
`arg1_type_pointed_to = cw`, exactly as the four F64 blocks do, so the STORE is the right
width at the right address. Only the arithmetic is integer. That is why the result is a
well-formed double in the right variable rather than a corrupted neighbour, and it is the
reason the symptom is a plausible number instead of a crash.

**How it fails.** Silently, with a result that is a valid double rather than a crash.
MEASURED on rv64, not predicted: `F64 a = 7.5; a %= 2.0;` divides `0x401E000000000000`
by `0x4000000000000000`, gets a quotient of 1 and a remainder of `0x001E000000000000`,
which as a double is **4.1720134847010026e-308**. The same file's `b = b % 2.0` returns
`0x3FF8000000000000` — 1.5, correct. A value a hair above zero is the single most
plausible-looking wrong answer a remainder could have, which is why this had not been
noticed.

**Oracle-blind.** The defect is in the shared frontend, so every backend receives the same
`IC_MOD_EQU` and every arm produces the same wrong bits. `make cross-exec-oracle` passes
by agreement, which is exactly what it is designed to report. The same shape as
[#33](#33-a-compound-assignment-as-the-whole-right-hand-side-of-an-assignment-swaps-the-two-lvalues--open-and-silent),
[#34](#34-a-decimal-literal-whose-digits-exceed-i64-range-wraps--open-and-silent)
and [#35](#35-decimal-f64-literals-are-not-correctly-rounded--open-and-silent).

**The spelling that works** is `a = a % b`, which goes through `IC_FMOD` and is correct on
all five arms (`tests/x86/exec/x_f64_mod.hc`).

**The fix** is a fourth F64 arm in that branch plus a new `IC_FMOD_EQU`, which means the
reference lowering and four backends — the same shape as the increment that added
`IC_FADD_EQU`..`IC_FDIV_EQU`, where each arm routed the new IC into the compound
assignment it already had. Not done here.

## 37. `++` and `--` on a double step the BIT PATTERN by one — OPEN, and SILENT

MEASURED on rv64 (the reference) with x86-64 agreeing, 2026-11-26: `F64 y = 2.5; y++;`
leaves `0x4004000000000001` in `y`, which is 2.5000000000000004 (one ULP), not 3.5.
`p[1]++` through an `F64 *` does the same, and so do `y--`, `++y` and `--y`. Upstream's
OptPass789A adds 1.0 (ICFPostIncDec / ICFPreIncDec); the host front end lowers all four as
integer increments.

**Oracle-blind**, as #36: every arm gets the same wrong bits. Found by the K5 guest back end
(Compiler/BackStk.HC), which adds 1.0 and therefore DISAGREED with its host twins; the twins
in tests/kernel/k5_body.hc now spell `y = y + 1`. **Spelling that works:** `y += 1` or
`y = y + 1`.

## 38. An INTEGER target compound-assigned an F64 (`i += 1.5`) adds the double's BITS — OPEN, and SILENT

MEASURED on rv64 with x86-64 agreeing, 2026-11-26: `I64 i = 5; i += 1.5;` leaves
`0x3FF8000000000005` in `i` -- 1.5's bit pattern plus 5. Upstream (BackFB.HC ICFOpEqu)
converts the target to F64, does the F64 operation and converts back toward zero (6);
`U8 b = 250; b += 10.75;` is 4 there. The K5 guest back end does upstream's; its twins spell
`i = i + 1.5`. **Spelling that works:** `i = i + 1.5`.

## 39. `Fn() + k` on a function returning a CLASS pointer stepped by 8 — FIXED 2026-11-26

MEASURED on rv64 with x86-64 agreeing: for `Cs *MkCs()` with a 25-byte `Cs`,
`MkCs() + 2` and `MkCs + 2` both moved the pointer 16 bytes, where 50 is right. A call result
carried only the pointee's RAW type, and a class has no primitive size, so the step fell back
to 8. `(MkCs() + 3)->m` also lost the class, so the arrow read the wrong member.

**Where it bit.** The guest compiler's PrsType (Compiler/PrsVar.HC) builds every function
pointer type as `PrsFunJoin(..) + ptr_stars_cnt` into a slab of CHashFun. Built by this host
compiler, the type landed 8 bytes into slot 0, `fun_ptr - fun_ptr->ptr_stars_cnt` stayed there,
and PrsFunCall read a garbage `arg_cnt` and walked off a NULL member list. So **every guest
call through a function pointer faulted the guest compiler**, on rv64's repl-cmp as well
(a load at 0x4C, `CMemberLst.flags`) and on the x86-64/arm64 K5 images.

**Fix.** host/parser.c records the return type's class in `ret_pointee_class`
(host/hash_table.h). SetCallResultPtr gives the call result that class's size and class, and
the postfix entry keeps the size for a call result instead of clearing it. Pinned by
`tests/exec/cases/e_call_ret_class_ptr_step.hc` (manifest `0x3f`). Before the fix, the
first probe (`(MkCs+k - arr)*1000 + MkCs()+k - arr`) returned `0x3e90` (16016) where `0xc382`
(50050) is right.

**Not changed (upstream's rule).** A LOCAL function pointer cannot take an initialiser.
PrsVarLst re-parses a local's initialiser from just after the type, so
`I64 (*fp)(I64 a)=&F;` is read as the call `(*fp)(I64 a)` and gives "Missing expression".
Spell it `I64 (*fp)(I64 a); fp=&F;`. A global with an initialiser is fine.

## 40. A chained compare that is 3-long or MIXES F64 and integer answers wrong — FIXED on the host, the stack arms and the rv64 guest

MEASURED 2026-12-02 through the exec oracle (`EXEC_CASES=` a scratch directory,
`ARMS=x86-64`), each `F(f){if (<chain>) return 1; return 0;}` called on four values whose
right answers are in the last column:

| chain | calls | rv64 host | x86-64 host | right |
|-------|-------|-----------|-------------|-------|
| `-1.0<f<0.0<f+2.0` | -0.5, 0.5, -3.0, -1.75 | 0001 | REFUSED | 1000 |
| `f<2<9` | 0.5, 3.0, -1.0, 2.0 | 0010 | 0010 | 1010 |
| `1<f<5.0` | 3.0, 0.5, 9.0, 4.5 | 1101 | 1101 | 1001 |
| `1.0<f<5.0`, `1.0<f<5` | | right | right | |

The two mixed rows fit a compare on the F64's raw BITS as an integer (0.5's bits are > 2 and
> 1). VALUE context (`return f<2<9;`) answers the same on the host: 0001/REFUSED, 0010, 1101.
The `&&` spelling answers right on both host arms (1000, 1010, 1001). The rv64 GUEST compiler
(repl-cmp) is wrong as well, differently: `if (1.0<f<5.0)` called on 3.0, 0.5, 9.0, 1.0 answers
1010 (1000 is right) and prints `IC opcode 64 (PUSH_CMP) not implemented for RISC-V` (measured
before the OptLib change below, which that image shares; not re-measured).

**Fixed on the stack arms' guest compiler** (x86-64, arm64, m68k; 2026-12-02). Compiler/OptLib.HC
keeps an F64 chain in value form in a branch (OptCmpChainF64). The cause was this port's NaN
rule there: an ordered F64 compare does not merge into its branch, but the `&&` the chain is
made of was still split into branches. So a link that jumped left its pushed operand on the
stack, and `IC_PUSH_CMP`, now after an I64 `BR_ZERO`, converted the pushed F64 a second time.
The prompt smoke holds every row above plus `==`, `!` and the sp drift (Kl).
A second cause, fixed 2026-12-07: a 3+-long chain under ONE stacked temporary was wrong in value
form, integer or F64. `(x>0)+(0<x<3<5)` on 4 answered 2 (1 is right): the chain's first `&&` ran
with the next link's parked word on top of the stack and popped it as an operand. BSLogical now
lifts the parked word into a per-arm hold register (BSAHoldPop/BSAHoldPush: rdx, x13, a2:a5)
under BSParkAbove, the rv64 guest's RVParkAbove test. Measured on all three arms: 3- and 4-long
chains, integer and F64, one to three temporaries deep, in a loop with no sp drift, and in a branch.
The prompt smoke holds it as Kc/Kd/Ke (ans=433236).
**Spelling that works on the host (measured):** `a<f && f<b`.

**Fixed on the host** (rv64 and x86-64, 2026-12-02; host/parser.c ParseComparison). The parser
emitted `IC_CHAIN_CMP` ([a,b] -> [a cmp b, b]) for every link but the last, and every back end
lowers it as an INTEGER compare: an F64 operand was compared as its bits, and x86 refused the
`IC_CHAIN_AND` a 3-long chain needs. Now only the first link of a 2-long all-I64 chain keeps
`IC_CHAIN_CMP` (unchanged code); any other link stores its right operand once into a hidden
local, compares with its own operand types (EmitBinaryOp: F64, U64 or signed, as a plain `<`
does), and the links are ANDed. So a U64 link is now unsigned, as a lone compare is. Pinned by
tests/x86/exec/x_chain_f64.hc (every row above, a 3-long integer chain, a middle operand with
a side effect evaluated once, a nested chain); codegen-bytediff changed only
tests/exec/cases/e_chain_cmp.hc (its `1 < r < 5 < 9` is 3-long).

**Fixed on the rv64 guest** (repl-cmp, 2026-12-03; Compiler/BackC_RV.HC RVCmpValue, RVPushCmp,
RVAndAndChain). Re-measured before the fix, on the image built from 56cb409f: every chain in
VALUE form was wrong, integer ones too (`return 1<i<5;` on 3, 0, 9, 1 answered 1010; 1000 is
right), and every chain printed `IC opcode 64 (PUSH_CMP) not implemented for RISC-V`. Only an
integer chain in a branch was right (OptLib's *2 forms). Three causes, all in the RISC-V back end:
- No chain plumbing: nothing parked the middle operand. Now the link marked ICF_PUSH_CMP parks
  its converted arg2 on the machine stack, IC_PUSH_CMP converts it in place, and the ICF_POP_CMP
  link loads its own arg2 first and pops the parked value as arg1 -- BackStk's BSCmpLoad /
  BSCmpStore, the same contract. In a 3+-long chain under stacked temporaries the first `&&`
  finds the next link's parked word above its stacked operand (RVAndAndChain lifts it).
- The F64 compare was chosen by `ic_class->raw_type`, the RESULT's class. A compare of two F64s
  is often class I64, so it compared the raw bits as integers: `a<b` on (-1.0,-0.5),
  (-0.5,-1.0), (-1.0,1.0) answered 011 (101 is right) -- wrong for any negative double, chain
  or not. Now ICF_USE_F64 decides, as BSFCmp does.
- No conversion flags at all: nothing in `*_RV.HC` read ICF_ARG1/ARG2/RES_TO_F64/_TO_INT. A
  compare now applies all of them (`i<f` with i=2, f=1.5 answered 1), and so do `&&`, `||` and
  `^^` for their result (a chain nested in a middle operand makes the inner `&&` a 1.0). Other
  ICs ignored them: limit #41 (fixed since).

Measured after (hc.py on repl-cmp): every function of tests/x86/exec/x_chain_f64.hc (C1, C2, C3,
V, Mi, N, Se, E) answers right, as do `==`/`!=` F64 chains in a branch, a 3-long integer chain in
a branch, and 3- and 4-long chains three temporaries deep. Gate: `make repl-cmp`
(tests/scripts/run_kernel_repl_exepubs_smoke.sh) asserts ans=110001010, 17110 and 103410 and that
no IC is reported unimplemented; the image built from 56cb409f answers 0, 7001 and 4411 there.
**Still wrong on the rv64 guest:** a chain with a CALL among its operands (`0.5<x<H(1.0,2.0)`,
`F(7, 1<x<G(2,3), 9)`): the parked word is on the machine stack across the call -- limit #42
(fixed since: `0.5<x<H(1.0,2.0)` answers right and is gated).

## 41. The rv64 guest ignored F64/integer CONVERSION flags outside compares — FIXED 2026-12-03

MEASURED 2026-12-03 on repl-cmp: `I64 A1(I64 i, F64 f){return (i+f)*10;}` called as A1(2,1.5)
returned 4624633867356078080, the bits of 15.0: the 2 was added as its bit pattern (a denormal)
and the F64 result was returned as bits instead of 35. `(f+i)*10` is the same. The front end
marks such operands ICF_ARG1/ARG2_TO_F64 (and results ICF_RES_TO_INT/_TO_F64); the stack arms'
BackStk applies every one and refuses an IC whose flag it did not apply. The RISC-V back end
applied them only in compares and `&&`/`||`/`^^` (limit #40's fix, RVCvtReg/RVCvtRes); every
other IC dropped them silently. A census (a warning for each flag left unapplied, over a probe
of mixed shapes) named the ICs that carry them: ADD, SUB, MUL, DIV (operands), ADD_EQU (arg2),
MOV (result) and RETURN_VAL (arg1) -- so `I64 r=(i+f)*10`, `return f;` from an I64 function,
an I64 passed to an F64 parameter and `F64 g=i` were all wrong too.

**Fix (Compiler/OptPass_RV.HC, as upstream OptPass789A):** RVCvtArgsIn, before every IC whose
lowering does not convert by itself, loads a flagged operand into a scratch register (a7 arg2,
then a6 arg1; only IC_CALL loads the a-registers, inside its own IC), converts it, and points
the IC at that register; an unflagged stacked arg2 above a flagged stacked arg1 is loaded too,
to keep the pop order. arg1 of an op=/assign/inc-dec IC names a place, never a value, and is
not loaded. RVCvtArgsOut converts the stored result (RVCvtRes) and restores the three args, so
every pass lowers the same operands (one size per pass, limit #44). RVCvtLeftover then prints
`RVCVT IC <name> flags <f> not applied` for any flag still unapplied -- a warning rather than a
throw, since a compile error in a phase3-loaded compiler KTRAPs.

Measured after (hc.py on repl-cmp, all inside fn bodies): (i+f)*10 = 35 as F64 and as I64,
f*i-i, (g+=i)/i, U64*F64, F64 param fed an I64 and the reverse, returns both ways, operands in
frame locals through pointers, and a mixed `i/f+(i*f-f)*(f+i)` all answer right. Gate: `make
repl-cmp` asserts ans=35351077, 175606903500 and 15503 and that no RVCVT line is printed.

## 42. On the rv64 guest a value on the evaluation stack did not survive a CALL — FIXED 2026-12-03

MEASURED 2026-12-03 in a function body, on the image built from 56cb409f: `G(G(2,x),1)` with
`G(a,b)=a+b`, x=3, answered 5 (6 is right); `a*2+(a*3+(a*4+G(a,1)))` with a=1 answered
4367733564 (11). On the image with limit #40's fix both were still wrong, and
`F(7,G(2,x),9)` with `F(a,b,c)=a*100+b*10+c` answered 2280652958 (759); at the prompt (no
function) `F(7,G(2,3),9);` answered 759. Cause: Compiler/OptPass_RV.HC IC_CALL_START reset sp
to the frame base (`addi sp, s0, -fsz`, an older workaround for an "eval-SP is often junk"
symptom), so a pushed call argument, a stacked temporary or a parked chain operand below the
call was overwritten by the call's own arguments.

**Fix (Compiler/OptPass_RV.HC, Kernel/Arch/riscv/ArchCmp.HC):** CALL_START no longer touches sp.
The two places that leaned on the reset were changed with it. (1) IC_CALL_IMPORT read its
stack arguments at `fp - (frame + ENTER s-regs + pushes)` and, after the `_RV_HC_CALL` veneer
(which set `sp = fp-2048`), rebuilt sp the same way; it now reads push k of n at
`sp + (n-1-k)*8`, and the veneer keeps sp (it aligns to 16 for the host callee, saves ra and
the caller's sp, and restores both), so ADD_RSP pops exactly what was pushed. RVRet42 is now
exported as `&_RV_RET42`, not `&_RV_HC_CALL+28`. (2) IC_LEAVE re-derives sp from fp before
popping the s-regs ENTER pushed, so a drift inside a body can never hand the caller wrong
s-regs. No junk-sp symptom reappeared: the guest smokes (phase3's guest AOT, which is what
reaches CALL_IMPORT, exepubs, thin-loader, guest-session, asm-repl, cfs, repl-holyc) are green.

Measured after, on repl-cmp with `G(a,b)=a*10+b`, `F(a,b,c)=a*10000+b*100+c`,
`H(a,b)=a+b` (F64): `G(G(2,x),1)`=231, `a*2+(a*3+(a*4+G(a,1)))`=39 (a=2), `F(7,G(2,x),9)`=72309,
`0.5<x<H(1.0,2.0)` = 1/0/0 at x = 2/4/0, and sp read through an asm label (`rsp()`) is the same
before and after all of them plus a 1000-iteration loop of nested calls. The 711e6372 image
answers 230, 4367788001, 2280724508 and 1/1/0 there. Gate: `make repl-cmp` asserts ans=23139100,
72309, 81000 and 777 (sp delta + 777). From the REPL `StrLen` and the other pubs arrive as IC_CALL, so the
CALL_IMPORT side is gated in `make kernel-phase3-smoke` instead: `RVPhase3NestImp`
(Kernel/RVPhase3.HC) has the guest Cmp build six modules where an `import`ed kernel function
sits inside an argument list (middle argument of a module-local call, both ends of an import's
own list, below stacked temporaries, a vararg of MStrPrint, a loop) and expects
`RVPhase3: nested import OK (6/6 ...)`. The BINs carry the CALL_IMPORT sequence
(`auipc t1,0; ld t1,12(t1)`, read with tools/read_tosb.py). Negative control, measured: reading
the stack argument one slot off (`jal_off-k`) answers 1590 for NestImp2 (want 6020) and KTRAPs
in NestImp5. Two traps for whoever extends it: a kernel function needs an `import` prototype
in the module (without one the name is only an export symbol and the call is "Invalid lval"),
and `NULL` is not defined in a bare guest module (`=NULL` in a prototype is "Invalid lval"
too). Either error KTRAPs phase3 (open), so the probe prints a marker before each Cmp.

## 43. `r += 10` on a register local FAULTED in a guest-compiled function — FIXED 2026-12-03

MEASURED 2026-12-03 on the image built from 56cb409f: `I64 Du(){I64 r=0; r+=10; return r;}`
then `Du;` stops with a load access fault at `ld t0, 0x0(t2)` / `addi t0,t0,0xA` (t2 = 0): the
compound assignment reads `r` through an address it never computed, though `r` lives in s1.
`if (f>1.0) r+=10;` does the same. A register PARAMETER too: `D4(I64 r){r+=10;...}` faulted.

Cause: every compound assignment in Compiler/BackA_RV.HC (ICArithEqu for `+= -= *= /= %= <<= >>=`,
ICAndEqu/ICOrEqu/ICXorEqu) treated a BY_VAL lval as memory and took its address with `ICLea`.
A register variable (arg1 in MDF_REG) has no address, so t2 held junk and the read-modify-write
went through it. A global or a stack local was right, which is why the prompt never showed it.
Fix: `ICEquInReg` names that case, and `ICEquLoad`/`ICEquStore` read and write the register
itself (an F64 one through fmv.d.x / fmv.x.d). Gate: `make repl-cmp`
(tests/scripts/run_kernel_repl_exepubs_smoke.sh) types register locals and a parameter through
`+= -= *= <<= |= ^= &=` and an F64 `+=`/`*=`, ans=1004429547 (`/= %= >>=` share the path but are not typed there); its loop `L` uses `s+=` again.

## 44. A forward branch over a CALL landed 16 bytes late on the rv64 guest — FIXED 2026-12-03

MEASURED 2026-12-03 on repl-cmp (the 711e6372 image too): `I64 L4(I64 x){I64 i,s=0;
for(i=0;i<3;i++) s=s+G(1,x); return s;}` answered 13 (G's last result, 39 is right). Disasm: the
loop test `bge s2, t1` jumped into the middle of LEAVE, 16 bytes past `addi a0, s1, 0`. Cause:
Compiler/BackC_RV.HC ICCall picked `jal` when the target was in reach, else `li`+`jalr`; the
sizing passes run with buf=NULL, so the target never looked in reach and the long form was sized,
while the emit pass fitted a 4-byte `jal`. Backward labels are re-set during the emit pass, but
forward labels keep their sizing-pass address. **Fix:** ICCall has one size (24 bytes) in both
forms: in reach (+-2 GiB) a pc-relative `auipc`+`jalr` padded with nops, else the callee
address as a .dword loaded by auipc/ld (the CALL_IMPORT shape). It must stay pc-relative when it
can: a guest-AOT call within one module has a module-relative target, and an absolute .dword of
it KTRAPped phase3 (`RuntimeSeedInit`) on the first try. Gate: `make
repl-cmp` asserts `L(3)`=81000 (a 1000-iteration loop of `s=s+G(G(i&1,x),1)`).

## 45. `GetRSP()` / `GetRBP()` in a guest-compiled function body returned a0 — FIXED 2026-12-03

MEASURED 2026-12-03 on repl-cmp: `I64 S8(){return GetRSP();}` disassembled to ENTER and LEAVE
alone; `I64 S4(I64 x){I64 a; a=GetRSP(); return a&0xFFFF;}` returned x. GetRBP() was wrong the
same way (the 540fd3a3 image: GetRSP()-sp = -96656232, GetRBP()-fp = -96646768). Cause: both are
`_intern` ICs (Compiler/RVExePubs.HC) with NO result operand (res_cnt 0 in CInit); the front end
puts a CALL_END after them that takes the return register, as after any call. Upstream
OptPass789A writes RAX; OptPass_RV.HC did an ICMov into the NULL `res`, which emits nothing, so
CALL_END returned whatever a0 held. **Fix:** IC_GET_RSP/IC_GET_RBP write a0 (`addi a0,sp/s0,0`),
then `res` only if one exists. Gate: `make repl-cmp` asserts ans=5794441 -- GetRSP() against sp
read by an asm fn through a pointer (the indirect call itself moves sp by 24: the pushed fn
pointer and CALL_INDIRECT's ra save), GetRBP() against s0, and 0 <= fp-sp <= 4096.

## 46. `c + Bts(&b,n)` on the rv64 guest answered `b >> n` -- FIXED 2026-12-03

MEASURED 2026-12-03 on repl-cmp (the bd6ae4d5 image): `I64 c1=4000,b1=32; c1+Btr(&b1,5);`
answered 2, and `r=c*10+Bts(&b,1)` inside a fn body answered 16 for c=4, b=32. Plain `Bt` and a
`Bts` whose left operand sat in a register (a parameter) were right. Cause: ICBitOpsCore
(Compiler/BackB_RV.HC) computed the old bit of a memory BTS/BTR/BTC as `srl t4,word,bit`, and t4
is REGG_STK_TMP -- the register that holds a stacked operand across the IC. The BR_BT form on a
constant also materialised the constant in t4. **Fix:** the old bit goes through t3 before t3
becomes the mask, and the constant goes in t0 (unused on that path). Instruction count unchanged in
every form, so sizing passes still agree (#44). Rule: no RV emitter writes t4 except to hold the
stack temporary. Gate: `make repl-cmp` asserts ans=40101003 (Bts/Btr/Btc/LBts chained onto a
stacked `c*10`) and ans=4001; the same rows also gate `/= %= >>=` on register locals (#43's path)
and the res_cnt-0 interns (Abs/Min/Max/Sign/Bsf/Bsr/ModU64/MinU64/MaxU64/SqrI64/Bt/ToBool).

## 47. A U64 compare on the rv64 guest is SIGNED -- OPEN (found 2026-12-07)

MEASURED on repl-cmp built from the 2026-12-07 tree: `U64 u=-1; u<5;` answers 1, and so do
`(d)(U64)<5` and `(U64)d<5` for `I64 d=-1`. The host emits IC_ULESS for all three (that is why
Kernel/KUtilsPortable.HC's `(U64)addr < 1 << 16` is load-bearing), and the stack arms answer 0
(BSUns reads OptPass012's ICF_USE_UNSIGNED). A U64 `>>` IS logical on rv64 (`(U64)d>>60` is 15).
So the rv64 guest's compare lowering does not see the unsignedness OptFixupBinaryOp1 found;
OptPass_RV/BackC_RV test the compare's own `ic_class`, not ICF_USE_UNSIGNED -- unconfirmed which
path drops it. Not caused by prefix casts: the plain U64 local shows it. Effect: an address with
bit 63 set takes KUtilsPortable's PORT branch on a guest-compiled rv64 build.

## 48. The guest lexer counted directive words inside skipped COMMENTS, and dropped the rest of the project — FIXED 2026-12-18

MEASURED on the unmodified repl-cmp guest compiler: inside a false `#ifdef`, a comment such as
`// x #ifndef'd y` raised the nesting count, the skip ran to the end of the last file, and `Cmp`
reported `Errs:0`. With Kernel_RV.PRJ the whole project after KMisc was lost that way: 38 files
read instead of 160. Cause: the six skip loops in Compiler/Lex.HC looked for `#` with LexGetChar.
**Fix:** they read through LexSkipGetChar, which returns a comment, a string or a char constant as
one space (a quote ends at its line's end at the latest). The HOST still has this bug (#25).
Still true on the guest: a conditional that really lacks its `#endif` is skipped to the end
silently. Gate: `make kernel-phase3-smoke`, probe Front1 (each skip loop, by called value).

## 49. `[4-1]` and `case 2+1:` in the guest compiler read only the first literal — FIXED 2026-12-18

MEASURED on repl-cmp: `U8 a[4-1];` was refused, `U8 a[(4-1)];` was right. Cause: LexExpressionI64
(Compiler/PrsExp.HC) and PrsArrayDims (Compiler/PrsVar.HC) returned a leading I64 or char literal
without looking at what followed it. Upstream has neither shortcut; they avoided `Call` from a
loaded Compiler.BIN. **Fix:** both removed. Gate: phase3 probe Front2 (the loaded Compiler.BIN) and
ans=9571 in `make repl-cmp`.

## 50. An `_intern` that later gets a body stayed an intern in the guest's `Cmp` — FIXED 2026-12-18

MEASURED on repl-cmp with `Cmp` planted: KernelB.HH's `_intern IC_BT Bool Bt(...)` followed by
KUtilsPortable.HC's body gave "Compiler Optimization Error" at later calls. Cause: PrsFunJoin reuses the
declaration under AOT, so Ff_INTERNAL stayed set while exe_addr changed from an IC number to the
body's address, and the call emitted that address as an IC. **Fix:** PrsFun clears the flag and sets
the function up as a new one, so a call in or after the body is a real call, as on the host (a body
always wins). The prompt (JIT) makes a second function and never had this. Gate: phase3 probe
Front3 (a call before the body, one after it, and one inside it).

## 51. An odd-sized global put the next guest-AOT function at an odd address — FIXED 2026-12-18

MEASURED in phase3: `U8 fr_g[4-1];` before a function compiled with `Errs:0`, the function was
exported at offset 3 of the BIN (tools/read_tosb.py), and calling it KTRAPped. Cause: upstream
aligns a global to its element size and never aligns code, which x86 allows. **Fix:** AOTCodeAlign
(Compiler/AsmLib.HC) pads to 8 before a function, a top-level statement or a runtime initialiser is
compiled. NOT covered: a top-level `asm{}` block after an odd-sized global; it must ALIGN itself.
Gate: phase3 probe Front2.

## 52. A call to a later function, or a recursive one, ended the guest `Cmp`'s export walk — FIXED 2026-12-18

MEASURED in phase3 (probe Front3): a module whose second function calls itself compiled with
`Errs:0`, but its BIN exported only that function. Cause: AsmResolve (Compiler/AsmResolve.HC) built the
JAL word that patches such a call in `i`, the index of the loop over the symbol table, so the walk
stopped there: later exports, and the patches of later calls, were dropped silently. That fits the
344-byte patch table seen for the whole kernel (docs/handoff/d2-rv64-cmp-failures-2026-12-18.md).
Re-measured 2026-12-19 with the fix in: 42,976 bytes, 2,319 exports, same error list. **Fix:** the word has its own variable. Gate: phase3 probe Front3.

## 53. The guest `Cmp` accepted a call to an `extern` function that never gets a body — FIXED 2026-12-19

MEASURED 2026-12-19 on the unmodified rv64 guest: `extern I64 NoBody(I64 a);` and a function calling
it compiled with `Errs:0 Warns:0`; the BIN had no import for it and the call was `jal ra,0` (0x000000ef),
a jump to itself. Cause: AOTGlblsResolve (Compiler/AsmResolve.HC) patches calls only for symbols with
HTF_EXPORT or HTF_RESOLVE, which a body (or `_extern`) sets; the list of calls to any other function was
never looked at. In the whole-kernel probe 299 calls to 46 functions ended this way. At least 27 of
the 46 (193 calls) have a body that failed to compile. Re-run after #55: 39 functions, 288 calls; the 7
that went (`Lex`, `CmpCtrlNew`, ...) are imports now that `Option` works. `Yield` (73 calls) had only an x86 `asm{}` body. After #57, and with Kernel/Arch/riscv/ArchYield.HC:
39 functions, 216 calls; `Yield` is gone, `TestExcept` (a label of a dropped block) is new. **Fix:** each such function is named (`Extern fun has no body: F
(calls:N)`) and counted in `Errs:`, and no BIN is written. A function made an `import` only after it
was called counts too. An `extern` nobody calls is still fine. The error is counted, not thrown, so
all of them are listed. Gate: phase3 probe Undef1 (exactly 2 errors, no BIN).

## 54. A forward call more than 1 MB away was patched with a truncated offset in the guest `Cmp` — FIXED 2026-12-19

Whole-kernel probe, 2026-12-19: one call (to `U`, at 0x215E4) is 1,256,548 bytes from its target, and
JAL reaches +-1 MB. AOTGlblsResolve built the word with no range check, so the call went elsewhere with
no error. The code is 1.46 MB, so any kernel-sized module can meet this. **Fix:** a forward call is
`auipc t6` + `jalr ra,t6` (+-2 GB) in every case, 4 bytes more per call. Gate: phase3 probe Far1 (two
bodies over 1 MB after the call, by called value).

## 55. `__DIR__` and `Option(...)` did not exist inside a guest `#exe{}` — FIXED 2026-12-19

MEASURED on the unmodified rv64 guest: `Cmp` of Kernel_RV.PRJ ended at its line 6, `Cd(__DIR__);` in an
`#exe{}`, with "Invalid lval". Cause: PrsStreamBlk (Compiler/PrsStmt.HC) compiles the block against the
running task's symbols (`Fs->hash_table`), as upstream does, and never against the project's. Upstream's
system has KernelA.HH loaded there; this guest had no `__DIR__`, `StreamDir`, `Option`, `OPTf_*`, `ON` or
`OFF`. **Fix:** RVExePubExeIn (Compiler/RVExePubs.HC) plants them, and `Cd` for a loaded Compiler.BIN, in
`Fs->hash_table` only, so a project does not see them. StreamDir itself was right: `__DIR__` is a macro,
but its frame is already popped when StreamDir runs (measured), so the top frame is the source file.
Gate: phase3 probes Exe1 (the value, and the cwd after `Cd(__DIR__)`), Exe2 (Option ON, by called
value), Exe3 (Option OFF: 1 error, no BIN).
Still missing in a guest `#exe{}`: `StreamPrint`, `__FILE__`, `__LINE__`, `__DATE__`, `__TIME__`, and all
that Kernel/KCfg.HC needs (`CDoc`, `DocNew`, `GetStr`, ...). Kernel_RV.PRJ no longer includes it: it asks for x86 IDE drives.
The host skips every `#exe{}`.

## 56. The prompt's "newline ends a statement" rule also applied to files compiled from it — FIXED 2026-12-19

MEASURED on repl-cmp: `#include` or `Cmp` at the prompt of a file with `I64` on one line and `nl_a=40;` on the
next gave "Undefined identifier"; `_extern SYM` over two lines, the KernelB.HH style, gave "Expecting type".
Cause: RVLexNewlineSemi is a global switch, and RVLexNlEnds (Compiler/Lex.HC) did not ask what was being read.
The whole-kernel probe had missed it: an error inside `Cd(` left the rule's bracket count at 1, which turns the
rule off, so it showed only once #55 was fixed. **Fix:** the rule applies only to the typed line itself, not
to a file or macro under it. Still true: an error inside brackets leaves that count up, so the rule may be off
at the prompt afterwards. Gate: `make repl-cmp` (ans=40060).

## 57. The guest `Cmp` refused every x86 `asm{}` block, which the host drops — FIXED 2026-12-19

`Cmp` of Kernel_RV.PRJ gave an error for each of them (Sched, StrA, PageTables, MAllocFree, KExcept, Keyboard, KTask,
PCIBIOS, KMain). **Fix:** PrsAsmBlkDrop (Compiler/Asm.HC) reads the block's text before any of it is parsed and drops
it, with a warning that names file, line and first label. x86 means an x86 register or a TempleOS asm keyword (`DU8`,
`ALIGN`). A RISC-V register in the block keeps it, so a mistake in one is still an error; so is a block with
neither, e.g. a misspelt `wfi` (the host drops that one). Only `Cmp` drops; the prompt still refuses.
**A dropped block is code that is not there:** a function that was only a label in it counts as "Extern fun has no
body" if called (#53). Bare x86 opcodes in HolyC code (`CLD`, `PUSHFD`) are a different rule and still refused.
Measured on the whole kernel: the guest drops 10 blocks, the 10 the host drops; 110 caught errors -> 100,
the 10 gone are all x86 blocks and none is new. Gate: phase3 probes Asm1 (called value) and Asm2 (1 error, no BIN).

## 58. `&Fs` in the guest compiler was `Fs`, not the address of its slot — FIXED 2026-12-19

MEASURED on repl-cmp: `(&Fs)==Fs;` answered 1, and a store through `&Fs` changed the current task's first field,
not `Fs`, with no error. `*(&Fs)==Fs` was true all the same, because that field is the task's own address. Cause:
`Fs` is an `_intern` (IC_FS) there, and `&` of one was dropped. The host has a real variable. **Fix:** PrsUnaryTerm
(Compiler/PrsExp.HC) gives the slot IC_FS reads; `&Fs->member` is as before. Gate: phase3 probe Asm3.
Still true: `Fs=x;` is "Invalid lval" in the guest; store through `&Fs`, as Kernel/RVKMain.HC does. And in a BIN
from `Cmp`, `Fs` is the slot of the system that COMPILED it (RVEmitFsGs embeds the address), so a kernel built on
the guest does not have an `Fs` of its own yet.

## 59. A locked bit op on a byte address that is not 8-aligned trapped in the guest — FIXED 2026-12-19

MEASURED on the unmodified rv64 repl-cmp: `LBts(zb+8,3)` answered, `LBts(zb+1,3)` took an exception. The guest's
IC_LBTS/LBTR/LBTC used `amo*.d` on the address as given, and a misaligned AMO traps. Kernel/KMain.HC has
`LBts(rev_bits_table+i,j)`. They also had no ordering bits. **Fix:** `amo*.w.aqrl` on the aligned word that holds the
byte of the bit (ICBitOpsCore, Compiler/BackB_RV.HC). Gate: phase3 probe Sys1 (an odd address, and a negative bit).

## 60. An IC the rv64 guest has no code for became a NOP in a `Cmp`, with `Errs:0` — FIXED 2026-12-19

`GetRFlags()` and `SetRFlags()` (22 uses in the kernel) were NOPs with only a warning. The host's names `IC_PORT_*`, `IC_XCHG_I64`,
`IC_LOCK_*`, `IC_GET_FLAGS`, `IC_SET_FLAGS`, and its bare statements `CLI STI HLT PUSHFD POPFD PAUSE`, did not exist.
**Fix:** RVExePubHostNamesIn (Compiler/RVExePubs.HC) plants the names (in `cmp.asm_hash`, for the
compiler inside the image as well as the loaded Compiler.BIN: phase3 tests only the second), and ICSysRV (Compiler/BackB_RV.HC) has the
host's code for each. Port I/O does nothing and a read answers 0, as in the host. Any other IC with no code is now 1 error,
and no BIN. `CLFlush()` was an illegal instruction (`fence` under the wrong opcode). `IC_GET_TSC` is not planted: the
host reads `time`, the guest's IC_RDTSC reads `cycle`. Gate: phase3 probes Sys1 (called value), Sys2 (1 error, no BIN).

## 61. `F::` in asm{} was refused when F had a prototype; an asm{} inside a function was read as HolyC — FIXED 2026-12-19

In a guest `Cmp`, `Floor::` gave "Syntax error" because Kernel/KernelB.HH declares Floor(), and `Call::` was read as the
`call` instruction. CmpJoin gave the '{' of an in-function asm{} to the HolyC parser ("Missing expression at sp").
`unimp` was unknown. **Fix:** a name followed by ':' is a label first; `F::` is the body of a declared F (AsmFunLabel, Compiler/Asm.HC),
and a second body is an error; CmpJoin calls PrsAsmBlk. Still true: the guest has no call to a name that is ONLY a
label ("Invalid class"), which the host allows, so Kernel/Arch/riscv/ArchCsr.HC and ArchIrq.HC now declare theirs.
At the prompt `F::` with F declared is still refused. Gate: phase3 probe Asm4.
Measured on the whole kernel with #59-#61 and KCfg gone: 100 caught errors -> 52; missing bodies 39 functions, 216
calls -> 29, 108.

## 62. `fabsd` was unknown to the guest's RISC-V assembler — FIXED 2026-12-19

Kernel/Arch/riscv/ArchF64.HC writes `fabsd fa0,fa0` in `Abs::`; a guest `Cmp` read the word as a label ("Expecting ':'").
There is no such opcode: it is `fsgnjx.d` with the one source in both fields, which the host knew. **Fix:** `fabsd`, `fnegd` and
`fmvd` in Compiler/Asm_RV.HC. Still true: the dotted spellings (`fabs.d`) and the `.s` ones are host only.
Gate: phase3 probe Asm5 (called value).

## 63. `_extern SYM T v;` with no SYM had no storage in a guest `Cmp` — FIXED 2026-12-19

Kernel/KernelB.HH declares `sys_semas`, `sys_run_level`, `sys_focus_task` and others as names for labels in x86 asm{}. On
rv64 there is no such label and no other declaration, so a use was "Feature not implemented" (PrsExp.HC). The host makes
each an ordinary zeroed global. **Fix:** so does PrsGlblVarLst (Compiler/PrsStmt.HC), and every later declaration of the name
(Kernel/PCIBIOS.HC repeats KernelC.HH's `c32_eax`) gets the same storage; one of another type is an error. A SYM that is
defined is still what the variable names. Read in the source, not run: a SYM defined AFTER the `_extern` is not connected to the variable,
with no message, as on the host; and a plain `extern T v;` used before its definition is still "Feature not implemented".
Gate: phase3 probes Glb1, Glb2.
Measured on the whole kernel with #62 and #63: 52 caught errors -> 51 (the `fabsd` one). The probe had turned 250 uses of 32
such names into imports that were then dropped; now none is. Missing bodies are as before: 29 functions, 108 calls.

## 64. `&F` inside F was refused in a guest `Cmp` — FIXED 2026-12-19

Kernel/RVWinSerial.HC takes `&RVWinSerialBt` in its own body ("Can't take addr of extern fun"). F's place is not known
there: PrsFun sets it after the body is parsed, and a string or a static moves it. **Fix:** the IC_ABS_ADDR holds an offset
from F (ICF_FUN_SELF, kept when a constant is folded in), and PrsFun adds F's address before COCCompile. Still refused: `&H` for an H
that has only a prototype so far, and `&F` in the initializer of a static. Gate: phase3 probe Host1 (called value).

## 65. `a=1,b=2;` ended at the comma in the guest — FIXED 2026-12-19

PrsStmt returned after the first expression. In a `for` header that is an error (DskDrv, RVGr, RVSprite, StrUtils). Elsewhere it was
silent: the next PrsStmt skipped the comma, so `if (c) a=1,b=2;` ran `b=2` always. **Fix:** PrsStmt goes on at a comma, as
stock and the host do. `(a,b)` as a value is still no expression, on the host as well. Gate: phase3 probe Host2.

## 66. `I64 (*f)(I64 d)=x;` as a local was refused by the guest — FIXED 2026-12-19

"Missing expression at I64": the initializer was parsed again from the saved point, which is the '(' for a function pointer.
**Fix:** PrsVarLst (Compiler/PrsVar.HC) stores into the variable's frame slot. Gate: phase3 probe Host3.
Also, the eight x86 statements the host skips (`CLD`, `STD`, `MOV_RAX_CR2`, ..., `INVD`) are now skipped by the guest (RVExePubs.HC),
which had read `CLD` as a goto label. Gate: Host4. For `INT n` see #68.

## 67. A call before the definition, with no prototype, loses its default arguments on the host — OPEN, and SILENT

The host takes a call to a name it has not seen. It cannot know the defaults, so it passes only the arguments that are written
and the callee reads whatever the other registers hold (#10 is the variadic form of this). The guest refuses the call.
Found by adding the prototypes the guest needs to Kernel_RV.PRJ and comparing the host's images: six functions grew, by the
336 bytes the image grew, and no other changed size. Five are in Adam/DolDoc/DocChar.HC. EdCharIns called `DocEntryRun(doc,doc_ce,FALSE)`, which
stores through its missing fourth argument, `_has_action`, when that is not 0. The sixth, GrFillCircle, missed two arguments that GrHLine ignores.
**Fixed here:** those calls, by prototypes. **Not fixed:** the host still says nothing, and no gate looks for such a call.
Measured on the whole kernel with #64-#66 and the prototypes: 51 caught errors -> 9 (KDbg `INT`, DskDrv:371, KMain:169, VirtioInput's macro
(3), CsrDecodeMstatus (2), RVKMain `Fs=adam`). Missing bodies: 29 functions, 108 calls -> 33, 70. A prototype gives a name no body: 23 of the 33 are
names whose call was refused before, 16 of them the C runtime's (Kernel/RVRtNames.HH); 3 are functions stopped by one of the 9 errors.

## 68. `INT n` was unknown to the guest — FIXED 2026-12-19

Kernel/KDbg.HC's Panic() has `INT I_DBG` on a line of its own; the guest read INT as a goto label. The host makes it an `ebreak` and
drops n. **Fix:** so does the guest (IC_LINT; PrsStmt in Compiler/PrsStmt.HC, ICSysRV in Compiler/BackB_RV.HC), with the ';' optional, as
there. Only the rv64 guest has the name; the stack arms' prompt does not. Gate: phase3 probe Host5, which counts the `ebreak` words in the code.

## 69. A DolDoc command with quotes in it ended a string in the guest — FIXED 2026-12-19

`"... $TX,"512Meg",D="DD_MEM_MIN_MEG"$ of RAM"` (Kernel/KMain.HC) ended at the quote before 512Meg: the guest reads sources as plain
text, where stock's DocLoad() has already made the command one entry. **Fix:** LexInStr (Compiler/Lex.HC) copies `$`, a capital letter, and
all up to the next single `$`, as the host does. Unlike the host it does so only when that `$` is on the same line, so `"US $A"` still
ends at its quote. The probe also found that a string with one lone `$` (`"$5"`) made the next string's `$$` two characters, with no
message: the count of expected `$` outlived the string. It is now cleared at each opening quote. Gate: phase3 probe Host6.
Without that line the whole-kernel `Cmp` lost Kernel/RVDoc.HC from DocForm (3492) to line 4205, and 9 errors came of it; with it there are
none. The lone `$` is in the key map `"!@#$%^&*()"` (Kernel/Drv/VirtioInput.HC), 41 includes before DocForm's, the next string with a `$`.

Measured on the whole kernel with #68-#71 and RVKMain's `Fs=` and `Gs=` through `&Fs` and `&Gs` (#58): 9 caught errors -> 0. `Errs:32` is
32 functions with no body, 66 calls. With HolyC bodies for the C runtime's 18 names (docs/ASM_PORTABILITY.md, "18 of the 22 rows"):
14 functions, 33 calls, still 0 caught errors.

## 70. The guest takes a missing `#include` as an empty file — OPEN, and SILENT

Compiler/Lex.HC gives an unreadable file no text and no message; only `Arch/Target/` includes are refused. Kernel/RVExplore.HC included
`/bootstrap/seed/csr_decode.hc`, which is on no guest disk, and what showed was "Undefined identifier" at two calls elsewhere. The file is
now Kernel/RVCsrDecode.HC, which the seed image includes from there. The host refuses a missing include.

## 71. An initializer list shorter than its array is refused by the guest — OPEN, loud

`U8 a[7]={1,2,3,4,5,6};` is "Missing expression at }" (PrsVarInit2, Compiler/PrsVar.HC, as in stock); the host fills the rest with zeros.
Kernel/BlkDev/DskDrv.HC now writes the 7th. The guest, like stock, also has no `#define` with parameters, which the host has:
Kernel/Drv/VirtioInput.HC no longer uses one.
