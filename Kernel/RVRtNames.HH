// RVRtNames.HH: prototypes of rv64's trap, timer and RX-interrupt functions, which the kernel calls
// before their bodies come (Arch/riscv/ArchTrap.HC, ArchYield.HC and ArchTask.HC, Drv/RVUartIrq.HC,
// RVCrashMon.HC). The guest, as stock, refuses a call to a name it has not seen.
// The thin loader (RV_THIN_LOADER) leaves those files out, and the C runtime (bootstrap/holy_rt.h)
// fills the names there. The other arms' bodies: Kernel/KRtPort.HC and Kernel/Arch/<isa>/.
#ifndef RV_RT_NAMES_HH
#define RV_RT_NAMES_HH
extern U0 RVCrashMon();
extern U0 RVCrashMonInit();
extern I64 RVJiffies();
extern I64 RVJiffiesInit(I64 ticks_per_jiffy);
extern I64 RVPreemptReal(I64 interval);
extern I64 RVTaskSwitch(I64 *save, I64 *load);
extern U0 RVTrapInit();
extern I64 RVTrapRecoverArm();
extern I64 RVTrapRecoverArmed();
extern I64 RVTrapRecoverCause();
extern U0 RVTrapRecoverDisarm();
extern I64 RVTrapRecoverEpc();
extern I64 RVTrapRecoverRa();
extern I64 RVTrapRecoverTval();
extern I64 RVUartGetBuffered();
extern U0 RVUartIrqInit();
extern U0 RVUartIrqOff();
extern I64 RVVirtioPciIsrReg(I64 a);
extern I64 RVYieldInit(CTask **fs_slot);
#endif
