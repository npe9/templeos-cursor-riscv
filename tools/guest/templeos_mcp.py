#!/usr/bin/env python3
"""templeos_mcp.py -- MCP server (stdio, JSON-RPC 2.0) for TempleOS/HolyC work.

One server for both agent CLIs that read a project-root `.mcp.json`: Claude Code and omp
(oh-my-pi). It exposes the same operations as the CLI tools, so a person in a shell and an agent
in either harness drive the SAME guest session (default dir build/hc-session):

  guest_*  -> tools/guest/hc.py      boot/attach, send lines, keys, log, gdb, monitor, sym
  holyc_*  -> tools/guest/hcnav.py   def / refs / sig / where, plus holyc_check (compile errors)

Implementation rule: this file only translates. Every operation shells out to the CLI tool, so
there is one implementation of each, and `make guest-session-smoke` tests it.
No dependencies beyond Python 3.
"""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HC = [sys.executable, '-I', os.path.join(ROOT, 'tools', 'guest', 'hc.py')]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hcnav  # noqa: E402
NAV = [sys.executable, '-I', os.path.join(ROOT, 'tools', 'guest', 'hcnav.py')]
PROTO = '2025-06-18'


def S(desc, **props):
    req = [k for k, v in props.items() if not v.pop('optional', False)]
    return {'description': desc, 'inputSchema': {'type': 'object', 'properties': props, 'required': req}}


def string(d, optional=False):
    return {'type': 'string', 'description': d, 'optional': optional}


def number(d):
    return {'type': 'number', 'description': d, 'optional': True}


def strings(d, optional=False):
    return {'type': 'array', 'items': {'type': 'string'}, 'description': d, 'optional': optional}


SESSION = string('Session directory (default build/hc-session; shared with tools/guest/hc.py).', True)

TOOLS = {
    'guest_start': S('Boot a TempleOS/HolyC guest image under QEMU, detached, with its serial on a socket. '
                     'Returns at once; then call guest_wait (boot to the REPL prompt takes about a second on QEMU). '
                     'Default image build/repl-cmp.elf on riscv64 virt, gdb stub on :1234.',
                     elf=string('Image path (default build/repl-cmp.elf).', True),
                     machine=string('QEMU -M (default virt).', True), arch=string('qemu-system-<arch> (default riscv64).', True),
                     gdb_port=number('gdb stub port, 0 for none (default 1234).'),
                     extra=string('Extra QEMU arguments, space separated.', True), session=SESSION),
    'guest_attach': S('Use a real board\'s serial device instead of QEMU (no process is started).',
                      uart=string('Device, e.g. /dev/cu.usbserial-XXXX1.'), baud=number('Baud (default 115200).'), session=SESSION),
    'guest_wait': S('Wait until the guest shows its REPL prompt (boot finished).',
                    timeout=number('Seconds (default 240).'), session=SESSION),
    'guest_send': S('Type HolyC lines at the guest REPL, one at a time, and return what each printed. HolyC, not C: '
                    'casts are postfix (`I64 *p=0x10; *p;`), each line answers `ans=<decimal>`. A fault or breakpoint '
                    'is part of the answer: the trap debugger prints mcause/mepc/mtval, registers, disasm at _PC and '
                    'memory, then (no key) returns to the prompt after 2 s with "fault in that line"; _PC/_A0/Dr '
                    'read the frozen state afterwards. dbg="g" continues past the faulting instruction instead.',
                    lines=strings('Lines to type.'), timeout=number('Seconds per line (default 30).'),
                    dbg=string('"g" or "p" to answer the trap debugger (default: none).', True), session=SESSION),
    'guest_key': S('Send raw keys with no Enter, e.g. "\\\\x03" for ^C or Esc for an editor.',
                   keys=string('Keys.'), session=SESSION),
    'guest_log': S('The guest\'s whole serial log (boot output included), escapes removed.',
                   tail=number('Only the last N lines.'), session=SESSION),
    'guest_status': S('Is the guest session alive; which image; where its log is.', session=SESSION),
    'guest_stop': S('Stop the QEMU guest and forget the session.', session=SESSION),
    'guest_sym': S('Name code addresses (hex) from the image\'s blob map, or locate a function name. Functions '
                   'defined at the prompt are JIT code on the heap and are not in the map; use guest_send '
                   'FnAddr("Name"); for those.',
                   items=strings('Hex addresses and/or names.'), session=SESSION),
    'guest_gdb': S('Run gdb commands against the guest\'s QEMU gdb stub (same machine; gdb detaches after).',
                   commands=strings('gdb commands, e.g. ["info registers pc sp", "x/8i $pc"].'), session=SESSION),
    'guest_monitor': S('One QEMU monitor (HMP) command, e.g. "info registers".',
                       command=string('HMP command.'), session=SESSION),
    'holyc_def': S('Where a HolyC name is defined: function, asm label Name::, #define, class/union, global. '
                   'Several hits is normal: per-ISA bodies under Kernel/Arch/<isa>/, seeds and prototypes.',
                   name=string('Identifier.'), tos=string('"1" to include the stock ISO tree tos/.', True)),
    'holyc_refs': S('Every use of a HolyC name (word match); definition lines marked DEF.', name=string('Identifier.')),
    'holyc_sig': S('Signature of a HolyC function plus the doc comment above it.', name=string('Identifier.')),
    'holyc_where': S('Which function a source line is in (e.g. a compile error or fault location).',
                     location=string('PATH:LINE, repo-relative.')),
    'holyc_check': S('Compile one HolyC file with the host compiler and return its errors as file:line:col. '
                     'Limits: a call to an undefined function is NOT an error (it becomes an import), and the file '
                     'is compiled as a whole unit (its #includes resolve against the repo root).',
                     file=string('Path, repo-relative or absolute.'),
                     target=string('rv64, rv32, x86-64, arm64, arm32, m68k. Default: the file\'s Kernel/Arch/<isa> target, else rv64.', True)),
}


