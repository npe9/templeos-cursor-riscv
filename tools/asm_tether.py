#!/usr/bin/env python3
"""asm_tether.py -- the tethered asm REPL (docs/SELF_HOST_PER_ISA.md section 9, T3).

A small stub (tests/tether/tether_<isa>.S) runs on the port, linked as the blob of that arm's
exec harness so it inherits the harness's boot. The HOST does everything else: it assembles each
line with `holyc-riscv --asm <isa>` (the T2 assembler, whose every encoder is checked against
GNU `as`), sends the bytes over the UART, and prints which registers the line changed.

    tools/asm_tether.py arm64                 interactive: type a line, see the registers it changed
    tools/asm_tether.py arm64 --script FILE   run a scripted session and check its expectations
    tools/asm_tether.py arm64 --script FILE --control
                                              the same, with the stub built to DROP one register on
                                              store (CONTROL_SKIP_STORE); the script must go red

A script line is `<asm>  => <expect>`. <expect> is `none`, `FAULT`, or `reg=hex, reg=hex`: the
EXACT set of registers the line changes, with their new values. A changed register the line does
not list is a failure, so `none` asserts something. `//` starts a comment, and so does `#` at the
start of a line (not elsewhere: `#5` is an immediate).

The register names come from the stub's own REGS line, so the stub is the only list.

A value may name a register's value at boot instead of a number: `sp=@sp-10` is 0x10 below where
sp started. Only the base is symbolic, the offset is exact; it lets one script hold for the stub
and for the native stepper, whose stack is wherever the kernel image put it.

    tools/asm_tether.py arm64 --native ELF --script FILE [--control]
                                              T4: the same session NATIVELY. ELF is the arm's
                                              prompt image (run_kernel_smoke.sh --repl builds it);
                                              each line goes to the GUEST assembler through
                                              AsmStkStep (Compiler/StkAsmStep.HC), and --control
                                              boots it with AsmStkBoot(1), which drops one register
                                              on store
"""
import os
import re
import select
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOLYC = os.path.join(ROOT, 'holyc-riscv')

# isa: (tool prefix, harness dir, harness file, link script, blob address, objcopy BFD, extra gcc
#       flags for the stub, qemu argv)
ARMS = {
    'arm64': ('aarch64-elf-', 'tests/arm64/harness', 'exec_arm64.S', 'link_exec_arm64.ld',
              0x40800000, 'elf64-littleaarch64', [], ['qemu-system-aarch64', '-M', 'virt', '-cpu', 'cortex-a57']),
    'arm32': ('arm-none-eabi-', 'tests/arm32/harness', 'exec_arm32.S', 'link_exec_arm32.ld',
              0x40800000, 'elf32-littlearm', [], ['qemu-system-arm', '-M', 'virt', '-cpu', 'cortex-a15']),
    'm68k': ('m68k-elf-', 'tests/m68k/harness', 'exec_m68k.S', 'link_exec_m68k.ld',
             0x00080000, 'elf32-m68k', ['-m68040'], ['qemu-system-m68k', '-M', 'virt', '-cpu', 'm68040']),
    'x86-64': ('x86_64-elf-', 'tests/x86/harness', 'exec_x86_64.S', 'link_exec_x86_64.ld',
               0x00800000, 'elf32-i386', [], ['qemu-system-x86_64', '-M', 'q35', '-cpu', 'max', '-m', '256',
                                              '-display', 'none']),
}
STUB = {'arm64': 'tether_arm64.S', 'arm32': 'tether_arm32.S', 'm68k': 'tether_m68k.S', 'x86-64': 'tether_x86_64.S'}
STEP_TIMEOUT = 5.0
BOOT_TIMEOUT = 20.0


class TetherError(Exception):
    pass


def sh(argv, cwd):
    r = subprocess.run(argv, cwd=cwd, capture_output=True, text=True)
    if r.returncode:
        raise TetherError('%s failed: %s' % (' '.join(argv[:2]), (r.stderr or r.stdout).strip()[:400]))


