#!/usr/bin/env python3
"""m68k-ea-check: the m68k text assembler against GNU `as`, over every size and addressing mode.

tests/isa/m68k.tsv holds a few rows per instruction. The families with a general effective address
(host/backend/m68k/be_m68k.c M68AsmEaForms, and its port in Compiler/AsmStk_m68k.HC) have thousands
of legal and illegal combinations, so this generates them all -- mnemonic x size x source x
destination -- and compares `holyc-riscv --asm m68k` with `m68k-elf-as` (.cpu 68040):

  * accepted by the host: GNU must accept it too and give the SAME bytes;
  * refused by the host, accepted by GNU: allowed only for a reason listed in STRICTER, so a form
    lost by a later edit is a failure and not a silent gap;
  * every STRICTER reason must still be used (a stale excuse is a failure).

    check_m68k_ea.py               the check
    check_m68k_ea.py --self-test   one flipped byte, one form wrongly refused and one form wrongly
                                   accepted must each go red (in memory; nothing on disk changes)
    check_m68k_ea.py --rows FILE   also write every form as a `<hex>|<text>` line (hex - : refused), for the
                                   guest sweep (tests/scripts/run_m68k_ea_guest.sh)

The host is held to GNU here; the GUEST assembler is held to the host's table by the K5 rows.
"""
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HOLYC = os.path.join(ROOT, 'holyc-riscv')
PFX = os.environ.get('M68K_PREFIX', 'm68k-elf-')

EAS = ['%d3', '%a1', '(%a1)', '(%a1)+', '-(%a1)', '0(%a1)', '8(%a1)', '(-8,%a1)', '4(%a1,%d2.w)', '(-4,%a1,%a2.l*4)',
       '(%a1,%d2.l)', '(%a1,%d2*8)', '0x1000.w', '0x12345678.l', '(0x1000).l', '0x1000', '0x8000', '0xffff8000', '0xff008000',
       '8(%pc)', '(. + 12,%pc)', '4(%pc,%d2.l)', '(. + 12,%pc,%d2.w*2)', '#1', '#8', '#9', '#-1', '#100', '#127', '#128', '#200',
       '#-128', '#-129', '#256', '#-32768', '#32768', '#65535', '#65536', '#0x12345678', '#0xffffffff', '#0']
# the second operand's shorter list: every mode once, both immediate kinds
DST = ['%d5', '%a4', '(%a4)', '(%a4)+', '-(%a4)', '12(%a4)', '6(%a4,%d6.l)', '0x2000.w', '0x20002000.l', '16(%pc)', '2(%pc,%d1.w)', '#7']
SPECIAL = ['%sr', '%ccr']
B, W, L, U = '.b', '.w', '.l', ''
CC = 't f hi ls cc hs cs lo ne eq vc vs pl mi ge lt gt le'.split()
LISTS = ['%d0', '%d0-%d3', '%d0/%d2/%a6', '%d0-%d7/%a0-%a6', '%d2-%d4/%a2-%a3', '%sp', '%a0-%a1/%d7']


