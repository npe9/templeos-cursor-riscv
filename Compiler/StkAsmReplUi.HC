// StkAsmReplUi.HC -- AsmRepl's full screen on the stack arms (x86-64, arm64, m68k): the registers
// and a window of memory stay at the top, the asm prompt scrolls below them, and the prompt has
// history, cursor keys and Tab (Kernel/RVLineEd.HC, the rv64 REPL's editor). ISA-NEUTRAL: the
// registers are the arm's ASM_STK_NAMES and asm_stk_ctx, their width its ASM_STK_HEX.
//
// rv64's panes (Kernel/RVAsmReplUi.HC) are DolDoc documents. These images have no DolDoc, so the
// panes are painted as cells, with the same discipline as Kernel/RVDocText.HC: what is wanted is
// compared with what the terminal already shows and only the difference is sent, so a step that
// changes one register sends a few dozen bytes.
//
// STACKED: the panes sit above a scroll region (DECSTBM), so the terminal keeps them still by itself
// and nothing is repainted at a prompt.
// SIDEBAR, where the terminal is wide enough to leave the text ASM_UI_TEXT_MIN columns: the panes are
// a column on the right and the prompt has every row. A terminal cannot pin a column, so output
// scrolls the sidebar away and it is painted again at the next prompt (AsmUiPrePrompt), as rv64's
// is. Printed text is kept out of it by the console hook below, typed text by RVLineEdWrap.
//
// WHAT CHANGED is latched at the step (asm_repl_prev for registers, asm_ui_mmark for memory), so
// a repaint for any other reason (a resize, `r`) keeps the red.
//
// Included by Compiler/StkAsmRepl.HC, which owns the commands and the plain mode.
#include "/Kernel/RVVtWire.HC"
#define ASM_UI_COLS       132
#define ASM_UI_ROWS       48
#define ASM_UI_MEM_ROWS   8
#define ASM_UI_MEM_MAX    128
#define ASM_UI_PROMPT_MIN 6
#define ASM_UI_PROMPT     12
//the prompt never gets fewer rows than _MIN; memory takes rows only beyond _PROMPT (but two always)
#define ASM_UI_TEXT_MIN 50
//rv64's ASMUI_MIN_TEXT
#define ASM_UI_PROBE_MS 500
//the first answer from a real serial terminal takes tens of milliseconds
#define ASM_UI_C_TEXT  0x0F
#define ASM_UI_C_NAME  0x0E
#define ASM_UI_C_ZERO  0x08
#define ASM_UI_C_MOVED 0x0C
#define ASM_UI_C_AT    0x0A
#define ASM_UI_C_HEAD  0x0B
I64 asm_ui_on = 0, asm_ui_rows, asm_ui_cols;
//asm_ui_rows: the panes' rows, the rule under them included
I64 asm_ui_side = 0, asm_ui_x = 0, asm_ui_in = 0, asm_ui_top = 0, asm_ui_text = 80;
//a sidebar?; the terminal column the panes start at; the columns its rule takes there; the rows above
//the prompt's; the columns the prompt has
I64 asm_ui_name_w, asm_ui_per, asm_ui_reg_rows, asm_ui_mem_rows, asm_ui_mem_per;
U32 asm_ui_want[ASM_UI_ROWS * ASM_UI_COLS];
U32 asm_ui_shown[ASM_UI_ROWS * ASM_UI_COLS];
I64 asm_ui_mem_slot = ASM_STK_SCRATCH_SLOT, asm_ui_mem_fix = 0, asm_ui_steps = 0;
//the memory pane follows register asm_ui_mem_slot, or shows asm_ui_mem_fix if that is -1
I64 asm_ui_mem_a = 0, asm_ui_mem_n = 0, asm_ui_mem_ok = 0, asm_ui_mem_cause = 0, asm_ui_mem_i = 0;
I64 asm_ui_mold_a = 0, asm_ui_mold_n = 0;
U8 asm_ui_mem[ASM_UI_MEM_MAX];
U8 asm_ui_mold[ASM_UI_MEM_MAX];
U8 asm_ui_mmark[ASM_UI_MEM_MAX];
I64 asm_con_x = 0;
//the column printed output is in
CKeyDevEntry *asm_con_dev = NULL;
U0 RVDolAnsiCol(I64 x)
{
  //The line editor writes past Print, and says here which column it left the cursor in.
  asm_con_x = x;
}
#include "/Kernel/RVLineEd.HC"
// THE CONSOLE HOOK: a StdOut device ahead of the UART's. It counts the column and lets the text go
// on to the console unchanged, so a line's own output can be told from what is printed about it.
// Beside a sidebar (asm_con_wrap) it writes the text itself, broken to the prompt's columns: before a
// word that does not fit, or inside one longer than ASM_CON_WORD. One Print is one string here,
// so a word is seen whole unless it was printed in pieces.
#define ASM_CON_PRI    2
#define ASM_CON_WORD   40
#define ASM_CON_INDENT 4
I64 asm_con_wrap = 0;
U0 AsmConCount(I64 ch)
{
  if (ch == '\n' || ch == '\r')
    asm_con_x = 0;
  else if (ch == 9)
    asm_con_x = (asm_con_x + 8) & ~7;
  else if (ch >= ' ')
    asm_con_x++;
}

