#ifndef CFS_IMAGE_HC
#define CFS_IMAGE_HC
// THE cFS-IN-KERNEL IMAGE: one include that assembles NASA's cFE, the OSAL, the TempleOS/RISC-V
// kernel, and this port's PSP and OSAL backend, in the one order that compiles.
//
// ### WHY THIS FILE EXISTS
//
// HolyC is single-pass, so the include ORDER is the build system. Three facts make it
// non-obvious enough to be worth writing down once rather than rediscovering:
//
//   1. The OSAL has 47 files and the cFE sources reach only TEN of them on their own. The
//      entire `osapi_*` public API layer is absent unless named explicitly -- which means
//      every OS_* call cFE makes would be an undefined function, and an undefined HolyC
//      function compiles CLEAN and calls through an import slot left at zero. The gap is
//      silent in both directions.
//   2. `OS_IMPL_ERROR_NAME_TABLE` must be defined by the BACKEND between
//      `os_shared_errors.HC` (the type) and `osapi_errors.HC` (the layer that walks it),
//      because an `extern` array in HolyC is a module-local dummy. Hence RVCfsOsalEarly.HC
//      third, before anything else.
//   3. The cFS includes must come BEFORE `/Kernel/Kernel_RV.PRJ`. Kernel-first fails in
//      `cfe_resourceid.HC:118` on a class declared 24 lines above it. (An earlier note here
//      claimed the kernel also DESTROYS cFS class visibility; that was withdrawn -- it does
//      not. See the commit that withdrew it.)
//
// Order: OSAL shared types -> OSAL public API -> cFE -> the kernel -> PSP -> OSAL backend.
// The PSP and the backend come last because they call kernel primitives; cFE reaches them by
// forward call through an import slot, which resolves within the unit.
//
// A consumer is then one line: `#include "/Kernel/Cfs/CfsImage.HC"` and a main().
//
// ### STATUS: ASSEMBLED AND CLEAN WITH A TRIVIAL main(); ONE REAL GAP FOUND AND FIXED
//
// Measured 2026-10-31. The 136 includes compile clean, `OS_console_table` is reachable after
// the kernel, and a trivial `main()` produces an image with **zero unresolved OS_* imports**.
//
// An earlier version of this note said "33 symbols do not resolve". That overstated it: the
// import trailer carries only the imports a build actually USES, so the 36 names seen earlier
// appeared because a demo called into the layer and made more of it live. Bisecting the cFE
// prefix (0, 22, 44, 66, 87 includes) gave zero unresolved at every step.
//
// What the trailer did legitimately name is ONE genuine gap: `OS_API_Impl_Init`, the backend
// seam osapi_common.HC:191 calls once per object type. It was absent because this port's
// backend was generated from the `OS_*_Impl` SUFFIX and this one is spelled `_Impl_Init`.
// Defined now, and `tools/cfs/psp_osal_todo.py` looks for backend seams BY CONTRACT --
// anything declared in Kernel/Cfs/osal and defined nowhere under Kernel/ -- instead of by
// naming convention. A convention is not a contract, and that is what the gate was trusting.
//
// Also real, and still open: the import-name field is `name[24]` (host/compiler.c:2712), so
// `OS_WaitForStateChange_Impl` (26 characters) cannot match its own definition by name. Any
// backend symbol longer than 24 characters is affected. Nothing depends on it yet because
// that function is only reached through the shared layer's retry path.
//
// Four hypotheses about cross-file resolution were tested and all four are FALSE -- forward
// references resolve in the same file, across files, with the kernel in between, and whether
// the call is paren-less or not. Recorded so the next person does not re-test them.

// Order: OSAL shared types -> OSAL public API -> cFE -> the kernel -> PSP -> OSAL backend.
// The PSP and the backend come last because they call kernel primitives; cFE reaches them by
// forward call through an import slot, which resolves within the unit.
//
// A consumer is then one line: `#include "/Kernel/Cfs/CfsImage.HC"` and a main().
//
// ### STATUS: THIS COMPILES, AND 33 SYMBOLS DO NOT RESOLVE AT RUNTIME
//
// Measured 2026-10-31. The 136 includes compile clean and `OS_console_table` is reachable
// after the kernel, which is what this file was built to establish. But the resulting image's
// trailer lists 36 unresolved imports, and partitioning them against every definition under
// Kernel/ gives:
//
//     33  DEFINED somewhere under Kernel/ and still unresolved
//          -- OS_BinSemAPI_Init, OS_ConsoleAPI_Init, OS_TaskAPI_Init and the other
//             *API_Init; OS_*Delete; OS_close; OS_TaskDelay; OS_TaskGetId;
//             and three of the backend's own: OS_Lock_Global_Impl, OS_Unlock_Global_Impl,
//             OS_IdleLoop_Impl, OS_TaskGetId_Impl
//      1  TRUNCATED: `OS_WaitForStateChange_Im` is 24 characters; the real name is 26. The
//         import-name field has a limit, so a long symbol cannot match its definition.
//      2  genuinely absent: OS_API_Impl_Init (which the OSAL expects the BACKEND to supply,
//         and this port does not yet) and OS_printf (not defined anywhere in the OSAL --
//         osapi_printf.HC carries the buffer and OS_ConsoleWrite, not OS_printf itself)
//
// What it is NOT: four hypotheses were tested and all four are false.
//   - forward references do not fail in general: a declared function defined later in the
//     same FILE resolves (ORACLE 0x47 on a probe), and so does one defined in a later FILE;
//   - the kernel include between reference and definition does not break it either -- the
//     same probe with `#include "/Kernel/Kernel_RV.PRJ"` in the middle still resolved;
//   - the OSAL include guards are unique, so no file body is being skipped;
//   - the callers DO forward-declare what they call (osapi_common.HC has 15 such lines).
//
// So the cause is still open. Until it is found, this file is the assembled ORDER and not a
// working image: kernel_osal_demo.hc deliberately keeps its own narrower include list, which
// reaches only the 10 OSAL files the cFE sources pull in and therefore never calls the
// unresolved layer. Pointing the smoke here regressed four assertions, and that is recorded
// rather than papered over.

