#ifndef RV_CFS_PSP_HC
#define RV_CFS_PSP_HC
// The cFS Platform Support Package for TempleOS/RISC-V.
//
// This is the layer cFE calls to reach the board. Unlike everything under Kernel/Cfs/cfe and
// Kernel/Cfs/osal, it is NOT a translation of NASA code -- the PSP is board-specific by
// definition, and NASA's is written against VxWorks or Linux. It is hand-written here against
// the primitives this kernel already has.
//
// ### EVERY FUNCTION HERE MUST EXIST, EVEN THE ONES THAT CANNOT WORK
//
// Measured 2026-10-30: a HolyC function that is DECLARED and never DEFINED compiles with no
// error, emits an indirect call through an import slot, leaves that slot ZERO, and does not
// appear in the blob's import trailer at all. The call becomes `jalr` to address 0. So an
// unimplemented PSP entry point is not a missing feature, it is a jump to zero that only
// surfaces as a trap with mepc=0 if that path happens to run. Every one of the 21 functions
// cFE calls is therefore defined below; the ones with no hardware behind them return an
// honest CFE_PSP_ERROR_NOT_IMPLEMENTED rather than lying or vanishing.
// tools/cfs/psp_osal_todo.py is the only warning available and lists what is still missing.
//
// ### RETAINED STATE
//
// The reset area, the Critical Data Store and the RAM disk must survive a PROCESSOR reset but
// not a power cycle. This board's DDR retains its contents across a warm reset -- measured,
// docs/CFS_PLAN.md -- which is exactly that contract. They live in a DRAM region placed by
// CONFIG_CFS_PSP_RESERVE_BASE, kept out of every other arena by
// tools/cfs/check_psp_reserve.py, because a wrong address here is silent corruption of
// whichever arena it lands in.
#include "../cfe/cfe_psp_iodriver.HC"

// PSP return codes, defined HERE because the PSP is the layer that owns them -- and because
// they are not otherwise available to it. In this translation `CFE_PSP_ERROR` is defined in
// Kernel/Cfs/mm/mm_utils.HC and `CFE_PSP_ERROR_NOT_IMPLEMENTED` in Kernel/Cfs/mm/mm_dump.HC,
// i.e. inside the Memory Manager APP: each landed where it was first needed during the
// translation. That is a layering artifact, not NASA's structure (both live in cfe_psp.h
// upstream), and it means a PSP built without MM compiled in has no error codes at all.
// Guarded so that including MM too is not a redefinition.
#ifndef CFE_PSP_SUCCESS
#define CFE_PSP_SUCCESS 0
#endif
#ifndef CFE_PSP_ERROR
#define CFE_PSP_ERROR -1
#endif
#ifndef CFE_PSP_ERROR_NOT_IMPLEMENTED
#define CFE_PSP_ERROR_NOT_IMPLEMENTED -27
#endif
// Memory types, same story: Kernel/Cfs/mm/mm_utils.HC owns these in this translation.
#ifndef CFE_PSP_MEM_RAM
#define CFE_PSP_MEM_RAM    1
#endif
#ifndef CFE_PSP_MEM_EEPROM
#define CFE_PSP_MEM_EEPROM 2
#endif
#ifndef CFE_PSP_MEM_ANY
#define CFE_PSP_MEM_ANY    3
#endif

#define RV_PSP_RESET_AREA_OFF  0x000000
#define RV_PSP_RESET_AREA_CAP  0x040000
#define RV_PSP_CDS_OFF         0x040000
#define RV_PSP_CDS_CAP         0x010000
#define RV_PSP_RAMDISK_OFF     0x100000
#define RV_PSP_RAMDISK_CAP     0x200000

// Set once by RVCfsPspInit, so every accessor can refuse instead of writing to address 0 on a
// platform whose CONFIG_CFS_PSP_RESERVE_BASE is 0 (every board but virt and the FU740 pair).
I64 rv_psp_reserve = 0;
U32 rv_psp_reset_type = CFE_PSP_RST_TYPE_POWERON;
U32 rv_psp_exception_cnt = 0;