U0 AsmConBreak(I64 indent)
{
  RVUartPutS("\n\r");
  for (asm_con_x = 0; asm_con_x < indent; asm_con_x++)
    RVLedPutC(' ');
}

U0 AsmConWrapCh(I64 ch)
{
  //One character, inside the prompt's columns.
  if (ch == '\n') {
    AsmConBreak(0);
    return;
  }
  if (ch == 9) {
    //as spaces: a tab moves by the terminal's stops and could end inside the sidebar
    do
      AsmConWrapCh(' ');
    while (asm_con_x & 7 && asm_con_x < asm_con_wrap);
    return;
  }
  if (ch >= ' ' && asm_con_x >= asm_con_wrap) {
    if (ch == ' ')
      return;
    //a space at the edge is where the line breaks
    AsmConBreak(ASM_CON_INDENT);
  }
  RVLedPutC(ch);
  AsmConCount(ch);
}

Bool AsmConPutKey(I64 ch, I64 sc)
{
  if (asm_con_wrap && ch) {
    AsmConWrapCh(ch);
    return TRUE;
  }
  no_warn sc;
  AsmConCount(ch);
  return FALSE;
}

U0 AsmConWrapS(U8 *st)
{
  I64 n, last = ' ';
  while (*st) {
    if (last == ' ' && *st > ' ') {
      n = 1;
      while (st[n] > ' ')
        n++;
      if (n <= ASM_CON_WORD && asm_con_x > ASM_CON_INDENT && asm_con_x + n > asm_con_wrap)
        AsmConBreak(ASM_CON_INDENT);
    }
    last = *st++;
    AsmConWrapCh(last);
    if (last < ' ')
      last = ' ';
  }
}

Bool AsmConPutS(U8 *st)
{
  if (asm_con_wrap) {
    AsmConWrapS(st);
    return TRUE;
  }
  while (*st)
    AsmConCount (*st++);
  return FALSE;
}

U0 AsmConInstall()
{
  if (!asm_con_dev)
    asm_con_dev = KeyDevAdd(&AsmConPutKey, &AsmConPutS, ASM_CON_PRI, FALSE);
}

U0 AsmConFresh()
{
  //What the line ran may have printed and not ended its line.
  if (asm_con_x)
    Print("\n");
}

U0 AsmUiCell(I64 row, I64 col, I64 ch, I64 attr)
{
  //All cells have one background, so a space has no colour: it never costs a colour code.
  col += asm_ui_in;
  if (ch == ' ')
    attr = ASM_UI_C_TEXT;
  if (0 <= row < asm_ui_rows && 0 <= col < asm_ui_cols)
    asm_ui_want[row * ASM_UI_COLS + col] = (ch & 255) + (attr << 8);
}

