// A K5 control for the big-endian rule M12d: the guest front end without the scalar-typed class member offset mirror (U16 class: offset n-o-w)
// (Compiler/PrsExp.HC CMP_NO_M12D). The smoke requires that rule's k5 line to answer the
// unmirrored byte view, exactly, and the other two rules' lines to stay ok: the line needs this
// rule, and only this one.
#define CMP_NO_M12D 1
#include "kernel_k5.hc"
