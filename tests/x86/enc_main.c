/* tests/x86/enc_main.c — CLI driver for host/backend/x86/x86_enc.c.
 *
 * Reads one Intel-syntax instruction per line on stdin and prints its encoding as hex, so
 * tests/x86/x86_oracle.py can diff it against clang. Deliberately a TEST driver: the real
 * consumer is the TargetBackend vtable (M4c-core), not a text front end. The syntax accepted
 * is the subset clang's `.intel_syntax noprefix` accepts, so one line feeds both.
 *
 *   mov rax, rbx
 *   add qword ptr [rbp - 8], 0x10
 *   lea rax, [rbx + rcx*4 + 16]
 *   #  a comment, echoed back
 *
 * Output: "<hex bytes>\t<line>", or "ERR <reason>\t<line>".
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../host/backend/x86/x86_enc.h"
#include "../../host/backend/x86/x86_asm.h"

static char *trim(char *s)
{
  char *e;
  while (*s == ' ' || *s == '\t') s++;
  e = s + strlen(s);
  while (e > s && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\n' || e[-1] == '\r')) *--e = 0;
  return s;
}

/* OpCodes.DD spells the narrow registers TempleOS' way (R8u8, RSPu8, R8u32); clang's Intel
 * syntax spells them r8b, spl, r8d. The corpus feeds BOTH this driver and clang, so the
 * driver accepts clang's names too. This is a test-harness alias table, not part of the
 * encoder: the generated table keeps the upstream spellings. */
static const struct { const char *clang_name, *table_name; } reg_aliases[] = {
  { "spl", "RSPu8" }, { "bpl", "RBPu8" }, { "sil", "RSIu8" }, { "dil", "RDIu8" },
  { "r8b", "R8u8" },  { "r9b", "R9u8" },  { "r10b", "R10u8" }, { "r11b", "R11u8" },
  { "r12b", "R12u8" },{ "r13b", "R13u8" },{ "r14b", "R14u8" }, { "r15b", "R15u8" },
  { "r8w", "R8u16" }, { "r9w", "R9u16" }, { "r10w", "R10u16" },{ "r11w", "R11u16" },
  { "r12w", "R12u16" },{ "r13w","R13u16" },{ "r14w","R14u16" },{ "r15w", "R15u16" },
  { "r8d", "R8u32" }, { "r9d", "R9u32" }, { "r10d", "R10u32" },{ "r11d", "R11u32" },
  { "r12d", "R12u32" },{ "r13d","R13u32" },{ "r14d","R14u32" },{ "r15d", "R15u32" },
  { NULL, NULL }
};

static const X86Reg *reg_lookup(const char *name)
{
  const X86Reg *r = x86_reg_by_name(name);
  int i;
  if (r) return r;
  for (i = 0; reg_aliases[i].clang_name; i++)
    if (strcasecmp(reg_aliases[i].clang_name, name) == 0)
      return x86_reg_by_name(reg_aliases[i].table_name);
  return NULL;
}

static int parse_num(const char *s, long long *out)
{
  char *end;
  long long v;
  int neg = 0;
  while (*s == ' ') s++;
  if (*s == '-') { neg = 1; s++; }
  else if (*s == '+') s++;
  v = (long long)strtoull(s, &end, 0);
  if (end == s) return 0;
  while (*end == ' ') end++;
  if (*end) return 0;
  *out = neg ? -v : v;
  return 1;
}

/* "[rbx + rcx*4 - 16]" -> base/index/scale/disp */
static int parse_mem(char *s, int width, X86Op *o, char *err, int errcap)
{
  char buf[256], *p;
  int first = 1;
  memset(o, 0, sizeof(*o));
  o->oc = X86O_MEM; o->cls = (uint8_t)width; o->reg = -1; o->index = -1; o->scale = 1;
  if (strlen(s) >= sizeof buf) { snprintf(err, errcap, "mem too long"); return -1; }
  strcpy(buf, s);
  p = buf;
  while (*p) {
    char term[64], *t = term;
    int sign = 1;
    while (*p == ' ') p++;
    if (!first || *p == '+' || *p == '-') {
      if (*p == '-') { sign = -1; p++; }
      else if (*p == '+') p++;
      else if (!first) { snprintf(err, errcap, "expected +/- in mem"); return -1; }
    }
    first = 0;
    while (*p == ' ') p++;
    while (*p && *p != '+' && *p != '-' && t < term + sizeof term - 1) *t++ = *p++;
    *t = 0;
    { char *e = term + strlen(term); while (e > term && e[-1] == ' ') *--e = 0; }
    if (!*term) continue;
    { /* reg, reg*scale, or a number */
      char *star = strchr(term, '*');
      if (star) {
        const X86Reg *r;
        long long sc;
        *star = 0;
        { char *e = star; while (e > term && e[-1] == ' ') *--e = 0; }
        r = reg_lookup(term);
        if (!r || !parse_num(star + 1, &sc)) { snprintf(err, errcap, "bad index term"); return -1; }
        o->index = (int8_t)r->num; o->scale = (uint8_t)sc;
        continue;
      }
      { const X86Reg *r = reg_lookup(term);
        if (r) {
          if (o->reg < 0) o->reg = (int8_t)r->num;
          else if (o->index < 0) { o->index = (int8_t)r->num; o->scale = 1; }
          else { snprintf(err, errcap, "too many regs in mem"); return -1; }
          continue;
        }
      }
      { long long v;
        if (!parse_num(term, &v)) { snprintf(err, errcap, "bad mem term '%s'", term); return -1; }
        o->disp += sign * v; o->have_disp = 1;
      }
    }
  }
  return 0;
}

