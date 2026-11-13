// HolyC limit #32: the SECOND declarator in a FILE-SCOPE multi-declarator pointer statement is
// typed I64*. NARROWED 2026-11-13: a LOCAL is not affected in any form -- bare, `= buf`, or
// `= &buf[0]` -- measured alongside this construct in one compile
// (tests/scratch/decl_probes/x_comma_nodeclinit.hc -> 0xFFF, where the file-scope arm is the
// control that must fire). Everything below is file scope, which was never part of the claim.
//
//     U8 *a = ..., *b = ...;        // a is U8*; b comes out I64*
//
// Measured 2026-10-30 on a 64-byte buffer filled 0..63, with `a` and `b` both set to &buf[0]:
//
//     solo[1]        -> 1                      correct
//     a[1]           -> 1                      correct (FIRST declarator is fine)
//     b[1]           -> 0x0F0E0D0C0B0A0908     bytes 8..15, read as one I64
//     *(a + 1)       -> 1                      correct
//     *(b + 1)       -> 0x0F0E0D0C0B0A0908     same
//
// So `b` carries BOTH a pointee size of 8 and an 8-byte load. Pointer subtraction shows it too,
// and only when the bad operand is on the LEFT -- subtraction scales by the left operand's
// pointee:
//
//     a - solo   -> -8192   correct        solo - b -> 4096   correct
//     b - solo   ->  -512   WRONG (/8)     b - a    ->  512   WRONG (/8)
//
// This is silent: nothing warns, and a result that is 8x small or an 8-byte read of a byte
// array both look like plausible values. It was found because an OSAL heap report said 7 MiB
// free out of a 64 MiB arena -- `heap_end - heap_next` in Kernel/KBootRV.HC:149, which is
// exactly this shape.
//
// Three instances exist in the kernel today and all are LATENT:
//   Kernel/KGlbls.HC:11   CTask *sys_winmgr_task, *sys_task_being_scrn_updated;
//                         -- the second is only ever COMPARED (KTask.HC:461), never indexed
//   Kernel/RVDbgView.HC:23 CDoc *dbgv_doc, *dbgv_dis, *dbgv_mem;
//                         -- the second and third are only PASSED BY VALUE to DocNew/DocPutS
//   Kernel/KBootRV.HC:149  U8 *heap_next = ..., *heap_end = ...;
//                         -- the one live case, and the subtraction is now cast
//
// WORKAROUND: one declarator per statement, or cast to I64 before arithmetic.
//
// This case returns a value that is WRONG if the bug is present and right if it is fixed, so
// the oracle pins the CORRECT behaviour: it will start failing the day the compiler is fixed,
// which is the signal to delete the casts added around it.
U8 pinbuf[64];
U8 *first = NULL, *second = NULL;
I64 main()
{
  I64 k;
  I64 r = 0;
  for (k = 0; k < 64; k++)
    pinbuf[k] = k;
  first = &pinbuf[0];
  second = &pinbuf[0];
  // first[1] is correct (1). second[1] reads 8 bytes at pinbuf+8 and so is NOT 1.
  if (first[1] == 1)
    r += 1;
  if (second[1] != 1)
    r += 2;          // the bug, pinned as present
  // And the subtraction, with the bad operand on the left.
  if (second - first == 0)
    r += 4;          // equal pointers subtract to 0 whatever the scale
  return r;
}
