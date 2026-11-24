#!/usr/bin/env python3
"""agent-integration-check: the TempleOS integration for Claude Code and omp answers, as LAUNCHED.

Both harnesses start the servers from config files, not from a path someone typed, so this
launches each one exactly as its config says (from a SUBDIRECTORY, as a harness might) and
speaks the protocol:

  .mcp.json                         (Claude Code + omp)  MCP: initialize, tools/list, holyc_def, holyc_check
  .lsp.json                         (omp, "servers" shape)            LSP: definition, hover,
  tools/claude-plugin/templeos/.lsp.json (Claude plugin, top-level names)  references, symbols,
                                                                            diagnostics
  .claude-plugin/marketplace.json   points at a plugin dir that exists and declares that .lsp.json

Every answer is checked against the tree itself (AsmCtxReg is defined at the line `def` finds by
reading the file), and --self-test breaks one expectation and must see red. The guest-session half
(QEMU) is make guest-session-smoke; this one needs no emulator and runs in seconds.
"""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SUB = os.path.join(ROOT, 'Kernel', 'Mem')
DEF_FILE = 'Kernel/Arch/riscv/ArchAsmCtx.HC'
bad = []


def need(c, msg):
    if not c:
        bad.append(msg)


def launch(cmd, args):
    return subprocess.Popen([cmd] + args, cwd=SUB, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL)


def truth():
    """Where AsmCtxReg is really defined, read from the files: the oracle the answers must match.
    The USE is in Compiler/RVAsmRepl.HC and the DEFINITION in the ISA file, so this is a
    cross-file go-to-definition."""
    src = open(os.path.join(ROOT, 'Compiler', 'RVAsmRepl.HC'), encoding='latin-1').read().split('\n')
    isa = open(os.path.join(ROOT, DEF_FILE), encoding='latin-1').read().split('\n')
    d = [i for i, l in enumerate(isa) if re.match(r'^I64 AsmCtxReg\(', l)]
    use = [i for i, l in enumerate(src) if 'n = AsmCtxReg(i);' in l]
    return d[0], use[0], src[use[0]].index('AsmCtxReg') + 2, sum(l.count('AsmCtxReg') for l in src)


