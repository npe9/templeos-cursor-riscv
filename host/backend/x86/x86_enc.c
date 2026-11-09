/* host/backend/x86/x86_enc.c — table-driven x86 encoder. See x86_enc.h for the contract. */
#include "x86_enc.h"
#include <stdio.h>
#include <string.h>

#include "x86_tab.inc"

static int ci_eq(const char *a, const char *b)
{
  for (; *a && *b; a++, b++) {
    int ca = (*a >= 'a' && *a <= 'z') ? *a - 32 : *a;
    int cb = (*b >= 'a' && *b <= 'z') ? *b - 32 : *b;
    if (ca != cb) return 0;
  }
  return !*a && !*b;
}

const X86Reg *x86_reg_by_name(const char *name)
{
  int i;
  for (i = 0; i < X86_REGS_N; i++)
    if (ci_eq(x86_regs[i].name, name)) return &x86_regs[i];
  return NULL;
}

void x86_table_counts(int *mnemonics, int *forms, int *regs, int *aliases)
{
  if (mnemonics) *mnemonics = X86_MNS_N;
  if (forms)     *forms     = X86_FORMS_N;
  if (regs)      *regs      = X86_REGS_N;
  if (aliases)   *aliases   = X86_ALIASES_N;
}

static const X86MnEntry *find_mn(const char *mn)
{
  int i;
  for (i = 0; i < X86_MNS_N; i++)
    if (ci_eq(x86_mns[i].mn, mn)) return &x86_mns[i];
  for (i = 0; i < X86_ALIASES_N; i++)   /* ':' alias lists in OpCodes.DD */
    if (ci_eq(x86_aliases[i].alias, mn)) return find_mn(x86_aliases[i].mn);
  return NULL;
}

static int seg_num(const char *nm)
{
  const X86Reg *r = x86_reg_by_name(nm);
  return r ? (int)r->num : -1;
}

/* For R / RM kinds: the register class the operand must have. -1 if not a register kind. */
static int kind_regcls(int k)
{
  switch (k) {
  case X86A_R8:  case X86A_RM8:  return X86RC_R8;
  case X86A_R16: case X86A_RM16: return X86RC_R16;
  case X86A_R32: case X86A_RM32: return X86RC_R32;
  case X86A_R64: case X86A_RM64: return X86RC_R64;
  }
  return -1;
}

/* For RM / M kinds: the memory access width in bits. -1 if the kind takes no memory. */
static int kind_memwidth(int k)
{
  switch (k) {
  case X86A_RM8:  case X86A_M8:  return 8;
  case X86A_RM16: case X86A_M16: return 16;
  case X86A_RM32: case X86A_M32: return 32;
  case X86A_RM64: case X86A_M64: return 64;
  }
  return -1;
}

static int is_rm_kind(int k) { return kind_memwidth(k) >= 0; }

static int fits_s(int64_t v, int bits)
{
  if (bits >= 64) return 1;
  int64_t lo = -((int64_t)1 << (bits - 1)), hi = ((int64_t)1 << (bits - 1)) - 1;
  return v >= lo && v <= hi;
}
static int fits_u(int64_t v, int bits)
{
  if (bits >= 64) return 1;
  return v >= 0 && v < ((int64_t)1 << bits);
}

