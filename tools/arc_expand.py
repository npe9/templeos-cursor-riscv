#!/usr/bin/env python3
"""arc_expand.py IN.Z OUT: expand a TempleOS CArcCompress file (a .Z) on the host.

Kernel/Compress.HC ArcExpandBuf, ported literally, so a file the GUEST wrote can be read without
booting anything. The header's two sizes are little-endian on every arm (the Plan 9 rule: external
data has one byte order); a file whose sizes do not fit is refused, not guessed at.
"""
import struct, sys
BITS_MAX = 12

def expand(a: bytes) -> bytes:
    csize, esize = struct.unpack_from("<qq", a, 0); ctype = a[16]
    if not 0 < csize <= len(a) or esize < 0:
        sys.exit("arc_expand: header sizes %d/%d do not fit a %d-byte file" % (csize, esize, len(a)))
    if ctype == 1:
        return a[17:17 + esize]
    min_bits = 7 if ctype == 2 else 8
    N = 1 << BITS_MAX
    nxt = [None] * N; base = [0] * N; ch = [0] * N   # compress[] entries, by index
    hashn = [None] * N                                 # hash[i]->next (hash[] used as list heads)
    st = dict(min_table=1 << min_bits, free_idx=1 << min_bits, next_bits=min_bits + 1,
              free_limit=1 << (min_bits + 1), cur=None, next=None, cur_bits=0, used=True)

    def entry_get():
        if not st["used"]:
            return
        i = st["free_idx"]; st["used"] = False
        st["cur"] = st["next"]; st["cur_bits"] = st["next_bits"]
        if st["next_bits"] < BITS_MAX:
            st["next"] = i; i += 1
            if i == st["free_limit"]:
                st["next_bits"] += 1; st["free_limit"] = 1 << st["next_bits"]
        else:
            while True:
                i += 1
                if i == st["free_limit"]:
                    i = st["min_table"]
                if hashn[i] is None:
                    break
            st["next"] = i
            # unlink i from hash[base[i]]'s chain: head is ('h', b), entries are ints
            node = ('h', base[i])
            while node is not None:
                nn = hashn[node[1]] if isinstance(node, tuple) else nxt[node]
                if nn == i:
                    if isinstance(node, tuple): hashn[node[1]] = nxt[i]
                    else: nxt[node] = nxt[i]
                    break
                node = nn
        st["free_idx"] = i

    entry_get(); st["used"] = True
    src = a; src_size = csize << 3; pos = 17 << 3
    def bf(p, n):
        w = int.from_bytes(src[p >> 3:(p >> 3) + 4].ljust(4, b"\0"), "little")
        return (w >> (p & 7)) & ((1 << n) - 1)
    out = bytearray(); stk = []
    last = bf(pos, st["next_bits"]); pos += st["next_bits"]
    out.append(last & 0xFF); entry_get(); last_ch = last
    while len(out) < esize and pos + st["next_bits"] <= src_size:
        b = bf(pos, st["next_bits"]); pos += st["next_bits"]
        if st["cur"] == b:
            stk.append(last_ch); code = last
        else:
            code = b
        while code >= st["min_table"]:
            stk.append(ch[code]); code = base[code]
        stk.append(code); last_ch = code
        st["used"] = True
        t = st["cur"]; base[t] = last; ch[t] = last_ch & 0xFF
        nxt[t] = hashn[last]; hashn[last] = t
        entry_get()
        while stk and len(out) < esize:
            out.append(stk.pop() & 0xFF)
        last = b
    return bytes(out[:esize])

if __name__ == "__main__":
    d = expand(open(sys.argv[1], "rb").read())
    open(sys.argv[2], "wb").write(d); print(len(d), d[:8].hex())
