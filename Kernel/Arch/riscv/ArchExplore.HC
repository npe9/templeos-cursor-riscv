// ASP (Kernel/Arch/riscv/): the RISC-V half of the register explorer, moved verbatim from
// Kernel/RVExplore.HC and included there in place: mcause names, Mstatus/Mcause/Csr, the PLIC,
// PMP, the Sv39 page-table walkers and Uptime. Every one reads a RISC-V CSR or walks a RISC-V
// structure. Another arm provides its own under the same names (Kernel/Arch/ArchExplore.HH),
// or leaves them undefined: never a stub.
// The CSR decoders live in bootstrap/seed/csr_decode.hc now — one copy, shared with the seed
// image, included at the top of this file. The fork that used to sit here knew fewer mstatus
// fields than the seed's copy and decoded no satp at all, which is what two copies do.
U8 *McauseCauseName(I64 v)
{
  I64 intr, code;
  intr = (v >> 63) & 1;
  code = v & 0x7FFFFFFFFFFFFFFF;
  if (intr) {
    if (code == 1)
      return "supervisor soft interrupt";
    if (code == 3)
      return "machine soft interrupt";
    if (code == 5)
      return "supervisor timer interrupt";
    if (code == 7)
      return "machine timer interrupt";
    if (code == 9)
      return "supervisor external interrupt";
    if (code == 11)
      return "machine external interrupt";
    return "interrupt";
  }
  if (code == 0)
    return "insn address misaligned";
  if (code == 1)
    return "insn access fault";
  if (code == 2)
    return "illegal instruction";
  if (code == 3)
    return "breakpoint";
  if (code == 4)
    return "load address misaligned";
  if (code == 5)
    return "load access fault";
  if (code == 6)
    return "store address misaligned";
  if (code == 7)
    return "store access fault";
  if (code == 8)
    return "ecall from U-mode";
  if (code == 9)
    return "ecall from S-mode";
  if (code == 11)
    return "ecall from M-mode";
  if (code == 12)
    return "insn page fault";
  if (code == 13)
    return "load page fault";
  if (code == 15)
    return "store page fault";
  return "exception";
}

public U0 Mstatus()
{
  //Read and decode the current mstatus CSR (interrupt-enable + privilege bits).
  I64 v = RVWinCsrrMstatus();
  Print("mstatus=0x%X\n", v);
  CsrDecodeMstatus(v);
}

public U0 Mcause()
{
  //Read and decode the current mcause CSR (last trap cause).
  I64 v = RVWinCsrrMcause();
  I64 intr = (v >> 63) & 1, code = v & 0x7FFFFFFFFFFFFFFF;
  U8 *kind = "Exception";
  if (intr)
    kind = "Interrupt";
  Print("mcause=0x%X  %s code=%d (%s)\n", v, kind, code, McauseCauseName(v));
}

