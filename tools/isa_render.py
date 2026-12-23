#!/usr/bin/env python3
"""Render tests/isa/<isa>.tsv into Kernel/Arch/<isa>/ArchAsmDoc.HC.

docs/SELF_HOST_PER_ISA.md section 9, T1. The table is the source; this file is one of its
renderings, in the record format Kernel/RVExplore.HC already uses for RISC-V, so the `?` / Tab
code can read any ISA's docs the same way:

    catalog   mnemonic|template|class|imm|note|summary|semantics        (';' between records)
    examples  mnemonic|example1|example2|example3|motivation

Every spelling a doc row covers (its mnemonic plus its `also` list) gets its own catalog
record, so Tab completes each spelling. Examples are typed as printed by someone learning, so a
spelling shows its `try` rows if it has any, and otherwise those of its single-instruction enc rows
that unsafe() has nothing against. GNU `as` has assembled both kinds. A spelling with neither is an
error, and a `try <spelling> - <reason>` row puts the reason in the motivation field. A line of
several instructions has `~` for its `;`, which separates records; Compiler/StkAsmDoc.HC undoes it.

    tools/isa_render.py arm64          rewrite Kernel/Arch/arm64/ArchAsmDoc.HC
    tools/isa_render.py --check arm64  exit 1 if the tracked file differs from a fresh render

arm32 has no prompt image yet, so nothing there is typed and unsafe() does not judge it.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ISAS = ('arm64', 'arm32', 'm68k', 'x86-64')
# The target name and the Kernel/Arch directory differ only on x86 (as in the host's arch_dir).
ARCH_DIR = {'x86-64': 'x86_64'}
# Prefixes are their own word AND the instruction after them is also a word: `lock xchg` uses
# both. `{disp32}`-style tokens are GNU as pseudo-prefixes that select an encoding, not words.
PREFIXES = ('lock',)
FORBIDDEN = '|;$"\\'
EX_MAX = 3
TRY_COLS = 73   # '  e.g. ' and the line fit 80 columns
# The register AsmRepl points at scratch memory (ASM_STK_SCRATCH_SLOT), on the arms with a prompt.
SCRATCH = {'m68k': 'a2', 'x86-64': 'rbx', 'arm64': 'x19'}
MEM = {'m68k': re.compile(r'\(([^)]*)\)'), 'x86-64': re.compile(r'\[([^\]]*)\]'), 'arm64': re.compile(r'\[([^\]]*)\]')}
# Copies of an address a line may then use: from the scratch register, sp, or a popped return address.
ALIAS = {'m68k': re.compile(r'(?:movea?\.l|lea) (?:-?\d*\()?%(?:a2|sp)\)?\+?,%(a\d)'),
         'x86-64': re.compile(r'mov (r\w+), rbx$'), 'arm64': re.compile(r'(?:mov|add) (x\d+), x19\b')}


class TableError(Exception):
    pass


def load(isa, text=None):
    """Parse a table. Returns (docs, encs): docs is a list of dicts, encs a list of (hex, text)."""
    if text is None:
        text = open(os.path.join(ROOT, 'tests', 'isa', isa + '.tsv'), encoding='utf-8').read()
    docs, encs, tries = [], [], []
    for n, line in enumerate(text.split('\n'), 1):
        if not line.strip() or line.startswith('#'):
            continue
        f = line.split('\t')
        if f[0] == 'doc':
            if len(f) != 8:
                raise TableError('%s.tsv:%d: doc row has %d fields, want 8' % (isa, n, len(f)))
            d = dict(zip(('mn', 'also', 'template', 'class', 'imm', 'summary', 'semantics'), f[1:]))
            for k, v in d.items():
                bad = [c for c in v if c in FORBIDDEN]
                if bad:
                    raise TableError('%s.tsv:%d: doc field %s holds %r -- it would split or escape a record'
                                     % (isa, n, k, ''.join(sorted(set(bad)))))
            d['spellings'] = [d['mn']] + ([] if d['also'] == '-' else d['also'].split())
            d['line'] = n
            docs.append(d)
        elif f[0] == 'enc':
            if len(f) != 3:
                raise TableError('%s.tsv:%d: enc row has %d fields, want 3' % (isa, n, len(f)))
            encs.append((f[1], f[2], n))
        elif f[0] == 'try':
            if len(f) != 4 or (f[2] != '-' and f[3] not in ('ok', 'fault')):
                raise TableError('%s.tsv:%d: want try <spelling> <line> ok|fault, or try <spelling> - <reason>' % (isa, n))
            bad = [c for c in f[2] + f[3] if c in '|~$"\\']
            if bad or (f[2] == '-' and ';' in f[3]):
                raise TableError('%s.tsv:%d: try row holds a character the record cannot carry' % (isa, n))
            tries.append((f[1], f[2], f[3], n))
        else:
            raise TableError('%s.tsv:%d: unknown row kind %r' % (isa, n, f[0]))
    by = {}
    for d in docs:
        d['try'] = {}
        by.update((sp, d) for sp in d['spellings'])
    for sp, tx, kind, n in tries:
        if sp not in by:
            raise TableError('%s.tsv:%d: try row for %r, which no doc row documents' % (isa, n, sp))
        if tx != '-':
            why = unsafe(isa, by[sp]['class'], tx, True)
            if sp not in words(re.sub(r'\b\w+: ', '', tx)):
                why = 'does not use %r' % sp
            if len(tx) > TRY_COLS:
                why = 'is over %d columns' % TRY_COLS
            if why:
                raise TableError('%s.tsv:%d: %r %s' % (isa, n, tx, why))
        by[sp]['try'].setdefault(sp, []).append((tx, kind, n))
    return docs, encs


def unsafe(isa, cls, text, is_try=False):
    """Why text must not be shown as a line to type at the asm prompt, or None. Registers carry from
    line to line there, so an enc row must be harmless whatever they hold: memory only through the
    scratch register (or a push), no jump, no system state, scratch register and sp left alone. A try
    row is held to the memory rule only: it sets up what it uses, and check_stk_asm_examples.py runs it."""
    scratch = SCRATCH.get(isa)
    if scratch is None:
        return None
    base = {scratch, 'sp', 'rsp'} if is_try else {scratch}
    for part in text.split(';'):
        part = part.split(': ')[-1].strip()
        mn, _, ops = part.partition(' ')
        for m in MEM[isa].finditer(ops):
            regs = re.findall(r'%?\b(a[0-7]|sp|d[0-7]|r\w+|x\d+|w\d+)\b', m[1])
            push = isa == 'm68k' and ops[:m.start()].endswith('-') and regs == ['sp']
            if mn != 'lea' and not push and (len(regs) != 1 or regs[0] not in base):
                return 'uses memory at %s, which is not scratch memory' % m[0]
            if isa == 'm68k' and not is_try and ops[:m.start()].endswith('-') and not push:
                return 'writes below scratch memory'
        a = ALIAS[isa].match(part)
        if a and is_try:
            base.add(a[1])
    if is_try:
        return None
    if cls in ('branch', 'system', 'div') or mn in ('div', 'idiv', 'in', 'out', 'dc', 'pop', 'link.w', 'link.l', 'unlk'):
        return 'depends on what the registers hold, or changes more than registers'
    if re.search(r'(^|[\s,(])\.( |$)|%sr\b|%pc|%fpcr|\bcr\d', text):
        return 'names a place in the code or a control register'
    if isa == 'm68k' and re.search(r'(^|[ ,])0x[0-9a-fA-F]+(\.[wl])?(,|$)', text):
        return 'uses a fixed address'
    first, last = ops.split(',')[0].strip(), ops.split(',')[-1].strip()
    dst = last if isa == 'm68k' else first
    if not re.match(r'(cmp|tst|test|push|st)', mn) and dst in ('%a2', '%sp', 'rbx', 'ebx', 'bx', 'bl', 'rsp', 'x19', 'w19', 'sp'):
        return 'overwrites the scratch register or sp'
    return None


def examples(isa, docs, encs):
    """{spelling: (lines to type, reason there is none)}, what `p` and AsmDoc show."""
    singles = {}
    for hx, tx, _ in encs:
        if ';' in tx or any(c in tx for c in FORBIDDEN):
            continue
        for w in words(tx):
            singles.setdefault(w, []).append(tx)
    out = {}
    for d in docs:
        for sp in d['spellings']:
            tries = d['try'].get(sp)
            if tries:
                why = [k for tx, k, _ in tries if tx == '-']
                if why and len(tries) > 1:
                    raise TableError('%s.tsv: %r has a line to type and a reason not to' % (isa, sp))
                out[sp] = ([] if why else [tx for tx, _, _ in tries][:EX_MAX], why[0] if why else '')
                continue
            got = [tx for tx in singles.get(sp, []) if not unsafe(isa, d['class'], tx)][:EX_MAX]
            if singles.get(sp) and not got:
                raise TableError('%s.tsv:%d: %r needs a try row: %r %s' % (isa, d['line'], sp, singles[sp][0],
                                                                         unsafe(isa, d['class'], singles[sp][0])))
            out[sp] = (got, '')
    return out


def words(text):
    """The mnemonics an enc row's text uses, in order."""
    out = []
    for part in text.split(';'):
        toks = [t for t in part.split() if not t.startswith('{')]
        while toks and toks[0] in PREFIXES:
            out.append(toks.pop(0))
        if toks:
            out.append(toks[0].rstrip(','))
    return out


