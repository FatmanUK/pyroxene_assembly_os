# Design decisions

The deliberate choices and why they were made, in rough
chronological order. Traps and lessons stay in
`CLAUDE.md`; this file records *decisions* — things that
could have gone another way and the reasoning that picked
this way. Append to it whenever a new decision is made.

## Toolchain & source tree

- **Unified GAS source tree, clang integrated assembler
  + ld.lld.** NASM was dropped: it is x86-only and cannot
  target ARM64; one assembler syntax across both arches
  keeps shared idioms recognisable. Real-mode code uses
  `.code16` (lld 18 handles the R_386_16 relocations).
- **32-bit x86 dropped (M22).** Unreachable on modern
  hardware and it tripled the work; amd64 + arm64 only.
- **One pair of shared linker scripts** (`arch/boot.ld`,
  `arch/kernel.ld` with `--defsym KBASE=`) rather than
  per-arch scripts: layout rules live in one place.
- **Kernels are ELF, flattened with llvm-objcopy for the
  BIOS path.** arm64 stays ELF for QEMU `-kernel` debug
  boots; the shipped arm64 kernel.bin carries a Linux
  Image header (and later dual Image+PE) so QEMU/U-Boot
  load the flat binary at the right offset.
- **UEFI PE headers are hand-written assembler data.**
  llvm-objcopy cannot emit PE; MZ/PE32+ as `.hword`/
  `.long` data with sizes from linker-script symbols is
  smaller and fully controlled. One RWX section with
  File/SectionAlignment 8 satisfies OVMF and AAVMF.

## Memory

- **E820 as the one memory-map format.** BIOS boot
  sectors collect it in real mode to a fixed buffer
  (count 0x4000, entries 0x4008); the UEFI loader
  *translates* its map into the same buffer (e820_fill,
  merging adjacent same-type regions, cap 256) so the
  kernel has a single discovery path.
- **pmm is a bitmap allocator with a single-caller
  contract**: only the BSP main thread (init, reap,
  respawn, shell) allocates/frees, so `pmm_used` needs no
  lock and doubles as the reap accounting proof.
