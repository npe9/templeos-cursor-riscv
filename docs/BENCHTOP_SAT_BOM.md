# Benchtop satellite: what to buy, and what each part unblocks

A shopping list for turning the cFS work into a real benchtop spacecraft. Ordered by **what this
port can already talk to**, because a part you cannot reach is not a part, it is a project. Every
line says which board interface it lands on and what driver work it implies.

The target platform is **`qb50`** (`templeos-riscv/configs/qb50_defconfig`, `make
kernel-cfs-qb50-smoke`), which is the HiFive Unmatched **rev B** — the same FU740-C000, so every
interface and address below is unchanged from the `hifive_unmatched` profile these parts were
first chosen against. Two honest caveats before spending anything: the **FU740 is not a flight
part and the Unmatched is a development board** — no radiation tolerance, no thermal-vacuum
rating, and a 16 GiB SO-DIMM no spacecraft would carry; and **no qb50 image has run on hardware
yet** (`PLATFORM_EXPERIMENTAL=y`). This is a benchtop article for making the software honest, not
a flight design.

Rough magnitudes only — prices move. Everything here is the kind of part Mouser stocks; where a
bare chip would mean QFN soldering, buy the breakout.

## What the board actually gives you to attach things to

| interface | status in this port | notes |
|---|---|---|
| I²C0 | driver exists, **reads only** | allow-list on 0x4C (TMP451), 0x50 (EEPROM), 0x58 (PMIC). Writes are a deliberate gap |
| SPI (QSPI2) | driver exists, SD read path proven | a second chip select is the cheap way to add SPI devices |
| UART0 | console | do not repurpose |
| UART1 @ `0x10011000` | in the memory map; **header presence unverified** | check before planning a GNSS on it |
| GPIO | driver exists, pins **0, 3, 4, 13** free | pin 2 is PMIC shutdown — guarded on purpose |
| PWM | driver exists | LEDs, fan header |
| Gigabit Ethernet | **works both directions, verified on the wire** | 9P and the bus network ride this |
| PCIe x16 slot, M.2 M-key, USB | read-only enumeration only | the address-translation windows are unstarted work |

Two consequences worth stating before the list. **Anything on PCIe or USB is gated** behind a
milestone that has not begun, so SDR-over-USB and FPGA-over-PCIe are not near-term. And **I²C
writes do not exist yet**, so every I²C sensor below implies opening that path — which also means
revisiting why it was closed (the power controller sits on the same bus).

Also: **check the header's logic level before wiring anything.** Level shifters are on the list for
that reason, not as an afterthought.

## Tier 1 — makes the architecture real, all on interfaces that work

These replace the simulated apps one for one, and none of them needs PCIe or USB.

| subsystem | part | interface | why this one |
|---|---|---|---|
| IMU | **TDK InvenSense ICM-42688-P** breakout | SPI (or I²C) | low noise, widely used, SPI avoids the I²C write gap entirely |
| Magnetometer | **ST IIS2MDC** or **Memsic MMC5983MA** breakout | I²C | completes `MAG_RAW` for attitude |
| GNSS | **u-blox SAM-M10Q** (patch antenna integrated) or **MAX-M10S** + antenna | UART + **1PPS** | the 1PPS pin into a free GPIO is a real time tone — that is what cFE TIME wants, and it turns `GNSS_TIME` from a number into a discipline source |
| Thermal | **TI TMP117** breakout | I²C | board already has a TMP451; a second, accurate sensor gives a limit-check input you control with your thumb |
| Power monitor | **TI INA226** breakout | I²C | bus voltage and current for `EPS_TLM`. This is the input the battery-sag fault acts on |
| Load switch | **TI TPS22918** breakout or a small relay board | GPIO | so "shed load" is a real action, not a telemetry point |
| External watchdog | **TI TPS3813** or **Maxim MAX6369** | GPIO | **the most underrated part here.** A windowed watchdog that resets the board when health-and-safety stops servicing it turns FDIR from a log message into a consequence |
| Level shifters | **TI TXB0104** / **TXS0108E** breakouts | — | between board header and 3.3 V sensors. Verify the header level first |
| I²C fan-out | **TCA9548A** mux breakout | I²C | keeps sensors off the bus the power controller lives on, which is the honest answer to the allow-list problem |
| Second flight node | **ST NUCLEO-H743ZI2** (or **NUCLEO-F767ZI**) | **Ethernet** | Ethernet is the point: the bus-network transport I built is raw-ethertype, so a second node needs no IP stack. This is the distributed-spacecraft experiment for the price of one dev board |
| Wiring | Dupont/JST jumpers, 0.1 in headers, breadboard or perfboard, 4.7 kΩ pull-ups | — | I²C needs the pull-ups; many breakouts include them |

