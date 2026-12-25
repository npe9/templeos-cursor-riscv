#!/usr/bin/env python3
"""`u` (disassemble) and `t` (trace) at a booted stack arm's asm prompt, judged by GNU binutils.

usage: check_stk_asm_dis.py [--control] ARCH KERNEL.ELF MAP -- QEMU ARGS...

MAP is HOLYC_MAP's "offset name" list for the image, offsets from _binary_blob_bin_start.

`u` prints an address, the instruction's bytes and its text. Three sources of code:
  * every enc row of tests/isa/<isa>.tsv, put in memory by the guest's own assembler;
  * host-compiled kernel functions, chosen so that every shape of instruction in the image (its
    objdump text without the numbers) is read, each function up to its first return;
  * functions the guest compiler makes at the prompt.
For each line GNU as assembles the guest's TEXT, and objdump must print the same for the result as for
the guest's BYTES. Two encodings of one instruction therefore agree, and a wrong register, size,
condition, displacement or length does not. The kernel's bytes are also compared with the ELF.

`t` steps functions compiled at the prompt to their return. The answer must be the one a plain call
gives, every step must be at an instruction `u` lists for that function or one it calls, and both ways
of a branch must be seen. Then a function that faults and one that halts: each must say FAULT and
leave the prompt working.

`n` walks the same calls and one that prints, and never shows an instruction outside the function
itself, where `t` must (or `n` was never tested); same answers. A call that faults or never ends
says FAULT, twice running, and leaves the trace at the call.

--control judges each line's text against the NEXT line's bytes: it must go red.
"""
import os
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from check_stk_asm_examples import Dead, Guest  # noqa: E402

ARMS = {
    "m68k": dict(pfx=os.environ.get("M68K_PREFIX", "m68k-elf-"), as_=["-mcpu=68040"], head="", od=["-m", "m68k:68040"],
                 pad=".balignw 32,0x4e71", ret=r"rts|jmp \(%a1\)", data=r"\.short|\.long", halt="stop #0x2000", bad="0x60000000"),
    "x86-64": dict(pfx=os.environ.get("X86_PREFIX", "x86_64-elf-"), as_=["--64"], head=".intel_syntax noprefix\n",
                   od=["-m", "i386:x86-64", "-M", "intel"], pad=".balign 32,0x90", ret=r"ret", data=r"\(bad\)|\.byte",
                   halt="hlt", bad="0x4000000000"),
    "arm64": dict(pfx=os.environ.get("A64PREFIX", "aarch64-elf-"), as_=[], head="", od=["-m", "aarch64"],
                  pad=".balign 32", ret=r"ret", data=r"\.inst|udf|\.word", halt="wfi", bad="0x4000000000"),
}
LINE = re.compile(r"  ([0-9A-F]{8,16}): ([0-9A-F]+) +(\S.*?)(?:  <(\w+)>)?$")
SOURCE = [
    "I64 Ta(I64 n){I64 i,s=0; for (i=0;i<n;i++) if (i&1) s+=i*3; else s-=i; return s;}",
    "I64 Tb(I64 a,I64 b){return Ta(a)*100+b;}",
    "I64 Tc(I64 a,I64 b){return a/b+(a%b<<4)+(a>>1);}",
    "I64 Td(I64 a){F64 f=a; f=f*2.5+1.0; if (f>10.0) return f; return -1;}",
    "I64 tg=7; I64 Te(I64 a){U8 b[8]; b[1]=a; tg+=b[1]; switch (a) {case 1: return 10; case 2: return tg;} return 0;}",
    "I64 Tp(I64 *p){return *p+1;}",
    "I64 Tn(I64 a){Print(\"n=%d\\n\",a); return Tb(a,1)+Ta(a);}",
    "I64 Tq(I64 *p){return Tp(p)+1;}",
    "I64 Tl(I64 a){while (a) a|=1; return a;}",
    "I64 Tm(I64 a){return Tl(a)+1;}",
    "I64 Tw(I64 n){U8 b[400]; b[0]=n; return Tw(n+1)+b[0];}",
    "I64 Tr(I64 n){U8 b[1500]; b[0]=n; return Tr(n+1)+b[0];}",
]
CALLS = [("Ta", [5]), ("Tb", [4, 9]), ("Tc", [100, 7]), ("Td", [9]), ("Td", [1]), ("Te", [2])]
CALL = r"call|jsr|bsr|blr? "
STEPS = 6000


