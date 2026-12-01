// A K5 control for the big-endian rule M12b: the guest front end without the Bt/Bts index mirror (the bit's byte is mirrored within its element)
// (Compiler/PrsExp.HC CMP_NO_M12B). The smoke requires that rule's k5 line to answer the
// unmirrored byte view, exactly, and the other two rules' lines to stay ok: the line needs this
// rule, and only this one.
#define CMP_NO_M12B 1
#include "kernel_k5.hc"