/* Can `o` serve as form operand kind `k`? */
static int arg_ok(int k, const X86Op *o, int mode)
{
  int rc, mw;
  (void)mode;
  if (k == X86A_NONE) return o->oc == X86O_NONE;
  if (o->oc == X86O_NONE) return 0;
  rc = kind_regcls(k);
  mw = kind_memwidth(k);
  if (rc >= 0 && o->oc == X86O_REG) return o->cls == (uint8_t)rc;
  /* cls == 0 is an UNSIZED memory operand: `lea rax,[rbx]` carries no access width,
   * and Intel syntax forbids a size there. A sized operand must match exactly, so
   * `mov byte ptr [x], 1` cannot silently pick the dword form. */
  if (mw >= 0 && o->oc == X86O_MEM) return o->cls == 0 || o->cls == (uint8_t)mw;
  if (rc >= 0 || mw >= 0) return 0;
  switch (k) {
  case X86A_IMM8:   return o->oc == X86O_IMM && fits_s(o->disp, 8);
  case X86A_IMM16:  return o->oc == X86O_IMM && fits_s(o->disp, 16);
  case X86A_IMM32:  return o->oc == X86O_IMM && fits_s(o->disp, 32);
  case X86A_IMM64:  return o->oc == X86O_IMM;
  case X86A_UIMM8:  return o->oc == X86O_IMM && fits_u(o->disp, 8);
  case X86A_UIMM16: return o->oc == X86O_IMM && fits_u(o->disp, 16);
  case X86A_UIMM32: return o->oc == X86O_IMM && fits_u(o->disp, 32);
  case X86A_UIMM64: return o->oc == X86O_IMM;
  case X86A_REL8:   return o->oc == X86O_REL && fits_s(o->disp, 8);
  case X86A_REL16:  return o->oc == X86O_REL && fits_s(o->disp, 16);
  case X86A_REL32:  return o->oc == X86O_REL && fits_s(o->disp, 32);
  case X86A_AL:     return o->oc == X86O_REG && o->cls == X86RC_R8  && o->reg == 0;
  case X86A_AX:     return o->oc == X86O_REG && o->cls == X86RC_R16 && o->reg == 0;
  case X86A_EAX:    return o->oc == X86O_REG && o->cls == X86RC_R32 && o->reg == 0;
  case X86A_RAX:    return o->oc == X86O_REG && o->cls == X86RC_R64 && o->reg == 0;
  case X86A_CL:     return o->oc == X86O_REG && o->cls == X86RC_R8  && o->reg == 1;
  case X86A_DX:     return o->oc == X86O_REG && o->cls == X86RC_R16 && o->reg == 2;
  case X86A_ST0:    return o->oc == X86O_REG && o->cls == X86RC_FSTK && o->reg == 0;
  case X86A_STI:    return o->oc == X86O_REG && o->cls == X86RC_FSTK;
  case X86A_SREG:   return o->oc == X86O_REG && o->cls == X86RC_SEG;
  case X86A_CS:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("CS");
  case X86A_SS:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("SS");
  case X86A_DS:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("DS");
  case X86A_ES:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("ES");
  case X86A_FS:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("FS");
  case X86A_GS:     return o->oc == X86O_REG && o->cls == X86RC_SEG && o->reg == seg_num("GS");
  /* MOFFS* (4 forms) and MM/XMM (0 forms) are deliberately unreachable. MOFFS would
   * otherwise beat the RM form on byte count for `mov al,[abs]` and is 64-bit-invalid at
   * the table's declared widths; MM/XMM are register NAMES with no instruction forms at
   * all (see docs/MULTIARCH.md §3, the SSE2 gap). Both must be added with a form, not by
   * loosening this matcher. */
  case X86A_MOFFS8: case X86A_MOFFS16: case X86A_MOFFS32: case X86A_MOFFS64:
  case X86A_MM: case X86A_XMM:
    return 0;
  }
  return 0;
}

typedef struct {
  const X86Form *f;
  int      pfx66;
  uint8_t  rex;
  int      force_rex, emit_rex;
  uint8_t  oc[4];
  int      oc_n;
  int      has_modrm; uint8_t modrm;
  int      has_sib;   uint8_t sib;
  int      disp_n; int64_t disp;
  int      imm_n;  int64_t imm;
  int      ending_zero;
  int      total;
} Cand;

/* A byte register numbered >= 20 in the table (RSPu8/RBPu8/RSIu8/RDIu8 = spl/bpl/sil/dil)
 * is only addressable WITH a REX prefix present, even an otherwise-empty 0x40. */
static int needs_bare_rex(const X86Op *o)
{
  return o->oc == X86O_REG && o->cls == X86RC_R8 && o->reg >= 20;
}