I64 AsmUiText(I64 row, I64 col, U8 *s, I64 attr)
{
  //Returns the column after it.
  while (*s)
    AsmUiCell(row, col++, *s++, attr);
  return col;
}

I64 AsmUiHex(I64 row, I64 col, I64 v, I64 digits, I64 attr, I64 zero_attr)
{
  //`digits` hex digits, the leading zeros in zero_attr so a value's size reads at a glance
  I64 i, d, seen = 0;
  for (i = digits - 1; i >= 0; i--) {
    d = (v >> (i * 4)) & 15;
    if (d || !i)
      seen = 1;
    if (d < 10)
      d += '0';
    else
      d += 'A' - 10;
    if (seen)
      AsmUiCell(row, col++, d, attr);
    else
      AsmUiCell(row, col++, d, zero_attr);
  }
  return col;
}

I64 AsmUiMemRow()
{
  //the memory heading's row
  return 1 + asm_ui_reg_rows;
}
#define ASM_UI_SIDE_FOOT 3
Bool AsmUiSideLayout(I64 reg_w)
{
  //A sidebar, if the terminal has the columns and the rows for one. reg_w: a register's columns.
  I64 w;
  //two 64-bit registers to a row, three 32-bit ones
  asm_ui_per = 2;
  if (ASM_STK_HEX <= 8)
    asm_ui_per = 3;
  asm_ui_mem_per = 8;
  w = asm_ui_per * (reg_w + 2) - 2;
  if (w < 11 + asm_ui_mem_per * 4)
    w = 11 + asm_ui_mem_per * 4;
  asm_ui_in = 2;
  asm_ui_cols = w + asm_ui_in;
  //the last column stays empty (a cell there makes some terminals wrap), and so does the one
  //between the text and the rule
  asm_ui_x = rv_vt_term_cols - asm_ui_cols - 1;
  asm_ui_text = asm_ui_x - 1;
  asm_ui_top = 0;
  asm_ui_reg_rows = (ASM_STK_SLOTS + asm_ui_per - 1) / asm_ui_per;
  asm_ui_mem_rows = rv_vt_term_rows - asm_ui_reg_rows - 2 - ASM_UI_SIDE_FOOT;
  if (asm_ui_mem_rows > ASM_UI_MEM_MAX / asm_ui_mem_per)
    asm_ui_mem_rows = ASM_UI_MEM_MAX / asm_ui_mem_per;
  asm_ui_rows = asm_ui_reg_rows + asm_ui_mem_rows + 2 + ASM_UI_SIDE_FOOT;
  return asm_ui_text >= ASM_UI_TEXT_MIN && asm_ui_mem_rows >= 2 && asm_ui_rows <= ASM_UI_ROWS;
}

Bool AsmUiLayout()
{
  //Divide the terminal. FALSE: it is too small to hold the panes and a prompt.
  I64 i, n;
  asm_ui_name_w = 0;
  for (i = 0; i < ASM_STK_SLOTS; i++) {
    n = StrLen(AsmReplName(i));
    if (n > asm_ui_name_w)
      asm_ui_name_w = n;
  }
  n = asm_ui_name_w + 1 + ASM_STK_HEX;
  asm_ui_side = AsmUiSideLayout(n);
  if (asm_ui_side)
    return TRUE;
  asm_ui_x = 0;
  asm_ui_in = 0;
  asm_ui_text = rv_vt_term_cols;
  asm_ui_cols = rv_vt_term_cols;
  if (asm_ui_cols > ASM_UI_COLS)
    asm_ui_cols = ASM_UI_COLS;
  //two columns between registers, none after the last
  asm_ui_per = (asm_ui_cols + 2) / (n + 2);
  if (asm_ui_per > 8)
    asm_ui_per = 8;
  asm_ui_reg_rows = (ASM_STK_SLOTS + asm_ui_per - 1) / asm_ui_per;
  asm_ui_mem_per = 16;
  if (asm_ui_cols < 76)
    asm_ui_mem_per = 8;
  asm_ui_mem_rows = rv_vt_term_rows - asm_ui_reg_rows - 3 - ASM_UI_PROMPT;
  if (asm_ui_mem_rows < 2)
    asm_ui_mem_rows = 2;
  if (asm_ui_mem_rows > ASM_UI_MEM_ROWS)
    asm_ui_mem_rows = ASM_UI_MEM_ROWS;
  asm_ui_rows = asm_ui_reg_rows + asm_ui_mem_rows + 3;
  //the two headings and the rule
  asm_ui_top = asm_ui_rows;
  return asm_ui_rows <= ASM_UI_ROWS && asm_ui_rows + ASM_UI_PROMPT_MIN <= rv_vt_term_rows;
}

