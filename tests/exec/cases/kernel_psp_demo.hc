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
#include "/Kernel/Kernel_RV.PRJ"
#include "/Kernel/Cfs/psp/RVCfsPsp.HC"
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
  OS_time_t t0;
  OS_time_t t1;
  U64 p;
  U32 sz;
  U8 wbuf[16];
  U8 rbuf[16];
  I64 i;
  I64 d;
  I64 st;
  RVUartInit();
  Say("psp-smoke: start\n");

  // 1. Cold boot: nothing in retained DRAM, so this is a POWERON.
  RVCfsPspInit;
  if (RVCfsPspResetType == CFE_PSP_RST_TYPE_POWERON)
    Say("psp-smoke: poweron_ok\n");
  else
    SayNum("psp-smoke: poweron_FAIL type=", RVCfsPspResetType);

  // 2. Run Init AGAIN. The signature is now in DRAM, so the SECOND call must read the reset as
  //    a PROCESSOR reset. This is the warm-reset path, and it is the only way to exercise it
  //    here: QEMU zeroes DRAM on every -kernel boot, so a real second boot cannot show it.
  RVCfsPspInit;
  if (RVCfsPspResetType == CFE_PSP_RST_TYPE_PROCESSOR)
    Say("psp-smoke: warmreset_ok\n");
  else
    SayNum("psp-smoke: warmreset_FAIL type=", RVCfsPspResetType);

  // 3. The three retained regions must be inside the configured reserve and not overlap.
  if (CFE_PSP_GetResetArea(&p, &sz) == CFE_PSP_SUCCESS &&
      p >= RVCfsPspReserveBase && p + sz <= RVCfsPspReserveBase + CONFIG_CFS_PSP_RESERVE_SIZE)
    Say("psp-smoke: resetarea_ok\n");
  else
    Say("psp-smoke: resetarea_FAIL\n");
  if (CFE_PSP_GetVolatileDiskMem(&p, &sz) == CFE_PSP_SUCCESS && sz == 0x200000 &&
      p >= RVCfsPspReserveBase && p + sz <= RVCfsPspReserveBase + CONFIG_CFS_PSP_RESERVE_SIZE)
    Say("psp-smoke: ramdisk_ok\n");
  else
    Say("psp-smoke: ramdisk_FAIL\n");
  if (CFE_PSP_GetCDSSize(&sz) == CFE_PSP_SUCCESS && sz == 0x10000)
    Say("psp-smoke: cdssize_ok\n");
  else
    Say("psp-smoke: cdssize_FAIL\n");

  // 4. The CDS must round-trip, which is its whole contract.
  for (i = 0; i < 16; i++)
    wbuf[i] = 0xA0 + i;
  for (i = 0; i < 16; i++)
    rbuf[i] = 0;
  if (CFE_PSP_WriteToCDS(wbuf, 32, 16) != CFE_PSP_SUCCESS) {
    Say("psp-smoke: cds_FAIL write\n");
  } else if (CFE_PSP_ReadFromCDS(rbuf, 32, 16) != CFE_PSP_SUCCESS) {
    Say("psp-smoke: cds_FAIL read\n");
  } else {
    d = 0;
    for (i = 0; i < 16; i++)
      if (rbuf[i] != 0xA0 + i)
        d++;
    if (!d)
      Say("psp-smoke: cds_roundtrip_ok\n");
    else
      SayNum("psp-smoke: cds_roundtrip_FAIL mismatches=", d);
  }

  // 5. And it must REFUSE out of range, both ways round. A store that accepts an offset past
  //    its end is a store that corrupts whatever follows it.
  if (CFE_PSP_WriteToCDS(wbuf, 0x10000, 1) != CFE_PSP_SUCCESS &&
      CFE_PSP_WriteToCDS(wbuf, 0xFFF8, 16) != CFE_PSP_SUCCESS)
    Say("psp-smoke: cds_bounds_ok\n");
  else
    Say("psp-smoke: cds_bounds_FAIL\n");

  // 6. MemValidateRange is the safety-relevant one: with it stubbed, every address the ground
  //    names is accepted. Assert it accepts DRAM and refuses what is not DRAM.
  st = 0;
  if (CFE_PSP_MemValidateRange(CONFIG_DRAM_BASE + 0x1000, 256, CFE_PSP_MEM_ANY) != CFE_PSP_SUCCESS)
    st++;
  if (CFE_PSP_MemValidateRange(0x1000, 256, CFE_PSP_MEM_ANY) == CFE_PSP_SUCCESS)
    st++;
  if (CFE_PSP_MemValidateRange(CONFIG_DRAM_BASE + 0x1000, 256, CFE_PSP_MEM_EEPROM) == CFE_PSP_SUCCESS)
    st++;
  if (!st)
    Say("psp-smoke: memvalidate_ok\n");
  else
    SayNum("psp-smoke: memvalidate_FAIL wrong=", st);

  // 7. The time scaling, as a PROPERTY of the conversion and not of a delay.
  //
  //    The obvious test -- Busy(10000) then compare tick deltas -- is a TAUTOLOGY here, and it
  //    was in this file until it was checked. Busy() on RISC-V is
  //        i = GetTSC + CONFIG_TIMEBASE_FREQ * uS / 1000000;  while (GetTSC < i);
  //    so it waits FREQ/100 ticks for 10 ms, and a conversion that multiplies by
  //    OS_TIME_TICKS_PER_SECOND and divides by FREQ returns exactly 100,000 whatever FREQ is.
  //    The constant cancels on both sides. That check passed on virt at 10 MHz and on qb50 at
  //    1 MHz while proving nothing about either.
  //
  //    What pins the units is arithmetic on a known input: one second of raw CLINT ticks is
  //    CONFIG_TIMEBASE_FREQ of them, and that must convert to EXACTLY
  //    OS_TIME_TICKS_PER_SECOND 100 ns units. Half a second must give half. Neither can be
  //    satisfied by a conversion that has dropped or duplicated the scale factor.
  //    The frequency is passed in, because baking it in made the check blind on virt: virt's
  //    CONFIG_TIMEBASE_FREQ is 10 MHz and OS_TIME_TICKS_PER_SECOND is 10,000,000, so the scale
  //    factor there is exactly 1 and `return raw;` -- the conversion deleted outright -- still
  //    passed. Measured, not reasoned: the mutation was run. A synthetic 1 kHz has a scale
  //    factor of 10,000 and discriminates on every board.
  st = 0;
  if (RVCfsPspTicksScaleF(1000, 1000) != OS_TIME_TICKS_PER_SECOND)
    st++;
  if (RVCfsPspTicksScaleF(500, 1000) != OS_TIME_TICKS_PER_SECOND / 2)
    st++;
  if (RVCfsPspTicksScaleF(0, 1000) != 0)
    st++;
  // And the real frequency, which is the value the PSP will actually use.
  if (RVCfsPspTicksScale(CONFIG_TIMEBASE_FREQ) != OS_TIME_TICKS_PER_SECOND)
    st++;
  if (RVCfsPspTicksScale(0) != 0)
    st++;
  if (!st) {
    Say("psp-smoke: time_scale_ok\n");
  } else {
    SayNum("psp-smoke: time_scale_FAIL wrong=", st);
    SayNum("psp-smoke:   synthetic_1kHz_one_second=", RVCfsPspTicksScaleF(1000, 1000));
    SayNum("psp-smoke:   expected=", OS_TIME_TICKS_PER_SECOND);
  }

  // 8. And, separately and honestly labelled: the clock must actually MOVE. This is all the
  //    Busy-based check was ever worth, so it says so in its name.
  CFE_PSP_GetTime(&t0);
  Busy(10000);
  CFE_PSP_GetTime(&t1);
  d = t1.ticks - t0.ticks;
  if (d > 0)
    Say("psp-smoke: time_advances_ok\n");
  else
    SayNum("psp-smoke: time_advances_FAIL delta=", d);

  SayNum("psp-smoke: ticks_per_sec=", CFE_PSP_GetTimerTicksPerSecond);
  SayNum("psp-smoke: spacecraft_id=", CFE_PSP_GetSpacecraftId);
  Say("psp-smoke: done\n");
  return 0;
}
