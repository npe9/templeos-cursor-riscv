/* tests/x86/p0_emit.c — emit the x86-64 P0 payload with host/backend/x86/x86_enc.c.
 *
 * Writes a raw blob that prints a marker on COM1 and returns. The point of the P0 smoke is
 * that the bytes QEMU executes come from the ENCODER, not from the system assembler: a smoke
 * built entirely with x86_64-elf-gcc would prove only that the toolchain works.
 *
 * x86's console is PORT I/O, not a memory map -- the first non-RV console that is not a
 * MEM_UART (docs/MULTIARCH.md §6). So this is `out dx, al` on 0x3F8 rather than a store.
 *
 * The payload is a REAL LOOP over the string, not an unrolled sequence, so the P0 smoke
 * exercises host/backend/x86/x86_asm.c and host/backend/relax.c -- a forward Jcc and a
 * backward JMP -- and a relaxation bug fails on the board, not only in the oracle.
 *
 * It takes the string address in RDI, because the payload is a position-independent blob
 * linked in by .incbin and has no idea where anything is. Reaching its own data would need
 * a RIP-relative operand (mod=00, rm=101), which the encoder does not do yet. The boot
 * shim knows the address and passes it.
 *
 * Usage: p0_emit <out.bin> [marker]
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../host/backend/x86/x86_asm.h"

#define COM1 0x3F8

static uint8_t buf[8192];
static int n;
static X86Asm as;

static void ins(const char *mn, const X86Op *a, const X86Op *b)
{
  if (x86_asm_insn(&as, mn, a, b) < 0) { fprintf(stderr, "p0_emit: %s\n", as.err); exit(1); }
}

static void lbl(int id)
{
  if (x86_asm_label(&as, id) < 0) { fprintf(stderr, "p0_emit: %s\n", as.err); exit(1); }
}

static void br(const char *mn, int id)
{
  if (x86_asm_branch(&as, mn, id) < 0) { fprintf(stderr, "p0_emit: %s\n", as.err); exit(1); }
}

static X86Op reg(int cls, int num)
{
  X86Op o;
  memset(&o, 0, sizeof o);
  o.oc = X86O_REG; o.cls = (uint8_t)cls; o.reg = (int8_t)num; o.index = -1; o.scale = 1;
  return o;
}

static X86Op imm(long long v)
{
  X86Op o;
  memset(&o, 0, sizeof o);
  o.oc = X86O_IMM; o.reg = -1; o.index = -1; o.scale = 1; o.disp = v;
  return o;
}

int main(int argc, char **argv)
{
  const char *out = argc > 1 ? argv[1] : NULL;
  X86Op dx = reg(X86RC_R16, 2), al = reg(X86RC_R8, 0);
  X86Op rsi = reg(X86RC_R64, 6), rdi = reg(X86RC_R64, 7), none;
  X86Op mem;
  FILE *f;
  int mn_cnt, form_cnt, passes = 0;
  enum { L_TOP = 1, L_DONE = 2 };

  memset(&none, 0, sizeof none);
  none.oc = X86O_NONE; none.reg = -1; none.index = -1; none.scale = 1;
  if (!out) { fprintf(stderr, "usage: p0_emit <out.bin>\n"); return 2; }

  memset(&mem, 0, sizeof mem);
  mem.oc = X86O_MEM; mem.cls = 8; mem.reg = 6 /* rsi */; mem.index = -1; mem.scale = 1;

  /*   mov rsi, rdi
   * top:
   *   mov al, byte ptr [rsi]
   *   test al, al
   *   jz done
   *   mov dx, COM1
   *   out dx, al
   *   add rsi, 1
   *   jmp top
   * done:
   *   ret                                                                           */
  x86_asm_init(&as, 64);
  ins("MOV", &rsi, &rdi);
  lbl(L_TOP);
  ins("MOV", &al, &mem);
  ins("TEST", &al, &al);
  br("JZ", L_DONE);
  { X86Op port = imm(COM1); ins("MOV", &dx, &port); }
  ins("OUT", &dx, &al);
  { X86Op one = imm(1); ins("ADD", &rsi, &one); }
  br("JMP", L_TOP);
  lbl(L_DONE);
  ins("RET", &none, &none);

  n = x86_asm_finish(&as, buf, (int)sizeof buf, &passes);
  if (n < 0) { fprintf(stderr, "p0_emit: %s\n", as.err); return 1; }

  f = fopen(out, "wb");
  if (!f) { perror(out); return 1; }
  if (fwrite(buf, 1, (size_t)n, f) != (size_t)n) { perror("write"); return 1; }
  fclose(f);
  x86_table_counts(&mn_cnt, &form_cnt, NULL, NULL);
  fprintf(stderr, "p0_emit: %d bytes, %d relaxation pass(es), from a %d-mnemonic/%d-form "
          "generated table -> %s\n", n, passes, mn_cnt, form_cnt, out);
  return 0;
}
