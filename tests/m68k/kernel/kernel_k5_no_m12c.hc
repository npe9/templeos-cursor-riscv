// A K5 control for the big-endian rule M12c: the guest front end without the integer-union subscript mirror (v.u16[k] is element k^(n-1))
// (Compiler/PrsExp.HC CMP_NO_M12C). The smoke requires that rule's k5 line to answer the
// unmirrored byte view, exactly, and the other two rules' lines to stay ok: the line needs this
// rule, and only this one.
#define CMP_NO_M12C 1
#include "kernel_k5.hc"
