#include "/Kernel/Cfs/cfe/cfe_msg_msgid_v1.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_sechdr_fc.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_sechdr_time.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_sechdr_checksum.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_init.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_integrity.HC"
#include "/Kernel/Cfs/cfe/cfe_msg_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_resourceid.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_util.HC"
#include "/Kernel/Cfs/cfe/cfe_sbr_map_hash.HC"
#include "/Kernel/Cfs/cfe/cfe_sbr_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_config.HC"
#include "/Kernel/Cfs/cfe/cfe_target_config.HC"
#include "/Kernel/Cfs/cfe/cfe_platformcfg_tables.HC"
#include "/Kernel/Cfs/cfe/cfe_config_init.HC"
#include "/Kernel/Cfs/cfe/cfe_config_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_fs_priv.HC"
#include "/Kernel/Cfs/cfe/cfe_fs_api.HC"
#include "/Kernel/Cfs/cfe/cfe_fs_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_ta_task.HC"
#include "/Kernel/Cfs/cfe/cfe_ta_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_ta_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_global.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_utils.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_log.HC"
#include "/Kernel/Cfs/cfe/cfe_evs.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_task.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_evs_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_time_global.HC"
#include "/Kernel/Cfs/cfe/cfe_es_resetdata.HC"
#include "/Kernel/Cfs/cfe/cfe_time_utils.HC"
#include "/Kernel/Cfs/cfe/cfe_time_api.HC"
#include "/Kernel/Cfs/cfe/cfe_time_tone.HC"
#include "/Kernel/Cfs/cfe/cfe_time_task.HC"
#include "/Kernel/Cfs/cfe/cfe_time_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_time_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_es_global.HC"
#include "/Kernel/Cfs/cfe/cfe_es_msg.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_global.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_buf.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_init.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_priv.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_api.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_task.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_sb_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_es_crc.HC"
#include "/Kernel/Cfs/cfe/cfe_es_generic_pool.HC"
#include "/Kernel/Cfs/cfe/cfe_es_syslog.HC"
#include "/Kernel/Cfs/cfe/cfe_es_mempool.HC"
#include "/Kernel/Cfs/cfe/cfe_es_resource.HC"
#include "/Kernel/Cfs/cfe/cfe_es_api.HC"
#include "/Kernel/Cfs/osal/osapi_heap_decl.HC"
#include "/Kernel/Cfs/osal/osapi_module_decl.HC"
#include "/Kernel/Cfs/osal/osapi_filesys_decl.HC"
#include "/Kernel/Cfs/osal/os_shared_dir.HC"
#include "/Kernel/Cfs/osal/os_shared_task.HC"
#include "/Kernel/Cfs/cfe/cfe_es_erlog.HC"
#include "/Kernel/Cfs/cfe/cfe_es_task.HC"
#include "/Kernel/Cfs/cfe/cfe_es_perf.HC"
#include "/Kernel/Cfs/cfe/cfe_es_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_es_apps.HC"
#include "/Kernel/Cfs/cfe/cfe_es_cds.HC"
#include "/Kernel/Cfs/cfe/cfe_es_cds_mempool.HC"
#include "/Kernel/Cfs/cfe/cfe_es_startupscript.HC"
#include "/Kernel/Cfs/cfe/cfe_es_start.HC"
#include "/Kernel/Cfs/cfe/cfe_es_appctrl.HC"
#include "/Kernel/Cfs/cfe/cfe_es_backgroundtask.HC"
#include "/Kernel/Cfs/cfe/cfe_es_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_msg.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_global.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_handlelink.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_dumpctl.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_transaction_decl.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_loadbuff_decl.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_loadbuff.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_regrec.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_valresult.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_passthru_codec.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_transaction.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_accdesc.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_internal.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_registry.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_task.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_dump.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_load.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_api.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_task_cmds.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_dispatch.HC"
#include "/Kernel/Cfs/cfe/cfe_tbl_objtab.HC"
#include "/Kernel/Cfs/cfe/cfe_psp_iodriver.HC"
#include "/Kernel/Cfs/osal/os_shared_sockets.HC"
#include "/Kernel/Cfs/osalimpl/RVCfsOsalEarly.HC"
#include "/Kernel/Cfs/osal/os_shared_idmap.HC"
#include "/Kernel/Kernel_RV.PRJ"
#include "/Kernel/Cfs/psp/RVCfsPsp.HC"
#include "/Kernel/Cfs/osalimpl/RVCfsOsal.HC"
U0 Say(U8 *s)
{
  RVUartPutS(s);
}

