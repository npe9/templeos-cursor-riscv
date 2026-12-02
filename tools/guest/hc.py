#!/usr/bin/env python3
"""hc.py -- drive a booted TempleOS/HolyC guest one command at a time, over its UART.

The smokes pipe a FIXED script into QEMU and grep the transcript. That cannot hold a
conversation: a person (or an agent) debugging wants to type a line, read the answer, and
decide the next line. This keeps the guest running between commands and makes each command a
request/response.

Transports
  QEMU   `start` launches qemu-system-<arch> detached, its serial on a unix socket (a
         chardev with a LOGFILE, so boot output that arrives before any client connects is
         kept). `-gdb tcp::PORT` is on by default, so `gdb` can attach to the same machine.
  board  `attach --uart /dev/cu.usbserial-X` records a serial device (termios raw, 115200
         by default) instead; no process is started. JTAG/DMI work stays in tools/unmatched/.

Commands (a session lives in a directory, default build/hc-session, or --dir / $HC_SESSION)
  start [--elf E] [--arch riscv64] [--machine virt] [--mem 128M] [--gdb-port 1234] [--extra "..."]
  attach --uart DEV [--baud 115200]
  status                       is it alive; where is the log
  wait [--timeout S]           until the first prompt (boot finished)
  send 'LINE' [...]            type each line (paced), print what it printed, stop at the prompt
  key 'K'                      raw keys, no CR (e.g. '\\x03' for ^C, Esc for an editor)
  log [--tail N]               the whole serial log (boot banner included)
  gdb 'CMD' [...]              batch gdb against the QEMU gdb stub (machine level, not GdbStub)
  monitor 'CMD'                one QEMU monitor (HMP) command, e.g. 'info registers'
  sym ADDR|NAME [...]          name a code address (image map + link base), or locate a name
  stop                         kill QEMU and forget the session

Output of `send` has \\r stripped. A fault or breakpoint inside a line is part of that line's
answer: the trap debugger prints the frozen state and, with no key, returns to the prompt after
2 s (`send --dbg g|p` answers it instead). Exit status: 0 the prompt came back; 3 timeout (hung,
or still running -- read `log`); 2 usage/transport.

Why the pacing: the REPL line editor drops characters on unpaced input (see
tests/scripts/run_kernel_repl_exepubs_smoke.sh), so bytes go out one at a time.
"""
import argparse, json, os, re, signal, socket, subprocess, sys, termios, time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# every escape the REPL's panes use: CSI (cursor, colour, DECSTBM), OSC, and two-byte ESC 7 / ESC 8
ANSI = re.compile(r'\x1b(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[@-Z\\-_0-9=>])')


def sdir(a):
    d = a.dir or os.environ.get('HC_SESSION') or os.path.join(ROOT, 'build', 'hc-session')
    os.makedirs(d, exist_ok=True)
    return d


def load(d):
    p = os.path.join(d, 'session.json')
    if not os.path.exists(p):
        sys.exit('hc: no session in %s -- run `hc.py start` or `hc.py attach` first' % d)
    return json.load(open(p))


def save(d, s):
    json.dump(s, open(os.path.join(d, 'session.json'), 'w'), indent=1)


def alive(s):
    if s['kind'] != 'qemu':
        return os.path.exists(s['uart'])
    try:
        os.kill(int(open(s['pidfile']).read()), 0)
        return True
    except Exception:
        return False


