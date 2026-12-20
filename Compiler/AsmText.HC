// AsmText.HC -- the guest's `asm{}` on an arm whose back end is Compiler/BackStk.HC (x86-64,
// arm64): the SAME language as the host's host/asm_text.c (docs/SELF_HOST_PER_ISA.md section 9,
// T2), so a Kernel/Arch/<isa>/ body reads the same to both compilers:
//
//     asm { GetRSP:: ISA arm64; mov x0, sp; ret }
//
// The block's body is RAW TEXT in the syntax that arm's GNU `as` reads (`#4`, `[sp, #8]`,
// `qword ptr [rax+8]` are operands, never HolyC tokens). ISA-NEUTRAL: this file does lines,
// `//` comments, `;` between statements, block-local `name:` labels, `.`-relative targets and
// relaxation passes until every label is stable; the arm's BSAAsmStmt (BackStk_<isa>.HC)
// encodes ONE statement. An unknown mnemonic or operand is an ERROR, never a drop.
//
// WHAT A BLOCK IS. Exactly the host's form: a labelled top-level block defines the function
// `Name`. A prototype already in the table (`extern I64 Add2(I64 a,I64 b);`) is taken over, so
// the body may read arguments where that arm's host-compiled code receives them; otherwise
// `Name` is `I64 Name()`. An unlabelled block, a block inside a function, and a block without
// `ISA <this arm>;` are refused by name: before this file the stk arms parsed every asm{} as
// RISC-V and RAN it (a fault on arm64, measured 2026-11-30). In a Cmp the function is the module's
// (StkAsmPlace), and a TempleOS x86 block is dropped before it gets here (Asm.HC PrsAsmBlkDrop).
//
// Include it from the arm's BackStk_<isa>.HC (before that arm's BSAAsmStmt); the block driver
// at the bottom is reached from Compiler/Asm.HC's PrsAsmBlk through CMP_STK_ASM (StkRegs.HH).
#define AT_MAX_ITEMS	512
#define AT_MAX_LABELS	128
#define AT_MAX_PASSES	16
#define AT_STMT_MAX	32
#define AT_TEXT_MAX	16384
class CAsmTextItem
{
  U8 *stmt;
  //NULL: a label definition
  I64 label, line, size;
};

class CAsmTextLabel
{
  U8 *name;
  I64 addr;
  I64 placed;
};

class CAsmText
{
  CAsmTextItem items[AT_MAX_ITEMS];
  I64 n_items;
  CAsmTextLabel labels[AT_MAX_LABELS];
  I64 n_labels;
  I64 pc;
  U8 err[256];
};

I64 AsmTextLower(I64 c)
{
  if (c >= 'A' && c <= 'Z')
    return c + ('a' - 'A');
  return c;
}

Bool AsmTextEq(U8 *a, U8 *b)
{
  //Case-insensitive equality.
  while (*a && *b) {
    if (AsmTextLower (*a) != AsmTextLower (*b))
      return FALSE;
    a++;
    b++;
  }
  return !*a && !*b;
}

Bool AsmTextNEq(U8 *a, U8 *b, I64 n)
{
  //Case-insensitive: the first n characters of a are b's.
  I64 i;
  for (i = 0; i < n; i++) {
    if (!a[i] || AsmTextLower(a[i]) != AsmTextLower(b[i]))
      return FALSE;
  }
  return TRUE;
}

U8 *AsmTextTrim(U8 *s)
{
  //In place: skip leading blanks, cut trailing ones.
  U8 *e;
  while (*s == ' ' || *s == '\t')
    s++;
  e = s + StrLen(s);
  while (e > s && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\r')) {
    e--;
    *e = 0;
  }
  return s;
}

I64 AsmTextPc(CAsmText *a)
{
  return a->pc;
}

Bool AsmTextDigit(I64 c, I64 base, I64 *d)
{
  I64 v;
  if (c >= '0' && c <= '9')
    v = c - '0';
  else if (c >= 'a' && c <= 'f')
    v = c - 'a' + 10;
  else if (c >= 'A' && c <= 'F')
    v = c - 'A' + 10;
  else
    return FALSE;
  if (v >= base)
    return FALSE;
  *d = v;
  return TRUE;
}

