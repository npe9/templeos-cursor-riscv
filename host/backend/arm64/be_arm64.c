/* host/backend/arm64/be_arm64.c — the AArch64 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE: a registered arm with a role map, a measured decision about
 * the eval stack, and NO IC LOWERING. Every IC is refused by name. `--target arm64` therefore
 * fails loudly and writes no artifact, which is the only honest state for a backend that is
 * not finished (see the refusal note in host/backend/x86/be_x86.c for the two bugs this tree
 * has already paid for in the other direction).
 *
 * WHY IT EXISTS BEFORE IT WORKS. The arms are being brought up TOGETHER, so that nothing is
 * bent into shape for one ISA: a lowering written against x86 alone can be x86-shaped without
 * anyone noticing, and the shared code can grow an `if (arch == ...)` escape that looks local.
 * Registering every scheduled arm first — with a role file that disagrees with the others on
 * purpose (see regs.h) and a refusal for every IC — makes the per-arm demand MEASURABLE
 * (`HOLYC_IC_SURVEY=1`) and makes the next lowering land on all arms or on none.
 *
 * THE EVAL STACK IS 16 BYTES PER SLOT ON THIS ARM, AND THAT IS NOT A STYLE CHOICE.
 * rv64 and x86-64 both keep the eval stack as 8-byte slots on `sp`. AArch64 cannot: with
 * SCTLR_EL1.SA set, using `sp` as the base of a load or store while it is not 16-byte aligned
 * raises an SP alignment fault. So a slot is 16 bytes with the value in the low 8 and `sp`
 * stays 16-aligned at every instruction boundary. The descriptor records it
 * (`holyc_target_arm64.slot_size == 16`).
 *
 * AND THAT FIELD HAS NO READER YET, WHICH IS A BLOCKER AND NOT A DETAIL. An earlier version of
 * this comment said this file "reads it from there"; nothing does -- grep `slot_size` and every
 * hit is a definition or a comment. The reason it is not a one-line fix: IC operands arriving
 * here are eval-stack BYTES already computed at 8 per slot by the neutral walker (x86's last
 * case does `*psd -= adj / 8` to get back to slots), so a 16-byte slot is not a fact this
 * backend can keep to itself. Before the first arm64 lowering lands, every IC whose operand is
 * eval-stack bytes or a slot offset has to be enumerated, and then one of two things chosen:
 * this backend rescales on the way in, or arm64 keeps its own eval-stack pointer in a register
 * and leaves `sp` alone. Choosing by writing the first lowering and seeing what breaks is how
 * the 8-per-slot assumption gets baked in a second time.
 *
 * MEASURED, AND MEASURED TO BE UNMEASURABLE HERE: on `qemu-system-aarch64 -M virt` with
 * -cpu cortex-a57/a72/max, SCTLR_EL1 reads 0x00c50838 at harness entry — SA (bit 3) is SET,
 * and SA0 (bit 4) with it — and an 8-mod-16 `sp` used as a load/store base does NOT fault.
 * QEMU does not raise this check; whether it omits it or implements it differently was not
 * verified here, and it makes no difference, because either way a passing QEMU run is not
 * evidence about this constraint. The 16-byte slot follows the ARM ARM, not the emulator,
 * because the arm that would disagree is a real board (docs/MULTIARCH.md: the board-only bug
 * classes QEMU cannot show).
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/arm64/regs.h"
#include "asm_text.h"
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "ic_names.inc"

/* Silence the unused-object warning while the role map has no consumer: it is read by the
 * lowering as it lands, and deleting it until then would lose the reasoning in regs.h. */
const RegFile *arm64_regfile(void) { return &a64_regfile; }

/* ── A64 ENCODERS ──────────────────────────────────────────────────────────────────────────
 *
 * Every A64 instruction is one 32-bit little-endian word, including on a big-endian-data
 * system: A64 instruction fetch is always little-endian. So all of these go out through one
 * word writer, and `emit_bytes` advances rip by the real length, which is always 4.
 *
 * NOTHING HERE IS TRUSTED. Each encoder has a row in the catalog below, which
 * `make encoder-check` assembles with `aarch64-*-as` and diffs byte for byte. These were
 * written from memory of the ARM ARM; the gate is what makes that acceptable, and it caught
 * real mistakes while they were being written (recorded in docs/MULTIARCH.md §3q).
 */
static void A64W(U8 *b, U8 **p, I64 *r, U32 w) {
  U8 o[4] = { (U8)w, (U8)(w >> 8), (U8)(w >> 16), (U8)(w >> 24) };
  emit_bytes(b, p, r, o, 4);
}

/* add/sub Xd, Xn, #imm (12-bit, or 12-bit shifted left 12). Returns 1 if it cannot be done. */
static int A64AddSubImm(U8 *b, U8 **p, I64 *r, int rd, int rn, I64 imm, int sub) {
  U32 base = sub ? 0xD1000000u : 0x91000000u;
  if (imm < 0) { base = sub ? 0x91000000u : 0xD1000000u; imm = -imm; }
  if (imm <= 0xFFF) { A64W(b, p, r, base | ((U32)imm << 10) | ((U32)rn << 5) | (U32)rd); return 0; }
  if ((imm & 0xFFF) == 0 && imm <= 0xFFF000)
    { A64W(b, p, r, base | (1u << 22) | ((U32)(imm >> 12) << 10) | ((U32)rn << 5) | (U32)rd); return 0; }
  return 1;   /* caller materialises the constant and uses the register form */
}