def render(isa, docs, encs):
    shown = examples(isa, docs, encs)
    cat, ex = [], []
    for d in docs:
        for sp in d['spellings']:
            imm = '' if d['imm'] == '-' else d['imm']
            cat.append('|'.join([sp, d['template'], d['class'], imm, '', d['summary'], d['semantics']]))
            got, why = shown[sp]
            if got or why:
                got = [g.replace(';', '~') for g in got]
                ex.append('|'.join([sp] + got + [''] * (EX_MAX - len(got)) + [why]))
    enc = []
    for hx, tx, n in encs:
        if any(c in tx for c in '|$"\\\n'):
            raise TableError('%s.tsv:%d: enc text has a character the HolyC record cannot carry' % (isa, n))
        enc.append(hx + '|' + tx)
    return ('// GENERATED by tools/isa_render.py from tests/isa/%s.tsv -- edit the table, then run\n'
            '// `python3 tools/isa_render.py %s`. `make isa-table-check` fails if this file is stale.\n'
            '// doc/ex records use Kernel/RVExplore.HC\'s format. AsmList/AsmDoc display them at a stack\n'
            '// arm\'s HolyC prompt (Compiler/StkAsmDoc.HC; docs/SELF_HOST_PER_ISA.md section 9).\n'
            '// arch_asm_enc_raw is every enc row, `<hex>|<GNU text>` a line: the K5 image assembles each\n'
            '// text with the GUEST assembler (Compiler/AsmText.HC) and compares the bytes.\n'
            'U8 *arch_asm_doc_raw;\n'
            'U8 *arch_asm_ex_raw;\n'
            'U8 *arch_asm_enc_raw;\n'
            'U0 ArchAsmDocInit()\n'
            '{\n'
            '  arch_asm_doc_raw = "%s";\n'
            '  arch_asm_ex_raw = "%s";\n'
            '  arch_asm_enc_raw = "%s";\n'
            '}\n') % (isa, isa, ';'.join(cat) + ';', ';'.join(ex) + ';', ''.join(e + '\\n' for e in enc))


def out_path(isa):
    return os.path.join(ROOT, 'Kernel', 'Arch', ARCH_DIR.get(isa, isa), 'ArchAsmDoc.HC')


def main(argv):
    check = '--check' in argv
    isas = [a for a in argv if not a.startswith('--')] or list(ISAS)
    rc = 0
    for isa in isas:
        if isa not in ISAS:
            print('isa-render: unknown ISA %r (%s)' % (isa, ' '.join(ISAS)), file=sys.stderr)
            return 2
        docs, encs = load(isa)
        text = render(isa, docs, encs)
        p = out_path(isa)
        if check:
            have = open(p, encoding='utf-8').read() if os.path.exists(p) else None
            if have != text:
                print('isa-render: %s is STALE -- run python3 tools/isa_render.py %s' % (os.path.relpath(p, ROOT), isa),
                      file=sys.stderr)
                rc = 1
        else:
            open(p, 'w', encoding='utf-8').write(text)
            print('isa-render: wrote %s' % os.path.relpath(p, ROOT))
    return rc


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
