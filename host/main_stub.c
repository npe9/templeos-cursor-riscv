#ifdef HOLYC_STANDALONE
#include "asm_text.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "holyc_compiler.h"
#include "backend/target_backend.h"   /* HolyTargetFind / HolyTargetNames */
#include "holyc_fmt.h"

static int fmt_file(const char *path, int inplace) {
  FILE *f;
  long sz;
  char *src, *out;
  long long n, cap;

  f = fopen(path, "rb");
  if (!f) {
    fprintf(stderr, "Cannot open %s\n", path);
    return 1;
  }
  if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return 1; }
  sz = ftell(f);
  if (sz < 0) { fclose(f); return 1; }
  if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return 1; }
  src = malloc((size_t)sz + 1);
  if (!src) { fclose(f); return 1; }
  if (fread(src, 1, (size_t)sz, f) != (size_t)sz) { free(src); fclose(f); return 1; }
  src[sz] = 0;
  fclose(f);

  cap = sz * 2 + 4096;
  out = malloc((size_t)cap);
  if (!out) { free(src); return 1; }
  n = HolyFmtSrc(src, out, cap);
  free(src);
  if (n < 0) {
    fprintf(stderr, "Fmt failed for %s (buffer)\n", path);
    free(out);
    return 1;
  }

  if (!inplace) {
    fwrite(out, 1, (size_t)n, stdout);
    free(out);
    return 0;
  }

  f = fopen(path, "wb");
  if (!f) {
    fprintf(stderr, "Cannot write %s\n", path);
    free(out);
    return 1;
  }
  fwrite(out, 1, (size_t)n, f);
  fclose(f);
  free(out);
  printf("Formatted %s (%lld bytes)\n", path, n);
  return 0;
}

static int asm_dump_file(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) {
    fprintf(stderr, "Cannot open %s\n", path);
    return 2;
  }
  if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return 2; }
  long sz = ftell(f);
  if (sz < 0) { fclose(f); return 2; }
  if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return 2; }
  char *src = malloc((size_t)sz + 1);
  if (!src) { fclose(f); return 2; }
  if (fread(src, 1, (size_t)sz, f) != (size_t)sz) { free(src); fclose(f); return 2; }
  src[sz] = '\0';
  fclose(f);

  Compiler *cc = CompileBuf(src, (size_t)sz, path, true);
  free(src);
  if (cc->error) {
    const char *file = cc->error_file ? cc->error_file : path;
    fprintf(stderr, "%s:%d:%d: error: %s\n", file, cc->error_line,
            cc->error_col > 0 ? cc->error_col : 1, cc->error);
    CompilerFree(cc);
    return 2;
  }

  I64 n = 0;
  for (CIntermediateCode *ic = cc->ic_head; ic; ic = ic->next) {
    if (ic->ic_code != IC_RAW_RV) continue;
    printf("%08x\n", (unsigned)(U32)ic->ic_data);
    n++;
  }
  CompilerFree(cc);
  if (n == 0) {
    fprintf(stderr, "asm-dump: no IC_RAW_RV words (asm skipped or empty)\n");
    return 1;
  }
  return 0;
}

static char *stem_map_path(const char *bin) {
  size_t n = strlen(bin);
  char *m = malloc(n + 5);
  if (!m) return NULL;
  memcpy(m, bin, n + 1);
  char *dot = strrchr(m, '.');
  if (dot && strchr(dot, '/') == NULL) strcpy(dot, ".map");
  else strcat(m, ".map");
  return m;
}

static void usage(const char *argv0) {
  fprintf(stderr,
          "Usage: %s <file.hc> [-o out.bin] [--target <isa>] [--deps out.d] [--map out.map]\n"
          "       %s --link -o out.bin [--base 0x80800000] a.bin b.bin...\n"
          "       %s --fmt [--stdout] <file.hc>...\n"
          "       %s --asm-dump <file.hc>\n"
          "       %s --encoder-catalog <isa>   (bytes vs GNU as; see check_encoder_catalog.sh)\n"
          "       %s --asm <isa>               (asm{} ISA text on stdin, one block per line)\n"
          "   --target selects the codegen ISA, rv64 by default (also via HOLYC_ARCH): %s\n"
          "   Not all are finished; an unfinished arm refuses each IC it cannot lower, by\n"
          "   name. HOLYC_IC_SURVEY=1 reports what a unit demands without emitting.\n",
          argv0, argv0, argv0, argv0, argv0, argv0, HolyTargetNames());
}

