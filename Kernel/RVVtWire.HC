// RVVtWire.HC -- what goes on the wire to a VT100 / xterm: a buffered writer, cursor addressing,
// SGR colour, the box-drawing glyph map, the terminal's size (asked for, or reported) and the
// cursor's look. ISA-NEUTRAL and independent of what is being shown, so it has three users: the WinMgr
// grid presenter (Kernel/RVDocVT.HC, which this was split from), the document tiles
// (Kernel/RVDocText.HC) and the stack arms' AsmRepl panes (Compiler/StkAsmReplUi.HC), whose
// images have no window manager and no DolDoc.
//
// Needs the board UART (RVUartPutS, RVUartTryGet, RVUartSoftUnget) and GetTSC in units of
// CONFIG_TIMEBASE_FREQ.
#ifndef RV_VT_WIRE_HC
#define RV_VT_WIRE_HC
#help_index "DolDoc/VT"
#define RV_VT_BUF       512
U8 rv_vt_buf[RV_VT_BUF];
I64 rv_vt_n;
// bytes pending in rv_vt_buf
I64 rv_vt_utf8;
// 1 = UTF-8 box drawing, 0 = ASCII + - | fallback
I64 rv_vt_color;
// 1 = emit SGR colour
I64 rv_vt_fg;
// last SGR state actually sent (-1 = unknown)
I64 rv_vt_bg;
I64 rv_vt_inv;
I64 rv_vt_cost;
// bytes sent by the last present (for the smoke / tuning)
U0 RVVtFlush()
{
  if (!rv_vt_n)
    return;
  rv_vt_buf[rv_vt_n] = 0;
  RVUartPutS(rv_vt_buf);
  rv_vt_cost += rv_vt_n;
  rv_vt_n = 0;
}

U0 RVVtPut(I64 ch)
{
  if (rv_vt_n >= RV_VT_BUF - 8)
    RVVtFlush();
  rv_vt_buf[rv_vt_n] = ch & 255;
  rv_vt_n++;
}

U0 RVVtPutS(U8 *s)
{
  while (s && *s) {
    RVVtPut (*s);
    s++;
  }
}
// Digit scratch is file scope on purpose: stores into a narrow *local* array are a
// known codegen hazard in this compiler (an 8-byte store into a U8 slot clobbers
// its neighbours), and this runs on every cursor address.
U8 rv_vt_num[24];
U0 RVVtPutNum(I64 v)
{
  I64 i;
  if (v < 0)
    v = 0;
  i = 0;
  if (!v) {
    RVVtPut('0');
    return;
  }
  while (v > 0 && i < 20) {
    rv_vt_num[i] = '0' + v % 10;
    v = v / 10;
    i++;
  }
  while (i > 0) {
    i--;
    RVVtPut(rv_vt_num[i]);
  }
}

U0 RVVtCsi()
{
  RVVtPut(27);
  RVVtPut('[');
}
// DECSC/DECRC. A pane repaint happens while someone is typing at a prompt somewhere else on the
// screen: it has to put the cursor back, and the COLOUR back too — the pane's last SGR would
// otherwise tint the next thing the prompt echoes. ESC 7 saves both, ESC 8 restores both, which
// is why this and not a remembered row/col.
U0 RVVtSaveCur()
{
  RVVtPut(27);
  RVVtPut('7');
}

