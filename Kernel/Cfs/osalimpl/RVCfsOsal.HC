#ifndef RV_CFS_OSAL_HC
#define RV_CFS_OSAL_HC
// The cFS OSAL backend for TempleOS/RISC-V: the 122 `OS_*_Impl` entry points the shared OSAL
// layer calls to reach the operating system.
//
// ### WHY EVERY ONE IS HERE, INCLUDING THE ONES THAT REFUSE
//
// Measured: a HolyC function that is DECLARED and never DEFINED compiles with no error, emits
// an indirect call through an import slot, leaves that slot ZERO, and does not appear in the
// blob's import trailer. The call becomes `jalr` to address 0, discovered only as a trap with
// mepc=0 if that path runs. So "not implemented yet" cannot mean "absent" -- it has to mean a
// defined function that returns OS_ERR_NOT_IMPLEMENTED. That is also what docs/CFS_PLAN.md's
// P2 asks for: "All OSAL entry points present; unimplemented ones return
// OS_ERR_NOT_IMPLEMENTED rather than lying."
//
// THIS FILE IS THE SKELETON. Every function below refuses. Each group is then replaced with a
// real implementation, gated by its own smoke, and `tools/cfs/psp_osal_todo.py` tracks the
// count. Refusing is not a placeholder to be forgotten: it is the only state in which a
// missing backend is VISIBLE, because the alternative compiles just as quietly and jumps to
// zero. What the kernel has to offer each group is recorded in the section comments, so the
// next person does not have to re-survey it.
#include "../psp/RVCfsPsp.HC"
// Only the headers that define types these SIGNATURES name and that survive the kernel
// include. Nothing that defines the portable layer's own globals: re-including osapi_printf.HC
// here pulled OS_printf_buffer_mem and OS_SharedGlobalVars, which are defined earlier in the
// chain, and a backend cannot re-run the layer it sits under.
#include "../osal/os_shared_console.HC"
#include "../osal/os_shared_idmap.HC"
#include "../osal/os_shared_time.HC"
#include "../osal/os_shared_mutex.HC"
#include "../osal/os_shared_binsem.HC"
#include "../osal/os_shared_countsem.HC"
#include "../osal/os_shared_task.HC"
#include "../osal/os_shared_queue.HC"
#include "../osal/os_shared_dir.HC"
#include "../osal/os_shared_filesys.HC"
#include "../osal/os_shared_condvar.HC"
#include "../osal/os_shared_rwlock.HC"
#include "../osal/osapi_heap_decl.HC"
// OS_FdSet is defined in osapi_select.HC, a portable-layer file that also carries that
// layer's globals -- re-including it from under the layer pulls OS_SharedGlobalVars and
// friends, which are defined earlier in the chain. Only the two select entry points name the
// type and both refuse, so the shape is declared here rather than re-running the layer. If
// select is ever implemented this has to agree with osapi_select.HC, which is why the size is
// spelled out rather than guessed.
class OS_FdSet
{
  U8 object_ids[(OS_MAX_NUM_OPEN_FILES + 7) / 8];
};

// OS_MAX_OBJECT_TYPE is the count of id types the shared layer locks independently.
#define RV_OSAL_IDTYPE_MAX 16
I64 rv_osal_lock_saved[RV_OSAL_IDTYPE_MAX];
I64 rv_osal_lock_depth[RV_OSAL_IDTYPE_MAX];
Bool rv_osal_shutdown = FALSE;
// One-shot notice flags. A U0 entry point cannot return OS_ERR_NOT_IMPLEMENTED, so an empty
// body is SILENT -- the caller sees success and the effect simply never happens. For the ones
// that are a genuine gap rather than a correct no-op, say so ONCE on the UART: a per-call
// message would drown the console it is complaining about.
Bool rv_osal_said_console = FALSE;
// Offset applied by OS_SetLocalTime_Impl. RAM-only, and deliberately so -- see there.
I64 rv_osal_time_offset = 0;

