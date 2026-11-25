#!/usr/bin/env python3
"""holyc_lsp.py -- a Language Server for HolyC (.HC .hc .HH .PRJ), stdio, no dependencies.

For editors and for agent harnesses with LSP tools (Claude Code via the in-repo plugin, omp via
its lsp.json). Answers:

  textDocument/definition       function / asm label Name:: / #define / class / union / global
  textDocument/references       word-match uses across the tree
  textDocument/hover            signature + the doc comment above the definition
  textDocument/documentSymbol   the file's functions, labels, defines, classes
  workspace/symbol              definitions whose name starts with the query
  diagnostics (publish)         the host compiler's errors for the file, on open and save

Definitions come from tools/guest/hcnav.py (git grep -a -P, Latin-1-safe), so the CLI, the MCP
server and this server agree about where a name is defined.

Diagnostics: only for files that compile as a UNIT. A `.HC` member of a kernel .PRJ compiled
alone reports every type its project defines elsewhere, which is noise, not a finding. So the
default (HOLYC_LSP_DIAGNOSTICS=units) checks lower-case `.hc` files (test cases, seeds, probes) and
`.PRJ` files. `all` checks everything; `off` checks nothing. Calls to undefined functions are not
errors in HolyC (they become imports) and are never reported.
"""
import json, os, re, subprocess, sys, threading
from urllib.parse import unquote, urlparse, quote

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hcnav  # noqa: E402

ROOT = hcnav.ROOT
MODE = os.environ.get('HOLYC_LSP_DIAGNOSTICS', 'units')
docs = {}          # uri -> text of open documents
out_lock = threading.Lock()

SYM_FN = re.compile(r'^\s*(?:public\s+|_extern\s+\S+\s+|extern\s+|static\s+|interrupt\s+|_intern\s+\S+\s+)*'
                    r'[A-Za-z_]\w*\s*\**\s+\**([A-Za-z_]\w*)\s*\(')
SYM_LAB = re.compile(r'^\s*([A-Za-z_]\w*)::')
SYM_DEF = re.compile(r'^\s*#define\s+([A-Za-z_]\w*)')
SYM_CLS = re.compile(r'^\s*(?:public\s+)?(class|union)\s+([A-Za-z_]\w*)')


def send(m):
    b = json.dumps(m).encode('utf-8')
    with out_lock:
        sys.stdout.buffer.write(b'Content-Length: %d\r\n\r\n' % len(b) + b)
        sys.stdout.buffer.flush()


def read():
    h = {}
    while True:
        ln = sys.stdin.buffer.readline()
        if not ln:
            return None
        ln = ln.decode('ascii', 'replace').strip()
        if not ln:
            break
        k, _, v = ln.partition(':')
        h[k.strip().lower()] = v.strip()
    n = int(h.get('content-length', 0))
    return json.loads(sys.stdin.buffer.read(n).decode('utf-8')) if n else {}


def path_of(uri):
    return unquote(urlparse(uri).path)


def uri_of(p):
    return 'file://' + quote(os.path.join(ROOT, p) if not os.path.isabs(p) else p)


def text_of(uri):
    if uri in docs:
        return docs[uri]
    try:
        return open(path_of(uri), encoding='latin-1').read()
    except OSError:
        return ''


def word_at(uri, pos):
    lines = text_of(uri).split('\n')
    if pos['line'] >= len(lines):
        return None
    ln, c = lines[pos['line']], pos['character']
    for m in re.finditer(r'[A-Za-z_]\w*', ln):
        if m.start() <= c <= m.end():
            return m.group(0)
    return None


def loc(f, line, name=None, text=''):
    col = text.find(name) if name and name in text else 0
    col = max(col, 0)
    return {'uri': uri_of(f), 'range': {'start': {'line': line - 1, 'character': col},
                                        'end': {'line': line - 1, 'character': col + (len(name) if name else 0)}}}


def definition(p):
    n = word_at(p['textDocument']['uri'], p['position'])
    if not n:
        return []
    d = hcnav.defs(n)
    # a body beats a prototype: put definitions first, prototypes last
    d.sort(key=lambda x: x[0] == 'prototype')
    return [loc(f, l, n, t) for _, f, l, t in d]


def references(p):
    n = word_at(p['textDocument']['uri'], p['position'])
    if not n:
        return []
    return [loc(f, l, n, t) for f, l, t in hcnav.grep(r'\b%s\b' % re.escape(n))][:2000]


def hover(p):
    n = word_at(p['textDocument']['uri'], p['position'])
    if not n:
        return None
    parts = []
    for k, f, l, t in hcnav.defs(n)[:6]:
        src = open(os.path.join(ROOT, f), encoding='latin-1').read().split('\n')
        i, doc = l - 2, []
        while i >= 0 and src[i].lstrip().startswith('//') and len(doc) < 12:
            doc.insert(0, src[i].lstrip()[2:].strip())
            i -= 1
        parts.append('```holyc\n%s\n```\n%s`%s:%d` [%s]' % (t, ('\n'.join(doc) + '\n\n') if doc else '', f, l, k))
    if not parts:
        return None
    return {'contents': {'kind': 'markdown', 'value': '\n\n---\n\n'.join(parts)}}


