#!/usr/bin/env python3
"""k6_parity.py -- K6 of docs/SELF_HOST_PER_ISA.md: the GUEST compiler on a stack arm compiles
each exec-oracle case, and its answer must equal the HOST compiler's for the same arm.

  k6_parity.py <arm> <prompt-elf> <case.hc>... [--expect FILE] [--extern-protos] [--log DIR]

For each case the prompt image (Compiler/StkRepl.HC) is booted FRESH -- a redefinition at the
prompt leaves earlier callers bound to the old body, so cases cannot share a session -- the
source is sent as one BLOCK (STX ... ETX), and then `Print("K6 %X\\n",main);` is typed. The
guest's "block n=<bytes> sum=<sum>" line must match what was sent, so a short or damaged
transfer is never mistaken for a different program.

One line per case: <case> <CLASS> <detail>. Classes:
  AGREE      the guest's main() equals the expected value
  DISAGREE   it ran and printed a different value
  REFUSED    the guest back end named an IC it does not lower (BackStk's BSRefuse line)
  FRONTEND   a compile error (ERROR:) with no back-end refusal, so main was never defined
  FAULT      a CPU fault came back to the prompt, or the image halted (KTRAP)
  TRANSFER   the block count/sum the guest echoed differs from what was sent
  NOANSWER   no K6 line and none of the above (a hang, a lost prompt)
  NOEXPECT   it ran, but the expect file has no value for this case
--expect FILE: lines "<case> <hex>" (the host --target <arm> answer).
--extern-protos: rewrite a bare file-scope prototype `T F(args);` as `extern T F(args);`
  (the guest front end, like stock TempleOS, parses a bare prototype as a DEFINITION with an
  empty body; the host accepts it as a declaration). Reported in the detail column.
"""
import os
import re
import select
import subprocess
import sys
import time

QARGS = {
    'x86-64': ['qemu-system-x86_64', '-M', 'q35', '-cpu', 'max', '-m', '512', '-nographic',
               '-serial', 'mon:stdio', '-display', 'none'],
    'arm64': ['qemu-system-aarch64', '-M', 'virt', '-cpu', 'cortex-a57', '-m', '512M', '-nographic'],
    'm68k': ['qemu-system-m68k', '-M', 'virt', '-cpu', 'm68040', '-m', '512M', '-nographic'],
}
ACK = 16  # Compiler/StkRepl.HC BS_REPL_ACK
PROMPT = re.compile(rb'\n> $')
PROTO = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*[ \t*]+[*]*[A-Za-z_][A-Za-z0-9_]*[ \t]*\([^;{}]*\)[ \t]*;)',
                   re.M)