static int parse_op(char *s, X86Op *o, char *err, int errcap)
{
  static const struct { const char *kw; int bits; } sizes[] = {
    { "byte", 8 }, { "word", 16 }, { "dword", 32 }, { "qword", 64 }, { NULL, 0 }
  };
  int width = 0, i;
  const X86Reg *r;
  long long v;
  char *lb;
  s = trim(s);
  if (!*s) { memset(o, 0, sizeof(*o)); o->oc = X86O_NONE; o->reg = o->index = -1; return 0; }
  for (i = 0; sizes[i].kw; i++) {
    size_t n = strlen(sizes[i].kw);
    if (strncasecmp(s, sizes[i].kw, n) == 0 && (s[n] == ' ' || s[n] == '\t')) {
      width = sizes[i].bits;
      s = trim(s + n);
      if (strncasecmp(s, "ptr", 3) == 0) s = trim(s + 3);
      break;
    }
  }
  if ((lb = strchr(s, '[')) != NULL) {
    char *rb = strrchr(s, ']');
    if (!rb) { snprintf(err, errcap, "unclosed ["); return -1; }
    *rb = 0;
    /* width 0 = unsized, which is what Intel syntax requires for `lea`. */
    return parse_mem(lb + 1, width, o, err, errcap);
  }
  memset(o, 0, sizeof(*o));
  o->reg = o->index = -1; o->scale = 1;
  if ((r = reg_lookup(s)) != NULL) {
    o->oc = X86O_REG; o->cls = r->cls; o->reg = (int8_t)r->num;
    return 0;
  }
  if (parse_num(s, &v)) { o->oc = X86O_IMM; o->disp = v; return 0; }
  snprintf(err, errcap, "unparsed operand '%s'", s);
  return -1;
}

/* --blocks: label/branch/relaxation mode, driving host/backend/x86/x86_asm.c.
 *
 * stdin is a sequence of blocks. `.block <name>` starts one; inside it:
 *   label <id>      bind label <id> here
 *   pad <n>         n bytes of 0x90
 *   br <mn> <id>    a branch to label <id>, size chosen by relaxation
 *   <instruction>   anything parse_op understands
 * Output per block: "BLOCK <name> passes=<n>\t<hex bytes>", or "BLOCK <name> ERR <reason>".
 */
