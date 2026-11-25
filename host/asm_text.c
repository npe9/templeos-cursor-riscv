/* host/asm_text.c -- see asm_text.h. */
#include "asm_text.h"
#include "backend/target_backend.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { AT_MAX_ITEMS = 1024, AT_MAX_LABELS = 128, AT_MAX_PASSES = 16, AT_STMT_MAX = 32 };

typedef struct { char *name; I64 addr; int placed; } AtLabel;
typedef struct { char *stmt; int label; I64 line; int size; } AtItem;   /* label >= 0: a definition */

struct AsmText {
  AtItem  items[AT_MAX_ITEMS];
  int     n_items;
  AtLabel labels[AT_MAX_LABELS];
  int     n_labels;
  I64     pc;
};

int AsmTextEq(const char *a, const char *b) {
  for (; *a && *b; a++, b++)
    if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
  return !*a && !*b;
}

static char *AtTrim(char *s) {
  while (*s == ' ' || *s == '\t') s++;
  char *e = s + strlen(s);
  while (e > s && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\r')) *--e = 0;
  return s;
}

I64 AsmTextPc(const AsmText *a) { return a->pc; }

int AsmTextNum(const char *s, I64 *v) {
  int neg = 0;
  while (*s == ' ') s++;
  if (*s == '-' || *s == '+') { neg = *s == '-'; s++; while (*s == ' ') s++; }
  if (!isdigit((unsigned char)*s)) return 0;
  char *end;
  unsigned long long u = strtoull(s, &end, 0);
  while (*end == ' ') end++;
  if (*end) return 0;
  *v = neg ? -(I64)u : (I64)u;
  return 1;
}

int AsmTextSplit(char *s, char **mn, char **ops, int max) {
  s = AtTrim(s);
  *mn = s;
  while (*s && *s != ' ' && *s != '\t') s++;
  if (!*s) return 0;
  *s++ = 0;
  s = AtTrim(s);
  if (!*s) return 0;
  int n = 0, depth = 0;
  char *start = s;
  for (;; s++) {
    if (*s == '[' || *s == '(' || *s == '{') depth++;
    else if (*s == ']' || *s == ')' || *s == '}') depth--;
    if (!*s || (*s == ',' && depth == 0)) {
      int last = !*s;
      *s = 0;
      if (n >= max) return -1;
      ops[n++] = AtTrim(start);
      if (last) break;
      start = s + 1;
    }
  }
  return n;
}

static int AtLabelFind(AsmText *a, const char *name) {
  for (int i = 0; i < a->n_labels; i++)
    if (!strcmp(a->labels[i].name, name)) return i;
  return -1;
}

int AsmTextTarget(AsmText *a, const char *expr, I64 *addr, char *err, int errcap) {
  char buf[128];
  snprintf(buf, sizeof buf, "%s", expr);
  char *s = AtTrim(buf), *op = NULL;
  /* base [+|- offset]: the operator is the first + or - after the base */
  for (char *q = s + 1; *q; q++)
    if (*q == '+' || *q == '-') { op = q; break; }
  I64 off = 0;
  if (op) {
    if (!AsmTextNum(op + 1, &off)) { snprintf(err, errcap, "bad offset in target '%s'", expr); return -1; }
    if (*op == '-') off = -off;
    *op = 0;
    s = AtTrim(s);
  }
  I64 base;
  if (!strcmp(s, ".")) base = a->pc;
  else {
    int k = AtLabelFind(a, s);
    if (k < 0) {
      snprintf(err, errcap, "target '%s' is not a label in this block -- a branch reaches only "
               "labels of its own block", s);
      return -1;
    }
    /* Not yet placed this pass (a forward reference on the first pass): guess the current pc,
     * which picks the short form, and the next pass corrects it. */
    base = a->labels[k].placed ? a->labels[k].addr : a->pc;
  }
  *addr = base + off;
  return 0;
}

static int AtIsIdent(const char *s, const char *e) {
  if (s >= e || !(isalpha((unsigned char)*s) || *s == '_' || *s == '.')) return 0;
  for (; s < e; s++)
    if (!(isalnum((unsigned char)*s) || *s == '_' || *s == '.' || *s == '$')) return 0;
  return 1;
}

static void AtFree(AsmText *a) {
  for (int i = 0; i < a->n_items; i++) free(a->items[i].stmt);
  for (int i = 0; i < a->n_labels; i++) free(a->labels[i].name);
  free(a);
}

int AsmTextBlock(const TargetBackend *be, const char *text, I64 line0, U8 **out, I64 *n,
                 char *err, int errcap) {
  *out = NULL; *n = 0;
  if (!be->asm_stmt) {
    snprintf(err, errcap, "--target %s has no text assembler (asm{} ISA blocks need one)", be->name);
    return -1;
  }
  AsmText *a = calloc(1, sizeof *a);
  if (!a) { snprintf(err, errcap, "out of memory"); return -1; }
  /* 1. Lines -> items. `//` ends a line; `;` separates statements; `name:` defines a label. */
  I64 line = line0;
  for (const char *p = text; *p; line++) {
    const char *e = strchr(p, '\n');
    size_t len = e ? (size_t)(e - p) : strlen(p);
    char *ln = malloc(len + 1);
    memcpy(ln, p, len); ln[len] = 0;
    p += len + (e ? 1 : 0);
    char *c = strstr(ln, "//");
    if (c) *c = 0;
    for (char *st = ln; st; ) {
      char *semi = strchr(st, ';');
      if (semi) *semi = 0;
      char *s = AtTrim(st);
      st = semi ? semi + 1 : NULL;
      /* leading labels, `name:` but not `name::` */
      for (;;) {
        char *colon = strchr(s, ':');
        if (!colon || colon[1] == ':' || !AtIsIdent(s, colon)) break;
        *colon = 0;
        if (AtLabelFind(a, s) >= 0) {
          snprintf(err, errcap, "line %lld: label '%s' defined twice", (long long)line, s);
          free(ln); AtFree(a); return -1;
        }
        if (a->n_labels >= AT_MAX_LABELS || a->n_items >= AT_MAX_ITEMS) {
          snprintf(err, errcap, "block too large"); free(ln); AtFree(a); return -1;
        }
        a->labels[a->n_labels].name = strdup(s);
        a->items[a->n_items++] = (AtItem){ NULL, a->n_labels++, line, 0 };
        s = AtTrim(colon + 1);
      }
      if (!*s) continue;
      if (a->n_items >= AT_MAX_ITEMS) { snprintf(err, errcap, "block too large"); free(ln); AtFree(a); return -1; }
      a->items[a->n_items++] = (AtItem){ strdup(s), -1, line, -1 };
    }
    free(ln);
  }
  /* 2. Passes until no label moves. Sizes may change between passes (a branch that no longer
   * reaches grows), which moves later labels, which is why one pass is not enough. */
  U8 *buf = NULL;
  for (int pass = 0; pass < AT_MAX_PASSES; pass++) {
    int moved = 0;
    I64 total = 0;
    for (int i = 0; i < a->n_items; i++) if (a->items[i].size > 0) total += a->items[i].size;
    free(buf);
    buf = malloc((size_t)(total + AT_STMT_MAX * a->n_items + 1));
    a->pc = 0;
    for (int i = 0; i < a->n_items; i++) {
      AtItem *it = &a->items[i];
      if (it->label >= 0) {
        AtLabel *L = &a->labels[it->label];
        if (!L->placed || L->addr != a->pc) moved = 1;
        L->addr = a->pc; L->placed = 1;
        continue;
      }
      char st[256], why[200];
      snprintf(st, sizeof st, "%s", it->stmt);
      why[0] = 0;
      int k = be->asm_stmt(a, st, buf + a->pc, why, sizeof why);
      if (k <= 0 || k > AT_STMT_MAX) {
        snprintf(err, errcap, "line %lld: '%s': %s", (long long)it->line, it->stmt,
                 why[0] ? why : "the assembler produced no bytes");
        free(buf); AtFree(a); return -1;
      }
      if (k != it->size) moved = 1;
      it->size = k;
      a->pc += k;
    }
    if (!moved) {
      if (a->pc == 0) { snprintf(err, errcap, "the block holds no instruction"); free(buf); AtFree(a); return -1; }
      *out = buf; *n = a->pc;
      AtFree(a);
      return 0;
    }
  }
  snprintf(err, errcap, "label addresses did not settle in %d passes", AT_MAX_PASSES);
  free(buf); AtFree(a);
  return -1;
}
