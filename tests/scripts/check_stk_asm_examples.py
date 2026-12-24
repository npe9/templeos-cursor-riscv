#!/usr/bin/env python3
"""Every line `p` tells a learner to type is typed, as printed, at a booted stack arm's asm prompt.

usage: check_stk_asm_examples.py [--control] ARCH KERNEL.ELF -- QEMU ARGS...

One boot, plain mode, and NO `reset`: registers carry from line to line, as they do for a person.
`p` lists the families; each is worked through page by page, and the "e.g." lines are read from
what the GUEST printed. Each must
  * answer with the prompt (nothing that stops the CPU or loses the stepper),
  * be accepted by the guest's assembler,
  * FAULT if and only if its try row in tests/isa/<isa>.tsv says so,
  * leave the scratch register inside scratch memory and sp inside the stepper's stack.
A page without a line must give its reason. Then the examples only AsmDoc shows (a page holds four)
are typed too, and the number typed must be the number rendered. The static half, which lines may be
shown at all, is tools/isa_render.py unsafe().

Then the lines in KILLERS, which no page shows and which used to end the session, each typed twice
(a timer or an NMI left latched shows the second time): each must FAULT, and an ordinary line after
them must still work.

--control types `wheels off` and then the arm's halt instruction: the session must go red naming it,
so it is the training wheels (Compiler/StkAsmStep.HC) that save the others.
"""
import os
import re
import select
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import isa_render  # noqa: E402

HALT = {"m68k": "stop #0x2000", "x86-64": "hlt", "arm64": "wfi"}
KILLERS = {
    "m68k": ["stop #0x2000", "stop #0x2700", "stop #0x0000", "L: bra.s L", "rts", "suba.l %a0,%a0; jmp (%a0)",
             "andi.w #0xdfff,%sr"],
    "x86-64": ["hlt", "sti; hlt", "cli; hlt", "L: jmp L", "ret", "iretq"],
    "arm64": ["wfi", "eret", "L: b L", "movz x30, #0; ret"],
}
PLAIN = {"m68k": ("moveq #5,%d0", "moveq #6,%d0"), "x86-64": ("movabs rax, 5", "movabs rax, 6"), "arm64": ("movz x0, #5", "movz x0, #6")}
STACK = 8192     # ASM_STK_STACK_SZ
SCRATCH = 4096   # ASM_STK_SCRATCH_SZ


class Dead(Exception):
    pass


class Guest:
    def __init__(self, cmd):
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.buf = b""

    def wait(self, pat, secs, what):
        end = time.time() + secs
        while time.time() < end:
            text = self.buf.replace(b"\r", b"")
            if re.search(pat, text, re.S):
                self.buf = b""
                return text.decode("latin-1")
            if select.select([self.p.stdout], [], [], 0.2)[0]:
                d = os.read(self.p.stdout.fileno(), 65536)
                if not d:
                    break
                self.buf += d
        raise Dead("no prompt after %s: %r" % (what, self.buf[-160:].decode("latin-1")))

    def cmd(self, line, secs=30):
        """Type a line; the lines it answered, without the echo and the next prompt."""
        self.p.stdin.write(line.encode() + b"\r")
        self.p.stdin.flush()
        return self.wait(rb"\nasm> $", secs, repr(line)).split("\n")[1:-1]


def session(arch, g, control):
    bad = []
    docs, encs = isa_render.load(arch)
    shown = isa_render.examples(arch, docs, encs)
    want = {t for lines, _ in shown.values() for t in lines}
    faults = {t for d in docs for rows in d["try"].values() for t, kind, _ in rows if kind == "fault"}
    scr = isa_render.SCRATCH[arch]
    sp = "rsp" if arch == "x86-64" else "sp"

    g.wait(rb"HolyC prompt:.*\n> $", 90, "boot")
    g.cmd("AsmRepl(0);")

    def regs():
        return {k: int(v, 16) for k, v in re.findall(r"(\w+)=([0-9A-F]+)", " ".join(g.cmd("r")))}

    r0 = regs()
    typed = []

    def type_it(line):
        typed.append(line)
        out = " / ".join(x.strip() for x in g.cmd(line))
        if out.startswith("?"):
            bad.append("%r is refused: %s" % (line, out))
        elif ("FAULT" in out) != (line in faults):
            bad.append("%r %s: %s" % (line, "should fault" if line in faults else "faults", out))
        r = regs()
        if not r0[scr] <= r[scr] < r0[scr] + SCRATCH:
            bad.append("%r leaves %s=%X, outside scratch memory" % (line, scr, r[scr]))
        if not r0[sp] - STACK // 2 < r[sp] <= r0[sp]:
            bad.append("%r leaves %s=%X, outside the stepper's stack" % (line, sp, r[sp]))

    if control:
        g.cmd("wheels off")
        g.cmd(HALT[arch], 10)
    fams = dict(re.findall(r"(\S+) +(\d+)(?=  |$)", "  ".join(x for x in g.cmd("p") if re.fullmatch(r"(  \S+ +\d+)+", x))))
    if set(fams) != {d["class"] for d in docs}:
        bad.append("p lists the families %s" % sorted(fams))
    pages = 0
    for fam, n in fams.items():
        for i in range(int(n)):
            page = g.cmd("p " + fam if not i else "p")
            pages += 1
            if not page or not page[0].startswith("-- %s %d of %s: " % (fam, i + 1, n)):
                bad.append("p %s, page %d: %r" % (fam, i + 1, page[:1]))
            eg = [x[7:] for x in page if x.startswith("  e.g. ")]
            if not eg and not ("  do not type it here:" in page and page[-1].strip() != "do not type it here:"):
                bad.append("p %s, page %d has neither a line to type nor a reason: %r" % (fam, i + 1, page))
            for line in eg:
                if line not in want:
                    bad.append("p shows %r, which the table does not" % line)
                if line not in typed:
                    type_it(line)
    on_pages = len(typed)
    for line in sorted(want - set(typed)):
        type_it(line)
    for line in KILLERS[arch]:
        for _ in range(2):
            r = regs()
            out = " / ".join(x.strip() for x in g.cmd(line))
            if "FAULT" not in out:
                bad.append("%r should fault: %s" % (line, out))
            elif regs() != r:
                bad.append("%r faulted and changed the registers" % line)
    g.cmd(PLAIN[arch][0])
    out = " / ".join(x.strip() for x in g.cmd(PLAIN[arch][1]))
    if not re.search(r"=6\b", out):
        bad.append("after the lines that never end, %r gives %s" % (PLAIN[arch][1], out))
    if not typed or len(typed) != len(want):
        bad.append("typed %d lines, the table renders %d" % (len(typed), len(want)))
    return bad, "%d families, %d pages, %d lines typed (%d from the pages), %d meant to fault, %d that never end or run away stopped twice" % (
        len(fams), pages, len(typed), on_pages, len(faults), len(KILLERS[arch]))


def main():
    av = sys.argv[1:]
    control = av[:1] == ["--control"]
    av = av[control:]
    if len(av) < 4 or av[2] != "--" or av[0] not in HALT:
        raise SystemExit(__doc__)
    g = Guest([*av[3:], "-kernel", av[1]])
    try:
        bad, summary = session(av[0], g, control)
    except Dead as e:
        bad, summary = [str(e)], ""
    finally:
        g.p.kill()
        g.p.wait()
    for b in bad:
        print("asm-examples %s: FAIL %s" % (av[0], b))
    if not bad:
        print("asm-examples %s: ok -- %s" % (av[0], summary))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