static int run_blocks(void)
{
  char line[512], name[128] = "";
  X86Asm asm_;
  int open_ = 0, rc = 0;
  uint8_t out[X86_ASM_MAX_BYTES];

  while (fgets(line, sizeof line, stdin)) {
    char *s = trim(line);
    int bad = 0;
    if (!*s || *s == '#') continue;
    if (strncmp(s, ".block", 6) == 0) {
      if (open_) { fprintf(stderr, "enc_main: .block inside a block\n"); return 1; }
      snprintf(name, sizeof name, "%s", trim(s + 6));
      x86_asm_init(&asm_, 64);
      open_ = 1;
      continue;
    }
    if (strncmp(s, ".end", 4) == 0) {
      int n, passes = 0, i;
      if (!open_) { fprintf(stderr, "enc_main: .end without .block\n"); return 1; }
      n = x86_asm_finish(&asm_, out, (int)sizeof out, &passes);
      if (n < 0) { printf("BLOCK %s ERR %s\n", name, asm_.err); rc = 1; }
      else {
        printf("BLOCK %s passes=%d\t", name, passes);
        for (i = 0; i < n; i++) printf("%s%02x", i ? " " : "", out[i]);
        printf("\n");
        /* The map is what makes the block leg checkable WITHOUT comparing to clang.
         * Comparing bytes cannot work: clang defers a forward local branch to a
         * relocation (`0f 84 00 00 00 00`), and once the two pick different branch
         * widths the layouts diverge, so no text comparison aligns either. Instead the
         * oracle disassembles OUR bytes and asserts each branch decodes to the address
         * its label actually landed at, plus that one class narrower would not reach. */
        for (i = 0; i < asm_.n_frag; i++) {
          const RelaxFrag *f = &asm_.frags[i];
          if (f->type == RELAX_LABEL)
            printf("MAP %s label %ld %ld\n", name, (long)f->label_id, (long)f->offset);
          else if (f->type == RELAX_BRANCH) {
            const X86BranchKind *k = &asm_.kinds[f->kind];
            printf("MAP %s branch %ld %ld %s %d %d %d\n", name, (long)f->offset,
                   (long)f->label_id, k->mn, (int)f->size_class,
                   k->size[f->size_class],
                   f->size_class ? k->size[f->size_class - 1] : -1);
          }
        }
      }
      open_ = 0;
      continue;
    }
    if (!open_) { fprintf(stderr, "enc_main: '%s' outside a block\n", s); return 1; }
    if (strncmp(s, "label ", 6) == 0) {
      bad = x86_asm_label(&asm_, (int32_t)atoi(trim(s + 6))) < 0;
    } else if (strncmp(s, "pad ", 4) == 0) {
      int k = atoi(trim(s + 4));
      uint8_t nops[4096];
      if (k < 0 || k > (int)sizeof nops) { fprintf(stderr, "enc_main: pad %d\n", k); return 1; }
      memset(nops, 0x90, (size_t)k);
      bad = x86_asm_bytes(&asm_, nops, k) < 0;
    } else if (strncmp(s, "br ", 3) == 0) {
      char mn[32];
      char *q = trim(s + 3), *sp;
      snprintf(mn, sizeof mn, "%s", q);
      sp = strchr(mn, ' ');
      if (!sp) { fprintf(stderr, "enc_main: br needs <mn> <id>\n"); return 1; }
      *sp = 0;
      bad = x86_asm_branch(&asm_, mn, (int32_t)atoi(trim(sp + 1))) < 0;
    } else {
      char err[160], *mn = s, *comma;
      X86Op o1, o2;
      while (*s && *s != ' ' && *s != '\t') s++;
      if (*s) *s++ = 0;
      s = trim(s);
      comma = strchr(s, ',');
      if (comma) *comma++ = 0; else comma = (char *)"";
      if (parse_op(s, &o1, err, sizeof err) < 0 || parse_op(comma, &o2, err, sizeof err) < 0) {
        printf("BLOCK %s ERR %s\n", name, err); return 1;
      }
      bad = x86_asm_insn(&asm_, mn, &o1, &o2) < 0;
    }
    if (bad) { printf("BLOCK %s ERR %s\n", name, asm_.err); return 1; }
  }
  if (open_) { fprintf(stderr, "enc_main: unterminated .block %s\n", name); return 1; }
  return rc;
}

int main(int argc, char **argv)
{
  char line[512];
  int mode = 64, rc = 0;
  if (argc > 1 && strcmp(argv[1], "--counts") == 0) {
    int m, f, r, a;
    x86_table_counts(&m, &f, &r, &a);
    printf("mnemonics=%d forms=%d regs=%d aliases=%d\n", m, f, r, a);
    return 0;
  }
  if (argc > 1 && strcmp(argv[1], "--blocks") == 0) return run_blocks();
  if (argc > 2 && strcmp(argv[1], "--mode") == 0) mode = atoi(argv[2]);
  while (fgets(line, sizeof line, stdin)) {
    char orig[512], err[160], *s, *comma, *mn;
    X86Op o1, o2;
    uint8_t out[32];
    int n, i;
    strncpy(orig, line, sizeof orig - 1); orig[sizeof orig - 1] = 0;
    { char *e = orig + strlen(orig); while (e > orig && (e[-1] == '\n' || e[-1] == '\r')) *--e = 0; }
    s = trim(line);
    if (!*s || *s == '#') { printf("%s\n", orig); continue; }
    mn = s;
    while (*s && *s != ' ' && *s != '\t') s++;
    if (*s) *s++ = 0;
    s = trim(s);
    comma = strchr(s, ',');
    if (comma) *comma++ = 0; else comma = (char *)"";
    if (parse_op(s, &o1, err, sizeof err) < 0 ||
        parse_op(comma, &o2, err, sizeof err) < 0) {
      printf("ERR %s\t%s\n", err, orig); rc = 1; continue;
    }
    n = x86_encode(out, mn, &o1, &o2, mode, err, sizeof err);
    if (n < 0) { printf("ERR %s\t%s\n", err, orig); rc = 1; continue; }
    for (i = 0; i < n; i++) printf("%s%02x", i ? " " : "", out[i]);
    printf("\t%s\n", orig);
  }
  return rc;
}
