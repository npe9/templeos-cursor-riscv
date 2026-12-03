// A comment that ends a line stays on that line; moved below, it reads as the next line's.
class CSlot
{
  I64 len; // bytes written so far
  I64 pos;
};

U0 SlotReset(CSlot *s)
{ // the whole slot
  s->len = 0; // empty
  if (s->pos) { // only when open
    s->pos = 0;
  } // closed
  // a comment on its own line stays there
  s->pos = 1;
}