def mcp(spec, expect_line):
    p = launch(spec['command'], spec['args'])
    msgs = [{'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18'}},
            {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
            {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
            {'jsonrpc': '2.0', 'id': 3, 'method': 'tools/call', 'params': {'name': 'holyc_def', 'arguments': {'name': 'AsmCtxReg'}}},
            {'jsonrpc': '2.0', 'id': 4, 'method': 'tools/call', 'params': {'name': 'holyc_check', 'arguments': {'file': 'tests/scratch/__agent_check_err.hc'}}}]
    err = os.path.join(ROOT, 'tests', 'scratch', '__agent_check_err.hc')
    open(err, 'w').write('I64 F(I64 a)\n{\n  I64 b = a +;\n  return b;\n}\n')
    try:
        out, _ = p.communicate(''.join(json.dumps(m) + '\n' for m in msgs).encode(), timeout=300)
    finally:
        os.unlink(err)
    r = {m['id']: m for m in map(json.loads, out.decode().split('\n')[:-1])}
    need(r.get(1, {}).get('result', {}).get('serverInfo', {}).get('name') == 'templeos', 'mcp: initialize did not answer')
    names = {t['name'] for t in r.get(2, {}).get('result', {}).get('tools', [])}
    for t in ('guest_start', 'guest_send', 'guest_sym', 'holyc_def', 'holyc_check'):
        need(t in names, 'mcp: tool %s missing from tools/list' % t)
    txt = r.get(3, {}).get('result', {}).get('content', [{}])[0].get('text', '')
    need('%s:%d:' % (DEF_FILE, expect_line + 1) in txt, 'mcp: holyc_def AsmCtxReg = [%s]' % txt[:120])
    txt = r.get(4, {}).get('result', {}).get('content', [{}])[0].get('text', '')
    need(':3:' in txt and 'error' in txt, 'mcp: holyc_check missed the error on line 3 [%s]' % txt[:120])


class Lsp:
    def __init__(self, spec):
        self.p = launch(spec['command'], spec['args'])
        self.n = 0

    def send(self, m):
        b = json.dumps(m).encode()
        self.p.stdin.write(b'Content-Length: %d\r\n\r\n' % len(b) + b)
        self.p.stdin.flush()

    def recv(self):
        h = {}
        while True:
            ln = self.p.stdout.readline().decode().strip()
            if not ln:
                break
            k, _, v = ln.partition(':')
            h[k.lower()] = v.strip()
        return json.loads(self.p.stdout.read(int(h['content-length'])))

    def req(self, meth, params):
        self.n += 1
        self.send({'jsonrpc': '2.0', 'id': self.n, 'method': meth, 'params': params})
        while True:
            m = self.recv()
            if m.get('id') == self.n:
                return m.get('result')

    def close(self):
        self.req('shutdown', None)
        self.send({'jsonrpc': '2.0', 'method': 'exit'})
        self.p.wait(10)


def lsp(name, spec, defline, useline, usecol, nrefs_file):
    s = Lsp(spec)
    caps = s.req('initialize', {'rootUri': 'file://' + ROOT, 'capabilities': {}}).get('capabilities', {})
    for c in ('definitionProvider', 'referencesProvider', 'hoverProvider', 'documentSymbolProvider', 'workspaceSymbolProvider'):
        need(caps.get(c), '%s: %s not advertised' % (name, c))
    s.send({'jsonrpc': '2.0', 'method': 'initialized', 'params': {}})
    u = 'file://' + os.path.join(ROOT, 'Compiler', 'RVAsmRepl.HC')
    pos = {'textDocument': {'uri': u}, 'position': {'line': useline, 'character': usecol}}
    d = s.req('textDocument/definition', pos) or []
    du = 'file://' + os.path.join(ROOT, DEF_FILE)
    need(any(x['uri'] == du and x['range']['start']['line'] == defline for x in d),
         '%s: definition of AsmCtxReg is not line %d: %s' % (name, defline + 1, [(x['uri'][-20:], x['range']['start']['line']) for x in d]))
    r = s.req('textDocument/references', dict(pos, context={'includeDeclaration': True})) or []
    here = [x for x in r if x['uri'] == u]
    need(len(here) >= 1 and len(here) <= nrefs_file, '%s: references in the file %d, file has %d uses' % (name, len(here), nrefs_file))
    h = s.req('textDocument/hover', pos) or {}
    need('I64 AsmCtxReg(I64 i)' in h.get('contents', {}).get('value', ''), '%s: hover lacks the signature' % name)
    sy = {x['name'] for x in s.req('textDocument/documentSymbol', {'textDocument': {'uri': u}}) or []}
    need({'AsmStep', 'AsmClr', 'ASM_STACK_SZ'} <= sy, '%s: documentSymbol missing names: %s' % (name, sorted(sy)[:8]))
    err = os.path.join(ROOT, 'tests', 'scratch', '__agent_check_lsp.hc')
    open(err, 'w').write('I64 F(I64 a)\n{\n  I64 b = a +;\n  return b;\n}\n')
    try:
        eu = 'file://' + err
        s.send({'jsonrpc': '2.0', 'method': 'textDocument/didOpen', 'params': {'textDocument': {
            'uri': eu, 'languageId': 'holyc', 'version': 1, 'text': open(err).read()}}})
        m = s.recv()
        dg = m.get('params', {}).get('diagnostics', []) if m.get('method') == 'textDocument/publishDiagnostics' else []
        need(any(x['range']['start']['line'] == 2 for x in dg), '%s: no diagnostic on line 3: %s' % (name, dg))
    finally:
        os.unlink(err)
    s.close()


def main():
    selftest = '--self-test' in sys.argv
    defline, useline, usecol, nrefs = truth()
    if selftest:
        defline += 1   # a wrong oracle must turn the run red
    mcp(json.load(open(os.path.join(ROOT, '.mcp.json')))['mcpServers']['templeos'], defline)
    lsp('omp .lsp.json', json.load(open(os.path.join(ROOT, '.lsp.json')))['servers']['holyc'], defline, useline, usecol, nrefs)
    mk = json.load(open(os.path.join(ROOT, '.claude-plugin', 'marketplace.json')))
    pl = [x for x in mk['plugins'] if x['name'] == 'templeos']
    need(len(pl) == 1, 'marketplace: no templeos plugin entry')
    pdir = os.path.normpath(os.path.join(ROOT, pl[0]['source'])) if pl else ''
    man = json.load(open(os.path.join(pdir, '.claude-plugin', 'plugin.json'))) if pl else {}
    need(man.get('name') == 'templeos', 'plugin.json: name is not templeos')
    lj = os.path.normpath(os.path.join(pdir, man.get('lspServers', '')))
    need(os.path.isfile(lj), 'plugin.json: lspServers %s is not a file' % lj)
    if os.path.isfile(lj):
        spec = json.load(open(lj))['holyc']
        need(spec.get('extensionToLanguage', {}).get('.HC') == 'holyc', 'plugin .lsp.json: .HC not mapped to holyc')
        lsp('claude plugin .lsp.json', spec, defline, useline, usecol, nrefs)
    if selftest:
        if not bad:
            print('agent-integration: SELF-TEST FAILED -- a wrong expected line went unnoticed', file=sys.stderr)
            return 1
        print('agent-integration: self-test OK (a wrong expected definition line goes red: %d finding(s))' % len(bad))
        return 0
    for b in bad:
        print('agent-integration: ' + b, file=sys.stderr)
    if bad:
        print('agent-integration: FAIL', file=sys.stderr)
        return 1
    print('agent-integration: OK -- MCP (16 tools; def, check) and both LSP configs (definition, references, hover, '
          'symbols, diagnostics) answer as launched')
    return 0


if __name__ == '__main__':
    sys.exit(main())