- **amd64 identity map covers 0..ram_end** (highest
  usable region's end, 64 GiB cap), not just the largest
  region: ACPI tables sit in reclaim holes *between*
  usable regions (M28 lesson promoted to policy).
- **GiB 3 (0xc0000000-0xffffffff) gets no RAM blocks** —
  it is the pc machine's PCI/MMIO hole; WB-mapping flash/
  IOAPIC is a latent bug. Only the uncached LAPIC PDE
  lives in that PD.

## Address spaces & TLB

- **Per-task tables by copy-on-walk with an address
  ownership test**: kernel tables live in .bss below
  `pstart`, task tables are pmm pages at or above it —
  no bookkeeping structures at all. U/S (and arm64
  AP[1]) is effectively ANDed across levels, so user
  bits go only on the task's own path and a copied
  kernel level stays protected for free.
- **arm64 user code pages are EL0-RO+exec (AP 0b11)**,
  dodging the VMSAv8 EL0-writable ⇒ EL1-PXN rule
  entirely rather than managing PXN bits.
- **TLB tagging: arm64 ASID = scheduler slot index**
  (8-bit, TCR A1=0, nG on user leaves and task-table
  fills — no flush on switch). **amd64 uses CR4.PGE
  instead of PCID**: QEMU 8.2 TCG supports neither PCID
  nor INVPCID, so PCID is pooled as hardware-only work.
  The global-bit policy: globals exist only below
  `pstart` (rounded UP to the arch block size) so no VA a
  task may map user-visible is ever covered by a global
  entry.
- **amd64 cross-CPU invalidation is a fixed-vector IPI
  (0x21, all-excluding-self) with a bounded IRQs-on ack
  wait** (M25): simple, provable, and sufficient at this
  scale; no per-CPU queues.

## Tasking

- **Per-task state is ONE saved SP.** The tick handler
  saves a full frame on the task's kernel stack and
  `sched_pick` runs over one global 7-slot table
  (main, 3 user tasks, 3 AP idles) under one spinlock.
  New tasks are seeded stacks shaped exactly like the
  tick frame — one resume path for everything.
- **The old slot stays locked until the picking CPU is
  off its stack** (amd64 unlocks after the rsp switch in
  the stub; the arm64 pick is stack-free).
- **One shared death path (`udie`)**: user faults and
  exit(3) both run sched_exit then jump into the irq
  stub's exported resume tail. Never free the kstack you
  are executing on — a later reaper phase does it.
- **exit is gate/svc-only** on amd64: dying on the
  syscall/sysret fast path would leave GS swapped, so
  `syscall_entry` simply has no nr 3. Recorded as policy:
  syscalls that end or park the task go through the gate.
- **Reaper accounting as the proof**: reap_free returns
  whether `pmm_used` is back at the pre-task baseline;
  the boot proves the full lifecycle twice (fault death →
  REAP OK, voluntary exit of the respawned task →
  EXIT OK), and the respawn recycles pages AND ASID/tag —
  the functional proof of the flush semantics.

## Interrupts & discovery

- **Runtime GICv2/GICv3 branch chosen by the DTB** (M27),
  not a build-time option: one kernel binary boots both.
  ICC sysregs use explicit S3 encodings so no `-march`
  feature flags are needed. The proof line names which
  path ran (" r=" vs " c=") so assertions prove the path,
  not just survival.
- **Discovery variables live in .data with QEMU virt
  defaults preset**: a DTB-less ELF debug boot and any
  failed walk still produce a bootable configuration;
  secondaries read the variables after their MMU replay
  (cacheable, so exclusives and plain loads are safe).
- **CPU discovery (M28)**: arm64 walks every DTB node
  with `device_type = "cpu"` (reg width inferred from
  property length); amd64 walks the ACPI MADT — the UEFI
  loader passes the RSDP via a fixed hand-off slot
  (0x5ff0, mirroring the E820 buffer idea), the BIOS path
  zeroes the slot and the kernel scans EBDA + 0xe0000.
  Both cap at 8 recorded IDs and 3 woken secondaries (the
  scheduler has exactly 3 idle slots).

## Sleep & shell task control (M29-30)

- **sleep(n) is LAZY**: the handler only stores
  `ticks+n` and a want-wait flag; the task parks at its
  NEXT tick, because only the tick path builds a
  switchable frame. sleep(n) = "park ~n ticks", good to
  one tick. WAITING slots are promoted back to READY in
  place by the pick scan (under slock). Termination
  holds: main, task A and the idles never sleep nor die.
- **sleep is gate/svc-only too**, although it would be
  safe on the fast path: uloop already proves the fast
  path, and one dispatch rule ("state-changing syscalls
  use the gate") is simpler than two.
- **reap_free takes the slot as an argument** (M30): the
  hardcoded slot-3 offsets became indexed so the shell's
  kill shares the one freeing path. The pmm accounting
  verdict is only meaningful against slot 3's baseline,
  so kill ignores it and the boot-time reap_check stays
  the accounting proof.
- **Shell dispatch is a (word, handler) table**: the
  if-chain was about to pass 40 lines with three new
  commands; a ctab walk keeps do_cmd a short loop and a
  new command is one table row plus its handler.
- **kill only flips READY or WAITING to ZOMBIE, under
  slock, with a bounded retry** — a RUNNING target is
  off its CPU within one tick, so the shell (BSP main
  thread, preemptible) just waits a tick and retries;
  FREE/ZOMBIE targets time out to "?" rather than free
  pages someone may still hold. spawn reuses mktask and
  the uloop blob verbatim in the first FREE slot of 1-3.
  Both run on the BSP main thread, keeping the pmm
  single-caller contract without any new locking.

## Storage (M32-)

- **Legacy virtio transports, deliberately**: the amd64
  driver speaks the transitional device's BAR0 I/O-port
  register block and arm64 speaks virtio-mmio Version 1 —
  both are QEMU 8.2 defaults, and the legacy register
  model is a fraction of modern virtio 1.0 (no capability
  walk, no 64-bit queue registers). Modern support is
  pooled as hardware-era work if a real board needs it.
- **The data disk rides on every boot** (all four smoke
  boots, the whole prove matrix, the run targets): a
  storage regression cannot hide in an untested path, and
  the capacity line is asserted with the image's exact
  sector count.
- **Discovery lives with each arch's discovery layer**:
  the PCI scan is its own pci.s (mirroring acpi.s), the
  virtio-mmio probe is an fdt_early walk — device absent
  (base/port 0) degrades to a bootable no-disk config,
  same policy as every other discovered value.
- **The virtqueue is polled, single-caller, one request
  in flight** (M33): the disk serves boot checks and the
  shell — both BSP main thread — so interrupts, locking
  and multi-request bookkeeping buy nothing yet. The poll
  is tick-bounded and the status byte is returned, so a
  dead device degrades to an error line, never a hang.
- **Ring and buffers live in .bss, not pmm pages** (M33):
  the legacy ring must be physically contiguous; pmm
  hands out single pages with no contiguity promise,
  while .bss is contiguous by construction and identity-
  mapped (VA=PA for the PFN). Sized for a 256-entry queue
  because legacy PCI cannot shrink the device's size
  (QueueNum is mmio-only); amd64 _end stays well below
  the 0x80000 EBDA line.
- **arm64 does real DMA cache maintenance from day one**
  (dc civac around every request, same policy as
  computing the UART divisor): QEMU cannot prove it, but
  retrofitting coherence bugs on hardware is the worst
  debugging there is. Noted in HARDWARE.md as an audit
  row.
- **The filesystem keeps no index** (M34): every ls/cat
  re-walks the headers from sector 0. The archive is a
  few KiB and the walk is bounded (zero block, read
  error, or IOERR past capacity), so a cache or an index
  would be pure bookkeeping; the first file whose on-disk
  layout outgrows this gets to pay for it.
- **The boot proof IS file content**: fs_check cats
  boot.txt and the file holds the literal
  "PYROXENE FS OK" line — the assertion proves header
  walk, name match, size parse and data read in one
  string, and a stale disk image cannot fake it.
- **The disk image is a reproducible ustar archive**
  (fixed owner/mtime tar of `fs/`): the FS milestone's
  format was chosen by the user for its trivial,
  sector-aligned on-disk layout; building it needs no
  tooling beyond tar.

## Kernel plumbing (M35-)

- **IPC is one word per slot, try-and-park** (M35): recv
  cannot block inside the syscall handler — the parked
  frame is the *tick* frame, whose resume point is
  wherever the tick landed, so a handler cannot deliver a
  return value into it. recv therefore returns the
  message or 0, and arms the park (wantw=1, twake=MAX)
  only when empty; user code loops. send stores the word
  and wakes the receiver by writing twake=0, so the
  existing pick-scan promotion *is* the wakeup — no new
  scheduler states, no queues. 0 means "empty", so
  messages are nonzero by convention.
- **Both ends run under slot_lock**: a send landing
  between recv's empty-check and its twake=MAX write
  would be a lost wakeup (the receiver parks forever).
  The lock closes it; both paths already run IRQs-off.
- **send/recv are gate/svc-only**, like exit and sleep:
  one dispatch rule, "state-changing syscalls use the
  gate".
- **zwait generalised to swait(state)** instead of a
  second copy: the IPC check needs "slot 3 WAITING" and
  "slot 3 ZOMBIE"; one bounded poll serves both.
- **ipc_check is a third lifecycle pass through slot 3**:
  a receiver blob parks in recv, ksend (the same locked
  body the shell's `send` uses) delivers a magic the blob
  compares against its seed, and it exits — one line
  proves park, wakeup, payload integrity and another
  reap/respawn recycling of the slot.
- **UART RX via the PIC's ExtINT virtual wire, not an
  IOAPIC** (M36): amd64 has no IOAPIC code and one ISA
  IRQ does not justify writing it — IRQ4 is unmasked on
  the otherwise-masked 8259 and LVT LINT0 is programmed
  ExtINT on the BSP (masked on APs, so the ring has one
  producer by construction). IOAPIC support is pooled as
  hardware-era work.
- **The RX ring is SPSC with no lock**: the BSP ISR owns
  the head, the consuming shell (slot 0, any CPU) owns
  the tail; TSO orders amd64, and arm64 pairs a stlr on
  the head with the consumer's ldar. A full ring drops
  bytes rather than blocking an ISR.
- **Only the timer INTID reschedules** (M36 fix): arm64's
  irq_body used to fall into sched_pick for every
  non-spurious INTID; the UART (and any unknown) INTID
  now EOIs and resumes the same frame. An ISR that is not
  the tick must never pick — it may run nested on any
  CPU's tick stack discipline.
- **uart_irq comes from the DTB** like every other
  discovered value ("interrupts" cell 1 + 32, preset 33),
  rather than hardcoding QEMU virt's SPI 1.
- **The RX proof line prints from the consumer**, not the
  ISR: a one-shot "RX OK" when con_getc pops its first
  byte proves produce AND consume, and every interactive
  harness run crosses it before any command executes.
- **Wall clock from the platform RTC, not a counter**
  (M37): amd64 reads the MC146818 CMOS (UIP wait,
  read-twice-stable, BCD unless status B says binary) —
  it already hands over civil fields; arm64 reads the
  PL031's epoch seconds (base DTB-discovered like every
  other device) and converts with the era-of-400-years
  civil-from-days algorithm. CNTPCT was rejected: it is
  uptime, not wall-clock time.
- **The task's code page is an explicit argument**
  (M38: vm_task %rsi/x1, mktask %r12/x23), not a
  defaulted global the loader would set and reset: the
  project's style is documented per-routine register
  contracts, and a hidden parameter invites a stale
  value between two spawns. Every blob caller passes
  `ucode`.
- **Private code pages are freed by the reaper, keyed
  on identity** (M38): vm_free never frees leaf pages
  (that rule is what keeps the shared blob page alive),
  so reap_free frees task_ucode[slot] by hand when it
  isn't the shared page — no refcount, no flag, just
  the comparison. The free happens before the
  accounting verdict, which therefore still balances.
- **Loaded programs are PC-relative flat binaries**
  (M38): user VA == PA means a program runs wherever
  its page lands, so uprog.ld links at UBASE=0 and the
  binaries avoid absolute addressing. A fixed user VA
  (and with it multi-page programs) is M40's job, not
  worth doing twice.
- **exec_check proves execution, not just death**
  (M38): the probe program marks cnt_c before exiting;
  the check snapshots the counter and requires growth.
  A task that faulted instantly would also die — the
  mark is what distinguishes "ran" from "was contained".
- **putc is gate-only like every state-changer** (M39):
  the gate/svc entry runs IRQs-off, which is the ONE
  condition under which con_lock may be taken; the amd64
  fast path additionally runs on the user's own stack,
  where no kernel console code should ever execute. One
  rule ("anything beyond getticks/mark uses the gate")
  stays one rule.
- **EXEC OK and HELLO OK are both kept** (M39): the
  accounting verdict and the output path prove different
  things — a silent probe.bin reap proves reclamation,
  hello.bin printing its own line proves a loaded
  program can speak. exec_check runs both through one
  prun helper; EXEC OK prints only if both reaps
  balance.
- **Shell `run` reaps finished riders first and finds
  the slot before loading** (M39): a voluntarily exited
  program is a ZOMBIE pinning its slot until someone
  reaps it — zsweep makes run repeatable; and loading
  before knowing a slot exists would leak the code page
  on the full-table path.
- **UBASE is 0x4000000000, far above every kernel
  mapping** (M40): an identity-range user VA risks
  colliding with whatever physical page pmm hands out
  next; 256 GiB is unmapped in the kernel tables of both
  arches (amd64 PDPT index 256 — the identity map caps
  at 64 GiB; arm64 L1 index 256 of the 39-bit T0SZ=25
  space), so the M19 global-TLB rule is satisfied with
  no new mechanism: no global entry can cover a user VA.
- **vm_umapv over a separate high-VA mapper** (M40): one
  general (root, va, pa, flags) walk, with vm_umap kept
  as the va==pa shim — the identity form is the
  degenerate call, not a second code path. The walk
  learns one new case everywhere: a NON-PRESENT
  intermediate entry (impossible inside the identity
  map, the norm above it) hangs a fresh zeroed table
  (vm_tnew) — "copying" or "splitting" a zero entry
  would map garbage.
- **Multi-page programs use non-contiguous frames mapped
  consecutively at UBASE** (M40): a contiguous-frame
  allocator would be new pmm machinery for no gain; the
  MMU is the contiguity. Cap 16 KiB (4 pages, a static
  plist): programs are test riders, not an ABI promise.
- **Stacks stay PA-mapped and blob tasks stay on the
  PA-mapped shared page** (M40): stacks are data (SP
  arrives in the seeded frame — nothing in a program
  addresses its own stack absolutely), and the blob
  loops are PC-relative with their reap keyed on
  ucnt=0; moving either to UBASE would churn proven
  paths for no proof.
- **One parameterized request chain, not a parallel write
  path** (M41): blk_desc takes the virtio type (T_IN 0 /
  T_OUT 1) and flips only d1's flags; blk_read/blk_write
  are 2-line shims onto blk_rw. A separate write
  descriptor builder would duplicate the ring mechanics
  for two differing fields.
- **snapshot=on per drive, not copies and not -snapshot**
  (M41): the guest can write, and a dirtied
  build/<arch>/fs.img would never be rebuilt (the rule's
  deps don't cover it) while prove's static tar checks
  read it. Per-drive snapshot=on is one token on four
  existing strings and leaves OVMF VARS and the vvfat ESP
  alone (global -snapshot would overlay them too).
  Persistence tests (M43) instead boot an explicit copy —
  an overlay neither persists nor is host-readable.
- **Boot-time write check on all four boots** (M41):
  wblk_check roundtrips a pattern through the LAST sector
  — scratch, outside the archive — because snapshot
  overlays make writes harmless everywhere and smoke
  coverage is the project norm. The last sector is also
  why fs_new (M42) reserves it.
- **fs.img is truncated to 61440 B** (M41): 120 sectors =
  exactly 6 tar records, record-aligned so host tar never
  sees a short record; headroom for M42's appends. The
  BLK assertions derive from the file size, so smoke and
  prove adjusted themselves.
- **The file creator is fs_new, not "fs_put"** (M42):
  fs_put already names the cat printer (M34) — reusing
  it would shadow a documented contract.
- **No staging buffer for fs_new** (M42): the walk's
  reads complete before any header byte is built, then
  each sector is composed in blk_buf immediately before
  its blk_write. Strict ordering replaces 512 B of .bss
  and keeps blk_buf THE one data buffer; the price is
  the documented "content must not alias blk_buf" rule.
- **Append-only, duplicates allowed, one data sector**
  (M42): dedup/replace/multi-sector are new machinery
  with no proof to buy — fs_find resolves duplicates to
  the oldest, the capacity reserve bounds growth, and
  only put_check (the boot proof) dedupes so persisted
  images stay stable across boots.
- **Host tar as the checksum oracle** (M42): GNU tar
  verifies header checksums on -t/-x (exit 2 on a
  flipped byte — tested empirically before trusting it),
  so prove's persist group listing AND byte-comparing
  the guest-written file is an independent
  implementation reading our writer's output — a
  stronger proof than our own parser, which skips the
  checksum.
- **The persistence proof is pure harness** (M43): no
  kernel code exists only to prove durability. Boot 2 of
  the persist group runs nothing but `cat keep.txt` on
  the image boot 1 mutated — the NOTE OK line cannot
  come from anywhere but the disk bytes, because
  put_check prints PUT OK (a different lexicon entry)
  and boot 2 never runs `put`. Durability is a property
  of what M41/M42 already wrote, so the right proof is
  observation, not mechanism.
- **Budget guards land before the growth milestone**
  (M44): the modern-virtio track grows amd64 text, so
  the kernel.bin <= 16384 and _end < 0x80000 checks
  enter prove FIRST, as their own commit — a budget
  check added in the same commit as the growth it
  guards has never been seen to fail, and os.img's
  truncate makes an overrun silent. Each bound was
  tightened to FAIL once before being trusted.
- **Replace legacy, no dual path** (M45, amd64): the
  transitional device carries the modern capability
  registers too (verified: BAR4 present on 1af4:1001),
  so one modern driver covers every attach while a dual
  path would double the transport code inside a 16 KiB
  image. Legacy-only devices (QEMU disable-modern=on)
  degrade to the diskless boot — tested, not gated.
- **pci.s rewrites BAR4 to a fixed 0xfe000000** (M45):
  OVMF parks the 64-bit BAR at 0xc000000000, above the
  64 GiB identity map; mapping that high address would
  need a second PML4 entry for one device. Owning the
  placement makes the driver firmware-independent.
  Collision argument: SeaBIOS already assigns exactly
  0xfe000000; under OVMF every 32-bit BAR sits at
  0x80000000+; of our own mappings only the LAPIC
  (0xfee00000) and IOAPIC (0xfec00000) live nearby,
  both outside the 2 MiB window. Decode is disabled
  across the move. The window must never cover
  0xf0000000 (prove's neg-amd64 #PF address).
- **The contiguous ring layout survives the transport
  swap** (M45): modern takes desc/driver/device as three
  separate addresses, so the legacy-shaped layout that
  blk_q already computes is simply programmed field by
  field — zero ring-code churn, and the le64 fields are
  written as two le32 halves (spec; a movq works on QEMU
  and is a latent hardware bug).
- **VERSION_1 negotiation is mandatory and verified**
  (M45): blk_feat requires feature bit 32, acks exactly
  that, then re-reads status to confirm FEATURES_OK
  stuck — turning any negotiation bug into a loud
  diskless boot instead of a hang.
- **The BLK line carries a transport marker** (M45):
  "PYROXENE BLK m=" — the GIC r=/c= precedent; smoke
  and prove assert WHICH transport ran on every boot,
  and prove adds modern-only (disable-legacy=on) boots
  under both firmwares, so the 1042 match and the BAR
  rewrite are each proven, not assumed.
- **arm64 goes mmio v2-only, the flag rides the attach
  string** (M46): QEMU virt's mmio is Version 1 by
  default, so `-global virtio-mmio.force-legacy=false`
  lives INSIDE all four virtio-blk-device attach
  strings (never a separate flag someone's new boot
  forgets). A dual v1/v2 driver would keep dead legacy
  code for a transport no real hardware uses; instead
  the probe rejects v1 and the boot degrades to the
  existing diskless path — and prove's arm64-v1
  negative boots a flagless device to assert exactly
  that rejection (zero BLK lines, shell still up). The
  graceful skip IS the negative proof.
- **One capacity helper after the swap** (M46): smoke's
  blk()/prove's blkline() died with the legacy line;
  blkm()/blkmline() are the only format, so a stale
  helper cannot silently assert the wrong transport.
- **One DATE line format on both arches** ("PYROXENE
  DATE YYYY-MM-DD HH:MM:SS", digits written over a
  preset template): rtc_check prints it at boot (smoke
  asserts the "DATE 2" prefix against the real clock)
  and the shell's `date` is the same routine; prove pins
  the clock with -rtc base and asserts the exact civil
  date on both arches — which proves the arm64 epoch
  conversion against QEMU's own calendar math.

## Testing philosophy

- **Every feature lands with a proof line** ("PYROXENE
  <THING> OK") asserted by smoke (4 boots: BIOS amd64,
  Image arm64, both UEFI) and prove (RAM/CPU matrix,
  property tests, exact-fault negative tests).
- **Gates run the scripts separately with REAL exit
  codes** echoed — piping prove through grep masks its
  exit code (M24 incident). Checkers compare the fail
  counter before/after so a PASS cannot print over a
  failed assertion.
- **Feeders are prompt-triggered, never sleep-timed**
  (firmware adds seconds; early bytes die in the FIFO
  clear), and their greps are anchored to full line
  prefixes ("PYROXENE PMM") since new proof lines can
  shadow bare field matches.