public U0 Csr(U8 *name)
{
  //Read a CSR by name and print it, decoding the interesting ones (mstatus/mie/mip/
  // mtvec/misa/mcause). Covers the M- and S-mode CSRs the port can read.
  I64 v;
  if (!name || !*name) {
    Print("Csr: name — e.g. Csr(\"mtvec\");\n");
    Print("  m: mstatus mie mip mtvec mepc mcause mtval mscratch misa mhartid medeleg mideleg\n");
    Print("     mcounteren mcycle minstret\n");
    Print("  s: sstatus sie sip stvec sepc scause stval satp\n");
    Print("  f: fcsr\n");
    return;
  }
  if (*name >= '0' && *name <= '9') {
    // Csr("0x7B0") — any number, by writing the instruction (CsrNum). An unimplemented one
    // faults and the REPL puts you back at the prompt, which is itself the answer.
    v = Str2I64(name);
    Print("csr 0x%X = 0x%X\n", v, CsrNum(v));
    return;
  }
  if (!StrICmp(name, "mstatus")) {
    v = RVWinCsrrMstatus();
    Print("mstatus=0x%X\n", v);
    CsrDecodeMstatus(v);
  } else if (!StrICmp(name, "mie")) {
    v = RVWinCsrrMie();
    Print("mie=0x%X\n", v);
    CsrDecodeMie(v);
  } else if (!StrICmp(name, "mip")) {
    v = RVWinCsrrMip();
    Print("mip=0x%X\n", v);
    CsrDecodeMip(v);
  } else if (!StrICmp(name, "mtvec")) {
    v = RVWinCsrrMtvec();
    Print("mtvec=0x%X\n", v);
    CsrDecodeMtvec(v);
  } else if (!StrICmp(name, "mepc")) {
    v = RVWinCsrrMepc();
    Print("mepc=0x%X\n", v);
  } else if (!StrICmp(name, "mcause")) {
    Mcause;
  } else if (!StrICmp(name, "mtval")) {
    v = RVWinCsrrMtval();
    Print("mtval=0x%X\n", v);
  } else if (!StrICmp(name, "mscratch")) {
    v = RVWinCsrrMscratch();
    Print("mscratch=0x%X\n", v);
  } else if (!StrICmp(name, "misa")) {
    v = RVWinCsrrMisa();
    Print("misa=0x%X\n", v);
    CsrDecodeMisa(v);
  } else if (!StrICmp(name, "mhartid")) {
    v = RVWinCsrrMhartid();
    Print("mhartid=0x%X\n", v);
  } else if (!StrICmp(name, "medeleg")) {
    v = RVWinCsrrMedeleg();
    Print("medeleg=0x%X\n", v);
    CsrDecodeDeleg(v, FALSE);
  } else if (!StrICmp(name, "mideleg")) {
    v = RVWinCsrrMideleg();
    Print("mideleg=0x%X\n", v);
    CsrDecodeDeleg(v, TRUE);
  } else if (!StrICmp(name, "mcounteren")) {
    v = RVWinCsrrMcounteren();
    Print("mcounteren=0x%X\n", v);
    CsrDecodeCounteren(v);
  } else if (!StrICmp(name, "mcycle")) {
    v = RVWinCsrrMcycle();
    Print("mcycle=%d\n", v);
  } else if (!StrICmp(name, "minstret")) {
    v = RVWinCsrrMinstret();
    Print("minstret=%d\n", v);
  } else if (!StrICmp(name, "fcsr")) {
    v = RVWinCsrrFcsr();
    Print("fcsr=0x%X\n", v);
    CsrDecodeFcsr(v);
  } else if (!StrICmp(name, "sstatus")) {
    v = RVWinCsrrSstatus();
    Print("sstatus=0x%X\n", v);
    CsrDecodeMstatus(v);
  } else if (!StrICmp(name, "sie")) {
    v = RVWinCsrrSie();
    Print("sie=0x%X\n", v);
    CsrDecodeMie(v);
  } else if (!StrICmp(name, "sip")) {
    v = RVWinCsrrSip();
    Print("sip=0x%X\n", v);
    CsrDecodeMip(v);
  } else if (!StrICmp(name, "stvec")) {
    v = RVWinCsrrStvec();
    Print("stvec=0x%X\n", v);
    CsrDecodeMtvec(v);
  } else if (!StrICmp(name, "sepc")) {
    v = RVWinCsrrSepc();
    Print("sepc=0x%X\n", v);
  } else if (!StrICmp(name, "scause")) {
    v = RVWinCsrrScause();
    Print("scause=0x%X\n", v);
  } else if (!StrICmp(name, "stval")) {
    v = RVWinCsrrStval();
    Print("stval=0x%X\n", v);
  } else if (!StrICmp(name, "satp")) {
    v = RVWinCsrrSatp();
    Print("satp=0x%X\n", v);
    CsrDecodeSatp(v);
  } else
    Print("Csr: unknown '%s' — Csr(); lists names\n", name);
}
// Plic -- Plic()
// NAME
//   Plic - the interrupt controller's state: what is enabled, what is pending, at what priority
// SYNOPSIS
//   Plic;
// DESCRIPTION
//   The PLIC is architectural state as much as any CSR, and nothing here could read it: MemMap
//   printed its base address and the IRQ path claimed from it, and that was all.
//
//   It does NOT read the claim register. A read of claim ACKNOWLEDGES the highest-pending
//   interrupt and hands it to the reader — a debugger that printed it would silently eat the
//   interrupt the system was about to service. Everything below is a read with no side effect.
// SEE ALSO
//   MemMap  Csr  Machine
public U0 Plic(I64 max_irq = 32)
{
  I64 i, pri, pend, en, thresh;
  if (max_irq < 1 || max_irq > 1023)
    max_irq = 32;
  thresh = *(U32 *)(CONFIG_PLIC_BASE + CONFIG_PLIC_THRESHOLD_OFF);
  Print("PLIC @ 0x%X  threshold=%d (an interrupt is delivered only above this)\n", CONFIG_PLIC_BASE, thresh);
  pend = *(U32 *)(CONFIG_PLIC_BASE + 0x1000);
  en = *(U32 *)(CONFIG_PLIC_BASE + CONFIG_PLIC_ENABLE_OFF);
  Print("  pending=0x%08X  enabled=0x%08X  (sources 1..31)\n", pend, en);
  i = 1;
  while (i < max_irq && i < 32) {
    pri = *(U32 *)(CONFIG_PLIC_BASE + i * 4);
    if (pri || (pend >> i) & 1 || (en >> i) & 1) {
      Print("  irq %-3d priority=%-3d %s%s\n", i, pri, (en >> i) & 1 ? "enabled " : "        ", (pend >> i) & 1 ? "PENDING" : "");
    }
    i++;
  }
  Print("  (claim/complete not read: a read of claim acknowledges the interrupt)\n");
}
#ifdef CONFIG_HAS_PMP
// One pmpaddr. The CSR number is an immediate, so there is no indexing a CSR — sixteen stubs and
// a chain is what "read pmpaddr[i]" costs on this machine. See docs/MACHINE_STATE_SURVEY.md §2.
I64 RVPmpAddr(I64 i)
{
  if (i == 0)
    return RVWinCsrrPmpaddr0();
  if (i == 1)
    return RVWinCsrrPmpaddr1();
  if (i == 2)
    return RVWinCsrrPmpaddr2();
  if (i == 3)
    return RVWinCsrrPmpaddr3();
  if (i == 4)
    return RVWinCsrrPmpaddr4();
  if (i == 5)
    return RVWinCsrrPmpaddr5();
  if (i == 6)
    return RVWinCsrrPmpaddr6();
  if (i == 7)
    return RVWinCsrrPmpaddr7();
  if (i == 8)
    return RVWinCsrrPmpaddr8();
  if (i == 9)
    return RVWinCsrrPmpaddr9();
  if (i == 10)
    return RVWinCsrrPmpaddr10();
  if (i == 11)
    return RVWinCsrrPmpaddr11();
  if (i == 12)
    return RVWinCsrrPmpaddr12();
  if (i == 13)
    return RVWinCsrrPmpaddr13();
  if (i == 14)
    return RVWinCsrrPmpaddr14();
  if (i == 15)
    return RVWinCsrrPmpaddr15();
  return 0;
}
// The A field: how the entry's address is interpreted.
U8 *RVPmpModeName(I64 a)
{
  if (!a)
    return "OFF";
  if (a == 1)
    return "TOR";
  if (a == 2)
    return "NA4";
  return "NAPOT";
}
// Pmp -- Pmp()
// NAME
//   Pmp - the physical memory protection entries, decoded
// SYNOPSIS
//   Pmp;
// DESCRIPTION
//   Sixteen entries on QEMU virt, each a permission set (R/W/X), an addressing mode and a range.
//   NAPOT packs the size into the address: the trailing ones say how big the region is, so
//   0x...0111 is a 64-byte region and an entry of all ones is the whole address space. TOR takes
//   its lower bound from the PREVIOUS entry's address, which is why they are printed in order.
//   A locked entry (L) cannot be changed until reset, and applies to M-mode as well.
// SEE ALSO
//   Csr  Machine  Plic
public U0 Pmp()
{
  I64 i, cfg, byte, a, addr, prev = 0, k, base, size, shown = 0;
  Print("PMP: %d entries\n", CONFIG_PMP_ENTRIES);
  i = 0;
  while (i < CONFIG_PMP_ENTRIES && i < 16) {
    cfg = RVWinCsrrPmpcfg0();
    if (i >= 8)
      cfg = RVWinCsrrPmpcfg2();
    byte = (cfg >> ((i & 7) * 8)) & 0xFF;
    addr = RVPmpAddr(i);
    a = (byte >> 3) & 3;
    if (a) {
      // No %-Nd here: HolyC's Print right-justifies it, so "pmp%-2d" reads "pmp 0" and the
      // column does not line up with anything anyway.
      Print("  pmp%d %s%s%s %s", i, byte & 1 ? "r" : "-", byte & 2 ? "w" : "-", byte & 4 ? "x" : "-", RVPmpModeName(a));
      if (a == 1) {
        // TOR: [previous entry's address, this one)
        Print(" 0x%08X..0x%08X\n", prev << 2, addr << 2);
      } else if (a == 2) {
        Print(" 0x%08X..0x%08X\n", addr << 2, (addr << 2) + 4);
      } else {
        // NAPOT: the trailing ones of the address are the size
        k = 0;
        while (k < 60 && (addr >> k) & 1)
          k++;
        base = (addr & ~((1 << k) - 1)) << 2;
        size = 1 << (k + 3);
        Print(" 0x%08X..0x%08X (%d bytes)\n", base, base + size, size);
      }
      if (byte & 0x80)
        Print("        locked until reset, and it binds M-mode too\n");
      shown++;
    }
    prev = addr;
    i++;
  }
  if (!shown)
    Print("  every entry is OFF: nothing is protected, and M-mode has all of memory\n");
}
#else
// Pmp -- Pmp()
// NAME
//   Pmp - say that PMP was configured out rather than fault trying to read it
// DESCRIPTION
//   CONFIG_HAS_PMP=n. pmpcfg/pmpaddr are optional CSRs and reading one on a hart without them
//   raises an illegal instruction, which in a debugger means faulting inside the thing you were
//   trying to look at. Turn it on in menuconfig for a hart that has them.
public U0 Pmp()
{
  Print("Pmp: built without PMP (CONFIG_HAS_PMP=n in templeos-riscv/Kconfig)\n");
}
#endif
// ---- page tables ----------------------------------------------------------------------------
//
// satp says where the root table is and how many levels to walk; the rest is reading 8-byte
// PTEs out of physical memory, which M-mode can do directly because nothing is translating its
// own accesses. That is the whole reason a debugger can show this at all.
//
// Sv39: the virtual address splits into three 9-bit indices and a 12-bit offset, and a PTE is a
// pointer to the next table unless R or X is set, which makes it a leaf. A leaf above level 0
// is a superpage — 2 MiB at level 1, 1 GiB at level 2.
U0 PtePerms(I64 pte)
{
  Print("%s%s%s%s%s%s%s%s", pte & 1 ? "v" : "-", pte & 2 ? "r" : "-", pte & 4 ? "w" : "-", pte & 8 ? "x" : "-", pte & 16 ? "u" : "-", pte & 32 ? "g" : "-", pte & 64 ? "a" : "-", pte & 128 ? "d" : "-");
}