def run(argv, timeout=600, env=None):
    try:
        r = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, cwd=ROOT,
                           env=dict(os.environ, **(env or {})), errors='replace')
        out = (r.stdout + ('\n' + r.stderr if r.stderr.strip() else '')).strip()
        return out or '(no output)', r.returncode
    except subprocess.TimeoutExpired:
        return 'timed out after %ss' % timeout, 124


def hc(args, a, timeout=600):
    d = ['--dir', a['session']] if a.get('session') else []
    return run(HC + d + args, timeout)


def call(name, a):
    if name == 'guest_start':
        args = ['start', '--no-wait']
        for k, f in (('elf', '--elf'), ('machine', '--machine'), ('arch', '--arch'), ('extra', '--extra')):
            if a.get(k):
                args += [f, str(a[k])]
        if 'gdb_port' in a:
            args += ['--gdb-port', str(int(a['gdb_port']))]
        out, rc = hc(args, a)
        return out + ('\nNext: guest_wait.' if rc == 0 else ''), rc
    if name == 'guest_attach':
        return hc(['attach', '--uart', a['uart'], '--baud', str(int(a.get('baud', 115200)))], a)
    if name == 'guest_wait':
        t = int(a.get('timeout', 240))
        return hc(['wait', '--timeout', str(t)], a, t + 30)
    if name == 'guest_send':
        t = float(a.get('timeout', 30))
        d = ['--dbg', a['dbg']] if a.get('dbg') in ('g', 'p') else []
        return hc(['send', '--timeout', str(t)] + d + list(a['lines']), a, t * len(a['lines']) + 30)
    if name == 'guest_key':
        return hc(['key', a['keys']], a)
    if name == 'guest_log':
        return hc(['log'] + (['--tail', str(int(a['tail']))] if a.get('tail') else []), a)
    if name == 'guest_status':
        out, rc = hc(['status'], a)
        return out, 0
    if name == 'guest_stop':
        return hc(['stop'], a)
    if name == 'guest_sym':
        out, rc = hc(['sym'] + list(a['items']), a)
        return out, 0
    if name == 'guest_gdb':
        return hc(['gdb'] + list(a['commands']), a, 90)
    if name == 'guest_monitor':
        return hc(['monitor', a['command']], a)
    if name in ('holyc_def', 'holyc_refs', 'holyc_sig'):
        out, rc = run(NAV + [name[6:], a['name']] + (['--tos'] if a.get('tos') == '1' else []), 120)
        return out, 0
    if name == 'holyc_where':
        out, rc = run(NAV + ['file', a['location']], 60)
        return out, 0
    if name == 'holyc_check':
        f = a['file'] if os.path.isabs(a['file']) else os.path.join(ROOT, a['file'])
        tgt = a.get('target') or hcnav.file_target(f)
        out, rc = run([os.path.join(ROOT, 'holyc-riscv'), f, '--target', tgt, '-o', '/dev/null'],
                      600, env={'HOLYC_INCLUDE_ROOT': ROOT, 'HOLYC_ALL_ERRORS': '1', 'HOLYC_QUIET': '1'})
        errs = sorted(set(l for l in out.split('\n') if re.search(r':\d+:\d+: (error|warning)', l)))
        if rc == 0:
            return 'compiles clean (%s)' % tgt, 0
        return ('\n'.join(errs) or out) + '\n(%d distinct diagnostic line(s))' % len(errs), 0
    raise KeyError(name)


def reply(i, result=None, error=None):
    m = {'jsonrpc': '2.0', 'id': i}
    if error:
        m['error'] = error
    else:
        m['result'] = result
    sys.stdout.write(json.dumps(m) + '\n')
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        mid, meth, p = msg.get('id'), msg.get('method'), msg.get('params') or {}
        if mid is None:
            continue   # notifications (initialized, cancelled): nothing to answer
        if meth == 'initialize':
            reply(mid, {'protocolVersion': p.get('protocolVersion', PROTO), 'capabilities': {'tools': {}},
                        'serverInfo': {'name': 'templeos', 'version': '1.0.0'},
                        'instructions': 'TempleOS/HolyC port: drive a booted guest REPL over its UART (guest_*) '
                                        'and navigate HolyC source (holyc_*). Procedure and HolyC gotchas: '
                                        '.claude/skills/templeos/SKILL.md.'})
        elif meth == 'ping':
            reply(mid, {})
        elif meth == 'tools/list':
            reply(mid, {'tools': [dict(name=n, **t) for n, t in TOOLS.items()]})
        elif meth == 'tools/call':
            n, a = p.get('name'), p.get('arguments') or {}
            if n not in TOOLS:
                reply(mid, error={'code': -32602, 'message': 'unknown tool ' + str(n)})
                continue
            try:
                out, rc = call(n, a)
            except KeyError as e:
                out, rc = 'missing argument %s' % e, 2
            except Exception as e:   # a tool error is a RESULT the model can read, not a dead server
                out, rc = '%s: %s' % (type(e).__name__, e), 2
            reply(mid, {'content': [{'type': 'text', 'text': out}], 'isError': rc != 0})
        else:
            reply(mid, error={'code': -32601, 'message': 'method not found: ' + str(meth)})


if __name__ == '__main__':
    main()