// A signature in retained DRAM is what distinguishes a processor reset from a power-on: if it
// is already there, this DRAM kept its contents and the reset was warm.
#define RV_PSP_SIGNATURE 0x50535052544F5331

// A minimal signed-decimal writer. The kernel's Print/StrPrint are available, but the panic
// path must not depend on the formatter: Panic is reached when invariants have already failed,
// and StrPrint allocates. This touches nothing but the UART.
U0 RVCfsPspPutI64(I64 v)
{
  U8 d[24];
  U8 one[2];
  I64 i = 0;
  I64 j;
  if (v < 0) {
    RVUartPutS("-");
    v = -v;
  }
  if (!v)
    d[i++] = '0';
  while (v > 0) {
    d[i++] = '0' + v % 10;
    v /= 10;
  }
  j = i;
  one[1] = 0;
  while (j > 0) {
    j--;
    one[0] = d[j];
    RVUartPutS(one);
  }
}

I64 RVCfsPspReserveBase()
{
  return CONFIG_CFS_PSP_RESERVE_BASE;
}

Bool RVCfsPspHaveStore()
{
  return rv_psp_reserve != 0;
}

U0 RVCfsPspInit()
{
  I64 *sig;
  rv_psp_reserve = CONFIG_CFS_PSP_RESERVE_BASE;
  if (!rv_psp_reserve) {
    rv_psp_reset_type = CFE_PSP_RST_TYPE_POWERON;
    return;
  }
  // The signature sits in the last 8 bytes of the reset-area slot so it cannot be mistaken for
  // part of CFE_ES_ResetData_t, which cFE owns and will happily memset.
  sig = rv_psp_reserve + RV_PSP_RESET_AREA_OFF + RV_PSP_RESET_AREA_CAP - 8;
  if (*sig == RV_PSP_SIGNATURE) {
    rv_psp_reset_type = CFE_PSP_RST_TYPE_PROCESSOR;
  } else {
    rv_psp_reset_type = CFE_PSP_RST_TYPE_POWERON;
    MemSet(rv_psp_reserve, 0, CONFIG_CFS_PSP_RESERVE_SIZE);
    *sig = RV_PSP_SIGNATURE;
  }
}

U32 RVCfsPspResetType()
{
  return rv_psp_reset_type;
}

// --- time ----------------------------------------------------------------------------------
// OS_time_t.ticks is in OS_TIME_TICKS_PER_SECOND units: 10,000,000 per second, i.e. 100 ns.
// The CLINT runs at CONFIG_TIMEBASE_FREQ, which across this tree's boards is 10 kHz
// (opentitan) to 100 MHz (amd_microblaze_v) -- so neither a constant scale nor
// `10000000 / FREQ` is correct: the latter is 0 at 100 MHz and loses a factor of 2.5 at the
// JH7110's 4 MHz. Splitting into whole seconds plus remainder is exact and cannot overflow:
// the remainder is under FREQ (max 1e8), and 1e8 * 1e7 = 1e15, well inside I64.
//
// Getting this wrong is not hypothetical. CfsTimeSec divided microseconds by
// CONFIG_TIMEBASE_FREQ and so reported the same two seconds of mission time as 0 on virt and 2
// on the FU740, in the MET field of real telemetry, for as long as nothing printed it.
// PURE, and separate from the clock read on purpose. A delay-based check of the scaling is a
// TAUTOLOGY on this kernel: Busy() on RISC-V is
//     i = GetTSC + CONFIG_TIMEBASE_FREQ * uS / 1000000;  while (GetTSC < i);
// so it waits FREQ/100 ticks for 10 ms, and a conversion that multiplies by
// OS_TIME_TICKS_PER_SECOND and divides by FREQ gives exactly 100,000 back whatever FREQ is.
// The constant cancels, and the check passes on every board with any scale factor at all.
// Taking raw ticks as an ARGUMENT lets the smoke assert the one thing that actually pins the
// units: one second's worth of raw ticks must convert to exactly OS_TIME_TICKS_PER_SECOND.
// The frequency is a PARAMETER, not CONFIG_TIMEBASE_FREQ, so a test can pick one that
// discriminates. It had to be: with the frequency baked in, replacing this whole conversion
// with `return raw;` still PASSED on virt, because virt's CONFIG_TIMEBASE_FREQ is 10 MHz and
// OS_TIME_TICKS_PER_SECOND is 10,000,000 -- the scale factor there is exactly 1, so the
// identity conversion is correct on virt and the assertion was blind on the very platform it
// ran on. Only qb50's 1 MHz could see it. Taking f as an argument lets the smoke assert the
// property with a synthetic frequency and fail on every board.
I64 RVCfsPspTicksScaleF(I64 raw, I64 f)
{
  if (f <= 0)
    return 0;
  // Whole seconds plus remainder: exact, and cannot overflow. The remainder is under f (at
  // most 1e8 across this tree's boards) and 1e8 * 1e7 = 1e15, well inside I64. The tempting
  // `raw * OS_TIME_TICKS_PER_SECOND / f` overflows after about a day at 100 MHz, and
  // `raw * (OS_TIME_TICKS_PER_SECOND / f)` is zero at 100 MHz and loses a factor of 2.5 at
  // the JH7110's 4 MHz.
  return (raw / f) * OS_TIME_TICKS_PER_SECOND + ((raw % f) * OS_TIME_TICKS_PER_SECOND) / f;
}