I64 PtePpn(I64 pte)
{
  return (pte >> 10) & 0xFFFFFFFFFFF;
}
// PgAt -- PgAt(root, levels, va)
// NAME
//   PgAt - walk a page table that is not necessarily the live one
// SYNOPSIS
//   PgAt(root_physical, 0x80000024);      // Sv39 unless told otherwise
// DESCRIPTION
//   Takes the root table's PHYSICAL address rather than reading satp, so it can walk a table
//   that is being built, one belonging to another hart, or one from a dump — and so it can be
//   tested on a machine that has paging switched off, which this port does.
// SEE ALSO
//   Pg  Pt  Csr("satp")
// The defaulted argument goes LAST. HolyC, like C++, wants its defaults trailing: with
// `levels` in the middle the caller's remaining arguments arrived as zero and the walk ran no
// levels at all.
public I64 PgAt(I64 root, I64 va, I64 levels = 3)
{
  I64 lvl, idx, pte, tbl, shift, pa;
  tbl = root;
  lvl = levels - 1;
  while (lvl >= 0) {
    shift = 12 + 9 * lvl;
    idx = (va >> shift) & 511;
    pte = *(I64 *)(tbl + idx * 8);
    // %d, not %-3d: HolyC's Print right-justifies a negative width, so the column would not
    // line up anyway and the text would read "index   1"
    Print("  level %d  index %d  pte=%016X  ", lvl, idx, pte);
    PtePerms(pte);
    Print("\n");
    if (!(pte & 1)) {
      Print("  not valid: this address is not mapped\n");
      return 0;
    }
    if (pte & 10) {
      // R or X: a leaf
      pa = (PtePpn(pte) << 12) | (va & ((1 << shift) - 1));
      if (lvl)
        Print("  leaf at level %d — a %s superpage\n", lvl, lvl == 1 ? "2 MiB" : "1 GiB");
      Print("  0x%X -> 0x%X\n", va, pa);
      return pa;
    }
    tbl = PtePpn(pte) << 12;
    lvl--;
  }
  Print("  ran out of levels without reaching a leaf: the table is malformed\n");
  return 0;
}
// Pg -- Pg(va)
// NAME
//   Pg - translate a virtual address the way the hardware would, and show the working
// SYNOPSIS
//   Pg(0x80000024);
// DESCRIPTION
//   Reads satp, walks from its root, and prints every PTE on the way — which is the answer to
//   "why did that address fault": the level it stopped at says whether the table, the page or
//   the permissions were the problem. With satp in Bare mode there is nothing to walk and it
//   says so, because on this port M-mode addresses are physical.
// SEE ALSO
//   PgAt  Pt  Machine
public I64 Pg(I64 va)
{
  I64 satp, mode;
  satp = RVWinCsrrSatp();
  mode = (satp >> 60) & 15;
  if (!mode) {
    Print("satp=0x%X: Bare — no translation, 0x%X is already physical\n", satp, va);
    return va;
  }
  Print("satp=0x%X  root=0x%X  ASID=0x%X\n", satp, PtePpn(satp) << 12, (satp >> 44) & 0xFFFF);
  if (mode == 8)
    return PgAt(PtePpn(satp) << 12, va, 3);
  if (mode == 9)
    return PgAt(PtePpn(satp) << 12, va, 4);
  if (mode == 10)
    return PgAt(PtePpn(satp) << 12, va, 5);
  Print("satp mode %d is not one this walker knows\n", mode);
  return 0;
}
// Pt -- Pt()
// NAME
//   Pt - what the root page table maps
// SYNOPSIS
//   Pt;
// DESCRIPTION
//   The valid entries of the root table, one line each, with the virtual range each one covers.
//   A 1 GiB entry with R or X set maps that gigabyte directly; otherwise it points at a table
//   for the level below.
// SEE ALSO
//   Pg  PgAt  Csr("satp")
public U0 Pt()
{
  I64 satp, mode, root, i = 0, pte, shown = 0;
  satp = RVWinCsrrSatp();
  mode = (satp >> 60) & 15;
  if (!mode) {
    Print("satp=0x%X: Bare — nothing is translated, so there is no table to show\n", satp);
    return;
  }
  root = PtePpn(satp) << 12;
  Print("root table @ 0x%X (satp=0x%X)\n", root, satp);
  while (i < 512) {
    pte = *(I64 *)(root + i * 8);
    if (pte & 1) {
      Print("  [%d] 0x%012X..0x%012X  pte=%016X  ", i, i << 30, (i + 1) << 30, pte);
      PtePerms(pte);
      if (pte & 10)
        Print("  1 GiB leaf");
      else
        Print("  -> table 0x%X", PtePpn(pte) << 12);
      Print("\n");
      shown++;
    }
    i++;
  }
  if (!shown)
    Print("  no valid entries: nothing is mapped\n");
}
// PtDemo -- PtDemo()
// NAME
//   PtDemo - build a small Sv39 table and return its root, for walking
// SYNOPSIS
//   PgAt(PtDemo, 0x40403024);        // -> 0x80003024
// DESCRIPTION
//   Three levels mapping one 4 KiB page: virtual 0x40403000 to physical 0x80003000, readable,
//   writable and executable. It exists because this port runs with paging OFF — satp is Bare,
//   so there is no live table to walk — and a walker that has never walked anything is a
//   guess. It is also the shortest honest answer to "what does a page table look like": three
//   entries, each one a physical page number shifted up by ten with its permission bits in the
//   bottom.
// SEE ALSO
//   PgAt  Pg  Pt
U8 pt_demo_mem[4 * 4096];
public I64 PtDemo()
{
  I64 root, l1, l0;
  root = pt_demo_mem;
  root = (root / 4096 + 1) * 4096;
  // the tables have to be page-aligned, or the PPN shift means nothing
  l1 = root + 4096;
  l0 = root + 8192;
  MemSet(root, 0, 3 * 4096);
  // VPN[2] = 1, VPN[1] = 2, VPN[0] = 3 for virtual 0x40403000
  *(I64 *)(root + 1 * 8) = ((l1 >> 12) << 10) | 1;
  *(I64 *)(l1 + 2 * 8) = ((l0 >> 12) << 10) | 1;
  *(I64 *)(l0 + 3 * 8) = ((0x80003000 >> 12) << 10) | 15;
  // valid + rwx
  return root;
}
// PtWalk -- PtWalk()
// NAME
//   PtWalk - build the demonstration table and walk it, in one call
// SYNOPSIS
//   PtWalk;
// DESCRIPTION
//   PgAt(PtDemo, 0x40403024, 3) without the arguments. It exists because a planted pub only
//   delivers its FIRST argument — the rest arrive as zero — so the three-argument form cannot
//   be called from the REPL even though it is right in C. This is the shape a user can actually
//   run, and what the smoke checks.
// SEE ALSO
//   PgAt  PtDemo  Pg
public I64 PtWalk()
{
  I64 root;
  root = PtDemo;
  Print("walking the demonstration table at 0x%X for virtual 0x40403024\n", root);
  return PgAt(root, 0x40403024, 3);
}
// CsrNum (writes `csrr a0,num; ret` and calls it) is in Kernel/Arch/riscv/ArchCsr.HC, the ASP.
public U0 Uptime()
{
  //Hart free-running counters (Zicntr): cycle, time (mtime tick), instret.
  Print("cycle=%d  time=%d  instret=%d\n", RVWinCsrrCycle(), RVWinCsrrTime(), RVWinCsrrInstret());
}
