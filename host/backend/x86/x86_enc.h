/* host/backend/x86/x86_enc.h — x86 instruction encoder (table-driven).
 *
 * The table is GENERATED from Compiler/OpCodes.DD by tools/x86/gen_x86_tab.py — TempleOS's
 * own x86 opcode table, 325 mnemonics / 923 forms. See docs/MULTIARCH.md §3 (status
 * 2026-11-08) for why x86 is generated rather than hand-written.
 *
 * STANDALONE, exactly as host/backend/relax.c is: NOT in COMPILER_SOURCES. Wiring it behind
 * the TargetBackend vtable needs M4c-core.
 *
 * Verified by `make x86-asm-stress`, which does NOT diff bytes against clang: equal-length
 * alternate encodings make that report non-defects. It runs both sides through the same
 * DISASSEMBLER and compares the decoded text (docs/MULTIARCH.md §3e), pins 26 encodings by
 * hand, requires 10 instructions to be REFUSED, and checks 16 branch blocks against our own
 * resolved layout rather than against clang at all (§3g).
 *
 * Form selection follows Compiler/Asm.HC's AsmInsOpcode: try every form whose operand kinds
 * the actual operands satisfy, keep the shortest. The BYTE-LEVEL rules (REX, ModRM, SIB,
 * disp size) are written to the x86-64 architecture here rather than transliterated from
 * Asm.HC, because HolyC's precedence makes `(reg&7)<<3+5` read differently than in C (see
 * docs/HOLYC_STRUCT_LIMITS.md, the shift-precedence entry). The oracle is what settles them.
 */
#ifndef HOST_BACKEND_X86_ENC_H
#define HOST_BACKEND_X86_ENC_H
#include <stdint.h>

/* IEF_* (Kernel/KernelA.HH:1739), mirrored. */
#define X86F_OP_SIZE16        0x001
#define X86F_OP_SIZE32        0x002
#define X86F_PLUS_OPCODE      0x004
#define X86F_DONT_SWITCH_MODES 0x008
#define X86F_DFT              0x010
#define X86F_NOT_IN_64_BIT    0x020
#define X86F_REX48            0x040
#define X86F_REX_ONLY_R8_R15  0x080
#define X86F_REX_XOR_LIKE     0x100
#define X86F_STI_LIKE         0x200
#define X86F_ENDING_ZERO      0x400

/* Slash values (KernelA.HH:1752). */
#define X86_SV_R_REG  8
#define X86_SV_I_REG  9
#define X86_SV_NONE  11

/* opcode_modifier, AsmPrsInsFlags' LstMatch order. */
enum { X86_OM_NO = 0, X86_OM_CB, X86_OM_CW, X86_OM_CD, X86_OM_CP,
       X86_OM_IB, X86_OM_IW, X86_OM_ID };

typedef enum { X86RC_R8 = 0, X86RC_R16, X86RC_R32, X86RC_R64,
               X86RC_MM, X86RC_XMM, X86RC_FSTK, X86RC_SEG } X86RegClass;

/* Operand kinds, in the order tools/x86/gen_x86_tab.py's ARGS list emits them. */
typedef enum {
  X86A_NONE = 0,
  X86A_R8, X86A_R16, X86A_R32, X86A_R64,
  X86A_RM8, X86A_RM16, X86A_RM32, X86A_RM64,
  X86A_M8, X86A_M16, X86A_M32, X86A_M64,
  X86A_IMM8, X86A_IMM16, X86A_IMM32, X86A_IMM64,
  X86A_UIMM8, X86A_UIMM16, X86A_UIMM32, X86A_UIMM64,
  X86A_REL8, X86A_REL16, X86A_REL32,
  X86A_MOFFS8, X86A_MOFFS16, X86A_MOFFS32, X86A_MOFFS64,
  X86A_AL, X86A_AX, X86A_EAX, X86A_RAX, X86A_CL, X86A_DX,
  X86A_ST0, X86A_STI, X86A_SREG,
  X86A_CS, X86A_SS, X86A_DS, X86A_ES, X86A_FS, X86A_GS,
  X86A_MM, X86A_XMM,
  X86A_N
} X86ArgKind;

typedef struct X86Reg  { const char *name; uint8_t cls; uint8_t num; } X86Reg;
typedef struct X86Form { uint8_t oc[4]; uint8_t oc_n; uint16_t flags;
                         int8_t slash; uint8_t mod; uint8_t a1, a2; } X86Form;
typedef struct X86MnEntry { const char *mn; uint16_t start; uint16_t cnt; } X86MnEntry;
typedef struct X86Alias   { const char *alias; const char *mn; } X86Alias;

/* An actual operand handed to the encoder. */
typedef enum { X86O_NONE = 0, X86O_REG, X86O_MEM, X86O_IMM, X86O_REL } X86OpClass;
typedef struct X86Op {
  uint8_t  oc;       /* X86O_*                                                        */
  uint8_t  cls;      /* REG: X86RC_*.  MEM: access width in BITS (8/16/32/64)         */
  int8_t   reg;      /* REG: physical number.  MEM: base register, -1 for none        */
  int8_t   index;    /* MEM: index register, -1 for none                              */
  uint8_t  scale;    /* MEM: 1/2/4/8                                                  */
  int      have_disp;/* MEM: a displacement was written (0 disp still encodes mod=01   */
                     /*      when the base is rbp/r13)                                */
  int64_t  disp;     /* MEM displacement, IMM value, or REL byte delta                */
} X86Op;

/* Encode one instruction into `out` (needs 16 bytes). Returns the byte count, or -1 with a
 * reason in `err`. `mode` is 64, 32 or 16. Mnemonics and register names are the table's
 * (TempleOS') spellings, case-insensitive; aliases resolve. */
int x86_encode(uint8_t *out, const char *mn, const X86Op *a1, const X86Op *a2,
               int mode, char *err, int errcap);

/* Look up a register by the table's name (case-insensitive). NULL if unknown. */
const X86Reg *x86_reg_by_name(const char *name);

/* The REL (label-relative) forms of a mnemonic, smallest encoding first: `size[i]` is the
 * total encoded bytes at class i and `relb[i]` the width of its relative field. Returns the
 * class count, or -1 for an unknown mnemonic (0 if it has no REL form).
 *
 * This is how host/backend/x86/x86_asm.c learns the size classes relax.c needs, and the
 * counts come from the generated table rather than being hardcoded: `CALL` has ONE class
 * (the table carries `0xE8, !&CD REL32` and no REL8 row) while `JMP` and the `Jcc`s have two,
 * growing by different amounts. Reading the table beats probing x86_encode(), which reports a
 * size but not which form produced it -- so a probe records CALL's field as 1 byte wide. */
int x86_rel_classes(const char *mn, int mode, int *size, int *relb, int max);

/* Table sizes, for gates that assert the generator ran. */
void x86_table_counts(int *mnemonics, int *forms, int *regs, int *aliases);

#endif /* HOST_BACKEND_X86_ENC_H */