def build(isa, out, control=False):
    """Stub -> flat blob at the harness's blob address -> linked into the harness. Returns the ELF."""
    pfx, hdir, hfile, ld, addr, bfd, sflags, _ = ARMS[isa]
    os.makedirs(out, exist_ok=True)
    m32 = ['-m32'] if isa == 'x86-64' else []
    sh([pfx + 'gcc'] + m32 + ['-ffreestanding', '-nostdlib', '-c', os.path.join(ROOT, hdir, hfile), '-o', 'harness.o'], out)
    sh([pfx + 'gcc'] + sflags + (['-DCONTROL_SKIP_STORE'] if control else []) +
       ['-ffreestanding', '-nostdlib', '-c', os.path.join(ROOT, 'tests', 'tether', STUB[isa]), '-o', 'stub.o'], out)
    # The stub jumps to its code buffer through the symbol `tether_code`, which ld defines from the
    # stub's own `.set CODE, ...` line: GNU as will not branch to an absolute in the same file.
    src = open(os.path.join(ROOT, 'tests', 'tether', STUB[isa]), encoding='utf-8').read()
    m = re.search(r'^\s*\.set\s+CODE,\s*(0x[0-9a-fA-F]+)', src, re.M)
    if not m:
        raise TetherError('%s has no `.set CODE, 0x...` line' % STUB[isa])
    sh([pfx + 'ld', '-Ttext=0x%x' % addr, '-e', '0x%x' % addr, '--defsym', 'tether_code=' + m.group(1),
        '--no-warn-mismatch', '--no-warn-rwx-segments', '-o', 'stub.elf', 'stub.o'], out)
    sh([pfx + 'objcopy', '-O', 'binary', 'stub.elf', 'blob.bin'], out)
    sh([pfx + 'objcopy', '-I', 'binary', '-O', bfd, 'blob.bin', 'blob_in.o'], out)
    elf = isa + '.elf'
    if isa == 'x86-64':
        sh([pfx + 'ld', '-m', 'elf_i386', '-T', os.path.join(ROOT, hdir, ld), '-nostdlib', '-o', elf,
            'harness.o', 'blob_in.o'], out)
    else:
        sh([pfx + 'ld', '-T', os.path.join(ROOT, hdir, ld), '-nostdlib', '--no-warn-mismatch',
            '--no-warn-rwx-segments', '-o', elf, 'harness.o', 'blob_in.o'], out)
    return os.path.join(out, elf)


def assemble(isa, line):
    """One REPL line -> bytes, through the T2 host assembler. Raises with the assembler's reason."""
    r = subprocess.run([HOLYC, '--asm', isa], input=line + '\n', capture_output=True, text=True)
    out = r.stdout.split('\n')[0]
    if r.returncode or out.startswith('ERR') or '\t' not in out:
        raise TetherError((out.split('\t')[0] if out else r.stderr.strip()) or 'the assembler printed nothing')
    return out.split('\t')[0]


