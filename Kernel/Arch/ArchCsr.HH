// THE CONTRACT for Kernel/Arch/<isa>/ArchCsr.HC that a neutral file names: CsrNum, which the
// image's pub table registers. The RVWinCsrr* readers in the same file are called only from other
// ASP files, so they are not part of the contract. Unresolved on an arm without a body.
extern I64 CsrNum(I64 num);