class Guest:
    def __init__(self, arm, elf):
        self.p = subprocess.Popen(QARGS[arm] + ['-kernel', elf], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.buf = b''

    def wait(self, pat, tmo):
        end = time.time() + tmo
        while time.time() < end:
            if pat.search(self.buf) or re.search(rb'^KTRAP |TRAP halted', self.buf, re.M):
                return True
            r, _, _ = select.select([self.p.stdout], [], [], 0.2)
            if r:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d:
                    return False
                self.buf += d
        return pat.search(self.buf) is not None

    def send(self, b):
        for i in range(0, len(b), 256):
            self.p.stdin.write(b[i:i + 256])
            self.p.stdin.flush()

    def send_block(self, src):
        """STX, then the source in ACK-sized chunks, each sent only after the guest has acked the
        last one with a '.' (Compiler/StkRepl.HC BS_REPL_ACK), then ETX."""
        self.send(b'\x02')
        base = len(self.buf)
        for i in range(0, len(src), ACK):
            chunk = src[i:i + ACK]
            self.send(chunk)
            if len(chunk) == ACK:
                want = i // ACK + 1
                if not self.wait_count(base, want, 30):
                    return False
        self.send(b'\x03')
        return True

    def wait_after(self, base, pat, tmo):
        end = time.time() + tmo
        while not re.search(pat, self.buf[base:]):
            if re.search(rb'^KTRAP |TRAP halted', self.buf[base:], re.M) or time.time() > end:
                return False
            r, _, _ = select.select([self.p.stdout], [], [], 0.2)
            if r:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d:
                    return False
                self.buf += d
        return True

    def wait_count(self, base, n, tmo):
        end = time.time() + tmo
        while self.buf.count(b'.', base) < n:
            if time.time() > end:
                return False
            r, _, _ = select.select([self.p.stdout], [], [], 0.2)
            if r:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d:
                    return False
                self.buf += d
        return True

    def close(self):
        self.p.kill()
        self.p.wait()


ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ARCH_DIR = {'x86-64': 'x86_64', 'arm64': 'arm64', 'm68k': 'm68k'}
INCLUDE = re.compile(rb'^[ \t]*#include[ \t]+"(/[^"]+)"[^\n]*$', re.M)


def inline_includes(arm, src, seen):
    """The prompt image has no file system, so `#include "/Kernel/X"` is replaced by the text of
    Kernel/X.HC (Arch/Target/ is this arm's Kernel/Arch/<dir>/, as host/lexer.c maps it): the guest
    then compiles the SAME source the host compiled into the case."""
    def one(m):
        rel = m.group(1).decode().lstrip('/').replace('Arch/Target/', 'Arch/%s/' % ARCH_DIR[arm])
        f = os.path.join(ROOT, rel)
        if not os.path.splitext(f)[1]:
            f += '.HC'
        if f in seen:
            return b''
        seen.append(f)
        return inline_includes(arm, open(f, 'rb').read(), seen) + b'\n'
    return INCLUDE.sub(one, src)


def run_case(arm, elf, path, expect, extern_protos, logdir):
    name = os.path.basename(path)[:-3]
    src = open(path, 'rb').read()
    notes = []
    seen = []
    src = inline_includes(arm, src, seen)
    if seen:
        notes.append('inlined=' + '+'.join(os.path.basename(f)[:-3] for f in seen))
    if extern_protos:
        txt = src.decode('latin1')
        n = len(PROTO.findall(txt))
        if n:
            txt = PROTO.sub(r'extern \1', txt)
            notes.append('extern-protos=%d' % n)
        src = txt.encode('latin1')
    g = Guest(arm, elf)
    try:
        if not g.wait(re.compile(rb'HolyC prompt:.*\n> '), 60):
            return name, 'NOANSWER', 'no prompt'
        mark = len(g.buf)
        if not g.send_block(src):
            return name, 'TRANSFER', 'the guest stopped acking at byte %d' % (
                16 * g.buf.count(b'.', mark))
        if not g.wait(re.compile(rb'block n=\d+ sum=\d+\r?\n'), 60):
            return name, 'NOANSWER', 'no block line'
        m = re.search(rb'block n=(\d+) sum=(\d+)', g.buf[mark:])
        if (int(m.group(1)), int(m.group(2))) != (len(src), sum(src)):
            return name, 'TRANSFER', 'guest n=%s sum=%s, sent n=%d sum=%d' % (
                m.group(1).decode(), m.group(2).decode(), len(src), sum(src))
        g.wait(PROMPT, 120)
        mark2 = len(g.buf)
        g.send(b'Print("K6 %X\\n",main);\r')
        # The buffer already ENDS with the last "> ", so a bare PROMPT wait returns at once; and
        # a partial "K6 11223344556" must never be read as the answer. Wait for a prompt that
        # arrived AFTER the send: the K6 line, if any, is complete before it.
        g.wait_after(mark2, rb'\n> ', 60)
    finally:
        g.close()
        if logdir:
            open(os.path.join(logdir, '%s.%s.log' % (name, arm)), 'wb').write(g.buf)
    out = g.buf[mark:].replace(b'\r', b'').decode('latin1')
    note = (' [' + ','.join(notes) + ']') if notes else ''
    k6 = re.search(r'^K6 ([0-9A-Fa-f]+)$', out, re.M)
    ref = re.search(r'BackStk \S+: no lowering for IC (\S+) \(([^)]*)\)', out)
    # The BLOCK's own output (before the typed K6 line) must be clean: a compile error part way
    # down the file can leave an earlier main() defined, and its answer would then be judged.
    blk = out.split('Print("K6 %X', 1)[0]
    berr = re.search(r'ERROR:\S*\s*(.{0,80})|Except:(\S+)', blk.replace('\n', ' '))
    if k6 and not ref and not berr:
        got = int(k6.group(1), 16)
        if expect is None:
            return name, 'NOEXPECT', '%X%s' % (got, note)
        if got == expect:
            return name, 'AGREE', '%X%s' % (got, note)
        return name, 'DISAGREE', 'guest %X host %X%s' % (got, expect, note)
    if ref:
        return name, 'REFUSED', '%s (%s)%s' % (ref.group(1), ref.group(2), note)
    if re.search(r'^KTRAP |TRAP halted|\*\*\* fault in that line', out, re.M):
        f = re.search(r'(cause=\S+ pc=\S+ addr=\S+|KTRAP [^\n]*)', out)
        return name, 'FAULT', (f.group(1) if f else 'fault') + note
    e = re.search(r'ERROR:\S*\s*(.{0,80})', out.replace('\n', ' '))
    if e:
        return name, 'FRONTEND', re.sub(r'\$[^$]*\$', '', e.group(1)).strip() + note
    return name, 'NOANSWER', 'no K6 line' + note


def main():
    a = sys.argv[1:]
    expect_file, extern_protos, logdir = None, False, None
    pos = []
    i = 0
    while i < len(a):
        if a[i] == '--expect':
            expect_file = a[i + 1]
            i += 2
        elif a[i] == '--extern-protos':
            extern_protos = True
            i += 1
        elif a[i] == '--log':
            logdir = a[i + 1]
            i += 2
        else:
            pos.append(a[i])
            i += 1
    if len(pos) < 3 or pos[0] not in QARGS:
        sys.exit(__doc__)
    arm, elf, cases = pos[0], pos[1], pos[2:]
    exp = {}
    if expect_file:
        for ln in open(expect_file):
            f = ln.split()
            if len(f) == 2 and not ln.startswith('#'):
                exp[f[0]] = int(f[1], 16)
    if logdir:
        os.makedirs(logdir, exist_ok=True)
    tally = {}
    for c in cases:
        name = os.path.basename(c)[:-3]
        n, cls, det = run_case(arm, elf, c, exp.get(name), extern_protos, logdir)
        tally[cls] = tally.get(cls, 0) + 1
        print('%-16s %-9s %s' % (n, cls, det), flush=True)
    print('k6 %s: %d cases: %s' % (arm, len(cases),
                                    ' '.join('%s=%d' % kv for kv in sorted(tally.items()))))


if __name__ == '__main__':
    main()
