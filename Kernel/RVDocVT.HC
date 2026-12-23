// RVDocVT.HC — present the WinMgr / DolDoc text grid on a VT100 / xterm.
//
// STATUS: UNVERIFIED — written but never compiled or run. Not in any .PRJ yet.
//
// This is deliberately NOT a DolDoc-to-text renderer. RVWinMgr already composites
// every window, border, menu, PopUp, FileMgr and DolDoc entry stream into
// rv_winmgr.text_base as U32 cells:
//
//     ch = cell & 255           (index into sys_font_std, NOT ASCII below 0x20)
//     fg = (cell >> 8) & 15     ST_COLORS
//     bg = (cell >> 12) & 15
//     ATTRF_INVERT / ATTRF_SEL  flag bits
//
// RVGrPaintDC's glyph loop is one consumer of that grid (cells -> 8x8 glyphs ->
// framebuffer). This file is a second consumer (cells -> ANSI -> UART). Everything
// above the grid is untouched: DocRecalc lays entries out exactly as before, and
// RVWinMgrLiteInit() already runs the whole stack headless at 80x25 with no FB.
// So "DolDoc on a VT100" costs a presenter, not a renderer.
//
// Bandwidth is the design constraint, not correctness. A naive full repaint of
// 80x25 is 2000 cells; with a colour escape per cell that is ~24 KiB, which at
// 115200 baud (~11.5 KiB/s) is over two seconds per frame — unusable. So:
//   - diff against a shadow of what the terminal is already showing,
//   - emit a cursor address only when the run is not contiguous with the last,
//   - emit an SGR only when the attribute actually changes.
// A one-line edit then costs ~80 chars plus a couple of escapes (~120 B, ~10 ms).
//
// Character translation is the one real mismatch. TempleOS's font puts box-drawing
// glyphs at 0x02..0x0D (see RVWinMgrBorderCharsInit / RVTextBorder), where a
// terminal expects control codes. Those twelve are mapped explicitly; 0x20..0x7E
// pass through; everything else falls back rather than emitting a stray control
// byte into the operator's terminal.
#ifndef RV_DOC_VT_HC
#define RV_DOC_VT_HC
#help_index "DolDoc/VT"
#include "/Kernel/RVVtWire.HC"
#define RV_VT_CELLS_MAX 8192
U32 rv_vt_shadow[RV_VT_CELLS_MAX];
I64 rv_vt_ready;
// shadow is valid: diff instead of full repaint
I64 rv_vt_oversize;
// reported the too-big-grid refusal once
// Forget what the terminal is showing: the next present repaints every cell.
// Call after the operator's terminal was scribbled on (a Print, a crash dump).
U0 RVVtInvalidate()
{
  rv_vt_ready = 0;
}

U0 RVVtInit(I64 utf8, I64 color)
{
  // Set here rather than as file-scope initialisers: a global WITH an initialiser
  // compiles through PrsVarInit2, and adding two of those to the shared win Kernel
  // unit is what regressed kernel-win-interactive's DocInit_RV hash (lex 1 -> 0).
  rv_vt_theme = RV_VT_THEME_DARK;
  rv_vt_min_contrast = 1;
  rv_vt_utf8 = utf8;
  rv_vt_color = color;
  rv_vt_n = 0;
  rv_vt_cost = 0;
  RVVtInvalidate();
  RVVtCursor(1);
  RVVtCursorStyle(1);
  // A blinking block, and SHOWN: this used to hide the cursor for the life of the session, which
  // left the prompt with nothing to mark where you were typing. The panes hide it around their
  // own paints (RVDocTextRender) so it does not bounce across the screen on the way.
  RVVtClear();
  RVVtFlush();
}