/* add/sub Xd, Xn, Xm (shifted-register form, LSL #0) */
static void A64AddSubReg(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm, int sub) {
  A64W(b, p, r, (sub ? 0xCB000000u : 0x8B000000u) | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}

/* mov Xd, Xm — ORR Xd, XZR, Xm. Register 31 here is XZR (a data-processing form), which is
 * exactly the aliasing regs.h refuses to put in the role map. */
static void A64MovReg(U8 *b, U8 **p, I64 *r, int rd, int rm) {
  A64W(b, p, r, 0xAA0003E0u | ((U32)rm << 16) | (U32)rd);
}

/* mov Xd, #imm64 as MOVZ/MOVN + MOVK. The word COUNT depends on the immediate's value, which
 * is safe for a constant (both sizing passes see the same constant) and NOT safe for anything
 * whose value is still unknown in pass 1 -- an address or a label. Those use A64MovAddr. */
static void A64MovImm(U8 *b, U8 **p, I64 *r, int rd, I64 v) {
  U64 u = (U64)v;
  int first = 1;
  /* Zero FIRST, and not as a special case for tidiness: the general loop below reached k == 3
   * with nothing emitted and produced `movz x9, #0, lsl #48`, which is the right VALUE and the
   * wrong bytes. `make encoder-check` caught it on its first run -- the one row in 23 that
   * disagreed with `as` -- which is the entire argument for having the catalog. */
  if (u == 0) { A64W(b, p, r, 0xD2800000u | (U32)rd); return; }
  if (v < 0) {   /* MOVN inverts: start from the inverted value's low half */
    U64 n = ~u;
    int hw = 0;
    while (hw < 3 && ((n >> (16 * hw)) & 0xFFFFu) == 0) hw++;   /* MOVN's non-zero half */
    A64W(b, p, r, 0x92800000u | ((U32)hw << 21) | ((U32)((n >> (16 * hw)) & 0xFFFF) << 5) | (U32)rd);
    for (int k = 0; k < 4; k++) {
      if (k == hw) continue;
      U32 h = (U32)((u >> (16 * k)) & 0xFFFF);
      if (h == 0xFFFF) continue;                                 /* MOVN already put ones here */
      A64W(b, p, r, 0xF2800000u | ((U32)k << 21) | (h << 5) | (U32)rd);
    }
    return;
  }
  for (int k = 0; k < 4; k++) {
    U32 h = (U32)((u >> (16 * k)) & 0xFFFF);
    if (h == 0 && !(first && k == 3 && u == 0)) {
      if (first && k == 3) { A64W(b, p, r, 0xD2800000u | (U32)rd); first = 0; }   /* mov xd, #0 */
      continue;
    }
    if (first) { A64W(b, p, r, 0xD2800000u | ((U32)k << 21) | (h << 5) | (U32)rd); first = 0; }
    else       { A64W(b, p, r, 0xF2800000u | ((U32)k << 21) | (h << 5) | (U32)rd); }
  }
  if (first) A64W(b, p, r, 0xD2800000u | (U32)rd);               /* v == 0 */
}

/* mov Xd, #addr in a FIXED four words, whatever the value: used where the value is an address
 * that pass 1 does not know yet, so the two passes must agree on the size. */
static void A64MovAddr(U8 *b, U8 **p, I64 *r, int rd, I64 v) {
  U64 u = (U64)v;
  A64W(b, p, r, 0xD2800000u | ((U32)(u & 0xFFFF) << 5) | (U32)rd);
  for (int k = 1; k < 4; k++)
    A64W(b, p, r, 0xF2800000u | ((U32)k << 21) | ((U32)((u >> (16 * k)) & 0xFFFF) << 5) | (U32)rd);
}

/* str/ldr Xt, [Xn, #off]. Scaled unsigned form when it fits (off >= 0, 8-aligned, off/8 <=
 * 4095), else the unscaled signed form STUR/LDUR (-256..255), else refuse: a frame deeper than
 * 256 bytes BELOW the frame pointer is a real case (it is why this is reported and not
 * silently truncated) and needs a materialised offset, which the first IC group does not have. */
/* ONE move-wide instruction: movz (opc 2), movk (opc 3), movn (opc 0) of a 16-bit half at
 * hw*16. A64MovImm picks a SEQUENCE for a value; this is the single instruction an asm{} line
 * names (T2). Returns 1 for a half or shift that does not fit. */
enum { A64_MOVN = 0, A64_MOVZ = 2, A64_MOVK = 3 };
static int A64MovWide(U8 *b, U8 **p, I64 *r, int opc, int rd, I64 imm16, int hw) {
  if (imm16 < 0 || imm16 > 0xFFFF || hw < 0 || hw > 3) return 1;
  A64W(b, p, r, 0x92800000u | ((U32)opc << 29) | ((U32)hw << 21) | ((U32)imm16 << 5) | (U32)rd);
  return 0;
}

static int A64MemImm(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load) {
  if (off >= 0 && (off & 7) == 0 && (off >> 3) <= 0xFFF) {
    A64W(b, p, r, (load ? 0xF9400000u : 0xF9000000u) | ((U32)(off >> 3) << 10) |
                  ((U32)rn << 5) | (U32)rt);
    return 0;
  }
  if (off >= -256 && off <= 255) {
    A64W(b, p, r, (load ? 0xF8400000u : 0xF8000000u) | ((U32)(off & 0x1FF) << 12) |
                  ((U32)rn << 5) | (U32)rt);
    return 0;
  }
  return 1;
}

/* Narrow loads and stores. The scaled forms have their own size field (ldrb/ldrh/ldr w) and
 * the SIGNED loads are different opcodes again (ldrsb/ldrsh/ldrsw), which is why the width and
 * the signedness are both arguments: HolyC's narrowing comes from typed stores and the
 * extending loads that follow them. */
static int A64MemNarrow(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load, int bits, int sgn) {
  U32 size, op;
  I64 scale;
  switch (bits) {
    case 8:  size = 0u << 30; scale = 1; break;
    case 16: size = 1u << 30; scale = 2; break;
    case 32: size = 2u << 30; scale = 4; break;
    default: return 1;
  }
  if (!load)      op = 0x39000000u;                      /* strb/strh/str w                */
  else if (!sgn)  op = 0x39400000u;                      /* ldrb/ldrh/ldr w (zero-extend)  */
  else            op = 0x39800000u;    /* ldrsb/ldrsh/ldrsw -- the SAME opc for a 64-bit
                                        * destination at all three widths; only `size`
                                        * differs, and the catalog has a row for each */
  if (off >= 0 && (off % scale) == 0 && (off / scale) <= 0xFFF) {
    A64W(b, p, r, size | op | ((U32)(off / scale) << 10) | ((U32)rn << 5) | (U32)rt);
    return 0;
  }
  /* THE UNSCALED FORM, AND IT IS NOT AN OPTIMISATION -- IT IS THE ONLY FORM A FRAME SLOT CAN
   * USE. The scaled immediate above is UNSIGNED, and every local's offset from fp is negative,
   * so without this a narrow LOCAL refused on this arm while every narrow access through a
   * POINTER (offset 0) worked. That is why it went unnoticed for an increment that reported
   * 17/17: `x_mem.hc` reaches its buffer through pointers and `x_narrow.hc` never stores a
   * narrow value to a frame slot, so the corpus contained no narrow local at all until
   * `x_narrow_load.hc`. A64MemImm has carried this same fallback since the first increment;
   * this encoder said "not needed yet" and was wrong about which offsets exist.
   *
   * `ldur`/`stur` are the scaled opcodes with bit 24 CLEAR and a signed 9-bit offset moved to
   * bits 12-20 -- the same three operations at the same three sizes. */
  if (off >= -256 && off <= 255) {
    A64W(b, p, r, size | (op & ~(1u << 24)) | ((U32)(off & 0x1FF) << 12) |
                  ((U32)rn << 5) | (U32)rt);
    return 0;
  }
  return 1;
}

static void A64Ret(U8 *b, U8 **p, I64 *r) { A64W(b, p, r, 0xD65F03C0u); }

/* b / bl to an absolute target in the blob: imm26 counts WORDS from this instruction. */
/* b / bl to an absolute target in the blob: imm26 counts WORDS from this instruction.
 *
 * IT ALWAYS EMITS, AND THE RANGE IS ONLY A REPORT. During the sizing passes an unresolved
 * forward label holds a SENTINEL -- `lb->addr` was 1 for the very first function this arm
 * compiled -- so a backend that refuses an out-of-range or unaligned distance while sizing
 * rejects valid programs. (It did: `branch target 1 is not 4-byte aligned from 172`.) The
 * instruction is four bytes whatever the distance, which is what the sizing pass needs; the
 * caller checks the returned status only in the FINAL pass, where `buf` is non-NULL and the
 * label is resolved. x86-64 sidesteps this by having a 32-bit displacement wide enough that
 * garbage fits, which is luck rather than design. */
static int A64Branch(U8 *b, U8 **p, I64 *r, I64 target, int link) {
  I64 off = target - *r;
  I64 d = off >> 2;
  int bad = (off & 3) ? 2 : (d < -(1 << 25) || d > (1 << 25) - 1) ? 1 : 0;
  A64W(b, p, r, (link ? 0x94000000u : 0x14000000u) | ((U32)d & 0x3FFFFFFu));
  return bad;
}

static void A64Blr(U8 *b, U8 **p, I64 *r, int rn) {
  A64W(b, p, r, 0xD63F0000u | ((U32)rn << 5));
}

/* br Xn -- an indirect jump that does NOT link. One bit apart from BLR above (0xD61F vs
 * 0xD63F), and the difference is the whole point: IC_THROW jumps to the handler and must not
 * leave a return address, because the frame it would return to has just been discarded. */
static void A64Br(U8 *b, U8 **p, I64 *r, int rn) {
  A64W(b, p, r, 0xD61F0000u | ((U32)rn << 5));
}

/* brk #0 -- the no-handler trap. rv64 spells this `ebreak`; a throw with __try_top empty is a
 * program error and every arm must stop there rather than jump through a null record. It is
 * unreachable from the oracle BY CONSTRUCTION: the reference traps too, so a case that threw
 * with no handler would have no agreed answer to compare. */
static void A64Brk(U8 *b, U8 **p, I64 *r) {
  A64W(b, p, r, 0xD4200000u);
}

/* ── THE SYSTEM-OP GROUP ────────────────────────────────────────────────────────────────────
 *
 * Seven statements HolyC accepts bare, spelled as x86 opcodes: `PUSHFD CLI ... POPFD`,
 * `PAUSE`, `HLT`, `INT n` (host/parser.c, the sys_ic table). The reference lowers them to CSR
 * work on mstatus.MIE (host/compiler.c:1128); here they are DAIF, the AArch64 mask bits.
 *
 * DAIF IS A MASK AND mstatus.MIE IS AN ENABLE, so the two arms read OPPOSITE: `daifset` means
 * CLI and `daifclr` means STI. Writing that pair the other way round is the mutation this
 * tree cannot catch -- see below.
 *
 * WHAT THE ORACLE CAN AND CANNOT SEE. PUSHFD parks the mask word on the MACHINE stack and
 * POPFD pops it, so the pair's BALANCE is observable from source: a discarded or leaked slot
 * moves the sp a later callee's frame starts at, which tests/x86/exec/x_sysops.hc reads with
 * SpProbe.
 *
 * AND THE MASK VALUE IS READABLE TOO, which an earlier version of this comment denied. Source
 * cannot NAME the parked word's address -- there is no sp-reading IC, only IC_RBP, which
 * reads the FRAME pointer -- but SpProbe sits a FIXED distance below it, so a window above
 * the probe can be compared across snapshots. x_sysops.hc takes FOUR from ONE call site
 * (entry, after CLI, after STI, after CLI again) and counts the slots satisfying
 * `entry == afterCLI && entry != afterSTI`: exactly one on every arm, zero for the reverse.
 * The fourth exists because the first three pass a CLI that does NOTHING -- the harness
 * enters masked, so `entry == afterCLI` holds either way; only re-masking from UNMASKED asks
 * the instruction to do something (a64-sys-cli-noop). That names no bit
 * index, so it catches a CLI/STI swap here and on an arm whose mask bit sits elsewhere and
 * reads the opposite way. The first attempt reported this impossible; it was confounded by
 * using two buffers and two call sites (MULTIARCH 3al).
 *
 * WHAT IS STILL NOT CHECKED: a POPFD that pops its slot and never writes DAIF. Detecting it
 * needs snapshots from DIFFERENT code paths, and on arm32, x86 and m68k the CONDITION FLAGS
 * share the word with the interrupt bit, so the mask that isolates it is per-arm -- which a
 * single-reference differential cannot state. The catalog pins each encoder's BYTES; it
 * cannot pin which case calls which. */
static void A64MrsDaif(U8 *b, U8 **p, I64 *r, int rt) {
  A64W(b, p, r, 0xD53B4220u | (U32)(rt & 31));
}
static void A64MsrDaif(U8 *b, U8 **p, I64 *r, int rt) {
  A64W(b, p, r, 0xD51B4220u | (U32)(rt & 31));
}
/* msr daifset/daifclr, #imm4 -- the immediate is a BIT MASK over {D,A,I,F}, not a value, and
 * #2 is the I bit alone: the IRQ enable that mstatus.MIE names on the reference. */
static void A64MsrDaifSet(U8 *b, U8 **p, I64 *r, int imm4) {
  A64W(b, p, r, 0xD50340DFu | ((U32)(imm4 & 15) << 8));
}
static void A64MsrDaifClr(U8 *b, U8 **p, I64 *r, int imm4) {
  A64W(b, p, r, 0xD50340FFu | ((U32)(imm4 & 15) << 8));
}
static void A64Yield(U8 *b, U8 **p, I64 *r) { A64W(b, p, r, 0xD503203Fu); }
static void A64Wfi(U8 *b, U8 **p, I64 *r)   { A64W(b, p, r, 0xD503207Fu); }
/* IC_INVLPG's pieces. TLBI's operand is VA[55:12] in bits [43:0], so the address is first
 * extracted with ubfx #12,#44 (UBFM immr=12 imms=55). vaae1is is the ALL-ASID, inner-shareable
 * form: an unaligned address's low bits never reach an ASID field. dsb ishst orders a page-table
 * write before the flush; dsb ish + isb make the flush complete before the next fetch. */
static void A64UbfxPage(U8 *b, U8 **p, I64 *r, int rd, int rn) {
  A64W(b, p, r, 0xD3400000u | (12u << 16) | (55u << 10) | ((U32)(rn & 31) << 5) | (U32)(rd & 31));
}
static void A64TlbiVaae1is(U8 *b, U8 **p, I64 *r, int rt) { A64W(b, p, r, 0xD5088360u | (U32)(rt & 31)); }
/* mrs xt, cntvct_el0: the generic timer's virtual count, readable at EL1 (and EL0 when
 * CNTKCTL allows). IC_GET_TSC's read. */
static void A64MrsCntvct(U8 *b, U8 **p, I64 *r, int rt) { A64W(b, p, r, 0xD53BE040u | (U32)(rt & 31)); }
/* mrs xt, <sysreg> / msr <sysreg>, xt: the system registers the ASP and BSP bodies touch --
 * CPUId's identification registers (Kernel/Arch/arm64/ArchUtils.HC), the generic timer
 * (Kernel/Drv/Arm64GenTimer.HC), and the EL1 exception state the trap vector and its
 * recovery read and write (Kernel/Arch/arm64/ArchTrap.HC). Each entry is the whole MRS word
 * minus Rt; MSR is the same word with the L bit (21) clear. `rw` 0 = read-only, so `msr` to an
 * ID register is a compile error rather than an UNDEFINED instruction at run time. A NAME
 * table rather than an S3_x_Cy_Cz_w parser, so a register the port never uses cannot be
 * spelled by accident. */
static const struct { const char *name; U32 enc; int rw; } kA64IdReg[] = {
  { "midr_el1",         0xD5380000u, 0 },
  { "mpidr_el1",        0xD53800A0u, 0 },
  { "id_aa64pfr0_el1",  0xD5380400u, 0 },
  { "id_aa64isar0_el1", 0xD5380600u, 0 },
  { "cntfrq_el0",       0xD53BE000u, 0 },
  { "currentel",        0xD5384240u, 0 },
  { "sctlr_el1",        0xD5381000u, 1 },
  { "spsr_el1",         0xD5384000u, 1 },
  { "elr_el1",          0xD5384020u, 1 },
  { "sp_el0",           0xD5384100u, 1 },
  { "esr_el1",          0xD5385200u, 1 },
  { "far_el1",          0xD5386000u, 1 },
  { "vbar_el1",         0xD538C000u, 1 },
  { "tpidr_el1",        0xD538D080u, 1 },
  { "cntv_tval_el0",    0xD53BE300u, 1 },
  { "cntv_ctl_el0",     0xD53BE320u, 1 },
  { "cntv_cval_el0",    0xD53BE340u, 1 },
  { "nzcv",             0xD53B4200u, 1 },   /* the flags, as a register (the asm stepper carries them) */
};
#define A64_SYSREG_N ((int)(sizeof kA64IdReg / sizeof kA64IdReg[0]))
static int A64IdRegFind(const char *name) {
  for (int i = 0; i < A64_SYSREG_N; i++)
    if (AsmTextEq(name, kA64IdReg[i].name)) return i;
  return -1;
}
static void A64MrsId(U8 *b, U8 **p, I64 *r, int rt, int which) {
  A64W(b, p, r, kA64IdReg[which].enc | (U32)(rt & 31));
}
static void A64MsrSys(U8 *b, U8 **p, I64 *r, int which, int rt) {
  A64W(b, p, r, (kA64IdReg[which].enc & ~0x00200000u) | (U32)(rt & 31));
}
/* eret: return from the exception -- pc = ELR_EL1, PSTATE = SPSR_EL1. */
static void A64Eret(U8 *b, U8 **p, I64 *r) { A64W(b, p, r, 0xD69F03E0u); }
static void A64DsbIshst(U8 *b, U8 **p, I64 *r) { A64W(b, p, r, 0xD5033A9Fu); }
static void A64DsbIsh(U8 *b, U8 **p, I64 *r)   { A64W(b, p, r, 0xD5033B9Fu); }
static void A64Isb(U8 *b, U8 **p, I64 *r)      { A64W(b, p, r, 0xD5033FDFu); }

/* ── THE `lock` STATEMENT: load-exclusive / store-exclusive ─────────────────────────────────
 *
 * The reference does this in ONE instruction, `amoswap.d.aq`, and this arm cannot: AArch64
 * has no atomic swap before ARMv8.1's LSE (`swpal`), and the exec harness runs
 * `-cpu cortex-a57`, which is v8.0. So the acquire is the classic exclusive-monitor loop,
 * and it is the clearest demonstration in this tree of what the RISC-V A extension's single
 * AMO is standing in for. The three encoders below carry the acquire/release semantics in
 * the instruction (the `a` in LDAXR, the `l` in STLXR and STLR); the plain LDXR/STXR pair is
 * one bit away and would compile, run and pass every row this corpus has, which is why all
 * three have catalog rows.
 *
 * Load/store-exclusive layout: size[31:30] 001000[29:24] o2[23] L[22] o1[21] Rs[20:16]
 * o0[15] Rt2[14:10] Rn[9:5] Rt[4:0]. o0 is the acquire/release bit. */
static void A64Ldaxr(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A64W(b, p, r, 0xC85FFC00u | ((U32)(rn & 31) << 5) | (U32)(rt & 31));
}
static void A64Stlxr(U8 *b, U8 **p, I64 *r, int rs, int rt, int rn) {
  A64W(b, p, r, 0xC800FC00u | ((U32)(rs & 31) << 16) | ((U32)(rn & 31) << 5) | (U32)(rt & 31));
}
/* The BYTE exclusives, for IC_LOCK_BT*: a byte-wide reservation is what makes those ops free of
 * any byte-order question (the bit is (bit&7) of ONE byte), so no word or shift is involved. */
static void A64Ldaxrb(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A64W(b, p, r, 0x085FFC00u | ((U32)(rn & 31) << 5) | (U32)(rt & 31));
}
static void A64Stlxrb(U8 *b, U8 **p, I64 *r, int rs, int rt, int rn) {
  A64W(b, p, r, 0x0800FC00u | ((U32)(rs & 31) << 16) | ((U32)(rn & 31) << 5) | (U32)(rt & 31));
}
static void A64Stlr(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A64W(b, p, r, 0xC89FFC00u | ((U32)(rn & 31) << 5) | (U32)(rt & 31));
}

/* The three-register logical ops, plus ORN, which is how `~x` is spelled (`mvn` is ORN with
 * xzr). Register 31 is XZR in all of these -- a data-processing form -- which is the aliasing
 * regs.h refuses to hide in the role map. */
/* The forms Kernel/Arch/arm64/ArchCall.HC's Call needs and no lowering does (T2): a frame
 * record push/pop by writeback pair, cbz, and the I-cache invalidate before jumping to code
 * that was just written. Each has a catalog row. */
static int A64PairWb(U8 *b, U8 **p, I64 *r, int load, int pre, int rt1, int rt2, int rn, I64 off) {
  if (off % 8 || off < -512 || off > 504) return 1;
  U32 base = load ? (pre ? 0xA9C00000u : 0xA8C00000u) : (pre ? 0xA9800000u : 0xA8800000u);
  A64W(b, p, r, base | ((U32)((off / 8) & 0x7F) << 15) | ((U32)(rt2 & 31) << 10) |
                ((U32)(rn & 31) << 5) | (U32)(rt1 & 31));
  return 0;
}
static int A64Cbz(U8 *b, U8 **p, I64 *r, int rt, I64 target, int nz) {
  I64 off = target - *r, d = off >> 2;
  int bad = (off & 3) ? 2 : (d < -(1 << 18) || d > (1 << 18) - 1) ? 1 : 0;
  A64W(b, p, r, (nz ? 0xB5000000u : 0xB4000000u) | ((U32)(d & 0x7FFFF) << 5) | (U32)(rt & 31));
  return bad;
}
static void A64IcIallu(U8 *b, U8 **p, I64 *r) { A64W(b, p, r, 0xD508751Fu); }
/* dc cvau, xt: clean the data-cache line holding [xt] to the point of unification -- the step
 * BEFORE `ic iallu` when code was written through the D-cache (the arm64 trap vector is copied
 * into place at run time, Kernel/Arch/arm64/ArchTrap.HC). QEMU's caches are coherent, so only a
 * board shows a missing one. */
static void A64DcCvau(U8 *b, U8 **p, I64 *r, int rt) { A64W(b, p, r, 0xD50B7B20u | (U32)(rt & 31)); }

enum { A64_AND = 0x8A000000u, A64_ORR = 0xAA000000u, A64_EOR = 0xCA000000u, A64_ORN = 0xAA200000u,
       A64_BIC = 0x8A200000u };
static void A64Logic(U8 *b, U8 **p, I64 *r, U32 op, int rd, int rn, int rm) {
  A64W(b, p, r, op | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}

/* FLOATING POINT, and the first FP instructions this backend emits at all. AArch64 is one of
 * the two arms here that converts a 64-BIT integer in a single instruction -- `scvtf` and
 * `fcvtzs` take a general register directly -- so there is nothing to assemble from halves.
 * The F64 contract is unchanged: a double LIVES in an integer register as its raw pattern and
 * only visits v0/v1 for the duration of an operation.
 *
 * All four transfer forms share one shape, `base | Rn<<5 | Rd`, and differ only in the opcode
 * field that says WHICH of the two registers is the FP one -- so one helper encodes them and
 * the catalog rows below are what distinguish them. Getting `rmode` wrong turns `fcvtzs`
 * (truncate toward zero) into a round-to-nearest convert, which agrees with rv64 on every
 * value that has no fractional part. */
#define A64_SCVTF    0x9E620000u   /* scvtf  d<Rd>, x<Rn>   signed i64 -> double          */
#define A64_FCVTZS   0x9E780000u   /* fcvtzs x<Rd>, d<Rn>   double -> i64, toward zero    */
/* The other two rounding modes Floor and Round need (Kernel/Arch/arm64/ArchUtils.HC). Only
 * rmode/opcode differ from FCVTZS, which is the neighbour the catalog separates. */
#define A64_FCVTMS   0x9E700000u   /* fcvtms x<Rd>, d<Rn>   double -> i64, toward -inf    */
#define A64_FCVTAS   0x9E640000u   /* fcvtas x<Rd>, d<Rn>   double -> i64, nearest, ties away */
#define A64_FMOV_X2F 0x9E670000u   /* fmov   d<Rd>, x<Rn>   raw bits, no conversion       */
#define A64_FMOV_F2X 0x9E660000u   /* fmov   x<Rd>, d<Rn>   raw bits, no conversion       */
#define A64_FADD     0x1E602800u   /* fadd   d<Rd>, d<Rn>, d<Rm>                          */
/* FP data-processing, 2 source, double (size=01). Bits 15:12 pick the operation:
 * 0000 FMUL, 0001 FDIV, 0010 FADD, 0011 FSUB -- so these four differ by one nibble, which is
 * exactly the kind of neighbour the encoder catalog exists to separate. */
#define A64_FSUB     0x1E603800u
#define A64_FMUL     0x1E600800u
#define A64_FDIV     0x1E601800u
/* One-operand FP ops, the A64FpXfer shape (rd, rn). No lowering uses them: Sqrt/Sqr/Abs are
 * per-ISA functions in Kernel/Arch/arm64/ArchF64.HC, written in this arm's asm (T2). */
#define A64_FSQRT    0x1E61C000u   /* fsqrt  d<Rd>, d<Rn>                                  */
#define A64_FABS     0x1E60C000u   /* fabs   d<Rd>, d<Rn>                                  */
#define A64_FNEG     0x1E614000u   /* fneg   d<Rd>, d<Rn>                                  */

/* FCMP Dn, Dm sets NZCV; UNORDERED gives N=0 Z=0 C=1 V=1. That is why the conditions below are
 * MI and LS rather than the LT and LE a reader expects: LT is `N != V`, which unordered makes
 * TRUE, and LE likewise. GT (`Z==0 && N==V`) and GE (`N==V`) are already false when unordered,
 * so they need no substitute, and NE is TRUE when unordered -- which is exactly what IC_FNOT_EQU
 * wants. Picking LT/LE here would pass every ordered row in x_f64_cmp.hc and fail only its ten
 * NaN rows. */
#define A64_FCMP     0x1E602000u
static void A64FpCmp(U8 *b, U8 **p, I64 *r, int dn, int dm) {
  A64W(b, p, r, A64_FCMP | ((U32)dm << 16) | ((U32)dn << 5));
}
#define A_FD0 0
#define A_FD1 1
#define A_FD2 2   /* the quotient, which must survive the convert round trip */
static void A64FpXfer(U8 *b, U8 **p, I64 *r, U32 base, int rd, int rn) {
  A64W(b, p, r, base | ((U32)rn << 5) | (U32)rd);
}
static void A64FpBin(U8 *b, U8 **p, I64 *r, U32 base, int rd, int rn, int rm) {
  A64W(b, p, r, base | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}
/* neg Xd, Xm — SUB with xzr as the first operand. */
static void A64Neg(U8 *b, U8 **p, I64 *r, int rd, int rm) { A64AddSubReg(b, p, r, rd, A_XZR_SP, rm, 1); }

/* mul = MADD with xzr as the addend; the remainder needs MSUB after a divide. */
static void A64Mul(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm) {
  A64W(b, p, r, 0x9B007C00u | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}
static void A64Msub(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm, int ra) {
  A64W(b, p, r, 0x9B008000u | ((U32)rm << 16) | ((U32)ra << 10) | ((U32)rn << 5) | (U32)rd);
}
static void A64Div(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm, int sgn) {
  A64W(b, p, r, (sgn ? 0x9AC00C00u : 0x9AC00800u) | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}
/* Variable shifts. IC_SHR is ARITHMETIC and IC_USHR is logical -- taken from the RISC-V
 * encodings, not from the ICs' names, because the difference shows only on negative values. */
enum { A64_LSL = 0x9AC02000u, A64_LSR = 0x9AC02400u, A64_ASR = 0x9AC02800u };
static void A64ShiftReg(U8 *b, U8 **p, I64 *r, U32 op, int rd, int rn, int rm) {
  A64W(b, p, r, op | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}

/* cmp: SUBS with xzr as the destination, so only the flags change. */
static int A64CmpImm(U8 *b, U8 **p, I64 *r, int rn, I64 imm) {
  if (imm < 0 || imm > 0xFFF) return 1;
  A64W(b, p, r, 0xF1000000u | ((U32)imm << 10) | ((U32)rn << 5) | (U32)A_XZR_SP);
  return 0;
}
static void A64CmpReg(U8 *b, U8 **p, I64 *r, int rn, int rm) {
  A64W(b, p, r, 0xEB000000u | ((U32)rm << 16) | ((U32)rn << 5) | (U32)A_XZR_SP);
}

/* AArch64 condition codes. */
enum { A64_EQ = 0, A64_NE, A64_HS, A64_LO, A64_MI, A64_PL, A64_VS, A64_VC,
       A64_HI, A64_LS, A64_GE, A64_LT, A64_GT, A64_LE, A64_AL };

/* cset Xd, <cond> — CSINC Xd, xzr, xzr, INVERTED cond. The inversion is in the encoding, not
 * in the caller: passing the condition you want and having to remember to flip it is exactly
 * the kind of detail that produces an answer that is right for positive numbers only. */
static void A64Cset(U8 *b, U8 **p, I64 *r, int rd, int cond) {
  A64W(b, p, r, 0x9A9F07E0u | ((U32)(cond ^ 1) << 12) | (U32)rd);
}

/* b.<cond> — imm19 words, same "report, do not refuse" rule as A64Branch. */
static int A64BCond(U8 *b, U8 **p, I64 *r, int cond, I64 target) {
  I64 off = target - *r;
  I64 d = off >> 2;
  int bad = (off & 3) ? 2 : (d < -(1 << 18) || d > (1 << 18) - 1) ? 1 : 0;
  A64W(b, p, r, 0x54000000u | ((U32)(d & 0x7FFFF) << 5) | (U32)cond);
  return bad;
}

/* Sign/zero extension from a narrower width, as SBFM/UBFM. HolyC gets its narrowing from
 * typed stores and the extending loads that follow, so this is what a RETURN of a declared
 * narrow type needs -- the x86 backend's comment records the bug that omitting it caused. */
static int A64Extend(U8 *b, U8 **p, I64 *r, int rd, int rn, int bits, int sgn) {
  U32 imms;
  switch (bits) { case 8: imms = 7; break; case 16: imms = 15; break; case 32: imms = 31; break;
                  default: return 1; }
  A64W(b, p, r, (sgn ? 0x93400000u : 0xD3400000u) | (imms << 10) | ((U32)rn << 5) | (U32)rd);
  return 0;
}

/* The address of a PLANTED GLOBAL (__try_top, __task, Fs) into rd, PC-relative into the data
 * section, exactly as IC_IMM_I64's ICF_GLBL_ADDR path does it.
 *
 * It REFUSES rather than falling back to the absolute address. The reference's EmitGlobalAddr
 * ends in `EmitLoadImm64(rd, g->data_addr)` when there is no AOT layout -- which is a HOST
 * pointer, correct for the in-process REPL that path exists for and meaningless on a cross
 * target, where it would compile clean and jump somewhere arbitrary. A missing global gives 0
 * there, which is worse: a store through null. Both become refusals here, which is the
 * direction a new arm should fail in.
 *
 * Returns 0 ok, 1 out of range on the final pass, 2 no addressable global. */
/* add xd, xn, wm, sxtw: the extended-register add A64AdrFar ends with, also an asm{} form. */
static void A64AddSxtw(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm) {
  A64W(b, p, r, 0x8B20C000u | ((U32)rm << 16) | ((U32)rn << 5) | (U32)rd);
}
static int A64Adr(U8 *b, U8 **p, I64 *r, int rd, I64 target);
static int A64AdrFar(U8 *b, U8 **p, I64 *r, int rd, I64 target);
static int A64GlblAddr(U8 *b, U8 **p, I64 *r, Compiler *cc, int rd, CHashGlblVar *g, I64 data_base) {
  I64 goff = 0;
  if (!g || !HolyAotGlobalBlobOff(cc, (I64)g->data_addr, data_base, &goff)) return 2;
  return (A64AdrFar(b, p, r, rd, goff) && b) ? 1 : 0;
}

/* adr Xd, target — PC-relative, +-1 MiB, byte granular. */
static int A64Adr(U8 *b, U8 **p, I64 *r, int rd, I64 target) {
  I64 d = target - *r;
  int bad = (d < -(1 << 20) || d > (1 << 20) - 1) ? 1 : 0;   /* report, do not refuse: see A64Branch */
  A64W(b, p, r, 0x10000000u | ((U32)(d & 3) << 29) | ((U32)((d >> 2) & 0x7FFFF) << 5) | (U32)rd);
  return bad;
}

/* rd = the blob offset `target`, PC-relative at up to +-2 GiB:
 *   adr rd, . ; movz x16, #lo ; movk x16, #hi, lsl #16 ; add rd, rd, w16, sxtw
 *
 * WHY NOT `adr`: it reaches +-1 MiB, and the kernel REPL image is 3.5 MB, so its first global
 * past 1 MiB refused the whole image ("global is further than ADR's +-1 MiB").
 *
 * WHY NOT `adrp; add`: adrp counts 4 KiB PAGES of the address the code RUNS at, so the page
 * delta computed here from blob offsets is right only if the blob loads on a 4 KiB boundary.
 * Nothing in this tree guarantees that for every loader, and the failure would be silent.
 * This form assumes nothing about the load address: `adr rd, .` reads the PC, and the delta
 * from that word to the target is a compile-time constant.
 *
 * ALWAYS FOUR WORDS, whatever the distance. The sizing pass places labels at sentinel
 * addresses (the lesson of m68k's PC reach), so a form whose LENGTH depended on the distance
 * would size one way and emit another. x16 is AAPCS64's IP0, which no other lowering here uses.
 *
 * Returns 1 if the delta does not fit in 32 signed bits (report, do not refuse: see A64Branch). */
static int A64AdrFar(U8 *b, U8 **p, I64 *r, int rd, I64 target) {
  I64 d = target - *r;                       /* from word 0, the adr */
  int bad = (d < -((I64)1 << 31) || d > ((I64)1 << 31) - 1) ? 1 : 0;
  A64W(b, p, r, 0x10000000u | (U32)rd);                                        /* adr rd, .  */
  A64W(b, p, r, 0xD2800000u | ((U32)(d & 0xFFFF) << 5) | (U32)A_X16);          /* movz       */
  A64W(b, p, r, 0xF2A00000u | ((U32)((d >> 16) & 0xFFFF) << 5) | (U32)A_X16);  /* movk lsl16 */
  A64AddSxtw(b, p, r, rd, rd, A_X16);                                         /* add sxtw   */
  return bad;
}

/* THE EVAL SLOT'S SIZE, READ FROM THE DESCRIPTOR -- `slot_size`'s first reader anywhere in the
 * tree (docs/MULTIARCH.md §3o). It is 16 on this arm, not 8, and every place that converts
 * between slots and bytes below goes through it: the push/pop pair, IC_END_EXP's unwind and
 * IC_EVAL_DROP's rescale. A module static for the same reason the RISC-V backend has them --
 * one backend is live per compile until the `Em` context lands (M4d). */
/* A FRAME QUANTITY IS NOT AN IMMEDIATE QUESTION, so it does not get an immediate-shaped
 * refusal. Every `sp`/`fp` adjustment and every `fp + local_offset` goes through here.
 *
 * TWO IMMEDIATES, NOT A REGISTER, AND THAT IS THE WHOLE POINT. The first version did what
 * A64AddSubImm's own closing comment suggests -- "caller materialises the constant and uses
 * the register form" -- and it was WRONG on this arm in a way that assembled silently:
 *
 *     cb0a03ff   neg  xzr, x10        <- meant to be  sub sp, sp, x10
 *     8b0a03fd   add  x29, xzr, x10   <- meant to be  add x29, sp, x10
 *
 * In the shifted-REGISTER form of add/sub, register 31 is XZR and there is no way to say SP;
 * only the immediate and extended-register forms can name it. regs.h already refuses to put
 * that aliasing in the role map for exactly this reason. The blob compiled, every other
 * oracle case still passed, and the one deep-frame case jumped to address 0.
 *
 * `add/sub #imm12` and its `LSL #12` sibling together cover any 24-bit value in TWO
 * instructions -- which is what the refusal this replaced already claimed ("frame larger than
 * a 24-bit immediate") -- with no scratch register and no SP problem. A frame is 16-aligned
 * and so is each half, so the intermediate `sp` stays 16-aligned, which SCTLR_EL1.SA requires.
 *
 * It replaced six sites that refused instead, with two measured boundaries behind them:
 * arm64 compiled a 2048-byte frame and refused 4096, and arm32's was not a boundary at all
 * but a HOLE -- 1008 ok, 1016 refused, 1024 ok, 1032 refused, 1040 ok, 2400 ok, 4096 refused
 * -- because an A32 immediate is an 8-bit value rotated by an even amount. Adding one I64 to
 * a function could make it uncompilable and removing it could fix it. */
static int A64FrameAdj(U8 *b, U8 **p, I64 *r, int rd, int rn, I64 imm, int sub) {
  I64 m = imm < 0 ? -imm : imm, hi, lo;
  int rt;
  if (imm < 0) sub = !sub;
  if (m > 0xFFFFFF) return 1;            /* beyond the two forms together: the caller refuses */
  hi = m & ~(I64)0xFFF;
  lo = m & 0xFFF;
  /* SP IS NEVER LEFT POINTING ABOVE THE FRAME IT IS RE-AIMING AT. Two steps straight into
   * `sp` would, for one instruction, put it at `fp - hi` -- ABOVE the saved lr/fp at
   * `fp - fa` that IC_LEAVE is about to load. Nothing in the oracle can see that (the
   * harnesses take no interrupts), but anything that pushes on this stack in that window
   * overwrites the frame, so the halves accumulate in a scratch and land on `sp` once.
   * A_SCR1 is x11, distinct from A_ACC (x9), so the return value survives. */
  rt = rd == A_SP && hi && lo ? A_SCR1 : rd;
  if (hi) {
    if (A64AddSubImm(b, p, r, rt, rn, hi, sub)) return 1;
    rn = rt;                             /* accumulate the low half onto the result */
  }
  if (lo || !hi) {
    if (A64AddSubImm(b, p, r, rt, rn, lo, sub)) return 1;
  }
  if (rt != rd) return A64AddSubImm(b, p, r, rd, rt, 0, 0);   /* mov sp, x11 */
  return 0;
}

static I64 g_slot = 16;

/* Acquire the one `lock` word: spin until the exclusive store of 1 succeeds against a word
 * that read as 0.  Three scratch registers suffice because STLXR does not modify its source,
 * so the 1 is materialised once outside the loop and x11 is reused for both the loaded value
 * and the store's status.  Returns non-zero (and is refused by the caller) only if the
 * backward branch does not reach, which at this size it cannot. */
static int A64LockEnter(U8 *b, U8 **p, I64 *r, I64 addr) {
  int bad = 0;
  A64MovAddr(b, p, r, A_SCR0, addr);
  A64MovImm(b, p, r, A_SCR2, 1);
  I64 loop = *r;
  A64Ldaxr(b, p, r, A_SCR1, A_SCR0);
  bad |= A64CmpImm(b, p, r, A_SCR1, 0);
  bad |= A64BCond(b, p, r, A64_NE, loop);        /* someone holds it -- read again          */
  A64Stlxr(b, p, r, A_SCR1, A_SCR2, A_SCR0);
  bad |= A64CmpImm(b, p, r, A_SCR1, 0);
  bad |= A64BCond(b, p, r, A64_NE, loop);        /* monitor lost -- start over              */
  return bad;
}

/* Release: STLR of xzr. The store-release is what the reference spells `.rl` on its amoswap;
 * a plain STR would pass every row in the corpus and be wrong on real hardware. */
static void A64LockLeave(U8 *b, U8 **p, I64 *r, I64 addr) {
  A64MovAddr(b, p, r, A_SCR0, addr);
  A64Stlr(b, p, r, A_XZR_SP, A_SCR0);            /* register 31 is xzr in this form         */
}

static void A64BeginCompile(Compiler *cc) { g_slot = cc->tgt->slot_size; }
static void A64BeginPass(Compiler *cc)    { (void)cc; }   /* no per-pass state yet    */

static int A64Refuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target arm64: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

/* The frameless-expression prologue (the REPL/JIT path). Refusing is REQUIRED, not lazy: this
 * hook runs before the IC walk, so a backend that skipped it while its ICs lowered would emit
 * an expression that never saved the link register. x86-64 has this implemented and still
 * unreachable by any host entry point; see docs/MULTIARCH.md §3l. */
static int A64EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target arm64: no frameless-expression prologue yet\n");
  return 1;
}

static int A64EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;   /* no out-of-line helpers on this arm */
}

/* The eval stack: one value per 16-byte slot, in the low 8 bytes, so `sp` is 16-aligned at
 * every instruction boundary (see the SCTLR_EL1.SA note at the top of this file). */
static void A64Push(U8 *b, U8 **p, I64 *r, I64 *psd, int rd) {
  A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 1);
  A64MemImm(b, p, r, rd, A_SP, 0, 0);
  (*psd)++;
}
static void A64Pop(U8 *b, U8 **p, I64 *r, I64 *psd, int rd) {
  A64MemImm(b, p, r, rd, A_SP, 0, 1);
  A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 0);
  (*psd)--;
}

/* Typed load and store through an address register, choosing the width from the IC's
 * pointed-to type. The width is not decoration: a 64-bit read-modify-write on a narrow struct
 * member corrupts its NEIGHBOUR, which is the bug the RISC-V and x86 backends both carry a
 * note about. Returns nonzero if the width or the offset has no encoding here. */
static int A64TypedMem(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load, U8 pty) {
  switch (pty) {
    /* RT_F64 is EIGHT BYTES and nothing else: F64 travels as its raw pattern in integer
     * registers here, so an F64 slot is an I64 slot. x86-64 reaches the same answer through
     * its `default:` -- a silent 64-bit fallback -- which is why THIS arm's explicit refusal
     * is what found the missing row rather than a wrong answer finding it later. */
    case 0: case RT_I64: case RT_U64: case RT_F64:
      return A64MemImm(b, p, r, rt, rn, off, load);
    case RT_I8:  return A64MemNarrow(b, p, r, rt, rn, off, load, 8, 1);
    case RT_U8:  return A64MemNarrow(b, p, r, rt, rn, off, load, 8, 0);
    case RT_I16: return A64MemNarrow(b, p, r, rt, rn, off, load, 16, 1);
    case RT_U16: return A64MemNarrow(b, p, r, rt, rn, off, load, 16, 0);
    case RT_I32: return A64MemNarrow(b, p, r, rt, rn, off, load, 32, 1);
    case RT_U32: return A64MemNarrow(b, p, r, rt, rn, off, load, 32, 0);
    default: return 1;
  }
}

/* A FRAME SLOT AT A DEPTH THE OFFSET FORMS CANNOT REACH. This arm's NEGATIVE offsets are its
 * narrowest form -- `stur`/`ldur` cover -256..255 and the scaled form is unsigned only -- and
 * a local lives at a negative offset from fp, so a frame deeper than 256 bytes puts its own
 * locals out of reach. Measured: the frame fix above let a 4800-byte frame through the
 * prologue, and the first `I64 t;` in it then refused at IC_ASSIGN.
 *
 * Same answer as everywhere else in this file: compute the address and access at 0. A_SCR1
 * holds it; it is free at both call sites, where the value is in A_ACC, just popped or about
 * to be pushed. */
static int A64FrameMem(U8 *b, U8 **p, I64 *r, int rt, I64 off, int load, U8 pty) {
  if (!A64TypedMem(b, p, r, rt, A_FP, off, load, pty)) return 0;
  if (A64FrameAdj(b, p, r, A_SCR1, A_FP, off, 0)) return 1;
  return A64TypedMem(b, p, r, rt, A_SCR1, 0, load, pty);
}

/* Compound assignment (`x op= v`). The eval stack holds [..., lvalue ADDRESS, rhs]: load
 * through the address, apply, store back, and leave the new value in ACC and pushed, because
 * an assignment is an expression. The arithmetic stays 64-bit; only the load and store narrow. */
static int A64CompoundAssign(U8 *b, U8 **p, I64 *r, I64 *psd, U8 ic_code, U8 pty) {
  if (*psd >= 2) A64Pop(b, p, r, psd, A_SCR1);          /* rhs                            */
  else           A64MovReg(b, p, r, A_SCR1, A_ACC);     /* rhs was never pushed           */
  A64MemImm(b, p, r, A_SCR0, A_SP, 0, 1);               /* the lvalue address             */
  A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 0);
  if (*psd > 0) (*psd)--;
  if (A64TypedMem(b, p, r, A_ACC, A_SCR0, 0, 1, pty)) return 1;
  switch (ic_code) {
    case IC_ADD_EQU: A64AddSubReg(b, p, r, A_ACC, A_ACC, A_SCR1, 0); break;
    case IC_SUB_EQU: A64AddSubReg(b, p, r, A_ACC, A_ACC, A_SCR1, 1); break;
    case IC_AND_EQU: A64Logic(b, p, r, A64_AND, A_ACC, A_ACC, A_SCR1); break;
    case IC_OR_EQU:  A64Logic(b, p, r, A64_ORR, A_ACC, A_ACC, A_SCR1); break;
    case IC_XOR_EQU: A64Logic(b, p, r, A64_EOR, A_ACC, A_ACC, A_SCR1); break;
    case IC_MUL_EQU: A64Mul(b, p, r, A_ACC, A_ACC, A_SCR1); break;
    case IC_DIV_EQU: A64Div(b, p, r, A_ACC, A_ACC, A_SCR1, 1); break;
    case IC_MOD_EQU: A64Div(b, p, r, A_SCR2, A_ACC, A_SCR1, 1);
                     A64Msub(b, p, r, A_ACC, A_SCR2, A_SCR1, A_ACC); break;
    /* The four F64 compound assignments. EVERYTHING AROUND THE OPERATION IS THE INTEGER
     * PATH'S -- the same address peeked off the eval stack, the same typed load and store
     * (RT_F64 is eight bytes and nothing else, so it takes the 64-bit row), the same push at
     * the end -- and only the three instructions in the middle differ. That is the point:
     * `x op= y` and `x = x op y` then agree by construction rather than by review, which is
     * the same reason arm32 and m68k re-enter the plain binary IC instead of copying its
     * arithmetic into a second place.
     *
     * It also means the DEPTH question is already answered. The prologue above takes the rhs
     * off the stack at depth >= 2 and out of ACC below that; whatever this arm does for
     * `i += 1` it now does for `f += 1.0`, and no path exists here that the integer corpus
     * has not already walked. */
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU: {
      U32 fop = ic_code == IC_FADD_EQU ? A64_FADD : ic_code == IC_FSUB_EQU ? A64_FSUB
              : ic_code == IC_FMUL_EQU ? A64_FMUL : A64_FDIV;
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);      /* the OLD value, just loaded    */
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);     /* the rhs                       */
      A64FpBin(b, p, r, fop, A_FD0, A_FD0, A_FD1);         /* *addr OP rhs, in THAT order   */
      A64FpXfer(b, p, r, A64_FMOV_F2X, A_ACC, A_FD0);
      break;
    }
    default:
      /* IC_SHL_EQU / IC_SHR_EQU. RISC-V emits an ARITHMETIC right shift for SHR_EQU, so this
       * does too -- the difference shows only on a negative destination. */
      A64ShiftReg(b, p, r, ic_code == IC_SHL_EQU ? A64_LSL : A64_ASR, A_ACC, A_ACC, A_SCR1);
      break;
  }
  if (A64TypedMem(b, p, r, A_ACC, A_SCR0, 0, 0, pty)) return 1;
  A64Push(b, p, r, psd, A_ACC);
  return 0;
}

