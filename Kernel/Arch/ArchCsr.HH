// THE CONTRACT for Kernel/Arch/<isa>/ArchCsr.HC that neutral files name: CsrNum, which the image's
// pub table registers, and the last trap's three registers, which RVCrashMon shows. The other
// RVWinCsrr* readers in the same file are called only from other ASP files, so they are not part of
// the contract. Unresolved on an arm without a body.
extern I64 CsrNum(I64 num);
extern I64 RVWinCsrrMcause();
extern I64 RVWinCsrrMepc();
extern I64 RVWinCsrrMtval();