U0 RVVtStop()
{
  // Leave the terminal usable: default attributes, cursor back on, on the LAST grid
  // row. Parking one row *below* the grid (rv_winmgr.rows, i.e. ESC[26;1H at 25 rows)
  // costs a scroll on any terminal exactly grid-height — the frame jumps up by one
  // line as the last act of a clean shutdown, which looks like a rendering bug and is
  // the shape of the 80x24-vs-80x25 problem in docs/DOLDOC_VT.md. The shell's next
  // prompt scrolls normally from here, which is what a terminal user expects.
  rv_vt_n = 0;
  RVVtSgr(WHITE, BLACK, 0);
  RVVtGoto(rv_winmgr.rows - 1, 0);
  RVVtCursor(1);
  RVVtFlush();
  RVVtInvalidate();
}
// Ship the current text grid to the terminal. Returns bytes written, so a smoke
// can assert that an idle frame costs 0 and a one-line edit costs far less than a
// full repaint — the property the whole design exists to provide.
I64 RVVtPresent()
{
  I64 rows, cols, row, col, i, cell, prev, ch, fg, bg, inv, run, cur_col;
  U32 *grid;
  if (!rv_winmgr.ready || !rv_winmgr.text_base)
    return 0;
  rows = rv_winmgr.rows;
  cols = rv_winmgr.cols;
  if (rows * cols > RV_VT_CELLS_MAX) {
    // A returned 0 otherwise reads as "nothing changed", so an oversized grid would
    // look like a working presenter painting a blank terminal. Say so once.
    if (!rv_vt_oversize) {
      rv_vt_oversize = 1;
      RVUartPutS("RVVtPresent: grid larger than RV_VT_CELLS_MAX; not presenting\n");
    }
    return -1;
  }
  grid = rv_winmgr.text_base;
  rv_vt_cost = 0;
  rv_vt_n = 0;
  // Attribute state is only known to match while the shadow is valid.
  if (!rv_vt_ready) {
    rv_vt_fg = -1;
    rv_vt_bg = -1;
    rv_vt_inv = -1;
    RVVtClear();
  }
  for (row = 0; row < rows; row++) {
    cur_col = -1;
    // -1 = cursor is not on this row at a useful column
    col = 0;
    while (col < cols) {
      i = row * cols + col;
      cell = grid[i];
      prev = rv_vt_shadow[i];
      if (rv_vt_ready && cell == prev) {
        col++;
        continue;
      }
      // Found a changed cell; emit from here until the cells match again. A short
      // matching gap is cheaper to overwrite than to re-address around, so only
      // break the run on a longer stretch of unchanged cells.
      run = 0;
      while (col < cols) {
        i = row * cols + col;
        cell = grid[i];
        prev = rv_vt_shadow[i];
        if (rv_vt_ready && cell == prev) {
          run++;
          if (run > 4)
            break;
        } else {
          run = 0;
        }
        ch = cell & 255;
        fg = (cell >> 8) & 15;
        bg = (cell >> 12) & 15;
        inv = 0;
        if (cell & ATTRF_INVERT)
          inv = 1;
        if (cell & ATTRF_SEL) {
          fg = fg ^ 15;
          bg = bg ^ 15;
        }
        if (col != cur_col) {
          RVVtGoto(row, col);
          cur_col = col;
        }
        if (fg != rv_vt_fg || bg != rv_vt_bg || inv != rv_vt_inv)
          RVVtSgr(fg, bg, inv);
        if (!ch)
          ch = ' ';
        RVVtPutGlyph(ch);
        cur_col++;
        rv_vt_shadow[i] = cell;
        col++;
      }
    }
  }
  rv_vt_ready = 1;
  RVVtFlush();
  return rv_vt_cost;
}
// Present, then park the terminal cursor where DolDoc's caret is, so a VT100 user
// sees the same insertion point an FB user sees.
I64 RVVtPresentAt(I64 crow, I64 ccol)
{
  I64 n;
  n = RVVtPresent();
  rv_vt_n = 0;
  RVVtGoto(crow, ccol);
  RVVtCursor(1);
  RVVtFlush();
  return n;
}
#endif
