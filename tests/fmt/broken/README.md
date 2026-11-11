# `tests/fmt/broken/` — shapes the formatter gets WRONG, pinned on purpose

`tests/fmt/cases/` holds inputs whose formatted output is correct and recorded in
`tests/fmt/golden/`. This directory is the opposite: each fixture is a shape where
`holyc-riscv --fmt` produces output that is **not valid HolyC**, and the `.defect` file beside
it holds a literal string from that broken output.

`make fmt-test` asserts the defect **still reproduces**. That is deliberate and it is not a
golden: a golden would record wrong output as correct and quietly bless it. This gate instead
**fails when the bug is fixed**, which is the moment the fixture should move to `cases/` with a
real golden and whatever denylist entry it motivated should come out of
`tests/scripts/holyc_fmt_paths.sh`.

Why pin it at all rather than just fixing the formatter: a file in the tree today
(`bootstrap/seed/csr.hc`) has this shape, so `make fmt` would **corrupt** it. The denylist
entry is what stops that, and a denylist entry whose reason is only a comment rots — the file
can change, the formatter can change, and nothing notices. This directory makes the reason
executable.

Nothing here is formatted (`holyc_fmt_paths.sh` excludes the whole directory), for the same
reason `tests/fmt/cases/` is excluded: these are inputs, and the point of an input is that it
stays as written.