// --- printf: 3 ---------------------------------------------------------------
// CONSOLE. The one category with no gap: the kernel's UART is already the console sink.
I32 OS_ConsoleCreate_Impl(OS_object_token_t *token)
{
  // Nothing to create. The UART is brought up before any cFE code runs and the console sink is
  // already registered (RVConsolePutS), so there is no device to open here.
  return OS_SUCCESS;
}
U0 OS_ConsoleOutput_Impl(OS_object_token_t *token)
{
  // NOT YET WIRED, and the reason is an include-order fact rather than a compiler one.
  //
  // An earlier version of this comment claimed the kernel DESTROYS the visibility of cFS
  // classes, citing OS_console_internal_record_t and CFE_SB_Buffer_t as lost after
  // `#include "/Kernel/Kernel_RV.PRJ"`. BOTH SUBJECTS WERE BAD and the claim is withdrawn:
  //   - OS_console_internal_record_t is visible with OR without the kernel once
  //     os_shared_console.HC is actually in the chain -- it simply was not;
  //   - CFE_SB_Buffer_t is not a type in this translation AT ALL. It occurs only inside
  //     comments describing NASA's C, so the probe tested a name that is defined nowhere.
  // Re-measured both ways round: the kernel loses nothing.
  //
  // What is really missing is OS_console_table, which osapi_printf.HC defines -- and that file
  // is not reachable from the include set a cFS-in-kernel image currently assembles. Nor is
  // the differential harness's own list a drop-in: it carries 210 includes PLUS ~40k lines of
  // its own body, and taking the includes alone fails on OS_OBJECT_CREATOR_ANY, which
  // fm_cmd_utils.HC needs before os_shared_idmap.HC provides it. Assembling a complete,
  // correctly ordered cFS include set against a REAL backend is the remaining P2 integration
  // work; the drain itself is eight lines and is written out in the commit that withdrew the
  // claim. Refusing until then keeps the gap visible instead of pointing at address 0.
  //
  // A U0 function cannot refuse by return value, so say it once rather than dropping output
  // silently -- which would look exactly like a working console that nobody wrote to.
  if (!rv_osal_said_console) {
    rv_osal_said_console = TRUE;
    RVUartPutS("OSAL: OS_ConsoleOutput_Impl is not wired -- OS_printf output is DISCARDED "
               "(see Kernel/Cfs/osalimpl/RVCfsOsal.HC)\n");
  }
}

U0 OS_ConsoleWakeup_Impl(OS_object_token_t *token)
{
  // Nothing to wake. OSAL_CONFIG_CONSOLE_ASYNC is undefined in this port, so
  // OS_CONSOLE_IS_ASYNC is false and OS_ConsoleWrite calls OS_ConsoleOutput_Impl directly
  // instead of posting to a utility task -- stated in osapi_printf.HC:29-30. An async console
  // would need a task and a semaphore, and there is no semaphore in this kernel yet.
}

// --- heap: 1 ---------------------------------------------------------------
// HEAP. MAlloc/Free and CHeapCtrl exist; this reports on them.
I32 OS_HeapGetInfo_Impl(OS_heap_prop_t *heap_prop)
{
  // Walks the kernel's own free list. the_heap/heap_next/heap_end are Kernel/KBootRV.HC's
  // first-fit arena, and CMemUnused is the free-block header the rest of the kernel expects.
  CMemUnused *f;
  I64 free_bytes = 0;
  I64 blocks = 0;
  I64 largest = 0;
  I64 crit;
  I64 unalloc;
  if (!heap_prop)
    return OS_ERROR;
  // The list is mutated by MAlloc/Free from any task, so walking it is a critical section.
  // Single core, so masking interrupts is sufficient and is what the kernel itself uses.
  crit = RVCritEnter;
  f = the_heap->malloc_free_lst;
  while (f) {
    free_bytes += f->size;
    blocks++;
    if (f->size > largest)
      largest = f->size;
    f = f->next;
  }
  RVCritLeave(crit);
  // Unallocated arena beyond heap_next has never been on the free list, and it is the bulk of
  // what is actually available -- reporting only the free list would say a fresh heap is full.
  //
  // BOTH OPERANDS CAST TO I64 FIRST, and this is not defensive noise. Kernel/KBootRV.HC:149
  // declares `U8 *heap_next = ..., *heap_end = ...;` -- one statement, two declarators -- and
  // in HolyC the SECOND declarator comes out typed I64* rather than U8*. So `heap_end -
  // heap_next` scaled by 8 and this function reported 7 MiB free out of a 64 MiB arena.
  // Measured, not inferred: see docs/HOLYC_STRUCT_LIMITS.md and
  // tests/exec/cases/e_comma_declarator_ptr.hc. Casting makes it plain integer arithmetic,
  // which is what a byte count wants anyway.
  unalloc = heap_end(I64) - heap_next(I64);
  free_bytes += unalloc;
  if (unalloc > largest)
    largest = unalloc;
  heap_prop->free_bytes = free_bytes;
  heap_prop->free_blocks = blocks + 1;
  heap_prop->largest_free_block = largest;
  return OS_SUCCESS;
}

