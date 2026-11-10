#!/usr/bin/env bash
# check_arch_neutral.sh — neutral code must not branch on WHICH ISA it is compiling for.
#
# WHAT THIS GATES. The multi-arch seam is a descriptor (host/backend/target.h) plus a vtable
# (host/backend/target_backend.h). Both are designed so that per-target behaviour is a FIELD
# or a HOOK, never a test of the target's identity. One such test had already grown: the O1
# register-promotion pass carried `if (cc->tgt->arch == HOLYC_ARCH_X86_64) return;` beside a
# separate `xlen == 32` line, two tests for one question. With a third arm that becomes an
# `||` chain, and with a fourth it becomes a list someone forgets to extend -- so the two
# skeleton arms would have been promoted for by default, each handed an IC it must refuse.
#
# It is now `if (!cc->tgt->lowers_reg_local) return;`, which a new arm answers 0 by omission.
# This script exists so the next one cannot come back quietly, and it also rejects the same
# hack spelled as a STRING comparison against the target's name, which no reader would call
# an arch test but which behaves identically.
#
# WHERE THE TEST IS LEGITIMATE. Inside host/backend/<isa>/ a file already knows its ISA, and
# the enum's own definition and the descriptor table in host/compiler.c have to name every
# arch -- those are the declarations, not branches on them.
#
# NEGATIVE CONTROLS, AND THEY EARNED THEIR KEEP. Three, all run, all firing:
#
#   A  plant `if (cc->tgt->arch == HOLYC_ARCH_ARM64) return;` in the promotion pass
#      -> names the file and line
#   B  plant the same hack as `if (!strcmp(cc->tgt->name, "arm64")) return;`
#      -> names the file and line (this is the form a reader would not call an arch test)
#   C  break the single lookup: `if (e->tgt->name == name)` instead of strcmp
#      -> "no longer resolves targets through holyc_targets[]"
#   D  plant `if (cc->be == &x86_64_backend) return;` -- the third spelling, and the one that
#      reads most like ordinary code -> names the file and line
#
# THE FIRST VERSION OF THIS SCRIPT PASSED CONTROL A. Its comment filter was
# `case "$text" in [ \t]*\* *) continue ;; esac`, which matches any line CONTAINING "* " --
# so the planted line's own trailing `/* PLANTED CONTROL */` made the whole line look like a
# comment, and the gate reported OK while looking at nothing. See is_comment below. A gate
# nobody has seen fail is a gate nobody has tested.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
TMP="$(mktemp -t archneutral)" || exit 1
trap 'rm -f "$TMP"' EXIT

bad=0
report() { echo "arch-neutral-check: $1" >&2; bad=1; }

# Every host C/H file except the per-ISA backend directories.
files=$(find host -name '*.c' -o -name '*.h' | grep -v '^host/backend/[a-z0-9]*/' | sort)

# is_comment <line text>: true when the line's FIRST non-blank characters start a comment.
#
# THE FIRST VERSION OF THIS TEST WAS `case "$text" in [ \t]*\* *) continue ;; esac`, which
# matches any line CONTAINING "* " -- so a planted `if (cc->tgt->arch == HOLYC_ARCH_ARM64)
# return;   /* PLANTED CONTROL */` was skipped as a comment and the gate reported OK. The
# negative control is what found that: a gate nobody has seen fail is a gate nobody has
# tested, and this one was green because it was looking at nothing.
is_comment() {
  t="${1#"${1%%[![:space:]]*}"}"      # strip leading blanks
  case "$t" in '*'*|'//'*|'/*'*) return 0 ;; esac
  return 1
}

for f in $files; do
  # 1. Branching on the arch enum. The enum DECLARATION (`HOLYC_ARCH_X = 3,`) and the
  #    descriptor table rows (`HOLYC_ARCH_X, "name",`) are the two legitimate forms, and a
  #    comment that merely mentions an arch is prose, not a branch.
  grep -n 'HOLYC_ARCH_[A-Z0-9_]*' "$f" | while IFS= read -r line; do
    n=${line%%:*}; text=${line#*:}
    is_comment "$text" && continue
    case "$text" in
      *HOLYC_ARCH_*=\ [0-9]*)  continue ;;   # enum declaration
      *HOLYC_ARCH_*,\ \"*)     continue ;;   # descriptor table row
    esac
    echo "VIOLATION	$f:$n	$text"
  done
  # 2a. The same hack spelled as a comparison against a BACKEND POINTER: `cc->be ==
  #     &x86_64_backend` tests the target's identity exactly as surely as the enum does, and
  #     it is the spelling that reads most like ordinary code. Assigning a backend (the table)
  #     and NULL-checking one (`if (!cc->be)`) are not comparisons against a particular arm.
  grep -nE '(->be|\bbe)[[:space:]]*(==|!=)|(==|!=)[[:space:]]*&[A-Za-z0-9_]*backend' "$f" | while IFS= read -r line; do
    n=${line%%:*}; text=${line#*:}
    is_comment "$text" && continue
    echo "VIOLATION	$f:$n	$text"
  done
  # 2b. The same hack spelled as a string comparison against the target or backend name.
  grep -nE '(strcmp|strncmp|strstr|strcasecmp)[^;]*(tgt|be)->name[^;]*"' "$f" | while IFS= read -r line; do
    n=${line%%:*}; text=${line#*:}
    is_comment "$text" && continue
    case "$text" in
      *'strcmp(e->tgt->name, name)'*) continue ;;   # HolyTargetFind: the ONE legitimate lookup
    esac
    echo "VIOLATION	$f:$n	$text"
  done
done > "$TMP"

# The `while` loops above run in subshells (a pipe), so `bad` set inside them would be lost --
# a shape that would make this gate pass no matter what it found. Violations go to a file and
# are counted HERE, in the parent shell.
if [ -s "$TMP" ]; then
  while IFS="	" read -r _tag where text; do
    report "$where branches on the target identity -- add a holyc_target field or a TargetBackend hook instead"
    echo "    $text" >&2
  done < "$TMP"
fi

# The ONE place a name may be compared to a literal is the table lookup itself.
if ! grep -q 'strcmp(e->tgt->name, name)' host/compiler.c; then
  report "host/compiler.c no longer resolves targets through holyc_targets[] -- HolyTargetFind is the single lookup"
fi

if [ "$bad" -ne 0 ]; then
  echo "arch-neutral-check: FAIL" >&2
  exit 1
fi
echo "arch-neutral-check: OK ($(echo "$files" | wc -l | tr -d ' ') neutral files scanned, no target branches)"