U0 RVVtRestoreCur()
{
  RVVtPut(27);
  RVVtPut('8');
}
// CSI row;colH — VT100 is 1-based, the grid is 0-based.
U0 RVVtGoto(I64 row, I64 col)
{
  RVVtCsi();
  RVVtPutNum(row + 1);
  RVVtPut(';');
  RVVtPutNum(col + 1);
  RVVtPut('H');
}
// ST_COLORS -> ANSI. TempleOS orders BLUE=1/GREEN=2/CYAN=3/RED=4 where ANSI has
// RED=1/GREEN=2/YELLOW=3/BLUE=4, so 1<->4 and 3<->6 swap; bit 3 is the bright
// plane (90/100 rather than 30/40). Same mapping as seed/term.hc TermSgrColor,
// duplicated because that file is the REPL image and this is the kernel image.
I64 RVVtSgrColor(I64 n)
{
  I64 c;
  c = n & 7;
  if (c == 1)
    c = 4;
  else if (c == 3)
    c = 6;
  else if (c == 4)
    c = 1;
  else if (c == 6)
    c = 3;
  if (n & 8)
    return 90 + c;
  return 30 + c;
}
// ---- Theme -------------------------------------------------------------------
// TempleOS's 16 colors are used as ROLES, not pixels: DolDoc and the WinMgr say
// "WHITE background, BLACK text, BLUE border" and mean "body ground, body ink,
// chrome". That is a light-ground assumption baked into 1990s hardware, and a
// terminal today is usually dark. So rather than rewrite every caller, reinterpret
// the 16 values here — one color->color function, before the ANSI mapping.
//
// The policy is split in two so it stays explainable:
//   lightness — the grayscale ramp BLACK(0) < DKGRAY(8) < LTGRAY(7) < WHITE(15) is
//               mirrored, so "black ink on white" becomes "white ink on black" and
//               relative emphasis is preserved rather than merely inverted;
//   hue       — the six hues keep their identity and take the bright variant, which
//               is what stays legible against a dark ground.
// Nothing here decides meaning; it only decides how a role is painted. The
// minimum-contrast floor below still runs afterwards as a backstop.
#define RV_VT_THEME_CLASSIC 0
#define RV_VT_THEME_DARK    1
I64 rv_vt_theme;
I64 RVVtThemeMap(I64 c)
{
  // Foreground policy: mirror the grayscale ramp, brighten the hues.
  c = c & 15;
  if (rv_vt_theme == RV_VT_THEME_CLASSIC)
    return c;
  if (c == BLACK)
    return WHITE;
  if (c == WHITE)
    return BLACK;
  if (c == DKGRAY)
    return LTGRAY;
  if (c == LTGRAY)
    return DKGRAY;
  return c | 8;
}

I64 RVVtThemeMapBg(I64 c)
{
  // Background policy is deliberately NOT the mirror of the foreground one:
  // a dark theme darkens light grounds but must never LIGHTEN a dark one.
  //
  // Mirroring both was the "white boundary": RVTextBorder plants attr<<8, so every
  // border cell carries bg = BLACK — not a colour choice, just an unset ground — and
  // a symmetric mirror turned all of them white. Same for any cell the WinMgr leaves
  // at its default ground. Backgrounds therefore move one way only.
  c = c & 15;
  if (rv_vt_theme == RV_VT_THEME_CLASSIC)
    return c;
  if (c == WHITE)
    return BLACK;
  if (c == LTGRAY)
    return DKGRAY;
  if (c == BLACK || c == DKGRAY)
    return c;
  // A hue used as a ground (BLUE title bars, wallpaper) keeps its identity and its
  // darker plane so foreground text still reads against it.
  return c & 7;
}
// Minimum-contrast guard. Default ON: set rv_vt_min_contrast = 0 for verbatim colors.
//
// A framebuffer renders TempleOS's 16 colors as actual RGB, so LTGRAY on WHITE is
// merely pale. A terminal maps them onto its own palette, where the same pair lands
// near 1.4:1 and is effectively unreadable — and DolDoc entries carry their own colors,
// so no window-level theme can reach them. This is the one place that sees the final
// pair, so it is the right place to enforce a floor.
//
// The rule is deliberately crude and predictable: classify each color light or dark by
// its bright bit and its base hue, and if foreground and background land in the same
// class, snap the foreground to the opposite extreme. Hue is preserved wherever it
// already contrasts, so colour still carries meaning; it just cannot carry it alone.
I64 rv_vt_min_contrast;
I64 RVVtIsLight(I64 c)
{
  // TempleOS: bit 3 is the bright plane. Bright anything reads light, and among the
  // dark half only LTGRAY(7) is light enough to fail against WHITE.
  c = c & 15;
  if (c & 8)
    return 1;
  if (c == LTGRAY)
    return 1;
  return 0;
}