U0 AsmUiMemLatch()
{
  //Read the window and mark the bytes that differ from the last reading, address by address, so
  //a window that moved with its register still marks what it already showed. Reading may fault:
  //everything the fault path needs is global.
  I64 i, k;
  asm_ui_mold_a = asm_ui_mem_a;
  asm_ui_mold_n = 0;
  if (asm_ui_mem_ok) {
    asm_ui_mold_n = asm_ui_mem_n;
    MemCpy(asm_ui_mold, asm_ui_mem, asm_ui_mem_n);
  }
  if (asm_ui_mem_slot >= 0)
    asm_ui_mem_a = asm_stk_ctx[asm_ui_mem_slot] & ~(asm_ui_mem_per - 1);
  else
    asm_ui_mem_a = asm_ui_mem_fix;
  asm_ui_mem_n = asm_ui_mem_rows * asm_ui_mem_per;
  asm_ui_mem_ok = 0;
  if (RVTrapRecoverArm) {
    RVTrapRecoverDisarm;
    asm_ui_mem_cause = RVTrapRecoverCause;
    return;
  }
  for (asm_ui_mem_i = 0; asm_ui_mem_i < asm_ui_mem_n; asm_ui_mem_i++)
    asm_ui_mem[asm_ui_mem_i] = asm_ui_mem_a(U8 *)[asm_ui_mem_i];
  RVTrapRecoverDisarm;
  asm_ui_mem_ok = 1;
  for (i = 0; i < asm_ui_mem_n; i++) {
    k = asm_ui_mem_a + i - asm_ui_mold_a;
    asm_ui_mmark[i] = 0;
    if (0 <= k < asm_ui_mold_n && asm_ui_mold[k] != asm_ui_mem[i])
      asm_ui_mmark[i] = 1;
  }
}

U0 AsmUiFillRegs()
{
  I64 i, row, col, moved, attr;
  U8 fl[16];
  col = AsmUiText(0, 0, ASM_STK_ISA, ASM_UI_C_HEAD);
  col = AsmUiText(0, col, " registers   ", ASM_UI_C_HEAD);
  AsmStkFlagsStr(fl, asm_stk_ctx[ASM_STK_FLAGS_SLOT]);
  attr = ASM_UI_C_TEXT;
  if (asm_stk_ctx[ASM_STK_FLAGS_SLOT] != asm_repl_prev[ASM_STK_FLAGS_SLOT])
    attr = ASM_UI_C_MOVED;
  col = AsmUiText(0, col, "flags ", ASM_UI_C_NAME);
  col = AsmUiText(0, col, fl, attr);
  if (!asm_ui_side)
    AsmUiText(0, col, "   red = just changed", ASM_UI_C_ZERO);
  for (i = 0; i < ASM_STK_SLOTS; i++) {
    row = 1 + i / asm_ui_per;
    col = i % asm_ui_per * (asm_ui_name_w + 1 + ASM_STK_HEX + 2);
    moved = asm_stk_ctx[i] != asm_repl_prev[i];
    if (moved)
      AsmUiText(row, col, AsmReplName(i), ASM_UI_C_MOVED);
    else
      AsmUiText(row, col, AsmReplName(i), ASM_UI_C_NAME);
    col += asm_ui_name_w + 1;
    if (moved)
      AsmUiHex(row, col, asm_stk_ctx[i], ASM_STK_HEX, ASM_UI_C_MOVED, ASM_UI_C_MOVED);
    else
      AsmUiHex(row, col, asm_stk_ctx[i], ASM_STK_HEX, ASM_UI_C_TEXT, ASM_UI_C_ZERO);
  }
}

