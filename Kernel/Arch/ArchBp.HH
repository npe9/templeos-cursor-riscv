// THE CONTRACT for Kernel/Arch/<isa>/ArchBp.HC: software breakpoints, the names the image's pub
// table registers. RVWinSerial.HC declares the other two it calls (RVBpSymPrint, RVBpRestoreAll)
// itself. An arm without an ArchBp.HC body leaves them as unresolved imports, never stubs.
extern I64 RVBp(I64 addr = 0);
extern I64 RVBpClr(I64 addr = 0);