/* ++ and --. IC_PP_/IC_MM_ are the PRE forms and IC__PP/IC__MM the POST ones (the underscore
 * marks the operand's side). The address arrives in ACC unpushed, and `delta` is a POINTER
 * STEP, so for a pointer it can be a whole struct's size. */
static int A64IncDec(U8 *b, U8 **p, I64 *r, I64 *psd, I64 delta, Bool post, U8 pty) {
  A64MovReg(b, p, r, A_SCR0, A_ACC);                    /* address   */
  if (A64TypedMem(b, p, r, A_SCR1, A_SCR0, 0, 1, pty)) return 1;   /* old value */
  A64MovReg(b, p, r, A_ACC, A_SCR1);
  if (A64AddSubImm(b, p, r, A_ACC, A_ACC, delta, 0)) {
    A64MovImm(b, p, r, A_SCR2, delta);
    A64AddSubReg(b, p, r, A_ACC, A_ACC, A_SCR2, 0);
  }
  if (A64TypedMem(b, p, r, A_ACC, A_SCR0, 0, 0, pty)) return 1;    /* store the NEW value */
  if (post) A64MovReg(b, p, r, A_ACC, A_SCR1);                     /* yield the OLD one   */
  A64Push(b, p, r, psd, A_ACC);
  return 0;
}

/* The frame, in the frontend's layout -- NOT a layout of this backend's choosing. `IC_ENTER`'s
 * operand gives the argument count and the locals' size, and `host/parser.c` has already
 * assigned every local an offset relative to the FRAME POINTER using f = 16 + rp*8 + l. So
 * those numbers are fixed; the only freedom here is the alignment of `sp`. */
static I64 A64Frame(CIntermediateCode *ic, I64 *n_out) {
  I64 n = ic->ic_data & 0xffffffff, l = ic->ic_data >> 32;
  I64 rp = n > 8 ? 8 : n;
  if (n_out) *n_out = n;
  return 16 + rp * 8 + l;
}

/* ── A CALL'S ARGUMENTS: x0-x7, THEN THE SECOND BLOCK ─────────────────────────────────────
 *
 * The eval stack holds argument 0 at the HIGHEST slot and argument argc-1 at sp, one per
 * 16-byte slot. The first eight load into x0-x7. Arguments 9 and up must be where the
 * callee's frontend offsets point: fp+0, fp+8, ... with fp = the sp AT THE CALL -- an 8-BYTE
 * stride, not this arm's 16-byte eval slot, because the offsets are the frontend's.
 *
 * So the block is PACKED: B = (argc-8)*8 bytes, rounded up to 16 so sp stays aligned
 * (SCTLR.SA). It is built at the TOP of the region the eval slots occupy, so sp only rises:
 * new sp = sp + argc*16 - B, and argument 9+j goes to new sp + j*8. Every source is a slot
 * at or below (argc-9)*16 + 8 and every destination is at or above argc*16 - B, so they are
 * disjoint while B < 144 -- up to 24 arguments, past which this refuses rather than copying
 * over a slot it has not read.
 *
 * Returns the bytes the CALLER drops after the branch (B, or 0), or -1. */
static I64 g_a64_drop;
static I64 A64CallArgs(U8 *b, U8 **p, I64 *r, I64 *psd, I64 argc) {
  I64 nstk = argc > 8 ? argc - 8 : 0, blk = ((nstk * 8) + 15) & ~(I64)15;
  if (argc == 1) { A64Pop(b, p, r, psd, A_X0); return 0; }
  if (argc < 2) return 0;
  if (argc > 24) return -1;
  if (nstk && g_slot != 16) return -1;   /* the disjointness above assumes 16-byte slots */
  for (I64 k = 0; k < argc && k < 8; k++)
    if (A64MemImm(b, p, r, (int)k, A_SP, (argc - 1 - k) * g_slot, 1)) return -1;
  for (I64 j = 0; j < nstk; j++) {
    if (A64MemImm(b, p, r, A_SCR1, A_SP, (argc - 9 - j) * g_slot, 1)) return -1;
    if (A64MemImm(b, p, r, A_SCR1, A_SP, argc * g_slot - blk + j * 8, 0)) return -1;
  }
  A64AddSubImm(b, p, r, A_SP, A_SP, argc * g_slot - blk, 0);
  *psd -= argc;
  return blk;
}

