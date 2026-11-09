/* host/backend/x86/x86_asm.c — see x86_asm.h. */
#include "x86_asm.h"
#include <stdio.h>
#include <string.h>

/* relax.c's RelaxArch callbacks take no context pointer, so the instance in flight has to be
 * reachable from file scope for the duration of relax_run(). That is exactly the shape of
 * global codegen state that milestone M4d (the `Em` context) exists to remove, and it is
 * noted here rather than hidden: it is set and cleared inside x86_asm_finish(), so it never
 * outlives one call, but two threads relaxing at once would collide. When M4d lands, this
 * becomes a field of `Em` and RelaxArch grows a void* — do not build on it meanwhile. */
static const X86Asm *g_relaxing;

static int ci_eq2(const char *a, const char *b)
{
  for (; *a && *b; a++, b++) {
    int ca = (*a >= 'a' && *a <= 'z') ? *a - 32 : *a;
    int cb = (*b >= 'a' && *b <= 'z') ? *b - 32 : *b;
    if (ca != cb) return 0;
  }
  return !*a && !*b;
}

void x86_asm_init(X86Asm *a, int mode)
{
  memset(a, 0, sizeof(*a));
  a->mode = mode ? mode : 64;
}

static int fail(X86Asm *a, const char *fmt, const char *s, long v)
{
  snprintf(a->err, sizeof a->err, fmt, s, v);
  return -1;
}

int x86_asm_bytes(X86Asm *a, const uint8_t *p, int n)
{
  RelaxFrag *f;
  if (n <= 0) return 0;
  if (a->n_frag >= X86_ASM_MAX_FRAGS) return fail(a, "%s: out of fragments%.0ld", "", 0L);
  if (a->n_code + n > X86_ASM_MAX_BYTES) return fail(a, "%s: out of code space%.0ld", "", 0L);
  a->frag_code_off[a->n_frag] = a->n_code;
  f = &a->frags[a->n_frag++];
  f->type = RELAX_FIXED;
  f->fixed_len = n;
  memcpy(a->code + a->n_code, p, (size_t)n);
  a->n_code += n;
  return 0;
}

int x86_asm_insn(X86Asm *a, const char *mn, const X86Op *o1, const X86Op *o2)
{
  uint8_t tmp[32];
  char err[160];
  int n = x86_encode(tmp, mn, o1, o2, a->mode, err, sizeof err);
  if (n < 0) { snprintf(a->err, sizeof a->err, "%s: %s", mn, err); return -1; }
  return x86_asm_bytes(a, tmp, n);
}

int x86_asm_label(X86Asm *a, int32_t id)
{
  RelaxFrag *f;
  int i;
  for (i = 0; i < a->n_frag; i++)
    if (a->frags[i].type == RELAX_LABEL && a->frags[i].label_id == id)
      return fail(a, "%s: label %ld bound twice", "", (long)id);
  if (a->n_frag >= X86_ASM_MAX_FRAGS) return fail(a, "%s: out of fragments%.0ld", "", 0L);
  a->frag_code_off[a->n_frag] = -1;
  f = &a->frags[a->n_frag++];
  f->type = RELAX_LABEL;
  f->label_id = id;
  return 0;
}

/* Build (or find) the branch family for `mn`: its REL forms, smallest encoding first.
 *
 * The classes come from the generated table, so the table decides how many a mnemonic has.
 * REL16 forms are skipped in 64-bit mode: they carry IEF_OP_SIZE16, i.e. a 0x66 prefix, and a
 * 16-bit instruction pointer is not a thing we want to reach a label with here. */
static int kind_for(X86Asm *a, const char *mn)
{
  int i, k, cnt;
  int sizes[4], relb[4];

  for (i = 0; i < a->n_kind; i++)
    if (ci_eq2(a->kinds[i].mn, mn)) return i;
  if (a->n_kind >= X86_ASM_MAX_KINDS) { fail(a, "%s: out of branch kinds%.0ld", mn, 0L); return -1; }

  cnt = x86_rel_classes(mn, a->mode, sizes, relb, 4);
  if (cnt < 0) { fail(a, "%s: unknown mnemonic%.0ld", mn, 0L); return -1; }
  if (!cnt) { fail(a, "%s: no REL form in the table%.0ld", mn, 0L); return -1; }

  k = a->n_kind++;
  snprintf(a->kinds[k].mn, sizeof a->kinds[k].mn, "%s", mn);
  a->kinds[k].n_class = (uint8_t)cnt;
  for (i = 0; i < cnt; i++) {
    a->kinds[k].size[i] = sizes[i];
    a->kinds[k].rel_bytes[i] = relb[i];
  }
  return k;
}

int x86_asm_branch(X86Asm *a, const char *mn, int32_t id)
{
  RelaxFrag *f;
  int k = kind_for(a, mn);
  if (k < 0) return -1;
  if (a->n_frag >= X86_ASM_MAX_FRAGS) return fail(a, "%s: out of fragments%.0ld", mn, 0L);
  a->frag_code_off[a->n_frag] = -1;
  f = &a->frags[a->n_frag++];
  f->type = RELAX_BRANCH;
  f->kind = (uint8_t)k;
  f->size_class = 0;
  f->label_id = id;
  return 0;
}

static int rx_branch_size(uint8_t kind, uint8_t cls)
{
  const X86Asm *a = g_relaxing;
  if (!a || kind >= a->n_kind) return 0;
  if (cls >= a->kinds[kind].n_class) cls = (uint8_t)(a->kinds[kind].n_class - 1);
  return a->kinds[kind].size[cls];
}

