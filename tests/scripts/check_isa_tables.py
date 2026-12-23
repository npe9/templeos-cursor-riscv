#!/usr/bin/env python3
"""isa-table-check: tests/isa/<isa>.tsv is true, complete, and rendered.

docs/SELF_HOST_PER_ISA.md section 9, T1. One instruction table per ISA, checked by GNU `as`.
For each of arm64, arm32, m68k and x86-64:

  1. PARSE. Field counts, row kinds, and no | ; $ " or backslash in a doc field
     (tools/isa_render.py refuses them: they split a record or escape a HolyC string).
  2. TRUE. Every enc row, assembled by that ISA's GNU `as` with the same directives as
     check_encoder_catalog.sh, gives exactly the row's bytes.
  3. COMPLETE AGAINST THE ENCODER. Every row `holyc-riscv --encoder-catalog <isa>` prints is an
     enc row here, verbatim, and every catalog-sourced enc row is still in the catalog. So the
     table and the backend cannot drift apart silently: the table may hold MORE forms (the REPL
     needs some the backend never emits), never fewer.
  4. DOCUMENTED BOTH WAYS. Every mnemonic an enc row uses has a doc spelling (mnemonic or
     `also`), and every doc spelling is used by some enc row: no instruction goes undocumented,
     and no doc describes an instruction no tool has assembled.
  5. HOST ASSEMBLER AGREES. Every enc row, fed to `holyc-riscv --asm <isa>` (the asm{} `ISA`
     block assembler, section 9 T2), gives the same bytes GNU `as` gave: a row the host refuses
     or encodes differently is a failure, so the assembler covers the whole table.
  6. LINES TO TYPE. Every try row (what `p` and AsmDoc show a learner) gives the same bytes from
     GNU `as` and from holyc-riscv --asm. That a spelling HAS a safe line, or a reason for having
     none, is isa_render.py's (unsafe(), examples()): the render fails without one. What a line does
     when typed is tests/scripts/check_stk_asm_examples.py's, on the arm.
  7. RENDERED. Kernel/Arch/<isa>/ArchAsmDoc.HC equals a fresh render (it is generated AND
     tracked, so a hand edit or a forgotten re-render is a failure), it compiles for its own
     target, and check_asm_catalog.py passes on it.

A missing toolchain or an empty table FAILS: an arm nobody checks must not read as green.

    python3 tests/scripts/check_isa_tables.py [ISA...]
    python3 tests/scripts/check_isa_tables.py --self-test    the controls below must each go red

Controls (--self-test, on in-memory copies; nothing on disk changes): one flipped bit in an
enc row's bytes; a deleted doc row; a deleted enc row the encoder catalog has; a `|` inside a
summary; a stale rendering; one flipped byte in the host assembler's answer; a try row deleted, so
its spelling has only an unsafe line; and a try row that writes through a register it never set.
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import isa_render  # noqa: E402

PREFIX = {'arm64': os.environ.get('ARM64_PREFIX', 'aarch64-elf-'),
          'arm32': os.environ.get('ARM32_PREFIX', 'arm-none-eabi-'),
          'm68k': os.environ.get('M68K_PREFIX', 'm68k-elf-'),
          'x86-64': os.environ.get('X86_PREFIX', 'x86_64-elf-')}
HEADER = {'arm64': '', 'arm32': '.arch armv7-a\n.fpu vfpv3-d16\n', 'm68k': '.cpu 68040\n',
          'x86-64': '.intel_syntax noprefix\n'}
HOLYC = os.path.join(ROOT, 'holyc-riscv')


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def assemble_all(isa, encs, tmp):
    """Assemble each enc row on its own; returns {row index: hex or error text}."""
    pfx = PREFIX[isa]
    out = {}
    for i, (hx, tx, _) in enumerate(encs):
        src = os.path.join(tmp, 'row.s')
        with open(src, 'w') as f:
            f.write(HEADER[isa] + '\n'.join(p.strip() for p in tx.split(';')) + '\n')
        r = run([pfx + 'as', src, '-o', os.path.join(tmp, 'row.o')])
        if r.returncode:
            out[i] = 'as rejected it: ' + r.stderr.strip().replace('\n', ' | ')[:200]
            continue
        run([pfx + 'objcopy', '-O', 'binary', os.path.join(tmp, 'row.o'), os.path.join(tmp, 'row.bin')])
        out[i] = open(os.path.join(tmp, 'row.bin'), 'rb').read().hex()
    return out


def encoder_catalog(isa):
    r = run([HOLYC, '--encoder-catalog', isa])
    if r.returncode:
        return None
    return [tuple(l.split('\t', 1)) for l in r.stdout.split('\n') if l.strip()]


def host_assemble(isa, encs):
    """{row index: hex or 'ERR ...'} from holyc-riscv --asm, one row per stdin line."""
    r = subprocess.run([HOLYC, '--asm', isa], input=''.join(tx + '\n' for _, tx, _ in encs),
                       capture_output=True, text=True)
    lines = [l for l in r.stdout.split('\n') if l]
    if len(lines) != len(encs):
        return {i: 'holyc-riscv --asm printed %d lines for %d rows (rc %d): %s'
                % (len(lines), len(encs), r.returncode, r.stderr.strip()[:120]) for i in range(len(encs))}
    return {i: l.split('\t', 1)[0] for i, l in enumerate(lines)}


def check_isa(isa, text=None, rendered=None, assembled=None, catalog=None, hosted=None):
    """Return a list of findings (empty = clean). Optional args substitute in-memory inputs."""
    bad = []
    try:
        docs, encs = isa_render.load(isa, text)
    except isa_render.TableError as e:
        return [str(e)]
    if not docs or not encs:
        return ['%s: the table has %d doc and %d enc rows -- an empty table passes every other check'
                % (isa, len(docs), len(encs))]
    # 2. true
    if assembled is None:
        for tool in ('as', 'objcopy'):
            if run(['sh', '-c', 'command -v ' + PREFIX[isa] + tool]).returncode:
                return ['%s: %s%s not found -- the table cannot be checked, and that is a failure' % (isa, PREFIX[isa], tool)]
        with tempfile.TemporaryDirectory() as tmp:
            assembled = assemble_all(isa, encs, tmp)
    for i, (hx, tx, n) in enumerate(encs):
        got = assembled.get(i)
        if got != hx:
            bad.append('%s.tsv:%d: %r -- table says %s, %sas says %s' % (isa, n, tx, hx, PREFIX[isa], got))
    # 3. complete against the encoder
    if catalog is None:
        catalog = encoder_catalog(isa)
        if catalog is None:
            return bad + ['%s: holyc-riscv --encoder-catalog %s failed -- the backend has no catalog' % (isa, isa)]
    have = {(hx, tx) for hx, tx, _ in encs}
    for row in catalog:
        if tuple(row) not in have:
            bad.append('%s: encoder-catalog row %s  %r is not in tests/isa/%s.tsv' % (isa, row[0], row[1], isa))
    # 4. documented both ways
    spell = {}
    for d in docs:
        for sp in d['spellings']:
            if sp in spell:
                bad.append('%s.tsv:%d: spelling %r is already documented at line %d' % (isa, d['line'], sp, spell[sp]))
            spell[sp] = d['line']
    used = set()
    for hx, tx, n in encs:
        for w in isa_render.words(tx):
            used.add(w)
            if w not in spell:
                bad.append('%s.tsv:%d: %r uses %r, which no doc row documents' % (isa, n, tx, w))
    for sp, n in sorted(spell.items(), key=lambda kv: kv[1]):
        if sp not in used:
            bad.append('%s.tsv:%d: %r is documented but no enc row assembles it' % (isa, n, sp))
    # 5. host assembler agrees
    if hosted is None:
        hosted = host_assemble(isa, encs)
    for i, (hx, tx, n) in enumerate(encs):
        if hosted.get(i) != hx:
            bad.append('%s.tsv:%d: %r -- %sas says %s, holyc-riscv --asm says %s' % (isa, n, tx, PREFIX[isa], hx, hosted.get(i)))
    # 6. lines to type
    tries = [('', tx, n) for d in docs for rows in d['try'].values() for tx, _, n in rows if tx != '-']
    if tries:
        with tempfile.TemporaryDirectory() as tmp:
            by_as = assemble_all(isa, tries, tmp)
        by_host = host_assemble(isa, tries)
        for i, (_, tx, n) in enumerate(tries):
            if by_as[i] != by_host.get(i):
                bad.append('%s.tsv:%d: try %r -- %sas says %s, holyc-riscv --asm says %s'
                           % (isa, n, tx, PREFIX[isa], by_as[i], by_host.get(i)))
    # 7. rendered
    try:
        fresh = isa_render.render(isa, docs, encs)
    except isa_render.TableError as e:
        return bad + [str(e)]
    path = isa_render.out_path(isa)
    if rendered is None:
        rendered = open(path, encoding='utf-8').read() if os.path.exists(path) else None
    if rendered != fresh:
        bad.append('%s is STALE or missing -- python3 tools/isa_render.py %s' % (os.path.relpath(path, ROOT), isa))
    return bad


def check_rendered_file(isa):
    """The tracked rendering compiles for its target and passes the catalog structure check."""
    bad = []
    path = isa_render.out_path(isa)
    with tempfile.TemporaryDirectory() as tmp:
        r = run([HOLYC, '--target', isa, path, '-o', os.path.join(tmp, 'doc.bin')])
        if r.returncode:
            bad.append('%s: does not compile for --target %s: %s' % (os.path.relpath(path, ROOT), isa, r.stderr.strip()[:200]))
    r = run([sys.executable, '-I', os.path.join(ROOT, 'tests', 'scripts', 'check_asm_catalog.py'), path,
             'arch_asm_doc_raw', 'arch_asm_ex_raw'])
    if r.returncode:
        bad.append('%s: check_asm_catalog.py failed: %s' % (os.path.relpath(path, ROOT), r.stderr.strip()[:300]))
    return bad, r.stdout.strip()


def self_test():
    """Each control must turn a clean table red, on in-memory copies of arm64's inputs."""
    isa = 'arm64'
    text = open(os.path.join(ROOT, 'tests', 'isa', isa + '.tsv'), encoding='utf-8').read()
    docs, encs = isa_render.load(isa, text)
    catalog = encoder_catalog(isa)
    with tempfile.TemporaryDirectory() as tmp:
        assembled = assemble_all(isa, encs, tmp)
    rendered = isa_render.render(isa, docs, encs)
    hosted = host_assemble(isa, encs)
    base = check_isa(isa, text, rendered, assembled, catalog, hosted)
    if base:
        print('isa-table-check self-test: the UNMUTATED table is not clean:\n  ' + '\n  '.join(base), file=sys.stderr)
        return 1
    lines = text.split('\n')
    first_enc = next(i for i, l in enumerate(lines) if l.startswith('enc\t'))
    first_doc = next(i for i, l in enumerate(lines) if l.startswith('doc\t'))
    hx = lines[first_enc].split('\t')[1]
    flipped = '%02x' % (int(hx[:2], 16) ^ 1) + hx[2:]

    def mut(i, new):
        m = list(lines)
        if new is None:
            del m[i]
        else:
            m[i] = new
        return '\n'.join(m)

    first_try = next(i for i, l in enumerate(lines) if l.startswith('try\tstrb\t'))
    controls = [
        ('a deleted try row', mut(first_try, None), rendered),
        ('a try row through a register it never set', mut(first_try, 'try\tstrb\tstrb w9, [x10]\tok'), rendered),
        ('one flipped bit', mut(first_enc, lines[first_enc].replace(hx, flipped, 1)), None),
        ('a deleted doc row', mut(first_doc, None), None),
        ('a deleted enc row the catalog has', mut(first_enc, None), None),
        ('a | inside a summary', mut(first_doc, '\t'.join(f if k != 6 else f + ' | x'
                                                        for k, f in enumerate(lines[first_doc].split('\t')))), None),
        ('a stale rendering', text, rendered.replace('add', 'adx', 1)),
        ('one flipped byte from the host assembler', text, None),
    ]
    rc = 0
    for name, t, r in controls:
        # Bytes are re-derived only for rows that changed; an unchanged row keeps its measured bytes.
        try:
            _, e2 = isa_render.load(isa, t)
        except isa_render.TableError:
            e2 = None
        asm = assembled
        if e2 is not None:
            orig = {(a, b): assembled[i] for i, (a, b, _) in enumerate(encs)}
            asm = {i: orig.get((a, b), assembled_for(isa, b)) for i, (a, b, _) in enumerate(e2)}
        if r is None and e2 is not None:
            d2, _ = isa_render.load(isa, t)
            r = isa_render.render(isa, d2, e2)
        h = hosted
        if name.startswith('one flipped byte from the host'):
            h = dict(hosted)
            h[0] = '%02x' % (int(h[0][:2], 16) ^ 1) + h[0][2:]
        else:
            h = None if e2 is None else {i: hosted.get(next((j for j, (a, b, _) in enumerate(encs) if (a, b) == (x, y)), -1),
                                                       'ERR not in base table') for i, (x, y, _) in enumerate(e2)}
        found = check_isa(isa, t, r, asm, catalog, h)
        if found:
            print('isa-table-check self-test: ok -- %s goes red (%s)' % (name, found[0][:110]))
        else:
            print('isa-table-check self-test: FAIL -- %s stayed GREEN' % name, file=sys.stderr)
            rc = 1
    return rc


def assembled_for(isa, text):
    with tempfile.TemporaryDirectory() as tmp:
        return assemble_all(isa, [('', text, 0)], tmp)[0]


def main(argv):
    if '--self-test' in argv:
        return self_test()
    isas = [a for a in argv if not a.startswith('--')] or list(isa_render.ISAS)
    if run(['make', '-C', ROOT, '-s', 'holyc-riscv']).returncode:
        print('isa-table-check: compiler build FAILED', file=sys.stderr)
        return 1
    rc = 0
    for isa in isas:
        bad = check_isa(isa)
        more, summary = check_rendered_file(isa)
        bad += more
        if bad:
            rc = 1
            for b in bad:
                print('isa-table-check: FAIL ' + b, file=sys.stderr)
        else:
            docs, encs = isa_render.load(isa)
            print('isa-table-check: ok %-6s %3d doc rows, %3d enc rows byte-identical to %sas; encoder catalog '
                  'covered; holyc-riscv --asm agrees on every row; %s' % (isa, len(docs), len(encs), PREFIX[isa], summary))
    return rc


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
