/* host/asm_text.h -- a target's OWN assembly text, assembled on the host (docs/SELF_HOST_PER_ISA.md
 * section 9, T2).
 *
 *     asm {
 *     GetRSP::
 *         ISA arm64;
 *         mov x0, sp      // bl pushes nothing
 *         ret
 *     }
 *
 * The `ISA <target>;` marker opts a labelled block in, exactly as `BYTES;` does, so no existing
 * block changes meaning. The block's lines are read as RAW TEXT (never tokenised: `#4`, `%d0`,
 * `[sp, #4]` are operands, not HolyC) and must be the syntax that target's GNU `as` reads, because
 * raw-bytes-check assembles the same text with that `as` and requires the bytes to be equal.
 *
 * SPLIT OF WORK. This file is neutral: lines, `//` comments, `;` between statements, block-local
 * `name:` labels, `.`-relative targets, and relaxation passes until every label is stable. The
 * target's `asm_stmt` hook (target_backend.h) encodes ONE statement through that backend's own
 * encoder helpers -- the functions `--encoder-catalog` already checks against GNU `as` -- so the
 * assembler cannot have a byte the code generator does not also have, and vice versa.
 *
 * AN UNKNOWN MNEMONIC OR OPERAND IS AN ERROR, never a drop (asm-block-silent-drop). */
#ifndef HOST_ASM_TEXT_H
#define HOST_ASM_TEXT_H
#include "holyc_compiler.h"

struct TargetBackend;
typedef struct AsmText AsmText;

/* Assemble a block. `text` is the raw block body (newline-separated lines). On success returns
 * 0 with a malloc'd buffer in *out and its length in *n; on failure -1 and a message in err that
 * names the statement. `line0` is the source line of the first line, for messages. */
int AsmTextBlock(const struct TargetBackend *be, const char *text, I64 line0, U8 **out, I64 *n,
                 char *err, int errcap);

/* ── Services for a backend's asm_stmt ─────────────────────────────────────────────────── */

/* Address of the statement being encoded (the block starts at 0). */
I64 AsmTextPc(const AsmText *a);

/* A branch/address target: a block label, `.`, `. + N`, `. - N`, `label + N`. Returns 0 and the
 * block-relative address, or -1 (unknown label, bad expression) with err set. */
int AsmTextTarget(AsmText *a, const char *expr, I64 *addr, char *err, int errcap);

/* A literal integer: decimal, 0x hex, optional leading - or +. Returns 1 if all of s is one. */
int AsmTextNum(const char *s, I64 *v);

/* Split `s` IN PLACE into a mnemonic and comma-separated operands, commas inside [] () {} not
 * splitting. Trims each piece. Returns the operand count, or -1 if more than `max`. */
int AsmTextSplit(char *s, char **mn, char **ops, int max);

/* Case-insensitive equality. */
int AsmTextEq(const char *a, const char *b);

#endif /* HOST_ASM_TEXT_H */