static int A64EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
                        I64 *psd, I64 *pcf, I64 data_base, Bool is_function, Bool has_call) {
  U8 *b = buf; U8 **p = pptr; I64 *r = prip;
  U8 pty = ic->arg1_type_pointed_to ? ic->arg1_type_pointed_to : RT_I64;
  (void)is_function; (void)has_call;

  switch (ic->ic_code) {
    case IC_NOP1: case IC_NOP2:
    case IC_PUSH_RES:                 /* a marker: it does NOT change the depth */
    case IC_CALL_START: case IC_CALL_END:
      break;

    case IC_LABEL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (lb) lb->addr = *r;                  /* two-pass convergence fills forward refs */
      if (lb && lb->sd_set) *psd = lb->sd;
      break;
    }

    case IC_ENTER: {
      I64 n = 0, f = A64Frame(ic, &n);
      I64 fa = (f + 15) & ~(I64)15;           /* sp must stay 16-aligned; f need not be */
      /* ARGUMENTS 9 AND UP NEED NOTHING HERE. fp is the caller's sp, exactly as on rv64, and
       * the caller (A64CallArgs) left argument 9 at that sp, so the frontend's fp+0, fp+8, ...
       * already name them. Only x0-x7 are spilled. */
      /* A FRAME SIZE IS NOT AN IMMEDIATE QUESTION, and this refused as though it were.
       * A64AddSubImm takes `add/sub #imm12` and the `LSL #12` form, so it covers 0..4095 and
       * then only multiples of 4096 -- and its own closing comment already says what to do
       * when that fails: "caller materialises the constant and uses the register form". No
       * caller did. The refusal's TEXT said "24-bit immediate", which is what the shifted
       * form would give (16 MiB) if the low 12 bits were clear; the frame it actually
       * rejected was 4112 bytes. Measured boundary before this: ok at 2048, refused at 4096.
       *
       * A64FrameAdj needs no scratch at all (see its comment), so nothing here can disturb
       * the incoming arguments in x0-x7 that the spill loop below still reads. */
      if (A64FrameAdj(b, p, r, A_SP, A_SP, fa, 1))
        return A64Refuse("frame larger than 16 MiB", ic->ic_code);
      A64MemImm(b, p, r, A_LR, A_SP, 0, 0);   /* [sp+0]  = return address  */
      A64MemImm(b, p, r, A_FP, A_SP, 8, 0);   /* [sp+8]  = caller's frame  */
      if (A64FrameAdj(b, p, r, A_FP, A_SP, fa, 0))   /* fp = the caller's sp  */
        return A64Refuse("frame larger than 16 MiB", ic->ic_code);
      /* THE ARGUMENT SPILLS ARE FRAME-POINTER RELATIVE, not sp-relative as on x86 and RV.
       * Both of those subtract exactly f, so `[sp + 16 + i*8]` is the same address as the
       * frontend's `fp - (f - 16 - i*8)`. This arm rounds f UP for sp alignment, so the two
       * stop agreeing -- and the frontend's number is the one that is right, because it is
       * the one the function body's loads were computed from. */
      /* THE SPILL DESTINATIONS ARE ADDRESSED FROM A BASE, not from fp, for the reason the
       * frame adjustment above is not an immediate either: `-(f - 16 - i*8)` is a DEEP
       * NEGATIVE offset, and a negative offset is the narrowest form each of these arms has
       * -- 256 bytes on arm64's unscaled `stur`, 4095 on arm32's `str`. Computing
       * `base = fp - (f - 16)` once turns every destination into `base + i*8`, which is
       * small, positive, and in the widest form both arms have. It is also fewer
       * instructions than the eight that refused.
       *
       * The base register is not an argument register and must not be: x0-x7 (r0-r3 here)
       * still hold the incoming arguments this loop is spilling. */
      if (n > 0) {
        if (A64FrameAdj(b, p, r, A_SCR1, A_FP, -(f - 16), 0))
          return A64Refuse("frame larger than 16 MiB", ic->ic_code);
        for (I64 i = 0; i < n && i < 8; i++)
          if (A64MemImm(b, p, r, (int)i, A_SCR1, i * 8, 0))
            return A64Refuse("argument spill offset out of range even from the frame base",
                             ic->ic_code);
      }
      *pcf = fa;
      break;
    }

    case IC_LEAVE: {
      I64 f = A64Frame(ic, NULL);
      I64 fa = (f + 15) & ~(I64)15;
      *pcf = -1;                              /* a stale frame size would aim the next unwind wrong */
      if (A64FrameAdj(b, p, r, A_SP, A_FP, fa, 1))   /* sp = fp - fa = the frame base */
        return A64Refuse("frame larger than 16 MiB", ic->ic_code);
      A64MemImm(b, p, r, A_LR, A_SP, 0, 1);
      A64MemImm(b, p, r, A_FP, A_SP, 8, 1);
      if (A64FrameAdj(b, p, r, A_SP, A_SP, fa, 0))
        return A64Refuse("frame larger than 16 MiB", ic->ic_code);
      A64Ret(b, p, r);
      break;
    }

    case IC_IMM_I64:
    case IC_IMM_F64: {     /* the raw 64-bit pattern; rv64 shares this case label too */
      I64 goff = 0;
      if (ic->ic_flags == ICF_GLBL_ADDR &&
          HolyAotGlobalBlobOff(cc, ic->ic_data, data_base, &goff)) {
        if (A64AdrFar(b, p, r, A_ACC, goff) && b)
          return A64Refuse("global is further than +-2 GiB from the reference", ic->ic_code);
      } else {
        A64MovImm(b, p, r, A_ACC, ic->ic_data);
      }
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

      /* IC_FNEG: FLIP BIT 63. F64 travels as its raw 64-bit pattern in integer registers and
       * eval slots, so a sign change needs no FP unit -- which is why it lands in the same
       * increment as IC_IMM_F64 and before any arithmetic.
       *
       * IT DOES NOT PUSH, and that is not an oversight. The integer unary ops above pop, work
       * and push; rv64's EmitF64Op pops and leaves the result in ACC only (host/compiler.c),
       * as its binary F64 ops do, and the eval depth has to agree arm for arm or every later
       * slot address is off by one. The reference is the contract here, not the local
       * convention.
       *
       * A flip, not a SET and not an integer negate: x_float.hc has a row for each. -0.0
       * catches `0 - x`, and a double negation catches `orr bit63`. */
    case IC_FNEG:
      if (*psd > 0) A64Pop(b, p, r, psd, A_ACC);
      A64MovImm(b, p, r, A_SCR0, (I64)0x8000000000000000LL);
      A64Logic(b, p, r, A64_EOR, A_ACC, A_ACC, A_SCR0);
      /* AND THEN IT PUSHES. EmitF64Op's push is in the SHARED TAIL after its if/else, so
       * IC_FNEG pops its operand (when there is one) and pushes the flipped value back --
       * net zero, or +1 from a lone accumulator. The first version of this lowering stopped
       * at the flip, which agreed with rv64 on every x_float.hc row because each one consumed
       * the result straight out of ACC. WHAT SEES IT is which FORM of IC_ASSIGN consumes
       * the result, and the two forms differ in how hard they look at the eval stack:
       *   ICF_FRAME_SLOT (flags=0x2, destination in ic_data) pops the value ONLY IF THE
       *     STACK IS NON-EMPTY and otherwise takes it from ACC -- so a missing push is
       *     invisible. `a = -a` and `a = -*p` are this, and so is every x_float.hc row,
       *     which is why removing the push again leaves that file green at 0x1F.
       *   the general form (flags=0, data=0) REQUIRES [address, value] and refuses below
       *     depth 2. A CALL in the right-hand side makes the frontend evaluate the
       *     destination address first, so `a = Tenth()` and `a = -Tenth()` are this --
       *     the call, not the negation, is what selects it.
       * x_f64_conv.hc's `g = -FId(2.7)` is the second shape. An argument push also reads
       * the stack, so Bits(-FId(2.7)) CRASHES instead of refusing (and passes unmutated).
       * No conversion is involved; two earlier drafts of this comment said otherwise, both
       * plausible, both unmeasured. */
      A64Push(b, p, r, psd, A_ACC);
      break;

    /* THE CONVERSION ADDRESSES AN EVAL SLOT BY INDEX, AND THE STRIDE IS NOT EIGHT HERE. rv64's
     * reference lowering hard-codes `slot * 8`; this arm pushes 16 bytes a slot to keep `sp`
     * 16-aligned, so the same index is a different address. Everything else mirrors the
     * reference exactly, including the last line: converting a slot that is NOT the top leaves
     * ACC holding the wrong value, so ACC is reloaded from slot 0. The frontend emits slot 1
     * at one site only -- the LEFT operand of an F64 binary op -- which is why x_f64_conv.hc
     * has a row with the integer on the left. */
    case IC_TO_F64: case IC_TO_I64: {
      I64 off = ic->ic_data * g_slot;
      if (A64MemImm(b, p, r, A_ACC, A_SP, off, 1))
        return A64Refuse("eval slot out of reach for a conversion", ic->ic_code);
      if (ic->ic_code == IC_TO_F64) {
        A64FpXfer(b, p, r, A64_SCVTF, A_FD0, A_ACC);
        A64FpXfer(b, p, r, A64_FMOV_F2X, A_ACC, A_FD0);
      } else {
        A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);
        A64FpXfer(b, p, r, A64_FCVTZS, A_ACC, A_FD0);
      }
      A64MemImm(b, p, r, A_ACC, A_SP, off, 0);
      if (ic->ic_data) A64MemImm(b, p, r, A_ACC, A_SP, 0, 1);
      break;
    }

    /* The F64 binary ops pop RIGHT then LEFT and push one result, exactly as the integer
     * group does -- taken from EmitF64Op, not assumed, because IC_FNEG's contract is NOT the
     * integer one (it does not push). */
    case IC_FADD: case IC_FSUB: case IC_FMUL: case IC_FDIV: {
      /* LEFT ends up in FD0 and RIGHT in FD1, and the non-commutative two depend on it: the
       * reference pops right first and computes fop(left, right), so popping into the other
       * order would agree on every FADD/FMUL row and get FSUB and FDIV backwards. */
      U32 fop = ic->ic_code == IC_FADD ? A64_FADD : ic->ic_code == IC_FSUB ? A64_FSUB
              : ic->ic_code == IC_FMUL ? A64_FMUL : A64_FDIV;
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("F64 binary op with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);            /* right */
      A64Pop(b, p, r, psd, A_ACC);             /* left  */
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);
      A64FpBin(b, p, r, fop, A_FD0, A_FD0, A_FD1);
      A64FpXfer(b, p, r, A64_FMOV_F2X, A_ACC, A_FD0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    /* `a % b`, AND IT IS NOT AN INSTRUCTION ANYWHERE. The reference spells it
     * `a - trunc(a/b)*b` in five steps, THREE OF THEM ROUNDED, and every arm has to
     * replicate those exact five -- not reach for a remainder instruction.
     *
     * x86-64 HAS FPREM and m68k HAS an FMOD opmode. Both compute the EXACT remainder, which
     * is a DIFFERENT NUMBER: `1e17 % 3.0` is exactly 1.0, and three rounded steps give 0.0,
     * because a/b is far above 2^53 and the quotient it rounds to is not the true one. The
     * oracle compares bit for bit with rv64, so being more correct than the reference is a
     * failure. x_f64_mod.hc has that row.
     *
     * AND THE TRUNCATION GOES THROUGH A SIGNED 64-BIT INTEGER, not through an FP
     * round-toward-zero, which is a second thing that looks like a free choice and is not.
     * The integer round trip DESTROYS THE SIGN OF A ZERO and fcvtzs does not keeps it:
     *   reference:  -0.0/3.0 = -0.0 -> integer 0 -> +0.0 -> +0.0*3.0 = +0.0 -> -0.0 - +0.0 = -0.0
     *   fcvtzs:    -0.0/3.0 = -0.0 -> -0.0        -> -0.0*3.0 = -0.0 -> -0.0 - -0.0 = +0.0
     * One row, `-0.0 % 3.0`, opposite patterns, and it is the only row that can tell them
     * apart: everywhere else the two agree, including above 2^53 where every double is
     * already an integer. */
    case IC_FMOD: {
      /* `a % b` = `a - trunc(a/b)*b`. THIS ARM HAS `frintz` AND MUST NOT USE IT for the
       * truncation. It is baseline AArch64 -- `frintz d0,d1` assembles with no flags at all
       * (1e65c020) -- so it is the obvious shortcut, and it is wrong in exactly one place:
       * it truncates in the FP unit, which KEEPS the sign of a zero, where the reference's
       * trip through a signed 64-bit integer destroys it. `-0.0 % 3.0` is -0.0 the
       * reference's way and +0.0 with frintz, and this arm would be the only one disagreeing.
       * So FCVTZS/SCVTF below are deliberate and the pair must stay.
       *
       * There is no a64 control for this: x_f64_mod.hc's `-0.0 % 3.0` row is SHARED, so the
       * same row diverges here too, and k-fmod-fintrz measures once that the row has that
       * power (it drops exactly that one row, 0x3FFEF). See docs/MULTIARCH.md 3ai. */
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("F64 modulo with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);                        /* right */
      A64Pop(b, p, r, psd, A_ACC);                         /* left  */
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);
      A64FpBin(b, p, r, A64_FDIV, A_FD2, A_FD0, A_FD1);    /* q = a/b                      */
      A64FpXfer(b, p, r, A64_FCVTZS, A_ACC, A_FD2);        /* trunc, VIA a signed i64      */
      A64FpXfer(b, p, r, A64_SCVTF,  A_FD2, A_ACC);        /* ... and back                 */
      A64FpBin(b, p, r, A64_FMUL, A_FD2, A_FD2, A_FD1);
      A64FpBin(b, p, r, A64_FSUB, A_FD0, A_FD0, A_FD2);
      A64FpXfer(b, p, r, A64_FMOV_F2X, A_ACC, A_FD0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_FLESS: case IC_FLESS_EQU: case IC_FGREATER: case IC_FGREATER_EQU:
    case IC_FEQU_EQU: case IC_FNOT_EQU: {
      /* The result is an INTEGER 0 or 1, not a double -- the shared tail pushes whatever the
       * accumulator holds, and the reference puts an integer there. */
      int cc = ic->ic_code == IC_FLESS        ? A64_MI : ic->ic_code == IC_FLESS_EQU    ? A64_LS
             : ic->ic_code == IC_FGREATER     ? A64_GT : ic->ic_code == IC_FGREATER_EQU ? A64_GE
             : ic->ic_code == IC_FEQU_EQU     ? A64_EQ : A64_NE;
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("F64 compare with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);            /* right */
      A64Pop(b, p, r, psd, A_ACC);             /* left  */
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);
      A64FpCmp(b, p, r, A_FD0, A_FD1);         /* left ? right, in that order */
      A64Cset(b, p, r, A_ACC, cc);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_PUSH_ARG:
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_POP_ARG:
      A64Pop(b, p, r, psd, A_ACC);
      break;

    case IC_ASSIGN:
      if (ic->ic_flags & ICF_ASSIGN_ZERO)
        return A64Refuse("ICF_ASSIGN_ZERO is set by the RISC-V backend only", ic->ic_code);
      if (ic->ic_flags & ICF_FRAME_SLOT) {
        if (*psd) A64Pop(b, p, r, psd, A_ACC);
        if (A64FrameMem(b, p, r, A_ACC, ic->ic_data, 0, pty))
          return A64Refuse("frame-slot store: width has no encoding here", ic->ic_code);
      } else {
        if (*psd < 2) return A64Refuse("assignment without [address, value] on the eval stack", ic->ic_code);
        A64Pop(b, p, r, psd, A_ACC);            /* the value   */
        A64Pop(b, p, r, psd, A_SCR0);           /* the address */
        if (A64TypedMem(b, p, r, A_ACC, A_SCR0, 0, 0, pty))
          return A64Refuse("store through an address: width has no encoding here", ic->ic_code);
      }
      A64Push(b, p, r, psd, A_ACC);             /* an assignment is an expression */
      break;

    case IC_MOV:
      /* A local read, folded from IC_LEA + IC_DEREF by the neutral O1 pass. ICF_REG_LOCAL is
       * the rv64-only promotion to a callee-saved register, which `lowers_reg_local` keeps
       * off for this arm (§3m) -- the refusal is a tripwire for that staying true. */
      if (ic->ic_flags & ICF_REG_LOCAL)
        return A64Refuse("promoted register local: lowers_reg_local is 0 for this arm, so the "
                         "O1 promotion pass should not have run", ic->ic_code);
      if (A64FrameMem(b, p, r, A_ACC, ic->ic_data, 1, pty))
        return A64Refuse("local's load: width has no encoding here", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_LEA:
      /* acc = fp + offset, and it deliberately does NOT push: IC_PUSH_ARG or IC_DEREF does.
       * The offset is a frame offset and is the same in both passes, so refusing here is
       * safe (unlike a label's address -- see A64Branch). */
      if (A64FrameAdj(b, p, r, A_ACC, A_FP, ic->ic_data, 0))
        return A64Refuse("a local's frame offset is beyond 16 MiB", ic->ic_code);
      break;

    case IC_DEREF:
      /* Load through the address in acc. The width comes from the IC's pointed-to type: a
       * 64-bit load of a narrow object reads its NEIGHBOUR, which is the bug class the
       * compound-assignment note in be_x86.c records. */
      if (A64TypedMem(b, p, r, A_ACC, A_ACC, 0, 1, pty))
        return A64Refuse("load of this pointed-to type is not lowered yet", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_ADDR:
      /* The address is already in acc: the parser retracted the auto-deref after IC_LEA. */
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_STR_CONST: {
      /* The literal's bytes follow the code and its address is PC-relative, so the blob stays
       * position-independent. `sl->offset` is already a blob offset. */
      StringLiteral *sl = (StringLiteral *)ic->ic_data;
      if (!sl) return A64Refuse("string constant with no literal", ic->ic_code);
      if (A64AdrFar(b, p, r, A_ACC, sl->offset) && b)
        return A64Refuse("string literal beyond +-2 GiB", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_FN_ADDR: {
      /* A function's address, PC-relative for the same reason. `lb->addr` is a blob offset the
       * two-pass convergence fills in, so the range check waits for the final pass. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A64Refuse("function address with no label", ic->ic_code);
      if (A64AdrFar(b, p, r, A_ACC, lb->addr) && b)
        return A64Refuse("function beyond +-2 GiB", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_JMP: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A64Refuse("jump with no label", ic->ic_code);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = A64Branch(b, p, r, lb->addr, 0);
        if (b && rcb) return A64Refuse(rcb == 2 ? "branch target is not 4-byte aligned"
                                                : "branch beyond +-128 MiB", ic->ic_code); }
      break;
    }

    case IC_CALL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      I64 argc = ic->ic_flags;
      if (!lb) return A64Refuse("call target is an import or indirect; not wired yet", ic->ic_code);
      /* argc == 1 POPS INTO x0 (A64CallArgs). RISC-V passes nothing there because a0 is
       * accumulator and ARG0 at once; on this arm ACC is x9 and ARG0 is x0, so the duplicate
       * on the eval stack is the only trustworthy source -- the same correction x86-64
       * needed (§3j). */
      { I64 drop = A64CallArgs(b, p, r, psd, argc);
        if (drop < 0) return A64Refuse("call argument set-up out of range", ic->ic_code);
        g_a64_drop = drop; }
      { int rcb = A64Branch(b, p, r, lb->addr, 1);
        if (b && rcb) return A64Refuse(rcb == 2 ? "call target is not 4-byte aligned"
                                                : "call beyond +-128 MiB", ic->ic_code); }
      if (g_a64_drop) A64AddSubImm(b, p, r, A_SP, A_SP, g_a64_drop, 0);
      /* THE RESULT ARRIVES IN x0 AND THE EVAL STACK WANTS IT IN ACC. x86 and RV both get this
       * for free (ACC == RET0 there); here it is a move, and leaving it out would publish
       * whatever x9 held before the call. */
      A64MovReg(b, p, r, A_ACC, A_X0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_RETURN_VAL: case IC_RETURN_VAL2:
      if (*psd > 0) A64Pop(b, p, r, psd, A_ACC);
      /* CONVERT TO THE DECLARED RETURN TYPE, after the pop. HolyC narrows through typed
       * stores and the extending loads that follow, so a value that never visits memory is
       * never converted: on x86 omitting this made an I32 status come back zero-extended and
       * `f() < 0` false for a negative code. One SBFM/UBFM does what x86 needs two shifts for. */
      if (ic->ic_data) {
        int bits = 0, sgn = 1;
        switch (ic->ic_data) {
          case RT_I8:  bits = 8;  sgn = 1; break;
          case RT_U8:  bits = 8;  sgn = 0; break;
          case RT_I16: bits = 16; sgn = 1; break;
          case RT_U16: bits = 16; sgn = 0; break;
          case RT_I32: bits = 32; sgn = 1; break;
          case RT_U32: bits = 32; sgn = 0; break;
          default: break;
        }
        if (bits && A64Extend(b, p, r, A_ACC, A_ACC, bits, sgn))
          return A64Refuse("return-type extension width not encodable", ic->ic_code);
      }
      /* AND NOW INTO THE ABI'S RETURN REGISTER. This single move is the reason this arm is in
       * the differential: ACC, ARG0 and RET0 are three different registers here, so a backend
       * that returns "whatever I last computed" is wrong on exactly this arm. */
      A64MovReg(b, p, r, A_X0, A_ACC);
      *psd = 0;
      break;

    case IC_END_EXP:
      /* Unwind from the FRAME POINTER when one is live, never by popping the counter: *psd is
       * static and diverges from the real depth whenever a branch skips a push. */
      if (*psd > 0) {
        A64MemImm(b, p, r, A_ACC, A_SP, 0, 1);
        if (*pcf >= 0) A64FrameAdj(b, p, r, A_SP, A_FP, *pcf, 1);
        else           A64AddSubImm(b, p, r, A_SP, A_SP, *psd * g_slot, 0);
      }
      *psd = 0;
      break;

    case IC_EVAL_DROP: {
      /* ic_data IS IN BYTES AT 8 PER SLOT, decided by the frontend (§3o). On an arm whose slot
       * is 16 that number cannot be used as an sp adjustment: it is rescaled through the same
       * slot count the other arms would compute. This is the conversion §3o says must exist. */
      I64 slots = ic->ic_data / 8;
      if (ic->ic_data % 8)
        return A64Refuse("IC_EVAL_DROP's byte count is not a whole number of 8-byte frontend "
                         "slots, so it cannot be rescaled to this arm's slot", ic->ic_code);
      if (slots > 0) {
        A64AddSubImm(b, p, r, A_SP, A_SP, slots * g_slot, 0);
        *psd -= slots;
      } else if (slots < 0) {
        A64AddSubImm(b, p, r, A_SP, A_SP, (-slots) * g_slot, 1);
        *psd -= slots;
      }
      break;
    }

    case IC_UDIV: case IC_UMOD:
      /* A SEPARATE GROUP because the signedness is in the OPERATION: an eval-stack slot is a
       * raw 64-bit word and nothing about it says how to read the top bit. */
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("unsigned op with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);
      A64Pop(b, p, r, psd, A_ACC);
      if (ic->ic_code == IC_UDIV) {
        A64Div(b, p, r, A_ACC, A_ACC, A_SCR1, 0);
      } else {
        A64Div(b, p, r, A_SCR0, A_ACC, A_SCR1, 0);
        A64Msub(b, p, r, A_ACC, A_SCR0, A_SCR1, A_ACC);
      }
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_ADD_EQU: case IC_SUB_EQU: case IC_MUL_EQU:
    case IC_DIV_EQU: case IC_MOD_EQU:
    case IC_AND_EQU: case IC_OR_EQU:  case IC_XOR_EQU:
    case IC_SHL_EQU: case IC_SHR_EQU:
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU:
      if (*psd < 1) return A64Refuse("compound assignment with an empty eval stack", ic->ic_code);
      if (A64CompoundAssign(b, p, r, psd, ic->ic_code, ic->arg1_type_pointed_to))
        return A64Refuse("compound assignment: width or offset has no encoding here", ic->ic_code);
      break;

    case IC_PP_: case IC_MM_: case IC__PP: case IC__MM: {
      I64 step = ic->ic_data ? ic->ic_data : 1;
      I64 delta = (ic->ic_code == IC_MM_ || ic->ic_code == IC__MM) ? -step : step;
      Bool post = (ic->ic_code == IC__PP || ic->ic_code == IC__MM);
      if (A64IncDec(b, p, r, psd, delta, post, ic->arg1_type_pointed_to))
        return A64Refuse("++/--: width or offset has no encoding here", ic->ic_code);
      break;
    }

    case IC_CALL_INDIRECT: {
      /* The target is on top of the eval stack, ABOVE the arguments, and it is popped into
       * SCR0 rather than ACC: on this arm ACC is x9 and the argument registers are x0-x7, so
       * a target left in either would be destroyed while the arguments are set up. */
      I64 argc = ic->ic_flags;
      if (*psd < 1) return A64Refuse("indirect call with no target on the eval stack", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR0);
      { I64 drop = A64CallArgs(b, p, r, psd, argc);
        if (drop < 0) return A64Refuse("call argument set-up out of range", ic->ic_code);
        g_a64_drop = drop; }
      A64Blr(b, p, r, A_SCR0);
      if (g_a64_drop) A64AddSubImm(b, p, r, A_SP, A_SP, g_a64_drop, 0);
      A64MovReg(b, p, r, A_ACC, A_X0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    /* ── CALL THROUGH AN IMPORT SLOT ─────────────────────────────────────────────────────
     * IC_CALL_INDIRECT2 is a call to a NAMED function whose body this unit does not have.
     * host/parser.c's EmitCallDispatch emits it through `fn->import_var->data_addr`, and that
     * import slot is AN ORDINARY GLOBAL named __imp_<Fn>, created and hash-added beside the
     * function (host/parser.c:1092-1104). So this is IC_CALL_INDIRECT with exactly one step
     * changed: the target is LOADED FROM THAT GLOBAL instead of popped off the eval stack.
     * Nothing was pushed for it, so *psd is untouched here. THAT IS NOT A SILENT TRAP, which
     * is worth saying because the first draft of this comment claimed it was: the eval-stack
     * depth guards catch the off-by-one loudly and before a byte is emitted. The
     * a64-imp-depth-off-by-one control decrements *psd here and the compiler refuses with
     * "assignment without [address, value] on the eval stack -- IC_ASSIGN". Those guards are
     * load-bearing, not decoration, and that is measured rather than assumed.
     *
     * THE OTHER PRODUCER CANNOT BE SERVED AND IS REFUSED. EmitCallDispatch's last arm passes
     * `&fn->exe_addr` -- a HOST pointer into an earlier REPL unit's CHashFun, not a blob
     * global -- and `ic_class` is NULL there. An AOT cross compile has nothing to resolve it
     * against, so it refuses instead of emitting an address that means something only in this
     * process. Same direction as the GlblAddr helpers: refuse, never invent.
     *
     * THAT THIS IS TESTABLE AT ALL WAS THE PREVIOUS COMMIT'S MISTAKE. It recorded the IC as
     * untestable with this harness, reasoning that `objcopy -I binary` leaves no symbols to
     * fill a slot with. True, and irrelevant: the slot is a global the SOURCE can name, so a
     * kernel-free fixture plants it itself (`__imp_Target = &Real;`).
     * tests/x86/exec/x_import_call.hc.
     */
    case IC_CALL_INDIRECT2: {
      CHashGlblVar *g = (CHashGlblVar *)ic->ic_class;
      I64 argc = ic->ic_flags;
      if (!g) return A64Refuse("call through exe_addr, not an import slot", ic->ic_code);
      if (A64GlblAddr(b, p, r, cc, A_SCR0, g, data_base))
        return A64Refuse("import slot is not an addressable global", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR0, 0, 1))      /* scr0 = *slot, the code address   */
        return A64Refuse("import slot load", ic->ic_code);
      { I64 drop = A64CallArgs(b, p, r, psd, argc);
        if (drop < 0) return A64Refuse("call argument set-up out of range", ic->ic_code);
        g_a64_drop = drop; }
      A64Blr(b, p, r, A_SCR0);
      if (g_a64_drop) A64AddSubImm(b, p, r, A_SP, A_SP, g_a64_drop, 0);
      A64MovReg(b, p, r, A_ACC, A_X0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    /* ── THE SYSTEM-OP GROUP ─────────────────────────────────────────────────────────────
     * What is and is not checkable here is written out at A64MrsDaif above.
     *
     * THE PARK IS ONE SLOT AND IT DOES NOT TOUCH *psd. sp must stay 16-aligned on this arm
     * (SCTLR.SA faults a misaligned sp-relative access), so the slot is g_slot = 16 rather
     * than the 8 bytes the reference parks. *psd stays untouched because the parked word is
     * NOT an eval-stack value -- the frontend counts no slot for it, exactly as the
     * reference's EmitSysIntrinsic parks mstatus outside stack_depth. That untracked slot is
     * why a function containing PUSHFD must not unwind IC_END_EXP from the frame pointer:
     * `sp = fp - frame` would discard the park. The guard is FnParksFlags, applied once in
     * the neutral walk (host/compiler.c) so every arm gets it from one place. */
    /* IC_GET_TSC: GetTSC's body. */
    case IC_GET_TSC:
      A64MrsCntvct(b, p, r, A_ACC);
      A64Push(b, p, r, psd, A_ACC);
      break;
    /* IC_INVLPG: InvlPg's body; the encoders above say why each instruction is there. */
    case IC_INVLPG:
      if (*psd < 1) return A64Refuse("TLB flush with an empty eval stack", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR0);
      A64UbfxPage(b, p, r, A_SCR0, A_SCR0);
      A64DsbIshst(b, p, r);
      A64TlbiVaae1is(b, p, r, A_SCR0);
      A64DsbIsh(b, p, r);
      A64Isb(b, p, r);
      A64MovImm(b, p, r, A_ACC, 0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    /* IC_GET_FLAGS / IC_SET_FLAGS: DAIF, the word PUSHFD/POPFD park. */
    case IC_GET_FLAGS:
      A64MrsDaif(b, p, r, A_ACC);
      A64Push(b, p, r, psd, A_ACC);
      break;
    case IC_SET_FLAGS:
      if (*psd < 1) return A64Refuse("flag write with an empty eval stack", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR0);
      A64MsrDaif(b, p, r, A_SCR0);
      A64MovImm(b, p, r, A_ACC, 0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    case IC_PUSHFD:
      A64MrsDaif(b, p, r, A_SCR0);
      if (A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 1))
        return A64Refuse("flag park: sp adjust", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SP, 0, 0))
        return A64Refuse("flag park: store", ic->ic_code);
      break;
    case IC_POPFD:
      if (A64MemImm(b, p, r, A_SCR0, A_SP, 0, 1))
        return A64Refuse("flag unpark: load", ic->ic_code);
      if (A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 0))
        return A64Refuse("flag unpark: sp adjust", ic->ic_code);
      A64MsrDaif(b, p, r, A_SCR0);
      break;
    case IC_CLI:   A64MsrDaifSet(b, p, r, 2); break;   /* mask IRQs   <- csrci mstatus,8 */
    case IC_STI:   A64MsrDaifClr(b, p, r, 2); break;   /* unmask IRQs <- csrsi mstatus,8 */
    case IC_PAUSE: A64Yield(b, p, r); break;           /* the reference spells this `nop` */
    case IC_HLT:   A64Wfi(b, p, r); break;
    /* `INT n` is debugger entry; the reference emits a bare `ebreak` and ignores n, so this
     * ignores n too. brk #0 is this arm's resumable breakpoint -- the same instruction
     * A64Brk emits for a throw with no handler, and unreachable from the oracle for the same
     * reason: the reference traps as well, so there is no agreed answer to compare. */
    case IC_INT:   A64Brk(b, p, r); break;
    case IC_LOCK_ENTER:
      if (A64LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A64Refuse("lock acquire: spin branch out of range", ic->ic_code);
      break;
    case IC_LOCK_LEAVE:
      A64LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);
      break;

    /* ── ATOMIC EXCHANGE (IC_XCHG_I64, LXchgI64's body) ─────────────────────────────────
     * The harness core is a Cortex-A57, ARMv8.0, which has no LSE `swpal`, so this is the
     * exclusive pair the statement lock already uses: load-acquire exclusive the old value,
     * store-release exclusive the new one, and go round again if the monitor was lost. d is on
     * top and dst under it; the old value is pushed. */
    case IC_XCHG_I64: {
      int bad = 0;
      I64 loop;
      if (*psd < 2) return A64Refuse("exchange with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR2);                    /* d                                   */
      A64Pop(b, p, r, psd, A_SCR0);                    /* dst                                 */
      loop = *r;
      A64Ldaxr(b, p, r, A_ACC, A_SCR0);                /* acc = *dst, exclusive              */
      A64Stlxr(b, p, r, A_SCR1, A_SCR2, A_SCR0);       /* *dst = d if still exclusive        */
      bad |= A64CmpImm(b, p, r, A_SCR1, 0);
      bad |= A64BCond(b, p, r, A64_NE, loop);          /* monitor lost -- start over          */
      if (bad) return A64Refuse("exchange: retry branch out of range", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);                    /* the old value                       */
      break;
    }
    /* IC_LOCK_BTS/BTR/BTC: LBts/LBtr/LBtc's bodies, on the ONE BYTE field+(bit>>3) with an
     * ldaxrb/stlxrb loop -- byte-wide, so bit (bit&7) of that byte is the whole story and there is
     * no word, shift or byte order to get wrong (rv64 and x86 go through the aligned word).
     * cortex-a57 is ARMv8.0: no LSE ldsetb/ldclrb/ldeorb, which is why this is a loop.
     *
     * THE STATUS REGISTER IS x13. The store-exclusive status must differ from both its data and
     * base registers, and the four registers this backend names are all live here (ACC = old
     * byte, SCR0 = address, SCR1 = new byte, SCR2 = mask). x13 is caller-saved and the backend
     * keeps nothing in it, so it is free inside one IC. The loop branches back to the LOAD,
     * because the new byte depends on the old one. */
    case IC_LOCK_BTS: case IC_LOCK_BTR: case IC_LOCK_BTC: {
      int bad = 0;
      I64 loop;
      U32 op = ic->ic_code == IC_LOCK_BTS ? A64_ORR : ic->ic_code == IC_LOCK_BTR ? A64_BIC : A64_EOR;
      if (*psd < 2) return A64Refuse("locked bit op with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_ACC);                     /* bit                                 */
      A64Pop(b, p, r, psd, A_SCR0);                    /* field                               */
      A64MovImm(b, p, r, A_SCR1, 3);
      A64ShiftReg(b, p, r, A64_ASR, A_SCR1, A_ACC, A_SCR1);   /* bit >> 3, arithmetic         */
      A64AddSubReg(b, p, r, A_SCR0, A_SCR0, A_SCR1, 0);       /* the byte's address           */
      A64MovImm(b, p, r, A_SCR1, 7);
      A64Logic(b, p, r, A64_AND, A_ACC, A_ACC, A_SCR1);       /* bit & 7                      */
      A64MovImm(b, p, r, A_SCR2, 1);
      A64ShiftReg(b, p, r, A64_LSL, A_SCR2, A_SCR2, A_ACC);   /* mask                         */
      loop = *r;
      A64Ldaxrb(b, p, r, A_ACC, A_SCR0);               /* old byte, exclusive                 */
      A64Logic(b, p, r, op, A_SCR1, A_ACC, A_SCR2);    /* new byte                            */
      A64Stlxrb(b, p, r, A_X13, A_SCR1, A_SCR0);       /* store if still exclusive            */
      bad |= A64CmpImm(b, p, r, A_X13, 0);
      bad |= A64BCond(b, p, r, A64_NE, loop);          /* monitor lost -- reload              */
      A64Logic(b, p, r, A64_AND, A_ACC, A_ACC, A_SCR2);
      bad |= A64CmpImm(b, p, r, A_ACC, 0);
      A64Cset(b, p, r, A_ACC, A64_NE);                 /* the old bit, exactly 0 or 1         */
      if (bad) return A64Refuse("locked bit op: retry branch out of range", ic->ic_code);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    /* ── PORT I/O: THIS ISA HAS NO PORT SPACE ────────────────────────────────────────────
     * `PortInU8`..`PortOutU32` are `_intern IC_PORT_*` names the HolyC accessors call only
     * BELOW `1 << 16` (docs/MULTIARCH.md 3ay). Only x86-64 has a second address space to
     * reach, and it emits a real `in`/`out`; here the answer is the one the assembly in
     * Kernel/Arch/riscv/ArchUtils.HC already gives on that branch: a read of ZERO, a write DROPPED.
     *
     * THE CONTRACT IS IC_CALL'S, because the frontend emitted this in a call's place -- the
     * arguments are on the eval stack, arg0 deepest, and the IC must leave the accumulator
     * set and PUSHED even where the callee returns U0. `SetCallArgCnt` stamps only IC_CALL*,
     * so the arity is the IC code itself, 1 for a read and 2 for a write.
     *
     * THE ARGUMENTS ARE DROPPED WITHOUT BEING USED, which is deliberate: nothing on this arm
     * can use a port number. The slots must still go, or every later pop is off by one. */
    case IC_PORT_IN_U8: case IC_PORT_IN_U16: case IC_PORT_IN_U32:
    case IC_PORT_OUT_U8: case IC_PORT_OUT_U16: case IC_PORT_OUT_U32: {
      int argc = (ic->ic_code == IC_PORT_OUT_U8 || ic->ic_code == IC_PORT_OUT_U16 ||
                  ic->ic_code == IC_PORT_OUT_U32) ? 2 : 1;
      int i;
      if (*psd < argc) return A64Refuse("port op with fewer eval-stack operands than its arity", ic->ic_code);
      for (i = 0; i < argc; i++) A64Pop(b, p, r, psd, A_SCR1);
      A64MovImm(b, p, r, A_ACC, 0);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    /* ── UNWINDING ───────────────────────────────────────────────────────────────────────
     * The handler context is four 8-byte fields {prev, sp, fp, catch_pc} in a frame local,
     * whose address IC_LEA has left in ACC (it does not push, so *psd is untouched here and
     * must stay untouched -- the reference's EmitTryEnter/EmitTryLeave take no stack depth
     * at all). __try_top is a planted global; a chain of records hangs off it.
     *
     * SP CANNOT BE NAMED BY THE REGISTER FORMS ON THIS ARM. A_SP is register 31, which the
     * data-processing and load/store register forms read as XZR -- so `A64MovReg(scr, A_SP)`
     * assembles as `mov scr, xzr` and stores ZERO, and `A64MemImm(A_SP, ...)` with sp as the
     * TRANSFER register stores zero too. Only the add-immediate form and the load/store BASE
     * field mean sp by that number. So sp travels through a GPR in both directions, via
     * `add Xn, sp, #0`. This is the same aliasing that made a deep frame return through a
     * zero LR (docs/MULTIARCH.md 3af) and it is why neither direction below is a plain mov. */
    case IC_TRY_ENTER: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A64Refuse("try with no catch label", ic->ic_code);
      if (!cc->try_top_var) return A64Refuse("try with no __try_top global", ic->ic_code);
      A64MovReg(b, p, r, A_SCR2, A_ACC);                      /* scr2 = ctx (out of ACC)    */
      if (A64GlblAddr(b, p, r, cc, A_SCR1, cc->try_top_var, data_base))
        return A64Refuse("__try_top is further than +-2 GiB from the reference", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR1, 0, 1)) return A64Refuse("__try_top load (enter)", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 0, 0)) return A64Refuse("ctx->prev store", ic->ic_code);
      A64AddSubImm(b, p, r, A_SCR0, A_SP, 0, 0);               /* scr0 = sp, NOT a mov       */
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 8, 0)) return A64Refuse("ctx->sp store", ic->ic_code);
      if (A64MemImm(b, p, r, A_FP, A_SCR2, 16, 0))  return A64Refuse("ctx->fp store", ic->ic_code);
      if (A64AdrFar(b, p, r, A_SCR0, lb->addr) && b)
        return A64Refuse("catch target beyond +-2 GiB", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 24, 0)) return A64Refuse("ctx->pc store", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR2, A_SCR1, 0, 0))  return A64Refuse("__try_top store (enter)", ic->ic_code);
      break;
    }

    case IC_TRY_LEAVE: {
      if (!cc->try_top_var) return A64Refuse("try-leave with no __try_top global", ic->ic_code);
      if (A64GlblAddr(b, p, r, cc, A_SCR1, cc->try_top_var, data_base))
        return A64Refuse("__try_top is further than +-2 GiB from the reference", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR2, A_SCR1, 0, 1)) return A64Refuse("__try_top load (leave)", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 0, 1)) return A64Refuse("ctx->prev load (leave)", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR1, 0, 0)) return A64Refuse("__try_top store (leave)", ic->ic_code);
      break;
    }

    case IC_THROW: {
      if (!cc->try_top_var || !cc->except_ch_var)
        return A64Refuse("throw with no __try_top / __task global", ic->ic_code);
      /* The code: popped if it was pushed, else already in ACC. Mirrors EmitThrow, which
       * pops only when the depth is non-zero. */
      if (*psd > 0) A64Pop(b, p, r, psd, A_ACC);
      if (A64GlblAddr(b, p, r, cc, A_SCR1, cc->except_ch_var, data_base))
        return A64Refuse("__task is further than +-2 GiB from the reference", ic->ic_code);
      if (A64MemImm(b, p, r, A_ACC, A_SCR1, 0, 0)) return A64Refuse("except_ch store", ic->ic_code);
      /* AND THE CELL EVERY HolyC CATCHER ACTUALLY READS, Fs->except_ch. Kernel-free that is
       * the SAME cell as above (except_ch is __task's first field and the entry chunk sets
       * Fs = &__task), so only a fixture that repoints Fs can tell the two stores apart --
       * x_try.hc's last row does exactly that. The member's offset is looked up rather than
       * assumed because kernel sources define a CTask over a kilobyte long. */
      {
        CHashClass *tcls = (CHashClass *)HashFind("CTask", cc->hash_table, HTT_CLASS);
        CMemberLst *m = NULL;
        for (CHashClass *c = tcls; c && !m; c = c->base_class)
          for (CMemberLst *mm = c->member_lst; mm; mm = mm->next)
            if (mm->str && strcmp(mm->str, "except_ch") == 0) { m = mm; break; }
        if (m && cc->fs_var && m->offset >= 0 && m->offset < 2048) {
          if (A64GlblAddr(b, p, r, cc, A_SCR1, cc->fs_var, data_base))
            return A64Refuse("Fs is further than +-2 GiB from the reference", ic->ic_code);
          if (A64MemImm(b, p, r, A_SCR1, A_SCR1, 0, 1)) return A64Refuse("Fs load", ic->ic_code);
          A64CmpImm(b, p, r, A_SCR1, 0);
          if (A64BCond(b, p, r, A64_EQ, *r + 8) && b)
            return A64Refuse("Fs null skip out of range", ic->ic_code);
          if (A64MemImm(b, p, r, A_ACC, A_SCR1, m->offset, 0))
            return A64Refuse("Fs->except_ch store", ic->ic_code);
        }
      }
      /* The unwind. __try_top empty is a program error: trap, do not jump through null. */
      if (A64GlblAddr(b, p, r, cc, A_SCR1, cc->try_top_var, data_base))
        return A64Refuse("__try_top is further than +-2 GiB from the reference", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR2, A_SCR1, 0, 1)) return A64Refuse("__try_top load (throw)", ic->ic_code);
      A64CmpImm(b, p, r, A_SCR2, 0);
      if (A64BCond(b, p, r, A64_NE, *r + 8) && b)
        return A64Refuse("no-handler skip out of range", ic->ic_code);
      A64Brk(b, p, r);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 0, 1)) return A64Refuse("ctx->prev load (throw)", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR0, A_SCR1, 0, 0)) return A64Refuse("__try_top store (throw)", ic->ic_code);
      /* sp LAST of the three restores, because the two loads below still use the record, and
       * the record lives in the frame sp is about to be re-aimed at. */
      if (A64MemImm(b, p, r, A_SCR0, A_SCR2, 24, 1)) return A64Refuse("ctx->pc load", ic->ic_code);
      if (A64MemImm(b, p, r, A_FP, A_SCR2, 16, 1))   return A64Refuse("ctx->fp load", ic->ic_code);
      if (A64MemImm(b, p, r, A_SCR1, A_SCR2, 8, 1))  return A64Refuse("ctx->sp load", ic->ic_code);
      A64AddSubImm(b, p, r, A_SP, A_SCR1, 0, 0);               /* sp = scr1, NOT a mov       */
      A64Br(b, p, r, A_SCR0);
      break;
    }

    case IC_UNARY_MINUS: case IC_NOT: case IC_COM:
      if (*psd > 0) A64Pop(b, p, r, psd, A_ACC);
      if (ic->ic_code == IC_UNARY_MINUS)   A64Neg(b, p, r, A_ACC, A_ACC);
      else if (ic->ic_code == IC_COM)      A64Logic(b, p, r, A64_ORN, A_ACC, A_XZR_SP, A_ACC);
      else { A64CmpImm(b, p, r, A_ACC, 0); A64Cset(b, p, r, A_ACC, A64_EQ); }   /* !x */
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_ADD: case IC_SUB: case IC_MUL: case IC_DIV: case IC_MOD:
    case IC_AND: case IC_OR:  case IC_XOR:
      /* The lone-accumulator promotion mirrors the other backends: IC_IMM_I64 has pushed, but
       * the bitwise group can arrive with one operand still only in ACC. */
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("binary op with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);            /* right */
      A64Pop(b, p, r, psd, A_ACC);             /* left  */
      switch (ic->ic_code) {
        case IC_ADD: A64AddSubReg(b, p, r, A_ACC, A_ACC, A_SCR1, 0); break;
        case IC_SUB: A64AddSubReg(b, p, r, A_ACC, A_ACC, A_SCR1, 1); break;
        case IC_AND: A64Logic(b, p, r, A64_AND, A_ACC, A_ACC, A_SCR1); break;
        case IC_OR:  A64Logic(b, p, r, A64_ORR, A_ACC, A_ACC, A_SCR1); break;
        case IC_XOR: A64Logic(b, p, r, A64_EOR, A_ACC, A_ACC, A_SCR1); break;
        case IC_DIV: A64Div(b, p, r, A_ACC, A_ACC, A_SCR1, 1); break;
        case IC_MOD:
          /* No remainder instruction: divide, then multiply back and subtract. */
          A64Div(b, p, r, A_SCR0, A_ACC, A_SCR1, 1);
          A64Msub(b, p, r, A_ACC, A_SCR0, A_SCR1, A_ACC);
          break;
        default:     A64Mul(b, p, r, A_ACC, A_ACC, A_SCR1); break;
      }
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_SHL: case IC_SHR: case IC_USHR:
      /* IC_SHR is ARITHMETIC (RISC-V emits sra) and IC_USHR is logical. Taken from the
       * encodings, not from the names: the difference appears only on negative values. */
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("shift with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);            /* count */
      A64Pop(b, p, r, psd, A_ACC);             /* value */
      A64ShiftReg(b, p, r, ic->ic_code == IC_SHL ? A64_LSL
                           : (ic->ic_code == IC_USHR ? A64_LSR : A64_ASR), A_ACC, A_ACC, A_SCR1);
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_EQU_EQU: case IC_NOT_EQU:
    case IC_LESS: case IC_GREATER: case IC_LESS_EQU: case IC_GREATER_EQU:
    case IC_ULESS: case IC_UGREATER: case IC_ULESS_EQU: case IC_UGREATER_EQU: {
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("comparison with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);
      A64Pop(b, p, r, psd, A_ACC);
      A64CmpReg(b, p, r, A_ACC, A_SCR1);
      int cond;
      switch (ic->ic_code) {
        case IC_EQU_EQU:       cond = A64_EQ; break;
        case IC_NOT_EQU:       cond = A64_NE; break;
        case IC_LESS:          cond = A64_LT; break;
        case IC_GREATER:       cond = A64_GT; break;
        case IC_LESS_EQU:      cond = A64_LE; break;
        case IC_GREATER_EQU:   cond = A64_GE; break;
        case IC_ULESS:         cond = A64_LO; break;   /* unsigned: LO/HI/LS/HS, not LT/GT */
        case IC_UGREATER:      cond = A64_HI; break;
        case IC_ULESS_EQU:     cond = A64_LS; break;
        default:               cond = A64_HS; break;   /* IC_UGREATER_EQU */
      }
      A64Cset(b, p, r, A_ACC, cond);
      A64Push(b, p, r, psd, A_ACC);
      break;
    }

    case IC_PC:
      /* `$$` -- the address of THIS instruction. `adr` is PC-relative to the instruction
       * itself (unlike arm32, where the PC reads +8), so the target is simply *r and the
       * displacement comes out zero in both passes. */
      A64Adr(b, p, r, A_ACC, *r);
      A64Push(b, p, r, psd, A_ACC);
      break;

    case IC_CHAIN_CMP: {
      /* HolyC's `a < b < c`: ONE link of the chain. It leaves the link's boolean AND the
       * right operand on the eval stack, because `b` is the left operand of the next link
       * and the frontend does not re-evaluate it. */
      if (*psd == 1) A64Push(b, p, r, psd, A_ACC);
      if (*psd < 2) return A64Refuse("chained comparison with fewer than 2 eval-stack operands", ic->ic_code);
      A64Pop(b, p, r, psd, A_SCR1);                     /* b */
      A64Pop(b, p, r, psd, A_SCR0);                     /* a */
      A64CmpReg(b, p, r, A_SCR0, A_SCR1);
      int ccond;
      switch ((int)ic->ic_data) {
        case IC_LESS:     ccond = A64_LT; break;
        case IC_GREATER:  ccond = A64_GT; break;
        case IC_LESS_EQU: ccond = A64_LE; break;
        default:          ccond = A64_GE; break;        /* IC_GREATER_EQU */
      }
      A64Cset(b, p, r, A_ACC, ccond);
      A64Push(b, p, r, psd, A_ACC);                     /* the link's result   */
      A64Push(b, p, r, psd, A_SCR1);                    /* ... and b, re-used  */
      A64MovReg(b, p, r, A_ACC, A_SCR1);
      break;
    }

    case IC_BR_ZERO: case IC_BR_NOT_ZERO: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A64Refuse("branch with no label", ic->ic_code);
      if (*psd > 0) A64Pop(b, p, r, psd, A_ACC);
      lb->sd = *psd; lb->sd_set = true;
      A64CmpImm(b, p, r, A_ACC, 0);
      { int rcb = A64BCond(b, p, r, ic->ic_code == IC_BR_ZERO ? A64_EQ : A64_NE, lb->addr);
        if (b && rcb) return A64Refuse("conditional branch out of range (+-1 MiB)", ic->ic_code); }
      break;
    }

    case IC_BR_EQU_EQU: case IC_BR_NOT_EQU:
    case IC_BR_LESS: case IC_BR_GREATER_EQU:
    case IC_BR_GREATER: case IC_BR_LESS_EQU: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A64Refuse("compare-and-branch with no label", ic->ic_code);
      if (ic->ic_flags & ICF_CMP_IMM) {
        if (*psd >= 1) A64Pop(b, p, r, psd, A_ACC);
        A64MovImm(b, p, r, A_SCR1, ic->arg2.disp);
      } else if (*psd >= 2) {
        A64Pop(b, p, r, psd, A_SCR1);
        A64Pop(b, p, r, psd, A_ACC);
      } else if (*psd == 1) {
        A64MovReg(b, p, r, A_SCR1, A_ACC);     /* rhs was never pushed */
        A64Pop(b, p, r, psd, A_ACC);
      } else {
        return A64Refuse("compare-and-branch with an empty eval stack", ic->ic_code);
      }
      lb->sd = *psd; lb->sd_set = true;
      A64CmpReg(b, p, r, A_ACC, A_SCR1);
      int cond;
      switch (ic->ic_code) {
        case IC_BR_EQU_EQU:     cond = A64_EQ; break;
        case IC_BR_NOT_EQU:     cond = A64_NE; break;
        case IC_BR_LESS:        cond = A64_LT; break;
        case IC_BR_GREATER:     cond = A64_GT; break;
        case IC_BR_LESS_EQU:    cond = A64_LE; break;
        default:                cond = A64_GE; break;   /* IC_BR_GREATER_EQU */
      }
      { int rcb = A64BCond(b, p, r, cond, lb->addr);
        if (b && rcb) return A64Refuse("conditional branch out of range (+-1 MiB)", ic->ic_code); }
      break;
    }

    default:
      return A64Refuse("no lowering yet for", ic->ic_code);
  }
  return 0;
}

/* ── THE ENCODER CATALOG ────────────────────────────────────────────────────────────────────
 *
 * One row per encoder and per boundary, printed as `<hex>\t<GNU as source>`. A row's text may
 * hold several instructions separated by "; "; the script writes them on their own lines, so
 * the bytes compared are the concatenation. See the hook's note in target_backend.h.
 */
static U8  g_cat[64];
static U8 *g_cat_p;
static I64 g_cat_r;
#define CB g_cat, &g_cat_p, &g_cat_r
static void CatBegin(void) { g_cat_p = g_cat; g_cat_r = 0; }
static int CatEnd(const char *text, int enc_rc) {
  int n = (int)(g_cat_p - g_cat);
  if (enc_rc) { fprintf(stderr, "catalog: encoder REFUSED a row it must encode: %s\n", text); return 1; }
  if (!n)     { fprintf(stderr, "catalog: row emitted no bytes: %s\n", text); return 1; }
  for (int i = 0; i < n; i++) printf("%02x", g_cat[i]);
  printf("\t%s\n", text);
  return 0;
}

static int A64Catalog(void) {
  int rc = 0;
  /* frame arithmetic, both directions and both immediate forms */
  CatBegin(); rc |= CatEnd("sub sp, sp, #48",   A64AddSubImm(CB, A_SP, A_SP, 48, 1));
  CatBegin(); rc |= CatEnd("add x29, sp, #48",  A64AddSubImm(CB, A_FP, A_SP, 48, 0));
  CatBegin(); rc |= CatEnd("sub sp, sp, #4096", A64AddSubImm(CB, A_SP, A_SP, 4096, 1));
  /* a NEGATIVE immediate must become the opposite opcode, not a huge unsigned field */
  CatBegin(); rc |= CatEnd("add sp, sp, #48",   A64AddSubImm(CB, A_SP, A_SP, -48, 1));
  /* register 31 as sp: `mov x9, sp` is ADD x9, sp, #0, because ORR with 31 means XZR. A row
   * for it because confusing the two is silent -- it reads the stack pointer or zero. */
  CatBegin(); rc |= CatEnd("mov x9, sp",        A64AddSubImm(CB, A_ACC, A_SP, 0, 0));
  CatBegin(); A64AddSubReg(CB, A_ACC, A_SCR0, A_SCR1, 0); rc |= CatEnd("add x9, x10, x11", 0);
  CatBegin(); A64AddSubReg(CB, A_ACC, A_SCR0, A_SCR1, 1); rc |= CatEnd("sub x9, x10, x11", 0);
  CatBegin(); A64MovReg(CB, A_ACC, A_SCR0);               rc |= CatEnd("mov x9, x10", 0);
  /* The unwind's two: an indirect jump that does not link, and the no-handler trap. BR is one
   * nibble from the BLR this arm already had, which is exactly the pair GNU as should be
   * asked to distinguish. */
  CatBegin(); A64Br(CB, A_SCR0);                          rc |= CatEnd("br x10", 0);
  CatBegin(); A64Blr(CB, A_SCR0);                         rc |= CatEnd("blr x10", 0);
  CatBegin(); A64Brk(CB);                                 rc |= CatEnd("brk #0", 0);
  /* floating point. The two conversions carry the bits that are easy to get wrong -- `sf`,
   * which makes it a 32-bit convert, and `rmode`, which makes `fcvtzs` round to nearest
   * instead of truncating. Both wrong forms agree with rv64 on every value this corpus would
   * otherwise test, so `as` is the only thing that objects. */
  CatBegin(); A64FpXfer(CB, A64_SCVTF,    A_FD0, A_ACC);  rc |= CatEnd("scvtf d0, x9", 0);
  CatBegin(); A64FpXfer(CB, A64_FCVTZS,   A_ACC, A_FD0);  rc |= CatEnd("fcvtzs x9, d0", 0);
  CatBegin(); A64FpXfer(CB, A64_FCVTMS,   A_ACC, A_FD0);  rc |= CatEnd("fcvtms x9, d0", 0);
  CatBegin(); A64FpXfer(CB, A64_FCVTAS,   A_ACC, A_FD0);  rc |= CatEnd("fcvtas x9, d0", 0);
  CatBegin(); A64FpXfer(CB, A64_FMOV_X2F, A_FD0, A_ACC);  rc |= CatEnd("fmov d0, x9", 0);
  CatBegin(); A64FpXfer(CB, A64_FMOV_F2X, A_ACC, A_FD0);  rc |= CatEnd("fmov x9, d0", 0);
  CatBegin(); A64FpBin(CB, A64_FADD, A_FD0, A_FD0, A_FD1); rc |= CatEnd("fadd d0, d0, d1", 0);
  CatBegin(); A64FpBin(CB, A64_FSUB, A_FD0, A_FD0, A_FD1);   rc |= CatEnd("fsub d0, d0, d1", 0);
  CatBegin(); A64FpBin(CB, A64_FMUL, A_FD0, A_FD0, A_FD1);   rc |= CatEnd("fmul d0, d0, d1", 0);
  /* the one-operand ops Kernel/Arch/arm64/ArchF64.HC uses, through the asm{} assembler (T2) */
  CatBegin(); rc |= CatEnd("stp x29, x30, [sp, #-16]!", A64PairWb(CB, 0, 1, A_FP, A_LR, A_SP, -16));
  CatBegin(); rc |= CatEnd("ldp x29, x30, [sp], #16",   A64PairWb(CB, 1, 0, A_FP, A_LR, A_SP, 16));
  CatBegin(); rc |= CatEnd("stp x9, x10, [x11], #-512", A64PairWb(CB, 0, 0, A_ACC, A_SCR0, A_SCR1, -512));
  CatBegin(); rc |= CatEnd("ldp x9, x10, [x11, #504]!", A64PairWb(CB, 1, 1, A_ACC, A_SCR0, A_SCR1, 504));
  CatBegin(); rc |= CatEnd("cbz x0, . + 36",            A64Cbz(CB, 0, 36, 0));
  CatBegin(); rc |= CatEnd("cbnz x9, . - 8",            A64Cbz(CB, A_ACC, -8, 1));
  CatBegin(); A64IcIallu(CB);                           rc |= CatEnd("ic iallu", 0);
  CatBegin(); A64DcCvau(CB, A_X0);                      rc |= CatEnd("dc cvau, x0", 0);
  CatBegin(); A64AddSxtw(CB, A_ACC, A_SCR0, A_SCR1);     rc |= CatEnd("add x9, x10, w11, sxtw", 0);
  CatBegin(); A64FpXfer(CB, A64_FSQRT, A_FD0, A_FD0);     rc |= CatEnd("fsqrt d0, d0", 0);
  CatBegin(); A64FpXfer(CB, A64_FABS,  A_FD0, A_FD1);     rc |= CatEnd("fabs d0, d1", 0);
  CatBegin(); A64FpXfer(CB, A64_FNEG,  A_FD2, A_FD0);     rc |= CatEnd("fneg d2, d0", 0);
  /* one move-wide each, and movk at the top half: the shift field is the easy bit to misplace */
  CatBegin(); rc |= CatEnd("movz x9, #0xbeef",            A64MovWide(CB, A64_MOVZ, A_ACC, 0xBEEF, 0));
  CatBegin(); rc |= CatEnd("movk x10, #0x1234, lsl #48",  A64MovWide(CB, A64_MOVK, A_SCR0, 0x1234, 3));
  CatBegin(); rc |= CatEnd("movn x11, #0x7, lsl #16",     A64MovWide(CB, A64_MOVN, A_SCR1, 7, 1));
  CatBegin(); A64FpBin(CB, A64_FDIV, A_FD0, A_FD0, A_FD1);   rc |= CatEnd("fdiv d0, d0, d1", 0);
  CatBegin(); A64FpCmp(CB, A_FD0, A_FD1);                    rc |= CatEnd("fcmp d0, d1", 0);
  /* immediates: one half, four halves, and the inverted (negative) form */
  CatBegin(); A64MovImm(CB, A_ACC, 0x1234);               rc |= CatEnd("movz x9, #0x1234", 0);
  CatBegin(); A64MovImm(CB, A_ACC, 0x1122334455667788LL);
  rc |= CatEnd("movz x9, #0x7788; movk x9, #0x5566, lsl #16; "
               "movk x9, #0x3344, lsl #32; movk x9, #0x1122, lsl #48", 0);
  CatBegin(); A64MovImm(CB, A_ACC, -2);                   rc |= CatEnd("movn x9, #1", 0);
  CatBegin(); A64MovImm(CB, A_ACC, 0);                    rc |= CatEnd("movz x9, #0", 0);
  /* the fixed four-word address form, whose SIZE may not depend on the value */
  CatBegin(); A64MovAddr(CB, A_ACC, 0x40800000LL);
  rc |= CatEnd("movz x9, #0x0; movk x9, #0x4080, lsl #16; "
               "movk x9, #0x0, lsl #32; movk x9, #0x0, lsl #48", 0);
  /* memory: the scaled form at 0, at 8, at its maximum, and the unscaled negative frame form */
  CatBegin(); rc |= CatEnd("str x30, [sp]",          A64MemImm(CB, A_LR, A_SP, 0, 0));
  CatBegin(); rc |= CatEnd("str x29, [sp, #8]",      A64MemImm(CB, A_FP, A_SP, 8, 0));
  CatBegin(); rc |= CatEnd("ldr x9, [x10, #32760]",  A64MemImm(CB, A_ACC, A_SCR0, 32760, 1));
  CatBegin(); rc |= CatEnd("ldur x9, [x29, #-8]",    A64MemImm(CB, A_ACC, A_FP, -8, 1));
  CatBegin(); rc |= CatEnd("stur x9, [x29, #-256]",  A64MemImm(CB, A_ACC, A_FP, -256, 0));
  /* branches in BOTH directions -- the PC bias is the thing most often got wrong, and a sign
   * error shows up only in one of the two -- plus the indirect form and a PC-relative address */
  CatBegin(); rc |= CatEnd("b . + 16",   A64Branch(CB, 16, 0));
  CatBegin(); rc |= CatEnd("bl . - 8",   A64Branch(CB, -8, 1));
  CatBegin(); A64Blr(CB, A_SCR0);        rc |= CatEnd("blr x10", 0);
  CatBegin(); rc |= CatEnd("adr x9, . + 1029", A64Adr(CB, A_ACC, 1029));
  /* the far form, both signs: the low half's sign bit set (sxtw must not see it) and a
   * negative delta (sxtw must) */
  CatBegin(); rc |= CatEnd("adr x9, .; movz x16, #0x8004; movk x16, #0x12, lsl #16; "
                           "add x9, x9, w16, sxtw", A64AdrFar(CB, A_ACC, 0x128004));
  CatBegin(); rc |= CatEnd("adr x10, .; movz x16, #0xfff8; movk x16, #0xffff, lsl #16; "
                           "add x10, x10, w16, sxtw", A64AdrFar(CB, A_SCR0, -8));
  CatBegin(); A64Ret(CB);                rc |= CatEnd("ret", 0);
  /* the system-op group. DAIF is a MASK, so `daifset` is CLI and `daifclr` is STI; the #0x2
   * is the I bit on its own. `yield` and `wfi` are both in the hint space and differ by one
   * nibble, which is exactly the neighbour pair the catalog exists to separate. */
  CatBegin(); A64MrsDaif(CB, A_SCR0);    rc |= CatEnd("mrs x10, daif", 0);
  CatBegin(); A64MsrDaif(CB, A_SCR0);    rc |= CatEnd("msr daif, x10", 0);
  CatBegin(); A64MsrDaifSet(CB, 2);      rc |= CatEnd("msr daifset, #0x2", 0);
  CatBegin(); A64MsrDaifClr(CB, 2);      rc |= CatEnd("msr daifclr, #0x2", 0);
  CatBegin(); A64Yield(CB);              rc |= CatEnd("yield", 0);
  CatBegin(); A64Wfi(CB);                rc |= CatEnd("wfi", 0);
  CatBegin(); A64UbfxPage(CB, A_SCR0, A_SCR0); rc |= CatEnd("ubfx x10, x10, #12, #44", 0);
  CatBegin(); A64TlbiVaae1is(CB, A_SCR0); rc |= CatEnd("tlbi vaae1is, x10", 0);
  CatBegin(); A64DsbIshst(CB);           rc |= CatEnd("dsb ishst", 0);
  CatBegin(); A64DsbIsh(CB);             rc |= CatEnd("dsb ish", 0);
  CatBegin(); A64Isb(CB);                rc |= CatEnd("isb", 0);
  CatBegin(); A64MrsCntvct(CB, A_ACC);   rc |= CatEnd("mrs x9, cntvct_el0", 0);
  CatBegin(); A64MrsId(CB, A_ACC, 0);     rc |= CatEnd("mrs x9, midr_el1", 0);
  CatBegin(); A64MrsId(CB, A_ACC, 1);     rc |= CatEnd("mrs x9, mpidr_el1", 0);
  CatBegin(); A64MrsId(CB, A_ACC, 2);     rc |= CatEnd("mrs x9, id_aa64pfr0_el1", 0);
  CatBegin(); A64MrsId(CB, A_ACC, 3);     rc |= CatEnd("mrs x9, id_aa64isar0_el1", 0);
  CatBegin(); A64MrsId(CB, A_ACC, 4);     rc |= CatEnd("mrs x9, cntfrq_el0", 0);
  /* every remaining table row, both directions where writable: a wrong op1/CRn/CRm/op2 nibble
   * is a DIFFERENT, equally valid register, so only `as` can catch it. */
  for (int i = 5; i < A64_SYSREG_N; i++) {
    char txt[64];
    snprintf(txt, sizeof txt, "mrs x9, %s", kA64IdReg[i].name);
    CatBegin(); A64MrsId(CB, A_ACC, i); rc |= CatEnd(txt, 0);
    if (!kA64IdReg[i].rw) continue;
    snprintf(txt, sizeof txt, "msr %s, x10", kA64IdReg[i].name);
    CatBegin(); A64MsrSys(CB, i, A_SCR0); rc |= CatEnd(txt, 0);
  }
  CatBegin(); A64Eret(CB);               rc |= CatEnd("eret", 0);
  /* the `lock` statement's exclusive-monitor loop. LDXR/STXR (no acquire, no release) are
   * ONE BIT from these and would run identically on a single hart, so `as` is the only thing
   * that can tell the ordered forms from the unordered ones. STLR names xzr as Rt, which in
   * a memory form is register 31 -- the same five bits that mean `sp` elsewhere. */
  CatBegin(); A64Ldaxr(CB, A_SCR1, A_SCR0);          rc |= CatEnd("ldaxr x11, [x10]", 0);
  CatBegin(); A64Stlxr(CB, A_SCR1, A_SCR2, A_SCR0);  rc |= CatEnd("stlxr w11, x12, [x10]", 0);
  CatBegin(); A64Stlr(CB, A_XZR_SP, A_SCR0);         rc |= CatEnd("stlr xzr, [x10]", 0);
  CatBegin(); A64Ldaxrb(CB, A_ACC, A_SCR0);          rc |= CatEnd("ldaxrb w9, [x10]", 0);
  CatBegin(); A64Stlxrb(CB, A_X13, A_SCR1, A_SCR0);  rc |= CatEnd("stlxrb w13, w11, [x10]", 0);
  CatBegin(); A64Logic(CB, A64_BIC, A_SCR1, A_ACC, A_SCR2); rc |= CatEnd("bic x11, x9, x12", 0);
  /* logic, including the ORN that spells `~x`, and the SUB that spells `-x` */
  CatBegin(); A64Logic(CB, A64_AND, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("and x9, x10, x11", 0);
  CatBegin(); A64Logic(CB, A64_ORR, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("orr x9, x10, x11", 0);
  CatBegin(); A64Logic(CB, A64_EOR, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("eor x9, x10, x11", 0);
  CatBegin(); A64Logic(CB, A64_ORN, A_ACC, A_XZR_SP, A_SCR0); rc |= CatEnd("mvn x9, x10", 0);
  CatBegin(); A64Neg(CB, A_ACC, A_SCR0);                    rc |= CatEnd("neg x9, x10", 0);
  /* multiply, divide and the remainder's MSUB */
  CatBegin(); A64Mul(CB, A_ACC, A_SCR0, A_SCR1);            rc |= CatEnd("mul x9, x10, x11", 0);
  CatBegin(); A64Div(CB, A_ACC, A_SCR0, A_SCR1, 1);         rc |= CatEnd("sdiv x9, x10, x11", 0);
  CatBegin(); A64Div(CB, A_ACC, A_SCR0, A_SCR1, 0);         rc |= CatEnd("udiv x9, x10, x11", 0);
  CatBegin(); A64Msub(CB, A_ACC, A_SCR0, A_SCR1, A_SCR2);   rc |= CatEnd("msub x9, x10, x11, x12", 0);
  /* the three variable shifts: LSR and ASR differ only on negative values */
  CatBegin(); A64ShiftReg(CB, A64_LSL, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("lsl x9, x10, x11", 0);
  CatBegin(); A64ShiftReg(CB, A64_LSR, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("lsr x9, x10, x11", 0);
  CatBegin(); A64ShiftReg(CB, A64_ASR, A_ACC, A_SCR0, A_SCR1); rc |= CatEnd("asr x9, x10, x11", 0);
  /* comparison and its flag readers */
  CatBegin(); rc |= CatEnd("cmp x9, #7", A64CmpImm(CB, A_ACC, 7));
  CatBegin(); A64CmpReg(CB, A_ACC, A_SCR0);                 rc |= CatEnd("cmp x9, x10", 0);
  CatBegin(); A64Cset(CB, A_ACC, A64_EQ);                   rc |= CatEnd("cset x9, eq", 0);
  CatBegin(); A64Cset(CB, A_ACC, A64_LT);                   rc |= CatEnd("cset x9, lt", 0);
  CatBegin(); A64Cset(CB, A_ACC, A64_LO);                   rc |= CatEnd("cset x9, lo", 0);
  CatBegin(); rc |= CatEnd("b.eq . + 16", A64BCond(CB, A64_EQ, 16));
  CatBegin(); rc |= CatEnd("b.ne . - 8",  A64BCond(CB, A64_NE, -8));
  /* the extensions a narrow return or load needs, both signs, all three widths */
  CatBegin(); rc |= CatEnd("sxtb x9, w10", A64Extend(CB, A_ACC, A_SCR0, 8, 1));
  CatBegin(); rc |= CatEnd("sxth x9, w10", A64Extend(CB, A_ACC, A_SCR0, 16, 1));
  CatBegin(); rc |= CatEnd("sxtw x9, w10", A64Extend(CB, A_ACC, A_SCR0, 32, 1));
  CatBegin(); rc |= CatEnd("ubfx x9, x10, #0, #8",  A64Extend(CB, A_ACC, A_SCR0, 8, 0));
  CatBegin(); rc |= CatEnd("ubfx x9, x10, #0, #16", A64Extend(CB, A_ACC, A_SCR0, 16, 0));
  CatBegin(); rc |= CatEnd("ubfx x9, x10, #0, #32", A64Extend(CB, A_ACC, A_SCR0, 32, 0));
  /* THE EVAL SLOT ITSELF, as a sequence. A row for a composite is worth more than a row for
   * its parts: this one pins the SLOT SIZE -- 16 bytes on this arm, not 8 -- in bytes the
   * assembler agrees with, so a future "simplification" to 8 fails here and not in a blob
   * that faults on an unaligned sp. */
  /* the narrow memory forms, both directions and both signs */
  CatBegin(); rc |= CatEnd("strb w9, [x10]",   A64MemNarrow(CB, A_ACC, A_SCR0, 0, 0, 8, 0));
  CatBegin(); rc |= CatEnd("strh w9, [x10, #2]", A64MemNarrow(CB, A_ACC, A_SCR0, 2, 0, 16, 0));
  CatBegin(); rc |= CatEnd("str w9, [x10, #4]",  A64MemNarrow(CB, A_ACC, A_SCR0, 4, 0, 32, 0));
  CatBegin(); rc |= CatEnd("ldrb w9, [x10]",   A64MemNarrow(CB, A_ACC, A_SCR0, 0, 1, 8, 0));
  CatBegin(); rc |= CatEnd("ldrh w9, [x10, #2]", A64MemNarrow(CB, A_ACC, A_SCR0, 2, 1, 16, 0));
  CatBegin(); rc |= CatEnd("ldr w9, [x10, #4]",  A64MemNarrow(CB, A_ACC, A_SCR0, 4, 1, 32, 0));
  CatBegin(); rc |= CatEnd("ldrsb x9, [x10]",  A64MemNarrow(CB, A_ACC, A_SCR0, 0, 1, 8, 1));
  CatBegin(); rc |= CatEnd("ldrsh x9, [x10, #2]", A64MemNarrow(CB, A_ACC, A_SCR0, 2, 1, 16, 1));
  CatBegin(); rc |= CatEnd("ldrsw x9, [x10, #4]", A64MemNarrow(CB, A_ACC, A_SCR0, 4, 1, 32, 1));
  /* ... and the UNSCALED forms, which are the only ones a frame slot at a NEGATIVE offset
   * can use: all three widths, both directions, and the signed loads */
  CatBegin(); rc |= CatEnd("sturb w9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 0, 8, 0));
  CatBegin(); rc |= CatEnd("ldurb w9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 1, 8, 0));
  CatBegin(); rc |= CatEnd("ldursb x9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 1, 8, 1));
  CatBegin(); rc |= CatEnd("sturh w9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 0, 16, 0));
  CatBegin(); rc |= CatEnd("ldursh x9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 1, 16, 1));
  CatBegin(); rc |= CatEnd("stur w9, [x29, #-8]", A64MemNarrow(CB, A_ACC, A_FP, -8, 0, 32, 0));
  CatBegin(); rc |= CatEnd("ldursw x9, [x29, #-255]", A64MemNarrow(CB, A_ACC, A_FP, -255, 1, 32, 1));
  /* THE WIDTH DISPATCH ITSELF. Each narrow form above is pinned on its own, so a row here
   * adds exactly one thing: that a pointed-to TYPE picks the form that type means. A
   * mapping typo (RT_I16 reaching the 8-bit encoder) would leave every row above green. */
  CatBegin(); rc |= CatEnd("ldr x9, [x10]",     A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_I64));
  CatBegin(); rc |= CatEnd("ldrb w9, [x10]",    A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_U8));
  CatBegin(); rc |= CatEnd("ldrsb x9, [x10]",   A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_I8));
  CatBegin(); rc |= CatEnd("ldrh w9, [x10]",    A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_U16));
  CatBegin(); rc |= CatEnd("ldrsh x9, [x10]",   A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_I16));
  CatBegin(); rc |= CatEnd("ldr w9, [x10]",     A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_U32));
  CatBegin(); rc |= CatEnd("ldrsw x9, [x10]",   A64TypedMem(CB, A_ACC, A_SCR0, 0, 1, RT_I32));
  CatBegin(); rc |= CatEnd("strb w9, [x10]",    A64TypedMem(CB, A_ACC, A_SCR0, 0, 0, RT_U8));
  CatBegin(); rc |= CatEnd("strh w9, [x10]",    A64TypedMem(CB, A_ACC, A_SCR0, 0, 0, RT_I16));
  CatBegin(); rc |= CatEnd("str w9, [x10]",     A64TypedMem(CB, A_ACC, A_SCR0, 0, 0, RT_I32));
  CatBegin(); rc |= CatEnd("str x9, [x10]",     A64TypedMem(CB, A_ACC, A_SCR0, 0, 0, RT_U64));
  { I64 sd = 0;
    CatBegin(); A64Push(CB, &sd, A_ACC); rc |= CatEnd("sub sp, sp, #16; str x9, [sp]", 0);
    CatBegin(); A64Pop(CB, &sd, A_ACC);  rc |= CatEnd("ldr x9, [sp]; add sp, sp, #16", 0); }

  /* THE COMPOSITE LOWERINGS, SPELLED OUT. The coverage rule below does not demand these --
   * they pack no word of their own -- but a row is the only place the intended SEQUENCE is
   * written in text, and that is where a transposed argument shows: every one of these
   * helpers takes its registers and its selector as plain `int`, so `sub x9, x11, x9` for
   * `sub x9, x9, x11` compiles, assembles, and is wrong only for the operators that do not
   * commute. The exec oracle would catch it too, one case later and one bisect further away.
   *
   * SUB_EQU and SHR_EQU are chosen for that reason: `-=` names the operand order and `>>=`
   * names both the ARITHMETIC shift and the register the count is read from. The narrow
   * width is in the second row because a compound assignment on a narrow member must load
   * and store narrow while the arithmetic stays 64-bit. */
  { I64 sd = 2;
    CatBegin(); A64CompoundAssign(CB, &sd, IC_SUB_EQU, RT_I64);
    rc |= CatEnd("ldr x11, [sp]; add sp, sp, #16; ldr x10, [sp]; add sp, sp, #16; "
                 "ldr x9, [x10]; sub x9, x9, x11; str x9, [x10]; "
                 "sub sp, sp, #16; str x9, [sp]", 0);
    sd = 2;
    CatBegin(); A64CompoundAssign(CB, &sd, IC_SHR_EQU, RT_U32);
    rc |= CatEnd("ldr x11, [sp]; add sp, sp, #16; ldr x10, [sp]; add sp, sp, #16; "
                 "ldr w9, [x10]; asr x9, x9, x11; str w9, [x10]; "
                 "sub sp, sp, #16; str x9, [sp]", 0);
    /* `member++` on a U32 beside an I64: the POST form yields the OLD value, and the
     * read-modify-write is 32 bits wide or it destroys the neighbour. */
    sd = 0;
    CatBegin(); A64IncDec(CB, &sd, 1, TRUE, RT_U32);
    rc |= CatEnd("mov x10, x9; ldr w11, [x10]; mov x9, x11; add x9, x9, #1; "
                 "str w9, [x10]; mov x9, x11; sub sp, sp, #16; str x9, [sp]", 0);
    /* ... and a POINTER's ++ steps by the pointee's SIZE, which can be a whole class. */
    sd = 0;
    CatBegin(); A64IncDec(CB, &sd, 16, FALSE, RT_I64);
    rc |= CatEnd("mov x10, x9; ldr x11, [x10]; mov x9, x11; add x9, x9, #16; "
                 "str x9, [x10]; sub sp, sp, #16; str x9, [sp]", 0); }
  return rc;
}

/* ── THE asm{} TEXT ASSEMBLER (docs/SELF_HOST_PER_ISA.md section 9, T2) ─────────────────────
 *
 * One GNU-syntax statement in, its bytes out, ONLY through the encoders above -- each of which
 * has catalog rows `make encoder-check` holds against aarch64-elf-as. A form with no encoder
 * here is refused by name; the fix is an encoder plus a catalog row, never bytes typed here.
 * `make isa-table-check` runs every row of tests/isa/arm64.tsv through this and requires the
 * row's bytes. */
enum { A64K_X, A64K_W, A64K_SP, A64K_XZR, A64K_WZR, A64K_D };
static int A64AsmReg(const char *s, int *num, int *kind) {
  char c = (char)tolower((unsigned char)s[0]);
  if (AsmTextEq(s, "sp"))  { *num = A_XZR_SP; *kind = A64K_SP;  return 1; }
  if (AsmTextEq(s, "xzr")) { *num = A_XZR_SP; *kind = A64K_XZR; return 1; }
  if (AsmTextEq(s, "wzr")) { *num = A_XZR_SP; *kind = A64K_WZR; return 1; }
  if (AsmTextEq(s, "lr"))  { *num = 30; *kind = A64K_X; return 1; }
  if (AsmTextEq(s, "fp"))  { *num = 29; *kind = A64K_X; return 1; }
  if ((c == 'x' || c == 'w' || c == 'd') && isdigit((unsigned char)s[1])) {
    char *e; long n = strtol(s + 1, &e, 10);
    if (*e || n < 0 || n > (c == 'd' ? 31 : 30)) return 0;
    *num = (int)n; *kind = c == 'x' ? A64K_X : c == 'w' ? A64K_W : A64K_D;
    return 1;
  }
  return 0;
}
/* A 64-bit general register (x0-x30); `sp_ok`/`zr_ok` admit register 31 as that one. */
static int A64AsmX(const char *s, int sp_ok, int zr_ok) {
  int n, k;
  if (!A64AsmReg(s, &n, &k)) return -1;
  if (k == A64K_X || (k == A64K_SP && sp_ok) || (k == A64K_XZR && zr_ok)) return n;
  return -1;
}
static int A64AsmWr(const char *s, int zr_ok) {
  int n, k;
  if (!A64AsmReg(s, &n, &k)) return -1;
  return (k == A64K_W || (k == A64K_WZR && zr_ok)) ? n : -1;
}
static int A64AsmD(const char *s) {
  int n, k;
  return A64AsmReg(s, &n, &k) && k == A64K_D ? n : -1;
}
static int A64AsmImm(const char *s, I64 *v) { return s[0] == '#' && AsmTextNum(s + 1, v); }
/* [xN|sp] or [xN|sp, #off]; no pre/post index. */
static int A64AsmMem(const char *s0, int *rn, I64 *off) {
  char t[96], *ops[3], *mn;
  size_t L = strlen(s0);
  if (L < 3 || s0[0] != '[' || s0[L - 1] != ']' || L >= sizeof t) return 0;
  t[0] = 'm'; t[1] = ' '; memcpy(t + 2, s0 + 1, L - 2); t[L] = 0;
  int n = AsmTextSplit(t, &mn, ops, 3);
  if (n < 1 || n > 2 || (*rn = A64AsmX(ops[0], 1, 0)) < 0) return 0;
  *off = 0;
  return n == 1 || A64AsmImm(ops[1], off);
}
static int A64AsmCond(const char *s) {
  static const char *const cc[] = { "eq", "ne", "hs", "lo", "mi", "pl", "vs", "vc",
                                    "hi", "ls", "ge", "lt", "gt", "le", "al" };
  for (int i = 0; i < 15; i++) if (AsmTextEq(s, cc[i])) return i;
  if (AsmTextEq(s, "cs")) return A64_HS;
  if (AsmTextEq(s, "cc")) return A64_LO;
  return -1;
}
/* The narrow load/store mnemonics: rt, width and signedness from the spelling. ldr/str with a
 * W register is the 32-bit form; the signed loads take an X destination. */
static int A64AsmNarrow(const char *mn, const char *rt, int *d, int *bits, int *sgn, int *rc) {
  static const struct { const char *mn; int bits, sgn, x; } t[] = {
    { "ldrb", 8, 0, 0 },  { "ldurb", 8, 0, 0 },  { "strb", 8, 0, 0 },  { "sturb", 8, 0, 0 },
    { "ldrh", 16, 0, 0 }, { "ldurh", 16, 0, 0 }, { "strh", 16, 0, 0 }, { "sturh", 16, 0, 0 },
    { "ldr", 32, 0, 0 },  { "ldur", 32, 0, 0 },  { "str", 32, 0, 0 },  { "stur", 32, 0, 0 },
    { "ldrsb", 8, 1, 1 }, { "ldursb", 8, 1, 1 }, { "ldrsh", 16, 1, 1 }, { "ldursh", 16, 1, 1 },
    { "ldrsw", 32, 1, 1 }, { "ldursw", 32, 1, 1 },
  };
  *rc = 0;
  for (unsigned i = 0; i < sizeof t / sizeof t[0]; i++) {
    if (!AsmTextEq(mn, t[i].mn)) continue;
    *d = t[i].x ? A64AsmX(rt, 0, 0) : A64AsmWr(rt, mn[0] == 's' || mn[0] == 'S');
    *bits = t[i].bits; *sgn = t[i].sgn;
    return *d >= 0;
  }
  return 0;
}
#define A64_ASM_FAIL(...) do { snprintf(err, errcap, __VA_ARGS__); return -1; } while (0)
static int A64AsmStmt(AsmText *a, char *stmt, U8 *out, char *err, int errcap) {
  char *mn, *op[5];
  int n = AsmTextSplit(stmt, &mn, op, 5);
  if (n < 0) A64_ASM_FAIL("too many operands");
  U8 *p = out;
  I64 r = AsmTextPc(a), v = 0, t = 0;
  int rc = 0, d, x, y, z;
#define B out, &p, &r
#define IS(m, k) (AsmTextEq(mn, m) && n == (k))
  if (IS("ret", 0)) A64Ret(B);
  else if (IS("yield", 0)) A64Yield(B);
  else if (IS("wfi", 0)) A64Wfi(B);
  else if (IS("isb", 0)) A64Isb(B);
  else if (IS("dsb", 1) && AsmTextEq(op[0], "ish")) A64DsbIsh(B);
  else if (IS("dsb", 1) && AsmTextEq(op[0], "ishst")) A64DsbIshst(B);
  else if (IS("brk", 1) && A64AsmImm(op[0], &v) && v == 0) A64Brk(B);
  else if ((IS("br", 1) || IS("blr", 1)) && (x = A64AsmX(op[0], 0, 0)) >= 0)
    { if (AsmTextEq(mn, "br")) A64Br(B, x); else A64Blr(B, x); }
  else if ((IS("b", 1) || IS("bl", 1))) {
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    rc = A64Branch(B, t, AsmTextEq(mn, "bl"));
  } else if (n == 1 && !strncmp(mn, "b.", 2) && A64AsmCond(mn + 2) >= 0) {
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    rc = A64BCond(B, A64AsmCond(mn + 2), t);
  } else if (IS("ic", 1) && AsmTextEq(op[0], "iallu")) A64IcIallu(B);
  else if (IS("dc", 2) && AsmTextEq(op[0], "cvau") && (x = A64AsmX(op[1], 0, 0)) >= 0) A64DcCvau(B, x);
  else if ((IS("cbz", 2) || IS("cbnz", 2)) && (d = A64AsmX(op[0], 0, 0)) >= 0) {
    if (AsmTextTarget(a, op[1], &t, err, errcap)) return -1;
    rc = A64Cbz(B, d, t, AsmTextEq(mn, "cbnz"));
  } else if ((IS("stp", 3) || IS("ldp", 3) || IS("stp", 4) || IS("ldp", 4)) &&
             (d = A64AsmX(op[0], 0, 0)) >= 0 && (y = A64AsmX(op[1], 0, 0)) >= 0) {
    /* writeback only: [xn, #off]! (pre) or [xn], #off (post) */
    int load = mn[0] == 'l' || mn[0] == 'L', pre;
    size_t L = strlen(op[2]);
    if (n == 3 && L > 2 && op[2][L - 1] == '!') {
      op[2][L - 1] = 0;
      if (!A64AsmMem(op[2], &x, &v)) A64_ASM_FAIL("expected [xN, #off]!");
      pre = 1;
    } else if (n == 4 && A64AsmMem(op[2], &x, &t) && !t && A64AsmImm(op[3], &v)) pre = 0;
    else A64_ASM_FAIL("%s: only the writeback forms [xN, #off]! and [xN], #off", mn);
    rc = A64PairWb(B, load, pre, d, y, x, v);
  } else if (IS("adr", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0) {
    if (AsmTextTarget(a, op[1], &t, err, errcap)) return -1;
    rc = A64Adr(B, d, t);
  } else if ((IS("add", 3) || IS("sub", 3)) && (d = A64AsmX(op[0], 1, 0)) >= 0 &&
             (x = A64AsmX(op[1], 1, 0)) >= 0 && A64AsmImm(op[2], &v))
    rc = A64AddSubImm(B, d, x, v, AsmTextEq(mn, "sub"));
  else if ((IS("add", 3) || IS("sub", 3)) && (d = A64AsmX(op[0], 0, 0)) >= 0 &&
           (x = A64AsmX(op[1], 0, 0)) >= 0 && (y = A64AsmX(op[2], 0, 0)) >= 0)
    A64AddSubReg(B, d, x, y, AsmTextEq(mn, "sub"));
  else if (IS("add", 4) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0 &&
           (y = A64AsmWr(op[2], 0)) >= 0 && AsmTextEq(op[3], "sxtw"))
    A64AddSxtw(B, d, x, y);
  else if (IS("mov", 2) && ((d = A64AsmX(op[0], 1, 0)) >= 0) && (x = A64AsmX(op[1], 1, 0)) >= 0) {
    if (d == A_XZR_SP || x == A_XZR_SP) rc = A64AddSubImm(B, d, x, 0, 0);   /* reg 31 is sp here */
    else A64MovReg(B, d, x);
  } else if ((IS("movz", 2) || IS("movk", 2) || IS("movn", 2) || IS("movz", 3) || IS("movk", 3) ||
              IS("movn", 3)) && (d = A64AsmX(op[0], 0, 0)) >= 0 && A64AsmImm(op[1], &v)) {
    I64 sh = 0;
    const char *ls = n == 3 ? op[2] + 3 : "";
    while (*ls == ' ') ls++;
    if (n == 3 && (strncmp(op[2], "lsl", 3) || !A64AsmImm(ls, &sh) || sh % 16))
      A64_ASM_FAIL("the shift must be `lsl #0/16/32/48`");
    rc = A64MovWide(B, AsmTextEq(mn, "movz") ? A64_MOVZ : AsmTextEq(mn, "movk") ? A64_MOVK : A64_MOVN,
                    d, v, (int)(sh / 16));
  } else if ((IS("ldr", 2) || IS("str", 2) || IS("ldur", 2) || IS("stur", 2)) &&
             (d = A64AsmX(op[0], 0, AsmTextEq(mn, "str") || AsmTextEq(mn, "stur"))) >= 0) {
    if (!A64AsmMem(op[1], &x, &v)) A64_ASM_FAIL("expected [xN] or [xN, #off]");
    int unscaled = mn[2] == 'u' || mn[2] == 'U';
    int scaled_ok = v >= 0 && (v & 7) == 0 && (v >> 3) <= 0xFFF;
    if (unscaled == scaled_ok) A64_ASM_FAIL("offset %lld wants %s", (long long)v, unscaled ? "ldr/str" : "ldur/stur");
    rc = A64MemImm(B, d, x, v, mn[0] == 'l' || mn[0] == 'L');
  } else if (n == 2 && A64AsmMem(op[1], &x, &v) && A64AsmNarrow(mn, op[0], &d, &y, &z, &rc)) {
    /* ldrb/ldrh/ldr w/ldrs{b,h,w} x/strb/strh/str w, and their ldur/stur spellings */
    int load = mn[0] == 'l' || mn[0] == 'L', unscaled = mn[2] == 'u' || mn[2] == 'U';
    I64 sc = y / 8;
    int scaled_ok = v >= 0 && v % sc == 0 && v / sc <= 0xFFF;
    if (unscaled == scaled_ok) A64_ASM_FAIL("offset %lld wants the %s form", (long long)v, unscaled ? "scaled" : "unscaled");
    rc = A64MemNarrow(B, d, x, v, load, y, z);
  } else if ((IS("scvtf", 2) && (d = A64AsmD(op[0])) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0))
    A64FpXfer(B, A64_SCVTF, d, x);
  else if (IS("fcvtzs", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmD(op[1])) >= 0)
    A64FpXfer(B, A64_FCVTZS, d, x);
  else if (IS("fcvtms", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmD(op[1])) >= 0)
    A64FpXfer(B, A64_FCVTMS, d, x);
  else if (IS("fcvtas", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmD(op[1])) >= 0)
    A64FpXfer(B, A64_FCVTAS, d, x);
  else if (IS("fmov", 2) && (d = A64AsmD(op[0])) >= 0 && (x = A64AsmX(op[1], 0, 1)) >= 0)
    A64FpXfer(B, A64_FMOV_X2F, d, x);
  else if (IS("fmov", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmD(op[1])) >= 0)
    A64FpXfer(B, A64_FMOV_F2X, d, x);
  else if ((IS("fsqrt", 2) || IS("fabs", 2) || IS("fneg", 2)) && (d = A64AsmD(op[0])) >= 0 &&
           (x = A64AsmD(op[1])) >= 0)
    A64FpXfer(B, AsmTextEq(mn, "fsqrt") ? A64_FSQRT : AsmTextEq(mn, "fabs") ? A64_FABS : A64_FNEG, d, x);
  else if ((IS("fadd", 3) || IS("fsub", 3) || IS("fmul", 3) || IS("fdiv", 3)) &&
           (d = A64AsmD(op[0])) >= 0 && (x = A64AsmD(op[1])) >= 0 && (y = A64AsmD(op[2])) >= 0)
    A64FpBin(B, AsmTextEq(mn, "fadd") ? A64_FADD : AsmTextEq(mn, "fsub") ? A64_FSUB
              : AsmTextEq(mn, "fmul") ? A64_FMUL : A64_FDIV, d, x, y);
  else if (IS("fcmp", 2) && (d = A64AsmD(op[0])) >= 0 && (x = A64AsmD(op[1])) >= 0)
    A64FpCmp(B, d, x);
  else if (IS("mrs", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && AsmTextEq(op[1], "daif")) A64MrsDaif(B, d);
  else if (IS("mrs", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && AsmTextEq(op[1], "cntvct_el0")) A64MrsCntvct(B, d);
  else if (IS("mrs", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && A64IdRegFind(op[1]) >= 0)
    A64MrsId(B, d, A64IdRegFind(op[1]));
  else if (IS("msr", 2) && AsmTextEq(op[0], "daif") && (x = A64AsmX(op[1], 0, 0)) >= 0) A64MsrDaif(B, x);
  else if (IS("msr", 2) && A64IdRegFind(op[0]) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0) {
    if (kA64IdReg[A64IdRegFind(op[0])].rw) A64MsrSys(B, A64IdRegFind(op[0]), x);
    else A64_ASM_FAIL("msr %s: that system register is read-only", op[0]);
  }
  else if (IS("eret", 0)) A64Eret(B);
  else if (IS("msr", 2) && AsmTextEq(op[0], "daifset") && A64AsmImm(op[1], &v) && v >= 0 && v <= 15)
    A64MsrDaifSet(B, (int)v);
  else if (IS("msr", 2) && AsmTextEq(op[0], "daifclr") && A64AsmImm(op[1], &v) && v >= 0 && v <= 15)
    A64MsrDaifClr(B, (int)v);
  else if (IS("tlbi", 2) && AsmTextEq(op[0], "vaae1is") && (x = A64AsmX(op[1], 0, 0)) >= 0) A64TlbiVaae1is(B, x);
  else if (IS("ubfx", 4) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0 &&
           A64AsmImm(op[2], &v) && A64AsmImm(op[3], &t)) {
    if (v == 12 && t == 44) A64UbfxPage(B, d, x);
    else if (v == 0 && (t == 8 || t == 16 || t == 32)) rc = A64Extend(B, d, x, (int)t, 0);
    else A64_ASM_FAIL("ubfx #%lld, #%lld has no encoder (only #0 with 8/16/32, and #12, #44)", (long long)v, (long long)t);
  } else if ((IS("sxtb", 2) || IS("sxth", 2) || IS("sxtw", 2)) && (d = A64AsmX(op[0], 0, 0)) >= 0 &&
             (x = A64AsmWr(op[1], 0)) >= 0)
    rc = A64Extend(B, d, x, mn[3] == 'b' || mn[3] == 'B' ? 8 : mn[3] == 'h' || mn[3] == 'H' ? 16 : 32, 1);
  else if (IS("ldaxr", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && A64AsmMem(op[1], &x, &v) && !v) A64Ldaxr(B, d, x);
  else if (IS("ldaxrb", 2) && (d = A64AsmWr(op[0], 0)) >= 0 && A64AsmMem(op[1], &x, &v) && !v) A64Ldaxrb(B, d, x);
  else if (IS("stlr", 2) && (d = A64AsmX(op[0], 0, 1)) >= 0 && A64AsmMem(op[1], &x, &v) && !v) A64Stlr(B, d, x);
  else if (IS("stlxr", 3) && (z = A64AsmWr(op[0], 0)) >= 0 && (d = A64AsmX(op[1], 0, 1)) >= 0 &&
           A64AsmMem(op[2], &x, &v) && !v) A64Stlxr(B, z, d, x);
  else if (IS("stlxrb", 3) && (z = A64AsmWr(op[0], 0)) >= 0 && (d = A64AsmWr(op[1], 1)) >= 0 &&
           A64AsmMem(op[2], &x, &v) && !v) A64Stlxrb(B, z, d, x);
  else if ((IS("and", 3) || IS("orr", 3) || IS("eor", 3) || IS("bic", 3) || IS("orn", 3) ||
            IS("mul", 3) || IS("sdiv", 3) || IS("udiv", 3) || IS("lsl", 3) || IS("lsr", 3) ||
            IS("asr", 3)) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 1)) >= 0 &&
           (y = A64AsmX(op[2], 0, 0)) >= 0) {
    if      (AsmTextEq(mn, "and")) A64Logic(B, A64_AND, d, x, y);
    else if (AsmTextEq(mn, "orr")) A64Logic(B, A64_ORR, d, x, y);
    else if (AsmTextEq(mn, "eor")) A64Logic(B, A64_EOR, d, x, y);
    else if (AsmTextEq(mn, "bic")) A64Logic(B, A64_BIC, d, x, y);
    else if (AsmTextEq(mn, "orn")) A64Logic(B, A64_ORN, d, x, y);
    else if (AsmTextEq(mn, "mul")) A64Mul(B, d, x, y);
    else if (AsmTextEq(mn, "sdiv") || AsmTextEq(mn, "udiv")) A64Div(B, d, x, y, mn[0] == 's' || mn[0] == 'S');
    else A64ShiftReg(B, AsmTextEq(mn, "lsl") ? A64_LSL : AsmTextEq(mn, "lsr") ? A64_LSR : A64_ASR, d, x, y);
  } else if (IS("msub", 4) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0 &&
             (y = A64AsmX(op[2], 0, 0)) >= 0 && (z = A64AsmX(op[3], 0, 0)) >= 0)
    A64Msub(B, d, x, y, z);
  else if (IS("mvn", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0)
    A64Logic(B, A64_ORN, d, A_XZR_SP, x);
  else if (IS("neg", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (x = A64AsmX(op[1], 0, 0)) >= 0)
    A64Neg(B, d, x);
  else if (IS("cmp", 2) && (x = A64AsmX(op[0], 0, 0)) >= 0 && A64AsmImm(op[1], &v)) rc = A64CmpImm(B, x, v);
  else if (IS("cmp", 2) && (x = A64AsmX(op[0], 0, 0)) >= 0 && (y = A64AsmX(op[1], 0, 0)) >= 0) A64CmpReg(B, x, y);
  else if (IS("cset", 2) && (d = A64AsmX(op[0], 0, 0)) >= 0 && (z = A64AsmCond(op[1])) >= 0 && z < A64_AL)
    A64Cset(B, d, z);
  else A64_ASM_FAIL("no arm64 encoder for this form (%s with %d operand(s))", mn, n);
#undef IS
#undef B
  if (rc == 1) A64_ASM_FAIL("the operand is out of range for %s", mn);
  if (rc) A64_ASM_FAIL("%s: misaligned or unencodable operand", mn);
  return (int)(p - out);
}

const TargetBackend arm64_backend = {
  /*name*/              "arm64",
  /*begin_compile*/     A64BeginCompile,
  /*begin_pass*/        A64BeginPass,
  /*emit_expr_prologue*/A64EmitExprPrologue,
  /*emit_helpers*/      A64EmitHelpers,
  /*emit_one_ic*/       A64EmitOneIC,
  /*emit_catalog*/      A64Catalog,
  /*asm_stmt*/          A64AsmStmt,
};