Tier 1 total is modest — roughly the cost of one mid-range dev board plus sensors.

## Tier 2 — a real radio, without needing USB

The instinct is to buy an SDR. On this board that is premature: USB is behind PCIe and XHCI, neither
of which exists here. A **transceiver on SPI** gives the payload app real RF semantics now.

| part | interface | what it gives the SDR app |
|---|---|---|
| **Semtech SX1262** breakout (or SX1276) | SPI | actual transmit and receive, RSSI, channel activity detection — so `SDR_SIGNAL_DETECTED` comes from radio silicon instead of a counter |
| **TI CC1200** breakout | SPI | alternative, better for higher symbol rates |
| Antennas, SMA pigtails, 50 Ω dummy load | — | do not transmit into open air without checking your licence and band |

Keep an **ADALM-PLUTO** or **HackRF One** on the list as Tier 3, for when USB works — they are the
right instruments eventually, just not reachable yet.

## Tier 3 — gated behind PCIe work

Buy these when the address-translation milestone is done, not before.

| part | interface | gate |
|---|---|---|
| NVMe SSD (you have one) | M.2 M-key | PCIe enumeration + BAR setup + an NVMe driver |
| FPGA payload — **Lattice ECP5** or **iCE40UP5K** board | **SPI** if you pick a board with an SPI slave, PCIe if not | pick SPI and this moves to Tier 1 |
| SDR — ADALM-PLUTO / HackRF One | USB | XHCI over PCIe |
| PCIe FPGA card | PCIe | the largest single piece of work on this list |

## Tier 4 — spacecraft flavour, optional

| part | interface | why |
|---|---|---|
| **MCP2515 + TJA1050** CAN breakout | SPI | the FU740 has **no CAN**. This is how a CAN bus appears at all, or let the STM32 node own it |
| **MAX3490** RS-422 breakout | UART | an RS-422 link is what a real spacecraft bus tends to look like |
| Programmable bench PSU (e.g. Rigol DP712) | — | the honest way to make battery voltage fall on command |
| USB-serial adapter, second | UART1 | to use UART1 for GNSS while keeping the console |

## What the cFS translation simulates today, and the part that replaces each one

This list is the other half of a bill of materials: the port now carries **42 simulated
`CFE_PSP_*` functions and 80 simulated `OS_*` functions** behind the differential driver, and
every one of them is a place where real hardware or a real OS has to appear eventually. Most are
not parts at all — they are driver work on silicon the board already has — and saying which is
which is the useful distinction.

> Counts measured 2026-10-30, with **all eleven cFS apps translated** (MD, MM, CS, LC, HK, HS,
> SC, DS, FM, CI_lab, TO_lab) plus the cFE core and OSAL — the queue is empty; SCH is cFE 6.x only
> and cannot be built against the Draco pin. The section after this one is what the apps *after*
> MM added to the list, and it moves two Tier-1 lines and adds two.

**MM, the Memory Manager, is what made this concrete.** It is the app whose whole job is to touch
memory the ground names, so it is the first thing in the port whose simulation is a *device*
rather than a counter. It needs four things real:

| what MM uses | simulated as | what makes it real | tier |
|---|---|---|---|
| `CFE_PSP_MemRead8/16/32`, `CFE_PSP_MemWrite8/16/32` | a 256-byte window at a literal address | **nothing to buy** — these are loads and stores to the FU740's own DRAM once the PSP has a real memory map. The simulation exists because a host pointer and a guest pointer never agree, not because the hardware is missing |
| `CFE_PSP_MemValidateRange` | a settable return code | **nothing to buy** — a PSP memory-range *table*, which is a port decision about which physical ranges the ground may patch. This is the single most safety-relevant unwritten table in the port |
| `CFE_PSP_EepromWrite8/16/32` | a second 256-byte window at `0x00200000` | **a part.** See below | 1 |
| `CFE_PSP_EepromWriteEnable/Disable` (by bank) | a counter and a settable code | **a GPIO into a write-protect pin.** See below | 1 |

### The nonvolatile part MM wants