Bool AsmTextNum(U8 *s, I64 *v)
{
  //A literal integer, as GNU as reads one: decimal, 0x hex, a leading 0 is octal, an optional
  //leading - or +. TRUE only if ALL of s is one (trailing blanks allowed).
  Bool neg = FALSE;
  I64 base = 10, u = 0, d, n = 0;
  while (*s == ' ')
    s++;
  if (*s == '-' || *s == '+') {
    neg = *s == '-';
    s++;
    while (*s == ' ')
      s++;
  }
  if (*s < '0' || *s > '9')
    return FALSE;
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
    base = 16;
    s += 2;
  } else if (s[0] == '0' && s[1])
    base = 8;
  while (AsmTextDigit (*s, base, &d)) {
    u = u *base + d;
    s++;
    n++;
  }
  if (!n)
    return FALSE;
  while (*s == ' ')
    s++;
  if (*s)
    return FALSE;
  if (neg)
    *v = -u;
  else
    *v = u;
  return TRUE;
}

I64 AsmTextSplit(U8 *s, U8 **mn, U8 **ops, I64 max)
{
  //Split s IN PLACE into a mnemonic and comma-separated operands; commas inside [] () {} do not
  //split. Returns the operand count, or -1 if more than max.
  I64 n = 0, depth = 0;
  U8 *start;
  Bool last;
  s = AsmTextTrim(s);
  *mn = s;
  while (*s && *s != ' ' && *s != '\t')
    s++;
  if (!*s)
    return 0;
  *s = 0;
  s = AsmTextTrim(s + 1);
  if (!*s)
    return 0;
  start = s;
  while (TRUE) {
    if (*s == '[' || *s == '(' || *s == '{')
      depth++;
    else if (*s == ']' || *s == ')' || *s == '}')
      depth--;
    if (!*s || (*s == ',' && !depth)) {
      last = !*s;
      *s = 0;
      if (n >= max)
        return -1;
      ops[n++] = AsmTextTrim(start);
      if (last)
        break;
      start = s + 1;
    }
    s++;
  }
  return n;
}

I64 AsmTextLabelFind(CAsmText *a, U8 *name)
{
  I64 i;
  for (i = 0; i < a->n_labels; i++)
    if (!StrCmp(a->labels[i].name, name))
      return i;
  return -1;
}

Bool AsmTextTarget(CAsmText *a, U8 *expr, I64 *addr)
{
  //A branch/address target: a block label, `.`, `. + N`, `. - N`, `label + N`. TRUE with the
  //block-relative address; FALSE with a->err set.
  U8 buf[128];
  U8 *s;
  U8 *op = NULL;
  U8 *q;
  I64 off = 0, base, k;
  if (StrLen(expr) >= 127) {
    StrPrint(a->err, "target too long");
    return FALSE;
  }
  StrCpy(buf, expr);
  s = AsmTextTrim(buf);
  for (q = s + 1; *q; q++)
    if (*q == '+' || *q == '-') {
      op = q;
      break;
    }
  if (op) {
    if (!AsmTextNum(op + 1, &off)) {
      StrPrint(a->err, "bad offset in target '%s'", expr);
      return FALSE;
    }
    if (*op == '-')
      off = -off;
    *op = 0;
    s = AsmTextTrim(s);
  }
  if (!StrCmp(s, "."))
    base = a->pc;
  else {
    k = AsmTextLabelFind(a, s);
    if (k < 0) {
      StrPrint(a->err, "target '%s' is not a label in this block -- a branch reaches only labels of its own block", s);
      return FALSE;
    }
    //Not yet placed this pass (a forward reference on the first pass): guess the current pc,
    //which picks the short form, and the next pass corrects it.
    if (a->labels[k].placed)
      base = a->labels[k].addr;
    else
      base = a->pc;
  }
  *addr = base + off;
  return TRUE;
}

Bool AsmTextIsIdent(U8 *s, U8 *e)
{
  I64 c;
  if (s >= e)
    return FALSE;
  c = *s;
  if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '.'))
    return FALSE;
  for (; s < e; s++) {
    c = *s;
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '$'))
      return FALSE;
  }
  return TRUE;
}