// --- common: 2 ---------------------------------------------------------------
// OSAL lifecycle.
I32 OS_API_Impl_Init(U32 idtype)
{
  // THE BACKEND SEAM, and it was missing until 2026-10-31. osapi_common.HC calls it once per
  // object type from OS_API_Init (line 191) to let the implementation layer set itself up
  // before any object of that type exists. It was missed because this port's backend was
  // generated from the `OS_*_Impl` suffix and this one is spelled `_Impl_Init` -- the gate
  // now looks for anything DECLARED in Kernel/Cfs/osal and defined nowhere instead, which
  // finds it by contract rather than by naming convention.
  //
  // Per-type setup that this backend needs: the global-lock bookkeeping for that idtype.
  // Returning OS_SUCCESS for a type with nothing to do is correct -- NASA's POSIX
  // implementation does the same for most of them.
  if (idtype < RV_OSAL_IDTYPE_MAX) {
    rv_osal_lock_depth[idtype] = 0;
    rv_osal_lock_saved[idtype] = 0;
  }
  return OS_SUCCESS;
}

U0 OS_IdleLoop_Impl()
{
  // The idle loop runs until OS_ApplicationShutdown_Impl clears the flag. Yield rather than
  // spin: HolyYield honours wake_jiffy and TASKf_AWAITING_MSG, so other tasks make progress.
  while (!rv_osal_shutdown)
    Yield;
}
U0 OS_ApplicationShutdown_Impl()
{
  rv_osal_shutdown = TRUE;
}

// --- idmap: 4 ---------------------------------------------------------------
// Object-id table locking. Single core, so interrupts-off is honest and cheap.
U0 OS_Lock_Global_Impl(U32 idtype)
{
  // One global lock per id type. Single core and no priority inheritance to worry about, so
  // masking interrupts is the honest implementation -- and it is what DrvLock/BreakLock in this
  // kernel already do. Recursion is NOT supported, matching OSAL: a double lock would deadlock
  // on a real mutex and here it would silently restore interrupts early, so it is counted and
  // refused loudly instead of being allowed to corrupt the nesting.
  if (idtype >= RV_OSAL_IDTYPE_MAX)
    return;
  if (rv_osal_lock_depth[idtype]) {
    RVUartPutS("OSAL: Lock_Global re-entered for one idtype -- not supported\n");
    return;
  }
  rv_osal_lock_saved[idtype] = RVCritEnter;
  rv_osal_lock_depth[idtype] = 1;
}
U0 OS_Unlock_Global_Impl(U32 idtype)
{
  if (idtype >= RV_OSAL_IDTYPE_MAX)
    return;
  if (!rv_osal_lock_depth[idtype])
    return;
  rv_osal_lock_depth[idtype] = 0;
  RVCritLeave(rv_osal_lock_saved[idtype]);
}
U0 OS_WaitForStateChange_Impl(U32 idtype, U32 attempts)
{
  // Called with the global lock HELD, so it must drop it, let another task run, and retake it.
  // attempts grows with each retry in the shared layer; Yield is the whole wait on a
  // cooperative scheduler, and sleeping here would deadlock a single-core system against a
  // state change that only another task can make.
  OS_Unlock_Global_Impl(idtype);
  Yield;
  OS_Lock_Global_Impl(idtype);
}
U32 OS_TaskGetId_Impl()
{
  // The shared layer wants a stable small integer per task. CTask.task_num is exactly that.
  if (!Fs)
    return 0;
  return Fs->task_num;
}