| part | interface | why this one |
|---|---|---|
| **Infineon FM25V02A** FRAM breakout (32 KB, SPI) | SPI, second chip select | The honest modern stand-in for flight EEPROM: byte-writable, no erase block, no programming delay, ~10^14 write endurance. MM's `MM_PokeEeprom` wraps every EEPROM write in performance-log stamps *because an EEPROM programming cycle takes milliseconds* — with FRAM those stamps measure a bus transaction, which is the one place this substitution changes the telemetry's meaning. Say so when you wire it |
| **Microchip 24LC256** EEPROM breakout (32 KB, I²C) | I²C | The literal part, with the real programming delay — so `MM_EEPROM_POKE_PERF_ID` means what NASA meant. **Gated behind the I²C write gap**, and the board's own EEPROM already sits at 0x50, so this needs the TCA9548A mux from Tier 1 |
| **A GPIO wire to the part's `WP` pin** | GPIO (pins 0, 3, 4, 13 are free) | This is the cheap half and the important half. `MM_EepromWriteEnaCmd` and `MM_EepromWriteDisCmd` take a **bank number** and today they increment a counter. Wire `WP` and they become a real interlock: the ground has to explicitly unlock the part before a patch lands, and a stuck-enabled line is something the health app can notice. Same argument as the load switch and the external watchdog above — a command that cannot fail is not a command |

Pick **FRAM on SPI** first. It avoids the I²C write gap entirely, which is the same reason the IMU
is on SPI in Tier 1, and one `MM_PokeEeprom` of a known pattern followed by a power cycle and a
`MM_PeekCmd` is a complete end-to-end demonstration that the nonvolatile path works.

### What MM needs that is not a part at all

- **`OS_SymbolLookup` and `OS_SymbolTableDump`.** `MM_LookupSymCmd` turns a symbol name into an
  address, which is how an operator patches a build they do not have the map for — and
  `MM_SymTblToFileCmd` dumps the whole table. Both need the **loader** to keep a symbol table,
  which this port does not yet have. No hardware involved; it is the module-loading milestone.
- **A real `CFE_PSP_MemValidateRange`.** Worth repeating because it is the one that matters: with
  it stubbed, *every* address the ground names is accepted. MM's safety argument is entirely in
  `MM_VerifyPeekPokeParams` and `MM_VerifyLoadDumpParams`, and both of them defer the final
  question — "is this real memory, and of the right kind?" — to the PSP.

## What the eight apps after MM added — and what it changes

MM was the newest app when the list above was written. Eight more have landed since (CS, LC, HK,
HS, SC, DS, FM and CI_lab), and between them they turned three things from *nice to have* into
*there is nowhere for this to live*.

### 1. The Critical Data Store now has FOUR customers and no home — buy the FRAM

`CFE_PSP_ReadFromCDS`, `CFE_PSP_WriteToCDS` and `CFE_PSP_GetCDSSize` are simulated as a plain
array. The CDS is the part of cFE whose **entire contract is that it survives a processor reset**,
and four of the eleven apps now call `CFE_ES_RegisterCDS` — measured, not assumed:

| app | what it keeps in the CDS | what a lost CDS costs |
|---|---|---|
| **DS** | the per-destination file sequence counters (`FileStatus[i].FileCount`) | a restart reuses yesterday's filenames and overwrites the downlink |
| **LC** | three regions: watchpoint results, actionpoint results, app data | every limit's trip history and every action's state, so a restart forgets that a limit was already violated |
| **HS** | its own `HS_CDSData_t` | which reset action it has already taken — so a reset loop cannot be detected |
| **CS** | a checksum data store buffer | the baseline checksums, so corruption after a reset reads as normal |

With it in RAM, a warm reset silently loses exactly the state the design says cannot be lost — and
nothing in the transcript can tell, because both halves forget it identically.

`CFE_PSP_GetResetArea` is the same argument one layer down: cFE's reset type, its exception log and
its system log live there, and "was this a power-on or a processor reset" is a question the whole
startup path branches on.