static int enc_mem(Cand *c, const X86Op *m, int mode, char *err, int errcap)
{
  int base = m->reg, index = m->index, sc = m->scale ? m->scale : 1;
  int ss;
  c->has_modrm = 1;
  switch (sc) {
  case 1: ss = 0; break;
  case 2: ss = 1; break;
  case 4: ss = 2; break;
  case 8: ss = 3; break;
  default: snprintf(err, errcap, "bad scale %d", sc); return -1;
  }
  if (index >= 0 && (index & 15) == 4 && index < 16) {   /* rsp is not encodable as index */
    snprintf(err, errcap, "rsp cannot be a SIB index");
    return -1;
  }
  if (base < 0 && index < 0) {               /* [disp32] — SIB with no base and no index   */
    c->modrm |= 4;
    c->has_sib = 1;
    c->sib = (uint8_t)((0 << 6) | (4 << 3) | 5);
    c->disp_n = 4; c->disp = m->disp;
    return 0;
  }
  if (index >= 0 || (base >= 0 && (base & 7) == 4)) {     /* SIB needed                    */
    c->modrm |= 4;
    c->has_sib = 1;
    if (index >= 0) {
      c->sib = (uint8_t)((ss << 6) | ((index & 7) << 3) | (base < 0 ? 5 : (base & 7)));
      if (index & 8) c->rex |= 2;                         /* REX.X                         */
    } else {
      c->sib = (uint8_t)((0 << 6) | (4 << 3) | (base & 7)); /* no index                    */
    }
    if (base < 0) { c->disp_n = 4; c->disp = m->disp; return 0; }
    if (base & 8) c->rex |= 1;                            /* REX.B                         */
  } else {
    c->modrm |= (uint8_t)(base & 7);
    if (base & 8) c->rex |= 1;
  }
  /* mod field: rbp/r13 as base has no no-disp form, so force disp8 = 0. */
  if (m->have_disp && m->disp == 0 && (base & 7) != 5) {
    /* mod = 00 */
  } else if (!m->have_disp && (base & 7) != 5) {
    /* mod = 00 */
  } else if (fits_s(m->disp, 8)) {
    c->modrm |= 0x40; c->disp_n = 1; c->disp = m->disp;
  } else {
    c->modrm |= 0x80; c->disp_n = (mode == 16) ? 2 : 4; c->disp = m->disp;
  }
  return 0;
}

