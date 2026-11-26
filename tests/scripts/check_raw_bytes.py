#!/usr/bin/env python3
"""raw-bytes-check: every per-ISA body under Kernel/Arch/<isa>/ is what that ISA's own GNU
assembler emits.

TWO SPELLINGS, both checked:

  `ISA <target>;` blocks (T2, docs/SELF_HOST_PER_ISA.md section 9) -- the ISA's assembly TEXT,
  assembled by the host compiler (host/asm_text.c). The whole block is assembled twice, by
  `holyc-riscv --asm <target>` and by GNU as (labels and all), and the bytes must be equal. This
  is what every Kernel/Arch body uses since T2.

  `BYTES;` blocks -- machine code typed as DU8 lines, each with its instruction as a comment,
  which GNU as must assemble to the line's bytes. Kept for a form no host encoder has yet.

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
--self-test flips one byte of one line in memory and must see the run go red, and swaps a
refusal row for text that assembles and must see that go red too.

REFUSALS. An ISA block the host cannot assemble must FAIL THE COMPILE (asm-block-silent-drop:
a dropped block once left a function body empty at rc 0). Each REFUSE row below is compiled on
its own and must exit non-zero with its reason in the message; one ACCEPT row must compile, so
a compiler that refuses everything does not pass.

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


TARGET = {'x86_64': 'x86-64', 'arm64': 'arm64', 'arm32': 'arm32', 'm68k': 'm68k'}
HOLYC = os.path.join(ROOT, 'holyc-riscv')


def isa_blocks(text):
    """(line number, target, [body lines without comments]) for every `ISA <target>;` block."""
    out, lines = [], text.split('\n')
    i = 0
    while i < len(lines):
        m = re.match(r'\s*ISA\s+(\S+)\s*;', lines[i].split('//', 1)[0])
        if not m:
            i += 1
            continue
        start, body = i + 1, []
        i += 1
        while i < len(lines) and not lines[i].lstrip().startswith('}'):
            code = lines[i].split('//', 1)[0].rstrip()
            if code.strip():
                body.append(code)
            i += 1
        out.append((start, m.group(1), body))
    return out


def host_asm(target, body):
    stmts = '; '.join(l.strip() for l in body)
    r = subprocess.run([HOLYC, '--asm', target], input=stmts + '\n', capture_output=True, text=True)
    first = r.stdout.split('\t', 1)[0]
    if r.returncode or first.startswith('ERR'):
        return None, 'the host assembler refused it: ' + r.stdout.strip()[:200]
    return list(bytes.fromhex(first)), None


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
    nblocks = 0
    if subprocess.run(['make', '-C', ROOT, '-s', 'holyc-riscv'], capture_output=True).returncode:
        return ['the compiler build FAILED'], 0
    arch = os.path.join(ROOT, 'Kernel', 'Arch')
    for d in sorted(os.listdir(arch)):
        p = os.path.join(arch, d)
        if not os.path.isdir(p):
            continue
        for f in sorted(os.listdir(p)):
            if not f.upper().endswith(('.HC', '.HH')):
                continue
            rel = 'Kernel/Arch/%s/%s' % (d, f)
            src = open(os.path.join(p, f), encoding='latin-1').read()
            for n, target, body in isa_blocks(src):
                if d not in ASM:
                    bad.append('%s:%d: an ISA block, and no assembler is known for Kernel/Arch/%s' % (rel, n, d))
                    continue
                if target != TARGET[d]:
                    bad.append('%s:%d: `ISA %s;` under Kernel/Arch/%s (that directory is %s)' % (rel, n, target, d, TARGET[d]))
                    continue
                got, err = host_asm(target, body)
                want, err2 = assemble(d, '\n'.join(body))
                nblocks += 1
                if got is not None and flip and not flipped:
                    got = [got[0] ^ 0x01] + got[1:]
                    flipped = True
                if err or err2:
                    bad.append('%s:%d: %s' % (rel, n, err or ('GNU as: ' + err2)))
                elif got != want:
                    bad.append('%s:%d: the host assembles %s, GNU as %s' % (
                        rel, n, ' '.join('%02X' % v for v in got), ' '.join('%02X' % v for v in want)))
            rows = blocks(src)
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
    # Board files (Kernel/Drv/ and the rest of Kernel/ outside Kernel/Arch/) may hold ISA blocks too:
    # a board timer reads an ISA counter (Drv/Arm64GenTimer.HC, Drv/X86Tsc.HC). They name their ISA
    # in the block, so the assembler comes from that, not from the directory.
    by_target = {v: k for k, v in TARGET.items()}
    kern = os.path.join(ROOT, 'Kernel')
    for dp, dns, fns in os.walk(kern):
        if os.path.relpath(dp, kern).split(os.sep)[0] == 'Arch':
            dns[:] = []
            continue
        for f in sorted(fns):
            if not f.upper().endswith(('.HC', '.HH')):
                continue
            rel = os.path.relpath(os.path.join(dp, f), ROOT)
            src = open(os.path.join(dp, f), encoding='latin-1').read()
            for n, target, body in isa_blocks(src):
                d = by_target.get(target)
                if d is None:
                    bad.append('%s:%d: `ISA %s;`, and no assembler is known for it' % (rel, n, target))
                    continue
                got, err = host_asm(target, body)
                want, err2 = assemble(d, '\n'.join(body))
                nblocks += 1
                if err or err2:
                    bad.append('%s:%d: %s' % (rel, n, err or ('GNU as: ' + err2)))
                elif got != want:
                    bad.append('%s:%d: the host assembles %s, GNU as %s' % (
                        rel, n, ' '.join('%02X' % v for v in got), ' '.join('%02X' % v for v in want)))
    stray = subprocess.run(['git', '-C', ROOT, 'grep', '-lE', r'^\s*BYTES\s*;', '--', '*.HC', '*.hc', '*.HH'],
                           capture_output=True, text=True).stdout.split()
    for s in stray:
        if not re.match(r'Kernel/Arch/[^/]+/', s):
            bad.append('%s: a BYTES block outside Kernel/Arch/<isa>/' % s)
    if checked + nblocks == 0:
        bad.append('zero blocks and zero DU8 lines checked -- the scan is broken')
    return bad, (checked, nblocks)


REFUSE = [  # (marker, body, --target, a phrase the error must hold)
    ('arm64', 'frobnicate x0, x1', 'arm64', 'no arm64 encoder'),
    ('arm64', 'b nowhere', 'arm64', 'not a label in this block'),
    ('arm32', 'mov r0, r1', 'arm64', 'is arm32 code'),
    ('m68k', 'bra nowhere', 'm68k', 'must name its size'),
    ('x86-64', 'mov rax, [rbp-8', 'x86-64', 'bad operand'),
    ('rv64', 'addi a0, a0, 1', 'rv64', 'no text assembler'),
]
ACCEPT = ('arm64', 'mov x0, sp', 'arm64')


def refusals():
    bad = []
    with tempfile.TemporaryDirectory() as tmp:
        src, out = os.path.join(tmp, 'neg.hc'), os.path.join(tmp, 'neg.bin')
        for isa, body, tgt, why in REFUSE + [ACCEPT + (None,)]:
            with open(src, 'w') as f:
                f.write('asm {\nFoo::\n    ISA %s;\n    %s\n}\n' % (isa, body))
            r = subprocess.run([HOLYC, '--target', tgt, src, '-o', out], capture_output=True, text=True)
            if why is None:
                if r.returncode:
                    bad.append('refusals: the ACCEPT row %r (ISA %s) failed to compile: %s'
                               % (body, isa, r.stderr.strip()[:160]))
            elif not r.returncode:
                bad.append('refusals: %r (ISA %s, --target %s) compiled rc=0 -- it must be an error'
                           % (body, isa, tgt))
            elif why not in r.stderr:
                bad.append('refusals: %r failed, but without %r: %s' % (body, why, r.stderr.strip()[:160]))
    return bad


def main():
    if '--self-test' in sys.argv:
        bad, _ = run(flip=True)
        if not any('the line has' in b or 'GNU as ' in b for b in bad):
            print('raw-bytes: SELF-TEST FAILED -- a flipped byte was not caught', file=sys.stderr)
            return 1
        # A refusal row swapped for text that assembles must go red, or the leg passes on anything.
        saved = REFUSE[0]
        REFUSE[0] = (ACCEPT[0], ACCEPT[1], ACCEPT[2], saved[3])
        caught = any('must be an error' in b for b in refusals())
        REFUSE[0] = saved
        if not caught:
            print('raw-bytes: SELF-TEST FAILED -- a refusal row that compiles was not caught', file=sys.stderr)
            return 1
        print('raw-bytes: self-test OK (a flipped byte goes red; a refusal row that compiles goes red)')
        return 0
    bad, checked = run()
    bad += refusals()
    for b in bad:
        print('raw-bytes: ' + b, file=sys.stderr)
    if bad:
        print('raw-bytes: FAIL (%d problem(s), %s checked)' % (len(bad), checked), file=sys.stderr)
        return 1
    print('raw-bytes: OK -- %d ISA block(s) assemble on the host to GNU as\'s bytes, %d DU8 line(s) '
          'equal theirs; %d refusal(s) are errors' % (checked[1], checked[0], len(REFUSE)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