class Uart:
    """One connection to the guest console: a unix socket (QEMU) or a tty (board)."""

    def __init__(self, s):
        self.s = s
        if s['kind'] == 'qemu':
            self.sock = socket.socket(socket.AF_UNIX)
            self.sock.connect(s['sock'])
            self.sock.setblocking(False)
            self.fd = None
        else:
            self.sock = None
            self.fd = os.open(s['uart'], os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
            t = termios.tcgetattr(self.fd)
            t[0] = t[1] = t[3] = 0
            t[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
            sp = getattr(termios, 'B%d' % s['baud'])
            t[4] = t[5] = sp
            termios.tcsetattr(self.fd, termios.TCSANOW, t)

    def write(self, b):
        if self.sock:
            self.sock.sendall(b)
        else:
            os.write(self.fd, b)

    def read(self):
        try:
            return self.sock.recv(65536) if self.sock else os.read(self.fd, 65536)
        except (BlockingIOError, InterruptedError):
            return b''

    def until(self, timeout, done):
        buf, end = b'', time.time() + timeout
        while time.time() < end:
            d = self.read()
            if d:
                buf += d
                if done(buf):
                    return buf, True
            else:
                time.sleep(0.02)
        return buf, False

    def close(self):
        if self.sock:
            self.sock.close()
        else:
            os.close(self.fd)


PROMPT_LINES = ('>', '...', 'crash>')   # what the last line is when the guest waits for input


DBG = '[dbg] g=go'   # the fault/breakpoint debugger waiting for ONE key: g p r q


def in_dbg(buf):
    t = clean(buf)
    i = t.rfind(DBG)
    return i >= 0 and t.find('\n>', i) < 0


def at_prompt(buf):
    # tested on the text with escapes removed: at boot the prompt follows the panes' cursor
    # moves, not a newline
    t = clean(buf)
    return t.split('\n')[-1].strip() in PROMPT_LINES


# Cursor moves start a new row of text: CUP (ESC[r;cH) lays the panes out, and ESC 8 (restore cursor)
# jumps back to the prompt's row after a repaint, so the prompt is NOT preceded by a newline.
CUP = re.compile(r'\x1b\[[0-9;]*[Hf]|\x1b8')


def clean(b):
    # a cursor-position escape starts a new screen row: the panes are laid out with them, and
    # dropping them would glue every row of a register dump into one line
    t = CUP.sub('\n', b.replace(b'\r', b'').decode('latin-1'))
    t = ANSI.sub('', t)
    return '\n'.join(l.rstrip() for l in t.split('\n'))


def cmd_start(a):
    d = sdir(a)
    p = os.path.join(d, 'session.json')
    if os.path.exists(p) and alive(json.load(open(p))):
        sys.exit('hc: a session is already running in %s (hc.py stop first)' % d)
    elf = os.path.abspath(a.elf)
    if not os.path.exists(elf):
        sys.exit('hc: no image %s (make hc-repl / make repl-cmp)' % elf)
    s = dict(kind='qemu', elf=elf, sock=os.path.join(d, 'uart.sock'), log=os.path.join(d, 'uart.log'),
             mon=os.path.join(d, 'mon.sock'), pidfile=os.path.join(d, 'qemu.pid'), gdb_port=a.gdb_port,
             arch=a.arch, started=time.time())
    for f in (s['sock'], s['mon'], s['log'], s['pidfile']):
        if os.path.exists(f):
            os.unlink(f)
    # -bios none is a RISC-V form: x86 q35 (SeaBIOS) and the other arms refuse it.
    bios = ['-bios', 'none'] if a.arch.startswith('riscv') else []
    argv = ['qemu-system-' + a.arch, '-M', a.machine, '-m', a.mem] + bios + ['-kernel', elf,
            '-display', 'none',
            '-chardev', 'socket,id=s0,path=%s,server=on,wait=off,logfile=%s' % (s['sock'], s['log']),
            '-serial', 'chardev:s0',
            '-monitor', 'unix:%s,server=on,wait=off' % s['mon'],
            '-daemonize', '-pidfile', s['pidfile']]
    if a.gdb_port:
        argv += ['-gdb', 'tcp::%d' % a.gdb_port]
    argv += a.extra.split() if a.extra else []
    r = subprocess.run(argv, capture_output=True, text=True)
    if r.returncode:
        sys.exit('hc: qemu failed: ' + r.stderr.strip())
    save(d, s)
    print('hc: started %s (pid %s), log %s%s' % (os.path.relpath(elf, ROOT), open(s['pidfile']).read().strip(),
          s['log'], ', gdb :%d' % a.gdb_port if a.gdb_port else ''))
    if not a.no_wait:
        return cmd_wait(a)
    return 0


def cmd_attach(a):
    d = sdir(a)
    save(d, dict(kind='uart', uart=a.uart, baud=a.baud, log=os.path.join(d, 'uart.log')))
    print('hc: attached to %s at %d baud' % (a.uart, a.baud))
    return 0


def cmd_wait(a):
    s = load(sdir(a))
    end = time.time() + a.timeout
    while time.time() < end:
        if s['kind'] == 'qemu':
            t = open(s['log'], 'rb').read() if os.path.exists(s['log']) else b''
            if at_prompt(t):
                print('hc: guest is at its prompt (%.1fs after start)' % (time.time() - s['started']))
                return 0
            if not alive(s):
                print('hc: QEMU exited during boot; log tail:\n' + clean(t[-2000:]), file=sys.stderr)
                return 2
        else:
            u = Uart(s)
            u.write(b'\r')
            buf, ok = u.until(3, at_prompt)
            u.close()
            if ok:
                print('hc: guest is at its prompt')
                return 0
        time.sleep(0.5)
    print('hc: no prompt after %ds; log tail:\n%s' % (a.timeout, clean(open(s['log'], 'rb').read()[-1500:])
          if os.path.exists(s['log']) else ''), file=sys.stderr)
    return 3


def cmd_send(a):
    s = load(sdir(a))
    if not alive(s):
        sys.exit('hc: the guest is not running (hc.py status)')
    u = Uart(s)
    u.read()
    rc = 0
    for line in a.lines:
        data = line.encode('latin-1') + b'\r'
        for ch in data:
            u.write(bytes([ch]))
            time.sleep(a.pace)
        # A fault or breakpoint runs the trap-time debugger (Kernel/RVDbgView.HC DbgTrapHook): it
        # paints the frozen state, then polls the UART for DBGV_WAIT_SEC (2 s) for g/p/r. No key
        # means "[dbg] nobody there" and the REPL's recovery prints "fault in that line" and
        # returns to the prompt -- so by default we simply keep waiting for that prompt.
        dbg = False
        buf, ok = u.until(a.timeout, lambda b: at_prompt(b) or in_dbg(b))
        if ok and in_dbg(buf) and not at_prompt(buf):
            dbg = True
            if a.dbg:
                u.write(a.dbg.encode())   # inside the 2 s window
            more, ok = u.until(a.timeout, at_prompt)
            buf += more
        if s['kind'] == 'uart':
            open(s['log'], 'ab').write(buf)
        out = clean(buf)
        # drop the echoed command and the trailing prompt; keep everything the guest said
        lines = out.split('\n')
        if lines and lines[0].strip() == line.strip():
            lines = lines[1:]
        if ok and lines and lines[-1].strip() in PROMPT_LINES:
            tail = lines.pop().strip()
            if tail != '>':
                print('[hc: guest now at %r prompt]' % tail.strip(), file=sys.stderr)
        sys.stdout.write('\n'.join(lines).rstrip('\n') + '\n' if lines else '')
        if dbg:
            print('[hc: the trap debugger ran (fault or breakpoint)%s; the frozen registers stay readable '
                  'as _PC, _A0.., Dr]' % (' and got key %r' % a.dbg if a.dbg else
                                         ', no key sent, so it returned to the prompt after its 2 s wait'),
                  file=sys.stderr)
        if not ok:
            print('[hc: no prompt within %ss -- hung, breakpoint, or still running; see `hc.py log`]'
                  % a.timeout, file=sys.stderr)
            rc = 3
            break
    u.close()
    return rc


def cmd_key(a):
    """Raw keystrokes, no CR: the debugger's single-key commands, ^C (\\x03), Esc."""
    s = load(sdir(a))
    u = Uart(s)
    u.read()
    u.write(a.keys.encode('latin-1').decode('unicode_escape').encode('latin-1'))
    buf, ok = u.until(a.timeout, lambda b: at_prompt(b) or in_dbg(b))
    u.close()
    sys.stdout.write(clean(buf).rstrip() + '\n')
    return 0 if ok else 3


def cmd_log(a):
    s = load(sdir(a))
    t = clean(open(s['log'], 'rb').read()) if os.path.exists(s['log']) else ''
    if a.tail:
        t = '\n'.join(t.split('\n')[-a.tail:])
    print(t)
    return 0


def cmd_status(a):
    d = sdir(a)
    s = load(d)
    print('hc: %s %s, %s, log %s' % (s['kind'], s.get('elf') or s.get('uart'),
          'ALIVE' if alive(s) else 'NOT RUNNING', s['log']))
    return 0 if alive(s) else 1


def cmd_monitor(a):
    s = load(sdir(a))
    if s['kind'] != 'qemu':
        sys.exit('hc: monitor needs a QEMU session')
    m = socket.socket(socket.AF_UNIX)
    m.connect(s['mon'])
    m.settimeout(2)
    time.sleep(0.2)
    try:
        m.recv(65536)
    except socket.timeout:
        pass
    m.sendall((' '.join(a.cmd) + '\n').encode())
    out, end = b'', time.time() + 5
    while time.time() < end:
        try:
            d = m.recv(65536)
            if not d:
                break
            out += d
            if out.rstrip().endswith(b'(qemu)'):
                break
        except socket.timeout:
            break
    m.close()
    lines = clean(out).split('\n')[1:]
    print('\n'.join(l for l in lines if not l.startswith('(qemu)')).rstrip())
    return 0


def cmd_gdb(a):
    s = load(sdir(a))
    if s['kind'] != 'qemu' or not s.get('gdb_port'):
        sys.exit('hc: gdb needs a QEMU session started with a gdb port')
    gdb = {'riscv64': 'riscv64-elf-gdb', 'riscv32': 'riscv64-elf-gdb', 'aarch64': 'aarch64-elf-gdb',
           'arm': 'arm-none-eabi-gdb', 'x86_64': 'x86_64-elf-gdb', 'm68k': 'm68k-elf-gdb'}[s['arch']]
    argv = [gdb, '-q', '-batch', '-nx', s['elf'], '-ex', 'target remote :%d' % s['gdb_port']]
    for c in a.cmd:
        argv += ['-ex', c]
    # detach, never kill: the guest keeps running for the next `send`
    argv += ['-ex', 'detach']
    r = subprocess.run(argv, capture_output=True, text=True, timeout=60)
    sys.stdout.write(r.stdout)
    sys.stderr.write('\n'.join(l for l in r.stderr.split('\n') if 'warning' not in l.lower()))
    return r.returncode


def symbols(s, mapfile):
    """(sorted [(addr, name)], how) from the image's blob map plus where the blob is linked."""
    elf = s.get('elf')
    mapfile = mapfile or (os.path.splitext(elf)[0] + '.map' if elf else None)
    if not mapfile or not os.path.exists(mapfile):
        sys.exit('hc: no map %s -- rebuild the image (the REPL smoke installs build/repl-cmp.map)' % mapfile)
    if elf and os.path.getmtime(mapfile) + 120 < os.path.getmtime(elf):
        print('hc: WARNING %s is older than %s -- names may be wrong' % (mapfile, elf), file=sys.stderr)
    base = 0
    nm = ''
    for tool in ('riscv64-unknown-elf-nm', 'riscv64-elf-nm', 'nm'):   # any nm reads the ELF symbol table
        try:
            nm = subprocess.run([tool, elf], capture_output=True, text=True).stdout if elf else ''
            break
        except FileNotFoundError:
            continue
    m = re.search(r'^([0-9a-f]+) \S _binary_blob_bin_start$', nm, re.M)
    if m:
        base = int(m.group(1), 16)
    syms = []
    for ln in open(mapfile, encoding='latin-1'):
        f = ln.split()
        if len(f) == 2 and re.match(r'^[0-9A-Fa-f]+$', f[0]) and not f[1].startswith('__imp_'):
            syms.append((base + int(f[0], 16), f[1]))
    return sorted(syms), base


def cmd_sym(a):
    s = load(sdir(a))
    syms, base = symbols(s, a.map)
    rc = 0
    for x in a.addrs:
        if not re.match(r'^(0x)?[0-9A-Fa-f]+$', x):
            hits = [(ad, n) for ad, n in syms if n == x]
            print('%s = %s' % (x, ', '.join('0x%X' % ad for ad, _ in hits) or 'NOT IN MAP'))
            rc |= 0 if hits else 1
            continue
        v = int(x, 16)
        best = None
        for ad, n in syms:
            if ad <= v:
                best = (ad, n)
            else:
                break
        if best and v - best[0] < 0x100000:
            print('0x%X = %s+0x%X' % (v, best[1], v - best[0]))
        else:
            print('0x%X = (outside the blob, base 0x%X; a heap/JIT address -- ask the guest: FnAddr / U)' % (v, base))
            rc = 1
    return rc


def cmd_stop(a):
    d = sdir(a)
    s = load(d)
    if s['kind'] == 'qemu' and alive(s):
        os.kill(int(open(s['pidfile']).read()), signal.SIGTERM)
        print('hc: stopped')
    os.unlink(os.path.join(d, 'session.json'))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--dir')
    sp = ap.add_subparsers(dest='cmd', required=True)
    p = sp.add_parser('start')
    p.add_argument('--elf', default=os.path.join(ROOT, 'build', 'repl-cmp.elf'))
    p.add_argument('--arch', default='riscv64')
    p.add_argument('--machine', default='virt')
    p.add_argument('--mem', default='128M')
    p.add_argument('--gdb-port', type=int, default=1234)
    p.add_argument('--extra', default='')
    p.add_argument('--no-wait', action='store_true')
    p.add_argument('--timeout', type=int, default=90)
    p.set_defaults(fn=cmd_start)
    p = sp.add_parser('attach')
    p.add_argument('--uart', required=True)
    p.add_argument('--baud', type=int, default=115200)
    p.set_defaults(fn=cmd_attach)
    p = sp.add_parser('wait')
    p.add_argument('--timeout', type=int, default=90)
    p.set_defaults(fn=cmd_wait)
    p = sp.add_parser('send')
    p.add_argument('lines', nargs='+')
    p.add_argument('--timeout', type=float, default=30)
    p.add_argument('--pace', type=float, default=0.01)
    p.add_argument('--dbg', choices=['g', 'p', 'q'], help='answer the trap debugger: g = continue past the '
                   'faulting instruction, p = continue at _PC, q = back to the prompt now. Default: no key '
                   '(back to the prompt after its 2 s wait).')
    p.set_defaults(fn=cmd_send)
    p = sp.add_parser('key')
    p.add_argument('keys')
    p.add_argument('--timeout', type=float, default=15)
    p.set_defaults(fn=cmd_key)
    p = sp.add_parser('log')
    p.add_argument('--tail', type=int)
    p.set_defaults(fn=cmd_log)
    sp.add_parser('status').set_defaults(fn=cmd_status)
    p = sp.add_parser('monitor')
    p.add_argument('cmd', nargs='+')
    p.set_defaults(fn=cmd_monitor)
    p = sp.add_parser('gdb')
    p.add_argument('cmd', nargs='*')
    p.set_defaults(fn=cmd_gdb)
    p = sp.add_parser('sym')
    p.add_argument('addrs', nargs='+')
    p.add_argument('--map')
    p.set_defaults(fn=cmd_sym)
    sp.add_parser('stop').set_defaults(fn=cmd_stop)
    a = ap.parse_args()
    return a.fn(a)


if __name__ == '__main__':
    sys.exit(main())
