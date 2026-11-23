// rv32 has NO body of its own for this file yet: it compiles rv64's, which is RISC-V but written
// for XLEN=64 (`sd`/`ld`, single-register I64 results), so "compiles" here is not "correct".
// Replace this include with an rv32 body, one file at a time, each with its own gate.
#include "../riscv/ArchExplore"