U8 *AsmTextChr(U8 *s, I64 ch)
{
  while (*s) {
    if (*s == ch)
      return s;
    s++;
  }
  return NULL;
}
extern I64 BSAAsmStmt(CAsmText *a, U8 *stmt, U8 *out);
extern U0 BSACodeDone(U8 *buf, I64 size);
U0 AsmTextFree(CAsmText *a)
{
  I64 i;
  for (i = 0; i < a->n_items; i++)
    Free(a->items[i].stmt);
  for (i = 0; i < a->n_labels; i++)
    Free(a->labels[i].name);
  Free(a);
}

U8 *AsmTextBlock(U8 *text, I64 line0, I64 *_n, U8 *err)
{
  //Assemble a block's raw body. Returns a MAlloc'd buffer with *_n bytes, or NULL with err
  //(256 bytes) naming the statement.
  CAsmText *a = CAlloc(sizeof(CAsmText));
  CAsmTextItem *it;
  CAsmTextLabel *lb;
  U8 *p = text;
  U8 *e;
  U8 *ln;
  U8 *st;
  U8 *semi;
  U8 *s;
  U8 *c;
  U8 *colon;
  U8 *buf = NULL;
  U8 stb[256];
  I64 line = line0, len, pass, total, i, k;
  Bool moved;
  *_n = 0;
  *err = 0;
  //1. Lines -> items. `//` ends a line; `;` separates statements; `name:` defines a label.
  while (*p) {
    e = AsmTextChr(p, '\n');
    if (e)
      len = e - p;
    else
      len = StrLen(p);
    ln = MAlloc(len + 1);
    MemCpy(ln, p, len);
    ln[len] = 0;
    p += len;
    if (e)
      p++;
    c = StrFind("//", ln);
    if (c)
      *c = 0;
    st = ln;
    while (st) {
      semi = AsmTextChr(st, ';');
      if (semi)
        *semi = 0;
      s = AsmTextTrim(st);
      if (semi)
        st = semi + 1;
      else
        st = NULL;
      //leading labels, `name:` but not `name::`
      while (TRUE) {
        colon = AsmTextChr(s, ':');
        if (!colon || colon[1] == ':' || !AsmTextIsIdent(s, colon))
          break;
        *colon = 0;
        if (AsmTextLabelFind(a, s) >= 0) {
          StrPrint(err, "line %d: label '%s' defined twice", line, s);
          Free(ln);
          AsmTextFree(a);
          return NULL;
        }
        if (a->n_labels >= AT_MAX_LABELS || a->n_items >= AT_MAX_ITEMS) {
          StrPrint(err, "block too large");
          Free(ln);
          AsmTextFree(a);
          return NULL;
        }
        a->labels[a->n_labels].name = StrNew(s);
        it = &a->items[a->n_items++];
        it->stmt = NULL;
        it->label = a->n_labels++;
        it->line = line;
        it->size = 0;
        s = AsmTextTrim(colon + 1);
      }
      if (*s) {
        if (a->n_items >= AT_MAX_ITEMS) {
          StrPrint(err, "block too large");
          Free(ln);
          AsmTextFree(a);
          return NULL;
        }
        it = &a->items[a->n_items++];
        it->stmt = StrNew(s);
        it->label = -1;
        it->line = line;
        it->size = -1;
      }
    }
    Free(ln);
    line++;
  }
  //2. Passes until no label moves. Sizes may change between passes (a branch that no longer
  //reaches grows), which moves later labels, which is why one pass is not enough.
  for (pass = 0; pass < AT_MAX_PASSES; pass++) {
    moved = FALSE;
    total = 0;
    for (i = 0; i < a->n_items; i++)
      if (a->items[i].size > 0)
        total += a->items[i].size;
    Free(buf);
    buf = MAlloc(total + AT_STMT_MAX *a->n_items + 1);
    a->pc = 0;
    for (i = 0; i < a->n_items; i++) {
      it = &a->items[i];
      if (it->label >= 0) {
        lb = &a->labels[it->label];
        if (!lb->placed || lb->addr != a->pc)
          moved = TRUE;
        lb->addr = a->pc;
        lb->placed = TRUE;
      } else {
        if (StrLen(it->stmt) >= 255) {
          StrPrint(err, "line %d: statement too long", it->line);
          Free(buf);
          AsmTextFree(a);
          return NULL;
        }
        StrCpy(stb, it->stmt);
        a->err[0] = 0;
        k = BSAAsmStmt(a, stb, buf + a->pc);
        if (k <= 0 || k > AT_STMT_MAX) {
          if (a->err[0])
            StrPrint(err, "line %d: '%s': %s", it->line, it->stmt, a->err);
          else
            StrPrint(err, "line %d: '%s': the assembler produced no bytes", it->line, it->stmt);
          Free(buf);
          AsmTextFree(a);
          return NULL;
        }
        if (k != it->size)
          moved = TRUE;
        it->size = k;
        a->pc += k;
      }
    }
    if (!moved) {
      if (!a->pc) {
        StrPrint(err, "the block holds no instruction");
        Free(buf);
        AsmTextFree(a);
        return NULL;
      }
      *_n = a->pc;
      AsmTextFree(a);
      return buf;
    }
  }
  StrPrint(err, "label addresses did not settle in %d passes", AT_MAX_PASSES);
  Free(buf);
  AsmTextFree(a);
  return NULL;
}