U0 AsmUiFillMem()
{
  I64 i, row = AsmUiMemRow, col, attr, ch;
  col = AsmUiText(row, 0, "memory at ", ASM_UI_C_HEAD);
  if (asm_ui_mem_slot >= 0) {
    col = AsmUiText(row, col, AsmReplName(asm_ui_mem_slot), ASM_UI_C_AT);
    col = AsmUiText(row, col, " = ", ASM_UI_C_HEAD);
    AsmUiHex(row, col, asm_stk_ctx[asm_ui_mem_slot], ASM_STK_HEX, ASM_UI_C_AT, ASM_UI_C_AT);
  } else
    AsmUiHex(row, col, asm_ui_mem_fix, ASM_STK_HEX, ASM_UI_C_AT, ASM_UI_C_AT);
  row++;
  if (!asm_ui_mem_ok) {
    col = AsmUiText(row, 2, "cannot read it: ", ASM_UI_C_MOVED);
    AsmUiText(row, col, AsmStkCauseName(asm_ui_mem_cause), ASM_UI_C_MOVED);
    return;
  }
  for (i = 0; i < asm_ui_mem_n; i++) {
    if (!(i % asm_ui_mem_per)) {
      col = AsmUiHex(row, 0, asm_ui_mem_a + i, 8, ASM_UI_C_NAME, ASM_UI_C_NAME);
      AsmUiCell(row, col, ':', ASM_UI_C_NAME);
    }
    attr = ASM_UI_C_TEXT;
    if (asm_ui_mmark[i])
      attr = ASM_UI_C_MOVED;
    else if (asm_ui_mem_slot >= 0 && asm_ui_mem_a + i == asm_stk_ctx[asm_ui_mem_slot])
      attr = ASM_UI_C_AT;
    col = 10 + i % asm_ui_mem_per * 3;
    AsmUiHex(row, col, asm_ui_mem[i], 2, attr, attr);
    ch = asm_ui_mem[i];
    if (ch < ' ' || ch > 126)
      ch = '.';
    AsmUiCell(row, 11 + asm_ui_mem_per * 3 + i % asm_ui_mem_per, ch, attr);
    if (i % asm_ui_mem_per == asm_ui_mem_per - 1)
      row++;
  }
}

U0 AsmUiFillFoot()
{
  I64 r = asm_ui_rows - 1, c;
  if (asm_ui_side) {
    AsmUiText(r - 2, 0, "red = just changed    ? help    q leave", ASM_UI_C_ZERO);
    AsmUiText(r - 1, 0, "d ADDR memory    u code    t n trace", ASM_UI_C_ZERO);
    AsmUiText(r, 0, "list    doc MN    p practise", ASM_UI_C_ZERO);
    for (r = 0; r < asm_ui_rows; r++)
      AsmUiCell(r, -asm_ui_in, 4, ASM_UI_C_ZERO);
    //4 is the font's single vertical line
    return;
  }
  for (c = 0; c < asm_ui_cols; c++)
    AsmUiCell(r, c, 2, ASM_UI_C_ZERO);
  //2 is the font's single horizontal line (RVVtPutGlyph)
  AsmUiText(r, 2, " ? help  d ADDR memory  u code  t n trace  list  doc MN  p practise  q leave ", ASM_UI_C_ZERO);
}
#define ASM_UI_BRIDGE 7
//a cursor address is 6 to 9 bytes, so a gap up to this wide is cheaper to send again
U0 AsmUiInk(I64 fg)
{
  //The next cells' colour. AsmUiPaint has sent the background, so the foreground alone will do,
  //unless RVVtSgr would change the pair.
  if (!rv_vt_color || rv_vt_theme || rv_vt_min_contrast) {
    RVVtSgr(fg, 0, 0);
    return;
  }
  RVVtCsi;
  RVVtPutNum(RVVtSgrColor(fg));
  RVVtPut('m');
  rv_vt_fg = fg;
}