I64 RVCfsPspTicksScale(I64 raw)
{
  return RVCfsPspTicksScaleF(raw, CONFIG_TIMEBASE_FREQ);
}

I64 RVCfsPspTicks100ns()
{
  return RVCfsPspTicksScale(RVClintMtime());
}

U0 CFE_PSP_GetTime(OS_time_t *LocalTime)
{
  if (!LocalTime)
    return;
  LocalTime->ticks = RVCfsPspTicks100ns;
}

U0 CFE_PSP_Get_Timebase(U32 *Tbu, U32 *Tbl)
{
  I64 t = RVClintMtime();
  if (Tbu)
    *Tbu = (t >> 32) & 0xFFFFFFFF;
  if (Tbl)
    *Tbl = t & 0xFFFFFFFF;
}

U32 CFE_PSP_GetTimerTicksPerSecond()
{
  return CONFIG_TIMEBASE_FREQ;
}

U32 CFE_PSP_GetTimerLow32Rollover()
{
  // The low 32 bits of CLINT mtime wrap at 2^32 ticks, not at a decimal boundary. cFE treats 0
  // as "a true binary rollover" rather than a count, which is what this counter does.
  return 0;
}

// --- identity ------------------------------------------------------------------------------
// A MISSION constant, not a board one: it identifies the spacecraft in every CCSDS packet.
// It belongs in a mission configuration when there is a mission; until then it is stated here
// as an obvious placeholder rather than hidden behind a Kconfig default that would look chosen.
// The differential driver uses 0x5A5A, and matching it keeps a board transcript comparable
// with the host one.
#define RV_PSP_SPACECRAFT_ID 0x5A5A

U32 CFE_PSP_GetSpacecraftId()
{
  return RV_PSP_SPACECRAFT_ID;
}

U0 CFE_PSP_GetVersionNumber(U8 *VersionNumbers)
{
  if (!VersionNumbers)
    return;
  VersionNumbers[0] = 1;
  VersionNumbers[1] = 6;
  VersionNumbers[2] = 0;
  VersionNumbers[3] = 0;
}

U8 *CFE_PSP_GetVersionString()
{
  return "TempleOS-RV PSP 1.6.0";
}

// --- retained storage ----------------------------------------------------------------------
I32 CFE_PSP_GetResetArea(U64 *PtrToResetArea, U32 *SizeOfResetArea)
{
  if (!RVCfsPspHaveStore)
    return CFE_PSP_ERROR;
  if (PtrToResetArea)
    *PtrToResetArea = rv_psp_reserve + RV_PSP_RESET_AREA_OFF;
  // Minus the 8 signature bytes at the top, which are the PSP's and not cFE's.
  if (SizeOfResetArea)
    *SizeOfResetArea = RV_PSP_RESET_AREA_CAP - 8;
  return CFE_PSP_SUCCESS;
}