CHashFun *StkAsmFunNew(U8 *name)
{
  //`I64 Name()`, for a block with no prototype. The caller adds it to its table.
  CHashFun *f = PrsFunNew;
  f->used_reg_mask = REGG_CLOBBERED + REGG_SAVED + REGG_STK_TMP;
  f->clobbered_reg_mask = REGG_CLOBBERED + REGG_STK_TMP;
  f->str = StrNew(name);
  f->return_class = cmp.internal_types[RT_I64];
  return f;
}

U0 StkAsmExcept(CCmpCtrl *cc, U8 *what)
{
  //Every refusal names the arm and the form that IS accepted.
  U8 msg[320];
  StrPrint(msg, "asm{} on %s: %s -- write `asm { Name:: ISA %s; <%s text> }` at top level, at ", BS_ARCH, what, BS_ARCH, BS_ARCH);
  LexExcept(cc, msg);
}

Bool StkAsmAot()
{
  //Can this arm write an AOT module (BackStk.HC)?
#ifdef BS_AOT
  return TRUE;
#else
  return FALSE;
#endif
}

U0 StkAsmPlace(CCmpCtrl *cc, U8 *name, U8 *code, I64 n)
{
  //A Cmp: the block goes into the module, as a function's code does (PrsFun), and Name is a function
  //of this project: called PC-relative, exported for Load. A block has no address in it (a target is
  //a label of its own), so it needs no patch record.
  CAOTCtrl *aotc = cc->aotc;
  CHashFun *f = HashSingleTableFind(name, cc->htc.glbl_hash_table, HTT_FUN);
  I64 i;
  if (f) {
    if (f->type & HTF_IMPORT)
      LexExcept(cc, "attempt to define import at ");
    if (!Bt(&f->flags, Cf_EXTERN) && !Bt(&f->flags, Ff_INTERNAL))
      LexExcept(cc, "Redefinition at ");
    Btr(&f->flags, Ff_INTERNAL); //An _intern with a body is a real call from here on, see PrsFun().
  } else {
    f = StkAsmFunNew(name);
    //The module's own table: a top-level block in a Cmp has no CmpJoin, so no table, of its own.
    HashAdd(f, cc->htc.glbl_hash_table);
  }
  AOTCodeAlign(cc);
  f->exe_addr = aotc->rip;
  for (i = 0; i < n; i++)
    AOTStoreCodeU8(cc, code[i]);
  AOTCodeAlign(cc);
  LBtr(&f->flags, Cf_EXTERN);
  f->type |= HTF_PUBLIC | HTF_EXPORT | HTF_RESOLVE;
  f->use_cnt = 0;
  HashSrcFileSet(cc, f);
}