def forms():
    out = []

    def two(mns, sizes, srcs, dsts):
        for m in mns:
            for z in sizes:
                for s in srcs:
                    for d in dsts:
                        out.append('%s%s %s,%s' % (m, z, s, d))

    def one(mns, sizes, ops):
        for m in mns:
            for z in sizes:
                for o in ops:
                    out.append('%s%s %s' % (m, z, o))
    two('move movea add sub adda suba addi subi addq subq cmp cmpa cmpi and or eor andi ori eori'.split(), (B, W, L), EAS, DST)
    two(['move'], (W,), EAS, SPECIAL)
    two(['move'], (W,), SPECIAL, EAS)
    two('andi ori eori and or eor'.split(), (B, W), ['#1', '#0x700', '#-1'], SPECIAL)
    two(['cmpm', 'cmp', 'addx', 'subx'], (B, W, L), ['(%a1)+', '-(%a1)', '%d3', '(%a1)', '%a1'], ['(%a4)+', '-(%a4)', '%d5', '%a4'])
    one('neg negx not clr tst'.split(), (B, W, L), EAS)
    two('mulu muls divu divs divul divsl'.split(), (W, L), EAS, ['%d5', '%d6:%d5', '%d5:%d5', '%a4', '(%a4)'])
    two('asl asr lsl lsr roxl roxr rol ror'.split(), (B, W, L), ['#0', '#1', '#8', '#9', '%d2', '%a2'], ['%d5', '%a4', '(%a4)'])
    one('asl asr lsl lsr roxl roxr rol ror'.split(), (B, W, L), EAS)
    two('btst bchg bclr bset'.split(), (U, B, W, L), ['%d2', '#0', '#7', '#8', '#31', '#32', '%a2', '(%a2)'], EAS)
    two(['lea'], (U, L), EAS, ['%a4', '%d5'])
    one(['jsr', 'jmp', 'pea', 'tas'] + ['s' + c for c in CC], (U,), EAS)
    one(['pea'], (L, W), EAS)
    for c in CC + ['ra']:
        for t in ('. + 4', '. - 32766', '. + 32769', '. + 32770', '. - 32767'):
            out.append('db%s %%d4,%s' % (c, t))
    out += ['dbra.w %d4,. - 8', 'dbra %a4,. - 8', 'swap %d3', 'swap.w %d3', 'swap %a3', 'swap.l %d3', 'ext.w %d3', 'ext.l %d3', 'ext.b %d3',
            'extb.l %d3', 'ext.w %a3', 'unlk %a6', 'unlk %fp', 'unlk %d6', 'trapv', 'trap #0', 'trap #15', 'trap #16']
    for a in ('%d2', '%a2', '(%a2)', '#1'):
        for b in ('%d5', '%a5', '(%a5)'):
            out.append('exg %s,%s' % (a, b))
    for z in (U, W, L):
        for d in ('#-8', '#0', '#8', '#-32768', '#-32769', '#32767', '#32768', '#-100000', '%d1'):
            out.append('link%s %%a6,%s' % (z, d))
    out.append('link %d6,#-8')
    for z in (B, W, L):
        for l in LISTS:
            for e in EAS[:23]:
                out.append('movem%s %s,%s' % (z, l, e))
                out.append('movem%s %s,%s' % (z, e, l))
    for m in 'move add sub cmp and or eor neg clr tst asl mulu movem'.split():      # no size
        out.append('%s %%d2%s' % (m, '' if m in ('neg', 'clr', 'tst') else ',%d3'))
    seen = set()
    return [f for f in out if not (f in seen or seen.add(f))]


# What GNU accepts and this assembler refuses on purpose: (reason, regex over the text).
STRICTER = [
    ('a mnemonic must name its size (GNU reads none as .w)', r'^(move|add|sub|cmp|and|or|eor|neg|clr|tst|asl|mulu|movem) '),
    ('an immediate must fit its size (GNU cuts it)', r'^btst(\.b)? %d2,#(-129|0xffffffff|-32768)$|\.b #(-129|0xffffffff|-32768),|\.w #0xffffffff,|^tst\.[bw] #(-129|0xffffffff|-32768)$|^link\.w %a6,#(-32769|32768|-100000)$'),
    ('a bit number past the operand (GNU: the CPU takes it modulo 8 in memory)', r'^b(tst|chg|clr|set)(\.[bl])? #((8|31),(?!%d3$)|32,)'),
    ('a bit operation is .l on a data register and .b elsewhere (GNU ignores the suffix)', r'^b(tst|chg|clr|set)(\.l .*,(?!%d3$)|\.b .*,%d3$)'),
    ('a dbcc that does not reach is an error (GNU rewrites it as three instructions)', r'^db\w+ %d4,\. (\+ 32770|- 32767)$'),
    ('trap #0..15', r'^trap #16$'),
    ('an address register has no byte size (GNU encodes add.b #1,An as an illegal instruction)', r'^(add|sub)q?\.b #[18],%a4$'),
]