// --- clock: 5 ---------------------------------------------------------------
// TIME. CLINT mtime via the PSP's scaler; setting the clock has no device behind it.
I32 OS_GetMonotonicTime_Impl(OS_time_t *time_struct)
{
  // CLINT mtime, scaled to OS_time_t's 100 ns units by the PSP's scaler -- the SAME conversion
  // CFE_PSP_GetTime uses, so the two cannot disagree about the unit. It is monotonic by
  // construction: mtime does not go backwards and is not settable.
  if (!time_struct)
    return OS_ERROR;
  time_struct->ticks = RVCfsPspTicks100ns;
  return OS_SUCCESS;
}
I32 OS_GetLocalTime_Impl(OS_time_t *time_struct)
{
  // No settable clock on this board, so local time IS monotonic time plus whatever offset
  // OS_SetLocalTime_Impl was last given. That offset is RAM-only: there is a battery-backed
  // RTC in the PMIC but the Goldfish driver here is read-only (RVRtcReadNs, no write), so an
  // offset cannot be made to survive a power cycle and this does not pretend otherwise.
  if (!time_struct)
    return OS_ERROR;
  time_struct->ticks = RVCfsPspTicks100ns + rv_osal_time_offset;
  return OS_SUCCESS;
}
I32 OS_SetLocalTime_Impl(OS_time_t *time_struct)
{
  if (!time_struct)
    return OS_ERROR;
  rv_osal_time_offset = time_struct->ticks - RVCfsPspTicks100ns;
  return OS_SUCCESS;
}
U0 OS_TimeBaseLock_Impl(OS_object_token_t *token)
{
}
U0 OS_TimeBaseUnlock_Impl(OS_object_token_t *token)
{
}