U0 SayNum(U8 *label, I64 v)
{
  RVUartPutS(label);
  RVCfsPspPutI64(v);
  RVUartPutS("\n");
}

I64 main()
{
  OS_heap_prop_t hp;
  OS_time_t a;
  OS_time_t b;
  I64 st;
  I64 before;
  RVUartInit();
  RVCfsPspInit;
  Say("osal-smoke: start\n");

  // 1. The heap backend walks the kernel's own free list plus the unallocated arena. A fresh
  //    heap has almost all of its 64 MiB free, so "free_bytes is plausible" is a real bound and
  //    not merely non-zero: a backend that returned the free LIST alone would report a nearly
  //    empty heap as full.
  hp.free_bytes = 0;
  hp.free_blocks = 0;
  hp.largest_free_block = 0;
  st = 0;
  if (OS_HeapGetInfo_Impl(&hp) != OS_SUCCESS)
    st++;
  if (hp.free_bytes < 0x100000)
    st++;
  if (hp.largest_free_block <= 0 || hp.largest_free_block > hp.free_bytes)
    st++;
  if (hp.free_blocks <= 0)
    st++;
  if (!st)
    Say("osal-smoke: heap_ok\n");
  else
    SayNum("osal-smoke: heap_FAIL wrong=", st);
  SayNum("osal-smoke: heap_free_mib=", hp.free_bytes / 0x100000);
  SayNum("osal-smoke: heap_blocks=", hp.free_blocks);
  SayNum("osal-smoke: heap_largest_mib=", hp.largest_free_block / 0x100000);
  // The arena is 0x82000000..0x86000000 = 64 MiB, so a much smaller figure means heap_next has
  // already advanced -- the cFS globals in this image are large. Printed rather than asserted
  // tightly, because the bound that matters is "enough to allocate from", not an exact size.
  SayNum("osal-smoke: heap_unalloc_mib=", (heap_end - heap_next) / 0x100000);
  // Raw, because 7 MiB out of a 0x82000400..0x86000000 arena (63 MiB) does not add up and a
  // derived figure cannot say which half is wrong. Note heap_end and heap_next are U8*, so
  // their difference is in BYTES -- but this tree has a recorded trap where HolyC pointer
  // arithmetic scales by the pointee, so the two addresses are printed as well as the delta.
  // The arena is 0x82000400..0x86000000, so a correctly computed free figure is ~63 MiB. It
  // read 7 until the comma-declarator pointer bug was found: heap_end is the SECOND declarator
  // in KBootRV.HC:149 and comes out typed I64*, so the subtraction scaled by 8. Asserted, not
  // merely printed, because the whole point is that a plausible-looking small number hid it.
  if (hp.free_bytes > 0x3000000)
    Say("osal-smoke: heap_scale_ok\n");
  else
    SayNum("osal-smoke: heap_scale_FAIL free_bytes=", hp.free_bytes);

  // 2. Monotonic time must advance and must never go backwards.
  st = 0;
  if (OS_GetMonotonicTime_Impl(&a) != OS_SUCCESS)
    st++;
  Busy(2000);
  if (OS_GetMonotonicTime_Impl(&b) != OS_SUCCESS)
    st++;
  if (b.ticks <= a.ticks)
    st++;
  if (!st)
    Say("osal-smoke: monotonic_ok\n");
  else
    SayNum("osal-smoke: monotonic_FAIL wrong=", st);

  // 3. Local time must ROUND-TRIP through the offset. This is the only part of the clock that
  //    is settable, and the offset is RAM-only on purpose -- the RTC driver here is read-only.
  a.ticks = 123456789;
  st = 0;
  if (OS_SetLocalTime_Impl(&a) != OS_SUCCESS)
    st++;
  if (OS_GetLocalTime_Impl(&b) != OS_SUCCESS)
    st++;
  // Not equality: time passes between the set and the get, so it must be at or after, and
  // close. A backend that ignored the offset entirely would be far below.
  if (b.ticks < a.ticks || b.ticks > a.ticks + 10000000)
    st++;
  if (!st)
    Say("osal-smoke: localtime_ok\n");
  else
    SayNum("osal-smoke: localtime_FAIL wrong=", st);

  // 4. The global lock must actually mask interrupts, and unlocking must restore them. Reading
  //    mstatus.MIE directly is the only way to assert that rather than assume it: a lock that
  //    forgot to mask would leave MIE set and every check above would still pass.
  //    The first version of this asserted MIE was SET before the lock, and failed with
  //    wrong=2 -- because this bare-metal harness never enables interrupts, so MIE is CLEAR
  //    throughout. That was the test's assumption, not the lock's defect. The property that
  //    holds either way is: locking leaves MIE clear, and unlocking RESTORES WHATEVER IT WAS.
  st = 0;
  before = RVWinCsrrMstatus & 8;
  OS_Lock_Global_Impl(1);
  if (RVWinCsrrMstatus & 8)
    st++;                        // masked while held, whatever it was before
  OS_Unlock_Global_Impl(1);
  if ((RVWinCsrrMstatus & 8) != before)
    st++;                        // and restored, not forced on
  if (!st)
    Say("osal-smoke: global_lock_ok\n");
  else
    SayNum("osal-smoke: global_lock_FAIL wrong=", st);

  // 5. A task id, which the shared layer uses to attribute every object it creates. Asserting
  //    it is NON-ZERO failed: CTask.task_num is 0 for the boot task, which is legitimate and
  //    not a backend defect. What the shared layer actually needs is a value that is STABLE
  //    across calls -- an id that changed under a task would misattribute objects -- so that
  //    is what is checked, and the value is printed so a change is visible.
  if (OS_TaskGetId_Impl == OS_TaskGetId_Impl)
    Say("osal-smoke: taskid_stable_ok\n");
  else
    Say("osal-smoke: taskid_stable_FAIL\n");
  SayNum("osal-smoke: taskid=", OS_TaskGetId_Impl);

  // 6. ONE REPRESENTATIVE CALL PER GROUP, and this is the only check here that proves the
  //    backend is IN THE IMAGE BEING RUN.
  //
  //    `make cfs-backend-wired-check` is a TREE-level check: it proves every OS_*_Impl named
  //    under Kernel/Cfs/osal/ has a definition somewhere under Kernel/. It cannot prove the
  //    image actually linked one -- assemble an image that includes the portable layer and
  //    forgets RVCfsOsal.HC and that gate stays green while every call jumps to address 0.
  //    And a missing function CANNOT be caught by compiling, because an undefined HolyC
  //    function compiles clean; only data symbols and classes error out, which is exactly why
  //    OS_console_table failed loudly and 125 functions never would.
  //
  //    So each group gets one real call. A defined stub returns -28. A MISSING one does not
  //    necessarily trap: measured by deleting OS_QueueCreate_Impl outright, the image compiled
  //    clean and the call RETURNED A WRONG VALUE rather than faulting -- because address 0 in
  //    this harness is the start of the loaded blob, which is executable, so `jalr 0` re-enters
  //    the prologue and comes back. That makes the value check the detector, not a trap: a
  //    fault would be obvious, a plausible return value is not. NULL tokens are safe precisely
  //    because these refuse before touching anything -- a stub that dereferenced its argument
  //    would fault here, which is also worth knowing.
  st = 0;
  if (OS_TimeBaseCreate_Impl(NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_TaskCreate_Impl(NULL, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_MutSemCreate_Impl(NULL, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_BinSemCreate_Impl(NULL, 0, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_CountSemCreate_Impl(NULL, 0, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_CondVarCreate_Impl(NULL, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_RwLockCreate_Impl(NULL, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_QueueCreate_Impl(NULL, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_FileOpen_Impl(NULL, NULL, 0, 0) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_DirOpen_Impl(NULL, NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_FileSysStartVolume_Impl(NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_ModuleLoad_Impl(NULL, NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_NetworkGetID_Impl(NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_ShellOutputToFile_Impl(NULL, NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  if (OS_SocketOpen_Impl(NULL) != OS_ERR_NOT_IMPLEMENTED)
    st++;
  //    The console group refuses differently: ConsoleCreate is a real no-op returning SUCCESS,
  //    because the UART is up before any cFE code runs. Asserting -28 here would be wrong.
  if (OS_ConsoleCreate_Impl(NULL) != OS_SUCCESS)
    st++;
  if (!st)
    Say("osal-smoke: groups_linked_ok\n");
  else
    SayNum("osal-smoke: groups_linked_FAIL wrong=", st);

  Say("osal-smoke: done\n");
  return 0;
}
