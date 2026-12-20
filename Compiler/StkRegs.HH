// StkRegs.HH -- the register view the guest front end gets on an arm whose guest back end is
// Compiler/BackStk.HC (x86-64, arm64). Include it AFTER the kernel PRJ and BEFORE
// Compiler/CompilerFront.PRJ, with CMP_ARCH_DIR already defined by the arm.
//
// It keeps KernelA.HH's own register NUMBERS (they are LOGICAL here: each arm's
// BackStk_<isa>.HC maps them to its registers) and turns register variables OFF. With
// REGG_LOCAL_VARS and REGG_LOCAL_NON_PTR_VARS zero, OptPass3 keeps every local in the frame,
// and the operands the back end sees are only DISP (off the frame or a temporary), IMM, STK
// and REG temporaries (measured: r0, r8, r9). The RISC-V sibling is RISCVRegs.HH.
#ifndef STK_REGS_HH
#define STK_REGS_HH
// asm{} on this arm is Compiler/AsmText.HC's `Name:: ISA <arm>;` text, not Asm_RV's RISC-V
// (Compiler/Asm.HC's PrsAsmBlk hands the block over).
#define CMP_STK_ASM 1
#undef REGG_LOCAL_VARS
#undef REGG_LOCAL_NON_PTR_VARS
#define REGG_LOCAL_VARS 0
#define REGG_LOCAL_NON_PTR_VARS 0
// The neutral back end (BackStk.HC) and the arm's primitives (BackStk_<isa>.HC) share these.
// Conditions (BSABr, BSACmpSet). Unsigned = signed + BS_UNS.
#define BS_EQ		0
#define BS_NE		1
#define BS_LT		2
#define BS_GT		3
#define BS_LE		4
#define BS_GE		5
#define BS_UNS		8
#define BS_Z		16
#define BS_NZ		17
#define BS_ANDZ		18
#define BS_ANDNZ	19
// Binary operations (BSAOp): A = A op B.
#define BS_ADD		0
#define BS_SUB		1
#define BS_MUL		2
#define BS_AND		3
#define BS_OR		4
#define BS_XOR		5
#define BS_SHL		6
#define BS_SHR		7
#define BS_SAR		8
#define BS_DIV		9
#define BS_UDIV		10
#define BS_MOD		11
#define BS_UMOD		12
// Unary operations (BSAUnary): A = op A.
#define BS_NEG		0
#define BS_COM		1
#define BS_NOT		2
#define BS_BOOL		3
// Floating point (BSAFOp): A = A op B, both F64 BIT PATTERNS in integer registers (the host
// convention: an F64 travels as its raw 64 bits). The arm moves them through its own FP
// registers for the one instruction. BS_FMOD is upstream's a-ToF64(ToI64(a/b))*b, the
// truncation through a SIGNED 64-bit integer, as both host back ends spell it.
#define BS_FADD		0
#define BS_FSUB		1
#define BS_FMUL		2
#define BS_FDIV		3
#define BS_FMOD		4
// Where a call's target comes from (BSACall): the target itself (IC_CALL), a pointer at that
// address (IC_CALL_INDIRECT2: an extern's exe_addr, filled when it is defined), or the stack
// slot after the n arguments (IC_CALL_INDIRECT: a function pointer, pushed before them).
#define BS_CALL_IMM	0
#define BS_CALL_MEM	1
#define BS_CALL_SLOT	2
// AOT only (BackStk.HC, AOT): a function of the module at a module offset, one with no body yet
// (patched by BSACallPatch when it has one), and an import (patched by Load).
#define BS_CALL_MOD	3
#define BS_CALL_EXT	4
#define BS_CALL_IMPORT	5
// The machine registers, as the primitives name them.
#define BS_A		0
#define BS_B		1
#define BS_P		2
// The function whose IC_ENTER/IC_LEAVE is being lowered (BSEnterLeave), for an arm that needs a
// parameter's TYPE in its prologue: m68k, big-endian, copies a narrow one to its slot's head.
CHashFun *bs_enter_fun = NULL;
// Set by OptPass789A on every entry (JIT compiles nest inside a Cmp): the module offset this code
// will be stored at, or -1 under JIT; the offset in this code of the IC being lowered; and the
// offset in that IC's body of the field or instruction a later patch fills.
I64 bs_aot_rip = -1;
I64 bs_ic_rip = 0;
I64 bs_fix_at = 0;
// The run-time names this IC's code imports (BSRtFix): one entry per field, with its offset in the
// IC's body. One IC can call several helpers (a`b with conversions, an F64 %= on an integer).
#define BS_RT_FIXES	16
I64 bs_rt_cnt = 0;
U8 *bs_rt_name[BS_RT_FIXES];
I64 bs_rt_at[BS_RT_FIXES];
#endif