Bool AsmUiBridge(I64 r, I64 from, I64 to, I64 attr)
{
  //Move the cursor right over cells the terminal already shows by sending them again. FALSE, and
  //nothing sent: the gap is too wide, or it holds text in another colour than the current one.
  I64 c, cell;
  if (to - from > ASM_UI_BRIDGE)
    return FALSE;
  for (c = from; c < to; c++) {
    cell = asm_ui_shown[r * ASM_UI_COLS + c];
    if ((cell & 255) != ' ' && cell >> 8 != attr)
      return FALSE;
  }
  for (c = from; c < to; c++)
    RVVtPutGlyph(asm_ui_shown[r * ASM_UI_COLS + c]);
  return TRUE;
}

U0 AsmUiPaint(Bool wipe)
{
  //Fill the wanted cells and send the ones the terminal does not already show. The prompt's
  //cursor and colour are put back; when nothing differs, nothing is sent. wipe: what the terminal
  //shows is not known, so each row is erased first, from the panes' first column to the edge.
  I64 r, c, i, cell, attr = ASM_UI_C_TEXT, at, saved = 0;
  //at: the pane column the terminal's cursor is in, -1 if it is not on this row
  for (r = 0; r < asm_ui_rows; r++)
    for (c = 0; c < asm_ui_cols; c++)
      AsmUiCell(r, c - asm_ui_in, ' ', ASM_UI_C_TEXT);
  AsmUiFillRegs;
  AsmUiFillMem;
  AsmUiFillFoot;
  for (r = 0; r < asm_ui_rows; r++) {
    at = -1;
    for (c = 0; c < asm_ui_cols; c++) {
      i = r * ASM_UI_COLS + c;
      cell = asm_ui_want[i];
      if (wipe || cell != asm_ui_shown[i]) {
        if (!saved) {
          RVVtSaveCur;
          RVVtCursor(0);
          RVVtSgr(ASM_UI_C_TEXT, 0, 0);
          saved = 1;
        }
        if (wipe && !c) {
          RVVtGoto(r, asm_ui_x);
          RVVtCsi;
          RVVtPut('K');
          at = 0;
        }
        if (wipe)
          asm_ui_shown[i] = ' ' + (ASM_UI_C_TEXT << 8);
      }
      if (cell != asm_ui_shown[i]) {
        if (at < 0 || !AsmUiBridge(r, at, c, attr))
          RVVtGoto(r, asm_ui_x + c);
        if ((cell & 255) != ' ' && cell >> 8 != attr) {
          attr = cell >> 8;
          AsmUiInk(attr);
        }
        RVVtPutGlyph(cell);
        asm_ui_shown[i] = cell;
        at = c + 1;
      }
    }
  }
  if (saved) {
    RVVtRestoreCur;
    RVVtCursor(1);
  }
  RVVtFlush;
}

U0 AsmUiRegion(I64 top, I64 bottom)
{
  //Scroll only rows top..bottom (1-based); 0,0 is the whole screen. The terminal homes the cursor.
  RVVtCsi;
  if (top) {
    RVVtPutNum(top);
    RVVtPut(';');
    RVVtPutNum(bottom);
  }
  RVVtPut('r');
}

U0 AsmUiSgrOff()
{
  RVVtCsi;
  RVVtPut('m');
}