def gnu(rows):
    """[hex or None] for each text, assembled in one file per pass (refused lines are dropped)."""
    out = [None] * len(rows)
    live = list(range(len(rows)))
    with tempfile.TemporaryDirectory() as tmp:
        src, obj, binf = (os.path.join(tmp, x) for x in ('a.s', 'a.o', 'a.bin'))
        for _ in range(4):
            with open(src, 'w') as f:
                f.write('.cpu 68040\n' + ''.join('L%d: %s\n' % (i, rows[i]) for i in live) + 'Lend:\n')
            r = subprocess.run([PFX + 'as', src, '-o', obj], capture_output=True, text=True)
            if not r.returncode:
                break
            bad = {int(m.group(1)) - 2 for m in re.finditer(r'^[^:\n]*:(\d+): Error', r.stderr, re.M)}
            if not bad:
                sys.exit('m68k-ea-check: as failed without naming a line: ' + r.stderr[:300])
            live = [x for k, x in enumerate(live) if k not in bad]
        else:
            sys.exit('m68k-ea-check: as still refuses lines after four passes')
        subprocess.run([PFX + 'objcopy', '-O', 'binary', obj, binf], check=True)
        data = open(binf, 'rb').read()
        nm = subprocess.run([PFX + 'nm', obj], capture_output=True, text=True, check=True).stdout
        at = {m.group(2): int(m.group(1), 16) for m in re.finditer(r'^([0-9a-f]+) \w (L\w+)$', nm, re.M)}
        ends = [at['L%d' % i] for i in live[1:]] + [at['Lend']]
        for i, e in zip(live, ends):
            out[i] = data[at['L%d' % i]:e].hex()
    return out


def host(rows):
    r = subprocess.run([HOLYC, '--asm', 'm68k'], input=''.join(t + '\n' for t in rows), capture_output=True, text=True)
    lines = [l for l in r.stdout.split('\n') if l]
    if len(lines) != len(rows):
        sys.exit('m68k-ea-check: --asm printed %d lines for %d rows' % (len(lines), len(rows)))
    return [None if l.startswith('ERR ') else l.split('\t', 1)[0] for l in lines]


def judge(rows, g, h):
    bad, used, same, both = [], set(), 0, 0
    for t, a, b in zip(rows, g, h):
        if a == b:
            same += a is not None
            both += a is None
        elif b is None:
            why = [i for i, (_, rx) in enumerate(STRICTER) if re.search(rx, t)]
            if why:
                used.add(why[0])
            else:
                bad.append('REFUSED here, GNU has it: %-40s %s' % (t, a))
        else:
            bad.append('DIFFER: %-40s here %s, GNU %s' % (t, b, a or 'refuses it'))
    for i, (reason, _) in enumerate(STRICTER):
        if i not in used:
            bad.append('STALE: no form is refused for %r any more' % reason)
    if not same:
        bad.append('no form was accepted by both: the check compared nothing')
    return bad, same, both, len(rows) - same - both


def main(argv):
    if subprocess.run(['make', '-C', ROOT, '-s', 'holyc-riscv'], capture_output=True).returncode:
        sys.exit('m68k-ea-check: compiler build FAILED')
    rows = forms()
    g, h = gnu(rows), host(rows)
    bad, same, both, strict = judge(rows, g, h)
    if '--rows' in argv:
        with open(argv[argv.index('--rows') + 1], 'w') as f:
            f.write(''.join('%s|%s\n' % (b or '-', t) for t, b in zip(rows, h)))
    if bad:
        for b in bad[:int(os.environ.get('EA_MAX', '60'))]:
            print('m68k-ea-check: FAIL ' + b, file=sys.stderr)
        print('m68k-ea-check: FAIL -- %d of %d form(s)' % (len(bad), len(rows)), file=sys.stderr)
        return 1
    if '--self-test' in argv:
        ok = next(i for i, b in enumerate(h) if b)
        no = next(i for i, a in enumerate(g) if a is None)
        for name, i, v in (('a flipped byte', ok, '%02x' % (int(h[ok][:2], 16) ^ 1) + h[ok][2:]),
                           ('a form wrongly refused', ok, None), ('a form wrongly accepted', no, '4e71')):
            m = list(h)
            m[i] = v
            if not judge(rows, g, m)[0]:
                print('m68k-ea-check self-test: FAIL -- %s stayed GREEN' % name, file=sys.stderr)
                return 1
            print('m68k-ea-check self-test: ok -- %s goes red' % name)
        return 0
    print('m68k-ea-check: OK -- %d generated forms: %d byte-identical to %sas, %d refused by both, %d refused here only '
          '(%d declared reason(s))' % (len(rows), same, PFX, both, strict, len(STRICTER)))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
