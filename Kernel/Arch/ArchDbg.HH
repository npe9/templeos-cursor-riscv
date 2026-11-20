// THE CONTRACT for Kernel/Arch/<isa>/ArchDbg.HC: the console debugger's ISA half. Every arm's
// image includes this header, so a caller in a neutral file (Kernel/RVWinSerial.HC's command
// dispatch, Kernel/RVDbgView.HC) compiles on an arm whose ArchDbg.HC does not define these yet;
// there they are unresolved imports, never stubs. The RV prefixes are the names as they were
// moved; renaming them is a separate step.
extern U8 *RVWinMcauseName(I64 v);
extern U0 RVWinSerialRegs();
extern U0 RVWinSerialCsrs();
extern I64 Reg(U8 *name);
extern U0 RVWinSerialFault();