U0 AsmUiWrap(I64 cols)
{
  //Keep the prompt's text out of the sidebar: what is typed, printed and laid out in paragraphs.
  RVLineEdWrap(asm_ui_text);
  asm_con_wrap = cols;
  stk_asm_doc_cols = STK_ASM_DOC_COLS;
  if (cols && cols < STK_ASM_DOC_COLS)
    stk_asm_doc_cols = cols;
}

U0 AsmUiErase()
{
  //Empty the panes' part of the screen, whatever is there: from their first column to the edge.
  I64 r;
  RVVtSaveCur;
  AsmUiSgrOff;
  for (r = 0; r < asm_ui_rows; r++) {
    RVVtGoto(r, asm_ui_x);
    RVVtCsi;
    RVVtPut('K');
  }
  RVVtRestoreCur;
}

U0 AsmUiPrePrompt()
{
  //RVLineEd calls this before every prompt, the HolyC one's too. Output has scrolled the sidebar up
  //by some rows: erase it and send it again. The red is not lost, as what changed was latched at
  //the step.
  if (asm_ui_on && asm_ui_side)
    AsmUiPaint(TRUE);
}

U0 AsmUiScreen()
{
  //The whole screen from nothing: panes, the prompt's scroll region, the cursor at its top.
  I64 i;
  if (asm_ui_side) {
    AsmUiRegion(0, 0);
    AsmUiSgrOff;
    RVVtClear;
    AsmUiPaint(TRUE);
    RVVtGoto(0, 0);
    RVVtFlush;
    AsmUiWrap(asm_ui_text);
    return;
  }
  for (i = 0; i < ASM_UI_ROWS * ASM_UI_COLS; i++)
    asm_ui_shown[i] = 0;
  AsmUiRegion(0, 0);
  AsmUiSgrOff;
  RVVtClear;
  AsmUiPaint(FALSE);
  AsmUiRegion(asm_ui_rows + 1, rv_vt_term_rows);
  RVVtGoto(asm_ui_rows, 0);
  RVVtFlush;
  AsmUiWrap(0);
}

U0 AsmUiClose()
{
  //Back to an ordinary terminal: the panes go, what the prompt printed stays.
  if (!asm_ui_on)
    return;
  asm_ui_on = 0;
  RVVtResizeReports(FALSE);
  RVVtSaveCur;
  AsmUiRegion(0, 0);
  RVVtRestoreCur;
  AsmUiErase;
  RVVtFlush;
  AsmUiWrap(0);
  RVLineEdWrap(0);
}

U0 AsmUiTooSmall()
{
  Print("  a %dx%d terminal is too small for the register pane: plain mode\n", rv_vt_term_cols, rv_vt_term_rows);
}

U0 AsmUiResized()
{
  //The terminal changed size: RVVtSizeSet calls this from the line editor and from the probe.
  if (!asm_ui_on)
    return;
  if (!AsmUiLayout) {
    AsmUiClose;
    AsmUiTooSmall;
    return;
  }
  AsmUiMemLatch;
  AsmUiScreen;
}
extern I64 RVHashComplete(U8 *word, U8 *out, I64 max);
I64 AsmUiCandidates(U8 *word, U8 *out, I64 max)
{
  //A mnemonic of this arm's catalog, where one is expected (the line's first word, or after
  //`doc`), after `p` a class, after `u` or `t` a function. 1 = `out` replaces the word (as far as the candidates agree), 2 = they were listed.
  U8 *rec, *s = rv_led_line;
  I64 n = StrLen(word), hits = 0, k = 0, pass, field = 0;
  s = AsmReplSkip(s);
  if ((*s == 'u' || *s == 't') && s[1] == ' ')
    return RVHashComplete(word, out, max);
  if (AsmReplWord(s, "doc"))
    s = AsmReplSkip(s + 3);
  else if (AsmReplWord(s, "p") && s[1]) {
    s = AsmReplSkip(s + 1);
    field = 2;
  }
  if (!n || s + n != rv_led_line + rv_led_pos)
    return 0;
  StkAsmDocReady;
  for (pass = 0; pass < 2; pass++) {
    rec = arch_asm_doc_raw;
    while (rec && *rec) {
      StkAsmDocField(rec, field);
      //a class counts once, at its first record
      if (!StrNCmp(stk_asm_doc_buf, word, n) && (!field || StkAsmDocClassNth(stk_asm_doc_buf, 0) == rec)) {
        if (pass)
          Print("  %s", stk_asm_doc_buf);
        else if (!hits++) {
          for (k = 0; stk_asm_doc_buf[k] && k < max - 1; k++)
            out[k] = stk_asm_doc_buf[k];
          out[k] = 0;
        } else {
          k = 0;
          while (out[k] && out[k] == stk_asm_doc_buf[k])
            k++;
          out[k] = 0;
        }
      }
      rec = StkAsmDocNext(rec);
    }
    if (!pass) {
      if (!hits)
        return 0;
      if (hits == 1 || k > n)
        return 1;
      Print("\n");
    }
  }
  Print("\n");
  return 2;
}