U0 RVVtSgr(I64 fg, I64 bg, I64 inv)
{
  // rv_vt_fg/bg must record what the CALLER asked for, not what we painted: the
  // present loop compares the next cell's raw attr against them to decide whether an
  // SGR is needed at all. Caching themed values made every comparison differ, so the
  // full paint went 2373 -> 21710 bytes — an escape per cell, which is exactly the
  // bandwidth blow-up this presenter exists to avoid.
  I64 raw_fg = fg, raw_bg = bg;
  // Theme first (role -> paint), contrast floor second (paint -> legible paint).
  if (rv_vt_color) {
    if (!fg && !bg && rv_vt_theme != RV_VT_THEME_CLASSIC) {
      // An all-zero attr is an UNSET cell — rv_winmgr.text_base is MemSet to 0 — not
      // somebody choosing black-on-black. Theming it as a colour pair inverts it into
      // a white ground, which is how a dark theme ended up painting every blank cell
      // white while the text cells went dark. Paint it as the terminal's own ground.
      fg = LTGRAY;
      bg = BLACK;
    } else {
      fg = RVVtThemeMap(fg);
      bg = RVVtThemeMapBg(bg);
    }
  }
  if (rv_vt_min_contrast && rv_vt_color) {
    if (RVVtIsLight(fg) && RVVtIsLight(bg))
      fg = BLACK;
    else if (!RVVtIsLight(fg) && !RVVtIsLight(bg))
      fg = WHITE;
  }
  // One CSI carries the whole attribute change: ESC [ 0 ; fg ; bg [; 7] m.
  RVVtCsi();
  RVVtPut('0');
  if (rv_vt_color) {
    RVVtPut(';');
    RVVtPutNum(RVVtSgrColor(fg));
    RVVtPut(';');
    RVVtPutNum(RVVtSgrColor(bg) + 10);
  }
  if (inv) {
    RVVtPut(';');
    RVVtPut('7');
  }
  RVVtPut('m');
  rv_vt_fg = raw_fg;
  rv_vt_bg = raw_bg;
  rv_vt_inv = inv;
}
// TempleOS font code -> terminal bytes. 0x02..0x0D are the border glyphs
// RVTextBorder plants: even = unfocused (single line), odd = focused (double).
U0 RVVtPutGlyph(I64 ch)
{
  U8 *u;
  ch = ch & 255;
  if (ch >= 0x20 && ch < 0x7F) {
    RVVtPut(ch);
    return;
  }
  if (ch < 0x02 || ch > 0x0D) {
    // Anything else in the font (or a NUL cell) becomes a space rather than a
    // control byte the terminal would act on.
    RVVtPut(' ');
    return;
  }
  if (!rv_vt_utf8) {
    if (ch == 0x02 || ch == 0x03)
      RVVtPut('-');
    else if (ch == 0x04 || ch == 0x05)
      RVVtPut('|');
    else
      RVVtPut('+');
    return;
  }
  u = "";
  if (ch == 0x02)
    u = "─";
  else if (ch == 0x03)
    u = "═";
  else if (ch == 0x04)
    u = "│";
  else if (ch == 0x05)
    u = "║";
  else if (ch == 0x06)
    u = "┌";
  else if (ch == 0x07)
    u = "╔";
  else if (ch == 0x08)
    u = "┐";
  else if (ch == 0x09)
    u = "╗";
  else if (ch == 0x0A)
    u = "└";
  else if (ch == 0x0B)
    u = "╚";
  else if (ch == 0x0C)
    u = "┘";
  else if (ch == 0x0D)
    u = "╝";
  RVVtPutS(u);
}
I64 rv_vt_term_rows = 25, rv_vt_term_cols = 80;
// what the terminal said when asked; the safe default until it does
I64 rv_vt_resize_fn, rv_vt_probe_ok, rv_vt_inband;
// rv_vt_inband: the terminal sent an unsolicited resize report, so it will send the next one
// too and nobody needs to keep asking
// RVVtOnResize -- RVVtOnResize(&fn)
// NAME
//   RVVtOnResize - install what runs when the terminal changes size
// SYNOPSIS
//   RVVtOnResize(&AsmUiResized);   // U0 fn()
// SEE ALSO
//   RVVtSizeSet  RVVtResizeReports  RVVtProbeSize
public U0 RVVtOnResize(I64 fn)
{
  rv_vt_resize_fn = fn;
}
// RVVtSizeSet -- RVVtSizeSet(rows, cols)
// NAME
//   RVVtSizeSet - record a size the terminal reported, and relayout if it moved
// DESCRIPTION
//   The one place a new size takes effect, whichever way it arrived: the answer to a probe, or
//   an unsolicited report when the window was dragged. Returns TRUE if it actually changed —
//   a report that says what we already believe must not repaint the screen.
// SEE ALSO
//   RVVtOnResize  RVVtProbeSize
public I64 RVVtSizeSet(I64 rows, I64 cols)
{
  U0 (*fn)();
  if (rows < 10 || rows > 200 || cols < 40 || cols > 400)
    return FALSE;
  // a size outside this is a misread reply, and the old one is better than a wrong one
  rv_vt_probe_ok = 1;
  if (rows == rv_vt_term_rows && cols == rv_vt_term_cols)
    return FALSE;
  rv_vt_term_rows = rows;
  rv_vt_term_cols = cols;
  if (rv_vt_resize_fn) {
    fn = rv_vt_resize_fn;
    fn();
  }
  return TRUE;
}
// RVVtResizeReports -- RVVtResizeReports(on)
// NAME
//   RVVtResizeReports - ask the terminal to tell us when it is resized (mode 2048)
// SYNOPSIS
//   RVVtResizeReports(TRUE);
// DESCRIPTION
//   In-band resize notification: the terminal sends "CSI 48 ; rows ; cols ; ... t" whenever the
//   window changes, and one immediately when the mode is set. A serial guest gets no SIGWINCH —
//   this is the only way to hear about a resize as it happens rather than at the next prompt.
//   Terminals that do not know the mode ignore it, which is why the prompt also re-probes.
// SEE ALSO
//   RVVtSizeSet  RVVtProbeSize  RVLineEd
public U0 RVVtResizeReports(I64 on)
{
  RVVtCsi();
  RVVtPut('?');
  RVVtPut('2');
  RVVtPut('0');
  RVVtPut('4');
  RVVtPut('8');
  RVVtPut(on ? 'h' : 'l');
  RVVtFlush;
}
// RVVtProbeSize -- RVVtProbeSize(ms)
// NAME
//   RVVtProbeSize - ask the terminal its size, and believe the answer
// SYNOPSIS
//   RVVtProbeSize(300);   // returns TRUE if the terminal answered
// DESCRIPTION
//   Parks the cursor far beyond any real screen (the terminal clamps it to its own corner) and
//   asks where it ended up with DSR — the cursor-position report every terminal implements,
//   unlike the window-size report. Bounded wait: a terminal that says nothing leaves the
//   defaults, which is the whole point of asking rather than assuming. Bytes that are not part
//   of the reply are pushed back, because the operator may have typed ahead.
// SEE ALSO
//   rv_vt_term_rows  rv_vt_term_cols  AsmUiLayout
// What the probe read that was not its reply, in arrival order. It is handed back at the FRONT of
// the input when the probe ends. Appending each byte to the soft ring as it was read (the old way)
// ROTATED typed-ahead input: the probe takes from the ring's front, so for 300 ms it moved bytes
// from front to back, and `csrw 0x3B0, t0` reached the asm REPL as `c0, t0` + Enter, with
// `x3Bsrw 0` in front of the next line.
#define RV_VT_STASH_CAP 256
U8 rv_vt_stash[RV_VT_STASH_CAP];
I64 rv_vt_stash_n = 0;
U0 RVVtStash(I64 ch)
{
  if (rv_vt_stash_n < RV_VT_STASH_CAP)
    rv_vt_stash[rv_vt_stash_n++] = ch;
}