**This promotes the FM25V02A FRAM from Tier 1 to the first thing to buy.** It was listed as the
part that makes Memory Manager touch a device; it is now also the only place the CDS and the reset
area can honestly live. 32 KB is enough for both (cFE's default CDS is a few KB). Wire its `WP`
pin to a free GPIO as before — but note the CDS must stay writable at run time, so CDS and the
ground-patchable EEPROM region want **either two parts or two address ranges with only the second
behind the interlock.** That is a port decision to make before soldering, not after.

### 2. Storage became a real subsystem — DS and FM need the SD **write** path

DS writes software-bus packets into files; FM copies, moves, renames, deletes, concatenates and
lists directories, and polls volumes for free space. FM alone drove **fifteen new
simulated OSAL calls** (`OS_mkdir`, `OS_rmdir`, `OS_DirectoryOpen/Read/Close/Rewind`, `OS_cp`,
`OS_mv`, `OS_rename`, `OS_chmod`, `OS_remove`, `OS_FileSysStatVolume`, …), on top of the file
store DS had already needed.

**Nothing to buy if you already have the SD card** — the QSPI2 read path is proven. What is missing
is driver work, and it is more than "add writes":

| what it needs | why it is not just a write call |
|---|---|
| a filesystem with **directories** | FM lists them, and the simulation is path-keyed because a flat store cannot answer `OS_DirectoryRead` |
| **free-space reporting** | FM's `MonitorFilesystemSpace` command polls it, and the ground's disk-full alarms are built on it |
| **file modify time** | FM reports it per file; the simulation keeps a monotonic write clock |
| an **owner** per open file | FM's open-files report asks OSAL which app holds each descriptor |

A second **microSD card and a reader** are worth having so one card can be sacrificed to
power-loss-during-write testing, which is the failure DS actually has to survive.

### 3. HS wants an ADC, and the external watchdog is now load-bearing

Health and Safety is the app that *acts*: it services the watchdog, counts missed application
check-ins, and reads an analog channel through the PSP's I/O driver module
(`CFE_PSP_IODriver_Command`, `CFE_PSP_IODriver_FindByName`) — simulated as a settable number.

- **The external watchdog moves from "underrated" to required.** The driver simulates six
  watchdog calls, of which the apps reach exactly **three** — `WatchdogSet`, `WatchdogService`
  and `WatchdogEnable` (measured; `Init`, `Disable` and `Get` are implemented and called by
  nothing). All three are counters, and the driver says plainly that **the expiry is deliberately
  not simulated**, so HS's whole FDIR chain ends in a log line: nothing in this port can reset the
  board. The TPS3813 / MAX6369 line in Tier 1 is what makes it end in a reset.
- **Add an ADC.** The FU740 has no usable analog input, so this is a part:

| part | interface | why this one |
|---|---|---|
| **TI ADS1115** breakout (16-bit, 4-channel, I²C) | I²C | the obvious one, and the channels map straight onto a PSP analog subsystem. Gated behind the I²C write gap — needs the TCA9548A mux |
| **TI ADS8688** or **MCP3008** breakout | SPI | avoids the I²C write gap entirely, which is the same reason the IMU and the FRAM are on SPI. Prefer this |
| a **10 kΩ potentiometer** and a **thermistor + divider** | — | two cents of parts, and the only way to make a limit check trip *with your thumb* while watching the transcript |

Pick the SPI ADC and the potentiometer. A knob that drives `LC`'s watchpoints over a limit and
makes `HS` take an action is the cheapest complete end-to-end demonstration on this whole list.

### 4. CI_lab made the uplink real — and it is not a part

CI_lab opens a UDP socket, takes whatever CCSDS packet arrives and puts it on the software bus.
Gigabit Ethernet already works both directions on this board, so the uplink is **driver work: a
UDP/IP stack**, not hardware. What it does imply is a **ground station**, which is a laptop you
already own running NASA's `cFS-GroundSystem` (Python/Qt, in the cFS bundle) — plus an ordinary
Cat-6 cable and a small unmanaged switch so the board, the ground laptop and the STM32 second node
share a segment.

**TO_lab has since landed, and the prediction above held: it needed nothing new.** The downlink
twin opens its own UDP datagram socket (`OS_SocketSendTo`, port 2234, with the destination IP set
by a ground command), so it wants the same UDP/IP stack as the uplink and no additional part. What
it does change is that the **ground station is now load-bearing in both directions** — commands up
through CI_lab and telemetry down through TO_lab — so the Cat-6 cable and the switch stop being
convenience items.

### 5. Four things the new apps need that are not parts at all

- **A real `CFE_PSP_MemValidateRange`** — already the most safety-relevant unwritten table in the
  port, and CS made it worse: the checksum app walks memory the ground names, so now *two* apps
  defer "is this real memory" to a PSP table that does not exist.
- **Real text-segment bounds.** `CFE_PSP_GetCFETextSegmentInfo` and
  `CFE_PSP_GetKernelTextSegmentInfo` are simulated as a small array. CS checksums the cFE and
  kernel code segments to detect in-flight corruption; against a stub array it checksums nothing
  that matters.
- **Single-precision floats, which are a COMPILER gap and not a hardware one.** LC is the first
  app in the port to use floating point: `LC_FloatCompare` does all of its arithmetic in `float`,
  and HolyC's type keywords are `Bool F64 I16 I32 I64 I8 U0 U16 U32 U64 U8` — there is no `F32`.
  The FU740 has the F and D extensions, so nothing needs buying; the translation routes it
  through `Kernel/Cfs/CfsF32.HC`, and closing that is work on the compiler.
- **The GNSS 1PPS matters more than it did.** SC releases stored command sequences *when their time
  arrives*; with cFE TIME running off an undisciplined local clock, a stored sequence drifts. The
  SAM-M10Q's pulse-per-second pin into a free GPIO was already in Tier 1 for `GNSS_TIME`; SC is
  what makes it the difference between a sequencer and a timer.

  And the time path has now been shown to be the fragile one. Building for qb50 surfaced a real
  defect: `CfsTimeSec` divided MICROSECONDS by `CONFIG_TIMEBASE_FREQ`, so the same two seconds of
  simulated mission time reported **`met_sec=0` on virt (10 MHz timebase) and `met_sec=2` on the
  FU740 (1 MHz)** — and the value is telemetry, not a diagnostic: it is the MET-seconds field of
  `GNSS_TIME` and `NAV_STATE`. It survived because nothing printed it; the cross-platform
  agreement gate compares the transcript, and this lived only in a packet payload. Fixed, and the
  demo now prints `met_sec` so the gate can see it. The lesson for this list is that **the one
  number a ground station would key everything off was wrong on the platform the port is best
  tested on**, which is an argument for a disciplined external time source and not against it.

### Revised first order

Everything in Tier 1, plus:

1. **FM25V02A FRAM breakout** (SPI) + a wire to `WP` — now first, not last: MM's patch target, the
   CDS and the reset area.
2. **An SPI ADC** (ADS8688 or MCP3008) + a **10 kΩ potentiometer** + a thermistor — HS's analog
   input and LC's limit source, on an interface with no write gap.
3. **An external windowed watchdog** (TPS3813 / MAX6369) — HS's actions become consequences.
4. **A second microSD card and a reader** — so DS's power-loss-during-write case is testable.
5. **SX1262** from Tier 2, a **NUCLEO-H743ZI2** second node, an unmanaged switch and Cat-6.

Items 1–4 are each under the price of a dev board and each one converts a *counter* in the
transcript into a *device*. Everything else on the list stays where it is.

## What you cannot usefully buy

**A radiation source.** The corruption experiment should stay in software: deliberately flip bytes
in a checksummed region and watch the checksum app detect it and the sequence app respond. That is
already how the simulated build does it, and it is reproducible, which a real particle is not.

## Suggested first order

Everything in Tier 1 plus the SX1262 from Tier 2, **and the FM25V02A FRAM breakout with a wire to
its `WP` pin**. That buys: a real inertial and magnetic sensor, a real time reference with a
pulse-per-second tone, real power telemetry, a real load you can shed, a watchdog that actually
resets the machine, a second flight computer on Ethernet, a radio, and **a nonvolatile store the
ground can patch through an interlock it has to open first**. Every one of them lands on an
interface this port already drives or nearly drives, and each replaces one simulated app without
touching the others — which is the whole point of putting the software bus between them.

The FRAM was the newest line when this was written and it is still the cheapest: it is the part
that makes Memory Manager do something to a device instead of to an array — and, since the CDS and
the reset area arrived with DS and HK, the only place two pieces of cFE state that **must** survive
a reset can honestly live. See "What the eight apps after MM added" above for the revised order:
FRAM, then an SPI ADC with a potentiometer, then the watchdog.

The whole stack behind this list is now **all eleven cFS apps, the cFE core and OSAL**,
translated 1:1 from NASA's C into HolyC for RISC-V and held to a byte-identical differential
transcript of **7,358 lines across 24 static gates**. It also now *runs on the target*: the
simulated spacecraft builds for qb50 and produces a transcript identical to virt's and to the
Unmatched's on all 52 mission lines (`make cfs-plat-agree`), so nothing on this list is being
chosen against software that has only ever run on a host. Every part above replaces one simulated
thing in it, and the software bus between them is what lets each land without touching the others.
