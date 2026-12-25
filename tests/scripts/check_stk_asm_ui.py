#!/usr/bin/env python3
"""Drive the line editor and the full-screen AsmRepl of a stack arm's prompt image, as a person does.

usage: check_stk_asm_ui.py [--size RxC] [--show] [--no-answer | --small | --narrow | --no-region | --no-erase
                           | --holyc | --holyc-silent | --lie] ARCH KERNEL.ELF -- QEMU ARGS...

The kernel smoke's repl session is a pipe, which never answers the size probe, so it only ever
sees the PLAIN mode. This is the other half: QEMU on a pty whose far end is a small VT100 (cursor
addressing, colour, a scroll region, save/restore, the ESC[6n answer), so the assertions are about
what a person SEES -- the cells of the screen and their colour -- and not about escape codes.

On a terminal wide enough (--size 50x160) the panes are a SIDEBAR, right of a vertical rule, and the same
session checks after every line that the rule is whole and the column left of it empty: nothing typed
or printed may run into the sidebar, and what scrolled it away must have been repaired. --narrow is
25x102, where the text has about fifty columns: words move to the next row whole. --no-erase is the
sidebar's CONTROL: a terminal that ignores ESC[K keeps the scrolled leftovers, and the session must go red
naming the line on a full screen (not the listing: that scrolls every leftover off the top).

--no-answer is the same session on a terminal that says nothing: AsmRepl must stay plain and send
no escape after its one probe. --small is a 12x60 terminal,
which has no room for the panes: AsmRepl must say so and be plain. --no-region is the CONTROL: a
terminal that ignores the scroll region, on which the prompt's text pushes the panes off, so the
session must go red naming that. --holyc is the line editor at the HolyC prompt (Compiler/StkRepl.HC):
history, cursor keys, Tab over the symbol table, a line wider than the screen, Ctrl-C, a source
block; --holyc-silent is the same prompt on a terminal that never answers. --lie is --holyc's CONTROL: a terminal that says it is
wider than it is, so the wide line cannot be redrawn on one row and the session must go red naming it.
--show prints the screen after each step.
"""
import os
import pty
import re
import select
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# per arm: a line that sets a register to 5 and that register; a store of it through the scratch
# register; a line that faults; Tab: a prefix and what it completes to, then a prefix it cannot take
# further and the names it must list; a shift that makes the 5 a 0x14 (arm64 has no immediate form);
# repaint: the bytes a line may cost on a full 50x160 screen, where the whole sidebar is sent again (about a
# sixth over what it costs)
ARMS = {
    "m68k": dict(set5="moveq #5,%d3", reg="d3", store="move.b %d3,(%a2)", scratch="a2", sp="sp",
                 fault="illegal", tab=("swa", "swap", "mulu.", "  mulu.l  mulu.w"), width=8, shift="lsl.l #2,%d3",
                 repaint=2500),
    "x86-64": dict(set5="movabs rcx, 5", reg="rcx", store="mov [rbx], rcx", scratch="rbx", sp="rsp",
                   fault="ud2", tab=("cpu", "cpuid", "setg", "  setge  setg"), width=16, shift="shl rcx, 2",
                   repaint=2800),
    "arm64": dict(set5="movz x1, #5", reg="x1", store="str x1, [x19]", scratch="x19", sp="sp",
                  fault="brk #0", tab=("tlb", "tlbi", "ldurs", "  ldursb  ldursh  ldursw"), width=16,
                  shift="movz x2, #2\nlsl x1, x1, x2", repaint=3600),
}


