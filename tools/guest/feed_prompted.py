#!/usr/bin/env python3
"""feed_prompted.py -- type a script into a guest the way a person does: one item, then WAIT.

    feed_prompted.py ITEMS_FILE [--first BYTES [--first-after TEXT]] [--item-timeout S] [--total S]
                     -- CMD ARGS...

Runs CMD (a QEMU with -nographic), and writes everything it prints to stdout. ITEMS_FILE holds
the items separated by NUL bytes. An item that starts with \\x01 is a bare key sequence, sent as
it is; an item that starts with \\x02 is a line that is NOT expected to bring a prompt back (it
wedges the guest, e.g. `while(1)`), so the driver waits for 2 s of quiet instead; any other item
is a line and gets a newline. After each item the driver waits until the
guest is back at a prompt ('>', 'asm>', '...', 'crash>' as the last screen row, with the panes'
cursor moves read as row breaks -- tools/guest/hc.py's own test) AND its output has been quiet
for a moment -- or is sitting in the fault debugger's one-key wait ('[dbg] g=go'),
which gives up after a few seconds. A bare item with no newline may not bring a prompt back, so for those quiet is
enough -- except ^C (\\x03), which is the key that GETS a wedged guest back to its prompt, so it
waits for the prompt like a line.

--first BYTES is sent before the first prompt: at once, or with --first-after TEXT the moment
TEXT appears in the output (no quiet wait) -- for a reply that has to land inside a short window
the guest opens right after printing TEXT.

The last item (the one that leaves the REPL) gets no prompt wait: the driver waits for 2 s
of quiet and stops CMD.

Why: a smoke that sends a line every 0.8 s whatever the guest is doing lets typed-ahead keys
land in the middle of a repaint, inside the trap debugger's 2 s key poll, or in a screen the
assertions replay -- different text missing run to run. Waiting for the prompt removes the race.

An item that never gets its prompt is reported on stderr (`feed: no prompt after item N`) and
the feed goes on, so the smoke's own assertions say what is missing.
"""
import os, select, signal, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hc import clean, in_dbg  # noqa: E402

PROMPTS = ('>', 'asm>', '...', 'crash>')
QUIET = 0.3


def at_prompt(buf):
    return clean(buf).split('\n')[-1].strip() in PROMPTS


def main():
    a = sys.argv[1:]
    if '--' not in a:
        sys.exit(__doc__)
    cmd = a[a.index('--') + 1:]
    a = a[:a.index('--')]
    items_file, first, first_after, item_to, total = a[0], b'', None, 60.0, 600.0
    i = 1
    while i < len(a):
        if a[i] == '--first':
            first = a[i + 1].encode('latin-1').decode('unicode_escape').encode('latin-1')
        elif a[i] == '--first-after':
            first_after = a[i + 1].encode('latin-1')
        elif a[i] == '--item-timeout':
            item_to = float(a[i + 1])
        elif a[i] == '--total':
            total = float(a[i + 1])
        i += 2
    items = [x for x in open(items_file, 'rb').read().split(b'\0') if x]

    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, bufsize=0)
    out = sys.stdout.buffer
    t_end = time.time() + total
    tail = b''          # output since the last item was sent
    last_rx = time.time()

    def pump(t):
        # read whatever arrives within t seconds; False when CMD has gone away
        nonlocal tail, last_rx
        r, _, _ = select.select([p.stdout], [], [], t)
        if not r:
            return True
        b = os.read(p.stdout.fileno(), 65536)
        if not b:
            return False
        out.write(b)
        out.flush()
        tail = (tail + b)[-65536:]
        last_rx = time.time()
        return True

    def wait(timeout, need_prompt, quiet_for=QUIET):
        t0 = time.time()
        while time.time() - t0 < timeout and time.time() < t_end:
            if not pump(0.05):
                return 'exited'
            quiet = time.time() - last_rx >= quiet_for
            # The fault debugger waiting for ONE key is a stopping point too: it gives up after
            # DBGV_WAIT_SEC, so an item meant for it (\x01g, or a foreign key it hands back to
            # the REPL) has to go now, not after the prompt returns.
            if quiet and (not need_prompt or in_dbg(tail) or at_prompt(tail)):
                return 'ok'
        return 'timeout'

    def send(b):
        nonlocal tail
        tail = b''
        p.stdin.write(b)
        p.stdin.flush()

    if first and first_after is not None:
        seen = b''
        t0 = time.time()
        while first_after not in seen and time.time() - t0 < item_to:
            if not pump(0.02):
                break
            seen = tail
        if first_after not in seen:
            print('feed: never saw %r for --first' % first_after, file=sys.stderr)
        send(first)
    elif first:
        send(first)
    st = wait(item_to, True)
    if st != 'ok':
        print('feed: no first prompt (%s)' % st, file=sys.stderr)
    for n, it in enumerate(items, 1):
        if st == 'exited' or time.time() >= t_end:
            break
        bare = it.startswith(b'\x01')
        wedge = it.startswith(b'\x02')
        b = it[1:] if bare else (it[1:] if wedge else it) + b'\n'
        send(b)
        if n == len(items):
            break       # the last item leaves the REPL: no prompt comes back
        if wedge:
            st = wait(item_to, False, 2.0)
        else:
            st = wait(item_to, b.endswith(b'\n') or b == b'\x03')
        if st != 'ok':
            print('feed: no prompt after item %d %r (%s)' % (n, it[:40], st), file=sys.stderr)
    wait(10.0, False, 2.0)
    if p.poll() is None:
        p.send_signal(signal.SIGTERM)
        try:
            p.wait(5)
        except subprocess.TimeoutExpired:
            p.kill()
    while pump(0.1):
        if p.poll() is not None and not select.select([p.stdout], [], [], 0)[0]:
            break


if __name__ == '__main__':
    main()