class Tether:
    def __init__(self, isa, elf):
        self.isa = isa
        self.p = subprocess.Popen(ARMS[isa][7] + ['-nographic', '-kernel', elf], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.buf = b''
        try:
            # Not line-anchored: SeaBIOS leaves the cursor mid-line before the stub's first byte.
            self.read_until(rb'TETHER \S+\r?\n', BOOT_TIMEOUT, 'boot banner')
            m = self.read_until(rb'REGS ([^\r\n]*)\r?\n', BOOT_TIMEOUT, 'REGS line')
            self.names = m.group(1).decode().split()
            self.regs = self.read_state()
            if len(self.regs) != len(self.names):
                raise TetherError('the stub names %d registers and prints %d' % (len(self.names), len(self.regs)))
        except BaseException:
            self.close()      # a QEMU left running would spin on its UART forever
            raise

    def read_until(self, pat, timeout, what):
        end = time.time() + timeout
        while True:
            m = re.search(pat, self.buf)
            if m:
                self.buf = self.buf[m.end():]
                return m
            left = end - time.time()
            if left <= 0 or self.p.poll() is not None:
                raise TetherError('HANG: no %s within %.0fs (the stub printed %r)' % (what, timeout, self.buf[-200:]))
            r, _, _ = select.select([self.p.stdout], [], [], min(left, 0.2))
            if r:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d and self.p.poll() is not None:
                    continue
                self.buf += d

    def read_state(self):
        m = self.read_until(rb'S((?: [0-9a-f]+)+)\r?\n', STEP_TIMEOUT, 'state line')
        return [int(x, 16) for x in m.group(1).split()]

    def step(self, hexbytes):
        """Run one line. Returns (fault or None, {name: (old, new)})."""
        self.p.stdin.write(b'E' + hexbytes.encode() + b'\n')
        self.p.stdin.flush()
        fault = None
        # Either "F ...\nS ...\n" or "S ...\n"; read the next S line and look for an F before it.
        m = self.read_until(rb'(F ([0-9a-f]+) ([0-9a-f]+)\r?\n)?S((?: [0-9a-f]+)+)\r?\n', STEP_TIMEOUT,
                            'reply to the line')
        if m.group(1):
            fault = (int(m.group(2), 16), int(m.group(3), 16))
        new = [int(x, 16) for x in m.group(4).split()]
        diff = {self.names[i]: (o, n) for i, (o, n) in enumerate(zip(self.regs, new)) if o != n}
        self.regs = new
        return fault, diff

    def close(self):
        self.p.kill()
        self.p.wait()


# qemu argv for the arm's PROMPT image (tests/scripts/run_kernel_smoke.sh QARGS)
NATIVE_QEMU = {
    'arm64': ['qemu-system-aarch64', '-M', 'virt', '-cpu', 'cortex-a57', '-m', '512M', '-nographic'],
    'x86-64': ['qemu-system-x86_64', '-M', 'q35', '-cpu', 'max', '-m', '512', '-nographic', '-serial',
               'mon:stdio', '-display', 'none'],
    'm68k': ['qemu-system-m68k', '-M', 'virt', '-cpu', 'm68040', '-m', '512M', '-nographic'],
}
NATIVE_BOOT_TIMEOUT = 240.0
NATIVE_STEP_TIMEOUT = 60.0     # a step compiles a ~100-line asm block on an emulated core


class Native(Tether):
    """T4: the same protocol, from the GUEST's stepper at its HolyC prompt. Each line is typed as
    AsmStkStep("<line>"); the guest assembles it, runs it and prints the S (and F) lines."""

    def __init__(self, isa, elf, control=False):
        self.isa = isa
        self.p = subprocess.Popen(NATIVE_QEMU[isa] + ['-kernel', elf], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.buf = b''
        try:
            self.read_until(rb'HolyC prompt:[^\n]*\n', NATIVE_BOOT_TIMEOUT, 'prompt banner')
            self.read_until(rb'> ', NATIVE_BOOT_TIMEOUT, 'first prompt')
            self.send('AsmStkBoot(%d);' % (1 if control else 0))
            self.read_until(rb'TETHER \S+\r?\n', NATIVE_STEP_TIMEOUT, 'boot banner')
            m = self.read_until(rb'REGS ([^\r\n]*)\r?\n', NATIVE_STEP_TIMEOUT, 'REGS line')
            self.names = m.group(1).decode().split()
            self.regs = self.read_state()
            if len(self.regs) != len(self.names):
                raise TetherError('the stepper names %d registers and prints %d' % (len(self.names), len(self.regs)))
        except BaseException:
            self.close()
            raise

    def send(self, cmd):
        self.p.stdin.write(cmd.encode() + b'\r')
        self.p.stdin.flush()
        # skip the prompt's echo of the line, so nothing in it can be read as a reply
        self.read_until(re.escape(cmd.encode()) + rb'\r?\n', NATIVE_STEP_TIMEOUT, 'echo of the line')

    def read_state(self):
        m = self.read_until(rb'S((?: [0-9a-fA-F]+)+)\r?\n', NATIVE_STEP_TIMEOUT, 'state line')
        return [int(x, 16) for x in m.group(1).split()]

    def step(self, line):
        self.send('AsmStkStep("%s");' % line.replace('\\', '\\\\').replace('"', '\\"'))
        m = self.read_until(rb'(F ([0-9a-fA-F]+) ([0-9a-fA-F]+)\r?\n|A refused\r?\n)?S((?: [0-9a-fA-F]+)+)\r?\n',
                            NATIVE_STEP_TIMEOUT, 'reply to the line')
        new = [int(x, 16) for x in m.group(4).split()]
        diff = {self.names[i]: (o, n) for i, (o, n) in enumerate(zip(self.regs, new)) if o != n}
        self.regs = new
        if m.group(1) and m.group(1).startswith(b'A'):
            raise TetherError('the GUEST assembler refused the line (its message is in the guest log)')
        fault = (int(m.group(2), 16), int(m.group(3), 16)) if m.group(1) else None
        return fault, diff


def show(diff):
    return ', '.join('%s=%x' % (k, v[1]) for k, v in diff.items()) or 'none'


def parse_value(v, boot):
    """`hex`, or `@reg`, `@reg+hex`, `@reg-hex`: relative to that register's value at boot."""
    v = v.strip()
    m = re.fullmatch(r'@(\w+)(?:([+-])([0-9a-fA-F]+))?', v)
    if not m:
        return int(v, 16)
    if m.group(1) not in boot:
        raise ValueError('no register %s' % m.group(1))
    off = int(m.group(3), 16) if m.group(3) else 0
    return boot[m.group(1)] + (off if m.group(2) == '+' else -off)


def parse_expect(text, boot):
    text = text.strip()
    if text in ('none', 'FAULT'):
        return text
    out = {}
    for part in text.split(','):
        k, _, v = part.strip().partition('=')
        out[k.strip()] = parse_value(v, boot)
    return out


def run_script(isa, tether, path):
    bad, steps = [], 0
    boot = dict(zip(tether.names, tether.regs))
    for n, raw in enumerate(open(path, encoding='utf-8'), 1):
        line = raw.split('//', 1)[0].strip()     # `#` is an immediate on three of the arms
        if not line or line.startswith('#'):
            continue
        if '=>' not in line:
            bad.append('%s:%d: no `=> expectation`' % (path, n))
            continue
        asm, want = (s.strip() for s in line.split('=>', 1))
        try:
            want = parse_expect(want, boot)
        except ValueError:
            bad.append('%s:%d: cannot read the expectation %r' % (path, n, want))
            continue
        steps += 1
        try:
            fault, diff = tether.step(asm if isinstance(tether, Native) else assemble(isa, asm))
        except TetherError as e:
            bad.append('%s:%d: %s -- %s' % (os.path.basename(path), n, asm, e))
            if str(e).startswith('HANG'):
                break
            continue
        got = 'FAULT %x at +%x' % fault if fault else show(diff)
        print('  %-40s %s' % (asm, got))
        if want == 'FAULT':
            if not fault:
                bad.append('%s:%d: %s -- expected a FAULT, got %s' % (os.path.basename(path), n, asm, show(diff)))
            elif diff:
                bad.append('%s:%d: %s -- a fault changed the context: %s' % (os.path.basename(path), n, asm, show(diff)))
        elif fault:
            bad.append('%s:%d: %s -- FAULT %x at +%x, expected %s' % ((os.path.basename(path), n, asm) + fault +
                                                                      (raw.split('=>')[1].strip(),)))
        else:
            exp = {} if want == 'none' else want
            if {k: v[1] for k, v in diff.items()} != exp:
                bad.append('%s:%d: %s -- changed %s, expected %s' % (os.path.basename(path), n, asm, show(diff),
                                                                     show({k: (0, v) for k, v in exp.items()})))
    return bad, steps


def main(argv):
    args = [a for a in argv if not a.startswith('--')]
    if not args or args[0] not in ARMS:
        print('usage: asm_tether.py <%s> [--script FILE] [--control] [--out DIR]' % '|'.join(ARMS), file=sys.stderr)
        return 2
    isa = args[0]
    script = argv[argv.index('--script') + 1] if '--script' in argv else None
    out = argv[argv.index('--out') + 1] if '--out' in argv else os.path.join(ROOT, 'build', 'tether', isa)
    control = '--control' in argv
    native = argv[argv.index('--native') + 1] if '--native' in argv else None
    if native and isa not in NATIVE_QEMU:
        print('asm-tether %s: no native stepper on this arm' % isa, file=sys.stderr)
        return 2
    try:
        if native:
            t = Native(isa, native, control)
        else:
            elf = build(isa, out + ('-control' if control else ''), control)
            t = Tether(isa, elf)
    except (TetherError, OSError) as e:
        print('asm-tether %s: %s' % (isa, e), file=sys.stderr)
        return 1
    try:
        if script:
            bad, steps = run_script(isa, t, script)
            if not steps:
                bad.append('%s: the script has no steps -- it would pass on anything' % script)
            for b in bad:
                print('asm-tether %s: FAIL %s' % (isa, b), file=sys.stderr)
            if not bad:
                print('asm-tether %s: OK -- %d step(s), every changed register as the script states' % (isa, steps))
            return 1 if bad else 0
        print('asm-tether %s: %d registers (%s). Empty line or EOF quits.' % (isa, len(t.names), ' '.join(t.names)))
        for line in sys.stdin:
            line = line.strip()
            if not line:
                break
            try:
                fault, diff = t.step(line if native else assemble(isa, line))
            except TetherError as e:
                print('  ' + str(e))
                if str(e).startswith('HANG'):
                    return 1
                continue
            print('  ' + ('FAULT %x at +%x' % fault if fault else show(diff)))
        return 0
    finally:
        t.close()


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
