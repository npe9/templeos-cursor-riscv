// rv32 has NO body of its own for this file yet: it compiles rv64's, which is RISC-V but written
// for XLEN=64 (`sd`/`ld` context slots), so "compiles" here is not "correct". The rv32 stepper is
// T4 in docs/SELF_HOST_PER_ISA.md section 9 (4-byte slots, XLEN-32 wrapper).
#include "../riscv/ArchAsmCtx"