I32 CFE_PSP_GetVolatileDiskMem(U64 *PtrToVolDisk, U32 *SizeOfVolDisk)
{
  if (!RVCfsPspHaveStore)
    return CFE_PSP_ERROR;
  if (PtrToVolDisk)
    *PtrToVolDisk = rv_psp_reserve + RV_PSP_RAMDISK_OFF;
  if (SizeOfVolDisk)
    *SizeOfVolDisk = RV_PSP_RAMDISK_CAP;
  return CFE_PSP_SUCCESS;
}

I32 CFE_PSP_GetCDSSize(U32 *SizeOfCDS)
{
  if (!RVCfsPspHaveStore)
    return CFE_PSP_ERROR;
  if (SizeOfCDS)
    *SizeOfCDS = RV_PSP_CDS_CAP;
  return CFE_PSP_SUCCESS;
}

I32 CFE_PSP_WriteToCDS(U8 *PtrToDataToWrite, U32 CDSOffset, U32 NumBytes)
{
  U8 *dst;
  if (!RVCfsPspHaveStore || !PtrToDataToWrite)
    return CFE_PSP_ERROR;
  // Both halves of the bound, and in this order: CDSOffset + NumBytes is computed in U32 and
  // could wrap, so the offset is range-checked on its own first.
  if (CDSOffset >= RV_PSP_CDS_CAP || NumBytes > RV_PSP_CDS_CAP - CDSOffset)
    return CFE_PSP_ERROR;
  dst = rv_psp_reserve + RV_PSP_CDS_OFF + CDSOffset;
  MemCpy(dst, PtrToDataToWrite, NumBytes);
  return CFE_PSP_SUCCESS;
}

I32 CFE_PSP_ReadFromCDS(U8 *PtrToDataFromRead, U32 CDSOffset, U32 NumBytes)
{
  U8 *src;
  if (!RVCfsPspHaveStore || !PtrToDataFromRead)
    return CFE_PSP_ERROR;
  if (CDSOffset >= RV_PSP_CDS_CAP || NumBytes > RV_PSP_CDS_CAP - CDSOffset)
    return CFE_PSP_ERROR;
  src = rv_psp_reserve + RV_PSP_CDS_OFF + CDSOffset;
  MemCpy(PtrToDataFromRead, src, NumBytes);
  return CFE_PSP_SUCCESS;
}

// --- memory map ----------------------------------------------------------------------------
// THE SAFETY-RELEVANT ONE. CS and MM both defer "is this real memory, and of the right kind?"
// to this function, so with it stubbed every address the ground names is accepted. The
// differential driver's version ignores all three arguments and returns success; this one does
// not. It answers for DRAM only, which is the honest extent of what this port knows.
I32 CFE_PSP_MemValidateRange(U64 Address, I64 Size, U32 MemoryType)
{
  U64 lo = CONFIG_DRAM_BASE;
  U64 hi = CONFIG_DRAM_BASE + CONFIG_DRAM_SIZE;
  if (Size < 0)
    return CFE_PSP_ERROR;
  // NASA's PSP distinguishes CFE_PSP_INVALID_MEM_ADDR / _RANGE / _TYPE. This port has not
  // translated those constants, and inventing them here would be a new claim about NASA's
  // interface -- every caller (cs_cmds.HC:414, md_utils.HC, mm_utils.HC) tests only
  // `Status == CFE_SUCCESS`, so a single honest error is sufficient and is not a lie. When
  // those constants are translated, split these three returns.
  if (Address < lo || Address >= hi)
    return CFE_PSP_ERROR;
  if (Size > hi - Address)
    return CFE_PSP_ERROR;
  // No EEPROM is mapped on this board, so a request for one is refused rather than silently
  // satisfied out of DRAM -- the whole point of the MemoryType argument.
  if (MemoryType == CFE_PSP_MEM_EEPROM)
    return CFE_PSP_ERROR;
  return CFE_PSP_SUCCESS;
}

