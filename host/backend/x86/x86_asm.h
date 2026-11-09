/* host/backend/x86/x86_asm.h — labels, branches and relaxation on top of x86_encode().
 *
 * x86_encode() is pure: operands in, bytes out, no state. A real code generator also needs
 * branches to LABELS, whose encoded size depends on a distance that is not known until every
 * other size is fixed. That fixed point is host/backend/relax.c (milestone M3), and this file
 * is its FIRST CONSUMER — which is what docs/MULTIARCH.md §3 means by "M7 wires M3 in".
 *
 * The size classes are not hardcoded: they are DERIVED from the generated table by collecting
 * each mnemonic's REL8/REL32 forms. That is how `CALL` ends up with a single class (the table
 * has `0xE8, !&CD REL32` and no REL8 row) while `JMP` and the `Jcc`s have two, with different
 * growth (+3 for JMP, +4 for Jcc). relax.c models all of that per-kind already.
 *
 * Still standalone: not in COMPILER_SOURCES. The vtable (M4c-core) is what will call this.
 */
#ifndef HOST_BACKEND_X86_ASM_H
#define HOST_BACKEND_X86_ASM_H
#include "x86_enc.h"
#include "../relax.h"

#define X86_ASM_MAX_FRAGS  4096
#define X86_ASM_MAX_BYTES  65536
#define X86_ASM_MAX_KINDS  64
#define X86_ASM_MAX_LABELS 1024

/* One branch family: the forms of a mnemonic that take a REL operand, smallest first. */
typedef struct X86BranchKind {
  /* The name is COPIED, not aliased. Holding the caller's pointer meant a second branch
   * whose mnemonic lived in the same reused stack buffer matched the first kind's slot: a
   * `JMP` took `JZ`'s size classes {2,6} instead of {2,5}, and the only reason it surfaced
   * is x86_asm_finish()'s class/size agreement check. */
  char mn[16];
  const X86Form *form[4];   /* by size class                                             */
  int         size[4];      /* total encoded bytes at that class                         */
  int         rel_bytes[4]; /* width of the relative field at that class                 */
  uint8_t     n_class;
} X86BranchKind;

typedef struct X86Asm {
  RelaxFrag     frags[X86_ASM_MAX_FRAGS];
  int           n_frag;
  uint8_t       code[X86_ASM_MAX_BYTES];   /* bytes of FIXED fragments, concatenated     */
  int           n_code;
  int32_t       frag_code_off[X86_ASM_MAX_FRAGS]; /* FIXED: where its bytes start        */
  X86BranchKind kinds[X86_ASM_MAX_KINDS];
  int           n_kind;
  int           mode;
  char          err[192];
} X86Asm;

void x86_asm_init(X86Asm *a, int mode);

/* Append one ordinary instruction. Returns 0, or -1 with a->err set. */
int  x86_asm_insn(X86Asm *a, const char *mn, const X86Op *o1, const X86Op *o2);

/* Append `n` raw bytes (padding, data, or an already-encoded blob). */
int  x86_asm_bytes(X86Asm *a, const uint8_t *p, int n);

/* Bind label `id` here. A label may be bound once. */
int  x86_asm_label(X86Asm *a, int32_t id);

/* Append a branch to label `id`. The mnemonic must have REL forms in the table. */
int  x86_asm_branch(X86Asm *a, const char *mn, int32_t id);

/* Run relaxation and write the final stream. Returns the byte count, or -1 with a->err.
 * `*passes`, if non-NULL, receives relax_run's pass count — a convergence witness. */
int  x86_asm_finish(X86Asm *a, uint8_t *out, int cap, int *passes);

#endif /* HOST_BACKEND_X86_ASM_H */
