#!/usr/bin/env python3
"""raw-bytes-check: every byte of a `BYTES;` asm{} block must be what that ISA's own GNU assembler
emits for the instruction written in the line's comment.

A `BYTES;` block (host/parser.c, TryRawBytesBlock) is an ISA's machine code typed as DU8 lines;
the compiler copies it unread. Nothing else can catch a wrong byte there: the exec oracle runs
the bodies, but only through the relations its rows assert. So each DU8 line carries its
instruction as a comment,

    DU8  0x48, 0x89, 0xE8;   // mov rax,rbp

and this assembles that instruction with the arm's `as`, and the bytes must be equal.

RED, never vacuous, when:
  * a DU8 line in a BYTES block has no instruction comment;
  * a directory under Kernel/Arch/ has BYTES blocks and no assembler is known for it;
  * the instruction does not assemble, or assembles with a RELOCATION (its bytes are not final);
  * the bytes differ;
  * zero lines were checked, or a `BYTES;` block exists outside Kernel/Arch/<isa>/.
--self-test flips one byte of one line in memory and must see the run go red.

Text after ` -- ` in the comment is commentary, not part of the instruction (not a `(`, which
m68k addressing modes use: `move.l 8(sp),d1`).
"""
import os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ASM = {   # Kernel/Arch/<dir> -> (as argv, objcopy, prelude)
    'x86_64': (['x86_64-elf-as'], 'x86_64-elf-objcopy', '.intel_syntax noprefix\n'),
    'arm64':  (['aarch64-elf-as'], 'aarch64-elf-objcopy', ''),
    'arm32':  (['arm-none-eabi-as', '-march=armv7-a', '-mfpu=vfpv3-d16'], 'arm-none-eabi-objcopy', ''),
    'm68k':   (['m68k-elf-as', '-m68040', '--register-prefix-optional'], 'm68k-elf-objcopy', ''),
}


def blocks(text):
    """(line number, DU8 bytes, comment or None) for every DU8 line inside a BYTES block."""
    out = []
    lines = text.split('\n')
    in_raw = False
    for n, ln in enumerate(lines, 1):
        code = ln.split('//', 1)[0]
        if re.match(r'\s*asm\s*\{', code):
            in_raw = False
        if re.match(r'\s*BYTES\s*;', code):
            in_raw = True
            continue
        if in_raw and '}' in code:
            in_raw = False
        if in_raw and re.match(r'\s*DU8\b', code):
            vals = [int(v, 0) for v in re.findall(r'0[xX][0-9A-Fa-f]+|\d+', code[code.index('DU8') + 3:])]
            cm = ln.split('//', 1)[1] if '//' in ln else None
            if cm is not None:
                cm = cm.split(' -- ')[0].strip() or None
            out.append((n, vals, cm))
    return out


def assemble(d, insn):
    argv, objcopy, prelude = ASM[d]
    with tempfile.TemporaryDirectory() as t:
        s, o, b = os.path.join(t, 'a.s'), os.path.join(t, 'a.o'), os.path.join(t, 'a.bin')
        open(s, 'w').write(prelude + insn + '\n')
        r = subprocess.run(argv + [s, '-o', o], capture_output=True, text=True)
        if r.returncode:
            return None, 'does not assemble: ' + r.stderr.strip().split('\n')[-1]
        rel = subprocess.run([objcopy.replace('objcopy', 'objdump'), '-r', o], capture_output=True, text=True).stdout
        if re.search(r'^[0-9a-f]+ ', rel, re.M):
            return None, 'assembles with a relocation'
        subprocess.run([objcopy, '-O', 'binary', '-j', '.text', o, b], check=True)
        return list(open(b, 'rb').read()), None


def run(flip=False):
    bad, checked, flipped = [], 0, False
    arch = os.path.join(ROOT, 'Kernel', 'Arch')
    for d in sorted(os.listdir(arch)):
        p = os.path.join(arch, d)
        if not os.path.isdir(p):
            continue
        for f in sorted(os.listdir(p)):
            if not f.upper().endswith(('.HC', '.HH')):
                continue
            rel = 'Kernel/Arch/%s/%s' % (d, f)
            rows = blocks(open(os.path.join(p, f), encoding='latin-1').read())
            if rows and d not in ASM:
                bad.append('%s: BYTES blocks, and no assembler is known for Kernel/Arch/%s' % (rel, d))
                continue
            for n, vals, cm in rows:
                if flip and not flipped:
                    vals = [vals[0] ^ 0x01] + vals[1:]
                    flipped = True
                if not cm:
                    bad.append('%s:%d: DU8 line with no instruction comment' % (rel, n))
                    continue
                want, err = assemble(d, cm)
                checked += 1
                if err:
                    bad.append('%s:%d: `%s` %s' % (rel, n, cm, err))
                elif want != vals:
                    bad.append('%s:%d: `%s` is %s, the line has %s' % (
                        rel, n, cm, ' '.join('%02X' % v for v in want), ' '.join('%02X' % v for v in vals)))
    stray = subprocess.run(['git', '-C', ROOT, 'grep', '-lE', r'^\s*BYTES\s*;', '--', '*.HC', '*.hc', '*.HH'],
                           capture_output=True, text=True).stdout.split()
    for s in stray:
        if not re.match(r'Kernel/Arch/[^/]+/', s):
            bad.append('%s: a BYTES block outside Kernel/Arch/<isa>/' % s)
    if checked == 0:
        bad.append('zero DU8 lines checked -- the scan is broken')
    return bad, checked


def main():
    if '--self-test' in sys.argv:
        bad, _ = run(flip=True)
        if not any('the line has' in b for b in bad):
            print('raw-bytes: SELF-TEST FAILED -- a flipped byte was not caught', file=sys.stderr)
            return 1
        print('raw-bytes: self-test OK (a flipped byte goes red)')
        return 0
    bad, checked = run()
    for b in bad:
        print('raw-bytes: ' + b, file=sys.stderr)
    if bad:
        print('raw-bytes: FAIL (%d problem(s), %d line(s) checked)' % (len(bad), checked), file=sys.stderr)
        return 1
    print('raw-bytes: OK -- %d DU8 line(s) equal their assembler\'s bytes' % checked)
    return 0


if __name__ == '__main__':
    sys.exit(main())