// --- timebase: 4 ---------------------------------------------------------------
// TIMEBASE objects. One hardware timer, one handler -- no object layer exists.
I32 OS_TimeBaseCreate_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TimeBaseSet_Impl(OS_object_token_t *token, U32 start_time, U32 interval_time)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TimeBaseDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TimeBaseGetInfo_Impl(OS_object_token_t *token, OS_timebase_prop_t *timer_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- task: 14 ---------------------------------------------------------------
// TASKS. Spawn/Kill/Suspend/Yield exist; priorities and affinity do not.
I32 OS_TaskCreate_Impl(OS_object_token_t *token, U32 flags)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskDetach_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
U0 OS_TaskExit_Impl()
{
}
I32 OS_TaskDelay_Impl(U32 millisecond)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskSetPriority_Impl(OS_object_token_t *token, U8 new_priority)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskGetInfo_Impl(OS_object_token_t *token, OS_task_prop_t *task_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskMatch_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskRegister_Impl(U32 global_task_id)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskValidateSystemData_Impl(U8 *sysdata, I64 sysdata_size)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
Bool OS_TaskIdMatchSystemData_Impl(U8 *ref, OS_object_token_t *token, OS_common_record_t *obj)
{
  return FALSE;
}
U32 OS_TaskAffinityGetCoresConfigured_Impl()
{
  return 0;
}
I32 OS_TaskAffinitySetAffinity_Impl(OS_object_token_t *token, OS_cpuset_t cpuset)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_TaskAffinityGetAffinity_Impl(OS_object_token_t *token, OS_cpuset_t *cpuset)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- mutex: 5 ---------------------------------------------------------------
// MUTEXES. No sync object exists in the kernel; built here on LBts + Yield.
I32 OS_MutSemCreate_Impl(OS_object_token_t *token, U32 options)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_MutSemDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_MutSemGive_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_MutSemTake_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_MutSemGetInfo_Impl(OS_object_token_t *token, OS_mut_sem_prop_t *mutex_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- binsem: 7 ---------------------------------------------------------------
// BINARY SEMAPHORES.
I32 OS_BinSemCreate_Impl(OS_object_token_t *token, U32 sem_initial_value, U32 options)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemGive_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemFlush_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemTake_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemTimedWait_Impl(OS_object_token_t *token, U32 msecs)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_BinSemGetInfo_Impl(OS_object_token_t *token, OS_bin_sem_prop_t *binsem_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- countsem: 6 ---------------------------------------------------------------
// COUNTING SEMAPHORES.
I32 OS_CountSemCreate_Impl(OS_object_token_t *token, U32 sem_initial_value, U32 options)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CountSemDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CountSemGive_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CountSemTake_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CountSemTimedWait_Impl(OS_object_token_t *token, U32 msecs)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CountSemGetInfo_Impl(OS_object_token_t *token, OS_count_sem_prop_t *count_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- condvar: 9 ---------------------------------------------------------------
// CONDITION VARIABLES.
I32 OS_CondVarCreate_Impl(OS_object_token_t *token, U32 options)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarLock_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarUnlock_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarSignal_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarBroadcast_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarWait_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarTimedWait_Impl(OS_object_token_t *token, OS_time_t *abs_wakeup_time)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_CondVarGetInfo_Impl(OS_object_token_t *token, OS_condvar_prop_t *condvar_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- rwlock: 7 ---------------------------------------------------------------
// READER/WRITER LOCKS.
I32 OS_RwLockCreate_Impl(OS_object_token_t *token, U32 options)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockReadGive_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockWriteGive_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockReadTake_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockWriteTake_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_RwLockGetInfo_Impl(OS_object_token_t *token, OS_rwlock_prop_t *rw_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- queue: 4 ---------------------------------------------------------------
// MESSAGE QUEUES. CFifoU8 and TASKf_AWAITING_MSG are the pieces; no sized/bounded/timeout queue exists.
I32 OS_QueueCreate_Impl(OS_object_token_t *token, U32 flags)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_QueueDelete_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_QueueGet_Impl(OS_object_token_t *token, U8 *data, I64 size, I64 *size_copied, I32 timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_QueuePut_Impl(OS_object_token_t *token, U8 *data, I64 size, U32 flags)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- file: 11 ---------------------------------------------------------------
// FILES. RedSea + FOpen/FBlkRead/FBlkWrite exist; there is no fd table with per-fd offsets.
I32 OS_FileOpen_Impl(OS_object_token_t *token, U8 *local_path, I32 flags, I32 access_mode)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_GenericClose_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_GenericRead_Impl(OS_object_token_t *token, U8 *buffer, I64 nbytes, OS_time_t abstime)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_GenericWrite_Impl(OS_object_token_t *token, U8 *buffer, I64 nbytes, OS_time_t abstime)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_GenericSeek_Impl(OS_object_token_t *token, I64 offset, U32 whence)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileChmod_Impl(U8 *local_path, U32 access_mode)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileStat_Impl(U8 *local_path, os_fstat_t *filestat)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileRemove_Impl(U8 *local_path)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileRename_Impl(U8 *old_path, U8 *new_path)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileAllocate_Impl(OS_object_token_t *token, I64 offset, I64 length)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileTruncate_Impl(OS_object_token_t *token, I64 length)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- dir: 6 ---------------------------------------------------------------
// DIRECTORIES. DirContextNew is the cursor-shaped reader OS_DirRead wants.
I32 OS_DirCreate_Impl(U8 *local_path, U32 access)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_DirOpen_Impl(OS_object_token_t *token, U8 *local_path)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_DirClose_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_DirRead_Impl(OS_object_token_t *token, os_dirent_t *dirent)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_DirRewind_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_DirRemove_Impl(U8 *local_path)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- filesys: 7 ---------------------------------------------------------------
// VOLUMES. BlkDevAdd/Let2Drv/DrvMap exist; free space must be summed from the RedSea free list.
I32 OS_FileSysStartVolume_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysStopVolume_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysFormatVolume_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysCheckVolume_Impl(OS_object_token_t *token, Bool repair)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysStatVolume_Impl(OS_object_token_t *token, OS_statvfs_t *statbuf)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysMountVolume_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_FileSysUnmountVolume_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- module: 6 ---------------------------------------------------------------
// MODULE LOAD + SYMBOLS. Load/RVRunBlob exist; the symbol table is a fixed 131-name export list.
I32 OS_ModuleLoad_Impl(OS_object_token_t *token, U8 *translated_path)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_ModuleUnload_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_ModuleGetInfo_Impl(OS_object_token_t *token, OS_module_prop_t *module_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SymbolLookup_Impl(U64 *SymbolAddress, U8 *SymbolName)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_ModuleSymbolLookup_Impl(OS_object_token_t *token, U64 *SymbolAddress, U8 *SymbolName)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SymbolTableDump_Impl(U8 *filename, I64 size_limit)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- network: 2 ---------------------------------------------------------------
// HOST IDENTITY.
I32 OS_NetworkGetHostName_Impl(U8 *host_name, I64 name_len)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_NetworkGetID_Impl(I32 *IdBuf)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- select: 2 ---------------------------------------------------------------
// SELECT. Needs a socket layer, which does not exist.
I32 OS_SelectSingle_Impl(OS_object_token_t *token, U32 *StateFlags, OS_time_t abs_timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SelectMultiple_Impl(OS_FdSet *ReadSet, OS_FdSet *WriteSet, OS_time_t abs_timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- shell: 1 ---------------------------------------------------------------
// SHELL-TO-FILE.
I32 OS_ShellOutputToFile_Impl(OS_object_token_t *token, U8 *Cmd)
{
  return OS_ERR_NOT_IMPLEMENTED;
}

// --- sockets: 16 ---------------------------------------------------------------
// SOCKETS. There is NO IP/UDP/TCP stack in this tree -- stated in Kernel/Drv/RVSifiveGem.HH and Kernel/NineP/NinePEth.HC. 9P over raw Ethernet is the only working remote transport. All sixteen refuse.
I32 OS_SocketOpen_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketBindAddress_Impl(OS_object_token_t *token, OS_SockAddr_t *Addr)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketListen_Impl(OS_object_token_t *token)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAccept_Impl(OS_object_token_t *sock_token, OS_object_token_t *conn_token,
                         OS_SockAddr_t *Addr, OS_time_t abs_timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketConnect_Impl(OS_object_token_t *token, OS_SockAddr_t *Addr, OS_time_t abs_timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketShutdown_Impl(OS_object_token_t *token, I64 Mode)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketRecvFrom_Impl(OS_object_token_t *token, U8 *buffer, I64 buflen,
                           OS_SockAddr_t *RemoteAddr, OS_time_t abs_timeout)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketSendTo_Impl(OS_object_token_t *token, U8 *buffer, I64 buflen,
                         OS_SockAddr_t *RemoteAddr)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketGetInfo_Impl(OS_object_token_t *token, OS_socket_prop_t *sock_prop)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAddrInit_Impl(OS_SockAddr_t *Addr, I64 Domain)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAddrToString_Impl(U8 *buffer, I64 buflen, OS_SockAddr_t *Addr)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAddrFromString_Impl(OS_SockAddr_t *Addr, U8 *string)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAddrGetPort_Impl(U16 *PortNum, OS_SockAddr_t *Addr)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketAddrSetPort_Impl(OS_SockAddr_t *Addr, U16 PortNum)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketGetOption_Impl(OS_object_token_t *token, I64 opt_id, OS_socket_optval_t *optval)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
I32 OS_SocketSetOption_Impl(OS_object_token_t *token, I64 opt_id, OS_socket_optval_t *optval)
{
  return OS_ERR_NOT_IMPLEMENTED;
}
#endif