static int build(Cand *c, const X86Form *f, const X86Op *o1, const X86Op *o2,
                 int mode, char *err, int errcap)
{
  const X86Op *rm = NULL, *rf = NULL;   /* the r/m operand and the ModRM.reg operand */
  int i, k1 = f->a1, k2 = f->a2, rex_optional;

  memset(c, 0, sizeof(*c));
  c->f = f;
  if (mode == 64 && (f->flags & X86F_NOT_IN_64_BIT)) {
    snprintf(err, errcap, "form not valid in 64-bit"); return -1;
  }
  for (i = 0; i < f->oc_n; i++) c->oc[i] = f->oc[i];
  c->oc_n = f->oc_n;
  if (mode == 64) c->rex = (f->flags & X86F_REX48) ? 0x48 : 0x40;

  if (f->slash < 8) { c->modrm |= (uint8_t)(f->slash << 3); c->has_modrm = 1; }

  if ((mode != 16 && (f->flags & X86F_OP_SIZE16)) ||
      (mode == 16 && (f->flags & X86F_OP_SIZE32)))
    c->pfx66 = 1;

  /* REX.W when the form names a 64-bit operand. */
  if (mode == 64 && (k1 == X86A_R64 || k1 == X86A_RM64 || k1 == X86A_M64 ||
                     k2 == X86A_R64 || k2 == X86A_RM64 || k2 == X86A_M64))
    c->rex |= 8;

  /* Which operand lands in r/m, which in ModRM.reg (Asm.HC: arg2 wins the r/m slot). */
  if (is_rm_kind(k2))      { rm = o2; rf = o1; }
  else if (is_rm_kind(k1)) { rm = o1; rf = o2; }

  /* UPSTREAM BUG, deliberately NOT reproduced.
   *
   * IEF_REX_ONLY_R8_R15 (the ` flag) means "this form needs a REX prefix only to reach
   * r8..r15" -- i.e. its REX.W is redundant. Asm.HC acts on the flag unconditionally, both
   * when suppressing the prefix and when clearing REX.W. That is right for a REGISTER
   * destination, because writing r32 zero-extends into the full r64: `mov rax,1` may be
   * encoded `mov eax,1` and `xor rax,rax` as `xor eax,eax`, each a byte shorter and
   * identical in effect.
   *
   * It is WRONG for a MEMORY destination, where nothing zero-extends. OpCodes.DD marks
   * `0xC7, 32 `RM64 UIMM32` (MOV) and friends with the flag, and those rows take memory,
   * so `MOV U64 [RBX], 1` written in an asm{} block assembles to a FOUR-byte store and
   * leaves the high half of the qword untouched.
   *
   * SCOPE, stated precisely because the first version of this comment overreached. This is
   * the ASSEMBLER path, not the compiler's. TempleOS codegen does not use this table at
   * all: BackLib.HC hand-packs bytes through ICU8/ICRex, so `*(U64*)p = 1` in HolyC is
   * unaffected. The defect is in `asm{}` blocks only. And it is INFERRED from the table
   * plus Asm.HC's unconditional `if (flags&IEF_REX_ONLY_R8_R15 && arg2==ARGT_UIMM32)
   * cur.REX&=~8;` -- NOT observed running, because this repo's AsmHashLoad no longer reads
   * OpCodes.DD at all (it soft-loads keywords on the RV path). What WAS run is this
   * encoder: the oracle showed the 4-byte store, which is how the table rule was found.
   *
   * A host backend that reproduced this would emit wrong code, so the flag is honoured
   * only when the r/m operand is a register. */
  rex_optional = (f->flags & X86F_REX_ONLY_R8_R15) && (!rm || rm->oc == X86O_REG);

  /* +R / +I fold a register number into the last opcode byte. */
  if (f->flags & X86F_PLUS_OPCODE) {
    const X86Op *po = o1;
    if (f->slash == X86_SV_R_REG) {
      if (k1 == X86A_AL || k1 == X86A_AX || k1 == X86A_EAX || k1 == X86A_RAX) po = o2;
      if (po->oc != X86O_REG) { snprintf(err, errcap, "+R needs a register"); return -1; }
      c->oc[c->oc_n - 1] |= (uint8_t)(po->reg & 7);
      if (po->reg & 8) c->rex |= 1;
      if (needs_bare_rex(po)) c->force_rex = 1;
      rm = NULL;            /* the register is in the opcode: no ModRM for it */
    } else {                /* SV_I_REG — x87 ST(i) */
      if (o1->oc == X86O_REG && o1->cls == X86RC_FSTK) c->oc[c->oc_n - 1] |= (uint8_t)o1->reg;
      else if (o2->oc == X86O_REG && o2->cls == X86RC_FSTK) c->oc[c->oc_n - 1] |= (uint8_t)o2->reg;
      rm = NULL;
    }
  }

  if (rm) {
    if (rm->oc == X86O_MEM) {
      if (enc_mem(c, rm, mode, err, errcap) < 0) return -1;
    } else if (rm->oc == X86O_REG) {
      c->has_modrm = 1;
      c->modrm |= 0xC0 | (uint8_t)(rm->reg & 7);
      if (rm->reg & 8) c->rex |= 1;
      if (needs_bare_rex(rm)) c->force_rex = 1;
    } else {
      snprintf(err, errcap, "r/m operand is neither reg nor mem"); return -1;
    }
    if (f->slash == X86_SV_R_REG && rf && rf->oc == X86O_REG) {
      c->has_modrm = 1;
      c->modrm |= (uint8_t)((rf->reg & 7) << 3);
      if (rf->reg & 8) c->rex |= 4;                       /* REX.R */
      if (needs_bare_rex(rf)) c->force_rex = 1;
    }
  }

  /* Immediate / relative field. opcode_modifier gives the default width; the operand kind
   * overrides it (Asm.HC does the same, in that order). */
  if      (f->mod == X86_OM_IB || f->mod == X86_OM_CB) c->imm_n = 1;
  else if (f->mod == X86_OM_IW || f->mod == X86_OM_CW) c->imm_n = 2;
  else if (f->mod == X86_OM_ID || f->mod == X86_OM_CD) c->imm_n = 4;

  for (i = 0; i < 2; i++) {
    int k = i ? k2 : k1;
    const X86Op *o = i ? o2 : o1;
    switch (k) {
    case X86A_IMM8:  case X86A_UIMM8:  c->imm_n = 1; c->imm = o->disp; break;
    case X86A_IMM16: case X86A_UIMM16: c->imm_n = 2; c->imm = o->disp; break;
    case X86A_IMM32: case X86A_UIMM32:
      c->imm_n = 4; c->imm = o->disp;
      /* See `rex_optional` below: this is the same upstream condition, and the same fix. */
      if (rex_optional && k == X86A_UIMM32) c->rex &= (uint8_t)~8;
      break;
    case X86A_IMM64: case X86A_UIMM64:
      c->imm_n = 8; c->imm = o->disp; if (mode == 64) c->rex |= 8; break;
    case X86A_REL8:  c->imm_n = 1; c->imm = o->disp; break;
    case X86A_REL16: c->imm_n = 2; c->imm = o->disp; break;
    case X86A_REL32: c->imm_n = 4; c->imm = o->disp; break;
    default: break;
    }
  }

  if (f->flags & X86F_ENDING_ZERO) c->ending_zero = 1;

  /* IEF_DONT_SWITCH_MODES (the `!` flag) means: do not CHOOSE this form if taking it would
   * require an operand-size or address-size prefix. Asm.HC applies it at selection time:
   *
   *   if (cur.U8_cnt<best.U8_cnt && !(tmpins->flags & IEF_DONT_SWITCH_MODES &&
   *         (cur.has_addr_prefix || cur.has_operand_prefix))) ... keep it
   *
   * This is how the table keeps rel16 branches out of 64-bit mode: `0x0F 0x84, 16 !CW REL16`
   * and `0xE8, 16 !&CW REL16` would each need a 0x66 prefix in long mode, where a 16-bit
   * near branch is not a thing. Having the flag in the generated table but never reading it
   * made x86_encode pick a 5-byte `66 0F 84 rel16` for `jz` and a 4-byte `66 e8 rel16` for
   * `call` -- both wrong, and both caught by x86_asm.c's class/size agreement check rather
   * than by the decode oracle, which had no branch coverage at the time. */
  if ((f->flags & X86F_DONT_SWITCH_MODES) && c->pfx66) {
    snprintf(err, errcap, "form needs an operand-size prefix and is marked ! (don't switch modes)");
    return -1;
  }

  /* REX emit decision, from Asm.HC: present in 64-bit mode when it carries R/X/B or W,
   * unless the form says the prefix is only for r8..r15, or it is a XOR-like self-op on a
   * register pair (where REX.W is implied by the operand size already chosen). */
  c->emit_rex = 0;
  if (mode == 64 && (c->rex & 0x40) == 0x40 && (c->rex != 0x40 || c->force_rex)) {
    int xor_like = (f->flags & X86F_REX_XOR_LIKE) && o1->oc == X86O_REG &&
                   o2->oc == X86O_REG && o1->reg == o2->reg &&
                   (c->modrm & 0xC0) == 0xC0;
    if ((c->rex & 7) || !(rex_optional || xor_like))
      c->emit_rex = 1;
  }

  /* AH/CH/DH/BH are UNREACHABLE once a REX prefix is present: the ModRM/SIB field values
   * 4..7 then mean SPL/BPL/SIL/DIL. OpCodes.DD encodes that collision in its numbering --
   * AH..BH are 4..7 and RSPu8..RDIu8 are 20..23, and both reduce to 4..7 under `& 7`, the
   * REX byte being the only thing that distinguishes them. So a form that pairs AH with an
   * r8..r15 operand must be REFUSED, not encoded: `mov ah, r8b` would otherwise come out
   * as `41 8a e0`, which is `mov spl, r8b` -- a different instruction, silently. (The
   * mirror case is already handled: needs_bare_rex forces an otherwise-empty 0x40 so
   * SPL/BPL/SIL/DIL are addressable at all.) */
  if (c->emit_rex) {
    const X86Op *ops[2];
    ops[0] = o1; ops[1] = o2;
    for (i = 0; i < 2; i++)
      if (ops[i]->oc == X86O_REG && ops[i]->cls == X86RC_R8 &&
          ops[i]->reg >= 4 && ops[i]->reg <= 7) {
        snprintf(err, errcap, "AH/CH/DH/BH are unreachable with a REX prefix");
        return -1;
      }
  }

  c->total = c->oc_n + c->disp_n + c->imm_n + c->has_modrm + c->has_sib +
             c->emit_rex + (c->pfx66 ? 1 : 0) + c->ending_zero;
  return c->total;
}

