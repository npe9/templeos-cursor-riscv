// The K4 control: the same unit with OptPass012-6 skipped. The parser alone leaves ADD/MUL/SHL
// and no constant 25, so the fold check must go red. That proves the 25 comes from the passes
// running on the 68040, not from the parser or the test.
#define K4_CTRL_NO_PASSES 1
#include "kernel_k4.hc"