def doc_symbols(p):
    out = []
    for i, ln in enumerate(text_of(p['textDocument']['uri']).split('\n')):
        if ln.lstrip().startswith('//'):
            continue
        kind, name = None, None
        m = SYM_CLS.match(ln)
        if m:
            kind, name = 5, m.group(2)
        elif SYM_DEF.match(ln):
            kind, name = 14, SYM_DEF.match(ln).group(1)
        elif SYM_LAB.match(ln):
            kind, name = 12, SYM_LAB.match(ln).group(1)
        else:
            m = SYM_FN.match(ln)
            if m and m.group(1) not in hcnav.KEYWORDS and not ln.split('//', 1)[0].rstrip().endswith(';'):
                kind, name = 12, m.group(1)
        if name:
            r = {'start': {'line': i, 'character': 0}, 'end': {'line': i, 'character': len(ln)}}
            out.append({'name': name, 'kind': kind, 'range': r, 'selectionRange': r})
    return out


def ws_symbols(p):
    q = p.get('query', '')
    if len(q) < 2:
        return []
    e = re.escape(q)
    pat = (r'^\s*(?:public\s+)?(?:(?:class|union)\s+%s\w*|#define\s+%s\w*|%s\w*::|[A-Za-z_]\w*\s*\**\s+\**%s\w*\s*\()'
           % (e, e, e, e))
    out = []
    for f, l, t in hcnav.grep(pat)[:300]:
        m = re.search(r'(%s\w*)' % e, t)
        if m:
            out.append({'name': m.group(1), 'kind': 12, 'location': loc(f, l, m.group(1), t)})
    return out


def check(uri):
    f = path_of(uri)
    if MODE == 'off' or (MODE == 'units' and not (f.endswith('.hc') or f.upper().endswith('.PRJ'))):
        return
    try:
        r = subprocess.run([os.path.join(ROOT, 'holyc-riscv'), f, '--target', hcnav.file_target(f), '-o', '/dev/null'],
                           capture_output=True, text=True, errors='replace', timeout=300, cwd=ROOT,
                           env=dict(os.environ, HOLYC_INCLUDE_ROOT=ROOT, HOLYC_ALL_ERRORS='1', HOLYC_QUIET='1'))
    except Exception:
        return
    diags, seen = [], set()
    for ln in (r.stdout + r.stderr).split('\n'):
        m = re.match(r'^(.*?):(\d+):(\d+): (error|warning): (.*)$', ln)
        if not m or os.path.realpath(m.group(1)) != os.path.realpath(f) or ln in seen:
            continue
        seen.add(ln)
        l, c = int(m.group(2)) - 1, max(int(m.group(3)) - 1, 0)
        diags.append({'range': {'start': {'line': l, 'character': c}, 'end': {'line': l, 'character': c + 1}},
                      'severity': 1 if m.group(4) == 'error' else 2, 'source': 'holyc-riscv', 'message': m.group(5)})
    send({'jsonrpc': '2.0', 'method': 'textDocument/publishDiagnostics', 'params': {'uri': uri, 'diagnostics': diags}})


HANDLERS = {'textDocument/definition': definition, 'textDocument/references': references,
            'textDocument/hover': hover, 'textDocument/documentSymbol': doc_symbols, 'workspace/symbol': ws_symbols}


def main():
    while True:
        m = read()
        if m is None:
            return
        meth, mid, p = m.get('method'), m.get('id'), m.get('params') or {}
        if meth == 'initialize':
            send({'jsonrpc': '2.0', 'id': mid, 'result': {
                'capabilities': {'textDocumentSync': {'openClose': True, 'change': 1, 'save': {'includeText': False}},
                                 'definitionProvider': True, 'referencesProvider': True, 'hoverProvider': True,
                                 'documentSymbolProvider': True, 'workspaceSymbolProvider': True},
                'serverInfo': {'name': 'holyc-lsp', 'version': '1.0.0'}}})
        elif meth == 'shutdown':
            send({'jsonrpc': '2.0', 'id': mid, 'result': None})
        elif meth == 'exit':
            return
        elif meth == 'textDocument/didOpen':
            docs[p['textDocument']['uri']] = p['textDocument'].get('text', '')
            threading.Thread(target=check, args=(p['textDocument']['uri'],), daemon=True).start()
        elif meth == 'textDocument/didChange':
            ch = p.get('contentChanges') or []
            if ch and 'range' not in ch[-1]:
                docs[p['textDocument']['uri']] = ch[-1]['text']
        elif meth == 'textDocument/didSave':
            threading.Thread(target=check, args=(p['textDocument']['uri'],), daemon=True).start()
        elif meth == 'textDocument/didClose':
            docs.pop(p['textDocument']['uri'], None)
        elif meth in HANDLERS and mid is not None:
            try:
                send({'jsonrpc': '2.0', 'id': mid, 'result': HANDLERS[meth](p)})
            except Exception as e:
                send({'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32603, 'message': '%s: %s' % (type(e).__name__, e)}})
        elif mid is not None:
            send({'jsonrpc': '2.0', 'id': mid, 'result': None})


if __name__ == '__main__':
    main()