U0 RVVtStashGiveBack()
{ //last byte first, so the next read returns the first one stashed
  while (rv_vt_stash_n > 0)
    RVUartSoftUnget(rv_vt_stash[--rv_vt_stash_n]);
}
// Re-emit a number the probe already parsed, as the digits it was read from (leading zeros lost,
// which no terminal sends). Only used to hand a half-read reply back to the line editor.
U0 RVLedPushDigits(I64 v)
{
  U8 d[24];
  I64 n = 0;
  if (!v) {
    RVVtStash('0');
    return;
  }
  while (v > 0) {
    d[n++] = '0' + v % 10;
    v /= 10;
  }
  while (n > 0)
    RVVtStash(d[--n]);
}
// Stash the part of a reply read so far: ESC, then '[' (st >= 2), the row, ';' (st 3), the column.
U0 RVVtStashReply(I64 st, I64 digits, I64 r, I64 c)
{
  RVVtStash(27);
  if (st >= 2) {
    RVVtStash('[');
    if (st == 3 || digits)
      RVLedPushDigits(r);
    if (st == 3) {
      RVVtStash(';');
      if (digits)
        RVLedPushDigits(c);
    }
  }
}
I64 rv_vt_probe_rtt_ms = 0; // how long the terminal took to answer the last probe that it answered
// RVVtProbeBudget -- how long a per-prompt probe may wait
// DESCRIPTION
//   QEMU's pty answers a DSR in under a millisecond; a real board behind FTDI, a host OS and a
//   terminal program takes tens of milliseconds, and a probe that gives up before the reply
//   arrives leaves "ESC[98;133R" in the input for the operator's next line. Twice the measured
//   round trip plus slack, never under the old 40 ms.
public I64 RVVtProbeBudget()
{
  I64 b = rv_vt_probe_rtt_ms * 2 + 20;
  if (b < 40)
    b = 40;
  return b;
}