I64 AsmUiComplete(U8 *word, U8 *out, I64 max)
{
  //Tab. A list of candidates scrolls a sidebar, and the line goes on without a new prompt.
  I64 res = AsmUiCandidates(word, out, max);
  if (res == 2)
    AsmUiPrePrompt;
  return res;
}

U0 AsmUiOpen(I64 want)
{
  //Put the full screen up, if it is wanted and the terminal can. want: AsmRepl's argument. A
  //terminal that does not answer the probe is sent nothing more.
  if (asm_ui_on)
    AsmUiClose;
  if (!want)
    return;
  if (!RVVtProbeSize(ASM_UI_PROBE_MS) && want < 0)
    return;
  if (!AsmUiLayout) {
    AsmUiTooSmall;
    return;
  }
  rv_vt_utf8 = 1;
  rv_vt_color = 1;
  asm_ui_on = 1;
  asm_ui_mem_ok = 0;
  asm_ui_steps = asm_stk_n;
  AsmUiMemLatch;
  AsmUiScreen;
  RVVtOnResize(&AsmUiResized);
  RVLineEdPrePrompt(&AsmUiPrePrompt);
  RVVtResizeReports(TRUE);
}

U0 AsmUiRedraw()
{
  //`r`: ask the size again (not every terminal reports a resize) and start from a clear screen.
  if (rv_vt_probe_ok)
    RVVtProbeSize(ASM_UI_PROBE_MS);
  if (asm_ui_on)
    AsmUiScreen;
}

Bool AsmUiMemAt(U8 *arg)
{
  //`d ADDR`: point the pane. FALSE: not one plain address, so AsmReplDump prints (or explains).
  I64 i, v;
  arg = AsmReplSkip(arg);
  if (*arg == '%')
    arg++;
  if (!*arg) {
    asm_ui_mem_slot = ASM_STK_SCRATCH_SLOT;
    AsmUiMemLatch;
    return TRUE;
  }
  for (i = 0; i < ASM_STK_SLOTS; i++)
    if (AsmReplWord(arg, AsmReplName(i)) && !*AsmReplSkip(arg + StrLen(AsmReplName(i)))) {
      asm_ui_mem_slot = i;
      AsmUiMemLatch;
      return TRUE;
    }
  arg = AsmReplNum(arg, &v);
  if (!arg || *AsmReplSkip(arg))
    return FALSE;
  asm_ui_mem_slot = -1;
  asm_ui_mem_fix = v;
  AsmUiMemLatch;
  return TRUE;
}

U0 AsmUiAfterLine()
{
  //After every asm line: memory is read again only if an instruction ran, so its red survives a
  //line that ran nothing, as the registers' does.
  if (asm_stk_n != asm_ui_steps) {
    asm_ui_steps = asm_stk_n;
    AsmUiMemLatch;
  }
  if (!asm_ui_side)
    AsmUiPaint(FALSE);
  //a sidebar is painted by the prompt that comes next
}