def run(cmd):
    p = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if p.returncode:
        raise SystemExit("asm-dis: %s failed:\n%s" % (cmd[0], p.stderr[:1500]))
    return p.stdout


def objdump(arm, args):
    out = {}
    for l in run([arm["pfx"] + "objdump", "-z", *args]).splitlines():
        p = l.split("\t")
        if len(p) >= 3 and p[0].endswith(":"):
            t = " ".join(p[2:])
            out[int(p[0].strip()[:-1], 16)] = (p[1].replace(" ", ""), re.sub(r"\s+", " ", re.sub(r"\s*(//|;|#(?= 0x)).*", "", t)).strip())
    return out


def shape(t):
    t = re.sub(r"<.*", "", t)
    t = re.sub(r"-?\b0x[0-9a-f]+|(?<![%\w])-?\d+", "N", t)
    return re.sub(r"%[ad]\d|%fp\b|%sp", "R", re.sub(r"\b[xw]\d+|\br\d+\b|\br[a-ds][xpi]l?\b", "R", t))


def dotted(text, addr):
    """The absolute addresses of a branch or PC-relative operand, as `. + d`, which GNU as can place."""
    # GNU as takes a PC-relative index's 8-bit displacement as a number, from the extension word
    t = re.sub(r"\((0x[0-9A-F]+),%pc,", lambda m: "%d(%%pc," % (int(m[1], 16) - addr - 2), text)
    if t != text:
        return t

    def rel(m):
        d = int(m[2], 16) - addr
        return "%s. %s %d%s" % (m[1], "+-"[d < 0], abs(d), m[3])
    for pat in (r"(\()(0x[0-9A-F]+)((?:\.l)?,%pc)", r"^((?:j\w+|call|b\w*(?:\.\w+)?|db\w+ %d\d,|cbn?z \w+,|adr \w+,) ?)(0x[0-9A-F]+)()$"):
        t = re.sub(pat, rel, text)
        if t != text:
            return t
    return text


def judge(arm, rows, control):
    """rows: (where, addr, bytes hex, text). The complaints."""
    bad = []
    with tempfile.TemporaryDirectory() as d:
        texts, codes = [arm["head"]], []
        for i, (_, addr, code, text) in enumerate(rows):
            texts.append("%s\n%s" % (arm["pad"], dotted(text, addr)))
            code = rows[(i + 1) % len(rows)][2] if control else code
            codes.append("%s\n.byte %s" % (arm["pad"], ",".join("0x" + code[k:k + 2] for k in range(0, len(code), 2))))
        dumps = []
        for name, body in (("text", texts), ("code", codes)):
            open(f"{d}/{name}.s", "w").write("\n".join(body) + "\n" + arm["pad"] + "\n")
            p = subprocess.run([arm["pfx"] + "as", *arm["as_"], f"{d}/{name}.s", "-o", f"{d}/{name}.o"], capture_output=True, text=True)
            if p.returncode:
                lines = "\n".join(body).split("\n")
                for m in list(re.finditer(r"\.s:(\d+): Error: (.*)", p.stderr))[:20]:
                    bad.append("GNU as refuses %r: %s" % (lines[int(m[1]) - 1], m[2]))
                return bad or [p.stderr[:500]]
            dumps.append(objdump(arm, ["-D", "-j", ".text", *arm["od"], f"{d}/{name}.o"]))
        for i, (where, addr, code, text) in enumerate(rows):
            a, b = (x.get(i * 32, ("", "nothing"))[1] for x in dumps)
            if same(a) != same(b):
                bad.append("%s %X: %s is %r, `u` says %r" % (where, addr, code, b, text))
    return bad