class Term:
    """The VT100 the guest is talking to."""

    def __init__(self, rows, cols):
        self.resize(rows, cols)
        self.pending = b""
        self.reply = b""
        self.answer = True
        self.escapes = 0
        self.regions = True
        self.lie = 0
        self.erases = True

    def resize(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.cell = [[(" ", 0)] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.fg = 0
        self.saved = (0, 0, 0)
        self.top, self.bot = 0, rows - 1

    def newline(self):
        if self.r == self.bot:
            del self.cell[self.top if self.regions else 0]
            self.cell.insert(self.bot, [(" ", 0)] * self.cols)
        elif self.r < self.rows - 1:
            self.r += 1

    def put(self, ch):
        if self.c >= self.cols:
            self.c = 0
            self.newline()
        self.cell[self.r][self.c] = (ch, self.fg)
        self.c += 1

    def csi(self, par, fin):
        if par.startswith("?"):
            return
        n = [int(x) if x.isdigit() else 0 for x in par.split(";")] if par else []
        if fin == "H":
            n += [1] * (2 - len(n))
            self.r = min(max(n[0], 1), self.rows) - 1
            self.c = min(max(n[1], 1), self.cols) - 1
        elif fin == "J" and n[:1] == [2]:
            self.cell = [[(" ", 0)] * self.cols for _ in range(self.rows)]
        elif fin == "J" and not n:
            for c in range(min(self.c, self.cols), self.cols):
                self.cell[self.r][c] = (" ", 0)
            for r in range(self.r + 1, self.rows):
                self.cell[r] = [(" ", 0)] * self.cols
        elif fin == "A":
            self.r = max(self.r - (n[0] if n and n[0] else 1), 0)
        elif fin == "K" and not self.erases:
            pass
        elif fin == "K":
            for c in range(min(self.c, self.cols), self.cols):
                self.cell[self.r][c] = (" ", 0)
        elif fin == "C":
            self.c = min(self.c + (n[0] if n and n[0] else 1), self.cols - 1)
        elif fin == "m":
            for v in n or [0]:
                if v == 0:
                    self.fg = 0
                elif 30 <= v <= 37 or 90 <= v <= 97:
                    self.fg = v
        elif fin == "r":
            self.top, self.bot = (n[0] - 1, n[1] - 1) if len(n) == 2 else (0, self.rows - 1)
            self.r = self.c = 0
        elif fin == "n" and n == [6]:
            if self.answer:
                self.reply += b"\x1b[%d;%dR" % (self.r + 1, self.c + 1 + self.lie)
        elif fin == "q":
            pass
        else:
            raise SystemExit(f"unexpected escape: CSI {par!r} {fin!r}")

    def feed(self, data):
        b = self.pending + data
        i = 0
        while i < len(b):
            x = b[i]
            if x == 27:
                if i + 1 >= len(b):
                    break
                k = b[i + 1]
                if k == ord("c"):  # a full reset: the PC's firmware sends one before the kernel
                    self.resize(self.rows, self.cols)
                    i += 2
                elif k == ord("7"):
                    self.saved = (self.r, self.c, self.fg)
                    i += 2
                elif k == ord("8"):
                    self.r, self.c, self.fg = self.saved
                    i += 2
                elif k == ord("["):
                    m = re.compile(rb"\x1b\[([0-9;?]*) ?([@-~])").match(b, i)
                    if not m:
                        break
                    self.csi(m[1].decode(), m[2].decode())
                    i = m.end()
                else:
                    raise SystemExit(f"unexpected escape: ESC {k:#x}")
                self.escapes += 1
                continue
            if x >= 0xC0:
                n = 2 if x < 0xE0 else 3 if x < 0xF0 else 4
                if i + n > len(b):
                    break
                self.put(b[i:i + n].decode("utf-8", "replace"))
                i += n
                continue
            if x == 13:
                self.c = 0
            elif x == 10:
                self.newline()
            elif x == 8:
                self.c = max(min(self.c, self.cols) - 1, 0)
            elif x >= 32:
                self.put(chr(x))
            i += 1
        self.pending = b[i:]

    def row(self, r):
        return "".join(ch for ch, _ in self.cell[r])

    def side(self):
        """The column of the sidebar's rule, None without a sidebar."""
        m = re.search(r"\u2502 \S+ registers ", self.row(0))
        return m.start() if m else None

    def text(self, r):
        """A row of the prompt's part of the screen (of all of it, where the panes are above)."""
        return self.row(r)[:self.side()].rstrip()

    def pane(self, r):
        """(text, its first column) of a row of the panes; ("", 0) if it is the prompt's."""
        x = self.side()
        if x is None:
            return (self.row(r).rstrip(), 0) if r < self.top else ("", 0)
        return self.row(r)[x + 2:].rstrip(), x + 2


class Session:
    def __init__(self, cmd, rows, cols, show):
        self.t = Term(rows, cols)
        self.show = show
        self.fd, slave = pty.openpty()
        self.p = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave, close_fds=True)
        os.close(slave)
        self.sent = 0
        self.fails = []
        self.raw = b""
        self.side_rows = 0

    def pump(self, wait):
        """Feed the terminal for up to `wait` s of silence; the bytes that arrived."""
        got = 0
        while select.select([self.fd], [], [], wait)[0]:
            try:
                d = os.read(self.fd, 4096)
            except OSError:
                break
            if not d:
                break
            got += len(d)
            self.raw += d
            self.t.feed(d)
            if self.t.reply:
                os.write(self.fd, self.t.reply)
                self.t.reply = b""
        return got

    def until(self, pred, secs, what):
        end = time.time() + secs
        while time.time() < end:
            self.pump(0.05)
            if pred():
                return True
            if self.p.poll() is not None:
                break
        self.fails.append(f"timed out waiting for {what}")
        return False

    def at_prompt(self, prompt):
        return self.t.text(self.t.r) == prompt.rstrip() and self.t.c == len(prompt)

    def type(self, s):
        # one key at a time, as typed: the UART is polled
        for ch in s.encode():
            os.write(self.fd, bytes([ch]))
            time.sleep(0.004)

    def line(self, s, prompt="asm> ", secs=20):
        """Type a line; wait for its answer and the next prompt. Returns the bytes received."""
        self.type(s)
        self.until(lambda: self.t.text(self.t.r).endswith(s.strip("\x15")[-6:].rstrip()) or not s, 5,
                   f"the echo of {s!r}")
        self.pump(0.1)
        n0 = len(self.raw)
        self.type("\r")
        self.until(lambda: len(self.raw) > n0 + 2 and self.at_prompt(prompt), secs, f"{prompt!r} after {s!r}")
        self.pump(0.15)
        self.look(s)
        self.sidebar(s)
        return len(self.raw) - n0

    def look(self, title):
        if self.show:
            print(f"---- {title}")
            for r in range(self.t.rows):
                print(f"|{self.t.row(r)}|")

    def check(self, ok, what):
        if self.show:
            print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            self.fails.append(what)

    def sidebar(self, after):
        """Where there is a sidebar: its rule is whole, and nothing touches it from the left."""
        t = self.t
        x = t.side()
        if x is None:
            return
        rule = [r for r in range(t.rows) if t.cell[r][x][0] == "\u2502"]
        want = self.side_rows or len(rule)
        self.side_rows = want
        if rule != list(range(want)) or want < 10:
            self.check(False, f"the sidebar's rule is whole after {after[:40]!r} (rows {rule} of {want})")
        touch = [r for r in range(t.rows) if t.cell[r][x - 1][0] != " "]
        if touch:
            self.check(False, f"the column left of the sidebar is empty after {after[:40]!r} (rows {touch})")

    def panes(self):
        return [self.t.pane(r)[0] for r in range(self.t.rows)]

    def reg(self, name, width):
        """(value text, colours of its cells) of a register in the pane."""
        for r in range(1, self.t.rows):
            row, x = self.t.pane(r)
            m = re.search(rf"(?:^|\s){name}\s+([0-9A-F]{{{width}}})(?:\s|$)", row)
            if m:
                return m[1], {self.t.cell[r][x + c][1] for c in range(m.start(1), m.end(1))}
        return None, set()

    def pane_row(self, pat):
        for r, row in enumerate(self.panes()):
            if re.search(pat, row):
                return r
        return None

    def stop(self):
        self.p.kill()
        self.p.wait()


RED, DIM = 91, 90


def families(arch):
    """The arm's catalog as `p` works through it: {class: [(spellings, summary, first example)]}. One
    page per run of records that differ only in the mnemonic."""
    src = open(os.path.join(ROOT, "Kernel", "Arch", arch.replace("-", "_"), "ArchAsmDoc.HC"),
               encoding="utf-8").read()
    raw = {v: [r.split("|") for r in re.search(rf'  {v} = "(.*)";\n', src)[1].split(";") if r]
           for v in ("arch_asm_doc_raw", "arch_asm_ex_raw")}
    ex = {r[0]: r[1].replace("~", ";") for r in raw["arch_asm_ex_raw"]}
    out, last = {}, None
    for r in raw["arch_asm_doc_raw"]:
        if r[1:] == last:
            out[r[2]][-1][0].append(r[0])
        else:
            out.setdefault(r[2], []).append(([r[0]], r[5], ex[r[0]]))
        last = r[1:]
    return out


def practise(s, a, arch):
    """`p`: the families, a page at a time below the panes, and the end of one."""
    t = s.t
    fam = families(arch)

    def seen():
        return [t.text(r) for r in range(t.top, t.rows)]

    s.line("p")
    got = {}
    for row in seen():
        if re.fullmatch(r"(  \S+ +\d+)+", row):
            got.update((k, int(n)) for k, n in re.findall(r"(\S+) +(\d+)", row))
    s.check(got == {k: len(v) for k, v in fam.items()}, f"p lists every family and its size ({got})")
    s.line("p nope")
    s.check("  p: no family 'nope'" in seen(), "p refuses a family there is not")
    pages = fam["shift"]
    for i, (names, summary, ex) in enumerate(pages):
        s.line("p Shift" if not i else "p")
        rows = seen()
        head = f"-- Shift {i + 1} of {len(pages)}: {summary}"[:t.cols]
        s.check(head in rows, f"the heading {head!r} is still on screen when the prompt is back")
        s.check("     " + " ".join(names) in rows, f"page {i + 1} names {names}")
        s.check("  e.g. " + ex in rows, f"page {i + 1} shows the example {ex!r}")
    s.line("p")
    s.check(f"  that is all {len(pages)} of Shift -- p lists the families" in seen(), "p says when a family is done")
    s.type("p shi\t")
    s.until(lambda: t.text(t.r) == "asm> p shift", 5, "Tab to complete a family after p")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U to clear the line")
    # ...and the point of it: type the instruction, watch the register
    for ln in a["shift"].split("\n"):
        s.line(ln)
    want = "0" * (a["width"] - 2) + "14"
    s.check(s.reg(a["reg"], a["width"]) == (want, {RED}), f"{ln}: {a['reg']} is 14 and red")
    s.line(a["set5"])


def calls_that_print(s):
    """`n` over calls that print: the text is still on screen, on rows of its own, and the panes hold."""
    t = s.t

    def below():
        return [t.text(r) for r in range(t.top, t.rows)]

    s.line("t HeyHo")
    seen = {}
    for _ in range(60):
        n0 = len(s.raw)
        s.line("n")
        new = s.raw[n0:]
        for word in (b"hey", b"no newline", b"many 29"):
            if word in new:
                seen[word.decode()] = below()
        if b"returned" in new or s.fails:
            break
    s.check(b"returned" in new, "n runs HeyHo to its end")
    for word in ("hey", "no newline", "many 29"):
        s.check(word in seen.get(word, []), f"n over a call that prints {word!r}: it is on screen, on a row of its own")
    s.check("registers" in t.pane(0)[0] and s.pane_row(r"memory at ") is not None,
            "the panes are in place after calls that print")


def full(s, a, arch, rows, cols):
    t = s.t
    w = a["width"]
    for ln in ('U0 Hey(){Print("hey\\n");}', 'U0 Ho(){Print("no newline");}',
               'U0 Many(){I64 i;for(i=0;i<30;i++)Print("many %d\\n",i);}', "U0 HeyHo(){Hey;Ho;Many;}"):
        s.line(ln, prompt="> ")
    s.line("AsmRepl;")
    side = t.side()
    if cols >= 104:
        s.check(side is not None and side >= 51 and (t.top, t.bot) == (0, t.rows - 1),
                f"a wide terminal has the panes in a sidebar (rule at {side}, region {t.top}..{t.bot})")
    else:
        s.check(side is None and t.top > 4 and t.bot == t.rows - 1,
                f"the prompt scrolls below the panes (region {t.top}..{t.bot})")
    s.check("registers" in t.pane(0)[0], "the register heading is on row 0")
    s.check(s.reg(a["reg"], w) == ("0" * w, {DIM, 97}), f"{a['reg']} is painted, zero, calm")
    mem = s.pane_row(r"^memory at " + a["scratch"] + r" = [0-9A-F]+")
    s.check(mem is not None, "the memory heading names the scratch register")
    mem = mem or 0
    top = t.top

    s.line(a["set5"])
    v, col = s.reg(a["reg"], w)
    s.check(v == "0" * (w - 1) + "5" and col == {RED}, f"{a['set5']}: {a['reg']} is 5 and red ({v} {col})")
    s.check(s.reg(a["sp"], w)[1] != {RED}, "sp did not change and is not red")

    n = s.line(a["store"])
    row = t.pane(mem + 1)[0]
    red = "".join(ch for ch, fg in t.cell[mem + 1] if fg == RED)
    s.check(re.match(r"^[0-9A-F]{8}: ", row) and red.startswith("05"),
            f"{a['store']}: the byte in the pane is 05 and red (red cells {red!r})")
    s.check(s.reg(a["reg"], w)[1] == {DIM, 97}, f"{a['reg']} is calm again after a line that left it alone")
    s.check(n < 700 or side is not None, f"a step repaints only what changed ({n} bytes)")

    n = s.line("frob")
    s.check("05" in "".join(ch for ch, fg in t.cell[mem + 1] if fg == RED), "a refused line keeps the red")
    s.check(n < 200 or side is not None, f"a refused line repaints nothing ({n} bytes)")

    # the editor: Up twice recalls the store, Down the refused line; Left edits inside a line
    s.type("\x1b[A\x1b[A")
    s.until(lambda: t.text(t.r) == "asm> " + a["store"], 5, "Up Up to recall the store")
    s.type("\x1b[B")
    s.until(lambda: t.text(t.r) == "asm> frob", 5, "Down to recall frob")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U to clear the line")
    s.type("fob\x1b[D\x1b[Dr")
    s.until(lambda: t.text(t.r) == "asm> frob" and t.c == 7, 5, "Left Left r to insert")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U to clear the line")
    one, whole, many, names = a["tab"]
    s.type(one + "\t")
    s.until(lambda: t.text(t.r) == "asm> " + whole, 5, f"Tab to complete {one!r} to {whole!r}")
    s.type("\x15" + many + "\t")
    s.until(lambda: names in (t.text(r) for r in range(t.top, t.rows)) and t.text(t.r) == "asm> " + many, 5,
            f"Tab to list {names!r} and redraw the line")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U to clear the line")

    s.line("d " + a["sp"])
    s.check(s.pane_row(r"^memory at " + a["sp"] + " = ") == mem, "d sp points the memory pane at sp")
    s.line("d 7f000000" if w == 8 else "d 4000000000")
    s.check("cannot read" in t.pane(mem + 1)[0], f"an unreadable address says so in the pane ({t.pane(mem + 1)[0]!r})")
    s.line("d")
    s.check(re.match(r"^[0-9A-F]{8}: .*\b05\b", t.pane(mem + 1)[0]), "d goes back to the scratch memory")

    s.line(a["fault"])
    s.check(any("FAULT" in t.text(r) for r in range(t.top, t.rows)), "a fault is named in the prompt's region")
    s.check(s.reg(a["reg"], w)[0] == "0" * (w - 1) + "5", "the registers survive the fault")

    before = s.panes()
    s.line("list", secs=30)
    s.check(s.panes() == before, "a long listing scrolls below the panes, not over them")
    # the prompt is on the last row now, so every line scrolls a sidebar away: what a step costs from here on
    n = s.line(a["set5"])
    s.check(s.panes() == before, "a line on a full screen leaves the panes as they were")
    most = 700 if side is None else a["repaint"]
    s.check(t.r == t.rows - 1 and n < most, f"a step on a full screen sends under {most} bytes ({n}, prompt on row {t.r})")
    practise(s, a, arch)

    # u and t: a function's name by Tab, its code below the panes, a step in the register pane
    before = s.panes()
    s.type("u StrLe\t")
    s.until(lambda: t.text(t.r) == "asm> u StrLen", 5, "Tab to complete a function after u")
    s.line("")
    code = [r for r in range(t.top, t.rows) if re.match(r"^  [0-9A-F]{8}: [0-9A-F]+ +\S", t.text(r))]
    want = min(10, t.rows - t.top - 2)
    s.check(len(code) == want and any(t.text(r) == "asm> u StrLen" for r in range(t.top, t.rows)),
            f"u StrLen shows {want} instructions, all still on screen under the line typed ({len(code)})")
    s.check(s.panes() == before, "u leaves the panes alone")
    first = t.text(code[0]) if code else "?"
    s.line("t StrLen " + a["scratch"])
    seen = [t.text(r) for r in range(t.top, t.rows)]
    typed = "asm> t StrLen " + a["scratch"]
    s.check(typed in seen and first in seen[seen.index(typed):], "t shows StrLen's first instruction below the line typed")
    s.line("t")
    s.check(s.reg(a["sp"], w)[1] == {RED}, "a traced step moves sp, red in the pane")
    s.line("n")
    s.check(any(t.text(r) == "asm> n" for r in range(t.top, t.r))
            and re.match(r"^  [0-9A-F]{8}: [0-9A-F]+ +\S", t.text(t.r - 1)),
            "n shows the next instruction above the prompt")

    calls_that_print(s)
    s.line(a["set5"])

    if side is not None:
        # dragged narrow, the sidebar becomes panes above the prompt; dragged back, a sidebar again
        for r1, c1 in ((35, 80), (rows, cols)):
            t.resize(r1, c1)
            os.write(s.fd, b"\x1b[48;%d;%d;0;0t" % (r1, c1))
            s.until(lambda: t.bot == r1 - 1 and (t.top > 4) == (c1 == 80) and s.at_prompt("asm> ")
                    and (t.side() is None) == (c1 == 80) and s.reg(a["reg"], w)[0] == "0" * (w - 1) + "5", 10,
                    f"a relayout at {r1}x{c1}")
            s.pump(0.2)
            s.look(f"{r1}x{c1}")
            s.side_rows = 0
            s.line("frob")
    # the terminal is dragged taller, and says so in band (mode 2048)
    s.side_rows = 0
    t.resize(rows + 10, cols)
    os.write(s.fd, b"\x1b[48;%d;%d;0;0t" % (rows + 10, cols))
    s.until(lambda: t.bot == rows + 9 and t.top >= top and s.at_prompt("asm> "), 10, "a relayout after a resize")
    s.pump(0.2)
    s.look("resized")
    s.check(s.reg(a["reg"], w)[0] == "0" * (w - 1) + "5", "the panes are back after a resize")

    s.line("q", prompt="> ")
    s.check((t.top, t.bot) == (0, t.rows - 1), "q gives the whole screen back")
    s.check(not any(" registers   " in t.row(r) or "\u2502" in t.row(r) for r in range(t.rows)), "q takes the panes away")
    s.line("1+2;", prompt="> ")
    s.check(any(t.text(r) == "ans=3" for r in range(t.rows)), "HolyC answers after q")
    s.line("AsmRepl;")
    s.check(s.reg(a["reg"], w)[0] == "0" * (w - 1) + "5", "a second AsmRepl has the registers kept")

    e = t.escapes
    s.line("q", prompt="> ")
    s.line("AsmRepl(0);")
    e = t.escapes
    s.line(a["set5"])
    s.check(t.escapes == e and (t.top, t.bot) == (0, t.rows - 1), "AsmRepl(0) is plain on a terminal that answers")


def plain(s, a, arch):
    t = s.t
    t.answer = False
    # typed ahead of the probe, and read by it: it must come back, in order
    s.type("AsmRepl;\r" + a["set5"] + "\r")
    s.until(lambda: any(t.text(r) == f"  {a['reg']}=5" for r in range(t.rows)), 20, "the typed-ahead line's answer")
    s.until(lambda: s.at_prompt("asm> "), 10, "the plain prompt")
    e = t.escapes
    s.check(b"\x1b[6n" in s.raw, "the size was asked for")
    s.check((t.top, t.bot) == (0, t.rows - 1), "no answer: no scroll region")
    s.line(a["store"])
    s.line("r")
    s.check(any(re.match(rf"^.*\b{a['reg']}=5\b", t.text(r)) for r in range(t.rows)), "r prints the registers")
    names, summary, ex = families(arch)["shift"][0]
    s.line("p shift")
    rows = [t.text(r) for r in range(t.rows)]
    s.check("     " + " ".join(names) in rows and "  e.g. " + ex in rows, "p shows a page in the plain mode")
    s.check(t.escapes == e, "no escape codes after the probe")
    s.line("q", prompt="> ")


def holyc(s, a):
    """The editor at the HolyC prompt."""
    t = s.t
    cols = t.cols

    def shows(want, what, col=None):
        s.until(lambda: t.text(t.r) == want and (col is None or t.c == col), 5, what)
        s.look(what)

    def has(text):
        return any(t.text(r) == text for r in range(t.rows))

    def clear():
        s.type("\x15")
        s.until(lambda: s.at_prompt("> "), 5, "Ctrl-U to clear the line")

    s.check(b"\x1b[6n" not in s.raw.split(b"HolyC prompt:")[1], "nothing is asked of the terminal at boot")
    e = t.escapes
    s.line("I64 ZebraTwice(I64 x){return x*2;}", prompt="> ")
    s.type("ZebraTwice(4);\x7f\x7f\x7f\x7f")
    shows("> ZebraTwice", "Backspace four times", 12)
    s.type("(21);\r")
    s.until(lambda: has("ans=42") and s.at_prompt("> "), 10, "ans=42 after Backspace")
    s.check(t.escapes == e, "typing and Backspace send no escape code")

    # typed past the right edge BEFORE any editing key: the terminal wrapped it, then Left
    wide = "0" + "+1" * ((cols + 20) // 2) + ";"
    s.type(wide)
    s.until(lambda: t.c == (2 + len(wide)) % cols, 5, "the wide line to wrap")
    row = t.r
    s.type("\x1b[D")
    s.until(lambda: t.r == row - 1 and t.text(t.r).startswith("> ") and t.text(t.r + 1) == "", 5,
            "the wrapped line to be redrawn on one row")
    s.look("wide line, Left")
    s.type("\x1b[H9+\r")
    n = 9 + wide.count("+")
    s.until(lambda: has(f"ans={n}") and s.at_prompt("> "), 10, f"ans={n} from the edited wide line")
    s.look("wide line run")

    # history: arrows, and an abandoned recall
    s.type("\x1b[A")
    s.until(lambda: t.text(t.r).startswith("> ") and t.text(t.r).endswith("+1") or t.text(t.r).endswith("+1;"), 5,
            "Up to recall the wide line")
    s.check(t.text(t.r).startswith("> ") and t.c < cols, "a recalled wide line stays on one row")
    s.type("\x1b[A")
    shows("> ZebraTwice(21);", "Up Up to recall the call", 19 - 2)
    s.type("\x1b[D\x1b[D\x7f\x7f33")
    shows("> ZebraTwice(33);", "Left and Backspace inside the line", 15)
    s.type("\x1b[F\r")
    s.until(lambda: has("ans=66") and s.at_prompt("> "), 10, "ans=66 from the edited recall")
    s.type("\x1b[A\x1b[A\x1b[A\x03")
    s.until(lambda: s.at_prompt("> "), 5, "Ctrl-C to give the line up")
    s.pump(0.3)
    s.check(s.at_prompt("> "), "Ctrl-C ran nothing")
    s.type("\x1b[A")
    shows("> ZebraTwice(33);", "Up after Ctrl-C to start from the last line")
    clear()

    # Tab over the symbol table
    s.type("1+Zeb\t")
    shows("> 1+ZebraTwice", "Tab to complete a function defined at the prompt")
    s.type("(1);\r")
    s.until(lambda: has("ans=3") and s.at_prompt("> "), 10, "ans=3 from the completed line")
    s.type("Zeb(8);" + "\x1b[D" * 4 + "\t")
    shows("> ZebraTwice(8);", "Tab inside a line to keep what is right of the cursor", 12)
    clear()
    s.type("StrLe\t")
    shows("> StrLen", "Tab to complete a kernel function")
    clear()
    s.type("Str\t")
    s.until(lambda: any(re.search(r"\bStrLen\b", t.text(r)) for r in range(t.rows)) and t.text(t.r) == "> Str", 5,
            "Tab to list the Str functions and redraw the line")
    s.look("Str Tab")
    clear()
    s.type("swa\t")
    s.pump(0.3)
    s.check(t.text(t.r) == "> swa", "Tab does not complete mnemonics at the HolyC prompt")
    clear()

    # a block, with the editor in use
    n0 = len(s.raw)
    s.type("\x02I64 Blk()\n{\n  return 77;\n}\nBlk;\n\x03")
    s.until(lambda: b"ans=77" in s.raw[n0:] and s.at_prompt("> "), 10, "ans=77 from a source block")
    n0 = s.raw.count(b"> ")
    s.type("5;\r\n6;\r\n")
    s.until(lambda: has("ans=6") and s.at_prompt("> "), 10, "ans=6 from CR LF lines")
    s.pump(0.3)
    s.check(s.raw.count(b"> ") == n0 + 2, "CR LF ends one line, not two")

    # each prompt has its own Tab; the history is shared
    one, whole = a["tab"][:2]
    s.line("AsmRepl;")
    s.type(one + "\t")
    shows("asm> " + whole, "Tab to complete a mnemonic in AsmRepl")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U in AsmRepl")
    s.line("q", prompt="> ")
    s.type("Zeb\t")
    shows("> ZebraTwice", "Tab to complete HolyC again after q")
    clear()

    # a fault leaves the editor working
    s.line("*(0x7f000000(I64 *))=1;" if a["width"] == 8 else "*(0x4000000000(I64 *))=1;", prompt="> ")
    s.check(any("fault in that line" in t.text(r) for r in range(t.rows)), "the fault is reported")
    s.type("\x1b[A\x1b[B5+6;\r")
    s.until(lambda: has("ans=11") and s.at_prompt("> "), 10, "ans=11 after a fault")


def holyc_silent(s, a):
    t = s.t
    t.answer = False
    s.line("1+2;", prompt="> ")
    s.type("99\x7f\x7f1234\x15")
    s.until(lambda: s.at_prompt("> "), 5, "Backspace and Ctrl-U")
    s.check(t.escapes == s.boot_escapes, "Backspace and Ctrl-U send no escape code")
    s.type("\x1b[A\x1b[D\x7f7\r")
    s.until(lambda: any(t.text(r) == "ans=8" for r in range(t.rows)) and s.at_prompt("> "), 10,
            "ans=8 from a recalled and edited line")
    for _ in range(2):
        s.type("\x1b[A\r")
        s.pump(0.8)
    s.check(s.raw.count(b"\x1b[6n") == 1, "a terminal that does not answer is asked once")


def narrow(s, a):
    """A sidebar that leaves the text about fifty columns."""
    t = s.t
    s.line("AsmRepl;")
    x = t.side()
    s.check(x is not None and 51 <= x < 60, f"25x102 has a sidebar (rule at {x})")
    x = x or 50
    s.line(a["set5"])
    s.check(s.reg(a["reg"], a["width"]) == ("0" * (a["width"] - 1) + "5", {RED}), f"{a['reg']} is 5 and red")
    before = s.panes()
    s.line("?")
    rows = [t.text(r) for r in range(t.rows)]
    s.check("  Up/Down recall lines, Tab completes a mnemonic or a family, Ctrl-U clears the line."
            in re.sub(r"\n    (?=\S)", " ", "\n".join(rows)).split("\n"), "the help breaks its lines between words")
    s.line("list", secs=30)
    s.line("p shift")
    s.check(s.panes() == before, "a long listing scrolls beside the panes, not over them")
    # a list of candidates scrolls the sidebar too, and no new prompt follows it
    s.type("s\t")
    s.until(lambda: t.text(t.r) == "asm> s" and s.panes() == before, 5, "the sidebar repaired after Tab's list")
    s.sidebar("Tab")
    s.type("\x15" + "z" * 60)
    s.until(lambda: t.text(t.r).endswith("zzzz") and t.c == x - 2, 5, "a long line to scroll inside its column")
    s.sidebar("a long line")
    s.type("\x15")
    s.until(lambda: s.at_prompt("asm> "), 5, "Ctrl-U to clear the line")
    s.type("\x03")
    s.pump(0.3)
    s.check(s.panes() == before, "Ctrl-C keeps the sidebar")
    s.line("q", prompt="> ")
    s.line('"0123456789012345678901234567890123456789012345678901234567890123456789\\n";', prompt="> ")
    s.check(any(t.text(r) == "0123456789" * 7 for r in range(t.rows)), "after q a line has the whole width again")


def small(s, a):
    t = s.t
    s.line("AsmRepl;")
    s.check(any("too small" in t.text(r) for r in range(t.rows)), "a small terminal is told so")
    s.check((t.top, t.bot) == (0, t.rows - 1), "and gets no scroll region")
    s.line(a["set5"])
    s.check(any(t.text(r) == f"  {a['reg']}=5" for r in range(t.rows)), "and the plain mode works")


def main():
    av = sys.argv[1:]
    rows, cols, show, mode, regions, erases = 25, 80, False, "full", True, True
    lie = 0
    while av and av[0].startswith("--"):
        o = av.pop(0)
        if o == "--size":
            rows, cols = map(int, av.pop(0).split("x"))
        elif o == "--show":
            show = True
        elif o == "--no-answer":
            mode = "plain"
        elif o == "--no-region":
            regions = False
        elif o == "--no-erase":
            erases = False
        elif o == "--narrow":
            mode, rows, cols = "narrow", 25, 102
        elif o == "--holyc":
            mode = "holyc"
        elif o == "--lie":
            mode, lie = "holyc", 40
        elif o == "--holyc-silent":
            mode = "silent"
        elif o == "--small":
            mode, rows, cols = "small", 12, 60
        else:
            raise SystemExit(__doc__)
    if len(av) < 4 or av[2] != "--" or av[0] not in ARMS:
        raise SystemExit(__doc__)
    a = ARMS[av[0]]
    s = Session([*av[3:], "-kernel", av[1]], rows, cols, show)
    s.t.regions = regions
    s.t.lie = lie
    s.t.erases = erases
    try:
        if s.until(lambda: b"HolyC prompt:" in s.raw and s.at_prompt("> "), 60, "the HolyC prompt"):
            s.boot_escapes = s.t.escapes
            if mode == "full":
                full(s, a, av[0], rows, cols)
            elif mode == "plain":
                plain(s, a, av[0])
            else:
                {"small": small, "narrow": narrow, "holyc": holyc, "silent": holyc_silent}[mode](s, a)
    finally:
        s.stop()
    for f in s.fails:
        print(f"asm-ui {av[0]} {mode} {rows}x{cols}: FAIL {f}")
    if s.fails:
        print("---- the screen at the end")
        for r in range(s.t.rows):
            print("|" + s.t.row(r).rstrip())
        return 1
    print(f"asm-ui {av[0]} {mode} {rows}x{cols}: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