U0 StkAsmBlk(CCmpCtrl *cc, I64 cmp_flags)
{
  //PrsAsmBlk on a BackStk arm: `{ Name:: ISA <arm>; <text> }`. Leaves cc->token on the
  //closing '}', as PrsAsmBlk does.
  U8 name[64];
  U8 isa[32];
  U8 err[256];
  U8 *text;
  U8 *code;
  U8 *mem;
  I64 ch, k, depth = 0, line0, n;
  CHashFun *f;
  if (cmp_flags & CMPF_ONE_ASM_INS)
    StkAsmExcept(cc, "an asm instruction outside asm{}");
  if (cc->htc.fun || cc->htc.local_var_lst)
    StkAsmExcept(cc, "a block inside a function has no guest assembler");
  if (cc->flags & CCF_AOT_COMPILE && !StkAsmAot)
    StkAsmExcept(cc, "this arm writes no AOT module");
  if (cc->token != '{')
    LexExcept(cc, "Expecting '{' at ");
  Lex(cc);
  if (cc->token != TK_IDENT || !cc->cur_str || StrLen(cc->cur_str) >= 64)
    StkAsmExcept(cc, "the block must start `Name::`");
  StrCpy(name, cc->cur_str);
  if (Lex(cc) != TK_DBL_COLON)
    StkAsmExcept(cc, "the block must start `Name::`");
  if (Lex(cc) != TK_IDENT || !cc->cur_str || StrCmp(cc->cur_str, "ISA"))
    StkAsmExcept(cc, "`ISA` must follow `Name::` (RISC-V text is not assembled here)");
  //From here the text is read raw: `x86-64` is not an identifier, and the body is not HolyC.
  k = 0;
  ch = LexGetChar(cc);
  while (ch == ' ' || ch == '\t')
    ch = LexGetChar(cc);
  while (ch && ch != ';' && ch != '\n' && ch != ' ' && ch != '\t' && ch != '}' && k < 31) {
    isa[k++] = ch;
    ch = LexGetChar(cc);
  }
  isa[k] = 0;
  while (ch == ' ' || ch == '\t')
    ch = LexGetChar(cc);
  if (ch != ';' || !k)
    StkAsmExcept(cc, "expected `ISA <arm>;`");
  if (StrCmp(isa, BS_ARCH)) {
    Print("asm{} ISA: %s is %s code, and this compiler emits %s\n", name, isa, BS_ARCH);
    StkAsmExcept(cc, "the block names another ISA");
  }
  line0 = cc->lex_include_stk->line_num;
  text = MAlloc(AT_TEXT_MAX);
  k = 0;
  while (TRUE) {
    ch = LexGetChar(cc);
    if (!ch) {
      Free(text);
      StkAsmExcept(cc, "no closing '}'");
    }
    if (ch == '{')
      depth++;
    else if (ch == '}') {
      if (!depth)
        break;
      depth--;
    }
    if (k >= AT_TEXT_MAX - 1) {
      Free(text);
      StkAsmExcept(cc, "the block is longer than 16 KiB");
    }
    text[k++] = ch;
  }
  text[k] = 0;
  cc->token = '}';
  code = AsmTextBlock(text, line0, &n, err);
  Free(text);
  if (!code) {
    Print("asm{} ISA %s: %s: %s\n", BS_ARCH, name, err);
    StkAsmExcept(cc, "the block did not assemble");
  }
  if (cc->flags & CCF_AOT_COMPILE) {
    StkAsmPlace(cc, name, code, n);
    Free(code);
    return;
  }
  mem = MAlloc(n, Fs->code_heap);
  MemCpy(mem, code, n);
  Free(code);
  BSACodeDone(mem, n);
  //A prototype already in the table (an extern) is taken over: its parameters stay.
  f = HashFind(name, cc->htc.glbl_hash_table, HTT_FUN);
  if (!f || !Bt(&f->flags, Cf_EXTERN)) {
    f = StkAsmFunNew(name);
    //Not cc->htc.glbl_hash_table: CmpJoin gave this block a table of its own, freed with it
    //(measured: `Fa;` was an undefined identifier on the next line). Its next is the table
    //the block was entered from.
    HashAdd(f, cc->htc.glbl_hash_table->next);
  }
  f->exe_addr = mem;
  LBtr(&f->flags, Cf_EXTERN);
  f->type |= HTF_PUBLIC;
  f->use_cnt = 0;
}