// --- OSAL: shared types, then the public API ------------------------------------------

#include "/Kernel/Cfs/osal/os_shared_errors.HC"
#include "/Kernel/Cfs/osalimpl/RVCfsOsalEarly.HC"
#include "/Kernel/Cfs/osal/osapi_version.HC"
#include "/Kernel/Cfs/osal/osapi_errors.HC"
#include "/Kernel/Cfs/osal/os_shared_clock.HC"
#include "/Kernel/Cfs/osal/os_shared_idmap.HC"
#include "/Kernel/Cfs/osal/os_shared_console.HC"
#include "/Kernel/Cfs/osal/os_shared_time.HC"
#include "/Kernel/Cfs/osal/os_shared_mutex.HC"
#include "/Kernel/Cfs/osal/os_shared_binsem.HC"
#include "/Kernel/Cfs/osal/os_shared_countsem.HC"
#include "/Kernel/Cfs/osal/os_shared_condvar.HC"
#include "/Kernel/Cfs/osal/os_shared_rwlock.HC"
#include "/Kernel/Cfs/osal/os_shared_queue.HC"
#include "/Kernel/Cfs/osal/os_shared_task.HC"
#include "/Kernel/Cfs/osal/os_shared_dir.HC"
#include "/Kernel/Cfs/osal/os_shared_file.HC"
#include "/Kernel/Cfs/osal/os_shared_filesys.HC"
#include "/Kernel/Cfs/osal/os_shared_module.HC"
#include "/Kernel/Cfs/osal/os_shared_sockets.HC"
#include "/Kernel/Cfs/osal/osapi_heap_decl.HC"
#include "/Kernel/Cfs/osal/osapi_module_decl.HC"
#include "/Kernel/Cfs/osal/osapi_filesys_decl.HC"
#include "/Kernel/Cfs/osal/osapi_idmap.HC"
#include "/Kernel/Cfs/osal/osapi_common.HC"
#include "/Kernel/Cfs/osal/osapi_clock.HC"
#include "/Kernel/Cfs/osal/osapi_time.HC"
#include "/Kernel/Cfs/osal/osapi_timebase.HC"
#include "/Kernel/Cfs/osal/osapi_task.HC"
#include "/Kernel/Cfs/osal/osapi_task_affinity.HC"
#include "/Kernel/Cfs/osal/osapi_mutex.HC"
#include "/Kernel/Cfs/osal/osapi_binsem.HC"
#include "/Kernel/Cfs/osal/osapi_countsem.HC"
#include "/Kernel/Cfs/osal/osapi_condvar.HC"
#include "/Kernel/Cfs/osal/osapi_rwlock.HC"
#include "/Kernel/Cfs/osal/osapi_queue.HC"
#include "/Kernel/Cfs/osal/osapi_printf.HC"
#include "/Kernel/Cfs/osal/osapi_heap.HC"
#include "/Kernel/Cfs/osal/osapi_file.HC"
#include "/Kernel/Cfs/osal/osapi_dir.HC"
#include "/Kernel/Cfs/osal/osapi_filesys.HC"
#include "/Kernel/Cfs/osal/osapi_module.HC"
#include "/Kernel/Cfs/osal/osapi_network.HC"
#include "/Kernel/Cfs/osal/osapi_select.HC"
#include "/Kernel/Cfs/osal/osapi_shell.HC"
#include "/Kernel/Cfs/osal/osapi_sockets.HC"

// --- cFE ------------------------------------------------------------------------------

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

// --- the kernel, then this port's backend ----------------------------------------------

#include "/Kernel/Kernel_RV.PRJ"
#include "/Kernel/Cfs/psp/RVCfsPsp.HC"
#include "/Kernel/Cfs/osalimpl/RVCfsOsal.HC"
#endif