int x86_rel_classes(const char *mn, int mode, int *size, int *relb, int max)
{
  static const X86Op none = { X86O_NONE, 0, -1, -1, 1, 0, 0 };
  const X86MnEntry *e = find_mn(mn);
  X86Op rel;
  Cand c;
  char err[128];
  int i, cnt = 0;

  if (!e) return -1;
  memset(&rel, 0, sizeof rel);
  rel.oc = X86O_REL; rel.reg = -1; rel.index = -1; rel.scale = 1; rel.disp = 0;

  for (i = 0; i < e->cnt && cnt < max; i++) {
    const X86Form *f = &x86_forms[e->start + i];
    int w, j, dup = 0;
    if (f->a2 != X86A_NONE) continue;
    switch (f->a1) {
    case X86A_REL8:  w = 1; break;
    case X86A_REL16: w = 2; break;
    case X86A_REL32: w = 4; break;
    default: continue;
    }
    if (mode == 64 && (f->flags & X86F_NOT_IN_64_BIT)) continue;
    /* No ad-hoc rel16 skip here: build() below refuses it, because the table marks those
     * forms `!` (IEF_DONT_SWITCH_MODES) and they need a 0x66 prefix in 64-bit mode. One rule,
     * applied in one place. */
    if (build(&c, f, &rel, &none, mode, err, (int)sizeof err) < 0) continue;
    for (j = 0; j < cnt; j++) if (size[j] == c.total) dup = 1;
    if (dup) continue;
    size[cnt] = c.total;
    relb[cnt] = w;
    cnt++;
  }
  /* Smallest first: relax.c grows a class upward, so class 0 must be the cheapest. The table
   * is written cheapest-first but JMP lists REL8, then the RM forms, then nothing guarantees
   * REL32 follows -- so sort rather than trust the order. */
  for (i = 1; i < cnt; i++) {
    int a2 = size[i], b2 = relb[i], j = i - 1;
    while (j >= 0 && size[j] > a2) { size[j + 1] = size[j]; relb[j + 1] = relb[j]; j--; }
    size[j + 1] = a2; relb[j + 1] = b2;
  }
  return cnt;
}