def same(t):
    # m68k: GNU as writes `add.l #5,%d0` as addi or addq, and `cmp.l #5,..` as cmpi: one meaning
    # x86-64: an idle REX prefix, and a displacement of 0, as the back end writes them
    t = re.sub(r"^rex |\+0x0(?=\])", "", t)
    # m68k: 0(%sp) is (%sp), which GNU as writes for both
    t = re.sub(r"@\(0\)", "@", t)
    t = re.sub(r"^(add|sub|cmp|and|or|eor)[iq]([bwl]) #", r"\1\2 #", t)
    return re.sub(r"\s*<.*", "", t)


class Session:
    def __init__(self, arch, elf, mapf, qemu, control):
        self.arch, self.arm, self.control = arch, ARMS[arch], control
        self.elf, self.mapf = elf, mapf
        self.g = Guest([*qemu, "-kernel", elf])
        self.bad, self.rows, self.note = [], [], []

    def holyc(self, lines):
        for l in lines:
            # a piece at a time, each after the last one's echo: the UART has no flow control
            for k in range(0, len(l), 64):
                self.g.p.stdin.write(l[k:k + 64].encode())
                self.g.p.stdin.flush()
                self.g.wait(re.escape(l[k:k + 64].encode()) + rb"$", 10, "the echo of " + repr(l[k:k + 64]))
            self.g.p.stdin.write(b"\r")
            self.g.p.stdin.flush()
            out = self.g.wait(rb"\n> $", 20, repr(l[:60]))
            if re.search(r"ERROR|Error|fault|refuse|does not", out):
                self.bad.append("the prompt refuses %r: %s" % (l[:100], out[-300:]))
        return out

    def listing(self, where, arg):
        out = []
        for l in self.g.cmd("u " + arg):
            m = LINE.match(l)
            if m:
                out.append((where, int(m[1], 16), m[2], m[3], m[4]))
            elif l.strip():
                self.bad.append("u %s prints %r" % (arg, l))
        for a, b in zip(out, out[1:]):
            if a[1] + len(a[2]) // 2 != b[1]:
                self.bad.append("u %s: %X is %d bytes long and the next line is %X" % (arg, a[1], len(a[2]) // 2, b[1]))
        return out

    def to_return(self, name):
        """A function's lines up to its first return."""
        out = self.listing(name, "%s 180" % name)
        self.listed |= {r[1] for r in out}
        ends = [i for i, r in enumerate(out) if re.fullmatch(self.arm["ret"], r[3])]
        if not ends:
            self.bad.append("u %s shows no return" % name)
            return []
        return out[:ends[0] + 1]

    def keep(self, rows):
        for r in rows:
            if r[3].startswith(".byte"):
                self.bad.append("%s %X: %s is printed as data" % (r[0], r[1], r[2]))
            else:
                self.rows.append(r[:4])

    def tables(self):
        """The enc rows, assembled by the guest, some to a block."""
        rows, blocks = [], [[]]
        for l in open(f"{ROOT}/tests/isa/{self.arch}.tsv"):
            f = l.rstrip("\n").split("\t")
            if f[0] == "enc":
                rows.append(f)
        for f in rows:
            if sum(len(x[2]) + 2 for x in blocks[-1]) + len(f[2]) > 700:
                blocks.append([])
            blocks[-1].append(f)
        self.holyc(["asm { E%d:: ISA %s; %s }" % (i, self.arch, "; ".join(f[2] for f in b)) for i, b in enumerate(blocks)])
        self.g.cmd("AsmRepl(0);")
        for i, b in enumerate(blocks):
            n = sum(len([x for x in f[2].split(";") if x.strip()]) for f in b)
            got = self.listing("table block %d" % i, "E%d %X" % (i, n))
            self.keep(got)
            want = "".join(re.sub(r"\s", "", f[1]).upper() for f in b)
            if "".join(r[2] for r in got) != want:
                self.bad.append("table block %d: `u` shows other bytes than the rows'" % i)
        self.note.append("%d table rows" % len(rows))

    def kernel(self):
        """Host-compiled functions, enough to meet every shape."""
        syms = run([self.arm["pfx"] + "nm", self.elf])
        base = int(re.search(r"(\w+) \w _binary_blob_bin_start", syms)[1], 16)
        fns = sorted((int(o, 16) + base, n) for o, n in (l.split() for l in open(self.mapf)))
        dump = objdump(self.arm, ["-D", "-j", ".user_blob", *self.arm["od"], self.elf])
        addrs = sorted(dump)
        at = {a: i for i, a in enumerate(addrs)}
        seen, pick = {}, []
        for (a, n), (end, _) in zip(fns, fns[1:]):
            if a not in at or n == "RVTrapRecoverArm":  # x86-64 patches that one at boot
                continue
            body = []
            for i in range(at[a], min(at[a] + 400, len(addrs))):
                if addrs[i] >= end:
                    break
                body.append(addrs[i])
                if re.fullmatch(self.arm["ret"], dump[addrs[i]][1].split(" ")[0]):
                    pick.append((a, n, body))
                    break
        todo = []
        for a, n, body in sorted(pick, key=lambda p: -len(p[2])):
            new = {shape(dump[x][1]) for x in body} - set(seen)
            if new:
                todo.append((a, n, body))
                seen.update(dict.fromkeys(new))
        lines = 0
        for a, n, body in todo:
            got = self.listing(n, "%X %X" % (a, len(body)))
            lines += len(got)
            if [r[1] for r in got] != body:
                self.bad.append("%s: `u` and objdump divide the code differently at %X" % (
                    n, next((x for x, r in zip(body, got) if r[1] != x), a)))
                continue
            for r in got:
                # objdump prints m68k words, arm64 a word value; both in the text's order or reversed
                raw = dump[r[1]][0].upper()
                if self.arch == "arm64":
                    raw = "".join(raw[k:k + 2] for k in (6, 4, 2, 0))
                if not raw.startswith(r[2][:len(raw)]):
                    self.bad.append("%s %X: `u` shows %s, the ELF has %s" % (n, r[1], r[2], raw))
            self.keep([r for r in got if not re.match(self.arm["data"], dump[r[1]][1])])
        self.note.append("%d kernel functions, %d instructions, %d shapes" % (len(todo), lines, len(seen)))

    def trace(self, name, args, key="t"):
        """Step name(args) to its return with `t` or `n`: the answer and the (address, text) of every step."""
        out = self.g.cmd("t %s %s" % (name, " ".join("%X" % a for a in args)))
        steps = []
        while len(steps) < STEPS:
            m = LINE.match(out[-1]) if out else None
            if not m:
                break
            steps.append((int(m[1], 16), m[3]))
            out = self.g.cmd(key)
            self.said += [x for x in out if x.startswith("n=")]
        return out, steps

    def regs(self):
        return {k: int(v, 16) for k, v in re.findall(r"(\w+)=([0-9A-F]+)", " ".join(self.g.cmd("r")))}

    def whole(self, name):
        """The addresses of a function's instructions. m68k leaves a switch by a return's `jmp (%a1)`,
        which the return alone has after the `lea` that drops the frame."""
        rows, own = self.listing(name, "%s 180" % name), set()
        for a, b in zip([None] + rows, rows):
            own.add(b[1])
            if re.fullmatch(self.arm["ret"], b[3]) and (b[3] != "jmp (%a1)" or a[3].startswith("lea ")):
                break
        return own

    def overs(self, sp0):
        """`n` stays in the function it is in, and gives the answer."""
        left = total = 0
        for name, args in [*CALLS, ("Tn", [3])]:
            own = self.whole(name)
            self.said = []
            out, steps = self.trace(name, args, "n")
            total += len(steps)
            m = re.match(r"  returned ([0-9A-F]+)$", out[-1] if out else "")
            if not m:
                self.bad.append("n %s %s did not return after %d steps: %r" % (name, args, len(steps), out[-3:]))
                continue
            self.want.append((name, args, int(m[1], 16)))
            away = {a for a, _ in steps} - own
            if away:
                self.bad.append("n %s stops at %X, outside it" % (name, min(away)))
            if self.sp() != sp0:
                self.bad.append("n %s: sp is not back after the return" % name)
            if name == "Tn" and self.said != ["n=3"]:
                self.bad.append("n over Print should print n=3 once: %r" % self.said)
            if name == "Tb":
                left = len({a for a, _ in self.trace(name, args)[1]} - own)
        if not left:
            self.bad.append("t Tb never leaves Tb, so n staying in it shows nothing")
        # after the call every register is what `t`, stepping all the way through it, leaves
        after = {}
        for key in "nt":
            out = self.g.cmd("t Tb 4 9")
            m = LINE.match(out[-1])
            # the code makes a call through a register, so no name is on it: the first call is Ta's
            while m and not re.match(CALL, m[3]):
                out = self.g.cmd("t")
                m = LINE.match(out[-1])
            end = m and int(m[1], 16) + len(m[2]) // 2
            for k in range(1 if key == "n" else 3000):
                out = self.g.cmd(key)
                n = LINE.match(out[-1])
                if not n or int(n[1], 16) == end:
                    break
            if not n or int(n[1], 16) != end:
                self.bad.append("%s over the call of Ta should reach the instruction after it: %r" % (key, out))
            elif key == "t" and not k:
                self.bad.append("t is past the call of Ta in one step: that was no call")
            after[key] = self.regs()
        diff = {k: "%X, not %X" % (v, after["t"][k]) for k, v in after["n"].items() if v != after["t"][k]}
        if diff:
            self.bad.append("n over the call of Ta leaves other registers than t through it: %s" % diff)
        for name, arg, why in (("Tq", self.arm["bad"][2:], "faults"), ("Tm", "1", "never ends")):
            out = self.g.cmd("t %s %s" % (name, arg))
            for _ in range(60):
                last, out = out[-1], self.g.cmd("n")
                if any("FAULT" in x for x in out) or not LINE.match(out[-1]):
                    break
            r0 = self.regs()
            for again in (out, self.g.cmd("n")):
                if not any("FAULT" in x for x in again) or "  inside the call, at" not in again or again[-1] != last:
                    self.bad.append("n over a call that %s should FAULT and stay at the call: %r" % (why, again))
            if self.regs() != r0:
                self.bad.append("n over a call that %s changes registers" % why)
            if why == "never ends" and "timed out" not in " ".join(out):
                self.bad.append("n over a call that never ends does not say so: %r" % out)
            into = LINE.match(self.g.cmd("t")[-1])
            if not into or int(into[1], 16) not in self.whole("Tp" if name == "Tq" else "Tl"):
                self.bad.append("t after that FAULT does not go into the call: %r" % (into and into[0]))
        # near the end of the stack a call is not run whole
        out = self.g.cmd("t Tw 1")
        for _ in range(600):
            m = LINE.match(out[-1])
            if not m or re.match(CALL, m[3]) and int(sp0, 16) - int(self.sp(), 16) > 6144:
                break
            out = self.g.cmd("t")
        out = self.g.cmd("n")
        if "too few to run a call" not in " ".join(out):
            self.bad.append("n with little stack left should not run the call whole: %r" % out)
        self.g.cmd("t Ta 0")
        if self.trace_end() != "returned" or "goes on with a trace" not in " ".join(self.g.cmd("n")):
            self.bad.append("n with no trace under way should say how to start one")
        self.note.append("%d steps with n" % total)

    def traces(self):
        lists, self.said = {}, []
        for name in ("Ta", "Tb", "Tc", "Td", "Te"):
            lists[name] = self.to_return(name)
            self.keep(lists[name])
            if name == "Tb" and "Ta" not in [r[4] for r in lists[name]]:
                self.bad.append("u Tb does not name Ta, which it calls")
        total = 0
        for name, args in CALLS:
            r0 = self.g.cmd("r")
            out, steps = self.trace(name, args)
            total += len(steps)
            m = re.match(r"  returned ([0-9A-F]+)$", out[-1] if out else "")
            if not m:
                self.bad.append("t %s %s did not return after %d steps: %r" % (name, args, len(steps), out[-2:]))
                continue
            sp = "rsp" if self.arch == "x86-64" else "sp"
            get = lambda o: re.search(r"\b%s=([0-9A-F]+)" % sp, " ".join(o))[1]
            if get(r0) != get(self.g.cmd("r")):
                self.bad.append("t %s: sp is not back after the return" % name)
            self.want.append((name, args, int(m[1], 16)))
            pcs = [a for a, _ in steps]
            here = {r[1]: len(r[2]) // 2 for r in lists[name]}
            if pcs[0] != lists[name][0][1]:
                self.bad.append("t %s starts at %X" % (name, pcs[0]))
            # Tc and Td: m68k divides and converts in helpers of the image
            if name not in ("Tc", "Td") and set(pcs) - self.listed:
                self.bad.append("t %s steps at %X, which `u` does not list" % (name, min(set(pcs) - self.listed)))
            if name == "Ta":
                nxt = {}
                for a, b in zip(pcs, pcs[1:]):
                    nxt.setdefault(a, set()).add(b)
                if not any(len(v) > 1 for v in nxt.values()):
                    self.bad.append("t Ta never sees a branch go both ways")
                if any(b != a + here[a] and not re.match(r"b|j|cb", t) for (a, t), b in zip(steps, pcs[1:])):
                    self.bad.append("t Ta leaves the straight line at an instruction that is no branch")
        self.note.append("%d steps traced" % total)

    def sp(self):
        name = "rsp" if self.arch == "x86-64" else "sp"
        return re.search(r"\b%s=([0-9A-F]+)" % name, " ".join(self.g.cmd("r")))[1]

    def leaks(self, sp0):
        """sp is where it was after every way a trace ends but a return: left for another, a frame
        too big for the stack; and an argument too many is left off, or passed with the wheels off."""
        for c in ("t Tb 4 9", "t", "t", "t", "t Ta 0"):
            self.g.cmd(c)
        if self.trace_end() != "returned" or self.sp() != sp0:
            self.bad.append("sp is not back after one trace is left for another (%s, was %s)" % (self.sp(), sp0))
        self.g.cmd("t Tr 1")
        if self.trace_end() != "full" or self.sp() != sp0:
            self.bad.append("sp is not back after the stack ran out (%s, was %s)" % (self.sp(), sp0))
        out = self.g.cmd("t Ta 1 2")
        if "Ta takes 1 argument(s): the rest are left off" not in " ".join(out) or not LINE.match(out[-1]):
            self.bad.append("t Ta 1 2 should say what it leaves off and start: %r" % out)
        self.g.cmd("wheels off")
        out = self.g.cmd("t Ta 1 2")
        if "left off" in " ".join(out) or not LINE.match(out[-1]):
            self.bad.append("t Ta 1 2 with the wheels off should just start: %r" % out)
        self.g.cmd("wheels on")
        self.g.cmd("t Ta 0")
        if self.trace_end() != "returned" or self.sp() != sp0:
            self.bad.append("sp is not back after the wheels were off (%s, was %s)" % (self.sp(), sp0))

    def trace_end(self):
        """Step the trace under way to its end: how it ended."""
        for _ in range(600):
            t = " ".join(self.g.cmd("t"))
            for w in ("returned", "full", "FAULT", "cannot read", "want a function"):
                if w in t:
                    return w
        return "still going"

    def lap(self, what):
        if os.environ.get("ASM_DIS_TIMES"):
            print("%-7s %5.1f s %s" % (what, time.time() - self.t0, self.note), flush=True)

    def go(self):
        self.want, self.t0 = [], time.time()
        self.g.wait(rb"HolyC prompt:.*\n> $", 40, "boot")
        self.tables()
        self.lap("tables")
        self.kernel()
        self.lap("kernel")
        self.back()
        self.holyc(SOURCE + ["asm { Th:: ISA %s; %s; %s }" % (self.arch, self.arm["halt"], "rts" if self.arch == "m68k" else "ret")])
        self.g.cmd("AsmRepl(0);")
        sp0 = self.sp()
        self.listed = set()
        self.traces()
        self.lap("traces")
        self.overs(sp0)
        self.lap("overs")
        # a stepped wfi is over at once: the step is an exception, and an exception wakes it
        halts = [("Th", "", "a halt")] if self.arch != "arm64" else []
        for name, arg, why in [("Tp", self.arm["bad"][2:], "a bad address"), *halts]:
            out = self.g.cmd("t %s %s" % (name, arg))
            last = None
            for _ in range(60):
                last, out = out[-1], self.g.cmd("t")
                if any("FAULT" in x for x in out) or not LINE.match(out[-1]):
                    break
            if not any("FAULT" in x for x in out) or out[-1] != last:
                self.bad.append("t %s: %s should FAULT and stay at the instruction: %r" % (name, why, out[-2:]))
        self.leaks(sp0)
        r = " ".join(self.g.cmd("t Nope") + self.g.cmd("u zz") + self.g.cmd("u 7FFFFFFFFFF0" if self.arch != "m68k" else "u 60000000"))
        for w in ("no function, register or hex address 'Nope'", "address 'zz'", "cannot read"):
            if w not in r:
                self.bad.append("no %r in %r" % (w, r))
        self.back()
        for name, args, got in self.want:
            out = self.holyc(["%s(%s);" % (name, ",".join(map(str, args)))])
            m = re.search(r"ans=(-?\d+)", out)
            # Te adds to a global: `t` traced it, then `n`, so each call comes two additions later
            v = int(m[1]) - (2 * args[0] if name == "Te" else 0) if m else None
            if v is None or v & 0xFFFFFFFFFFFFFFFF != got:
                self.bad.append("%s%s: traced %X, called %s" % (name, args, got, m and m[1]))
        self.lap("calls")
        # each distinct instruction once: a PC-relative one is the same at the same distance
        rows = list({(r[2], dotted(r[3], r[1])): r for r in self.rows}.values())
        self.note.append("%d different ones" % len(rows))
        self.bad += judge(self.arm, rows, self.control)
        self.lap("judge")

    def back(self):
        self.g.p.stdin.write(b"q\r")
        self.g.p.stdin.flush()
        self.g.wait(rb"\n> $", 30, "q")


def main():
    av = sys.argv[1:]
    control = av[:1] == ["--control"]
    av = av[control:]
    if len(av) < 5 or av[3] != "--" or av[0] not in ARMS:
        raise SystemExit(__doc__)
    s = Session(av[0], av[1], av[2], av[4:], control)
    try:
        s.go()
    except Dead as e:
        s.bad.append(str(e))
    finally:
        s.g.p.kill()
        s.g.p.wait()
    for b in s.bad[:40]:
        print("asm-dis %s: FAIL %s" % (av[0], b))
    if len(s.bad) > 40:
        print("asm-dis %s: ... and %d more" % (av[0], len(s.bad) - 40))
    if not s.bad:
        print("asm-dis %s: ok -- %s; GNU as agrees with all %d lines" % (av[0], ", ".join(s.note), len(s.rows)))
    return 1 if s.bad else 0


if __name__ == "__main__":
    sys.exit(main())
