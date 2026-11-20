// THE CONTRACT for Kernel/Arch/<isa>/ArchClk.HC: the core clock, measured against the platform
// timer (Kernel/RVClkUi.HC's Clk() prints it). Unresolved on an arm without a body, never a stub.
extern I64 RVClkMeasureCoreHz(I64 ms);