static void put_le(uint8_t *p, int64_t v, int n)
{
  int i;
  for (i = 0; i < n; i++) p[i] = (uint8_t)((uint64_t)v >> (8 * i));
}

int x86_encode(uint8_t *out, const char *mn, const X86Op *a1, const X86Op *a2,
               int mode, char *err, int errcap)
{
  static const X86Op none = { X86O_NONE, 0, -1, -1, 1, 0, 0 };
  const X86MnEntry *e = find_mn(mn);
  const X86Op *o1 = a1 ? a1 : &none, *o2 = a2 ? a2 : &none;
  Cand best, cur;
  int i, have = 0, n = 0, plausible = 0;
  char scratch[128], first_why[128];

  if (errcap) err[0] = 0;
  if (!e) { snprintf(err, errcap, "unknown mnemonic %s", mn); return -1; }
  memset(&best, 0, sizeof(best));
  first_why[0] = 0;

  for (i = 0; i < e->cnt; i++) {
    const X86Form *f = &x86_forms[e->start + i];
    if (!arg_ok(f->a1, o1, mode) || !arg_ok(f->a2, o2, mode)) continue;
    plausible = 1;                 /* the operand KINDS fit; only the encoding can refuse */
    if (build(&cur, f, o1, o2, mode, scratch, (int)sizeof scratch) < 0) {
      /* Keep the first specific refusal. Without this the caller is told only "no form
       * matches", which is the generic message for "these operands are the wrong shape" --
       * so a real refusal (AH under REX, rsp as a SIB index, a scale of 3) was
       * indistinguishable from a typo, and the negatives leg could not tell them apart. */
      if (!first_why[0]) snprintf(first_why, sizeof first_why, "%s", scratch);
      continue;
    }
    /* Asm.HC keeps the first strictly-shorter candidate, so an earlier table row wins ties
     * — the table is written cheapest-first and IEF_DFT marks the preferred form. */
    if (!have || cur.total < best.total) { best = cur; have = 1; }
  }
  if (!have) {
    if (plausible && first_why[0]) snprintf(err, errcap, "%s", first_why);
    else snprintf(err, errcap, "no form of %s matches these operands", mn);
    return -1;
  }

  if (best.pfx66)    out[n++] = 0x66;
  if (best.emit_rex) out[n++] = best.rex;
  for (i = 0; i < best.oc_n; i++) out[n++] = best.oc[i];
  if (best.has_modrm) out[n++] = best.modrm;
  if (best.has_sib)   out[n++] = best.sib;
  if (best.disp_n) { put_le(out + n, best.disp, best.disp_n); n += best.disp_n; }
  if (best.imm_n)  { put_le(out + n, best.imm,  best.imm_n);  n += best.imm_n;  }
  if (best.ending_zero) out[n++] = 0;
  return n;
}
