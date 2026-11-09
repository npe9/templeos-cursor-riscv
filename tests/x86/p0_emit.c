/* tests/x86/p0_emit.c — emit the x86-64 P0 payload with host/backend/x86/x86_enc.c.
 *
 * Writes a raw blob that prints a marker on COM1 and returns. The point of the P0 smoke is
 * that the bytes QEMU executes come from the ENCODER, not from the system assembler: a smoke
 * built entirely with x86_64-elf-gcc would prove only that the toolchain works.
 *
 * x86's console is PORT I/O, not a memory map -- the first non-RV console that is not a
 * MEM_UART (docs/MULTIARCH.md §6). So this is `out dx, al` on 0x3F8 rather than a store.
 *
 * Deliberately straight-line: the payload uses no relative branch, because REL8/16/32 need
 * the M3 relaxation work and have no oracle coverage yet. The caller's halt loop is in
 * tests/x86/harness/boot_x86_64.S, which the system assembler builds.
 *
 * Usage: p0_emit <out.bin> [marker]
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../host/backend/x86/x86_enc.h"

#define COM1 0x3F8

static uint8_t buf[8192];
static int n;

static void emit(const char *mn, const X86Op *a, const X86Op *b)
{
  char err[160];
  int k = x86_encode(buf + n, mn, a, b, 64, err, sizeof err);
  if (k < 0) {
    fprintf(stderr, "p0_emit: %s: %s\n", mn, err);
    exit(1);
  }
  n += k;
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
  const char *msg = argc > 2 ? argv[2] : "HOLYC-X86-64-P0-OK";
  X86Op dx = reg(X86RC_R16, 2), al = reg(X86RC_R8, 0), none;
  const char *p;
  FILE *f;
  int mn_cnt, form_cnt;

  memset(&none, 0, sizeof none);
  none.oc = X86O_NONE; none.reg = -1; none.index = -1; none.scale = 1;
  if (!out) { fprintf(stderr, "usage: p0_emit <out.bin> [marker]\n"); return 2; }

  /* dx = COM1, then one `mov al, c` / `out dx, al` pair per character. */
  { X86Op port = imm(COM1); emit("MOV", &dx, &port); }
  for (p = msg; *p; p++) {
    X86Op c = imm((unsigned char)*p);
    emit("MOV", &al, &c);
    emit("OUT", &dx, &al);
  }
  { X86Op c = imm('\n'); emit("MOV", &al, &c); emit("OUT", &dx, &al); }
  { X86Op c = imm('\r'); emit("MOV", &al, &c); emit("OUT", &dx, &al); }
  emit("RET", &none, &none);

  f = fopen(out, "wb");
  if (!f) { perror(out); return 1; }
  if (fwrite(buf, 1, (size_t)n, f) != (size_t)n) { perror("write"); return 1; }
  fclose(f);
  x86_table_counts(&mn_cnt, &form_cnt, NULL, NULL);
  fprintf(stderr, "p0_emit: %d bytes for %zu chars, from a %d-form generated table -> %s\n",
          n, strlen(msg), form_cnt, out);
  return 0;
}
