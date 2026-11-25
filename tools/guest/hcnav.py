#!/usr/bin/env python3
"""hcnav.py -- host-side code navigation for HolyC (what an LSP would answer), no server needed.

HolyC has no language server, and generic tools misread this tree. The sources are
ISO-8859-1, so zsh's grep wrapper counts 0 in them, and the definition forms are not C
(`public`, `_extern`, `asm{}` labels `Name::`, `#define`, `class`/`union`, globals with no
type keyword before them).

  def NAME       where NAME is defined: function, asm label, #define, class/union, global
  refs NAME      every use (word match), definition lines marked
  sig NAME       just the signature line(s) of a function and the doc block above it
  file PATH:LINE the enclosing function of a line (a fault/compile error location -> a name)

Scope: Kernel/ Compiler/ Adam/ bootstrap/ Demo/ tests/ (the ISO reference tree tos/ with --tos).
Every search goes through `git grep -a` with LC_ALL=C, so it sees Latin-1 files and respects
.gitignore (untracked, non-ignored files are included: new work is searchable).
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PATHS = ['Kernel', 'Compiler', 'Adam', 'bootstrap', 'Demo', 'tests']
GLOBS = ['*.HC', '*.hc', '*.HH', '*.hh', '*.PRJ']


# A file under Kernel/Arch/<dir>/ is that ISA's code: its `asm{} ISA <t>;` bodies are an ERROR
# for any other --target, so a checker that compiled them all for rv64 would flag every one.
ARCH_TARGET = {'riscv': 'rv64', 'arm64': 'arm64', 'arm32': 'arm32', 'm68k': 'm68k', 'x86_64': 'x86-64'}


def file_target(path, default='rv64'):
    """The --target a source file is compiled for: its Kernel/Arch/<dir>, else `default`."""
    parts = os.path.relpath(os.path.abspath(path), ROOT).split(os.sep)
    if len(parts) > 3 and parts[0] == 'Kernel' and parts[1] == 'Arch':
        return ARCH_TARGET.get(parts[2], default)
    return default


def grep(pat, tos=False):
    paths = PATHS + (['tos'] if tos else [])
    argv = ['git', '-C', ROOT, 'grep', '--untracked', '-a', '-n', '-P', pat, '--'] + \
        ['%s/%s' % (p, g) for p in paths for g in GLOBS]
    r = subprocess.run(argv, capture_output=True, env=dict(os.environ, LC_ALL='C'))
    out = []
    for ln in r.stdout.decode('latin-1').split('\n'):
        m = re.match(r'^([^:]+):(\d+):(.*)$', ln)
        if m:
            out.append((m.group(1), int(m.group(2)), m.group(3)))
    return out


KEYWORDS = {'return', 'else', 'if', 'while', 'for', 'switch', 'case', 'goto', 'do', 'sizeof', 'throw',
            'try', 'catch', 'lock', 'no_warn', 'offset', 'defined'}


def def_patterns(n):
    e = re.escape(n)
    return [
        ('function', r'^\s*(public\s+|_extern\s+\S+\s+|extern\s+|static\s+|interrupt\s+|_intern\s+\S+\s+)*'
                     r'[A-Za-z_][A-Za-z0-9_]*\s*\**\s+\**%s\s*\(' % e),
        ('asm label', r'^\s*%s::' % e),
        ('#define', r'^\s*#define\s+%s\b' % e),
        ('class', r'^\s*(public\s+)?(class|union)\s+%s\b' % e),
        ('global', r'^\s*(public\s+)?[A-Za-z_][A-Za-z0-9_]*\s*\**\s+\**%s\s*(\[[^]]*\])*\s*(=|;|,)' % e),
    ]


def defs(n, tos=False):
    seen, out = set(), []
    for kind, pat in def_patterns(n):
        for f, l, t in grep(pat, tos):
            if (f, l) in seen or t.lstrip().startswith('//'):
                continue
            # `return Sqrt(x)` / `else Foo(...)` have the shape `word name(` too
            first = re.match(r'\s*(?:public\s+)?([A-Za-z_]\w*)', t)
            if kind in ('function', 'global') and first and first.group(1) in KEYWORDS:
                continue
            # a prototype ends in ';' with no body: report it, labelled
            k = kind
            if kind == 'function' and t.split('//', 1)[0].rstrip().endswith(';'):
                k = 'prototype'
            seen.add((f, l))
            out.append((k, f, l, t.strip()))
    return out


def main():
    a = sys.argv[1:]
    tos = '--tos' in a
    a = [x for x in a if x != '--tos']
    if len(a) != 2 or a[0] not in ('def', 'refs', 'sig', 'file'):
        print(__doc__)
        return 2
    cmd, n = a
    if cmd == 'def':
        d = defs(n, tos)
        for k, f, l, t in d:
            print('%s:%d: [%s] %s' % (f, l, k, t[:160]))
        if not d:
            print('hcnav: no definition of %s found (a runtime/C name? try refs, or bootstrap/holy_rt*.h)' % n,
                  file=sys.stderr)
        return 0 if d else 1
    if cmd == 'refs':
        dl = {(f, l) for _, f, l, _ in defs(n, tos)}
        hits = grep(r'\b%s\b' % re.escape(n), tos)
        for f, l, t in hits:
            print('%s:%d:%s %s' % (f, l, ' DEF' if (f, l) in dl else '', t.strip()[:160]))
        print('hcnav: %d reference(s), %d definition line(s)' % (len(hits), len(dl)), file=sys.stderr)
        return 0 if hits else 1
    if cmd == 'sig':
        rc = 1
        for k, f, l, t in defs(n, tos):
            if k not in ('function', 'prototype', 'asm label'):
                continue
            src = open(os.path.join(ROOT, f), encoding='latin-1').read().split('\n')
            i = l - 2
            doc = []
            while i >= 0 and src[i].lstrip().startswith('//'):
                doc.insert(0, src[i])
                i -= 1
            print('== %s:%d [%s]' % (f, l, k))
            if doc:
                print('\n'.join(doc[-25:]))
            print(src[l - 1])
            rc = 0
        return rc
    if cmd == 'file':
        f, _, l = n.rpartition(':')
        src = open(os.path.join(ROOT, f), encoding='latin-1').read().split('\n')
        l = int(l)
        fn = re.compile(r'^\s*(public\s+)?[A-Za-z_][A-Za-z0-9_]*\s*\**\s+\**([A-Za-z_][A-Za-z0-9_]*)\s*\(.*\)\s*$')
        lab = re.compile(r'^\s*([A-Za-z_][A-Za-z0-9_]*)::')
        for i in range(l - 1, -1, -1):
            m = fn.match(src[i]) or lab.match(src[i])
            if m and not src[i].rstrip().endswith(';'):
                name = m.group(m.lastindex)
                print('%s:%d is in %s (defined at line %d)' % (f, l, name, i + 1))
                return 0
        print('%s:%d: no enclosing function found (file scope)' % (f, l))
        return 1


if __name__ == '__main__':
    sys.exit(main())