public I64 RVVtProbeSize(I64 ms = 300)
{
  I64 deadline, ch, r = 0, c = 0, st = 0, dg = 0, t0;
  RVVtSaveCur();
  RVVtGoto(998, 998);
  RVVtCsi();
  RVVtPut('6');
  RVVtPut('n');
  RVVtRestoreCur();
  RVVtFlush;
  rv_vt_stash_n = 0;
  t0 = GetTSC;
  deadline = t0 + ms * (CONFIG_TIMEBASE_FREQ / 1000);
  while (GetTSC < deadline) {
    ch = RVUartTryGet;
    if (ch < 0)
      continue;
    if (st == 0) {
      if (ch == 27) {
        st = 1;
        // The reply has started: see it through. Giving up between its bytes is how half of
        // it ("[98;133R") ended up in the operator's first line on the HiFive Unmatched.
        deadline = GetTSC + 200 * (CONFIG_TIMEBASE_FREQ / 1000);
      } else
        RVVtStash(ch);
      continue;
    }
    if (st == 1) {
      if (ch == '[') {
        st = 2;
        dg = 0;
      } else {
        RVVtStash(27);
        RVVtStash(ch);
        st = 0;
      }
      continue;
    }
    if (ch >= '0' && ch <= '9') {
      if (st == 2)
        r = r * 10 + ch - '0';
      else
        c = c * 10 + ch - '0';
      dg++;
      continue;
    }
    if (ch == ';' && st == 2) {
      st = 3;
      dg = 0;
      continue;
    }
    if (ch == 'R' && st == 3) {
      rv_vt_probe_rtt_ms = (GetTSC - t0) / (CONFIG_TIMEBASE_FREQ / 1000);
      // Sanity: a terminal smaller than this cannot hold any of these panes, and one this large
      // is a reply we misread. Either way the defaults are better than the answer.
      RVVtSizeSet(r, c);
      RVVtStashGiveBack;
      // TRUE means the terminal answered, not that the size changed
      return rv_vt_probe_ok;
    }
    // not the reply after all: a key that sends an escape sequence (an arrow), typed meanwhile
    RVVtStashReply(st, dg, r, c);
    RVVtStash(ch);
    st = 0;
    r = 0;
    c = 0;
  }
  // Gave up with a reply half-read: hand back exactly what was consumed, so the line editor's own
  // CSI parser (which understands "ESC [ r ; c R") gets the whole sequence instead of its tail.
  // Eating the ESC and leaving "[98;133R" is how that text got pasted into the first line typed.
  if (st >= 1)
    RVVtStashReply(st, dg, r, c);
  RVVtStashGiveBack;
  return FALSE;
}

U0 RVVtHome()
{
  RVVtCsi();
  RVVtPut('H');
}

U0 RVVtClear()
{
  RVVtCsi();
  RVVtPut('2');
  RVVtPut('J');
  RVVtHome();
}
// RVVtCursorStyle -- RVVtCursorStyle(style)
// NAME
//   RVVtCursorStyle - blinking block, underline or bar (DECSCUSR)
// SYNOPSIS
//   RVVtCursorStyle(1);   // blinking block   2 steady block
//   RVVtCursorStyle(3);   // blinking under   4 steady underline
//   RVVtCursorStyle(5);   // blinking bar     6 steady bar
//   RVVtCursorStyle(0);   // whatever the terminal had before
// DESCRIPTION
//   CSI Ps SP q — the space before the q is part of the sequence, not decoration. A terminal
//   that does not know it ignores it and keeps its own cursor, which is why this is safe to send
//   unasked.
// SEE ALSO
//   RVVtCursor  RVVtInit
U0 RVVtCursorStyle(I64 style)
{
  RVVtCsi();
  RVVtPutNum(style);
  RVVtPut(' ');
  RVVtPut('q');
}

U0 RVVtCursor(I64 on)
{
  RVVtCsi();
  RVVtPut('?');
  RVVtPut('2');
  RVVtPut('5');
  if (on)
    RVVtPut('h');
  else
    RVVtPut('l');
}
#endif