int main(int argc, char **argv) {
  if (argc >= 2 && strcmp(argv[1], "--fmt") == 0) {
    int inplace = 1;
    int i = 2;
    if (argc < 3) { usage(argv[0]); return 1; }
    if (strcmp(argv[2], "--stdout") == 0) { inplace = 0; i = 3; }
    if (i >= argc) { usage(argv[0]); return 1; }
    for (; i < argc; i++) {
      int rc = fmt_file(argv[i], inplace);
      if (rc) return rc;
    }
    return 0;
  }

  if (argc >= 2 && strcmp(argv[1], "--asm-dump") == 0) {
    if (argc < 3) { usage(argv[0]); return 1; }
    return asm_dump_file(argv[2]);
  }

  if (argc >= 2 && strcmp(argv[1], "--link") == 0)
    return HolyAOTLink(argc - 1, argv + 1);

  /* --encoder-catalog <isa>: print this arm's encoder rows as `<hex>\tGNU as source` for
   * tests/scripts/check_encoder_catalog.sh to assemble and diff. Dispatches through the target
   * table, so there is no name test here and no list to keep in step. */
  if (argc >= 3 && strcmp(argv[1], "--encoder-catalog") == 0) {
    const HolyTargetEntry *e = HolyTargetFind(argv[2]);
    if (!e) { fprintf(stderr, "holyc: unknown target '%s' (have: %s)\n", argv[2], HolyTargetNames()); return 1; }
    if (!e->be->emit_catalog) {
      fprintf(stderr, "holyc: --target %s has no encoder catalog (its lowering is not written "
                      "in this tree yet, or it emits through another arm's encoder)\n", argv[2]);
      return 1;
    }
    return e->be->emit_catalog();
  }

  /* --asm <isa>: assemble the target's own assembly text with the host's asm{} assembler
   * (host/asm_text.c, T2). Each stdin line is one block -- statements separated by `;`, labels
   * local to the line -- and prints `<hex>\t<line>` or `ERR <why>\t<line>`. Exit 1 if any line
   * was refused. tests/scripts/check_isa_tables.py feeds it every row of tests/isa/<isa>.tsv. */
  if (argc >= 3 && strcmp(argv[1], "--asm") == 0) {
    const HolyTargetEntry *e = HolyTargetFind(argv[2]);
    if (!e) { fprintf(stderr, "holyc: unknown target '%s' (have: %s)\n", argv[2], HolyTargetNames()); return 1; }
    char line[1024];
    int bad = 0;
    while (fgets(line, sizeof line, stdin)) {
      size_t L = strlen(line);
      while (L && (line[L - 1] == '\n' || line[L - 1] == '\r')) line[--L] = 0;
      if (!L) continue;
      U8 *code = NULL; I64 n = 0; char err[320];
      if (AsmTextBlock(e->be, line, 1, &code, &n, err, sizeof err)) { printf("ERR %s\t%s\n", err, line); bad = 1; continue; }
      for (I64 i = 0; i < n; i++) printf("%02x", code[i]);
      printf("\t%s\n", line);
      free(code);
    }
    return bad;
  }

  const char *input = NULL;
  const char *output = "a.bin";
  const char *deps = NULL;
  const char *map_arg = NULL;
  const char *target_arg = NULL;
  int quiet = 0;
  int map_owned = 0;

  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-o") && i + 1 < argc) {
      output = argv[++i];
      quiet = 1;
    } else if (!strcmp(argv[i], "--deps") && i + 1 < argc) {
      deps = argv[++i];
    } else if (!strcmp(argv[i], "--target") && i + 1 < argc) {
      target_arg = argv[++i];
    } else if (!strcmp(argv[i], "--map") && i + 1 < argc) {
      map_arg = argv[++i];
    } else if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help")) {
      usage(argv[0]);
      return 0;
    } else if (argv[i][0] == '-') {
      fprintf(stderr, "Unknown option: %s\n", argv[i]);
      usage(argv[0]);
      return 1;
    } else if (!input) {
      input = argv[i];
    } else {
      /* Legacy: holyc-riscv in.hc out.bin */
      output = argv[i];
      quiet = 1;
    }
  }

  if (!input) { usage(argv[0]); return 1; }

  /* Codegen target: --target arg > HOLYC_ARCH env > rv64 default. The accepted names come
   * from holyc_targets[] (host/compiler.c), which is also what CompilerNewBuf maps to a
   * descriptor AND a backend -- so a name accepted here cannot fall through to rv64 by
   * accident, and a new arm is one row in that table rather than an edit here.
   *
   * Not every accepted name is a finished backend. rv32 emits the P0 subset; arm64 and arm32
   * are registered skeletons that refuse every IC by name. That is deliberate: a refusal
   * states what is missing, where a target silently rejected at the command line states only
   * that someone has not got round to it. */
  {
    const char *t = target_arg ? target_arg : getenv("HOLYC_ARCH");
    if (t && !HolyTargetFind(t)) {
      fprintf(stderr, "holyc-riscv: unknown --target '%s' (supported: %s)\n", t,
              HolyTargetNames());
      return 1;
    }
    if (target_arg) setenv("HOLYC_ARCH", target_arg, 1); /* so CompilerNewBuf agrees */
  }

  char *map_path = NULL;
  if (map_arg) {
    map_path = (char *)map_arg;
  } else {
    map_path = stem_map_path(output);
    map_owned = 1;
  }

  FILE *f = fopen(input, "rb");
  if (!f) {
    fprintf(stderr, "Cannot open %s\n", input);
    if (map_owned) free(map_path);
    return 1;
  }

  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  fseek(f, 0, SEEK_SET);
  char *src = malloc((size_t)sz + 1);
  if (!src) { fclose(f); if (map_owned) free(map_path); return 1; }
  if (sz > 0 && fread(src, 1, (size_t)sz, f) != (size_t)sz) {
    free(src); fclose(f); if (map_owned) free(map_path); return 1;
  }
  src[sz] = '\0';
  fclose(f);

  if (!quiet) {
    printf("═══════════════════════════════════════════════════════════\n");
    printf("HolyC to RISC-V Compiler (AOT/JIT)\n");
    printf("═══════════════════════════════════════════════════════════\n\n");
    printf("Compiling %s...\n", input);
  }

  Compiler *cc = CompileBuf(src, (size_t)sz, input, true);
  free(src);

  // Parsing is done, so a kernel header may have replaced the bootstrap CTask with the real
  // one. If it no longer fits __task's reservation, say so HERE rather than letting every
  // Fs->member past the reserve corrupt the next global at run time.
  if (!AotCheckTaskBlockReserve(cc)) {
    CompilerFree(cc);
    if (map_owned) free(map_path);
    return 1;
  }
  if (cc->error) {
    const char *file = cc->error_file ? cc->error_file : input;
    fprintf(stderr, "%s:%d:%d: error: %s\n", file, cc->error_line,
            cc->error_col > 0 ? cc->error_col : 1, cc->error);
    if (cc->error_count > 1 || getenv("HOLYC_ALL_ERRORS")) {
      I64 n = cc->error_count < 256 ? cc->error_count : 256;
      for (I64 ei = 0; ei < n; ei++)
        fprintf(stderr, "%s:%lld:%lld: error: %s\n",
                cc->errors[ei].file ? cc->errors[ei].file : input,
                (long long)cc->errors[ei].line,
                (long long)(cc->errors[ei].col > 0 ? cc->errors[ei].col : 1),
                cc->errors[ei].msg);
      if (cc->error_count > 256)
        fprintf(stderr, "  ... %lld more\n", (long long)(cc->error_count - 256));
    }
    fprintf(stderr, "(%lld error(s))\n", (long long)cc->error_count);
    CompilerFree(cc);
    if (map_owned) free(map_path);
    return 1;
  }

  if (!cc->code_buffer) {
    fprintf(stderr, "AOT emit failed\n");
    CompilerFree(cc);
    if (map_owned) free(map_path);
    return 1;
  }

  f = fopen(output, "wb");
  if (!f) {
    fprintf(stderr, "Cannot write %s\n", output);
    CompilerFree(cc);
    if (map_owned) free(map_path);
    return 1;
  }
  fwrite(cc->code_buffer, 1, (size_t)cc->code_size, f);
  fclose(f);

  if (map_path) AOTWriteMap(cc, map_path);
  if (deps) AOTWriteDeps(cc, deps, output);

  // `-o` implies quiet (above), which silences the "Code size:" line that
  // tests/scripts/run_holyc_compliance.sh parses to check a construct actually
  // emitted code. Opt-in so no existing script's captured stdout changes shape.
  if (quiet && getenv("HOLYC_PRINT_SIZE"))
    printf("Code size: %lld bytes\n", cc->code_size);

  // A skipped asm{} block means code that is NOT in the image, and a compile that reports nothing
  // cannot be told apart from a working port. Adam/Gr/GrAsm.HC is 410 lines and 121 x86 mnemonics:
  // including it "compiles clean", adds 40 bytes, and defines no symbols — _GR_UPDATE_LINE64 is
  // absent from HOLYC_MAP. The count already existed here but only in !quiet, and every script runs
  // quiet, so it was never seen. On stderr because the comment above wants captured STDOUT shapes
  // left alone. Silence about dropped code is the port's central risk: compiling is not working.
  // Opt-in, like HOLYC_PRINT_SIZE above, because the baseline is NOT zero: a plain
  // Kernel_RV.PRJ build already drops 17 (CallExtStr, PCIBIOS and friends), so an
  // unconditional line would appear in every one of the ~100 smokes and become wallpaper.
  if (cc->asm_blocks_skipped && getenv("HOLYC_ASM_SKIPS")) {
    // A worklist, not a number: each line is one operation that needs expressing portably or
    // behind a holyc_target op hook. See docs/ASM_PORTABILITY.md.
    fprintf(stderr, "note: %lld x86 construct(s) dropped — that code is NOT in the image\n",
            (long long)cc->asm_blocks_skipped);
    for (HolyAsmSkip *s = cc->asm_skips; s; s = s->next)
      fprintf(stderr, "  %s:%lld: %s%s%s\n", s->file ? s->file : "?", (long long)s->line,
              s->what ? s->what : "?", s->label ? " " : "", s->label ? s->label : "");
    // S0.0: which CALLABLE names those drops left to the loader. `_extern L Name(...)` whose L is
    // a label of a dropped block, and Name never got a body of its own. One line each, so a gate
    // can ratchet the set: a new name here is an asm routine the image silently does not contain.
    for (HolyLinkBind *b = cc->link_binds; b; b = b->next) {
      if (!b->is_data) {
        CHashEntry *e = HashFind(b->name, cc->hash_table, HTT_FUN);
        CHashFun *fn = (e && (e->type & HTT_FUN)) ? (CHashFun *)e : NULL;
        if (!fn || fn->entry_label_defined || !fn->import_var) continue;   // a body arrived later
      }
      for (HolyAsmSkip *s = cc->asm_skips; s; s = s->next) {
        if (!s->labels) continue;
        const char *p = s->labels; size_t ll = strlen(b->link); bool hit = false;
        while (*p) {
          const char *q = strchr(p, ' '); size_t n = q ? (size_t)(q - p) : strlen(p);
          if (n == ll && !strncmp(p, b->link, n)) { hit = true; break; }
          if (!q) break;
          p = q + 1;
        }
        if (hit) {
          fprintf(stderr, "  %s: %s -> %s (%s:%lld)\n",
                  b->is_data ? "dropped-label data alias" : "dropped-label import", b->name,
                  b->link, s->file ? s->file : "?", (long long)s->line);
          break;
        }
      }
    }
  }

  if (!quiet) {
    printf("✓ Compiled successfully (AOT mode)\n");
    if (cc->asm_blocks_skipped)
      printf("  (%lld x86 asm block(s) skipped)\n", (long long)cc->asm_blocks_skipped);
    printf("Code size: %lld bytes\n", cc->code_size);
    printf("✓ Wrote %s\n", output);
    if (map_path) printf("✓ Wrote %s\n", map_path);
  }

  CompilerFree(cc);
  if (map_owned) free(map_path);
  return 0;
}
#endif
