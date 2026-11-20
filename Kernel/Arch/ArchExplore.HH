// THE CONTRACT for Kernel/Arch/<isa>/ArchExplore.HC: the register explorer's ISA half, the
// names neutral files call or register as REPL pubs (Compiler/RVExePubs.HC, Kernel/RVDbgView.HC,
// the image's pub table). An arm whose ArchExplore.HC does not define them yet leaves them as
// unresolved imports, never stubs. The names are RISC-V's own as moved; an arm implements the ones
// that mean something on it.
extern U8 *McauseCauseName(I64 v);
extern U0 Mstatus();
extern U0 Mcause();
extern U0 Csr(U8 *name);
extern U0 Plic(I64 max_irq = 32);
extern U0 Pmp();
extern I64 PgAt(I64 root, I64 va, I64 levels = 3);
extern I64 Pg(I64 va);
extern U0 Pt();
extern I64 PtDemo();
extern I64 PtWalk();
extern U0 Uptime();