static uint8_t rx_max_class(uint8_t kind)
{
  const X86Asm *a = g_relaxing;
  if (!a || kind >= a->n_kind) return 0;
  return (uint8_t)(a->kinds[kind].n_class - 1);
}

/* x86 relative displacements are measured from the END of the branch instruction, while
 * relax.c hands us (target - branch START). Subtracting the branch's own size at this class is
 * the "end-of-instruction convention" relax.h asks the backend to account for -- and it is why
 * a branch can fail to reach at class 0 and reach at class 1 even though growing moves the
 * target further away for a FORWARD branch. Monotone growth still terminates. */
static int rx_reaches(uint8_t kind, uint8_t cls, int64_t disp)
{
  const X86Asm *a = g_relaxing;
  int bits;
  int64_t rel;
  if (!a || kind >= a->n_kind) return 1;
  if (cls >= a->kinds[kind].n_class) return 1;
  rel = disp - a->kinds[kind].size[cls];
  bits = a->kinds[kind].rel_bytes[cls] * 8;
  if (bits >= 64) return 1;
  return rel >= -((int64_t)1 << (bits - 1)) && rel <= ((int64_t)1 << (bits - 1)) - 1;
}

int x86_asm_finish(X86Asm *a, uint8_t *out, int cap, int *passes)
{
  static const RelaxArch arch = { rx_branch_size, rx_max_class, rx_reaches };
  int i, n = 0, p;

  g_relaxing = a;
  p = relax_run(a->frags, a->n_frag, &arch);
  g_relaxing = NULL;
  if (p < 0) {
    /* relax_run returns -1 for a missing label OR a model that never settles. The
     * missing-label case also has a dedicated message in the emit loop below, but it
     * cannot be reached through here -- relax_run rejects the branch first. */
    snprintf(a->err, sizeof a->err,
             "relaxation did not settle: branch to an unbound label, or a branch size model "
             "that never converges");
    return -1;
  }
  if (passes) *passes = p;

  for (i = 0; i < a->n_frag; i++) {
    RelaxFrag *f = &a->frags[i];
    if (f->type == RELAX_LABEL) continue;
    if (f->type == RELAX_FIXED) {
      if (n + f->fixed_len > cap) { snprintf(a->err, sizeof a->err, "output too small"); return -1; }
      memcpy(out + n, a->code + a->frag_code_off[i], (size_t)f->fixed_len);
      n += f->fixed_len;
      continue;
    }
    {   /* BRANCH: re-encode at the resolved class with the final displacement. */
      const X86BranchKind *k = &a->kinds[f->kind];
      int cls = f->size_class, j, found = 0;
      int64_t tgt = 0, rel;
      uint8_t tmp[32];
      char err[160];
      X86Op rel_op, none;
      int m;
      for (j = 0; j < a->n_frag; j++)
        if (a->frags[j].type == RELAX_LABEL && a->frags[j].label_id == f->label_id) {
          tgt = a->frags[j].offset; found = 1; break;
        }
      if (!found) { snprintf(a->err, sizeof a->err, "branch to unbound label %ld",
                             (long)f->label_id); return -1; }
      rel = tgt - f->offset - k->size[cls];
      /* Some branches have ONE size class and it is rel8 only -- LOOP, JRCXZ, JECXZ. There
       * is no wider form to grow into, so relaxation converges with the branch still out of
       * range and the encode below would fail with a generic "no form matches". Say what
       * actually happened: this instruction cannot reach this label, at all. */
      /* Computed inline, NOT through rx_reaches(): that reads the g_relaxing file-static,
       * which x86_asm_finish() clears as soon as relax_run() returns -- so calling it here
       * silently took the `!a` guard and returned "reaches", and this diagnostic never
       * fired. Another reason M4d's `Em` context cannot come soon enough. */
      { int bits = k->rel_bytes[cls] * 8;
        int64_t lo = -((int64_t)1 << (bits - 1)), hi = ((int64_t)1 << (bits - 1)) - 1;
        if (cls == k->n_class - 1 && (rel < lo || rel > hi)) {
          snprintf(a->err, sizeof a->err,
                   "%s cannot reach label %ld: rel=%ld needs more than %d byte(s), and this "
                   "mnemonic has no wider form in the table",
                   k->mn, (long)f->label_id, (long)rel, k->rel_bytes[cls]);
          return -1;
        }
      }
      memset(&none, 0, sizeof none);
      none.oc = X86O_NONE; none.reg = none.index = -1; none.scale = 1;
      memset(&rel_op, 0, sizeof rel_op);
      rel_op.oc = X86O_REL; rel_op.reg = rel_op.index = -1; rel_op.scale = 1;
      rel_op.disp = rel;
      m = x86_encode(tmp, k->mn, &rel_op, &none, a->mode, err, sizeof err);
      if (m < 0) { snprintf(a->err, sizeof a->err, "%s: %s", k->mn, err); return -1; }
      /* The chosen encoding must be the size relaxation budgeted for, or every later offset
       * is wrong. A mismatch means the class model and x86_encode disagree -- a real bug, not
       * something to paper over by trusting whatever came back. */
      if (m != k->size[cls]) {
        snprintf(a->err, sizeof a->err,
                 "%s: encoded %d bytes but class %d budgeted %d (rel=%ld)",
                 k->mn, m, cls, k->size[cls], (long)rel);
        return -1;
      }
      if (n + m > cap) { snprintf(a->err, sizeof a->err, "output too small"); return -1; }
      memcpy(out + n, tmp, (size_t)m);
      n += m;
    }
  }
  return n;
}