I32 CFE_PSP_GetCFETextSegmentInfo(U64 *PtrToCFESegment, U32 *SizeOfCFESegment)
{
  // NOT IMPLEMENTED, and that is the safer answer. CS checksums this range to notice in-flight
  // corruption of the cFE code, stores the result as a baseline, and reports corruption when it
  // changes. The link address is known but the true extent is NOT -- the loader does not export
  // segment bounds yet -- so the only candidate is the window from the entry point to the
  // kernel MAlloc arena, roughly 30 MiB that spans the image AND whatever follows it. Returning
  // success with that extent would make CS guard the wrong region and then alarm on it, which
  // is worse than not guarding it: an over-estimate reported as success is a false claim about
  // what is protected. Refusing makes CS skip the segment. Same reasoning as the exception
  // hooks below. Closing this is loader work, not PSP work.
  if (PtrToCFESegment)
    *PtrToCFESegment = 0;
  if (SizeOfCFESegment)
    *SizeOfCFESegment = 0;
  return CFE_PSP_ERROR_NOT_IMPLEMENTED;
}

// --- reset and panic -----------------------------------------------------------------------
U0 CFE_PSP_Restart(U32 ResetType)
{
  I64 *sig;
  if (RVCfsPspHaveStore) {
    sig = rv_psp_reserve + RV_PSP_RESET_AREA_OFF + RV_PSP_RESET_AREA_CAP - 8;
    // A POWERON request must NOT look warm on the way back up, so the signature is cleared.
    // Clearing it is what makes CFE_PSP_RST_TYPE_POWERON mean what the ground asked for.
    if (ResetType == CFE_PSP_RST_TYPE_POWERON)
      *sig = 0;
    else
      *sig = RV_PSP_SIGNATURE;
  }
  RVUartPutS("PSP: restart requested\n");
  if (RVSifiveCanReset)
    RVSifiveReset;
  // Reached only if the board has no reset device wired. Saying so is better than returning to
  // a caller that believes the machine is about to restart.
  RVUartPutS("PSP: no reset device on this platform -- halting instead\n");
  while (TRUE)
    ;
}

U0 CFE_PSP_Panic(I32 ErrorCode)
{
  RVUartPutS("PSP: PANIC code=");
  RVCfsPspPutI64(ErrorCode);
  RVUartPutS("\n");
  // NASA's PSP does not return from Panic, and cFE's startup path relies on that: cfe_es_start
  // carries comments noting that a Panic which RETURNS continues into code whose invariants
  // have already failed. The differential driver's version counts and returns, which is a
  // host-side convenience, not the contract.
  while (TRUE)
    ;
}

// --- exceptions ----------------------------------------------------------------------------
// NOT IMPLEMENTED, and deliberately loud about it. The kernel has the pieces -- RVTrapInit
// installs mtvec, and RVTrapRecoverArm/Cause/Epc/Tval give a frozen frame -- but wiring cFE's
// exception log to them needs a trap handler that can attribute a fault to a cFE task, and
// there is no task-id plumbing from the trap vector yet. Returning NOT_IMPLEMENTED means
// cfe_es_erlog records "no exception data" instead of reading an uninitialised buffer and
// reporting a fault that never happened.
U0 CFE_PSP_AttachExceptions()
{
  RVUartPutS("PSP: AttachExceptions -- not implemented (see RVCfsPsp.HC)\n");
}

U0 CFE_PSP_SetDefaultExceptionEnvironment()
{
  // No-op by design: on this board the trap environment is established by RVTrapInit before any
  // cFE code runs, so there is nothing for cFE to set per-task yet.
}

U32 CFE_PSP_Exception_GetCount()
{
  return rv_psp_exception_cnt;
}

I32 CFE_PSP_Exception_GetSummary(U32 *ContextLogId, U32 *TaskId, U8 *ReasonBuf, U32 ReasonSize)
{
  if (ContextLogId)
    *ContextLogId = 0;
  if (TaskId)
    *TaskId = 0;
  if (ReasonBuf && ReasonSize)
    ReasonBuf[0] = 0;
  return CFE_PSP_ERROR_NOT_IMPLEMENTED;
}

I32 CFE_PSP_Exception_CopyContext(U32 ContextLogId, U8 *ContextBuf, U32 ContextSize)
{
  if (ContextBuf && ContextSize)
    MemSet(ContextBuf, 0, ContextSize);
  return CFE_PSP_ERROR_NOT_IMPLEMENTED;
}
#endif
